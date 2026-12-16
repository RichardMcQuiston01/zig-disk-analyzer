//! Folder sizes for the File Manager. A listing only gives file sizes, so a
//! folder's size is measured on request, one folder at a time, with the
//! same scanner the treemap uses. Results are kept by full path until
//! something may have changed them.

const std = @import("std");
const scanner = @import("scanner.zig");

pub const Measurer = struct {
    gpa: std.mem.Allocator,
    /// Sizes found so far, by full path (keys owned).
    known: std.StringHashMapUnmanaged(u64) = .empty,
    /// Folders waiting their turn (owned paths), first first.
    queue: std.ArrayList([]u8) = .empty,
    /// The folder being measured (owned), and its scan.
    current_path: []u8 = &.{},
    current: ?*scanner.Scan = null,

    pub fn init(gpa: std.mem.Allocator) Measurer {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Measurer) void {
        self.cancel();
        self.forget();
        self.known.deinit(self.gpa);
        self.queue.deinit(self.gpa);
    }

    /// The size found for `path`, if it has been measured.
    pub fn get(self: *const Measurer, path: []const u8) ?u64 {
        return self.known.get(path);
    }

    /// Whether `path` is being measured or waiting to be.
    pub fn pending(self: *const Measurer, path: []const u8) bool {
        if (self.current != null and std.mem.eql(u8, self.current_path, path)) return true;
        for (self.queue.items) |queued| {
            if (std.mem.eql(u8, queued, path)) return true;
        }
        return false;
    }

    /// Whether anything is being measured.
    pub fn busy(self: *const Measurer) bool {
        return self.current != null;
    }

    /// How many folders are left, counting the one being measured.
    pub fn remaining(self: *const Measurer) usize {
        return self.queue.items.len + @intFromBool(self.current != null);
    }

    /// The folder being measured and the bytes found in it so far.
    pub fn progress(self: *const Measurer) ?struct { path: []const u8, bytes: u64 } {
        const scan = self.current orelse return null;
        return .{ .path = self.current_path, .bytes = scan.rootSize() };
    }

    /// Measure `path` (again, if it was measured before), after the folders
    /// already waiting. Returns false if out of memory.
    pub fn add(self: *Measurer, path: []const u8) bool {
        if (self.pending(path)) return true;
        const owned = self.gpa.dupe(u8, path) catch return false;
        self.queue.append(self.gpa, owned) catch {
            self.gpa.free(owned);
            return false;
        };
        return true;
    }

    /// Keep a size found elsewhere, such as by a scan of the drive.
    pub fn remember(self: *Measurer, path: []const u8, bytes: u64) void {
        if (self.known.getPtr(path)) |size| {
            size.* = bytes;
            return;
        }
        const owned = self.gpa.dupe(u8, path) catch return;
        self.known.put(self.gpa, owned, bytes) catch self.gpa.free(owned);
    }

    /// Move on: keep the size of a folder that is done and start the next.
    /// Returns true when a size was found, so the lists can show it.
    pub fn poll(self: *Measurer) bool {
        var found = false;
        if (self.current) |scan| {
            if (scan.phase() == .scanning) return false;
            if (scan.phase() == .done) {
                self.remember(self.current_path, scan.rootSize());
                found = true;
            }
            scan.deinit();
            self.current = null;
            self.gpa.free(self.current_path);
            self.current_path = &.{};
        }
        while (self.queue.items.len > 0) {
            const path = self.queue.orderedRemove(0);
            self.current = scanner.Scan.start(self.gpa, path) catch {
                self.gpa.free(path);
                continue;
            };
            self.current_path = path;
            break;
        }
        return found;
    }

    /// Stop measuring, and drop the folders still waiting.
    pub fn cancel(self: *Measurer) void {
        if (self.current) |scan| scan.deinit();
        self.current = null;
        if (self.current_path.len > 0) self.gpa.free(self.current_path);
        self.current_path = &.{};
        for (self.queue.items) |path| self.gpa.free(path);
        self.queue.clearRetainingCapacity();
    }

    /// Forget every size found, after files were copied, moved or deleted.
    pub fn forget(self: *Measurer) void {
        var it = self.known.keyIterator();
        while (it.next()) |key| self.gpa.free(key.*);
        self.known.clearRetainingCapacity();
    }
};

test "measuring a folder adds up everything inside it" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "a/b");
    try tmp.dir.writeFile(io, .{ .sub_path = "a/one.bin", .data = "12345" });
    try tmp.dir.writeFile(io, .{ .sub_path = "a/b/two.bin", .data = "1234567" });
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);
    const a = try std.fs.path.join(gpa, &.{ root, "a" });
    defer gpa.free(a);

    var m = Measurer.init(gpa);
    defer m.deinit();
    try std.testing.expect(m.add(a));
    try std.testing.expect(m.add(a)); // already waiting: not added twice
    try std.testing.expectEqual(@as(usize, 1), m.remaining());
    try std.testing.expect(m.pending(a));
    var spins: usize = 0;
    while (!m.poll()) : (spins += 1) {
        if (spins > 50_000_000) return error.Timeout;
        std.atomic.spinLoopHint();
    }
    try std.testing.expectEqual(@as(?u64, 12), m.get(a));
    try std.testing.expect(!m.busy());
    try std.testing.expect(!m.pending(a));

    m.remember(a, 99);
    try std.testing.expectEqual(@as(?u64, 99), m.get(a));
    m.forget();
    try std.testing.expectEqual(@as(?u64, null), m.get(a));

    // Cancelling drops what is waiting.
    try std.testing.expect(m.add(a));
    _ = m.poll();
    m.cancel();
    try std.testing.expect(!m.busy());
    try std.testing.expectEqual(@as(usize, 0), m.remaining());
}
