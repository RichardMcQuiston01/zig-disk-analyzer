//! What changed since the last scan of a drive.
//!
//! After each whole-drive scan, the size of every folder of `min_folder` or
//! more is saved as a snapshot, one line per folder. The next scan of that
//! drive is compared with it. A folder missing from a snapshot counts as
//! empty, so a new folder shows as grown from nothing and a deleted one as
//! shrunk to nothing; the error is under `min_folder`.
//!
//! Only the folders where a change happened are listed, not every folder
//! above them: a folder is listed when it changed by `min_change` or more
//! and no folder directly inside it holds half of that change. Pure logic
//! over text and the `Node` tree, so it is unit-testable.

const std = @import("std");
const model = @import("model.zig");

const Node = model.Node;

/// Smaller folders are left out of a snapshot.
pub const min_folder: u64 = 1 << 20;
/// Smaller changes are not listed.
pub const min_change: u64 = 50 << 20;
/// A snapshot stops here, so a drive with millions of folders can't make a
/// huge file. The largest folders come first, so they are always kept.
pub const max_folders = 300_000;
/// Snapshots larger than this are not read.
pub const max_file_size = 64 << 20;

const header = "# DiskMosaic folder sizes for What Changed. Safe to delete.\n";

/// Folder sizes from one scan. Paths are relative to the scanned drive,
/// with `/` between names; the drive itself is "".
pub const Snapshot = struct {
    /// When the scan finished, in Unix seconds.
    time: i64 = 0,
    sizes: std.StringHashMapUnmanaged(u64) = .empty,

    pub fn total(self: *const Snapshot) u64 {
        return self.sizes.get("") orelse 0;
    }
};

/// The snapshot text for the scan at `root`, taken at `time`.
pub fn format(gpa: std.mem.Allocator, root: *const Node, time: i64) ![:0]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, header);
    try out.print(gpa, "time={d}\n", .{time});

    // Breadth first, largest first within each folder, so the cap drops the
    // smallest, deepest folders.
    const Item = struct { node: *const Node, path_start: usize, path_len: usize };
    var paths: std.ArrayList(u8) = .empty;
    defer paths.deinit(gpa);
    var queue: std.ArrayList(Item) = .empty;
    defer queue.deinit(gpa);
    try queue.append(gpa, .{ .node = root, .path_start = 0, .path_len = 0 });
    var next: usize = 0;
    while (next < queue.items.len and next < max_folders) : (next += 1) {
        const item = queue.items[next];
        const path = paths.items[item.path_start..][0..item.path_len];
        try out.print(gpa, "{d}\t{s}\n", .{ item.node.size, path });

        const first_child = queue.items.len;
        for (item.node.children.items) |child| {
            if (!child.is_dir or child.size < min_folder or !safeName(child.name)) continue;
            // Room first: the parent's path is copied from the same buffer.
            try paths.ensureUnusedCapacity(gpa, item.path_len + 1 + child.name.len);
            const start = paths.items.len;
            if (item.path_len > 0) {
                paths.appendSliceAssumeCapacity(paths.items[item.path_start..][0..item.path_len]);
                paths.appendAssumeCapacity('/');
            }
            paths.appendSliceAssumeCapacity(child.name);
            try queue.append(gpa, .{ .node = child, .path_start = start, .path_len = paths.items.len - start });
        }
        std.mem.sort(Item, queue.items[first_child..], {}, struct {
            fn larger(_: void, a: Item, b: Item) bool {
                return a.node.size > b.node.size;
            }
        }.larger);
    }
    return out.toOwnedSliceSentinel(gpa, 0);
}

/// A name that can sit on a snapshot line: no line breaks, tabs or `/`.
fn safeName(name: []const u8) bool {
    return name.len > 0 and std.mem.indexOfAny(u8, name, "\t\r\n/") == null;
}

/// Read snapshot text. Lines that don't parse are skipped. Strings point
/// into `text`, which must outlive the result.
pub fn parse(arena: std.mem.Allocator, text: []const u8) !Snapshot {
    var snapshot: Snapshot = .{};
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.mem.startsWith(u8, line, "time=")) {
            snapshot.time = std.fmt.parseInt(i64, line["time=".len..], 10) catch 0;
            continue;
        }
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        const size = std.fmt.parseInt(u64, line[0..tab], 10) catch continue;
        try snapshot.sizes.put(arena, line[tab + 1 ..], size);
    }
    return snapshot;
}

pub const Change = struct {
    /// Relative to the drive, with `/` between names.
    path: []const u8,
    old: u64,
    new: u64,

    pub fn grew(self: Change) bool {
        return self.new > self.old;
    }

    /// How much it grew or shrank.
    pub fn amount(self: Change) u64 {
        return if (self.new > self.old) self.new - self.old else self.old - self.new;
    }
};

/// The folders that changed most between `old` and `new`, largest change
/// first. Paths point into the snapshots' text.
pub fn compare(arena: std.mem.Allocator, old: *const Snapshot, new: *const Snapshot) ![]Change {
    // Every folder in either snapshot, with both sizes.
    var all: std.ArrayList(Change) = .empty;
    var index: std.StringHashMapUnmanaged(usize) = .empty;
    var it = new.sizes.iterator();
    while (it.next()) |entry| {
        try index.put(arena, entry.key_ptr.*, all.items.len);
        try all.append(arena, .{ .path = entry.key_ptr.*, .old = old.sizes.get(entry.key_ptr.*) orelse 0, .new = entry.value_ptr.* });
    }
    var old_it = old.sizes.iterator();
    while (old_it.next()) |entry| {
        if (new.sizes.contains(entry.key_ptr.*)) continue;
        try index.put(arena, entry.key_ptr.*, all.items.len);
        try all.append(arena, .{ .path = entry.key_ptr.*, .old = entry.value_ptr.*, .new = 0 });
    }

    // The largest growth and shrinkage among each folder's direct children.
    const Strongest = struct { up: u64 = 0, down: u64 = 0 };
    const strongest = try arena.alloc(Strongest, all.items.len);
    @memset(strongest, .{});
    for (all.items) |change| {
        if (change.path.len == 0) continue;
        const parent = if (std.mem.lastIndexOfScalar(u8, change.path, '/')) |slash| change.path[0..slash] else "";
        const p = index.get(parent) orelse continue;
        if (change.grew()) strongest[p].up = @max(strongest[p].up, change.amount()) else strongest[p].down = @max(strongest[p].down, change.amount());
    }

    var listed: std.ArrayList(Change) = .empty;
    for (all.items, 0..) |change, i| {
        // The drive's own change is the summary, not a row.
        if (change.path.len == 0 or change.amount() < min_change) continue;
        const inside = if (change.grew()) strongest[i].up else strongest[i].down;
        if (inside * 2 >= change.amount()) continue;
        try listed.append(arena, change);
    }
    std.mem.sort(Change, listed.items, {}, struct {
        fn larger(_: void, a: Change, b: Change) bool {
            if (a.amount() != b.amount()) return a.amount() > b.amount();
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.larger);
    return listed.items;
}

/// The folder at `path` (as in a snapshot) under `root`, if it is there.
pub fn findNode(root: *Node, path: []const u8) ?*Node {
    var node = root;
    if (path.len == 0) return node;
    var names = std.mem.splitScalar(u8, path, '/');
    outer: while (names.next()) |name| {
        for (node.children.items) |child| {
            if (child.is_dir and std.mem.eql(u8, child.name, name)) {
                node = child;
                continue :outer;
            }
        }
        return null;
    }
    return node;
}

/// The snapshot file name for the drive with history key `key`.
pub fn fileName(buf: []u8, key: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "sizes-{x:0>16}.txt", .{std.hash.Wyhash.hash(0, key)}) catch "sizes.txt";
}

// --- tests -------------------------------------------------------------------

const testing = std.testing;
const mb: u64 = 1 << 20;

fn folder(arena: std.mem.Allocator, parent: ?*Node, name: []const u8, own: u64) !*Node {
    const node = try arena.create(Node);
    node.* = .{ .name = name, .is_dir = true, .parent = parent, .size = own };
    if (parent) |p| {
        try p.children.append(arena, node);
        var up: ?*Node = p;
        while (up) |n| : (up = n.parent) n.size += own;
    }
    return node;
}

test "a snapshot lists folders of 1 MB or more, and reads back" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const root = try folder(a, null, "C:\\", 0);
    const users = try folder(a, root, "Users", 0);
    _ = try folder(a, users, "me", 300 * mb);
    _ = try folder(a, root, "tiny", 1000);
    _ = try folder(a, root, "bad\tname", 5 * mb);

    const text = try format(testing.allocator, root, 1_700_000_000);
    defer testing.allocator.free(text);
    const snap = try parse(a, text);
    try testing.expectEqual(@as(i64, 1_700_000_000), snap.time);
    try testing.expectEqual(@as(u64, 305 * mb + 1000), snap.total());
    try testing.expectEqual(@as(u64, 300 * mb), snap.sizes.get("Users").?);
    try testing.expectEqual(@as(u64, 300 * mb), snap.sizes.get("Users/me").?);
    try testing.expect(snap.sizes.get("tiny") == null);
    try testing.expectEqual(@as(usize, 3), snap.sizes.count());
}

test "changes are listed where they happened, not in every folder above" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const old = try parse(a, "time=100\n1000000000\t\n600000000\tUsers\n600000000\tUsers/me\n100000000\tUsers/me/Videos\n200000000\tGames\n90000000\tOld\n");
    const new = try parse(a, "time=200\n1500000000\t\n1100000000\tUsers\n1100000000\tUsers/me\n600000000\tUsers/me/Videos\n200000000\tGames\n120000000\tNew\n");
    const list = try compare(a, &old, &new);
    try testing.expectEqual(@as(usize, 3), list.len);
    // Videos grew by 500 MB; Users and Users/me only because of it.
    try testing.expectEqualStrings("Users/me/Videos", list[0].path);
    try testing.expect(list[0].grew());
    try testing.expectEqualStrings("New", list[1].path);
    try testing.expectEqual(@as(u64, 0), list[1].old);
    try testing.expectEqualStrings("Old", list[2].path);
    try testing.expect(!list[2].grew());
    try testing.expectEqual(@as(u64, 0), list[2].new);
}

test "growth spread over many folders is listed at the folder holding it" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const old = try parse(a, "0\t\n0\tCache\n");
    const new = try parse(a, "400000000\t\n400000000\tCache\n40000000\tCache/a\n40000000\tCache/b\n");
    const list = try compare(a, &old, &new);
    // No child holds half, so Cache itself is the place.
    try testing.expectEqual(@as(usize, 1), list.len);
    try testing.expectEqualStrings("Cache", list[0].path);
}

test "findNode follows a snapshot path" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const root = try folder(a, null, "/", 0);
    const home = try folder(a, root, "home", 0);
    const me = try folder(a, home, "me", 5);
    try testing.expectEqual(me, findNode(root, "home/me").?);
    try testing.expectEqual(root, findNode(root, "").?);
    try testing.expect(findNode(root, "home/you") == null);
}

test "file names differ by drive" {
    var b1: [64]u8 = undefined;
    var b2: [64]u8 = undefined;
    try testing.expect(!std.mem.eql(u8, fileName(&b1, "C:"), fileName(&b2, "D:")));
}
