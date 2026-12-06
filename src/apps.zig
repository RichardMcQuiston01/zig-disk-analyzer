//! Installed apps, and how much space each one takes.
//!
//! On Windows the list comes from the registry's Uninstall keys, the same
//! list Settings > Apps shows. The names of Microsoft Store (MSIX) packages
//! are kept too, only to tell their folders from leftovers. On Linux it comes from dpkg's package list,
//! and on macOS from the `.app` folders in a scanned /Applications.
//!
//! Each app's size is measured from the scan when its folder was scanned,
//! since what installers report is often missing or out of date; otherwise
//! the reported size is used. Apart from the registry reader, this is pure
//! logic over strings and the `Node` tree, so it is unit-testable.

const std = @import("std");
const builtin = @import("builtin");
const model = @import("model.zig");

const Node = model.Node;
const is_windows = builtin.os.tag == .windows;

pub const App = struct {
    name: []const u8,
    publisher: []const u8 = "",
    version: []const u8 = "",
    /// The app's folder, if known; empty otherwise.
    location: []const u8 = "",
    /// What the installer reported, in bytes; 0 if nothing.
    reported: u64 = 0,
    /// The app's folder in the scan, when it was scanned.
    node: ?*Node = null,

    /// The measured size when the folder was scanned, else the reported one.
    pub fn size(self: App) u64 {
        return if (self.node) |n| n.size else self.reported;
    }

    pub fn measured(self: App) bool {
        return self.node != null;
    }
};

pub const List = struct {
    arena: std.heap.ArenaAllocator,
    items: std.ArrayList(App) = .empty,
    /// Names of installed Store packages, such as `Claude` or
    /// `MicrosoftCorporationII.WindowsSubsystemForLinux`. Not listed as apps:
    /// most are parts of Windows, with no size or uninstaller of their own.
    packages: std.ArrayList([]const u8) = .empty,

    pub fn init(gpa: std.mem.Allocator) List {
        return .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    }

    pub fn deinit(self: *List) void {
        self.arena.deinit();
    }

    /// Add an app, copying its strings. An app with the same name (ignoring
    /// case) as one already listed is merged into it, keeping the details
    /// the first one lacks; the registry often lists an app twice.
    pub fn add(self: *List, app: App) !void {
        const a = self.arena.allocator();
        for (self.items.items) |*existing| {
            if (!std.ascii.eqlIgnoreCase(existing.name, app.name)) continue;
            if (existing.location.len == 0 and app.location.len > 0) existing.location = try a.dupe(u8, trimSlashes(app.location));
            if (existing.publisher.len == 0 and app.publisher.len > 0) existing.publisher = try a.dupe(u8, app.publisher);
            if (existing.version.len == 0 and app.version.len > 0) existing.version = try a.dupe(u8, app.version);
            existing.reported = @max(existing.reported, app.reported);
            return;
        }
        try self.items.append(a, .{
            .name = try a.dupe(u8, app.name),
            .publisher = try a.dupe(u8, app.publisher),
            .version = try a.dupe(u8, app.version),
            .location = try a.dupe(u8, trimSlashes(app.location)),
            .reported = app.reported,
            .node = app.node,
        });
    }

    /// Point each app with a folder at that folder in the scan, if it was
    /// scanned. Call only while no scan is running.
    pub fn measure(self: *List, root: *Node) void {
        for (self.items.items) |*app| {
            if (app.node == null and app.location.len > 0) app.node = findPath(root, app.location);
        }
    }

    /// Add a Store package's name, from its full name such as
    /// `Claude_1.0.0.0_x64__pzs8sxrjxfjjc`. Repeats are skipped.
    pub fn addPackage(self: *List, full_name: []const u8) !void {
        const name = packageName(full_name);
        if (name.len == 0) return;
        for (self.packages.items) |existing| {
            if (std.ascii.eqlIgnoreCase(existing, name)) return;
        }
        try self.packages.append(self.arena.allocator(), try self.arena.allocator().dupe(u8, name));
    }

    /// Largest first; apps of unknown size last, by name.
    pub fn sortBySize(self: *List) void {
        std.mem.sort(App, self.items.items, {}, struct {
            fn lessThan(_: void, a: App, b: App) bool {
                if (a.size() != b.size()) return a.size() > b.size();
                return std.ascii.lessThanIgnoreCase(a.name, b.name);
            }
        }.lessThan);
    }

    pub fn total(self: *const List) u64 {
        var sum: u64 = 0;
        for (self.items.items) |app| sum += app.size();
        return sum;
    }
};

fn trimSlashes(path: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, path, " \"");
    if (trimmed.len <= 3) return trimmed; // keep `C:\` and `/`
    return std.mem.trimEnd(u8, trimmed, "\\/");
}

/// The node at `path` in the tree under `root`, or null if the path is
/// outside the scan or wasn't found. `root.name` is the scan's full path.
/// Names are compared ignoring ASCII case, as Windows and macOS do.
pub fn findPath(root: *Node, path: []const u8) ?*Node {
    const base = trimSlashes(root.name);
    if (path.len < base.len or !std.ascii.eqlIgnoreCase(path[0..base.len], base)) return null;
    const rest = path[base.len..];
    // `C:\Games` must not match a scan of `C:\Game`.
    if (rest.len > 0 and base.len > 0 and !isSeparator(base[base.len - 1]) and !isSeparator(rest[0])) return null;
    var node = root;
    var parts = std.mem.tokenizeAny(u8, rest, "\\/");
    outer: while (parts.next()) |part| {
        for (node.children.items) |child| {
            if (child.is_dir and std.ascii.eqlIgnoreCase(child.name, part)) {
                node = child;
                continue :outer;
            }
        }
        return null;
    }
    return node;
}

fn isSeparator(c: u8) bool {
    return c == '\\' or c == '/';
}

/// Add the packages in dpkg's status file (`/var/lib/dpkg/status`) that are
/// installed. Their files are spread across the system, so the size is the
/// one dpkg reports.
pub fn addDpkg(list: *List, text: []const u8) !void {
    var stanzas = std.mem.splitSequence(u8, text, "\n\n");
    while (stanzas.next()) |stanza| {
        var app: App = .{ .name = "" };
        var installed = false;
        var lines = std.mem.splitScalar(u8, stanza, '\n');
        while (lines.next()) |line| {
            if (line.len == 0 or line[0] == ' ') continue;
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const key = line[0..colon];
            const value = std.mem.trim(u8, line[colon + 1 ..], " \t\r");
            if (std.mem.eql(u8, key, "Package")) {
                app.name = value;
            } else if (std.mem.eql(u8, key, "Status")) {
                installed = std.mem.endsWith(u8, value, " installed");
            } else if (std.mem.eql(u8, key, "Version")) {
                app.version = value;
            } else if (std.mem.eql(u8, key, "Maintainer")) {
                // "Name <email>": the name is enough.
                app.publisher = std.mem.trim(u8, value[0 .. std.mem.indexOfScalar(u8, value, '<') orelse value.len], " ");
            } else if (std.mem.eql(u8, key, "Installed-Size")) {
                const kb = std.fmt.parseInt(u64, value, 10) catch 0;
                app.reported = kb * 1024;
            }
        }
        if (installed and app.name.len > 0) try list.add(app);
    }
}

/// Add each `.app` folder directly inside `folder` (macOS keeps apps as
/// folders named like `Safari.app`), measured from the scan.
pub fn addAppFolders(list: *List, folder: *Node) !void {
    for (folder.children.items) |child| {
        if (!child.is_dir or !std.ascii.endsWithIgnoreCase(child.name, ".app")) continue;
        try list.add(.{ .name = child.name[0 .. child.name.len - ".app".len], .node = child });
    }
}

/// Read the apps Windows lists in Settings > Apps: the 64-bit and 32-bit
/// Uninstall keys for the machine, and the current user's. Updates, system
/// components and entries without a name are left out, as Settings does.
pub fn addWindows(list: *List) !void {
    if (!is_windows) return;
    const machine = win32.hkey_local_machine;
    const user = win32.hkey_current_user;
    try addUninstallKey(list, machine, win32.key_wow64_64);
    try addUninstallKey(list, machine, win32.key_wow64_32);
    try addUninstallKey(list, user, 0);
    try addPackages(list);
}

/// A package's name from its full name: the part before the first `_`.
pub fn packageName(full_name: []const u8) []const u8 {
    const end = std.mem.indexOfScalar(u8, full_name, '_') orelse full_name.len;
    return std.mem.trim(u8, full_name[0..end], " ");
}

/// The current user's Store packages, from the keys Windows keeps for each.
fn addPackages(list: *List) !void {
    const path = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\CurrentVersion\\AppModel\\Repository\\Packages");
    var key: usize = 0;
    if (win32.RegOpenKeyExW(win32.hkey_current_user, path, 0, win32.key_read, &key) != 0) return;
    defer _ = win32.RegCloseKey(key);
    var index: u32 = 0;
    while (true) : (index += 1) {
        var name_buf: [256]u16 = undefined;
        var name_len: u32 = name_buf.len - 1;
        const status = win32.RegEnumKeyExW(key, index, &name_buf, &name_len, null, null, null, null);
        if (status == win32.error_no_more_items) break;
        if (status != 0) continue;
        var utf8: [256 * 3]u8 = undefined;
        const n = std.unicode.wtf16LeToWtf8(&utf8, name_buf[0..name_len]);
        try list.addPackage(utf8[0..n]);
    }
}

fn addUninstallKey(list: *List, hive: usize, view: u32) !void {
    const path = std.unicode.utf8ToUtf16LeStringLiteral("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall");
    var key: usize = 0;
    if (win32.RegOpenKeyExW(hive, path, 0, win32.key_read | view, &key) != 0) return;
    defer _ = win32.RegCloseKey(key);

    var index: u32 = 0;
    while (true) : (index += 1) {
        var name_buf: [256]u16 = undefined;
        var name_len: u32 = name_buf.len - 1;
        const status = win32.RegEnumKeyExW(key, index, &name_buf, &name_len, null, null, null, null);
        if (status == win32.error_no_more_items) break;
        if (status != 0) continue;
        name_buf[name_len] = 0;
        const sub: [*:0]const u16 = name_buf[0..name_len :0];

        if (readDword(key, sub, "SystemComponent") == 1) continue;
        if (hasValue(key, sub, "ParentKeyName")) continue;
        var release_buf: [64]u8 = undefined;
        const release = readString(key, sub, "ReleaseType", &release_buf);
        if (containsIgnoreCase(release, "update") or containsIgnoreCase(release, "hotfix")) continue;

        var display_buf: [512]u8 = undefined;
        var publisher_buf: [256]u8 = undefined;
        var version_buf: [128]u8 = undefined;
        var location_buf: [1024]u8 = undefined;
        const display = std.mem.trim(u8, readString(key, sub, "DisplayName", &display_buf), " ");
        if (display.len == 0) continue;
        const kb = readDword(key, sub, "EstimatedSize") orelse 0;
        try list.add(.{
            .name = display,
            .publisher = readString(key, sub, "Publisher", &publisher_buf),
            .version = readString(key, sub, "DisplayVersion", &version_buf),
            .location = readString(key, sub, "InstallLocation", &location_buf),
            .reported = @as(u64, kb) * 1024,
        });
    }
}

/// A text value as UTF-8 in `buf`, or "" if missing, not text, or too long.
fn readString(key: usize, sub: [*:0]const u16, comptime value: []const u8, buf: []u8) []const u8 {
    const value_w = std.unicode.utf8ToUtf16LeStringLiteral(value);
    var wide: [1024]u16 = undefined;
    var bytes: u32 = @sizeOf(@TypeOf(wide));
    if (win32.RegGetValueW(key, sub, value_w, win32.rrf_rt_reg_sz, null, &wide, &bytes) != 0) return "";
    var units: usize = bytes / 2;
    while (units > 0 and wide[units - 1] == 0) units -= 1;
    // Each UTF-16 unit becomes at most 3 bytes of UTF-8.
    if (units * 3 > buf.len) return "";
    const n = std.unicode.wtf16LeToWtf8(buf, wide[0..units]);
    return buf[0..n];
}

/// Whether the value exists, whatever its type and length.
fn hasValue(key: usize, sub: [*:0]const u16, comptime value: []const u8) bool {
    const value_w = std.unicode.utf8ToUtf16LeStringLiteral(value);
    return win32.RegGetValueW(key, sub, value_w, win32.rrf_rt_any, null, null, null) == 0;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i..][0..needle.len], needle)) return true;
    }
    return false;
}

fn readDword(key: usize, sub: [*:0]const u16, comptime value: []const u8) ?u32 {
    const value_w = std.unicode.utf8ToUtf16LeStringLiteral(value);
    var data: u32 = 0;
    var bytes: u32 = @sizeOf(u32);
    if (win32.RegGetValueW(key, sub, value_w, win32.rrf_rt_reg_dword, null, &data, &bytes) != 0) return null;
    return data;
}

const win32 = struct {
    const hkey_current_user: usize = 0x80000001;
    const hkey_local_machine: usize = 0x80000002;
    const key_read: u32 = 0x20019;
    const key_wow64_64: u32 = 0x0100;
    const key_wow64_32: u32 = 0x0200;
    const rrf_rt_reg_sz: u32 = 0x00000002;
    const rrf_rt_reg_dword: u32 = 0x00000010;
    const rrf_rt_any: u32 = 0x0000ffff;
    const error_no_more_items: i32 = 259;

    extern "advapi32" fn RegOpenKeyExW(hkey: usize, sub_key: [*:0]const u16, options: u32, sam: u32, result: *usize) callconv(.winapi) i32;
    extern "advapi32" fn RegCloseKey(hkey: usize) callconv(.winapi) i32;
    extern "advapi32" fn RegEnumKeyExW(
        hkey: usize,
        index: u32,
        name: [*]u16,
        name_len: *u32,
        reserved: ?*u32,
        class: ?[*]u16,
        class_len: ?*u32,
        last_write: ?*anyopaque,
    ) callconv(.winapi) i32;
    extern "advapi32" fn RegGetValueW(
        hkey: usize,
        sub_key: [*:0]const u16,
        value: [*:0]const u16,
        flags: u32,
        value_type: ?*u32,
        data: ?*anyopaque,
        data_size: ?*u32,
    ) callconv(.winapi) i32;
};

fn testTree(arena: std.mem.Allocator, root_name: []const u8, paths: []const []const u8, size: u64) !*Node {
    const root = try arena.create(Node);
    root.* = .{ .name = root_name, .is_dir = true };
    for (paths) |path| {
        var node = root;
        var parts = std.mem.tokenizeAny(u8, path, "\\/");
        while (parts.next()) |part| {
            const found = for (node.children.items) |c| {
                if (std.mem.eql(u8, c.name, part)) break c;
            } else null;
            node = found orelse blk: {
                const child = try arena.create(Node);
                child.* = .{ .name = part, .is_dir = true, .parent = node, .size = size };
                try node.children.append(arena, child);
                break :blk child;
            };
        }
    }
    return root;
}

test "find a scanned folder by its path, ignoring case" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const root = try testTree(arena_state.allocator(), "C:\\", &.{ "Program Files\\Mozilla Firefox", "Games\\Steam" }, 5);
    try std.testing.expectEqualStrings("Mozilla Firefox", findPath(root, "c:\\program files\\mozilla firefox").?.name);
    try std.testing.expectEqualStrings("Steam", findPath(root, "C:\\Games\\Steam\\").?.name);
    try std.testing.expect(findPath(root, "C:\\Games\\Origin") == null);
    try std.testing.expect(findPath(root, "D:\\Games\\Steam") == null);
    try std.testing.expect(findPath(root, "C:\\") == root);

    // A scan of a folder: paths must be inside it, not just start the same.
    const deeper = try testTree(arena_state.allocator(), "C:\\Game", &.{"Data"}, 5);
    try std.testing.expect(findPath(deeper, "C:\\Games\\Steam") == null);
    try std.testing.expect(findPath(deeper, "C:\\Game\\Data") != null);
}

test "apps are merged by name, measured from the scan, and sorted by size" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const root = try testTree(arena_state.allocator(), "C:\\", &.{"Program Files\\Big App"}, 9000);

    var list = List.init(std.testing.allocator);
    defer list.deinit();
    try list.add(.{ .name = "Small App", .reported = 100 });
    try list.add(.{ .name = "Big App", .reported = 50 });
    // The same app again, from the 32-bit key, with its folder.
    try list.add(.{ .name = "big app", .location = "\"C:\\Program Files\\Big App\\\"", .publisher = "Big Co" });
    try list.add(.{ .name = "No Size" });
    list.measure(root);
    list.sortBySize();

    try std.testing.expectEqual(@as(usize, 3), list.items.items.len);
    const big = list.items.items[0];
    try std.testing.expectEqualStrings("Big App", big.name);
    try std.testing.expectEqualStrings("Big Co", big.publisher);
    try std.testing.expect(big.measured());
    try std.testing.expectEqual(@as(u64, 9000), big.size());
    try std.testing.expectEqualStrings("Small App", list.items.items[1].name);
    try std.testing.expectEqualStrings("No Size", list.items.items[2].name);
    try std.testing.expectEqual(@as(u64, 9100), list.total());
}

test "containsIgnoreCase finds words in any case" {
    try std.testing.expect(containsIgnoreCase("Security Update", "update"));
    try std.testing.expect(containsIgnoreCase("HOTFIX", "hotfix"));
    try std.testing.expect(!containsIgnoreCase("App", "update"));
    try std.testing.expect(!containsIgnoreCase("", "update"));
}

test "dpkg status lists installed packages with their sizes" {
    const status =
        \\Package: firefox
        \\Status: install ok installed
        \\Installed-Size: 250000
        \\Maintainer: Ubuntu Developers <ubuntu-devel@lists.ubuntu.com>
        \\Version: 120.0
        \\Description: web browser
        \\ continued description
        \\
        \\Package: old-thing
        \\Status: deinstall ok config-files
        \\Installed-Size: 10
        \\
        \\Package: tiny
        \\Status: install ok installed
        \\Version: 1.0
        \\
    ;
    var list = List.init(std.testing.allocator);
    defer list.deinit();
    try addDpkg(&list, status);
    try std.testing.expectEqual(@as(usize, 2), list.items.items.len);
    const firefox = list.items.items[0];
    try std.testing.expectEqualStrings("firefox", firefox.name);
    try std.testing.expectEqual(@as(u64, 250000 * 1024), firefox.reported);
    try std.testing.expectEqualStrings("Ubuntu Developers", firefox.publisher);
    try std.testing.expectEqualStrings("120.0", firefox.version);
    try std.testing.expectEqualStrings("tiny", list.items.items[1].name);
}

test "macOS apps are the .app folders" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const root = try testTree(arena_state.allocator(), "/", &.{ "Applications/Safari.app", "Applications/Utilities", "Applications/Xcode.app" }, 7);
    var list = List.init(std.testing.allocator);
    defer list.deinit();
    try addAppFolders(&list, findPath(root, "/Applications").?);
    try std.testing.expectEqual(@as(usize, 2), list.items.items.len);
    try std.testing.expectEqualStrings("Safari", list.items.items[0].name);
    try std.testing.expect(list.items.items[0].measured());
}

test "Store packages are kept by name, once each" {
    try std.testing.expectEqualStrings("Claude", packageName("Claude_1.0.0.0_x64__pzs8sxrjxfjjc"));
    try std.testing.expectEqualStrings("Plain", packageName("Plain"));
    var list = List.init(std.testing.allocator);
    defer list.deinit();
    try list.addPackage("Claude_1.0.0.0_x64__pzs8sxrjxfjjc");
    try list.addPackage("claude_1.0.1.0_x64__pzs8sxrjxfjjc");
    try list.addPackage("_odd");
    try std.testing.expectEqual(@as(usize, 1), list.packages.items.len);
    try std.testing.expectEqual(@as(usize, 0), list.items.items.len);
}
