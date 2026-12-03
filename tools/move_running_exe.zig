//! Build helper: move an installed exe aside so `zig build` can replace it.
//!
//! Windows won't overwrite an .exe that is running, so installing a new
//! build fails with AccessDenied while DiskMosaic is open. Windows does let
//! a running .exe be renamed, so this renames it to `<name>.old` first. The
//! open window keeps running from the renamed file; the next launch uses
//! the new build. Old copies are deleted when they are no longer running.
//!
//! The rename uses MoveFileExW directly. Zig's own rename opens the file
//! for writing as well, which Windows refuses for a running .exe (FileBusy);
//! MoveFileExW asks only for delete access, which it allows.
//!
//! Usage: move_running_exe <bin dir> <exe name>

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// How many `.old` names to try when earlier copies are still running.
const max_old_copies = 9;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) {
        std.debug.print("usage: move_running_exe <bin dir> <exe name>\n", .{});
        return error.BadArguments;
    }
    const io = init.io;
    const bin_dir = args[1];
    const exe_name = args[2];

    const exe_path = try std.fs.path.join(arena, &.{ bin_dir, exe_name });
    if (!exists(io, exe_path)) return; // nothing installed yet

    // Clear out copies left by earlier builds. One still running stays put.
    for (1..max_old_copies + 1) |i| {
        const old_path = try oldPath(arena, exe_path, i);
        if (exists(io, old_path)) deleteFile(arena, io, old_path) catch {};
    }

    // Move the current exe to the first free `.old` name.
    for (1..max_old_copies + 1) |i| {
        const old_path = try oldPath(arena, exe_path, i);
        if (exists(io, old_path)) continue;
        renameFile(arena, io, exe_path, old_path) catch |err| {
            // Not fatal: the install step reports the real problem, if any.
            std.debug.print("note: couldn't move {s} aside: {s}\n", .{ exe_name, @errorName(err) });
        };
        return;
    }
    std.debug.print("note: {d} old copies of {s} are still running; close some and build again\n", .{ max_old_copies, exe_name });
}

/// `<exe>.old` for the first copy, then `.old2`, `.old3`, ...
fn oldPath(arena: std.mem.Allocator, exe_path: []const u8, index: usize) ![]const u8 {
    if (index == 1) return std.fmt.allocPrint(arena, "{s}.old", .{exe_path});
    return std.fmt.allocPrint(arena, "{s}.old{d}", .{ exe_path, index });
}

fn exists(io: Io, path: []const u8) bool {
    Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

const win32 = struct {
    const MOVEFILE_REPLACE_EXISTING: u32 = 0x1;
    extern "kernel32" fn MoveFileExW(existing: [*:0]const u16, new: ?[*:0]const u16, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
};

/// Windows error codes worth naming in the build output.
fn win32Error(code: u32) anyerror {
    return switch (code) {
        5 => error.AccessDenied,
        32 => error.SharingViolation,
        2, 3 => error.FileNotFound,
        else => error.Unexpected,
    };
}

fn renameFile(arena: std.mem.Allocator, io: Io, from: []const u8, to: []const u8) !void {
    if (builtin.os.tag != .windows) return Io.Dir.cwd().rename(from, Io.Dir.cwd(), to, io);
    const from_w = try std.unicode.wtf8ToWtf16LeAllocZ(arena, from);
    const to_w = try std.unicode.wtf8ToWtf16LeAllocZ(arena, to);
    if (win32.MoveFileExW(from_w, to_w, win32.MOVEFILE_REPLACE_EXISTING) == 0) {
        return win32Error(win32.GetLastError());
    }
}

fn deleteFile(arena: std.mem.Allocator, io: Io, path: []const u8) !void {
    if (builtin.os.tag != .windows) return Io.Dir.cwd().deleteFile(io, path);
    const path_w = try std.unicode.wtf8ToWtf16LeAllocZ(arena, path);
    if (win32.DeleteFileW(path_w) == 0) return win32Error(win32.GetLastError());
}
