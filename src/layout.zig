//! Pure layout math, kept apart from drawing so it can be unit-tested.

const std = @import("std");

/// The slot nearest a point in a grid of `count` same-size items with
/// `per_row` to a row, `step` apart (size plus gap). `x` and `y` are
/// measured from the grid's top left. Points outside clamp to the nearest
/// row and column, and anything past the last item gives the last.
pub fn swatchSlot(x: f32, y: f32, per_row: usize, step: f32, count: usize) usize {
    if (count == 0 or per_row == 0 or step <= 0) return 0;
    const rows = (count + per_row - 1) / per_row;
    const col = std.math.clamp(@floor(x / step), 0, @as(f32, @floatFromInt(per_row - 1)));
    const row = std.math.clamp(@floor(y / step), 0, @as(f32, @floatFromInt(rows - 1)));
    const slot = @as(usize, @intFromFloat(row)) * per_row + @as(usize, @intFromFloat(col));
    return @min(slot, count - 1);
}

test "a dragged swatch lands in the slot under the mouse" {
    // 10 swatches, 6 to a row, 30 apart.
    try std.testing.expectEqual(@as(usize, 0), swatchSlot(-50, -50, 6, 30, 10));
    try std.testing.expectEqual(@as(usize, 2), swatchSlot(65, 5, 6, 30, 10));
    try std.testing.expectEqual(@as(usize, 7), swatchSlot(35, 35, 6, 30, 10));
    // Past the last swatch, it goes last.
    try std.testing.expectEqual(@as(usize, 9), swatchSlot(300, 300, 6, 30, 10));
    try std.testing.expectEqual(@as(usize, 0), swatchSlot(10, 10, 6, 30, 0));
}

pub const CardGrid = struct {
    /// Cards per row (at least 1).
    cols: usize,
    /// Multiplier applied to the base card size and its text.
    scale: f32,
};

pub const card_scale_min: f32 = 0.6;
pub const card_scale_max: f32 = 2.0;
const card_scale_step: f32 = 0.1;

/// Pick the largest card size at which `count` cards of `base_w` x `base_h`
/// (with `gap` between them) fit inside `avail_w` x `avail_h`. A few cards in
/// a big window grow; many cards in a small window shrink. Cards only grow
/// past their base size while they all stay on one row, so three drives never
/// become two huge cards with a third wrapped below. The scale moves in
/// fixed steps so text is only ever drawn at a handful of sizes. If nothing
/// fits, the smallest size is returned and the grid simply runs off the
/// bottom.
pub fn cardGrid(count: usize, avail_w: f32, avail_h: f32, base_w: f32, base_h: f32, gap: f32) CardGrid {
    const steps: usize = @intFromFloat(@round((card_scale_max - card_scale_min) / card_scale_step));
    var step: usize = 0;
    while (step <= steps) : (step += 1) {
        const scale = card_scale_max - @as(f32, @floatFromInt(step)) * card_scale_step;
        const cols = colsThatFit(count, avail_w, base_w * scale, gap);
        if (base_w * scale > avail_w) continue;
        const rows = if (count == 0) 0 else (count + cols - 1) / cols;
        const rows_f: f32 = @floatFromInt(rows);
        const height = rows_f * base_h * scale + @max(0, rows_f - 1) * gap;
        const may_wrap = scale <= 1.0 + card_scale_step / 2;
        if (height <= avail_h and (rows <= 1 or may_wrap)) return .{ .cols = cols, .scale = scale };
    }
    return .{ .cols = colsThatFit(count, avail_w, base_w * card_scale_min, gap), .scale = card_scale_min };
}

fn colsThatFit(count: usize, avail_w: f32, card_w: f32, gap: f32) usize {
    const fit_f = @floor((avail_w + gap) / (card_w + gap));
    const fit: usize = if (fit_f < 1) 1 else @intFromFloat(fit_f);
    return @max(1, @min(fit, @max(count, 1)));
}

/// How expanded the support banner is, from 1 (fully tall) to 0 (resting
/// height), `seconds` after the app started. It stays tall for `hold`
/// seconds so the message is noticed, then eases down over `shrink` seconds
/// and stays down.
pub fn bannerExpansion(seconds: f64, hold: f64, shrink: f64) f32 {
    if (!(seconds > hold)) return 1; // also catches NaN
    if (shrink <= 0 or seconds >= hold + shrink) return 0;
    const t: f32 = @floatCast((seconds - hold) / shrink);
    // Smoothstep: starts and ends gently instead of at a constant speed.
    const eased = t * t * (3 - 2 * t);
    return 1 - eased;
}

test "the banner stays tall, eases down, then stays small" {
    try std.testing.expectEqual(@as(f32, 1), bannerExpansion(0, 6, 1));
    try std.testing.expectEqual(@as(f32, 1), bannerExpansion(6, 6, 1));
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), bannerExpansion(6.5, 6, 1), 0.001);
    try std.testing.expectEqual(@as(f32, 0), bannerExpansion(7, 6, 1));
    try std.testing.expectEqual(@as(f32, 0), bannerExpansion(3600, 6, 1));
    // It only ever shrinks.
    var previous: f32 = 1;
    var s: f64 = 5.5;
    while (s < 7.5) : (s += 0.05) {
        const now = bannerExpansion(s, 6, 1);
        try std.testing.expect(now <= previous);
        previous = now;
    }
    try std.testing.expectEqual(@as(f32, 0), bannerExpansion(10, 6, 0));
}

test "a few cards grow to use a wide window" {
    // 3 drives in the default 1200 px window: bigger than the base size.
    const grid = cardGrid(3, 1140, 580, 260, 64, 16);
    try std.testing.expectEqual(@as(usize, 3), grid.cols);
    try std.testing.expect(grid.scale > 1.3);
    // And they still fit on one row.
    try std.testing.expect(3 * 260 * grid.scale + 2 * 16 <= 1140);
}

test "one card stops at the maximum size" {
    const grid = cardGrid(1, 3000, 2000, 260, 64, 16);
    try std.testing.expectEqual(@as(usize, 1), grid.cols);
    try std.testing.expectApproxEqAbs(card_scale_max, grid.scale, 0.001);
}

test "many cards shrink until they fit" {
    const few = cardGrid(4, 1140, 580, 260, 64, 16);
    const many = cardGrid(60, 1140, 580, 260, 64, 16);
    try std.testing.expect(many.scale < few.scale);
    const rows = (60 + many.cols - 1) / many.cols;
    const rows_f: f32 = @floatFromInt(rows);
    try std.testing.expect(rows_f * 64 * many.scale + (rows_f - 1) * 16 <= 580);
}

test "an impossible fit falls back to the smallest size" {
    const grid = cardGrid(500, 300, 100, 260, 64, 16);
    try std.testing.expectApproxEqAbs(card_scale_min, grid.scale, 0.001);
    try std.testing.expectEqual(@as(usize, 1), grid.cols);
    // No cards at all is still a valid grid.
    try std.testing.expectEqual(@as(usize, 1), cardGrid(0, 1140, 580, 260, 64, 16).cols);
}

/// Keyboard focus moving through a row of controls, as Tab and Shift+Tab
/// do: the next control after `from` in direction `dir` (1 or -1) that is
/// `enabled`, wrapping around. With no `from` (or one past the end), the
/// first or last enabled control. Null when none is enabled.
pub fn stepFocus(enabled: []const bool, from: ?usize, dir: i2) ?usize {
    const n = enabled.len;
    if (n == 0) return null;
    // Without a valid start, begin one step outside the list so the first
    // step lands on an end.
    var i: usize = if (from != null and from.? < n) from.? else if (dir > 0) n - 1 else 0;
    for (0..n) |_| {
        i = if (dir > 0) (i + 1) % n else (i + n - 1) % n;
        if (enabled[i]) return i;
    }
    return null;
}

test "Tab moves focus forward, skipping disabled controls, and wraps" {
    const on = [_]bool{ true, false, true, true };
    try std.testing.expectEqual(@as(?usize, 0), stepFocus(&on, null, 1));
    try std.testing.expectEqual(@as(?usize, 2), stepFocus(&on, 0, 1));
    try std.testing.expectEqual(@as(?usize, 3), stepFocus(&on, 2, 1));
    try std.testing.expectEqual(@as(?usize, 0), stepFocus(&on, 3, 1));
}

test "Shift+Tab moves focus backward and starts from the last control" {
    const on = [_]bool{ true, false, true, false };
    try std.testing.expectEqual(@as(?usize, 2), stepFocus(&on, null, -1));
    try std.testing.expectEqual(@as(?usize, 0), stepFocus(&on, 2, -1));
    try std.testing.expectEqual(@as(?usize, 2), stepFocus(&on, 0, -1));
}

test "focus has nowhere to go when nothing is enabled" {
    const off = [_]bool{ false, false };
    try std.testing.expectEqual(@as(?usize, null), stepFocus(&off, null, 1));
    try std.testing.expectEqual(@as(?usize, null), stepFocus(&[_]bool{}, null, 1));
}

test "focus left past the end starts again from an end" {
    const on = [_]bool{ true, true };
    try std.testing.expectEqual(@as(?usize, 0), stepFocus(&on, 5, 1));
    try std.testing.expectEqual(@as(?usize, 1), stepFocus(&on, 5, -1));
}

/// Where a control is on screen, for `readingOrder`.
pub const Box = struct { x: f32, y: f32, w: f32, h: f32 };

/// Fill `out` with the indexes of `boxes` in reading order: top to bottom,
/// and left to right along a row. Two boxes share a row when their middles
/// are less than half the shorter one's height apart, so a short button
/// beside a taller one still counts as the same row. `out` must be at least
/// as long as `boxes`.
pub fn readingOrder(boxes: []const Box, out: []usize) void {
    for (out[0..boxes.len], 0..) |*slot, i| slot.* = i;
    // Insertion sort: stable, and the lists are short.
    var i: usize = 1;
    while (i < boxes.len) : (i += 1) {
        const item = out[i];
        var j = i;
        while (j > 0 and readsBefore(boxes[item], boxes[out[j - 1]])) : (j -= 1) out[j] = out[j - 1];
        out[j] = item;
    }
}

fn readsBefore(a: Box, b: Box) bool {
    const mid_a = a.y + a.h / 2;
    const mid_b = b.y + b.h / 2;
    if (@abs(mid_a - mid_b) < @min(a.h, b.h) / 2) return a.x < b.x;
    return mid_a < mid_b;
}

test "reading order goes along each row, then down" {
    // Drawn right to left (as right-anchored buttons are), on two rows.
    const boxes = [_]Box{
        .{ .x = 300, .y = 100, .w = 80, .h = 30 },
        .{ .x = 200, .y = 102, .w = 80, .h = 26 },
        .{ .x = 10, .y = 10, .w = 50, .h = 20 },
        .{ .x = 100, .y = 100, .w = 80, .h = 30 },
    };
    var out: [4]usize = undefined;
    readingOrder(&boxes, &out);
    try std.testing.expectEqualSlices(usize, &.{ 2, 3, 1, 0 }, &out);
}

test "a footer button drawn first still comes last" {
    const boxes = [_]Box{
        .{ .x = 500, .y = 700, .w = 60, .h = 30 },
        .{ .x = 20, .y = 100, .w = 400, .h = 40 },
        .{ .x = 20, .y = 150, .w = 400, .h = 40 },
    };
    var out: [3]usize = undefined;
    readingOrder(&boxes, &out);
    try std.testing.expectEqualSlices(usize, &.{ 1, 2, 0 }, &out);
}

/// Splits a list of cards into pages that fit a fixed height. Feed it each
/// card's height in order; it says which page the card lands on. A card
/// taller than the page gets a page of its own.
pub const Pager = struct {
    avail: f32,
    gap: f32,
    page: usize = 0,
    used: f32 = 0,
    cards_on_page: usize = 0,

    pub fn place(self: *Pager, height: f32) usize {
        const needed = self.gap + height;
        if (self.cards_on_page > 0 and self.used + needed + self.gap > self.avail) {
            self.page += 1;
            self.used = 0;
            self.cards_on_page = 0;
        }
        self.used += needed;
        self.cards_on_page += 1;
        return self.page;
    }

    /// How many pages the cards placed so far take, at least 1.
    pub fn pageCount(self: Pager) usize {
        return self.page + 1;
    }
};

test "cards fill a page before moving to the next" {
    var pager: Pager = .{ .avail = 100, .gap = 10 };
    // Each card needs 10 + 30, plus 10 below the last: two fit in 100.
    try std.testing.expectEqual(@as(usize, 0), pager.place(30));
    try std.testing.expectEqual(@as(usize, 0), pager.place(30));
    try std.testing.expectEqual(@as(usize, 1), pager.place(30));
    try std.testing.expectEqual(@as(usize, 1), pager.place(30));
    try std.testing.expectEqual(@as(usize, 2), pager.pageCount());
}

test "a card taller than the page gets a page of its own" {
    var pager: Pager = .{ .avail = 100, .gap = 10 };
    try std.testing.expectEqual(@as(usize, 0), pager.place(20));
    try std.testing.expectEqual(@as(usize, 1), pager.place(500));
    try std.testing.expectEqual(@as(usize, 2), pager.place(20));
    try std.testing.expectEqual(@as(usize, 3), pager.pageCount());
}

test "no cards is one empty page" {
    const pager: Pager = .{ .avail = 100, .gap = 10 };
    try std.testing.expectEqual(@as(usize, 1), pager.pageCount());
}
