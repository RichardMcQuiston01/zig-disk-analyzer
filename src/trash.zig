//! Moving items to the Trash on Linux and macOS.
//!
//! Linux follows the freedesktop.org Trash specification, which GNOME, KDE
//! and other desktops share, so trashed items show up in the file manager's
//! Trash and can be restored from there:
//!
//!   * Items on the same drive as the home folder go to the home trash,
//!     `$XDG_DATA_HOME/Trash` (normally `~/.local/share/Trash`).
//!   * Items on other drives go to that drive's own trash,
//!     `<mount point>/.Trash-<uid>`, since moving them home would copy them.
//!
//! Each item is renamed into `files/`, with a matching
//! `info/<name>.trashinfo` file recording where it came from and when.
//!
//! macOS asks Foundation's `NSFileManager trashItemAtURL`, the same call
//! Finder uses, so **Put Back** works. Foundation is loaded at run time, so
//! the build needs no extra frameworks.
//!
//! Errors are reported as POSIX-style codes (`code`), shown by `describe`.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

pub const code = struct {
    pub const not_found: u32 = 2;
    pub const no_memory: u32 = 12;
    pub const access_denied: u32 = 13;
    pub const busy: u32 = 16;
    pub const cross_device: u32 = 18;
    pub const no_space: u32 = 28;
    pub const read_only: u32 = 30;
    /// There is no trash to move it to (no home folder, or a drive without
    /// one).
    pub const no_trash: u32 = 0x1001;
    pub const unknown: u32 = 0xFFFF;
};

pub const Result = union(enum) {
    trashed,
    failed: u32,
};

pub fn supported() bool {
    return builtin.os.tag == .linux or builtin.os.tag == .macos;
}

/// Move `path` (absolute; file or folder) to the Trash. Blocks until done,
/// so call it from a worker thread. `local_seconds` is the current local
/// time as Unix seconds, recorded as the deletion date on Linux.
pub fn moveToTrash(gpa: std.mem.Allocator, io: Io, path: []const u8, local_seconds: i64) Result {
    return switch (builtin.os.tag) {
        .linux => linuxTrash(gpa, io, path, local_seconds),
        .macos => macTrash(gpa, path),
        else => .{ .failed = code.no_trash },
    };
}

/// Human-readable text for an error code from `moveToTrash`.
pub fn describe(err_code: u32) []const u8 {
    return switch (err_code) {
        code.not_found => "the item no longer exists",
        code.no_memory => "not enough memory",
        code.access_denied => "access denied (it may belong to another user or the system)",
        code.busy => "the item is in use",
        code.cross_device => "the drive it is on has no Trash this app can use",
        code.no_space => "the drive is full",
        code.read_only => "the drive is read-only",
        code.no_trash => "there is no Trash for this drive",
        else => "the system reported an error",
    };
}

// --- Linux ---------------------------------------------------------------------

fn linuxTrash(gpa: std.mem.Allocator, io: Io, path: []const u8, local_seconds: i64) Result {
    const cwd = Io.Dir.cwd();
    _ = cwd.statFile(io, path, .{ .follow_symlinks = false }) catch |err| return .{ .failed = codeOf(err) };

    // The home trash first: a rename, so it is instant if the item is on
    // the same drive.
    if (homeTrashAlloc(gpa)) |home_trash| {
        defer gpa.free(home_trash);
        switch (trashInto(io, path, home_trash, path, local_seconds)) {
            .trashed => return .trashed,
            .failed => |c| if (c != code.cross_device) return .{ .failed = c },
        }
    }

    // Another drive: use its own trash, at the top of the drive.
    const mounts = readProcFile(gpa, io, "/proc/self/mountinfo") orelse return .{ .failed = code.cross_device };
    defer gpa.free(mounts);
    var top_buf: [std.fs.max_path_bytes]u8 = undefined;
    const top = mountPointOf(mounts, path, &top_buf) orelse return .{ .failed = code.cross_device };
    const trash_dir = std.fmt.allocPrint(gpa, "{s}/.Trash-{d}", .{
        std.mem.trimEnd(u8, top, "/"),
        std.os.linux.getuid(),
    }) catch return .{ .failed = code.no_memory };
    defer gpa.free(trash_dir);
    // In a drive's own trash, the recorded path is relative to the drive.
    const relative = std.mem.trimStart(u8, path[top.len..], "/");
    return trashInto(io, path, trash_dir, relative, local_seconds);
}

/// Read a `/proc` file. These report a size of 0, so read until the end
/// instead of trusting the size. Null if it can't be read.
fn readProcFile(gpa: std.mem.Allocator, io: Io, path: []const u8) ?[]u8 {
    const file = Io.Dir.cwd().openFile(io, path, .{}) catch return null;
    defer file.close(io);
    var bytes: std.ArrayList(u8) = .empty;
    const max_len = 4 << 20;
    while (bytes.items.len < max_len) {
        bytes.ensureUnusedCapacity(gpa, 16 * 1024) catch {
            bytes.deinit(gpa);
            return null;
        };
        const free = bytes.unusedCapacitySlice();
        const n = file.readStreaming(io, &.{free}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => {
                bytes.deinit(gpa);
                return null;
            },
        };
        if (n == 0) break;
        bytes.items.len += n;
    }
    return bytes.toOwnedSlice(gpa) catch {
        bytes.deinit(gpa);
        return null;
    };
}

/// `$XDG_DATA_HOME/Trash`, or `$HOME/.local/share/Trash`. Null without a
/// home folder, or in a build without the C library (the tests).
fn homeTrashAlloc(gpa: std.mem.Allocator) ?[]u8 {
    if (!builtin.link_libc) return null;
    if (std.c.getenv("XDG_DATA_HOME")) |raw| {
        const data_home = std.mem.span(raw);
        // The spec ignores relative paths here.
        if (data_home.len > 0 and data_home[0] == '/') {
            return std.fmt.allocPrint(gpa, "{s}/Trash", .{std.mem.trimEnd(u8, data_home, "/")}) catch null;
        }
    }
    const home = std.mem.span(std.c.getenv("HOME") orelse return null);
    if (home.len == 0 or home[0] != '/') return null;
    return std.fmt.allocPrint(gpa, "{s}/.local/share/Trash", .{std.mem.trimEnd(u8, home, "/")}) catch null;
}

/// Move `path` into the trash at `trash_dir`, recording `info_path` (an
/// absolute path, or one relative to the drive for a drive's own trash).
/// Fails with `code.cross_device` when the trash is on another drive.
fn trashInto(
    io: Io,
    path: []const u8,
    trash_dir: []const u8,
    info_path: []const u8,
    local_seconds: i64,
) Result {
    const cwd = Io.Dir.cwd();
    // Private to the user, as the spec asks.
    const private: Io.File.Permissions = .fromMode(0o700);
    if (std.fs.path.dirname(trash_dir)) |parent| cwd.createDirPath(io, parent) catch |err| return .{ .failed = codeOf(err) };
    for ([_][]const u8{ "", "/files", "/info" }) |sub| {
        var dir_buf: [std.fs.max_path_bytes]u8 = undefined;
        const dir = std.fmt.bufPrint(&dir_buf, "{s}{s}", .{ trash_dir, sub }) catch return .{ .failed = code.unknown };
        cwd.createDir(io, dir, private) catch |err| switch (err) {
            error.PathAlreadyExists => {},
            else => return .{ .failed = codeOf(err) },
        };
    }

    var info_buf: [4096 * 3 + 128]u8 = undefined;
    const info = trashInfo(&info_buf, info_path, local_seconds) orelse return .{ .failed = code.unknown };

    // Claim a free name by creating its info file, which fails if it
    // exists, so two apps trashing at once can't take the same name.
    const base = std.fs.path.basename(path);
    var name_buf: [std.fs.max_name_bytes + 16]u8 = undefined;
    var info_file_buf: [std.fs.max_path_bytes]u8 = undefined;
    var target_buf: [std.fs.max_path_bytes]u8 = undefined;
    var attempt: u32 = 1;
    while (attempt <= max_name_attempts) : (attempt += 1) {
        const name = trashName(&name_buf, base, attempt) orelse return .{ .failed = code.unknown };
        const info_file = std.fmt.bufPrint(&info_file_buf, "{s}/info/{s}.trashinfo", .{ trash_dir, name }) catch
            return .{ .failed = code.unknown };
        const target = std.fmt.bufPrint(&target_buf, "{s}/files/{s}", .{ trash_dir, name }) catch
            return .{ .failed = code.unknown };

        const file = cwd.createFile(io, info_file, .{ .exclusive = true }) catch |err| switch (err) {
            error.PathAlreadyExists => continue,
            else => return .{ .failed = codeOf(err) },
        };
        const written = if (file.writeStreamingAll(io, info)) true else |_| false;
        file.close(io);
        if (!written) {
            cwd.deleteFile(io, info_file) catch {};
            return .{ .failed = code.no_space };
        }
        // A leftover item without its info file still holds the name.
        if (cwd.access(io, target, .{})) |_| {
            cwd.deleteFile(io, info_file) catch {};
            continue;
        } else |_| {}

        Io.Dir.rename(cwd, path, cwd, target, io) catch |err| {
            cwd.deleteFile(io, info_file) catch {};
            return .{ .failed = codeOf(err) };
        };
        return .trashed;
    }
    return .{ .failed = code.unknown };
}

const max_name_attempts = 1000;

/// The name an item takes in the trash: its own name, then "name.2",
/// "name.3" and so on when that is taken.
fn trashName(buf: []u8, base: []const u8, attempt: u32) ?[]const u8 {
    if (attempt == 1) return std.fmt.bufPrint(buf, "{s}", .{base}) catch null;
    return std.fmt.bufPrint(buf, "{s}.{d}", .{ base, attempt }) catch null;
}

/// The contents of a `.trashinfo` file.
fn trashInfo(buf: []u8, info_path: []const u8, local_seconds: i64) ?[]const u8 {
    var w: Writer = .{ .buf = buf };
    w.write("[Trash Info]\nPath=");
    for (info_path) |c| {
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "-._~/", c) != null) {
            w.write(&.{c});
        } else {
            const hex = "0123456789ABCDEF";
            w.write(&.{ '%', hex[c >> 4], hex[c & 0xF] });
        }
    }
    w.write("\nDeletionDate=");
    var date_buf: [32]u8 = undefined;
    w.write(deletionDate(&date_buf, local_seconds) orelse return null);
    w.write("\n");
    return if (w.overflow) null else buf[0..w.len];
}

const Writer = struct {
    buf: []u8,
    len: usize = 0,
    overflow: bool = false,

    fn write(self: *Writer, bytes: []const u8) void {
        if (self.len + bytes.len > self.buf.len) {
            self.overflow = true;
            return;
        }
        @memcpy(self.buf[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }
};

/// "YYYY-MM-DDThh:mm:ss", in local time as the spec asks.
fn deletionDate(buf: []u8, local_seconds: i64) ?[]const u8 {
    if (local_seconds < 0) return null;
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(local_seconds) };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}", .{
        year_day.year,
        month_day.month.numeric(),
        @as(u32, month_day.day_index) + 1,
        day_seconds.getHoursIntoDay(),
        day_seconds.getMinutesIntoHour(),
        day_seconds.getSecondsIntoMinute(),
    }) catch null;
}

/// The mount point of the drive holding `path`, from the text of
/// `/proc/self/mountinfo`: the longest mount point that contains it.
fn mountPointOf(mountinfo: []const u8, path: []const u8, out: []u8) ?[]const u8 {
    var best_len: ?usize = null;
    var lines = std.mem.splitScalar(u8, mountinfo, '\n');
    while (lines.next()) |line| {
        // Fields: id, parent id, major:minor, root, mount point, ...
        var fields = std.mem.splitScalar(u8, line, ' ');
        for (0..4) |_| _ = fields.next() orelse break;
        const escaped = fields.next() orelse continue;
        var point_buf: [std.fs.max_path_bytes]u8 = undefined;
        const point = unescapeMount(&point_buf, escaped) orelse continue;
        if (!containsPath(point, path)) continue;
        if (best_len) |len| if (point.len <= len) continue;
        if (point.len > out.len) continue;
        @memcpy(out[0..point.len], point);
        best_len = point.len;
    }
    return if (best_len) |len| out[0..len] else null;
}

/// True if `path` is `dir` or inside it.
fn containsPath(dir: []const u8, path: []const u8) bool {
    if (std.mem.eql(u8, dir, "/")) return path.len > 0 and path[0] == '/';
    if (!std.mem.startsWith(u8, path, dir)) return false;
    return path.len == dir.len or path[dir.len] == '/';
}

/// Mount points escape space, tab, newline and backslash as `\ooo`.
fn unescapeMount(buf: []u8, escaped: []const u8) ?[]const u8 {
    var len: usize = 0;
    var i: usize = 0;
    while (i < escaped.len) {
        if (len >= buf.len) return null;
        if (escaped[i] == '\\' and i + 3 < escaped.len) {
            if (std.fmt.parseInt(u8, escaped[i + 1 .. i + 4], 8)) |byte| {
                buf[len] = byte;
                len += 1;
                i += 4;
                continue;
            } else |_| {}
        }
        buf[len] = escaped[i];
        len += 1;
        i += 1;
    }
    return buf[0..len];
}

fn codeOf(err: anyerror) u32 {
    return switch (err) {
        error.FileNotFound => code.not_found,
        error.OutOfMemory, error.SystemResources => code.no_memory,
        error.AccessDenied, error.PermissionDenied => code.access_denied,
        error.FileBusy => code.busy,
        error.CrossDevice => code.cross_device,
        error.NoSpaceLeft, error.DiskQuota => code.no_space,
        error.ReadOnlyFileSystem => code.read_only,
        else => code.unknown,
    };
}

// --- macOS ---------------------------------------------------------------------

fn macTrash(gpa: std.mem.Allocator, path: []const u8) Result {
    if (!builtin.link_libc) return .{ .failed = code.no_trash };
    const path_z = gpa.allocSentinel(u8, path.len, 0) catch return .{ .failed = code.no_memory };
    defer gpa.free(path_z);
    @memcpy(path_z, path);

    const objc = std.c.dlopen("/usr/lib/libobjc.A.dylib", .{ .LAZY = true }) orelse return .{ .failed = code.no_trash };
    _ = std.c.dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", .{ .LAZY = true }) orelse
        return .{ .failed = code.no_trash };

    const Id = ?*anyopaque;
    const Sel = ?*anyopaque;
    const no_trash: Result = .{ .failed = code.no_trash };
    const get_class = symbol(*const fn ([*:0]const u8) callconv(.c) Id, objc, "objc_getClass") orelse return no_trash;
    const sel = symbol(*const fn ([*:0]const u8) callconv(.c) Sel, objc, "sel_registerName") orelse return no_trash;
    const msg_send = symbol(*const fn () callconv(.c) void, objc, "objc_msgSend") orelse return no_trash;
    const pool_push = symbol(*const fn () callconv(.c) ?*anyopaque, objc, "objc_autoreleasePoolPush") orelse return no_trash;
    const pool_pop = symbol(*const fn (?*anyopaque) callconv(.c) void, objc, "objc_autoreleasePoolPop") orelse return no_trash;

    // objc_msgSend is called through a pointer of each method's own type.
    const SendStr = *const fn (Id, Sel, [*:0]const u8) callconv(.c) Id;
    const SendObj = *const fn (Id, Sel, Id) callconv(.c) Id;
    const Send = *const fn (Id, Sel) callconv(.c) Id;
    const SendInt = *const fn (Id, Sel) callconv(.c) isize;
    const SendTrash = *const fn (Id, Sel, Id, ?*Id, *Id) callconv(.c) u8;

    const pool = pool_push();
    defer pool_pop(pool);

    const ns_path = @as(SendStr, @ptrCast(msg_send))(get_class("NSString"), sel("stringWithUTF8String:"), path_z.ptr) orelse
        return .{ .failed = code.no_memory };
    const url = @as(SendObj, @ptrCast(msg_send))(get_class("NSURL"), sel("fileURLWithPath:"), ns_path) orelse
        return .{ .failed = code.no_memory };
    const manager = @as(Send, @ptrCast(msg_send))(get_class("NSFileManager"), sel("defaultManager")) orelse
        return .{ .failed = code.no_trash };

    var ns_error: Id = null;
    const ok = @as(SendTrash, @ptrCast(msg_send))(manager, sel("trashItemAtURL:resultingItemURL:error:"), url, null, &ns_error);
    if (ok != 0) return .trashed;
    const err = ns_error orelse return .{ .failed = code.unknown };
    return .{ .failed = cocoaCode(@as(SendInt, @ptrCast(msg_send))(err, sel("code"))) };
}

fn symbol(comptime T: type, handle: *anyopaque, name: [*:0]const u8) ?T {
    return @ptrCast(@alignCast(std.c.dlsym(handle, name) orelse return null));
}

/// Foundation's file error codes (NSCocoaErrorDomain) as `code` values.
fn cocoaCode(cocoa: isize) u32 {
    return switch (cocoa) {
        4, 260 => code.not_found, // NoSuchFile, ReadNoSuchFile
        257, 513 => code.access_denied, // ReadNoPermission, WriteNoPermission
        640 => code.no_space, // WriteOutOfSpace
        642 => code.read_only, // WriteVolumeReadOnly
        3328 => code.no_trash, // FeatureUnsupported: no Trash on this volume
        else => code.unknown,
    };
}

// --- tests ---------------------------------------------------------------------

test "trash info records the encoded path and local time" {
    var buf: [256]u8 = undefined;
    // 2026-12-04 15:07:09 UTC.
    const info = trashInfo(&buf, "/home/me/My Files/50%.txt", 1796396829).?;
    try std.testing.expectEqualStrings(
        "[Trash Info]\nPath=/home/me/My%20Files/50%25.txt\nDeletionDate=2026-12-04T15:07:09\n",
        info,
    );
    var small: [20]u8 = undefined;
    try std.testing.expect(trashInfo(&small, "/x", 0) == null);
}

test "taken names get a number" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("photo.jpg", trashName(&buf, "photo.jpg", 1).?);
    try std.testing.expectEqualStrings("photo.jpg.3", trashName(&buf, "photo.jpg", 3).?);
}

test "the drive's mount point is the longest one holding the path" {
    const mountinfo =
        \\22 1 8:1 / / rw,relatime - ext4 /dev/sda1 rw
        \\30 22 8:17 / /media/usb rw - vfat /dev/sdb1 rw
        \\31 22 8:33 / /media/usb\040stick rw - vfat /dev/sdc1 rw
        \\32 22 0:5 / /home rw - ext4 /dev/sda2 rw
    ;
    var buf: [256]u8 = undefined;
    try std.testing.expectEqualStrings("/media/usb", mountPointOf(mountinfo, "/media/usb/a.txt", &buf).?);
    try std.testing.expectEqualStrings("/media/usb stick", mountPointOf(mountinfo, "/media/usb stick/b", &buf).?);
    try std.testing.expectEqualStrings("/home", mountPointOf(mountinfo, "/home/me", &buf).?);
    // "/homework" is not inside "/home".
    try std.testing.expectEqualStrings("/", mountPointOf(mountinfo, "/homework/x", &buf).?);
    try std.testing.expect(mountPointOf("", "/x", &buf) == null);
}

test "an item moves into the trash with its info file" {
    if (builtin.os.tag != .linux) return;
    const gpa = std.testing.allocator;
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();
    // A folder of its own: these tests also run where other files import this one.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = tmp.dir;

    const base = "ztmp_trash_test";
    cwd.deleteTree(io, base) catch {};
    defer cwd.deleteTree(io, base) catch {};
    try cwd.createDirPath(io, base ++ "/stuff/folder");
    try cwd.writeFile(io, .{ .sub_path = base ++ "/stuff/notes.txt", .data = "one" });
    try cwd.writeFile(io, .{ .sub_path = base ++ "/stuff/folder/inside.txt", .data = "two" });

    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const abs_len = try cwd.realPathFile(io, base, &path_buf);
    const abs = path_buf[0..abs_len];
    const trash_dir = try std.fmt.allocPrint(gpa, "{s}/Trash", .{abs});
    defer gpa.free(trash_dir);
    const notes = try std.fmt.allocPrint(gpa, "{s}/stuff/notes.txt", .{abs});
    defer gpa.free(notes);
    const folder = try std.fmt.allocPrint(gpa, "{s}/stuff/folder", .{abs});
    defer gpa.free(folder);

    try std.testing.expectEqual(Result.trashed, trashInto(io, notes, trash_dir, notes, 0));
    try std.testing.expectEqual(Result.trashed, trashInto(io, folder, trash_dir, folder, 0));
    try std.testing.expectError(error.FileNotFound, cwd.access(io, base ++ "/stuff/notes.txt", .{}));
    try cwd.access(io, base ++ "/Trash/files/notes.txt", .{});
    try cwd.access(io, base ++ "/Trash/files/folder/inside.txt", .{});
    const info = try cwd.readFileAlloc(io, base ++ "/Trash/info/notes.txt.trashinfo", gpa, .limited(4096));
    defer gpa.free(info);
    try std.testing.expect(std.mem.indexOf(u8, info, "/stuff/notes.txt\n") != null);

    // A second item with the same name gets the next free name.
    try cwd.writeFile(io, .{ .sub_path = base ++ "/stuff/notes.txt", .data = "three" });
    try std.testing.expectEqual(Result.trashed, trashInto(io, notes, trash_dir, notes, 0));
    try cwd.access(io, base ++ "/Trash/files/notes.txt.2", .{});
    try cwd.access(io, base ++ "/Trash/info/notes.txt.2.trashinfo", .{});

    // Something missing fails and leaves no info file behind.
    const result = trashInto(io, notes, trash_dir, notes, 0);
    try std.testing.expectEqual(Result{ .failed = code.not_found }, result);
    try std.testing.expectError(error.FileNotFound, cwd.access(io, base ++ "/Trash/info/notes.txt.3.trashinfo", .{}));
}

test "proc files are read in full" {
    if (builtin.os.tag != .linux) return;
    var threaded = Io.Threaded.init(std.testing.allocator, .{});
    defer threaded.deinit();
    const mounts = readProcFile(std.testing.allocator, threaded.io(), "/proc/self/mountinfo") orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(mounts);
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    try std.testing.expect(mountPointOf(mounts, "/", &buf) != null);
}

test "error codes have messages" {
    try std.testing.expect(std.mem.indexOf(u8, describe(code.access_denied), "access denied") != null);
    try std.testing.expectEqualStrings("the system reported an error", describe(12345));
    try std.testing.expectEqual(code.not_found, cocoaCode(4));
}
