//! Where the app keeps its files: the settings file, `palettes.json`, the
//! What Changed snapshots, and folder exports.
//!
//! - From the zip, next to the real `.exe`, so the app stays portable. winget
//!   starts the app through a link in its Links folder; the link is followed,
//!   so the files still land next to the `.exe` and not among the links.
//! - From the Microsoft Store (an MSIX package), the app's folder can't be
//!   written to, so the files go in `%LOCALAPPDATA%\DiskMosaic` instead, and
//!   folder exports go to Downloads, where they are easy to find.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib.zig");

const is_windows = builtin.os.tag == .windows;

/// The data folder and the export folder, each ending in a path separator.
/// Worked out once, on first use, from the UI thread.
var data_buf: [1024]u8 = undefined;
var data_len: usize = 0;
var export_buf: [1024]u8 = undefined;
var export_len: usize = 0;
var resolved = false;
var packaged = false;

/// The folder for settings, palettes and snapshots, ending in a separator.
pub fn dataDir() []const u8 {
    resolve();
    return data_buf[0..data_len];
}

/// The folder a folder export is saved to, ending in a separator.
pub fn exportDir() []const u8 {
    resolve();
    return export_buf[0..export_len];
}

/// Whether the app runs from an MSIX package, as the Store installs it.
pub fn isPackaged() bool {
    resolve();
    return packaged;
}

fn resolve() void {
    if (resolved) return;
    resolved = true;
    if (is_windows) {
        packaged = win.isPackaged();
        if (packaged) {
            if (win.knownFolder(&win.folder_local_app_data, &data_buf, "DiskMosaic")) |len| {
                data_len = len;
                win.makeDir(data_buf[0..data_len]);
            }
            if (win.knownFolder(&win.folder_downloads, &export_buf, "")) |len| export_len = len;
        } else if (win.exeDir(&data_buf)) |len| {
            data_len = len;
        }
    }
    if (data_len == 0) data_len = copy(&data_buf, std.mem.span(rl.applicationDirectory()));
    if (export_len == 0) export_len = copy(&export_buf, data_buf[0..data_len]);
}

fn copy(buf: []u8, text: []const u8) usize {
    const n = @min(buf.len, text.len);
    @memcpy(buf[0..n], text[0..n]);
    return n;
}

/// Turn a path from `GetFinalPathNameByHandleW` into a plain one: `\\?\C:\x`
/// becomes `C:\x`, and `\\?\UNC\server\share` becomes `\\server\share`.
/// Writes into `buf`, which must not overlap `path`.
pub fn plainPath(buf: []u8, path: []const u8) ?[]const u8 {
    const unc = "\\\\?\\UNC\\";
    const local = "\\\\?\\";
    if (std.mem.startsWith(u8, path, unc)) {
        const rest = path[unc.len..];
        if (rest.len + 2 > buf.len) return null;
        buf[0] = '\\';
        buf[1] = '\\';
        @memcpy(buf[2..][0..rest.len], rest);
        return buf[0 .. rest.len + 2];
    }
    const rest = if (std.mem.startsWith(u8, path, local)) path[local.len..] else path;
    if (rest.len > buf.len) return null;
    @memcpy(buf[0..rest.len], rest);
    return buf[0..rest.len];
}

/// The folder part of a Windows file path, keeping the trailing `\`.
pub fn folderOf(path: []const u8) ?[]const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '\\') orelse return null;
    return path[0 .. slash + 1];
}

const win = struct {
    const Guid = extern struct { a: u32, b: u16, c: u16, d: [8]u8 };
    const folder_local_app_data: Guid = .{ .a = 0xF1B32785, .b = 0x6FBA, .c = 0x4FCF, .d = .{ 0x9D, 0x55, 0x7B, 0x8E, 0x7F, 0x15, 0x70, 0x91 } };
    const folder_downloads: Guid = .{ .a = 0x374DE290, .b = 0x123F, .c = 0x4565, .d = .{ 0x91, 0x64, 0x39, 0xC4, 0x92, 0x5E, 0x46, 0x7B } };

    const appmodel_error_no_package: i32 = 15700;
    const file_read_attributes: u32 = 0x80;
    const file_share_all: u32 = 0x7;
    const open_existing: u32 = 3;
    const file_flag_backup_semantics: u32 = 0x02000000;
    const invalid_handle: usize = std.math.maxInt(usize);

    extern "kernel32" fn GetCurrentPackageFullName(len: *u32, name: ?[*]u16) callconv(.winapi) i32;
    extern "kernel32" fn GetModuleFileNameW(module: ?*anyopaque, name: [*]u16, size: u32) callconv(.winapi) u32;
    extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, security: ?*anyopaque, disposition: u32, flags: u32, template: ?*anyopaque) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetFinalPathNameByHandleW(file: ?*anyopaque, path: [*]u16, len: u32, flags: u32) callconv(.winapi) u32;
    extern "kernel32" fn CloseHandle(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, security: ?*anyopaque) callconv(.winapi) i32;
    extern "shell32" fn SHGetKnownFolderPath(id: *const Guid, flags: u32, token: ?*anyopaque, path: *?[*:0]u16) callconv(.winapi) i32;
    extern "ole32" fn CoTaskMemFree(ptr: ?*anyopaque) callconv(.winapi) void;

    fn isPackaged() bool {
        var len: u32 = 0;
        // Without a package this returns APPMODEL_ERROR_NO_PACKAGE; with one,
        // it asks for a bigger buffer.
        return GetCurrentPackageFullName(&len, null) != appmodel_error_no_package;
    }

    /// The folder of the real `.exe`, with links followed. Returns the length
    /// written to `buf`, ending in `\`.
    fn exeDir(buf: []u8) ?usize {
        var module: [1024:0]u16 = undefined;
        const module_len = GetModuleFileNameW(null, &module, module.len);
        if (module_len == 0 or module_len >= module.len) return null;
        module[module_len] = 0;

        const handle = CreateFileW(&module, file_read_attributes, file_share_all, null, open_existing, file_flag_backup_semantics, null);
        if (handle == null or @intFromPtr(handle) == invalid_handle) return null;
        defer _ = CloseHandle(handle);

        var final: [1024]u16 = undefined;
        const final_len = GetFinalPathNameByHandleW(handle, &final, final.len, 0);
        if (final_len == 0 or final_len >= final.len) return null;

        var utf8: [1024 * 3]u8 = undefined;
        if (final_len * 3 > utf8.len) return null;
        const n = std.unicode.wtf16LeToWtf8(&utf8, final[0..final_len]);
        const plain = plainPath(buf, utf8[0..n]) orelse return null;
        const folder = folderOf(plain) orelse return null;
        return folder.len;
    }

    /// A known folder, plus `sub` and a trailing `\`. Returns the length
    /// written to `buf`.
    fn knownFolder(id: *const Guid, buf: []u8, sub: []const u8) ?usize {
        var raw: ?[*:0]u16 = null;
        const result = SHGetKnownFolderPath(id, 0, null, &raw);
        defer CoTaskMemFree(raw);
        if (result != 0) return null;
        const wide = std.mem.span(raw orelse return null);
        if (wide.len * 3 + sub.len + 2 > buf.len) return null;
        var n = std.unicode.wtf16LeToWtf8(buf, wide);
        buf[n] = '\\';
        n += 1;
        if (sub.len > 0) {
            @memcpy(buf[n..][0..sub.len], sub);
            n += sub.len;
            buf[n] = '\\';
            n += 1;
        }
        return n;
    }

    /// Best effort: if this fails, saving reports the problem later.
    fn makeDir(path: []const u8) void {
        var wide: [1024:0]u16 = undefined;
        const n = std.unicode.wtf8ToWtf16Le(wide[0 .. wide.len - 1], path) catch return;
        wide[n] = 0;
        _ = CreateDirectoryW(&wide, null);
    }
};

test "plainPath drops the long-path prefix" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("C:\\Tools\\DiskMosaic\\diskmosaic.exe", plainPath(&buf, "\\\\?\\C:\\Tools\\DiskMosaic\\diskmosaic.exe").?);
    try std.testing.expectEqualStrings("\\\\nas\\apps\\diskmosaic.exe", plainPath(&buf, "\\\\?\\UNC\\nas\\apps\\diskmosaic.exe").?);
    try std.testing.expectEqualStrings("D:\\x.exe", plainPath(&buf, "D:\\x.exe").?);
    var small: [4]u8 = undefined;
    try std.testing.expect(plainPath(&small, "\\\\?\\C:\\Tools\\x.exe") == null);
}

test "folderOf keeps the trailing separator" {
    try std.testing.expectEqualStrings("C:\\Tools\\", folderOf("C:\\Tools\\diskmosaic.exe").?);
    try std.testing.expect(folderOf("diskmosaic.exe") == null);
}
