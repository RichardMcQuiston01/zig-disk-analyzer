//! Large files that haven't changed in a long time: forgotten installers,
//! old videos, disk images and the like.
//!
//! One walk fills a list for every age, so switching between ages in the UI
//! needs no second walk. Pure logic over the `Node` tree, so it is
//! unit-testable.

const std = @import("std");
const model = @import("model.zig");
const largest = @import("largest.zig");

const Node = model.Node;

const seconds_per_year: i64 = 365 * 24 * 60 * 60 + 6 * 60 * 60;

/// The ages the UI offers, in years.
pub const ages = [_]u8{ 1, 2, 5 };

/// Times before 1981 are treated as unknown. Files unpacked from zip files
/// (Python packages, for one) often carry the zip format's earliest date,
/// 1980-01-01 or 02, which says nothing about how old they are.
pub const earliest_trusted: i64 = 347155200; // 1981-01-01 UTC

pub const Report = struct {
    /// For each of `ages`: files not changed in that many years, largest
    /// first, every one counted.
    by_age: [ages.len]largest.Top = @splat(largest.Top{}),

    pub fn deinit(self: *Report, gpa: std.mem.Allocator) void {
        for (&self.by_age) |*top| top.deinit(gpa);
    }
};

/// Walk every file under `root`, with `now` in Unix seconds. Files with no
/// trusted time are left out. Call only while no scan is running.
pub fn find(gpa: std.mem.Allocator, root: *Node, now: i64) !Report {
    var report: Report = .{};
    errdefer report.deinit(gpa);
    var cutoffs: [ages.len]i64 = undefined;
    for (ages, 0..) |years, i| cutoffs[i] = now - @as(i64, years) * seconds_per_year;

    // A list instead of recursion, so a very deep tree can't overflow the stack.
    var pending: std.ArrayList(*Node) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, root);
    while (pending.pop()) |node| {
        if (node.is_dir) {
            try pending.appendSlice(gpa, node.children.items);
            continue;
        }
        if (node.modified < earliest_trusted) continue;
        for (cutoffs, 0..) |cutoff, i| {
            if (node.modified <= cutoff) try report.by_age[i].offer(gpa, node);
        }
    }
    return report;
}

// --- tests --------------------------------------------------------------------

test "files are sorted into every age they are older than" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.create(Node);
    root.* = .{ .name = "/", .is_dir = true };
    const now: i64 = 1_800_000_000;
    const Spec = struct { name: []const u8, size: u64, years_old: f64 };
    const specs = [_]Spec{
        .{ .name = "new.mp4", .size = 900, .years_old = 0.5 },
        .{ .name = "setup.exe", .size = 300, .years_old = 1.5 },
        .{ .name = "trip.mov", .size = 800, .years_old = 3 },
        .{ .name = "ancient.iso", .size = 100, .years_old = 10 },
        .{ .name = "zipdate.py", .size = 5000, .years_old = 0 }, // 1980, below
    };
    for (specs) |spec| {
        const node = try a.create(Node);
        const age: i64 = @intFromFloat(spec.years_old * @as(f64, @floatFromInt(seconds_per_year)));
        node.* = .{ .name = spec.name, .size = spec.size, .parent = root, .modified = now - age };
        try root.children.append(a, node);
    }
    root.children.items[4].modified = 315_619_200; // 1980-01-02
    const unknown = try a.create(Node);
    unknown.* = .{ .name = "unknown.bin", .size = 7000, .parent = root };
    try root.children.append(a, unknown);

    var report = try find(std.testing.allocator, root, now);
    defer report.deinit(std.testing.allocator);

    const one = report.by_age[0];
    try std.testing.expectEqual(@as(u64, 3), one.count);
    try std.testing.expectEqual(@as(u64, 1200), one.bytes);
    try std.testing.expectEqualStrings("trip.mov", one.items.items[0].name);
    try std.testing.expectEqualStrings("setup.exe", one.items.items[1].name);
    try std.testing.expectEqual(@as(u64, 2), report.by_age[1].count);
    try std.testing.expectEqual(@as(u64, 1), report.by_age[2].count);
    try std.testing.expectEqualStrings("ancient.iso", report.by_age[2].items.items[0].name);
}
