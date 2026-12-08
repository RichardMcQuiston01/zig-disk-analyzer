//! Cleanup suggestions from a finished scan, with no AI involved.
//!
//! A fixed list of rules names folders that are known to be safe to clear
//! (package-manager caches, temp folders), worth reviewing (Linux disks,
//! Downloads, node_modules), or best left alone (Windows' own stores). Each
//! rule matches the end of a folder's path, so it works whether the scan
//! started at `C:\` or deeper. A last check flags large folders where no
//! file has changed in years. A few suggestions free the system drive by
//! moving things to another drive rather than deleting them.
//!
//! Pure logic over the `Node` tree, so it is unit-testable. Call it only
//! while no scan is running: it reads `size` and `children` without the
//! scan lock.

const std = @import("std");
const model = @import("model.zig");

const Node = model.Node;

pub const Safety = enum {
    /// Programs rebuild or re-download it; nothing of yours is lost.
    safe,
    /// May hold something you want; look before deleting.
    review,
    /// Keep it, but it can live on another drive.
    relocate,
    /// Windows needs it; shown so nobody deletes it by hand.
    keep,

    pub fn label(self: Safety) [:0]const u8 {
        return switch (self) {
            .safe => "Safe to clear",
            .review => "Review first",
            .relocate => "Move to free space",
            .keep => "Leave alone",
        };
    }
};

/// Something the app can start for the user, shown as a button.
pub const Action = enum {
    /// Windows' Disk Cleanup (cleanmgr.exe).
    disk_cleanup,
    /// Settings > System > Storage.
    storage_settings,
    /// Empty the Recycle Bin on every drive; Windows asks to confirm.
    empty_recycle_bin,
    /// Performance Options (SystemPropertiesPerformance.exe), whose
    /// Advanced tab sets where the page file goes.
    performance_options,

    pub fn label(self: Action) [:0]const u8 {
        return switch (self) {
            .disk_cleanup => "Open Disk Cleanup",
            .storage_settings => "Open Storage Settings",
            .empty_recycle_bin => "Empty Recycle Bin",
            .performance_options => "Open Performance Options",
        };
    }
};

pub const Rule = struct {
    title: [:0]const u8,
    /// One or more path endings, each a list of names, matched against the
    /// last names of a folder's path, ignoring case. A name may end in `*`
    /// to match any name with that start.
    paths: []const []const []const u8,
    safety: Safety,
    /// What to do, in a sentence or two.
    how: [:0]const u8,
    /// A command that does it, for the Copy button; null when it's done by
    /// hand or in Windows Settings.
    command: ?[:0]const u8 = null,
    /// A Windows tool that does it, for a button.
    action: ?Action = null,
    /// Combine every match into one suggestion (for folders found in many
    /// places, such as node_modules).
    grouped: bool = false,
    /// Ignore matches smaller than this (for a grouped rule, the total).
    min_bytes: u64 = default_min_bytes,
    /// Match only on drive C:, for advice about freeing the system drive.
    system_drive: bool = false,
    /// Match only a folder with a child whose name fits this pattern
    /// (see `nameMatches`).
    needs_child: ?[]const u8 = null,
};

pub const default_min_bytes: u64 = 100 * 1024 * 1024;
/// Lower bar for things Windows' own tools clear in one click.
const quick_min_bytes: u64 = 20 * 1024 * 1024;
const gb: u64 = 1024 * 1024 * 1024;

/// Folders this large where nothing has changed in this long are flagged.
pub const stale_min_bytes: u64 = gb;
pub const stale_seconds: i64 = 2 * 365 * 24 * 60 * 60;

pub const stale_rule = Rule{
    .title = "Not changed in over two years",
    .paths = &.{},
    .safety = .review,
    .how = "No file inside has changed in two years. If it belongs to an app or project you no longer use, uninstall the app or move the folder to another drive.",
};

/// Shown when Windows' page file on the scanned drive is large and the PC
/// has another SSD; see `Options.other_ssd`.
pub const page_file_rule = Rule{
    .title = "Page file on another SSD",
    .paths = &.{},
    .safety = .relocate,
    .how = "Windows keeps its page file here. With another SSD, it can go there instead: in Performance Options, open the Advanced tab and click Change under Virtual memory. Untick Automatically manage, pick the other SSD and choose System managed size, then pick this drive and set a small custom size (1024 MB keeps room for crash reports). Click Set, then restart.",
    .action = .performance_options,
};
const page_file_min_bytes: u64 = gb;

pub const rules = [_]Rule{
    // --- safe: caches and temporary files --------------------------------
    .{
        .title = "npm cache",
        .paths = &.{ &.{ "AppData", "Local", "npm-cache" }, &.{ "AppData", "Roaming", "npm-cache" } },
        .safety = .safe,
        .how = "Downloaded npm packages. npm fetches them again when needed.",
        .command = "npm cache clean --force",
    },
    .{
        .title = "Yarn cache",
        .paths = &.{&.{ "AppData", "Local", "Yarn", "Cache" }},
        .safety = .safe,
        .how = "Downloaded Yarn packages. Yarn fetches them again when needed.",
        .command = "yarn cache clean",
    },
    .{
        .title = "pnpm store",
        .paths = &.{&.{ "AppData", "Local", "pnpm", "store" }},
        .safety = .safe,
        .how = "Removes packages no project uses any more. If pnpm no longer runs, delete this folder instead.",
        .command = "pnpm store prune",
    },
    .{
        .title = "Bun cache",
        .paths = &.{&.{ ".bun", "install", "cache" }},
        .safety = .safe,
        // No command: `bun pm cache rm` stops with "No package.json was
        // found" when run outside a project, as it is from the home folder.
        .how = "Downloaded Bun packages. Delete this folder; Bun fetches packages again when needed.",
    },
    .{
        .title = "pip cache",
        .paths = &.{&.{ "AppData", "Local", "pip", "cache" }},
        .safety = .safe,
        .how = "Downloaded Python packages. pip fetches them again when needed.",
        .command = "pip cache purge",
    },
    .{
        .title = "uv cache",
        .paths = &.{&.{ "AppData", "Local", "uv", "cache" }},
        .safety = .safe,
        .how = "Downloaded Python packages. uv fetches them again when needed.",
        .command = "uv cache clean",
    },
    .{
        .title = "NuGet packages",
        .paths = &.{&.{ ".nuget", "packages" }},
        .safety = .safe,
        .how = "Downloaded .NET packages. They are restored on the next build.",
        .command = "dotnet nuget locals all --clear",
    },
    .{
        .title = "Go module cache",
        .paths = &.{&.{ "go", "pkg", "mod" }},
        .safety = .safe,
        .how = "Downloaded Go modules. Go fetches them again when needed.",
        .command = "go clean -modcache",
    },
    .{
        .title = "Gradle cache",
        .paths = &.{&.{ ".gradle", "caches" }},
        .safety = .safe,
        .how = "Downloaded Gradle dependencies. Close Android Studio and other Gradle tools, then delete this folder.",
    },
    .{
        .title = "Cargo registry",
        .paths = &.{&.{ ".cargo", "registry" }},
        .safety = .safe,
        .how = "Downloaded Rust crates. Delete this folder; Cargo fetches crates again on the next build.",
    },
    .{
        .title = "Temporary files",
        .paths = &.{&.{ "AppData", "Local", "Temp" }},
        .safety = .safe,
        .how = "Files apps left behind. In Disk Cleanup, tick Temporary files. Files in use are skipped.",
        .action = .disk_cleanup,
        .min_bytes = quick_min_bytes,
    },
    .{
        .title = "Windows temporary files",
        .paths = &.{&.{ "Windows", "Temp" }},
        .safety = .safe,
        .how = "In Disk Cleanup, click Clean up system files, then tick Temporary files.",
        .action = .disk_cleanup,
        .min_bytes = quick_min_bytes,
    },
    .{
        .title = "Temporary Internet Files",
        .paths = &.{
            &.{ "Microsoft", "Windows", "INetCache" },
            &.{ "Microsoft", "Windows", "Temporary Internet Files" },
        },
        .safety = .safe,
        .how = "Web pages and images saved by Windows and older browsers. In Disk Cleanup, tick Temporary Internet Files.",
        .action = .disk_cleanup,
        .min_bytes = quick_min_bytes,
    },
    .{
        .title = "Browser caches",
        .paths = &.{
            // Chrome, Edge, Brave, Opera and other Chromium browsers.
            &.{ "User Data", "*", "Cache" },
            &.{ "User Data", "*", "Code Cache" },
            &.{ "User Data", "*", "GPUCache" },
            &.{ "User Data", "*", "Service Worker", "CacheStorage" },
            // Firefox.
            &.{ "Firefox", "Profiles", "*", "cache2" },
        },
        .safety = .safe,
        .how = "Saved copies of web pages. In each browser, clear browsing data and tick only Cached images and files; sign-ins and history stay. It fills up again as you browse.",
        .grouped = true,
    },
    .{
        .title = "Thumbnail cache",
        .paths = &.{&.{ "Microsoft", "Windows", "Explorer" }},
        .safety = .safe,
        .how = "Picture previews File Explorer saves. In Disk Cleanup, tick Thumbnails. Explorer remakes them as you browse.",
        .action = .disk_cleanup,
    },
    .{
        .title = "DirectX shader cache",
        .paths = &.{&.{ "AppData", "Local", "D3DSCache" }},
        .safety = .safe,
        .how = "Compiled graphics for games. In Disk Cleanup, tick DirectX Shader Cache. Games rebuild it, so the first launch may be slower.",
        .action = .disk_cleanup,
    },
    .{
        .title = "Windows error reports",
        .paths = &.{&.{ "Microsoft", "Windows", "WER" }},
        .safety = .safe,
        .how = "Reports about crashes. In Disk Cleanup, click Clean up system files, then tick the error report items.",
        .action = .disk_cleanup,
        .min_bytes = quick_min_bytes,
    },
    .{
        .title = "System crash dumps",
        .paths = &.{ &.{ "Windows", "Minidump" }, &.{ "Windows", "LiveKernelReports" } },
        .safety = .safe,
        .how = "Memory dumps from system crashes. In Disk Cleanup, click Clean up system files, then tick System error memory dump files.",
        .action = .disk_cleanup,
    },
    .{
        .title = "Crash dumps",
        .paths = &.{&.{ "AppData", "Local", "CrashDumps" }},
        .safety = .safe,
        .how = "Memory dumps from programs that crashed. Delete the files inside.",
    },
    .{
        .title = "Leftover app installers",
        .paths = &.{&.{ "AppData", "Local", "SquirrelTemp" }},
        .safety = .safe,
        .how = "Installer files left by apps that update themselves. Delete the folder.",
    },
    .{
        .title = "Recycle Bin",
        .paths = &.{&.{"$Recycle.Bin"}},
        .safety = .safe,
        .how = "Files you deleted are still taking space here. Empty it once you're sure you don't need them back; Windows asks to confirm.",
        .action = .empty_recycle_bin,
        .min_bytes = quick_min_bytes,
    },
    .{
        .title = "Windows Update downloads",
        .paths = &.{&.{ "Windows", "SoftwareDistribution", "Download" }},
        .safety = .safe,
        .how = "Updates already installed. In Disk Cleanup, click Clean up system files, then tick Windows Update Cleanup.",
        .action = .disk_cleanup,
    },
    .{
        .title = "Previous Windows installation",
        .paths = &.{&.{"Windows.old"}},
        .safety = .safe,
        .how = "In Storage settings, open Temporary files and tick Previous Windows installation(s). You can't go back to the old version afterwards.",
        .action = .storage_settings,
    },
    .{
        .title = "Delivery Optimization files",
        .paths = &.{&.{ "Microsoft", "Windows", "DeliveryOptimization" }},
        .safety = .safe,
        .how = "Update pieces shared with other PCs. In Disk Cleanup, tick Delivery Optimization Files.",
        .action = .disk_cleanup,
    },
    .{
        .title = "VS Code extension downloads",
        .paths = &.{&.{ "AppData", "Roaming", "Code", "CachedExtensionVSIXs" }},
        .safety = .safe,
        .how = "Copies of extension installers. Close VS Code and delete the folder.",
    },
    .{
        .title = "Arduino download cache",
        .paths = &.{&.{ "AppData", "Local", "Arduino15", "staging" }},
        .safety = .safe,
        .how = "Downloaded board and library installers. Delete the folder; the Arduino IDE downloads them again if needed.",
    },
    .{
        .title = "Epic Games Vault cache",
        .paths = &.{&.{ "EpicGamesLauncher", "VaultCache" }},
        .safety = .safe,
        .how = "Downloaded Unreal Engine assets. Remove them from the launcher's Vault, or delete the folder.",
    },

    // --- review: may hold something you want -------------------------------
    .{
        .title = "node_modules folders",
        .paths = &.{&.{"node_modules"}},
        .safety = .review,
        .how = "Packages installed in JavaScript projects. Delete node_modules in projects you're not working on; npm install brings it back.",
        .grouped = true,
    },
    .{
        .title = "Linux (WSL) disk",
        .paths = &.{&.{ "Packages", "CanonicalGroupLimited*", "LocalState" }},
        .safety = .review,
        .how = "An Ubuntu install under WSL. Remove one you don't use with wsl --unregister <name>, which deletes its files, or move it with wsl --export and wsl --import.",
        .command = "wsl --list --verbose",
    },
    .{
        .title = "Docker disk",
        .paths = &.{&.{ "AppData", "Local", "Docker", "wsl" }},
        .safety = .review,
        .how = "Docker's images, containers and volumes. Removes stopped containers and unused images.",
        .command = "docker system prune",
    },
    .{
        .title = "Node versions (nvm)",
        .paths = &.{&.{ "AppData", "Roaming", "nvm" }},
        .safety = .review,
        .how = "Every Node version you've installed. List them, then nvm uninstall <version> for the ones you don't use.",
        .command = "nvm list",
    },
    .{
        .title = "Downloads",
        .paths = &.{&.{ "Users", "*", "Downloads" }},
        .safety = .review,
        .how = "Sort by date or size and delete what you no longer need.",
    },

    // --- relocate: keep, but on another drive ---------------------------------
    .{
        .title = "Adobe Creative Cloud apps",
        .paths = &.{&.{ "Program Files", "Adobe" }},
        .safety = .relocate,
        .how = "Creative Cloud installs its apps on C: unless told otherwise. In the Creative Cloud app, open Preferences > Apps and change Installation location to another drive. Apps already installed stay here: uninstall each one, choosing to keep its preferences, then install it again to put it on the new drive.",
        .min_bytes = 2 * gb,
        .system_drive = true,
        .needs_child = "Adobe *",
    },

    // --- keep: Windows needs these -----------------------------------------
    .{
        .title = "Windows Installer store",
        .paths = &.{&.{ "Windows", "Installer" }},
        .safety = .keep,
        .how = "Windows needs these to update and uninstall programs. Deleting them by hand breaks that.",
        .min_bytes = gb,
    },
    .{
        .title = "Windows component store",
        .paths = &.{&.{ "Windows", "WinSxS" }},
        .safety = .keep,
        .how = "Don't delete by hand. Disk Cleanup > Clean up system files > Windows Update Cleanup trims it safely.",
        .min_bytes = gb,
    },
};

pub const Finding = struct {
    rule: *const Rule,
    /// The matched folder; for a grouped rule, the largest one.
    node: *Node,
    /// Total size of every folder this suggestion covers.
    bytes: u64,
    /// How many folders it covers (more than 1 only for grouped rules).
    count: usize = 1,
    /// Latest change of any file inside, in Unix seconds (0 if unknown).
    newest: i64 = 0,
};

pub const Report = struct {
    findings: std.ArrayList(Finding) = .empty,

    pub fn deinit(self: *Report, gpa: std.mem.Allocator) void {
        self.findings.deinit(gpa);
    }

    /// Total of the suggestions marked safe to clear.
    pub fn safeBytes(self: Report) u64 {
        var total: u64 = 0;
        for (self.findings.items) |f| {
            if (f.rule.safety == .safe) total += f.bytes;
        }
        return total;
    }
};

/// What the tree alone can't tell.
pub const Options = struct {
    /// The PC has a fixed SSD other than the scanned drive (Windows).
    other_ssd: bool = false,
};

/// Walk the tree under `root` and collect suggestions, safest first, then
/// largest first. `now` is the current time in Unix seconds, for the stale
/// check.
pub fn analyze(gpa: std.mem.Allocator, root: *Node, now: i64, options: Options) !Report {
    var walker = Walker{ .gpa = gpa, .now = now };
    errdefer walker.report.deinit(gpa);
    defer walker.names.deinit(gpa);

    // The root's name is a whole path, such as `C:\Users\me`; split it so
    // rules can match against its parts too.
    var parts = std.mem.tokenizeAny(u8, root.name, "\\/");
    while (parts.next()) |part| try walker.names.append(gpa, part);
    _ = try walker.visit(root, true);

    // Grouped rules collect every match; drop a group whose total is small.
    var kept: usize = 0;
    for (walker.report.findings.items) |f| {
        if (f.bytes < f.rule.min_bytes) continue;
        walker.report.findings.items[kept] = f;
        kept += 1;
    }
    walker.report.findings.shrinkRetainingCapacity(kept);

    // The page file sits at the top of the drive, so only a scan of a whole
    // drive has it.
    if (options.other_ssd and isDriveRoot(root.name)) {
        for (root.children.items) |child| {
            if (child.is_dir or !std.ascii.eqlIgnoreCase(child.name, "pagefile.sys")) continue;
            if (child.size >= page_file_min_bytes) {
                try walker.report.findings.append(gpa, .{ .rule = &page_file_rule, .node = child, .bytes = child.size, .newest = child.modified });
            }
        }
    }

    std.mem.sort(Finding, walker.report.findings.items, {}, lessThan);
    return walker.report;
}

fn lessThan(_: void, a: Finding, b: Finding) bool {
    if (a.rule.safety != b.rule.safety) return @intFromEnum(a.rule.safety) < @intFromEnum(b.rule.safety);
    return a.bytes > b.bytes;
}

const Walker = struct {
    gpa: std.mem.Allocator,
    now: i64,
    report: Report = .{},
    /// Names from the top of the path down to the folder being visited.
    names: std.ArrayList([]const u8) = .empty,

    /// Returns the newest file time in `node`'s subtree. `is_root` keeps
    /// the scanned folder itself from being reported as a whole.
    fn visit(self: *Walker, node: *Node, is_root: bool) !i64 {
        if (!node.is_dir) return node.modified;

        if (!is_root) {
            if (matchRule(self.names.items, node)) |rule| {
                const newest = newestIn(node);
                if (rule.grouped or node.size >= rule.min_bytes) try self.add(rule, node, newest);
                // Don't look inside a match: nested matches would count the
                // same bytes twice.
                return newest;
            }
        }

        const findings_before = self.report.findings.items.len;
        var newest: i64 = 0;
        for (node.children.items) |child| {
            if (child.is_dir) try self.names.append(self.gpa, child.name);
            defer if (child.is_dir) {
                _ = self.names.pop();
            };
            newest = @max(newest, try self.visit(child, false));
        }

        // Stale check, after the children so the outermost stale folder
        // wins: if this folder qualifies, it replaces stale folders inside.
        if (!is_root and newest > 0 and self.now - newest > stale_seconds and
            node.size >= stale_min_bytes and !insideWindows(self.names.items))
        {
            const inside = self.report.findings.items[findings_before..];
            var only_stale = true;
            for (inside) |f| {
                if (f.rule != &stale_rule) only_stale = false;
            }
            // A folder holding a named suggestion is left to that suggestion.
            if (only_stale) {
                self.report.findings.shrinkRetainingCapacity(findings_before);
                try self.add(&stale_rule, node, newest);
            }
        }
        return newest;
    }

    fn add(self: *Walker, rule: *const Rule, node: *Node, newest: i64) !void {
        if (rule.grouped) {
            for (self.report.findings.items) |*f| {
                if (f.rule != rule) continue;
                f.bytes += node.size;
                f.count += 1;
                f.newest = @max(f.newest, newest);
                if (node.size > f.node.size) f.node = node;
                return;
            }
        }
        try self.report.findings.append(self.gpa, .{ .rule = rule, .node = node, .bytes = node.size, .newest = newest });
    }
};

/// The rule whose path ending matches `names` (the path of `node`), if any.
fn matchRule(names: []const []const u8, node: *const Node) ?*const Rule {
    for (&rules) |*rule| {
        if (rule.system_drive and (names.len == 0 or !std.ascii.eqlIgnoreCase(names[0], "C:"))) continue;
        if (rule.needs_child) |pattern| {
            if (!hasChild(node, pattern)) continue;
        }
        for (rule.paths) |ending| {
            if (endsWith(names, ending)) return rule;
        }
    }
    return null;
}

fn hasChild(node: *const Node, pattern: []const u8) bool {
    for (node.children.items) |child| {
        if (nameMatches(child.name, pattern)) return true;
    }
    return false;
}

/// `C:\` or `C:`, not a folder on it.
fn isDriveRoot(path: []const u8) bool {
    const trimmed = std.mem.trimEnd(u8, path, "\\/");
    return trimmed.len == 2 and trimmed[1] == ':';
}

fn endsWith(names: []const []const u8, ending: []const []const u8) bool {
    if (ending.len > names.len) return false;
    const tail = names[names.len - ending.len ..];
    for (tail, ending) |name, pattern| {
        if (!nameMatches(name, pattern)) return false;
    }
    return true;
}

/// Case-insensitive; a trailing `*` matches any rest of the name.
fn nameMatches(name: []const u8, pattern: []const u8) bool {
    if (pattern.len > 0 and pattern[pattern.len - 1] == '*') {
        const prefix = pattern[0 .. pattern.len - 1];
        return name.len >= prefix.len and std.ascii.eqlIgnoreCase(name[0..prefix.len], prefix);
    }
    return std.ascii.eqlIgnoreCase(name, pattern);
}

/// Old files under Windows, Program Files and the like are normal; only
/// flag stale folders elsewhere.
fn insideWindows(names: []const []const u8) bool {
    for (names) |name| {
        for ([_][]const u8{ "Windows", "Program Files", "Program Files (x86)", "ProgramData" }) |system| {
            if (std.ascii.eqlIgnoreCase(name, system)) return true;
        }
    }
    return false;
}

fn newestIn(node: *Node) i64 {
    if (!node.is_dir) return node.modified;
    var newest: i64 = 0;
    for (node.children.items) |child| newest = @max(newest, newestIn(child));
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

    fn dir(self: *TestTree, parent: ?*Node, name: []const u8) !*Node {
        const node = try self.arena.allocator().create(Node);
        node.* = .{ .name = name, .is_dir = true, .parent = parent };
        if (parent) |p| try p.children.append(self.arena.allocator(), node);
        return node;
    }

    /// A file, with its size added to every folder above it.
    fn file(self: *TestTree, parent: *Node, name: []const u8, size: u64, modified: i64) !void {
        const node = try self.arena.allocator().create(Node);
        node.* = .{ .name = name, .size = size, .modified = modified, .parent = parent };
        try parent.children.append(self.arena.allocator(), node);
        var up: ?*Node = parent;
        while (up) |p| : (up = p.parent) p.size += size;
    }
};

const mb: u64 = 1024 * 1024;
const now_for_tests: i64 = 1_800_000_000;
const recent = now_for_tests - 60;

test "finds package caches by path ending, ignoring case" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    const users = try t.dir(root, "Users");
    const me = try t.dir(users, "me");
    const local = try t.dir(try t.dir(me, "AppData"), "Local");
    try t.file(try t.dir(local, "NPM-Cache"), "blob", 300 * mb, recent);
    try t.file(try t.dir(try t.dir(try t.dir(me, ".bun"), "install"), "cache"), "blob", 200 * mb, recent);
    try t.file(try t.dir(local, "Tiny"), "blob", 500 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 2), report.findings.items.len);
    try std.testing.expectEqualStrings("npm cache", report.findings.items[0].rule.title);
    try std.testing.expectEqualStrings("Bun cache", report.findings.items[1].rule.title);
    try std.testing.expectEqual(500 * mb, report.safeBytes());
}

test "matches when the scan starts inside the user folder" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\Users\\me\\AppData");
    try t.file(try t.dir(try t.dir(root, "Local"), "Temp"), "x.tmp", 150 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), report.findings.items.len);
    try std.testing.expectEqualStrings("Temporary files", report.findings.items[0].rule.title);
}

test "small matches are skipped" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    try t.file(try t.dir(try t.dir(root, ".bun"), "install"), "x", 10 * mb, recent);
    const cache = try t.dir(try t.dir(try t.dir(root, ".bun2"), "install"), "cache");
    try t.file(cache, "x", 10 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), report.findings.items.len);
}

test "node_modules folders are combined, outermost only" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "D:\\code");
    const a = try t.dir(try t.dir(root, "app-a"), "node_modules");
    try t.file(a, "x", 80 * mb, recent);
    // A nested node_modules is already counted in its parent.
    try t.file(try t.dir(try t.dir(a, "pkg"), "node_modules"), "y", 40 * mb, recent);
    try t.file(try t.dir(try t.dir(root, "app-b"), "node_modules"), "z", 90 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), report.findings.items.len);
    const f = report.findings.items[0];
    try std.testing.expectEqual(@as(usize, 2), f.count);
    try std.testing.expectEqual(210 * mb, f.bytes);
    try std.testing.expectEqual(@as(u64, 120 * mb), f.node.size);
}

test "wildcard names match the WSL package folders" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    const pkgs = try t.dir(root, "Packages");
    try t.file(try t.dir(try t.dir(pkgs, "CanonicalGroupLimited.Ubuntu_79rhkp1fndgsc"), "LocalState"), "ext4.vhdx", 2 * gb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), report.findings.items.len);
    try std.testing.expectEqualStrings("Linux (WSL) disk", report.findings.items[0].rule.title);
    try std.testing.expectEqual(@as(u64, 0), report.safeBytes());
}

test "stale folders: outermost wins, system folders and named matches excluded" {
    var t = TestTree.init();
    defer t.deinit();
    const old = now_for_tests - 3 * 365 * 24 * 60 * 60;
    const root = try t.dir(null, "C:\\");
    const games = try t.dir(root, "OldGames");
    try t.file(try t.dir(games, "Game1"), "data", 2 * gb, old);
    try t.file(try t.dir(games, "Game2"), "data", 2 * gb, old);
    // Old but under Program Files: normal, not flagged.
    try t.file(try t.dir(try t.dir(root, "Program Files"), "Tool"), "bin", 2 * gb, old);
    // Old, but holds a named suggestion, which is shown instead.
    const proj = try t.dir(root, "Proj");
    try t.file(try t.dir(proj, "node_modules"), "x", 2 * gb, old);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    // Both are "review"; the larger (OldGames, 4 GB) comes first.
    try std.testing.expectEqual(@as(usize, 2), report.findings.items.len);
    try std.testing.expectEqual(&stale_rule, report.findings.items[0].rule);
    try std.testing.expectEqualStrings("OldGames", report.findings.items[0].node.name);
    try std.testing.expectEqualStrings("node_modules folders", report.findings.items[1].rule.title);
}

test "Windows tool items use a lower size bar, browser caches combine" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    try t.file(try t.dir(root, "$Recycle.Bin"), "deleted", 30 * mb, recent);
    const local = try t.dir(try t.dir(try t.dir(try t.dir(root, "Users"), "me"), "AppData"), "Local");
    const chrome_profile = try t.dir(try t.dir(try t.dir(try t.dir(local, "Google"), "Chrome"), "User Data"), "Default");
    try t.file(try t.dir(chrome_profile, "Cache"), "c", 60 * mb, recent);
    const brave_profile = try t.dir(try t.dir(try t.dir(local, "BraveSoftware"), "User Data"), "Profile 1");
    try t.file(try t.dir(try t.dir(brave_profile, "Service Worker"), "CacheStorage"), "c", 70 * mb, recent);
    try t.file(try t.dir(try t.dir(try t.dir(local, "Microsoft"), "Windows"), "INetCache"), "i", 25 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    const items = report.findings.items;
    try std.testing.expectEqual(@as(usize, 3), items.len);
    try std.testing.expectEqualStrings("Browser caches", items[0].rule.title);
    try std.testing.expectEqual(@as(usize, 2), items[0].count);
    try std.testing.expectEqualStrings("Recycle Bin", items[1].rule.title);
    try std.testing.expectEqual(Action.empty_recycle_bin, items[1].rule.action.?);
    try std.testing.expectEqualStrings("Temporary Internet Files", items[2].rule.title);
}

test "results put safe first, then by size" {
    var t = TestTree.init();
    defer t.deinit();
    const root = try t.dir(null, "C:\\");
    try t.file(try t.dir(try t.dir(root, "Windows"), "Installer"), "a.msi", 3 * gb, recent);
    const local = try t.dir(try t.dir(root, "AppData"), "Local");
    try t.file(try t.dir(local, "Temp"), "t", 200 * mb, recent);
    try t.file(try t.dir(try t.dir(local, "pip"), "cache"), "p", 900 * mb, recent);

    var report = try analyze(std.testing.allocator, root, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    const items = report.findings.items;
    try std.testing.expectEqual(@as(usize, 3), items.len);
    try std.testing.expectEqualStrings("pip cache", items[0].rule.title);
    try std.testing.expectEqualStrings("Temporary files", items[1].rule.title);
    try std.testing.expectEqual(Safety.keep, items[2].rule.safety);
}

test "Creative Cloud apps on C: are suggested for another drive" {
    var t = TestTree.init();
    defer t.deinit();
    const gib = 1024 * mb;
    const c = try t.dir(null, "C:\\");
    const adobe = try t.dir(try t.dir(c, "Program Files"), "Adobe");
    try t.file(try t.dir(adobe, "Adobe Photoshop 2025"), "app", 3 * gib, recent);

    var report = try analyze(std.testing.allocator, c, now_for_tests, .{});
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), report.findings.items.len);
    try std.testing.expectEqual(Safety.relocate, report.findings.items[0].rule.safety);

    // Only Acrobat, or on another drive: nothing to suggest.
    var t2 = TestTree.init();
    defer t2.deinit();
    const c2 = try t2.dir(null, "C:\\");
    try t2.file(try t2.dir(try t2.dir(try t2.dir(c2, "Program Files"), "Adobe"), "Acrobat DC"), "app", 3 * gib, recent);
    const d = try t2.dir(null, "D:\\");
    try t2.file(try t2.dir(try t2.dir(try t2.dir(d, "Program Files"), "Adobe"), "Adobe Illustrator 2025"), "app", 3 * gib, recent);
    for ([_]*Node{ c2, d }) |root| {
        var r = try analyze(std.testing.allocator, root, now_for_tests, .{});
        defer r.deinit(std.testing.allocator);
        try std.testing.expectEqual(@as(usize, 0), r.findings.items.len);
    }
}

test "a large page file is suggested only with another SSD, on a whole-drive scan" {
    var t = TestTree.init();
    defer t.deinit();
    const c = try t.dir(null, "C:\\");
    try t.file(c, "pagefile.sys", 8 * 1024 * mb, recent);

    var none = try analyze(std.testing.allocator, c, now_for_tests, .{});
    defer none.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), none.findings.items.len);

    var report = try analyze(std.testing.allocator, c, now_for_tests, .{ .other_ssd = true });
    defer report.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), report.findings.items.len);
    try std.testing.expectEqual(&page_file_rule, report.findings.items[0].rule);
    try std.testing.expectEqual(Action.performance_options, report.findings.items[0].rule.action.?);

    try std.testing.expect(isDriveRoot("C:\\") and isDriveRoot("d:") and !isDriveRoot("C:\\Users"));
}
