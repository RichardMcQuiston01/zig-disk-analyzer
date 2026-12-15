//! A small regular expression engine for Batch Rename.
//!
//! The syntax follows ECMAScript (JavaScript), like PowerRename's:
//!
//! - Characters: literals, `.`, classes such as `[a-z0-9_]` and `[^.]`, and
//!   `\d \D \w \W \s \S`.
//! - Anchors: `^`, `$`, `\b`, `\B`.
//! - Groups: `( )` captures (up to 9), `(?: )` doesn't, and `(?<name> )`
//!   captures by number.
//! - Lookahead: `(?= )` and `(?! )`.
//! - Alternation: `a|b`.
//! - Quantifiers: `* + ? {n} {n,} {n,m}`, each made lazy with a `?` after it.
//! - Escapes: `\t \n \r \f \v \0 \xHH \uHHHH`, and `\` before any symbol.
//!
//! Not supported: back-references (`\1`) and lookbehind. Matching is by
//! Unicode character, and ignoring case covers ASCII and Latin-1 letters.
//!
//! It is a backtracking matcher with limits on work and depth, so a pattern
//! that would take too long fails with `error.TooComplex` instead of
//! freezing the app.

const std = @import("std");

/// Group 0 (the whole match) plus up to 9 numbered groups.
pub const max_groups = 10;
const max_marks = 32;
const slot_count = max_groups * 2 + max_marks;
const unset = std.math.maxInt(usize);
const max_insts = 20_000;
const max_repeat = 1000;
const step_limit = 1_000_000;
const depth_limit = 2_000;

pub const Options = struct {
    ignore_case: bool = false,
};

pub const Span = struct {
    start: usize,
    end: usize,
};

pub const Match = struct {
    spans: [max_groups]?Span = @splat(null),

    /// Group `n`, or null if it didn't take part in the match.
    pub fn group(self: Match, n: usize) ?Span {
        return if (n < max_groups) self.spans[n] else null;
    }
};

pub const CompileError = error{ OutOfMemory, Invalid };
pub const MatchError = error{TooComplex};

const Range = struct { lo: u21, hi: u21 };

const Class = struct {
    ranges: []const Range,
    negate: bool = false,
    /// From `\D`, `\W` and `\S` inside a class.
    not_digit: bool = false,
    not_word: bool = false,
    not_space: bool = false,
};

const Inst = union(enum) {
    char: u21,
    any,
    class: u16,
    bol,
    eol,
    word_boundary,
    not_word_boundary,
    jmp: u32,
    /// Try `first`, and if that fails, `second`.
    split: struct { first: u32, second: u32 },
    save: u16,
    /// Remember the position at the start of a loop body that can match
    /// nothing, so `check` can stop it looping forever.
    mark: u16,
    check: u16,
    look: struct { body: u32, next: u32, negate: bool },
    look_end,
    match,
};

pub const Regex = struct {
    arena: std.heap.ArenaAllocator,
    insts: []const Inst,
    classes: []const Class,
    /// Capturing groups, not counting group 0.
    groups: usize,
    ignore_case: bool,

    pub fn deinit(self: *Regex) void {
        self.arena.deinit();
    }

    /// The first match in `text` that starts at or after `from`.
    pub fn find(self: *const Regex, text: []const u8, from: usize) MatchError!?Match {
        var ctx: Ctx = .{ .text = text };
        var start = from;
        while (start <= text.len) {
            ctx.slots = @splat(unset);
            ctx.depth = 0;
            if (try self.run(&ctx, 0, start)) {
                var result: Match = .{};
                for (0..max_groups) |g| {
                    const s = ctx.slots[g * 2];
                    const e = ctx.slots[g * 2 + 1];
                    if (s != unset and e != unset and s <= e) result.spans[g] = .{ .start = s, .end = e };
                }
                return result;
            }
            if (start == text.len) break;
            start += decode(text, start).len;
        }
        return null;
    }

    const Ctx = struct {
        text: []const u8,
        slots: [slot_count]usize = @splat(unset),
        steps: usize = 0,
        depth: usize = 0,
    };

    fn run(self: *const Regex, ctx: *Ctx, pc_in: u32, pos_in: usize) MatchError!bool {
        ctx.depth += 1;
        defer ctx.depth -= 1;
        if (ctx.depth > depth_limit) return error.TooComplex;
        const text = ctx.text;
        var pc = pc_in;
        var pos = pos_in;
        while (true) {
            ctx.steps += 1;
            if (ctx.steps > step_limit) return error.TooComplex;
            switch (self.insts[pc]) {
                .match, .look_end => return true,
                .char => |want| {
                    if (pos >= text.len) return false;
                    const got = decode(text, pos);
                    if (!sameChar(want, got.cp, self.ignore_case)) return false;
                    pos += got.len;
                    pc += 1;
                },
                .any => {
                    if (pos >= text.len) return false;
                    pos += decode(text, pos).len;
                    pc += 1;
                },
                .class => |index| {
                    if (pos >= text.len) return false;
                    const got = decode(text, pos);
                    if (!classMatches(self.classes[index], got.cp, self.ignore_case)) return false;
                    pos += got.len;
                    pc += 1;
                },
                .bol => {
                    if (pos != 0) return false;
                    pc += 1;
                },
                .eol => {
                    if (pos != text.len) return false;
                    pc += 1;
                },
                .word_boundary, .not_word_boundary => {
                    const before = pos > 0 and isWordChar(text[pos - 1]);
                    const after = pos < text.len and isWordChar(text[pos]);
                    const at_boundary = before != after;
                    if (at_boundary != (self.insts[pc] == .word_boundary)) return false;
                    pc += 1;
                },
                .jmp => |target| pc = target,
                .split => |s| {
                    if (try self.run(ctx, s.first, pos)) return true;
                    pc = s.second;
                },
                .save, .mark => |slot| {
                    const old = ctx.slots[slot];
                    ctx.slots[slot] = pos;
                    if (try self.run(ctx, pc + 1, pos)) return true;
                    ctx.slots[slot] = old;
                    return false;
                },
                .check => |slot| {
                    if (ctx.slots[slot] == pos) return false;
                    pc += 1;
                },
                .look => |l| {
                    const saved = ctx.slots;
                    const found = try self.run(ctx, l.body, pos);
                    if (found == l.negate) {
                        ctx.slots = saved;
                        return false;
                    }
                    if (l.negate) ctx.slots = saved;
                    pc = l.next;
                },
            }
        }
    }
};

/// Compile `pattern`. On `error.Invalid`, `message` says what is wrong.
pub fn compile(gpa: std.mem.Allocator, pattern: []const u8, options: Options, message: *[]const u8) CompileError!Regex {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    var parser: Parser = .{ .a = a, .src = pattern, .message = message };
    const root = try parser.parseAlt();
    if (parser.pos < pattern.len) return parser.fail("There's a ) without a matching (.");

    var c: Compiler = .{ .a = a, .message = message };
    try c.emit(.{ .save = 0 });
    try c.compileNode(root);
    try c.emit(.{ .save = 1 });
    try c.emit(.match);

    return .{
        .arena = arena,
        .insts = c.insts.items,
        .classes = parser.classes.items,
        .groups = parser.groups,
        .ignore_case = options.ignore_case,
    };
}

// --- parsing ----------------------------------------------------------------------

const Node = union(enum) {
    empty,
    char: u21,
    any,
    class: u16,
    bol,
    eol,
    word_boundary,
    not_word_boundary,
    group: struct { index: ?u16, child: *Node },
    look: struct { negate: bool, child: *Node },
    concat: []*Node,
    alt: []*Node,
    repeat: struct { child: *Node, min: u32, max: ?u32, greedy: bool },
};

const Parser = struct {
    a: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    groups: usize = 0,
    classes: std.ArrayList(Class) = .empty,
    message: *[]const u8,

    fn fail(self: *Parser, text: []const u8) CompileError {
        self.message.* = text;
        return error.Invalid;
    }

    fn peek(self: *Parser) ?u8 {
        return if (self.pos < self.src.len) self.src[self.pos] else null;
    }

    fn startsWith(self: *Parser, text: []const u8) bool {
        return std.mem.startsWith(u8, self.src[self.pos..], text);
    }

    fn node(self: *Parser, value: Node) CompileError!*Node {
        const n = try self.a.create(Node);
        n.* = value;
        return n;
    }

    fn parseAlt(self: *Parser) CompileError!*Node {
        var branches: std.ArrayList(*Node) = .empty;
        try branches.append(self.a, try self.parseSeq());
        while (self.peek() == '|') {
            self.pos += 1;
            try branches.append(self.a, try self.parseSeq());
        }
        if (branches.items.len == 1) return branches.items[0];
        return self.node(.{ .alt = branches.items });
    }

    fn parseSeq(self: *Parser) CompileError!*Node {
        var items: std.ArrayList(*Node) = .empty;
        while (self.peek()) |c| {
            if (c == '|' or c == ')') break;
            try items.append(self.a, try self.parseRepeat());
        }
        if (items.items.len == 0) return self.node(.empty);
        if (items.items.len == 1) return items.items[0];
        return self.node(.{ .concat = items.items });
    }

    fn parseRepeat(self: *Parser) CompileError!*Node {
        const atom = try self.parseAtom();
        var min: u32 = 0;
        var max: ?u32 = null;
        const c = self.peek() orelse return atom;
        switch (c) {
            '*' => self.pos += 1,
            '+' => {
                self.pos += 1;
                min = 1;
            },
            '?' => {
                self.pos += 1;
                max = 1;
            },
            '{' => {
                const counts = self.parseCounts() orelse return atom;
                min = counts.min;
                max = counts.max;
            },
            else => return atom,
        }
        if (min > max_repeat or (max != null and max.? > max_repeat)) return self.fail("A count in { } can be 1000 at most.");
        if (max != null and max.? < min) return self.fail("In {n,m}, m can't be less than n.");
        var greedy = true;
        if (self.peek() == '?') {
            self.pos += 1;
            greedy = false;
        }
        if (self.peek()) |next| {
            if (next == '*' or next == '+' or (next == '?' and greedy)) return self.fail("Two repeats in a row, such as **, aren't allowed.");
        }
        return self.node(.{ .repeat = .{ .child = atom, .min = min, .max = max, .greedy = greedy } });
    }

    /// `{n}`, `{n,}` or `{n,m}`. Anything else leaves `{` as a plain
    /// character, as JavaScript does.
    fn parseCounts(self: *Parser) ?struct { min: u32, max: ?u32 } {
        var i = self.pos + 1;
        const min = readNumber(self.src, &i) orelse return null;
        var max: ?u32 = min;
        if (i < self.src.len and self.src[i] == ',') {
            i += 1;
            max = readNumber(self.src, &i);
        }
        if (i >= self.src.len or self.src[i] != '}') return null;
        self.pos = i + 1;
        return .{ .min = min, .max = max };
    }

    fn parseAtom(self: *Parser) CompileError!*Node {
        const c = self.src[self.pos];
        switch (c) {
            '(' => return self.parseGroup(),
            '[' => {
                self.pos += 1;
                return self.node(.{ .class = try self.parseClass() });
            },
            '.' => {
                self.pos += 1;
                return self.node(.any);
            },
            '^' => {
                self.pos += 1;
                return self.node(.bol);
            },
            '$' => {
                self.pos += 1;
                return self.node(.eol);
            },
            '\\' => return self.parseEscape(),
            '*', '+', '?' => return self.fail("A repeat (* + ?) needs something before it."),
            else => {
                if (c == '{' and self.parseCountsPeek()) return self.fail("A repeat { } needs something before it.");
                const d = decode(self.src, self.pos);
                self.pos += d.len;
                return self.node(.{ .char = d.cp });
            },
        }
    }

    fn parseCountsPeek(self: *Parser) bool {
        const saved = self.pos;
        defer self.pos = saved;
        return self.parseCounts() != null;
    }

    fn parseGroup(self: *Parser) CompileError!*Node {
        self.pos += 1; // (
        var kind: enum { capture, plain, ahead, not_ahead } = .capture;
        if (self.startsWith("?:")) {
            kind = .plain;
            self.pos += 2;
        } else if (self.startsWith("?=")) {
            kind = .ahead;
            self.pos += 2;
        } else if (self.startsWith("?!")) {
            kind = .not_ahead;
            self.pos += 2;
        } else if (self.startsWith("?<=") or self.startsWith("?<!")) {
            return self.fail("Lookbehind, (?<= ) and (?<! ), isn't supported.");
        } else if (self.startsWith("?<")) {
            const close = std.mem.indexOfScalarPos(u8, self.src, self.pos, '>') orelse return self.fail("A group name needs a closing >.");
            self.pos = close + 1;
        } else if (self.peek() == '?') {
            return self.fail("Unknown group type after (?.");
        }
        var index: ?u16 = null;
        if (kind == .capture) {
            self.groups += 1;
            if (self.groups >= max_groups) return self.fail("Up to 9 capturing groups are supported. Use (?: ) for the others.");
            index = @intCast(self.groups);
        }
        const child = try self.parseAlt();
        if (self.peek() != ')') return self.fail("A ( is missing its ).");
        self.pos += 1;
        return switch (kind) {
            .capture, .plain => self.node(.{ .group = .{ .index = index, .child = child } }),
            .ahead => self.node(.{ .look = .{ .negate = false, .child = child } }),
            .not_ahead => self.node(.{ .look = .{ .negate = true, .child = child } }),
        };
    }

    fn addClass(self: *Parser, class: Class) CompileError!u16 {
        if (self.classes.items.len >= std.math.maxInt(u16)) return self.fail("The pattern is too long.");
        try self.classes.append(self.a, class);
        return @intCast(self.classes.items.len - 1);
    }

    fn parseEscape(self: *Parser) CompileError!*Node {
        self.pos += 1; // backslash
        const c = self.peek() orelse return self.fail("The pattern ends with a lone \\.");
        switch (c) {
            'd', 'D', 'w', 'W', 's', 'S' => {
                self.pos += 1;
                const class: Class = .{ .ranges = shorthandRanges(std.ascii.toLower(c)), .negate = std.ascii.isUpper(c) };
                return self.node(.{ .class = try self.addClass(class) });
            },
            'b' => {
                self.pos += 1;
                return self.node(.word_boundary);
            },
            'B' => {
                self.pos += 1;
                return self.node(.not_word_boundary);
            },
            else => return self.node(.{ .char = try self.escapedChar() }),
        }
    }

    /// The character after a `\`, other than a class shorthand.
    fn escapedChar(self: *Parser) CompileError!u21 {
        const c = self.src[self.pos];
        self.pos += 1;
        return switch (c) {
            't' => '\t',
            'n' => '\n',
            'r' => '\r',
            'f' => 0x0C,
            'v' => 0x0B,
            '0' => 0,
            'x' => self.hexChar(2),
            'u' => self.hexChar(4),
            '1'...'9' => self.fail("Back-references such as \\1 aren't supported."),
            else => {
                if (std.ascii.isAlphanumeric(c)) return self.fail("Unknown escape. Put \\ only before symbols, or use \\d \\w \\s \\b.");
                self.pos -= 1;
                const d = decode(self.src, self.pos);
                self.pos += d.len;
                return d.cp;
            },
        };
    }

    fn hexChar(self: *Parser, digits: usize) CompileError!u21 {
        if (self.pos + digits > self.src.len) return self.fail("\\x needs 2 hex digits, and \\u needs 4.");
        const value = std.fmt.parseInt(u21, self.src[self.pos..][0..digits], 16) catch return self.fail("\\x needs 2 hex digits, and \\u needs 4.");
        self.pos += digits;
        return value;
    }

    fn parseClass(self: *Parser) CompileError!u16 {
        var class: Class = .{ .ranges = &.{} };
        var ranges: std.ArrayList(Range) = .empty;
        if (self.peek() == '^') {
            class.negate = true;
            self.pos += 1;
        }
        // As in JavaScript, `[]` matches nothing and `[^]` matches anything.
        while (true) {
            const c = self.peek() orelse return self.fail("A [ is missing its ].");
            if (c == ']') {
                self.pos += 1;
                break;
            }
            // A shorthand such as \d adds its whole set.
            if (c == '\\' and self.pos + 1 < self.src.len) {
                const s = self.src[self.pos + 1];
                switch (s) {
                    'd', 'w', 's' => {
                        self.pos += 2;
                        try ranges.appendSlice(self.a, shorthandRanges(s));
                        continue;
                    },
                    'D' => {
                        self.pos += 2;
                        class.not_digit = true;
                        continue;
                    },
                    'W' => {
                        self.pos += 2;
                        class.not_word = true;
                        continue;
                    },
                    'S' => {
                        self.pos += 2;
                        class.not_space = true;
                        continue;
                    },
                    else => {},
                }
            }
            const lo = try self.classChar();
            var hi = lo;
            if (self.peek() == '-' and self.pos + 1 < self.src.len and self.src[self.pos + 1] != ']') {
                self.pos += 1;
                hi = try self.classChar();
                if (hi < lo) return self.fail("A range in [ ] is backwards, such as [z-a].");
            }
            try ranges.append(self.a, .{ .lo = lo, .hi = hi });
        }
        class.ranges = ranges.items;
        return self.addClass(class);
    }

    fn classChar(self: *Parser) CompileError!u21 {
        if (self.src[self.pos] == '\\') {
            self.pos += 1;
            if (self.pos >= self.src.len) return self.fail("A [ is missing its ].");
            if (self.src[self.pos] == 'b') {
                self.pos += 1;
                return 0x08;
            }
            return self.escapedChar();
        }
        const d = decode(self.src, self.pos);
        self.pos += d.len;
        return d.cp;
    }
};

fn readNumber(src: []const u8, i: *usize) ?u32 {
    const start = i.*;
    while (i.* < src.len and std.ascii.isDigit(src[i.*])) i.* += 1;
    if (i.* == start) return null;
    return std.fmt.parseInt(u32, src[start..i.*], 10) catch max_repeat + 1;
}

const digit_ranges = [_]Range{.{ .lo = '0', .hi = '9' }};
const word_ranges = [_]Range{ .{ .lo = '0', .hi = '9' }, .{ .lo = 'A', .hi = 'Z' }, .{ .lo = 'a', .hi = 'z' }, .{ .lo = '_', .hi = '_' } };
const space_ranges = [_]Range{ .{ .lo = '\t', .hi = 0x0D }, .{ .lo = ' ', .hi = ' ' }, .{ .lo = 0xA0, .hi = 0xA0 }, .{ .lo = 0x2000, .hi = 0x200A }, .{ .lo = 0x3000, .hi = 0x3000 }, .{ .lo = 0xFEFF, .hi = 0xFEFF } };

fn shorthandRanges(c: u8) []const Range {
    return switch (c) {
        'd' => &digit_ranges,
        'w' => &word_ranges,
        else => &space_ranges,
    };
}

// --- compiling --------------------------------------------------------------------

const Compiler = struct {
    a: std.mem.Allocator,
    insts: std.ArrayList(Inst) = .empty,
    marks: u16 = 0,
    message: *[]const u8,

    fn fail(self: *Compiler, text: []const u8) CompileError {
        self.message.* = text;
        return error.Invalid;
    }

    fn here(self: *Compiler) u32 {
        return @intCast(self.insts.items.len);
    }

    fn emit(self: *Compiler, inst: Inst) CompileError!void {
        if (self.insts.items.len >= max_insts) return self.fail("The pattern is too long. Use smaller counts in { }.");
        try self.insts.append(self.a, inst);
    }

    fn compileNode(self: *Compiler, n: *const Node) CompileError!void {
        switch (n.*) {
            .empty => {},
            .char => |c| try self.emit(.{ .char = c }),
            .any => try self.emit(.any),
            .class => |c| try self.emit(.{ .class = c }),
            .bol => try self.emit(.bol),
            .eol => try self.emit(.eol),
            .word_boundary => try self.emit(.word_boundary),
            .not_word_boundary => try self.emit(.not_word_boundary),
            .group => |g| {
                if (g.index) |i| try self.emit(.{ .save = i * 2 });
                try self.compileNode(g.child);
                if (g.index) |i| try self.emit(.{ .save = i * 2 + 1 });
            },
            .look => |l| {
                const at = self.here();
                try self.emit(.{ .look = .{ .body = at + 1, .next = 0, .negate = l.negate } });
                try self.compileNode(l.child);
                try self.emit(.look_end);
                self.insts.items[at].look.next = self.here();
            },
            .concat => |items| for (items) |item| try self.compileNode(item),
            .alt => |branches| {
                // split(b1, split(b2, ... bn)), each branch jumping to the end.
                var jumps: std.ArrayList(u32) = .empty;
                for (branches, 0..) |branch, i| {
                    const last = i == branches.len - 1;
                    const split_at = self.here();
                    if (!last) try self.emit(.{ .split = .{ .first = split_at + 1, .second = 0 } });
                    try self.compileNode(branch);
                    if (!last) {
                        try jumps.append(self.a, self.here());
                        try self.emit(.{ .jmp = 0 });
                        self.insts.items[split_at].split.second = self.here();
                    }
                }
                for (jumps.items) |j| self.insts.items[j] = .{ .jmp = self.here() };
            },
            .repeat => |r| try self.compileRepeat(r.child, r.min, r.max, r.greedy),
        }
    }

    fn compileRepeat(self: *Compiler, child: *const Node, min: u32, max: ?u32, greedy: bool) CompileError!void {
        for (0..min) |_| try self.compileNode(child);
        if (max) |most| {
            // Up to (most - min) more, each one optional.
            var splits: std.ArrayList(u32) = .empty;
            for (min..most) |_| {
                try splits.append(self.a, self.here());
                try self.emit(.{ .split = .{ .first = 0, .second = 0 } });
                const body = self.here();
                const at = splits.items[splits.items.len - 1];
                self.insts.items[at].split = if (greedy) .{ .first = body, .second = 0 } else .{ .first = 0, .second = body };
                try self.compileNode(child);
            }
            const end = self.here();
            for (splits.items) |at| {
                if (greedy) self.insts.items[at].split.second = end else self.insts.items[at].split.first = end;
            }
            return;
        }
        // Any number more: a loop, guarded if the body can match nothing.
        const guard = nullable(child);
        var mark_slot: u16 = 0;
        if (guard) {
            if (self.marks >= max_marks) return self.fail("The pattern has too many repeats of things that can be empty.");
            mark_slot = @intCast(max_groups * 2 + self.marks);
            self.marks += 1;
        }
        const loop = self.here();
        try self.emit(.{ .split = .{ .first = 0, .second = 0 } });
        const body = self.here();
        if (guard) try self.emit(.{ .mark = mark_slot });
        try self.compileNode(child);
        if (guard) try self.emit(.{ .check = mark_slot });
        try self.emit(.{ .jmp = loop });
        const end = self.here();
        self.insts.items[loop].split = if (greedy) .{ .first = body, .second = end } else .{ .first = end, .second = body };
    }
};

/// Whether `n` can match without using up any text.
fn nullable(n: *const Node) bool {
    return switch (n.*) {
        .empty, .bol, .eol, .word_boundary, .not_word_boundary, .look => true,
        .char, .any, .class => false,
        .group => |g| nullable(g.child),
        .concat => |items| {
            for (items) |item| if (!nullable(item)) return false;
            return true;
        },
        .alt => |branches| {
            for (branches) |b| if (nullable(b)) return true;
            return false;
        },
        .repeat => |r| r.min == 0 or nullable(r.child),
    };
}

// --- characters ---------------------------------------------------------------------

const Decoded = struct { cp: u21, len: usize };

/// The character at `pos`. A byte that isn't valid UTF-8 counts as one
/// character on its own.
fn decode(text: []const u8, pos: usize) Decoded {
    const len = std.unicode.utf8ByteSequenceLength(text[pos]) catch return .{ .cp = text[pos], .len = 1 };
    if (pos + len > text.len) return .{ .cp = text[pos], .len = 1 };
    const cp = std.unicode.utf8Decode(text[pos..][0..len]) catch return .{ .cp = text[pos], .len = 1 };
    return .{ .cp = cp, .len = len };
}

fn isWordChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Lower case for ASCII and Latin-1 letters.
pub fn lower(cp: u21) u21 {
    if (cp >= 'A' and cp <= 'Z') return cp + 32;
    if (cp >= 0xC0 and cp <= 0xDE and cp != 0xD7) return cp + 32;
    return cp;
}

/// Upper case for ASCII and Latin-1 letters.
pub fn upper(cp: u21) u21 {
    if (cp >= 'a' and cp <= 'z') return cp - 32;
    if (cp >= 0xE0 and cp <= 0xFE and cp != 0xF7) return cp - 32;
    return cp;
}

fn sameChar(want: u21, got: u21, ignore_case: bool) bool {
    if (want == got) return true;
    return ignore_case and lower(want) == lower(got);
}

fn inRanges(ranges: []const Range, cp: u21) bool {
    for (ranges) |r| {
        if (cp >= r.lo and cp <= r.hi) return true;
    }
    return false;
}

fn classMatches(class: Class, cp: u21, ignore_case: bool) bool {
    var hit = inRanges(class.ranges, cp) or
        (ignore_case and (inRanges(class.ranges, lower(cp)) or inRanges(class.ranges, upper(cp))));
    if (!hit and class.not_digit) hit = !inRanges(&digit_ranges, cp);
    if (!hit and class.not_word) hit = !inRanges(&word_ranges, cp);
    if (!hit and class.not_space) hit = !inRanges(&space_ranges, cp);
    return hit != class.negate;
}

// --- tests ----------------------------------------------------------------------------

const testing = std.testing;

/// The whole match of `pattern` in `text`, or null.
fn testFind(pattern: []const u8, text: []const u8, ignore_case: bool) !?[]const u8 {
    var message: []const u8 = "";
    var re = try compile(testing.allocator, pattern, .{ .ignore_case = ignore_case }, &message);
    defer re.deinit();
    const m = try re.find(text, 0) orelse return null;
    const span = m.group(0).?;
    return text[span.start..span.end];
}

fn expectMatch(pattern: []const u8, text: []const u8, want: ?[]const u8) !void {
    const got = try testFind(pattern, text, false);
    if (want) |w| {
        try testing.expect(got != null);
        try testing.expectEqualStrings(w, got.?);
    } else {
        try testing.expect(got == null);
    }
}

fn expectInvalid(pattern: []const u8) !void {
    var message: []const u8 = "";
    try testing.expectError(error.Invalid, compile(testing.allocator, pattern, .{}, &message));
    try testing.expect(message.len > 0);
}

test "literals, dot and anchors" {
    try expectMatch("power", "powertoys-powerrename.txt", "power");
    try expectMatch("^toys", "powertoys", null);
    try expectMatch("toys$", "powertoys", "toys");
    try expectMatch("^$", "", "");
    try expectMatch("a.c", "xabcx", "abc");
    try expectMatch("\\.txt$", "notes.txt", ".txt");
    try expectMatch("é", "café.jpg", "é");
    try expectMatch("caf.\\.", "café.jpg", "café.");
}

test "classes and shorthands" {
    try expectMatch("[0-9]+", "IMG_2041.jpg", "2041");
    try expectMatch("\\d{2}-\\d{2}", "on 29-03-2020", "29-03");
    try expectMatch("[^.]+", "archive.tar.gz", "archive");
    try expectMatch("\\w+", "  hello_world!", "hello_world");
    try expectMatch("\\s", "a b", " ");
    try expectMatch("[\\d_]+", "x_12_y", "_12_");
    try expectMatch("[\\D]+", "12ab34", "ab");
    try expectMatch("[a\\-z]+", "x-az", "-az");
    try expectMatch("[]a]+", "x]a", null);
    try expectMatch("[^]+", "a.b", "a.b");
    try expectMatch("\\bcat\\b", "concat cat", "cat");
    try expectMatch("\\Bcat", "concat cat", "cat");
}

test "quantifiers, greedy and lazy" {
    try expectMatch("a*", "aaab", "aaa");
    try expectMatch("a*?", "aaab", "");
    try expectMatch("a+?", "aaab", "a");
    try expectMatch("<.+>", "<a><b>", "<a><b>");
    try expectMatch("<.+?>", "<a><b>", "<a>");
    try expectMatch("a{2}", "aaaa", "aa");
    try expectMatch("a{2,}", "aaaa", "aaaa");
    try expectMatch("a{1,3}", "aaaa", "aaa");
    try expectMatch("a{1,3}?", "aaaa", "a");
    try expectMatch("colou?r", "color", "color");
    try expectMatch("x{", "x{", "x{");
    try expectMatch("a{,2}", "a{,2}", "a{,2}");
}

test "groups, alternation and lookahead" {
    try expectMatch("cat|dog", "hotdog", "dog");
    try expectMatch("(ab)+", "ababx", "abab");
    try expectMatch("(?:ab)+c", "ababc", "ababc");
    try expectMatch(".+?(?=bar)", "foobar", "foo");
    try expectMatch("foo(?!bar)", "foobar foobaz", "foo");
    try expectMatch("^(.{3})", "abcdef", "abc");
    try expectMatch("(a|ab)(c|bcd)", "abcd", "abcd");
    try expectMatch("(a*)*b", "aaab", "aaab");
    try expectMatch("(a?)*$", "aa", "aa");
    try expectMatch("(|a)+b", "ab", "ab");
}

test "capture groups" {
    var message: []const u8 = "";
    var re = try compile(testing.allocator, "(\\d\\d)-(\\d\\d)-(\\d{4})", .{}, &message);
    defer re.deinit();
    const text = "photo 29-03-2020.jpg";
    const m = (try re.find(text, 0)).?;
    try testing.expectEqual(@as(usize, 3), re.groups);
    try testing.expectEqualStrings("29", text[m.group(1).?.start..m.group(1).?.end]);
    try testing.expectEqualStrings("03", text[m.group(2).?.start..m.group(2).?.end]);
    try testing.expectEqualStrings("2020", text[m.group(3).?.start..m.group(3).?.end]);

    var opt = try compile(testing.allocator, "a(x)?b", .{}, &message);
    defer opt.deinit();
    const m2 = (try opt.find("ab", 0)).?;
    try testing.expect(m2.group(1) == null);
}

test "ignoring case" {
    try testing.expectEqualStrings("POWER", (try testFind("power", "POWERtoys", true)).?);
    try testing.expectEqualStrings("Ab", (try testFind("[a-z]+", "Ab1", true)).?);
    try testing.expectEqualStrings("ÉTÉ", (try testFind("été", "ÉTÉ.jpg", true)).?);
    try testing.expect((try testFind("power", "POWERtoys", false)) == null);
}

test "find from a later position" {
    var message: []const u8 = "";
    var re = try compile(testing.allocator, "o", .{}, &message);
    defer re.deinit();
    const m = (try re.find("foo", 2)).?;
    try testing.expectEqual(@as(usize, 2), m.group(0).?.start);
    try testing.expect((try re.find("foo", 3)) == null);
}

test "invalid patterns explain themselves" {
    try expectInvalid("(abc");
    try expectInvalid("abc)");
    try expectInvalid("[abc");
    try expectInvalid("*a");
    try expectInvalid("a**");
    try expectInvalid("[z-a]");
    try expectInvalid("(a)\\1");
    try expectInvalid("(?<=a)b");
    try expectInvalid("\\q");
    try expectInvalid("a{5,2}");
    try expectInvalid("a{2000}");
    try expectInvalid("(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)");
}

test "runaway patterns stop instead of freezing" {
    var message: []const u8 = "";
    var re = try compile(testing.allocator, "(a+)+b", .{}, &message);
    defer re.deinit();
    try testing.expectError(error.TooComplex, re.find("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", 0));
}
