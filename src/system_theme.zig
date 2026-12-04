//! Windows' light/dark preference, and a title bar to match the app.
//!
//! On other systems there is nothing to read: `appsUseLightTheme` returns
//! null and the title bar is left to the window manager.

const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

/// True if Windows is set to light mode for apps (Settings > Personalization
/// > Colors > "Choose your default app mode"), false if dark, or null if the
/// setting can't be read (older Windows, or not Windows).
pub fn appsUseLightTheme() ?bool {
    if (!is_windows) return null;
    const sub_key = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize");
    const value_name = std.unicode.utf8ToUtf16LeStringLiteral("AppsUseLightTheme");
    var value: u32 = 0;
    var size: u32 = @sizeOf(u32);
    const status = win32.RegGetValueW(win32.hkey_current_user, sub_key, value_name, win32.rrf_rt_reg_dword, null, &value, &size);
    if (status != 0) return null;
    return value != 0;
}

/// Ask Windows to draw `window`'s title bar dark or light. Quietly does
/// nothing on systems that don't support it.
pub fn setDarkTitleBar(window: ?*anyopaque, dark: bool) void {
    if (!is_windows) return;
    const hwnd = window orelse return;
    const on: i32 = @intFromBool(dark);
    // 20 is DWMWA_USE_IMMERSIVE_DARK_MODE on Windows 10 20H1 and later;
    // earlier Windows 10 builds used 19 for the same thing.
    if (win32.DwmSetWindowAttribute(hwnd, 20, &on, @sizeOf(i32)) != 0) {
        _ = win32.DwmSetWindowAttribute(hwnd, 19, &on, @sizeOf(i32));
    }
}

const win32 = struct {
    // ((HKEY)(ULONG_PTR)((LONG)0x80000001)): a negative 32-bit number,
    // sign-extended to pointer width.
    const hkey_current_user: usize = @bitCast(@as(isize, -0x7FFFFFFF));
    const rrf_rt_reg_dword: u32 = 0x00000010;

    extern "advapi32" fn RegGetValueW(
        hkey: usize,
        sub_key: [*:0]const u16,
        value: [*:0]const u16,
        flags: u32,
        value_type: ?*u32,
        data: ?*anyopaque,
        data_size: ?*u32,
    ) callconv(.winapi) i32;

    extern "dwmapi" fn DwmSetWindowAttribute(
        hwnd: *anyopaque,
        attribute: u32,
        value: *const anyopaque,
        size: u32,
    ) callconv(.winapi) i32;
};
