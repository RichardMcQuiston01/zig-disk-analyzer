//! Circle packing for the Circles and Spheres views.
//!
//! Each circle's area is proportional to its size. The circles are placed
//! side by side with the front-chain algorithm (Wang et al., "Visualization
//! of large hierarchical data by circle packing", 2006, as in d3's
//! `packSiblings`), then the whole group is scaled to fit the panel.
//! No allocation and no I/O, so it is unit-testable.

const std = @import("std");
const Rect = @import("treemap.zig").Rect;

pub const Circle = struct {
    x: f32 = 0,
    y: f32 = 0,
    r: f32 = 0,

    pub fn contains(self: Circle, px: f32, py: f32) bool {
        const dx = px - self.x;
        const dy = py - self.y;
        return dx * dx + dy * dy <= self.r * self.r;
    }

    pub fn area(self: Circle) f32 {
        return std.math.pi * self.r * self.r;
    }
};

/// Scratch space for `pack`: one per circle.
pub const Work = struct {
    x: f64 = 0,
    y: f64 = 0,
    r: f64 = 0,
    next: u32 = 0,
    prev: u32 = 0,
};

/// Pack `sizes` into `area`, writing one circle per entry into `out`.
///
/// Requirements:
///   * `out.len == sizes.len` and `work.len == sizes.len`
///   * `sizes` is sorted in descending order, so the largest sit in the middle
/// Zero-sized entries get a zero-radius circle at the panel's center. The
/// circles never overlap, and all of them stay inside `area`.
pub fn pack(sizes: []const u64, area: Rect, out: []Circle, work: []Work) void {
    std.debug.assert(sizes.len == out.len and sizes.len == work.len);
    if (sizes.len == 0) return;
    const center_x = area.x + area.w / 2;
    const center_y = area.y + area.h / 2;
    for (out) |*c| c.* = .{ .x = center_x, .y = center_y };
    if (area.w <= 0 or area.h <= 0) return;

    // Lay out only the positive sizes; they come first, as the list is sorted.
    var n: usize = 0;
    while (n < sizes.len and sizes[n] > 0) n += 1;
    if (n == 0) return;
    for (sizes[0..n], work[0..n]) |size, *w| {
        w.* = .{ .r = @sqrt(@as(f64, @floatFromInt(size))) };
    }
    packSiblings(work[0..n]);

    // Scale the group's bounding box to fit the panel, and center it.
    var min_x = std.math.inf(f64);
    var min_y = std.math.inf(f64);
    var max_x = -std.math.inf(f64);
    var max_y = -std.math.inf(f64);
    for (work[0..n]) |w| {
        min_x = @min(min_x, w.x - w.r);
        min_y = @min(min_y, w.y - w.r);
        max_x = @max(max_x, w.x + w.r);
        max_y = @max(max_y, w.y + w.r);
    }
    const box_w = max_x - min_x;
    const box_h = max_y - min_y;
    if (box_w <= 0 or box_h <= 0) return;
    const scale = @min(@as(f64, area.w) / box_w, @as(f64, area.h) / box_h);
    const offset_x = @as(f64, center_x) - (min_x + box_w / 2) * scale;
    const offset_y = @as(f64, center_y) - (min_y + box_h / 2) * scale;
    for (work[0..n], out[0..n]) |w, *c| {
        c.* = .{
            .x = @floatCast(offset_x + w.x * scale),
            .y = @floatCast(offset_y + w.y * scale),
            .r = @floatCast(w.r * scale),
        };
    }
}

/// Place each circle next to those before it, keeping the group compact.
/// Positions are written into `work`; radii must already be set.
fn packSiblings(work: []Work) void {
    const n = work.len;
    work[0].x = 0;
    work[0].y = 0;
    if (n == 1) return;

    work[0].x = -work[1].r;
    work[1].x = work[0].r;
    work[1].y = 0;
    if (n == 2) return;

    place(work, 1, 0, 2);

    // The front chain: a ring of the outermost circles, linked both ways.
    var a: u32 = 0;
    var b: u32 = 1;
    work[0].next = 1;
    work[1].prev = 0;
    work[1].next = 2;
    work[2].prev = 1;
    work[2].next = 0;
    work[0].prev = 2;

    var i: u32 = 3;
    outer: while (i < n) {
        const c = i;
        place(work, a, b, c);

        // Find the nearest circle on the chain that the new one overlaps,
        // measured along the chain, ahead of b or behind a.
        var j = work[b].next;
        var k = work[a].prev;
        var sj = work[b].r;
        var sk = work[a].r;
        while (true) {
            if (sj <= sk) {
                if (intersects(work[j], work[c])) {
                    b = j;
                    work[a].next = b;
                    work[b].prev = a;
                    continue :outer;
                }
                sj += work[j].r;
                j = work[j].next;
            } else {
                if (intersects(work[k], work[c])) {
                    a = k;
                    work[a].next = b;
                    work[b].prev = a;
                    continue :outer;
                }
                sk += work[k].r;
                k = work[k].prev;
            }
            if (j == work[k].next) break;
        }

        // It fits: insert c between a and b.
        work[c].prev = a;
        work[c].next = b;
        work[a].next = c;
        work[b].prev = c;
        b = c;

        // Continue from the pair closest to the group's center.
        var best = score(work, a);
        var node = work[c].next;
        while (node != b) : (node = work[node].next) {
            const s = score(work, node);
            if (s < best) {
                a = node;
                best = s;
            }
        }
        b = work[a].next;
        i += 1;
    }
}

/// Put circle `c` tangent to both `a` and `b`, on the outside of the chain.
fn place(work: []Work, b_index: u32, a_index: u32, c_index: u32) void {
    const a = work[a_index];
    const b = work[b_index];
    const c = &work[c_index];
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const d2 = dx * dx + dy * dy;
    if (d2 > 0) {
        var a2 = a.r + c.r;
        a2 *= a2;
        var b2 = b.r + c.r;
        b2 *= b2;
        if (a2 > b2) {
            const x = (d2 + b2 - a2) / (2 * d2);
            const y = @sqrt(@max(0, b2 / d2 - x * x));
            c.x = b.x - x * dx - y * dy;
            c.y = b.y - x * dy + y * dx;
        } else {
            const x = (d2 + a2 - b2) / (2 * d2);
            const y = @sqrt(@max(0, a2 / d2 - x * x));
            c.x = a.x + x * dx - y * dy;
            c.y = a.y + x * dy + y * dx;
        }
    } else {
        c.x = a.x + c.r;
        c.y = a.y;
    }
}

fn intersects(a: Work, b: Work) bool {
    const dr = a.r + b.r - 1e-6;
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    return dr > 0 and dr * dr > dx * dx + dy * dy;
}

/// How far the tangent point between `node` and the next one on the chain
/// is from the origin, squared.
fn score(work: []const Work, node: u32) f64 {
    const a = work[node];
    const b = work[a.next];
    const ab = a.r + b.r;
    const dx = (a.x * b.r + b.x * a.r) / ab;
    const dy = (a.y * b.r + b.y * a.r) / ab;
    return dx * dx + dy * dy;
}

fn expectPacked(sizes: []const u64, area: Rect, out: []const Circle) !void {
    const tolerance = 0.01;
    for (out, 0..) |c, i| {
        try std.testing.expect(c.x - c.r >= area.x - tolerance);
        try std.testing.expect(c.y - c.r >= area.y - tolerance);
        try std.testing.expect(c.x + c.r <= area.x + area.w + tolerance);
        try std.testing.expect(c.y + c.r <= area.y + area.h + tolerance);
        for (out[i + 1 ..]) |other| {
            const dx = other.x - c.x;
            const dy = other.y - c.y;
            try std.testing.expect(@sqrt(dx * dx + dy * dy) >= c.r + other.r - tolerance);
        }
    }
    // Areas keep the sizes' proportions.
    for (sizes, out) |size, c| {
        if (size == 0) continue;
        const ratio = c.area() / @as(f32, @floatFromInt(size));
        const first = out[0].area() / @as(f32, @floatFromInt(sizes[0]));
        try std.testing.expectApproxEqRel(first, ratio, 0.001);
    }
}

test "circles keep their size proportions, never overlap and fit the panel" {
    const sizes = [_]u64{ 900, 400, 400, 250, 100, 90, 64, 30, 9, 4, 1 };
    const area = Rect{ .x = 10, .y = 20, .w = 300, .h = 200 };
    var out: [sizes.len]Circle = undefined;
    var work: [sizes.len]Work = undefined;
    pack(&sizes, area, &out, &work);
    try expectPacked(&sizes, area, &out);
    // The group fills the panel on at least one axis.
    var min_y: f32 = std.math.inf(f32);
    var max_y: f32 = -std.math.inf(f32);
    for (out) |c| {
        min_y = @min(min_y, c.y - c.r);
        max_y = @max(max_y, c.y + c.r);
    }
    try std.testing.expectApproxEqAbs(@as(f32, 200), max_y - min_y, 0.5);
}

test "one circle fills the shorter side, centered" {
    const sizes = [_]u64{42};
    const area = Rect{ .x = 0, .y = 0, .w = 100, .h = 60 };
    var out: [1]Circle = undefined;
    var work: [1]Work = undefined;
    pack(&sizes, area, &out, &work);
    try std.testing.expectApproxEqAbs(@as(f32, 50), out[0].x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 30), out[0].y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 30), out[0].r, 0.001);
}

test "two circles sit side by side" {
    const sizes = [_]u64{ 4, 1 };
    const area = Rect{ .x = 0, .y = 0, .w = 300, .h = 300 };
    var out: [2]Circle = undefined;
    var work: [2]Work = undefined;
    pack(&sizes, area, &out, &work);
    try expectPacked(&sizes, area, &out);
    try std.testing.expectApproxEqAbs(out[0].y, out[1].y, 0.001);
    try std.testing.expectApproxEqAbs(out[0].r, out[1].r * 2, 0.001);
}

test "zero sizes get no circle, and a zero area does not crash" {
    const sizes = [_]u64{ 5, 3, 0, 0 };
    var out: [4]Circle = undefined;
    var work: [4]Work = undefined;
    pack(&sizes, .{ .x = 0, .y = 0, .w = 50, .h = 50 }, &out, &work);
    try std.testing.expectEqual(@as(f32, 0), out[2].r);
    try std.testing.expectEqual(@as(f32, 0), out[3].r);
    pack(&sizes, .{ .x = 0, .y = 0, .w = 0, .h = 50 }, &out, &work);
    try std.testing.expectEqual(@as(f32, 0), out[0].r);
}

test "many circles of mixed sizes pack without overlap" {
    var sizes: [400]u64 = undefined;
    var prng = std.Random.DefaultPrng.init(7);
    const random = prng.random();
    for (&sizes) |*s| s.* = 1 + random.uintLessThan(u64, 1_000_000) * random.uintLessThan(u64, 100);
    std.mem.sort(u64, &sizes, {}, std.sort.desc(u64));
    const area = Rect{ .x = 0, .y = 0, .w = 1200, .h = 700 };
    var out: [sizes.len]Circle = undefined;
    var work: [sizes.len]Work = undefined;
    pack(&sizes, area, &out, &work);
    try expectPacked(&sizes, area, &out);
}
