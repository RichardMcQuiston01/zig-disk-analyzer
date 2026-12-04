//! Treemap tile palettes, and the WCAG contrast math used to check them.
//!
//! Pure data, with no drawing code, so every built-in palette can be
//! unit-tested. A palette is plain data (a name and its colors), the same
//! shape a future palette editor would save, so built-in palettes are just
//! the ones the app ships with.

const std = @import("std");

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,
};

fn hex(value: u24) Rgb {
    return .{ .r = @intCast(value >> 16), .g = @intCast((value >> 8) & 0xFF), .b = @intCast(value & 0xFF) };
}

pub const Palette = struct {
    /// Shown in Settings.
    name: [:0]const u8,
    /// Folder tiles pick one by a hash of their name. 2 to 16 colors.
    colors: []const Rgb,
    /// File tiles; null keeps the theme's gray.
    file: ?Rgb = null,
    /// Draw for WCAG: labels at full strength, wider gaps between tiles, and
    /// a hatch on file tiles so they differ by more than color.
    high_contrast: bool = false,
};

/// The app's background behind the treemap, in each theme. The UI's themes
/// use these, so the contrast tests below check what is actually drawn.
pub const dark_background = hex(0x181A1F);
pub const light_background = hex(0xF3F4F6);

/// Tile labels are black or white, whichever stands out more.
pub const label_dark = hex(0x000000);
pub const label_light = hex(0xFFFFFF);

pub const Choice = enum {
    default,
    colorblind,
    high_contrast,
    pastel,
    ocean,
    forest,
    sunset,

    pub fn palette(self: Choice) *const Palette {
        return &builtins[@intFromEnum(self)];
    }
};

const builtins = [_]Palette{
    .{ .name = "Default", .colors = &.{
        hex(0x5EA4FF), hex(0xFF8A65), hex(0x81C784), hex(0xBA8BF5), hex(0xFFCA5C),
        hex(0x64D3CC), hex(0xF071A4), hex(0x9FA8DA), hex(0xAED581), hex(0xFFAB91),
    } },
    // The Okabe-Ito colors, which stay distinct with the common kinds of
    // color blindness. Its black and gray are left out: gray is for files.
    .{ .name = "Colorblind-safe", .colors = &.{
        hex(0xE69F00), hex(0x56B4E9), hex(0x009E73), hex(0xF0E442),
        hex(0x0072B2), hex(0xD55E00), hex(0xCC79A7),
    } },
    // Every color is 3:1 or more against both backgrounds, and white labels
    // are 5:1 or more on all of them, so one set works in both themes.
    .{ .name = "High contrast", .colors = &.{
        hex(0x1269E2), hex(0xD61F1F), hex(0x128125), hex(0x9F3FCF),
        hex(0xB84F05), hex(0x067979), hex(0xC72391), hex(0x73730D),
    }, .file = hex(0x6E6E6E), .high_contrast = true },
    .{ .name = "Pastel", .colors = &.{
        hex(0xAEC6E8), hex(0xFFCCBC), hex(0xC5E1A5), hex(0xD6C4F0),
        hex(0xFFECB3), hex(0xB2DFDB), hex(0xF8BBD0), hex(0xFFE0B2),
    } },
    .{ .name = "Ocean", .colors = &.{
        hex(0x1565C0), hex(0x1E88E5), hex(0x42A5F5), hex(0x00838F),
        hex(0x00ACC1), hex(0x4DD0E1), hex(0x26A69A), hex(0x80CBC4),
    } },
    .{ .name = "Forest", .colors = &.{
        hex(0x2E7D32), hex(0x43A047), hex(0x66BB6A), hex(0x558B2F),
        hex(0x7CB342), hex(0x9CCC65), hex(0x827717), hex(0x8D6E63),
    } },
    .{ .name = "Sunset", .colors = &.{
        hex(0xFF6F00), hex(0xFF8F00), hex(0xFFB300), hex(0xF4511E),
        hex(0xE53935), hex(0xD81B60), hex(0x8E24AA), hex(0xFFD54F),
    } },
};

/// Every choice, in the order Settings shows them.
pub const all = [_]Choice{ .default, .colorblind, .high_contrast, .pastel, .ocean, .forest, .sunset };

comptime {
    std.debug.assert(builtins.len == all.len);
}

/// The color for a folder tile named `name`.
pub fn colorFor(p: *const Palette, name: []const u8) Rgb {
    const hash = std.hash.Wyhash.hash(0, name);
    return p.colors[@intCast(hash % p.colors.len)];
}

/// WCAG 2.2 relative luminance, from 0 (black) to 1 (white).
pub fn luminance(c: Rgb) f64 {
    return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

fn channel(value: u8) f64 {
    const v = @as(f64, @floatFromInt(value)) / 255.0;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f64, (v + 0.055) / 1.055, 2.4);
}

/// WCAG contrast ratio, from 1 (none) to 21 (black on white).
pub fn contrast(a: Rgb, b: Rgb) f64 {
    const la = luminance(a);
    const lb = luminance(b);
    return (@max(la, lb) + 0.05) / (@min(la, lb) + 0.05);
}

/// Black or white, whichever stands out more on `tile`. Either way the
/// ratio is at least 4.58:1, which meets WCAG's 4.5:1 for text.
pub fn labelColor(tile: Rgb) Rgb {
    return if (contrast(tile, label_dark) >= contrast(tile, label_light)) label_dark else label_light;
}

test "contrast matches known values" {
    try std.testing.expectApproxEqAbs(@as(f64, 21), contrast(label_dark, label_light), 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 1), contrast(hex(0x777777), hex(0x777777)), 0.001);
    // #767676 on white is the classic 4.54:1.
    try std.testing.expectApproxEqAbs(@as(f64, 4.54), contrast(hex(0x767676), label_light), 0.01);
}

test "every tile's label meets 4.5:1 in every built-in palette" {
    for (builtins) |p| {
        for (p.colors) |c| try std.testing.expect(contrast(c, labelColor(c)) >= 4.5);
        if (p.file) |f| try std.testing.expect(contrast(f, labelColor(f)) >= 4.5);
    }
}

test "high contrast tiles are 3:1 against both backgrounds" {
    const p = Choice.high_contrast.palette();
    for (p.colors) |c| {
        try std.testing.expect(contrast(c, dark_background) >= 3);
        try std.testing.expect(contrast(c, light_background) >= 3);
    }
    try std.testing.expect(contrast(p.file.?, dark_background) >= 3);
    try std.testing.expect(contrast(p.file.?, light_background) >= 3);
}

test "all lists every choice in order" {
    for (all, 0..) |choice, i| try std.testing.expectEqual(i, @intFromEnum(choice));
}

test "built-in palettes have 2 to 16 colors and distinct names" {
    for (builtins, 0..) |p, i| {
        try std.testing.expect(p.colors.len >= 2 and p.colors.len <= 16);
        for (builtins[i + 1 ..]) |other| try std.testing.expect(!std.mem.eql(u8, p.name, other.name));
    }
}

test "colorFor is stable and stays in the palette" {
    const p = Choice.ocean.palette();
    const c = colorFor(p, "Users");
    try std.testing.expectEqual(c, colorFor(p, "Users"));
    for (p.colors) |candidate| {
        if (std.meta.eql(candidate, c)) return;
    }
    return error.TestUnexpectedResult;
}
