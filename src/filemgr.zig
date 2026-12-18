//! The File Manager: list a folder, and copy, move, delete, rename and
//! create items, on worker threads where the work can take a while.
//!
//! Listing, rename, new folder and delete work everywhere. Copy and move
//! use the Win32 copy functions on Windows, and plain file reads and
//! writes on Linux and macOS.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const relocate = @import("relocate.zig");
const shell = @import("shell.zig");
const search = @import("search.zig");

const is_windows = builtin.os.tag == .windows;

/// Whether this build can copy and move files.
pub const transfer_supported = is_windows or builtin.os.tag == .linux or builtin.os.tag.isDarwin();

// --- listing --------------------------------------------------------------------

pub const Entry = struct {
    name: []const u8,
    is_dir: bool,
    /// A link (or junction); `is_dir` says what it points to.
    is_link: bool = false,
    /// Bytes: a file's size, or a folder's once measured.
    size: u64 = 0,
    /// A folder whose size is known (see `folder_sizes`).
    measured: bool = false,
    /// Unix seconds, 0 when unknown.
    modified: i64 = 0,
};

/// One folder's contents, folders first, then by name.
pub const Folder = struct {
    arena: std.heap.ArenaAllocator,
    path: []const u8,
    entries: []Entry,

    pub fn deinit(self: *Folder) void {
        self.arena.deinit();
    }
};

pub const ListError = error{ OutOfMemory, Unreadable };

/// Read the folder at `path`. Links are listed, not followed, except to
/// learn whether they point to a folder.
pub fn list(gpa: std.mem.Allocator, io: Io, path: []const u8) ListError!Folder {
    if (is_windows) return listWindows(gpa, path);
    var folder: Folder = .{ .arena = .init(gpa), .path = "", .entries = &.{} };
    errdefer folder.arena.deinit();
    const a = folder.arena.allocator();
    folder.path = try a.dupe(u8, path);

    var dir = Io.Dir.openDirAbsolute(io, path, .{ .iterate = true, .follow_symlinks = false }) catch return error.Unreadable;
    defer dir.close(io);
    var entries: std.ArrayList(Entry) = .empty;
    var it = dir.iterate();
    while (true) {
        const item = (it.next(io) catch break) orelse break;
        var entry: Entry = .{ .name = try a.dupe(u8, item.name), .is_dir = item.kind == .directory };
        switch (item.kind) {
            .directory => {},
            .sym_link => {
                entry.is_link = true;
                if (dir.statFile(io, item.name, .{ .follow_symlinks = true })) |st| {
                    entry.is_dir = st.kind == .directory;
                } else |_| {}
            },
            else => {},
        }
        if (dir.statFile(io, item.name, .{ .follow_symlinks = false })) |st| {
            if (!entry.is_dir) entry.size = st.size;
            entry.modified = st.mtime.toSeconds();
        } else |_| {}
        try entries.append(a, entry);
    }
    folder.entries = entries.items;
    std.mem.sort(Entry, folder.entries, {}, entryLessThan);
    return folder;
}

/// One pass of FindFirstFileExW: names, sizes, dates and attributes come
/// with the listing, so no file is opened. Opening each one, as a stat
/// does, takes seconds in folders with thousands of files.
fn listWindows(gpa: std.mem.Allocator, path: []const u8) ListError!Folder {
    var folder: Folder = .{ .arena = .init(gpa), .path = "", .entries = &.{} };
    errdefer folder.arena.deinit();
    const a = folder.arena.allocator();
    folder.path = try a.dupe(u8, path);

    const units = try gpa.alloc(u16, relocate.max_path_units + 1);
    defer gpa.free(units);
    var buf: relocate.PathBuf = .{ .units = units };
    // `\\?\` paths aren't tidied, so `C:\` + `\*` would not be found.
    var trimmed = path;
    while (trimmed.len > 0 and isSep(trimmed[trimmed.len - 1])) trimmed = trimmed[0 .. trimmed.len - 1];
    if (!buf.set(trimmed)) return error.Unreadable;
    var code: u32 = 0;
    var listing = relocate.Listing.open(&buf, &code) orelse return error.Unreadable;
    defer listing.close();

    const attr_directory: u32 = 0x10;
    const attr_reparse_point: u32 = 0x400;
    var entries: std.ArrayList(Entry) = .empty;
    while (listing.next() catch null) |item| {
        const name = std.unicode.wtf16LeToWtf8Alloc(a, item.name) catch return error.OutOfMemory;
        const is_dir = item.attributes & attr_directory != 0;
        try entries.append(a, .{
            .name = name,
            .is_dir = is_dir,
            .is_link = item.attributes & attr_reparse_point != 0,
            .size = if (is_dir) 0 else item.size,
            .modified = item.modified,
        });
    }
    folder.entries = entries.items;
    std.mem.sort(Entry, folder.entries, {}, entryLessThan);
    return folder;
}

/// Lists a folder on its own thread, so a slow drive (one waking up, or
/// on the network) never stops the window from drawing.
///
/// The owner either takes the result once `isDone`, or calls `abandon`
/// and forgets the job; whichever side finishes last frees it.
pub const ListJob = struct {
    gpa: std.mem.Allocator,
    io: Io,
    path: []u8,
    /// An item to put the cursor on once listed (owned; may be empty).
    focus_name: []u8,
    result: ListError!Folder = error.Unreadable,
    state: std.atomic.Value(State) = .init(.running),

    const State = enum(u8) { running, done, abandoned };

    /// Start listing `path`. Null if out of memory or no thread could start.
    pub fn start(gpa: std.mem.Allocator, io: Io, path: []const u8, focus_name: ?[]const u8) ?*ListJob {
        const job = gpa.create(ListJob) catch return null;
        const path_owned = gpa.dupe(u8, path) catch {
            gpa.destroy(job);
            return null;
        };
        const name_owned = gpa.dupe(u8, focus_name orelse "") catch {
            gpa.free(path_owned);
            gpa.destroy(job);
            return null;
        };
        job.* = .{ .gpa = gpa, .io = io, .path = path_owned, .focus_name = name_owned };
        const thread = std.Thread.spawn(.{}, run, .{job}) catch {
            job.free();
            return null;
        };
        thread.detach();
        return job;
    }

    fn run(self: *ListJob) void {
        self.result = list(self.gpa, self.io, self.path);
        if (self.state.cmpxchgStrong(.running, .done, .acq_rel, .acquire) != null) {
            // The owner moved on; the result is ours to throw away.
            self.free();
        }
    }

    pub fn isDone(self: *ListJob) bool {
        return self.state.load(.acquire) == .done;
    }

    /// Stop caring about the result. The job may no longer be used.
    pub fn abandon(self: *ListJob) void {
        if (self.state.cmpxchgStrong(.running, .abandoned, .acq_rel, .acquire) != null) {
            // Already done: nobody else will free it.
            self.free();
        }
    }

    /// Free the job, and the folder unless the owner took it with `take`.
    pub fn free(self: *ListJob) void {
        if (self.result) |*folder| folder.deinit() else |_| {}
        self.gpa.free(self.path);
        self.gpa.free(self.focus_name);
        self.gpa.destroy(self);
    }

    /// The listing, which the caller now owns. Call once `isDone`.
    pub fn take(self: *ListJob) ListError!Folder {
        const result = self.result;
        self.result = error.Unreadable;
        return result;
    }
};

test "a list job lists a folder off the calling thread" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    const job = ListJob.start(gpa, io, if (is_windows) "C:\\" else "/", "x") orelse return error.SkipZigTest;
    var spins: usize = 0;
    while (!job.isDone()) : (spins += 1) {
        if (spins > 10_000_000) return error.Timeout;
        std.atomic.spinLoopHint();
    }
    var folder = try job.take();
    defer folder.deinit();
    try std.testing.expectEqualStrings("x", job.focus_name);
    job.free();
    try std.testing.expect(folder.entries.len > 0);

    // Abandoning a finished job frees it.
    const other = ListJob.start(gpa, io, if (is_windows) "C:\\" else "/", null) orelse return error.SkipZigTest;
    while (!other.isDone()) std.atomic.spinLoopHint();
    other.abandon();
}

// --- searching subfolders ----------------------------------------------------

/// Finds the names that match a pattern (see `search.matches`) in a folder
/// and every folder under it, on its own thread, straight from the disk.
/// Links are listed but not followed, so a loop of links can't trap it.
///
/// Matches are published as they're found: `matches[0..found()]` may be
/// read at any time from the owning thread. Each match's name is its path
/// from the folder searched ("Photos/2024/beach.jpg").
///
/// As with `ListJob`, the owner either frees the job once `isDone`, or
/// calls `abandon` and forgets it; whichever side finishes last frees it.
pub const SearchJob = struct {
    gpa: std.mem.Allocator,
    io: Io,
    /// The folder searched, and the pattern (both owned).
    root: []u8,
    pattern: []u8,
    /// Room for every match; names live in `arena`, which only the worker
    /// adds to, so a name once published never moves.
    matches: []Entry,
    arena: std.heap.ArenaAllocator,
    count: std.atomic.Value(usize) = .init(0),
    /// Folders read so far, and folders that couldn't be read.
    folders: std.atomic.Value(u64) = .init(0),
    unreadable: std.atomic.Value(u64) = .init(0),
    /// Stopped at `max_matches`.
    capped: std.atomic.Value(bool) = .init(false),
    cancel: std.atomic.Value(bool) = .init(false),
    state: std.atomic.Value(State) = .init(.running),

    const State = enum(u8) { running, done, abandoned };

    /// More matches than anyone reads through; past it the search stops.
    pub const max_matches = 5000;

    /// Start searching `root` for `pattern`. Null if out of memory or no
    /// thread could start.
    pub fn start(gpa: std.mem.Allocator, io: Io, root: []const u8, pattern: []const u8) ?*SearchJob {
        return startCapped(gpa, io, root, pattern, max_matches);
    }

    fn startCapped(gpa: std.mem.Allocator, io: Io, root: []const u8, pattern: []const u8, cap: usize) ?*SearchJob {
        const job = gpa.create(SearchJob) catch return null;
        job.* = .{ .gpa = gpa, .io = io, .root = &.{}, .pattern = &.{}, .matches = &.{}, .arena = .init(gpa) };
        const ok = blk: {
            job.root = gpa.dupe(u8, root) catch break :blk false;
            job.pattern = gpa.dupe(u8, pattern) catch break :blk false;
            job.matches = gpa.alloc(Entry, cap) catch break :blk false;
            break :blk true;
        };
        if (!ok) {
            job.free();
            return null;
        }
        const thread = std.Thread.spawn(.{}, run, .{job}) catch {
            job.free();
            return null;
        };
        thread.detach();
        return job;
    }

    fn run(self: *SearchJob) void {
        self.walk();
        if (self.state.cmpxchgStrong(.running, .done, .acq_rel, .acquire) != null) {
            // The owner moved on; the results are ours to throw away.
            self.free();
        }
    }

    /// Depth first, with the folders still to read on a stack of paths
    /// from the root ("" is the root itself).
    fn walk(self: *SearchJob) void {
        const sep = sepFor(self.root);
        var stack: std.ArrayList([]u8) = .empty;
        defer {
            for (stack.items) |rel| self.gpa.free(rel);
            stack.deinit(self.gpa);
        }
        const first = self.gpa.dupe(u8, "") catch return;
        stack.append(self.gpa, first) catch {
            self.gpa.free(first);
            return;
        };
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        var rel_buf: [std.fs.max_path_bytes]u8 = undefined;
        var n = self.count.load(.monotonic);
        while (stack.pop()) |rel| {
            defer self.gpa.free(rel);
            if (self.cancel.load(.monotonic)) return;
            const path = if (rel.len == 0) self.root else (joinBuf(&path_buf, self.root, rel) orelse continue);
            var folder = list(self.gpa, self.io, path) catch |err| switch (err) {
                error.OutOfMemory => return,
                error.Unreadable => {
                    _ = self.unreadable.fetchAdd(1, .monotonic);
                    continue;
                },
            };
            defer folder.deinit();
            _ = self.folders.fetchAdd(1, .monotonic);
            const below = stack.items.len;
            for (folder.entries) |entry| {
                const sub = relPath(&rel_buf, rel, entry.name, sep) orelse continue;
                if (search.matches(self.pattern, entry.name)) {
                    if (n == self.matches.len) {
                        self.capped.store(true, .monotonic);
                        return;
                    }
                    var match = entry;
                    match.name = self.arena.allocator().dupe(u8, sub) catch return;
                    self.matches[n] = match;
                    n += 1;
                    // Release: the entry is written before it is counted.
                    self.count.store(n, .release);
                }
                if (entry.is_dir and !entry.is_link) {
                    const owned = self.gpa.dupe(u8, sub) catch return;
                    stack.append(self.gpa, owned) catch {
                        self.gpa.free(owned);
                        return;
                    };
                }
            }
            // Listings come sorted; turn this folder's subfolders round so
            // they're read in name order.
            std.mem.reverse([]u8, stack.items[below..]);
        }
    }

    /// How many of `matches` are ready to read.
    pub fn found(self: *const SearchJob) usize {
        return self.count.load(.acquire);
    }

    pub fn isDone(self: *SearchJob) bool {
        return self.state.load(.acquire) == .done;
    }

    /// Ask the search to stop soon. It then finishes as usual.
    pub fn stop(self: *SearchJob) void {
        self.cancel.store(true, .monotonic);
    }

    /// Stop caring about the results. The job may no longer be used.
    pub fn abandon(self: *SearchJob) void {
        self.stop();
        if (self.state.cmpxchgStrong(.running, .abandoned, .acq_rel, .acquire) != null) {
            // Already done: nobody else will free it.
            self.free();
        }
    }

    /// Free the job and its results.
    pub fn free(self: *SearchJob) void {
        self.arena.deinit();
        self.gpa.free(self.matches);
        self.gpa.free(self.pattern);
        self.gpa.free(self.root);
        self.gpa.destroy(self);
    }
};

/// `name` under `rel`, a path from a search's root ("" is the root).
fn relPath(buf: []u8, rel: []const u8, name: []const u8, sep: u8) ?[]const u8 {
    if (rel.len == 0) {
        if (name.len > buf.len) return null;
        @memcpy(buf[0..name.len], name);
        return buf[0..name.len];
    }
    return std.fmt.bufPrint(buf, "{s}{c}{s}", .{ rel, sep, name }) catch null;
}

/// The last part of a search result's path ("beach.jpg" for
/// "Photos/2024/beach.jpg").
pub fn baseName(path: []const u8) []const u8 {
    var i = path.len;
    while (i > 0 and !isSep(path[i - 1])) i -= 1;
    return path[i..];
}

/// The folder part of a search result's path, or "" at the top.
pub fn dirName(path: []const u8) []const u8 {
    const base = baseName(path);
    var end = path.len - base.len;
    while (end > 0 and isSep(path[end - 1])) end -= 1;
    return path[0..end];
}

test "the parts of a search result's path" {
    try std.testing.expectEqualStrings("beach.jpg", baseName("Photos/2024/beach.jpg"));
    try std.testing.expectEqualStrings("Photos/2024", dirName("Photos/2024/beach.jpg"));
    try std.testing.expectEqualStrings("beach.jpg", baseName("Photos\\beach.jpg"));
    try std.testing.expectEqualStrings("Photos", dirName("Photos\\beach.jpg"));
    try std.testing.expectEqualStrings("notes.txt", baseName("notes.txt"));
    try std.testing.expectEqualStrings("", dirName("notes.txt"));
}

fn waitFor(job: *SearchJob) !void {
    var spins: usize = 0;
    while (!job.isDone()) : (spins += 1) {
        if (spins > 1_000_000_000) return error.Timeout;
        std.atomic.spinLoopHint();
    }
}

test "searching subfolders finds names at every depth, without following links" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = tmp.dir;
    try dir.createDirPath(io, "tree/Photos/2024");
    try dir.createDirPath(io, "tree/Docs");
    try dir.writeFile(io, .{ .sub_path = "tree/report.txt", .data = "a" });
    try dir.writeFile(io, .{ .sub_path = "tree/Docs/Report draft.txt", .data = "bb" });
    try dir.writeFile(io, .{ .sub_path = "tree/Photos/2024/beach.jpg", .data = "ccc" });
    try dir.writeFile(io, .{ .sub_path = "tree/Photos/2024/old report.pdf", .data = "dddd" });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try dir.realPathFile(io, "tree", &path_buf);
    const abs = path_buf[0..abs_len];
    const sep: u8 = if (is_windows) '\\' else '/';

    const job = SearchJob.start(gpa, io, abs, "report") orelse return error.SkipZigTest;
    try waitFor(job);
    defer job.free();
    const found = job.matches[0..job.found()];
    try std.testing.expectEqual(@as(usize, 3), found.len);
    try std.testing.expectEqual(@as(u64, 4), job.folders.load(.monotonic));
    try std.testing.expect(!job.capped.load(.monotonic));
    var saw_deep = false;
    for (found) |entry| {
        try std.testing.expect(search.matches("report", baseName(entry.name)));
        if (std.mem.eql(u8, baseName(entry.name), "old report.pdf")) {
            saw_deep = true;
            var want_buf: [64]u8 = undefined;
            const want = try std.fmt.bufPrint(&want_buf, "Photos{c}2024{c}old report.pdf", .{ sep, sep });
            try std.testing.expectEqualStrings(want, entry.name);
            try std.testing.expectEqual(@as(u64, 4), entry.size);
        }
    }
    try std.testing.expect(saw_deep);

    // Folders match too, and a wildcard needs the whole name.
    const folders = SearchJob.start(gpa, io, abs, "20??") orelse return error.SkipZigTest;
    try waitFor(folders);
    defer folders.free();
    try std.testing.expectEqual(@as(usize, 1), folders.found());
    try std.testing.expect(folders.matches[0].is_dir);

    // A cap stops the search.
    const capped = SearchJob.startCapped(gpa, io, abs, "*", 2) orelse return error.SkipZigTest;
    try waitFor(capped);
    defer capped.free();
    try std.testing.expectEqual(@as(usize, 2), capped.found());
    try std.testing.expect(capped.capped.load(.monotonic));

    // A link to a folder is found but not searched inside.
    if (!is_windows) {
        dir.symLink(io, "Photos", "tree/Docs/photos-link", .{ .is_directory = true }) catch return;
        const linked = SearchJob.start(gpa, io, abs, "beach") orelse return error.SkipZigTest;
        try waitFor(linked);
        defer linked.free();
        try std.testing.expectEqual(@as(usize, 1), linked.found());
    }

    // Abandoning a finished job frees it.
    const other = SearchJob.start(gpa, io, abs, "x") orelse return error.SkipZigTest;
    try waitFor(other);
    other.abandon();
}

fn entryLessThan(_: void, x: Entry, y: Entry) bool {
    if (x.is_dir != y.is_dir) return x.is_dir;
    return std.ascii.lessThanIgnoreCase(x.name, y.name);
}

/// The column a folder's list is sorted by.
pub const SortKey = enum { name, size, modified };

pub const Sort = struct {
    key: SortKey = .name,
    descending: bool = false,

    /// The order after clicking `key`'s column: the same column turns the
    /// order round; another starts with names A to Z, and with sizes and
    /// dates largest and newest first.
    pub fn pick(self: Sort, key: SortKey) Sort {
        if (key == self.key) return .{ .key = key, .descending = !self.descending };
        return .{ .key = key, .descending = key != .name };
    }
};

/// Sort `entries` by `sort`, folders first whatever the order, and ties by
/// name. `marks`, when not empty, is one per entry and moves with it.
pub fn sortEntries(entries: []Entry, marks: []bool, sort: Sort) void {
    _ = sortFiltered(entries, marks, sort, "");
}

/// Sort as `sortEntries` does, but with the names that match `filter`
/// first (see `search.matches`: part of a name, or a pattern like
/// `*.iso`). Returns how many match, which is all of them for an empty
/// filter. Marks on the entries that don't match are cleared, so only
/// what is on show can be acted on.
pub fn sortFiltered(entries: []Entry, marks: []bool, sort: Sort, filter: []const u8) usize {
    std.debug.assert(marks.len == 0 or marks.len == entries.len);
    const Context = struct {
        entries: []Entry,
        marks: []bool,
        sort: Sort,
        filter: []const u8,

        pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
            const x = ctx.entries[a];
            const y = ctx.entries[b];
            if (ctx.filter.len > 0) {
                const x_shown = search.matches(ctx.filter, x.name);
                if (x_shown != search.matches(ctx.filter, y.name)) return x_shown;
            }
            return sortedBefore(x, y, ctx.sort);
        }

        pub fn swap(ctx: @This(), a: usize, b: usize) void {
            std.mem.swap(Entry, &ctx.entries[a], &ctx.entries[b]);
            if (ctx.marks.len > 0) std.mem.swap(bool, &ctx.marks[a], &ctx.marks[b]);
        }
    };
    std.mem.sortContext(0, entries.len, Context{ .entries = entries, .marks = marks, .sort = sort, .filter = filter });
    if (filter.len == 0) return entries.len;
    var shown: usize = 0;
    while (shown < entries.len and search.matches(filter, entries[shown].name)) shown += 1;
    if (marks.len > 0) @memset(marks[shown..], false);
    return shown;
}

fn sortedBefore(x: Entry, y: Entry, sort: Sort) bool {
    if (x.is_dir != y.is_dir) return x.is_dir;
    var order: std.math.Order = switch (sort.key) {
        .name => std.ascii.orderIgnoreCase(x.name, y.name),
        .size => std.math.order(x.size, y.size),
        .modified => std.math.order(x.modified, y.modified),
    };
    if (sort.descending) order = order.invert();
    if (order == .eq and sort.key != .name) order = std.ascii.orderIgnoreCase(x.name, y.name);
    return order == .lt;
}

test "sorting by size or date keeps folders first and marks with their entries" {
    var entries = [_]Entry{
        .{ .name = "small.txt", .is_dir = false, .size = 10, .modified = 300 },
        .{ .name = "Zeta", .is_dir = true, .modified = 100 },
        .{ .name = "big.iso", .is_dir = false, .size = 9000, .modified = 100 },
        .{ .name = "alpha", .is_dir = true, .modified = 200 },
        .{ .name = "also-10.txt", .is_dir = false, .size = 10, .modified = 200 },
    };
    var marks = [_]bool{ false, false, true, false, false };

    // Size, largest first: folders (no size) by name, then files.
    sortEntries(&entries, &marks, Sort.pick(.{}, .size));
    try std.testing.expectEqualStrings("alpha", entries[0].name);
    try std.testing.expectEqualStrings("Zeta", entries[1].name);
    try std.testing.expectEqualStrings("big.iso", entries[2].name);
    try std.testing.expect(marks[2]);
    // Equal sizes fall back to the name.
    try std.testing.expectEqualStrings("also-10.txt", entries[3].name);
    try std.testing.expectEqualStrings("small.txt", entries[4].name);

    // Date, oldest first.
    sortEntries(&entries, &marks, .{ .key = .modified, .descending = false });
    try std.testing.expectEqualStrings("Zeta", entries[0].name);
    try std.testing.expectEqualStrings("alpha", entries[1].name);
    try std.testing.expectEqualStrings("big.iso", entries[2].name);
    try std.testing.expect(marks[2]);
    try std.testing.expectEqualStrings("small.txt", entries[4].name);

    // Names Z to A, still folders first.
    sortEntries(&entries, &.{}, .{ .key = .name, .descending = true });
    try std.testing.expectEqualStrings("Zeta", entries[0].name);
    try std.testing.expectEqualStrings("small.txt", entries[2].name);
}

test "a filter puts the matches first, in order, and unmarks the rest" {
    var entries = [_]Entry{
        .{ .name = "notes.TXT", .is_dir = false, .size = 5 },
        .{ .name = "photos", .is_dir = true },
        .{ .name = "big.iso", .is_dir = false, .size = 9000 },
        .{ .name = "text", .is_dir = true },
        .{ .name = "a.txt", .is_dir = false, .size = 50 },
    };
    var marks = [_]bool{ true, true, true, false, false };

    // Part of a name, ignoring case: folders first, then by size.
    try std.testing.expectEqual(@as(usize, 3), sortFiltered(&entries, &marks, .{ .key = .size, .descending = true }, "X"));
    try std.testing.expectEqualStrings("text", entries[0].name);
    try std.testing.expectEqualStrings("a.txt", entries[1].name);
    try std.testing.expectEqualStrings("notes.TXT", entries[2].name);
    try std.testing.expect(!marks[0] and !marks[1] and marks[2]);
    // "photos" and "big.iso" are hidden, and no longer selected.
    try std.testing.expect(!marks[3] and !marks[4]);

    // A pattern must match the whole name.
    try std.testing.expectEqual(@as(usize, 2), sortFiltered(&entries, &marks, .{}, "*.txt"));
    try std.testing.expectEqualStrings("a.txt", entries[0].name);
    try std.testing.expectEqualStrings("notes.TXT", entries[1].name);
    try std.testing.expect(marks[1] and !marks[2]);

    // Nothing matches; then no filter shows everything again.
    try std.testing.expectEqual(@as(usize, 0), sortFiltered(&entries, &.{}, .{}, "zzz"));
    try std.testing.expectEqual(@as(usize, 5), sortFiltered(&entries, &.{}, .{}, ""));
    try std.testing.expectEqualStrings("photos", entries[0].name);
}

test "picking a column again turns its order round" {
    const by_name: Sort = .{};
    const by_size = by_name.pick(.size);
    try std.testing.expect(by_size.key == .size and by_size.descending);
    const by_size_up = by_size.pick(.size);
    try std.testing.expect(!by_size_up.descending);
    try std.testing.expect(!by_size_up.pick(.name).descending);
}

test "folders come first, then names in any case" {
    var entries = [_]Entry{
        .{ .name = "b.txt", .is_dir = false },
        .{ .name = "Zeta", .is_dir = true },
        .{ .name = "A.txt", .is_dir = false },
        .{ .name = "alpha", .is_dir = true },
    };
    std.mem.sort(Entry, &entries, {}, entryLessThan);
    try std.testing.expectEqualStrings("alpha", entries[0].name);
    try std.testing.expectEqualStrings("Zeta", entries[1].name);
    try std.testing.expectEqualStrings("A.txt", entries[2].name);
    try std.testing.expectEqualStrings("b.txt", entries[3].name);
}

// --- paths and names -------------------------------------------------------------

fn isSep(c: u8) bool {
    return c == '/' or c == '\\';
}

/// True for `/`, `C:`, and `C:\`.
pub fn isRoot(path: []const u8) bool {
    if (path.len == 1 and isSep(path[0])) return true;
    if (path.len >= 2 and path.len <= 3 and path[1] == ':') return path.len == 2 or isSep(path[2]);
    return false;
}

/// The folder holding `path`, or null at the top of a drive.
pub fn parent(path: []const u8) ?[]const u8 {
    if (isRoot(path)) return null;
    var end = path.len;
    while (end > 1 and isSep(path[end - 1])) end -= 1;
    const trimmed = path[0..end];
    var i = trimmed.len;
    while (i > 0) : (i -= 1) {
        if (!isSep(trimmed[i - 1])) continue;
        const cut = i - 1;
        if (cut == 0) return path[0..1]; // "/home" -> "/"
        if (cut == 2 and trimmed[1] == ':') return path[0..3]; // "C:\Users" -> "C:\"
        return trimmed[0..cut];
    }
    return null;
}

test "the folder above a path" {
    try std.testing.expectEqualStrings("C:\\Users", parent("C:\\Users\\me").?);
    try std.testing.expectEqualStrings("C:\\", parent("C:\\Users").?);
    try std.testing.expectEqualStrings("C:\\", parent("C:\\Users\\").?);
    try std.testing.expectEqualStrings("/", parent("/home").?);
    try std.testing.expectEqualStrings("/home", parent("/home/me").?);
    try std.testing.expect(parent("C:\\") == null);
    try std.testing.expect(parent("/") == null);
}

/// The separator `dir` already uses, or this system's.
fn sepFor(dir: []const u8) u8 {
    if (std.mem.indexOfScalar(u8, dir, '\\') != null) return '\\';
    if (std.mem.indexOfScalar(u8, dir, '/') != null) return '/';
    return std.fs.path.sep;
}

/// `dir` and `name` joined with one separator.
pub fn join(gpa: std.mem.Allocator, dir: []const u8, name: []const u8) error{OutOfMemory}![]u8 {
    if (dir.len > 0 and isSep(dir[dir.len - 1])) return std.fmt.allocPrint(gpa, "{s}{s}", .{ dir, name });
    return std.fmt.allocPrint(gpa, "{s}{c}{s}", .{ dir, sepFor(dir), name });
}

/// `join` into `buf`, without allocating. Null if it doesn't fit.
pub fn joinBuf(buf: []u8, dir: []const u8, name: []const u8) ?[]const u8 {
    if (dir.len > 0 and isSep(dir[dir.len - 1])) return std.fmt.bufPrint(buf, "{s}{s}", .{ dir, name }) catch null;
    return std.fmt.bufPrint(buf, "{s}{c}{s}", .{ dir, sepFor(dir), name }) catch null;
}

test "joining a folder and a name" {
    const gpa = std.testing.allocator;
    const cases = [_][3][]const u8{
        .{ "C:\\", "a.txt", "C:\\a.txt" },
        .{ "C:\\Users", "me", "C:\\Users\\me" },
        .{ "/", "home", "/home" },
        .{ "/home", "me", "/home/me" },
    };
    for (cases) |c| {
        const joined = try join(gpa, c[0], c[1]);
        defer gpa.free(joined);
        var buf: [64]u8 = undefined;
        try std.testing.expectEqualStrings(joined, joinBuf(&buf, c[0], c[1]).?);
        try std.testing.expectEqualStrings(c[2], joined);
    }
}

/// True when `path` is `folder` or somewhere inside it, so copying
/// `folder` to `path` would copy it into itself.
pub fn isInside(path: []const u8, folder: []const u8) bool {
    var end = folder.len;
    while (end > 0 and isSep(folder[end - 1]) and !isRoot(folder[0..end])) end -= 1;
    const f = folder[0..end];
    if (path.len < f.len or !namesEqual(path[0..f.len], f)) return false;
    if (path.len == f.len) return true;
    return isSep(path[f.len]) or (f.len > 0 and isSep(f[f.len - 1]));
}

test "a path inside a folder" {
    try std.testing.expect(isInside("C:\\Photos\\2024", "C:\\Photos"));
    // Windows ignores case in names.
    try std.testing.expectEqual(is_windows, isInside("C:\\photos", "C:\\Photos"));
    try std.testing.expect(isInside("C:\\Photos", "C:\\Photos\\"));
    try std.testing.expect(!isInside("C:\\Photos2", "C:\\Photos"));
    try std.testing.expect(!isInside("D:\\Photos", "C:\\Photos"));
    try std.testing.expect(isInside("/home/me", "/"));
}

/// Names compare without case on Windows, as its file systems do.
pub fn namesEqual(a: []const u8, b: []const u8) bool {
    return if (is_windows) std.ascii.eqlIgnoreCase(a, b) else std.mem.eql(u8, a, b);
}

/// `name` with ` (n)` added before its extension: `report (2).txt`.
/// Folders, and names starting with a dot, get it at the end.
pub fn numberedName(buf: []u8, name: []const u8, is_dir: bool, n: usize) ?[]const u8 {
    const dot = if (is_dir) null else std.mem.lastIndexOfScalar(u8, name, '.');
    const split = if (dot) |d| (if (d == 0) name.len else d) else name.len;
    return std.fmt.bufPrint(buf, "{s} ({d}){s}", .{ name[0..split], n, name[split..] }) catch null;
}

test "numbered names for Keep both" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("report (2).txt", numberedName(&buf, "report.txt", false, 2).?);
    try std.testing.expectEqualStrings("archive.tar (3).gz", numberedName(&buf, "archive.tar.gz", false, 3).?);
    try std.testing.expectEqualStrings(".gitignore (2)", numberedName(&buf, ".gitignore", false, 2).?);
    try std.testing.expectEqualStrings("v1.2 (2)", numberedName(&buf, "v1.2", true, 2).?);
    try std.testing.expectEqualStrings("Notes (2)", numberedName(&buf, "Notes", false, 2).?);
}

/// Why a typed name can't be used, or null if it can.
pub fn nameProblem(name: []const u8) ?[]const u8 {
    if (name.len == 0) return "Type a name.";
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return "That name is reserved.";
    if (name.len > 255) return "The name is too long.";
    for (name) |c| {
        if (c < 0x20 or std.mem.indexOfScalar(u8, "\\/:*?\"<>|", c) != null) return "A name can't contain \\ / : * ? \" < > |";
    }
    if (name[name.len - 1] == ' ' or name[name.len - 1] == '.') return "A name can't end with a space or a dot.";
    const stem = name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len];
    const reserved = [_][]const u8{ "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9" };
    for (reserved) |r| {
        if (std.ascii.eqlIgnoreCase(stem, r)) return "Windows keeps that name for itself.";
    }
    return null;
}

test "names that can't be used" {
    try std.testing.expect(nameProblem("Report 2024.docx") == null);
    try std.testing.expect(nameProblem(".gitignore") == null);
    try std.testing.expect(nameProblem("") != null);
    try std.testing.expect(nameProblem("..") != null);
    try std.testing.expect(nameProblem("a/b") != null);
    try std.testing.expect(nameProblem("what?") != null);
    try std.testing.expect(nameProblem("trailing.") != null);
    try std.testing.expect(nameProblem("trailing ") != null);
    try std.testing.expect(nameProblem("con") != null);
    try std.testing.expect(nameProblem("Com1.txt") != null);
    try std.testing.expect(nameProblem("console") == null);
}

/// Whether something exists at `path`.
pub fn exists(io: Io, path: []const u8) bool {
    if (Io.Dir.cwd().access(io, path, .{})) |_| return true else |_| return false;
}

pub const ChangeError = error{ OutOfMemory, BadName, Exists, Failed };

/// Rename the item `old_name` in `dir` to `new_name`.
pub fn rename(gpa: std.mem.Allocator, io: Io, dir: []const u8, old_name: []const u8, new_name: []const u8) ChangeError!void {
    if (nameProblem(new_name) != null) return error.BadName;
    if (std.mem.eql(u8, old_name, new_name)) return;
    const from = try join(gpa, dir, old_name);
    defer gpa.free(from);
    const to = try join(gpa, dir, new_name);
    defer gpa.free(to);
    // A change of case only is the same item on Windows, so it "exists".
    if (!namesEqual(old_name, new_name) and exists(io, to)) return error.Exists;
    const cwd = Io.Dir.cwd();
    Io.Dir.rename(cwd, from, cwd, to, io) catch return error.Failed;
}

/// Make a folder called `name` in `dir`.
pub fn makeFolder(gpa: std.mem.Allocator, io: Io, dir: []const u8, name: []const u8) ChangeError!void {
    if (nameProblem(name) != null) return error.BadName;
    const path = try join(gpa, dir, name);
    defer gpa.free(path);
    if (exists(io, path)) return error.Exists;
    Io.Dir.cwd().createDirPath(io, path) catch return error.Failed;
}

/// `base`, or `base (2)`, `base (3)` and so on: the first name not in `dir`.
pub fn freeName(gpa: std.mem.Allocator, io: Io, buf: []u8, dir: []const u8, base: []const u8, is_dir: bool) ?[]const u8 {
    var n: usize = 1;
    while (n < 1000) : (n += 1) {
        const name = if (n == 1) base else numberedName(buf, base, is_dir, n) orelse return null;
        const path = join(gpa, dir, name) catch return null;
        defer gpa.free(path);
        if (!exists(io, path)) return name;
    }
    return null;
}

// --- delete -----------------------------------------------------------------------

/// Moves items to the Recycle Bin (the Trash elsewhere) on its own thread.
pub const RecycleJob = struct {
    gpa: std.mem.Allocator,
    io: Io,
    arena: std.heap.ArenaAllocator,
    paths: []const []const u8,
    owner: ?*anyopaque,
    local_seconds: i64,
    thread: std.Thread = undefined,
    done: std.atomic.Value(bool) = .init(false),
    recycled: u32 = 0,
    cancelled: bool = false,
    failed: u32 = 0,
    first_code: u32 = 0,
    /// Whether this system has a Recycle Bin or Trash at all.
    unsupported: bool = false,

    pub fn run(self: *RecycleJob) void {
        defer self.done.store(true, .release);
        for (self.paths) |path| {
            switch (shell.moveToRecycleBin(self.gpa, self.io, path, self.owner, self.local_seconds)) {
                .recycled => self.recycled += 1,
                .cancelled => {
                    self.cancelled = true;
                    return;
                },
                .partial => |code| self.fail(code),
                .failed => |code| self.fail(code),
                .unsupported => {
                    self.unsupported = true;
                    return;
                },
            }
        }
    }

    fn fail(self: *RecycleJob, code: u32) void {
        if (self.failed == 0) self.first_code = code;
        self.failed += 1;
    }

    pub fn deinit(self: *RecycleJob) void {
        self.arena.deinit();
    }
};

// --- copy and move ------------------------------------------------------------------

pub const Op = enum { copy, move };

/// What to do when an item's name is already taken where it goes.
pub const Resolution = enum {
    /// The name is free.
    none,
    /// The name is taken, and the user hasn't answered yet.
    ask,
    /// Overwrite files; merge folders into the one already there.
    replace,
    /// Add a number to the name.
    keep_both,
    skip,
};

pub const Item = struct {
    source: []const u8,
    name: []const u8,
    is_dir: bool,
    is_link: bool,
    /// Bytes, from the listing for a file; counted before starting for a
    /// folder.
    bytes: u64 = 0,
    resolution: Resolution = .none,
};

pub const Phase = enum(u8) { counting, working };

/// Copies or moves items into one folder on its own thread. The UI reads
/// the progress fields while it runs and the totals once `done` is set.
pub const Transfer = struct {
    gpa: std.mem.Allocator,
    io: Io,
    op: Op,
    items: []Item,
    destination: []const u8,
    thread: std.Thread = undefined,

    phase: std.atomic.Value(u8) = .init(@intFromEnum(Phase.counting)),
    expected_bytes: std.atomic.Value(u64) = .init(0),
    expected_files: std.atomic.Value(u64) = .init(0),
    bytes_done: std.atomic.Value(u64) = .init(0),
    current_bytes: std.atomic.Value(u64) = .init(0),
    files_done: std.atomic.Value(u64) = .init(0),
    /// The item being worked on, for the progress dialog.
    current_item: std.atomic.Value(usize) = .init(0),
    /// Set to 1 to cancel; Windows reads it during each file.
    cancel: i32 = 0,
    done: std.atomic.Value(bool) = .init(false),

    /// Items finished, skipped by choice, and with at least one failure.
    finished: u32 = 0,
    skipped: u32 = 0,
    failed: u32 = 0,
    /// Links inside folders, which aren't copied.
    links_skipped: u32 = 0,
    /// Files a move copied but couldn't delete from where they were.
    leftovers: u64 = 0,
    cancelled: bool = false,
    /// The first Win32 error, and the item it happened on.
    first_code: u32 = 0,
    first_failed: usize = 0,

    pub fn requestCancel(self: *Transfer) void {
        @atomicStore(i32, &self.cancel, 1, .release);
    }

    pub fn isCancelled(self: *Transfer) bool {
        return @atomicLoad(i32, &self.cancel, .acquire) != 0;
    }

    pub fn currentPhase(self: *const Transfer) Phase {
        return @enumFromInt(self.phase.load(.acquire));
    }

    pub fn progressBytes(self: *const Transfer) u64 {
        return self.bytes_done.load(.acquire) + self.current_bytes.load(.acquire);
    }

    pub fn run(self: *Transfer) void {
        defer self.done.store(true, .release);
        if (is_windows) windows.run(self) else unix.run(self);
    }

    fn fail(self: *Transfer, index: usize, code: u32) void {
        if (self.failed == 0) {
            self.first_code = code;
            self.first_failed = index;
        }
        self.failed += 1;
    }
};

/// What an error code means, after a copy or move. Codes are Win32's;
/// on Linux and macOS, errors are given the matching Win32 code.
pub fn describeError(code: u32) []const u8 {
    return switch (code) {
        8 => "there wasn't enough memory",
        17 => "it can't be moved to another drive this way",
        19 => "the drive is read-only",
        else => if (!is_windows and code == unix.unknown_code) "the system reported an error" else relocate.describeError(code),
    };
}

/// Copy and move on Linux and macOS. Files are copied in chunks, so the
/// progress bar moves and Cancel stops mid-file. Links are copied as links,
/// never followed.
const unix = struct {
    const chunk_len = 1 << 20;
    /// Not a Win32 code: an error with no closer match.
    const unknown_code: u32 = 0xFFFF_0001;

    /// The Win32 code nearest to `err`, for `describeError`.
    fn codeOf(err: anyerror) u32 {
        return switch (err) {
            error.FileNotFound, error.NotDir => 2,
            error.AccessDenied, error.PermissionDenied, error.FileBusy, error.IsDir => 5,
            error.NoSpaceLeft, error.DiskQuota => 112,
            error.PathAlreadyExists, error.DirNotEmpty => 80,
            error.NameTooLong => 206,
            error.ReadOnlyFileSystem => 19,
            error.OutOfMemory, error.SystemResources => 8,
            error.InputOutput, error.HardwareFailure => 23,
            error.CrossDevice => 17,
            else => unknown_code,
        };
    }

    fn run(t: *Transfer) void {
        const buf = t.gpa.alloc(u8, chunk_len) catch {
            t.fail(0, 8);
            return;
        };
        defer t.gpa.free(buf);

        // Count first, for the progress bar.
        for (t.items) |*item| {
            if (item.resolution == .skip) continue;
            if (item.is_dir and !item.is_link) {
                var files: u64 = 0;
                var bytes: u64 = 0;
                count(t, item.source, &files, &bytes);
                item.bytes = bytes;
                _ = t.expected_files.fetchAdd(files, .acq_rel);
            } else {
                _ = t.expected_files.fetchAdd(1, .acq_rel);
            }
            _ = t.expected_bytes.fetchAdd(item.bytes, .acq_rel);
            if (t.isCancelled()) break;
        }
        t.phase.store(@intFromEnum(Phase.working), .release);

        const cwd = Io.Dir.cwd();
        var name_buf: [512]u8 = undefined;
        for (t.items, 0..) |item, index| {
            if (t.isCancelled()) {
                t.cancelled = true;
                return;
            }
            t.current_item.store(index, .release);
            if (item.resolution == .skip) {
                t.skipped += 1;
                continue;
            }
            const name = if (item.resolution == .keep_both)
                freeName(t.gpa, t.io, &name_buf, t.destination, item.name, item.is_dir) orelse {
                    t.fail(index, 206);
                    continue;
                }
            else
                item.name;
            const target = join(t.gpa, t.destination, name) catch {
                t.fail(index, 8);
                continue;
            };
            defer t.gpa.free(target);
            const replace = item.resolution == .replace;
            const failures_before = t.failed;
            if (t.op == .move and moveInPlace(t, item, target, replace)) {
                t.finished += 1;
                continue;
            }
            const ok = if (item.is_link)
                copyLink(t, index, item.source, target, replace)
            else if (item.is_dir)
                copyFolder(t, index, item.source, target, replace, buf)
            else
                copyFile(t, index, item.source, target, replace, buf);
            if (t.isCancelled()) {
                t.cancelled = true;
                return;
            }
            if (!ok or t.failed != failures_before) continue;
            if (t.op == .move) {
                if (item.is_dir and !item.is_link) {
                    cwd.deleteTree(t.io, item.source) catch {
                        t.leftovers += 1;
                    };
                } else {
                    cwd.deleteFile(t.io, item.source) catch {
                        t.leftovers += 1;
                    };
                }
            }
            t.finished += 1;
        }
    }

    /// Add up the files and bytes in a folder, not following links.
    fn count(t: *Transfer, path: []const u8, files: *u64, bytes: *u64) void {
        var dir = Io.Dir.openDirAbsolute(t.io, path, .{ .iterate = true, .follow_symlinks = false }) catch return;
        defer dir.close(t.io);
        var it = dir.iterate();
        while (true) {
            if (t.isCancelled()) return;
            const entry = (it.next(t.io) catch return) orelse return;
            switch (entry.kind) {
                .directory => {
                    const inner = join(t.gpa, path, entry.name) catch continue;
                    defer t.gpa.free(inner);
                    count(t, inner, files, bytes);
                },
                .file => {
                    files.* += 1;
                    if (dir.statFile(t.io, entry.name, .{ .follow_symlinks = false })) |st| bytes.* += st.size else |_| {}
                },
                .sym_link => files.* += 1,
                else => {},
            }
        }
    }

    /// A move on the same drive is a rename. Returns false to copy instead:
    /// across drives, or a folder that merges into one already there.
    fn moveInPlace(t: *Transfer, item: Item, target: []const u8, replace: bool) bool {
        // A rename replaces a file silently, so only when asked to.
        if (!replace and exists(t.io, target)) return false;
        if (replace and item.is_dir and !item.is_link and exists(t.io, target)) return false;
        const cwd = Io.Dir.cwd();
        Io.Dir.rename(cwd, item.source, cwd, target, t.io) catch return false;
        _ = t.files_done.fetchAdd(1, .acq_rel);
        _ = t.bytes_done.fetchAdd(item.bytes, .acq_rel);
        return true;
    }

    /// Copy the file at `from` to `to`, keeping its permissions and date.
    fn copyFile(t: *Transfer, index: usize, from: []const u8, to: []const u8, replace: bool, buf: []u8) bool {
        const cwd = Io.Dir.cwd();
        t.current_bytes.store(0, .release);
        const source = cwd.openFile(t.io, from, .{}) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        defer source.close(t.io);
        const st = source.stat(t.io) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        // Replacing: remove the old file first, so a read-only one goes too.
        if (replace) cwd.deleteFile(t.io, to) catch {};
        const dest = cwd.createFile(t.io, to, .{ .exclusive = true, .permissions = st.permissions }) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        var copied: u64 = 0;
        const result: anyerror!void = while (true) {
            if (t.isCancelled()) break error.Canceled;
            const n = source.readStreaming(t.io, &.{buf}) catch |err| switch (err) {
                error.EndOfStream => break {},
                else => break err,
            };
            if (n == 0) break {};
            dest.writeStreamingAll(t.io, buf[0..n]) catch |err| break err;
            copied += n;
            t.current_bytes.store(copied, .release);
        };
        if (result) |_| {
            dest.setTimestamps(t.io, .{ .modify_timestamp = .{ .new = st.mtime } }) catch {};
        } else |_| {}
        dest.close(t.io);
        t.current_bytes.store(0, .release);
        result catch |err| {
            // Don't leave half a file behind.
            cwd.deleteFile(t.io, to) catch {};
            if (err != error.Canceled) t.fail(index, codeOf(err));
            return false;
        };
        _ = t.bytes_done.fetchAdd(copied, .acq_rel);
        _ = t.files_done.fetchAdd(1, .acq_rel);
        return true;
    }

    /// Make a link at `to` that points where the link at `from` does.
    fn copyLink(t: *Transfer, index: usize, from: []const u8, to: []const u8, replace: bool) bool {
        const cwd = Io.Dir.cwd();
        var target_buf: [std.fs.max_path_bytes]u8 = undefined;
        const len = cwd.readLink(t.io, from, &target_buf) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        if (replace) cwd.deleteFile(t.io, to) catch {};
        cwd.symLink(t.io, target_buf[0..len], to, .{}) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        _ = t.files_done.fetchAdd(1, .acq_rel);
        return true;
    }

    /// Copy the folder at `from` to `to`, merging into a folder already
    /// there. Carries on past files that fail, counting them.
    fn copyFolder(t: *Transfer, index: usize, from: []const u8, to: []const u8, replace: bool, buf: []u8) bool {
        const cwd = Io.Dir.cwd();
        const permissions: Io.File.Permissions = if (cwd.statFile(t.io, from, .{ .follow_symlinks = false })) |st| st.permissions else |_| .default_dir;
        cwd.createDir(t.io, to, permissions) catch |err| {
            if (!(replace and err == error.PathAlreadyExists)) {
                t.fail(index, codeOf(err));
                return false;
            }
        };
        var dir = Io.Dir.openDirAbsolute(t.io, from, .{ .iterate = true, .follow_symlinks = false }) catch |err| {
            t.fail(index, codeOf(err));
            return false;
        };
        defer dir.close(t.io);
        var it = dir.iterate();
        while (true) {
            if (t.isCancelled()) return false;
            const entry = (it.next(t.io) catch |err| {
                t.fail(index, codeOf(err));
                return false;
            }) orelse break;
            const inner_from = join(t.gpa, from, entry.name) catch {
                t.fail(index, 8);
                continue;
            };
            defer t.gpa.free(inner_from);
            const inner_to = join(t.gpa, to, entry.name) catch {
                t.fail(index, 8);
                continue;
            };
            defer t.gpa.free(inner_to);
            switch (entry.kind) {
                .directory => _ = copyFolder(t, index, inner_from, inner_to, replace, buf),
                .file => _ = copyFile(t, index, inner_from, inner_to, replace, buf),
                .sym_link => _ = copyLink(t, index, inner_from, inner_to, replace),
                // Pipes, sockets and devices aren't files to copy.
                else => {},
            }
        }
        return true;
    }
};

const windows = struct {
    const w = struct {
        const attr_readonly: u32 = 0x1;
        const attr_directory: u32 = 0x10;
        const attr_normal: u32 = 0x80;
        const attr_reparse_point: u32 = 0x400;
        const invalid_attributes: u32 = 0xFFFFFFFF;
        const copy_file_fail_if_exists: u32 = 0x1;
        const movefile_replace_existing: u32 = 0x1;
        const error_not_same_device: u32 = 17;
        const error_already_exists: u32 = 183;
        const error_request_aborted: u32 = 1235;
        const cancelled_code: u32 = 1223;

        extern "kernel32" fn GetLastError() callconv(.winapi) u32;
        extern "kernel32" fn GetFileAttributesW(path: [*:0]const u16) callconv(.winapi) u32;
        extern "kernel32" fn SetFileAttributesW(path: [*:0]const u16, attributes: u32) callconv(.winapi) i32;
        extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, security: ?*anyopaque) callconv(.winapi) i32;
        extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;
        extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
        extern "kernel32" fn CopyFileExW(
            from: [*:0]const u16,
            to: [*:0]const u16,
            progress: ?*const fn (i64, i64, i64, i64, u32, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.winapi) u32,
            data: ?*anyopaque,
            cancel: ?*i32,
            flags: u32,
        ) callconv(.winapi) i32;
    };

    fn run(t: *Transfer) void {
        const units = t.gpa.alloc(u16, (relocate.max_path_units + 1) * 2) catch {
            t.fail(0, 8);
            return;
        };
        defer t.gpa.free(units);
        var from: relocate.PathBuf = .{ .units = units[0 .. relocate.max_path_units + 1] };
        var to: relocate.PathBuf = .{ .units = units[relocate.max_path_units + 1 ..] };

        // Count first, for the progress bar.
        for (t.items) |*item| {
            if (item.resolution == .skip) continue;
            if (item.is_dir and !item.is_link and from.set(item.source)) {
                var count: relocate.Count = .{};
                count.walk(&from) catch {};
                item.bytes = count.bytes;
                _ = t.expected_files.fetchAdd(count.files, .acq_rel);
            } else {
                _ = t.expected_files.fetchAdd(1, .acq_rel);
            }
            _ = t.expected_bytes.fetchAdd(item.bytes, .acq_rel);
            if (t.isCancelled()) break;
        }
        t.phase.store(@intFromEnum(Phase.working), .release);

        var name_buf: [512]u8 = undefined;
        for (t.items, 0..) |item, index| {
            if (t.isCancelled()) {
                t.cancelled = true;
                return;
            }
            t.current_item.store(index, .release);
            if (item.resolution == .skip) {
                t.skipped += 1;
                continue;
            }
            const name = if (item.resolution == .keep_both)
                freeName(t.gpa, t.io, &name_buf, t.destination, item.name, item.is_dir) orelse {
                    t.fail(index, 206);
                    continue;
                }
            else
                item.name;
            const target = join(t.gpa, t.destination, name) catch {
                t.fail(index, 8);
                continue;
            };
            defer t.gpa.free(target);
            if (!from.set(item.source) or !to.set(target)) {
                t.fail(index, 206);
                continue;
            }
            const replace = item.resolution == .replace;
            const failures_before = t.failed;
            if (t.op == .move and moveInPlace(t, &from, &to, item, replace)) {
                t.finished += 1;
                continue;
            }
            if (item.is_link) {
                // A link to a folder can't be copied safely.
                t.fail(index, 4390);
                continue;
            }
            const ok = if (item.is_dir) copyFolder(t, index, &from, &to, replace) else copyFile(t, index, &from, &to, replace);
            if (t.isCancelled()) {
                t.cancelled = true;
                return;
            }
            if (!ok or t.failed != failures_before) continue;
            if (t.op == .move) {
                if (item.is_dir) {
                    var remover: relocate.Remover = .{};
                    remover.removeTree(&from);
                    t.leftovers += remover.failures;
                } else {
                    _ = w.SetFileAttributesW(from.z(), w.attr_normal);
                    if (w.DeleteFileW(from.z()) == 0) t.leftovers += 1;
                }
            }
            t.finished += 1;
        }
    }

    /// A move on the same drive is a rename. Returns false to copy instead:
    /// across drives, or a folder that merges into one already there.
    fn moveInPlace(t: *Transfer, from: *relocate.PathBuf, to: *relocate.PathBuf, item: Item, replace: bool) bool {
        const flags: u32 = if (replace and !item.is_dir) w.movefile_replace_existing else 0;
        if (replace and !item.is_dir) clearReadOnly(to);
        if (w.MoveFileExW(from.z(), to.z(), flags) != 0) {
            _ = t.files_done.fetchAdd(1, .acq_rel);
            _ = t.bytes_done.fetchAdd(item.bytes, .acq_rel);
            return true;
        }
        return false;
    }

    fn clearReadOnly(path: *relocate.PathBuf) void {
        const attributes = w.GetFileAttributesW(path.z());
        if (attributes != w.invalid_attributes and attributes & w.attr_readonly != 0) {
            _ = w.SetFileAttributesW(path.z(), attributes & ~w.attr_readonly);
        }
    }

    fn copyFile(t: *Transfer, index: usize, from: *relocate.PathBuf, to: *relocate.PathBuf, replace: bool) bool {
        if (replace) clearReadOnly(to);
        t.current_bytes.store(0, .release);
        const flags: u32 = if (replace) 0 else w.copy_file_fail_if_exists;
        if (w.CopyFileExW(from.z(), to.z(), progress, t, &t.cancel, flags) == 0) {
            const code = w.GetLastError();
            t.current_bytes.store(0, .release);
            if (code == w.error_request_aborted or t.isCancelled()) return false;
            t.fail(index, code);
            return false;
        }
        const done = t.current_bytes.swap(0, .acq_rel);
        _ = t.bytes_done.fetchAdd(done, .acq_rel);
        _ = t.files_done.fetchAdd(1, .acq_rel);
        return true;
    }

    /// Copy the folder at `from` to `to`, merging into a folder already
    /// there. Carries on past files that fail, counting them.
    fn copyFolder(t: *Transfer, index: usize, from: *relocate.PathBuf, to: *relocate.PathBuf, replace: bool) bool {
        if (w.CreateDirectoryW(to.z(), null) == 0) {
            const code = w.GetLastError();
            if (!(replace and code == w.error_already_exists)) {
                t.fail(index, code);
                return false;
            }
        }
        var code: u32 = 0;
        var listing = relocate.Listing.open(from, &code) orelse {
            t.fail(index, code);
            return false;
        };
        defer listing.close();
        while (listing.next() catch {
            t.fail(index, listing.code);
            return false;
        }) |entry| {
            if (t.isCancelled()) return false;
            const from_len = from.len;
            const to_len = to.len;
            defer {
                from.truncate(from_len);
                to.truncate(to_len);
            }
            if (!from.push(entry.name) or !to.push(entry.name)) {
                t.fail(index, 206);
                continue;
            }
            const is_dir = entry.attributes & w.attr_directory != 0;
            if (is_dir and entry.attributes & w.attr_reparse_point != 0) {
                t.links_skipped += 1;
                continue;
            }
            if (is_dir) {
                _ = copyFolder(t, index, from, to, replace);
            } else {
                _ = copyFile(t, index, from, to, replace);
            }
        }
        return true;
    }

    fn progress(
        _: i64,
        transferred: i64,
        _: i64,
        _: i64,
        _: u32,
        _: u32,
        _: ?*anyopaque,
        _: ?*anyopaque,
        data: ?*anyopaque,
    ) callconv(.winapi) u32 {
        const t: *Transfer = @ptrCast(@alignCast(data orelse return 0));
        t.current_bytes.store(@intCast(@max(0, transferred)), .release);
        return 0; // PROGRESS_CONTINUE
    }
};

test "list, rename and make a folder on disk" {
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    const base = "ztmp_filemgr_test";
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var cwd = tmp.dir;
    cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/Photos");
    defer cwd.deleteTree(io, base) catch {};
    try cwd.writeFile(io, .{ .sub_path = base ++ "/notes.txt", .data = "hello" });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const abs = path_buf[0..abs_len];

    var folder = try list(gpa, io, abs);
    try std.testing.expectEqual(@as(usize, 2), folder.entries.len);
    try std.testing.expectEqualStrings("Photos", folder.entries[0].name);
    try std.testing.expect(folder.entries[0].is_dir);
    try std.testing.expectEqualStrings("notes.txt", folder.entries[1].name);
    try std.testing.expectEqual(@as(u64, 5), folder.entries[1].size);
    folder.deinit();

    try rename(gpa, io, abs, "notes.txt", "todo.txt");
    try std.testing.expectError(error.Exists, rename(gpa, io, abs, "todo.txt", "Photos"));
    try std.testing.expectError(error.BadName, rename(gpa, io, abs, "todo.txt", "a/b"));

    try makeFolder(gpa, io, abs, "New folder");
    try std.testing.expectError(error.Exists, makeFolder(gpa, io, abs, "New folder"));
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("New folder (2)", freeName(gpa, io, &buf, abs, "New folder", true).?);

    folder = try list(gpa, io, abs);
    defer folder.deinit();
    try std.testing.expectEqual(@as(usize, 3), folder.entries.len);
    try std.testing.expectEqualStrings("New folder", folder.entries[0].name);
    try std.testing.expectEqualStrings("todo.txt", folder.entries[2].name);
}

test "copy and move on disk" {
    if (!transfer_supported or is_windows) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "from/photos/2025");
    try tmp.dir.createDirPath(io, "to");
    try tmp.dir.writeFile(io, .{ .sub_path = "from/notes.txt", .data = "hello" });
    try tmp.dir.writeFile(io, .{ .sub_path = "from/photos/a.jpg", .data = "12345678" });
    try tmp.dir.writeFile(io, .{ .sub_path = "from/photos/2025/b.jpg", .data = "123" });
    try tmp.dir.symLink(io, "a.jpg", "from/photos/latest.jpg", .{});
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);
    const from = try std.fs.path.join(gpa, &.{ root, "from" });
    defer gpa.free(from);
    const to = try std.fs.path.join(gpa, &.{ root, "to" });
    defer gpa.free(to);
    const notes = try std.fs.path.join(gpa, &.{ from, "notes.txt" });
    defer gpa.free(notes);
    const photos = try std.fs.path.join(gpa, &.{ from, "photos" });
    defer gpa.free(photos);

    // Copy a file and a folder.
    var items = [_]Item{
        .{ .source = notes, .name = "notes.txt", .is_dir = false, .is_link = false, .bytes = 5 },
        .{ .source = photos, .name = "photos", .is_dir = true, .is_link = false },
    };
    var copy: Transfer = .{ .gpa = gpa, .io = io, .op = .copy, .items = &items, .destination = to };
    copy.run();
    try std.testing.expectEqual(@as(u32, 2), copy.finished);
    try std.testing.expectEqual(@as(u32, 0), copy.failed);
    try std.testing.expectEqual(@as(u64, 16), copy.expected_bytes.load(.acquire));
    try std.testing.expectEqual(@as(u64, 4), copy.files_done.load(.acquire));
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("hello", try tmp.dir.readFile(io, "to/notes.txt", &buf));
    try std.testing.expectEqualStrings("123", try tmp.dir.readFile(io, "to/photos/2025/b.jpg", &buf));
    // The link is copied as a link.
    try std.testing.expectEqualStrings("a.jpg", buf[0..try tmp.dir.readLink(io, "to/photos/latest.jpg", &buf)]);
    // The originals are still there.
    try tmp.dir.access(io, "from/photos/a.jpg", .{});

    // Copy the file again, keeping both, then move it over the copy.
    items[0].resolution = .keep_both;
    var again: Transfer = .{ .gpa = gpa, .io = io, .op = .copy, .items = items[0..1], .destination = to };
    again.run();
    try std.testing.expectEqualStrings("hello", try tmp.dir.readFile(io, "to/notes (2).txt", &buf));
    try tmp.dir.writeFile(io, .{ .sub_path = "from/notes.txt", .data = "changed" });
    items[0].resolution = .replace;
    var move: Transfer = .{ .gpa = gpa, .io = io, .op = .move, .items = items[0..1], .destination = to };
    move.run();
    try std.testing.expectEqual(@as(u32, 1), move.finished);
    try std.testing.expectEqualStrings("changed", try tmp.dir.readFile(io, "to/notes.txt", &buf));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "from/notes.txt", .{}));

    // Moving a folder onto one already there merges them.
    try tmp.dir.writeFile(io, .{ .sub_path = "from/photos/c.jpg", .data = "c" });
    items[1].resolution = .replace;
    var merge: Transfer = .{ .gpa = gpa, .io = io, .op = .move, .items = items[1..2], .destination = to };
    merge.run();
    try std.testing.expectEqual(@as(u32, 0), merge.failed);
    try std.testing.expectEqual(@as(u64, 0), merge.leftovers);
    try std.testing.expectEqualStrings("c", try tmp.dir.readFile(io, "to/photos/c.jpg", &buf));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "from/photos", .{}));
}
