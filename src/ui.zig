//! Application UI: drive picker, list view, treemap view, settings dialog.
//!
//! The `App` owns the active scan and the navigation stack and renders one
//! frame at a time. While a scan runs, the tree keeps growing on the worker
//! thread; the UI reads it only through `Scan.snapshotChildren`, which returns
//! child pointers and their sizes captured together under the scan lock.
//!
//! All text goes through `Typography`, and every layout metric is scaled with
//! `s()`, so the font and text-size settings apply everywhere.

const std = @import("std");
const Io = std.Io;
const rl = @import("raylib.zig");
const model = @import("model.zig");
const treemap = @import("treemap.zig");
const scanner = @import("scanner.zig");
const drives = @import("drives.zig");
const format = @import("format.zig");
const settings_mod = @import("settings.zig");
const typography = @import("typography.zig");
const shell = @import("shell.zig");
const history_mod = @import("history.zig");
const system_theme = @import("system_theme.zig");
const exporter = @import("export.zig");
const layout = @import("layout.zig");
const icons = @import("icons.zig");
const advice = @import("advice.zig");
const palette_mod = @import("palette.zig");
const calendar = @import("calendar.zig");

const Node = model.Node;
const Rect = treemap.Rect;
const ChildSnapshot = scanner.ChildSnapshot;
const Settings = settings_mod.Settings;
const ThemeChoice = settings_mod.ThemeChoice;
const PaletteChoice = settings_mod.PaletteChoice;
const FontChoice = settings_mod.FontChoice;
const SizeChoice = settings_mod.SizeChoice;
const MinSizeChoice = settings_mod.MinSizeChoice;
const ButtonChoice = settings_mod.ButtonChoice;
const Icon = icons.Icon;
const Typography = typography.Typography;

// --- theme -------------------------------------------------------------------

/// Every color the app draws with, apart from the tile palette.
const Theme = struct {
    bg: rl.Color,
    panel: rl.Color,
    panel_alt: rl.Color,
    bar: rl.Color,
    text: rl.Color,
    text_dim: rl.Color,
    accent: rl.Color,
    /// Text on an `accent` background, such as the chosen segment.
    on_accent: rl.Color,
    border: rl.Color,
    /// File icons in the list.
    file: rl.Color,
    tooltip: rl.Color,
    overlay: rl.Color,
    danger: rl.Color,
    danger_hover: rl.Color,
    /// Text on a `danger` button.
    on_danger: rl.Color,
    error_text: rl.Color,
    success_text: rl.Color,
    warning_text: rl.Color,
    /// File tiles in the treemap.
    tile_file: rl.Color,
};

const dark_theme = Theme{
    .bg = toColor(palette_mod.dark_background),
    .panel = rl.rgb(31, 34, 40),
    .panel_alt = rl.rgb(37, 41, 48),
    .bar = rl.rgb(44, 48, 56),
    .text = rl.rgb(226, 229, 234),
    .text_dim = rl.rgb(150, 156, 166),
    .accent = rl.rgb(94, 164, 255),
    .on_accent = rl.rgb(24, 26, 31),
    .border = rl.rgb(54, 59, 68),
    .file = rl.rgb(96, 105, 119),
    .tooltip = rl.rgb(16, 18, 22),
    .overlay = rl.Color{ .r = 0, .g = 0, .b = 0, .a = 150 },
    .danger = rl.rgb(214, 69, 69),
    .danger_hover = rl.rgb(232, 92, 92),
    .on_danger = rl.rgb(226, 229, 234),
    .error_text = rl.rgb(255, 135, 135),
    .success_text = rl.rgb(129, 199, 132),
    .warning_text = rl.rgb(255, 202, 92),
    .tile_file = rl.rgb(96, 105, 119),
};

const light_theme = Theme{
    .bg = toColor(palette_mod.light_background),
    .panel = rl.rgb(255, 255, 255),
    .panel_alt = rl.rgb(234, 238, 244),
    .bar = rl.rgb(228, 231, 236),
    .text = rl.rgb(28, 31, 36),
    .text_dim = rl.rgb(88, 95, 106),
    .accent = rl.rgb(22, 104, 210),
    .on_accent = rl.rgb(255, 255, 255),
    .border = rl.rgb(204, 209, 217),
    .file = rl.rgb(128, 136, 148),
    .tooltip = rl.rgb(255, 255, 255),
    .overlay = rl.Color{ .r = 0, .g = 0, .b = 0, .a = 90 },
    .danger = rl.rgb(200, 48, 48),
    .danger_hover = rl.rgb(222, 66, 66),
    .on_danger = rl.rgb(255, 255, 255),
    .error_text = rl.rgb(190, 32, 32),
    .success_text = rl.rgb(36, 118, 50),
    .warning_text = rl.rgb(150, 92, 0),
    .tile_file = rl.rgb(178, 185, 196),
};

fn rgbOf(c: rl.Color) system_theme.Rgb {
    return .{ .r = c.r, .g = c.g, .b = c.b };
}

/// The colors in use, set from the Theme setting (and for System, from
/// Windows' app mode). Drawing is single-threaded, so a global is safe.
var theme: *const Theme = &dark_theme;

/// Directory tile colors. A tile's color comes from a hash of its name, so it
/// keeps its color while sizes (and therefore sort order) change mid-scan.
// Base sizes (at "Normal"); scaled at use sites.
const base_top_bar_h: f32 = 56;
const base_row_h: f32 = 26;
const base_list_header_h: f32 = 28;
const base_icon_w: f32 = 22;
const base_size_col_w: f32 = 110;
const base_pad: f32 = 10;

// Base text sizes.
const text_title: f32 = 34;
const text_heading: f32 = 22;
const text_subtitle: f32 = 18;
const text_body: f32 = 16;
const text_tile: f32 = 15;
const text_status: f32 = 14;
const text_small: f32 = 13;

const list_width_frac: f32 = 0.42;
const list_width_max: f32 = 560;

/// How often (seconds) the view re-reads the growing tree while scanning.
/// Re-sorting a large folder every frame would waste CPU the scan could use.
const live_refresh_interval: f64 = 0.25;

const base_footer_h: f32 = 30;
/// The banner starts this tall, with larger text, so it is noticed; then it
/// settles to `base_footer_h`.
const base_footer_tall_h: f32 = 68;
const footer_hold_seconds: f64 = 6;
const footer_shrink_seconds: f64 = 0.9;
const support_text = "Buy Me a Coffee at my Ko-Fi shop:";
const support_url = "https://ko-fi.com/mcqforyoudesign";
const about_text = "Developed by Richard McQuiston using Zig. Available on";
const about_link_label = "GitHub";
const repo_url = "https://github.com/RichardMcQuiston01/zig-disk-analyzer";

/// Sample text for the settings preview (includes accented and non-Latin
/// letters, which only render with a TTF font).
const preview_text = "The quick brown fox - Caf\u{00E9}, \u{00D1}and\u{00FA}, \u{041F}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442}  1.4 GB";

/// When false, the screen behind a modal ignores hover and clicks.
var input_enabled: bool = true;

fn clicked() bool {
    return input_enabled and rl.mousePressedLeft();
}

fn hovering(r: rl.Rectangle) bool {
    return input_enabled and rl.pointInRect(rl.mousePosition(), r);
}

fn wheel() f32 {
    return if (input_enabled) rl.mouseWheel() else 0;
}

fn rightClicked() bool {
    return input_enabled and rl.mousePressedRight();
}

const Mode = enum { picker, browsing };

/// Which (if any) layer is on top of the main screen and owns input.
const Overlay = enum { none, menu, confirm, deleting, settings, analysis };

/// The right-click menu: what was clicked and where to draw the menu.
const MenuState = struct {
    target: ChildSnapshot,
    x: f32,
    y: f32,
};

/// A pending "Move to Recycle Bin?" confirmation. Owns `path`.
const ConfirmState = struct {
    target: ChildSnapshot,
    path: []u8,
};

/// A Recycle Bin operation running on its own thread, so the window keeps
/// redrawing while Windows works (and shows its own progress or prompts).
const DeleteJob = struct {
    gpa: std.mem.Allocator,
    target: ChildSnapshot,
    path: []u8,
    owner: ?*anyopaque,
    thread: std.Thread = undefined,
    done: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    outcome: shell.RecycleOutcome = .unsupported,

    fn run(job: *DeleteJob) void {
        job.outcome = shell.moveToRecycleBin(job.gpa, job.path, job.owner);
        job.done.store(true, .release);
    }
};

const NoticeKind = enum { success, info, failure };

/// A two-line message shown at the bottom of the window for a few seconds.
const Notice = struct {
    kind: NoticeKind,
    title_buf: [256]u8 = undefined,
    title_len: usize = 0,
    detail_buf: [256]u8 = undefined,
    detail_len: usize = 0,
    until: f64,
};

pub const App = struct {
    gpa: std.mem.Allocator,
    io: Io,
    roots_arena: std.heap.ArenaAllocator,
    roots: []drives.Root,

    settings: Settings,
    /// When each drive was last scanned, saved with the settings.
    history: history_mod.History,
    /// The drive the running scan will mark as scanned once it finishes,
    /// or null for a scan that shouldn't count. Points into `roots_arena`.
    pending_history_key: ?[]const u8 = null,
    /// The local time zone's offset from UTC, for showing scan times.
    utc_offset: i64,
    /// Windows' app mode as last read, for the System theme.
    system_light: bool = false,
    /// When to read Windows' app mode again.
    next_system_check: f64 = 0,
    /// Whether the title bar was last set dark, or null before the first set.
    /// The theme the title bar was last colored for.
    title_bar_theme: ?*const Theme = null,
    typo: Typography,
    settings_open: bool = false,
    /// The icon button under the mouse this frame, if its name should pop up.
    button_tip: ?ButtonTip = null,
    /// When a web link was last clicked, for the "Opening browser" spinner.
    link_opened_at: ?f64 = null,
    /// The local date, for the Seasonal palette. Re-read every
    /// `date_check_seconds`, so it turns over at midnight.
    today: calendar.Date = .{ .year = 1970, .month = 1, .day = 1 },
    next_date_check: f64 = 0,

    scan: ?*scanner.Scan = null,
    mode: Mode = .picker,

    nav: std.ArrayList(*Node) = .empty,

    /// Sorted snapshot of the current folder's children and their sizes.
    view_cache: std.ArrayList(ChildSnapshot) = .empty,
    cache_owner: ?*Node = null,
    /// Size of the current folder, captured with `view_cache`.
    cache_parent_size: u64 = 0,
    /// True once the snapshot was taken after the scan stopped, so it is final.
    cache_is_final: bool = false,
    /// Files in the current folder left out of `view_cache` by the
    /// minimum-size filter.
    cache_hidden_files: usize = 0,
    last_refresh: f64 = 0,

    // Treemap scratch (rebuilt each frame).
    tm_entries: std.ArrayList(ChildSnapshot) = .empty,
    tm_sizes: std.ArrayList(u64) = .empty,
    tm_rects: std.ArrayList(Rect) = .empty,

    list_scroll: f32 = 0,

    menu: ?MenuState = null,
    /// Cleanup suggestions, while their dialog is open.
    analysis: ?AnalysisState = null,
    confirm: ?ConfirmState = null,
    delete_job: ?*DeleteJob = null,
    notice: ?Notice = null,

    /// Call after the window exists (fonts need a GL context).
    pub fn init(gpa: std.mem.Allocator, io: Io) !App {
        var roots_arena = std.heap.ArenaAllocator.init(gpa);
        errdefer roots_arena.deinit();
        const roots = try drives.enumerate(roots_arena.allocator(), io);
        const loaded = loadConfig();
        return .{
            .gpa = gpa,
            .io = io,
            .roots_arena = roots_arena,
            .roots = roots,
            .settings = loaded.settings,
            .history = loaded.history,
            .utc_offset = history_mod.localUtcOffset(),
            .typo = Typography.init(loaded.settings),
        };
    }

    /// Call before the window closes (fonts live in GPU memory).
    pub fn deinit(self: *App) void {
        // A Recycle Bin operation can't be interrupted; wait for it so it
        // doesn't outlive the data it points at.
        if (self.delete_job) |job| {
            job.thread.join();
            self.gpa.free(job.path);
            self.gpa.destroy(job);
            self.delete_job = null;
        }
        self.closeConfirm();
        self.closeAnalysis();
        if (self.scan) |active| active.deinit();
        self.typo.deinit();
        self.nav.deinit(self.gpa);
        self.view_cache.deinit(self.gpa);
        self.tm_entries.deinit(self.gpa);
        self.tm_sizes.deinit(self.gpa);
        self.tm_rects.deinit(self.gpa);
        self.roots_arena.deinit();
    }

    /// Scale a layout metric by the text-size setting.
    fn s(self: *const App, value: f32) f32 {
        return self.typo.s(value);
    }

    fn current(self: *App) ?*Node {
        if (self.nav.items.len == 0) return null;
        return self.nav.items[self.nav.items.len - 1];
    }

    fn startScan(self: *App, path: []const u8) !void {
        // `path` may point into the old scan's arena (e.g. a rescan passes the
        // old root's name), so copy it out before freeing that scan.
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        const n = @min(path.len, path_buf.len);
        @memcpy(path_buf[0..n], path[0..n]);
        const safe_path = path_buf[0..n];

        if (self.scan) |old| {
            old.deinit();
            self.scan = null;
        }
        // Drop references into the now-freed arena before any draw can read them.
        self.menu = null;
        self.closeConfirm();
        self.view_cache.clearRetainingCapacity();
        self.invalidateCache();

        const new_scan = try scanner.Scan.start(self.gpa, safe_path);
        self.scan = new_scan;
        self.pending_history_key = self.rootKey(safe_path);
        self.nav.clearRetainingCapacity();
        try self.nav.append(self.gpa, new_scan.root);
        self.list_scroll = 0;
        self.mode = .browsing;
    }

    /// The history key of the drive at `path`, or null if `path` isn't one
    /// of the drives on the picker.
    fn rootKey(self: *const App, path: []const u8) ?[]const u8 {
        for (self.roots) |root_entry| {
            if (std.ascii.eqlIgnoreCase(root_entry.path, path)) return root_entry.key;
        }
        return null;
    }

    /// Once a whole-drive scan finishes, remember when. A cancelled or
    /// failed scan doesn't count, and neither does a later Rescan Folder.
    fn recordFinishedScan(self: *App) void {
        const key = self.pending_history_key orelse return;
        const active = self.scan orelse {
            self.pending_history_key = null;
            return;
        };
        switch (active.phase()) {
            .idle, .scanning => return,
            .cancelled, .failed => {},
            .done => {
                self.history.set(key, Io.Timestamp.now(self.io, .real).toSeconds());
                self.saveConfig();
            },
        }
        self.pending_history_key = null;
    }

    fn saveConfig(self: *const App) void {
        saveConfigFile(self.settings, &self.history);
    }

    /// Scan the open folder again, keeping the rest of the tree. Much faster
    /// than `startScan` when only this folder changed.
    fn refreshFolder(self: *App) void {
        const active = self.scan orelse return;
        const node = self.current() orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "Refresh this folder once it finishes.", .{});
            return;
        }

        // The folder's old contents are about to be unlinked; drop everything
        // that points at them before any draw can read them.
        self.menu = null;
        self.closeConfirm();
        self.view_cache.clearRetainingCapacity();
        self.invalidateCache();
        self.list_scroll = 0;

        active.rescan(node) catch {
            self.notify(.failure, "Couldn't refresh this folder", .{}, "The system refused to start a worker thread.", .{});
        };
    }

    /// Write a JSON summary of the open folder next to the app and show it
    /// in the file manager, ready to hand to an AI assistant.
    fn exportFolder(self: *App) void {
        const active = self.scan orelse return;
        const node = self.current() orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "Export this folder once it finishes.", .{});
            return;
        }

        const folder_path = scanner.buildPathAlloc(self.gpa, node) catch {
            self.notify(.failure, "Couldn't export this folder", .{}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(folder_path);
        const now = Io.Timestamp.now(self.io, .real).toSeconds();

        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(self.gpa);
        exporter.writeJson(self.gpa, &text, node, folder_path, .{ .exported_at = now }) catch {
            self.notify(.failure, "Couldn't export this folder", .{}, "Out of memory.", .{});
            return;
        };
        // raylib's file writer wants NUL-terminated text.
        text.append(self.gpa, 0) catch {
            self.notify(.failure, "Couldn't export this folder", .{}, "Out of memory.", .{});
            return;
        };
        const text_z: [:0]u8 = text.items[0 .. text.items.len - 1 :0];

        var name_buf: [128]u8 = undefined;
        const file_name = exporter.fileName(&name_buf, folder_path, now);
        var path_buf: [1024]u8 = undefined;
        const out_path = printZ(&path_buf, "{s}{s}", .{ std.mem.span(rl.applicationDirectory()), file_name });

        if (file_name.len == 0 or out_path.len == 0 or !rl.saveFileText(out_path.ptr, text_z)) {
            self.notify(.failure, "Couldn't save the export", .{}, "The app's folder may not be writable.", .{});
            return;
        }

        var size_buf: [32]u8 = undefined;
        self.notify(
            .success,
            "Exported \"{s}\"",
            .{node.name},
            "{s} ({s}) is next to the app.",
            .{ file_name, format.bytes(&size_buf, text_z.len) },
        );
        // Best effort: the notice already says where the file is.
        shell.revealInFolder(self.gpa, out_path) catch {};
    }

    fn invalidateCache(self: *App) void {
        self.cache_owner = null;
        self.cache_parent_size = 0;
        self.cache_is_final = false;
        self.cache_hidden_files = 0;
    }

    fn navTo(self: *App, node: *Node) void {
        self.nav.append(self.gpa, node) catch return;
        self.invalidateCache();
        self.list_scroll = 0;
    }

    fn navToIndex(self: *App, index: usize) void {
        if (index + 1 >= self.nav.items.len) return;
        self.nav.shrinkRetainingCapacity(index + 1);
        self.invalidateCache();
        self.list_scroll = 0;
    }

    fn navUp(self: *App) void {
        if (self.nav.items.len > 1) {
            _ = self.nav.pop();
            self.invalidateCache();
            self.list_scroll = 0;
        }
    }

    /// Re-read the current folder from the (possibly still growing) tree.
    /// Immediately after navigation; then a few times per second while the
    /// scan runs; then once more after it stops; then never.
    fn refreshCache(self: *App) void {
        const node = self.current() orelse return;
        const active = self.scan orelse return;
        const scanning = active.isScanning();
        const now = rl.time();

        if (self.cache_owner == node) {
            if (self.cache_is_final) return;
            if (scanning and now - self.last_refresh < live_refresh_interval) return;
        }

        self.cache_parent_size = active.snapshotChildren(node, &self.view_cache, self.gpa) catch return;
        self.cache_hidden_files = hideSmallFiles(&self.view_cache, self.settings.min_size.bytes());
        std.mem.sort(ChildSnapshot, self.view_cache.items, {}, cmpSizeDesc);
        self.cache_owner = node;
        self.cache_is_final = !scanning;
        self.last_refresh = now;
    }

    pub fn frame(self: *App) void {
        // Checked every frame so dragging the window to a monitor with a
        // different scale takes effect at once.
        self.typo.setDisplayScale(rl.windowScaleDpi());
        self.updateTheme();

        rl.beginDrawing();
        rl.clearBackground(theme.bg);

        self.pollDeleteJob();
        self.recordFinishedScan();

        // An overlay that opens during this frame must not also react to the
        // click that opened it (e.g. read it as "clicked outside, close").
        // So each layer only takes input if it was already on top when the
        // frame started.
        const top_at_start = self.overlay();

        input_enabled = top_at_start == .none;
        self.button_tip = null;
        switch (self.mode) {
            .picker => self.drawPicker(),
            .browsing => self.drawBrowser(),
        }

        self.drawFooter();

        const top_now = self.overlay();
        input_enabled = top_now == top_at_start;
        switch (top_now) {
            .none => {},
            .menu => self.drawMenu(),
            .confirm => self.drawConfirm(),
            .deleting => self.drawDeleting(),
            .settings => self.drawSettings(),
            .analysis => self.drawAnalysis(),
        }
        input_enabled = true;

        // Last, so a tooltip shows above any dialog its button is in.
        self.drawButtonTip();
        self.drawLinkSpinner();
        self.drawNotice();
        rl.endDrawing();
    }

    /// 1 while the banner is fully tall just after launch, easing to 0.
    fn footerExpansion() f32 {
        return layout.bannerExpansion(rl.time(), footer_hold_seconds, footer_shrink_seconds);
    }

    /// Height of the support banner along the bottom of the window. The
    /// screens above it use this too, so they resize as it settles.
    fn footerHeight(self: *const App) f32 {
        const extra = (base_footer_tall_h - base_footer_h) * footerExpansion();
        return @round(self.s(base_footer_h + extra));
    }

    /// The support banner: a line of text and a link that opens in the
    /// browser. Drawn under any open dialog, so it dims and stops reacting
    /// to clicks along with the rest of the screen.
    fn drawFooter(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const h = self.footerHeight();
        const top = sh - h;

        rl.drawRectangle(0, @intFromFloat(top), @intFromFloat(sw), @intFromFloat(@ceil(h)), theme.panel);
        rl.drawLine(.{ .x = 0, .y = top }, .{ .x = sw, .y = top }, 1, theme.border);

        // Two text sizes only, swapped halfway through the shrink. Sliding
        // the size smoothly would rasterize the font at every step.
        const expanded = footerExpansion() > 0.5;
        const size: f32 = if (expanded) text_heading else text_status;

        const gap = self.s(if (expanded) 12 else 8);
        const text_w = self.typo.measure(support_text, size);
        const url_w = self.typo.measure(support_url, size);
        // In a very narrow window, drop the sentence and keep the link.
        const show_text = text_w + gap + url_w <= sw - self.s(base_pad) * 2;
        const total_w = if (show_text) text_w + gap + url_w else url_w;
        var x = @round((sw - total_w) / 2);

        if (show_text) {
            self.typo.drawCentered(support_text, x, top, h, size, if (expanded) theme.text else theme.text_dim);
            x += text_w + gap;
        }

        const link = rl.Rectangle{ .x = x - self.s(4), .y = top, .width = url_w + self.s(8), .height = h };
        const hovered = hovering(link);
        self.typo.drawCentered(support_url, x, top, h, size, if (hovered) theme.text else theme.accent);
        if (hovered) {
            const underline_y = @round(top + (h + self.typo.pxF(size)) / 2 + self.s(1));
            rl.drawLine(.{ .x = x, .y = underline_y }, .{ .x = x + url_w, .y = underline_y }, 1, theme.text);
            if (clicked()) self.openLink(support_url);
        }
    }

    fn overlay(self: *const App) Overlay {
        if (self.delete_job != null) return .deleting;
        if (self.confirm != null) return .confirm;
        if (self.settings_open) return .settings;
        if (self.analysis != null) return .analysis;
        if (self.menu != null) return .menu;
        return .none;
    }

    /// How often to re-read Windows' app mode while the System theme is on.
    const system_check_seconds = 2.0;
    const date_check_seconds = 30.0;

    /// Pick the colors for this frame from the Theme setting, and keep the
    /// title bar matching.
    fn updateTheme(self: *App) void {
        const clock = rl.time();
        if (clock >= self.next_date_check) {
            // The offset changes with daylight saving time, so re-read it too.
            self.utc_offset = history_mod.localUtcOffset();
            self.today = calendar.localDate(Io.Timestamp.now(self.io, .real).toSeconds(), self.utc_offset);
            self.next_date_check = clock + date_check_seconds;
        }
        const light = switch (self.settings.theme) {
            .dark => false,
            .light => true,
            .system => blk: {
                const now = rl.time();
                if (now >= self.next_system_check) {
                    self.system_light = system_theme.appsUseLightTheme() orelse false;
                    self.next_system_check = now + system_check_seconds;
                }
                break :blk self.system_light;
            },
        };
        theme = if (light) &light_theme else &dark_theme;
        if (self.title_bar_theme != theme) {
            // Match the top bar, so the title bar and app read as one.
            system_theme.setTitleBar(rl.windowHandle(), !light, rgbOf(theme.panel), rgbOf(theme.text));
            self.title_bar_theme = theme;
        }
    }

    fn applySettings(self: *App, new: Settings) void {
        // Re-read Windows' app mode at once if System was just picked.
        if (new.theme != self.settings.theme) self.next_system_check = 0;
        self.typo.setFont(new.font);
        self.typo.setSize(new.size);
        // The filter changes which rows are shown, so re-read the folder.
        if (new.min_size != self.settings.min_size) {
            self.invalidateCache();
            self.list_scroll = 0;
        }
        self.settings = new;
        self.saveConfig();
    }

    // --- picker --------------------------------------------------------------

    fn drawPicker(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const margin = self.s(30);

        self.typo.draw("DiskMosaic", margin, self.s(36), text_title, theme.text);
        self.typo.draw("Choose a drive or volume to scan", margin, self.s(36) + self.typo.pxF(text_title) + self.s(10), text_subtitle, theme.text_dim);

        var right = sw - margin;
        if (self.toolButton(&right, self.s(36), .settings, "Settings", "Settings")) self.settings_open = true;

        // Cards grow when there are only a few drives and shrink when there
        // are many, so they use the window instead of sitting in a corner.
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const gap = self.s(16);
        const start_y = self.s(150);
        const grid = layout.cardGrid(
            self.roots.len,
            sw - margin * 2,
            sh - start_y - margin - self.footerHeight(),
            self.s(260),
            self.s(64),
            gap,
        );
        const cols = grid.cols;
        const btn_w = self.s(260) * grid.scale;
        const btn_h = self.s(64) * grid.scale;

        for (self.roots, 0..) |root_entry, i| {
            const cx = margin + @as(f32, @floatFromInt(i % cols)) * (btn_w + gap);
            const cy = start_y + @as(f32, @floatFromInt(i / cols)) * (btn_h + gap);
            const r = rl.Rectangle{ .x = cx, .y = cy, .width = btn_w, .height = btn_h };
            if (self.drawDriveButton(r, root_entry, grid.scale)) {
                self.startScan(root_entry.path) catch {};
            }
        }

        if (self.roots.len == 0) {
            self.typo.draw("No drives found.", margin, start_y, text_heading, theme.text_dim);
        }
    }

    /// `scale` is the card grid's size multiplier; text and padding follow it.
    fn drawDriveButton(self: *App, r: rl.Rectangle, root_entry: drives.Root, scale: f32) bool {
        const hovered = hovering(r);
        rl.drawRectangleRounded(r, 0.18, 8, if (hovered) theme.panel_alt else theme.panel);
        rl.drawRectangleLines(r, if (hovered) 2 else 1, if (hovered) theme.accent else theme.border);

        const label_size = 24 * scale;
        const hint_size = text_tile * scale;
        const pad_x = self.s(18) * scale;
        const pad_y = self.s(10) * scale;

        // "Scan" on the right, as an icon, text, or both, like the toolbar.
        const choice = self.settings.buttons;
        const cue_color = if (hovered) theme.accent else theme.text_dim;
        const icon_size = @round(28 * scale * self.typo.factor());
        const cue_text = "Scan";
        const cue_gap = self.s(8) * scale;
        var cue_w: f32 = 0;
        if (choice.showsIcon()) cue_w += icon_size;
        if (choice.showsText()) cue_w += self.typo.measure(cue_text, hint_size);
        if (choice == .both) cue_w += cue_gap;
        var cue_x = r.x + r.width - pad_x - cue_w;
        if (choice.showsIcon()) {
            self.drawIcon(.scan, cue_x, @round(r.y + (r.height - icon_size) / 2), icon_size, cue_color);
            cue_x += icon_size + cue_gap;
        }
        if (choice.showsText()) self.typo.drawCentered(cue_text, cue_x, r.y, r.height, hint_size, cue_color);

        const text_w = r.width - pad_x * 3 - cue_w;
        var buf: [256]u8 = undefined;
        const label = self.typo.fit(&buf, root_entry.label, text_w, label_size);
        self.typo.draw(label, r.x + pad_x, r.y + pad_y, label_size, theme.text);

        var when_buf: [40]u8 = undefined;
        const when: []const u8 = if (self.history.get(root_entry.key)) |time|
            history_mod.describe(&when_buf, time, Io.Timestamp.now(self.io, .real).toSeconds(), self.utc_offset)
        else
            "Never";
        var line_buf: [64]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, "Last scanned: {s}", .{when}) catch "";
        var fit_buf: [96]u8 = undefined;
        const fitted = self.typo.fit(&fit_buf, line, text_w, hint_size);
        self.typo.draw(fitted, r.x + pad_x, r.y + r.height - pad_y - self.typo.pxF(hint_size), hint_size, theme.text_dim);
        return hovered and clicked();
    }

    // --- browser -------------------------------------------------------------

    fn drawBrowser(self: *App) void {
        self.refreshCache();

        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const top_bar_h = self.s(base_top_bar_h);

        self.drawTopBar(sw);

        var list_w = sw * list_width_frac;
        if (list_w > list_width_max * self.typo.factor()) list_w = list_width_max * self.typo.factor();
        list_w = @min(list_w, sw * 0.6);

        const content_h = sh - top_bar_h - self.footerHeight();
        const list_area = rl.Rectangle{ .x = 0, .y = top_bar_h, .width = list_w, .height = content_h };
        const map_area = rl.Rectangle{ .x = list_w, .y = top_bar_h, .width = sw - list_w, .height = content_h };

        self.drawList(list_area);
        self.drawTreemap(map_area);
    }

    fn drawTopBar(self: *App, sw: f32) void {
        const top_bar_h = self.s(base_top_bar_h);
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(top_bar_h), theme.panel);
        rl.drawLine(.{ .x = 0, .y = top_bar_h }, .{ .x = sw, .y = top_bar_h }, 1, theme.border);

        // Right-aligned action buttons, vertically centered in the bar.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const btn_y = (top_bar_h - btn_h) / 2;
        var x = sw - self.s(base_pad);
        const change = self.toolButton(&x, btn_y, .drive, "Change Drive", "Change Drive");
        const rescan = self.toolButton(&x, btn_y, .rescan, "Rescan Drive", "Rescan Drive");
        const refresh = self.toolButton(&x, btn_y, .refresh, "Rescan Folder", "Rescan Folder (F5)") or (input_enabled and rl.keyPressed(rl.key_f5));
        const analyze_clicked = self.toolButton(&x, btn_y, .analyze, "Analyze", "Analyze Drive");
        const export_clicked = self.toolButton(&x, btn_y, .export_file, "Export", "Export Folder");
        const up = self.toolButton(&x, btn_y, .up, "Up", "Go Up");
        const open_settings = self.toolButton(&x, btn_y, .settings, "Settings", "Settings");

        if (open_settings) self.settings_open = true;
        if (change) {
            self.mode = .picker;
            return;
        }
        if (rescan) {
            if (self.nav.items.len > 0) {
                const path = self.nav.items[0].name;
                self.startScan(path) catch {};
            }
            return;
        }
        if (refresh) {
            self.refreshFolder();
        } else if (analyze_clicked) {
            self.openAnalysis();
        } else if (export_clicked) {
            self.exportFolder();
        } else if (up) {
            self.navUp();
        }

        self.drawBreadcrumb(self.s(base_pad), x - self.s(20));
    }

    /// A right-anchored button at height `y`, advancing `*right` leftward.
    /// Returns true when clicked.
    fn button(self: *App, right: *f32, y: f32, label: [*:0]const u8) bool {
        return self.styledButton(right, y, label, .normal);
    }

    const ButtonStyle = enum { normal, danger };

    fn styledButton(self: *App, right: *f32, y: f32, label: [*:0]const u8, style: ButtonStyle) bool {
        const h = self.typo.pxF(text_body) + self.s(16);
        const w = self.typo.measure(label, text_body) + self.s(24);
        const r = rl.Rectangle{ .x = right.* - w, .y = y, .width = w, .height = h };
        right.* = r.x - self.s(8);

        const hovered = hovering(r);
        switch (style) {
            .normal => {
                rl.drawRectangleRounded(r, 0.25, 6, if (hovered) theme.panel_alt else theme.bar);
                rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);
            },
            .danger => rl.drawRectangleRounded(r, 0.25, 6, if (hovered) theme.danger_hover else theme.danger),
        }
        const text_color = switch (style) {
            .normal => theme.text,
            .danger => theme.on_danger,
        };
        self.typo.drawCentered(label, r.x + self.s(12), r.y, r.height, text_body, text_color);
        return hovered and clicked();
    }

    const ButtonTip = struct { text: [*:0]const u8, anchor: rl.Rectangle };

    /// A toolbar button, right-anchored like `button`. Shows an icon, the
    /// label, or both, as chosen in Settings. With the icon alone, `tip`
    /// pops up under the button while the mouse is on it.
    fn toolButton(self: *App, right: *f32, y: f32, icon: Icon, label: [*:0]const u8, tip: [*:0]const u8) bool {
        const choice = self.settings.buttons;
        const h = self.typo.pxF(text_body) + self.s(16);
        const icon_size = @round(self.typo.pxF(text_body) + self.s(2));
        const pad = if (choice.showsText()) self.s(12) else (h - icon_size) / 2;
        const gap = self.s(8);

        var w = pad * 2;
        if (choice.showsIcon()) w += icon_size;
        if (choice.showsText()) w += self.typo.measure(label, text_body);
        if (choice == .both) w += gap;

        const r = rl.Rectangle{ .x = right.* - w, .y = y, .width = w, .height = h };
        right.* = r.x - self.s(8);

        const hovered = hovering(r);
        rl.drawRectangleRounded(r, 0.25, 6, if (hovered) theme.panel_alt else theme.bar);
        rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);

        var x = r.x + pad;
        if (choice.showsIcon()) {
            self.drawIcon(icon, x, @round(r.y + (h - icon_size) / 2), icon_size, theme.text);
            x += icon_size + gap;
        }
        if (choice.showsText()) self.typo.drawCentered(label, x, r.y, r.height, text_body, theme.text);

        if (hovered and choice == .icon) self.button_tip = .{ .text = tip, .anchor = r };
        return hovered and clicked();
    }

    /// A button that starts a Windows tool. Disk Cleanup has an icon and
    /// follows the Button type setting; the others always show their name.
    fn actionButton(self: *App, right: *f32, y: f32, tool: advice.Action) bool {
        return switch (tool) {
            .disk_cleanup => self.toolButton(right, y, .disk_cleanup, tool.label(), tool.label()),
            .storage_settings, .empty_recycle_bin => self.button(right, y, tool.label()),
        };
    }

    /// Draw `icon` in a `size` pixel square whose top-left corner is (x, y).
    fn drawIcon(self: *App, icon: Icon, x: f32, y: f32, size: f32, color: rl.Color) void {
        const thick = @max(1.5, @round(self.s(2)));
        for (icon.shapes()) |shape| {
            switch (shape) {
                .line => |l| drawIconLine(l, x, y, size, thick, color),
                .head => |h| for (icons.headLines(h)) |l| drawIconLine(l, x, y, size, thick, color),
                .dot => |d| rl.drawCircle(.{ .x = x + d.cx * size, .y = y + d.cy * size }, d.radius * size, color),
                .arc => |a| rl.drawArc(.{ .x = x + a.cx * size, .y = y + a.cy * size }, a.radius * size, a.start, a.end, thick, color),
            }
        }
    }

    fn drawIconLine(l: icons.Line, x: f32, y: f32, size: f32, thick: f32, color: rl.Color) void {
        rl.drawLine(
            .{ .x = x + l.x1 * size, .y = y + l.y1 * size },
            .{ .x = x + l.x2 * size, .y = y + l.y2 * size },
            thick,
            color,
        );
    }

    /// The name of the icon button under the mouse, in a small box below it.
    /// Drawn after everything else in the main view so nothing covers it.
    fn drawButtonTip(self: *App) void {
        const tip = self.button_tip orelse return;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const pad_x = self.s(10);
        const pad_y = self.s(6);
        const w = self.typo.measure(tip.text, text_status) + pad_x * 2;
        const h = self.typo.pxF(text_status) + pad_y * 2;
        // Centered under the button, kept inside the window.
        var x = tip.anchor.x + (tip.anchor.width - w) / 2;
        x = @max(self.s(4), @min(x, sw - w - self.s(4)));
        // Below the button, or above it if that would leave the window.
        const sh: f32 = @floatFromInt(rl.screenHeight());
        var y = tip.anchor.y + tip.anchor.height + self.s(6);
        if (y + h > sh - self.s(4)) y = tip.anchor.y - h - self.s(6);
        const r = rl.Rectangle{ .x = @round(x), .y = @round(y), .width = w, .height = h };
        rl.drawRectangleRec(r, theme.tooltip);
        rl.drawRectangleLines(r, 1, theme.border);
        self.typo.drawCentered(tip.text, r.x + pad_x, r.y, r.height, text_status, theme.text);
    }

    fn drawBreadcrumb(self: *App, left: f32, right_limit: f32) void {
        var x = left;
        const crumb_h = self.typo.pxF(text_body) + self.s(6);
        const y = self.s(6);
        var buf: [256]u8 = undefined;

        for (self.nav.items, 0..) |node, i| {
            const remaining = right_limit - x;
            if (remaining < self.s(40)) break;
            const label = self.typo.fit(&buf, node.name, remaining, text_body);
            const w = self.typo.measure(label, text_body);
            const r = rl.Rectangle{ .x = x, .y = y, .width = w + self.s(8), .height = crumb_h };
            const is_last = i == self.nav.items.len - 1;
            self.typo.drawCentered(label, x + self.s(4), y, crumb_h, text_body, if (is_last) theme.text else theme.accent);
            if (!is_last and hovering(r) and clicked()) self.navToIndex(i);
            x += w + self.s(8);
            if (!is_last) {
                self.typo.drawCentered(">", x + self.s(2), y, crumb_h, text_body, theme.text_dim);
                x += self.typo.measure(">", text_body) + self.s(8);
            }
        }

        // Progress / summary under the breadcrumb.
        var pbuf: [224]u8 = undefined;
        const line = self.statusLine(&pbuf);
        self.typo.draw(line, left + self.s(4), y + crumb_h + self.s(2), text_status, theme.text_dim);
    }

    fn statusLine(self: *App, buf: []u8) [:0]const u8 {
        const active = self.scan orelse return toZ(buf, "");
        var size_buf: [32]u8 = undefined;
        const size_str = format.bytes(&size_buf, active.rootSize());
        // Say so when the filter is hiding files here, so the rows not adding
        // up to the folder's size isn't a surprise.
        var hidden_buf: [64]u8 = undefined;
        const hidden: []const u8 = if (self.cache_hidden_files == 0) "" else std.fmt.bufPrint(
            &hidden_buf,
            "  |  {d} under {s} hidden here",
            .{ self.cache_hidden_files, self.settings.min_size.label() },
        ) catch "";
        return switch (active.phase()) {
            .scanning => printZ(buf, "Scanning...   {d} items  |  {s}{s}", .{ active.itemsScanned(), size_str, hidden }),
            .done => printZ(buf, "Done   {d} items  |  {s} total{s}", .{ active.itemsScanned(), size_str, hidden }),
            .cancelled => toZ(buf, "Scan cancelled"),
            .failed => toZ(buf, if (active.isPartial()) "Could not open this folder" else "Could not open this drive"),
            .idle => toZ(buf, ""),
        };
    }

    // --- list view -----------------------------------------------------------

    fn drawList(self: *App, area: rl.Rectangle) void {
        const pad = self.s(base_pad);
        const row_h = self.s(base_row_h);
        const header_h = self.s(base_list_header_h);
        const icon_w = self.s(base_icon_w);
        const size_col_w = self.s(base_size_col_w);

        rl.drawRectangleRec(area, theme.panel);
        rl.drawLine(
            .{ .x = area.x + area.width, .y = area.y },
            .{ .x = area.x + area.width, .y = area.y + area.height },
            1,
            theme.border,
        );

        const right_edge = area.x + area.width - pad;
        self.typo.drawCentered("NAME", area.x + pad + icon_w, area.y, header_h, text_small, theme.text_dim);
        self.typo.drawCentered("SIZE", right_edge - self.typo.measure("SIZE", text_small), area.y, header_h, text_small, theme.text_dim);

        const list_top = area.y + header_h;
        const view_h = area.height - header_h;
        const entries = self.view_cache.items;

        // Scrolling.
        const content_h = @as(f32, @floatFromInt(entries.len)) * row_h;
        const max_scroll = @max(0, content_h - view_h);
        if (hovering(area)) self.list_scroll -= wheel() * row_h * 3;
        self.list_scroll = std.math.clamp(self.list_scroll, 0, max_scroll);

        rl.beginScissor(
            @intFromFloat(area.x),
            @intFromFloat(list_top),
            @intFromFloat(area.width),
            @intFromFloat(@max(0, view_h)),
        );
        defer rl.endScissor();

        const mouse = rl.mousePosition();
        const name_x = area.x + pad + icon_w;
        const name_max_w = right_edge - size_col_w - name_x;
        var to_open: ?*Node = null;

        for (entries, 0..) |entry, i| {
            const ry = list_top - self.list_scroll + @as(f32, @floatFromInt(i)) * row_h;
            if (ry + row_h < list_top or ry > area.y + area.height) continue;
            const node = entry.node;

            const row = rl.Rectangle{ .x = area.x, .y = ry, .width = area.width, .height = row_h };
            const hovered = hovering(row) and mouse.y >= list_top;
            if (hovered) {
                rl.drawRectangleRec(row, theme.panel_alt);
                if (node.is_dir and clicked()) to_open = node;
                if (rightClicked()) self.openMenu(entry);
            } else if (i % 2 == 1) {
                rl.drawRectangleRec(row, theme.panel_alt);
            }

            // Proportional bar under the name.
            const frac = model.fractionOf(entry.size, self.cache_parent_size);
            const bar_w: f32 = @floatCast(frac * @max(0, name_max_w));
            rl.drawRectangleRec(
                .{ .x = name_x, .y = ry + row_h - self.s(4), .width = bar_w, .height = @max(1, self.s(2)) },
                if (node.is_dir) theme.accent else theme.file,
            );

            const icon_y = ry + (row_h - self.s(14)) / 2;
            if (node.is_dir) self.drawFolderIcon(area.x + pad, icon_y) else self.drawFileIcon(area.x + pad, icon_y);

            var name_buf: [512]u8 = undefined;
            const name = self.typo.fit(&name_buf, node.name, name_max_w, text_body);
            self.typo.drawCentered(name, name_x, ry, row_h, text_body, if (node.is_dir) theme.text else theme.text_dim);

            var size_buf: [32]u8 = undefined;
            const size_str = format.bytesZ(&size_buf, entry.size);
            const size_w = self.typo.measure(size_str, text_body);
            self.typo.drawCentered(size_str, right_edge - size_w, ry, row_h, text_body, theme.text);
        }

        if (entries.len == 0) {
            const scanning = if (self.scan) |active| active.isScanning() else false;
            const msg: [*:0]const u8 = if (scanning)
                "Scanning..."
            else if (self.cache_hidden_files > 0)
                "(only small files - hidden by the filter)"
            else
                "(empty)";
            self.typo.draw(msg, area.x + pad, list_top + pad, text_body, theme.text_dim);
        }

        // Navigate after the loop so the snapshot isn't swapped mid-iteration.
        if (to_open) |node| self.navTo(node);
    }

    // --- treemap view --------------------------------------------------------

    fn drawTreemap(self: *App, area: rl.Rectangle) void {
        const pad = self.s(base_pad);
        const inner = rl.Rectangle{
            .x = area.x + pad,
            .y = area.y + pad,
            .width = area.width - pad * 2,
            .height = area.height - pad * 2,
        };

        // Positive-size children only (the cache is sorted desc, zeros trail).
        self.tm_entries.clearRetainingCapacity();
        self.tm_sizes.clearRetainingCapacity();
        for (self.view_cache.items) |entry| {
            if (entry.size == 0) continue;
            self.tm_entries.append(self.gpa, entry) catch break;
            self.tm_sizes.append(self.gpa, entry.size) catch break;
        }
        self.tm_rects.resize(self.gpa, self.tm_sizes.items.len) catch return;

        if (self.tm_sizes.items.len == 0) {
            const scanning = if (self.scan) |active| active.isScanning() else false;
            const msg: [*:0]const u8 = if (scanning) "Waiting for data..." else "No data to display";
            self.typo.draw(msg, inner.x, inner.y, text_body, theme.text_dim);
            return;
        }

        treemap.squarify(
            self.tm_sizes.items,
            .{ .x = inner.x, .y = inner.y, .w = inner.width, .h = inner.height },
            self.tm_rects.items,
        );

        const mouse = rl.mousePosition();
        var hovered: ?ChildSnapshot = null;
        var hovered_rect: rl.Rectangle = undefined;

        // A tile shows a label only if both lines fit.
        const label_pad = self.s(6);
        const name_h = self.typo.pxF(text_tile);
        const size_h = self.typo.pxF(text_small);
        const min_label_h = label_pad + name_h + self.s(3) + size_h + self.s(4);
        const min_label_w = self.s(60);
        const tiles = self.settings.tiles.palette(self.today);
        // High contrast widens the gap between tiles, so neighbors never blend.
        const border: f32 = if (tiles.high_contrast) 2 else 1;

        for (self.tm_entries.items, self.tm_rects.items) |entry, cell| {
            const r = rl.Rectangle{ .x = cell.x, .y = cell.y, .width = cell.w, .height = cell.h };
            if (r.width < 1 or r.height < 1) continue;
            const node = entry.node;

            const fill = if (node.is_dir)
                palette_mod.colorFor(tiles, node.name)
            else
                tiles.file orelse toRgb(theme.tile_file);
            const label = toColor(palette_mod.labelColor(fill));
            rl.drawRectangleRec(r, toColor(fill));
            if (tiles.high_contrast and !node.is_dir) drawHatch(r, self.s(8), rl.fade(label, 0.35));
            rl.drawRectangleLines(r, border, theme.bg);

            if (r.width > min_label_w and r.height > min_label_h) {
                var name_buf: [512]u8 = undefined;
                const name = self.typo.fit(&name_buf, node.name, r.width - label_pad * 2, text_tile);
                self.typo.draw(name, r.x + label_pad, r.y + label_pad, text_tile, label);
                var size_buf: [32]u8 = undefined;
                const size_str = format.bytesZ(&size_buf, entry.size);
                // High contrast keeps the size at full strength, for WCAG.
                const size_color = if (tiles.high_contrast) label else rl.fade(label, 0.75);
                self.typo.draw(size_str, r.x + label_pad, r.y + label_pad + name_h + self.s(3), text_small, size_color);
            }

            if (hovering(r)) {
                hovered = entry;
                hovered_rect = r;
            }
        }

        if (hovered) |entry| {
            rl.drawRectangleLines(hovered_rect, 2, theme.text);
            if (rightClicked()) {
                self.openMenu(entry);
            } else {
                self.drawTooltip(entry, mouse, area);
                if (entry.node.is_dir and clicked()) self.navTo(entry.node);
            }
        }
    }

    fn drawTooltip(self: *App, entry: ChildSnapshot, mouse: rl.Vector2, bounds: rl.Rectangle) void {
        var name_buf: [512]u8 = undefined;
        const name = self.typo.fit(&name_buf, entry.node.name, bounds.width * 0.8, text_tile);
        var size_buf: [32]u8 = undefined;
        const size_str = format.bytesZ(&size_buf, entry.size);

        const inner_pad = self.s(10);
        const line_gap = self.s(4);
        const tw = @max(self.typo.measure(name, text_tile), self.typo.measure(size_str, text_status)) + inner_pad * 2;
        const th = inner_pad * 2 + self.typo.pxF(text_tile) + line_gap + self.typo.pxF(text_status);
        var tx = mouse.x + self.s(16);
        var ty = mouse.y + self.s(16);
        if (tx + tw > bounds.x + bounds.width) tx = mouse.x - tw - self.s(8);
        if (ty + th > bounds.y + bounds.height) ty = mouse.y - th - self.s(8);

        const r = rl.Rectangle{ .x = tx, .y = ty, .width = tw, .height = th };
        rl.drawRectangleRec(r, theme.tooltip);
        rl.drawRectangleLines(r, 1, theme.border);
        self.typo.draw(name, tx + inner_pad, ty + inner_pad, text_tile, theme.text);
        self.typo.draw(size_str, tx + inner_pad, ty + inner_pad + self.typo.pxF(text_tile) + line_gap, text_status, theme.accent);
    }

    /// A small folder glyph: a tab on top of a body, in the accent color.
    fn drawFolderIcon(self: *App, x: f32, y: f32) void {
        rl.drawRectangleRec(.{ .x = x, .y = y, .width = self.s(7), .height = self.s(3) }, theme.accent);
        rl.drawRectangleRec(.{ .x = x, .y = y + self.s(2), .width = self.s(16), .height = self.s(11) }, theme.accent);
    }

    /// A small file glyph: an outlined page.
    fn drawFileIcon(self: *App, x: f32, y: f32) void {
        rl.drawRectangleLines(.{ .x = x + self.s(2), .y = y - self.s(1), .width = self.s(11), .height = self.s(15) }, 1, theme.file);
    }

    // --- right-click menu ----------------------------------------------------

    fn openMenu(self: *App, target: ChildSnapshot) void {
        const mouse = rl.mousePosition();
        self.menu = .{ .target = target, .x = mouse.x, .y = mouse.y };
    }

    const MenuAction = enum { open, copy_path, delete };

    fn drawMenu(self: *App) void {
        const m = self.menu orelse return;
        const node = m.target.node;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());

        const scanning = if (self.scan) |active| active.isScanning() else false;
        const can_delete = shell.recycleSupported() and !scanning;
        const open_label: [:0]const u8 = if (node.is_dir) "Open Folder" else "Open Containing Folder";
        const delete_label: [:0]const u8 = if (!shell.recycleSupported())
            "Delete (Windows only)"
        else if (scanning)
            "Delete (after the scan finishes)"
        else
            "Delete (to Recycle Bin)";

        const Item = struct { label: [:0]const u8, enabled: bool, action: MenuAction };
        const items = [_]Item{
            .{ .label = open_label, .enabled = true, .action = .open },
            .{ .label = "Copy Path", .enabled = true, .action = .copy_path },
            .{ .label = delete_label, .enabled = can_delete, .action = .delete },
        };

        const pad_x = self.s(12);
        const item_h = self.typo.pxF(text_body) + self.s(12);
        const header_h = self.typo.pxF(text_small) + self.s(14);
        var w = self.s(200);
        for (items) |item| w = @max(w, self.typo.measure(item.label, text_body) + pad_x * 2);
        w = @min(w, @min(self.s(380), sw - 8));
        const h = header_h + item_h * @as(f32, @floatFromInt(items.len)) + self.s(6);

        // Open at the cursor, but keep the whole menu on screen.
        const x = std.math.clamp(m.x, 4, @max(4, sw - w - 4));
        const y = std.math.clamp(m.y, 4, @max(4, sh - h - 4));
        const panel = rl.Rectangle{ .x = x, .y = y, .width = w, .height = h };

        rl.drawRectangleRounded(panel, 0.06, 6, theme.tooltip);
        rl.drawRectangleLines(panel, 1, theme.border);

        // Header: which item the menu is for.
        var name_buf: [512]u8 = undefined;
        const name = self.typo.fit(&name_buf, node.name, w - pad_x * 2, text_small);
        self.typo.drawCentered(name, x + pad_x, y, header_h, text_small, theme.text_dim);
        rl.drawLine(.{ .x = x + 1, .y = y + header_h }, .{ .x = x + w - 1, .y = y + header_h }, 1, theme.border);

        var chosen: ?MenuAction = null;
        var iy = y + header_h + self.s(3);
        for (items) |item| {
            const r = rl.Rectangle{ .x = x + self.s(3), .y = iy, .width = w - self.s(6), .height = item_h };
            const hovered = item.enabled and hovering(r);
            if (hovered) rl.drawRectangleRounded(r, 0.2, 4, theme.panel_alt);
            var label_buf: [128]u8 = undefined;
            const label = self.typo.fit(&label_buf, item.label, w - pad_x * 2, text_body);
            self.typo.drawCentered(label, x + pad_x, iy, item_h, text_body, if (item.enabled) theme.text else rl.fade(theme.text_dim, 0.7));
            if (hovered and clicked()) chosen = item.action;
            iy += item_h;
        }

        if (chosen) |action| {
            self.menu = null;
            switch (action) {
                .open => self.runOpen(m.target),
                .copy_path => self.copyPath(m.target),
                .delete => self.askDelete(m.target),
            }
            return;
        }

        // Click (either button) outside, or Escape, closes the menu.
        const outside_click = input_enabled and (rl.mousePressedLeft() or rl.mousePressedRight()) and
            !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (outside_click or escape) self.menu = null;
    }

    fn runOpen(self: *App, target: ChildSnapshot) void {
        const node = target.node;
        const path = scanner.buildPathAlloc(self.gpa, node) catch {
            self.notify(.failure, "Couldn't open \"{s}\"", .{node.name}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(path);

        const result = if (node.is_dir) shell.openFolder(self.gpa, path) else shell.revealInFolder(self.gpa, path);
        result catch |err| {
            const reason: []const u8 = switch (err) {
                error.OpenFailed => "The system couldn't open this location. It may have been moved or deleted.",
                error.UnsupportedPath => "The path contains characters the system file opener can't handle.",
                error.OutOfMemory => "Out of memory.",
            };
            self.notify(.failure, "Couldn't open \"{s}\"", .{node.name}, "{s}", .{reason});
        };
    }

    /// Put the item's full path on the clipboard, e.g. to paste into
    /// Explorer's address bar or a terminal.
    fn copyPath(self: *App, target: ChildSnapshot) void {
        const node = target.node;
        const path = scanner.buildPathAlloc(self.gpa, node) catch {
            self.notify(.failure, "Couldn't copy the path of \"{s}\"", .{node.name}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(path);
        const path_z = self.gpa.allocSentinel(u8, path.len, 0) catch {
            self.notify(.failure, "Couldn't copy the path of \"{s}\"", .{node.name}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(path_z);
        @memcpy(path_z, path);

        rl.setClipboardText(path_z);
        self.notify(.success, "Path copied", .{}, "{s}", .{path});
    }

    // --- delete: confirm, run, report ----------------------------------------

    fn askDelete(self: *App, target: ChildSnapshot) void {
        const path = scanner.buildPathAlloc(self.gpa, target.node) catch {
            self.notify(.failure, "Couldn't prepare the delete", .{}, "Out of memory.", .{});
            return;
        };
        self.closeConfirm();
        self.confirm = .{ .target = target, .path = path };
    }

    fn closeConfirm(self: *App) void {
        if (self.confirm) |c| self.gpa.free(c.path);
        self.confirm = null;
    }

    fn drawConfirm(self: *App) void {
        const c = self.confirm orelse return;
        const node = c.target.node;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const gap = self.s(6);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const panel_w = @min(sw - self.s(40), self.s(560));
        const content_w = panel_w - pad * 2;
        const panel_h = pad + self.typo.pxF(text_heading) + self.s(14) +
            self.typo.pxF(text_body) + gap + self.typo.pxF(text_status) + gap + self.typo.pxF(text_small) +
            self.s(16) + (self.typo.pxF(text_small) + self.s(3)) * 2 + self.s(18) + btn_h + pad;
        const panel = rl.Rectangle{
            .x = @round((sw - panel_w) / 2),
            .y = @round(@max(self.s(10), (sh - panel_h) / 2)),
            .width = panel_w,
            .height = panel_h,
        };
        rl.drawRectangleRounded(panel, 0.04, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const x = panel.x + pad;
        var y = panel.y + pad;
        self.typo.draw("Move to Recycle Bin?", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(14);

        var buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&buf, node.name, content_w, text_body), x, y, text_body, theme.text);
        y += self.typo.pxF(text_body) + gap;

        var size_buf: [32]u8 = undefined;
        var line_buf: [96]u8 = undefined;
        const kind_line = printZ(&line_buf, "{s}  |  {s}", .{
            if (node.is_dir) "Folder" else "File",
            format.bytes(&size_buf, c.target.size),
        });
        self.typo.draw(kind_line, x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + gap;

        self.typo.draw(self.typo.fit(&buf, c.path, content_w, text_small), x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(16);

        self.typo.draw("Space is freed when the Recycle Bin is emptied.", x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(3);
        self.typo.draw(
            self.typo.fit(&buf, "If it can't be recycled, Windows asks before deleting it permanently.", content_w, text_small),
            x,
            y,
            text_small,
            theme.text_dim,
        );
        y += self.typo.pxF(text_small) + self.s(3) + self.s(18);

        var right = panel.x + panel.width - pad;
        const confirmed = self.styledButton(&right, y, "Move to Recycle Bin", .danger);
        const cancelled = self.button(&right, y, "Cancel");
        const outside_click = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);

        if (confirmed) {
            const pending = self.confirm.?;
            self.confirm = null; // the job takes ownership of `pending.path`
            self.startDelete(pending);
        } else if (cancelled or outside_click or escape) {
            self.closeConfirm();
        }
    }

    fn startDelete(self: *App, pending: ConfirmState) void {
        const job = self.gpa.create(DeleteJob) catch {
            self.gpa.free(pending.path);
            self.notify(.failure, "Couldn't start the delete", .{}, "Out of memory.", .{});
            return;
        };
        job.* = .{
            .gpa = self.gpa,
            .target = pending.target,
            .path = pending.path,
            .owner = rl.windowHandle(),
        };
        job.thread = std.Thread.spawn(.{}, DeleteJob.run, .{job}) catch {
            self.gpa.free(job.path);
            self.gpa.destroy(job);
            self.notify(.failure, "Couldn't start the delete", .{}, "The system refused to start a worker thread.", .{});
            return;
        };
        self.delete_job = job;
    }

    /// Finish a delete once its thread reports done: update the tree only if
    /// the item is verifiably gone, and tell the user what happened.
    fn pollDeleteJob(self: *App) void {
        const job = self.delete_job orelse return;
        if (!job.done.load(.acquire)) return;
        job.thread.join();
        self.delete_job = null;
        defer {
            self.gpa.free(job.path);
            self.gpa.destroy(job);
        }

        const name = job.target.node.name;
        var size_buf: [32]u8 = undefined;
        const size_str = format.bytes(&size_buf, job.target.size);

        switch (job.outcome) {
            .recycled => {
                if (self.scan) |active| _ = active.removeNode(job.target.node);
                self.invalidateCache();
                self.notify(
                    .success,
                    "Moved \"{s}\" to the Recycle Bin",
                    .{name},
                    "{s} will be freed when the Recycle Bin is emptied.",
                    .{size_str},
                );
            },
            .cancelled => self.notify(.info, "Nothing was deleted", .{}, "\"{s}\" was left where it was.", .{name}),
            .partial => self.notify(
                .failure,
                "Some items in \"{s}\" couldn't be moved",
                .{name},
                "Rescan to see what's left and refresh the sizes.",
                .{},
            ),
            .failed => |code| self.notify(
                .failure,
                "Couldn't move \"{s}\" to the Recycle Bin",
                .{name},
                "Reason: {s} (code {d}).",
                .{ shell.describeError(code), code },
            ),
            .unsupported => self.notify(.failure, "Delete isn't supported on this system", .{}, "Only Windows is supported for now.", .{}),
        }
    }

    fn drawDeleting(self: *App) void {
        const job = self.delete_job orelse return;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const panel_w = @min(sw - self.s(40), self.s(480));
        const panel_h = pad * 2 + self.typo.pxF(text_subtitle) + self.s(10) + self.typo.pxF(text_body) + self.s(8) + self.typo.pxF(text_small);
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.05, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        // Animated dots so it's clear the app hasn't frozen.
        const dots: usize = @intFromFloat(@mod(rl.time() * 2.5, 4.0));
        var title_buf: [64]u8 = undefined;
        const title = printZ(&title_buf, "Moving to the Recycle Bin{s}", .{"..."[0..dots]});

        var y = panel.y + pad;
        self.typo.draw(title, panel.x + pad, y, text_subtitle, theme.text);
        y += self.typo.pxF(text_subtitle) + self.s(10);
        var buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&buf, job.target.node.name, panel_w - pad * 2, text_body), panel.x + pad, y, text_body, theme.text_dim);
        y += self.typo.pxF(text_body) + self.s(8);
        self.typo.draw("Windows may show its own progress window or a question.", panel.x + pad, y, text_small, theme.text_dim);
    }

    // --- notices -------------------------------------------------------------

    fn notify(
        self: *App,
        kind: NoticeKind,
        comptime title_fmt: []const u8,
        title_args: anytype,
        comptime detail_fmt: []const u8,
        detail_args: anytype,
    ) void {
        var n = Notice{ .kind = kind, .until = rl.time() + @as(f64, if (kind == .failure) 10 else 6) };
        const title = std.fmt.bufPrint(n.title_buf[0 .. n.title_buf.len - 1], title_fmt, title_args) catch n.title_buf[0..0];
        n.title_len = title.len;
        n.title_buf[title.len] = 0;
        const detail = std.fmt.bufPrint(n.detail_buf[0 .. n.detail_buf.len - 1], detail_fmt, detail_args) catch n.detail_buf[0..0];
        n.detail_len = detail.len;
        n.detail_buf[detail.len] = 0;
        self.notice = n;
    }

    /// Open a web link without freezing the window, and show a spinner
    /// until the browser has had time to come up.
    fn openLink(self: *App, url: [:0]const u8) void {
        if (shell.openLinkInBackground(url)) self.link_opened_at = rl.time();
    }

    /// The spinner stays at least this long, since the browser window
    /// usually appears a moment after Windows accepts the link.
    const link_spinner_min_seconds = 1.5;
    /// And at most this long, in case the browser never answers.
    const link_spinner_max_seconds = 15.0;

    /// A small "Opening browser..." box with a spinner, next to the mouse.
    fn drawLinkSpinner(self: *App) void {
        const opened_at = self.link_opened_at orelse return;
        const now = rl.time();
        const elapsed = now - opened_at;
        const busy = shell.linkOpening() and elapsed < link_spinner_max_seconds;
        if (!busy and elapsed >= link_spinner_min_seconds) {
            self.link_opened_at = null;
            return;
        }

        const label = "Opening browser...";
        const pad = self.s(8);
        const spin = @round(self.typo.pxF(text_status) + self.s(2));
        const gap = self.s(8);
        const w = pad * 2 + spin + gap + self.typo.measure(label, text_status);
        const h = pad * 2 + spin;

        // Below and to the right of the mouse, kept inside the window.
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const mouse = rl.mousePosition();
        var x = mouse.x + self.s(16);
        var y = mouse.y + self.s(20);
        if (x + w > sw - self.s(4)) x = mouse.x - w - self.s(8);
        if (y + h > sh - self.s(4)) y = mouse.y - h - self.s(8);
        x = @round(@max(self.s(4), x));
        y = @round(@max(self.s(4), y));

        const r = rl.Rectangle{ .x = x, .y = y, .width = w, .height = h };
        rl.drawRectangleRounded(r, 0.3, 6, theme.tooltip);
        rl.drawRectangleLines(r, 1, theme.border);

        // A three-quarter ring turning once a second.
        const start: f32 = @floatCast(@mod(now * 360.0, 360.0));
        const center = rl.Vector2{ .x = x + pad + spin / 2, .y = y + pad + spin / 2 };
        rl.drawArc(center, spin / 2 - self.s(1), start, start + 270, @max(1.5, @round(self.s(2))), theme.accent);
        self.typo.drawCentered(label, x + pad + spin + gap, y, h, text_status, theme.text);
    }

    fn drawNotice(self: *App) void {
        if (self.notice == null) return;
        const notice = &self.notice.?;
        const now = rl.time();
        if (now >= notice.until) {
            self.notice = null;
            return;
        }
        const alpha: f32 = @floatCast(std.math.clamp((notice.until - now) / 0.4, 0, 1));

        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const pad = self.s(14);
        const bar_w = self.s(4);
        const max_text_w = sw * 0.9 - pad * 2 - bar_w;

        var title_buf: [512]u8 = undefined;
        var detail_buf: [512]u8 = undefined;
        const title = self.typo.fit(&title_buf, notice.title_buf[0..notice.title_len], max_text_w, text_body);
        const detail = self.typo.fit(&detail_buf, notice.detail_buf[0..notice.detail_len], max_text_w, text_status);
        const has_detail = notice.detail_len > 0;

        const text_w = @max(self.typo.measure(title, text_body), if (has_detail) self.typo.measure(detail, text_status) else 0);
        const w = text_w + pad * 2 + bar_w;
        const h = pad * 2 + self.typo.pxF(text_body) + if (has_detail) self.s(5) + self.typo.pxF(text_status) else 0;
        const r = rl.Rectangle{ .x = @round((sw - w) / 2), .y = @round(sh - h - self.s(20) - self.footerHeight()), .width = w, .height = h };

        const accent = switch (notice.kind) {
            .success => theme.success_text,
            .info => theme.accent,
            .failure => theme.error_text,
        };
        rl.drawRectangleRounded(r, 0.12, 6, rl.fade(theme.tooltip, alpha));
        rl.drawRectangleLines(r, 1, rl.fade(theme.border, alpha));
        rl.drawRectangleRec(.{ .x = r.x + 1, .y = r.y + 1, .width = bar_w, .height = r.height - 2 }, rl.fade(accent, alpha));

        const tx = r.x + bar_w + pad;
        self.typo.draw(title, tx, r.y + pad, text_body, rl.fade(accent, alpha));
        if (has_detail) {
            self.typo.draw(detail, tx, r.y + pad + self.typo.pxF(text_body) + self.s(5), text_status, rl.fade(theme.text_dim, alpha));
        }
    }

    // --- cleanup suggestions ---------------------------------------------------

    const AnalysisState = struct {
        report: advice.Report,
        scroll: f32 = 0,
    };

    /// Check the whole scan against the cleanup rules and show the results.
    fn openAnalysis(self: *App) void {
        const active = self.scan orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "Analyze the drive once it finishes.", .{});
            return;
        }
        if (self.nav.items.len == 0) return;
        const now = Io.Timestamp.now(self.io, .real).toSeconds();
        const report = advice.analyze(self.gpa, self.nav.items[0], now) catch {
            self.notify(.failure, "Couldn't analyze the drive", .{}, "Out of memory.", .{});
            return;
        };
        self.analysis = .{ .report = report };
    }

    fn closeAnalysis(self: *App) void {
        if (self.analysis) |*state| state.report.deinit(self.gpa);
        self.analysis = null;
    }

    fn safetyColor(safety: advice.Safety) rl.Color {
        return switch (safety) {
            .safe => theme.success_text,
            .review => theme.warning_text,
            .keep => theme.text_dim,
        };
    }

    fn drawAnalysis(self: *App) void {
        const state = &(self.analysis orelse return);
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const panel_w = @min(sw - self.s(40), self.s(820));
        const panel_h = @min(sh - self.s(40), self.s(860));
        const panel = rl.Rectangle{
            .x = @round((sw - panel_w) / 2),
            .y = @round((sh - panel_h) / 2),
            .width = panel_w,
            .height = panel_h,
        };
        rl.drawRectangleRounded(panel, 0.02, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const x = panel.x + pad;
        const content_w = panel.width - pad * 2;
        var y = panel.y + pad;
        var buf: [512]u8 = undefined;

        self.typo.draw("Cleanup Suggestions", x, y, text_heading, theme.text);
        // Disk Cleanup covers many of these at once, so it's always offered.
        var header_right = panel.x + panel.width - pad;
        const header_btn_y = y + (self.typo.pxF(text_heading) - (self.typo.pxF(text_body) + self.s(16))) / 2;
        if (self.actionButton(&header_right, header_btn_y, .disk_cleanup)) self.runTool(.disk_cleanup);
        y += self.typo.pxF(text_heading) + self.s(8);

        const findings = state.report.findings.items;
        var safe_buf: [32]u8 = undefined;
        const summary = if (findings.len == 0)
            printZ(&buf, "Nothing on the list was found in {s}.", .{self.nav.items[0].name})
        else
            printZ(&buf, "{d} suggestions for {s}. About {s} is safe to clear.", .{
                findings.len,
                self.nav.items[0].name,
                format.bytesZ(&safe_buf, state.report.safeBytes()),
            });
        var fit_buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // Footer first, so the list knows how much room it has.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y }, .{ .x = panel.x + panel.width - 1, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y + list.height }, .{ .x = panel.x + panel.width - 1, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(
            self.typo.fit(&buf, "These are rules of thumb. Check a folder before deleting it.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        // Scrollable list of suggestion cards.
        const card_gap = self.s(10);
        var total_h: f32 = card_gap;
        for (findings) |f| total_h += self.cardHeight(f, content_w) + card_gap;
        const max_scroll = @max(0, total_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        // Only the visible part of the list reacts to the mouse.
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var cy = list.y + card_gap - state.scroll;
        var action: ?struct { kind: CardAction, finding: advice.Finding } = null;
        for (findings) |f| {
            const h = self.cardHeight(f, content_w);
            if (cy + h >= list.y and cy <= list.y + list.height) {
                if (self.drawCard(f, x, cy, content_w, h)) |kind| action = .{ .kind = kind, .finding = f };
            }
            cy += h + card_gap;
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            switch (a.kind) {
                .copy_command => {
                    if (a.finding.rule.command) |command| {
                        rl.setClipboardText(command.ptr);
                        self.notify(.success, "Command copied", .{}, "{s}", .{command});
                    }
                },
                .open => self.runOpen(.{ .node = a.finding.node, .size = a.finding.bytes }),
                .tool => if (a.finding.rule.action) |tool| self.runTool(tool),
                .show => {
                    self.showNode(a.finding.node);
                    self.closeAnalysis();
                },
            }
            return;
        }

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeAnalysis();
    }

    /// Start a Windows cleanup tool for a suggestion.
    fn runTool(self: *App, tool: advice.Action) void {
        switch (tool) {
            .disk_cleanup => self.launchTool("cleanmgr.exe", "Disk Cleanup"),
            .storage_settings => self.launchTool("ms-settings:storagesense", "Storage settings"),
            .empty_recycle_bin => {
                if (shell.emptyRecycleBin(rl.windowHandle())) {
                    self.notify(.success, "Recycle Bin emptied", .{}, "Click Rescan Drive to update the sizes.", .{});
                } else {
                    self.notify(.info, "Recycle Bin not emptied", .{}, "It was cancelled, already empty, or Windows refused.", .{});
                }
            },
        }
    }

    fn launchTool(self: *App, target: []const u8, name: []const u8) void {
        shell.launch(self.gpa, target) catch {
            self.notify(.failure, "Couldn't open {s}", .{name}, "Search for it in the Start menu instead.", .{});
            return;
        };
        self.notify(.info, "{s} opened", .{name}, "Click Rescan Drive afterwards to update the sizes.", .{});
    }

    const CardAction = enum { copy_command, open, show, tool };

    fn cardHeight(self: *App, f: advice.Finding, w: f32) f32 {
        const inner = w - self.s(28);
        var h = self.s(12) * 2 + self.typo.pxF(text_body) + self.s(6) + self.typo.pxF(text_small) + self.s(8);
        h += self.wrappedHeight(f.rule.how, inner, text_small);
        if (f.rule.command != null) h += self.s(6) + self.typo.pxF(text_small);
        h += self.s(10) + self.typo.pxF(text_body) + self.s(16); // buttons
        return h;
    }

    /// One suggestion: what it is, where, what to do, and buttons.
    fn drawCard(self: *App, f: advice.Finding, x: f32, y: f32, w: f32, h: f32) ?CardAction {
        const r = rl.Rectangle{ .x = x, .y = y, .width = w, .height = h };
        rl.drawRectangleRounded(r, 0.04, 6, theme.panel_alt);
        // A strip down the left edge in the safety color.
        rl.drawRectangleRec(.{ .x = x, .y = y + self.s(6), .width = self.s(4), .height = h - self.s(12) }, safetyColor(f.rule.safety));

        const ix = x + self.s(16);
        const inner = w - self.s(28);
        var cy = y + self.s(12);
        var buf: [512]u8 = undefined;
        var buf2: [512]u8 = undefined;

        // Line 1: size, title, and the safety label on the right.
        var size_buf: [32]u8 = undefined;
        const size = format.bytesZ(&size_buf, f.bytes);
        const size_w = self.typo.measure(size, text_body);
        self.typo.draw(size, ix, cy, text_body, theme.accent);
        const label = f.rule.safety.label();
        const label_w = self.typo.measure(label, text_small);
        self.typo.drawCentered(label, ix + inner - label_w, cy, self.typo.pxF(text_body), text_small, safetyColor(f.rule.safety));
        const title = if (f.count > 1)
            printZ(&buf, "{s} ({d} folders)", .{ f.rule.title, f.count })
        else
            printZ(&buf, "{s}", .{f.rule.title});
        const title_x = ix + size_w + self.s(12);
        self.typo.draw(self.typo.fit(&buf2, title, ix + inner - label_w - self.s(12) - title_x, text_body), title_x, cy, text_body, theme.text);
        cy += self.typo.pxF(text_body) + self.s(6);

        // Line 2: where (the largest folder, for a group).
        const path = scanner.buildPathAlloc(self.gpa, f.node) catch null;
        defer if (path) |p| self.gpa.free(p);
        const where = if (f.count > 1)
            printZ(&buf, "Largest: {s}", .{path orelse f.node.name})
        else
            printZ(&buf, "{s}", .{path orelse f.node.name});
        self.typo.draw(self.typo.fit(&buf2, where, inner, text_small), ix, cy, text_small, theme.text_dim);
        cy += self.typo.pxF(text_small) + self.s(8);

        // What to do.
        cy += self.drawWrapped(f.rule.how, ix, cy, inner, text_small, theme.text);
        if (f.rule.command) |command| {
            cy += self.s(6);
            const line = printZ(&buf, "Command:  {s}", .{command});
            self.typo.draw(self.typo.fit(&buf2, line, inner, text_small), ix, cy, text_small, theme.accent);
            cy += self.typo.pxF(text_small);
        }
        cy += self.s(10);

        // Buttons, right-aligned on the last line.
        var right = ix + inner;
        var result: ?CardAction = null;
        if (f.node.is_dir and self.toolButton(&right, cy, .show, "Show in DiskMosaic", "Show in DiskMosaic")) result = .show;
        if (self.toolButton(&right, cy, .open_folder, "Open Folder", "Open Folder")) result = .open;
        if (f.rule.command != null and self.toolButton(&right, cy, .copy, "Copy Command", "Copy Command")) result = .copy_command;
        if (f.rule.action) |tool| {
            if (self.actionButton(&right, cy, tool)) result = .tool;
        }
        return result;
    }

    /// Height of `text` wrapped at word boundaries to `width`.
    fn wrappedHeight(self: *App, text: []const u8, width: f32, size: f32) f32 {
        return @as(f32, @floatFromInt(self.wrapLines(text, width, size, false, 0, 0, theme.text))) * self.lineHeight(size);
    }

    /// Draw `text` wrapped to `width`; returns the height used.
    fn drawWrapped(self: *App, text: []const u8, x: f32, y: f32, width: f32, size: f32, color: rl.Color) f32 {
        const lines = self.wrapLines(text, width, size, true, x, y, color);
        return @as(f32, @floatFromInt(lines)) * self.lineHeight(size);
    }

    fn lineHeight(self: *App, size: f32) f32 {
        return self.typo.pxF(size) + self.s(4);
    }

    /// Break `text` into lines that fit `width`, drawing them if `draw` is
    /// set. Returns the number of lines.
    fn wrapLines(self: *App, text: []const u8, width: f32, size: f32, draw: bool, x: f32, y: f32, color: rl.Color) usize {
        var line_buf: [512]u8 = undefined;
        var line_len: usize = 0;
        var lines: usize = 0;
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        while (words.next()) |word| {
            const sep: usize = if (line_len == 0) 0 else 1;
            if (line_len + sep + word.len + 1 > line_buf.len) break;
            // Try the word on the current line.
            var trial = line_buf;
            if (sep == 1) trial[line_len] = ' ';
            @memcpy(trial[line_len + sep ..][0..word.len], word);
            trial[line_len + sep + word.len] = 0;
            const fits = self.typo.measure(@ptrCast(&trial), size) <= width;
            if (fits or line_len == 0) {
                line_buf = trial;
                line_len += sep + word.len;
                continue;
            }
            // Finish the current line and start a new one with this word.
            line_buf[line_len] = 0;
            if (draw) self.typo.draw(@ptrCast(&line_buf), x, y + @as(f32, @floatFromInt(lines)) * self.lineHeight(size), size, color);
            lines += 1;
            @memcpy(line_buf[0..word.len], word);
            line_len = word.len;
        }
        if (line_len > 0) {
            line_buf[line_len] = 0;
            if (draw) self.typo.draw(@ptrCast(&line_buf), x, y + @as(f32, @floatFromInt(lines)) * self.lineHeight(size), size, color);
            lines += 1;
        }
        return lines;
    }

    /// Open `node` in the main view, with the path bar leading to it.
    fn showNode(self: *App, node: *Node) void {
        if (self.nav.items.len == 0) return;
        const root = self.nav.items[0];
        var chain: std.ArrayList(*Node) = .empty;
        defer chain.deinit(self.gpa);
        var up: ?*Node = if (node.is_dir) node else node.parent;
        while (up) |n| : (up = n.parent) {
            chain.append(self.gpa, n) catch return;
            if (n == root) break;
        }
        if (chain.items.len == 0 or chain.items[chain.items.len - 1] != root) return;
        self.nav.clearRetainingCapacity();
        var i = chain.items.len;
        while (i > 0) {
            i -= 1;
            self.nav.append(self.gpa, chain.items[i]) catch return;
        }
        self.invalidateCache();
        self.list_scroll = 0;
    }

    // --- settings dialog -----------------------------------------------------

    fn drawSettings(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        var section_gap = self.s(18);
        const label_gap = self.s(8);
        const seg_h = self.typo.pxF(text_body) + self.s(16);
        const preview_h = self.typo.pxF(text_body) + self.s(20);
        const done_h = seg_h;
        const about_h = self.typo.pxF(text_body) + self.s(6);

        const panel_w = @min(sw - self.s(40), self.s(560));
        // In a short window, squeeze the gaps between sections so the Done
        // button stays on screen.
        const section_gaps = 9;
        const fixed_h = pad * 2 + self.typo.pxF(text_heading) +
            (self.typo.pxF(text_status) + label_gap + seg_h) * 6 +
            self.typo.pxF(text_status) + label_gap + preview_h +
            self.typo.pxF(text_status) + label_gap + about_h + done_h;
        section_gap = @max(self.s(6), @min(section_gap, (sh - self.s(20) - fixed_h) / section_gaps));
        const panel_h = pad + self.typo.pxF(text_heading) + section_gap +
            (self.typo.pxF(text_status) + label_gap + seg_h + section_gap) * 6 +
            self.typo.pxF(text_status) + label_gap + preview_h + section_gap +
            self.typo.pxF(text_status) + label_gap + about_h + section_gap + done_h + pad;
        const panel = rl.Rectangle{
            .x = @round((sw - panel_w) / 2),
            .y = @round(@max(self.s(10), (sh - panel_h) / 2)),
            .width = panel_w,
            .height = panel_h,
        };

        rl.drawRectangleRounded(panel, 0.04, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        var y = panel.y + pad;
        const x = panel.x + pad;
        const content_w = panel.width - pad * 2;

        self.typo.draw("Settings", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + section_gap;

        // Colors.
        self.typo.draw("Theme", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const theme_labels = [_][:0]const u8{ ThemeChoice.dark.label(), ThemeChoice.light.label(), ThemeChoice.system.label() };
        if (self.segmented(x, y, content_w, seg_h, &theme_labels, @intFromEnum(self.settings.theme))) |index| {
            var next = self.settings;
            next.theme = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // Tile colors: one swatch per palette, named in the heading.
        const swatches_y = y + self.typo.pxF(text_status) + label_gap;
        const swatches = self.paletteSwatches(x, swatches_y, content_w, seg_h, @intFromEnum(self.settings.tiles));
        const shown: PaletteChoice = @enumFromInt(swatches.hovered orelse @intFromEnum(self.settings.tiles));
        var heading_buf: [64]u8 = undefined;
        var name_buf: [48]u8 = undefined;
        const heading = printZ(&heading_buf, "Tile colors: {s}", .{palette_mod.displayName(&name_buf, shown, self.today)});
        self.typo.draw(heading, x, y, text_status, theme.text_dim);
        if (swatches.clicked) |index| {
            var next = self.settings;
            next.tiles = @enumFromInt(index);
            self.applySettings(next);
        }
        y = swatches_y + seg_h + section_gap;

        // Font family.
        self.typo.draw("Font", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const font_labels = [_][:0]const u8{ FontChoice.arial.label(), FontChoice.times.label(), FontChoice.courier.label() };
        if (self.segmented(x, y, content_w, seg_h, &font_labels, @intFromEnum(self.settings.font))) |index| {
            var next = self.settings;
            next.font = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // Text size.
        self.typo.draw("Text size", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const size_labels = [_][:0]const u8{ SizeChoice.smaller.label(), SizeChoice.normal.label(), SizeChoice.larger.label() };
        if (self.segmented(x, y, content_w, seg_h, &size_labels, @intFromEnum(self.settings.size))) |index| {
            var next = self.settings;
            next.size = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // Minimum file size shown.
        self.typo.draw("Hide files smaller than", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const min_labels = [_][:0]const u8{
            MinSizeChoice.off.label(),
            MinSizeChoice.mb1.label(),
            MinSizeChoice.mb10.label(),
            MinSizeChoice.mb100.label(),
            MinSizeChoice.gb1.label(),
        };
        if (self.segmented(x, y, content_w, seg_h, &min_labels, @intFromEnum(self.settings.min_size))) |index| {
            var next = self.settings;
            next.min_size = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // What the toolbar buttons show.
        self.typo.draw("Button type", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const button_labels = [_][:0]const u8{ ButtonChoice.icon.label(), ButtonChoice.text.label(), ButtonChoice.both.label() };
        if (self.segmented(x, y, content_w, seg_h, &button_labels, @intFromEnum(self.settings.buttons))) |index| {
            var next = self.settings;
            next.buttons = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // Live preview of the current choice.
        self.typo.draw("Preview", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const preview_box = rl.Rectangle{ .x = x, .y = y, .width = content_w, .height = preview_h };
        rl.drawRectangleRec(preview_box, theme.bg);
        rl.drawRectangleLines(preview_box, 1, theme.border);
        var preview_buf: [256]u8 = undefined;
        const preview = self.typo.fit(&preview_buf, preview_text, content_w - self.s(20), text_body);
        self.typo.drawCentered(preview, x + self.s(10), y, preview_h, text_body, theme.text);
        y += preview_h + section_gap;

        // About: who made it, and a link to the source that opens in the browser.
        self.typo.draw("About", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const about_gap = self.typo.measure(" ", text_body);
        const link_w = self.typo.measure(about_link_label, text_body);
        var about_buf: [128]u8 = undefined;
        const about = self.typo.fit(&about_buf, about_text, content_w - about_gap - link_w, text_body);
        self.typo.drawCentered(about, x, y, about_h, text_body, theme.text);
        const link_x = x + self.typo.measure(about, text_body) + about_gap;
        const link = rl.Rectangle{ .x = link_x - self.s(3), .y = y, .width = link_w + self.s(6), .height = about_h };
        const link_hovered = hovering(link);
        self.typo.drawCentered(about_link_label, link_x, y, about_h, text_body, if (link_hovered) theme.text else theme.accent);
        // Always underlined, so it reads as a link inside a sentence.
        const underline_y = @round(y + (about_h + self.typo.pxF(text_body)) / 2 + self.s(1));
        rl.drawLine(.{ .x = link_x, .y = underline_y }, .{ .x = link_x + link_w, .y = underline_y }, 1, if (link_hovered) theme.text else theme.accent);
        if (link_hovered and clicked()) self.openLink(repo_url);
        y += about_h + section_gap;

        if (!self.typo.usingTtf()) {
            self.typo.draw("Font file not found - using the built-in font", x, y + (done_h - self.typo.pxF(text_small)) / 2, text_small, theme.text_dim);
        }

        // Done button (bottom right). Escape or a click outside also closes.
        var right = panel.x + panel.width - pad;
        const done = self.button(&right, y, "Done");
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (done or clicked_outside or escape) self.settings_open = false;
    }

    /// A row of equal-width toggle buttons. Returns the index clicked, if any.
    const SwatchResult = struct { clicked: ?usize = null, hovered: ?usize = null };

    /// A row of buttons, one per palette choice, each showing the palette's
    /// colors as stripes. Seasonal shows today's palette.
    fn paletteSwatches(self: *App, x: f32, y: f32, w: f32, h: f32, selected: usize) SwatchResult {
        const choices = &palette_mod.all;
        const gap = self.s(6);
        const count: f32 = @floatFromInt(choices.len);
        const seg_w = (w - gap * (count - 1)) / count;
        const inset = self.s(5);
        var result: SwatchResult = .{};

        for (choices, 0..) |choice, i| {
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (seg_w + gap), .y = y, .width = seg_w, .height = h };
            const is_selected = i == selected;
            const hovered = hovering(r);
            rl.drawRectangleRounded(r, 0.25, 6, if (is_selected) theme.accent else if (hovered) theme.panel_alt else theme.bar);
            if (!is_selected) rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);

            const colors = choice.palette(self.today).colors;
            const stripe_w = (r.width - inset * 2) / @as(f32, @floatFromInt(colors.len));
            for (colors, 0..) |c, j| {
                const stripe = rl.Rectangle{
                    .x = @round(r.x + inset + @as(f32, @floatFromInt(j)) * stripe_w),
                    .y = r.y + inset,
                    .width = @round(r.x + inset + @as(f32, @floatFromInt(j + 1)) * stripe_w) - @round(r.x + inset + @as(f32, @floatFromInt(j)) * stripe_w),
                    .height = r.height - inset * 2,
                };
                rl.drawRectangleRec(stripe, toColor(c));
            }

            if (hovered) result.hovered = i;
            if (hovered and clicked() and !is_selected) result.clicked = i;
        }
        return result;
    }

    fn segmented(self: *App, x: f32, y: f32, w: f32, h: f32, labels: []const [:0]const u8, selected: usize) ?usize {
        const gap = self.s(6);
        const count: f32 = @floatFromInt(labels.len);
        const seg_w = (w - gap * (count - 1)) / count;
        var result: ?usize = null;

        for (labels, 0..) |label, i| {
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (seg_w + gap), .y = y, .width = seg_w, .height = h };
            const is_selected = i == selected;
            const hovered = hovering(r);
            const fill = if (is_selected) theme.accent else if (hovered) theme.panel_alt else theme.bar;
            rl.drawRectangleRounded(r, 0.25, 6, fill);
            if (!is_selected) rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);

            var buf: [64]u8 = undefined;
            const text = self.typo.fit(&buf, label, seg_w - self.s(12), text_body);
            const tw = self.typo.measure(text, text_body);
            self.typo.drawCentered(text, r.x + (r.width - tw) / 2, r.y, r.height, text_body, if (is_selected) theme.on_accent else theme.text);

            if (hovered and clicked() and !is_selected) result = i;
        }
        return result;
    }
};

// --- settings persistence ----------------------------------------------------

/// `<exe dir>/diskmosaic.ini`, NUL-terminated in `buf`.
fn settingsPath(buf: []u8) ?[:0]const u8 {
    return settingsPathNamed(buf, settings_mod.file_name);
}

fn settingsPathNamed(buf: []u8, name: []const u8) ?[:0]const u8 {
    const dir = std.mem.span(rl.applicationDirectory());
    const written = std.fmt.bufPrint(buf[0 .. buf.len - 1], "{s}{s}", .{ dir, name }) catch return null;
    buf[written.len] = 0;
    return buf[0..written.len :0];
}

const Config = struct {
    settings: Settings = .{},
    history: history_mod.History = .{},
};

fn loadConfig() Config {
    var path_buf: [1024]u8 = undefined;
    var path = settingsPath(&path_buf) orelse return .{};
    if (!rl.fileExists(path.ptr)) {
        // First run after the rename: fall back to the old file. The next
        // change in Settings saves under the new name.
        path = settingsPathNamed(&path_buf, settings_mod.legacy_file_name) orelse return .{};
        if (!rl.fileExists(path.ptr)) return .{};
    }
    const text = rl.loadFileText(path.ptr) orelse return .{};
    defer rl.unloadFileText(text);
    const span = std.mem.span(text);
    return .{ .settings = settings_mod.parse(span), .history = history_mod.parse(span) };
}

/// Write the settings, then the scan history, to the settings file.
fn saveConfigFile(value: Settings, history: *const history_mod.History) void {
    var path_buf: [1024]u8 = undefined;
    const path = settingsPath(&path_buf) orelse return;
    // Room for every history line at its longest.
    var text_buf: [256 + history_mod.max_entries * (history_mod.key_prefix.len + history_mod.max_key_len + 24)]u8 = undefined;
    const settings_text = settings_mod.format(text_buf[0 .. text_buf.len - 1], value) orelse return;
    const used = settings_text.len + (history_mod.format(text_buf[settings_text.len .. text_buf.len - 1], history) orelse return);
    text_buf[used] = 0;
    _ = rl.saveFileText(path.ptr, text_buf[0..used :0]);
}

// --- small helpers -----------------------------------------------------------

fn toColor(c: palette_mod.Rgb) rl.Color {
    return .{ .r = c.r, .g = c.g, .b = c.b, .a = 255 };
}

fn toRgb(c: rl.Color) palette_mod.Rgb {
    return .{ .r = c.r, .g = c.g, .b = c.b };
}

/// Diagonal lines across `r`, `spacing` apart, clipped to it. High contrast
/// marks file tiles this way, so files and folders differ by more than color.
fn drawHatch(r: rl.Rectangle, spacing: f32, color: rl.Color) void {
    const x0 = r.x;
    const y0 = r.y;
    const x1 = r.x + r.width;
    const y1 = r.y + r.height;
    // Each line is x + y = k.
    var k = x0 + y0 + spacing;
    while (k < x1 + y1) : (k += spacing) {
        const xa = @max(x0, k - y1);
        const xb = @min(x1, k - y0);
        if (xb <= xa) continue;
        rl.drawLine(.{ .x = xa, .y = k - xa }, .{ .x = xb, .y = k - xb }, 1, color);
    }
}

/// Drop files smaller than `min_bytes` from `entries`, keeping the order of
/// the rest. Folders always stay. Returns how many files were dropped.
fn hideSmallFiles(entries: *std.ArrayList(ChildSnapshot), min_bytes: u64) usize {
    if (min_bytes == 0) return 0;
    var kept: usize = 0;
    for (entries.items) |entry| {
        if (!entry.node.is_dir and entry.size < min_bytes) continue;
        entries.items[kept] = entry;
        kept += 1;
    }
    const hidden = entries.items.len - kept;
    entries.shrinkRetainingCapacity(kept);
    return hidden;
}

fn cmpSizeDesc(_: void, a: ChildSnapshot, b: ChildSnapshot) bool {
    return a.size > b.size;
}

/// Copy `text` into `buf` as a NUL-terminated slice (truncating if needed).
fn toZ(buf: []u8, text: []const u8) [:0]const u8 {
    const n = @min(text.len, buf.len - 1);
    @memcpy(buf[0..n], text[0..n]);
    buf[n] = 0;
    return buf[0..n :0];
}

fn printZ(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    const written = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch buf[0..0];
    buf[written.len] = 0;
    return buf[0..written.len :0];
}
