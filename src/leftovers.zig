//! Folders that may be left over from apps that were uninstalled.
//!
//! Uninstallers often leave folders behind in Program Files, ProgramData and
//! each user's AppData (on macOS, Application Support; on Linux, /opt). A
//! folder there is listed when no installed app's name, publisher or install
//! folder matches it. That is a guess: portable apps and apps installed some
//! other way look the same. So the list is for review, never for automatic
//! deletion. Pure logic over the `Node` tree and the app list, so it is
//! unit-testable.

const std = @import("std");
const model = @import("model.zig");
const apps = @import("apps.zig");

const Node = model.Node;

pub const Platform = enum { windows, linux, macos };

pub const Leftover = struct {
    node: *Node,
    /// When a file in it was last changed, in Unix seconds; 0 if unknown.
    newest: i64,
};

/// Smaller folders are left out; there are many and they free little.
pub const min_size: u64 = 1024 * 1024;

pub const Result = struct {
    items: std.ArrayList(Leftover) = .empty,
    /// How many of the folders where apps keep files were in the scan. 0
    /// means the scan didn't cover them, so nothing could be checked.
    places_checked: usize = 0,

    pub fn deinit(self: *Result, gpa: std.mem.Allocator) void {
        self.items.deinit(gpa);
    }

    pub fn total(self: Result) u64 {
        var sum: u64 = 0;
        for (self.items.items) |item| sum += item.node.size;
        return sum;
    }
};

/// Look for leftovers in the scan under `root`. With no installed apps
/// nothing can be told apart, so nothing is listed.
pub fn find(gpa: std.mem.Allocator, root: *Node, installed: []const apps.App, platform: Platform) !Result {
    var result: Result = .{};
    errdefer result.deinit(gpa);
    if (installed.len == 0) return result;

    var places: std.ArrayList(*Node) = .empty;
    defer places.deinit(gpa);
    try appPlaces(gpa, root, platform, &places);
    result.places_checked = places.items.len;

    for (places.items) |place| {
        for (place.children.items) |folder| {
            if (!folder.is_dir or folder.size < min_size) continue;
            if (isShared(folder.name)) continue;
            if (matchesApp(folder, installed)) continue;
            try result.items.append(gpa, .{ .node = folder, .newest = newestIn(folder) });
        }
    }
    std.mem.sort(Leftover, result.items.items, {}, struct {
        fn lessThan(_: void, a: Leftover, b: Leftover) bool {
            return a.node.size > b.node.size;
        }
    }.lessThan);
    return result;
}

/// The folders whose subfolders are each one app's files.
fn appPlaces(gpa: std.mem.Allocator, root: *Node, platform: Platform, out: *std.ArrayList(*Node)) !void {
    var buf: [64]u8 = undefined;
    switch (platform) {
        .windows => {
            // `C:` from a scan of `C:\` or any folder on it.
            if (root.name.len < 2 or root.name[1] != ':') return;
            const drive = root.name[0..2];
            for ([_][]const u8{ "Program Files", "Program Files (x86)", "ProgramData" }) |name| {
                const path = std.fmt.bufPrint(&buf, "{s}\\{s}", .{ drive, name }) catch continue;
                if (apps.findPath(root, path)) |node| try out.append(gpa, node);
            }
            const users_path = std.fmt.bufPrint(&buf, "{s}\\Users", .{drive}) catch return;
            const users = apps.findPath(root, users_path) orelse return;
            for (users.children.items) |user| {
                if (!user.is_dir or isProfileTemplate(user.name)) continue;
                const app_data = child(user, "AppData") orelse continue;
                if (child(app_data, "Local")) |local| {
                    try out.append(gpa, local);
                    if (child(local, "Programs")) |programs| try out.append(gpa, programs);
                }
                if (child(app_data, "Roaming")) |roaming| try out.append(gpa, roaming);
                if (child(app_data, "LocalLow")) |low| try out.append(gpa, low);
            }
        },
        .linux => if (apps.findPath(root, "/opt")) |opt| try out.append(gpa, opt),
        .macos => {
            if (apps.findPath(root, "/Library/Application Support")) |node| try out.append(gpa, node);
            const users = apps.findPath(root, "/Users") orelse return;
            for (users.children.items) |user| {
                if (!user.is_dir) continue;
                const library = child(user, "Library") orelse continue;
                if (child(library, "Application Support")) |node| try out.append(gpa, node);
            }
        },
    }
}

fn child(node: *Node, name: []const u8) ?*Node {
    for (node.children.items) |c| {
        if (c.is_dir and std.ascii.eqlIgnoreCase(c.name, name)) return c;
    }
    return null;
}

fn isProfileTemplate(name: []const u8) bool {
    for ([_][]const u8{ "Public", "Default", "Default User", "All Users" }) |template| {
        if (std.ascii.eqlIgnoreCase(name, template)) return true;
    }
    return false;
}

/// Folders that belong to the system, are shared by many apps, or hold the
/// user's own data. They are never listed, whatever is installed. Names are
/// normalized (see `normalize`).
const windows_names = [_][]const u8{
    "commonfiles",          "windowsapps",         "modifiablewindowsapps", "packages",
    "temp",                 "tmp",                 "packagecache",          "dotnet",
    "internetexplorer",     "referenceassemblies", "msbuild",               "uninstallinformation",
    "programs",             "crashdumps",          "d3dscache",             "connecteddevicesplatform",
    "comms",                "history",             "virtualstore",          "publishers",
    "ssh",                  "usoshared",           "usoprivate",            "placeholdertilelogofolder",
    "softwaredistribution", "applicationdata",     "desktop",               "documents",
    "startmenu",            "templates",           "favorites",             "sharedfiles",
};

/// Package managers and their caches, installed without an uninstaller.
const tool_names = [_][]const u8{
    "npm",     "npmcache", "pip",   "pypoetry",   "yarn",  "pnpm",
    "gobuild", "nodegyp",  "nuget", "chocolatey", "scoop",
};

const macos_names = [_][]const u8{
    "crashreporter", "addressbook", "callhistorydb", "clouddocs", "icloud",  "knowledge",
    "fileprovider",  "mobilesync",  "syncservices",  "dock",      "animoji", "quicklook",
};

const shared_prefixes = [_][]const u8{ "microsoft", "windows", "msedge", "regid", "apple", "comapple" };

fn isShared(name: []const u8) bool {
    var buf: [128]u8 = undefined;
    const n = normalize(&buf, name);
    for ([_][]const []const u8{ &windows_names, &tool_names, &macos_names }) |group| {
        for (group) |shared| {
            if (std.mem.eql(u8, n, shared)) return true;
        }
    }
    for (shared_prefixes) |prefix| {
        if (std.mem.startsWith(u8, n, prefix)) return true;
    }
    return false;
}

/// Whether any installed app could own `folder`: its install folder is the
/// folder, inside it or around it, or the names are alike.
fn matchesApp(folder: *Node, installed: []const apps.App) bool {
    var buf: [128]u8 = undefined;
    const name = normalize(&buf, folder.name);
    // A name of symbols or one letter can't be matched; don't guess.
    if (name.len < 2) return true;
    for (installed) |app| {
        if (app.node) |node| {
            if (isWithin(node, folder) or isWithin(folder, node)) return true;
        }
        if (alike(name, app.name) or alike(name, app.publisher)) return true;
        var parts = std.mem.tokenizeAny(u8, app.location, "\\/");
        while (parts.next()) |part| {
            var part_buf: [128]u8 = undefined;
            if (std.mem.eql(u8, name, normalize(&part_buf, part))) return true;
        }
    }
    return false;
}

/// `folder` is a normalized name. Alike when one holds the other, e.g.
/// "mozilla" in "Mozilla Firefox", or "zoom" in "zoomus".
fn alike(folder: []const u8, text: []const u8) bool {
    var buf: [256]u8 = undefined;
    const t = normalize(&buf, text);
    if (t.len < 2) return false;
    if (std.mem.indexOf(u8, t, folder) != null) return true;
    // Short app names would match too much the other way round.
    return t.len >= 4 and std.mem.indexOf(u8, folder, t) != null;
}

/// Whether `node` is `ancestor` or inside it.
fn isWithin(node: *Node, ancestor: *Node) bool {
    var up: ?*Node = node;
    while (up) |n| : (up = n.parent) {
        if (n == ancestor) return true;
    }
    return false;
}

/// Lowercase letters and digits only, so "Battle.net" and "battlenet",
/// or "Notepad++" and "notepad", compare equal. Cut short to fit `buf`.
fn normalize(buf: []u8, text: []const u8) []const u8 {
    var n: usize = 0;
    for (text) |c| {
        if (n == buf.len) break;
        if (std.ascii.isAlphanumeric(c)) {
            buf[n] = std.ascii.toLower(c);
            n += 1;
        }
    }
    return buf[0..n];
}

fn newestIn(node: *Node) i64 {
    if (!node.is_dir) return node.modified;
    var newest: i64 = 0;
    for (node.children.items) |c| newest = @max(newest, newestIn(c));
    return newest;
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

    /// The folder at `path` under `root`, made if missing.
    fn dir(self: *TestTree, root: *Node, path: []const u8) !*Node {
        var node = root;
        var parts = std.mem.tokenizeAny(u8, path, "\\/");
        outer: while (parts.next()) |part| {
            for (node.children.items) |c| {
                if (std.mem.eql(u8, c.name, part)) {
                    node = c;
                    continue :outer;
                }
            }
            const made = try self.arena.allocator().create(Node);
            made.* = .{ .name = part, .is_dir = true, .parent = node };
            try node.children.append(self.arena.allocator(), made);
            node = made;
        }
        return node;
    }

    /// A file of `size` bytes in the folder at `path`, counted in every
    /// folder above it.
    fn file(self: *TestTree, root: *Node, path: []const u8, size: u64, modified: i64) !void {
        const parent = try self.dir(root, path);
        const node = try self.arena.allocator().create(Node);
        node.* = .{ .name = "data", .size = size, .modified = modified, .parent = parent };
        try parent.children.append(self.arena.allocator(), node);
        var up: ?*Node = parent;
        while (up) |p| : (up = p.parent) p.size += size;
    }
};

const mb = 1024 * 1024;

fn names(result: Result, out: [][]const u8) [][]const u8 {
    for (result.items.items, 0..) |item, i| out[i] = item.node.name;
    return out[0..result.items.items.len];
}

test "folders with no matching app are listed, largest first" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.arena.allocator().create(Node);
    root.* = .{ .name = "C:\\", .is_dir = true };

    try t.file(root, "Program Files\\Mozilla Firefox", 200 * mb, 100);
    try t.file(root, "Program Files\\OldGame", 50 * mb, 100);
    try t.file(root, "Program Files\\Common Files", 80 * mb, 100);
    try t.file(root, "Program Files\\Tiny", 1000, 100);
    try t.file(root, "Program Files (x86)\\Steam", 30 * mb, 100);
    try t.file(root, "ProgramData\\Microsoft", 300 * mb, 100);
    try t.file(root, "ProgramData\\Acme Tools", 20 * mb, 100);
    try t.file(root, "Users\\me\\AppData\\Roaming\\Mozilla", 40 * mb, 100);
    try t.file(root, "Users\\me\\AppData\\Local\\RetiredApp", 90 * mb, 777);
    try t.file(root, "Users\\me\\AppData\\Local\\Programs\\Gone", 5 * mb, 100);
    try t.file(root, "Users\\Default\\AppData\\Local\\Template", 5 * mb, 100);

    var list = apps.List.init(std.testing.allocator);
    defer list.deinit();
    try list.add(.{ .name = "Mozilla Firefox (x64 en-US)", .publisher = "Mozilla", .location = "C:\\Program Files\\Mozilla Firefox" });
    try list.add(.{ .name = "Steam", .publisher = "Valve Corporation" });
    try list.add(.{ .name = "Widget", .publisher = "Acme Tools Inc." });
    list.measure(root);

    var result = try find(std.testing.allocator, root, list.items.items, .windows);
    defer result.deinit(std.testing.allocator);
    var buf: [8][]const u8 = undefined;
    const found = names(result, &buf);
    try std.testing.expectEqual(@as(usize, 3), found.len);
    try std.testing.expectEqualStrings("RetiredApp", found[0]);
    try std.testing.expectEqualStrings("OldGame", found[1]);
    try std.testing.expectEqualStrings("Gone", found[2]);
    try std.testing.expectEqual(@as(i64, 777), result.items.items[0].newest);
    // Program Files, Program Files (x86), ProgramData, and me's Local, Programs and Roaming.
    try std.testing.expectEqual(@as(usize, 6), result.places_checked);
    try std.testing.expectEqual(@as(u64, 145 * mb), result.total());
}

test "an app's install folder protects the folders around it" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.arena.allocator().create(Node);
    root.* = .{ .name = "C:\\", .is_dir = true };
    try t.file(root, "Program Files\\Contoso\\Studio", 10 * mb, 100);

    var list = apps.List.init(std.testing.allocator);
    defer list.deinit();
    try list.add(.{ .name = "Studio 2024", .location = "C:\\Program Files\\Contoso\\Studio" });
    list.measure(root);

    var result = try find(std.testing.allocator, root, list.items.items, .windows);
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), result.items.items.len);
}

test "with no installed apps, or a scan without app folders, nothing is listed" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.arena.allocator().create(Node);
    root.* = .{ .name = "C:\\", .is_dir = true };
    try t.file(root, "Program Files\\Anything", 10 * mb, 100);

    var empty = try find(std.testing.allocator, root, &.{}, .windows);
    defer empty.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), empty.items.items.len);

    const other = try t.arena.allocator().create(Node);
    other.* = .{ .name = "D:\\Games", .is_dir = true };
    const one = [_]apps.App{.{ .name = "Something" }};
    var none = try find(std.testing.allocator, other, &one, .windows);
    defer none.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), none.places_checked);
}

test "Linux checks /opt and macOS checks Application Support" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.arena.allocator().create(Node);
    root.* = .{ .name = "/", .is_dir = true };
    try t.file(root, "opt/google", 10 * mb, 100);
    try t.file(root, "opt/oldtool", 10 * mb, 100);
    try t.file(root, "Library/Application Support/com.apple.TCC", 10 * mb, 100);
    try t.file(root, "Library/Application Support/Zoom.us", 10 * mb, 100);
    try t.file(root, "Users/me/Library/Application Support/Removed App", 10 * mb, 100);

    const installed = [_]apps.App{ .{ .name = "google-chrome-stable" }, .{ .name = "zoom" } };
    var linux = try find(std.testing.allocator, root, &installed, .linux);
    defer linux.deinit(std.testing.allocator);
    var buf: [8][]const u8 = undefined;
    var found = names(linux, &buf);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings("oldtool", found[0]);

    var mac = try find(std.testing.allocator, root, &installed, .macos);
    defer mac.deinit(std.testing.allocator);
    found = names(mac, &buf);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings("Removed App", found[0]);
}

test "names compare by letters and digits only" {
    var a: [32]u8 = undefined;
    try std.testing.expectEqualStrings("battlenet", normalize(&a, "Battle.net"));
    try std.testing.expectEqualStrings("notepad", normalize(&a, "Notepad++"));
    try std.testing.expect(alike("zoomus", "Zoom"));
    try std.testing.expect(!alike("zoomus", "Zo"));
    try std.testing.expect(alike("mozilla", "Mozilla Firefox"));
    try std.testing.expect(isShared("Microsoft Edge"));
    try std.testing.expect(isShared("Common Files"));
    try std.testing.expect(!isShared("Adobe"));
}
