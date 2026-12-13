//! User settings: theme, tile colors, treemap shape, font family, text size, the small-file filter, and
//! what the toolbar buttons show.
//!
//! Pure data plus a tiny `key=value` text format, so it is unit-testable with
//! no raylib or filesystem. Reading and writing the file is done by the UI.

const std = @import("std");

/// Which tile palette to use, as text: a built-in's id (`ocean`),
/// `seasonal`, or `custom:` and a name. Kept inline, so `Settings` stays a
/// plain value.
pub const TileKey = struct {
    pub const max_len = 64;

    buf: [max_len]u8 = default_buf,
    len: u8 = "default".len,

    const default_buf: [max_len]u8 = blk: {
        var b: [max_len]u8 = @splat(0);
        @memcpy(b[0.."default".len], "default");
        break :blk b;
    };

    /// Null if `text` is empty, too long, or spans lines.
    pub fn init(text: []const u8) ?TileKey {
        if (text.len == 0 or text.len > max_len) return null;
        if (std.mem.indexOfAny(u8, text, "\r\n") != null) return null;
        var key: TileKey = .{ .buf = @splat(0), .len = @intCast(text.len) };
        @memcpy(key.buf[0..text.len], text);
        return key;
    }

    pub fn slice(self: *const TileKey) []const u8 {
        return self.buf[0..self.len];
    }
};

/// A folder path kept in the settings, or none (empty).
pub const FolderPath = struct {
    pub const max_len = 1024;

    buf: [max_len]u8 = @splat(0),
    len: u16 = 0,

    /// Null if `text` is empty, too long, or spans lines.
    pub fn init(text: []const u8) ?FolderPath {
        if (text.len == 0 or text.len > max_len) return null;
        if (std.mem.indexOfAny(u8, text, "\r\n") != null) return null;
        var path: FolderPath = .{ .len = @intCast(text.len) };
        @memcpy(path.buf[0..text.len], text);
        return path;
    }

    pub fn slice(self: *const FolderPath) []const u8 {
        return self.buf[0..self.len];
    }
};

pub const FontChoice = enum {
    arial,
    times,
    courier,

    pub fn label(self: FontChoice) [:0]const u8 {
        return switch (self) {
            .arial => "Arial",
            .times => "Times New Roman",
            .courier => "Courier",
        };
    }
};

pub const SizeChoice = enum {
    smaller,
    normal,
    larger,

    pub fn label(self: SizeChoice) [:0]const u8 {
        return switch (self) {
            .smaller => "Smaller",
            .normal => "Normal",
            .larger => "Larger",
        };
    }

    /// Multiplier applied to every text size and to layout metrics.
    pub fn factor(self: SizeChoice) f32 {
        return switch (self) {
            .smaller => 0.8,
            .normal => 1.0,
            .larger => 1.2,
        };
    }
};

/// Files smaller than this are hidden from the list and the treemap. They
/// are still scanned and still count toward every folder's size.
pub const MinSizeChoice = enum {
    off,
    mb1,
    mb10,
    mb100,
    gb1,

    pub fn label(self: MinSizeChoice) [:0]const u8 {
        return switch (self) {
            .off => "Off",
            .mb1 => "1 MB",
            .mb10 => "10 MB",
            .mb100 => "100 MB",
            .gb1 => "1 GB",
        };
    }

    /// The cutoff in bytes; 0 hides nothing.
    pub fn bytes(self: MinSizeChoice) u64 {
        const mb: u64 = 1024 * 1024;
        return switch (self) {
            .off => 0,
            .mb1 => mb,
            .mb10 => 10 * mb,
            .mb100 => 100 * mb,
            .gb1 => 1024 * mb,
        };
    }
};

/// What the toolbar buttons show. With icons only, the name appears as a
/// tooltip when the mouse rests on a button.
pub const ButtonChoice = enum {
    icon,
    text,
    both,

    pub fn label(self: ButtonChoice) [:0]const u8 {
        return switch (self) {
            .icon => "Icon Only",
            .text => "Text Only",
            .both => "Both",
        };
    }

    pub fn showsIcon(self: ButtonChoice) bool {
        return self != .text;
    }

    pub fn showsText(self: ButtonChoice) bool {
        return self != .icon;
    }
};

/// How tiles pick their color: by name (each folder its own color), or by
/// the kind of file (all videos one color, all images another).
pub const ColorByChoice = enum {
    name,
    type,

    pub fn label(self: ColorByChoice) [:0]const u8 {
        return switch (self) {
            .name => "Name",
            .type => "File type",
        };
    }
};

/// How the treemap draws each item: as rectangles that fill the panel, as
/// circles whose area matches the size, or as shaded circles that look round.
pub const ShapeChoice = enum {
    squares,
    circles,
    spheres,

    pub fn label(self: ShapeChoice) [:0]const u8 {
        return switch (self) {
            .squares => "Squares",
            .circles => "Circles",
            .spheres => "Spheres",
        };
    }
};

/// The app's colors: always dark, always light, or following Windows'
/// "default app mode" (dark on other systems).
pub const ThemeChoice = enum {
    dark,
    light,
    system,

    pub fn label(self: ThemeChoice) [:0]const u8 {
        return switch (self) {
            .dark => "Dark",
            .light => "Light",
            .system => "System",
        };
    }
};

pub const Settings = struct {
    theme: ThemeChoice = .dark,
    tiles: TileKey = .{},
    color_by: ColorByChoice = .name,
    shape: ShapeChoice = .squares,
    font: FontChoice = .arial,
    size: SizeChoice = .normal,
    min_size: MinSizeChoice = .off,
    buttons: ButtonChoice = .icon,
    /// The File Manager's sort order, left side then right side.
    fm_sort: [2]FmSort = .{ .{}, .{} },
    /// The folder each File Manager side was last on, left then right.
    fm_folder: [2]FolderPath = .{ .{}, .{} },
};

pub const FmSortKey = enum { name, size, modified };

/// How one File Manager side is sorted. Stored as `size_desc` and the like.
pub const FmSort = struct {
    key: FmSortKey = .name,
    descending: bool = false,

    pub fn init(text: []const u8) ?FmSort {
        const sep = std.mem.lastIndexOfScalar(u8, text, '_') orelse return null;
        const key = std.meta.stringToEnum(FmSortKey, text[0..sep]) orelse return null;
        const dir = text[sep + 1 ..];
        if (std.mem.eql(u8, dir, "asc")) return .{ .key = key, .descending = false };
        if (std.mem.eql(u8, dir, "desc")) return .{ .key = key, .descending = true };
        return null;
    }

    fn direction(self: FmSort) []const u8 {
        return if (self.descending) "desc" else "asc";
    }
};

pub const file_name = "diskmosaic.ini";
/// The settings file's name before the app was renamed. Read once when the
/// new file doesn't exist yet, so an upgrade keeps the user's choices.
pub const legacy_file_name = "diskviz.ini";

/// Parse `key=value` lines. Unknown keys, bad values, blank lines and `#`
/// comments are ignored, so a damaged file falls back to defaults per key.
pub fn parse(text: []const u8) Settings {
    var result: Settings = .{};
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t");
        if (line.len == 0 or line[0] == '#') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..eq], " \t");
        const value = std.mem.trim(u8, line[eq + 1 ..], " \t");

        if (std.mem.eql(u8, key, "theme")) {
            if (std.meta.stringToEnum(ThemeChoice, value)) |t| result.theme = t;
        } else if (std.mem.eql(u8, key, "tiles")) {
            if (TileKey.init(value)) |t| result.tiles = t;
        } else if (std.mem.eql(u8, key, "color_by")) {
            if (std.meta.stringToEnum(ColorByChoice, value)) |c| result.color_by = c;
        } else if (std.mem.eql(u8, key, "shape")) {
            if (std.meta.stringToEnum(ShapeChoice, value)) |v| result.shape = v;
        } else if (std.mem.eql(u8, key, "font")) {
            if (std.meta.stringToEnum(FontChoice, value)) |f| result.font = f;
        } else if (std.mem.eql(u8, key, "size")) {
            if (std.meta.stringToEnum(SizeChoice, value)) |s| result.size = s;
        } else if (std.mem.eql(u8, key, "min_size")) {
            if (std.meta.stringToEnum(MinSizeChoice, value)) |m| result.min_size = m;
        } else if (std.mem.eql(u8, key, "buttons")) {
            if (std.meta.stringToEnum(ButtonChoice, value)) |b| result.buttons = b;
        } else if (std.mem.eql(u8, key, "fm_sort_left")) {
            if (FmSort.init(value)) |v| result.fm_sort[0] = v;
        } else if (std.mem.eql(u8, key, "fm_sort_right")) {
            if (FmSort.init(value)) |v| result.fm_sort[1] = v;
        } else if (std.mem.eql(u8, key, "fm_folder_left")) {
            if (FolderPath.init(value)) |v| result.fm_folder[0] = v;
        } else if (std.mem.eql(u8, key, "fm_folder_right")) {
            if (FolderPath.init(value)) |v| result.fm_folder[1] = v;
        }
    }
    return result;
}

/// Serialize to the `key=value` format as a NUL-terminated string in `buf`.
pub fn format(buf: []u8, settings: Settings) ?[:0]u8 {
    const written = std.fmt.bufPrint(
        buf[0 .. buf.len - 1],
        "# DiskMosaic settings\ntheme={s}\ntiles={s}\ncolor_by={s}\nshape={s}\nfont={s}\nsize={s}\nmin_size={s}\nbuttons={s}\nfm_sort_left={s}_{s}\nfm_sort_right={s}_{s}\n",
        .{
            @tagName(settings.theme),        settings.tiles.slice(),            @tagName(settings.color_by),
            @tagName(settings.shape),        @tagName(settings.font),           @tagName(settings.size),
            @tagName(settings.min_size),     @tagName(settings.buttons),        @tagName(settings.fm_sort[0].key),
            settings.fm_sort[0].direction(), @tagName(settings.fm_sort[1].key), settings.fm_sort[1].direction(),
        },
    ) catch return null;
    var len = written.len;
    // The folders only once the File Manager has been used.
    const folder_keys = [_][]const u8{ "fm_folder_left", "fm_folder_right" };
    for (folder_keys, settings.fm_folder) |key, folder| {
        if (folder.len == 0) continue;
        len += (std.fmt.bufPrint(buf[len .. buf.len - 1], "{s}={s}\n", .{ key, folder.slice() }) catch return null).len;
    }
    buf[len] = 0;
    return buf[0..len :0];
}

/// The most `format` writes.
pub const max_formatted_len = 512 + 2 * (FolderPath.max_len + 32);

test "parse round-trips format" {
    var buf: [max_formatted_len]u8 = undefined;
    const original = Settings{
        .theme = .system,
        .tiles = TileKey.init("custom:My palette").?,
        .color_by = .type,
        .shape = .spheres,
        .font = .courier,
        .size = .larger,
        .min_size = .mb100,
        .buttons = .both,
        .fm_sort = .{ .{ .key = .size, .descending = true }, .{ .key = .modified } },
        .fm_folder = .{ FolderPath.init("C:\\Users\\Me\\Downloads").?, FolderPath.init("D:\\a=b folder").? },
    };
    const text = format(&buf, original).?;
    const parsed = parse(text);
    try std.testing.expectEqual(original, parsed);
    try std.testing.expectEqualStrings("D:\\a=b folder", parsed.fm_folder[1].slice());
    // A path as long as allowed still fits.
    var longest: Settings = .{};
    longest.fm_folder = .{ .{ .buf = @splat('x'), .len = FolderPath.max_len }, .{ .buf = @splat('y'), .len = FolderPath.max_len } };
    try std.testing.expectEqual(longest, parse(format(&buf, longest).?));
}

test "parse tolerates junk and keeps defaults" {
    const parsed = parse("# comment\r\n\nfont = times \nsize=gigantic\nmin_size=tiny\nbogus=1\nnoequals\n");
    try std.testing.expectEqual(FontChoice.times, parsed.font);
    try std.testing.expectEqual(SizeChoice.normal, parsed.size);
    try std.testing.expectEqual(MinSizeChoice.off, parsed.min_size);
    // A file written before the filter existed still loads.
    try std.testing.expectEqual(MinSizeChoice.off, parse("font=times\nsize=larger\n").min_size);
    // A file written before the button setting existed gets icons.
    try std.testing.expectEqual(ButtonChoice.icon, parse("font=times\n").buttons);
    try std.testing.expectEqual(ButtonChoice.text, parse("buttons=text\n").buttons);
    // A file written before themes existed stays dark.
    try std.testing.expectEqual(ThemeChoice.dark, parse("font=times\n").theme);
    try std.testing.expectEqual(ThemeChoice.light, parse("theme=light\n").theme);
    // A file written before tile palettes existed keeps today's colors.
    try std.testing.expectEqualStrings("default", parse("font=times\n").tiles.slice());
    try std.testing.expectEqualStrings("colorblind", parse("tiles=colorblind\n").tiles.slice());
    // A file written before "Color tiles by" existed colors by name.
    try std.testing.expectEqual(ColorByChoice.name, parse("font=times\n").color_by);
    try std.testing.expectEqual(ColorByChoice.type, parse("color_by=type\n").color_by);
    // A file written before the Visualization setting existed draws squares.
    try std.testing.expectEqual(ShapeChoice.squares, parse("font=times\nshape=hexagons\n").shape);
    try std.testing.expectEqual(ShapeChoice.circles, parse("shape=circles\n").shape);
    try std.testing.expectEqual(Settings{}, parse(""));
}

test "File Manager sort order" {
    // A file written before the sort was saved lists by name, A to Z.
    try std.testing.expectEqual([2]FmSort{ .{}, .{} }, parse("font=times\n").fm_sort);
    const parsed = parse("fm_sort_left=size_desc\nfm_sort_right=modified_asc\n");
    try std.testing.expectEqual(FmSort{ .key = .size, .descending = true }, parsed.fm_sort[0]);
    try std.testing.expectEqual(FmSort{ .key = .modified, .descending = false }, parsed.fm_sort[1]);
    // Bad values keep the default for that side only.
    const bad = parse("fm_sort_left=size\nfm_sort_right=colour_desc\n");
    try std.testing.expectEqual([2]FmSort{ .{}, .{} }, bad.fm_sort);
    try std.testing.expectEqual(@as(?FmSort, null), FmSort.init("name_up"));
    try std.testing.expectEqual(@as(?FmSort, null), FmSort.init(""));
}

test "File Manager folders" {
    // Not written until the File Manager has been used.
    var buf: [max_formatted_len]u8 = undefined;
    try std.testing.expect(std.mem.indexOf(u8, format(&buf, .{}).?, "fm_folder") == null);
    try std.testing.expectEqualStrings("", parse("font=times\n").fm_folder[0].slice());
    const parsed = parse("fm_folder_left=/home/me\nfm_folder_right=\n");
    try std.testing.expectEqualStrings("/home/me", parsed.fm_folder[0].slice());
    try std.testing.expectEqualStrings("", parsed.fm_folder[1].slice());
    try std.testing.expectEqual(@as(?FolderPath, null), FolderPath.init(&@as([FolderPath.max_len + 1]u8, @splat('x'))));
}

test "minimum size cutoffs" {
    try std.testing.expectEqual(@as(u64, 0), MinSizeChoice.off.bytes());
    try std.testing.expectEqual(@as(u64, 1_048_576), MinSizeChoice.mb1.bytes());
    try std.testing.expectEqual(@as(u64, 1_073_741_824), MinSizeChoice.gb1.bytes());
}

test "size factors are 80/100/120 percent" {
    try std.testing.expectEqual(@as(f32, 0.8), SizeChoice.smaller.factor());
    try std.testing.expectEqual(@as(f32, 1.0), SizeChoice.normal.factor());
    try std.testing.expectEqual(@as(f32, 1.2), SizeChoice.larger.factor());
}
