//! Pure layout math, kept apart from drawing so it can be unit-tested.

const std = @import("std");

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
