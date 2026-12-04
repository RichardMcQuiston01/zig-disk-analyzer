//! Enumerate the "drives" / roots the user can choose to scan.
//!
//! Windows: probe drive letters A:\ .. Z:\ and keep the ones that open.
//! Unix:    the filesystem root plus any mounted volumes under the usual
//!          mount points. No environment access is required (the 0.17 env API
//!          is io-threaded); the user can drill into their home from `/`.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

pub const Root = struct {
    /// Absolute path to scan (owned by the caller-supplied allocator).
    path: []const u8,
    /// Short label for the picker button.
    label: []const u8,
    /// Identifies the drive across runs, for its "Last scanned" date. The
    /// volume ID on Windows (`\\?\Volume{...}\`), so it survives a change
    /// of drive letter; the path elsewhere.
    key: []const u8,
};

pub fn enumerate(arena: std.mem.Allocator, io: Io) ![]Root {
    var list: std.ArrayList(Root) = .empty;

    switch (builtin.os.tag) {
        .windows => {
            var letter: u8 = 'A';
            while (letter <= 'Z') : (letter += 1) {
                const path = [_]u8{ letter, ':', '\\' };
                if (canOpen(io, &path)) {
                    const owned = try arena.dupe(u8, &path);
                    const key = (try volumeId(arena, letter)) orelse owned;
                    try list.append(arena, .{ .path = owned, .label = owned, .key = key });
                }
            }
        },
        else => {
            try addRoot(arena, io, &list, "/", "/");
            inline for (.{ "/Volumes", "/media", "/mnt" }) |mount_base| {
                addChildren(arena, io, &list, mount_base) catch {};
            }
        },
    }

    return list.toOwnedSlice(arena);
}

fn addRoot(
    arena: std.mem.Allocator,
    io: Io,
    list: *std.ArrayList(Root),
    path: []const u8,
    label: []const u8,
) !void {
    if (!canOpen(io, path)) return;
    const owned = try arena.dupe(u8, path);
    try list.append(arena, .{ .path = owned, .label = try arena.dupe(u8, label), .key = owned });
}

/// Add each sub-directory of `base` (e.g. every volume under /Volumes).
fn addChildren(
    arena: std.mem.Allocator,
    io: Io,
    list: *std.ArrayList(Root),
    base: []const u8,
) !void {
    var dir = Io.Dir.openDirAbsolute(io, base, .{ .iterate = true }) catch return;
    defer dir.close(io);

    var it = dir.iterate();
    while (true) {
        const entry = (it.next(io) catch break) orelse break;
        if (entry.kind != .directory) continue;
        const path = try std.fs.path.join(arena, &.{ base, entry.name });
        try list.append(arena, .{ .path = path, .label = try arena.dupe(u8, entry.name), .key = path });
    }
}

fn canOpen(io: Io, path: []const u8) bool {
    var dir = Io.Dir.openDirAbsolute(io, path, .{}) catch return false;
    dir.close(io);
    return true;
}

/// The volume ID of drive `letter`, such as `\\?\Volume{GUID}\`, or null if
/// Windows doesn't give one (some network and virtual drives).
fn volumeId(arena: std.mem.Allocator, letter: u8) !?[]const u8 {
    if (builtin.os.tag != .windows) return null;
    const mount = [_:0]u16{ letter, ':', '\\' };
    var name: [64]u16 = undefined;
    if (win32.GetVolumeNameForVolumeMountPointW(&mount, &name, name.len) == 0) return null;
    const len = std.mem.indexOfScalar(u16, &name, 0) orelse return null;
    // The ID is plain ASCII; anything else means it isn't one.
    const id = try arena.alloc(u8, len);
    for (name[0..len], id) |wide, *narrow| {
        if (wide >= 0x80) return null;
        narrow.* = @intCast(wide);
    }
    return id;
}

const win32 = struct {
    extern "kernel32" fn GetVolumeNameForVolumeMountPointW(
        mount_point: [*:0]const u16,
        volume_name: [*]u16,
        length: u32,
    ) callconv(.winapi) i32;
};
