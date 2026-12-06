//! Duplicate files: files with the same contents, in one folder and every
//! folder inside it.
//!
//! The folder is walked afresh (it need not be in the scan), and only files
//! that could be duplicates are read:
//!   1. List every file of `min_size` or more.
//!   2. Group them by size. A file with a size of its own has no duplicate.
//!   3. In each group, hash the first 64 KB of each file (BLAKE3).
//!   4. Where those match, hash the whole file. Files with the same size and
//!      the same hash are duplicates.
//! The grouping is pure over a `source` that hashes files, so it is tested
//! with a fake one. Links are never followed.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const file_types = @import("file_types.zig");

/// Smaller files are skipped: there are many, and they free little.
pub const min_size: u64 = 64 * 1024;
/// How much of each file is compared first.
const head_bytes: u64 = 64 * 1024;

pub const Hash = [32]u8;

pub const File = struct {
    /// Full path. Owned by the job's arena.
    path: []const u8,
    size: u64,
    /// Last change, in Unix seconds; 0 if unknown.
    modified: i64,

    pub fn name(self: File) []const u8 {
        const slash = std.mem.lastIndexOfAny(u8, self.path, "\\/") orelse return self.path;
        return self.path[slash + 1 ..];
    }
};

/// Files with the same contents; the oldest first.
pub const Group = struct {
    size: u64,
    files: std.ArrayList(File),

    /// Bytes freed by keeping one copy.
    pub fn wasted(self: Group) u64 {
        return self.size * (self.files.items.len -| 1);
    }

    pub fn kind(self: Group) file_types.Kind {
        return file_types.kindOf(self.files.items[0].name());
    }
};

/// Shared with the UI while a search runs.
pub const Progress = struct {
    cancel: std.atomic.Value(bool) = .init(false),
    files_found: std.atomic.Value(u64) = .init(0),
    /// Bytes that may need reading, once the files are grouped by size.
    bytes_to_read: std.atomic.Value(u64) = .init(0),
    bytes_read: std.atomic.Value(u64) = .init(0),
    /// Files that couldn't be read, and so weren't compared.
    unreadable: std.atomic.Value(u64) = .init(0),

    pub fn cancelled(self: *const Progress) bool {
        return self.cancel.load(.acquire);
    }
};

/// Sort `files` into groups of duplicates, largest waste first. Paths are
/// read through `source.hash(path, limit) ?Hash`, which hashes the first
/// `limit` bytes (all of them when `limit` is null) and returns null when
/// the file can't be read. Groups live in `arena`.
pub fn findGroups(arena: std.mem.Allocator, files: []File, source: anytype, progress: *Progress) error{ OutOfMemory, Cancelled }!std.ArrayList(Group) {
    var groups: std.ArrayList(Group) = .empty;
    std.mem.sort(File, files, {}, struct {
        fn lessThan(_: void, a: File, b: File) bool {
            return a.size > b.size;
        }
    }.lessThan);

    // Only files sharing a size can be duplicates; that bounds the reading.
    var to_read: u64 = 0;
    var it = sameSize(files);
    while (it.next()) |run| to_read += run[0].size * run.len;
    progress.bytes_to_read.store(to_read, .release);

    const Hashed = struct { file: File, hash: Hash };
    var hashed: std.ArrayList(Hashed) = .empty;
    var full: std.ArrayList(Hashed) = .empty;
    it = sameSize(files);
    while (it.next()) |run| {
        // 1. The start of each file.
        hashed.clearRetainingCapacity();
        const whole = run[0].size <= head_bytes;
        for (run) |file| {
            if (progress.cancelled()) return error.Cancelled;
            const hash = source.hash(file.path, if (whole) null else head_bytes) orelse {
                _ = progress.unreadable.fetchAdd(1, .monotonic);
                continue;
            };
            _ = progress.bytes_read.fetchAdd(@min(file.size, head_bytes), .monotonic);
            try hashed.append(arena, .{ .file = file, .hash = hash });
        }
        sortByHash(Hashed, hashed.items);

        // 2. Where the starts match, the whole file.
        var start: usize = 0;
        while (start < hashed.items.len) {
            const end = runEnd(Hashed, hashed.items, start);
            defer start = end;
            if (end - start < 2) continue;
            if (whole) {
                try addGroup(arena, &groups, Hashed, hashed.items[start..end]);
                continue;
            }
            full.clearRetainingCapacity();
            for (hashed.items[start..end]) |h| {
                if (progress.cancelled()) return error.Cancelled;
                const hash = source.hash(h.file.path, null) orelse {
                    _ = progress.unreadable.fetchAdd(1, .monotonic);
                    continue;
                };
                _ = progress.bytes_read.fetchAdd(h.file.size -| head_bytes, .monotonic);
                try full.append(arena, .{ .file = h.file, .hash = hash });
            }
            sortByHash(Hashed, full.items);
            var s: usize = 0;
            while (s < full.items.len) {
                const e = runEnd(Hashed, full.items, s);
                if (e - s >= 2) try addGroup(arena, &groups, Hashed, full.items[s..e]);
                s = e;
            }
        }
    }

    std.mem.sort(Group, groups.items, {}, struct {
        fn lessThan(_: void, a: Group, b: Group) bool {
            if (a.wasted() != b.wasted()) return a.wasted() > b.wasted();
            return a.files.items.len > b.files.items.len;
        }
    }.lessThan);
    return groups;
}

fn addGroup(arena: std.mem.Allocator, groups: *std.ArrayList(Group), comptime T: type, items: []const T) !void {
    var group: Group = .{ .size = items[0].file.size, .files = .empty };
    for (items) |item| try group.files.append(arena, item.file);
    std.mem.sort(File, group.files.items, {}, struct {
        fn lessThan(_: void, a: File, b: File) bool {
            if (a.modified != b.modified) return a.modified < b.modified;
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.lessThan);
    try groups.append(arena, group);
}

fn sortByHash(comptime T: type, items: []T) void {
    std.mem.sort(T, items, {}, struct {
        fn lessThan(_: void, a: T, b: T) bool {
            return std.mem.lessThan(u8, &a.hash, &b.hash);
        }
    }.lessThan);
}

/// The end of the run of equal hashes that starts at `start`.
fn runEnd(comptime T: type, items: []const T, start: usize) usize {
    var end = start + 1;
    while (end < items.len and std.mem.eql(u8, &items[end].hash, &items[start].hash)) end += 1;
    return end;
}

/// Runs of two or more files of the same size, in `files` sorted by size.
const SizeRuns = struct {
    files: []File,
    at: usize = 0,

    fn next(self: *SizeRuns) ?[]File {
        while (self.at < self.files.len) {
            const start = self.at;
            while (self.at < self.files.len and self.files[self.at].size == self.files[start].size) self.at += 1;
            if (self.at - start >= 2) return self.files[start..self.at];
        }
        return null;
    }
};

fn sameSize(files: []File) SizeRuns {
    return .{ .files = files };
}

// --- where to look ----------------------------------------------------------------

/// A folder suggested for a search, such as the user's Pictures.
pub const Place = struct {
    label: []const u8,
    /// Owned by the arena passed to `places`.
    path: []const u8,
};

/// The user's Pictures, Videos (Movies on macOS) and Downloads folders,
/// those that exist.
pub fn places(arena: std.mem.Allocator, io: Io) ![]Place {
    var out: std.ArrayList(Place) = .empty;
    if (builtin.os.tag == .windows) {
        const known = [_]struct { label: []const u8, id: win32.Guid }{
            .{ .label = "Pictures", .id = win32.folder_pictures },
            .{ .label = "Videos", .id = win32.folder_videos },
            .{ .label = "Downloads", .id = win32.folder_downloads },
        };
        for (known) |k| {
            var wide: ?[*:0]u16 = null;
            if (win32.SHGetKnownFolderPath(&k.id, 0, null, &wide) != 0) continue;
            defer win32.CoTaskMemFree(wide);
            const units = std.mem.span(wide orelse continue);
            const path = try arena.alloc(u8, units.len * 3);
            const n = std.unicode.wtf16LeToWtf8(path, units);
            try addIfFolder(arena, io, &out, k.label, path[0..n]);
        }
    } else {
        const home = std.mem.span(std.c.getenv("HOME") orelse return out.items);
        const names = if (builtin.os.tag == .macos)
            [_][]const u8{ "Pictures", "Movies", "Downloads" }
        else
            [_][]const u8{ "Pictures", "Videos", "Downloads" };
        for (names) |n| try addIfFolder(arena, io, &out, n, try join(arena, home, n));
    }
    return out.items;
}

fn addIfFolder(arena: std.mem.Allocator, io: Io, out: *std.ArrayList(Place), label: []const u8, path: []const u8) !void {
    var dir = Io.Dir.openDirAbsolute(io, path, .{}) catch return;
    dir.close(io);
    try out.append(arena, .{ .label = label, .path = path });
}

const win32 = struct {
    const Guid = extern struct { a: u32, b: u16, c: u16, d: [8]u8 };
    const folder_pictures: Guid = .{ .a = 0x33E28130, .b = 0x4E1E, .c = 0x4676, .d = .{ 0x83, 0x5A, 0x98, 0x39, 0x5C, 0x3B, 0xC3, 0xBB } };
    const folder_videos: Guid = .{ .a = 0x18989B1D, .b = 0x99B5, .c = 0x455B, .d = .{ 0x84, 0x1C, 0xAB, 0x7C, 0x74, 0xE4, 0xDD, 0xFC } };
    const folder_downloads: Guid = .{ .a = 0x374DE290, .b = 0x123F, .c = 0x4565, .d = .{ 0x91, 0x64, 0x39, 0xC4, 0x92, 0x5E, 0x46, 0x7B } };

    extern "shell32" fn SHGetKnownFolderPath(id: *const Guid, flags: u32, token: ?*anyopaque, path: *?[*:0]u16) callconv(.winapi) i32;
    extern "ole32" fn CoTaskMemFree(ptr: ?*anyopaque) callconv(.winapi) void;
};

// --- running a search -----------------------------------------------------------

pub const Phase = enum(u8) { listing, comparing, done };

pub const Outcome = enum { found, cancelled, unreadable_folder, out_of_memory };

/// A search, run on its own thread with `run`. The UI reads `progress` and
/// `phase` while it runs, and the rest once `done` is set.
pub const Job = struct {
    gpa: std.mem.Allocator,
    /// The folder to search. Owned by the job.
    folder: []const u8,
    arena: std.heap.ArenaAllocator,
    progress: Progress = .{},
    phase: std.atomic.Value(u8) = .init(@intFromEnum(Phase.listing)),
    done: std.atomic.Value(bool) = .init(false),
    outcome: Outcome = .found,
    /// Valid once `done` with `.found`. In `arena`.
    groups: std.ArrayList(Group) = .empty,
    /// How many files were compared (of `min_size` or more).
    files_checked: usize = 0,

    pub fn init(gpa: std.mem.Allocator, folder: []const u8) !*Job {
        const job = try gpa.create(Job);
        errdefer gpa.destroy(job);
        job.* = .{ .gpa = gpa, .folder = try gpa.dupe(u8, folder), .arena = std.heap.ArenaAllocator.init(gpa) };
        return job;
    }

    pub fn deinit(self: *Job) void {
        self.arena.deinit();
        self.gpa.free(self.folder);
        self.gpa.destroy(self);
    }

    pub fn currentPhase(self: *const Job) Phase {
        return @enumFromInt(self.phase.load(.acquire));
    }

    pub fn run(self: *Job) void {
        self.outcome = self.search();
        self.phase.store(@intFromEnum(Phase.done), .release);
        self.done.store(true, .release);
    }

    fn search(self: *Job) Outcome {
        var threaded = Io.Threaded.init(self.gpa, .{});
        defer threaded.deinit();
        const io = threaded.io();
        const a = self.arena.allocator();

        var files: std.ArrayList(File) = .empty;
        listFiles(io, a, self.folder, &self.progress, &files) catch |err| return switch (err) {
            error.OutOfMemory => .out_of_memory,
            error.Cancelled => .cancelled,
            error.Unreadable => .unreadable_folder,
        };
        self.files_checked = files.items.len;
        self.phase.store(@intFromEnum(Phase.comparing), .release);
        var source: FileSource = .{ .io = io, .progress = &self.progress };
        self.groups = findGroups(a, files.items, &source, &self.progress) catch |err| return switch (err) {
            error.OutOfMemory => .out_of_memory,
            error.Cancelled => .cancelled,
        };
        return .found;
    }

    /// Bytes freed by keeping one copy of everything found.
    pub fn wasted(self: *const Job) u64 {
        var sum: u64 = 0;
        for (self.groups.items) |g| sum += g.wasted();
        return sum;
    }
};

/// Every file of `min_size` or more under `root`, without following links.
fn listFiles(io: Io, arena: std.mem.Allocator, root: []const u8, progress: *Progress, out: *std.ArrayList(File)) error{ OutOfMemory, Cancelled, Unreadable }!void {
    var pending: std.ArrayList([]const u8) = .empty;
    try pending.append(arena, root);
    var first = true;
    while (pending.pop()) |path| {
        if (progress.cancelled()) return error.Cancelled;
        var dir = Io.Dir.openDirAbsolute(io, path, .{ .iterate = true, .follow_symlinks = false }) catch {
            if (first) return error.Unreadable;
            continue;
        };
        first = false;
        defer dir.close(io);
        var it = dir.iterate();
        while (true) {
            const entry = (it.next(io) catch break) orelse break;
            switch (entry.kind) {
                .directory => try pending.append(arena, try join(arena, path, entry.name)),
                .file => {
                    const st = dir.statFile(io, entry.name, .{ .follow_symlinks = false }) catch continue;
                    if (st.size < min_size) continue;
                    try out.append(arena, .{ .path = try join(arena, path, entry.name), .size = st.size, .modified = st.mtime.toSeconds() });
                    _ = progress.files_found.fetchAdd(1, .monotonic);
                },
                else => {},
            }
        }
    }
}

fn join(arena: std.mem.Allocator, dir: []const u8, name: []const u8) ![]const u8 {
    const sep = std.fs.path.sep;
    if (dir.len > 0 and (dir[dir.len - 1] == sep or dir[dir.len - 1] == '/')) return std.fmt.allocPrint(arena, "{s}{s}", .{ dir, name });
    return std.fmt.allocPrint(arena, "{s}{c}{s}", .{ dir, sep, name });
}

/// Hashes real files.
const FileSource = struct {
    io: Io,
    progress: *Progress,
    buf: [64 * 1024]u8 = undefined,

    fn hash(self: *FileSource, path: []const u8, limit: ?u64) ?Hash {
        const file = Io.Dir.cwd().openFile(self.io, path, .{}) catch return null;
        defer file.close(self.io);
        var hasher = std.crypto.hash.Blake3.init(.{});
        var left: u64 = limit orelse std.math.maxInt(u64);
        while (left > 0) {
            if (self.progress.cancelled()) return null;
            const want: usize = @intCast(@min(left, self.buf.len));
            const n = file.readStreaming(self.io, &.{self.buf[0..want]}) catch |err| switch (err) {
                error.EndOfStream => break,
                else => return null,
            };
            if (n == 0) break;
            hasher.update(self.buf[0..n]);
            left -= n;
        }
        var out: Hash = undefined;
        hasher.final(&out);
        return out;
    }
};

// --- tests --------------------------------------------------------------------

/// Hashes the contents named for each path; a missing path is unreadable.
const FakeSource = struct {
    contents: []const struct { path: []const u8, bytes: []const u8 },
    reads: usize = 0,

    fn hash(self: *FakeSource, path: []const u8, limit: ?u64) ?Hash {
        for (self.contents) |c| {
            if (!std.mem.eql(u8, c.path, path)) continue;
            self.reads += 1;
            const n: usize = @intCast(@min(c.bytes.len, limit orelse c.bytes.len));
            var out: Hash = undefined;
            std.crypto.hash.Blake3.hash(c.bytes[0..n], &out, .{});
            return out;
        }
        return null;
    }
};

test "files with the same contents are grouped, largest waste first" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const big = try a.alloc(u8, head_bytes + 10);
    @memset(big, 'B');
    const big_other = try a.dupe(u8, big);
    @memcpy(big_other[head_bytes..], "different!");
    var source: FakeSource = .{
        .contents = &.{
            .{ .path = "/a/photo.jpg", .bytes = "same photo" },
            .{ .path = "/b/photo (1).jpg", .bytes = "same photo" },
            .{ .path = "/c/photo copy.jpg", .bytes = "same photo" },
            .{ .path = "/a/note.txt", .bytes = "sameXphoto" }, // same size, other bytes
            .{ .path = "/a/video.mp4", .bytes = big },
            .{ .path = "/b/video.mp4", .bytes = big },
            .{ .path = "/b/edit.mp4", .bytes = big_other }, // same start and size, other end
            .{ .path = "/a/alone.bin", .bytes = "unique size" },
        },
    };
    var files = [_]File{
        .{ .path = "/b/photo (1).jpg", .size = 10, .modified = 300 },
        .{ .path = "/a/photo.jpg", .size = 10, .modified = 100 },
        .{ .path = "/c/photo copy.jpg", .size = 10, .modified = 200 },
        .{ .path = "/a/note.txt", .size = 10, .modified = 100 },
        .{ .path = "/a/video.mp4", .size = big.len, .modified = 5 },
        .{ .path = "/b/video.mp4", .size = big.len, .modified = 6 },
        .{ .path = "/b/edit.mp4", .size = big.len, .modified = 7 },
        .{ .path = "/a/alone.bin", .size = 11, .modified = 1 },
    };
    var progress: Progress = .{};
    const groups = try findGroups(a, &files, &source, &progress);

    try std.testing.expectEqual(@as(usize, 2), groups.items.len);
    const video = groups.items[0];
    try std.testing.expectEqual(@as(usize, 2), video.files.items.len);
    try std.testing.expectEqual(@as(u64, big.len), video.wasted());
    try std.testing.expectEqual(file_types.Kind.video, video.kind());
    const photos = groups.items[1];
    try std.testing.expectEqual(@as(usize, 3), photos.files.items.len);
    try std.testing.expectEqual(@as(u64, 20), photos.wasted());
    // Oldest first.
    try std.testing.expectEqualStrings("/a/photo.jpg", photos.files.items[0].path);
    try std.testing.expectEqualStrings("photo.jpg", photos.files.items[0].name());
    // The file of its own size was never read.
    try std.testing.expectEqual(@as(usize, 4 + 3 + 3), source.reads);
    try std.testing.expectEqual(@as(u64, 0), progress.unreadable.load(.monotonic));
}

test "unreadable files are counted and left out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var source: FakeSource = .{ .contents = &.{
        .{ .path = "/x", .bytes = "abc" },
        .{ .path = "/y", .bytes = "abc" },
    } };
    var files = [_]File{
        .{ .path = "/x", .size = 3, .modified = 0 },
        .{ .path = "/y", .size = 3, .modified = 0 },
        .{ .path = "/locked", .size = 3, .modified = 0 },
    };
    var progress: Progress = .{};
    const groups = try findGroups(arena.allocator(), &files, &source, &progress);
    try std.testing.expectEqual(@as(usize, 1), groups.items.len);
    try std.testing.expectEqual(@as(usize, 2), groups.items[0].files.items.len);
    try std.testing.expectEqual(@as(u64, 1), progress.unreadable.load(.monotonic));
    try std.testing.expectEqual(@as(u64, 9), progress.bytes_to_read.load(.monotonic));
}

test "a cancelled search stops" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var source: FakeSource = .{ .contents = &.{} };
    var files = [_]File{
        .{ .path = "/x", .size = 3, .modified = 0 },
        .{ .path = "/y", .size = 3, .modified = 0 },
    };
    var progress: Progress = .{};
    progress.cancel.store(true, .release);
    try std.testing.expectError(error.Cancelled, findGroups(arena.allocator(), &files, &source, &progress));
}
