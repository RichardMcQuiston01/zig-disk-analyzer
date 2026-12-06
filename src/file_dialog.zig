//! The Windows Save and Open dialogs, for exporting and importing palettes,
//! and reading and writing the chosen files.
//!
//! Elsewhere there are no dialogs: `supported` is false, and callers save
//! next to the app and rely on drag-and-drop to open files.
//!
//! On Windows, files are opened with the wide-character API, since the C
//! library raylib uses can't open paths outside the system code page (a
//! folder named in Greek on an English system, for example).

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib.zig");

const is_windows = builtin.os.tag == .windows;

/// Longest path the dialogs can return, in UTF-16 units.
const max_path = 1024;

pub const Result = union(enum) {
    /// The chosen path, as UTF-8, in the caller's buffer.
    picked: []const u8,
    cancelled,
    /// The dialog couldn't open, or the path doesn't fit. Carries the
    /// Windows error code from `CommDlgExtendedError`, or 0.
    failed: u32,
};

pub fn supported() bool {
    return is_windows;
}

/// Ask where to save a palette file. `suggested_name` fills in the name
/// box. Windows asks before overwriting an existing file.
pub fn saveJson(owner: ?*anyopaque, title: []const u8, suggested_name: []const u8, out: []u8) Result {
    if (!is_windows) return .{ .failed = 0 };
    return run(.save, owner, title, suggested_name, out);
}

/// Ask which palette file to open.
pub fn openJson(owner: ?*anyopaque, title: []const u8, out: []u8) Result {
    if (!is_windows) return .{ .failed = 0 };
    return run(.open, owner, title, "", out);
}

/// Write `bytes` to `path` (UTF-8), replacing the file. Returns false if it
/// couldn't be written.
pub fn writeFile(path: []const u8, bytes: [:0]const u8) bool {
    if (!is_windows) {
        var z: [max_path * 3 + 1]u8 = undefined;
        if (path.len >= z.len) return false;
        @memcpy(z[0..path.len], path);
        z[path.len] = 0;
        return rl.saveFileText(z[0..path.len :0].ptr, @constCast(bytes));
    }
    var wide: [max_path]u16 = undefined;
    const n = std.unicode.wtf8ToWtf16Le(wide[0 .. max_path - 1], path) catch return false;
    wide[n] = 0;
    const handle = win32.CreateFileW(@ptrCast(&wide), win32.generic_write, 0, null, win32.create_always, win32.file_attribute_normal, null);
    if (handle == win32.invalid_handle) return false;
    defer _ = win32.CloseHandle(handle);
    var done: usize = 0;
    while (done < bytes.len) {
        const chunk: u32 = @intCast(@min(bytes.len - done, 1 << 30));
        var written: u32 = 0;
        if (win32.WriteFile(handle, bytes.ptr + done, chunk, &written, null) == 0 or written == 0) return false;
        done += written;
    }
    return true;
}

/// Create the folder at `path` (UTF-8) if it isn't there. Returns false if
/// it couldn't be made.
pub fn makeFolder(path: []const u8) bool {
    if (!is_windows) {
        var z: [max_path * 3 + 1]u8 = undefined;
        if (path.len >= z.len) return false;
        @memcpy(z[0..path.len], path);
        z[path.len] = 0;
        return rl.makeDirectory(z[0..path.len :0].ptr);
    }
    var wide: [max_path]u16 = undefined;
    const n = std.unicode.wtf8ToWtf16Le(wide[0 .. max_path - 1], path) catch return false;
    wide[n] = 0;
    if (win32.CreateDirectoryW(@ptrCast(&wide), null) != 0) return true;
    return win32.GetLastError() == win32.error_already_exists;
}

/// Read the file at `path` (UTF-8), up to `max_size` bytes. Returns null if
/// it can't be read or is larger. Free the result with `gpa`.
pub fn readFile(gpa: std.mem.Allocator, path: []const u8, max_size: usize) ?[]u8 {
    if (!is_windows) {
        var z: [max_path * 3 + 1]u8 = undefined;
        if (path.len >= z.len) return null;
        @memcpy(z[0..path.len], path);
        z[path.len] = 0;
        const text = rl.loadFileText(z[0..path.len :0].ptr) orelse return null;
        defer rl.unloadFileText(text);
        const span = std.mem.span(text);
        if (span.len > max_size) return null;
        return gpa.dupe(u8, span) catch null;
    }
    var wide: [max_path]u16 = undefined;
    const n = std.unicode.wtf8ToWtf16Le(wide[0 .. max_path - 1], path) catch return null;
    wide[n] = 0;
    const handle = win32.CreateFileW(@ptrCast(&wide), win32.generic_read, win32.file_share_read, null, win32.open_existing, win32.file_attribute_normal, null);
    if (handle == win32.invalid_handle) return null;
    defer _ = win32.CloseHandle(handle);
    var size: i64 = 0;
    if (win32.GetFileSizeEx(handle, &size) == 0 or size < 0 or size > max_size) return null;
    const buf = gpa.alloc(u8, @intCast(size)) catch return null;
    var done: usize = 0;
    while (done < buf.len) {
        var got: u32 = 0;
        if (win32.ReadFile(handle, buf.ptr + done, @intCast(buf.len - done), &got, null) == 0 or got == 0) {
            gpa.free(buf);
            return null;
        }
        done += got;
    }
    return buf;
}

/// Ask for a folder. Windows only.
pub fn pickFolder(owner: ?*anyopaque, title: []const u8, out: []u8) Result {
    if (!is_windows) return .{ .failed = 0 };
    // The new-style dialog needs COM on this thread; a second call is harmless.
    _ = win32.CoInitializeEx(null, win32.coinit_apartment_threaded);
    var title_w: [128]u16 = @splat(0);
    const title_len = std.unicode.wtf8ToWtf16Le(title_w[0 .. title_w.len - 1], title) catch 0;
    title_w[title_len] = 0;
    var display: [260]u16 = @splat(0);
    var info: win32.BROWSEINFOW = .{
        .owner = owner,
        .display_name = &display,
        .title = @ptrCast(&title_w),
        .flags = win32.bif_returnonlyfsdirs | win32.bif_newdialogstyle,
    };
    const list = win32.SHBrowseForFolderW(&info) orelse return .cancelled;
    defer win32.CoTaskMemFree(list);
    var path: [max_path]u16 = @splat(0);
    if (win32.SHGetPathFromIDListEx(list, &path, max_path, 0) == 0) return .{ .failed = 0 };
    const len = std.mem.indexOfScalar(u16, &path, 0) orelse return .{ .failed = 0 };
    if (len * 3 > out.len) return .{ .failed = 0 };
    const n = std.unicode.wtf16LeToWtf8(out, path[0..len]);
    return .{ .picked = out[0..n] };
}

const Kind = enum { save, open };

fn run(kind: Kind, owner: ?*anyopaque, title: []const u8, initial: []const u8, out: []u8) Result {
    var file: [max_path]u16 = @splat(0);
    const initial_len = std.unicode.wtf8ToWtf16Le(file[0 .. max_path - 1], initial) catch 0;
    file[initial_len] = 0;

    var title_w: [128]u16 = @splat(0);
    const title_len = std.unicode.wtf8ToWtf16Le(title_w[0 .. title_w.len - 1], title) catch 0;
    title_w[title_len] = 0;

    var ofn: win32.OPENFILENAMEW = .{
        .hwnd_owner = owner,
        .filter = win32.json_filter,
        .file = &file,
        .max_file = max_path,
        .title = @ptrCast(&title_w),
        .def_ext = win32.json_ext,
        // NOCHANGEDIR: keep the app's working folder, which the dialog would
        // otherwise move to wherever the user browsed.
        .flags = win32.ofn_explorer | win32.ofn_nochangedir | win32.ofn_hidereadonly | win32.ofn_pathmustexist |
            (if (kind == .save) win32.ofn_overwriteprompt else win32.ofn_filemustexist),
    };
    const ok = switch (kind) {
        .save => win32.GetSaveFileNameW(&ofn),
        .open => win32.GetOpenFileNameW(&ofn),
    };
    if (ok == 0) {
        const code = win32.CommDlgExtendedError();
        return if (code == 0) .cancelled else .{ .failed = code };
    }

    const len = std.mem.indexOfScalar(u16, &file, 0) orelse return .{ .failed = 0 };
    // Each UTF-16 unit is at most 3 UTF-8 bytes.
    if (len * 3 > out.len) return .{ .failed = 0 };
    const n = std.unicode.wtf16LeToWtf8(out, file[0..len]);
    return .{ .picked = out[0..n] };
}

const win32 = struct {
    const ofn_overwriteprompt: u32 = 0x0000_0002;
    const ofn_hidereadonly: u32 = 0x0000_0004;
    const ofn_nochangedir: u32 = 0x0000_0008;
    const ofn_pathmustexist: u32 = 0x0000_0800;
    const ofn_filemustexist: u32 = 0x0000_1000;
    const ofn_explorer: u32 = 0x0008_0000;

    /// Pairs of "label", "pattern", ending in an empty string.
    const json_filter = std.unicode.utf8ToUtf16LeStringLiteral("Palette files (*.json)\x00*.json\x00All files (*.*)\x00*.*\x00");
    const json_ext = std.unicode.utf8ToUtf16LeStringLiteral("json");

    const OPENFILENAMEW = extern struct {
        struct_size: u32 = @sizeOf(OPENFILENAMEW),
        hwnd_owner: ?*anyopaque = null,
        instance: ?*anyopaque = null,
        filter: ?[*:0]const u16 = null,
        custom_filter: ?[*]u16 = null,
        max_cust_filter: u32 = 0,
        filter_index: u32 = 1,
        file: [*]u16,
        max_file: u32,
        file_title: ?[*]u16 = null,
        max_file_title: u32 = 0,
        initial_dir: ?[*:0]const u16 = null,
        title: ?[*:0]const u16 = null,
        flags: u32 = 0,
        file_offset: u16 = 0,
        file_extension: u16 = 0,
        def_ext: ?[*:0]const u16 = null,
        cust_data: isize = 0,
        hook: ?*anyopaque = null,
        template_name: ?[*:0]const u16 = null,
        reserved_ptr: ?*anyopaque = null,
        reserved: u32 = 0,
        flags_ex: u32 = 0,
    };

    comptime {
        if (is_windows and @sizeOf(usize) == 8) std.debug.assert(@sizeOf(OPENFILENAMEW) == 152);
    }

    const generic_read: u32 = 0x8000_0000;
    const generic_write: u32 = 0x4000_0000;
    const file_share_read: u32 = 0x1;
    const create_always: u32 = 2;
    const open_existing: u32 = 3;
    const file_attribute_normal: u32 = 0x80;
    const invalid_handle: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));

    extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, security: ?*anyopaque, disposition: u32, flags: u32, template: ?*anyopaque) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn WriteFile(file: ?*anyopaque, buf: [*]const u8, len: u32, written: *u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn ReadFile(file: ?*anyopaque, buf: [*]u8, len: u32, read: *u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn GetFileSizeEx(file: ?*anyopaque, size: *i64) callconv(.winapi) i32;
    extern "kernel32" fn CloseHandle(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, security: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
    const error_already_exists: u32 = 183;
    extern "comdlg32" fn GetSaveFileNameW(ofn: *OPENFILENAMEW) callconv(.winapi) i32;
    extern "comdlg32" fn GetOpenFileNameW(ofn: *OPENFILENAMEW) callconv(.winapi) i32;
    extern "comdlg32" fn CommDlgExtendedError() callconv(.winapi) u32;

    const bif_returnonlyfsdirs: u32 = 0x1;
    const bif_newdialogstyle: u32 = 0x40;
    const coinit_apartment_threaded: u32 = 0x2;

    const BROWSEINFOW = extern struct {
        owner: ?*anyopaque = null,
        root: ?*anyopaque = null,
        display_name: [*]u16,
        title: ?[*:0]const u16 = null,
        flags: u32 = 0,
        callback: ?*anyopaque = null,
        param: isize = 0,
        image: i32 = 0,
    };

    extern "shell32" fn SHBrowseForFolderW(info: *BROWSEINFOW) callconv(.winapi) ?*anyopaque;
    extern "shell32" fn SHGetPathFromIDListEx(list: ?*anyopaque, path: [*]u16, len: u32, options: u32) callconv(.winapi) i32;
    extern "ole32" fn CoInitializeEx(reserved: ?*anyopaque, flags: u32) callconv(.winapi) i32;
    extern "ole32" fn CoTaskMemFree(ptr: ?*anyopaque) callconv(.winapi) void;
};

test "no dialogs off Windows" {
    if (is_windows) return;
    var buf: [16]u8 = undefined;
    try std.testing.expect(!supported());
    try std.testing.expectEqual(Result{ .failed = 0 }, openJson(null, "Open", &buf));
}
