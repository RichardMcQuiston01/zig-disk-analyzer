//! `palettes.json`: the palettes made in the editor, and changes to the
//! built-in ones.
//!
//! The file uses the same JSON format planned for sharing palettes, so a
//! saved file can be read back the same way an imported one will be. Only
//! what differs from the app's built-in palettes is saved, so a later
//! version of the app can improve a built-in palette without overwriting
//! your changes. Pure text in and out, so it is unit-testable.

const std = @import("std");
const palette = @import("palette.zig");
const calendar = @import("calendar.zig");

const Palette = palette.Palette;
const Library = palette.Library;
const DateRule = calendar.DateRule;

pub const file_name = "palettes.json";
/// Where a copy of a damaged `palettes.json` is kept, so the next save
/// doesn't lose it.
pub const damaged_file_name = "palettes.damaged.json";
pub const format_id = "diskmosaic-palettes";
pub const format_version = 1;

/// Room for a full library at its longest.
pub const max_file_size = 256 * 1024;

// --- writing -----------------------------------------------------------------

const Out = struct {
    buf: []u8,
    len: usize = 0,
    overflow: bool = false,

    fn print(self: *Out, comptime fmt: []const u8, args: anytype) void {
        if (self.overflow) return;
        const written = std.fmt.bufPrint(self.buf[self.len..], fmt, args) catch {
            self.overflow = true;
            return;
        };
        self.len += written.len;
    }

    /// A JSON string, with quotes, backslashes and control characters escaped.
    fn string(self: *Out, text: []const u8) void {
        self.print("\"", .{});
        for (text) |c| {
            switch (c) {
                '"' => self.print("\\\"", .{}),
                '\\' => self.print("\\\\", .{}),
                '\n' => self.print("\\n", .{}),
                '\r' => self.print("\\r", .{}),
                '\t' => self.print("\\t", .{}),
                0...8, 11, 12, 14...0x1F => self.print("\\u{x:0>4}", .{c}),
                else => self.print("{c}", .{c}),
            }
        }
        self.print("\"", .{});
    }

    fn color(self: *Out, c: palette.Rgb) void {
        self.print("\"#{X:0>2}{X:0>2}{X:0>2}\"", .{ c.r, c.g, c.b });
    }
};

/// Write `palettes` as a palette file into `buf`. With `with_builtin_ids`,
/// a changed built-in palette records which one it is, so it replaces that
/// one when read back. Returns the text, or null if `buf` is too small.
pub fn format(buf: []u8, palettes: []const Palette, with_builtin_ids: bool) ?[]const u8 {
    var out: Out = .{ .buf = buf };
    out.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n  \"palettes\": [", .{ format_id, format_version });
    for (palettes, 0..) |*p, i| {
        out.print("{s}\n    {{\n      \"name\": ", .{if (i == 0) "" else ","});
        out.string(p.name());
        if (with_builtin_ids) {
            if (p.builtin) |id| out.print(",\n      \"builtin\": \"{s}\"", .{@tagName(id)});
        }
        out.print(",\n      \"priority\": {d},\n      \"colors\": [", .{p.priority});
        for (p.colors(), 0..) |c, j| {
            if (j > 0) out.print(", ", .{});
            out.color(c);
        }
        out.print("]", .{});
        if (p.file) |f| {
            out.print(",\n      \"file\": ", .{});
            out.color(f);
        }
        if (p.high_contrast) out.print(",\n      \"high_contrast\": true", .{});
        out.print(",\n      \"dates\": [", .{});
        for (p.dates(), 0..) |rule, j| {
            out.print("{s}\n        ", .{if (j == 0) "" else ","});
            switch (rule) {
                .range => |r| out.print("{{ \"kind\": \"range\", \"from\": \"{d:0>2}-{d:0>2}\", \"to\": \"{d:0>2}-{d:0>2}\" }}", .{ r.from.month, r.from.day, r.to.month, r.to.day }),
                .easter => |e| out.print("{{ \"kind\": \"easter\", \"before\": {d}, \"after\": {d} }}", .{ e.before, e.after }),
                .weekday => |w| out.print("{{ \"kind\": \"weekday\", \"month\": {d}, \"weekday\": \"{s}\", \"nth\": {d}, \"days\": {d} }}", .{ w.month, @tagName(w.weekday), w.nth, w.days }),
            }
        }
        out.print("{s}]\n    }}", .{if (p.rule_count == 0) "" else "\n      "});
    }
    out.print("{s}]\n}}\n", .{if (palettes.len == 0) "" else "\n  "});
    if (out.overflow) return null;
    return out.buf[0..out.len];
}

/// The part of `lib` worth saving: changed built-ins and the palettes made
/// by hand. Copied into `into`; returns how many.
pub fn changedPalettes(lib: *const Library, into: []Palette) usize {
    var n: usize = 0;
    for (lib.all(), 0..) |*p, i| {
        if (p.builtin != null and !lib.isEdited(i)) continue;
        into[n] = p.*;
        n += 1;
    }
    return n;
}

// --- reading -----------------------------------------------------------------

/// Why a file couldn't be read, for a notice. Written into a caller's
/// buffer so it can name the palette and field.
pub const Problem = struct {
    buf: [160]u8 = undefined,
    len: usize = 0,

    pub fn text(self: *const Problem) []const u8 {
        return self.buf[0..self.len];
    }

    fn set(self: *Problem, comptime fmt: []const u8, args: anytype) error{Invalid} {
        const written = std.fmt.bufPrint(&self.buf, fmt, args) catch self.buf[0..];
        self.len = written.len;
        return error.Invalid;
    }
};

/// Apply a palette file to `lib`: entries with a `builtin` id replace that
/// built-in; the others are added, with a number added to the name if it
/// is taken. All or nothing: on a problem, `lib` is left as it was and
/// `problem` says what is wrong.
pub fn apply(lib: *Library, gpa: std.mem.Allocator, text: []const u8, problem: *Problem) error{Invalid}!void {
    var parsed: [palette.max_palettes]Palette = undefined;
    const count = try parse(gpa, text, &parsed, problem);
    var next = lib.*;
    for (parsed[0..count]) |p_in| {
        var p = p_in;
        if (p.builtin) |id| {
            // A built-in keeps its own name.
            const original = palette.builtin(id);
            p.setName(original.name());
            next.items[next.indexOfBuiltin(id)] = p;
        } else {
            _ = next.add(p) orelse return problem.set("There are too many palettes (at most {d}).", .{palette.max_palettes});
        }
    }
    lib.* = next;
}

/// Read a palette file into `into`. Returns how many palettes it holds, or
/// `error.Invalid` with `problem` saying what is wrong.
pub fn parse(gpa: std.mem.Allocator, text: []const u8, into: []Palette, problem: *Problem) error{Invalid}!usize {
    const parsed = std.json.parseFromSlice(std.json.Value, gpa, text, .{}) catch
        return problem.set("It isn't valid JSON.", .{});
    defer parsed.deinit();

    const root = switch (parsed.value) {
        .object => |o| o,
        else => return problem.set("It isn't a DiskMosaic palette file.", .{}),
    };
    const fmt_value = root.get("format") orelse return problem.set("It isn't a DiskMosaic palette file.", .{});
    if (fmt_value != .string or !std.mem.eql(u8, fmt_value.string, format_id)) {
        return problem.set("It isn't a DiskMosaic palette file.", .{});
    }
    const version = root.get("version") orelse return problem.set("It has no version.", .{});
    if (version != .integer) return problem.set("It has no version.", .{});
    if (version.integer > format_version) return problem.set("It was saved by a newer version of DiskMosaic.", .{});
    if (version.integer != format_version) return problem.set("It has an unknown version.", .{});
    const list = root.get("palettes") orelse return problem.set("It has no palettes.", .{});
    if (list != .array) return problem.set("\"palettes\" should be a list.", .{});
    if (list.array.items.len > into.len) return problem.set("There are too many palettes (at most {d}).", .{into.len});

    for (list.array.items, 0..) |item, i| {
        into[i] = try parsePalette(item, i + 1, problem);
    }
    return list.array.items.len;
}

// --- importing ---------------------------------------------------------------

/// What to do with an imported palette whose name is already used.
pub const ImportChoice = enum {
    /// Overwrite the palette with that name. A built-in keeps its name and
    /// stays a built-in, so **Reset** still works.
    replace,
    /// Add it with "(2)" or the next free number after its name.
    keep_both,
    skip,
};

/// The index of the palette in `lib` that `p` would clash with by name
/// (case is ignored), or null if the name is free.
pub fn conflictFor(lib: *const Library, p: *const Palette) ?usize {
    for (lib.all(), 0..) |*existing, i| {
        if (std.ascii.eqlIgnoreCase(existing.name(), p.name())) return i;
    }
    return null;
}

/// True if `p` matches the palette it clashes with in everything but
/// built-in status, so importing it would change nothing.
pub fn alreadyHave(lib: *const Library, p: *const Palette) bool {
    const i = conflictFor(lib, p) orelse return false;
    var mine = lib.items[i];
    mine.builtin = null;
    var theirs = p.*;
    theirs.builtin = null;
    theirs.setName(mine.name());
    return mine.sameAs(&theirs);
}

pub const ImportResult = enum { added, replaced, skipped, full };

/// Import one palette. `choice` is used only if its name is taken.
pub fn importPalette(lib: *Library, p_in: Palette, choice: ImportChoice) ImportResult {
    var p = p_in;
    // A shared file can't change which built-in a palette is.
    p.builtin = null;
    const clash = conflictFor(lib, &p) orelse {
        return if (lib.add(p) == null) .full else .added;
    };
    switch (choice) {
        .skip => return .skipped,
        .keep_both => return if (lib.add(p) == null) .full else .added,
        .replace => {
            const existing = &lib.items[clash];
            p.builtin = existing.builtin;
            p.setName(existing.name());
            existing.* = p;
            return .replaced;
        },
    }
}

/// A file name for exporting `name`: letters, digits, spaces, dots, dashes,
/// underscores, apostrophes and parentheses are kept, other characters (like `/` or `:`)
/// become `-`, and `.json` is added.
/// Non-ASCII letters are kept, since Windows allows them.
pub fn exportFileName(buf: []u8, name: []const u8) []const u8 {
    const suffix = ".json";
    var n: usize = 0;
    const room = buf.len - suffix.len;
    for (name) |c| {
        if (n >= room) break;
        const ok = std.ascii.isAlphanumeric(c) or c == ' ' or c == '-' or c == '_' or c == '\'' or c == '.' or c == '(' or c == ')' or c >= 0x80;
        buf[n] = if (ok) c else '-';
        n += 1;
    }
    // Don't cut a UTF-8 character in half.
    while (n > 0 and n < name.len and (name[n] & 0xC0) == 0x80) n -= 1;
    const trimmed = std.mem.trim(u8, buf[0..n], " .-");
    var out_len: usize = 0;
    if (trimmed.len == 0) {
        const fallback = "palette";
        @memcpy(buf[0..fallback.len], fallback);
        out_len = fallback.len;
    } else {
        std.mem.copyForwards(u8, buf[0..trimmed.len], trimmed);
        out_len = trimmed.len;
    }
    @memcpy(buf[out_len .. out_len + suffix.len], suffix);
    return buf[0 .. out_len + suffix.len];
}

fn parsePalette(value: std.json.Value, number: usize, problem: *Problem) error{Invalid}!Palette {
    const obj = switch (value) {
        .object => |o| o,
        else => return problem.set("Palette {d} isn't an object.", .{number}),
    };
    var p: Palette = .{};

    const name = obj.get("name") orelse return problem.set("Palette {d} has no name.", .{number});
    if (name != .string or std.mem.trim(u8, name.string, " \t\r\n").len == 0) return problem.set("Palette {d} has no name.", .{number});
    if (name.string.len > palette.max_name_len) return problem.set("Palette {d}'s name is longer than {d} characters.", .{ number, palette.max_name_len });
    if (!std.unicode.utf8ValidateSlice(name.string)) return problem.set("Palette {d}'s name isn't valid text.", .{number});
    p.setName(name.string);
    // From here on, problems name the palette.
    const label = p.name();

    if (obj.get("builtin")) |id| {
        if (id != .string) return problem.set("\"{s}\": \"builtin\" should be text.", .{label});
        p.builtin = std.meta.stringToEnum(palette.Builtin, id.string) orelse
            return problem.set("\"{s}\": there is no built-in palette \"{s}\".", .{ label, id.string });
    }

    if (obj.get("priority")) |pri| {
        if (pri != .integer or pri.integer < 0 or pri.integer > 255) return problem.set("\"{s}\": priority should be 0 to 255.", .{label});
        p.priority = @intCast(pri.integer);
    }

    const colors = obj.get("colors") orelse return problem.set("\"{s}\" has no colors.", .{label});
    if (colors != .array) return problem.set("\"{s}\": \"colors\" should be a list.", .{label});
    const count = colors.array.items.len;
    if (count < palette.min_colors or count > palette.max_colors) {
        const plural = if (count == 1) "" else "s";
        return problem.set("\"{s}\" has {d} color{s}; it needs {d} to {d}.", .{ label, count, plural, palette.min_colors, palette.max_colors });
    }
    for (colors.array.items) |c| {
        const rgb = parseColorValue(c) orelse return problem.set("\"{s}\": colors should look like #FF8A65.", .{label});
        _ = p.insertColor(p.color_count, rgb);
    }

    if (obj.get("file")) |f| {
        p.file = parseColorValue(f) orelse return problem.set("\"{s}\": \"file\" should look like #FF8A65.", .{label});
    }
    if (obj.get("high_contrast")) |hc| {
        if (hc != .bool) return problem.set("\"{s}\": \"high_contrast\" should be true or false.", .{label});
        p.high_contrast = hc.bool;
    }

    if (obj.get("dates")) |dates| {
        if (dates != .array) return problem.set("\"{s}\": \"dates\" should be a list.", .{label});
        if (dates.array.items.len > palette.max_rules) return problem.set("\"{s}\" has more than {d} date rules.", .{ label, palette.max_rules });
        for (dates.array.items) |rule_value| {
            const rule = parseRule(rule_value) orelse return problem.set("\"{s}\" has a date rule that isn't a real date.", .{label});
            _ = p.addRule(rule);
        }
    }
    return p;
}

fn parseColorValue(value: std.json.Value) ?palette.Rgb {
    if (value != .string) return null;
    return parseHex(value.string);
}

/// `#RRGGBB` (the `#` is optional) to a color.
pub fn parseHex(text_in: []const u8) ?palette.Rgb {
    const text = if (std.mem.startsWith(u8, text_in, "#")) text_in[1..] else text_in;
    if (text.len != 6) return null;
    const v = std.fmt.parseInt(u24, text, 16) catch return null;
    return palette.hex(v);
}

fn intField(obj: std.json.ObjectMap, key: []const u8, min: i64, max: i64, default: ?i64) ?i64 {
    const value = obj.get(key) orelse return default;
    if (value != .integer or value.integer < min or value.integer > max) return null;
    return value.integer;
}

fn parseRule(value: std.json.Value) ?DateRule {
    if (value != .object) return null;
    const obj = value.object;
    const kind = obj.get("kind") orelse return null;
    if (kind != .string) return null;
    if (std.mem.eql(u8, kind.string, "range")) {
        const from = parseMonthDay(obj.get("from") orelse return null) orelse return null;
        const to = parseMonthDay(obj.get("to") orelse return null) orelse return null;
        return .{ .range = .{ .from = from, .to = to } };
    }
    if (std.mem.eql(u8, kind.string, "easter")) {
        return .{ .easter = .{
            .before = @intCast(intField(obj, "before", 0, 366, 0) orelse return null),
            .after = @intCast(intField(obj, "after", 0, 366, 0) orelse return null),
        } };
    }
    if (std.mem.eql(u8, kind.string, "weekday")) {
        const weekday = obj.get("weekday") orelse return null;
        if (weekday != .string) return null;
        const nth = intField(obj, "nth", -1, 5, null) orelse return null;
        if (nth == 0) return null;
        return .{ .weekday = .{
            .month = @intCast(intField(obj, "month", 1, 12, null) orelse return null),
            .weekday = std.meta.stringToEnum(calendar.Weekday, weekday.string) orelse return null,
            .nth = @intCast(nth),
            .days = @intCast(intField(obj, "days", 1, 366, 1) orelse return null),
        } };
    }
    return null;
}

/// "MM-DD", a real day in some year (Feb 29 is allowed).
fn parseMonthDay(value: std.json.Value) ?calendar.MonthDay {
    if (value != .string or value.string.len != 5 or value.string[2] != '-') return null;
    const month = std.fmt.parseInt(u8, value.string[0..2], 10) catch return null;
    const day = std.fmt.parseInt(u8, value.string[3..5], 10) catch return null;
    if (month < 1 or month > 12 or day < 1 or day > calendar.daysInMonth(2024, month)) return null;
    return .{ .month = month, .day = day };
}

// --- tests -------------------------------------------------------------------

fn roundTrip(lib: *const Library) !Library {
    var saved: [palette.max_palettes]Palette = undefined;
    const n = changedPalettes(lib, &saved);
    var buf: [64 * 1024]u8 = undefined;
    const text = format(&buf, saved[0..n], true) orelse return error.TooSmall;
    var back = Library.init();
    var problem: Problem = .{};
    apply(&back, std.testing.allocator, text, &problem) catch {
        std.debug.print("problem: {s}\n", .{problem.text()});
        return error.TestUnexpectedResult;
    };
    return back;
}

test "an unchanged library saves no palettes" {
    const lib = Library.init();
    var saved: [palette.max_palettes]Palette = undefined;
    try std.testing.expectEqual(@as(usize, 0), changedPalettes(&lib, &saved));
    var buf: [256]u8 = undefined;
    const text = format(&buf, saved[0..0], true).?;
    try std.testing.expectEqualStrings("{\n  \"format\": \"diskmosaic-palettes\",\n  \"version\": 1,\n  \"palettes\": []\n}\n", text);
}

test "edited built-ins and new palettes round-trip" {
    var lib = Library.init();
    const xmas = lib.indexOfBuiltin(.christmas);
    lib.items[xmas].color_buf[0] = palette.hex(0x123456);
    lib.items[xmas].priority = 25;

    var mine = palette.builtin(.ocean);
    mine.setName("My \"quoted\" \\ palette é");
    mine.priority = 30;
    mine.rule_count = 0;
    _ = mine.addRule(.{ .weekday = .{ .month = 11, .weekday = .thursday, .nth = 4, .days = 1 } });
    _ = mine.addRule(.{ .easter = .{ .before = 47, .after = 0 } });
    _ = mine.addRule(.{ .range = .{ .from = .{ .month = 12, .day = 26 }, .to = .{ .month = 1, .day = 2 } } });
    const mine_index = lib.add(mine).?;

    const back = try roundTrip(&lib);
    try std.testing.expectEqual(lib.len, back.len);
    for (lib.all(), back.all()) |*a, *b| try std.testing.expect(a.sameAs(b));
    try std.testing.expect(back.isEdited(back.indexOfBuiltin(.christmas)));
    try std.testing.expectEqualStrings("My \"quoted\" \\ palette é", back.items[mine_index].name());
}

test "high contrast options round-trip" {
    var lib = Library.init();
    var mine = palette.builtin(.high_contrast);
    mine.setName("Strong");
    _ = lib.add(mine).?;
    const back = try roundTrip(&lib);
    const p = &back.items[back.len - 1];
    try std.testing.expect(p.high_contrast);
    try std.testing.expectEqual(palette.hex(0x6E6E6E), p.file.?);
}

fn expectProblem(text: []const u8, expected: []const u8) !void {
    var lib = Library.init();
    const before = lib.len;
    var problem: Problem = .{};
    try std.testing.expectError(error.Invalid, apply(&lib, std.testing.allocator, text, &problem));
    try std.testing.expectEqualStrings(expected, problem.text());
    // Nothing was applied.
    try std.testing.expectEqual(before, lib.len);
}

const head = "{\"format\":\"diskmosaic-palettes\",\"version\":1,\"palettes\":[";

test "bad files name the first problem and change nothing" {
    try expectProblem("not json", "It isn't valid JSON.");
    try expectProblem("{\"format\":\"other\"}", "It isn't a DiskMosaic palette file.");
    try expectProblem("{\"format\":\"diskmosaic-palettes\",\"version\":2,\"palettes\":[]}", "It was saved by a newer version of DiskMosaic.");
    try expectProblem(head ++ "{\"name\":\"A\",\"colors\":[\"#000000\",\"#FFFFFF\"]},{\"name\":\"B\",\"colors\":[\"#000000\"]}]}", "\"B\" has 1 color; it needs 2 to 16.");
    try expectProblem(head ++ "{\"name\":\"C\",\"colors\":[\"#000000\",\"red\"]}]}", "\"C\": colors should look like #FF8A65.");
    try expectProblem(head ++ "{\"name\":\"D\",\"colors\":[\"#000000\",\"#FFFFFF\"],\"dates\":[{\"kind\":\"range\",\"from\":\"02-30\",\"to\":\"03-01\"}]}]}", "\"D\" has a date rule that isn't a real date.");
    try expectProblem(head ++ "{\"name\":\"E\",\"builtin\":\"nope\",\"colors\":[\"#000000\",\"#FFFFFF\"]}]}", "\"E\": there is no built-in palette \"nope\".");
    try expectProblem(head ++ "{\"colors\":[\"#000000\",\"#FFFFFF\"]}]}", "Palette 1 has no name.");
}

test "unknown fields are ignored and names are made unique" {
    var lib = Library.init();
    var problem: Problem = .{};
    try apply(&lib, std.testing.allocator, head ++
        "{\"name\":\"Ocean\",\"colors\":[\"#000000\",\"ffffff\"],\"future_field\":1}," ++
        "{\"name\":\"Ocean\",\"colors\":[\"#000000\",\"#FFFFFF\"]}]}", &problem);
    try std.testing.expectEqualStrings("Ocean (2)", lib.items[lib.len - 2].name());
    try std.testing.expectEqualStrings("Ocean (3)", lib.items[lib.len - 1].name());
}

test "parseHex" {
    try std.testing.expectEqual(palette.hex(0xFF8A65), parseHex("#FF8A65").?);
    try std.testing.expectEqual(palette.hex(0xFF8A65), parseHex("ff8a65").?);
    try std.testing.expectEqual(@as(?palette.Rgb, null), parseHex("#FF8A6"));
    try std.testing.expectEqual(@as(?palette.Rgb, null), parseHex("#GG8A65"));
}

fn exportText(buf: []u8, palettes: []const Palette) []const u8 {
    return format(buf, palettes, false).?;
}

test "import adds new palettes and asks about taken names" {
    var lib = Library.init();
    var mine = palette.builtin(.ocean);
    mine.setName("Thanksgiving");
    mine.priority = 20;
    _ = mine.addRule(.{ .weekday = .{ .month = 11, .weekday = .thursday, .nth = 4 } });

    var buf: [8 * 1024]u8 = undefined;
    const text = exportText(&buf, &.{mine});
    var parsed: [palette.max_palettes]Palette = undefined;
    var problem: Problem = .{};
    const n = try parse(std.testing.allocator, text, &parsed, &problem);
    try std.testing.expectEqual(@as(usize, 1), n);
    try std.testing.expectEqual(@as(?usize, null), conflictFor(&lib, &parsed[0]));
    try std.testing.expectEqual(ImportResult.added, importPalette(&lib, parsed[0], .skip));
    const i = lib.indexOfKey("custom:Thanksgiving").?;
    try std.testing.expectEqual(@as(u8, 20), lib.items[i].priority);

    // The same file again: already there, and the name is taken.
    try std.testing.expect(alreadyHave(&lib, &parsed[0]));
    try std.testing.expectEqual(@as(?usize, i), conflictFor(&lib, &parsed[0]));
    try std.testing.expectEqual(ImportResult.skipped, importPalette(&lib, parsed[0], .skip));
    try std.testing.expectEqual(ImportResult.added, importPalette(&lib, parsed[0], .keep_both));
    try std.testing.expect(lib.indexOfKey("custom:Thanksgiving (2)") != null);
}

test "import replace keeps a built-in's name and status" {
    var lib = Library.init();
    var theirs = palette.builtin(.christmas);
    theirs.builtin = null;
    theirs.setName("CHRISTMAS");
    _ = theirs.removeColor(0);
    try std.testing.expect(!alreadyHave(&lib, &theirs));
    const ci = lib.indexOfBuiltin(.christmas);
    try std.testing.expectEqual(@as(?usize, ci), conflictFor(&lib, &theirs));
    try std.testing.expectEqual(ImportResult.replaced, importPalette(&lib, theirs, .replace));
    try std.testing.expectEqualStrings("Christmas", lib.items[ci].name());
    try std.testing.expectEqual(@as(?palette.Builtin, .christmas), lib.items[ci].builtin);
    try std.testing.expect(lib.isEdited(ci));
    lib.resetBuiltin(ci);
    try std.testing.expect(!lib.isEdited(ci));
}

test "an unchanged built-in counts as already there" {
    const lib = Library.init();
    var copy = palette.builtin(.forest);
    copy.builtin = null;
    try std.testing.expect(alreadyHave(&lib, &copy));
}

test "import drops a built-in id from a shared file" {
    var lib = Library.init();
    var p = palette.builtin(.pastel);
    p.setName("Soft");
    // A file written with built-in ids still only adds a palette.
    p.builtin = .pastel;
    try std.testing.expectEqual(ImportResult.added, importPalette(&lib, p, .skip));
    const i = lib.indexOfKey("custom:Soft").?;
    try std.testing.expectEqual(@as(?palette.Builtin, null), lib.items[i].builtin);
}

test "import reports a full library" {
    var lib = Library.init();
    var p = palette.builtin(.ocean);
    var name_buf: [16]u8 = undefined;
    var i: usize = 0;
    while (lib.len < palette.max_palettes) : (i += 1) {
        p.setName(std.fmt.bufPrint(&name_buf, "P{d}", .{i}) catch unreachable);
        _ = lib.add(p);
    }
    p.setName("One more");
    try std.testing.expectEqual(ImportResult.full, importPalette(&lib, p, .skip));
}

test "export file names are safe" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("Christmas.json", exportFileName(&buf, "Christmas"));
    try std.testing.expectEqualStrings("St. Patrick's Day.json", exportFileName(&buf, "St. Patrick's Day"));
    try std.testing.expectEqualStrings("a-b-c.json", exportFileName(&buf, "a/b:c"));
    try std.testing.expectEqualStrings("Forest (2).json", exportFileName(&buf, "Forest (2)"));
    try std.testing.expectEqualStrings("palette.json", exportFileName(&buf, "///"));
    try std.testing.expectEqualStrings("Café.json", exportFileName(&buf, "Café"));
    // Cut short without splitting the é.
    var small: [9]u8 = undefined;
    try std.testing.expectEqualStrings("Caf.json", exportFileName(&small, "Café"));
}
