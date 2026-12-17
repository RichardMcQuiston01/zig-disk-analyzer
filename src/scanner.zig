//! Background filesystem scanner.
//!
//! A `Scan` walks a directory tree on its own OS thread and builds a `Node`
//! tree in a private arena. Results are published live: every file and folder
//! is linked into its parent the moment it is found, and its size is added to
//! every ancestor, so the UI can show (and drill into) a partial tree that
//! keeps growing.
//!
//! Concurrency contract:
//!   * The worker is the only writer. It mutates `size` and `children` only
//!     while holding `mutex`, and each publish updates a node and all of its
//!     ancestors atomically, so a locked read always sees consistent totals.
//!   * Readers on other threads call `snapshotChildren`, which copies child
//!     pointers *and* their sizes under the lock. Immutable fields (`name`,
//!     `is_dir`, `parent`) can be read lock-free once a node is visible.
//!   * Node pointers are stable: nodes are arena-allocated and never moved.
//!   * Deleting mid-scan: `abandon` marks a folder the worker is inside, so
//!     it publishes nothing more there and backs out. `removeNode` then
//!     unlinks it; the worker never touches an unlinked subtree again.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const model = @import("model.zig");
const file_types = @import("file_types.zig");

const Node = model.Node;

pub const Phase = enum(u8) { idle, scanning, done, cancelled, failed };

/// A child pointer plus its size, captured together under the scan lock.
pub const ChildSnapshot = struct {
    node: *Node,
    size: u64,
    /// For a file, its kind; for a folder, the kind with the most bytes.
    kind: file_types.Kind = .other,
};

/// Minimal spinlock. Critical sections are a pointer append plus an ancestor
/// size walk (a few dozen instructions), and the UI takes the lock a few times
/// per second, so a spinlock is lighter than the io-threaded `std.Io.Mutex`
/// and needs no `Io` handle on the UI thread.
const SpinLock = struct {
    locked: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    fn lock(self: *SpinLock) void {
        while (self.locked.swap(true, .acquire)) {
            std.atomic.spinLoopHint();
        }
    }

    fn unlock(self: *SpinLock) void {
        self.locked.store(false, .release);
    }
};

pub const Scan = struct {
    gpa: std.mem.Allocator,
    arena_state: *std.heap.ArenaAllocator,
    arena: std.mem.Allocator,
    root: *Node,
    root_path: []const u8,
    /// The folder the worker walks: `root` for a full scan, or the folder
    /// last passed to `rescan`. Written only while no worker is running.
    target: *Node,

    mutex: SpinLock = .{},
    thread: ?std.Thread = null,
    cancel_flag: std.atomic.Value(bool),
    bytes_done: std.atomic.Value(u64),
    items_done: std.atomic.Value(u64),
    phase_raw: std.atomic.Value(u8),
    /// The folder the worker is listing (or about to open). Read and written
    /// only under `mutex`.
    current: ?*Node = null,

    /// Begin scanning `path` (must be an absolute path). The returned scan owns
    /// a worker thread and an arena; release it with `deinit`.
    pub fn start(gpa: std.mem.Allocator, path: []const u8) !*Scan {
        const self = try gpa.create(Scan);
        errdefer gpa.destroy(self);

        const arena_state = try gpa.create(std.heap.ArenaAllocator);
        errdefer gpa.destroy(arena_state);
        arena_state.* = std.heap.ArenaAllocator.init(gpa);
        errdefer arena_state.deinit();
        const arena = arena_state.allocator();

        const path_copy = try arena.dupe(u8, path);
        const root = try arena.create(Node);
        const root_kinds = try arena.create(file_types.Totals);
        root_kinds.* = @splat(0);
        root.* = .{ .name = path_copy, .is_dir = true, .kinds = root_kinds };

        self.* = .{
            .gpa = gpa,
            .arena_state = arena_state,
            .arena = arena,
            .root = root,
            .root_path = path_copy,
            .target = root,
            .cancel_flag = std.atomic.Value(bool).init(false),
            .bytes_done = std.atomic.Value(u64).init(0),
            .items_done = std.atomic.Value(u64).init(0),
            .phase_raw = std.atomic.Value(u8).init(@intFromEnum(Phase.scanning)),
        };

        self.thread = try std.Thread.spawn(.{}, run, .{self});
        return self;
    }

    /// Signal cancellation, join the worker, and free the tree and the scan.
    pub fn deinit(self: *Scan) void {
        self.cancel_flag.store(true, .monotonic);
        self.wait();
        self.arena_state.deinit();
        self.gpa.destroy(self.arena_state);
        self.gpa.destroy(self);
    }

    /// Block until the worker finishes (used by tests / headless callers).
    pub fn wait(self: *Scan) void {
        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
    }

    pub fn phase(self: *Scan) Phase {
        return @enumFromInt(self.phase_raw.load(.monotonic));
    }

    pub fn isScanning(self: *Scan) bool {
        return self.phase() == .scanning;
    }

    pub fn bytesScanned(self: *Scan) u64 {
        return self.bytes_done.load(.monotonic);
    }

    pub fn itemsScanned(self: *Scan) u64 {
        return self.items_done.load(.monotonic);
    }

    /// Copy `node`'s children and their current sizes into `out`, and return
    /// `node`'s own current size, all from one consistent locked view.
    pub fn snapshotChildren(
        self: *Scan,
        node: *Node,
        out: *std.ArrayList(ChildSnapshot),
        gpa: std.mem.Allocator,
    ) !u64 {
        self.mutex.lock();
        defer self.mutex.unlock();
        out.clearRetainingCapacity();
        try out.ensureTotalCapacity(gpa, node.children.items.len);
        for (node.children.items) |child| {
            const kind = if (child.kinds) |k| file_types.dominant(k) else file_types.kindOf(child.name);
            out.appendAssumeCapacity(.{ .node = child, .size = child.size, .kind = kind });
        }
        return node.size;
    }

    /// The bytes of each kind of file under the folder `node`, from one
    /// consistent locked view. All zero for a file.
    pub fn kindTotals(self: *Scan, node: *Node) file_types.Totals {
        self.mutex.lock();
        defer self.mutex.unlock();
        return if (node.kinds) |k| k.* else @splat(0);
    }

    /// Before deleting `node` mid-scan: if the worker is inside it (or about
    /// to open it), mark it abandoned so the worker backs out and closes its
    /// handles, and return true; wait for `workerInside` to turn false
    /// before deleting. Returns false when the worker will never touch
    /// `node` again (a file, or a folder already finished), so it needs no
    /// waiting and keeps its full size.
    pub fn abandon(self: *Scan, node: *Node) bool {
        if (!node.is_dir) return false;
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.isScanning() or !self.insideLocked(node)) return false;
        node.abandoned = true;
        return true;
    }

    /// True while the worker is listing `node` or a folder inside it.
    pub fn workerInside(self: *Scan, node: *Node) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.isScanning() and self.insideLocked(node);
    }

    fn insideLocked(self: *Scan, node: *Node) bool {
        var cursor = self.current;
        while (cursor) |n| : (cursor = n.parent) {
            if (n == node) return true;
        }
        return false;
    }

    /// Unlink `node` (after it was deleted on disk) and subtract its size and
    /// item count from every ancestor. Safe mid-scan once the worker is out
    /// of `node` (see `abandon`): a folder it has left is never revisited.
    /// Returns false if the node was not found under its parent.
    pub fn removeNode(self: *Scan, node: *Node) bool {
        const parent = node.parent orelse return false;

        self.mutex.lock();
        defer self.mutex.unlock();

        const index = std.mem.indexOfScalar(*Node, parent.children.items, node) orelse return false;
        _ = parent.children.orderedRemove(index);
        // Nothing may be published into it from now on.
        node.abandoned = true;

        const removed_size = node.size;
        const removed_kinds = kindsOf(node);
        var ancestor: ?*Node = parent;
        while (ancestor) |a| : (ancestor = a.parent) {
            a.size -|= removed_size;
            subtractKinds(a, &removed_kinds);
        }

        const removed_items = countNodes(node);
        _ = self.items_done.fetchSub(@min(removed_items, self.items_done.load(.monotonic)), .monotonic);
        _ = self.bytes_done.fetchSub(@min(removed_size, self.bytes_done.load(.monotonic)), .monotonic);
        return true;
    }

    /// Throw away what is known about the folder `node` and scan just that
    /// folder again, leaving the rest of the tree as it is. Its old size and
    /// item count come off every ancestor first, then grow back as the worker
    /// republishes the contents, so totals stay consistent throughout.
    ///
    /// Only valid once the previous scan has stopped. `node` stays where it
    /// is; its old descendants are unlinked (their memory is released with the
    /// scan's arena) and must no longer be shown.
    pub fn rescan(self: *Scan, node: *Node) !void {
        std.debug.assert(!self.isScanning());
        std.debug.assert(node.is_dir);
        // The previous worker has finished; reclaim its thread.
        self.wait();

        {
            self.mutex.lock();
            defer self.mutex.unlock();

            const old_size = node.size;
            const old_kinds = kindsOf(node);
            const old_items = countNodes(node) - 1;
            node.children.clearRetainingCapacity();
            node.unreadable = false;
            node.abandoned = false;

            var cursor: ?*Node = node;
            while (cursor) |n| : (cursor = n.parent) {
                n.size -|= old_size;
                subtractKinds(n, &old_kinds);
            }
            _ = self.items_done.fetchSub(@min(old_items, self.items_done.load(.monotonic)), .monotonic);
            _ = self.bytes_done.fetchSub(@min(old_size, self.bytes_done.load(.monotonic)), .monotonic);
        }

        self.target = node;
        self.cancel_flag.store(false, .monotonic);
        self.setPhase(.scanning);
        self.thread = std.Thread.spawn(.{}, run, .{self}) catch |err| {
            self.setPhase(.failed);
            return err;
        };
    }

    /// True when the worker is (or was last) scanning one folder rather than
    /// the whole tree.
    pub fn isPartial(self: *Scan) bool {
        return self.target != self.root;
    }

    /// Current total size of the scanned tree (grows while scanning).
    pub fn rootSize(self: *Scan) u64 {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.root.size;
    }

    fn run(self: *Scan) void {
        var threaded = Io.Threaded.init(self.gpa, .{});
        defer threaded.deinit();
        const io = threaded.io();

        const path = buildPathAlloc(self.gpa, self.target) catch {
            self.setPhase(.failed);
            return;
        };
        defer self.gpa.free(path);

        var dir = Io.Dir.openDirAbsolute(io, path, .{
            .iterate = true,
            .follow_symlinks = false,
        }) catch {
            self.target.unreadable = true;
            self.setPhase(.failed);
            return;
        };
        defer dir.close(io);

        if (self.enter(self.target)) {
            self.scanInto(io, dir, self.target);
            self.leave(self.target);
        }
        self.setPhase(if (self.cancel_flag.load(.monotonic)) .cancelled else .done);
    }

    fn scanInto(self: *Scan, io: Io, dir: Io.Dir, node: *Node) void {
        if (builtin.os.tag == .windows) return self.scanIntoWindows(io, dir, node);

        var it = dir.iterate();
        while (true) {
            if (self.cancel_flag.load(.monotonic)) return;
            const maybe_entry = it.next(io) catch break;
            const entry = maybe_entry orelse break;
            const kind: EntryKind = switch (entry.kind) {
                .directory => .directory,
                .sym_link => .link,
                else => .file,
            };
            if (!self.addEntry(io, dir, entry.name, kind, null, node)) return;
        }
    }

    /// Windows hands back every file's size as part of the folder listing, so
    /// read the listing directly instead of asking about each file again (the
    /// portable path opens every file once, which dominates the scan time).
    fn scanIntoWindows(self: *Scan, io: Io, dir: Io.Dir, node: *Node) void {
        // Heap, not stack: this recurses once per folder level. `u64` items
        // give the 8-byte alignment the listing records need.
        const words = self.gpa.alloc(u64, win32.listing_buffer_bytes / @sizeOf(u64)) catch return;
        defer self.gpa.free(words);
        const buffer = std.mem.sliceAsBytes(words);

        var restart: u8 = 1;
        while (true) {
            if (self.cancel_flag.load(.monotonic)) return;
            var status_block: win32.IoStatusBlock = .{ .status = 0, .information = 0 };
            const status = win32.NtQueryDirectoryFile(
                dir.handle,
                null,
                null,
                null,
                &status_block,
                buffer.ptr,
                @intCast(buffer.len),
                win32.file_directory_information,
                0,
                null,
                restart,
            );
            restart = 0;
            // Anything but success means the listing is over (or unreadable).
            if (status != 0 or status_block.information == 0) return;

            var records = DirRecordIterator{ .bytes = buffer[0..@min(status_block.information, buffer.len)] };
            while (records.next()) |record| {
                if (self.cancel_flag.load(.monotonic)) return;
                var name_buf: [max_name_units * 3]u8 = undefined;
                const name = record.nameWtf8(&name_buf) orelse continue;
                if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
                if (!self.addEntry(io, dir, name, record.kind(), .{ .size = record.size, .modified = record.modified }, node)) return;
            }
        }
    }

    /// Create a node for one directory entry, publish it immediately, and
    /// recurse into it if it is a directory. `known` holds the file's details
    /// when the listing already supplied them; otherwise the file is asked.
    /// Returns false when `parent` is being deleted, so the caller stops
    /// listing it.
    fn addEntry(
        self: *Scan,
        io: Io,
        dir: Io.Dir,
        entry_name: []const u8,
        entry_kind: EntryKind,
        known: ?FileDetails,
        parent: *Node,
    ) bool {
        // Only the worker allocates from the arena, so this needs no lock.
        const node = self.arena.create(Node) catch return true;
        const name = self.arena.dupe(u8, entry_name) catch return true;
        node.* = .{ .name = name, .parent = parent };

        switch (entry_kind) {
            .directory => {
                node.is_dir = true;
                const kinds = self.arena.create(file_types.Totals) catch return true;
                kinds.* = @splat(0);
                node.kinds = kinds;
                // Publish the empty folder first so it shows up right away and
                // grows as its contents are found.
                // Entering it in the same locked step leaves no moment where
                // it is visible (so deletable) but not yet marked as current.
                if (!self.publishAndEnter(node)) return false;
                defer self.leave(node);
                var sub = dir.openDir(io, name, .{
                    .iterate = true,
                    .follow_symlinks = false,
                }) catch {
                    node.unreadable = true;
                    return true;
                };
                defer sub.close(io);
                self.scanInto(io, sub, node);
            },
            // Never follow symlinks: count the link itself as negligible to
            // avoid cycles and double-counting the target.
            .link => return self.publish(node, 0),
            .file => {
                const details: FileDetails = known orelse if (dir.statFile(io, name, .{ .follow_symlinks = false })) |st|
                    .{ .size = st.size, .modified = st.mtime.toSeconds() }
                else |_|
                    .{ .size = self.lockedFileSize(node) orelse 0 };
                const size = details.size;
                node.modified = details.modified;
                if (!self.publish(node, size)) return false;
                _ = self.bytes_done.fetchAdd(size, .monotonic);
            },
        }
        return true;
    }

    /// Mark `node` as the folder being scanned, unless it is being deleted.
    fn enter(self: *Scan, node: *Node) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (abandonedLocked(node)) return false;
        self.current = node;
        return true;
    }

    fn leave(self: *Scan, node: *Node) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.current = node.parent;
    }

    /// Link `node` into its parent and add `size` to every ancestor, as one
    /// atomic step with respect to readers. Returns false, publishing
    /// nothing, when the parent is being deleted.
    fn publish(self: *Scan, node: *Node, size: u64) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.publishLocked(node, size);
    }

    /// Publish an empty folder and mark it as the one being scanned.
    fn publishAndEnter(self: *Scan, node: *Node) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.publishLocked(node, 0)) return false;
        self.current = node;
        return true;
    }

    fn publishLocked(self: *Scan, node: *Node, size: u64) bool {
        const parent = node.parent orelse return true;
        const kind = @intFromEnum(file_types.kindOf(node.name));
        if (abandonedLocked(parent)) return false;
        parent.children.append(self.arena, node) catch return true;
        node.size = size;
        var ancestor: ?*Node = parent;
        while (ancestor) |a| : (ancestor = a.parent) {
            a.size +|= size;
            if (a.kinds) |k| k[kind] +|= size;
        }
        _ = self.items_done.fetchAdd(1, .monotonic);
        return true;
    }

    fn setPhase(self: *Scan, p: Phase) void {
        self.phase_raw.store(@intFromEnum(p), .monotonic);
    }

    /// Size of a file that `stat` could not open. On Windows, files the OS
    /// holds exclusively (pagefile.sys, hiberfil.sys, swapfile.sys) fail to
    /// open, but their size is still available from directory metadata via
    /// GetFileAttributesExW, which does not open the file. Null elsewhere or
    /// on failure.
    fn lockedFileSize(self: *Scan, node: *Node) ?u64 {
        if (builtin.os.tag != .windows) return null;

        const path = buildPathAlloc(self.gpa, node) catch return null;
        defer self.gpa.free(path);
        const wide = std.unicode.wtf8ToWtf16LeAllocZ(self.gpa, path) catch return null;
        defer self.gpa.free(wide);

        var data: win32.FileAttributeData = undefined;
        if (win32.GetFileAttributesExW(wide.ptr, win32.get_file_ex_info_standard, &data) == 0) return null;
        return (@as(u64, data.file_size_high) << 32) | data.file_size_low;
    }
};

const EntryKind = enum { file, directory, link };

/// What a folder listing or a stat call tells us about one file.
const FileDetails = struct {
    size: u64,
    /// Unix seconds; 0 if unknown.
    modified: i64 = 0,
};

/// Convert a Windows FILETIME (100 ns ticks since 1601) to Unix seconds.
fn fileTimeToUnixSeconds(ticks: i64) i64 {
    if (ticks <= 0) return 0;
    return @divFloor(ticks, 10_000_000) - 11_644_473_600;
}

/// Longest file name Windows allows, in UTF-16 code units.
const max_name_units = 255;

/// One entry of a Windows folder listing (FILE_DIRECTORY_INFORMATION).
const DirRecord = struct {
    /// The name as raw UTF-16LE bytes, exactly as Windows returned it.
    name_utf16: []const u8,
    size: u64,
    /// Last write time in Unix seconds; 0 if unknown.
    modified: i64,
    attributes: u32,

    const attr_directory: u32 = 0x10;
    const attr_reparse_point: u32 = 0x400;

    /// Links and junctions are reparse points; they are never followed.
    fn kind(self: DirRecord) EntryKind {
        if (self.attributes & attr_reparse_point != 0) return .link;
        if (self.attributes & attr_directory != 0) return .directory;
        return .file;
    }

    /// The name converted to WTF-8 in `out`, or null if it is too long.
    fn nameWtf8(self: DirRecord, out: *[max_name_units * 3]u8) ?[]const u8 {
        const units = self.name_utf16.len / 2;
        if (units > max_name_units) return null;
        var wide: [max_name_units]u16 = undefined;
        for (0..units) |i| {
            // Stored little-endian; `wtf16LeToWtf8` expects it kept that way.
            wide[i] = @bitCast(self.name_utf16[i * 2 ..][0..2].*);
        }
        const len = std.unicode.wtf16LeToWtf8(out, wide[0..units]);
        return out[0..len];
    }
};

/// Walks the records Windows packs into one listing buffer. Every offset is
/// bounds-checked, so a damaged buffer ends the walk instead of crashing.
const DirRecordIterator = struct {
    bytes: []const u8,
    offset: usize = 0,
    finished: bool = false,

    // FILE_DIRECTORY_INFORMATION field offsets.
    const off_next_entry = 0;
    const off_last_write_time = 24;
    const off_end_of_file = 40;
    const off_attributes = 56;
    const off_name_length = 60;
    const off_name = 64;

    fn next(self: *DirRecordIterator) ?DirRecord {
        if (self.finished) return null;
        if (self.offset > self.bytes.len or self.bytes.len - self.offset < off_name) return null;
        const record = self.bytes[self.offset..];

        const next_entry = std.mem.readInt(u32, record[off_next_entry..][0..4], .little);
        const last_write = std.mem.readInt(i64, record[off_last_write_time..][0..8], .little);
        const end_of_file = std.mem.readInt(i64, record[off_end_of_file..][0..8], .little);
        const attributes = std.mem.readInt(u32, record[off_attributes..][0..4], .little);
        const name_length = std.mem.readInt(u32, record[off_name_length..][0..4], .little);
        if (name_length > record.len - off_name) return null;

        if (next_entry == 0) {
            self.finished = true;
        } else {
            self.offset += next_entry;
        }
        return .{
            .name_utf16 = record[off_name..][0..name_length],
            .size = if (end_of_file > 0) @intCast(end_of_file) else 0,
            .modified = fileTimeToUnixSeconds(last_write),
            .attributes = attributes,
        };
    }
};

/// True if `node` or a folder above it is being deleted. Call with the lock
/// held.
fn abandonedLocked(node: *const Node) bool {
    var cursor: ?*const Node = node;
    while (cursor) |n| : (cursor = n.parent) {
        if (n.abandoned) return true;
    }
    return false;
}

/// The bytes of each kind of file `node` holds: its totals for a folder,
/// or its own size under its kind for a file. Call with the lock held.
fn kindsOf(node: *const Node) file_types.Totals {
    if (node.kinds) |k| return k.*;
    var totals: file_types.Totals = @splat(0);
    totals[@intFromEnum(file_types.kindOf(node.name))] = node.size;
    return totals;
}

fn subtractKinds(node: *Node, amounts: *const file_types.Totals) void {
    const k = node.kinds orelse return;
    for (k, amounts) |*total, amount| total.* -|= amount;
}

/// Number of nodes in the subtree rooted at `node`, including `node`.
fn countNodes(node: *const Node) u64 {
    var total: u64 = 1;
    for (node.children.items) |child| total += countNodes(child);
    return total;
}

/// Full path of `node`, built by walking its (immutable) parent chain.
pub fn buildPathAlloc(gpa: std.mem.Allocator, node: *Node) ![]u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    defer parts.deinit(gpa);
    var cursor: ?*Node = node;
    while (cursor) |n| : (cursor = n.parent) try parts.append(gpa, n.name);
    std.mem.reverse([]const u8, parts.items);
    return std.fs.path.join(gpa, parts.items);
}

/// The Windows calls we need that std doesn't wrap (or wraps differently
/// between Zig versions).
const win32 = struct {
    const listing_buffer_bytes = 64 * 1024;
    /// FILE_INFORMATION_CLASS.FileDirectoryInformation
    const file_directory_information: c_int = 1;

    /// IO_STATUS_BLOCK
    const IoStatusBlock = extern struct {
        status: usize,
        /// Bytes written to the listing buffer.
        information: usize,
    };

    /// Returns an NTSTATUS; 0 is success.
    extern "ntdll" fn NtQueryDirectoryFile(
        file_handle: *anyopaque,
        event: ?*anyopaque,
        apc_routine: ?*anyopaque,
        apc_context: ?*anyopaque,
        io_status_block: *IoStatusBlock,
        file_information: [*]u8,
        length: u32,
        file_information_class: c_int,
        return_single_entry: u8,
        file_name: ?*anyopaque,
        restart_scan: u8,
    ) callconv(.winapi) u32;

    const get_file_ex_info_standard: c_int = 0;

    /// WIN32_FILE_ATTRIBUTE_DATA
    const FileAttributeData = extern struct {
        attributes: u32,
        creation_time: [2]u32,
        last_access_time: [2]u32,
        last_write_time: [2]u32,
        file_size_high: u32,
        file_size_low: u32,
    };

    extern "kernel32" fn GetFileAttributesExW(
        file_name: [*:0]const u16,
        info_level: c_int,
        info: *FileAttributeData,
    ) callconv(.winapi) c_int;
};

/// Append one FILE_DIRECTORY_INFORMATION record to `out` the way Windows
/// lays it out, padded to 8 bytes. Returns the record's start offset.
fn appendTestRecord(out: *std.ArrayList(u8), gpa: std.mem.Allocator, name: []const u8, size: u64, attributes: u32) !usize {
    const start = out.items.len;
    try out.appendNTimes(gpa, 0, DirRecordIterator.off_name);
    for (name) |c| try out.appendSlice(gpa, &.{ c, 0 });
    while (out.items.len % 8 != 0) try out.append(gpa, 0);
    const record = out.items[start..];
    // 2024-02-29 12:33:20 UTC as a FILETIME.
    std.mem.writeInt(i64, record[DirRecordIterator.off_last_write_time..][0..8], 133_536_836_000_000_000, .little);
    std.mem.writeInt(i64, record[DirRecordIterator.off_end_of_file..][0..8], @intCast(size), .little);
    std.mem.writeInt(u32, record[DirRecordIterator.off_attributes..][0..4], attributes, .little);
    std.mem.writeInt(u32, record[DirRecordIterator.off_name_length..][0..4], @intCast(name.len * 2), .little);
    return start;
}

test "listing records are read with sizes, kinds and names" {
    const gpa = std.testing.allocator;
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(gpa);

    const Expected = struct { name: []const u8, size: u64, attributes: u32, kind: EntryKind };
    const expected = [_]Expected{
        .{ .name = ".", .size = 0, .attributes = 0x10, .kind = .directory },
        .{ .name = "pagefile.sys", .size = 6_000_000_000, .attributes = 0x26, .kind = .file },
        .{ .name = "Users", .size = 0, .attributes = 0x10, .kind = .directory },
        .{ .name = "Documents and Settings", .size = 0, .attributes = 0x410, .kind = .link },
        .{ .name = "a", .size = 7, .attributes = 0x20, .kind = .file },
    };
    var previous: ?usize = null;
    for (expected) |e| {
        const start = try appendTestRecord(&bytes, gpa, e.name, e.size, e.attributes);
        if (previous) |p| std.mem.writeInt(u32, bytes.items[p..][0..4], @intCast(start - p), .little);
        previous = start;
    }

    var records = DirRecordIterator{ .bytes = bytes.items };
    for (expected) |e| {
        const record = records.next().?;
        var name_buf: [max_name_units * 3]u8 = undefined;
        try std.testing.expectEqualStrings(e.name, record.nameWtf8(&name_buf).?);
        try std.testing.expectEqual(e.size, record.size);
        try std.testing.expectEqual(@as(i64, 1_709_210_000), record.modified);
        try std.testing.expectEqual(e.kind, record.kind());
    }
    try std.testing.expectEqual(@as(?DirRecord, null), records.next());
}

test "a damaged listing ends the walk instead of reading out of bounds" {
    const gpa = std.testing.allocator;
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(gpa);
    _ = try appendTestRecord(&bytes, gpa, "ok.bin", 5, 0x20);

    // Truncated header.
    var short = DirRecordIterator{ .bytes = bytes.items[0..40] };
    try std.testing.expectEqual(@as(?DirRecord, null), short.next());

    // Name length runs past the end of the buffer.
    std.mem.writeInt(u32, bytes.items[DirRecordIterator.off_name_length..][0..4], 4096, .little);
    var long_name = DirRecordIterator{ .bytes = bytes.items };
    try std.testing.expectEqual(@as(?DirRecord, null), long_name.next());

    // Next-entry offset points past the end: the first record is still good.
    std.mem.writeInt(u32, bytes.items[DirRecordIterator.off_name_length..][0..4], 12, .little);
    std.mem.writeInt(u32, bytes.items[0..4], 1 << 20, .little);
    var bad_next = DirRecordIterator{ .bytes = bytes.items };
    try std.testing.expect(bad_next.next() != null);
    try std.testing.expectEqual(@as(?DirRecord, null), bad_next.next());
}

test "rescan re-reads one folder and leaves the rest alone" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    //   root/{keep.bin=100, sub/{a.bin=40, deep/{b.jpg=7}}}
    const base = "ztmp_scanner_rescan";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/sub/deep");
    var fill: [100]u8 = undefined;
    @memset(&fill, 'x');
    try cwd.writeFile(io, .{ .sub_path = base ++ "/keep.bin", .data = fill[0..100] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/a.bin", .data = fill[0..40] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/deep/b.jpg", .data = fill[0..7] });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const scan = try Scan.start(gpa, path_buf[0..abs_len]);
    defer scan.deinit();
    scan.wait();
    try std.testing.expectEqual(@as(u64, 147), scan.rootSize());
    const images = @intFromEnum(file_types.Kind.images);
    const video = @intFromEnum(file_types.Kind.video);
    try std.testing.expectEqual(@as(u64, 7), scan.kindTotals(scan.root)[images]);
    try std.testing.expectEqual(@as(u64, 5), scan.itemsScanned());

    var sub: ?*Node = null;
    var keep: ?*Node = null;
    for (scan.root.children.items) |child| {
        if (std.mem.eql(u8, child.name, "sub")) sub = child;
        if (std.mem.eql(u8, child.name, "keep.bin")) keep = child;
    }

    // Change the disk inside and outside `sub`: only the inside may show up.
    try cwd.deleteTree(io, base ++ "/sub/deep");
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/new.mp4", .data = fill[0..60] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/outside.bin", .data = fill[0..30] });

    try scan.rescan(sub.?);
    scan.wait();

    try std.testing.expectEqual(Phase.done, scan.phase());
    try std.testing.expect(scan.isPartial());
    // sub is now {a.bin=40, new.mp4=60}; the same node, still under the root.
    try std.testing.expectEqual(@as(u64, 100), sub.?.size);
    try std.testing.expectEqual(@as(usize, 2), sub.?.children.items.len);
    try std.testing.expectEqual(@as(usize, 2), scan.root.children.items.len);
    try std.testing.expectEqual(@as(u64, 100), keep.?.size);
    try std.testing.expectEqual(@as(u64, 200), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 200), scan.bytesScanned());
    // keep.bin, sub, a.bin, new.mp4
    try std.testing.expectEqual(@as(u64, 4), scan.itemsScanned());
    try expectConsistent(scan.root);
    // The image went with deep/, and the video came in.
    try std.testing.expectEqual(@as(u64, 0), scan.kindTotals(scan.root)[images]);
    try std.testing.expectEqual(@as(u64, 60), scan.kindTotals(sub.?)[video]);
    var kids: std.ArrayList(ChildSnapshot) = .empty;
    defer kids.deinit(gpa);
    _ = try scan.snapshotChildren(scan.root, &kids, gpa);
    for (kids.items) |k| {
        const expected: file_types.Kind = if (k.node == sub.?) .video else .other;
        try std.testing.expectEqual(expected, k.kind);
    }

    // A folder that vanished fails cleanly and counts as empty.
    try cwd.deleteTree(io, base ++ "/sub");
    try scan.rescan(sub.?);
    scan.wait();
    try std.testing.expectEqual(Phase.failed, scan.phase());
    try std.testing.expect(sub.?.unreadable);
    try std.testing.expectEqual(@as(u64, 100), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 2), scan.itemsScanned());
    try expectConsistent(scan.root);

    // Rescanning the root picks up everything.
    try scan.rescan(scan.root);
    scan.wait();
    try std.testing.expectEqual(Phase.done, scan.phase());
    try std.testing.expectEqual(@as(u64, 130), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 2), scan.itemsScanned());
    try expectConsistent(scan.root);
}

test "removeNode keeps every total consistent" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    //   root/{keep.bin=100, sub/{a.bin=40, deep/{b.bin=7}}}
    const base = "ztmp_scanner_remove";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/sub/deep");
    // (Zig 0.17 removed the `**` array-repeat operator, so fill a buffer.)
    var fill: [100]u8 = undefined;
    @memset(&fill, 'x');
    try cwd.writeFile(io, .{ .sub_path = base ++ "/keep.bin", .data = fill[0..100] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/a.bin", .data = fill[0..40] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/deep/b.bin", .data = fill[0..7] });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const scan = try Scan.start(gpa, path_buf[0..abs_len]);
    defer scan.deinit();
    scan.wait();
    try std.testing.expectEqual(@as(u64, 147), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 5), scan.itemsScanned());

    // Find sub/deep and remove it: 7 bytes and 2 items (deep, b.bin) go away.
    var sub: ?*Node = null;
    for (scan.root.children.items) |c| {
        if (std.mem.eql(u8, c.name, "sub")) sub = c;
    }
    const deep = sub.?.children.items[for (sub.?.children.items, 0..) |c, i| {
        if (std.mem.eql(u8, c.name, "deep")) break i;
    } else unreachable];

    try std.testing.expect(scan.removeNode(deep));
    try std.testing.expectEqual(@as(u64, 140), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 40), sub.?.size);
    try std.testing.expectEqual(@as(usize, 1), sub.?.children.items.len);
    try std.testing.expectEqual(@as(u64, 3), scan.itemsScanned());
    try expectConsistent(scan.root);

    // Removing it again is a no-op that reports not-found.
    try std.testing.expect(!scan.removeNode(deep));
    try std.testing.expectEqual(@as(u64, 140), scan.rootSize());
}

test "a folder abandoned mid-scan takes no more entries and can be removed" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    const base = "ztmp_scanner_abandon";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base);
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const scan = try Scan.start(gpa, path_buf[0..abs_len]);
    defer scan.deinit();
    scan.wait();

    // Play the worker by hand: root/{keep.bin=10, sub/{a.bin=5}}, with the
    // worker inside sub.
    scan.setPhase(.scanning);
    const keep = try scan.arena.create(Node);
    keep.* = .{ .name = "keep.bin", .parent = scan.root };
    try std.testing.expect(scan.publish(keep, 10));
    const sub = try scan.arena.create(Node);
    const sub_kinds = try scan.arena.create(file_types.Totals);
    sub_kinds.* = @splat(0);
    sub.* = .{ .name = "sub", .is_dir = true, .kinds = sub_kinds, .parent = scan.root };
    try std.testing.expect(scan.publish(sub, 0));
    try std.testing.expect(scan.enter(sub));
    const a = try scan.arena.create(Node);
    a.* = .{ .name = "a.bin", .parent = sub };
    try std.testing.expect(scan.publish(a, 5));

    // A file, or a folder the worker isn't in, needs no abandoning.
    try std.testing.expect(!scan.abandon(keep));
    try std.testing.expect(scan.abandon(sub));
    try std.testing.expect(scan.workerInside(sub));

    // The worker's next entry in sub is refused, and so is entering a
    // folder inside it.
    const b = try scan.arena.create(Node);
    b.* = .{ .name = "b.bin", .parent = sub };
    try std.testing.expect(!scan.publish(b, 1000));
    const inner = try scan.arena.create(Node);
    inner.* = .{ .name = "inner", .is_dir = true, .parent = sub };
    try std.testing.expect(!scan.enter(inner));
    try std.testing.expectEqual(@as(u64, 15), scan.rootSize());

    scan.leave(sub);
    try std.testing.expect(!scan.workerInside(sub));
    try std.testing.expect(scan.removeNode(sub));
    try std.testing.expectEqual(@as(u64, 10), scan.rootSize());
    try expectConsistent(scan.root);

    // The rest of the scan carries on as usual.
    const later = try scan.arena.create(Node);
    later.* = .{ .name = "later.bin", .parent = scan.root };
    try std.testing.expect(scan.publish(later, 3));
    try std.testing.expectEqual(@as(u64, 13), scan.rootSize());
    try expectConsistent(scan.root);
    scan.setPhase(.done);
}

test "deleting folders while the scan runs keeps every total consistent" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    // 30 folders of 4 subfolders of 10 files each.
    const base = "ztmp_scanner_delete_live";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    var name_buf: [96]u8 = undefined;
    for (0..30) |d| {
        for (0..4) |e| {
            const dir_name = try std.fmt.bufPrint(&name_buf, base ++ "/d{d}/e{d}", .{ d, e });
            try cwd.createDirPath(io, dir_name);
            for (0..10) |f| {
                var file_buf: [128]u8 = undefined;
                const file_name = try std.fmt.bufPrint(&file_buf, "{s}/f{d}.bin", .{ dir_name, f });
                try cwd.writeFile(io, .{ .sub_path = file_name, .data = "0123456789" });
            }
        }
    }

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const scan = try Scan.start(gpa, path_buf[0..abs_len]);
    defer scan.deinit();

    // While it runs, keep removing the newest top-level folder, as the UI
    // does: abandon, wait for the worker to leave, then unlink. Only the
    // tree is changed; the files stay on disk.
    var kids: std.ArrayList(ChildSnapshot) = .empty;
    defer kids.deinit(gpa);
    var removed: usize = 0;
    while (scan.isScanning()) {
        _ = try scan.snapshotChildren(scan.root, &kids, gpa);
        if (kids.items.len == 0) continue;
        const target = kids.items[kids.items.len - 1].node;
        if (scan.abandon(target)) {
            while (scan.workerInside(target)) std.atomic.spinLoopHint();
        }
        if (scan.removeNode(target)) removed += 1;
    }
    scan.wait();

    try std.testing.expect(removed > 0);
    try expectConsistent(scan.root);
    try std.testing.expectEqual(countNodes(scan.root) - 1, scan.itemsScanned());
    for (scan.root.children.items) |child| {
        try std.testing.expect(!child.abandoned);
        // Every folder left was scanned in full: 4 subfolders of 100 bytes.
        try std.testing.expectEqual(@as(u64, 400), child.size);
    }
}

test "buildPathAlloc joins the parent chain" {
    const gpa = std.testing.allocator;
    var root = Node{ .name = "/data", .is_dir = true };
    var sub = Node{ .name = "sub", .is_dir = true, .parent = &root };
    var file = Node{ .name = "f.bin", .parent = &sub };
    const path = try buildPathAlloc(gpa, &file);
    defer gpa.free(path);
    // The joiner uses the platform's separator ('\' on Windows, '/' elsewhere).
    const sep = std.fs.path.sep_str;
    try std.testing.expectEqualStrings("/data" ++ sep ++ "sub" ++ sep ++ "f.bin", path);
}

/// Recursively check that every directory's size equals the sum of its
/// children and that every child points back at its parent.
fn expectConsistent(node: *const Node) !void {
    var sum: u64 = 0;
    var kinds: file_types.Totals = @splat(0);
    for (node.children.items) |child| {
        try std.testing.expectEqual(@as(?*Node, @constCast(node)), child.parent);
        try expectConsistent(child);
        sum += child.size;
        for (&kinds, kindsOf(child)) |*total, amount| total.* += amount;
    }
    if (node.is_dir) {
        try std.testing.expectEqual(sum, node.size);
        // The kind totals match the children, and add up to the size.
        try std.testing.expectEqualSlices(u64, &kinds, node.kinds.?);
        var kinds_sum: u64 = 0;
        for (kinds) |amount| kinds_sum += amount;
        try std.testing.expectEqual(node.size, kinds_sum);
    }
}

test "scanner aggregates a known tree" {
    const gpa = std.testing.allocator;

    // Build a temp tree:
    //   root/{a.bin=1000, sub/{b.bin=500, c.bin=24, deep/{d.bin=7}}, empty/}
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    const base = "ztmp_scanner_test";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/sub/deep");
    defer cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/empty");

    const zeros = try gpa.alloc(u8, 1000);
    defer gpa.free(zeros);
    @memset(zeros, 0);
    try cwd.writeFile(io, .{ .sub_path = base ++ "/a.bin", .data = zeros[0..1000] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/b.bin", .data = zeros[0..500] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/c.bin", .data = zeros[0..24] });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/sub/deep/d.bin", .data = zeros[0..7] });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const abs = path_buf[0..abs_len];

    const scan = try Scan.start(gpa, abs);
    defer scan.deinit();
    scan.wait();

    try std.testing.expectEqual(Phase.done, scan.phase());
    try std.testing.expectEqual(@as(u64, 1531), scan.rootSize());
    try std.testing.expectEqual(@as(u64, 1531), scan.bytesScanned());
    // a.bin, sub, b.bin, c.bin, deep, d.bin, empty
    try std.testing.expectEqual(@as(u64, 7), scan.itemsScanned());

    // Files carry their modified time (just written, so recent); folders don't.
    for (scan.root.children.items) |child| {
        if (child.is_dir) {
            try std.testing.expectEqual(@as(i64, 0), child.modified);
        } else {
            try std.testing.expect(child.modified > 1_700_000_000);
        }
    }

    // Every directory total equals the sum of its children, all the way down.
    try expectConsistent(scan.root);

    // Top level via the snapshot API: a.bin (1000), sub (531), empty (0).
    var kids: std.ArrayList(ChildSnapshot) = .empty;
    defer kids.deinit(gpa);
    const root_size = try scan.snapshotChildren(scan.root, &kids, gpa);
    try std.testing.expectEqual(@as(u64, 1531), root_size);
    try std.testing.expectEqual(@as(usize, 3), kids.items.len);

    var sub_size: ?u64 = null;
    for (kids.items) |k| {
        if (std.mem.eql(u8, k.node.name, "sub")) sub_size = k.size;
    }
    try std.testing.expectEqual(@as(?u64, 531), sub_size);
}

test "snapshot sizes stay consistent while the tree is growing" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    // A tree big enough that we can sample it mid-scan.
    const base = "ztmp_scanner_live";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    var name_buf: [64]u8 = undefined;
    for (0..40) |d| {
        const dir_name = try std.fmt.bufPrint(&name_buf, base ++ "/d{d}", .{d});
        try cwd.createDirPath(io, dir_name);
        for (0..25) |f| {
            var file_buf: [96]u8 = undefined;
            const file_name = try std.fmt.bufPrint(&file_buf, "{s}/f{d}.bin", .{ dir_name, f });
            try cwd.writeFile(io, .{ .sub_path = file_name, .data = "0123456789" });
        }
    }

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const scan = try Scan.start(gpa, path_buf[0..abs_len]);
    defer scan.deinit();

    // Sample repeatedly while the worker runs: in every snapshot the parent
    // total must equal the sum of the child sizes captured with it.
    var kids: std.ArrayList(ChildSnapshot) = .empty;
    defer kids.deinit(gpa);
    var samples: usize = 0;
    while (samples < 2000) : (samples += 1) {
        const parent_size = try scan.snapshotChildren(scan.root, &kids, gpa);
        var sum: u64 = 0;
        for (kids.items) |k| sum += k.size;
        try std.testing.expectEqual(parent_size, sum);
        if (!scan.isScanning()) break;
    }

    scan.wait();
    try std.testing.expectEqual(@as(u64, 40 * 25 * 10), scan.rootSize());
    try expectConsistent(scan.root);
}
