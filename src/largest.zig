//! The largest files in a scan, overall and for each kind of file.
//!
//! One walk over the tree keeps the `limit` largest files in every list, so
//! switching between kinds in the UI needs no second walk. Pure logic over
//! the `Node` tree, so it is unit-testable.

const std = @import("std");
const model = @import("model.zig");
const file_types = @import("file_types.zig");

const Node = model.Node;
const Kind = file_types.Kind;

/// How many files each list keeps.
pub const limit = 500;

pub const Top = struct {
    /// Largest first; at most `limit`.
    items: std.ArrayList(*Node) = .empty,
    /// Every file counted, not only the ones kept.
    count: u64 = 0,
    bytes: u64 = 0,

    pub fn offer(self: *Top, gpa: std.mem.Allocator, node: *Node) !void {
        self.count += 1;
        self.bytes += node.size;
        const items = self.items.items;
        if (items.len == limit and node.size <= items[items.len - 1].size) return;
        // After the last file of the same size or larger, so ties keep the
        // order they were found in.
        var lo: usize = 0;
        var hi: usize = items.len;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (items[mid].size >= node.size) lo = mid + 1 else hi = mid;
        }
        if (items.len == limit) self.items.shrinkRetainingCapacity(limit - 1);
        try self.items.insert(gpa, lo, node);
    }

    pub fn deinit(self: *Top, gpa: std.mem.Allocator) void {
        self.items.deinit(gpa);
    }
};

pub const Report = struct {
    all: Top = .{},
    by_kind: [file_types.kind_count]Top = @splat(Top{}),

    pub fn deinit(self: *Report, gpa: std.mem.Allocator) void {
        self.all.deinit(gpa);
        for (&self.by_kind) |*top| top.deinit(gpa);
    }

    /// Every file, or only files of `kind`.
    pub fn get(self: *const Report, kind: ?Kind) *const Top {
        return if (kind) |k| &self.by_kind[@intFromEnum(k)] else &self.all;
    }
};

/// Walk every file under `root`. Call only while no scan is running.
pub fn find(gpa: std.mem.Allocator, root: *Node) !Report {
    var report: Report = .{};
    errdefer report.deinit(gpa);
    // A list instead of recursion, so a very deep tree can't overflow the stack.
    var pending: std.ArrayList(*Node) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, root);
    while (pending.pop()) |node| {
        if (node.is_dir) {
            try pending.appendSlice(gpa, node.children.items);
            continue;
        }
        try report.all.offer(gpa, node);
        try report.by_kind[@intFromEnum(file_types.kindOf(node.name))].offer(gpa, node);
    }
    return report;
}

// --- tests --------------------------------------------------------------------

const TestTree = struct {
    arena: std.heap.ArenaAllocator,

    fn init() TestTree {
        return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
    }

    fn deinit(self: *TestTree) void {
        self.arena.deinit();
    }

    fn dir(self: *TestTree, parent: ?*Node, name: []const u8) !*Node {
        const node = try self.arena.allocator().create(Node);
        node.* = .{ .name = name, .is_dir = true, .parent = parent };
        if (parent) |p| try p.children.append(self.arena.allocator(), node);
        return node;
    }

    fn file(self: *TestTree, parent: *Node, name: []const u8, size: u64) !void {
        const node = try self.arena.allocator().create(Node);
        node.* = .{ .name = name, .size = size, .parent = parent };
        try parent.children.append(self.arena.allocator(), node);
    }
};

test "files are listed largest first, overall and by kind" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    const videos = try t.dir(root, "Videos");
    try t.file(videos, "trip.mp4", 900);
    try t.file(videos, "clip.MKV", 300);
    const deep = try t.dir(try t.dir(root, "a"), "b");
    try t.file(deep, "backup.zip", 500);
    try t.file(deep, "notes", 10);
    try t.file(root, "photo.jpg", 300);

    var report = try find(std.testing.allocator, root);
    defer report.deinit(std.testing.allocator);

    const all = report.get(null);
    try std.testing.expectEqual(@as(u64, 5), all.count);
    try std.testing.expectEqual(@as(u64, 2010), all.bytes);
    const expected = [_][]const u8{ "trip.mp4", "backup.zip", "notes" };
    try std.testing.expectEqualStrings(expected[0], all.items.items[0].name);
    try std.testing.expectEqualStrings(expected[1], all.items.items[1].name);
    try std.testing.expectEqualStrings(expected[2], all.items.items[4].name);

    const video = report.get(.video);
    try std.testing.expectEqual(@as(usize, 2), video.items.items.len);
    try std.testing.expectEqual(@as(u64, 1200), video.bytes);
    try std.testing.expectEqualStrings("clip.MKV", video.items.items[1].name);
    try std.testing.expectEqual(@as(u64, 1), report.get(.other).count);
    try std.testing.expectEqual(@as(u64, 0), report.get(.audio).count);
}

test "only the largest files are kept, but every file is counted" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "/");
    var names: [limit + 50][8]u8 = undefined;
    // Sizes in a scrambled order: i * 7919 mod 1009 visits 1..1008 once each.
    for (&names, 0..) |*name, i| {
        const n = std.fmt.bufPrint(name, "{d}", .{i}) catch unreachable;
        try t.file(root, n, ((i + 1) * 7919) % 1009);
    }
    var report = try find(std.testing.allocator, root);
    defer report.deinit(std.testing.allocator);
    const all = report.get(null);
    try std.testing.expectEqual(@as(u64, limit + 50), all.count);
    try std.testing.expectEqual(@as(usize, limit), all.items.items.len);
    for (all.items.items[1..], all.items.items[0 .. limit - 1]) |item, before| {
        try std.testing.expect(item.size <= before.size);
    }
    // 550 distinct sizes from 1..1008; the smallest kept beats every one dropped.
    var dropped_max: u64 = 0;
    for (root.children.items) |c| {
        if (std.mem.indexOfScalar(*Node, all.items.items, c) == null) dropped_max = @max(dropped_max, c.size);
    }
    try std.testing.expect(all.items.items[limit - 1].size > dropped_max);
}
