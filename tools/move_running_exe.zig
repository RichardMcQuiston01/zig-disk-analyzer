//! Build helper: move an installed exe aside so `zig build` can replace it.
//!
//! Windows won't overwrite an .exe that is running, so installing a new
//! build fails with AccessDenied while DiskMosaic is open. Windows does let
//! a running .exe be renamed, so this renames it to `<name>.old` first. The
//! open window keeps running from the renamed file; the next launch uses
//! the new build. Old copies are deleted when they are no longer running.
//!
//! Usage: move_running_exe <bin dir> <exe name>

const std = @import("std");
const Io = std.Io;

/// How many `.old` names to try when earlier copies are still running.
const max_old_copies = 9;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) {
        std.debug.print("usage: move_running_exe <bin dir> <exe name>\n", .{});
        return error.BadArguments;
    }
    const io = init.io;
    const bin_dir = args[1];
    const exe_name = args[2];

    var dir = Io.Dir.cwd().openDir(io, bin_dir, .{}) catch |err| switch (err) {
        error.FileNotFound => return, // nothing installed yet
        else => return err,
    };
    defer dir.close(io);

    var name_buf: [std.fs.max_path_bytes]u8 = undefined;

    // Clear out copies left by earlier builds. One still running stays put.
    for (1..max_old_copies + 1) |i| {
        const old_name = try oldName(&name_buf, exe_name, i);
        dir.deleteFile(io, old_name) catch {};
    }

    // Move the current exe to the first free `.old` name.
    for (1..max_old_copies + 1) |i| {
        const old_name = try oldName(&name_buf, exe_name, i);
        dir.access(io, old_name, .{}) catch {
            dir.rename(exe_name, dir, old_name, io) catch |err| switch (err) {
                error.FileNotFound => return, // nothing installed yet
                else => {
                    // Not fatal: the install step reports the real problem.
                    std.debug.print("note: couldn't move {s} aside: {s}\n", .{ exe_name, @errorName(err) });
                    return;
                },
            };
            return;
        };
    }
    std.debug.print("note: {d} old copies of {s} are still running; close some and build again\n", .{ max_old_copies, exe_name });
}

/// `diskmosaic.exe.old` for the first copy, then `.old2`, `.old3`, ...
fn oldName(buf: []u8, exe_name: []const u8, index: usize) ![]const u8 {
    if (index == 1) return std.fmt.bufPrint(buf, "{s}.old", .{exe_name});
    return std.fmt.bufPrint(buf, "{s}.old{d}", .{ exe_name, index });
}
