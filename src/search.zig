//! Find files and folders in a scan by name.
//!
//! A plain pattern matches anywhere in a name ("backup" finds
//! "old-backup.zip"). With `*` or `?` it must match the whole name, so
//! "*.iso" finds ISO files. Case is ignored. Pure logic over the `Node`
//! tree, so it is unit-testable.

const std = @import("std");
const model = @import("model.zig");
const largest = @import("largest.zig");

const Node = model.Node;

/// The matches, largest first, with every match counted.
pub const Result = largest.Top;

/// Whether `name` matches `pattern`, ignoring case.
pub fn matches(pattern: []const u8, name: []const u8) bool {
    if (std.mem.indexOfAny(u8, pattern, "*?") == null) {
        return contains(name, pattern);
    }
    return glob(pattern, name);
}

/// Whether `needle` is in `haystack`, ignoring ASCII case. (Written out
/// because std's version moved between Zig releases.)
fn contains(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    for (0..haystack.len - needle.len + 1) |start| {
        if (std.ascii.eqlIgnoreCase(haystack[start..][0..needle.len], needle)) return true;
    }
    return false;
}

/// `*` matches any run of characters, `?` any one. Backtracks only to the
/// last `*`, so it runs in O(pattern * name).
fn glob(pattern: []const u8, name: []const u8) bool {
    var p: usize = 0;
    var n: usize = 0;
    var star: ?usize = null;
    var star_n: usize = 0;
    while (n < name.len) {
        if (p < pattern.len and pattern[p] == '*') {
            star = p;
            star_n = n;
            p += 1;
        } else if (p < pattern.len and (pattern[p] == '?' or std.ascii.toLower(pattern[p]) == std.ascii.toLower(name[n]))) {
            p += 1;
            n += 1;
        } else if (star) |s| {
            p = s + 1;
            star_n += 1;
            n = star_n;
        } else {
            return false;
        }
    }
    while (p < pattern.len and pattern[p] == '*') p += 1;
    return p == pattern.len;
}

/// Every file and folder under `root` (not `root` itself) whose name
/// matches. A folder that matches is not searched further, since its size
/// already counts what is inside. Call only while no scan is running.
pub fn find(gpa: std.mem.Allocator, root: *Node, pattern: []const u8) !Result {
    var result: Result = .{};
    errdefer result.deinit(gpa);
    const trimmed = std.mem.trim(u8, pattern, " ");
    if (trimmed.len == 0) return result;
    // A list instead of recursion, so a very deep tree can't overflow the stack.
    var pending: std.ArrayList(*Node) = .empty;
    defer pending.deinit(gpa);
    try pending.appendSlice(gpa, root.children.items);
    while (pending.pop()) |node| {
        if (matches(trimmed, node.name)) {
            try result.offer(gpa, node);
        } else if (node.is_dir) {
            try pending.appendSlice(gpa, node.children.items);
        }
    }
    return result;
}

// --- tests --------------------------------------------------------------------

test "a plain pattern matches anywhere in the name, ignoring case" {
    try std.testing.expect(matches("backup", "Old-BACKUP.zip"));
    try std.testing.expect(matches("node_modules", "node_modules"));
    try std.testing.expect(!matches("backup", "back-up.zip"));
}

test "wildcards match the whole name" {
    try std.testing.expect(matches("*.iso", "Windows.ISO"));
    try std.testing.expect(!matches("*.iso", "image.iso.part"));
    try std.testing.expect(matches("IMG_????.jpg", "img_1234.JPG"));
    try std.testing.expect(!matches("IMG_????.jpg", "IMG_123.jpg"));
    try std.testing.expect(matches("*report*2024*", "Q1 report - 2024 final.pdf"));
    try std.testing.expect(matches("*", "anything"));
    try std.testing.expect(matches("a*b*c", "aXbYbZc"));
    try std.testing.expect(!matches("a*b*c", "aXbYbZ"));
}

test "find lists matches largest first and skips inside matching folders" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Tree = struct {
        fn add(alloc: std.mem.Allocator, parent: ?*Node, name: []const u8, size: u64, is_dir: bool) !*Node {
            const node = try alloc.create(Node);
            node.* = .{ .name = name, .size = size, .is_dir = is_dir, .parent = parent };
            if (parent) |p| try p.children.append(alloc, node);
            return node;
        }
    };
    const root = try Tree.add(a, null, "C:\\", 0, true);
    const app = try Tree.add(a, root, "app", 0, true);
    const modules = try Tree.add(a, app, "node_modules", 700, true);
    _ = try Tree.add(a, modules, "node_modules", 300, true);
    _ = try Tree.add(a, root, "Ubuntu.iso", 900, false);
    _ = try Tree.add(a, app, "notes.txt", 5, false);

    var found = try find(std.testing.allocator, root, " node_modules ");
    defer found.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u64, 1), found.count);
    try std.testing.expectEqual(modules, found.items.items[0]);

    var isos = try find(std.testing.allocator, root, "*.iso");
    defer isos.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u64, 1), isos.count);
    try std.testing.expectEqual(@as(u64, 900), isos.bytes);

    var none = try find(std.testing.allocator, root, "   ");
    defer none.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u64, 0), none.count);
}
