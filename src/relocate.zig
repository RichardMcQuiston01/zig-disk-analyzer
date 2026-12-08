//! Move a folder to another drive and leave a directory junction in its
//! place, so apps and Windows still find it at the old path. Windows only.
//!
//! The steps, in an order that never leaves the files only half there:
//!   1. Rename the folder to `<name>.dm-moving`. This fails at once if an
//!      app has it open or Windows wants administrator rights, before any
//!      time is spent copying. It also stops anything writing to it.
//!   2. Copy that folder to `<drive>\Moved Apps\<name>`.
//!   3. Check the copy has the same number of files and bytes.
//!   4. Make a junction at the old path that points to the copy.
//!   5. Delete the renamed original, freeing its space.
//! If step 2, 3 or 4 fails or is cancelled, the copy is deleted and the
//! folder is renamed back, so nothing changes.
//!
//! Each move is noted in `<drive>\Moved Apps\moved-from.txt`, so Move Back
//! can find it. Move Back takes the same steps the other way: rename the
//! moved folder, copy it to `<old path>.dm-returning`, check it, replace the
//! junction with it, then delete the moved folder.
//!
//! The rules for which folders and drives can be used, the paths, and the
//! junction's data are pure functions with tests. The rest calls Win32.

const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

/// The folder on the other drive that moved folders go in.
pub const moved_folder_name = "Moved Apps";
/// Added to a folder's name while it is being moved.
pub const moving_suffix = ".dm-moving";

// --- which folders can be moved -------------------------------------------------

pub const Refusal = enum {
    not_windows,
    drive_root,
    windows_folder,
    store_apps,
    system_folder,
    user_profile,
    already_moved,
    in_moved_folder,

    pub fn describe(self: Refusal) []const u8 {
        return switch (self) {
            .not_windows => "Moving folders to another drive works on Windows only.",
            .drive_root => "A whole drive can't be moved.",
            .windows_folder => "Windows' own folders can't be moved.",
            .store_apps => "Microsoft Store apps can be moved in Settings > Apps > Installed apps instead.",
            .system_folder => "Program Files, ProgramData and Users hold many apps; move one app's folder inside instead.",
            .user_profile => "A whole user profile can't be moved this way.",
            .already_moved => "This folder is already a link to somewhere else.",
            .in_moved_folder => "This folder is already on the drive it was moved to.",
        };
    }
};

/// Why `path` (a full Windows path such as `C:\Games\Old`) can't be moved,
/// or null if it can. Checks the path only; `start` also checks the disk.
pub fn checkSource(path: []const u8) ?Refusal {
    const p = std.mem.trimEnd(u8, path, "\\/");
    if (p.len < 3 or p[1] != ':') return .drive_root;
    var parts = std.mem.tokenizeAny(u8, p[2..], "\\/");
    var names: [3][]const u8 = undefined;
    var depth: usize = 0;
    while (parts.next()) |part| : (depth += 1) {
        if (std.ascii.eqlIgnoreCase(part, "WindowsApps")) return .store_apps;
        if (std.mem.endsWith(u8, part, moving_suffix)) return .already_moved;
        if (depth < names.len) names[depth] = part;
    }
    if (depth == 0) return .drive_root;
    const top = names[0];
    if (std.ascii.eqlIgnoreCase(top, "Windows")) return .windows_folder;
    if (std.ascii.eqlIgnoreCase(top, moved_folder_name)) return .in_moved_folder;
    // Folders of many apps: what's inside them can move, but not they.
    for ([_][]const u8{ "Program Files", "Program Files (x86)", "ProgramData", "Users" }) |name| {
        if (std.ascii.eqlIgnoreCase(top, name) and depth == 1) return .system_folder;
    }
    if (std.ascii.eqlIgnoreCase(top, "Users") and depth == 2) return .user_profile;
    // Windows' own, at any depth.
    for ([_][]const u8{ "$Recycle.Bin", "System Volume Information", "Recovery" }) |name| {
        if (std.ascii.eqlIgnoreCase(top, name)) return .system_folder;
    }
    return null;
}

/// `<letter>:\Moved Apps\<folder name>` in `buf`.
pub fn destinationFor(buf: []u8, letter: u8, source: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimEnd(u8, source, "\\/");
    const slash = std.mem.lastIndexOfAny(u8, trimmed, "\\/") orelse return null;
    const name = trimmed[slash + 1 ..];
    if (name.len == 0) return null;
    return std.fmt.bufPrint(buf, "{c}:\\{s}\\{s}", .{ std.ascii.toUpper(letter), moved_folder_name, name }) catch null;
}

// --- the list of moved folders ----------------------------------------------------

/// Kept in each drive's `Moved Apps`, so Move Back knows where each folder
/// came from. Each line is a folder's name there, a tab, and its old path.
pub const records_file_name = "moved-from.txt";
const records_header = "# DiskMosaic keeps this list to move folders back. Each line: a folder here, a tab, where it was.\r\n";

pub const Record = struct {
    /// The folder's name in `Moved Apps`.
    name: []const u8,
    /// Where it was, e.g. `C:\Games\Old`.
    original: []const u8,
};

pub const RecordIterator = struct {
    lines: std.mem.SplitIterator(u8, .scalar),

    pub fn next(self: *RecordIterator) ?Record {
        while (self.lines.next()) |raw| {
            const line = std.mem.trimEnd(u8, raw, "\r");
            if (line.len == 0 or line[0] == '#') continue;
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
            const record: Record = .{ .name = line[0..tab], .original = line[tab + 1 ..] };
            if (record.name.len == 0 or record.original.len < 3) continue;
            return record;
        }
        return null;
    }
};

/// The records in the text of a `moved-from.txt`. Lines that aren't
/// records are skipped.
pub fn readRecords(text: []const u8) RecordIterator {
    return .{ .lines = std.mem.splitScalar(u8, text, '\n') };
}

/// The text of a `moved-from.txt` without the record for `name`, and with
/// `add` at the end. Empty when no records are left. Caller owns it.
pub fn updateRecords(gpa: std.mem.Allocator, text: []const u8, name: []const u8, add: ?Record) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var it = readRecords(text);
    while (it.next()) |record| {
        if (!std.ascii.eqlIgnoreCase(record.name, name)) try appendRecord(gpa, &out, record);
    }
    if (add) |record| try appendRecord(gpa, &out, record);
    if (out.items.len > 0) try out.insertSlice(gpa, 0, records_header);
    return out.toOwnedSlice(gpa);
}

fn appendRecord(gpa: std.mem.Allocator, out: *std.ArrayList(u8), record: Record) !void {
    try out.appendSlice(gpa, record.name);
    try out.append(gpa, '\t');
    try out.appendSlice(gpa, record.original);
    try out.appendSlice(gpa, "\r\n");
}

/// A folder in some drive's `Moved Apps`, as its `moved-from.txt` lists it.
pub const Moved = struct {
    /// Where it is, e.g. `D:\Moved Apps\Old`.
    path: []const u8,
    /// The last part of `path`.
    name: []const u8,
    /// Where it was, e.g. `C:\Games\Old`.
    original: []const u8,
    state: State,

    pub const State = enum {
        /// A link at the old path leads to it.
        linked,
        /// Nothing is at the old path any more.
        link_missing,
        /// Something other than the link is at the old path.
        in_the_way,
        /// The folder isn't in `Moved Apps` any more.
        folder_missing,

        pub fn canMoveBack(self: State) bool {
            return self == .linked or self == .link_missing;
        }

        pub fn describe(self: State) [:0]const u8 {
            return switch (self) {
                .linked => "link in place",
                .link_missing => "the link is gone",
                .in_the_way => "something else is at the old path",
                .folder_missing => "the folder is gone",
            };
        }
    };
};

pub const MovedList = struct {
    arena: std.heap.ArenaAllocator,
    items: std.ArrayList(Moved) = .empty,

    pub fn deinit(self: *MovedList) void {
        self.arena.deinit();
    }

    /// The moved folder that was at `location`, if any.
    pub fn find(self: *const MovedList, location: []const u8) ?*const Moved {
        const wanted = std.mem.trimEnd(u8, location, "\\/");
        if (wanted.len == 0) return null;
        for (self.items.items) |*item| {
            if (std.ascii.eqlIgnoreCase(std.mem.trimEnd(u8, item.original, "\\/"), wanted)) return item;
        }
        return null;
    }
};

/// Every folder listed in a `Moved Apps` on a fixed drive, with what is at
/// its old path now. Empty on other systems.
pub fn listMoved(gpa: std.mem.Allocator) !MovedList {
    var list: MovedList = .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    errdefer list.deinit();
    if (!is_windows) return list;
    const a = list.arena.allocator();
    const store = try gpa.alloc(u16, (max_path_units + 1) * 2);
    defer gpa.free(store);
    var moved: PathBuf = .{ .units = store[0 .. max_path_units + 1] };
    var original: PathBuf = .{ .units = store[max_path_units + 1 ..] };

    const mask = win32.GetLogicalDrives();
    for (0..26) |i| {
        if (mask & (@as(u32, 1) << @intCast(i)) == 0) continue;
        const letter: u8 = 'A' + @as(u8, @intCast(i));
        const root = [_:0]u16{ letter, ':', '\\' };
        if (win32.GetDriveTypeW(&root) != win32.drive_fixed) continue;
        var file_units: [64]u16 = undefined;
        var file: PathBuf = .{ .units = &file_units };
        var name_buf: [48]u8 = undefined;
        const file_path = std.fmt.bufPrint(&name_buf, "{c}:\\{s}\\{s}", .{ letter, moved_folder_name, records_file_name }) catch unreachable;
        if (!file.set(file_path)) continue;
        const text = readSmallFile(a, &file) catch continue;
        var it = readRecords(text);
        while (it.next()) |record| {
            const path = try std.fmt.allocPrint(a, "{c}:\\{s}\\{s}", .{ letter, moved_folder_name, record.name });
            if (!moved.set(path) or !original.set(record.original)) continue;
            const attributes = win32.GetFileAttributesW(moved.z());
            const state: Moved.State = if (attributes == win32.invalid_attributes or attributes & win32.attr_directory == 0)
                .folder_missing
            else switch (linkState(&original, &moved)) {
                .linked => .linked,
                .missing => .link_missing,
                .other => .in_the_way,
            };
            try list.items.append(a, .{ .path = path, .name = path[path.len - record.name.len ..], .original = record.original, .state = state });
        }
    }
    return list;
}

// --- which drives it can go to ---------------------------------------------------

pub const Target = struct {
    letter: u8,
    free: u64,
    problem: ?Problem,

    pub const Problem = enum {
        same_drive,
        not_fixed,
        not_ntfs,
        low_space,

        pub fn describe(self: Problem) []const u8 {
            return switch (self) {
                .same_drive => "the folder is already here",
                .not_fixed => "removable or network drive",
                .not_ntfs => "not NTFS",
                .low_space => "not enough free space",
            };
        }
    };
};

/// A drive can hold the folder when it's another fixed NTFS (or ReFS)
/// drive with room for it and 1 GB to spare.
pub fn judge(letter: u8, source_letter: u8, fixed: bool, file_system: []const u8, free: u64, needed: u64) Target {
    const problem: ?Target.Problem = if (std.ascii.toUpper(letter) == std.ascii.toUpper(source_letter))
        .same_drive
    else if (!fixed)
        .not_fixed
    else if (!std.ascii.eqlIgnoreCase(file_system, "NTFS") and !std.ascii.eqlIgnoreCase(file_system, "ReFS"))
        .not_ntfs
    else if (free < needed +| spare_bytes)
        .low_space
    else
        null;
    return .{ .letter = std.ascii.toUpper(letter), .free = free, .problem = problem };
}

const spare_bytes: u64 = 1 << 30;

/// Every drive letter in use, judged for holding `needed` bytes from the
/// folder at `source`. Writes up to 26 into `out`.
pub fn listTargets(out: *[26]Target, source: []const u8, needed: u64) []Target {
    if (!is_windows or source.len < 2) return out[0..0];
    var n: usize = 0;
    const mask = win32.GetLogicalDrives();
    for (0..26) |i| {
        if (mask & (@as(u32, 1) << @intCast(i)) == 0) continue;
        const letter: u8 = 'A' + @as(u8, @intCast(i));
        const root = [_:0]u16{ letter, ':', '\\' };
        const fixed = win32.GetDriveTypeW(&root) == win32.drive_fixed;
        var fs_wide: [32:0]u16 = @splat(0);
        var fs_buf: [96]u8 = undefined;
        var fs_name: []const u8 = "";
        if (fixed and win32.GetVolumeInformationW(&root, null, 0, null, null, null, &fs_wide, fs_wide.len) != 0) {
            const len = std.mem.indexOfScalar(u16, &fs_wide, 0) orelse fs_wide.len;
            fs_name = fs_buf[0..std.unicode.wtf16LeToWtf8(&fs_buf, fs_wide[0..len])];
        }
        var free: u64 = 0;
        if (fixed) _ = win32.GetDiskFreeSpaceExW(&root, &free, null, null);
        out[n] = judge(letter, source[0], fixed, fs_name, free, needed);
        n += 1;
    }
    return out[0..n];
}

// --- the junction's data ----------------------------------------------------------

const reparse_tag_mount_point: u32 = 0xA0000003;

/// Fill `out` with a REPARSE_DATA_BUFFER for a junction to `target`, a full
/// path such as `D:\Moved Apps\Game` in UTF-16. Returns the bytes used.
pub fn mountPointData(out: []u8, target: []const u16) ?usize {
    const prefix = [_]u16{ '\\', '?', '?', '\\' };
    const sub_bytes = (prefix.len + target.len) * 2;
    const print_bytes = target.len * 2;
    const path_bytes = sub_bytes + 2 + print_bytes + 2;
    const data_len = 8 + path_bytes;
    if (data_len > std.math.maxInt(u16) or out.len < 8 + data_len) return null;

    std.mem.writeInt(u32, out[0..4], reparse_tag_mount_point, .little);
    std.mem.writeInt(u16, out[4..6], @intCast(data_len), .little);
    std.mem.writeInt(u16, out[6..8], 0, .little);
    std.mem.writeInt(u16, out[8..10], 0, .little); // substitute name offset
    std.mem.writeInt(u16, out[10..12], @intCast(sub_bytes), .little);
    std.mem.writeInt(u16, out[12..14], @intCast(sub_bytes + 2), .little); // print name offset
    std.mem.writeInt(u16, out[14..16], @intCast(print_bytes), .little);
    var at: usize = 16;
    for (prefix) |unit| at = putUnit(out, at, unit);
    for (target) |unit| at = putUnit(out, at, unit);
    at = putUnit(out, at, 0);
    for (target) |unit| at = putUnit(out, at, unit);
    at = putUnit(out, at, 0);
    return at;
}

/// The folder a junction leads to, from its REPARSE_DATA_BUFFER, without
/// the `\??\` prefix. Null if `data` isn't a junction or `out` is too small.
pub fn mountPointTarget(data: []const u8, out: []u16) ?[]const u16 {
    if (data.len < 16 or std.mem.readInt(u32, data[0..4], .little) != reparse_tag_mount_point) return null;
    const offset: usize = std.mem.readInt(u16, data[8..10], .little);
    const bytes: usize = std.mem.readInt(u16, data[10..12], .little);
    const start = 16 + offset;
    if (bytes % 2 != 0 or start + bytes > data.len or bytes / 2 > out.len) return null;
    const units = out[0 .. bytes / 2];
    for (units, 0..) |*unit, i| unit.* = std.mem.readInt(u16, data[start + i * 2 ..][0..2], .little);
    const prefix = [_]u16{ '\\', '?', '?', '\\' };
    return if (std.mem.startsWith(u16, units, &prefix)) units[prefix.len..] else units;
}

fn putUnit(out: []u8, at: usize, unit: u16) usize {
    std.mem.writeInt(u16, out[at..][0..2], unit, .little);
    return at + 2;
}

// --- running a move -----------------------------------------------------------------

pub const Phase = enum(u8) { starting, copying, checking, linking, cleaning, undoing };

pub const Kind = enum { move, move_back };

pub const Step = enum {
    /// Renaming the folder: an app has it open, or it needs administrator rights.
    release,
    /// The destination already exists. For Move Back: something other than
    /// the link is at the old path.
    destination_exists,
    /// Move Back: the old path's drive hasn't room for it.
    low_space,
    /// Making `Moved Apps` or a folder in the copy.
    create,
    copy,
    /// The folder has a link inside it, which can't be copied safely.
    contains_link,
    /// The copy's files or bytes don't match.
    verify,
    link,
};

pub const Outcome = union(enum) {
    moved: struct {
        /// Files of the original that couldn't be deleted.
        leftover_files: u64,
        /// Whether the list of moved folders was updated.
        recorded: bool,
    },
    cancelled: struct { restored: bool },
    failed: struct {
        step: Step,
        code: u32,
        /// Whether the folder is back where it was. If not, it is at
        /// `<path>.dm-moving`.
        restored: bool,
    },
};

/// A move or Move Back, run on its own thread with `run`. The UI reads the
/// progress fields while it runs, and `outcome` once `done` is set.
pub const Job = struct {
    gpa: std.mem.Allocator,
    kind: Kind = .move,
    /// The folder, e.g. `C:\Games\Old`, or `D:\Moved Apps\Old` to move back.
    source: []const u8,
    /// Where it goes, e.g. `D:\Moved Apps\Old`, or `C:\Games\Old` to move back.
    destination: []const u8,
    /// The folder's size, for the progress bar: from the scan for a move,
    /// counted first for Move Back.
    expected_bytes: std.atomic.Value(u64) = .init(0),

    phase: std.atomic.Value(u8) = .init(@intFromEnum(Phase.starting)),
    /// Bytes of finished files.
    bytes_done: std.atomic.Value(u64) = .init(0),
    /// Bytes of the file being copied.
    current_bytes: std.atomic.Value(u64) = .init(0),
    files_done: std.atomic.Value(u64) = .init(0),
    /// Set to 1 to cancel the copy; read by Windows during each file.
    cancel: i32 = 0,
    done: std.atomic.Value(bool) = .init(false),
    outcome: Outcome = .{ .cancelled = .{ .restored = true } },

    pub fn requestCancel(self: *Job) void {
        @atomicStore(i32, &self.cancel, 1, .release);
    }

    pub fn cancelled(self: *Job) bool {
        return @atomicLoad(i32, &self.cancel, .acquire) != 0;
    }

    pub fn currentPhase(self: *const Job) Phase {
        return @enumFromInt(self.phase.load(.acquire));
    }

    pub fn progressBytes(self: *const Job) u64 {
        return self.bytes_done.load(.acquire) + self.current_bytes.load(.acquire);
    }

    pub fn run(self: *Job) void {
        self.outcome = if (!is_windows) .{ .failed = .{ .step = .release, .code = 50, .restored = true } } else switch (self.kind) {
            .move => windowsMove(self),
            .move_back => windowsMoveBack(self),
        };
        self.done.store(true, .release);
    }

    fn setPhase(self: *Job, phase: Phase) void {
        self.phase.store(@intFromEnum(phase), .release);
    }
};

/// What a Win32 error code means, for the message after a failed move.
pub fn describeError(code: u32) []const u8 {
    return switch (code) {
        2, 3 => "the folder or a file in it no longer exists",
        5 => "access denied (an app may have it open, or it needs DiskMosaic to run as administrator)",
        32, 33 => "a file in it is open in another app",
        39, 112 => "the drive is full",
        80, 183 => "the destination already exists",
        50 => "this only works on Windows",
        206 => "a path in it is too long",
        1117, 23 => "the drive reported a read or write error",
        1223, 1235 => "it was cancelled",
        4390 => "the drive doesn't support links",
        else => "Windows reported an error",
    };
}

// --- Windows ----------------------------------------------------------------------

/// Paths are passed with the `\\?\` prefix so they may be longer than 260.
pub const PathBuf = struct {
    units: []u16,
    len: usize = 0,

    pub fn set(self: *PathBuf, path: []const u8) bool {
        const prefix = [_]u16{ '\\', '\\', '?', '\\' };
        @memcpy(self.units[0..prefix.len], &prefix);
        self.len = prefix.len;
        return self.append(path);
    }

    /// Add `text` (WTF-8) to the end.
    pub fn append(self: *PathBuf, text: []const u8) bool {
        if (text.len * 2 + 1 > self.units.len - self.len) return false;
        const n = std.unicode.wtf8ToWtf16Le(self.units[self.len..], text) catch return false;
        self.len += n;
        self.units[self.len] = 0;
        return true;
    }

    /// Add `\` and `name` (UTF-16, as Windows listed it).
    pub fn push(self: *PathBuf, name: []const u16) bool {
        if (self.len + 1 + name.len + 1 > self.units.len) return false;
        self.units[self.len] = '\\';
        @memcpy(self.units[self.len + 1 ..][0..name.len], name);
        self.len += 1 + name.len;
        self.units[self.len] = 0;
        return true;
    }

    pub fn truncate(self: *PathBuf, len: usize) void {
        self.len = len;
        self.units[len] = 0;
    }

    pub fn z(self: *const PathBuf) [*:0]const u16 {
        return self.units[0..self.len :0].ptr;
    }

    /// The path without the `\\?\` prefix, for the junction.
    fn plain(self: *const PathBuf) []const u16 {
        return self.units[4..self.len];
    }
};

pub const max_path_units = 32767;

const Failure = struct { step: Step, code: u32 };

/// The steps of a move or Move Back and how each failure is undone, over a
/// file system `fs` with these methods (each returns a Win32 error code on
/// failure):
///   prepare(job) ?Failure     check where it goes is free and has room
///   release() ?u32            rename the folder to `<name>.dm-moving`
///   copy(job) ?Failure        copy it to where it goes
///   verify() ?Failure         compare the copy's files and bytes
///   finish() ?u32             leave the junction (Move Back: replace it)
///   removeCopy() void         delete the copy
///   restore() bool            rename the folder back
///   record() bool             update the list of moved folders
///   removeOriginal() u64      delete `<name>.dm-moving`; returns failures
/// Kept apart from Win32 so the order and the undoing can be tested.
fn runSteps(fs: anytype, job: *Job) Outcome {
    if (fs.prepare(job)) |f| return .{ .failed = .{ .step = f.step, .code = f.code, .restored = true } };

    // 1. Let go of the folder.
    if (fs.release()) |code| return .{ .failed = .{ .step = .release, .code = code, .restored = true } };

    // 2-4. Copy, check, link; on any failure, undo.
    const failure: ?Failure = blk: {
        job.setPhase(.copying);
        if (fs.copy(job)) |f| break :blk f;
        if (job.cancelled()) break :blk .{ .step = .copy, .code = cancelled_code };
        job.setPhase(.checking);
        if (fs.verify()) |f| break :blk f;
        job.setPhase(.linking);
        if (fs.finish()) |code| break :blk .{ .step = .link, .code = code };
        break :blk null;
    };
    if (failure) |f| {
        job.setPhase(.undoing);
        fs.removeCopy();
        const restored = fs.restore();
        if (f.code == cancelled_code) return .{ .cancelled = .{ .restored = restored } };
        return .{ .failed = .{ .step = f.step, .code = f.code, .restored = restored } };
    }

    // 5. Note it, and free the space.
    job.setPhase(.cleaning);
    const recorded = fs.record();
    return .{ .moved = .{ .leftover_files = fs.removeOriginal(), .recorded = recorded } };
}

const cancelled_code: u32 = 1223;

fn windowsMove(job: *Job) Outcome {
    const gpa = job.gpa;
    const store = gpa.alloc(u16, (max_path_units + 1) * 3) catch return .{ .failed = .{ .step = .release, .code = 8, .restored = true } };
    defer gpa.free(store);
    var fs: WindowsFs = .{
        .job = job,
        .source = .{ .units = store[0 .. max_path_units + 1] },
        .moving = .{ .units = store[max_path_units + 1 ..][0 .. max_path_units + 1] },
        .dest = .{ .units = store[(max_path_units + 1) * 2 ..][0 .. max_path_units + 1] },
    };
    if (!fs.source.set(job.source) or !fs.moving.set(job.source) or !fs.moving.append(moving_suffix) or !fs.dest.set(job.destination)) {
        return .{ .failed = .{ .step = .release, .code = 206, .restored = true } };
    }
    return runSteps(&fs, job);
}

fn windowsMoveBack(job: *Job) Outcome {
    const gpa = job.gpa;
    const store = gpa.alloc(u16, (max_path_units + 1) * 4) catch return .{ .failed = .{ .step = .release, .code = 8, .restored = true } };
    defer gpa.free(store);
    const size = max_path_units + 1;
    var fs: WindowsBackFs = .{
        .job = job,
        .moved = .{ .units = store[0..size] },
        .moving = .{ .units = store[size..][0..size] },
        .original = .{ .units = store[size * 2 ..][0..size] },
        .returning = .{ .units = store[size * 3 ..][0..size] },
    };
    if (!fs.moved.set(job.source) or !fs.moving.set(job.source) or !fs.moving.append(moving_suffix) or
        !fs.original.set(job.destination) or !fs.returning.set(job.destination) or !fs.returning.append(returning_suffix))
    {
        return .{ .failed = .{ .step = .release, .code = 206, .restored = true } };
    }
    return runSteps(&fs, job);
}

/// Added to a folder's old path while Move Back copies it there.
pub const returning_suffix = ".dm-returning";

const WindowsFs = struct {
    job: *Job,
    source: PathBuf,
    moving: PathBuf,
    dest: PathBuf,
    /// Set once the move has made the destination, so an undo never
    /// deletes a folder it didn't make.
    made_dest: bool = false,

    fn prepare(self: *WindowsFs, _: *Job) ?Failure {
        if (win32.GetFileAttributesW(self.dest.z()) != win32.invalid_attributes) return .{ .step = .destination_exists, .code = 183 };
        if (self.makeMovedFolder()) |code| return .{ .step = .create, .code = code };
        return null;
    }

    fn makeMovedFolder(self: *WindowsFs) ?u32 {
        const full = self.dest.len;
        const slash = std.mem.lastIndexOfScalar(u16, self.dest.units[0..full], '\\') orelse return null;
        self.dest.truncate(slash);
        defer {
            // truncate only moved the end marker; put the path back.
            self.dest.units[slash] = '\\';
            self.dest.truncate(full);
        }
        if (win32.CreateDirectoryW(self.dest.z(), null) != 0) return null;
        const code = win32.GetLastError();
        return if (code == win32.error_already_exists) null else code;
    }

    fn release(self: *WindowsFs) ?u32 {
        return if (win32.MoveFileExW(self.source.z(), self.moving.z(), 0) != 0) null else win32.GetLastError();
    }

    fn copy(self: *WindowsFs, job: *Job) ?Failure {
        if (win32.CreateDirectoryW(self.dest.z(), null) == 0) return .{ .step = .create, .code = win32.GetLastError() };
        self.made_dest = true;
        var copier: Copier = .{ .job = job, .from = &self.moving, .to = &self.dest };
        copier.copyFolder() catch return copier.failure;
        return null;
    }

    fn verify(self: *WindowsFs) ?Failure {
        var original: Count = .{};
        var copied: Count = .{};
        original.walk(&self.moving) catch return .{ .step = .verify, .code = original.code };
        copied.walk(&self.dest) catch return .{ .step = .verify, .code = copied.code };
        if (original.files != copied.files or original.bytes != copied.bytes) return .{ .step = .verify, .code = 0 };
        return null;
    }

    fn finish(self: *WindowsFs) ?u32 {
        makeJunction(&self.source, &self.dest) catch return win32.GetLastError();
        return null;
    }

    fn record(self: *WindowsFs) bool {
        const original = std.mem.trimEnd(u8, self.job.source, "\\/");
        return updateRecordsFile(self.job.gpa, self.job.destination, original);
    }

    fn removeCopy(self: *WindowsFs) void {
        if (!self.made_dest) return;
        var remover: Remover = .{};
        remover.removeTree(&self.dest);
    }

    fn restore(self: *WindowsFs) bool {
        return win32.MoveFileExW(self.moving.z(), self.source.z(), 0) != 0;
    }

    fn removeOriginal(self: *WindowsFs) u64 {
        var remover: Remover = .{};
        remover.removeTree(&self.moving);
        return remover.failures;
    }
};

/// Move Back: `moved` is the folder in `Moved Apps`, `original` its old
/// path, where the junction is.
const WindowsBackFs = struct {
    job: *Job,
    moved: PathBuf,
    moving: PathBuf,
    original: PathBuf,
    returning: PathBuf,
    /// Set while the copy at `returning` is one this made, so an undo never
    /// deletes a folder it didn't make.
    made_copy: bool = false,

    fn prepare(self: *WindowsBackFs, job: *Job) ?Failure {
        if (linkState(&self.original, &self.moved) == .other) return .{ .step = .destination_exists, .code = 183 };
        var count: Count = .{};
        count.walk(&self.moved) catch return .{ .step = .release, .code = count.code };
        job.expected_bytes.store(count.bytes, .release);
        const root = [_:0]u16{ self.original.units[4], ':', '\\' };
        var free: u64 = 0;
        if (win32.GetDiskFreeSpaceExW(&root, &free, null, null) != 0 and free < count.bytes +| spare_bytes) {
            return .{ .step = .low_space, .code = 112 };
        }
        return null;
    }

    fn release(self: *WindowsBackFs) ?u32 {
        return if (win32.MoveFileExW(self.moved.z(), self.moving.z(), 0) != 0) null else win32.GetLastError();
    }

    fn copy(self: *WindowsBackFs, job: *Job) ?Failure {
        if (win32.CreateDirectoryW(self.returning.z(), null) == 0) return .{ .step = .create, .code = win32.GetLastError() };
        self.made_copy = true;
        var copier: Copier = .{ .job = job, .from = &self.moving, .to = &self.returning };
        copier.copyFolder() catch return copier.failure;
        return null;
    }

    fn verify(self: *WindowsBackFs) ?Failure {
        var original: Count = .{};
        var copied: Count = .{};
        original.walk(&self.moving) catch return .{ .step = .verify, .code = original.code };
        copied.walk(&self.returning) catch return .{ .step = .verify, .code = copied.code };
        if (original.files != copied.files or original.bytes != copied.bytes) return .{ .step = .verify, .code = 0 };
        return null;
    }

    /// Delete the junction (not what it leads to) and rename the copy into
    /// its place. If the rename fails, the junction is made again.
    fn finish(self: *WindowsBackFs) ?u32 {
        const had_link = linkState(&self.original, &self.moved) == .linked;
        if (had_link and win32.RemoveDirectoryW(self.original.z()) == 0) return win32.GetLastError();
        if (win32.MoveFileExW(self.returning.z(), self.original.z(), 0) == 0) {
            const code = win32.GetLastError();
            if (had_link) makeJunction(&self.original, &self.moved) catch {};
            return code;
        }
        self.made_copy = false;
        return null;
    }

    fn removeCopy(self: *WindowsBackFs) void {
        if (!self.made_copy) return;
        var remover: Remover = .{};
        remover.removeTree(&self.returning);
    }

    fn restore(self: *WindowsBackFs) bool {
        return win32.MoveFileExW(self.moving.z(), self.moved.z(), 0) != 0;
    }

    fn record(self: *WindowsBackFs) bool {
        return updateRecordsFile(self.job.gpa, self.job.source, null);
    }

    fn removeOriginal(self: *WindowsBackFs) u64 {
        var remover: Remover = .{};
        remover.removeTree(&self.moving);
        return remover.failures;
    }
};

const LinkState = enum { missing, linked, other };

/// What is at `at`: nothing, a junction to `target`, or something else.
fn linkState(at: *const PathBuf, target: *const PathBuf) LinkState {
    const attributes = win32.GetFileAttributesW(at.z());
    if (attributes == win32.invalid_attributes) return .missing;
    if (attributes & win32.attr_reparse_point == 0) return .other;
    const handle = win32.CreateFileW(at.z(), win32.file_read_attributes, win32.file_share_all, null, win32.open_existing, win32.flag_open_reparse_point | win32.flag_backup_semantics, null);
    if (handle == win32.invalid_handle) return .other;
    defer _ = win32.CloseHandle(handle);
    var data: [16 * 1024]u8 = undefined;
    var returned: u32 = 0;
    if (win32.DeviceIoControl(handle, win32.fsctl_get_reparse_point, null, 0, &data, data.len, &returned, null) == 0) return .other;
    var units: [8 * 1024]u16 = undefined;
    const leads_to = mountPointTarget(data[0..returned], &units) orelse return .other;
    return if (sameWidePath(leads_to, target.plain())) .linked else .other;
}

/// Equal paths, ignoring the case of ASCII letters and a trailing `\`.
fn sameWidePath(a: []const u16, b: []const u16) bool {
    const x = std.mem.trimEnd(u16, a, &[_]u16{'\\'});
    const y = std.mem.trimEnd(u16, b, &[_]u16{'\\'});
    if (x.len != y.len) return false;
    for (x, y) |p, q| {
        const lp = if (p < 128) std.ascii.toLower(@intCast(p)) else p;
        const lq = if (q < 128) std.ascii.toLower(@intCast(q)) else q;
        if (lp != lq) return false;
    }
    return true;
}

/// Add the record of `moved` (a folder in `Moved Apps`) that came from
/// `original`, or remove it when `original` is null. When no records are
/// left, the file goes, and `Moved Apps` too if it is empty.
fn updateRecordsFile(gpa: std.mem.Allocator, moved: []const u8, original: ?[]const u8) bool {
    const slash = std.mem.lastIndexOfScalar(u8, moved, '\\') orelse return false;
    const folder = moved[0..slash];
    const name = moved[slash + 1 ..];
    var file_units: [600]u16 = undefined;
    var temp_units: [600]u16 = undefined;
    var folder_units: [600]u16 = undefined;
    var file: PathBuf = .{ .units = &file_units };
    var temp: PathBuf = .{ .units = &temp_units };
    var folder_path: PathBuf = .{ .units = &folder_units };
    if (!folder_path.set(folder) or !file.set(folder) or !file.append("\\" ++ records_file_name)) return false;
    if (!temp.set(folder) or !temp.append("\\" ++ records_file_name ++ ".new")) return false;

    const old = readSmallFile(gpa, &file) catch |err| switch (err) {
        error.Missing => &.{},
        error.Failed => return false,
    };
    defer gpa.free(old);
    const add: ?Record = if (original) |o| .{ .name = name, .original = o } else null;
    const text = updateRecords(gpa, old, name, add) catch return false;
    defer gpa.free(text);
    if (text.len == 0) {
        _ = win32.DeleteFileW(file.z());
        _ = win32.RemoveDirectoryW(folder_path.z());
        return true;
    }
    return writeSmallFile(&file, &temp, text);
}

/// A whole small file. `error.Missing` if there is none.
fn readSmallFile(gpa: std.mem.Allocator, path: *const PathBuf) error{ Missing, Failed }![]u8 {
    const handle = win32.CreateFileW(path.z(), win32.generic_read, win32.file_share_all, null, win32.open_existing, 0, null);
    if (handle == win32.invalid_handle) {
        const code = win32.GetLastError();
        return if (code == 2 or code == 3) error.Missing else error.Failed;
    }
    defer _ = win32.CloseHandle(handle);
    var size: i64 = 0;
    if (win32.GetFileSizeEx(handle, &size) == 0 or size < 0 or size > 4 << 20) return error.Failed;
    const text = gpa.alloc(u8, @intCast(size)) catch return error.Failed;
    errdefer gpa.free(text);
    var got: u32 = 0;
    if (size > 0 and (win32.ReadFile(handle, text.ptr, @intCast(size), &got, null) == 0 or got != size)) return error.Failed;
    return text;
}

/// Write `text` to `temp`, then swap it in for `path`, so a failed write
/// never loses what was there.
fn writeSmallFile(path: *const PathBuf, temp: *const PathBuf, text: []const u8) bool {
    const handle = win32.CreateFileW(temp.z(), win32.generic_write, 0, null, win32.create_always, 0, null);
    if (handle == win32.invalid_handle) return false;
    var written: u32 = 0;
    const ok = win32.WriteFile(handle, text.ptr, @intCast(text.len), &written, null) != 0 and written == text.len;
    _ = win32.CloseHandle(handle);
    if (ok and win32.MoveFileExW(temp.z(), path.z(), win32.movefile_replace_existing | win32.movefile_write_through) != 0) return true;
    _ = win32.DeleteFileW(temp.z());
    return false;
}

/// Copy the folder at `from` into the existing folder at `to`.
const Copier = struct {
    job: *Job,
    from: *PathBuf,
    to: *PathBuf,
    failure: Failure = .{ .step = .copy, .code = 0 },

    fn fail(self: *Copier, step: Step, code: u32) error{Failed} {
        self.failure = .{ .step = step, .code = code };
        return error.Failed;
    }

    fn copyFolder(self: *Copier) error{Failed}!void {
        var code: u32 = 0;
        var listing = Listing.open(self.from, &code) orelse return self.fail(.copy, code);
        defer listing.close();
        while (listing.next() catch return self.fail(.copy, listing.code)) |entry| {
            if (self.job.cancelled()) return self.fail(.copy, cancelled_code);
            if (entry.attributes & win32.attr_reparse_point != 0) return self.fail(.contains_link, 0);
            const from_len = self.from.len;
            const to_len = self.to.len;
            defer {
                self.from.truncate(from_len);
                self.to.truncate(to_len);
            }
            if (!self.from.push(entry.name) or !self.to.push(entry.name)) return self.fail(.copy, 206);
            if (entry.attributes & win32.attr_directory != 0) {
                if (win32.CreateDirectoryW(self.to.z(), null) == 0) return self.fail(.create, win32.GetLastError());
                try self.copyFolder();
                // Hidden, system and read-only, as the original had; set
                // after the copy so a read-only folder could be filled.
                const kept = entry.attributes & (win32.attr_readonly | win32.attr_hidden | win32.attr_system);
                if (kept != 0) _ = win32.SetFileAttributesW(self.to.z(), kept | win32.attr_directory);
            } else {
                self.job.current_bytes.store(0, .release);
                if (win32.CopyFileExW(self.from.z(), self.to.z(), progress, self.job, &self.job.cancel, win32.copy_file_fail_if_exists) == 0) {
                    return self.fail(.copy, win32.GetLastError());
                }
                self.job.current_bytes.store(0, .release);
                _ = self.job.bytes_done.fetchAdd(entry.size, .acq_rel);
                _ = self.job.files_done.fetchAdd(1, .acq_rel);
            }
        }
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
        const job: *Job = @ptrCast(@alignCast(data orelse return 0));
        job.current_bytes.store(@intCast(@max(0, transferred)), .release);
        return 0; // PROGRESS_CONTINUE
    }
};

/// Files and bytes under a folder, for checking the copy.
pub const Count = struct {
    files: u64 = 0,
    bytes: u64 = 0,
    code: u32 = 0,

    pub fn walk(self: *Count, path: *PathBuf) error{Failed}!void {
        var listing = Listing.open(path, &self.code) orelse return error.Failed;
        defer listing.close();
        while (listing.next() catch {
            self.code = listing.code;
            return error.Failed;
        }) |entry| {
            if (entry.attributes & win32.attr_directory != 0 and entry.attributes & win32.attr_reparse_point == 0) {
                const len = path.len;
                defer path.truncate(len);
                if (!path.push(entry.name)) {
                    self.code = 206;
                    return error.Failed;
                }
                try self.walk(path);
            } else {
                self.files += 1;
                self.bytes += entry.size;
            }
        }
    }
};

/// Delete a folder and everything in it, carrying on past files that
/// can't be deleted. Links inside are removed, never followed.
pub const Remover = struct {
    failures: u64 = 0,

    pub fn removeTree(self: *Remover, path: *PathBuf) void {
        const attributes = win32.GetFileAttributesW(path.z());
        if (attributes == win32.invalid_attributes) return;
        if (attributes & win32.attr_reparse_point == 0) {
            var code: u32 = 0;
            if (Listing.open(path, &code)) |opened| {
                var listing = opened;
                defer listing.close();
                while (listing.next() catch null) |entry| {
                    const len = path.len;
                    defer path.truncate(len);
                    if (!path.push(entry.name)) {
                        self.failures += 1;
                        continue;
                    }
                    if (entry.attributes & win32.attr_directory != 0) {
                        self.removeTree(path);
                    } else {
                        _ = win32.SetFileAttributesW(path.z(), win32.attr_normal);
                        if (win32.DeleteFileW(path.z()) == 0) self.failures += 1;
                    }
                }
            }
        }
        _ = win32.SetFileAttributesW(path.z(), win32.attr_directory_only);
        if (win32.RemoveDirectoryW(path.z()) == 0) self.failures += 1;
    }
};

/// Turn `at` into a junction to `target`: make an empty folder there and
/// attach the link to it.
fn makeJunction(at: *PathBuf, target: *const PathBuf) error{Failed}!void {
    if (win32.CreateDirectoryW(at.z(), null) == 0) return error.Failed;
    const ok = blk: {
        const handle = win32.CreateFileW(at.z(), win32.generic_write, 0, null, win32.open_existing, win32.flag_open_reparse_point | win32.flag_backup_semantics, null);
        if (handle == win32.invalid_handle) break :blk false;
        defer _ = win32.CloseHandle(handle);
        var data: [16 + (max_path_units + 8) * 4]u8 = undefined;
        const size = mountPointData(&data, target.plain()) orelse break :blk false;
        var returned: u32 = 0;
        break :blk win32.DeviceIoControl(handle, win32.fsctl_set_reparse_point, &data, @intCast(size), null, 0, &returned, null) != 0;
    };
    if (!ok) {
        const code = win32.GetLastError();
        _ = win32.RemoveDirectoryW(at.z());
        win32.SetLastError(code);
        return error.Failed;
    }
}

/// The entries of one folder, without `.` and `..`.
pub const Listing = struct {
    handle: ?*anyopaque,
    data: win32.WIN32_FIND_DATAW = undefined,
    first: bool = true,
    /// The Win32 error when `open` or `next` fails.
    code: u32 = 0,

    /// `modified` is Unix seconds.
    pub const Entry = struct { name: []const u16, attributes: u32, size: u64, modified: i64 };

    /// Null on failure, with the error in `code`.
    pub fn open(path: *PathBuf, code: *u32) ?Listing {
        const len = path.len;
        defer path.truncate(len);
        if (!path.push(&[_]u16{'*'})) {
            code.* = 206;
            return null;
        }
        var listing: Listing = .{ .handle = null };
        listing.handle = win32.FindFirstFileExW(path.z(), win32.find_ex_info_basic, &listing.data, 0, null, win32.find_first_ex_large_fetch);
        if (listing.handle == win32.invalid_handle) {
            code.* = win32.GetLastError();
            return null;
        }
        return listing;
    }

    pub fn close(self: *Listing) void {
        _ = win32.FindClose(self.handle);
    }

    /// The next entry, null at the end, or an error with its code in `code`.
    pub fn next(self: *Listing) error{Failed}!?Entry {
        while (true) {
            if (self.first) {
                self.first = false;
            } else if (win32.FindNextFileW(self.handle, &self.data) == 0) {
                const code = win32.GetLastError();
                if (code == win32.error_no_more_files) return null;
                self.code = code;
                return error.Failed;
            }
            const len = std.mem.indexOfScalar(u16, &self.data.cFileName, 0) orelse self.data.cFileName.len;
            const name = self.data.cFileName[0..len];
            if (std.mem.eql(u16, name, &[_]u16{'.'}) or std.mem.eql(u16, name, &[_]u16{ '.', '.' })) continue;
            return .{
                .name = name,
                .attributes = self.data.dwFileAttributes,
                .size = (@as(u64, self.data.nFileSizeHigh) << 32) | self.data.nFileSizeLow,
                .modified = unixSeconds(self.data.ftLastWriteTime),
            };
        }
    }
};

/// A FILETIME (100 ns ticks since 1601, low word first) as Unix seconds.
fn unixSeconds(time: [2]u32) i64 {
    const ticks = (@as(u64, time[1]) << 32) | time[0];
    if (ticks == 0) return 0;
    return @as(i64, @intCast(ticks / 10_000_000)) - 11_644_473_600;
}

const win32 = struct {
    const invalid_handle: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
    const invalid_attributes: u32 = 0xFFFFFFFF;
    const attr_readonly: u32 = 0x1;
    const attr_hidden: u32 = 0x2;
    const attr_system: u32 = 0x4;
    const attr_directory: u32 = 0x10;
    const attr_normal: u32 = 0x80;
    const attr_reparse_point: u32 = 0x400;
    /// Directory with no other attributes, so a read-only folder can go.
    const attr_directory_only: u32 = 0x10;
    const error_no_more_files: u32 = 18;
    const error_already_exists: u32 = 183;
    const drive_fixed: u32 = 3;
    const generic_read: u32 = 0x80000000;
    const generic_write: u32 = 0x40000000;
    const file_read_attributes: u32 = 0x80;
    const file_share_all: u32 = 0x7;
    const open_existing: u32 = 3;
    const create_always: u32 = 2;
    const movefile_replace_existing: u32 = 0x1;
    const movefile_write_through: u32 = 0x8;
    const fsctl_get_reparse_point: u32 = 0x000900A8;
    const flag_open_reparse_point: u32 = 0x00200000;
    const flag_backup_semantics: u32 = 0x02000000;
    const fsctl_set_reparse_point: u32 = 0x000900A4;
    const copy_file_fail_if_exists: u32 = 0x1;
    const find_ex_info_basic: u32 = 1;
    const find_first_ex_large_fetch: u32 = 2;

    const WIN32_FIND_DATAW = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: [2]u32,
        ftLastAccessTime: [2]u32,
        ftLastWriteTime: [2]u32,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
        dwReserved0: u32,
        dwReserved1: u32,
        cFileName: [260]u16,
        cAlternateFileName: [14]u16,
    };

    const ProgressRoutine = *const fn (i64, i64, i64, i64, u32, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.winapi) u32;

    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
    extern "kernel32" fn SetLastError(code: u32) callconv(.winapi) void;
    extern "kernel32" fn GetLogicalDrives() callconv(.winapi) u32;
    extern "kernel32" fn GetDriveTypeW(root: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn GetVolumeInformationW(
        root: [*:0]const u16,
        name: ?[*]u16,
        name_size: u32,
        serial: ?*u32,
        max_component: ?*u32,
        flags: ?*u32,
        fs_name: ?[*]u16,
        fs_name_size: u32,
    ) callconv(.winapi) i32;
    extern "kernel32" fn GetDiskFreeSpaceExW(dir: [*:0]const u16, free_to_caller: ?*u64, total: ?*u64, total_free: ?*u64) callconv(.winapi) i32;
    extern "kernel32" fn GetFileAttributesW(path: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn SetFileAttributesW(path: [*:0]const u16, attributes: u32) callconv(.winapi) i32;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, security: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn RemoveDirectoryW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn CopyFileExW(
        from: [*:0]const u16,
        to: [*:0]const u16,
        progress: ?ProgressRoutine,
        data: ?*anyopaque,
        cancel: ?*i32,
        flags: u32,
    ) callconv(.winapi) i32;
    extern "kernel32" fn FindFirstFileExW(
        pattern: [*:0]const u16,
        info_level: u32,
        data: *WIN32_FIND_DATAW,
        search_op: u32,
        filter: ?*anyopaque,
        flags: u32,
    ) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn FindNextFileW(handle: ?*anyopaque, data: *WIN32_FIND_DATAW) callconv(.winapi) i32;
    extern "kernel32" fn FindClose(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn CreateFileW(
        path: [*:0]const u16,
        access: u32,
        share: u32,
        security: ?*anyopaque,
        disposition: u32,
        flags: u32,
        template: ?*anyopaque,
    ) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetFileSizeEx(handle: ?*anyopaque, size: *i64) callconv(.winapi) i32;
    extern "kernel32" fn ReadFile(handle: ?*anyopaque, buffer: [*]u8, size: u32, read: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn WriteFile(handle: ?*anyopaque, buffer: [*]const u8, size: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn CloseHandle(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn DeviceIoControl(
        handle: ?*anyopaque,
        code: u32,
        in: ?*const anyopaque,
        in_size: u32,
        out: ?*anyopaque,
        out_size: u32,
        returned: ?*u32,
        overlapped: ?*anyopaque,
    ) callconv(.winapi) i32;
};

// --- tests --------------------------------------------------------------------------

test "folders that can't be moved are refused" {
    try std.testing.expectEqual(@as(?Refusal, .drive_root), checkSource("C:\\"));
    try std.testing.expectEqual(@as(?Refusal, .windows_folder), checkSource("C:\\Windows\\System32"));
    try std.testing.expectEqual(@as(?Refusal, .store_apps), checkSource("C:\\Program Files\\WindowsApps\\Some.App"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("C:\\Program Files"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("c:\\users\\"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("C:\\$Recycle.Bin\\S-1-5"));
    try std.testing.expectEqual(@as(?Refusal, .user_profile), checkSource("C:\\Users\\me"));
    try std.testing.expectEqual(@as(?Refusal, .in_moved_folder), checkSource("D:\\Moved Apps\\Game"));
    try std.testing.expectEqual(@as(?Refusal, .already_moved), checkSource("C:\\Games\\Old.dm-moving"));
}

test "app and game folders can be moved" {
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Program Files\\Old App"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Program Files (x86)\\Steam\\steamapps\\common\\Game"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Users\\me\\AppData\\Local\\Programs\\Tool"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Games"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\ProgramData\\Vendor\\"));
}

test "the destination is the folder's name under Moved Apps" {
    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("D:\\Moved Apps\\Old Game", destinationFor(&buf, 'd', "C:\\Games\\Old Game\\").?);
    try std.testing.expectEqual(@as(?[]const u8, null), destinationFor(&buf, 'D', "C:\\"));
}

test "drives are judged by type, file system and space" {
    const gb: u64 = 1 << 30;
    try std.testing.expectEqual(@as(?Target.Problem, null), judge('D', 'C', true, "NTFS", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .same_drive), judge('c', 'C', true, "NTFS", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .not_fixed), judge('E', 'C', false, "", 0, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .not_ntfs), judge('F', 'C', true, "exFAT", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .low_space), judge('G', 'C', true, "NTFS", 10 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, null), judge('H', 'C', true, "ReFS", 12 * gb, 10 * gb).problem);
}

test "the junction data names the target twice, after its header" {
    const target = std.unicode.utf8ToUtf16LeStringLiteral("D:\\X");
    var out: [64]u8 = undefined;
    const size = mountPointData(&out, target).?;
    // Header 8, mount point fields 8, "\??\D:\X" (8 units) + 0, "D:\X" (4) + 0.
    try std.testing.expectEqual(@as(usize, 16 + 18 + 10), size);
    try std.testing.expectEqual(reparse_tag_mount_point, std.mem.readInt(u32, out[0..4], .little));
    try std.testing.expectEqual(@as(u16, @intCast(size - 8)), std.mem.readInt(u16, out[4..6], .little));
    try std.testing.expectEqual(@as(u16, 16), std.mem.readInt(u16, out[10..12], .little));
    try std.testing.expectEqual(@as(u16, 18), std.mem.readInt(u16, out[12..14], .little));
    try std.testing.expectEqual(@as(u16, 8), std.mem.readInt(u16, out[14..16], .little));
    try std.testing.expectEqual(@as(u16, '\\'), std.mem.readInt(u16, out[16..18], .little));
    try std.testing.expectEqual(@as(u16, '?'), std.mem.readInt(u16, out[18..20], .little));
    try std.testing.expectEqual(@as(u16, 'D'), std.mem.readInt(u16, out[24..26], .little));
    try std.testing.expectEqual(@as(u16, 0), std.mem.readInt(u16, out[32..34], .little));
    try std.testing.expectEqual(@as(u16, 'D'), std.mem.readInt(u16, out[34..36], .little));
    try std.testing.expectEqual(@as(?usize, null), mountPointData(out[0..20], target));
}

/// A file system that only records what was done, and fails where told.
const FakeFs = struct {
    exists: bool = false,
    fail_release: bool = false,
    fail_copy: bool = false,
    cancel_during_copy: bool = false,
    fail_verify: bool = false,
    fail_link: bool = false,
    fail_restore: bool = false,
    low_space: bool = false,
    fail_record: bool = false,
    leftovers: u64 = 0,
    // What state the folder ended in.
    released: bool = false,
    copied: bool = false,
    linked: bool = false,
    original_removed: bool = false,

    fn prepare(self: *FakeFs, _: *Job) ?Failure {
        if (self.exists) return .{ .step = .destination_exists, .code = 183 };
        if (self.low_space) return .{ .step = .low_space, .code = 112 };
        return null;
    }
    fn release(self: *FakeFs) ?u32 {
        if (self.fail_release) return 32;
        self.released = true;
        return null;
    }
    fn copy(self: *FakeFs, job: *Job) ?Failure {
        self.copied = true;
        if (self.cancel_during_copy) job.requestCancel();
        return if (self.fail_copy) .{ .step = .copy, .code = 112 } else null;
    }
    fn verify(self: *FakeFs) ?Failure {
        return if (self.fail_verify) .{ .step = .verify, .code = 0 } else null;
    }
    fn finish(self: *FakeFs) ?u32 {
        if (self.fail_link) return 4390;
        self.linked = true;
        return null;
    }
    fn removeCopy(self: *FakeFs) void {
        self.copied = false;
    }
    fn restore(self: *FakeFs) bool {
        if (self.fail_restore) return false;
        self.released = false;
        return true;
    }
    fn record(self: *FakeFs) bool {
        return !self.fail_record;
    }
    fn removeOriginal(self: *FakeFs) u64 {
        self.original_removed = true;
        return self.leftovers;
    }
};

fn testJob() Job {
    return .{ .gpa = std.testing.allocator, .source = "C:\\Games\\Old", .destination = "D:\\Moved Apps\\Old" };
}

test "a move copies, links, then frees the original" {
    var fs: FakeFs = .{ .leftovers = 2 };
    var job = testJob();
    const outcome = runSteps(&fs, &job);
    try std.testing.expectEqual(@as(u64, 2), outcome.moved.leftover_files);
    try std.testing.expect(outcome.moved.recorded);
    try std.testing.expect(fs.copied and fs.linked and fs.original_removed);
    try std.testing.expectEqual(Phase.cleaning, job.currentPhase());
}

test "nothing changes when the folder can't be let go of or the destination exists" {
    var busy: FakeFs = .{ .fail_release = true };
    var job = testJob();
    var outcome = runSteps(&busy, &job);
    try std.testing.expectEqual(Step.release, outcome.failed.step);
    try std.testing.expectEqual(@as(u32, 32), outcome.failed.code);
    try std.testing.expect(outcome.failed.restored and !busy.copied);

    var taken: FakeFs = .{ .exists = true };
    outcome = runSteps(&taken, &job);
    try std.testing.expectEqual(Step.destination_exists, outcome.failed.step);
    try std.testing.expect(!taken.released and !taken.copied);

    var full: FakeFs = .{ .low_space = true };
    outcome = runSteps(&full, &job);
    try std.testing.expectEqual(Step.low_space, outcome.failed.step);
    try std.testing.expect(outcome.failed.restored and !full.released);
}

test "a move that can't be noted still finishes" {
    var fs: FakeFs = .{ .fail_record = true };
    var job = testJob();
    const outcome = runSteps(&fs, &job);
    try std.testing.expect(!outcome.moved.recorded);
    try std.testing.expect(fs.linked and fs.original_removed);
}

test "records are added, replaced and removed by folder name" {
    const gpa = std.testing.allocator;
    const one = try updateRecords(gpa, "", "Game", .{ .name = "Game", .original = "C:\\Games\\Game" });
    defer gpa.free(one);
    try std.testing.expect(std.mem.startsWith(u8, one, "#"));
    const two = try updateRecords(gpa, one, "Tool", .{ .name = "Tool", .original = "C:\\Tools\\Tool" });
    defer gpa.free(two);
    // Moving a folder of the same name again replaces its record.
    const again = try updateRecords(gpa, two, "game", .{ .name = "Game", .original = "E:\\Game" });
    defer gpa.free(again);

    var it = readRecords(again);
    const first = it.next().?;
    try std.testing.expectEqualStrings("Tool", first.name);
    try std.testing.expectEqualStrings("C:\\Tools\\Tool", first.original);
    try std.testing.expectEqualStrings("E:\\Game", it.next().?.original);
    try std.testing.expectEqual(@as(?Record, null), it.next());

    const back = try updateRecords(gpa, again, "TOOL", null);
    defer gpa.free(back);
    const none = try updateRecords(gpa, back, "Game", null);
    defer gpa.free(none);
    try std.testing.expectEqual(@as(usize, 0), none.len);
}

test "lines that aren't records are skipped" {
    var it = readRecords("# note\n\nno tab here\n\tC:\\x\nA\tC:\\A\r\nB\tC:\n");
    try std.testing.expectEqualStrings("A", it.next().?.name);
    try std.testing.expectEqual(@as(?Record, null), it.next());
}

test "a junction's target is read back from its data" {
    const target = std.unicode.utf8ToUtf16LeStringLiteral("D:\\Moved Apps\\Game");
    var data: [128]u8 = undefined;
    const size = mountPointData(&data, target).?;
    var out: [64]u16 = undefined;
    try std.testing.expectEqualSlices(u16, target, mountPointTarget(data[0..size], &out).?);
    try std.testing.expectEqual(@as(?[]const u16, null), mountPointTarget(data[0..20], &out));
    std.mem.writeInt(u32, data[0..4], 0xA000000C, .little); // a symbolic link
    try std.testing.expectEqual(@as(?[]const u16, null), mountPointTarget(data[0..size], &out));
}

test "the moved folder is found by its old path" {
    var list: MovedList = .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    defer list.deinit();
    try list.items.append(list.arena.allocator(), .{ .path = "D:\\Moved Apps\\Old", .name = "Old", .original = "C:\\Games\\Old", .state = .linked });
    try std.testing.expect(list.find("c:\\games\\old\\") != null);
    try std.testing.expect(list.find("C:\\Games\\Older") == null);
    try std.testing.expect(list.find("") == null);
}

test "a failure after the rename deletes the copy and puts the folder back" {
    const cases = [_]struct { fs: FakeFs, step: Step }{
        .{ .fs = .{ .fail_copy = true }, .step = .copy },
        .{ .fs = .{ .fail_verify = true }, .step = .verify },
        .{ .fs = .{ .fail_link = true }, .step = .link },
    };
    for (cases) |case| {
        var fs = case.fs;
        var job = testJob();
        const outcome = runSteps(&fs, &job);
        try std.testing.expectEqual(case.step, outcome.failed.step);
        try std.testing.expect(outcome.failed.restored);
        try std.testing.expect(!fs.copied and !fs.released and !fs.linked and !fs.original_removed);
        try std.testing.expectEqual(Phase.undoing, job.currentPhase());
    }
}

test "cancelling undoes the move, and a failed undo is reported" {
    var fs: FakeFs = .{ .cancel_during_copy = true };
    var job = testJob();
    var outcome = runSteps(&fs, &job);
    try std.testing.expect(outcome.cancelled.restored);
    try std.testing.expect(!fs.copied and !fs.released and !fs.linked);

    var stuck: FakeFs = .{ .fail_link = true, .fail_restore = true };
    job = testJob();
    outcome = runSteps(&stuck, &job);
    try std.testing.expect(!outcome.failed.restored);
    try std.testing.expect(!stuck.original_removed);
}
