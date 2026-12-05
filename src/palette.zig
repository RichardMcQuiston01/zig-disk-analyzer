//! Treemap tile palettes, which one **Seasonal** picks, and the WCAG
//! contrast math used to check them.
//!
//! No drawing code, so every palette can be unit-tested. Built-in palettes
//! and the ones people make in the editor are the same `Palette` type, which
//! keeps its colors, name and date rules inline so it can be copied and
//! edited freely.

const std = @import("std");
const calendar = @import("calendar.zig");
pub const Date = calendar.Date;
pub const DateRule = calendar.DateRule;

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,
};

pub fn hex(value: u24) Rgb {
    return .{ .r = @intCast(value >> 16), .g = @intCast((value >> 8) & 0xFF), .b = @intCast(value & 0xFF) };
}

pub const min_colors = 2;
pub const max_colors = 16;
pub const max_rules = 8;
/// In bytes of UTF-8.
pub const max_name_len = 40;
pub const max_palettes = 64;

/// The app's background behind the treemap, in each theme. The UI's themes
/// use these, so the contrast tests below check what is actually drawn.
pub const dark_background = hex(0x181A1F);
pub const light_background = hex(0xF3F4F6);

/// Tile labels are black or white, whichever stands out more.
pub const label_dark = hex(0x000000);
pub const label_light = hex(0xFFFFFF);

/// The palettes the app ships with. The tag names are stable ids, used in
/// the settings file and in `palettes.json`.
pub const Builtin = enum {
    default,
    colorblind,
    high_contrast,
    pastel,
    ocean,
    forest,
    sunset,
    new_year,
    valentines,
    st_patricks,
    easter,
    halloween,
    christmas,
    spring,
    summer,
    fall,
    winter,
};

/// The built-in palettes Settings shows as buttons, before **Seasonal**.
pub const picker_builtins = [_]Builtin{ .default, .colorblind, .high_contrast, .pastel, .ocean, .forest, .sunset };

/// The `tiles=` setting for **Seasonal**.
pub const seasonal_key = "seasonal";

pub const Palette = struct {
    name_buf: [max_name_len]u8 = @splat(0),
    name_len: u8 = 0,
    color_buf: [max_colors]Rgb = @splat(.{ .r = 0, .g = 0, .b = 0 }),
    color_count: u8 = 0,
    rule_buf: [max_rules]DateRule = @splat(.{ .easter = .{} }),
    rule_count: u8 = 0,
    /// File tiles; null keeps the theme's gray.
    file: ?Rgb = null,
    /// Draw for WCAG: labels at full strength, wider gaps between tiles, and
    /// a hatch on file tiles so they differ by more than color.
    high_contrast: bool = false,
    /// When several palettes' dates match a day, the highest wins; on a tie,
    /// the one listed first. Holidays outrank seasons.
    priority: u8 = 0,
    /// Which built-in this is, edited or not; null for one made by hand.
    builtin: ?Builtin = null,

    pub fn name(self: *const Palette) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    /// Folder tiles pick one by a hash of their name.
    pub fn colors(self: *const Palette) []const Rgb {
        return self.color_buf[0..self.color_count];
    }

    /// When **Seasonal** uses this palette. None means only by hand.
    pub fn dates(self: *const Palette) []const DateRule {
        return self.rule_buf[0..self.rule_count];
    }

    /// Set the name, cut to `max_name_len` bytes without splitting a
    /// character, with spaces trimmed.
    pub fn setName(self: *Palette, text: []const u8) void {
        var cut = std.mem.trim(u8, text, " \t\r\n");
        if (cut.len > max_name_len) {
            var end: usize = max_name_len;
            while (end > 0 and (cut[end] & 0xC0) == 0x80) end -= 1;
            cut = cut[0..end];
        }
        // `text` may point into this palette's own name, so copy it out first.
        var copy: [max_name_len]u8 = undefined;
        @memcpy(copy[0..cut.len], cut);
        @memset(&self.name_buf, 0);
        @memcpy(self.name_buf[0..cut.len], copy[0..cut.len]);
        self.name_len = @intCast(cut.len);
    }

    /// Add a color after `index` (or at the end). False when full.
    pub fn insertColor(self: *Palette, index: usize, color: Rgb) bool {
        if (self.color_count >= max_colors) return false;
        const at = @min(index, self.color_count);
        var i: usize = self.color_count;
        while (i > at) : (i -= 1) self.color_buf[i] = self.color_buf[i - 1];
        self.color_buf[at] = color;
        self.color_count += 1;
        return true;
    }

    /// Remove a color. False if that would leave fewer than `min_colors`.
    pub fn removeColor(self: *Palette, index: usize) bool {
        if (self.color_count <= min_colors or index >= self.color_count) return false;
        for (index..self.color_count - 1) |i| self.color_buf[i] = self.color_buf[i + 1];
        self.color_count -= 1;
        self.color_buf[self.color_count] = .{ .r = 0, .g = 0, .b = 0 };
        return true;
    }

    /// Move the color at `from` to `to`, shifting the ones between. False
    /// if either is out of range or they are the same.
    pub fn moveColorTo(self: *Palette, from: usize, to: usize) bool {
        if (from >= self.color_count or to >= self.color_count or from == to) return false;
        const moved = self.color_buf[from];
        if (from < to) {
            for (from..to) |i| self.color_buf[i] = self.color_buf[i + 1];
        } else {
            var i = from;
            while (i > to) : (i -= 1) self.color_buf[i] = self.color_buf[i - 1];
        }
        self.color_buf[to] = moved;
        return true;
    }

    pub fn addRule(self: *Palette, rule: DateRule) bool {
        if (self.rule_count >= max_rules) return false;
        self.rule_buf[self.rule_count] = rule;
        self.rule_count += 1;
        return true;
    }

    pub fn removeRule(self: *Palette, index: usize) void {
        if (index >= self.rule_count) return;
        for (index..self.rule_count - 1) |i| self.rule_buf[i] = self.rule_buf[i + 1];
        self.rule_count -= 1;
        self.rule_buf[self.rule_count] = .{ .easter = .{} };
    }

    /// Same colors, name, rules and options. Ignores unused storage.
    pub fn sameAs(self: *const Palette, other: *const Palette) bool {
        if (!std.mem.eql(u8, self.name(), other.name())) return false;
        if (self.color_count != other.color_count or self.rule_count != other.rule_count) return false;
        for (self.colors(), other.colors()) |a, b| if (!std.meta.eql(a, b)) return false;
        for (self.dates(), other.dates()) |a, b| if (!std.meta.eql(a, b)) return false;
        return std.meta.eql(self.file, other.file) and self.high_contrast == other.high_contrast and
            self.priority == other.priority and self.builtin == other.builtin;
    }
};

fn range(from_month: u8, from_day: u8, to_month: u8, to_day: u8) DateRule {
    return .{ .range = .{ .from = .{ .month = from_month, .day = from_day }, .to = .{ .month = to_month, .day = to_day } } };
}

const holiday = 20;
const season = 10;

const Def = struct {
    name: []const u8,
    colors: []const Rgb,
    file: ?Rgb = null,
    high_contrast: bool = false,
    priority: u8 = 0,
    dates: []const DateRule = &.{},
};

/// In `Builtin` order. The seasons are for the northern hemisphere, and
/// together with Christmas they cover every day of the year.
const defs = [_]Def{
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
    .{ .name = "High contrast", .file = hex(0x6E6E6E), .high_contrast = true, .colors = &.{
        hex(0x1269E2), hex(0xD61F1F), hex(0x128125), hex(0x9F3FCF),
        hex(0xB84F05), hex(0x067979), hex(0xC72391), hex(0x73730D),
    } },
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
    .{ .name = "New Year", .priority = holiday, .dates = &.{range(1, 1, 1, 7)}, .colors = &.{
        hex(0xD4AF37), hex(0xF2D16B), hex(0x191970), hex(0x2E4A9E),
        hex(0x6A7FDB), hex(0xF7E7CE), hex(0x8C6D1F),
    } },
    .{ .name = "Valentine's Day", .priority = holiday, .dates = &.{range(2, 1, 2, 14)}, .colors = &.{
        hex(0xC2185B), hex(0xE91E63), hex(0xF06292), hex(0xF8BBD0),
        hex(0xD32F2F), hex(0xFF8A80), hex(0xAD1457),
    } },
    .{ .name = "St. Patrick's Day", .priority = holiday, .dates = &.{range(3, 10, 3, 17)}, .colors = &.{
        hex(0x1B5E20), hex(0x2E7D32), hex(0x43A047), hex(0x81C784),
        hex(0xC5E1A5), hex(0xD4AF37), hex(0xF2D16B),
    } },
    // Palm Sunday to Easter Sunday.
    .{ .name = "Easter", .priority = holiday, .dates = &.{.{ .easter = .{ .before = 7 } }}, .colors = &.{
        hex(0xFFF59D), hex(0xD1C4E9), hex(0xB39DDB), hex(0xC8E6C9),
        hex(0xA5D6A7), hex(0xF8BBD0), hex(0xFFCCBC), hex(0xB3E5FC),
    } },
    .{ .name = "Halloween", .priority = holiday, .dates = &.{range(10, 1, 10, 31)}, .colors = &.{
        hex(0xFF6F00), hex(0xFF9800), hex(0xFFB74D), hex(0x6A1B9A),
        hex(0x8E24AA), hex(0xBA68C8), hex(0x7CB342), hex(0x4A148C),
    } },
    .{ .name = "Christmas", .priority = holiday, .dates = &.{range(12, 1, 12, 25)}, .colors = &.{
        hex(0xC62828), hex(0xE53935), hex(0x2E7D32), hex(0x43A047),
        hex(0xF9A825), hex(0xFFD54F), hex(0x1B5E20), hex(0xB71C1C),
    } },
    .{ .name = "Spring", .priority = season, .dates = &.{range(3, 20, 6, 20)}, .colors = &.{
        hex(0x66BB6A), hex(0x9CCC65), hex(0xC5E1A5), hex(0xF48FB1),
        hex(0xF8BBD0), hex(0xFFF59D), hex(0x81D4FA), hex(0xCE93D8),
    } },
    .{ .name = "Summer", .priority = season, .dates = &.{range(6, 21, 9, 22)}, .colors = &.{
        hex(0x1E88E5), hex(0x29B6F6), hex(0xFFEB3B), hex(0xFFC107),
        hex(0xFF7043), hex(0xFF8A65), hex(0x26C6DA), hex(0x66BB6A),
    } },
    .{ .name = "Fall", .priority = season, .dates = &.{range(9, 23, 11, 30)}, .colors = &.{
        hex(0xE65100), hex(0xF57C00), hex(0xFFA726), hex(0xBF360C),
        hex(0x8D6E63), hex(0x6D4C41), hex(0xD4AF37), hex(0xFFB300),
    } },
    .{ .name = "Winter", .priority = season, .dates = &.{range(12, 26, 3, 19)}, .colors = &.{
        hex(0x0D47A1), hex(0x1565C0), hex(0x42A5F5), hex(0x90CAF9),
        hex(0xBBDEFB), hex(0x4FC3F7), hex(0x81D4FA), hex(0x5C6BC0),
    } },
};

comptime {
    std.debug.assert(defs.len == std.enums.values(Builtin).len);
}

/// A built-in palette as the app ships it.
pub fn builtin(id: Builtin) Palette {
    const def = defs[@intFromEnum(id)];
    var p: Palette = .{ .file = def.file, .high_contrast = def.high_contrast, .priority = def.priority, .builtin = id };
    p.setName(def.name);
    for (def.colors) |c| _ = p.insertColor(p.color_count, c);
    for (def.dates) |rule| _ = p.addRule(rule);
    return p;
}

/// Every palette: the built-ins (as edited) first, in `Builtin` order, then
/// the ones made by hand. Fixed size, so it needs no allocator.
pub const Library = struct {
    items: [max_palettes]Palette = undefined,
    len: usize = 0,

    pub fn init() Library {
        var lib: Library = .{};
        for (std.enums.values(Builtin)) |id| {
            lib.items[lib.len] = builtin(id);
            lib.len += 1;
        }
        return lib;
    }

    pub fn all(self: *const Library) []const Palette {
        return self.items[0..self.len];
    }

    pub fn indexOfBuiltin(self: *const Library, id: Builtin) usize {
        for (self.all(), 0..) |*p, i| {
            if (p.builtin == id) return i;
        }
        unreachable; // built-ins are never removed
    }

    /// The `tiles=` setting value for a palette: a built-in's id, or
    /// "custom:" and the name.
    pub fn keyOf(p: *const Palette, buf: []u8) []const u8 {
        if (p.builtin) |id| return @tagName(id);
        return std.fmt.bufPrint(buf, "custom:{s}", .{p.name()}) catch "default";
    }

    pub fn indexOfKey(self: *const Library, key: []const u8) ?usize {
        if (std.mem.startsWith(u8, key, "custom:")) {
            const wanted = key["custom:".len..];
            for (self.all(), 0..) |*p, i| {
                if (p.builtin == null and std.mem.eql(u8, p.name(), wanted)) return i;
            }
            return null;
        }
        const id = std.meta.stringToEnum(Builtin, key) orelse return null;
        return self.indexOfBuiltin(id);
    }

    /// The palette to draw with: the one `key` names, the one **Seasonal**
    /// picks on `today`, or Default if the key names nothing (say, a
    /// palette that was deleted).
    pub fn resolve(self: *const Library, key: []const u8, today: Date) *const Palette {
        if (std.mem.eql(u8, key, seasonal_key)) return self.seasonalFor(today);
        const i = self.indexOfKey(key) orelse self.indexOfBuiltin(.default);
        return &self.items[i];
    }

    /// The highest-priority palette whose dates match, or Default.
    pub fn seasonalFor(self: *const Library, date: Date) *const Palette {
        var best: ?*const Palette = null;
        for (self.all()) |*p| {
            if (best) |b| if (p.priority <= b.priority) continue;
            for (p.dates()) |rule| {
                if (rule.matches(date)) {
                    best = p;
                    break;
                }
            }
        }
        return best orelse &self.items[self.indexOfBuiltin(.default)];
    }

    /// True for a built-in that differs from how the app ships it.
    pub fn isEdited(self: *const Library, index: usize) bool {
        const p = &self.items[index];
        const id = p.builtin orelse return false;
        const original = builtin(id);
        return !p.sameAs(&original);
    }

    pub fn resetBuiltin(self: *Library, index: usize) void {
        if (self.items[index].builtin) |id| self.items[index] = builtin(id);
    }

    /// Add a palette made by hand. Its name is made unique. Returns its
    /// index, or null when the library is full.
    pub fn add(self: *Library, palette: Palette) ?usize {
        if (self.len >= max_palettes) return null;
        var p = palette;
        p.builtin = null;
        var buf: [max_name_len]u8 = undefined;
        p.setName(self.uniqueName(&buf, p.name(), null));
        self.items[self.len] = p;
        self.len += 1;
        return self.len - 1;
    }

    /// Remove a palette made by hand. Built-ins can only be reset.
    pub fn remove(self: *Library, index: usize) bool {
        if (index >= self.len or self.items[index].builtin != null) return false;
        for (index..self.len - 1) |i| self.items[i] = self.items[i + 1];
        self.len -= 1;
        return true;
    }

    /// True if another palette (not `except`) already has this name.
    pub fn nameTaken(self: *const Library, name: []const u8, except: ?usize) bool {
        for (self.all(), 0..) |*p, i| {
            if (except == i) continue;
            if (std.ascii.eqlIgnoreCase(p.name(), name)) return true;
        }
        return false;
    }

    /// `base`, or `base (2)`, `base (3)` and so on, whichever is free.
    pub fn uniqueName(self: *const Library, buf: []u8, base_in: []const u8, except: ?usize) []const u8 {
        const base = if (std.mem.trim(u8, base_in, " ").len == 0) "New palette" else base_in;
        if (!self.nameTaken(base, except)) return base;
        var n: usize = 2;
        while (n < 1000) : (n += 1) {
            var suffix_buf: [8]u8 = undefined;
            const suffix = std.fmt.bufPrint(&suffix_buf, " ({d})", .{n}) catch unreachable;
            var keep = @min(base.len, buf.len - suffix.len);
            while (keep > 0 and keep < base.len and (base[keep] & 0xC0) == 0x80) keep -= 1;
            @memcpy(buf[0..keep], base[0..keep]);
            @memcpy(buf[keep .. keep + suffix.len], suffix);
            const candidate = buf[0 .. keep + suffix.len];
            if (!self.nameTaken(candidate, except)) return candidate;
        }
        return base;
    }

    /// The name Settings shows for `key`: "Seasonal (Christmas)" for
    /// Seasonal, the palette's own name otherwise.
    pub fn displayName(self: *const Library, buf: []u8, key: []const u8, today: Date) []const u8 {
        if (std.mem.eql(u8, key, seasonal_key)) {
            return std.fmt.bufPrint(buf, "Seasonal ({s})", .{self.seasonalFor(today).name()}) catch "Seasonal";
        }
        return self.resolve(key, today).name();
    }
};

pub const Hsv = struct {
    /// 0 to 360.
    h: f32,
    /// 0 to 1.
    s: f32,
    /// 0 to 1.
    v: f32,
};

pub fn toHsv(c: Rgb) Hsv {
    const r = @as(f32, @floatFromInt(c.r)) / 255;
    const g = @as(f32, @floatFromInt(c.g)) / 255;
    const b = @as(f32, @floatFromInt(c.b)) / 255;
    const max = @max(r, @max(g, b));
    const min = @min(r, @min(g, b));
    const delta = max - min;
    var h: f32 = 0;
    if (delta > 0) {
        if (max == r) {
            h = 60 * @mod((g - b) / delta, 6);
        } else if (max == g) {
            h = 60 * ((b - r) / delta + 2);
        } else {
            h = 60 * ((r - g) / delta + 4);
        }
    }
    return .{ .h = h, .s = if (max > 0) delta / max else 0, .v = max };
}

pub fn fromHsv(hsv: Hsv) Rgb {
    const h = @mod(hsv.h, 360) / 60;
    const s = std.math.clamp(hsv.s, 0, 1);
    const v = std.math.clamp(hsv.v, 0, 1);
    const chroma = v * s;
    const x = chroma * (1 - @abs(@mod(h, 2) - 1));
    const m = v - chroma;
    const parts: [3]f32 = switch (@as(u3, @intFromFloat(@floor(h)))) {
        0 => .{ chroma, x, 0 },
        1 => .{ x, chroma, 0 },
        2 => .{ 0, chroma, x },
        3 => .{ 0, x, chroma },
        4 => .{ x, 0, chroma },
        else => .{ chroma, 0, x },
    };
    return .{
        .r = @intFromFloat(@round((parts[0] + m) * 255)),
        .g = @intFromFloat(@round((parts[1] + m) * 255)),
        .b = @intFromFloat(@round((parts[2] + m) * 255)),
    };
}

/// The color for a folder tile named `name`.
pub fn colorFor(p: *const Palette, name: []const u8) Rgb {
    const hash = std.hash.Wyhash.hash(0, name);
    const list = p.colors();
    return list[@intCast(hash % list.len)];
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

const test_day: Date = .{ .year = 2026, .month = 12, .day = 4 };

test "every tile's label meets 4.5:1 in every built-in palette" {
    for (std.enums.values(Builtin)) |id| {
        const p = builtin(id);
        for (p.colors()) |c| try std.testing.expect(contrast(c, labelColor(c)) >= 4.5);
        if (p.file) |f| try std.testing.expect(contrast(f, labelColor(f)) >= 4.5);
    }
}

test "high contrast tiles are 3:1 against both backgrounds" {
    const p = builtin(.high_contrast);
    for (p.colors()) |c| {
        try std.testing.expect(contrast(c, dark_background) >= 3);
        try std.testing.expect(contrast(c, light_background) >= 3);
    }
    try std.testing.expect(contrast(p.file.?, dark_background) >= 3);
    try std.testing.expect(contrast(p.file.?, light_background) >= 3);
}

test "built-in palettes have 2 to 16 colors and distinct names" {
    const lib = Library.init();
    for (lib.all(), 0..) |*p, i| {
        try std.testing.expect(p.color_count >= min_colors and p.color_count <= max_colors);
        try std.testing.expect(!lib.nameTaken(p.name(), i));
    }
}

test "colorFor is stable and stays in the palette" {
    const p = builtin(.ocean);
    const c = colorFor(&p, "Users");
    try std.testing.expectEqual(c, colorFor(&p, "Users"));
    for (p.colors()) |candidate| {
        if (std.meta.eql(candidate, c)) return;
    }
    return error.TestUnexpectedResult;
}

test "default keeps the original colors in order" {
    // Folders must keep the colors they had before palettes existed.
    const p = builtin(.default);
    try std.testing.expectEqual(@as(u8, 10), p.color_count);
    try std.testing.expectEqual(hex(0x5EA4FF), p.colors()[0]);
    try std.testing.expectEqual(hex(0xFFAB91), p.colors()[9]);
}

fn seasonalName(lib: *const Library, year: i32, month: u8, day: u8) []const u8 {
    return lib.seasonalFor(.{ .year = year, .month = month, .day = day }).name();
}

test "seasonal picks holidays over seasons" {
    const lib = Library.init();
    const cases = .{
        .{ "Christmas", 2026, 12, 4 },         .{ "Christmas", 2026, 12, 25 },
        .{ "Winter", 2026, 12, 26 },           .{ "New Year", 2027, 1, 1 },
        .{ "Winter", 2027, 1, 8 },             .{ "Valentine's Day", 2027, 2, 14 },
        .{ "St. Patrick's Day", 2027, 3, 17 }, .{ "Winter", 2027, 3, 19 },
        .{ "Spring", 2027, 3, 20 },
        // Easter 2027 is Mar 28, so Palm Sunday is Mar 21.
                   .{ "Easter", 2027, 3, 21 },
        .{ "Easter", 2027, 3, 28 },            .{ "Spring", 2027, 3, 29 },
        .{ "Summer", 2027, 7, 4 },             .{ "Fall", 2027, 9, 23 },
        .{ "Halloween", 2027, 10, 31 },        .{ "Fall", 2027, 11, 30 },
    };
    inline for (cases) |c| try std.testing.expectEqualStrings(c[0], seasonalName(&lib, c[1], c[2], c[3]));
}

test "seasonal covers every day without falling back" {
    const lib = Library.init();
    const fallback = &lib.items[lib.indexOfBuiltin(.default)];
    var n = calendar.dayNumber(.{ .year = 2024, .month = 1, .day = 1 });
    const end = calendar.dayNumber(.{ .year = 2032, .month = 1, .day = 1 });
    while (n < end) : (n += 1) {
        try std.testing.expect(lib.seasonalFor(calendar.fromDayNumber(n)) != fallback);
    }
}

test "seasonal follows edited and added palettes" {
    var lib = Library.init();
    var mine = builtin(.ocean);
    mine.setName("Birthday");
    mine.priority = 30;
    _ = mine.addRule(range(12, 4, 12, 4));
    const i = lib.add(mine).?;
    try std.testing.expectEqualStrings("Birthday", seasonalName(&lib, 2026, 12, 4));
    try std.testing.expectEqualStrings("Christmas", seasonalName(&lib, 2026, 12, 5));
    // Moving Christmas's priority below Winter's... nothing else matches
    // Dec 5, so Christmas still wins.
    lib.items[lib.indexOfBuiltin(.christmas)].priority = 1;
    try std.testing.expectEqualStrings("Christmas", seasonalName(&lib, 2026, 12, 5));
    try std.testing.expect(lib.isEdited(lib.indexOfBuiltin(.christmas)));
    lib.resetBuiltin(lib.indexOfBuiltin(.christmas));
    try std.testing.expect(!lib.isEdited(lib.indexOfBuiltin(.christmas)));
    try std.testing.expect(lib.remove(i));
    try std.testing.expectEqualStrings("Christmas", seasonalName(&lib, 2026, 12, 4));
}

test "keys, names, and resolve" {
    var lib = Library.init();
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("Seasonal (Christmas)", lib.displayName(&buf, seasonal_key, test_day));
    try std.testing.expectEqualStrings("Ocean", lib.displayName(&buf, "ocean", test_day));
    // An unknown key falls back to Default.
    try std.testing.expectEqualStrings("Default", lib.resolve("custom:Gone", test_day).name());

    const i = lib.add(builtin(.ocean)).?;
    // "Ocean" is taken, so the copy gets a number.
    try std.testing.expectEqualStrings("Ocean (2)", lib.items[i].name());
    try std.testing.expectEqualStrings("custom:Ocean (2)", Library.keyOf(&lib.items[i], &buf));
    try std.testing.expectEqual(@as(?usize, i), lib.indexOfKey("custom:Ocean (2)"));
    // Built-ins can't be removed.
    try std.testing.expect(!lib.remove(lib.indexOfBuiltin(.ocean)));
}

test "editing colors keeps 2 to 16" {
    var p = builtin(.colorblind);
    while (p.color_count > min_colors) try std.testing.expect(p.removeColor(0));
    try std.testing.expect(!p.removeColor(0));
    while (p.color_count < max_colors) try std.testing.expect(p.insertColor(p.color_count, hex(0x123456)));
    try std.testing.expect(!p.insertColor(0, hex(0x123456)));
}

test "moving a color shifts the ones between" {
    var p: Palette = .{};
    p.color_count = 0;
    for ([_]u24{ 0x000001, 0x000002, 0x000003, 0x000004 }) |c| try std.testing.expect(p.insertColor(p.color_count, hex(c)));
    try std.testing.expect(p.moveColorTo(0, 2));
    try std.testing.expectEqualSlices(Rgb, &.{ hex(0x000002), hex(0x000003), hex(0x000001), hex(0x000004) }, p.colors());
    try std.testing.expect(p.moveColorTo(3, 0));
    try std.testing.expectEqualSlices(Rgb, &.{ hex(0x000004), hex(0x000002), hex(0x000003), hex(0x000001) }, p.colors());
    try std.testing.expect(!p.moveColorTo(1, 1));
    try std.testing.expect(!p.moveColorTo(0, 4));
    try std.testing.expect(!p.moveColorTo(4, 0));
}

test "names are trimmed and cut on a character boundary" {
    var p: Palette = .{};
    p.setName("  Hi  ");
    try std.testing.expectEqualStrings("Hi", p.name());
    // 39 ASCII bytes and then a 2-byte character: the character is dropped.
    const long: [39]u8 = @splat('a');
    p.setName(&long ++ "é");
    try std.testing.expectEqual(@as(u8, 39), p.name_len);
}

test "hsv round-trips every built-in color" {
    for (std.enums.values(Builtin)) |id| {
        const p = builtin(id);
        for (p.colors()) |c| try std.testing.expectEqual(c, fromHsv(toHsv(c)));
    }
    try std.testing.expectEqual(hex(0xFF0000), fromHsv(.{ .h = 0, .s = 1, .v = 1 }));
    try std.testing.expectEqual(hex(0x00FF00), fromHsv(.{ .h = 120, .s = 1, .v = 1 }));
    try std.testing.expectEqual(hex(0xFF0000), fromHsv(.{ .h = 360, .s = 1, .v = 1 }));
    try std.testing.expectEqual(hex(0x808080), fromHsv(.{ .h = 200, .s = 0, .v = 128.0 / 255.0 }));
}
