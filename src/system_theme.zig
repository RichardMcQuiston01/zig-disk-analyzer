//! Windows' light/dark preference, its contrast themes, and a title bar to
//! match the app.
//!
//! On other systems there is nothing to read: `appsUseLightTheme` and
//! `contrastColors` return null and the title bar is left to the window
//! manager.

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

pub const Rgb = struct { r: u8, g: u8, b: u8 };

/// The colors of the Windows contrast theme in use (Settings >
/// Accessibility > Contrast themes), which apps are asked to draw with.
pub const ContrastColors = struct {
    /// Background.
    window: Rgb,
    /// Text on `window`.
    window_text: Rgb,
    /// Selected items and focus.
    highlight: Rgb,
    /// Text on `highlight`.
    highlight_text: Rgb,
    /// Buttons.
    button_face: Rgb,
    button_text: Rgb,
    /// Disabled text.
    gray_text: Rgb,
    /// Links.
    hot_light: Rgb,

    /// True if the background is dark, as in Night sky or Aquatic.
    pub fn isDark(self: ContrastColors) bool {
        const w = self.window;
        // Rec. 601 brightness is plenty to tell black from white here.
        const brightness = @as(u32, w.r) * 299 + @as(u32, w.g) * 587 + @as(u32, w.b) * 114;
        return brightness < 128 * 1000;
    }
};

/// The contrast theme's colors, or null if no contrast theme is on (or
/// this isn't Windows).
pub fn contrastColors() ?ContrastColors {
    if (!is_windows) return null;
    var hc: win32.HIGHCONTRASTW = .{};
    if (win32.SystemParametersInfoW(win32.spi_gethighcontrast, @sizeOf(win32.HIGHCONTRASTW), &hc, 0) == 0) return null;
    if (hc.flags & win32.hcf_highcontraston == 0) return null;
    return .{
        .window = sysColor(win32.color_window),
        .window_text = sysColor(win32.color_windowtext),
        .highlight = sysColor(win32.color_highlight),
        .highlight_text = sysColor(win32.color_highlighttext),
        .button_face = sysColor(win32.color_btnface),
        .button_text = sysColor(win32.color_btntext),
        .gray_text = sysColor(win32.color_graytext),
        .hot_light = sysColor(win32.color_hotlight),
    };
}

fn sysColor(index: c_int) Rgb {
    return fromColorRef(win32.GetSysColor(index));
}

fn fromColorRef(ref: u32) Rgb {
    return .{ .r = @truncate(ref), .g = @truncate(ref >> 8), .b = @truncate(ref >> 16) };
}

/// Ask Windows to draw `window`'s title bar dark or light, filled with
/// `caption` and labeled in `text`, so it blends into the app. Windows 10
/// only takes dark or light (and may tint it with the accent color); the
/// exact colors need Windows 11. Quietly does nothing elsewhere.
pub fn setTitleBar(window: ?*anyopaque, dark: bool, caption: Rgb, text: Rgb) void {
    if (!is_windows) return;
    const hwnd = window orelse return;
    const on: i32 = @intFromBool(dark);
    // 20 is DWMWA_USE_IMMERSIVE_DARK_MODE on Windows 10 20H1 and later;
    // earlier Windows 10 builds used 19 for the same thing.
    if (win32.DwmSetWindowAttribute(hwnd, 20, &on, @sizeOf(i32)) != 0) {
        _ = win32.DwmSetWindowAttribute(hwnd, 19, &on, @sizeOf(i32));
    }
    // DWMWA_CAPTION_COLOR (35) and DWMWA_TEXT_COLOR (36), Windows 11 only.
    const caption_ref = colorRef(caption);
    const text_ref = colorRef(text);
    _ = win32.DwmSetWindowAttribute(hwnd, 35, &caption_ref, @sizeOf(u32));
    _ = win32.DwmSetWindowAttribute(hwnd, 36, &text_ref, @sizeOf(u32));
}

/// A Win32 COLORREF: 0x00BBGGRR.
fn colorRef(c: Rgb) u32 {
    return @as(u32, c.r) | (@as(u32, c.g) << 8) | (@as(u32, c.b) << 16);
}

test "colorRef packs red in the low byte" {
    try std.testing.expectEqual(@as(u32, 0x00563412), colorRef(.{ .r = 0x12, .g = 0x34, .b = 0x56 }));
    try std.testing.expectEqual(Rgb{ .r = 0x12, .g = 0x34, .b = 0x56 }, fromColorRef(0x00563412));
}

test "contrast themes tell dark from light" {
    const black: Rgb = .{ .r = 0, .g = 0, .b = 0 };
    const white: Rgb = .{ .r = 255, .g = 255, .b = 255 };
    // Night sky: white on black. Desert: black on a light cream.
    const night_sky: ContrastColors = .{ .window = black, .window_text = white, .highlight = .{ .r = 0xD6, .g = 0xB4, .b = 0xFD }, .highlight_text = black, .button_face = black, .button_text = white, .gray_text = .{ .r = 0xA6, .g = 0xA6, .b = 0xA6 }, .hot_light = .{ .r = 0x80, .g = 0x80, .b = 0xFF } };
    var desert = night_sky;
    desert.window = .{ .r = 0xFF, .g = 0xFA, .b = 0xEF };
    desert.window_text = black;
    try std.testing.expect(night_sky.isDark());
    try std.testing.expect(!desert.isDark());
}

test "HIGHCONTRASTW matches the Windows layout" {
    if (@sizeOf(usize) == 8) try std.testing.expectEqual(@as(usize, 16), @sizeOf(win32.HIGHCONTRASTW));
}

const win32 = struct {
    // ((HKEY)(ULONG_PTR)((LONG)0x80000001)): a negative 32-bit number,
    // sign-extended to pointer width.
    const hkey_current_user: usize = @bitCast(@as(isize, -0x7FFFFFFF));
    const rrf_rt_reg_dword: u32 = 0x00000010;
    const spi_gethighcontrast: u32 = 0x0042;
    const hcf_highcontraston: u32 = 0x00000001;

    const color_window: c_int = 5;
    const color_windowtext: c_int = 8;
    const color_highlight: c_int = 13;
    const color_highlighttext: c_int = 14;
    const color_btnface: c_int = 15;
    const color_graytext: c_int = 17;
    const color_btntext: c_int = 18;
    const color_hotlight: c_int = 26;

    const HIGHCONTRASTW = extern struct {
        size: u32 = @sizeOf(HIGHCONTRASTW),
        flags: u32 = 0,
        default_scheme: ?[*:0]u16 = null,
    };

    extern "user32" fn SystemParametersInfoW(action: u32, param: u32, data: ?*anyopaque, win_ini: u32) callconv(.winapi) i32;
    extern "user32" fn GetSysColor(index: c_int) callconv(.winapi) u32;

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
