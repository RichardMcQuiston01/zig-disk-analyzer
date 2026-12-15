//! Batch Rename: work out new names for many items at once, check them, and
//! rename them, with one step of undo. It follows PowerToys PowerRename.
//!
//! - Search for text, or a regular expression (`regex.zig`), and replace
//!   the first match or every match.
//! - Act on the whole name, the name without its extension, or only the
//!   extension.
//! - The replacement can use `$1` to `$9` (regex groups), `${}` counters,
//!   and `$YYYY`-style dates from when each item was last changed.
//! - Then change the case: lower, UPPER, Sentence or Each Word.
//!
//! No drawing code here, so it can all be unit-tested.

const std = @import("std");
const Io = std.Io;
const regex = @import("regex.zig");
const filemgr = @import("filemgr.zig");
const calendar = @import("calendar.zig");

pub const ApplyTo = enum { name_and_extension, name_only, extension_only };
pub const Case = enum { none, lower, upper, sentence, each_word };

pub const Options = struct {
    search: []const u8 = "",
    replace: []const u8 = "",
    use_regex: bool = false,
    match_case: bool = false,
    /// Replace every match, not only the first.
    all_matches: bool = true,
    apply_to: ApplyTo = .name_and_extension,
    case: Case = .none,
};

pub const Item = struct {
    name: []const u8,
    is_dir: bool,
    /// Unix seconds, 0 when unknown. Used by the date tokens.
    modified: i64 = 0,
};

pub const Status = enum {
    unchanged,
    renamed,
    /// The new name can't be used; `Row.problem` says why.
    invalid,
    /// Two items would get the same name.
    duplicate,
    /// Something else in the folder already has the name.
    exists,
};

pub const Row = struct {
    new_name: []const u8,
    status: Status,
    problem: []const u8 = "",
};

pub const Preview = struct {
    arena: std.heap.ArenaAllocator,
    /// One per item, in the same order.
    rows: []Row,
    /// How many items get a new name.
    renamed: usize = 0,
    /// How many items the search matched.
    matched: usize = 0,
    /// How many new names can't be used.
    problems: usize = 0,
    /// Set when the search or replacement can't be used at all, such as a
    /// regex with a mistake in it. Then nothing is renamed.
    pattern_error: ?[]const u8 = null,

    pub fn deinit(self: *Preview) void {
        self.arena.deinit();
    }
};

/// Work out the new names for `items`. `others` are the names of the other
/// things in the folder, which the new names mustn't take. `utc_offset` is
/// the local time zone's offset in seconds, for the date tokens.
pub fn preview(gpa: std.mem.Allocator, items: []const Item, others: []const []const u8, options: Options, utc_offset: i64) error{OutOfMemory}!Preview {
    var result: Preview = .{ .arena = .init(gpa), .rows = &.{} };
    errdefer result.arena.deinit();
    const a = result.arena.allocator();
    result.rows = try a.alloc(Row, items.len);
    for (items, result.rows) |item, *row| row.* = .{ .new_name = item.name, .status = .unchanged };

    // The search, as a regex either way: plain text is escaped.
    var re: ?regex.Regex = null;
    defer if (re) |*r| r.deinit();
    // With nothing to search for, a replacement takes the place of the
    // whole name (or the part picked in Apply to).
    const whole = options.search.len == 0 and options.replace.len > 0;
    if (options.search.len > 0 or whole) {
        const pattern = if (whole) "^[\\s\\S]*$" else if (options.use_regex) options.search else try escapeRegex(a, options.search);
        var message: []const u8 = "";
        re = regex.compile(gpa, pattern, .{ .ignore_case = !options.match_case }, &message) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid => {
                result.pattern_error = try std.fmt.allocPrint(a, "The search isn't a valid regular expression: {s}", .{message});
                return result;
            },
        };
    }

    var tokens: []const Token = &.{};
    if (re) |*r| {
        var message: []const u8 = "";
        tokens = parseReplacement(a, options.replace, options.use_regex, r.groups, &message) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid => {
                result.pattern_error = message;
                return result;
            },
        };
    }

    var counter_index: i64 = 0;
    for (items, result.rows) |item, *row| {
        const parts = split(item.name, item.is_dir);
        var part: []const u8 = switch (options.apply_to) {
            .name_and_extension => item.name,
            .name_only => parts.stem,
            .extension_only => parts.extension orelse continue,
        };
        if (re) |*r| {
            const replaced = replaceAll(a, r, part, tokens, options.all_matches, .{ .index = counter_index, .modified = item.modified, .utc_offset = utc_offset }) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.TooComplex => {
                    result.pattern_error = "The regular expression takes too long on some names. Try a simpler one.";
                    return result;
                },
            };
            if (replaced) |text| {
                part = text;
                counter_index += 1;
                result.matched += 1;
            }
        }
        part = try changeCase(a, part, options.case);
        row.new_name = switch (options.apply_to) {
            .name_and_extension => part,
            .name_only => if (parts.extension) |ext| try std.mem.concat(a, u8, &.{ part, ".", ext }) else part,
            .extension_only => if (part.len == 0) parts.stem else try std.mem.concat(a, u8, &.{ parts.stem, ".", part }),
        };
    }

    // Check the new names against each other and the rest of the folder.
    for (items, result.rows, 0..) |item, *row, i| {
        if (std.mem.eql(u8, row.new_name, item.name)) continue;
        row.status = .renamed;
        if (filemgr.nameProblem(row.new_name)) |why| {
            row.status = .invalid;
            row.problem = why;
            continue;
        }
        for (others) |other| {
            if (filemgr.namesEqual(other, row.new_name)) {
                row.status = .exists;
                row.problem = "Something else in the folder has this name.";
                break;
            }
        }
        if (row.status != .renamed) continue;
        for (items, result.rows, 0..) |other_item, other_row, j| {
            if (j == i) continue;
            const keeps_name = std.mem.eql(u8, other_row.new_name, other_item.name);
            if (keeps_name and filemgr.namesEqual(other_item.name, row.new_name)) {
                row.status = .exists;
                row.problem = "Another selected item keeps this name.";
                break;
            }
            if (j < i and !keeps_name and filemgr.namesEqual(other_row.new_name, row.new_name)) {
                row.status = .duplicate;
                row.problem = "An item above gets the same name.";
                break;
            }
        }
    }
    for (result.rows) |row| switch (row.status) {
        .renamed => result.renamed += 1,
        .invalid, .duplicate, .exists => result.problems += 1,
        .unchanged => {},
    };
    return result;
}

/// A name split at its last dot. Folders, and names that start with their
/// only dot (`.gitignore`), have no extension.
pub fn split(name: []const u8, is_dir: bool) struct { stem: []const u8, extension: ?[]const u8 } {
    if (is_dir) return .{ .stem = name, .extension = null };
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return .{ .stem = name, .extension = null };
    if (dot == 0) return .{ .stem = name, .extension = null };
    return .{ .stem = name[0..dot], .extension = name[dot + 1 ..] };
}

fn escapeRegex(a: std.mem.Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |c| {
        if (std.mem.indexOfScalar(u8, "\\^$.|?*+()[]{}/", c) != null) try out.append(a, '\\');
        try out.append(a, c);
    }
    return out.items;
}

// --- the replacement --------------------------------------------------------------

const DatePart = enum { yyyy, yy, y, mmmm, mmm, mm_month, m_month, dddd, ddd, dd, d, hh, h, mm_minute, m_minute, ss, s, fff, ff, f };

/// The date tokens, longest first so `$YYYY` isn't read as `$YY` and `YY`.
const date_tokens = [_]struct { text: []const u8, part: DatePart }{
    .{ .text = "YYYY", .part = .yyyy }, .{ .text = "MMMM", .part = .mmmm },    .{ .text = "DDDD", .part = .dddd },
    .{ .text = "MMM", .part = .mmm },   .{ .text = "DDD", .part = .ddd },      .{ .text = "fff", .part = .fff },
    .{ .text = "YY", .part = .yy },     .{ .text = "MM", .part = .mm_month },  .{ .text = "DD", .part = .dd },
    .{ .text = "hh", .part = .hh },     .{ .text = "mm", .part = .mm_minute }, .{ .text = "ss", .part = .ss },
    .{ .text = "ff", .part = .ff },     .{ .text = "Y", .part = .y },          .{ .text = "M", .part = .m_month },
    .{ .text = "D", .part = .d },       .{ .text = "h", .part = .h },          .{ .text = "m", .part = .m_minute },
    .{ .text = "s", .part = .s },       .{ .text = "f", .part = .f },
};

pub const Counter = struct {
    start: i64 = 0,
    increment: i64 = 1,
    padding: u8 = 0,
};

const Token = union(enum) {
    text: []const u8,
    group: u8,
    counter: Counter,
    date: DatePart,
};

/// Split the replacement into text, `$1` groups, `${}` counters and
/// `$YYYY` dates. `$$` is a plain `$`. Groups are read only for a regex.
fn parseReplacement(a: std.mem.Allocator, replace: []const u8, use_regex: bool, groups: usize, message: *[]const u8) error{ OutOfMemory, Invalid }![]const Token {
    var tokens: std.ArrayList(Token) = .empty;
    var text_start: usize = 0;
    var i: usize = 0;
    while (i < replace.len) {
        if (replace[i] != '$' or i + 1 >= replace.len) {
            i += 1;
            continue;
        }
        const next = replace[i + 1];
        var token: ?Token = null;
        var len: usize = 0;
        if (next == '$') {
            token = .{ .text = "$" };
            len = 2;
        } else if (next == '{') {
            const close = std.mem.indexOfScalarPos(u8, replace, i + 2, '}') orelse {
                message.* = "A ${ in the replacement is missing its }.";
                return error.Invalid;
            };
            token = .{ .counter = parseCounter(replace[i + 2 .. close]) orelse {
                message.* = "A counter can be ${}, or use start=, increment= and padding=, as in ${start=1;padding=3}.";
                return error.Invalid;
            } };
            len = close + 1 - i;
        } else if (use_regex and std.ascii.isDigit(next)) {
            const n = next - '0';
            if (n > groups) {
                message.* = if (groups == 0)
                    "The replacement uses a $ group, but the search has no ( ) groups."
                else
                    "The replacement uses a $ group number that the search doesn't have.";
                return error.Invalid;
            }
            token = .{ .group = n };
            len = 2;
        } else {
            for (date_tokens) |d| {
                if (std.mem.startsWith(u8, replace[i + 1 ..], d.text)) {
                    token = .{ .date = d.part };
                    len = 1 + d.text.len;
                    break;
                }
            }
        }
        if (token) |t| {
            if (i > text_start) try tokens.append(a, .{ .text = replace[text_start..i] });
            try tokens.append(a, t);
            i += len;
            text_start = i;
        } else {
            i += 1;
        }
    }
    if (text_start < replace.len) try tokens.append(a, .{ .text = replace[text_start..] });
    return tokens.items;
}

/// The inside of `${...}`: empty, or `key=value` pairs split by `;`.
fn parseCounter(spec: []const u8) ?Counter {
    var counter: Counter = .{};
    var it = std.mem.splitScalar(u8, spec, ';');
    while (it.next()) |raw| {
        const pair = std.mem.trim(u8, raw, " ");
        if (pair.len == 0) continue;
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse return null;
        const key = std.mem.trim(u8, pair[0..eq], " ");
        const value = std.fmt.parseInt(i64, std.mem.trim(u8, pair[eq + 1 ..], " "), 10) catch return null;
        if (std.mem.eql(u8, key, "start")) {
            counter.start = value;
        } else if (std.mem.eql(u8, key, "increment")) {
            counter.increment = value;
        } else if (std.mem.eql(u8, key, "padding")) {
            if (value < 0 or value > 20) return null;
            counter.padding = @intCast(value);
        } else return null;
    }
    return counter;
}

const Context = struct {
    /// This item's place among the items the search matched, from 0.
    index: i64,
    modified: i64,
    utc_offset: i64,
};

/// `text` with the matches replaced, or null if the search didn't match.
fn replaceAll(a: std.mem.Allocator, re: *const regex.Regex, text: []const u8, tokens: []const Token, all: bool, ctx: Context) error{ OutOfMemory, TooComplex }!?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var copied: usize = 0;
    var from: usize = 0;
    var matched = false;
    while (from <= text.len) {
        const m = (try re.find(text, from)) orelse break;
        matched = true;
        const whole = m.group(0).?;
        try out.appendSlice(a, text[copied..whole.start]);
        try expand(a, &out, tokens, text, m, ctx);
        copied = whole.end;
        if (!all) break;
        if (whole.end == whole.start) {
            // An empty match: step past one character before looking again.
            if (whole.end >= text.len) break;
            from = whole.end + (std.unicode.utf8ByteSequenceLength(text[whole.end]) catch 1);
            from = @min(from, text.len);
        } else {
            from = whole.end;
        }
    }
    if (!matched) return null;
    try out.appendSlice(a, text[copied..]);
    return out.items;
}

fn expand(a: std.mem.Allocator, out: *std.ArrayList(u8), tokens: []const Token, text: []const u8, m: regex.Match, ctx: Context) error{OutOfMemory}!void {
    for (tokens) |token| switch (token) {
        .text => |t| try out.appendSlice(a, t),
        .group => |n| if (m.group(n)) |span| try out.appendSlice(a, text[span.start..span.end]),
        .counter => |c| {
            const value = c.start + ctx.index * c.increment;
            var buf: [32]u8 = undefined;
            const digits = std.fmt.bufPrint(&buf, "{d}", .{@abs(value)}) catch unreachable;
            if (value < 0) try out.append(a, '-');
            if (digits.len < c.padding) try out.appendNTimes(a, '0', c.padding - digits.len);
            try out.appendSlice(a, digits);
        },
        .date => |part| try appendDate(a, out, part, ctx.modified, ctx.utc_offset),
    };
}

const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const day_names = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };

fn appendDate(a: std.mem.Allocator, out: *std.ArrayList(u8), part: DatePart, unix: i64, utc_offset: i64) error{OutOfMemory}!void {
    const date = calendar.localDate(unix, utc_offset);
    const seconds_today: u32 = @intCast(@mod(unix + utc_offset, std.time.s_per_day));
    const hour = seconds_today / 3600;
    const minute = seconds_today / 60 % 60;
    const second = seconds_today % 60;
    const year: u32 = @intCast(@max(0, date.year));
    var buf: [16]u8 = undefined;
    const text: []const u8 = switch (part) {
        .yyyy => std.fmt.bufPrint(&buf, "{d:0>4}", .{year}) catch unreachable,
        .yy => std.fmt.bufPrint(&buf, "{d:0>2}", .{year % 100}) catch unreachable,
        .y => std.fmt.bufPrint(&buf, "{d}", .{year % 10}) catch unreachable,
        .mmmm => month_names[date.month - 1],
        .mmm => month_names[date.month - 1][0..3],
        .mm_month => std.fmt.bufPrint(&buf, "{d:0>2}", .{date.month}) catch unreachable,
        .m_month => std.fmt.bufPrint(&buf, "{d}", .{date.month}) catch unreachable,
        .dddd => day_names[@intFromEnum(calendar.weekdayOf(date))],
        .ddd => day_names[@intFromEnum(calendar.weekdayOf(date))][0..3],
        .dd => std.fmt.bufPrint(&buf, "{d:0>2}", .{date.day}) catch unreachable,
        .d => std.fmt.bufPrint(&buf, "{d}", .{date.day}) catch unreachable,
        .hh => std.fmt.bufPrint(&buf, "{d:0>2}", .{hour}) catch unreachable,
        .h => std.fmt.bufPrint(&buf, "{d}", .{hour}) catch unreachable,
        .mm_minute => std.fmt.bufPrint(&buf, "{d:0>2}", .{minute}) catch unreachable,
        .m_minute => std.fmt.bufPrint(&buf, "{d}", .{minute}) catch unreachable,
        .ss => std.fmt.bufPrint(&buf, "{d:0>2}", .{second}) catch unreachable,
        .s => std.fmt.bufPrint(&buf, "{d}", .{second}) catch unreachable,
        // Times are kept to the second, so milliseconds are always zero.
        .fff => "000",
        .ff => "00",
        .f => "0",
    };
    try out.appendSlice(a, text);
}

// --- changing case ----------------------------------------------------------------

fn changeCase(a: std.mem.Allocator, text: []const u8, case: Case) error{OutOfMemory}![]const u8 {
    if (case == .none) return text;
    var out: std.ArrayList(u8) = .empty;
    try out.ensureTotalCapacity(a, text.len);
    var first_letter = true;
    var previous_is_letter = false;
    var i: usize = 0;
    while (i < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        const end = @min(i + len, text.len);
        const cp = std.unicode.utf8Decode(text[i..end]) catch {
            try out.appendSlice(a, text[i..end]);
            i = end;
            continue;
        };
        const is_letter = regex.lower(cp) != regex.upper(cp) or std.ascii.isDigit(@intCast(@min(cp, 0x7F))) and cp < 0x80;
        const changed: u21 = switch (case) {
            .none => cp,
            .lower => regex.lower(cp),
            .upper => regex.upper(cp),
            .sentence => if (first_letter and is_letter) regex.upper(cp) else regex.lower(cp),
            .each_word => if (!previous_is_letter and cp != '\'') regex.upper(cp) else regex.lower(cp),
        };
        if (is_letter) first_letter = false;
        previous_is_letter = is_letter or cp == '\'';
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(changed, &buf) catch {
            try out.appendSlice(a, text[i..end]);
            i = end;
            continue;
        };
        try out.appendSlice(a, buf[0..n]);
        i = end;
    }
    return out.items;
}

// --- renaming ---------------------------------------------------------------------

pub const Pair = struct {
    from: []const u8,
    to: []const u8,
};

pub const Outcome = struct {
    /// The renames that worked, to undo them later. In `gpa`'s arena given
    /// to `apply`.
    done: []Pair,
    failed: usize,
    /// The first thing that went wrong, if anything did.
    first_failure: ?[]const u8,
};

/// Rename each `from` to `to` in `dir`. When a new name is another item's
/// old name (as when swapping two names), everything is first moved to a
/// temporary name, so the order doesn't matter.
pub fn apply(a: std.mem.Allocator, io: Io, dir: []const u8, pairs: []const Pair) error{OutOfMemory}!Outcome {
    var done: std.ArrayList(Pair) = .empty;
    var failed: usize = 0;
    var first_failure: ?[]const u8 = null;

    if (!needsTwoSteps(pairs)) {
        for (pairs) |p| {
            filemgr.rename(a, io, dir, p.from, p.to) catch |err| {
                failed += 1;
                if (first_failure == null) first_failure = try describeFailure(a, p.from, err);
                continue;
            };
            try done.append(a, p);
        }
        return .{ .done = done.items, .failed = failed, .first_failure = first_failure };
    }

    // Step 1: everything to a temporary name.
    const temps = try a.alloc(?[]const u8, pairs.len);
    for (pairs, temps, 0..) |p, *temp, i| {
        temp.* = null;
        var buf: [64]u8 = undefined;
        var n: usize = 0;
        const name = while (n < 100) : (n += 1) {
            const candidate = std.fmt.bufPrint(&buf, ".diskmosaic-rename-{d}-{d}.tmp", .{ i, n }) catch unreachable;
            const path = try filemgr.join(a, dir, candidate);
            if (!filemgr.exists(io, path)) break try a.dupe(u8, candidate);
        } else null;
        const temp_name = name orelse {
            failed += 1;
            if (first_failure == null) first_failure = try describeFailure(a, p.from, error.Failed);
            continue;
        };
        filemgr.rename(a, io, dir, p.from, temp_name) catch |err| {
            failed += 1;
            if (first_failure == null) first_failure = try describeFailure(a, p.from, err);
            continue;
        };
        temp.* = temp_name;
    }
    // Step 2: each temporary name to its new name, or back if that fails.
    for (pairs, temps) |p, temp| {
        const temp_name = temp orelse continue;
        filemgr.rename(a, io, dir, temp_name, p.to) catch |err| {
            failed += 1;
            if (first_failure == null) first_failure = try describeFailure(a, p.from, err);
            filemgr.rename(a, io, dir, temp_name, p.from) catch {
                first_failure = try std.fmt.allocPrint(a, "\"{s}\" couldn't be renamed, and is now called \"{s}\". Rename it back by hand.", .{ p.from, temp_name });
            };
            continue;
        };
        try done.append(a, p);
    }
    return .{ .done = done.items, .failed = failed, .first_failure = first_failure };
}

/// Whether some new name is another item's old name.
fn needsTwoSteps(pairs: []const Pair) bool {
    for (pairs, 0..) |p, i| {
        for (pairs, 0..) |q, j| {
            if (i != j and filemgr.namesEqual(p.to, q.from)) return true;
        }
    }
    return false;
}

fn describeFailure(a: std.mem.Allocator, name: []const u8, err: filemgr.ChangeError) error{OutOfMemory}![]const u8 {
    const why: []const u8 = switch (err) {
        error.Exists => "something with the new name is already there",
        error.BadName => "the new name can't be used",
        error.OutOfMemory => return error.OutOfMemory,
        error.Failed => "it may be in use, or need permission",
    };
    return std.fmt.allocPrint(a, "\"{s}\" couldn't be renamed: {s}.", .{ name, why });
}

/// The pairs that undo `done`: each new name back to its old one.
pub fn reversed(a: std.mem.Allocator, done: []const Pair) error{OutOfMemory}![]Pair {
    const out = try a.alloc(Pair, done.len);
    for (done, out) |p, *r| r.* = .{ .from = try a.dupe(u8, p.to), .to = try a.dupe(u8, p.from) };
    return out;
}

// --- tests ------------------------------------------------------------------------

const testing = std.testing;

fn expectNames(items: []const Item, options: Options, want: []const []const u8) !void {
    var p = try preview(testing.allocator, items, &.{}, options, 0);
    defer p.deinit();
    try testing.expect(p.pattern_error == null);
    for (p.rows, want) |row, w| try testing.expectEqualStrings(w, row.new_name);
}

fn files(comptime names: []const []const u8) [names.len]Item {
    var out: [names.len]Item = undefined;
    for (names, &out) |n, *item| item.* = .{ .name = n, .is_dir = false };
    return out;
}

test "plain search and replace, first or all" {
    const items = files(&.{ "powertoys-powerrename.txt", "notes.txt" });
    try expectNames(&items, .{ .search = "power", .replace = "super", .all_matches = false }, &.{ "supertoys-powerrename.txt", "notes.txt" });
    try expectNames(&items, .{ .search = "power", .replace = "super" }, &.{ "supertoys-superrename.txt", "notes.txt" });
    try expectNames(&items, .{ .search = "POWER", .replace = "x", .match_case = true }, &.{ "powertoys-powerrename.txt", "notes.txt" });
    try expectNames(&items, .{ .search = "POWER", .replace = "x" }, &.{ "xtoys-xrename.txt", "notes.txt" });
    // Regex symbols are plain text without Regex.
    const dots = files(&.{"a.b.c"});
    try expectNames(&dots, .{ .search = ".", .replace = "_" }, &.{"a_b_c"});
}

test "name only, extension only" {
    const items = [_]Item{ .{ .name = "txt.txt", .is_dir = false }, .{ .name = "txt.folder", .is_dir = true } };
    try expectNames(&items, .{ .search = "txt", .replace = "New", .apply_to = .name_only }, &.{ "New.txt", "New.folder" });
    try expectNames(&items, .{ .search = "txt", .replace = "md", .apply_to = .extension_only }, &.{ "txt.md", "txt.folder" });
    try expectNames(&items, .{ .search = "txt", .replace = "", .apply_to = .extension_only }, &.{ "txt", "txt.folder" });
}

test "regex groups" {
    const items = files(&.{ "29-03-2020 trip.jpg", "a.png", "b.jpg" });
    try expectNames(&items, .{ .search = "(\\d\\d)-(\\d\\d)-(\\d{4})", .replace = "$3-$2-$1", .use_regex = true }, &.{ "2020-03-29 trip.jpg", "a.png", "b.jpg" });
    try expectNames(&items, .{ .search = "(.*)\\.png", .replace = "foo_$1.png", .use_regex = true }, &.{ "29-03-2020 trip.jpg", "foo_a.png", "b.jpg" });
    try expectNames(&items, .{ .search = "^", .replace = "x_", .use_regex = true }, &.{ "x_29-03-2020 trip.jpg", "x_a.png", "x_b.jpg" });
    try expectNames(&items, .{ .search = "$", .replace = "!", .use_regex = true, .apply_to = .name_only }, &.{ "29-03-2020 trip!.jpg", "a!.png", "b!.jpg" });
    // Empty matches between characters.
    const ab = files(&.{"ab"});
    try expectNames(&ab, .{ .search = "x*", .replace = "-", .use_regex = true }, &.{"-a-b-"});
    // $$ is a dollar sign.
    try expectNames(&ab, .{ .search = "a", .replace = "$$", .use_regex = true }, &.{"$b"});
}

test "counters" {
    const items = files(&.{ "a.jpg", "ab.jpg", "abc.jpg", "zzz.jpg" });
    try expectNames(&items, .{ .search = "a", .replace = "Image_${padding=4;increment=2;start=10}_" }, &.{ "Image_0010_.jpg", "Image_0012_b.jpg", "Image_0014_bc.jpg", "zzz.jpg" });
    try expectNames(&items, .{ .search = "^.*$", .replace = "Photo ${start=1}", .use_regex = true, .apply_to = .name_only }, &.{ "Photo 1.jpg", "Photo 2.jpg", "Photo 3.jpg", "Photo 4.jpg" });
    try expectNames(&items, .{ .search = "a", .replace = "${}" }, &.{ "0.jpg", "1b.jpg", "2bc.jpg", "zzz.jpg" });
    try expectNames(&items, .{ .search = "a", .replace = "${start=1;increment=-2}" }, &.{ "1.jpg", "-1b.jpg", "-3bc.jpg", "zzz.jpg" });
}

test "an empty search renames the whole name, or the part picked" {
    const items = files(&.{ "20200718_103516.jpg", "20201217_205941.JPG" });
    try expectNames(&items, .{ .replace = "photo_${start=1;padding=3}.jpg" }, &.{ "photo_001.jpg", "photo_002.jpg" });
    try expectNames(&items, .{ .replace = "photo_${start=1;padding=3}", .apply_to = .name_only }, &.{ "photo_001.jpg", "photo_002.JPG" });
    try expectNames(&items, .{ .replace = "jpeg", .apply_to = .extension_only, .use_regex = true }, &.{ "20200718_103516.jpeg", "20201217_205941.jpeg" });
    var p = try preview(testing.allocator, &items, &.{}, .{ .search = "x" }, 0);
    defer p.deinit();
    try testing.expectEqual(@as(usize, 0), p.matched);
}

test "dates from when each item was last changed" {
    // 2020-11-02 14:05:09 UTC was a Monday.
    const items = [_]Item{.{ .name = "powertoys.png", .is_dir = false, .modified = 1604325909 }};
    try expectNames(&items, .{ .search = "powertoys", .replace = "$MMM-$DD-$YY-powertoys" }, &.{"Nov-02-20-powertoys.png"});
    try expectNames(&items, .{ .search = "powertoys", .replace = "$YYYY$MM$DD_$hh$mm$ss" }, &.{"20201102_140509.png"});
    try expectNames(&items, .{ .search = "powertoys", .replace = "$DDDD $D $MMMM $M $h:$m:$s.$fff" }, &.{"Monday 2 November 11 14:5:9.000.png"});
    try expectNames(&items, .{ .search = "powertoys", .replace = "$DDD $Y" }, &.{"Mon 0.png"});
    // A time zone one hour behind.
    var p = try preview(testing.allocator, &items, &.{}, .{ .search = "powertoys", .replace = "$hh" }, -3600);
    defer p.deinit();
    try testing.expectEqualStrings("13.png", p.rows[0].new_name);
}

test "changing case" {
    const items = files(&.{"the QUICK brown-fox's café.TXT"});
    try expectNames(&items, .{ .case = .lower }, &.{"the quick brown-fox's café.txt"});
    try expectNames(&items, .{ .case = .upper }, &.{"THE QUICK BROWN-FOX'S CAFÉ.TXT"});
    try expectNames(&items, .{ .case = .sentence, .apply_to = .name_only }, &.{"The quick brown-fox's café.TXT"});
    try expectNames(&items, .{ .case = .each_word, .apply_to = .name_only }, &.{"The Quick Brown-Fox's Café.TXT"});
    const numbers = files(&.{"2024 report"});
    try expectNames(&numbers, .{ .case = .sentence }, &.{"2024 report"});
}

test "problems: bad names, duplicates and names already taken" {
    const items = files(&.{ "a.txt", "b.txt", "c.txt", "keep.txt" });
    var p = try preview(testing.allocator, &items, &.{"other.txt"}, .{ .search = "^[abc]", .replace = "x", .use_regex = true }, 0);
    defer p.deinit();
    try testing.expectEqual(Status.renamed, p.rows[0].status);
    try testing.expectEqual(Status.duplicate, p.rows[1].status);
    try testing.expectEqual(Status.duplicate, p.rows[2].status);
    try testing.expectEqual(Status.unchanged, p.rows[3].status);
    try testing.expectEqual(@as(usize, 1), p.renamed);
    try testing.expectEqual(@as(usize, 2), p.problems);

    var taken = try preview(testing.allocator, &items, &.{"other.txt"}, .{ .search = "a", .replace = "other" }, 0);
    defer taken.deinit();
    try testing.expectEqual(Status.exists, taken.rows[0].status);

    var kept = try preview(testing.allocator, &items, &.{}, .{ .search = "^a", .replace = "keep", .use_regex = true }, 0);
    defer kept.deinit();
    try testing.expectEqual(Status.exists, kept.rows[0].status);

    var bad = try preview(testing.allocator, &items, &.{}, .{ .search = "a", .replace = "a/b" }, 0);
    defer bad.deinit();
    try testing.expectEqual(Status.invalid, bad.rows[0].status);

    // Swapping two names is fine: each old name is freed.
    const pair = files(&.{ "one", "two" });
    var swap = try preview(testing.allocator, &pair, &.{}, .{ .search = "^(one|two)$", .replace = "x$1", .use_regex = true }, 0);
    defer swap.deinit();
    try testing.expectEqual(@as(usize, 0), swap.problems);
}

test "mistakes in the search or replacement" {
    const items = files(&.{"a"});
    const cases = [_]Options{
        .{ .search = "(a", .use_regex = true },
        .{ .search = "a", .replace = "$1", .use_regex = true },
        .{ .search = "(a)", .replace = "$2", .use_regex = true },
        .{ .search = "a", .replace = "${start=x}" },
        .{ .search = "a", .replace = "${padding=3" },
    };
    for (cases) |options| {
        var p = try preview(testing.allocator, &items, &.{}, options, 0);
        defer p.deinit();
        try testing.expect(p.pattern_error != null);
    }
    // Without Regex, $1 is plain text.
    try expectNames(&items, .{ .search = "a", .replace = "$1" }, &.{"$1"});
}

test "split names at the last dot" {
    try testing.expectEqualStrings("archive.tar", split("archive.tar.gz", false).stem);
    try testing.expectEqualStrings("gz", split("archive.tar.gz", false).extension.?);
    try testing.expect(split(".gitignore", false).extension == null);
    try testing.expect(split("v1.2", true).extension == null);
}

test "rename on disk, swap names, and undo" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var threaded = Io.Threaded.init(testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    for ([_][]const u8{ "one.txt", "two.txt", "three.txt" }) |name| {
        var f = try tmp.dir.createFile(io, name, .{});
        f.close(io);
    }
    const dir = try tmp.dir.realPathFileAlloc(io, ".", a);

    // A swap needs the two-step rename.
    const swap = [_]Pair{ .{ .from = "one.txt", .to = "two.txt" }, .{ .from = "two.txt", .to = "one.txt" }, .{ .from = "three.txt", .to = "3.txt" } };
    const outcome = try apply(a, io, dir, &swap);
    try testing.expectEqual(@as(usize, 0), outcome.failed);
    try testing.expectEqual(@as(usize, 3), outcome.done.len);
    try testing.expect(filemgr.exists(io, try filemgr.join(a, dir, "3.txt")));

    const undo = try reversed(a, outcome.done);
    const back = try apply(a, io, dir, undo);
    try testing.expectEqual(@as(usize, 0), back.failed);
    try testing.expect(filemgr.exists(io, try filemgr.join(a, dir, "three.txt")));
    try testing.expect(!filemgr.exists(io, try filemgr.join(a, dir, "3.txt")));

    // A name that's already taken fails without touching anything else.
    const clash = [_]Pair{.{ .from = "one.txt", .to = "three.txt" }};
    const failed = try apply(a, io, dir, &clash);
    try testing.expectEqual(@as(usize, 1), failed.failed);
    try testing.expect(failed.first_failure != null);
}
