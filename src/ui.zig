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
const builtin = @import("builtin");
const Io = std.Io;
const rl = @import("raylib.zig");
const model = @import("model.zig");
const treemap = @import("treemap.zig");
const circle_pack = @import("circle_pack.zig");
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
const apps = @import("apps.zig");
const leftovers = @import("leftovers.zig");
const largest_mod = @import("largest.zig");
const search_mod = @import("search.zig");
const old_mod = @import("old_files.zig");
const duplicates = @import("duplicates.zig");
const changes_mod = @import("changes.zig");
const build_options = @import("build_options");
const relocate = @import("relocate.zig");
const filemgr = @import("filemgr.zig");
const batch_rename = @import("batch_rename.zig");
const folder_sizes = @import("folder_sizes.zig");
const app_paths = @import("app_paths.zig");
const palette_mod = @import("palette.zig");
const calendar = @import("calendar.zig");

const Node = model.Node;
const Rect = treemap.Rect;
const ChildSnapshot = scanner.ChildSnapshot;
const Settings = settings_mod.Settings;
const ThemeChoice = settings_mod.ThemeChoice;
const ColorByChoice = settings_mod.ColorByChoice;
const ShapeChoice = settings_mod.ShapeChoice;
const palette_store = @import("palette_store.zig");
const file_dialog = @import("file_dialog.zig");
const file_types = @import("file_types.zig");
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

/// The app's colors under a Windows contrast theme, rebuilt from Windows'
/// colors whenever they are read.
var contrast_theme: Theme = dark_theme;

/// App colors from a Windows contrast theme. Every role maps to a system
/// color, so text, borders and highlights keep the contrast the user chose.
fn themeFromContrast(c: system_theme.ContrastColors) Theme {
    const bg = fromSys(c.window);
    const text = fromSys(c.window_text);
    return .{
        .bg = bg,
        .panel = bg,
        .panel_alt = bg,
        .bar = fromSys(c.button_face),
        .text = text,
        // Secondary text stays at full contrast.
        .text_dim = text,
        .accent = fromSys(c.highlight),
        .on_accent = fromSys(c.highlight_text),
        // Borders in the text color, so every box and button is outlined.
        .border = text,
        .file = text,
        .tooltip = bg,
        .overlay = rl.Color{ .r = 0, .g = 0, .b = 0, .a = 150 },
        .danger = fromSys(c.highlight),
        .danger_hover = fromSys(c.hot_light),
        .on_danger = fromSys(c.highlight_text),
        .error_text = text,
        .success_text = text,
        .warning_text = text,
        .tile_file = fromSys(c.gray_text),
    };
}

fn fromSys(c: system_theme.Rgb) rl.Color {
    return rl.rgb(c.r, c.g, c.b);
}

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
const support_text = "Support DiskMosaic on Ko-fi:";
const support_url = "https://ko-fi.com/s/e2677a1b6c";
const about_text = "Developed by Richard McQuiston using Zig. Available on";
const about_link_label = "GitHub";
const repo_url = "https://github.com/RichardMcQuiston01/zig-disk-analyzer";

/// Sample text for the settings preview (includes accented and non-Latin
/// letters, which only render with a TTF font).
const preview_text = "The quick brown fox - Caf\u{00E9}, \u{00D1}and\u{00FA}, \u{041F}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442}  1.4 GB";

/// When false, the screen behind a modal ignores hover and clicks.
var input_enabled: bool = true;

/// Whether this layer's controls can take keyboard focus (Tab). Like
/// `input_enabled`, but not narrowed to where the mouse is inside a list.
var keys_enabled: bool = true;

/// Whether a text box took typed keys this frame, and the frame before.
/// Space types a space there, so it doesn't also press the focused control.
var typed_this_frame: bool = false;
var typed_last_frame: bool = false;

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

const Mode = enum { picker, browsing, manager };
const mode_count = 3;

/// One line of typed text, for the palette editor's name and hex boxes.
const TextField = TextBuffer(64);

/// One line of typed text holding up to `size` bytes.
fn TextBuffer(comptime size: usize) type {
    return struct {
        const Self = @This();
        buf: [size]u8 = undefined,
        len: usize = 0,
        /// Where typing goes, as a byte offset; null is the end, which
        /// stays the end however `len` changes.
        caret: ?usize = null,
        /// The other end of the selection from the caret, or null for
        /// none. Typing replaces the selected text.
        anchor: ?usize = null,

        fn set(self: *Self, text: []const u8) void {
            const n = @min(text.len, self.buf.len);
            @memcpy(self.buf[0..n], text[0..n]);
            self.len = n;
            self.caret = null;
            self.anchor = null;
        }

        /// Select all the text, with the caret at the end.
        fn selectAll(self: *Self) void {
            self.caret = null;
            self.anchor = if (self.len > 0) 0 else null;
        }

        /// The selected bytes, start and end, or null if none.
        fn selection(self: *const Self) ?[2]usize {
            const a = @min(self.anchor orelse return null, self.len);
            const c = self.at();
            if (a == c) return null;
            return .{ @min(a, c), @max(a, c) };
        }

        /// Remove the selected text. Returns true if there was some.
        fn deleteSelection(self: *Self) bool {
            const sel = self.selection() orelse {
                self.anchor = null;
                return false;
            };
            self.cut(sel[0], sel[1]);
            self.moveCaret(sel[0]);
            self.anchor = null;
            return true;
        }

        /// Move the caret to `to`; with `extend` (Shift held) the selection
        /// grows or shrinks with it, otherwise it goes.
        fn moveTo(self: *Self, to: usize, extend: bool) void {
            if (extend) {
                if (self.anchor == null) self.anchor = self.at();
            } else {
                self.anchor = null;
            }
            self.moveCaret(to);
        }

        /// Put the selected text on the clipboard.
        fn copySelection(self: *const Self) void {
            const sel = self.selection() orelse return;
            var z: [size + 1]u8 = undefined;
            const n = sel[1] - sel[0];
            @memcpy(z[0..n], self.buf[sel[0]..sel[1]]);
            z[n] = 0;
            rl.setClipboardText(z[0..n :0]);
        }

        fn slice(self: *const Self) []const u8 {
            return self.buf[0..self.len];
        }

        /// The caret's byte offset.
        fn at(self: *const Self) usize {
            return if (self.caret) |c| @min(c, self.len) else self.len;
        }

        fn moveCaret(self: *Self, to: usize) void {
            self.caret = if (to >= self.len) null else to;
        }

        /// The start of the character before byte `i`.
        fn prevChar(self: *const Self, i: usize) usize {
            if (i == 0) return 0;
            var j = i - 1;
            while (j > 0 and (self.buf[j] & 0xC0) == 0x80) j -= 1;
            return j;
        }

        /// The byte after the character at `i`.
        fn nextChar(self: *const Self, i: usize) usize {
            if (i >= self.len) return self.len;
            var j = i + 1;
            while (j < self.len and (self.buf[j] & 0xC0) == 0x80) j += 1;
            return j;
        }

        fn cut(self: *Self, from: usize, to: usize) void {
            std.mem.copyForwards(u8, self.buf[from .. self.len - (to - from)], self.buf[to..self.len]);
            self.len -= to - from;
        }

        /// Add typed characters, and take Backspace, Delete, the arrows,
        /// Home and End (with Shift to select), and Ctrl+A, C, X and V (Cmd
        /// on macOS), up to `max_len` bytes. Returns true if the text
        /// changed.
        fn takeKeys(self: *Self, max_len: usize) bool {
            typed_this_frame = true;
            const limit = @min(max_len, self.buf.len);
            var changed = false;
            while (true) {
                const c = rl.charPressed();
                if (c == 0) break;
                // The first character replaces the selection.
                changed = self.deleteSelection() or changed;
                changed = self.append(c, limit) or changed;
            }
            const shift = rl.keyDown(rl.key_left_shift) or rl.keyDown(rl.key_right_shift);
            const caret = self.at();
            if (rl.keyPressedOrRepeat(rl.key_backspace)) {
                if (self.deleteSelection()) {
                    changed = true;
                } else if (caret > 0) {
                    // Remove one whole UTF-8 character.
                    const from = self.prevChar(caret);
                    self.cut(from, caret);
                    self.moveCaret(from);
                    changed = true;
                }
            } else if (rl.keyPressedOrRepeat(rl.key_delete)) {
                if (self.deleteSelection()) {
                    changed = true;
                } else if (caret < self.len) {
                    self.cut(caret, self.nextChar(caret));
                    self.moveCaret(caret);
                    changed = true;
                }
            } else if (rl.keyPressedOrRepeat(rl.key_left)) {
                // Without Shift, Left goes to the start of a selection.
                const sel = if (shift) null else self.selection();
                self.moveTo(if (sel) |range| range[0] else self.prevChar(caret), shift);
            } else if (rl.keyPressedOrRepeat(rl.key_right)) {
                const sel = if (shift) null else self.selection();
                self.moveTo(if (sel) |range| range[1] else self.nextChar(caret), shift);
            } else if (rl.keyPressed(rl.key_home)) {
                self.moveTo(0, shift);
            } else if (rl.keyPressed(rl.key_end)) {
                self.moveTo(self.len, shift);
            }
            if (!commandKeyDown()) return changed;
            if (rl.keyPressed(rl.key_a)) {
                self.selectAll();
            } else if (rl.keyPressed(rl.key_c)) {
                self.copySelection();
            } else if (rl.keyPressed(rl.key_x)) {
                self.copySelection();
                changed = self.deleteSelection() or changed;
            } else if (rl.keyPressed(rl.key_v)) {
                if (rl.clipboardText()) |clip| {
                    changed = self.deleteSelection() or changed;
                    const text = std.mem.span(clip);
                    var view = std.unicode.Utf8View.init(text) catch return changed;
                    var it = view.iterator();
                    while (it.nextCodepoint()) |c| {
                        if (c < 0x20) continue; // no line breaks or tabs
                        if (!self.append(c, limit)) break;
                        changed = true;
                    }
                }
            }
            return changed;
        }

        fn append(self: *Self, c: u21, limit: usize) bool {
            var encoded: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c, &encoded) catch return false;
            if (self.len + n > limit) return false;
            const caret = self.at();
            std.mem.copyBackwards(u8, self.buf[caret + n .. self.len + n], self.buf[caret..self.len]);
            @memcpy(self.buf[caret .. caret + n], encoded[0..n]);
            self.len += n;
            if (self.caret != null) self.caret = caret + n;
            return true;
        }
    };
}

const EditorFocus = enum { none, name, hex };
/// A question shown over the palette editor.
const EditorModal = enum { none, export_choice, import_question };

/// A palette file being imported. It goes one palette at a time, pausing
/// to ask when a name is already used.
const ImportQueue = struct {
    items: [palette_mod.max_palettes]palette_mod.Palette = undefined,
    len: usize = 0,
    /// The palette to import next (or being asked about).
    next: usize = 0,
    added: usize = 0,
    replaced: usize = 0,
    skipped: usize = 0,
    /// Identical to one already here, so left alone without asking.
    same: usize = 0,
    /// The library was full, so the rest were left out.
    full: bool = false,
    /// "Do this for the rest" is ticked.
    for_rest: bool = false,
    /// The answer to every remaining name question, once given with
    /// "Do this for the rest".
    answer_all: ?palette_store.ImportChoice = null,
    /// The palette added or replaced last, to select when done.
    last: ?usize = null,
    /// The file's name, for messages.
    source_buf: [96]u8 = undefined,
    source_len: usize = 0,

    fn source(self: *const ImportQueue) []const u8 {
        return self.source_buf[0..self.source_len];
    }
};
/// What the mouse is dragging in the palette editor: the shade square, the
/// hue bar, or a swatch being moved.
const EditorDrag = enum { none, shade, hue, swatch };

const PaletteEditor = struct {
    /// Index in `App.palettes`.
    selected: usize = 0,
    /// The swatch being edited.
    color: usize = 0,
    /// The date rule being edited.
    rule: usize = 0,
    list_scroll: f32 = 0,
    focus: EditorFocus = .none,
    name: TextField = .{},
    hex: TextField = .{},
    drag: EditorDrag = .none,
    /// Where a swatch drag started; it moves the swatch only once the
    /// mouse has gone a few pixels, so a click just selects.
    drag_start: rl.Vector2 = .{ .x = 0, .y = 0 },
    drag_moving: bool = false,
    /// The day to check which palette Seasonal picks; null means today.
    check_date: ?calendar.Date = null,
    /// The edited color as hue, saturation and value, kept separately so the
    /// hue isn't lost while the color is gray or black.
    hsv: palette_mod.Hsv = .{ .h = 0, .s = 0, .v = 0 },
    /// Something changed since `palettes.json` was last saved.
    dirty: bool = false,
    /// The text box was focused by code this frame (after New or Duplicate),
    /// so this frame's click doesn't count as a click elsewhere.
    focus_set_by_code: bool = false,
    /// Select the whole text of the focused box next frame, so typing
    /// replaces it.
    select_all: bool = false,
    modal: EditorModal = .none,
    /// A palette file being imported, owned by the editor.
    import: ?*ImportQueue = null,
};

/// What the palette editor's preview draws: made-up folders, at least one
/// per kind of file, and two files. Sorted by size, largest first.
const PreviewItem = struct { name: []const u8, size: u64, is_dir: bool, kind: file_types.Kind };
const preview_sample = blk: {
    const gb: u64 = 1024 * 1024 * 1024;
    const mb: u64 = 1024 * 1024;
    break :blk [_]PreviewItem{
        .{ .name = "Videos", .size = 9 * gb, .is_dir = true, .kind = .video },
        .{ .name = "Photos", .size = 5 * gb, .is_dir = true, .kind = .images },
        .{ .name = "Games", .size = 3 * gb + 400 * mb, .is_dir = true, .kind = .programs },
        .{ .name = "pagefile.sys", .size = 2 * gb + 500 * mb, .is_dir = false, .kind = .other },
        .{ .name = "Music", .size = 2 * gb + 200 * mb, .is_dir = true, .kind = .audio },
        .{ .name = "Backups", .size = 1 * gb + 600 * mb, .is_dir = true, .kind = .disk_images },
        .{ .name = "Projects", .size = 1 * gb + 100 * mb, .is_dir = true, .kind = .code },
        .{ .name = "Documents", .size = 700 * mb, .is_dir = true, .kind = .documents },
        .{ .name = "Downloads", .size = 450 * mb, .is_dir = true, .kind = .archives },
        .{ .name = "Mail", .size = 380 * mb, .is_dir = true, .kind = .documents },
        .{ .name = "setup.zip", .size = 300 * mb, .is_dir = false, .kind = .archives },
        .{ .name = "Podcasts", .size = 260 * mb, .is_dir = true, .kind = .audio },
        .{ .name = "Desktop", .size = 200 * mb, .is_dir = true, .kind = .images },
        .{ .name = "Recordings", .size = 150 * mb, .is_dir = true, .kind = .video },
    };
};

const month_names = [_][:0]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
const weekday_names = [_][:0]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };
const nth_names = [_][:0]const u8{ "1st", "2nd", "3rd", "4th", "5th" };

/// Keyboard focus: Tab and Shift+Tab move it between the controls of the
/// screen or dialog on top, and Enter or Space presses the focused one.
/// Controls register themselves with `App.focusable` as they are drawn,
/// so focus is the index of a control in drawing order; Tab steps through
/// them in reading order instead (see `layout.readingOrder`).
const Focus = struct {
    /// Controls past this many in one layer can't take focus.
    const max = 256;

    index: ?usize = null,
    /// The layer `index` belongs to; focus is dropped when it changes.
    layer: u32 = 0,
    /// Controls registered so far this frame.
    count: usize = 0,
    boxes: [max]layout.Box = undefined,
    enabled: [max]bool = undefined,
    /// Tab (1) or Shift+Tab (-1) this frame; applied once all controls are in.
    step: i2 = 0,
    /// Enter or Space this frame, for the focused control.
    press: bool = false,
    /// Where the focused control was drawn this frame.
    ring: ?rl.Rectangle = null,
};

/// What `App.focusable` tells a control.
const FocusHit = struct {
    /// It has keyboard focus, so it can look as it does under the mouse.
    focused: bool = false,
    /// Enter or Space pressed it this frame.
    pressed: bool = false,
};

/// Which (if any) layer is on top of the main screen and owns input.
const Overlay = enum { none, menu, bar_menu, about, confirm, deleting, palettes, settings, analysis, apps, files, types, old, find, dupes, changes, move, move_back, moving, manager_dialog };

/// The menus along the top of the window.
const BarMenu = enum { file, edit, tools, help };
const bar_menu_titles = [_][:0]const u8{ "File", "Edit", "Tools", "Help" };

/// The key menu shortcuts use: Cmd on macOS, Ctrl elsewhere.
const command_key = if (builtin.os.tag == .macos) "Cmd" else "Ctrl";

fn commandKeyDown() bool {
    if (builtin.os.tag == .macos) return rl.keyDown(rl.key_left_super) or rl.keyDown(rl.key_right_super);
    return rl.keyDown(rl.key_left_control) or rl.keyDown(rl.key_right_control);
}

/// What a menu bar item does.
const BarAction = enum { export_folder, quit, settings, analyze, changes, apps, files, types, old, find, dupes, file_manager, about };

/// One side of the File Manager.
const FmPane = struct {
    folder: ?filemgr.Folder = null,
    /// Which items are selected, one per entry.
    marks: []bool = &.{},
    /// The row the arrow keys move from.
    cursor: ?usize = null,
    /// Where a Shift-click or Shift-arrow run starts.
    anchor: ?usize = null,
    scroll: f32 = 0,
    /// Scroll the cursor's row into view next frame.
    reveal: bool = false,
    /// The folder being listed, on its own thread. The old one stays on
    /// show until it's ready.
    job: ?*filemgr.ListJob = null,
    /// When the listing started, to show "Loading" only if it is slow.
    job_started: f64 = 0,
    /// The list's place in the Tab order, so Left and Right can move the
    /// focus ring to the other side's list.
    focus_slot: ?usize = null,
    /// The column this side is sorted by, kept as folders change.
    sort: filemgr.Sort = .{},
    /// Only names that match this are listed (see `search.matches`).
    /// Cleared on going to another folder.
    filter: TextBuffer(64) = .{},
    /// How many entries match the filter. They come first in the folder's
    /// entries, so the list shows `entries[0..shown]`.
    shown: usize = 0,
    /// Search subfolders: the filter looks through this folder and every
    /// folder under it, straight from the disk.
    deep: bool = false,
    /// `folder` holds search results, whose names are paths from
    /// `folder.path` ("Photos/2024/beach.jpg").
    results: bool = false,
    /// The search under way, on its own thread.
    search: ?*filemgr.SearchJob = null,
    /// When to start a search, a moment after the last key (0: none due).
    search_due: f64 = 0,
    /// When the results on show were last brought up to date, and how many
    /// of the search's matches they hold.
    search_shown_at: f64 = 0,
    search_shown: usize = 0,
    /// How the last search went, for the status line.
    search_folders: u64 = 0,
    search_capped: bool = false,
    search_stopped: bool = false,
};

/// What the File Manager shows over its screen.
const FmDialog = enum { none, menu, rename, batch_rename, new_folder, confirm_delete, conflict, transfer, recycle };

/// The Batch Rename dialog. The search, replacement and options stay as
/// they were for the next time it opens.
const FmBatch = struct {
    search: TextBuffer(255) = .{},
    replace: TextBuffer(255) = .{},
    /// The text box being typed in.
    typing: enum { search, replace } = .search,
    use_regex: bool = false,
    match_case: bool = false,
    all_matches: bool = true,
    apply_to: batch_rename.ApplyTo = .name_and_extension,
    case: batch_rename.Case = .none,
    only_changes: bool = false,
    scroll: f32 = 0,
    /// The items being renamed and the rest of the folder, copied so a
    /// reload doesn't pull them away. Freed with `arena`.
    arena: ?std.heap.ArenaAllocator = null,
    dir: []const u8 = "",
    items: []batch_rename.Item = &.{},
    others: [][]const u8 = &.{},
    preview: ?batch_rename.Preview = null,
    /// The text or options changed: work out the names again.
    stale: bool = true,
    /// Why a red name can't be used, for its tooltip, which is drawn
    /// after the dialog.
    tip_buf: [160]u8 = undefined,

    fn free(self: *FmBatch) void {
        if (self.preview) |*p| p.deinit();
        self.preview = null;
        if (self.arena) |*a| a.deinit();
        self.arena = null;
        self.items = &.{};
        self.others = &.{};
    }
};

/// The last rename, to undo with Ctrl+Z: the folder, and each new name
/// with the name it had.
const FmUndo = struct {
    arena: std.heap.ArenaAllocator,
    dir: []const u8,
    pairs: []batch_rename.Pair,
};

/// A copy or move waiting for answers about names already taken.
const FmPending = struct {
    arena: std.heap.ArenaAllocator,
    op: filemgr.Op,
    destination: []const u8,
    items: []filemgr.Item,
    /// The item being asked about.
    next: usize = 0,
    for_rest: bool = false,
};

/// A copy or move running, with the memory its items live in.
const FmTransfer = struct {
    arena: std.heap.ArenaAllocator,
    job: filemgr.Transfer,
};

/// A press on a selected row, which becomes a drag once the mouse moves.
const FmPress = struct {
    pane: usize,
    x: f32,
    y: f32,
    dragging: bool = false,
    /// Pressed on a row already in a larger selection: if this turns out
    /// to be a plain click, not a drag, only that row stays selected.
    select_only: ?usize = null,
};

/// Where a drag would drop: into a side's folder, or a folder row in it.
const FmDropTarget = struct {
    pane: usize,
    row: ?usize = null,
};

/// The File Manager screen: two sides, and what is going on between them.
const Manager = struct {
    panes: [2]FmPane = .{ .{}, .{} },
    /// The side the buttons and keys act on.
    active: usize = 0,
    /// The screen to go back to on Close.
    return_mode: Mode,
    dialog: FmDialog = .none,
    /// The name typed for Rename or New Folder.
    name: TextBuffer(255) = .{},
    /// The item being renamed (owned), and for a search result, the
    /// folder it is in (owned; empty for the folder on show).
    rename_from: []u8 = &.{},
    rename_dir: []u8 = &.{},
    batch: FmBatch = .{},
    undo: ?FmUndo = null,
    /// Folder sizes measured so far, and the folders being measured.
    sizes: folder_sizes.Measurer,
    pending: ?FmPending = null,
    transfer: ?*FmTransfer = null,
    recycle: ?*filemgr.RecycleJob = null,
    last_click_time: f64 = -1,
    last_click_row: ?usize = null,
    last_click_pane: usize = 0,
    /// The right-click menu: where it opens, and whether it is for the
    /// selected items or the folder itself (a click on empty space).
    menu_x: f32 = 0,
    menu_y: f32 = 0,
    menu_on_items: bool = false,
    /// Opened this frame: the click that opened it is not a click outside.
    menu_fresh: bool = false,
    /// Opened from the keyboard: the first item takes the focus.
    menu_keyboard: bool = false,
    /// The side whose filter box is being typed in.
    filter_typing: ?usize = null,
    /// Enter or Down just left a filter for its list, which mustn't act
    /// on the same key press.
    filter_handoff: bool = false,
    /// The mouse held down on selected items, maybe dragging them.
    press: ?FmPress = null,
    /// Where the items being dragged would go, worked out as the sides
    /// are drawn.
    drop: ?FmDropTarget = null,
};

/// The tabs of the Settings dialog.
const SettingsTab = enum { general, visualization, theme };
const settings_tab_labels = [_][:0]const u8{ "General", "Visualization", "Theme" };

/// The right-click menu: what was clicked and where to draw the menu.
const MenuState = struct {
    target: ChildSnapshot,
    x: f32,
    y: f32,
};

/// A pending "Move to Recycle Bin?" (or Trash) confirmation. Owns `path`.
const ConfirmState = struct {
    target: ChildSnapshot,
    path: []u8,
};

/// A Recycle Bin operation running on its own thread, so the window keeps
/// redrawing while Windows works (and shows its own progress or prompts).
const DeleteJob = struct {
    gpa: std.mem.Allocator,
    io: Io,
    target: ChildSnapshot,
    path: []u8,
    owner: ?*anyopaque,
    /// Local time when the delete was confirmed, for the Linux Trash.
    local_seconds: i64,
    /// Set when the running scan was inside the folder and has been told to
    /// back out of it (`Scan.abandon`). The job waits for that first, since
    /// Windows won't move a folder the scanner has open.
    leaving_scan: ?*scanner.Scan = null,
    thread: std.Thread = undefined,
    done: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    outcome: shell.RecycleOutcome = .unsupported,

    /// Longest wait for the scanner to leave the folder. It checks between
    /// entries, so this is only reached if the disk stalls; the delete then
    /// goes ahead and Windows reports anything it couldn't move.
    const leave_timeout_ms = 3000;
    const leave_poll_ms = 5;

    fn run(job: *DeleteJob) void {
        if (job.leaving_scan) |active| {
            var waited: u32 = 0;
            while (active.workerInside(job.target.node) and waited < leave_timeout_ms) : (waited += leave_poll_ms) {
                job.io.sleep(.fromMilliseconds(leave_poll_ms), .awake) catch break;
            }
        }
        job.outcome = shell.moveToRecycleBin(job.gpa, job.io, job.path, job.owner, job.local_seconds);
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
    /// Folders the scan left part-scanned because they were being deleted,
    /// and the delete didn't happen (cancelled or failed). Each is scanned
    /// again once the scan finishes, so its size is right.
    pending_rescans: std.ArrayList(*Node) = .empty,
    /// The local time zone's offset from UTC, for showing scan times.
    utc_offset: i64,
    /// Windows' app mode as last read, for the System theme.
    system_light: bool = false,
    /// Windows' contrast theme colors as last read, or null when no
    /// contrast theme is on. Used by the System theme.
    system_contrast: ?system_theme.ContrastColors = null,
    /// When to read Windows' app mode again.
    next_system_check: f64 = 0,
    /// The theme the title bar was last colored for.
    title_bar_theme: ?*const Theme = null,
    typo: Typography,
    settings_open: bool = false,
    settings_tab: SettingsTab = .general,
    /// The menu bar menu that is open, if any.
    bar_menu: ?BarMenu = null,
    /// The item picked with the arrow keys in the open menu, if any.
    bar_highlight: ?usize = null,
    /// Keyboard focus in the screen or dialog on top.
    focus: Focus = .{},
    about_open: bool = false,
    /// Set by File > Quit; the main loop ends after this frame.
    quit: bool = false,
    /// Every tile palette: built-ins (with any changes) and ones made in the
    /// editor. Saved in `palettes.json`.
    palettes: palette_mod.Library = palette_mod.Library.init(),
    /// The palette editor, opened from Settings; null when closed.
    editor: ?PaletteEditor = null,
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
    /// The row picked with the keyboard or by clicking a file. Only
    /// compared with the rows, never read, so it can't dangle.
    list_selected: ?*Node = null,
    /// Scroll the picked row into view on the next draw.
    list_reveal: bool = false,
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
    tm_circles: std.ArrayList(circle_pack.Circle) = .empty,
    tm_work: std.ArrayList(circle_pack.Work) = .empty,
    /// What `tm_circles` was packed from, so a frame with the same sizes
    /// and panel reuses it.
    tm_circles_key: u64 = 0,

    list_scroll: f32 = 0,

    menu: ?MenuState = null,
    /// Cleanup suggestions, while their dialog is open.
    analysis: ?AnalysisState = null,
    /// Installed apps, while their dialog is open.
    installed: ?AppsState = null,
    /// The largest files, while their dialog is open.
    largest_files: ?FilesState = null,
    old_files: ?OldState = null,
    /// File Types: how much space each kind of file takes.
    file_types: ?largest_mod.Report = null,
    /// Find by Name, while open.
    find: ?FindState = null,
    /// What was last searched for, kept so reopening Find shows it again.
    find_query: TextField = .{},
    /// How the last whole-drive scan compares with the one before it.
    changes: ?ChangesState = null,
    changes_open: bool = false,
    /// The duplicate file search, while its dialog is open.
    dupes: ?*DupesState = null,
    confirm: ?ConfirmState = null,
    delete_job: ?*DeleteJob = null,
    move_dialog: ?MoveDialog = null,
    move_back_dialog: ?MoveBackDialog = null,
    move_job: ?*MoveJob = null,
    manager: ?*Manager = null,
    notice: ?Notice = null,

    /// Call after the window exists (fonts need a GL context).
    pub fn init(gpa: std.mem.Allocator, io: Io) !App {
        var roots_arena = std.heap.ArenaAllocator.init(gpa);
        errdefer roots_arena.deinit();
        const roots = try drives.enumerate(roots_arena.allocator(), io);
        const loaded = loadConfig();
        var app: App = .{
            .gpa = gpa,
            .io = io,
            .roots_arena = roots_arena,
            .roots = roots,
            .settings = loaded.settings,
            .history = loaded.history,
            .utc_offset = history_mod.localUtcOffset(),
            .typo = Typography.init(loaded.settings),
        };
        app.loadPalettes();
        return app;
    }

    /// Read `palettes.json`, if there is one. If it can't be read, keep the
    /// built-in palettes and say why, rather than failing to start.
    fn loadPalettes(self: *App) void {
        var path_buf: [1024]u8 = undefined;
        const path = settingsPathNamed(&path_buf, palette_store.file_name) orelse return;
        if (!rl.fileExists(path.ptr)) return;
        const text = rl.loadFileText(path.ptr) orelse return;
        defer rl.unloadFileText(text);
        var problem: palette_store.Problem = .{};
        palette_store.apply(&self.palettes, self.gpa, std.mem.span(text), &problem) catch {
            // Keep a copy, since the next save replaces palettes.json.
            var copy_buf: [1024]u8 = undefined;
            const kept = if (settingsPathNamed(&copy_buf, palette_store.damaged_file_name)) |copy|
                rl.saveFileText(copy.ptr, std.mem.span(text))
            else
                false;
            if (kept) {
                self.notify(.failure, "Couldn't read palettes.json", .{}, "{s} Using the built-in palettes. A copy was kept as {s}.", .{ problem.text(), palette_store.damaged_file_name });
            } else {
                self.notify(.failure, "Couldn't read palettes.json", .{}, "{s} Using the built-in palettes.", .{problem.text()});
            }
        };
    }

    /// Write the changed and new palettes to `palettes.json`.
    fn savePalettes(self: *App) void {
        var path_buf: [1024]u8 = undefined;
        const path = settingsPathNamed(&path_buf, palette_store.file_name) orelse return;
        var changed: [palette_mod.max_palettes]palette_mod.Palette = undefined;
        const count = palette_store.changedPalettes(&self.palettes, &changed);
        // Nothing to save and no file yet: don't create an empty one.
        if (count == 0 and !rl.fileExists(path.ptr)) return;
        const buf = self.gpa.alloc(u8, palette_store.max_file_size) catch {
            self.notify(.failure, "Couldn't save palettes", .{}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(buf);
        const text = palette_store.format(buf[0 .. buf.len - 1], changed[0..count], true) orelse {
            self.notify(.failure, "Couldn't save palettes", .{}, "There is too much to save.", .{});
            return;
        };
        buf[text.len] = 0;
        if (!rl.saveFileText(path.ptr, buf[0..text.len :0])) {
            self.notify(.failure, "Couldn't save palettes", .{}, "Couldn't write {s}.", .{palette_store.file_name});
        }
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
        // A move can't be stopped halfway safely; let it finish or undo.
        if (self.move_job) |move| {
            move.job.requestCancel();
            move.thread.join();
            self.freeMoveJob(move);
            self.move_job = null;
        }
        self.closeMoveDialog();
        self.closeMoveBackDialog();
        self.closeConfirm();
        self.closeAnalysis();
        self.closeApps();
        self.closeFiles();
        self.closeFind();
        self.closeOld();
        self.closeTypes();
        self.closeDupes();
        self.clearChanges();
        if (self.scan) |active| active.deinit();
        self.typo.deinit();
        self.nav.deinit(self.gpa);
        self.pending_rescans.deinit(self.gpa);
        self.view_cache.deinit(self.gpa);
        self.tm_entries.deinit(self.gpa);
        self.tm_sizes.deinit(self.gpa);
        self.tm_rects.deinit(self.gpa);
        self.tm_circles.deinit(self.gpa);
        self.tm_work.deinit(self.gpa);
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
        self.pending_rescans.clearRetainingCapacity();
        self.clearChanges();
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
                const now = Io.Timestamp.now(self.io, .real).toSeconds();
                self.history.set(key, now);
                self.saveConfig();
                self.takeSnapshot(key, now);
            },
        }
        self.pending_history_key = null;
    }

    fn rescanLater(self: *App, node: *Node) void {
        self.pending_rescans.append(self.gpa, node) catch {
            self.notify(.failure, "\"{s}\" was only partly scanned", .{node.name}, "Use Rescan Folder on it once the scan finishes.", .{});
        };
    }

    /// Once the scan finishes, rescan the next folder it left part-scanned
    /// for a delete that didn't happen. Runs after `recordFinishedScan`,
    /// which must see the finished whole-drive scan first.
    fn runPendingRescan(self: *App) void {
        if (self.pending_rescans.items.len == 0) return;
        const active = self.scan orelse {
            self.pending_rescans.clearRetainingCapacity();
            return;
        };
        switch (active.phase()) {
            .idle, .scanning => return,
            // The whole tree is incomplete anyway.
            .cancelled, .failed => {
                self.pending_rescans.clearRetainingCapacity();
                return;
            },
            .done => {},
        }
        // An earlier rescan may have replaced a folder's contents, unlinking
        // ones listed after it; skip those.
        const node = while (self.pending_rescans.pop()) |n| {
            if (isLinked(n)) break n;
        } else return;

        // Its old contents are about to be unlinked: step out of it if it is
        // open, and drop everything that points into it.
        for (self.nav.items, 0..) |n, i| {
            if (n == node) {
                self.nav.shrinkRetainingCapacity(i + 1);
                break;
            }
        }
        self.menu = null;
        self.closeConfirm();
        self.view_cache.clearRetainingCapacity();
        self.invalidateCache();
        active.rescan(node) catch {
            self.notify(.failure, "Couldn't rescan \"{s}\"", .{node.name}, "Use Rescan Folder to update its size.", .{});
        };
    }

    /// True if `node` is still in the tree: each folder above it lists it.
    /// Only call while no scan is running.
    fn isLinked(node: *Node) bool {
        var cursor = node;
        while (cursor.parent) |parent| : (cursor = parent) {
            if (std.mem.indexOfScalar(*Node, parent.children.items, cursor) == null) return false;
        }
        return true;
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

    /// Write a JSON summary of the open folder to `app_paths.exportDir()` (next
    /// to the app, or Downloads for the Store version) and show it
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
        const out_path = printZ(&path_buf, "{s}{s}", .{ app_paths.exportDir(), file_name });

        if (file_name.len == 0 or out_path.len == 0 or !rl.saveFileText(out_path.ptr, text_z)) {
            self.notify(.failure, "Couldn't save the export", .{}, "{s} may not be writable.", .{if (app_paths.isPackaged()) "The Downloads folder" else "The app's folder"});
            return;
        }

        var size_buf: [32]u8 = undefined;
        self.notify(
            .success,
            "Exported \"{s}\"",
            .{node.name},
            "{s} ({s}) is {s}.",
            .{ file_name, format.bytes(&size_buf, text_z.len), if (app_paths.isPackaged()) "in Downloads" else "next to the app" },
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
        self.list_selected = null;
    }

    fn navToIndex(self: *App, index: usize) void {
        if (index + 1 >= self.nav.items.len) return;
        // Pick the folder on the way back down, as going Up does.
        self.list_selected = self.nav.items[index + 1];
        self.nav.shrinkRetainingCapacity(index + 1);
        self.invalidateCache();
        self.list_scroll = 0;
        self.list_reveal = true;
    }

    /// Go to the parent folder, with the folder just left picked so the
    /// keyboard carries on from there.
    fn navUp(self: *App) void {
        if (self.nav.items.len > 1) {
            self.list_selected = self.nav.pop();
            self.invalidateCache();
            self.list_scroll = 0;
            self.list_reveal = true;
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
        self.pollMoveJob();
        self.pollManagerJobs();
        self.recordFinishedScan();
        self.runPendingRescan();

        // An overlay that opens during this frame must not also react to the
        // click that opened it (e.g. read it as "clicked outside, close").
        // So each layer only takes input if it was already on top when the
        // frame started.
        const top_at_start = self.overlay();
        self.beginFocus(top_at_start);

        input_enabled = top_at_start == .none;
        keys_enabled = input_enabled;
        self.button_tip = null;
        switch (self.mode) {
            .picker => self.drawPicker(),
            .browsing => self.drawBrowser(),
            .manager => self.drawManager(),
        }
        self.drawMenuBar();
        self.takeShortcuts(top_at_start);

        self.drawFooter();

        self.takeDroppedFiles(top_at_start);

        const top_now = self.overlay();
        input_enabled = top_now == top_at_start;
        // Menus have their own keys (arrows and Enter).
        keys_enabled = input_enabled and top_now != .menu and top_now != .bar_menu;
        switch (top_now) {
            .none => {},
            .menu => self.drawMenu(),
            .bar_menu => self.drawBarMenu(),
            .about => self.drawAbout(),
            .confirm => self.drawConfirm(),
            .deleting => self.drawDeleting(),
            .palettes => self.drawPaletteEditor(),
            .settings => self.drawSettings(),
            .analysis => self.drawAnalysis(),
            .apps => self.drawApps(),
            .files => self.drawFiles(),
            .types => self.drawTypes(),
            .old => self.drawOld(),
            .find => self.drawFind(),
            .dupes => self.drawDupes(),
            .changes => self.drawChanges(),
            .move => self.drawMoveDialog(),
            .move_back => self.drawMoveBackDialog(),
            .moving => self.drawMoving(),
            .manager_dialog => self.drawManagerDialog(),
        }
        input_enabled = true;
        keys_enabled = false;
        self.endFocus();

        // Last, so a tooltip shows above any dialog its button is in.
        self.drawButtonTip();
        self.drawLinkSpinner();
        self.drawNotice();
        rl.endDrawing();
    }

    // --- keyboard focus ------------------------------------------------------

    /// Read this frame's focus keys before anything is drawn.
    fn beginFocus(self: *App, top: Overlay) void {
        const f = &self.focus;
        const layer = @as(u32, @intFromEnum(top)) * mode_count + @intFromEnum(self.mode);
        if (layer != f.layer) {
            f.index = null;
            f.layer = layer;
        }
        typed_last_frame = typed_this_frame;
        typed_this_frame = false;
        f.count = 0;
        f.ring = null;
        f.step = 0;
        f.press = false;
        if (top == .menu or top == .bar_menu) return;

        // A click hides the ring, as in other apps; Tab brings it back.
        if (rl.mousePressedLeft()) {
            f.index = null;
            return;
        }
        const alt = rl.keyDown(rl.key_left_alt) or rl.keyDown(rl.key_right_alt);
        if (rl.keyPressedOrRepeat(rl.key_tab) and !alt and !commandKeyDown()) {
            const shift = rl.keyDown(rl.key_left_shift) or rl.keyDown(rl.key_right_shift);
            f.step = if (shift) -1 else 1;
            return;
        }
        if (f.index == null) return;
        const space = rl.keyPressed(rl.key_space) and !typed_last_frame;
        if (rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter) or space) {
            f.press = true;
        } else if (top == .none and rl.keyPressed(rl.key_escape)) {
            f.index = null;
        }
    }

    /// Register a control that Tab can reach, drawn at `r`. Call it every
    /// frame the control is drawn, whether or not it was clicked, so the
    /// controls keep their places in the order.
    fn focusable(self: *App, r: rl.Rectangle, enabled: bool) FocusHit {
        if (!keys_enabled) return .{};
        const f = &self.focus;
        const i = f.count;
        f.count += 1;
        if (i >= Focus.max) return .{};
        f.boxes[i] = .{ .x = r.x, .y = r.y, .w = r.width, .h = r.height };
        f.enabled[i] = enabled;
        if (f.index != i or !enabled) return .{};
        f.ring = r;
        return .{ .focused = true, .pressed = f.press };
    }

    /// True while a control has keyboard focus, so Enter belongs to it.
    fn hasFocus(self: *const App) bool {
        return self.focus.index != null;
    }

    /// After everything is drawn: move focus for Tab, then draw the ring.
    fn endFocus(self: *App) void {
        const f = &self.focus;
        const n = @min(f.count, Focus.max);
        if (f.index) |i| {
            if (i >= n or !f.enabled[i]) {
                f.index = null;
                f.ring = null;
            }
        }
        if (f.step != 0 and n > 0) {
            var order: [Focus.max]usize = undefined;
            var on: [Focus.max]bool = undefined;
            layout.readingOrder(f.boxes[0..n], order[0..n]);
            var at: ?usize = null;
            for (order[0..n], 0..) |control, place| {
                on[place] = f.enabled[control];
                if (f.index == control) at = place;
            }
            f.index = if (layout.stepFocus(on[0..n], at, f.step)) |place| order[place] else null;
            f.ring = if (f.index) |i| .{ .x = f.boxes[i].x, .y = f.boxes[i].y, .width = f.boxes[i].w, .height = f.boxes[i].h } else null;
        }
        if (f.ring) |r| self.drawFocusRing(r);
    }

    /// Page Up, Page Down, Home and End scroll a dialog's list, so rows
    /// past the bottom can be reached from the keyboard. The caller clamps.
    fn keyScroll(scroll: *f32, page: f32) void {
        if (!keys_enabled) return;
        if (rl.keyPressedOrRepeat(rl.key_page_down)) {
            scroll.* += page * 0.9;
        } else if (rl.keyPressedOrRepeat(rl.key_page_up)) {
            scroll.* -= page * 0.9;
        } else if (typed_this_frame) {
            // Home and End move the caret in the text box being typed in.
        } else if (rl.keyPressed(rl.key_home)) {
            scroll.* = 0;
        } else if (rl.keyPressed(rl.key_end)) {
            scroll.* = std.math.floatMax(f32);
        }
    }

    /// 1 while the banner is fully tall just after launch, easing to 0.
    fn footerExpansion() f32 {
        return layout.bannerExpansion(rl.time(), footer_hold_seconds, footer_shrink_seconds);
    }

    /// Whether to show the Ko-fi banner. The Store build leaves it out:
    /// the Store doesn't allow payment links outside its own.
    fn showFooter() bool {
        return !app_paths.isPackaged();
    }

    /// Height of the support banner along the bottom of the window. The
    /// screens above it use this too, so they resize as it settles. Zero
    /// when the banner is hidden.
    fn footerHeight(self: *const App) f32 {
        if (!showFooter()) return 0;
        const extra = (base_footer_tall_h - base_footer_h) * footerExpansion();
        return @round(self.s(base_footer_h + extra));
    }

    /// The support banner: a line of text and a link that opens in the
    /// browser. Drawn under any open dialog, so it dims and stops reacting
    /// to clicks along with the rest of the screen.
    fn drawFooter(self: *App) void {
        if (!showFooter()) return;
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
        if (self.focusable(link, true).pressed) self.openLink(support_url);
        self.typo.drawCentered(support_url, x, top, h, size, if (hovered) theme.text else theme.accent);
        if (hovered) {
            const underline_y = @round(top + (h + self.typo.pxF(size)) / 2 + self.s(1));
            rl.drawLine(.{ .x = x, .y = underline_y }, .{ .x = x + url_w, .y = underline_y }, 1, theme.text);
            if (clicked()) self.openLink(support_url);
        }
    }

    fn overlay(self: *const App) Overlay {
        if (self.move_job != null) return .moving;
        if (self.manager) |m| {
            if (m.dialog != .none) return .manager_dialog;
        }
        if (self.delete_job != null) return .deleting;
        if (self.confirm != null) return .confirm;
        if (self.move_dialog != null) return .move;
        if (self.move_back_dialog != null) return .move_back;
        if (self.editor != null) return .palettes;
        if (self.settings_open) return .settings;
        if (self.analysis != null) return .analysis;
        if (self.installed != null) return .apps;
        if (self.largest_files != null) return .files;
        if (self.file_types != null) return .types;
        if (self.old_files != null) return .old;
        if (self.find != null) return .find;
        if (self.dupes != null) return .dupes;
        if (self.changes_open) return .changes;
        if (self.about_open) return .about;
        if (self.bar_menu != null) return .bar_menu;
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
        if (self.settings.theme == .system and clock >= self.next_system_check) {
            self.system_light = system_theme.appsUseLightTheme() orelse false;
            self.system_contrast = system_theme.contrastColors();
            self.next_system_check = clock + system_check_seconds;
        }
        if (self.windowsContrast()) |colors| {
            // A Windows contrast theme: draw with its colors, as Windows
            // asks apps to. Windows draws the title bar itself.
            contrast_theme = themeFromContrast(colors);
            theme = &contrast_theme;
            self.title_bar_theme = theme;
            return;
        }
        const light = switch (self.settings.theme) {
            .dark => false,
            .light => true,
            .system => self.system_light,
        };
        theme = if (light) &light_theme else &dark_theme;
        if (self.title_bar_theme != theme) {
            // Match the top bar, so the title bar and app read as one.
            system_theme.setTitleBar(rl.windowHandle(), !light, rgbOf(theme.panel), rgbOf(theme.text));
            self.title_bar_theme = theme;
        }
    }

    /// Windows' contrast theme colors while the System theme follows one.
    fn windowsContrast(self: *const App) ?system_theme.ContrastColors {
        return if (self.settings.theme == .system) self.system_contrast else null;
    }

    /// The palette the treemap draws with: the Tile colors choice, or High
    /// contrast while a Windows contrast theme is followed.
    fn tilePalette(self: *const App) *const palette_mod.Palette {
        if (self.windowsContrast() != null) return &self.palettes.items[self.palettes.indexOfBuiltin(.high_contrast)];
        return self.palettes.resolve(self.settings.tiles.slice(), self.today);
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
        const top = self.menuBarHeight();

        self.typo.draw("DiskMosaic", margin, top + self.s(28), text_title, theme.text);
        self.typo.draw("Choose a drive or volume to scan", margin, top + self.s(28) + self.typo.pxF(text_title) + self.s(10), text_subtitle, theme.text_dim);

        // Installed Apps and Duplicate Finder work without a scan. The rest
        // join them once a scan has finished, so no card is greyed out.
        const scanned = self.hasFinishedScan();
        const PickerTool = struct { icon: Icon, title: []const u8, detail: []const u8, action: BarAction, shown: bool };
        const all_tools = [_]PickerTool{
            .{ .icon = .analyze, .title = "Analyze Drive", .detail = "What is safe to clean up or move", .action = .analyze, .shown = scanned },
            .{ .icon = .changes, .title = "What Changed", .detail = "What grew since the scan before", .action = .changes, .shown = self.hasComparison() },
            .{ .icon = .apps, .title = "Installed Apps", .detail = "Which apps take the most space", .action = .apps, .shown = true },
            .{ .icon = .files, .title = "Largest Files", .detail = "The biggest files in the last scan", .action = .files, .shown = scanned },
            .{ .icon = .duplicates, .title = "Duplicate Finder", .detail = "Photos, videos and files saved twice", .action = .dupes, .shown = true },
            .{ .icon = .file_manager, .title = "File Manager", .detail = "Copy and move files side by side", .action = .file_manager, .shown = true },
        };
        var tools: [all_tools.len]PickerTool = undefined;
        var tool_count: usize = 0;
        for (all_tools) |tool| {
            if (!tool.shown) continue;
            tools[tool_count] = tool;
            tool_count += 1;
        }

        // The Tools section under the drives.
        const gap = self.s(16);
        const tool_w = self.s(260);
        const tool_h = self.s(64);
        const tool_cols: usize = @max(1, @as(usize, @intFromFloat((sw - margin * 2 + gap) / (tool_w + gap))));
        const tool_rows: f32 = @floatFromInt((tool_count + tool_cols - 1) / tool_cols);
        const tools_h = self.s(28) + self.typo.pxF(text_subtitle) + self.s(12) + tool_rows * (tool_h + gap);

        // Cards grow when there are only a few drives and shrink when there
        // are many, so they use the window instead of sitting in a corner.
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const start_y = top + self.s(142);
        const grid = layout.cardGrid(
            self.roots.len,
            sw - margin * 2,
            @max(self.s(64), sh - start_y - margin - self.footerHeight() - tools_h),
            self.s(260),
            self.s(64),
            gap,
        );
        const cols = grid.cols;
        const btn_w = self.s(260) * grid.scale;
        const btn_h = self.s(64) * grid.scale;

        // Left and Right also move focus here, along the cards.
        if (input_enabled) {
            if (rl.keyPressedOrRepeat(rl.key_right)) self.focus.step = 1;
            if (rl.keyPressedOrRepeat(rl.key_left)) self.focus.step = -1;
        }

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

        const drive_rows: f32 = @floatFromInt(@max(1, (self.roots.len + cols - 1) / cols));
        var ty = start_y + drive_rows * (btn_h + gap) + self.s(28) - gap;
        self.typo.draw("Tools", margin, ty, text_subtitle, theme.text_dim);
        ty += self.typo.pxF(text_subtitle) + self.s(12);
        for (tools[0..tool_count], 0..) |tool, i| {
            const r = rl.Rectangle{
                .x = margin + @as(f32, @floatFromInt(i % tool_cols)) * (tool_w + gap),
                .y = ty + @as(f32, @floatFromInt(i / tool_cols)) * (tool_h + gap),
                .width = tool_w,
                .height = tool_h,
            };
            if (self.drawToolCard(r, tool.icon, tool.title, tool.detail)) self.runBarAction(tool.action);
        }
    }

    /// The ring around the card that has keyboard focus, a little outside
    /// the card so it shows even next to the hover border.
    fn drawFocusRing(self: *App, r: rl.Rectangle) void {
        const out = self.s(4);
        const ring = rl.Rectangle{ .x = r.x - out, .y = r.y - out, .width = r.width + out * 2, .height = r.height + out * 2 };
        rl.drawRectangleRoundedLines(ring, 0.22, 8, @max(2, @round(self.s(2))), theme.accent);
    }

    /// A card on the drive list that opens a tool. Returns true when clicked.
    fn drawToolCard(self: *App, r: rl.Rectangle, icon: Icon, title: []const u8, detail: []const u8) bool {
        const hovered = hovering(r);
        const key = self.focusable(r, true);
        const lit = hovered or key.focused;
        rl.drawRectangleRounded(r, 0.18, 8, if (lit) theme.panel_alt else theme.panel);
        rl.drawRectangleLines(r, if (lit) 2 else 1, if (lit) theme.accent else theme.border);
        const pad_x = self.s(16);
        const icon_size = @round(self.s(26));
        self.drawIcon(icon, r.x + pad_x, @round(r.y + (r.height - icon_size) / 2), icon_size, if (lit) theme.accent else theme.text);
        const text_x = r.x + pad_x * 2 + icon_size;
        const text_w = r.x + r.width - pad_x - text_x;
        const block_h = self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small);
        const ty = @round(r.y + (r.height - block_h) / 2);
        var buf: [128]u8 = undefined;
        self.typo.draw(self.typo.fit(&buf, title, text_w, text_body), text_x, ty, text_body, theme.text);
        self.typo.draw(self.typo.fit(&buf, detail, text_w, text_small), text_x, ty + self.typo.pxF(text_body) + self.s(4), text_small, theme.text_dim);
        return (hovered and clicked()) or key.pressed;
    }

    /// True when a scan has finished and its tree is loaded.
    fn hasFinishedScan(self: *const App) bool {
        const active = self.scan orelse return false;
        return !active.isScanning() and self.nav.items.len > 0;
    }

    // --- menu bar ------------------------------------------------------------

    fn menuBarHeight(self: *const App) f32 {
        return @round(self.typo.pxF(text_body) + self.s(12));
    }

    fn barTitleRect(self: *App, index: usize) rl.Rectangle {
        const h = self.menuBarHeight();
        var x = self.s(6);
        for (bar_menu_titles[0..index]) |title| x += self.typo.measure(title, text_body) + self.s(20);
        return .{ .x = x, .y = 0, .width = self.typo.measure(bar_menu_titles[index], text_body) + self.s(20), .height = h };
    }

    /// The bar and its titles. A click on a title opens its menu.
    fn drawMenuBar(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const h = self.menuBarHeight();
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(h), theme.panel);
        rl.drawLine(.{ .x = 0, .y = h }, .{ .x = sw, .y = h }, 1, theme.border);
        for (bar_menu_titles, 0..) |title, i| {
            const r = self.barTitleRect(i);
            const hovered = hovering(r);
            if (hovered) rl.drawRectangleRec(r, theme.panel_alt);
            self.drawBarTitle(title, r, theme.text);
            if (hovered and clicked()) self.openBarMenu(@enumFromInt(i), false);
        }
    }

    /// A menu title with its first letter underlined, since Alt plus that
    /// letter opens the menu (Alt+F for File).
    fn drawBarTitle(self: *App, title: [:0]const u8, r: rl.Rectangle, color: rl.Color) void {
        const x = r.x + self.s(10);
        self.typo.drawCentered(title, x, r.y, r.height, text_body, color);
        const first = [_:0]u8{title[0]};
        const px = self.typo.pxF(text_body);
        const y = @round(r.y + (r.height - px) / 2 + px * 0.9);
        rl.drawLine(.{ .x = x, .y = y }, .{ .x = x + self.typo.measure(&first, text_body), .y = y }, @max(1, @round(self.s(1))), color);
    }

    /// Open `menu`. From the keyboard, its first usable item is picked so
    /// the arrow keys and Enter work at once.
    fn openBarMenu(self: *App, menu: BarMenu, from_keyboard: bool) void {
        self.bar_menu = menu;
        self.bar_highlight = null;
        if (from_keyboard) {
            var buf: [10]BarItem = undefined;
            self.bar_highlight = stepHighlight(self.barItems(menu, &buf), null, 1);
        }
    }

    /// The next usable item after `from` in direction `dir` (1 or -1),
    /// wrapping around. With no `from`, the first (or last) usable item.
    fn stepHighlight(items: []const BarItem, from: ?usize, dir: i2) ?usize {
        const n = items.len;
        if (n == 0) return null;
        var i: usize = if (from) |f| f else if (dir > 0) n - 1 else 0;
        for (0..n) |_| {
            i = if (dir > 0) (i + 1) % n else (i + n - 1) % n;
            if (items[i].enabled) return i;
        }
        return null;
    }

    /// Ctrl (Cmd on macOS) shortcuts, and Alt plus a menu's first letter.
    /// They work on the main screen and while a menu is open, not over
    /// dialogs.
    fn takeShortcuts(self: *App, top_at_start: Overlay) void {
        if (top_at_start != .none and top_at_start != .bar_menu) return;
        const command = commandKeyDown();
        const alt = rl.keyDown(rl.key_left_alt) or rl.keyDown(rl.key_right_alt);
        // Ctrl+Alt is AltGr on many keyboards, so it means neither.
        if (command and !alt) {
            if (rl.keyPressed(rl.key_q)) return self.runBarAction(.quit);
            if (rl.keyPressed(rl.key_comma)) return self.runBarAction(.settings);
            if (rl.keyPressed(rl.key_e) and self.canExport()) return self.runBarAction(.export_folder);
            // In the File Manager, Ctrl+F is its filter.
            if (rl.keyPressed(rl.key_f) and self.hasFinishedScan() and self.mode != .manager) return self.runBarAction(.find);
        }
        if (alt and !command) {
            const keys = [_]c_int{ rl.key_f, rl.key_e, rl.key_t, rl.key_h };
            for (keys, 0..) |key, i| {
                if (!rl.keyPressed(key)) continue;
                const menu: BarMenu = @enumFromInt(i);
                if (self.bar_menu == menu) self.bar_menu = null else self.openBarMenu(menu, true);
                return;
            }
        }
    }

    fn canExport(self: *const App) bool {
        return self.mode == .browsing and self.hasFinishedScan();
    }

    const BarItem = struct {
        label: [:0]const u8,
        action: BarAction,
        enabled: bool = true,
        /// Shown on the right, e.g. why the item is off.
        hint: [:0]const u8 = "",
        /// Shown on the right while the item is on.
        shortcut: [:0]const u8 = "",
        separator_before: bool = false,

        fn rightText(item: BarItem) [:0]const u8 {
            return if (item.enabled) item.shortcut else item.hint;
        }
    };

    fn barItems(self: *const App, menu: BarMenu, buf: *[10]BarItem) []const BarItem {
        const scanned = self.hasFinishedScan();
        const items: []const BarItem = switch (menu) {
            .file => &.{
                .{ .label = "Export Folder...", .action = .export_folder, .enabled = self.canExport(), .hint = "Open a folder first", .shortcut = command_key ++ "+E" },
                .{ .label = "Quit", .action = .quit, .separator_before = true, .shortcut = command_key ++ "+Q" },
            },
            .edit => &.{
                .{ .label = "Settings...", .action = .settings, .shortcut = command_key ++ "+," },
            },
            .tools => &.{
                .{ .label = "Analyze Drive", .action = .analyze, .enabled = scanned, .hint = if (scanned) "" else "Scan a drive first" },
                .{ .label = "What Changed", .action = .changes, .enabled = self.hasComparison(), .hint = self.changesHint() },
                .{ .label = "Installed Apps", .action = .apps },
                .{ .label = "Largest Files", .action = .files, .enabled = scanned, .hint = if (scanned) "" else "Scan a drive first" },
                .{ .label = "File Types", .action = .types, .enabled = scanned, .hint = "Scan a drive first" },
                .{ .label = "Old Files", .action = .old, .enabled = scanned, .hint = "Scan a drive first" },
                .{ .label = "Find by Name...", .action = .find, .enabled = scanned, .hint = "Scan a drive first", .shortcut = command_key ++ "+F" },
                .{ .label = "Duplicate Finder", .action = .dupes },
                .{ .label = "File Manager", .action = .file_manager, .separator_before = true },
            },
            .help => &.{
                .{ .label = "About DiskMosaic", .action = .about },
            },
        };
        @memcpy(buf[0..items.len], items);
        return buf[0..items.len];
    }

    /// The open menu's items, under its title. Moving to another title
    /// opens that menu instead.
    fn drawBarMenu(self: *App) void {
        var menu = self.bar_menu orelse return;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const menu_count = bar_menu_titles.len;

        // Left and Right move to the next menu.
        if (input_enabled and (rl.keyPressedOrRepeat(rl.key_left) or rl.keyPressedOrRepeat(rl.key_right))) {
            const step: usize = if (rl.keyPressedOrRepeat(rl.key_right)) 1 else menu_count - 1;
            menu = @enumFromInt((@intFromEnum(menu) + step) % menu_count);
            self.openBarMenu(menu, true);
        }

        // The titles again, so the open one shows and the others respond.
        // Only a mouse that moves switches menus, so a resting pointer does
        // not undo a switch made with the keyboard.
        const mouse_moved = rl.mouseMoved();
        for (bar_menu_titles, 0..) |title, i| {
            const r = self.barTitleRect(i);
            const is_open = i == @intFromEnum(menu);
            if (hovering(r) and !is_open and mouse_moved) {
                self.openBarMenu(@enumFromInt(i), false);
                return;
            }
            if (is_open) {
                rl.drawRectangleRec(r, theme.accent);
                self.drawBarTitle(title, r, theme.on_accent);
                if (hovering(r) and clicked()) {
                    self.bar_menu = null;
                    return;
                }
            }
        }

        var buf: [10]BarItem = undefined;
        const items = self.barItems(menu, &buf);
        const pad_x = self.s(14);
        const item_h = self.typo.pxF(text_body) + self.s(12);
        const sep_h = self.s(9);
        var w = self.s(220);
        for (items) |item| {
            const right = item.rightText();
            const right_w = if (right.len > 0) self.typo.measure(right, text_small) + self.s(24) else 0;
            w = @max(w, self.typo.measure(item.label, text_body) + right_w + pad_x * 2);
        }

        // Up and Down pick an item, Enter runs it.
        var chosen: ?BarAction = null;
        if (input_enabled) {
            if (rl.keyPressedOrRepeat(rl.key_down)) self.bar_highlight = stepHighlight(items, self.bar_highlight, 1);
            if (rl.keyPressedOrRepeat(rl.key_up)) self.bar_highlight = stepHighlight(items, self.bar_highlight, -1);
            if (rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter)) {
                if (self.bar_highlight) |i| {
                    if (i < items.len and items[i].enabled) chosen = items[i].action;
                }
            }
        }
        var h = self.s(8);
        for (items) |item| h += item_h + (if (item.separator_before) sep_h else 0);
        const title_rect = self.barTitleRect(@intFromEnum(menu));
        const x = @min(title_rect.x, @max(0, sw - w - 4));
        const panel = rl.Rectangle{ .x = x, .y = title_rect.y + title_rect.height, .width = w, .height = h };
        rl.drawRectangleRec(panel, theme.tooltip);
        rl.drawRectangleLines(panel, 1, theme.border);

        var iy = panel.y + self.s(4);
        for (items, 0..) |item, index| {
            if (item.separator_before) {
                const ly = iy + sep_h / 2;
                rl.drawLine(.{ .x = x + self.s(8), .y = ly }, .{ .x = x + w - self.s(8), .y = ly }, 1, theme.border);
                iy += sep_h;
            }
            const r = rl.Rectangle{ .x = x + self.s(4), .y = iy, .width = w - self.s(8), .height = item_h };
            const hovered = item.enabled and hovering(r);
            if (hovered and mouse_moved) self.bar_highlight = index;
            if (self.bar_highlight == index) rl.drawRectangleRounded(r, 0.2, 4, theme.panel_alt);
            self.typo.drawCentered(item.label, x + pad_x, iy, item_h, text_body, if (item.enabled) theme.text else rl.fade(theme.text_dim, 0.7));
            const right = item.rightText();
            if (right.len > 0) {
                const right_x = x + w - pad_x - self.typo.measure(right, text_small);
                self.typo.drawCentered(right, right_x, iy, item_h, text_small, theme.text_dim);
            }
            if (hovered and clicked()) chosen = item.action;
            iy += item_h;
        }

        if (chosen) |action| return self.runBarAction(action);
        const bar = rl.Rectangle{ .x = 0, .y = 0, .width = sw, .height = self.menuBarHeight() };
        const outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel) and !rl.pointInRect(rl.mousePosition(), bar);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (outside or escape) self.bar_menu = null;
    }

    fn runBarAction(self: *App, action: BarAction) void {
        self.bar_menu = null;
        self.bar_highlight = null;
        switch (action) {
            .export_folder => self.exportFolder(),
            .quit => self.quit = true,
            .settings => self.settings_open = true,
            .analyze => self.openAnalysis(),
            .changes => self.changes_open = self.hasComparison(),
            .apps => self.openApps(),
            .files => self.openFiles(),
            .types => self.openTypes(),
            .old => self.openOld(),
            .find => self.openFind(),
            .dupes => self.openDupes(),
            .file_manager => self.openManager(),
            .about => self.about_open = true,
        }
    }

    // --- about -----------------------------------------------------------------

    fn drawAbout(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(24);
        const line_h = self.typo.pxF(text_body) + self.s(6);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const panel_w = @min(sw - self.s(40), self.s(520));
        const panel_h = pad * 2 + self.typo.pxF(text_title) + self.s(6) + self.typo.pxF(text_status) + self.s(18) + line_h * 2 + self.s(18) + btn_h;
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.04, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const x = panel.x + pad;
        const content_w = panel.width - pad * 2;
        var y = panel.y + pad;
        self.typo.draw("DiskMosaic", x, y, text_title, theme.text);
        y += self.typo.pxF(text_title) + self.s(6);
        var buf: [64]u8 = undefined;
        self.typo.draw(printZ(&buf, "Version {s}", .{build_options.version}), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(18);

        var fit_buf: [128]u8 = undefined;
        self.typo.drawCentered(self.typo.fit(&fit_buf, "See what fills your drives, and free up space.", content_w, text_body), x, y, line_h, text_body, theme.text);
        y += line_h;

        // Who made it, and a link to the source that opens in the browser.
        const about_gap = self.typo.measure(" ", text_body);
        const link_w = self.typo.measure(about_link_label, text_body);
        const about = self.typo.fit(&fit_buf, about_text, content_w - about_gap - link_w, text_body);
        self.typo.drawCentered(about, x, y, line_h, text_body, theme.text);
        const link_x = x + self.typo.measure(about, text_body) + about_gap;
        const link = rl.Rectangle{ .x = link_x - self.s(3), .y = y, .width = link_w + self.s(6), .height = line_h };
        const link_hovered = hovering(link);
        self.typo.drawCentered(about_link_label, link_x, y, line_h, text_body, if (link_hovered) theme.text else theme.accent);
        // Always underlined, so it reads as a link inside a sentence.
        const underline_y = @round(y + (line_h + self.typo.pxF(text_body)) / 2 + self.s(1));
        rl.drawLine(.{ .x = link_x, .y = underline_y }, .{ .x = link_x + link_w, .y = underline_y }, 1, if (link_hovered) theme.text else theme.accent);
        if ((link_hovered and clicked()) or self.focusable(link, true).pressed) self.openLink(repo_url);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, panel.y + panel.height - pad - btn_h, .close, "Close", "Close");
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (close or clicked_outside or escape) self.about_open = false;
    }

    /// `scale` is the card grid's size multiplier; text and padding follow it.
    fn drawDriveButton(self: *App, r: rl.Rectangle, root_entry: drives.Root, scale: f32) bool {
        const hovered = hovering(r);
        const key = self.focusable(r, true);
        const lit = hovered or key.focused;
        rl.drawRectangleRounded(r, 0.18, 8, if (lit) theme.panel_alt else theme.panel);
        rl.drawRectangleLines(r, if (lit) 2 else 1, if (lit) theme.accent else theme.border);

        const label_size = 24 * scale;
        const hint_size = text_tile * scale;
        const pad_x = self.s(18) * scale;
        const pad_y = self.s(10) * scale;

        // "Scan" on the right, as an icon, text, or both, like the toolbar.
        const choice = self.settings.buttons;
        const cue_color = if (lit) theme.accent else theme.text_dim;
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
        return (hovered and clicked()) or key.pressed;
    }

    // --- browser -------------------------------------------------------------

    fn drawBrowser(self: *App) void {
        self.refreshCache();

        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const top_bar_h = self.menuBarHeight() + self.s(base_top_bar_h);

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
        // Under the menu bar.
        const top = self.menuBarHeight();
        const top_bar_h = self.s(base_top_bar_h);
        rl.drawRectangle(0, @intFromFloat(top), @intFromFloat(sw), @intFromFloat(top_bar_h), theme.panel);
        rl.drawLine(.{ .x = 0, .y = top + top_bar_h }, .{ .x = sw, .y = top + top_bar_h }, 1, theme.border);

        // Right-aligned action buttons, vertically centered in the bar. The
        // tools, Export and Settings are in the menu bar.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const btn_y = top + (top_bar_h - btn_h) / 2;
        var x = sw - self.s(base_pad);
        const change = self.toolButton(&x, btn_y, .drive, "Change Drive", "Change Drive");
        const rescan = self.toolButton(&x, btn_y, .rescan, "Rescan Drive", "Rescan Drive");
        const refresh = self.toolButton(&x, btn_y, .refresh, "Rescan Folder", "Rescan Folder (F5)") or (input_enabled and rl.keyPressed(rl.key_f5));
        const up = self.toolButton(&x, btn_y, .up, "Up", "Go Up (Backspace)") or (input_enabled and rl.keyPressedOrRepeat(rl.key_backspace));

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
        } else if (up) {
            self.navUp();
        }

        self.drawBreadcrumb(self.s(base_pad), x - self.s(20), top);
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
        const key = self.focusable(r, true);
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
        return (hovered and clicked()) or key.pressed;
    }

    const ButtonTip = struct { text: [*:0]const u8, anchor: rl.Rectangle };

    /// A toolbar button, right-anchored like `button`. Shows an icon, the
    /// label, or both, as chosen in Settings. With the icon alone, `tip`
    /// pops up under the button while the mouse is on it.
    fn toolButton(self: *App, right: *f32, y: f32, icon: Icon, label: [*:0]const u8, tip: [*:0]const u8) bool {
        return self.toolButtonEnabled(right, y, icon, label, tip, true);
    }

    /// `toolButton` that can be greyed out. A disabled one ignores the
    /// mouse and keyboard but keeps its place in the Tab order count.
    fn toolButtonEnabled(self: *App, right: *f32, y: f32, icon: Icon, label: [*:0]const u8, tip: [*:0]const u8, enabled: bool) bool {
        return self.toolButtonStyled(right, y, icon, label, tip, enabled, false);
    }

    /// `toolButton` for a setting that is on or off: lit up while `on`.
    fn toolToggle(self: *App, right: *f32, y: f32, icon: Icon, label: [*:0]const u8, tip: [*:0]const u8, on: bool) bool {
        return self.toolButtonStyled(right, y, icon, label, tip, true, on);
    }

    fn toolButtonStyled(self: *App, right: *f32, y: f32, icon: Icon, label: [*:0]const u8, tip: [*:0]const u8, enabled: bool, on: bool) bool {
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

        const hovered = enabled and hovering(r);
        const key = self.focusable(r, enabled);
        rl.drawRectangleRounded(r, 0.25, 6, if (on) rl.fade(theme.accent, if (hovered) 0.35 else 0.25) else if (hovered) theme.panel_alt else theme.bar);
        rl.drawRectangleLines(r, 1, if (hovered or on) theme.accent else theme.border);
        const color = if (enabled) theme.text else rl.fade(theme.text_dim, 0.6);

        var x = r.x + pad;
        if (choice.showsIcon()) {
            self.drawIcon(icon, x, @round(r.y + (h - icon_size) / 2), icon_size, color);
            x += icon_size + gap;
        }
        if (choice.showsText()) self.typo.drawCentered(label, x, r.y, r.height, text_body, color);

        if (hovered and choice == .icon) self.button_tip = .{ .text = tip, .anchor = r };
        return (hovered and clicked()) or key.pressed;
    }

    /// A button that starts a Windows tool. Disk Cleanup has an icon and
    /// follows the Button type setting; the others always show their name.
    fn actionButton(self: *App, right: *f32, y: f32, tool: advice.Action) bool {
        return switch (tool) {
            .disk_cleanup => self.toolButton(right, y, .disk_cleanup, tool.label(), tool.label()),
            .storage_settings, .empty_recycle_bin, .performance_options => self.button(right, y, tool.label()),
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

    fn drawBreadcrumb(self: *App, left: f32, right_limit: f32, top: f32) void {
        var x = left;
        const crumb_h = self.typo.pxF(text_body) + self.s(6);
        const y = top + self.s(6);
        var buf: [256]u8 = undefined;

        for (self.nav.items, 0..) |node, i| {
            const remaining = right_limit - x;
            if (remaining < self.s(40)) break;
            const label = self.typo.fit(&buf, node.name, remaining, text_body);
            const w = self.typo.measure(label, text_body);
            const r = rl.Rectangle{ .x = x, .y = y, .width = w + self.s(8), .height = crumb_h };
            const is_last = i == self.nav.items.len - 1;
            self.typo.drawCentered(label, x + self.s(4), y, crumb_h, text_body, if (is_last) theme.text else theme.accent);
            if (!is_last and (self.focusable(r, true).pressed or (hovering(r) and clicked()))) self.navToIndex(i);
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

        // The keyboard: arrows, Home, End and Page Up/Down pick a row.
        var picked = self.selectedIndex();
        var keys = if (input_enabled) listKeys(picked, entries.len, view_h / row_h) else ListKeys{};
        // With a button in focus, Enter presses that button instead.
        if (self.hasFocus()) keys.open = false;
        if (keys.select) |i| {
            picked = i;
            self.list_selected = entries[i].node;
            self.list_reveal = true;
        }

        // Scrolling, then the picked row brought into view.
        const content_h = @as(f32, @floatFromInt(entries.len)) * row_h;
        const max_scroll = @max(0, content_h - view_h);
        if (hovering(area)) self.list_scroll -= wheel() * row_h * 3;
        if (self.list_reveal) {
            if (picked) |i| {
                const row_y = @as(f32, @floatFromInt(i)) * row_h;
                if (row_y < self.list_scroll) self.list_scroll = row_y;
                if (row_y + row_h > self.list_scroll + view_h) self.list_scroll = row_y + row_h - view_h;
            }
            // While the scan fills the folder in, the row may not be there yet.
            if (picked != null or self.cache_is_final) self.list_reveal = false;
        }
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
                if (clicked()) {
                    if (node.is_dir) to_open = node else self.list_selected = node;
                }
                if (rightClicked()) {
                    self.list_selected = node;
                    self.openMenu(entry);
                }
            } else if (i % 2 == 1) {
                rl.drawRectangleRec(row, theme.panel_alt);
            }
            if (picked == i) {
                rl.drawRectangleRec(row, rl.fade(theme.accent, 0.18));
                rl.drawRectangleRec(.{ .x = area.x, .y = ry, .width = @max(2, self.s(3)), .height = row_h }, theme.accent);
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

        // Act after the loop so the snapshot isn't swapped mid-iteration.
        if (picked) |i| {
            const entry = entries[i];
            if (keys.open and entry.node.is_dir) to_open = entry.node;
            if (keys.delete and shell.recycleSupported()) self.askDelete(entry);
            if (keys.menu) {
                // Beside the row, as if it had been right-clicked there.
                const ry = list_top - self.list_scroll + @as(f32, @floatFromInt(i)) * row_h;
                self.openMenuAt(entry, name_x + self.s(40), ry + row_h);
            }
        }
        if (to_open) |node| self.navTo(node);
    }

    /// Where the picked row is in the list, if it is there.
    fn selectedIndex(self: *const App) ?usize {
        const node = self.list_selected orelse return null;
        for (self.view_cache.items, 0..) |entry, i| {
            if (entry.node == node) return i;
        }
        return null;
    }

    const ListKeys = struct {
        select: ?usize = null,
        open: bool = false,
        delete: bool = false,
        menu: bool = false,
    };

    /// The list's keys this frame. `rows_per_page` is how many rows fit.
    fn listKeys(picked: ?usize, count: usize, rows_per_page: f32) ListKeys {
        var keys = ListKeys{};
        if (count == 0) return keys;
        const last = count - 1;
        const page: usize = @max(1, @as(usize, @intFromFloat(@max(1, rows_per_page))) -| 1);
        if (rl.keyPressedOrRepeat(rl.key_down)) {
            keys.select = if (picked) |i| @min(i + 1, last) else 0;
        } else if (rl.keyPressedOrRepeat(rl.key_up)) {
            keys.select = if (picked) |i| i -| 1 else 0;
        } else if (rl.keyPressedOrRepeat(rl.key_page_down)) {
            keys.select = if (picked) |i| @min(i + page, last) else @min(page, last);
        } else if (rl.keyPressedOrRepeat(rl.key_page_up)) {
            keys.select = if (picked) |i| i -| page else 0;
        } else if (rl.keyPressed(rl.key_home)) {
            keys.select = 0;
        } else if (rl.keyPressed(rl.key_end)) {
            keys.select = last;
        }
        keys.open = rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter);
        keys.delete = rl.keyPressed(rl.key_delete);
        const shift = rl.keyDown(rl.key_left_shift) or rl.keyDown(rl.key_right_shift);
        keys.menu = rl.keyPressed(rl.key_menu) or (shift and rl.keyPressed(rl.key_f10));
        return keys;
    }

    // --- treemap view --------------------------------------------------------

    fn drawTreemap(self: *App, area: rl.Rectangle) void {
        const pad = self.s(base_pad);
        const by_type = self.settings.color_by == .type;
        // By file type, a legend under the tiles says which color is which.
        const legend_h: f32 = if (by_type) self.typo.pxF(text_status) + self.s(10) else 0;
        const inner = rl.Rectangle{
            .x = area.x + pad,
            .y = area.y + pad,
            .width = area.width - pad * 2,
            .height = area.height - pad * 2 - legend_h,
        };

        // Positive-size children only (the cache is sorted desc, zeros trail).
        self.tm_entries.clearRetainingCapacity();
        self.tm_sizes.clearRetainingCapacity();
        for (self.view_cache.items) |entry| {
            if (entry.size == 0) continue;
            self.tm_entries.append(self.gpa, entry) catch break;
            self.tm_sizes.append(self.gpa, entry.size) catch break;
        }
        const shape = self.settings.shape;
        const round = shape != .squares;
        // Packing circles slows down with thousands of them, so only the
        // largest are drawn. The rest would be specks.
        const count = if (round) @min(self.tm_sizes.items.len, max_circles) else self.tm_sizes.items.len;

        if (self.tm_sizes.items.len == 0) {
            const scanning = if (self.scan) |active| active.isScanning() else false;
            const msg: [*:0]const u8 = if (scanning) "Waiting for data..." else "No data to display";
            self.typo.draw(msg, inner.x, inner.y, text_body, theme.text_dim);
            return;
        }

        const inner_area = Rect{ .x = inner.x, .y = inner.y, .w = inner.width, .h = inner.height };
        if (round) {
            self.tm_circles.resize(self.gpa, count) catch return;
            self.tm_work.resize(self.gpa, count) catch return;
            const key = circlesKey(self.tm_sizes.items[0..count], inner_area);
            if (key != self.tm_circles_key) {
                circle_pack.pack(self.tm_sizes.items[0..count], inner_area, self.tm_circles.items, self.tm_work.items);
                self.tm_circles_key = key;
            }
        } else {
            self.tm_rects.resize(self.gpa, count) catch return;
            treemap.squarify(self.tm_sizes.items, inner_area, self.tm_rects.items);
        }

        const mouse = rl.mousePosition();
        var hovered: ?ChildSnapshot = null;
        var hovered_shape: TileShape = undefined;
        // The row picked in the list, outlined so it is easy to find.
        var picked_shape: ?TileShape = null;

        const tiles = self.tilePalette();
        for (self.tm_entries.items[0..count], 0..) |entry, i| {
            const tile = if (round)
                circleTile(self.tm_circles.items[i], tiles.high_contrast)
            else
                rectTile(self.tm_rects.items[i]);
            const t = tile orelse continue;
            const fill = tileFill(tiles, by_type, entry.node.is_dir, entry.node.name, entry.kind);
            self.drawTile(t, fill, entry.node.is_dir, entry.node.name, entry.size, tiles, shape);
            if (self.list_selected == entry.node) picked_shape = t;
            if (input_enabled and t.contains(mouse)) {
                hovered = entry;
                hovered_shape = t;
            }
        }

        if (by_type) {
            var shown: [file_types.kind_count]bool = @splat(false);
            for (self.tm_entries.items) |entry| shown[@intFromEnum(entry.kind)] = true;
            self.drawKindLegend(tiles, &shown, inner.x, inner.y + inner.height + self.s(6), inner.width, legend_h - self.s(6));
        }

        if (picked_shape) |t| {
            switch (t) {
                .rect => |r| rl.drawRectangleLines(r, @max(2, self.s(3)), theme.accent),
                .circle => |c| rl.drawArc(c.center, c.radius, 0, 360, @max(2, self.s(3)), theme.accent),
            }
        }

        if (hovered) |entry| {
            switch (hovered_shape) {
                .rect => |r| rl.drawRectangleLines(r, 2, theme.text),
                .circle => |c| rl.drawArc(c.center, c.radius, 0, 360, 2, theme.text),
            }
            if (rightClicked()) {
                self.openMenu(entry);
            } else {
                self.drawTooltip(entry, mouse, area);
                if (entry.node.is_dir and clicked()) self.navTo(entry.node);
            }
        }
    }

    /// Draw one treemap tile, with its name and size when they fit.
    fn drawTile(self: *App, tile: TileShape, fill: palette_mod.Rgb, is_dir: bool, name_text: []const u8, size: u64, tiles: *const palette_mod.Palette, shape: ShapeChoice) void {
        const label = toColor(palette_mod.labelColor(fill));
        const hatch = tiles.high_contrast and !is_dir;
        const label_pad = self.s(6);
        const name_h = self.typo.pxF(text_tile);
        const size_h = self.typo.pxF(text_small);
        // A tile shows a label only if both lines fit.
        const min_label_h = label_pad + name_h + self.s(3) + size_h + self.s(4);
        const min_label_w = self.s(60);

        // Draw the tile, and find the box its label may use.
        var label_box: rl.Rectangle = undefined;
        switch (tile) {
            .circle => |c| {
                // High contrast draws flat circles, so labels keep their contrast.
                if (shape == .spheres and !tiles.high_contrast)
                    drawSphere(c.center, c.radius, toColor(fill))
                else
                    rl.drawCircle(c.center, c.radius, toColor(fill));
                if (hatch) drawHatchCircle(c.center, c.radius, self.s(8), rl.fade(label, 0.35));
                // The widest box of the label's height that fits in the circle.
                const half_h = (min_label_h - label_pad) / 2;
                const half_w = if (c.radius > half_h) @sqrt(c.radius * c.radius - half_h * half_h) * 0.9 else 0;
                label_box = .{ .x = c.center.x - half_w, .y = c.center.y - half_h, .width = half_w * 2, .height = half_h * 2 };
            },
            .rect => |r| {
                rl.drawRectangleRec(r, toColor(fill));
                if (hatch) drawHatch(r, self.s(8), rl.fade(label, 0.35));
                // High contrast widens the gap between tiles, so neighbors never blend.
                rl.drawRectangleLines(r, if (tiles.high_contrast) 2 else 1, theme.bg);
                label_box = .{ .x = r.x + label_pad, .y = r.y + label_pad, .width = r.width - label_pad * 2, .height = r.height - label_pad };
            },
        }

        if (label_box.width + label_pad * 2 <= min_label_w or label_box.height + label_pad < min_label_h) return;
        var name_buf: [512]u8 = undefined;
        const name = self.typo.fit(&name_buf, name_text, label_box.width, text_tile);
        var size_buf: [32]u8 = undefined;
        const size_str = format.bytesZ(&size_buf, size);
        // High contrast keeps the size at full strength, for WCAG.
        const size_color = if (tiles.high_contrast) label else rl.fade(label, 0.75);
        // Circles center their label; rectangles put it top left.
        const round = tile == .circle;
        const name_x = if (round) @round(label_box.x + (label_box.width - self.typo.measure(name, text_tile)) / 2) else label_box.x;
        const size_x = if (round) @round(label_box.x + (label_box.width - self.typo.measure(size_str, text_small)) / 2) else label_box.x;
        const top = if (round) @round(label_box.y) else label_box.y;
        self.typo.draw(name, name_x, top, text_tile, label);
        self.typo.draw(size_str, size_x, top + name_h + self.s(3), text_small, size_color);
    }

    /// A row of color swatches naming each kind of file in `shown`, in
    /// list order, as many as fit in `w`.
    fn drawKindLegend(self: *App, tiles: *const palette_mod.Palette, shown: *const [file_types.kind_count]bool, x: f32, y: f32, w: f32, h: f32) void {
        const box = @round(self.typo.pxF(text_status) * 0.8);
        const gap = self.s(14);
        var cx = x;
        for (std.enums.values(file_types.Kind)) |kind| {
            if (!shown[@intFromEnum(kind)]) continue;
            var label_buf: [32]u8 = undefined;
            const label = printZ(&label_buf, "{s}", .{kind.label()});
            const item_w = box + self.s(6) + self.typo.measure(label.ptr, text_status);
            if (cx + item_w > x + w) break;
            const swatch = rl.Rectangle{ .x = cx, .y = @round(y + (h - box) / 2), .width = box, .height = box };
            rl.drawRectangleRec(swatch, toColor(kindColor(tiles, kind)));
            rl.drawRectangleLines(swatch, 1, theme.border);
            self.typo.drawCentered(label.ptr, cx + box + self.s(6), y, h, text_status, theme.text_dim);
            cx += item_w + gap;
        }
    }

    fn drawTooltip(self: *App, entry: ChildSnapshot, mouse: rl.Vector2, bounds: rl.Rectangle) void {
        var name_buf: [512]u8 = undefined;
        const name = self.typo.fit(&name_buf, entry.node.name, bounds.width * 0.8, text_tile);
        var size_buf: [32]u8 = undefined;
        const size_str = format.bytesZ(&size_buf, entry.size);

        // By file type, a third line says what kind it is, or what fills
        // a folder: "Mostly video (62%)".
        var kind_buf: [64]u8 = undefined;
        var kind_line: ?[:0]const u8 = null;
        if (self.settings.color_by == .type) {
            if (!entry.node.is_dir) {
                kind_line = printZ(&kind_buf, "{s}", .{entry.kind.label()});
            } else if (self.scan) |active| {
                const totals = active.kindTotals(entry.node);
                var total: u64 = 0;
                for (totals) |bytes| total += bytes;
                if (total > 0) {
                    const share = model.fractionOf(totals[@intFromEnum(entry.kind)], total) * 100;
                    var lower_buf: [32]u8 = undefined;
                    const lower = std.ascii.lowerString(&lower_buf, entry.kind.label());
                    kind_line = printZ(&kind_buf, "Mostly {s} ({d:.0}%)", .{ lower, share });
                }
            }
        }

        const inner_pad = self.s(10);
        const line_gap = self.s(4);
        var tw = @max(self.typo.measure(name, text_tile), self.typo.measure(size_str, text_status)) + inner_pad * 2;
        var th = inner_pad * 2 + self.typo.pxF(text_tile) + line_gap + self.typo.pxF(text_status);
        if (kind_line) |line| {
            tw = @max(tw, self.typo.measure(line.ptr, text_status) + inner_pad * 2);
            th += line_gap + self.typo.pxF(text_status);
        }
        var tx = mouse.x + self.s(16);
        var ty = mouse.y + self.s(16);
        if (tx + tw > bounds.x + bounds.width) tx = mouse.x - tw - self.s(8);
        if (ty + th > bounds.y + bounds.height) ty = mouse.y - th - self.s(8);

        const r = rl.Rectangle{ .x = tx, .y = ty, .width = tw, .height = th };
        rl.drawRectangleRec(r, theme.tooltip);
        rl.drawRectangleLines(r, 1, theme.border);
        self.typo.draw(name, tx + inner_pad, ty + inner_pad, text_tile, theme.text);
        const size_y = ty + inner_pad + self.typo.pxF(text_tile) + line_gap;
        self.typo.draw(size_str, tx + inner_pad, size_y, text_status, theme.accent);
        if (kind_line) |line| {
            self.typo.draw(line.ptr, tx + inner_pad, size_y + self.typo.pxF(text_status) + line_gap, text_status, theme.text_dim);
        }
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
        self.openMenuAt(target, mouse.x, mouse.y);
    }

    fn openMenuAt(self: *App, target: ChildSnapshot, x: f32, y: f32) void {
        self.menu = .{ .target = target, .x = x, .y = y };
    }

    const MenuAction = enum { open, copy_path, move, delete };

    fn drawMenu(self: *App) void {
        const m = self.menu orelse return;
        const node = m.target.node;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());

        const can_delete = shell.recycleSupported();
        const open_label: [:0]const u8 = if (node.is_dir) "Open Folder" else "Open Containing Folder";
        const delete_label: [:0]const u8 = if (!shell.recycleSupported())
            "Delete (not supported)"
        else
            "Delete (to " ++ shell.bin_name ++ ")";

        const Item = struct { label: [:0]const u8, enabled: bool, action: MenuAction };
        var item_buf: [4]Item = undefined;
        var item_count: usize = 0;
        item_buf[item_count] = .{ .label = open_label, .enabled = true, .action = .open };
        item_count += 1;
        item_buf[item_count] = .{ .label = "Copy Path", .enabled = true, .action = .copy_path };
        item_count += 1;
        if (builtin.os.tag == .windows and node.is_dir) {
            item_buf[item_count] = .{ .label = "Move to Another Drive...", .enabled = true, .action = .move };
            item_count += 1;
        }
        item_buf[item_count] = .{ .label = delete_label, .enabled = can_delete, .action = .delete };
        item_count += 1;
        const items = item_buf[0..item_count];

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
                .move => self.askMove(m.target),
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
        self.typo.draw("Move to " ++ shell.bin_name ++ "?", x, y, text_heading, theme.text);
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

        self.typo.draw("Space is freed when the " ++ shell.bin_name ++ " is emptied.", x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(3);
        const fallback_note = if (builtin.os.tag == .windows)
            "If it can't be recycled, Windows asks before deleting it permanently."
        else
            "If it can't be moved to the Trash, nothing is deleted.";
        self.typo.draw(
            self.typo.fit(&buf, fallback_note, content_w, text_small),
            x,
            y,
            text_small,
            theme.text_dim,
        );
        y += self.typo.pxF(text_small) + self.s(3) + self.s(18);

        var right = panel.x + panel.width - pad;
        const confirmed = self.styledButton(&right, y, "Move to " ++ shell.bin_name, .danger);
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
        // Mid-scan, the scanner may be inside this folder: have it back out
        // first, and stop adding to it.
        const leaving_scan: ?*scanner.Scan = if (self.scan) |active|
            (if (active.abandon(pending.target.node)) active else null)
        else
            null;
        job.* = .{
            .gpa = self.gpa,
            .io = self.io,
            .local_seconds = Io.Timestamp.now(self.io, .real).toSeconds() + self.utc_offset,
            .leaving_scan = leaving_scan,
            .target = pending.target,
            .path = pending.path,
            .owner = rl.windowHandle(),
        };
        job.thread = std.Thread.spawn(.{}, DeleteJob.run, .{job}) catch {
            if (leaving_scan != null) self.rescanLater(pending.target.node);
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
        // The scan backed out of the folder, so unless it is gone, its size
        // is short until it is scanned again.
        const part_scanned = job.leaving_scan != null and job.outcome != .recycled;
        if (part_scanned) self.rescanLater(job.target.node);

        switch (job.outcome) {
            .recycled => {
                if (self.scan) |active| _ = active.removeNode(job.target.node);
                self.invalidateCache();
                self.notify(
                    .success,
                    "Moved \"{s}\" to the " ++ shell.bin_name,
                    .{name},
                    "{s} will be freed when the " ++ shell.bin_name ++ " is emptied.",
                    .{size_str},
                );
            },
            .cancelled => if (part_scanned)
                self.notify(.info, "Nothing was deleted", .{}, "\"{s}\" will be scanned again when the scan finishes.", .{name})
            else
                self.notify(.info, "Nothing was deleted", .{}, "\"{s}\" was left where it was.", .{name}),
            .partial => if (part_scanned)
                self.notify(.failure, "Some items in \"{s}\" couldn't be moved", .{name}, "It will be scanned again when the scan finishes.", .{})
            else
                self.notify(.failure, "Some items in \"{s}\" couldn't be moved", .{name}, "Rescan to see what's left and refresh the sizes.", .{}),
            .failed => |code| self.notify(
                .failure,
                "Couldn't move \"{s}\" to the " ++ shell.bin_name,
                .{name},
                "Reason: {s} (code {d}).",
                .{ shell.describeError(code), code },
            ),
            .unsupported => self.notify(.failure, "Delete isn't supported on this system", .{}, "Windows, Linux and macOS are supported.", .{}),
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
        const title = printZ(&title_buf, "Moving to the " ++ shell.bin_name ++ "{s}", .{"..."[0..dots]});

        var y = panel.y + pad;
        self.typo.draw(title, panel.x + pad, y, text_subtitle, theme.text);
        y += self.typo.pxF(text_subtitle) + self.s(10);
        var buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&buf, job.target.node.name, panel_w - pad * 2, text_body), panel.x + pad, y, text_body, theme.text_dim);
        y += self.typo.pxF(text_body) + self.s(8);
        const progress_note = if (builtin.os.tag == .windows)
            "Windows may show its own progress window or a question."
        else
            "Nothing is deleted permanently.";
        self.typo.draw(progress_note, panel.x + pad, y, text_small, theme.text_dim);
    }

    // --- move to another drive ---------------------------------------------------

    /// The "Move to Another Drive" dialog. Owns `path`.
    const MoveDialog = struct {
        target: ChildSnapshot,
        path: []u8,
        refusal: ?relocate.Refusal,
        drives: [26]relocate.Target = undefined,
        drive_count: usize = 0,
        selected: ?usize = null,
    };

    /// A move or Move Back running on its own thread. Owns `source` and
    /// `destination`.
    const MoveJob = struct {
        job: relocate.Job,
        /// The folder in the scan, for a move.
        node: ?*Node,
        thread: std.Thread = undefined,
    };

    fn askMove(self: *App, target: ChildSnapshot) void {
        if (self.scan) |active| {
            if (active.isScanning()) {
                self.notify(.info, "A scan is still running", .{}, "Move folders once it finishes.", .{});
                return;
            }
        }
        const path = scanner.buildPathAlloc(self.gpa, target.node) catch {
            self.notify(.failure, "Couldn't prepare the move", .{}, "Out of memory.", .{});
            return;
        };
        self.closeMoveDialog();
        var dialog: MoveDialog = .{
            .target = target,
            .path = path,
            .refusal = if (builtin.os.tag != .windows) .not_windows else relocate.checkSource(path),
        };
        if (dialog.refusal == null) {
            dialog.drive_count = relocate.listTargets(&dialog.drives, path, target.size).len;
            // Pick the usable drive with the most room.
            for (dialog.drives[0..dialog.drive_count], 0..) |drive, i| {
                if (drive.problem != null) continue;
                if (dialog.selected == null or drive.free > dialog.drives[dialog.selected.?].free) dialog.selected = i;
            }
        }
        self.move_dialog = dialog;
    }

    fn closeMoveDialog(self: *App) void {
        if (self.move_dialog) |d| self.gpa.free(d.path);
        self.move_dialog = null;
    }

    fn drawMoveDialog(self: *App) void {
        const d = &(self.move_dialog orelse return);
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const gap = self.s(6);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const row_h = self.typo.pxF(text_body) + self.s(14);
        const line_h = self.typo.pxF(text_small) + self.s(4);
        const panel_w = @min(sw - self.s(40), self.s(600));
        const content_w = panel_w - pad * 2;
        const notes = [_][:0]const u8{
            "The folder is copied to the drive you pick, then a link is left in its place,",
            "so apps and Windows still find it. The original is deleted once the copy is checked.",
            adminNote(),
        };
        const body_h: f32 = if (d.refusal != null)
            line_h * 2
        else
            line_h * notes.len + self.s(14) + row_h * @as(f32, @floatFromInt(@max(1, d.drive_count))) + self.s(12) + line_h;
        const panel_h = pad + self.typo.pxF(text_heading) + self.s(14) + self.typo.pxF(text_body) + gap + self.typo.pxF(text_status) + gap +
            self.typo.pxF(text_small) + self.s(16) + body_h + self.s(18) + btn_h + pad;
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
        var buf: [512]u8 = undefined;
        var buf2: [512]u8 = undefined;
        self.typo.draw("Move to Another Drive", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(14);
        self.typo.draw(self.typo.fit(&buf, d.target.node.name, content_w, text_body), x, y, text_body, theme.text);
        y += self.typo.pxF(text_body) + gap;
        var size_buf: [32]u8 = undefined;
        self.typo.draw(printZ(&buf, "Folder  |  {s}", .{format.bytes(&size_buf, d.target.size)}), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + gap;
        self.typo.draw(self.typo.fit(&buf, d.path, content_w, text_small), x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(16);

        var start = false;
        if (d.refusal) |refusal| {
            self.typo.draw(self.typo.fit(&buf, refusal.describe(), content_w, text_small), x, y, text_small, theme.warning_text);
            y += line_h * 2;
        } else {
            for (notes) |note| {
                self.typo.draw(self.typo.fit(&buf, note, content_w, text_small), x, y, text_small, theme.text_dim);
                y += line_h;
            }
            y += self.s(14);

            // One row per drive; the usable ones can be picked.
            if (d.drive_count == 0) {
                self.typo.drawCentered("No other drives were found.", x, y, row_h, text_body, theme.text_dim);
                y += row_h;
            }
            for (d.drives[0..d.drive_count], 0..) |drive, i| {
                const r = rl.Rectangle{ .x = x, .y = y, .width = content_w, .height = row_h - self.s(4) };
                const usable = drive.problem == null;
                const is_selected = d.selected == i;
                const hovered = usable and hovering(r);
                if (is_selected) {
                    rl.drawRectangleRounded(r, 0.2, 6, rl.fade(theme.accent, 0.25));
                    rl.drawRectangleLines(r, 1, theme.accent);
                } else if (hovered) {
                    rl.drawRectangleRounded(r, 0.2, 6, theme.panel_alt);
                }
                const color = if (usable) theme.text else theme.text_dim;
                self.typo.drawCentered(printZ(&buf, "{c}:\\", .{drive.letter}), x + self.s(12), r.y, r.height, text_body, color);
                const status = if (drive.problem == .not_fixed)
                    printZ(&buf2, "{s}", .{relocate.Target.Problem.not_fixed.describe()})
                else if (drive.problem) |problem|
                    printZ(&buf2, "{s} free  ·  {s}", .{ format.bytes(&size_buf, drive.free), problem.describe() })
                else
                    printZ(&buf2, "{s} free", .{format.bytes(&size_buf, drive.free)});
                const status_w = self.typo.measure(status, text_small);
                self.typo.drawCentered(status, x + content_w - self.s(12) - status_w, r.y, r.height, text_small, if (usable) theme.text_dim else rl.fade(theme.text_dim, 0.7));
                if (self.focusable(r, true).pressed or (hovered and clicked())) d.selected = i;
                y += row_h;
            }
            y += self.s(12);
            var dest_buf: [512]u8 = undefined;
            const dest_line = if (d.selected) |i|
                printZ(&buf, "Moves to {s}", .{relocate.destinationFor(&dest_buf, d.drives[i].letter, d.path) orelse "?"})
            else
                printZ(&buf, "No drive can hold it.", .{});
            self.typo.draw(self.typo.fit(&buf2, dest_line, content_w, text_small), x, y, text_small, if (d.selected != null) theme.accent else theme.warning_text);
            y += line_h;
        }
        y += self.s(18);

        var right = panel.x + panel.width - pad;
        if (d.refusal == null and d.selected != null) start = self.styledButton(&right, y, "Move", .normal);
        const cancelled = self.button(&right, y, if (d.refusal != null) "Close" else "Cancel");
        const outside_click = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);

        if (start) {
            self.startMove();
        } else if (cancelled or outside_click or escape) {
            self.closeMoveDialog();
        }
    }

    fn startMove(self: *App) void {
        const d = self.move_dialog orelse return;
        self.move_dialog = null;
        defer self.gpa.free(d.path);
        const fail = struct {
            fn out(app: *App) void {
                app.notify(.failure, "Couldn't start the move", .{}, "Out of memory.", .{});
            }
        }.out;

        var dest_buf: [512]u8 = undefined;
        const dest = relocate.destinationFor(&dest_buf, d.drives[d.selected.?].letter, d.path) orelse return fail(self);
        const move = self.gpa.create(MoveJob) catch return fail(self);
        const source = self.gpa.dupe(u8, d.path) catch {
            self.gpa.destroy(move);
            return fail(self);
        };
        const destination = self.gpa.dupe(u8, dest) catch {
            self.gpa.free(source);
            self.gpa.destroy(move);
            return fail(self);
        };
        move.* = .{
            .job = .{ .gpa = self.gpa, .source = source, .destination = destination, .expected_bytes = .init(d.target.size) },
            .node = d.target.node,
        };
        move.thread = std.Thread.spawn(.{}, relocate.Job.run, .{&move.job}) catch {
            self.freeMoveJob(move);
            self.notify(.failure, "Couldn't start the move", .{}, "The system refused to start a worker thread.", .{});
            return;
        };
        self.move_job = move;
    }

    fn freeMoveJob(self: *App, move: *MoveJob) void {
        self.gpa.free(move.job.source);
        self.gpa.free(move.job.destination);
        self.gpa.destroy(move);
    }

    /// Finish a move once its thread is done, and say what happened.
    fn pollMoveJob(self: *App) void {
        const move = self.move_job orelse return;
        if (!move.job.done.load(.acquire)) return;
        move.thread.join();
        self.move_job = null;
        defer self.freeMoveJob(move);
        if (move.job.kind == .move_back) return self.reportMoveBack(&move.job);

        const name = if (move.node) |n| n.name else baseName(move.job.source);
        var size_buf: [32]u8 = undefined;
        switch (move.job.outcome) {
            .moved => |m| {
                // The folder is now a link, which the scan shows as empty.
                if (move.node) |n| if (self.scan) |active| {
                    _ = active.removeNode(n);
                };
                self.invalidateCache();
                if (m.leftover_files > 0) {
                    self.notify(.info, "Moved \"{s}\" to {s}", .{ name, move.job.destination }, "{d} old files couldn't be deleted; they are in \"{s}{s}\".", .{ m.leftover_files, move.job.source, relocate.moving_suffix });
                } else if (!m.recorded) {
                    self.notify(.info, "Moved \"{s}\" to {s}", .{ name, move.job.destination }, "A link was left in its place, but it couldn't be added to the Moved list, so Move Back won't find it.", .{});
                } else {
                    self.notify(.success, "Moved \"{s}\" to {s}", .{ name, move.job.destination }, "{s} freed here. A link was left in its place.", .{format.bytes(&size_buf, move.job.bytes_done.load(.acquire))});
                }
            },
            .cancelled => |c| if (c.restored)
                self.notify(.info, "Move cancelled", .{}, "\"{s}\" was left where it was.", .{name})
            else
                self.notify(.failure, "Move cancelled, but the folder couldn't be renamed back", .{}, "Your files are in \"{s}{s}\". Rename it back to \"{s}\".", .{ move.job.source, relocate.moving_suffix, name }),
            .failed => |f| self.reportMoveFailure(&move.job, f, name, "move"),
        }
    }

    fn reportMoveBack(self: *App, job: *const relocate.Job) void {
        const name = baseName(job.source);
        var size_buf: [32]u8 = undefined;
        switch (job.outcome) {
            .moved => |m| {
                if (m.leftover_files > 0) {
                    self.notify(.info, "Moved \"{s}\" back to {s}", .{ name, job.destination }, "{d} files on the other drive couldn't be deleted; they are in \"{s}{s}\".", .{ m.leftover_files, job.source, relocate.moving_suffix });
                } else {
                    self.notify(.success, "Moved \"{s}\" back to {s}", .{ name, job.destination }, "{s} freed on {c}:. Rescan to see it here.", .{ format.bytes(&size_buf, job.bytes_done.load(.acquire)), job.source[0] });
                }
            },
            .cancelled => |c| if (c.restored)
                self.notify(.info, "Move Back cancelled", .{}, "\"{s}\" was left on the other drive.", .{name})
            else
                self.notify(.failure, "Move Back cancelled, but the folder couldn't be renamed back", .{}, "Your files are in \"{s}{s}\". Rename it back to \"{s}\".", .{ job.source, relocate.moving_suffix, name }),
            .failed => |f| self.reportMoveFailure(job, f, name, "move back"),
        }
    }

    fn reportMoveFailure(self: *App, job: *const relocate.Job, f: anytype, name: []const u8, comptime verb: []const u8) void {
        const back = job.kind == .move_back;
        const step: []const u8 = switch (f.step) {
            .release => "Windows wouldn't let go of the folder",
            .destination_exists => if (back) "Something other than the link is at the old path" else "Something is already there",
            .low_space => "There isn't enough free space for it",
            .create => if (back) "Couldn't make the folder at the old path" else "Couldn't make the folder on the other drive",
            .copy => "Copying failed",
            .contains_link => "The folder has a link inside it",
            .verify => "The copy didn't match the original",
            .link => if (back) "Couldn't put the folder in place of the link" else "Couldn't leave a link in its place",
        };
        if (!f.restored) {
            self.notify(.failure, "{s}, and the folder couldn't be renamed back", .{step}, "Your files are in \"{s}{s}\". Rename it back to \"{s}\".", .{ job.source, relocate.moving_suffix, name });
        } else if (f.step == .contains_link) {
            self.notify(.failure, "Couldn't " ++ verb ++ " \"{s}\"", .{name}, "It has a link or junction inside, which can't be copied safely. Nothing changed.", .{});
        } else if (f.step == .destination_exists or f.step == .low_space or (f.step == .verify and f.code == 0)) {
            self.notify(.failure, "Couldn't " ++ verb ++ " \"{s}\": {s}", .{ name, step }, "Nothing changed.", .{});
        } else {
            self.notify(.failure, "Couldn't " ++ verb ++ " \"{s}\": {s}", .{ name, step }, "Reason: {s} (code {d}). Nothing changed.", .{ relocate.describeError(f.code), f.code });
        }
    }

    // --- move back ------------------------------------------------------------------

    /// The "Move Back" confirmation. Owns its strings.
    const MoveBackDialog = struct {
        /// Where the folder is, e.g. `D:\Moved Apps\Old`.
        path: []u8,
        /// Where it goes back to.
        original: []u8,
        state: relocate.Moved.State,
    };

    fn askMoveBack(self: *App, item: relocate.Moved) void {
        if (self.scan) |active| {
            if (active.isScanning()) {
                self.notify(.info, "A scan is still running", .{}, "Move folders back once it finishes.", .{});
                return;
            }
        }
        const path = self.gpa.dupe(u8, item.path) catch return self.notify(.failure, "Couldn't prepare Move Back", .{}, "Out of memory.", .{});
        const original = self.gpa.dupe(u8, item.original) catch {
            self.gpa.free(path);
            return self.notify(.failure, "Couldn't prepare Move Back", .{}, "Out of memory.", .{});
        };
        self.closeMoveBackDialog();
        self.move_back_dialog = .{ .path = path, .original = original, .state = item.state };
    }

    fn closeMoveBackDialog(self: *App) void {
        if (self.move_back_dialog) |d| {
            self.gpa.free(d.path);
            self.gpa.free(d.original);
        }
        self.move_back_dialog = null;
    }

    fn drawMoveBackDialog(self: *App) void {
        const d = &(self.move_back_dialog orelse return);
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const gap = self.s(6);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const line_h = self.typo.pxF(text_small) + self.s(4);
        const panel_w = @min(sw - self.s(40), self.s(600));
        const content_w = panel_w - pad * 2;
        const notes = [_][:0]const u8{
            "The folder is copied back to where it was, then the link there is replaced with it.",
            "The copy on the other drive is deleted once the files are checked.",
            adminNote(),
        };
        const warning: ?[:0]const u8 = if (d.state == .link_missing)
            "The link at the old path is gone; the folder will be put there anyway."
        else
            null;
        const panel_h = pad + self.typo.pxF(text_heading) + self.s(14) + self.typo.pxF(text_body) + gap + line_h * 2 + self.s(12) +
            line_h * @as(f32, @floatFromInt(notes.len + @intFromBool(warning != null))) + self.s(18) + btn_h + pad;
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
        var buf: [512]u8 = undefined;
        self.typo.draw("Move Back", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(14);
        self.typo.draw(self.typo.fit(&buf, baseName(d.path), content_w, text_body), x, y, text_body, theme.text);
        y += self.typo.pxF(text_body) + gap;
        const label_w = self.typo.measure("From", text_small) + self.s(10);
        self.typo.draw("From", x, y, text_small, theme.text_dim);
        self.typo.draw(self.typo.fit(&buf, d.path, content_w - label_w, text_small), x + label_w, y, text_small, theme.text_dim);
        y += line_h;
        self.typo.draw("To", x, y, text_small, theme.text_dim);
        self.typo.draw(self.typo.fit(&buf, d.original, content_w - label_w, text_small), x + label_w, y, text_small, theme.accent);
        y += line_h + self.s(12);
        for (notes) |note| {
            self.typo.draw(self.typo.fit(&buf, note, content_w, text_small), x, y, text_small, theme.text_dim);
            y += line_h;
        }
        if (warning) |w| {
            self.typo.draw(self.typo.fit(&buf, w, content_w, text_small), x, y, text_small, theme.warning_text);
            y += line_h;
        }
        y += self.s(18);

        var right = panel.x + panel.width - pad;
        const start = self.styledButton(&right, y, "Move Back", .normal);
        const cancelled = self.button(&right, y, "Cancel");
        const outside_click = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);

        if (start) {
            self.startMoveBack();
        } else if (cancelled or outside_click or escape) {
            self.closeMoveBackDialog();
        }
    }

    fn startMoveBack(self: *App) void {
        const d = self.move_back_dialog orelse return;
        self.move_back_dialog = null;
        const move = self.gpa.create(MoveJob) catch {
            self.gpa.free(d.path);
            self.gpa.free(d.original);
            return self.notify(.failure, "Couldn't start Move Back", .{}, "Out of memory.", .{});
        };
        // The job owns the strings now; freeMoveJob frees them.
        move.* = .{
            .job = .{ .gpa = self.gpa, .kind = .move_back, .source = d.path, .destination = d.original },
            .node = null,
        };
        move.thread = std.Thread.spawn(.{}, relocate.Job.run, .{&move.job}) catch {
            self.freeMoveJob(move);
            self.notify(.failure, "Couldn't start Move Back", .{}, "The system refused to start a worker thread.", .{});
            return;
        };
        self.move_job = move;
    }

    fn drawMoving(self: *App) void {
        const move = self.move_job orelse return;
        const job = &move.job;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const bar_h = self.s(8);
        const panel_w = @min(sw - self.s(40), self.s(520));
        const content_w = panel_w - pad * 2;
        const panel_h = pad * 2 + self.typo.pxF(text_subtitle) + self.s(10) + self.typo.pxF(text_body) + self.s(12) + bar_h + self.s(10) + self.typo.pxF(text_small) + self.s(16) + btn_h;
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.05, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const phase = job.currentPhase();
        const dots: usize = @intFromFloat(@mod(rl.time() * 2.5, 4.0));
        const back = job.kind == .move_back;
        const title: []const u8 = switch (phase) {
            .starting => if (back) "Measuring the folder" else "Getting ready",
            .copying => if (back) "Copying back" else "Copying",
            .checking => "Checking the copy",
            .linking => if (back) "Putting it in place" else "Leaving a link",
            .cleaning => if (back) "Deleting the moved copy" else "Deleting the original",
            .undoing => "Undoing",
        };
        var buf: [512]u8 = undefined;
        var y = panel.y + pad;
        const x = panel.x + pad;
        self.typo.draw(printZ(&buf, "{s}{s}", .{ title, "..."[0..dots] }), x, y, text_subtitle, theme.text);
        y += self.typo.pxF(text_subtitle) + self.s(10);
        self.typo.draw(self.typo.fit(&buf, job.destination, content_w, text_body), x, y, text_body, theme.text_dim);
        y += self.typo.pxF(text_body) + self.s(12);

        const done = job.progressBytes();
        const expected = job.expected_bytes.load(.acquire);
        const fraction: f32 = if (expected == 0) 0 else @floatCast(@min(1.0, model.fractionOf(done, expected)));
        rl.drawRectangleRounded(.{ .x = x, .y = y, .width = content_w, .height = bar_h }, 1, 6, theme.bar);
        if (fraction > 0) rl.drawRectangleRounded(.{ .x = x, .y = y, .width = @max(bar_h, content_w * fraction), .height = bar_h }, 1, 6, theme.accent);
        y += bar_h + self.s(10);
        var done_buf: [32]u8 = undefined;
        var total_buf: [32]u8 = undefined;
        self.typo.draw(printZ(&buf, "{s} of about {s}  ·  {d} files", .{
            format.bytes(&done_buf, done),
            format.bytes(&total_buf, expected),
            job.files_done.load(.acquire),
        }), x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(16);

        // Only the copy can be stopped; the other steps are quick.
        if (phase == .copying and !job.cancelled()) {
            var right = panel.x + panel.width - pad;
            if (self.button(&right, y, "Cancel")) job.requestCancel();
        } else if (job.cancelled()) {
            self.typo.drawCentered("Cancelling...", x, y, btn_h, text_small, theme.text_dim);
        }
    }

    // --- file manager ----------------------------------------------------------

    /// Open the File Manager on the folders each side was last on. From a
    /// scan, the left side opens on the folder on show instead. A side used
    /// for the first time opens on a drive: the first on the left, the
    /// next on the right.
    fn openManager(self: *App) void {
        if (self.mode == .manager) return;
        const m = self.gpa.create(Manager) catch {
            self.notify(.failure, "Couldn't open the File Manager", .{}, "Out of memory.", .{});
            return;
        };
        m.* = .{ .return_mode = self.mode, .sizes = .init(self.gpa) };
        for (&m.panes, self.settings.fm_sort) |*pane, saved| {
            pane.sort = .{ .key = switch (saved.key) {
                .name => .name,
                .size => .size,
                .modified => .modified,
            }, .descending = saved.descending };
        }

        var left_owned: ?[]u8 = null;
        defer if (left_owned) |p| self.gpa.free(p);
        const left: []const u8 = blk: {
            if (m.return_mode == .browsing) {
                if (self.nav.items.len > 0) {
                    left_owned = scanner.buildPathAlloc(self.gpa, self.nav.items[self.nav.items.len - 1]) catch null;
                    if (left_owned) |p| break :blk p;
                }
            }
            const saved = self.settings.fm_folder[0].slice();
            break :blk if (saved.len > 0) saved else self.fmDefaultPath(0);
        };
        const saved_right = self.settings.fm_folder[1].slice();
        const right: []const u8 = if (saved_right.len > 0) saved_right else self.fmDefaultPath(1);
        self.manager = m;
        self.mode = .manager;
        self.fmLoad(&m.panes[0], left, null);
        self.fmLoad(&m.panes[1], right, null);
    }

    /// Where a side opens when it has no folder to go back to.
    fn fmDefaultPath(self: *const App, index: usize) []const u8 {
        if (self.roots.len == 0) return "/";
        return self.roots[@min(index, self.roots.len - 1)].path;
    }

    fn closeManager(self: *App) void {
        const m = self.manager orelse return;
        if (m.transfer != null or m.recycle != null) return;
        self.mode = if (m.return_mode == .manager) .picker else m.return_mode;
        self.freeManager();
    }

    fn freeManager(self: *App) void {
        const m = self.manager orelse return;
        for (&m.panes) |*pane| {
            if (pane.job) |job| job.abandon();
            pane.job = null;
            fmStopSearch(pane);
            self.fmClearPane(pane);
        }
        if (m.pending) |*pending| pending.arena.deinit();
        if (m.rename_from.len > 0) self.gpa.free(m.rename_from);
        if (m.rename_dir.len > 0) self.gpa.free(m.rename_dir);
        m.batch.free();
        m.sizes.deinit();
        if (m.undo) |*undo| undo.arena.deinit();
        self.gpa.destroy(m);
        self.manager = null;
    }

    fn fmClearPane(self: *App, pane: *FmPane) void {
        if (pane.folder) |*folder| folder.deinit();
        pane.folder = null;
        self.gpa.free(pane.marks);
        pane.marks = &.{};
        pane.shown = 0;
        pane.results = false;
    }

    /// Start listing `path` for `pane`, in the background. With
    /// `focus_name`, the cursor goes on that item, such as the folder just
    /// left by going up. The folder on show stays until the new one is
    /// ready, and stays if `path` can't be read.
    fn fmLoad(self: *App, pane: *FmPane, path: []const u8, focus_name: ?[]const u8) void {
        // Going anywhere, even back to the folder searched, ends a search.
        fmStopSearch(pane);
        if (pane.job) |old| old.abandon();
        pane.job = filemgr.ListJob.start(self.gpa, self.io, path, focus_name);
        pane.job_started = rl.time();
        if (pane.job == null) self.notify(.failure, "Couldn't open the folder", .{}, "Out of memory.", .{});
    }

    /// Show a finished listing, or say why it failed.
    fn fmFinishLoad(self: *App, pane: *FmPane) void {
        const job = pane.job orelse return;
        if (!job.isDone()) return;
        pane.job = null;
        defer job.free();
        const index: usize = if (self.manager) |m| (if (pane == &m.panes[1]) 1 else 0) else 0;
        var folder = job.take() catch |err| {
            // A remembered folder that is gone (or a drive unplugged):
            // open the side on its drive instead, without a fuss.
            const fallback = self.fmDefaultPath(index);
            if (pane.folder == null and !std.mem.eql(u8, job.path, fallback)) {
                self.fmLoad(pane, fallback, null);
                return;
            }
            switch (err) {
                error.OutOfMemory => self.notify(.failure, "Couldn't open the folder", .{}, "Out of memory.", .{}),
                error.Unreadable => self.notify(.failure, "Couldn't open the folder", .{}, "{s} can't be read. It may be gone, or need permission.", .{job.path}),
            }
            return;
        };
        const focus_name: ?[]const u8 = if (job.focus_name.len > 0) job.focus_name else null;
        const same = if (pane.folder) |old| std.mem.eql(u8, old.path, folder.path) else false;
        // Another folder starts unfiltered.
        if (!same) pane.filter.len = 0;
        var shown = filemgr.sortFiltered(folder.entries, &.{}, pane.sort, pane.filter.slice());
        if (focus_name) |name| {
            // An item just made or renamed is shown, even if the filter
            // would hide it.
            for (folder.entries[shown..]) |entry| {
                if (filemgr.namesEqual(entry.name, name)) {
                    pane.filter.len = 0;
                    shown = filemgr.sortFiltered(folder.entries, &.{}, pane.sort, "");
                    break;
                }
            }
        }
        const marks = self.gpa.alloc(bool, folder.entries.len) catch {
            folder.deinit();
            self.notify(.failure, "Couldn't open the folder", .{}, "Out of memory.", .{});
            return;
        };
        @memset(marks, false);
        const old_cursor = pane.cursor;
        self.fmClearPane(pane);
        pane.folder = folder;
        pane.marks = marks;
        pane.shown = shown;
        self.fmRememberFolder(index, folder.path);
        pane.anchor = null;
        if (same) {
            // A reload: stay where we were.
            pane.cursor = if (old_cursor) |c| (if (shown == 0) null else @min(c, shown - 1)) else null;
        } else {
            pane.cursor = null;
            pane.scroll = 0;
        }
        if (focus_name) |name| {
            for (folder.entries[0..shown], 0..) |entry, i| {
                if (filemgr.namesEqual(entry.name, name)) {
                    pane.cursor = i;
                    pane.marks[i] = true;
                    pane.anchor = i;
                    pane.reveal = true;
                    break;
                }
            }
        }
        self.fmApplySizes(pane);
    }

    /// Save the folder a side is on, for next time.
    fn fmRememberFolder(self: *App, index: usize, path: []const u8) void {
        const saved = &self.settings.fm_folder[index];
        if (std.mem.eql(u8, saved.slice(), path)) return;
        saved.* = settings_mod.FolderPath.init(path) orelse return;
        self.saveConfig();
    }

    fn fmReload(self: *App, pane: *FmPane) void {
        // A listing on its way is as fresh as a reload.
        if (pane.job != null) return;
        if (pane.results) {
            self.fmStartSearch(pane);
            return;
        }
        const folder = pane.folder orelse return;
        const path = self.gpa.dupe(u8, folder.path) catch return;
        defer self.gpa.free(path);
        self.fmLoad(pane, path, null);
    }

    fn fmReloadBoth(self: *App) void {
        const m = self.manager orelse return;
        // Copies, moves and deletes change folder sizes: measure again.
        m.sizes.forget();
        for (&m.panes) |*pane| self.fmReload(pane);
    }

    /// The filter or Search subfolders changed: search again a moment after
    /// the last key, or go back to the folder's own list.
    fn fmSearchChanged(self: *App, pane: *FmPane) void {
        if (pane.deep and pane.filter.len > 0) {
            pane.search_due = rl.time() + 0.3;
            return;
        }
        fmStopSearch(pane);
        if (pane.results) {
            // Back to the folder searched, with the filter as it is.
            const folder = pane.folder orelse return;
            const path = self.gpa.dupe(u8, folder.path) catch return;
            defer self.gpa.free(path);
            self.fmLoad(pane, path, null);
        }
    }

    /// Search the folder on show (or the one searched last) and its
    /// subfolders for the filter. The results replace the list as they come.
    fn fmStartSearch(self: *App, pane: *FmPane) void {
        fmStopSearch(pane);
        if (pane.job != null or pane.filter.len == 0) return;
        const folder = pane.folder orelse return;
        pane.search = filemgr.SearchJob.start(self.gpa, self.io, folder.path, pane.filter.slice());
        if (pane.search == null) {
            self.notify(.failure, "Couldn't search", .{}, "Out of memory, or no worker thread could start.", .{});
            return;
        }
        pane.search_shown = std.math.maxInt(usize);
        pane.search_shown_at = rl.time();
    }

    /// Forget the search under way, and any search waiting to start.
    fn fmStopSearch(pane: *FmPane) void {
        if (pane.search) |job| job.abandon();
        pane.search = null;
        pane.search_due = 0;
    }

    /// Start a search that is due, and bring the results on show up to date:
    /// a few times a second while it runs, and once more when it ends.
    fn fmPollSearch(self: *App, pane: *FmPane) void {
        if (pane.search_due != 0 and rl.time() >= pane.search_due and pane.job == null) {
            pane.search_due = 0;
            self.fmStartSearch(pane);
        }
        const job = pane.search orelse return;
        const done = job.isDone();
        const count = job.found();
        const now = rl.time();
        // The first time, soon after starting, so the old list goes even
        // if nothing is found for a while.
        const first = pane.search_shown == std.math.maxInt(usize);
        const wait: f64 = if (first) 0.15 else 0.25;
        if (!done and (count == pane.search_shown or now - pane.search_shown_at < wait)) return;
        pane.search_folders = job.folders.load(.monotonic);
        pane.search_capped = job.capped.load(.monotonic);
        pane.search_stopped = job.cancel.load(.monotonic);
        self.fmShowResults(pane, job.root, job.matches[0..count]);
        pane.search_shown = count;
        pane.search_shown_at = now;
        if (done) {
            job.free();
            pane.search = null;
        }
    }

    /// Put search results on show in place of the list, keeping the
    /// selection and the cursor on the items they were on.
    fn fmShowResults(self: *App, pane: *FmPane, root: []const u8, found: []const filemgr.Entry) void {
        var folder: filemgr.Folder = .{ .arena = .init(self.gpa), .path = "", .entries = &.{} };
        const a = folder.arena.allocator();
        const marks = self.gpa.alloc(bool, found.len) catch {
            folder.deinit();
            return;
        };
        const ok = blk: {
            folder.path = a.dupe(u8, root) catch break :blk false;
            const entries = a.alloc(filemgr.Entry, found.len) catch break :blk false;
            for (entries, found) |*entry, match| {
                entry.* = match;
                entry.name = a.dupe(u8, match.name) catch break :blk false;
            }
            folder.entries = entries;
            break :blk true;
        };
        if (!ok) {
            folder.deinit();
            self.gpa.free(marks);
            return;
        }
        @memset(marks, false);
        const was_results = pane.results;
        var cursor_name: ?[]const u8 = null;
        if (pane.folder) |old| {
            if (was_results) {
                var picked: std.StringHashMapUnmanaged(void) = .empty;
                defer picked.deinit(self.gpa);
                for (old.entries, pane.marks) |entry, marked| {
                    if (marked) picked.put(self.gpa, entry.name, {}) catch {};
                }
                if (picked.count() > 0) {
                    for (folder.entries, marks) |entry, *mark| mark.* = picked.contains(entry.name);
                }
                if (pane.cursor) |c| cursor_name = a.dupe(u8, old.entries[c].name) catch null;
            }
        }
        const shown = filemgr.sortFiltered(folder.entries, marks, pane.sort, "");
        self.fmClearPane(pane);
        pane.folder = folder;
        pane.marks = marks;
        pane.shown = shown;
        pane.results = true;
        pane.anchor = null;
        pane.cursor = null;
        if (cursor_name) |name| {
            for (folder.entries, 0..) |entry, i| {
                if (std.mem.eql(u8, entry.name, name)) pane.cursor = i;
            }
        }
        if (!was_results) pane.scroll = 0;
        self.fmApplySizes(pane);
    }

    fn fmMarkedCount(pane: *const FmPane) usize {
        var n: usize = 0;
        for (pane.marks) |marked| n += @intFromBool(marked);
        return n;
    }

    /// Whether a folder is among the selected items.
    fn fmAnyFolderMarked(pane: *const FmPane) bool {
        const folder = pane.folder orelse return false;
        for (folder.entries[0..pane.shown], 0..) |entry, i| {
            if (pane.marks[i] and entry.is_dir) return true;
        }
        return false;
    }

    /// The first marked item, for Rename.
    fn fmFirstMarked(pane: *const FmPane) ?usize {
        for (pane.marks, 0..) |marked, i| {
            if (marked) return i;
        }
        return null;
    }

    /// Open a folder in its pane, or a file in its app.
    fn fmOpen(self: *App, pane: *FmPane, index: usize) void {
        const folder = pane.folder orelse return;
        const entry = folder.entries[index];
        const path = filemgr.join(self.gpa, folder.path, entry.name) catch return;
        defer self.gpa.free(path);
        if (entry.is_dir) {
            self.fmLoad(pane, path, null);
        } else {
            shell.openFolder(self.gpa, path) catch self.notify(.failure, "Couldn't open the file", .{}, "{s}", .{path});
        }
    }

    fn fmUp(self: *App, pane: *FmPane) void {
        const folder = pane.folder orelse return;
        const up = filemgr.parent(folder.path) orelse return;
        const leaving = std.fs.path.basename(folder.path);
        const up_owned = self.gpa.dupe(u8, up) catch return;
        defer self.gpa.free(up_owned);
        const name_owned = self.gpa.dupe(u8, leaving) catch return;
        defer self.gpa.free(name_owned);
        self.fmLoad(pane, up_owned, name_owned);
    }

    fn drawManager(self: *App) void {
        const m = self.manager orelse {
            self.mode = .picker;
            return;
        };
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const pad = self.s(16);
        const top = self.menuBarHeight() + pad;
        const bottom = sh - self.footerHeight() - pad;
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const x = pad;
        const w = sw - pad * 2;

        const active = &m.panes[m.active];
        const other = &m.panes[1 - m.active];
        const marked = fmMarkedCount(active);
        const loaded = active.folder != null and other.folder != null;

        // Ctrl+F types in the active side's filter.
        if (keys_enabled and commandKeyDown() and rl.keyPressed(rl.key_f)) {
            m.filter_typing = m.active;
            self.focus.index = null;
        }
        // Ctrl+Z undoes the last rename.
        if (keys_enabled and commandKeyDown() and rl.keyPressed(rl.key_z) and m.filter_typing == null) self.fmUndoRename();

        // Title and the buttons that act on the active side.
        self.typo.drawCentered("File Manager", x, top, btn_h, text_heading, theme.text);
        var right = x + w;
        if (self.toolButton(&right, top, .close, "Close", "Close the File Manager")) {
            self.closeManager();
            return;
        }
        right -= self.s(12);
        const refresh = self.toolButton(&right, top, .refresh, "Refresh", "Read both folders again");
        // While folders are being measured, the button stops it.
        const measuring = m.sizes.busy();
        const sizes_button = if (measuring)
            self.toolButton(&right, top, .close, "Stop Sizes", "Stop measuring folders")
        else
            self.toolButtonEnabled(&right, top, .measure, "Folder Sizes", "Measure the selected folders, or every folder here if none is selected (Space)", active.folder != null);
        const new_folder = self.toolButtonEnabled(&right, top, .new_folder, "New Folder", "Make a folder here (F7)", active.folder != null and !active.results);
        const rename = self.toolButtonEnabled(&right, top, .edit, "Rename", "Rename the selected items (F2)", marked > 0);
        const delete = self.toolButtonEnabled(&right, top, .trash, "Delete", "Move the selected items to the " ++ shell.bin_name ++ " (Delete)", marked > 0 and shell.recycleSupported());
        const can_transfer = filemgr.transfer_supported and marked > 0 and loaded;
        const move = self.toolButtonEnabled(&right, top, .move_files, "Move", if (filemgr.transfer_supported) "Move the selected items to the other side (F6)" else "Moving works on Windows, Linux and macOS", can_transfer);
        const copy = self.toolButtonEnabled(&right, top, .copy, "Copy", if (filemgr.transfer_supported) "Copy the selected items to the other side (F5)" else "Copying works on Windows, Linux and macOS", can_transfer);

        // The two sides.
        const gap = self.s(12);
        const panes_top = top + btn_h + self.s(12);
        const pane_w = @floor((w - gap) / 2);
        const pane_h = bottom - panes_top;
        var keys: FmKeys = .{};
        m.drop = null;
        for (&m.panes, 0..) |*pane, i| {
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (pane_w + gap), .y = panes_top, .width = pane_w, .height = pane_h };
            const pane_keys = self.drawPane(m, pane, i, r);
            if (i == m.active) keys = pane_keys;
        }
        self.fmTabBetweenSides(m);
        m.filter_handoff = false;
        self.fmUpdateDrag(m);

        // Act once both sides are drawn, so nothing is swapped mid-draw.
        const act_active = &m.panes[m.active];
        if (refresh) self.fmReloadBoth();
        if (sizes_button) {
            if (measuring) m.sizes.cancel() else self.fmMeasure(!fmAnyFolderMarked(act_active));
        }
        if (keys.measure) self.fmMeasure(false);
        if (new_folder or (keys.new_folder and act_active.folder != null and !act_active.results)) self.fmAskNewFolder();
        if (rename or (keys.rename and fmMarkedCount(act_active) > 0)) self.fmAskRename();
        if ((delete or keys.delete) and fmMarkedCount(act_active) > 0 and shell.recycleSupported()) m.dialog = .confirm_delete;
        if (filemgr.transfer_supported and loaded) {
            if (copy or keys.copy) self.fmStartTransfer(.copy);
            if (move or keys.move) self.fmStartTransfer(.move);
        }
    }

    const FmKeys = struct {
        copy: bool = false,
        move: bool = false,
        rename: bool = false,
        delete: bool = false,
        new_folder: bool = false,
        measure: bool = false,
    };

    /// One side: its drives, its path, and its list. Returns the keys
    /// pressed for the buttons while it is the active side.
    /// Tab goes from one side's list to the other's, as in two-pane file
    /// managers, instead of through every button between them. With nothing
    /// in focus it goes to the active side. Shift+Tab still walks back
    /// through the buttons.
    fn fmTabBetweenSides(self: *App, m: *Manager) void {
        const f = &self.focus;
        if (f.step != 1 or m.dialog != .none) return;
        const left = m.panes[0].focus_slot orelse return;
        const right = m.panes[1].focus_slot orelse return;
        const target = if (f.index == null)
            m.panes[m.active].focus_slot.?
        else if (f.index == left)
            right
        else if (f.index == right)
            left
        else
            return;
        if (target >= Focus.max) return;
        f.index = target;
        f.step = 0;
        const b = f.boxes[target];
        f.ring = .{ .x = b.x, .y = b.y, .width = b.w, .height = b.h };
        m.active = if (target == left) 0 else 1;
    }

    fn drawPane(self: *App, m: *Manager, pane: *FmPane, index: usize, r: rl.Rectangle) FmKeys {
        const pad = self.s(10);
        const is_active = m.active == index;
        rl.drawRectangleRec(r, theme.panel);
        if (hovering(r) and (clicked() or rl.mousePressedRight())) m.active = index;

        var y = r.y + pad;
        const inner_x = r.x + pad;
        const inner_w = r.width - pad * 2;

        // The drives, with the one this side is on picked.
        var labels: [32][:0]const u8 = undefined;
        var label_bufs: [32][64]u8 = undefined;
        const root_count = @min(self.roots.len, labels.len);
        // While a folder loads, show where it's going, not where it was.
        const shown_path: ?[]const u8 = if (pane.job) |job| job.path else if (pane.folder) |folder| folder.path else null;
        var on_root: usize = std.math.maxInt(usize);
        var best_len: usize = 0;
        for (self.roots[0..root_count], 0..) |root, i| {
            labels[i] = printZ(&label_bufs[i], "{s}", .{root.label});
            if (shown_path) |path| {
                if (root.path.len >= best_len and filemgr.isInside(path, root.path)) {
                    on_root = i;
                    best_len = root.path.len;
                }
            }
        }
        const chips = self.drawChips(inner_x, y, inner_w, labels[0..root_count], on_root);
        if (chips.picked) |i| {
            m.active = index;
            self.fmLoad(pane, self.roots[i].path, null);
        }
        y += chips.height + self.s(8);

        // The path, with Up at its right.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        var right = inner_x + inner_w;
        const can_go_up = if (pane.folder) |folder| filemgr.parent(folder.path) != null else false;
        if (self.toolButtonEnabled(&right, y, .up, "Up", "Go up a folder (Backspace)", can_go_up)) {
            m.active = index;
            self.fmUp(pane);
        }
        right -= self.s(8);
        if (self.toolButtonEnabled(&right, y, .close, "Clear", "Clear the filter (Esc)", pane.filter.len > 0)) {
            m.active = index;
            pane.filter.len = 0;
            fmResort(pane, pane.sort);
            self.fmSearchChanged(pane);
        }
        var type_search = false;
        if (self.toolToggle(&right, y, .subfolders, "Subfolders", "Search subfolders too: the filter looks through every folder under this one", pane.deep)) {
            m.active = index;
            pane.deep = !pane.deep;
            // Turned on with nothing typed: type the search next.
            type_search = pane.deep and pane.filter.len == 0;
            self.fmSearchChanged(pane);
            if (pane.search_due != 0) pane.search_due = rl.time();
        }
        if (pane.search != null) {
            if (self.toolButton(&right, y, .close, "Stop", "Stop searching")) {
                if (pane.search) |job| job.stop();
            }
        }
        const filter_w = @min(self.s(220), inner_w * 0.35);
        right -= filter_w + self.s(4);
        self.drawPaneFilter(m, pane, index, .{ .x = right, .y = y, .width = filter_w, .height = btn_h });
        if (type_search) {
            // After the filter box, which takes this click as one outside it.
            m.filter_typing = index;
            self.focus.index = null;
        }
        var buf: [512]u8 = undefined;
        // Read again: a drive or Up above may have started another listing.
        const path_text: []const u8 = if (pane.job) |job| job.path else if (pane.folder) |folder| folder.path else "";
        self.typo.drawCentered(self.typo.fit(&buf, path_text, right - inner_x - self.s(12), text_body), inner_x, y, btn_h, text_body, theme.text);
        y += btn_h + self.s(8);

        // The list.
        const status_h = self.typo.pxF(text_small) + self.s(10);
        const list = rl.Rectangle{ .x = r.x, .y = y, .width = r.width, .height = r.y + r.height - status_h - y };
        const keys = self.drawPaneList(m, pane, index, list);

        // How many items, and how many picked; or that a slow folder is
        // still loading.
        const slow = pane.job != null and rl.time() - pane.job_started > 0.2;
        if (slow) {
            self.typo.drawCentered("Loading...", inner_x, r.y + r.height - status_h, status_h, text_small, theme.text_dim);
        } else if (pane.folder) |folder| {
            const marked = fmMarkedCount(pane);
            var size_buf: [32]u8 = undefined;
            const total = folder.entries.len;
            const measuring = if (m.sizes.progress()) |now| (if (filemgr.parent(now.path)) |up| filemgr.namesEqual(up, folder.path) else false) else false;
            const status = if (measuring) blk: {
                // The folder being measured is on this side.
                const now = m.sizes.progress().?;
                const waiting = m.sizes.remaining() - 1;
                const name = std.fs.path.basename(now.path);
                if (waiting == 0) break :blk printZ(&buf, "Measuring {s}: {s} so far", .{ name, format.bytes(&size_buf, now.bytes) });
                break :blk printZ(&buf, "Measuring {s}: {s} so far  ·  {d} more waiting", .{ name, format.bytes(&size_buf, now.bytes), waiting });
            } else if (marked > 0) blk: {
                var bytes: u64 = 0;
                var unmeasured: usize = 0;
                for (folder.entries, pane.marks) |entry, picked| {
                    if (!picked) continue;
                    bytes += entry.size;
                    if (entry.is_dir and !entry.measured) unmeasured += 1;
                }
                if (bytes == 0 and unmeasured == marked) break :blk printZ(&buf, "{d} of {d} selected", .{ marked, pane.shown });
                if (unmeasured == 0) break :blk printZ(&buf, "{d} of {d} selected  ·  {s}", .{ marked, pane.shown, format.bytes(&size_buf, bytes) });
                // Folders not yet measured count as nothing.
                break :blk printZ(&buf, "{d} of {d} selected  ·  {s}, not counting {d} {s} (Space measures)", .{ marked, pane.shown, format.bytes(&size_buf, bytes), unmeasured, if (unmeasured == 1) "folder" else "folders" });
            } else if (pane.search) |job|
                printZ(&buf, "Searching...  {d} found in {d} {s}", .{ job.found(), job.folders.load(.monotonic), if (job.folders.load(.monotonic) == 1) "folder" else "folders" })
            else if (pane.results) blk: {
                const folders = pane.search_folders;
                const folder_word = if (folders == 1) "folder" else "folders";
                if (pane.search_capped) break :blk printZ(&buf, "The first {d} found, in {d} {s}. Type more to narrow the search.", .{ total, folders, folder_word });
                if (pane.search_stopped) break :blk printZ(&buf, "Stopped: {d} found in {d} {s}", .{ total, folders, folder_word });
                break :blk printZ(&buf, "{d} found in {d} {s}", .{ total, folders, folder_word });
            } else if (pane.filter.len > 0)
                printZ(&buf, "{d} of {d} {s} match", .{ pane.shown, total, if (total == 1) "item" else "items" })
            else
                printZ(&buf, "{d} {s}", .{ total, if (total == 1) "item" else "items" });
            self.typo.drawCentered(status, inner_x, r.y + r.height - status_h, status_h, text_small, theme.text_dim);
        }

        // The active side has the accent border.
        if (is_active) {
            rl.drawRectangleLines(r, 2, theme.accent);
        } else {
            rl.drawRectangleLines(r, 1, theme.border);
        }
        return keys;
    }

    /// A side's filter box. Click it, Tab to it, or press Ctrl+F to type;
    /// the list narrows as you type. Enter or Down goes to the list, Esc
    /// clears the filter.
    fn drawPaneFilter(self: *App, m: *Manager, pane: *FmPane, index: usize, box: rl.Rectangle) void {
        const hit = self.focusable(box, true);
        const hovered = hovering(box);
        if (hit.focused and m.filter_typing != index) m.filter_typing = index;
        if (hovered and clicked()) {
            m.filter_typing = index;
        } else if (m.filter_typing == index and clicked()) {
            m.filter_typing = null;
        }
        if (m.filter_typing == index) m.active = index;

        var changed = false;
        if (m.filter_typing == index and keys_enabled) {
            const enter = rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter);
            if (rl.keyPressed(rl.key_escape)) {
                changed = pane.filter.len > 0;
                pane.filter.len = 0;
                m.filter_typing = null;
            } else if (enter or rl.keyPressed(rl.key_down)) {
                // On to the list, with its first row picked.
                m.filter_typing = null;
                m.filter_handoff = true;
                self.focus.press = false;
                if (pane.focus_slot) |slot| self.focus.index = slot;
                if (pane.shown > 0) {
                    @memset(pane.marks, false);
                    pane.marks[0] = true;
                    pane.cursor = 0;
                    pane.anchor = 0;
                    pane.reveal = true;
                }
            } else if (self.focus.step != 0) {
                // Tab moves on.
                m.filter_typing = null;
            } else {
                changed = pane.filter.takeKeys(pane.filter.buf.len);
            }
        }
        if (changed) {
            fmResort(pane, pane.sort);
            if (pane.cursor == null) pane.scroll = 0;
            self.fmSearchChanged(pane);
        }

        const typing = m.filter_typing == index;
        rl.drawRectangleRounded(box, 0.2, 6, theme.bg);
        rl.drawRectangleLines(box, if (typing) 2 else 1, if (typing or hovered or hit.focused) theme.accent else theme.border);
        const icon_size = self.s(14);
        const icon_x = box.x + self.s(8);
        self.drawIcon(.analyze, icon_x, box.y + (box.height - icon_size) / 2, icon_size, theme.text_dim);
        const text_x = icon_x + icon_size + self.s(6);
        const text_room = box.x + box.width - self.s(8) - text_x;
        var fit_buf: [96]u8 = undefined;
        const shown = self.typo.fit(&fit_buf, pane.filter.slice(), text_room, text_body);
        if (pane.filter.len == 0) {
            if (!typing) self.typo.drawCentered(if (pane.deep) "Search subfolders" else "Filter (" ++ command_key ++ "+F)", text_x, box.y, box.height, text_body, theme.text_dim);
        } else {
            self.typo.drawCentered(shown, text_x, box.y, box.height, text_body, theme.text);
        }
        if (typing) self.drawCaret(&pane.filter, shown, text_x, box);
    }

    /// What the Size column shows: a file's size, a measured folder's, or
    /// for a folder being measured, the bytes found so far. Empty for a
    /// folder not measured.
    fn fmSizeText(self: *App, buf: *[32]u8, m: *Manager, dir: []const u8, entry: filemgr.Entry) [:0]const u8 {
        _ = self;
        if (!entry.is_dir) return format.bytesZ(buf, entry.size);
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        if (filemgr.joinBuf(&path_buf, dir, entry.name)) |path| {
            if (m.sizes.progress()) |now| {
                if (std.mem.eql(u8, now.path, path)) {
                    var bytes_buf: [32]u8 = undefined;
                    return printZ(buf, "{s}...", .{format.bytes(&bytes_buf, now.bytes)});
                }
            }
            if (m.sizes.pending(path)) return "...";
        }
        if (entry.measured) return format.bytesZ(buf, entry.size);
        return "";
    }

    fn drawPaneList(self: *App, m: *Manager, pane: *FmPane, index: usize, area: rl.Rectangle) FmKeys {
        const pad = self.s(10);
        const row_h = self.s(base_row_h);
        const header_h = self.s(base_list_header_h);
        const icon_w = self.s(base_icon_w);
        const size_w = self.s(90);
        const date_w = self.s(150);
        const right_edge = area.x + area.width - pad;
        const date_x = right_edge - date_w;
        const size_right = date_x - self.s(12);
        const name_x = area.x + pad + icon_w;
        const name_max_w = size_right - size_w - name_x;

        rl.drawLine(.{ .x = area.x, .y = area.y }, .{ .x = area.x + area.width, .y = area.y }, 1, theme.border);

        // The column headings sort the list: click one, or Tab to it and
        // press Enter; again to turn the order round.
        const Heading = struct { label: [:0]const u8, key: filemgr.SortKey, rect: rl.Rectangle, right_aligned: bool };
        const headings = [_]Heading{
            .{ .label = "NAME", .key = .name, .rect = .{ .x = name_x - self.s(6), .y = area.y, .width = size_right - size_w - name_x, .height = header_h }, .right_aligned = false },
            .{ .label = "SIZE", .key = .size, .rect = .{ .x = size_right - size_w, .y = area.y, .width = size_w + self.s(6), .height = header_h }, .right_aligned = true },
            .{ .label = "MODIFIED", .key = .modified, .rect = .{ .x = date_x - self.s(6), .y = area.y, .width = right_edge - date_x + self.s(6), .height = header_h }, .right_aligned = false },
        };
        var sort_by: ?filemgr.SortKey = null;
        for (headings) |heading| {
            const hit = self.focusable(heading.rect, true);
            const hovered = hovering(heading.rect);
            const sorted_here = pane.sort.key == heading.key;
            const color = if (sorted_here or hovered or hit.focused) theme.text else theme.text_dim;
            const label_w = self.typo.measure(heading.label, text_small);
            const arrow_w = self.s(8);
            const arrow_gap = self.s(5);
            const label_x = if (heading.right_aligned) size_right - label_w else heading.rect.x + self.s(6);
            self.typo.drawCentered(heading.label, label_x, area.y, header_h, text_small, color);
            if (sorted_here) {
                // A small chevron: up for A to Z and smallest or oldest first.
                const ax = if (heading.right_aligned) label_x - arrow_gap - arrow_w else label_x + label_w + arrow_gap;
                const cy = area.y + header_h / 2;
                const half = arrow_w / 2;
                const rise = self.s(2.5);
                const tip_y = if (pane.sort.descending) cy + rise else cy - rise;
                const base_y = if (pane.sort.descending) cy - rise else cy + rise;
                rl.drawLine(.{ .x = ax, .y = base_y }, .{ .x = ax + half, .y = tip_y }, @max(1, self.s(1.5)), theme.text);
                rl.drawLine(.{ .x = ax + half, .y = tip_y }, .{ .x = ax + arrow_w, .y = base_y }, @max(1, self.s(1.5)), theme.text);
            }
            if ((hovered and clicked()) or hit.pressed) sort_by = heading.key;
        }
        if (sort_by) |key| {
            m.active = index;
            fmResort(pane, pane.sort.pick(key));
            self.settings.fm_sort[index] = .{ .key = switch (pane.sort.key) {
                .name => .name,
                .size => .size,
                .modified => .modified,
            }, .descending = pane.sort.descending };
            self.saveConfig();
        }

        const list_top = area.y + header_h;
        const view = rl.Rectangle{ .x = area.x, .y = list_top, .width = area.width, .height = @max(0, area.height - header_h) };
        // The list is one stop in the Tab order: focused, it is the active
        // side and the arrow keys move in it.
        const slot = self.focus.count;
        const focus = self.focusable(view, true);
        // Under a dialog nothing joins the Tab order; keep the last slot.
        if (self.focus.count > slot) pane.focus_slot = slot;
        if (focus.focused) m.active = index;

        const folder = pane.folder orelse return .{};
        // Only what the filter lets through.
        const entries = folder.entries[0..pane.shown];
        const count = entries.len;
        const folder_path = folder.path;
        // Folders waiting to be measured show it, if any are waiting.
        const measuring_here = m.sizes.remaining() > 0;

        // The keyboard, for the active side, unless a filter has it.
        var keys: FmKeys = .{};
        const take_keys = m.active == index and keys_enabled and m.filter_typing == null and !m.filter_handoff and (focus.focused or !self.hasFocus());
        var open_index: ?usize = null;
        var go_up = false;
        var menu_key = false;
        if (take_keys) {
            const list_keys = listKeys(pane.cursor, count, view.height / row_h);
            const shift = rl.keyDown(rl.key_left_shift) or rl.keyDown(rl.key_right_shift);
            const command = commandKeyDown();
            if (list_keys.select) |i| {
                if (shift and pane.anchor != null) {
                    fmMarkRange(pane, pane.anchor.?, i);
                } else {
                    @memset(pane.marks, false);
                    pane.marks[i] = true;
                    pane.anchor = i;
                }
                pane.cursor = i;
                pane.reveal = true;
            }
            // Space measures folders; Enter opens.
            const space = rl.keyPressed(rl.key_space);
            if ((list_keys.open or (focus.pressed and !space)) and pane.cursor != null) open_index = pane.cursor;
            if (rl.keyPressedOrRepeat(rl.key_backspace)) go_up = true;
            if (command and rl.keyPressed(rl.key_a)) @memset(pane.marks[0..count], true);
            // Left and Right pick a side, taking the focus ring along.
            const side: ?usize = if (rl.keyPressed(rl.key_left)) 0 else if (rl.keyPressed(rl.key_right)) 1 else null;
            if (side) |other| {
                if (other != index) {
                    m.active = other;
                    if (focus.focused) self.focus.index = m.panes[other].focus_slot;
                }
            }
            keys = .{
                .copy = rl.keyPressed(rl.key_f5),
                .move = rl.keyPressed(rl.key_f6),
                .rename = rl.keyPressed(rl.key_f2),
                .delete = list_keys.delete,
                .new_folder = rl.keyPressed(rl.key_f7),
                .measure = space,
            };
            menu_key = list_keys.menu;
        }

        // Scrolling, then the cursor's row brought into view.
        const content_h = @as(f32, @floatFromInt(count)) * row_h;
        const max_scroll = @max(0, content_h - view.height);
        if (hovering(view)) pane.scroll -= wheel() * row_h * 3;
        if (pane.reveal) {
            if (pane.cursor) |i| {
                const row_y = @as(f32, @floatFromInt(i)) * row_h;
                if (row_y < pane.scroll) pane.scroll = row_y;
                if (row_y + row_h > pane.scroll + view.height) pane.scroll = row_y + row_h - view.height;
            }
            pane.reveal = false;
        }
        pane.scroll = std.math.clamp(pane.scroll, 0, max_scroll);

        rl.beginScissor(@intFromFloat(view.x), @intFromFloat(view.y), @intFromFloat(view.width), @intFromFloat(view.height));
        const now = Io.Timestamp.now(self.io, .real).toSeconds();
        var clicked_row: ?usize = null;
        var right_row: ?usize = null;
        for (entries, 0..) |entry, i| {
            const ry = list_top - pane.scroll + @as(f32, @floatFromInt(i)) * row_h;
            if (ry + row_h < list_top or ry > view.y + view.height) continue;
            const row = rl.Rectangle{ .x = area.x, .y = ry, .width = area.width, .height = row_h };
            const hovered = hovering(row) and hovering(view);
            if (pane.marks[i]) {
                rl.drawRectangleRec(row, rl.fade(theme.accent, if (m.active == index) 0.25 else 0.12));
            } else if (hovered) {
                rl.drawRectangleRec(row, theme.panel_alt);
            } else if (i % 2 == 1) {
                rl.drawRectangleRec(row, theme.panel_alt);
            }
            if (pane.cursor == i and m.active == index) {
                rl.drawRectangleRec(.{ .x = area.x, .y = ry, .width = @max(2, self.s(3)), .height = row_h }, theme.accent);
            }
            if (hovered and clicked()) clicked_row = i;
            if (hovered and input_enabled and rl.mousePressedRight()) right_row = i;

            const icon_y = ry + (row_h - self.s(14)) / 2;
            if (entry.is_dir) self.drawFolderIcon(area.x + pad, icon_y) else self.drawFileIcon(area.x + pad, icon_y);
            var name_buf: [512]u8 = undefined;
            if (pane.results) {
                // The name, then the folder it is in, dimmed.
                const name = self.typo.fit(&name_buf, filemgr.baseName(entry.name), name_max_w, text_body);
                self.typo.drawCentered(name, name_x, ry, row_h, text_body, theme.text);
                const where = filemgr.dirName(entry.name);
                const gap = self.s(10);
                const room = name_max_w - self.typo.measure(name, text_body) - gap;
                if (where.len > 0 and room > self.s(40)) {
                    var where_buf: [512]u8 = undefined;
                    self.typo.drawCentered(self.typo.fit(&where_buf, where, room, text_small), name_x + name_max_w - room, ry, row_h, text_small, theme.text_dim);
                }
            } else {
                self.typo.drawCentered(self.typo.fit(&name_buf, entry.name, name_max_w, text_body), name_x, ry, row_h, text_body, theme.text);
            }
            if (!entry.is_dir or entry.measured or measuring_here) {
                var size_buf: [32]u8 = undefined;
                const size_str = self.fmSizeText(&size_buf, m, folder_path, entry);
                if (size_str.len > 0) self.typo.drawCentered(size_str, size_right - self.typo.measure(size_str, text_body), ry, row_h, text_body, theme.text_dim);
            }
            if (entry.modified > 0) {
                var date_buf: [64]u8 = undefined;
                var fit_buf: [64]u8 = undefined;
                const when = history_mod.describe(&date_buf, entry.modified, now, self.utc_offset);
                self.typo.drawCentered(self.typo.fit(&fit_buf, when, date_w, text_small), date_x, ry, row_h, text_small, theme.text_dim);
            }
        }
        if (count == 0) {
            const empty_text = if (pane.search != null) "Searching..." else if (pane.results) "Nothing in this folder or under it matches." else if (pane.filter.len > 0) "Nothing here matches the filter." else "(empty)";
            self.typo.draw(empty_text, area.x + pad, list_top + pad, text_body, theme.text_dim);
        }
        // While dragging: a folder row under the mouse takes the items
        // (unless it is one of them); anywhere else on the other side, its
        // folder does.
        const dragging = if (m.press) |press| press.dragging else false;
        if (dragging and hovering(view)) {
            const from = m.press.?.pane;
            const mouse_y = rl.mousePosition().y;
            const row_f = @floor((mouse_y - list_top + pane.scroll) / row_h);
            const row: ?usize = if (row_f >= 0 and row_f < @as(f32, @floatFromInt(count))) @intFromFloat(row_f) else null;
            const into_row = if (row) |r| entries[r].is_dir and !(from == index and pane.marks[r]) else false;
            if (into_row) {
                m.drop = .{ .pane = index, .row = row };
                const ry = list_top - pane.scroll + @as(f32, @floatFromInt(row.?)) * row_h;
                rl.drawRectangleRec(.{ .x = area.x, .y = ry, .width = area.width, .height = row_h }, rl.fade(theme.accent, 0.3));
                rl.drawRectangleLines(.{ .x = area.x + 1, .y = ry, .width = area.width - 2, .height = row_h }, 2, theme.accent);
            } else if (from != index) {
                m.drop = .{ .pane = index };
            }
        }
        rl.endScissor();
        if (m.drop) |drop| {
            if (drop.pane == index and drop.row == null) {
                rl.drawRectangleLines(.{ .x = view.x + 2, .y = view.y + 2, .width = view.width - 4, .height = view.height - 4 }, 2, theme.accent);
            }
        }

        // The mouse: click picks one, Ctrl adds or removes, Shift picks a
        // run, and a double click opens.
        if (clicked_row) |i| {
            const shift = rl.keyDown(rl.key_left_shift) or rl.keyDown(rl.key_right_shift);
            const clock = rl.time();
            const double = m.last_click_pane == index and m.last_click_row == i and clock - m.last_click_time < 0.45;
            var select_only: ?usize = null;
            if (commandKeyDown()) {
                pane.marks[i] = !pane.marks[i];
                pane.anchor = i;
            } else if (shift and pane.anchor != null) {
                fmMarkRange(pane, pane.anchor.?, i);
            } else if (pane.marks[i] and fmMarkedCount(pane) > 1) {
                // Maybe the start of a drag: keep the selection for now.
                select_only = i;
                pane.anchor = i;
            } else {
                @memset(pane.marks, false);
                pane.marks[i] = true;
                pane.anchor = i;
            }
            pane.cursor = i;
            if (pane.marks[i]) {
                const mouse = rl.mousePosition();
                m.press = .{ .pane = index, .x = mouse.x, .y = mouse.y, .select_only = select_only };
            }
            if (double) {
                open_index = i;
                m.last_click_row = null;
            } else {
                m.last_click_row = i;
                m.last_click_pane = index;
                m.last_click_time = clock;
            }
        } else if (hovering(view) and clicked() and !commandKeyDown()) {
            // A click below the rows picks nothing.
            @memset(pane.marks, false);
            pane.anchor = null;
        }

        // The right-click menu: on a row, for the selection (the row joins
        // it, or replaces it if it wasn't selected); on empty space, for
        // the folder. Shift+F10 or the Menu key opens it at the cursor.
        if (right_row) |i| {
            if (!pane.marks[i]) {
                @memset(pane.marks, false);
                pane.marks[i] = true;
            }
            pane.cursor = i;
            pane.anchor = i;
            m.active = index;
            const mouse = rl.mousePosition();
            self.fmOpenMenu(true, mouse.x, mouse.y, false);
        } else if (hovering(view) and input_enabled and rl.mousePressedRight()) {
            @memset(pane.marks, false);
            pane.anchor = null;
            m.active = index;
            const mouse = rl.mousePosition();
            self.fmOpenMenu(false, mouse.x, mouse.y, false);
        } else if (menu_key) {
            const on_items = fmMarkedCount(pane) > 0;
            const row = if (on_items) (pane.cursor orelse fmFirstMarked(pane).?) else 0;
            const ry = list_top - pane.scroll + @as(f32, @floatFromInt(row + @intFromBool(on_items))) * row_h;
            self.fmOpenMenu(on_items, name_x + self.s(40), std.math.clamp(ry, list_top, view.y + view.height), true);
        }

        if (open_index) |i| {
            self.fmOpen(pane, i);
        } else if (go_up) {
            self.fmUp(pane);
        }
        return keys;
    }

    /// Sort and filter a side's list again, keeping the selection, the
    /// cursor and its row in view.
    fn fmResort(pane: *FmPane, sort: filemgr.Sort) void {
        pane.sort = sort;
        const folder = pane.folder orelse return;
        const entries = folder.entries;
        // Names live in the listing's arena and don't move, so their
        // addresses find the cursor and the anchor again.
        const cursor_name: ?[*]const u8 = if (pane.cursor) |c| entries[c].name.ptr else null;
        const anchor_name: ?[*]const u8 = if (pane.anchor) |a| entries[a].name.ptr else null;
        // Search results all match already.
        pane.shown = filemgr.sortFiltered(entries, pane.marks, sort, if (pane.results) "" else pane.filter.slice());
        pane.cursor = null;
        pane.anchor = null;
        // A cursor on a row the filter hides is gone.
        for (entries[0..pane.shown], 0..) |entry, i| {
            if (cursor_name == entry.name.ptr) pane.cursor = i;
            if (anchor_name == entry.name.ptr) pane.anchor = i;
        }
        pane.reveal = pane.cursor != null;
    }

    /// Show the folder sizes measured so far in a side's list.
    fn fmApplySizes(self: *App, pane: *FmPane) void {
        const m = self.manager orelse return;
        const folder = pane.folder orelse return;
        var changed = false;
        var buf: [std.fs.max_path_bytes]u8 = undefined;
        for (folder.entries) |*entry| {
            if (!entry.is_dir) continue;
            const path = filemgr.joinBuf(&buf, folder.path, entry.name) orelse continue;
            const size = m.sizes.get(path);
            const measured = size != null;
            const bytes = size orelse 0;
            if (entry.measured == measured and entry.size == bytes) continue;
            entry.measured = measured;
            entry.size = bytes;
            changed = true;
        }
        if (changed and pane.sort.key == .size) fmResort(pane, pane.sort);
    }

    /// Measure the selected folders (or the one under the cursor), or with
    /// `all`, every folder listed on the active side.
    fn fmMeasure(self: *App, all: bool) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        const shown = folder.entries[0..pane.shown];
        var any_marked = false;
        if (!all) {
            for (shown, 0..) |entry, i| {
                if (pane.marks[i] and entry.is_dir) any_marked = true;
            }
        }
        var buf: [std.fs.max_path_bytes]u8 = undefined;
        var added: usize = 0;
        for (shown, 0..) |entry, i| {
            // A link's folder is measured where it really lives.
            if (!entry.is_dir or entry.is_link) continue;
            const wanted = all or (if (any_marked) pane.marks[i] else pane.cursor == i);
            if (!wanted) continue;
            const path = filemgr.joinBuf(&buf, folder.path, entry.name) orelse continue;
            if (!m.sizes.add(path)) {
                self.notify(.failure, "Couldn't measure the folders", .{}, "Out of memory.", .{});
                break;
            }
            added += 1;
        }
        if (added == 0) {
            self.notify(.info, "No folders to measure", .{}, "Select one or more folders first.", .{});
            return;
        }
        _ = m.sizes.poll();
    }

    fn fmOpenMenu(self: *App, on_items: bool, x: f32, y: f32, keyboard: bool) void {
        const m = self.manager orelse return;
        m.menu_on_items = on_items;
        m.menu_x = x;
        m.menu_y = y;
        m.menu_fresh = true;
        m.menu_keyboard = keyboard;
        m.dialog = .menu;
    }

    const FmMenuAction = enum { open, open_other_side, show_in_folder, copy, move, copy_path, rename, delete, new_folder, refresh, open_here, undo_rename, measure, measure_all };

    /// The File Manager's right-click menu, for the selected items or, on
    /// empty space, for the folder.
    fn drawManagerMenu(self: *App, m: *Manager) void {
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse {
            m.dialog = .none;
            return;
        };
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        const marked = fmMarkedCount(pane);
        const on_items = m.menu_on_items and marked > 0;
        const first: ?filemgr.Entry = if (fmFirstMarked(pane)) |i| folder.entries[i] else null;
        const other_loaded = m.panes[1 - m.active].folder != null;
        const can_transfer = filemgr.transfer_supported and other_loaded;
        const show_label: [:0]const u8 = if (builtin.os.tag == .windows) "Show in File Explorer" else "Show in Folder";
        const open_here_label: [:0]const u8 = if (builtin.os.tag == .windows) "Open in File Explorer" else "Open in File Browser";

        const Item = struct { label: [:0]const u8, keys: [:0]const u8 = "", enabled: bool = true, action: FmMenuAction, separator_before: bool = false };
        var item_buf: [12]Item = undefined;
        var n: usize = 0;
        if (on_items) {
            const single = marked == 1;
            const single_dir = single and first.?.is_dir;
            item_buf[n] = .{ .label = "Open", .keys = "Enter", .enabled = single, .action = .open };
            n += 1;
            if (single_dir) {
                item_buf[n] = .{ .label = "Open on the Other Side", .action = .open_other_side };
                n += 1;
            }
            item_buf[n] = .{ .label = show_label, .enabled = single, .action = .show_in_folder };
            n += 1;
            item_buf[n] = .{ .label = "Copy to Other Side", .keys = "F5", .enabled = can_transfer, .action = .copy, .separator_before = true };
            n += 1;
            item_buf[n] = .{ .label = "Move to Other Side", .keys = "F6", .enabled = can_transfer, .action = .move };
            n += 1;
            item_buf[n] = .{ .label = if (single) "Copy Path" else "Copy Paths", .action = .copy_path };
            n += 1;
            item_buf[n] = .{ .label = "Calculate Size", .keys = "Space", .enabled = fmAnyFolderMarked(pane), .action = .measure };
            n += 1;
            item_buf[n] = .{ .label = if (single) "Rename" else "Batch Rename", .keys = "F2", .action = .rename, .separator_before = true };
            n += 1;
            item_buf[n] = .{ .label = "Delete", .keys = "Del", .enabled = shell.recycleSupported(), .action = .delete };
            n += 1;
        } else {
            item_buf[n] = .{ .label = "New Folder", .keys = "F7", .enabled = !pane.results, .action = .new_folder };
            n += 1;
            item_buf[n] = .{ .label = "Refresh", .action = .refresh };
            n += 1;
            item_buf[n] = .{ .label = "Calculate Folder Sizes", .action = .measure_all };
            n += 1;
            item_buf[n] = .{ .label = "Copy Path", .action = .copy_path, .separator_before = true };
            n += 1;
            item_buf[n] = .{ .label = open_here_label, .action = .open_here };
            n += 1;
            item_buf[n] = .{ .label = "Undo Rename", .keys = command_key ++ "+Z", .enabled = m.undo != null, .action = .undo_rename, .separator_before = true };
            n += 1;
        }
        const items = item_buf[0..n];

        // Size: the widest label plus its keys, kept on screen.
        const pad_x = self.s(12);
        const item_h = self.typo.pxF(text_body) + self.s(12);
        const header_h = self.typo.pxF(text_small) + self.s(14);
        const sep_h = self.s(7);
        var w = self.s(220);
        var h = header_h + self.s(6);
        for (items) |item| {
            const keys_w = if (item.keys.len > 0) self.typo.measure(item.keys, text_small) + self.s(24) else 0;
            w = @max(w, self.typo.measure(item.label, text_body) + keys_w + pad_x * 2);
            h += item_h + (if (item.separator_before) sep_h else 0);
        }
        w = @min(w, @min(self.s(400), sw - 8));
        const x = std.math.clamp(m.menu_x, 4, @max(4, sw - w - 4));
        const y = std.math.clamp(m.menu_y, 4, @max(4, sh - h - 4));
        const panel = rl.Rectangle{ .x = x, .y = y, .width = w, .height = h };
        rl.drawRectangleRounded(panel, 0.06, 6, theme.tooltip);
        rl.drawRectangleLines(panel, 1, theme.border);

        // Header: what the menu is for.
        var head_buf: [512]u8 = undefined;
        const head: []const u8 = if (!on_items)
            std.fs.path.basename(folder.path)
        else if (marked == 1)
            first.?.name
        else
            printZ(&head_buf, "{d} items", .{marked});
        var fit_buf: [512]u8 = undefined;
        self.typo.drawCentered(self.typo.fit(&fit_buf, if (head.len > 0) head else folder.path, w - pad_x * 2, text_small), x + pad_x, y, header_h, text_small, theme.text_dim);
        rl.drawLine(.{ .x = x + 1, .y = y + header_h }, .{ .x = x + w - 1, .y = y + header_h }, 1, theme.border);

        // The items, each a stop in the Tab order; Up and Down move too.
        const first_slot = self.focus.count;
        // Not on the first frame: the focus resets as the menu takes over.
        if (m.menu_keyboard and !m.menu_fresh) {
            m.menu_keyboard = false;
            for (items, 0..) |item, i| {
                if (item.enabled) {
                    self.focus.index = first_slot + i;
                    break;
                }
            }
        }
        if (input_enabled and (rl.keyPressedOrRepeat(rl.key_down) or rl.keyPressedOrRepeat(rl.key_up))) {
            const down = rl.keyPressedOrRepeat(rl.key_down);
            const at: ?usize = if (self.focus.index) |fi| (if (fi >= first_slot and fi < first_slot + n) fi - first_slot else null) else null;
            var step: usize = 0;
            var i: usize = at orelse (if (down) n - 1 else 0);
            while (step < n) : (step += 1) {
                i = if (down) (i + 1) % n else (i + n - 1) % n;
                if (items[i].enabled) {
                    self.focus.index = first_slot + i;
                    break;
                }
            }
        }

        var chosen: ?FmMenuAction = null;
        var iy = y + header_h + self.s(3);
        for (items) |item| {
            if (item.separator_before) {
                const ly = iy + sep_h / 2;
                rl.drawLine(.{ .x = x + pad_x, .y = ly }, .{ .x = x + w - pad_x, .y = ly }, 1, theme.border);
                iy += sep_h;
            }
            const r = rl.Rectangle{ .x = x + self.s(3), .y = iy, .width = w - self.s(6), .height = item_h };
            const focus = self.focusable(r, item.enabled);
            const hovered = item.enabled and hovering(r);
            if (hovered or focus.focused) rl.drawRectangleRounded(r, 0.2, 4, theme.panel_alt);
            const color = if (item.enabled) theme.text else rl.fade(theme.text_dim, 0.7);
            self.typo.drawCentered(item.label, x + pad_x, iy, item_h, text_body, color);
            if (item.keys.len > 0) {
                const kw = self.typo.measure(item.keys, text_small);
                self.typo.drawCentered(item.keys, x + w - pad_x - kw, iy, item_h, text_small, theme.text_dim);
            }
            if ((hovered and clicked()) or focus.pressed) chosen = item.action;
            iy += item_h;
        }

        if (chosen) |action| {
            m.dialog = .none;
            self.fmRunMenuAction(action);
            return;
        }

        // A click (either button) outside, or Esc, closes it.
        const fresh = m.menu_fresh;
        m.menu_fresh = false;
        const outside_click = !fresh and input_enabled and (rl.mousePressedLeft() or rl.mousePressedRight()) and
            !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (outside_click or escape) m.dialog = .none;
    }

    fn fmRunMenuAction(self: *App, action: FmMenuAction) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        const index = fmFirstMarked(pane);
        switch (action) {
            .open => if (index) |i| self.fmOpen(pane, i),
            .open_other_side => if (index) |i| {
                const path = filemgr.join(self.gpa, folder.path, folder.entries[i].name) catch return;
                defer self.gpa.free(path);
                self.fmLoad(&m.panes[1 - m.active], path, null);
            },
            .show_in_folder => if (index) |i| {
                const path = filemgr.join(self.gpa, folder.path, folder.entries[i].name) catch return;
                defer self.gpa.free(path);
                shell.revealInFolder(self.gpa, path) catch self.notify(.failure, "Couldn't show the item", .{}, "{s}", .{path});
            },
            .open_here => shell.openFolder(self.gpa, folder.path) catch self.notify(.failure, "Couldn't open the folder", .{}, "{s}", .{folder.path}),
            .copy => self.fmStartTransfer(.copy),
            .move => self.fmStartTransfer(.move),
            .copy_path => self.fmCopyPaths(m.menu_on_items),
            .rename => self.fmAskRename(),
            .measure => self.fmMeasure(false),
            .measure_all => self.fmMeasure(true),
            .delete => if (fmMarkedCount(pane) > 0 and shell.recycleSupported()) {
                m.dialog = .confirm_delete;
            },
            .new_folder => self.fmAskNewFolder(),
            .refresh => self.fmReloadBoth(),
            .undo_rename => self.fmUndoRename(),
        }
    }

    /// Put the selected items' full paths on the clipboard, one per line,
    /// or the folder's own path.
    fn fmCopyPaths(self: *App, on_items: bool) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(self.gpa);
        var count: usize = 0;
        const failed = blk: {
            if (on_items) {
                for (folder.entries, pane.marks) |entry, marked| {
                    if (!marked) continue;
                    const path = filemgr.join(self.gpa, folder.path, entry.name) catch break :blk true;
                    defer self.gpa.free(path);
                    if (count > 0) text.appendSlice(self.gpa, if (builtin.os.tag == .windows) "\r\n" else "\n") catch break :blk true;
                    text.appendSlice(self.gpa, path) catch break :blk true;
                    count += 1;
                }
            } else {
                text.appendSlice(self.gpa, folder.path) catch break :blk true;
                count = 1;
            }
            text.append(self.gpa, 0) catch break :blk true;
            break :blk false;
        };
        if (failed or count == 0) {
            self.notify(.failure, "Couldn't copy the path", .{}, "Out of memory.", .{});
            return;
        }
        rl.setClipboardText(text.items[0 .. text.items.len - 1 :0]);
        if (count == 1) {
            self.notify(.success, "Path copied", .{}, "{s}", .{text.items[0 .. text.items.len - 1]});
        } else {
            self.notify(.success, "{d} paths copied", .{count}, "One per line.", .{});
        }
    }

    fn fmMarkRange(pane: *FmPane, from: usize, to: usize) void {
        @memset(pane.marks, false);
        const lo = @min(from, to);
        const hi = @max(from, to);
        @memset(pane.marks[lo .. hi + 1], true);
    }

    /// Rename the selected item, or open Batch Rename for several.
    fn fmAskRename(self: *App) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        const i = fmFirstMarked(pane) orelse return;
        if (fmMarkedCount(pane) > 1) {
            if (pane.results) {
                self.notify(.info, "Batch Rename works in one folder", .{}, "Turn off Search subfolders, or rename these one at a time.", .{});
                return;
            }
            self.fmAskBatchRename();
            return;
        }
        // A search result is renamed in the folder it is in.
        const name = if (pane.results) filemgr.baseName(folder.entries[i].name) else folder.entries[i].name;
        if (m.rename_dir.len > 0) self.gpa.free(m.rename_dir);
        m.rename_dir = &.{};
        if (pane.results) {
            const full = filemgr.join(self.gpa, folder.path, folder.entries[i].name) catch return;
            defer self.gpa.free(full);
            m.rename_dir = self.gpa.dupe(u8, filemgr.parent(full) orelse return) catch return;
        }
        if (m.rename_from.len > 0) self.gpa.free(m.rename_from);
        m.rename_from = self.gpa.dupe(u8, name) catch return;
        m.name.set(name);
        m.name.selectAll();
        m.dialog = .rename;
    }

    /// Open Batch Rename for the selected items, keeping the search and
    /// options from last time.
    fn fmAskBatchRename(self: *App) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        const b = &m.batch;
        b.free();
        b.arena = .init(self.gpa);
        const a = b.arena.?.allocator();
        const ok = blk: {
            const count = fmMarkedCount(pane);
            b.dir = a.dupe(u8, folder.path) catch break :blk false;
            b.items = a.alloc(batch_rename.Item, count) catch break :blk false;
            b.others = a.alloc([]const u8, folder.entries.len - count) catch break :blk false;
            var n_items: usize = 0;
            var n_others: usize = 0;
            for (folder.entries, pane.marks) |entry, marked| {
                const name = a.dupe(u8, entry.name) catch break :blk false;
                if (marked) {
                    b.items[n_items] = .{ .name = name, .is_dir = entry.is_dir, .modified = entry.modified };
                    n_items += 1;
                } else {
                    b.others[n_others] = name;
                    n_others += 1;
                }
            }
            break :blk true;
        };
        if (!ok) {
            b.free();
            self.notify(.failure, "Couldn't open Batch Rename", .{}, "Out of memory.", .{});
            return;
        }
        b.typing = .search;
        b.scroll = 0;
        b.stale = true;
        self.focus.index = null;
        m.dialog = .batch_rename;
    }

    /// Work out the new names again after the text or options change.
    fn fmBatchPreview(self: *App, b: *FmBatch) void {
        if (!b.stale) return;
        b.stale = false;
        if (b.preview) |*p| p.deinit();
        b.preview = null;
        const options: batch_rename.Options = .{
            .search = b.search.slice(),
            .replace = b.replace.slice(),
            .use_regex = b.use_regex,
            .match_case = b.match_case,
            .all_matches = b.all_matches,
            .apply_to = b.apply_to,
            .case = b.case,
        };
        b.preview = batch_rename.preview(self.gpa, b.items, b.others, options, self.utc_offset) catch null;
    }

    /// Rename the items the preview says can be renamed.
    fn fmApplyBatch(self: *App) void {
        const m = self.manager orelse return;
        const b = &m.batch;
        const p = &(b.preview orelse return);
        var arena = std.heap.ArenaAllocator.init(self.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        var pairs: std.ArrayList(batch_rename.Pair) = .empty;
        for (b.items, p.rows) |item, row| {
            if (row.status != .renamed) continue;
            pairs.append(a, .{ .from = item.name, .to = row.new_name }) catch {
                self.notify(.failure, "Couldn't rename the items", .{}, "Out of memory.", .{});
                return;
            };
        }
        if (pairs.items.len == 0) return;
        const outcome = batch_rename.apply(a, self.io, b.dir, pairs.items) catch {
            self.notify(.failure, "Couldn't rename the items", .{}, "Out of memory.", .{});
            return;
        };
        if (outcome.done.len > 0) self.fmRecordUndo(b.dir, outcome.done);
        if (outcome.failed > 0) {
            self.notify(.failure, "{d} of {d} {s} not renamed", .{ outcome.failed, pairs.items.len, if (pairs.items.len == 1) "item" else "items" }, "{s}", .{outcome.first_failure orelse ""});
        } else {
            self.notify(.success, "Renamed {d} {s}", .{ outcome.done.len, if (outcome.done.len == 1) "item" else "items" }, "Press " ++ command_key ++ "+Z to undo.", .{});
        }
        const focus_name: ?[]const u8 = if (outcome.done.len > 0) outcome.done[0].to else null;
        self.fmShowRenamed(b.dir, focus_name);
        m.dialog = .none;
        b.free();
    }

    /// Reload the sides showing `dir` after a rename.
    fn fmShowRenamed(self: *App, dir: []const u8, focus_name: ?[]const u8) void {
        const m = self.manager orelse return;
        // Renamed folders are found under their new paths.
        m.sizes.forget();
        for (&m.panes) |*pane| {
            const folder = pane.folder orelse continue;
            if (pane.results and filemgr.isInside(dir, folder.path)) {
                self.fmStartSearch(pane);
                continue;
            }
            if (!std.mem.eql(u8, folder.path, dir)) continue;
            const path = self.gpa.dupe(u8, dir) catch return;
            defer self.gpa.free(path);
            self.fmLoad(pane, path, if (pane == &m.panes[m.active]) focus_name else null);
        }
    }

    /// Keep what a rename did, so Ctrl+Z can put the names back.
    fn fmRecordUndo(self: *App, dir: []const u8, done: []const batch_rename.Pair) void {
        const m = self.manager orelse return;
        if (m.undo) |*old| old.arena.deinit();
        m.undo = null;
        var arena = std.heap.ArenaAllocator.init(self.gpa);
        const a = arena.allocator();
        const dir_copy = a.dupe(u8, dir) catch {
            arena.deinit();
            return;
        };
        const pairs = batch_rename.reversed(a, done) catch {
            arena.deinit();
            return;
        };
        m.undo = .{ .arena = arena, .dir = dir_copy, .pairs = pairs };
    }

    /// Put back the names from the last rename.
    fn fmUndoRename(self: *App) void {
        const m = self.manager orelse return;
        var undo = m.undo orelse {
            self.notify(.info, "Nothing to undo", .{}, "Undo puts back the names from the last rename.", .{});
            return;
        };
        m.undo = null;
        defer undo.arena.deinit();
        var arena = std.heap.ArenaAllocator.init(self.gpa);
        defer arena.deinit();
        const outcome = batch_rename.apply(arena.allocator(), self.io, undo.dir, undo.pairs) catch {
            self.notify(.failure, "Couldn't undo the rename", .{}, "Out of memory.", .{});
            return;
        };
        const total = undo.pairs.len;
        if (outcome.failed > 0) {
            self.notify(.failure, "{d} of {d} {s} not put back", .{ outcome.failed, total, if (total == 1) "name" else "names" }, "{s}", .{outcome.first_failure orelse ""});
        } else {
            self.notify(.success, "Rename undone", .{}, "{d} {s} put back.", .{ total, if (total == 1) "name" else "names" });
        }
        const focus_name: ?[]const u8 = if (outcome.done.len > 0) outcome.done[0].to else null;
        self.fmShowRenamed(undo.dir, focus_name);
    }

    fn fmAskNewFolder(self: *App) void {
        const m = self.manager orelse return;
        const folder = m.panes[m.active].folder orelse return;
        var buf: [64]u8 = undefined;
        m.name.set(filemgr.freeName(self.gpa, self.io, &buf, folder.path, "New folder", true) orelse "New folder");
        m.name.selectAll();
        m.dialog = .new_folder;
    }

    /// Copy or move the selected items to the other side, asking first
    /// about any name already taken there.
    /// Follow a press on selected items: past a few pixels it is a drag,
    /// and letting go drops the items on whatever is under the mouse. Esc
    /// cancels. Hold Ctrl (Cmd on macOS) to copy rather than move.
    fn fmUpdateDrag(self: *App, m: *Manager) void {
        const press = &(m.press orelse return);
        if (m.dialog != .none) {
            m.press = null;
            return;
        }
        const mouse = rl.mousePosition();
        if (rl.mouseDownLeft()) {
            const moved = @abs(mouse.x - press.x) + @abs(mouse.y - press.y);
            if (!press.dragging and moved > self.s(6)) press.dragging = true;
            if (press.dragging and rl.keyPressed(rl.key_escape)) {
                m.press = null;
                return;
            }
            if (press.dragging) self.drawDragLabel(m, press.*, mouse);
            return;
        }
        // Let go.
        const done = press.*;
        m.press = null;
        if (done.dragging) {
            if (m.drop) |target| self.fmDrop(m, done.pane, target);
        } else if (done.select_only) |row| {
            const pane = &m.panes[done.pane];
            if (row < pane.marks.len) {
                @memset(pane.marks, false);
                pane.marks[row] = true;
            }
        }
    }

    fn fmDragOp() filemgr.Op {
        return if (commandKeyDown()) .copy else .move;
    }

    /// What is being dragged and where it would go, by the mouse.
    fn drawDragLabel(self: *App, m: *Manager, press: FmPress, mouse: rl.Vector2) void {
        const pane = &m.panes[press.pane];
        const folder = pane.folder orelse return;
        const count = fmMarkedCount(pane);
        if (count == 0) return;
        var what_buf: [128]u8 = undefined;
        const what: []const u8 = if (count == 1)
            (if (fmFirstMarked(pane)) |i| filemgr.baseName(folder.entries[i].name) else "1 item")
        else
            std.fmt.bufPrint(&what_buf, "{d} items", .{count}) catch "items";
        var buf: [512]u8 = undefined;
        const label: [:0]const u8 = if (m.drop) |drop| blk: {
            if (!filemgr.transfer_supported) break :blk "Copying and moving work on Windows, Linux and macOS";
            const to_folder = m.panes[drop.pane].folder orelse break :blk printZ(&buf, "{s}", .{what});
            const place = if (drop.row) |row| filemgr.baseName(to_folder.entries[row].name) else std.fs.path.basename(to_folder.path);
            const verb = if (fmDragOp() == .copy) "Copy" else "Move";
            break :blk printZ(&buf, "{s} {s} to {s}", .{ verb, what, if (place.len > 0) place else to_folder.path });
        } else printZ(&buf, "{s}", .{what});

        var fit_buf: [512]u8 = undefined;
        const shown = self.typo.fit(&fit_buf, label, self.s(360), text_small);
        const pad = self.s(8);
        const w = self.typo.measure(shown, text_small) + pad * 2;
        const h = self.typo.pxF(text_small) + pad;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const r = rl.Rectangle{ .x = @min(mouse.x + self.s(14), sw - w - 2), .y = mouse.y + self.s(16), .width = w, .height = h };
        rl.drawRectangleRounded(r, 0.3, 6, theme.tooltip);
        rl.drawRectangleLines(r, 1, if (m.drop != null) theme.accent else theme.border);
        self.typo.drawCentered(shown, r.x + pad, r.y, r.height, text_small, if (m.drop != null) theme.text else theme.text_dim);
    }

    /// Copy or move side `from`'s selection to where it was dropped.
    fn fmDrop(self: *App, m: *Manager, from: usize, target: FmDropTarget) void {
        if (!filemgr.transfer_supported) {
            self.notify(.info, "Copying and moving work on Windows, Linux and macOS", .{}, "Browsing, Rename, New Folder and Delete work everywhere.", .{});
            return;
        }
        const op = fmDragOp();
        m.active = from;
        const to_folder = m.panes[target.pane].folder orelse return;
        const row = target.row orelse {
            if (m.panes[target.pane].results) return self.fmTransferToListed(op, from, to_folder.path);
            return self.fmTransferTo(op, from, to_folder.path, to_folder.entries);
        };
        // Into a folder: read what is in it, to ask about names already there.
        const path = filemgr.join(self.gpa, to_folder.path, to_folder.entries[row].name) catch return;
        defer self.gpa.free(path);
        var listing = filemgr.list(self.gpa, self.io, path) catch {
            self.notify(.failure, "Couldn't open the folder", .{}, "{s} can't be read. It may be gone, or need permission.", .{path});
            return;
        };
        defer listing.deinit();
        self.fmTransferTo(op, from, path, listing.entries);
    }

    /// Copy or move the active side's selection to the other side.
    fn fmStartTransfer(self: *App, op: filemgr.Op) void {
        const m = self.manager orelse return;
        const dest_pane = &m.panes[1 - m.active];
        const dest = dest_pane.folder orelse return;
        if (dest_pane.results) return self.fmTransferToListed(op, m.active, dest.path);
        self.fmTransferTo(op, m.active, dest.path, dest.entries);
    }

    /// `fmTransferTo` a folder that isn't listed on either side as it is,
    /// such as the folder a side is showing search results from.
    fn fmTransferToListed(self: *App, op: filemgr.Op, from_index: usize, dest_path: []const u8) void {
        const path = self.gpa.dupe(u8, dest_path) catch return;
        defer self.gpa.free(path);
        var listing = filemgr.list(self.gpa, self.io, path) catch {
            self.notify(.failure, "Couldn't open the folder", .{}, "{s} can't be read. It may be gone, or need permission.", .{path});
            return;
        };
        defer listing.deinit();
        self.fmTransferTo(op, from_index, path, listing.entries);
    }

    /// Copy or move side `from_index`'s selection into `dest_path`, whose
    /// contents are `dest_entries` (to ask about names already taken).
    fn fmTransferTo(self: *App, op: filemgr.Op, from_index: usize, dest_path: []const u8, dest_entries: []const filemgr.Entry) void {
        const m = self.manager orelse return;
        const from = &m.panes[from_index];
        const source = from.folder orelse return;
        const dest: struct { path: []const u8, entries: []const filemgr.Entry } = .{ .path = dest_path, .entries = dest_entries };
        if (fmMarkedCount(from) == 0) return;
        if (filemgr.namesEqual(source.path, dest.path)) {
            self.notify(.info, "Both sides show the same folder", .{}, "Open another folder on the other side first.", .{});
            return;
        }

        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        const a = arena.allocator();
        var items: std.ArrayList(filemgr.Item) = .empty;
        var asks = false;
        for (source.entries, from.marks) |entry, picked| {
            if (!picked) continue;
            const path = filemgr.join(a, source.path, entry.name) catch return self.fmOutOfMemory(&arena);
            // A search result keeps its own name, not the path to it.
            const name = filemgr.baseName(entry.name);
            if (entry.is_dir and filemgr.isInside(dest.path, path)) {
                arena.deinit();
                self.notify(.info, "Can't put a folder inside itself", .{}, "{s} holds the folder on the other side.", .{name});
                return;
            }
            var taken = false;
            for (dest.entries) |there| {
                if (filemgr.namesEqual(there.name, name)) taken = true;
            }
            asks = asks or taken;
            items.append(a, .{
                .source = path,
                .name = name,
                .is_dir = entry.is_dir,
                .is_link = entry.is_link,
                .bytes = entry.size,
                .resolution = if (taken) .ask else .none,
            }) catch return self.fmOutOfMemory(&arena);
        }
        const destination = a.dupe(u8, dest.path) catch return self.fmOutOfMemory(&arena);
        // The item names point into the listing, which a reload frees.
        for (items.items) |*item| item.name = a.dupe(u8, item.name) catch return self.fmOutOfMemory(&arena);
        if (m.pending) |*old| old.arena.deinit();
        m.pending = .{ .arena = arena, .op = op, .destination = destination, .items = items.items };
        if (asks) {
            m.dialog = .conflict;
            self.fmNextQuestion();
        } else {
            self.fmRunTransfer();
        }
    }

    fn fmOutOfMemory(self: *App, arena: *std.heap.ArenaAllocator) void {
        arena.deinit();
        self.notify(.failure, "Couldn't start", .{}, "Out of memory.", .{});
    }

    /// Move to the next item that needs an answer, or start once none do.
    fn fmNextQuestion(self: *App) void {
        const m = self.manager orelse return;
        const pending = &(m.pending orelse return);
        while (pending.next < pending.items.len and pending.items[pending.next].resolution != .ask) pending.next += 1;
        if (pending.next >= pending.items.len) self.fmRunTransfer();
    }

    fn fmAnswer(self: *App, resolution: filemgr.Resolution) void {
        const m = self.manager orelse return;
        const pending = &(m.pending orelse return);
        pending.items[pending.next].resolution = resolution;
        if (pending.for_rest) {
            for (pending.items[pending.next..]) |*item| {
                if (item.resolution == .ask) item.resolution = resolution;
            }
        }
        self.fmNextQuestion();
    }

    fn fmRunTransfer(self: *App) void {
        const m = self.manager orelse return;
        const pending = m.pending orelse return;
        m.pending = null;
        const run = self.gpa.create(FmTransfer) catch {
            var arena = pending.arena;
            return self.fmOutOfMemory(&arena);
        };
        run.* = .{
            .arena = pending.arena,
            .job = .{ .gpa = self.gpa, .io = self.io, .op = pending.op, .items = pending.items, .destination = pending.destination },
        };
        run.job.thread = std.Thread.spawn(.{}, filemgr.Transfer.run, .{&run.job}) catch {
            run.arena.deinit();
            self.gpa.destroy(run);
            m.dialog = .none;
            self.notify(.failure, "Couldn't start", .{}, "The system refused to start a worker thread.", .{});
            return;
        };
        m.transfer = run;
        m.dialog = .transfer;
    }

    fn fmStartDelete(self: *App) void {
        const m = self.manager orelse return;
        const pane = &m.panes[m.active];
        const folder = pane.folder orelse return;
        const job = self.gpa.create(filemgr.RecycleJob) catch return;
        job.* = .{
            .gpa = self.gpa,
            .io = self.io,
            .arena = .init(self.gpa),
            .paths = &.{},
            .owner = rl.windowHandle(),
            .local_seconds = Io.Timestamp.now(self.io, .real).toSeconds() + self.utc_offset,
        };
        const a = job.arena.allocator();
        var paths: std.ArrayList([]const u8) = .empty;
        for (folder.entries, pane.marks) |entry, picked| {
            if (!picked) continue;
            const path = filemgr.join(a, folder.path, entry.name) catch break;
            paths.append(a, path) catch break;
        }
        job.paths = paths.items;
        job.thread = std.Thread.spawn(.{}, filemgr.RecycleJob.run, .{job}) catch {
            job.deinit();
            self.gpa.destroy(job);
            m.dialog = .none;
            self.notify(.failure, "Couldn't start the delete", .{}, "The system refused to start a worker thread.", .{});
            return;
        };
        m.recycle = job;
        m.dialog = .recycle;
    }

    /// Finish a copy, move or delete once its thread is done.
    fn pollManagerJobs(self: *App) void {
        const m = self.manager orelse return;
        for (&m.panes) |*pane| {
            self.fmFinishLoad(pane);
            self.fmPollSearch(pane);
        }
        if (m.sizes.poll()) {
            for (&m.panes) |*pane| self.fmApplySizes(pane);
        }
        if (m.transfer) |run| {
            if (run.job.done.load(.acquire)) {
                run.job.thread.join();
                m.transfer = null;
                m.dialog = .none;
                self.fmReportTransfer(&run.job);
                run.arena.deinit();
                self.gpa.destroy(run);
                self.fmReloadBoth();
            }
        }
        if (m.recycle) |job| {
            if (job.done.load(.acquire)) {
                job.thread.join();
                m.recycle = null;
                m.dialog = .none;
                if (job.unsupported) {
                    self.notify(.failure, "Nothing was deleted", .{}, "This system has no " ++ shell.bin_name ++ ".", .{});
                } else if (job.failed > 0) {
                    self.notify(.failure, "{d} {s} couldn't be moved to the " ++ shell.bin_name, .{ job.failed, if (job.failed == 1) "item" else "items" }, "{s}. {d} moved.", .{ shell.describeError(job.first_code), job.recycled });
                } else if (job.cancelled) {
                    self.notify(.info, "Delete cancelled", .{}, "{d} moved to the " ++ shell.bin_name ++ " before it stopped.", .{job.recycled});
                } else {
                    self.notify(.success, "Moved {d} {s} to the " ++ shell.bin_name, .{ job.recycled, if (job.recycled == 1) "item" else "items" }, "Rescan the drive to update its sizes.", .{});
                }
                job.deinit();
                self.gpa.destroy(job);
                self.fmReloadBoth();
            }
        }
        // Another screen took over (Show in DiskMosaic from a tool, say).
        if (self.mode != .manager and m.transfer == null and m.recycle == null) self.freeManager();
    }

    fn fmReportTransfer(self: *App, job: *const filemgr.Transfer) void {
        const verb: []const u8 = if (job.op == .copy) "copied" else "moved";
        const total = job.items.len;
        if (job.failed > 0) {
            const name = job.items[@min(job.first_failed, total - 1)].name;
            self.notify(.failure, "{d} of {d} {s} not {s}", .{ job.failed, total, if (total == 1) "item" else "items", verb }, "{s}: {s}.", .{ name, filemgr.describeError(job.first_code) });
        } else if (job.cancelled) {
            self.notify(.info, "Stopped", .{}, "{d} of {d} {s} before it was cancelled. A file part-way through may be left incomplete.", .{ job.finished, total, verb });
        } else {
            var detail_buf: [160]u8 = undefined;
            var w: std.Io.Writer = .fixed(&detail_buf);
            w.print("Into {s}.", .{job.destination}) catch {};
            if (job.skipped > 0) w.print(" {d} skipped.", .{job.skipped}) catch {};
            if (job.links_skipped > 0) w.print(" {d} folder {s} inside weren't copied.", .{ job.links_skipped, if (job.links_skipped == 1) "link" else "links" }) catch {};
            if (job.leftovers > 0) w.print(" {d} {s} couldn't be removed from where they were.", .{ job.leftovers, if (job.leftovers == 1) "file" else "files" }) catch {};
            self.notify(.success, "{s} {d} {s}", .{ if (job.op == .copy) "Copied" else "Moved", job.finished, if (job.finished == 1) "item" else "items" }, "{s}", .{w.buffered()});
        }
    }

    /// Batch Rename: search and replace in many names at once, with a
    /// preview of every new name before anything changes.
    fn drawBatchRename(self: *App, m: *Manager, screen: rl.Rectangle, escape: bool, enter_key: bool) void {
        const b = &m.batch;
        const pad = self.s(20);
        const gap = self.s(10);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const heading_h = self.typo.pxF(text_heading) + self.s(12);
        const small_h = self.typo.pxF(text_small) + self.s(8);
        const w = @min(screen.width - self.s(40), self.s(880));
        const h = @min(screen.height - self.s(40), self.s(700));
        const box = self.modalBox(screen, w, h);
        const bx = box.x + pad;
        const tw = w - pad * 2;
        var y = box.y + pad;
        var buf: [512]u8 = undefined;
        var fit_buf: [512]u8 = undefined;

        self.typo.draw("Batch Rename", bx, y, text_heading, theme.text);
        const where = printZ(&buf, "{d} items in {s}", .{ b.items.len, b.dir });
        const title_w = self.typo.measure("Batch Rename", text_heading) + self.s(16);
        const where_fit = self.typo.fit(&fit_buf, where, tw - title_w, text_small);
        self.typo.drawCentered(where_fit, bx + tw - self.typo.measure(where_fit, text_small), y, heading_h - self.s(12), text_small, theme.text_dim);
        y += heading_h;

        // The two text boxes. Typing goes to the one picked last, unless
        // another control has the focus.
        const label_w = self.s(110);
        const field_w = tw - label_w;
        var field_slots: [2]usize = undefined;
        var apply_now = false;
        for ([_]@TypeOf(b.typing){ .search, .replace }, 0..) |which, i| {
            const label: [:0]const u8 = if (which == .search) "Search for" else "Replace with";
            self.typo.drawCentered(label, bx, y, btn_h, text_body, theme.text_dim);
            const field = rl.Rectangle{ .x = bx + label_w, .y = y, .width = field_w, .height = btn_h };
            field_slots[i] = self.focus.count;
            const hit = self.focusable(field, true);
            if (hit.focused) b.typing = which;
            if (hovering(field) and clicked()) b.typing = which;
            if (hit.pressed) apply_now = true;
            const text = if (which == .search) &b.search else &b.replace;
            self.drawBatchField(field, text, b.typing == which, if (which == .search) "Text to find (empty: the whole name)" else "New text (empty removes it)");
            y += btn_h + self.s(8);
        }
        const on_field = if (self.focus.index) |fi| fi == field_slots[0] or fi == field_slots[1] else true;
        if (input_enabled and on_field) {
            const text = if (b.typing == .search) &b.search else &b.replace;
            if (text.takeKeys(text.buf.len)) b.stale = true;
        }

        // The switches, then a reminder of what the replacement can hold.
        var cx = bx + label_w;
        if (self.toggleChip(&cx, y, "Regular expression", b.use_regex)) {
            b.use_regex = !b.use_regex;
            b.stale = true;
        }
        if (self.toggleChip(&cx, y, "Match case", b.match_case)) {
            b.match_case = !b.match_case;
            b.stale = true;
        }
        if (self.toggleChip(&cx, y, "Every match", b.all_matches)) {
            b.all_matches = !b.all_matches;
            b.stale = true;
        }
        y += self.typo.pxF(text_small) + self.s(12) + self.s(6);
        const help: [:0]const u8 = if (b.use_regex)
            "In the replacement: $1 to $9 for ( ) groups, ${start=1;padding=3} to count, $YYYY $MM $DD $hh $mm $ss for the date changed, $$ for $."
        else
            "In the replacement: ${start=1;padding=3} to count, $YYYY $MM $DD $hh $mm $ss for the date changed, $$ for $.";
        self.typo.draw(self.typo.fit(&fit_buf, help, field_w, text_small), bx + label_w, y, text_small, theme.text_dim);
        y += small_h + self.s(4);

        // Which part of the name, and its case.
        const seg_h = btn_h - self.s(4);
        self.typo.drawCentered("Apply to", bx, y, seg_h, text_body, theme.text_dim);
        const parts = [_][:0]const u8{ "Name and extension", "Name only", "Extension only" };
        if (self.segmented(bx + label_w, y, field_w, seg_h, &parts, @intFromEnum(b.apply_to))) |pick| {
            b.apply_to = @enumFromInt(pick);
            b.stale = true;
        }
        y += seg_h + self.s(8);
        self.typo.drawCentered("Text", bx, y, seg_h, text_body, theme.text_dim);
        const cases = [_][:0]const u8{ "As is", "lowercase", "UPPERCASE", "Sentence case", "Each Word" };
        if (self.segmented(bx + label_w, y, field_w, seg_h, &cases, @intFromEnum(b.case))) |pick| {
            b.case = @enumFromInt(pick);
            b.stale = true;
        }
        y += seg_h + gap;

        self.fmBatchPreview(b);
        const p: ?*batch_rename.Preview = if (b.preview) |*pv| pv else null;
        const renamed = if (p) |pv| (if (pv.pattern_error == null) pv.renamed else 0) else 0;

        // What will happen, and a switch to hide the names that stay.
        var right = bx + tw;
        var chip_x = right - self.toggleChipWidth("Only changes");
        if (self.toggleChip(&chip_x, y, "Only changes", b.only_changes)) {
            b.only_changes = !b.only_changes;
            b.scroll = 0;
        }
        right -= self.toggleChipWidth("Only changes") + self.s(12);
        const chip_h = self.typo.pxF(text_small) + self.s(12);
        const summary: [:0]const u8, const summary_color = if (p == null)
            .{ "Out of memory.", theme.error_text }
        else if (p.?.pattern_error) |why|
            .{ printZ(&buf, "{s}", .{why}), theme.error_text }
        else if (p.?.problems > 0)
            .{ printZ(&buf, "{d} will be renamed. {d} can't be: see the red names.", .{ p.?.renamed, p.?.problems }), theme.error_text }
        else if (b.search.len == 0 and b.replace.len == 0 and b.case == .none)
            .{ "Type a new name in Replace with to rename them all, or text to search for.", theme.text_dim }
        else if (b.search.len > 0 and p.?.matched == 0)
            .{ if (b.use_regex) "Nothing matches the regular expression." else "Nothing matches the search.", theme.error_text }
        else if (p.?.renamed == 0)
            .{ "No names change.", theme.text_dim }
        else if (b.search.len == 0 and b.replace.len > 0)
            .{ printZ(&buf, "{d} of {d} will be renamed. With Search for empty, Replace with is the whole new name.", .{ p.?.renamed, b.items.len }), theme.text_dim }
        else
            .{ printZ(&buf, "{d} of {d} will be renamed.", .{ p.?.renamed, b.items.len }), theme.text_dim };
        self.typo.drawCentered(self.typo.fit(&fit_buf, summary, right - bx, text_small), bx, y, chip_h, text_small, summary_color);
        y += chip_h + self.s(8);

        // The preview: each name and what it becomes.
        const list_bottom = box.y + box.height - pad - btn_h - gap;
        const row_h = self.typo.pxF(text_body) + self.s(12);
        const head = rl.Rectangle{ .x = bx, .y = y, .width = tw, .height = row_h };
        rl.drawRectangleRec(head, theme.bar);
        const col_w = (tw - self.s(16)) / 2;
        self.typo.drawCentered("Original", bx + self.s(8), y, row_h, text_small, theme.text_dim);
        self.typo.drawCentered("New name", bx + self.s(8) + col_w + self.s(8), y, row_h, text_small, theme.text_dim);
        y += row_h;
        const list = rl.Rectangle{ .x = bx, .y = y, .width = tw, .height = @max(row_h, list_bottom - y) };
        rl.drawRectangleRec(list, theme.bg);
        rl.drawRectangleLines(.{ .x = bx, .y = head.y, .width = tw, .height = list.y + list.height - head.y }, 1, theme.border);

        var shown_count: usize = 0;
        if (p) |pv| {
            for (pv.rows) |row| {
                if (!b.only_changes or row.status != .unchanged) shown_count += 1;
            }
        }
        const max_scroll = @max(0, @as(f32, @floatFromInt(shown_count)) * row_h - list.height);
        if (hovering(list)) b.scroll -= wheel() * self.s(60);
        keyScroll(&b.scroll, list.height);
        b.scroll = std.math.clamp(b.scroll, 0, max_scroll);

        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 2)));
        var tip: ?struct { text: []const u8, anchor: rl.Rectangle } = null;
        if (p) |pv| {
            const first_row: usize = @intFromFloat(@floor(b.scroll / row_h));
            var n: usize = 0;
            for (b.items, pv.rows) |item, row| {
                if (b.only_changes and row.status == .unchanged) continue;
                defer n += 1;
                if (n < first_row) continue;
                const ry = list.y + @as(f32, @floatFromInt(n)) * row_h - b.scroll;
                if (ry > list.y + list.height) break;
                const r = rl.Rectangle{ .x = bx, .y = ry, .width = tw, .height = row_h };
                if (n % 2 == 1) rl.drawRectangleRec(r, rl.fade(theme.panel_alt, 0.5));
                const icon_size = self.s(16);
                const icon_y = ry + (row_h - self.s(14)) / 2;
                if (item.is_dir) self.drawFolderIcon(bx + self.s(8), icon_y) else self.drawFileIcon(bx + self.s(8), icon_y);
                const name_x = bx + self.s(8) + icon_size + self.s(6);
                self.typo.drawCentered(self.typo.fit(&fit_buf, item.name, col_w - icon_size - self.s(6), text_body), name_x, ry, row_h, text_body, theme.text);
                const new_x = bx + self.s(8) + col_w + self.s(8);
                const problem = row.status == .invalid or row.status == .duplicate or row.status == .exists;
                const color = if (problem) theme.error_text else if (row.status == .renamed) theme.accent else theme.text_dim;
                const new_text: []const u8 = if (row.status == .unchanged) "(no change)" else row.new_name;
                self.typo.drawCentered(self.typo.fit(&fit_buf, new_text, col_w - self.s(8), text_body), new_x, ry, row_h, text_body, color);
                if (problem and hovering(r) and rl.pointInRect(rl.mousePosition(), list)) tip = .{ .text = row.problem, .anchor = r };
            }
        }
        rl.endScissor();
        if (tip) |t| self.button_tip = .{ .text = printZ(&b.tip_buf, "{s}", .{t.text}), .anchor = t.anchor };

        // Rename and Cancel.
        const by = box.y + box.height - pad - btn_h;
        var bright = box.x + box.width - pad;
        const rename_label = if (renamed > 0) printZ(&fit_buf, "Rename {d}", .{renamed}) else "Rename";
        const ok = self.toolButtonEnabled(&bright, by, .edit, rename_label, "Rename the items (Enter)", renamed > 0);
        const cancel = self.toolButton(&bright, by, .close, "Cancel", "Close without renaming (Esc)");
        if (cancel or escape) {
            m.dialog = .none;
            b.free();
            return;
        }
        const enter = apply_now or (enter_key and !self.hasFocus());
        if ((ok or enter) and renamed > 0) self.fmApplyBatch();
    }

    /// A Batch Rename text box: the text, or a hint when empty, and a
    /// caret while it takes the typing.
    fn drawBatchField(self: *App, field: rl.Rectangle, buffer: anytype, typing: bool, hint: [:0]const u8) void {
        const text = buffer.slice();
        rl.drawRectangleRounded(field, 0.2, 6, theme.bg);
        rl.drawRectangleLines(field, if (typing) 2 else 1, if (typing or hovering(field)) theme.accent else theme.border);
        const text_x = field.x + self.s(10);
        var fit_buf: [512]u8 = undefined;
        const shown = self.typo.fit(&fit_buf, text, field.width - self.s(24), text_body);
        if (text.len == 0) {
            if (!typing) self.typo.drawCentered(hint, text_x, field.y, field.height, text_body, theme.text_dim);
        } else {
            self.typo.drawCentered(shown, text_x, field.y, field.height, text_body, theme.text);
        }
        if (typing) self.drawCaret(buffer, shown, text_x, field);
    }

    /// How far into a text box the text up to byte `at` goes, or the
    /// whole of it when the text is cut short to fit.
    fn textOffset(self: *App, text: []const u8, at: usize, shown: [:0]const u8) f32 {
        if (text.len == 0) return 0;
        if (!std.mem.eql(u8, shown, text)) return if (at == 0) 0 else self.typo.measure(shown, text_body);
        var buf: [512]u8 = undefined;
        return self.typo.measure(printZ(&buf, "{s}", .{text[0..at]}), text_body);
    }

    /// A text box's selection and blinking caret, over its text drawn as
    /// `shown` from `text_x`, centred in `box`.
    fn drawCaret(self: *App, field: anytype, shown: [:0]const u8, text_x: f32, box: rl.Rectangle) void {
        const text = field.slice();
        const ch = self.typo.pxF(text_body);
        if (field.selection()) |sel| {
            const x1 = self.textOffset(text, sel[0], shown);
            const x2 = self.textOffset(text, sel[1], shown);
            const hh = ch + self.s(4);
            rl.drawRectangleRec(.{ .x = text_x + x1 - self.s(1), .y = box.y + (box.height - hh) / 2, .width = x2 - x1 + self.s(2), .height = hh }, rl.fade(theme.accent, 0.35));
        }
        if (@mod(rl.time(), 1.0) < 0.6) {
            const cx = text_x + self.textOffset(text, field.at(), shown) + self.s(1);
            rl.drawRectangleRec(.{ .x = cx, .y = box.y + (box.height - ch) / 2, .width = @max(1, self.s(2)), .height = ch }, theme.text);
        }
    }

    fn toggleChipWidth(self: *App, label: [:0]const u8) f32 {
        return self.typo.measure(label, text_small) + self.s(10) * 2 + self.s(18);
    }

    /// An on/off switch drawn as a chip with a tick, placed at `x.*` and
    /// moving it on. Returns true when it is clicked or pressed.
    fn toggleChip(self: *App, x: *f32, y: f32, label: [:0]const u8, on: bool) bool {
        const h = self.typo.pxF(text_small) + self.s(12);
        const r = rl.Rectangle{ .x = x.*, .y = y, .width = self.toggleChipWidth(label), .height = h };
        x.* += r.width + self.s(6);
        const hovered = hovering(r);
        const hit = self.focusable(r, true);
        rl.drawRectangleRounded(r, 0.25, 6, if (on) theme.accent else if (hovered or hit.focused) theme.panel_alt else theme.bar);
        if (!on) rl.drawRectangleLines(r, 1, if (hovered or hit.focused) theme.accent else theme.border);
        const color = if (on) theme.on_accent else theme.text;
        // A box, ticked when on.
        const bs = self.s(11);
        const box = rl.Rectangle{ .x = r.x + self.s(9), .y = r.y + (h - bs) / 2, .width = bs, .height = bs };
        rl.drawRectangleLines(box, 1, color);
        if (on) {
            const t = @max(1.5, self.s(2));
            rl.drawLine(.{ .x = box.x + bs * 0.2, .y = box.y + bs * 0.55 }, .{ .x = box.x + bs * 0.42, .y = box.y + bs * 0.78 }, t, color);
            rl.drawLine(.{ .x = box.x + bs * 0.42, .y = box.y + bs * 0.78 }, .{ .x = box.x + bs * 0.82, .y = box.y + bs * 0.25 }, t, color);
        }
        self.typo.drawCentered(label, box.x + bs + self.s(7), r.y, h, text_small, color);
        return hit.pressed or (hovered and clicked());
    }

    /// The File Manager's questions and progress, over its screen.
    fn drawManagerDialog(self: *App) void {
        const m = self.manager orelse return;
        if (m.dialog == .menu) {
            self.drawManagerMenu(m);
            return;
        }
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);
        const screen = rl.Rectangle{ .x = 0, .y = 0, .width = sw, .height = sh };
        const pad = self.s(20);
        const gap = self.s(10);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const heading_h = self.typo.pxF(text_heading) + self.s(12);
        const line_h = self.typo.pxF(text_status) + self.s(8);
        const w = @min(sw - self.s(40), self.s(560));
        const tw = w - pad * 2;
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const enter = input_enabled and !self.hasFocus() and (rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter));
        var buf: [512]u8 = undefined;
        var fit_buf: [512]u8 = undefined;
        const pane = &m.panes[m.active];

        switch (m.dialog) {
            .none, .menu => {},
            .batch_rename => self.drawBatchRename(m, screen, escape, enter),
            .rename, .new_folder => {
                const is_rename = m.dialog == .rename;
                const h = pad * 2 + heading_h + btn_h + gap + line_h + gap + btn_h;
                const box = self.modalBox(screen, w, h);
                var y = box.y + pad;
                const bx = box.x + pad;
                self.typo.draw(if (is_rename) "Rename" else "New Folder", bx, y, text_heading, theme.text);
                y += heading_h;

                // The filled-in name starts selected, so typing replaces it.
                if (input_enabled) _ = m.name.takeKeys(m.name.buf.len);
                const text = m.name.slice();
                const problem = filemgr.nameProblem(text);
                const field = rl.Rectangle{ .x = bx, .y = y, .width = tw, .height = btn_h };
                rl.drawRectangleRounded(field, 0.2, 6, theme.bg);
                rl.drawRectangleLines(field, 2, theme.accent);
                const text_x = field.x + self.s(10);
                const shown = self.typo.fit(&fit_buf, text, field.width - self.s(24), text_body);
                self.typo.drawCentered(shown, text_x, field.y, field.height, text_body, theme.text);
                self.drawCaret(&m.name, shown, text_x, field);
                y += btn_h + gap;
                if (problem) |why| {
                    if (text.len > 0) self.typo.draw(self.typo.fit(&fit_buf, why, tw, text_status), bx, y, text_status, theme.error_text);
                }
                y += line_h + gap;

                var right = box.x + box.width - pad;
                const ok = self.button(&right, y, if (is_rename) "Rename" else "Create");
                const cancel = self.button(&right, y, "Cancel");
                if (cancel or escape) {
                    m.dialog = .none;
                } else if ((ok or enter) and problem == null) {
                    const folder = pane.folder orelse return;
                    const in_results = is_rename and pane.results and m.rename_dir.len > 0;
                    const dir = self.gpa.dupe(u8, if (in_results) m.rename_dir else folder.path) catch return;
                    defer self.gpa.free(dir);
                    const name = self.gpa.dupe(u8, text) catch return;
                    defer self.gpa.free(name);
                    const result = if (is_rename)
                        filemgr.rename(self.gpa, self.io, dir, m.rename_from, name)
                    else
                        filemgr.makeFolder(self.gpa, self.io, dir, name);
                    result catch |err| {
                        const why: []const u8 = switch (err) {
                            error.Exists => "Something with that name is already here.",
                            error.BadName => "That name can't be used.",
                            error.OutOfMemory => "Out of memory.",
                            error.Failed => "It may be in use, or need permission.",
                        };
                        self.notify(.failure, "Couldn't {s} it", .{if (is_rename) "rename" else "make"}, "{s}", .{why});
                        return;
                    };
                    if (is_rename) self.fmRecordUndo(dir, &.{.{ .from = m.rename_from, .to = name }});
                    m.dialog = .none;
                    if (in_results) {
                        // Search again: the new name may not match.
                        m.sizes.forget();
                        self.fmStartSearch(pane);
                    } else {
                        self.fmLoad(pane, dir, name);
                    }
                }
            },
            .confirm_delete => {
                const folder = pane.folder orelse {
                    m.dialog = .none;
                    return;
                };
                const marked = fmMarkedCount(pane);
                const h = pad * 2 + heading_h + line_h * 2 + gap + btn_h;
                const box = self.modalBox(screen, w, h);
                var y = box.y + pad;
                const bx = box.x + pad;
                const title = if (marked == 1)
                    printZ(&buf, "Move \"{s}\" to the " ++ shell.bin_name ++ "?", .{folder.entries[fmFirstMarked(pane).?].name})
                else
                    printZ(&buf, "Move {d} items to the " ++ shell.bin_name ++ "?", .{marked});
                self.typo.draw(self.typo.fit(&fit_buf, title, tw, text_heading), bx, y, text_heading, theme.text);
                y += heading_h;
                self.typo.draw(self.typo.fit(&fit_buf, folder.path, tw, text_status), bx, y, text_status, theme.text_dim);
                y += line_h;
                self.typo.draw("Space is freed when the " ++ shell.bin_name ++ " is emptied.", bx, y, text_status, theme.text_dim);
                y += line_h + gap;
                var right = box.x + box.width - pad;
                const confirmed = self.styledButton(&right, y, "Move to " ++ shell.bin_name, .danger);
                const cancel = self.button(&right, y, "Cancel");
                if (confirmed) {
                    self.fmStartDelete();
                } else if (cancel or escape) {
                    m.dialog = .none;
                }
            },
            .conflict => {
                const pending = &(m.pending orelse {
                    m.dialog = .none;
                    return;
                });
                if (pending.next >= pending.items.len) return;
                const item = pending.items[pending.next];
                var more: usize = 0;
                for (pending.items[pending.next + 1 ..]) |later| more += @intFromBool(later.resolution == .ask);
                const check_h: f32 = if (more > 0) line_h + gap else 0;
                const h = pad * 2 + heading_h + line_h * 2 + check_h + gap + btn_h;
                const box = self.modalBox(screen, w, h);
                var y = box.y + pad;
                const bx = box.x + pad;
                const title = printZ(&buf, "\"{s}\" is already there", .{item.name});
                self.typo.draw(self.typo.fit(&fit_buf, title, tw, text_heading), bx, y, text_heading, theme.text);
                y += heading_h;
                self.typo.draw(self.typo.fit(&fit_buf, pending.destination, tw, text_status), bx, y, text_status, theme.text_dim);
                y += line_h;
                const how: [:0]const u8 = if (item.is_dir) "Replace merges the folders, replacing files with the same name." else "Replace overwrites the file that's there.";
                self.typo.draw(self.typo.fit(&fit_buf, how, tw, text_status), bx, y, text_status, theme.text_dim);
                y += line_h;

                if (more > 0) {
                    const size = self.s(16);
                    const tick = rl.Rectangle{ .x = bx, .y = y + (line_h - size) / 2, .width = size, .height = size };
                    const label = printZ(&buf, "Do the same for the other {d}", .{more});
                    const row = rl.Rectangle{ .x = tick.x, .y = y, .width = size + self.s(8) + self.typo.measure(label.ptr, text_status), .height = line_h };
                    const hovered = hovering(row);
                    rl.drawRectangleLines(tick, 1, if (hovered) theme.accent else theme.border);
                    if (pending.for_rest) {
                        const inset = self.s(4);
                        rl.drawRectangleRec(.{ .x = tick.x + inset, .y = tick.y + inset, .width = size - inset * 2, .height = size - inset * 2 }, theme.accent);
                    }
                    self.typo.drawCentered(label.ptr, tick.x + size + self.s(8), y, line_h, text_status, theme.text);
                    if (self.focusable(row, true).pressed or (hovered and clicked())) pending.for_rest = !pending.for_rest;
                    y += line_h + gap;
                }
                y += gap;
                var right = box.x + box.width - pad;
                const skip = self.button(&right, y, "Skip");
                const keep = self.button(&right, y, "Keep both");
                const replace = self.button(&right, y, "Replace");
                right = bx + self.typo.measure("Cancel", text_body) + self.s(24);
                const cancel = self.button(&right, y, "Cancel");
                if (replace) {
                    self.fmAnswer(.replace);
                } else if (keep) {
                    self.fmAnswer(.keep_both);
                } else if (skip) {
                    self.fmAnswer(.skip);
                } else if (cancel or escape) {
                    pending.arena.deinit();
                    m.pending = null;
                    m.dialog = .none;
                }
            },
            .transfer => {
                const run = m.transfer orelse return;
                const job = &run.job;
                const bar_h = self.s(8);
                const h = pad * 2 + heading_h + line_h + gap + bar_h + gap + line_h + gap + btn_h;
                const box = self.modalBox(screen, w, h);
                var y = box.y + pad;
                const bx = box.x + pad;
                const dots: usize = @intFromFloat(@mod(rl.time() * 2.5, 4.0));
                const counting = job.currentPhase() == .counting;
                const verb: []const u8 = if (counting) "Counting" else if (job.op == .copy) "Copying" else "Moving";
                self.typo.draw(printZ(&buf, "{s}{s}", .{ verb, "..."[0..dots] }), bx, y, text_heading, theme.text);
                y += heading_h;
                const item = job.items[@min(job.current_item.load(.acquire), job.items.len - 1)];
                const line = printZ(&buf, "{s}  to  {s}", .{ item.name, job.destination });
                self.typo.draw(self.typo.fit(&fit_buf, line, tw, text_status), bx, y, text_status, theme.text_dim);
                y += line_h + gap;
                const done = job.progressBytes();
                const expected = job.expected_bytes.load(.acquire);
                const fraction: f32 = if (expected == 0) 0 else @floatCast(@min(1.0, model.fractionOf(done, expected)));
                rl.drawRectangleRounded(.{ .x = bx, .y = y, .width = tw, .height = bar_h }, 1, 6, theme.bar);
                if (fraction > 0) rl.drawRectangleRounded(.{ .x = bx, .y = y, .width = @max(bar_h, tw * fraction), .height = bar_h }, 1, 6, theme.accent);
                y += bar_h + gap;
                var done_buf: [32]u8 = undefined;
                var total_buf: [32]u8 = undefined;
                self.typo.draw(printZ(&buf, "{s} of {s}  ·  {d} of {d} files", .{
                    format.bytes(&done_buf, done),
                    format.bytes(&total_buf, expected),
                    job.files_done.load(.acquire),
                    job.expected_files.load(.acquire),
                }), bx, y, text_status, theme.text_dim);
                y += line_h + gap;
                var right = box.x + box.width - pad;
                if (job.isCancelled()) {
                    self.typo.drawCentered("Cancelling...", bx, y, btn_h, text_status, theme.text_dim);
                } else if (self.button(&right, y, "Cancel") or escape) {
                    job.requestCancel();
                }
            },
            .recycle => {
                const h = pad * 2 + heading_h + line_h;
                const box = self.modalBox(screen, w, h);
                const dots: usize = @intFromFloat(@mod(rl.time() * 2.5, 4.0));
                self.typo.draw(printZ(&buf, "Moving to the " ++ shell.bin_name ++ "{s}", .{"..."[0..dots]}), box.x + pad, box.y + pad, text_heading, theme.text);
                if (builtin.os.tag == .windows) self.typo.draw("Windows may ask about items too big to recycle.", box.x + pad, box.y + pad + heading_h, text_status, theme.text_dim);
            },
        }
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
        /// The page of cards on show, counted from 0.
        page: usize = 0,
        /// Scrolls a page only when one card is taller than the list.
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
        const root = self.nav.items[0];
        // Only asked about when the page file could be on this drive.
        const options: advice.Options = .{ .other_ssd = root.name.len >= 2 and root.name[1] == ':' and drives.hasOtherSsd(root.name[0]) };
        const report = advice.analyze(self.gpa, root, now, options) catch {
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
            .relocate => theme.accent,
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

        // Split the cards into pages that fit the list, so nothing needs
        // scrolling.
        const card_gap = self.s(10);
        var pager: layout.Pager = .{ .avail = list.height, .gap = card_gap };
        for (findings) |f| _ = pager.place(self.cardHeight(f, content_w));
        const page_count = pager.pageCount();
        const old_page = state.page;
        if (keys_enabled) {
            if (rl.keyPressedOrRepeat(rl.key_page_down)) {
                state.page += 1;
            } else if (rl.keyPressedOrRepeat(rl.key_page_up)) {
                state.page -|= 1;
            } else if (rl.keyPressed(rl.key_home)) {
                state.page = 0;
            } else if (rl.keyPressed(rl.key_end)) {
                state.page = page_count - 1;
            }
        }

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        if (page_count > 1) {
            if (self.toolButtonEnabled(&right, footer_y, .next, "Next", "Next page", state.page + 1 < page_count)) state.page += 1;
            const page_label = printZ(&buf, "Page {d} of {d}", .{ @min(state.page, page_count - 1) + 1, page_count });
            const label_w = self.typo.measure(page_label, text_small);
            self.typo.drawCentered(page_label, right - label_w, footer_y, btn_h, text_small, theme.text_dim);
            right -= label_w + self.s(8);
            if (self.toolButtonEnabled(&right, footer_y, .previous, "Previous", "Previous page", state.page > 0)) state.page -|= 1;
        }
        state.page = @min(state.page, page_count - 1);
        if (state.page != old_page) state.scroll = 0;
        self.typo.drawCentered(
            self.typo.fit(&buf, "These are rules of thumb. Check a folder before deleting it.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        // The cards on this page. The wheel scrolls only when a card is
        // taller than the list.
        var total_h: f32 = card_gap;
        var page_pager: layout.Pager = .{ .avail = list.height, .gap = card_gap };
        for (findings) |f| {
            const h = self.cardHeight(f, content_w);
            if (page_pager.place(h) == state.page) total_h += h + card_gap;
        }
        const max_scroll = @max(0, total_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        // Only the visible part of the list reacts to the mouse.
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var cy = list.y + card_gap - state.scroll;
        var action: ?struct { kind: CardAction, finding: advice.Finding } = null;
        var draw_pager: layout.Pager = .{ .avail = list.height, .gap = card_gap };
        for (findings) |f| {
            const h = self.cardHeight(f, content_w);
            if (draw_pager.place(h) != state.page) continue;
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
                .run_command => if (a.finding.rule.command) |command| {
                    if (shell.runInTerminal(self.gpa, command)) {
                        self.notify(.info, "Command Prompt opened", .{}, "When {s} finishes, click Rescan Drive to update the sizes.", .{command});
                    } else |_| {
                        self.notify(.failure, "Couldn't open Command Prompt", .{}, "Copy the command and run it yourself: {s}", .{command});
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

    // --- installed apps and leftovers ------------------------------------------

    const AppsView = enum { installed, leftovers, moved };

    const AppsState = struct {
        list: apps.List,
        view: AppsView = .installed,
        /// Found the first time the Leftovers view opens.
        found: ?leftovers.Result = null,
        /// Folders moved to other drives (Windows), read when the list opens.
        moved: ?relocate.MovedList = null,
        scroll: f32 = 0,
    };

    const apps_title = switch (builtin.os.tag) {
        .windows, .macos => "Installed Apps",
        else => "Installed Packages",
    };

    const leftovers_platform: leftovers.Platform = switch (builtin.os.tag) {
        .windows => .windows,
        .macos => .macos,
        else => .linux,
    };

    /// List the installed apps, largest first, measuring each from the scan.
    /// Works without a scan too: sizes are then what installers report.
    fn openApps(self: *App) void {
        if (self.scan) |active| if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "List the apps once it finishes.", .{});
            return;
        };
        const root: ?*Node = if (self.hasFinishedScan()) self.nav.items[0] else null;
        var list = apps.List.init(self.gpa);
        self.loadApps(&list, root) catch {
            list.deinit();
            self.notify(.failure, "Couldn't list the installed apps", .{}, "Out of memory.", .{});
            return;
        };
        if (root) |r| list.measure(r);
        list.sortBySize();
        self.installed = .{ .list = list };
        // Without the list, apps just show no Move Back button.
        if (builtin.os.tag == .windows) self.installed.?.moved = relocate.listMoved(self.gpa) catch null;
    }

    fn loadApps(self: *App, list: *apps.List, root: ?*Node) !void {
        switch (builtin.os.tag) {
            .windows => try apps.addWindows(list),
            .macos => if (root) |r| if (apps.findPath(r, "/Applications")) |folder| try apps.addAppFolders(list, folder),
            else => {
                const text = file_dialog.readFile(self.gpa, "/var/lib/dpkg/status", 64 << 20) orelse return;
                defer self.gpa.free(text);
                try apps.addDpkg(list, text);
            },
        }
    }

    fn closeApps(self: *App) void {
        if (self.installed) |*state| {
            if (state.found) |*found| found.deinit(self.gpa);
            if (state.moved) |*moved| moved.deinit();
            state.list.deinit();
        }
        self.installed = null;
    }

    fn showAppsView(self: *App, state: *AppsState, view: AppsView) void {
        state.view = view;
        state.scroll = 0;
        if (view != .leftovers or state.found != null) return;
        if (self.nav.items.len == 0) return;
        const now = Io.Timestamp.now(self.io, .real).toSeconds();
        state.found = leftovers.find(self.gpa, self.nav.items[0], state.list.items.items, state.list.packages.items, leftovers_platform, now) catch {
            self.notify(.failure, "Couldn't look for leftovers", .{}, "Out of memory.", .{});
            state.view = .installed;
            return;
        };
    }

    const RowAction = enum { show, open, delete, move, move_back };

    fn drawApps(self: *App) void {
        const state = &(self.installed orelse return);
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
        var fit_buf: [512]u8 = undefined;
        const btn_h = self.typo.pxF(text_body) + self.s(16);

        // Title, with a switch between the two lists on the right.
        const title: [:0]const u8 = switch (state.view) {
            .installed => apps_title,
            .leftovers => "Possible Leftovers",
            .moved => "Moved Folders",
        };
        self.typo.draw(title, x, y, text_heading, theme.text);
        // Moving folders is for Windows only.
        const all_labels = [_][:0]const u8{ "Installed", "Leftovers", "Moved" };
        const view_labels = if (builtin.os.tag == .windows) all_labels[0..] else all_labels[0..2];
        const switch_w = self.s(if (builtin.os.tag == .windows) 330 else 240);
        const switch_y = y + (self.typo.pxF(text_heading) - btn_h) / 2;
        if (self.segmented(x + content_w - switch_w, switch_y, switch_w, btn_h, view_labels, @intFromEnum(state.view))) |index| {
            self.showAppsView(state, @enumFromInt(index));
        }
        y += self.typo.pxF(text_heading) + self.s(8);

        const app_items = state.list.items.items;
        const found_items: []const leftovers.Leftover = if (state.found) |f| f.items.items else &.{};
        const moved_items: []const relocate.Moved = if (state.moved) |m| m.items.items else &.{};
        var total_buf: [32]u8 = undefined;
        const summary = switch (state.view) {
            .installed => if (app_items.len == 0 and builtin.os.tag == .macos and !self.hasFinishedScan())
                printZ(&buf, "Scan your startup disk to list the apps in /Applications.", .{})
            else if (app_items.len == 0)
                printZ(&buf, "No installed apps were found.", .{})
            else switch (builtin.os.tag) {
                .windows => if (self.hasFinishedScan())
                    printZ(&buf, "{d} apps, {s} in all. Measured sizes come from this scan; the rest are what the installer reported.", .{ app_items.len, format.bytesZ(&total_buf, state.list.total()) })
                else
                    printZ(&buf, "{d} apps, {s} in all, as the installers report it. Scan C: to measure their folders.", .{ app_items.len, format.bytesZ(&total_buf, state.list.total()) }),
                .macos => printZ(&buf, "{d} apps in /Applications, {s} in all.", .{ app_items.len, format.bytesZ(&total_buf, state.list.total()) }),
                else => printZ(&buf, "{d} packages, {s} in all, as dpkg reports them.", .{ app_items.len, format.bytesZ(&total_buf, state.list.total()) }),
            },
            .leftovers => if (app_items.len == 0)
                printZ(&buf, "The installed apps couldn't be read, so leftovers can't be told apart.", .{})
            else if (state.found == null and !self.hasFinishedScan())
                printZ(&buf, "Leftovers are found in a scan. Scan your system drive, then look again.", .{})
            else if (state.found == null or state.found.?.places_checked == 0)
                printZ(&buf, "The folders where apps keep files weren't in this scan. Scan the whole drive to check them.", .{})
            else if (found_items.len == 0)
                printZ(&buf, "Every app folder of 1 MB or more matches an installed app or is still in use.", .{})
            else
                printZ(&buf, "{d} folders, {s} in all, match no installed app and haven't changed in {d} days. Some may belong to portable apps.", .{ found_items.len, format.bytesZ(&total_buf, state.found.?.total()), leftovers.recent_days }),
            .moved => if (state.moved == null)
                printZ(&buf, "The list of moved folders couldn't be read.", .{})
            else if (moved_items.len == 0)
                printZ(&buf, "No folders have been moved to another drive with DiskMosaic.", .{})
            else
                printZ(&buf, "{d} folders moved to other drives, each with a link at its old path.", .{moved_items.len}),
        };
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // Footer first, so the list knows how much room it has.
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y }, .{ .x = panel.x + panel.width - 1, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y + list.height }, .{ .x = panel.x + panel.width - 1, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        const uninstall = builtin.os.tag == .windows and state.view == .installed and
            self.toolButton(&right, footer_y, .apps, "Uninstall Apps", "Open Installed apps in Settings");
        const hint = switch (state.view) {
            .installed => if (builtin.os.tag == .windows)
                "Uninstall an app instead of deleting its folder."
            else
                "Remove an app with your package manager, not by deleting its files.",
            .leftovers => "A guess from the names. Open each folder and check it before deleting.",
            .moved => "Move Back copies a folder home and replaces its link. Close the app first.",
        };
        self.typo.drawCentered(self.typo.fit(&fit_buf, hint, right - x - self.s(10), text_small), x, footer_y, btn_h, text_small, theme.text_dim);

        // Scrollable rows.
        const count = switch (state.view) {
            .installed => app_items.len,
            .leftovers => found_items.len,
            .moved => moved_items.len,
        };
        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        const max_scroll = @max(0, @as(f32, @floatFromInt(count)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const largest: f32 = if (count == 0) 1 else @floatFromInt(@max(1, switch (state.view) {
            .installed => app_items[0].size(),
            .leftovers => found_items[0].node.size,
            .moved => 1,
        }));
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var action: ?struct { kind: RowAction, index: usize } = null;
        var i: usize = @intFromFloat(@floor(state.scroll / row_h));
        while (i < count) : (i += 1) {
            const ry = list.y + @as(f32, @floatFromInt(i)) * row_h - state.scroll;
            if (ry > list.y + list.height) break;
            const row = rl.Rectangle{ .x = x, .y = ry, .width = content_w, .height = row_h };
            const picked = switch (state.view) {
                .installed => self.drawAppRow(app_items[i], if (state.moved) |*m| m.find(app_items[i].location) else null, largest, row),
                .leftovers => self.drawLeftoverRow(found_items[i], largest, row),
                .moved => self.drawMovedRow(moved_items[i], row),
            };
            if (picked) |kind| action = .{ .kind = kind, .index = i };
            if (i + 1 < count) rl.drawLine(.{ .x = x, .y = ry + row_h }, .{ .x = x + content_w, .y = ry + row_h }, 1, theme.border);
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            const node: ?*Node = switch (state.view) {
                .installed => app_items[a.index].node,
                .leftovers => found_items[a.index].node,
                .moved => null,
            };
            switch (a.kind) {
                .show => if (node) |n| {
                    self.showNode(n);
                    self.closeApps();
                    return;
                },
                .open => if (node) |n| {
                    self.runOpen(.{ .node = n, .size = n.size });
                } else {
                    const location = if (state.view == .moved) moved_items[a.index].path else app_items[a.index].location;
                    shell.openFolder(self.gpa, location) catch {
                        self.notify(.failure, "Couldn't open the folder", .{}, "{s}", .{location});
                    };
                },
                // The list holds folders from the scan, which a delete
                // changes, so close it first.
                .delete => if (node) |n| {
                    self.closeApps();
                    self.askDelete(.{ .node = n, .size = n.size });
                    return;
                },
                .move => if (node) |n| {
                    self.closeApps();
                    self.askMove(.{ .node = n, .size = n.size });
                    return;
                },
                .move_back => {
                    const item = if (state.view == .moved)
                        moved_items[a.index]
                    else
                        (state.moved.?.find(app_items[a.index].location) orelse return).*;
                    // The dialog copies what it needs before the list goes.
                    self.askMoveBack(item);
                    self.closeApps();
                    return;
                },
            }
        }
        if (uninstall) self.launchTool("ms-settings:appsfeatures", "Installed apps");

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeApps();
    }

    /// A bar along the bottom of a row, as long as `size` is next to `largest`.
    fn drawSizeBar(self: *App, row: rl.Rectangle, size: u64, largest: f32) void {
        const fraction = std.math.clamp(@as(f32, @floatFromInt(size)) / largest, 0, 1);
        rl.drawRectangleRec(.{ .x = row.x, .y = row.y + row.height - self.s(4), .width = @max(1, row.width * fraction), .height = self.s(2) }, rl.fade(theme.accent, 0.6));
    }

    /// Two lines of text on the left of a row, and the size with a note
    /// under it, ending at `right` (left of the row's buttons).
    fn drawRowText(self: *App, row: rl.Rectangle, right: f32, line1: [:0]const u8, line2: [:0]const u8, line2_color: rl.Color, size: [:0]const u8, size_color: rl.Color, note: [:0]const u8, note_color: rl.Color) void {
        var fit_buf: [512]u8 = undefined;
        const size_right = right - self.s(4);
        const text_h = self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small);
        const ty = @round(row.y + (row.height - text_h) / 2);
        const sub_y = ty + self.typo.pxF(text_body) + self.s(4);
        self.typo.draw(size, size_right - self.typo.measure(size, text_body), ty, text_body, size_color);
        self.typo.draw(note, size_right - self.typo.measure(note, text_small), sub_y, text_small, note_color);

        const text_w = size_right - self.s(110) - self.s(12) - row.x;
        self.typo.draw(self.typo.fit(&fit_buf, line1, text_w, text_body), row.x, ty, text_body, theme.text);
        self.typo.draw(self.typo.fit(&fit_buf, line2, text_w, text_small), row.x, sub_y, text_small, line2_color);
    }

    /// One app: name and version, publisher and folder, size and buttons.
    /// `moved` is the folder the app's location was moved to, if it was.
    fn drawAppRow(self: *App, app: apps.App, moved: ?*const relocate.Moved, largest: f32, row: rl.Rectangle) ?RowAction {
        self.drawSizeBar(row, app.size(), largest);

        const btn_h = self.typo.pxF(text_body) + self.s(16);
        var right = row.x + row.width;
        const btn_y = @round(row.y + (row.height - btn_h) / 2);
        var result: ?RowAction = null;
        if (moved) |m| {
            if (m.state.canMoveBack() and self.toolButton(&right, btn_y, .move_drive, "Move Back", "Move Back from the other drive")) result = .move_back;
        } else if (builtin.os.tag == .windows and app.node != null and self.toolButton(&right, btn_y, .move_drive, "Move", "Move to Another Drive")) result = .move;
        if (app.location.len > 0 and self.toolButton(&right, btn_y, .open_folder, "Open Folder", "Open Folder")) result = .open;
        if (app.node != null and self.toolButton(&right, btn_y, .show, "Show", "Show in DiskMosaic")) result = .show;

        var buf: [512]u8 = undefined;
        var buf2: [512]u8 = undefined;
        var size_buf: [32]u8 = undefined;
        var note_buf: [32]u8 = undefined;
        const name = if (app.version.len > 0)
            printZ(&buf, "{s}  {s}", .{ app.name, app.version })
        else
            printZ(&buf, "{s}", .{app.name});
        const detail = if (app.publisher.len > 0 and app.location.len > 0)
            printZ(&buf2, "{s}  ·  {s}", .{ app.publisher, app.location })
        else if (app.publisher.len > 0)
            printZ(&buf2, "{s}", .{app.publisher})
        else
            printZ(&buf2, "{s}", .{app.location});
        const has_size = app.size() > 0;
        const size = if (has_size) format.bytesZ(&size_buf, app.size()) else "Unknown";
        const note: [:0]const u8 = if (moved) |m|
            printZ(&note_buf, "moved to {c}:", .{m.path[0]})
        else if (app.measured()) "measured" else if (app.reported > 0) "reported" else "no size given";
        self.drawRowText(row, right, name, detail, theme.text_dim, size, if (has_size) theme.accent else theme.text_dim, note, theme.text_dim);
        return result;
    }

    /// One moved folder: its name, where it was and is, and buttons.
    fn drawMovedRow(self: *App, item: relocate.Moved, row: rl.Rectangle) ?RowAction {
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        var right = row.x + row.width;
        const btn_y = @round(row.y + (row.height - btn_h) / 2);
        var result: ?RowAction = null;
        if (item.state.canMoveBack() and self.toolButton(&right, btn_y, .move_drive, "Move Back", "Move Back to where it was")) result = .move_back;
        if (item.state != .folder_missing and self.toolButton(&right, btn_y, .open_folder, "Open Folder", "Open Folder")) result = .open;

        var buf: [512]u8 = undefined;
        var buf2: [512]u8 = undefined;
        var drive_buf: [16]u8 = undefined;
        const line1 = printZ(&buf, "{s}", .{item.name});
        const line2 = printZ(&buf2, "From {s}  ·  now {s}", .{ item.original, item.path });
        const ok = item.state == .linked;
        self.drawRowText(row, right, line1, line2, theme.text_dim, printZ(&drive_buf, "On {c}:", .{item.path[0]}), theme.accent, item.state.describe(), if (ok) theme.text_dim else theme.warning_text);
        return result;
    }

    /// One possible leftover: its path, when it last changed, and buttons.
    fn drawLeftoverRow(self: *App, item: leftovers.Leftover, largest: f32, row: rl.Rectangle) ?RowAction {
        self.drawSizeBar(row, item.node.size, largest);

        const btn_h = self.typo.pxF(text_body) + self.s(16);
        var right = row.x + row.width;
        const btn_y = @round(row.y + (row.height - btn_h) / 2);
        var result: ?RowAction = null;
        if (self.toolButton(&right, btn_y, .trash, "Delete", "Move to " ++ shell.bin_name)) result = .delete;
        if (self.toolButton(&right, btn_y, .open_folder, "Open Folder", "Open Folder")) result = .open;
        if (self.toolButton(&right, btn_y, .show, "Show", "Show in DiskMosaic")) result = .show;

        var buf: [512]u8 = undefined;
        var buf2: [512]u8 = undefined;
        var date_buf: [64]u8 = undefined;
        var size_buf: [32]u8 = undefined;
        const path = scanner.buildPathAlloc(self.gpa, item.node) catch null;
        defer if (path) |p| self.gpa.free(p);
        const line1 = printZ(&buf, "{s}", .{path orelse item.node.name});
        const line2 = if (item.newest > 0) blk: {
            const now = Io.Timestamp.now(self.io, .real).toSeconds();
            break :blk printZ(&buf2, "Last changed {s}", .{history_mod.describe(&date_buf, item.newest, now, self.utc_offset)});
        } else printZ(&buf2, "Last changed: unknown", .{});
        self.drawRowText(row, right, line1, line2, theme.text_dim, format.bytesZ(&size_buf, item.node.size), theme.accent, "Review first", theme.warning_text);
        return result;
    }

    // --- largest files ---------------------------------------------------------

    const FilesState = struct {
        report: largest_mod.Report,
        /// Null for every kind of file.
        filter: ?file_types.Kind = null,
        scroll: f32 = 0,
    };

    /// "All", then each kind's name, for the filter chips.
    const kind_filter_labels = blk: {
        var labels: [file_types.kind_count + 1][:0]const u8 = undefined;
        labels[0] = "All";
        for (std.enums.values(file_types.Kind), 1..) |kind, i| labels[i] = std.fmt.comptimePrint("{s}", .{kind.label()});
        break :blk labels;
    };

    // --- what changed --------------------------------------------------------

    /// The last whole-drive scan, compared with the one before it.
    const ChangesState = struct {
        /// Holds the snapshot text, which `items` and `root` point into.
        arena: std.heap.ArenaAllocator,
        root: []const u8 = "",
        /// When the scan before finished; null if this was the first scan
        /// of the drive, so there was nothing to compare with.
        previous: ?i64 = null,
        old_total: u64 = 0,
        new_total: u64 = 0,
        items: []const changes_mod.Change = &.{},
        /// 0 all, 1 grew, 2 shrank.
        filter: usize = 0,
        scroll: f32 = 0,
    };

    const snapshot_folder = "snapshots";

    fn hasComparison(self: *const App) bool {
        const state = self.changes orelse return false;
        return state.previous != null;
    }

    /// Why What Changed can't open yet.
    fn changesHint(self: *const App) [:0]const u8 {
        if (self.hasComparison()) return "";
        if (self.changes != null) return "Scan this drive again later";
        return "Scan a drive twice to compare";
    }

    fn clearChanges(self: *App) void {
        if (self.changes) |*state| state.arena.deinit();
        self.changes = null;
        self.changes_open = false;
    }

    /// After a whole-drive scan: compare it with the sizes saved after the
    /// scan before, then save its own for next time.
    fn takeSnapshot(self: *App, key: []const u8, now: i64) void {
        self.clearChanges();
        if (self.nav.items.len == 0) return;
        const root = self.nav.items[0];
        var state: ChangesState = .{ .arena = std.heap.ArenaAllocator.init(self.gpa) };
        const a = state.arena.allocator();
        self.fillSnapshot(&state, a, root, key, now) catch {
            state.arena.deinit();
            self.notify(.failure, "Couldn't save the folder sizes", .{}, "Out of memory. What Changed won't have this scan to compare with.", .{});
            return;
        };
        self.changes = state;

        if (state.previous == null) return;
        var size_buf: [32]u8 = undefined;
        const grew = state.new_total >= state.old_total;
        const amount = if (grew) state.new_total - state.old_total else state.old_total - state.new_total;
        const detail = if (state.items.len > 0) "See Tools > What Changed for where." else "No folder changed by 50 MB or more.";
        self.notify(.info, "{s} {s} {s} since the last scan", .{ state.root, if (grew) "grew by" else "shrank by", format.bytes(&size_buf, amount) }, "{s}", .{detail});
    }

    fn fillSnapshot(self: *App, state: *ChangesState, a: std.mem.Allocator, root: *Node, key: []const u8, now: i64) !void {
        state.root = try a.dupe(u8, root.name);
        const text = try changes_mod.format(a, root, now);

        var dir_buf: [1024]u8 = undefined;
        const dir = settingsPathNamed(&dir_buf, snapshot_folder) orelse return;
        var name_buf: [64]u8 = undefined;
        var path_buf: [1100]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}{c}{s}", .{ dir, std.fs.path.sep, changes_mod.fileName(&name_buf, key) }) catch return;

        if (file_dialog.readFile(a, path, changes_mod.max_file_size)) |old_text| {
            const old = try changes_mod.parse(a, old_text);
            const new = try changes_mod.parse(a, text);
            if (old.sizes.count() > 0) {
                state.items = try changes_mod.compare(a, &old, &new);
                state.previous = old.time;
                state.old_total = old.total();
                state.new_total = new.total();
            }
        }
        if (!file_dialog.makeFolder(dir) or !file_dialog.writeFile(path, text)) {
            self.notify(.failure, "Couldn't save the folder sizes", .{}, "What Changed needs to write to {s}.", .{dir});
        }
    }

    /// A snapshot path as the drive shows it, e.g. `C:\Users\me`.
    fn changePath(buf: []u8, root: []const u8, rel: []const u8) [:0]const u8 {
        const sep: u8 = if (builtin.os.tag == .windows) '\\' else '/';
        var w: usize = 0;
        const room = buf.len - 1;
        for (root) |c| {
            if (w == room) break;
            buf[w] = c;
            w += 1;
        }
        if (rel.len > 0 and w > 0 and buf[w - 1] != '/' and buf[w - 1] != '\\' and w < room) {
            buf[w] = sep;
            w += 1;
        }
        for (rel) |c| {
            if (w == room) break;
            buf[w] = if (c == '/') sep else c;
            w += 1;
        }
        buf[w] = 0;
        return buf[0..w :0];
    }

    fn drawChanges(self: *App) void {
        const state = if (self.changes) |*c| c else return;
        const previous = state.previous orelse {
            self.changes_open = false;
            return;
        };
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const panel_w = @min(sw - self.s(40), self.s(820));
        const panel_h = @min(sh - self.s(40), self.s(860));
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.02, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const x = panel.x + pad;
        const w = panel.width - pad * 2;
        var y = panel.y + pad;
        var buf: [600]u8 = undefined;
        var fit_buf: [600]u8 = undefined;
        self.typo.draw("What Changed", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(8);

        // The drive as a whole.
        var when_buf: [64]u8 = undefined;
        const now = Io.Timestamp.now(self.io, .real).toSeconds();
        const when = history_mod.describe(&when_buf, previous, now, self.utc_offset);
        var a_buf: [32]u8 = undefined;
        var b_buf: [32]u8 = undefined;
        var c_buf: [32]u8 = undefined;
        const grew = state.new_total >= state.old_total;
        const amount = if (grew) state.new_total - state.old_total else state.old_total - state.new_total;
        const summary = printZ(&buf, "{s} {s} {s} since the scan of {s}: {s} then, {s} now.", .{
            state.root,
            if (grew) "grew by" else "shrank by",
            format.bytes(&a_buf, amount),
            when,
            format.bytes(&b_buf, state.old_total),
            format.bytes(&c_buf, state.new_total),
        });
        self.typo.draw(self.typo.fit(&fit_buf, summary, w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(12);

        const filter_labels = [_][:0]const u8{ "All", "Grew", "Shrank" };
        const chips = self.drawChips(x, y, w, &filter_labels, state.filter);
        if (chips.picked) |index| {
            state.filter = index;
            state.scroll = 0;
        }
        y += chips.height + self.s(10);

        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = list.x, .y = list.y }, .{ .x = list.x + list.width, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = list.x, .y = list.y + list.height }, .{ .x = list.x + list.width, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(self.typo.fit(&fit_buf, "Changes of 50 MB or more, at the folder where they happened. Each full scan is compared with the one before.", right - x - self.s(10), text_small), x, footer_y, btn_h, text_small, theme.text_dim);

        const Shown = struct {
            fn matches(filter: usize, change: changes_mod.Change) bool {
                return switch (filter) {
                    1 => change.grew(),
                    2 => !change.grew(),
                    else => true,
                };
            }
        };
        var count: usize = 0;
        var largest: u64 = 1;
        for (state.items) |change| {
            if (!Shown.matches(state.filter, change)) continue;
            count += 1;
            largest = @max(largest, change.amount());
        }
        if (count == 0) {
            const empty = switch (state.filter) {
                1 => "No folder grew by 50 MB or more.",
                2 => "No folder shrank by 50 MB or more.",
                else => "No folder grew or shrank by 50 MB or more.",
            };
            self.typo.draw(empty, x, list.y + self.s(14), text_body, theme.text_dim);
        }

        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        const max_scroll = @max(0, @as(f32, @floatFromInt(count)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        const Act = enum { show, open };
        var action: ?struct { kind: Act, change: changes_mod.Change } = null;
        var row_index: usize = 0;
        const root_node: ?*Node = if (self.hasFinishedScan()) self.nav.items[0] else null;
        for (state.items) |change| {
            if (!Shown.matches(state.filter, change)) continue;
            const ry = list.y + @as(f32, @floatFromInt(row_index)) * row_h - state.scroll;
            row_index += 1;
            if (ry + row_h < list.y or ry > list.y + list.height) continue;
            const row = rl.Rectangle{ .x = x, .y = ry, .width = w, .height = row_h };
            self.drawSizeBar(row, change.amount(), @floatFromInt(largest));

            var bright = row.x + row.width;
            const btn_y = @round(ry + (row_h - btn_h) / 2);
            if (change.new > 0) {
                if (self.toolButton(&bright, btn_y, .open_folder, "Open Folder", "Open Folder")) action = .{ .kind = .open, .change = change };
                const node = if (root_node) |r| changes_mod.findNode(r, change.path) else null;
                if (node != null and self.toolButton(&bright, btn_y, .show, "Show", "Show in DiskMosaic")) action = .{ .kind = .show, .change = change };
            }

            var path_buf: [600]u8 = undefined;
            const line1 = changePath(&path_buf, state.root, change.path);
            var old_buf: [32]u8 = undefined;
            var new_buf: [32]u8 = undefined;
            var line2_buf: [96]u8 = undefined;
            const line2 = if (change.old == 0)
                printZ(&line2_buf, "New, now {s}", .{format.bytes(&new_buf, change.new)})
            else if (change.new == 0)
                printZ(&line2_buf, "Gone or under 1 MB, was {s}", .{format.bytes(&old_buf, change.old)})
            else
                printZ(&line2_buf, "{s} then, {s} now", .{ format.bytes(&old_buf, change.old), format.bytes(&new_buf, change.new) });
            var size_buf: [40]u8 = undefined;
            var amount_buf: [32]u8 = undefined;
            const size_text = printZ(&size_buf, "{s}{s}", .{ if (change.grew()) "+" else "-", format.bytes(&amount_buf, change.amount()) });
            const color = if (change.grew()) theme.warning_text else theme.success_text;
            self.drawRowText(row, bright, line1, line2, theme.text_dim, size_text, color, if (change.grew()) "grew" else "shrank", theme.text_dim);
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |act| {
            switch (act.kind) {
                .show => if (root_node) |r| if (changes_mod.findNode(r, act.change.path)) |node| {
                    self.showNode(node);
                    self.changes_open = false;
                    return;
                },
                .open => {
                    var path_buf: [600]u8 = undefined;
                    const path = changePath(&path_buf, state.root, act.change.path);
                    shell.openFolder(self.gpa, path) catch self.notify(.failure, "Couldn't open the folder", .{}, "{s}", .{path});
                },
            }
        }

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.changes_open = false;
    }

    // --- duplicate files -------------------------------------------------------------

    /// The duplicate file search: where to look, then progress, then results.
    const DupesState = struct {
        /// Holds `places`.
        arena: std.heap.ArenaAllocator,
        places: []duplicates.Place = &.{},
        job: ?*duplicates.Job = null,
        thread: ?std.Thread = null,
        filter: ?file_types.Kind = null,
        scroll: f32 = 0,
        /// A copy whose Delete was clicked, waiting for the second click.
        pending: ?struct { group: usize, file: usize } = null,
        deleted: usize = 0,
        deleted_bytes: u64 = 0,
    };

    fn openDupes(self: *App) void {
        const state = self.gpa.create(DupesState) catch return self.notify(.failure, "Couldn't open Duplicate Files", .{}, "Out of memory.", .{});
        state.* = .{ .arena = std.heap.ArenaAllocator.init(self.gpa) };
        state.places = duplicates.places(state.arena.allocator(), self.io) catch &.{};
        self.dupes = state;
    }

    fn closeDupes(self: *App) void {
        const state = self.dupes orelse return;
        self.stopDupesJob(state);
        if (state.deleted > 0 and self.scan != null) {
            var size_buf: [32]u8 = undefined;
            self.notify(.info, "Deleted {d} duplicate files, {s}", .{ state.deleted, format.bytes(&size_buf, state.deleted_bytes) }, "Rescan to update the sizes here.", .{});
        }
        state.arena.deinit();
        self.gpa.destroy(state);
        self.dupes = null;
    }

    /// Cancel and free any search, back to the choice of folder.
    fn stopDupesJob(self: *App, state: *DupesState) void {
        _ = self;
        const job = state.job orelse return;
        job.progress.cancel.store(true, .release);
        if (state.thread) |t| t.join();
        job.deinit();
        state.job = null;
        state.thread = null;
        state.pending = null;
        state.scroll = 0;
    }

    fn startDupes(self: *App, state: *DupesState, folder: []const u8) void {
        const job = duplicates.Job.init(self.gpa, folder) catch return self.notify(.failure, "Couldn't start the search", .{}, "Out of memory.", .{});
        state.thread = std.Thread.spawn(.{}, duplicates.Job.run, .{job}) catch {
            job.deinit();
            return self.notify(.failure, "Couldn't start the search", .{}, "The system refused to start a worker thread.", .{});
        };
        state.job = job;
        state.filter = null;
        state.scroll = 0;
    }

    fn drawDupes(self: *App) void {
        const state = self.dupes orelse return;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const panel_w = @min(sw - self.s(40), self.s(820));
        const panel_h = @min(sh - self.s(40), self.s(860));
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.02, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        const x = panel.x + pad;
        const content_w = panel.width - pad * 2;
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const footer_y = panel.y + panel.height - pad - btn_h;
        var y = panel.y + pad;
        self.typo.draw("Duplicate Finder", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(10);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        const body = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };

        const job = state.job;
        var back = false;
        if (job == null) {
            self.drawDupesChoice(state, x, y, content_w, footer_y, right);
        } else if (!job.?.done.load(.acquire)) {
            if (self.drawDupesProgress(job.?, x, y, content_w, footer_y, right)) back = true;
        } else {
            if (self.drawDupesResults(state, job.?, x, y, content_w, body, footer_y, &right)) back = true;
        }
        if (back) self.stopDupesJob(state);

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeDupes();
    }

    /// Where to look: the user's media folders, the folder in view, or one
    /// chosen in a dialog (Windows).
    fn drawDupesChoice(self: *App, state: *DupesState, x: f32, top: f32, w: f32, footer_y: f32, footer_right: f32) void {
        var y = top;
        var buf: [512]u8 = undefined;
        var fit_buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&fit_buf, "Find files with the same contents, such as photos and videos copied twice. Pick where to look:", w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(16);

        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        var picked: ?[]const u8 = null;
        var choose = false;

        const open_folder: ?[]const u8 = if (self.nav.items.len > 0) scanner.buildPathAlloc(self.gpa, self.nav.items[self.nav.items.len - 1]) catch null else null;
        defer if (open_folder) |c| self.gpa.free(c);

        const Row = struct { label: []const u8, path: []const u8, kind: enum { place, current, choose } };
        var rows: [8]Row = undefined;
        var n: usize = 0;
        for (state.places) |p| {
            if (n == 5) break;
            rows[n] = .{ .label = p.label, .path = p.path, .kind = .place };
            n += 1;
        }
        if (open_folder) |c| {
            rows[n] = .{ .label = "The folder open in DiskMosaic", .path = c, .kind = .current };
            n += 1;
        }
        if (file_dialog.supported()) {
            rows[n] = .{ .label = "Another folder", .path = "Pick any folder, on any drive.", .kind = .choose };
            n += 1;
        }
        if (n == 0) self.typo.draw("No folders to suggest. Scan a drive and open a folder to search it.", x, y, text_small, theme.text_dim);

        for (rows[0..n], 0..) |row, i| {
            const ry = y + @as(f32, @floatFromInt(i)) * row_h;
            const r = rl.Rectangle{ .x = x, .y = ry, .width = w, .height = row_h };
            var right = x + w;
            const btn_y = @round(ry + (row_h - btn_h) / 2);
            const pressed = if (row.kind == .choose) self.toolButton(&right, btn_y, .open_folder, "Choose Folder...", "Choose Folder...") else self.toolButton(&right, btn_y, .analyze, "Search", "Search");
            const text_h = self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small);
            const ty = @round(ry + (row_h - text_h) / 2);
            self.typo.draw(printZ(&buf, "{s}", .{row.label}), x, ty, text_body, theme.text);
            self.typo.draw(self.typo.fit(&fit_buf, row.path, right - x - self.s(12), text_small), x, ty + self.typo.pxF(text_body) + self.s(4), text_small, theme.text_dim);
            if (i + 1 < n) rl.drawLine(.{ .x = x, .y = ry + row_h }, .{ .x = x + w, .y = ry + row_h }, 1, theme.border);
            _ = r;
            if (pressed) {
                if (row.kind == .choose) choose = true else picked = row.path;
            }
        }

        self.typo.drawCentered(
            self.typo.fit(&fit_buf, "Files of 64 KB or more are compared by their contents, not their names. Nothing is changed.", footer_right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        if (picked) |path| return self.startDupes(state, path);
        if (choose) {
            var path_buf: [4096]u8 = undefined;
            switch (file_dialog.pickFolder(rl.windowHandle(), "Look for duplicate files in", &path_buf)) {
                .picked => |path| self.startDupes(state, path),
                .cancelled => {},
                .failed => self.notify(.failure, "Couldn't open the folder picker", .{}, "Open the folder in DiskMosaic instead, then search it.", .{}),
            }
        }
    }

    /// Returns true when Cancel is clicked.
    fn drawDupesProgress(self: *App, job: *duplicates.Job, x: f32, top: f32, w: f32, footer_y: f32, footer_right: f32) bool {
        var y = top;
        var buf: [512]u8 = undefined;
        var fit_buf: [512]u8 = undefined;
        self.typo.draw(self.typo.fit(&fit_buf, job.folder, w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(24);

        const dots: usize = @intFromFloat(@mod(rl.time() * 2.5, 4.0));
        const p = &job.progress;
        const found = p.files_found.load(.acquire);
        const listing = job.currentPhase() == .listing;
        const title = if (listing)
            printZ(&buf, "Listing files{s}", .{"..."[0..dots]})
        else
            printZ(&buf, "Comparing files of the same size{s}", .{"..."[0..dots]});
        self.typo.draw(title, x, y, text_subtitle, theme.text);
        y += self.typo.pxF(text_subtitle) + self.s(12);

        const bar_h = self.s(8);
        const total = p.bytes_to_read.load(.acquire);
        const done = p.bytes_read.load(.acquire);
        const fraction: f32 = if (listing or total == 0) 0 else @floatCast(@min(1.0, model.fractionOf(done, total)));
        rl.drawRectangleRounded(.{ .x = x, .y = y, .width = w, .height = bar_h }, 1, 6, theme.bar);
        if (fraction > 0) rl.drawRectangleRounded(.{ .x = x, .y = y, .width = @max(bar_h, w * fraction), .height = bar_h }, 1, 6, theme.accent);
        y += bar_h + self.s(10);
        var a_buf: [32]u8 = undefined;
        var b_buf: [32]u8 = undefined;
        const line = if (listing)
            printZ(&buf, "{d} files of 64 KB or more found", .{found})
        else
            printZ(&buf, "{d} files  ·  {s} read of at most {s}", .{ found, format.bytes(&a_buf, done), format.bytes(&b_buf, total) });
        self.typo.draw(line, x, y, text_small, theme.text_dim);

        var right = footer_right;
        return self.toolButton(&right, footer_y, .close, "Cancel", "Cancel");
    }

    /// The groups of duplicates, with a filter by kind. Returns true when
    /// "Search Again" is clicked.
    fn drawDupesResults(self: *App, state: *DupesState, job: *duplicates.Job, x: f32, top: f32, w: f32, body: rl.Rectangle, footer_y: f32, footer_right: *f32) bool {
        var y = top;
        var buf: [512]u8 = undefined;
        var fit_buf: [512]u8 = undefined;
        const again = self.toolButton(footer_right, footer_y, .rescan, "Search Again", "Search Again");

        if (job.outcome != .found) {
            const message: []const u8 = switch (job.outcome) {
                .cancelled => "The search was cancelled.",
                .unreadable_folder => "The folder couldn't be opened. It may have been moved, or need permission.",
                .out_of_memory => "Out of memory. Try a smaller folder.",
                .found => unreachable,
            };
            self.typo.draw(self.typo.fit(&fit_buf, job.folder, w, text_status), x, y, text_status, theme.text_dim);
            y += self.typo.pxF(text_status) + self.s(14);
            self.typo.draw(self.typo.fit(&fit_buf, message, w, text_body), x, y, text_body, theme.warning_text);
            return again;
        }

        const selected: usize = if (state.filter) |k| @as(usize, @intFromEnum(k)) + 1 else 0;
        const chips = self.drawChips(x, y, w, &kind_filter_labels, selected);
        if (chips.picked) |index| {
            state.filter = if (index == 0) null else @enumFromInt(index - 1);
            state.scroll = 0;
            state.pending = null;
        }
        y += chips.height + self.s(10);

        const groups = job.groups.items;
        var sets: usize = 0;
        var wasted: u64 = 0;
        for (groups) |g| {
            if (state.filter != null and g.kind() != state.filter.?) continue;
            sets += 1;
            wasted += g.wasted();
        }
        var size_buf: [32]u8 = undefined;
        const unreadable = job.progress.unreadable.load(.acquire);
        const summary = if (groups.len == 0)
            printZ(&buf, "No duplicates among {d} files of 64 KB or more in {s}.", .{ job.files_checked, job.folder })
        else if (sets == 0)
            printZ(&buf, "No duplicates of this kind.", .{})
        else
            printZ(&buf, "{d} sets of duplicates. Keeping one copy of each frees {s}.", .{ sets, format.bytes(&size_buf, wasted) });
        self.typo.draw(self.typo.fit(&fit_buf, summary, w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(4);
        const note = if (unreadable > 0)
            printZ(&buf, "{d} files couldn't be read and weren't compared. The oldest copy is listed first.", .{unreadable})
        else
            printZ(&buf, "The oldest copy is listed first. Delete moves a copy to the " ++ shell.bin_name ++ ".", .{});
        self.typo.draw(self.typo.fit(&fit_buf, note, w, text_small), x, y, text_small, theme.text_dim);
        y += self.typo.pxF(text_small) + self.s(12);

        const list = rl.Rectangle{ .x = body.x, .y = y, .width = body.width, .height = body.y + body.height - y };
        rl.drawLine(.{ .x = list.x, .y = list.y }, .{ .x = list.x + list.width, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = list.x, .y = list.y + list.height }, .{ .x = list.x + list.width, .y = list.y + list.height }, 1, theme.border);

        // One row per group, then one per copy.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const row_h = self.s(10) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        var rows: usize = 0;
        for (groups) |g| {
            if (state.filter != null and g.kind() != state.filter.?) continue;
            rows += 1 + g.files.items.len;
        }
        const max_scroll = @max(0, @as(f32, @floatFromInt(rows)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        const Act = enum { show, ask, confirm, keep };
        var action: ?struct { kind: Act, group: usize, file: usize } = null;
        var row: usize = 0;
        for (groups, 0..) |g, gi| {
            if (state.filter != null and g.kind() != state.filter.?) continue;
            const gy = list.y + @as(f32, @floatFromInt(row)) * row_h - state.scroll;
            row += 1 + g.files.items.len;
            if (gy + @as(f32, @floatFromInt(1 + g.files.items.len)) * row_h < list.y) continue;
            if (gy > list.y + list.height) break;

            // The group: name, copies, sizes.
            const gr = rl.Rectangle{ .x = x, .y = gy, .width = w, .height = row_h };
            rl.drawRectangleRec(.{ .x = list.x, .y = gy, .width = list.width, .height = row_h }, theme.panel_alt);
            var each_buf: [32]u8 = undefined;
            const line1 = printZ(&buf, "{s}  ·  {d} copies", .{ g.files.items[0].name(), g.files.items.len });
            const line2 = printZ(&fit_buf, "{s} each", .{format.bytes(&each_buf, g.size)});
            self.drawRowText(gr, x + w, line1, line2, theme.text_dim, format.bytesZ(&size_buf, g.wasted()), theme.accent, "to free", theme.text_dim);

            for (g.files.items, 0..) |file, fi| {
                const fy = gy + @as(f32, @floatFromInt(1 + fi)) * row_h;
                if (fy + row_h < list.y or fy > list.y + list.height) continue;
                const fr = rl.Rectangle{ .x = x + self.s(16), .y = fy, .width = w - self.s(16), .height = row_h };
                var right = fr.x + fr.width;
                const btn_y = @round(fy + (row_h - btn_h) / 2);
                const is_pending = if (state.pending) |p| p.group == gi and p.file == fi else false;
                if (is_pending) {
                    if (self.styledButton(&right, btn_y, "Move to " ++ shell.bin_name, .danger)) action = .{ .kind = .confirm, .group = gi, .file = fi };
                    if (self.button(&right, btn_y, "Keep")) action = .{ .kind = .keep, .group = gi, .file = fi };
                } else {
                    if (self.toolButton(&right, btn_y, .trash, "Delete", "Move to " ++ shell.bin_name)) action = .{ .kind = .ask, .group = gi, .file = fi };
                    if (self.toolButton(&right, btn_y, .open_folder, "Show in Folder", "Show in Folder")) action = .{ .kind = .show, .group = gi, .file = fi };
                }
                var date_buf: [64]u8 = undefined;
                const now = Io.Timestamp.now(self.io, .real).toSeconds();
                const when = if (file.modified > 0) history_mod.describe(&date_buf, file.modified, now, self.utc_offset) else "unknown";
                var path_buf: [600]u8 = undefined;
                const path_z = printZ(&path_buf, "{s}", .{file.path});
                var line_buf: [128]u8 = undefined;
                const changed = printZ(&line_buf, "Changed {s}{s}", .{ when, if (fi == 0) "  ·  oldest" else "" });
                self.drawRowText(fr, right, path_z, changed, theme.text_dim, "", theme.text_dim, "", theme.text_dim);
                if (fi + 1 < g.files.items.len) rl.drawLine(.{ .x = fr.x, .y = fy + row_h }, .{ .x = x + w, .y = fy + row_h }, 1, theme.border);
            }
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            const g = &job.groups.items[a.group];
            const file = g.files.items[a.file];
            switch (a.kind) {
                .show => shell.revealInFolder(self.gpa, file.path) catch self.notify(.failure, "Couldn't show \"{s}\"", .{file.name()}, "It may have been moved or deleted.", .{}),
                .ask => state.pending = .{ .group = a.group, .file = a.file },
                .keep => state.pending = null,
                .confirm => {
                    state.pending = null;
                    const local = Io.Timestamp.now(self.io, .real).toSeconds() + self.utc_offset;
                    switch (shell.moveToRecycleBin(self.gpa, self.io, file.path, rl.windowHandle(), local)) {
                        .recycled => {
                            state.deleted += 1;
                            state.deleted_bytes += file.size;
                            _ = g.files.orderedRemove(a.file);
                            // One copy left is no longer a duplicate.
                            if (g.files.items.len < 2) _ = job.groups.orderedRemove(a.group);
                            self.notify(.success, "Moved \"{s}\" to the " ++ shell.bin_name, .{file.name()}, "{s} freed.", .{format.bytes(&size_buf, file.size)});
                        },
                        .cancelled => {},
                        .unsupported => self.notify(.failure, "Couldn't delete \"{s}\"", .{file.name()}, "There is no " ++ shell.bin_name ++ " here.", .{}),
                        .partial => self.notify(.failure, "Couldn't delete \"{s}\"", .{file.name()}, "It may be open in another app.", .{}),
                        .failed => |code| self.notify(.failure, "Couldn't delete \"{s}\"", .{file.name()}, "{s}", .{shell.describeError(code)}),
                    }
                },
            }
        }
        return again;
    }

    fn openFiles(self: *App) void {
        const active = self.scan orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "List the largest files once it finishes.", .{});
            return;
        }
        if (self.nav.items.len == 0) return;
        const report = largest_mod.find(self.gpa, self.nav.items[0]) catch {
            self.notify(.failure, "Couldn't list the largest files", .{}, "Out of memory.", .{});
            return;
        };
        self.largest_files = .{ .report = report };
    }

    fn closeFiles(self: *App) void {
        if (self.largest_files) |*state| state.report.deinit(self.gpa);
        self.largest_files = null;
    }

    // --- file types -----------------------------------------------------------

    /// One walk gives both this view and Largest Files, so picking a kind
    /// here hands the same report over with that kind chosen.
    fn openTypes(self: *App) void {
        const active = self.scan orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "See file types once it finishes.", .{});
            return;
        }
        if (self.nav.items.len == 0) return;
        self.file_types = largest_mod.find(self.gpa, self.nav.items[0]) catch {
            self.notify(.failure, "Couldn't count file types", .{}, "Out of memory.", .{});
            return;
        };
    }

    fn closeTypes(self: *App) void {
        if (self.file_types) |*report| report.deinit(self.gpa);
        self.file_types = null;
    }

    fn drawTypes(self: *App) void {
        const report = &(self.file_types orelse return);
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const row_h = self.typo.pxF(text_body) + self.typo.pxF(text_small) + self.s(22);

        // The kinds that have files, most space first.
        var order: [file_types.kind_count]file_types.Kind = undefined;
        var shown: usize = 0;
        for (std.enums.values(file_types.Kind)) |kind| {
            if (report.get(kind).count > 0) {
                order[shown] = kind;
                shown += 1;
            }
        }
        const Sort = struct {
            fn bigger(r: *const largest_mod.Report, a: file_types.Kind, b: file_types.Kind) bool {
                return r.get(a).bytes > r.get(b).bytes;
            }
        };
        std.mem.sort(file_types.Kind, order[0..shown], report, Sort.bigger);

        const panel_w = @min(sw - self.s(40), self.s(680));
        const content_h = self.typo.pxF(text_heading) + self.s(10) + self.typo.pxF(text_status) + self.s(14) +
            @as(f32, @floatFromInt(@max(shown, 1))) * row_h + self.s(14) + btn_h;
        const panel_h = @min(sh - self.s(40), content_h + pad * 2);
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
        var buf: [256]u8 = undefined;
        var fit_buf: [256]u8 = undefined;

        self.typo.draw("File Types", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(10);

        const all = report.get(null);
        var total_buf: [32]u8 = undefined;
        const summary = printZ(&buf, "{d} files in {s}, {s} in all.", .{ all.count, self.nav.items[0].name, format.bytes(&total_buf, all.bytes) });
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // One row per kind: a color swatch, name and count, a bar, size and share.
        const tiles = self.tilePalette();
        const biggest: f64 = if (shown == 0) 1 else @floatFromInt(@max(1, report.get(order[0]).bytes));
        const footer_y = panel.y + panel.height - pad - btn_h;
        var picked: ?file_types.Kind = null;
        for (order[0..shown]) |kind| {
            if (y + row_h > footer_y - self.s(8)) break;
            const top = report.get(kind);
            const row = rl.Rectangle{ .x = x - self.s(8), .y = y, .width = content_w + self.s(16), .height = row_h };
            const hovered = hovering(row);
            if (hovered) rl.drawRectangleRounded(row, 0.15, 6, theme.panel_alt);
            if (self.focusable(row, true).pressed or (hovered and clicked())) picked = kind;

            const color = toColor(kindColor(tiles, kind));
            const box = @round(self.typo.pxF(text_body) * 0.9);
            const swatch = rl.Rectangle{ .x = x, .y = @round(y + self.s(10)), .width = box, .height = box };
            rl.drawRectangleRec(swatch, color);
            rl.drawRectangleLines(swatch, 1, theme.border);

            const text_x = x + box + self.s(10);
            var label_buf: [32]u8 = undefined;
            self.typo.draw(printZ(&label_buf, "{s}", .{kind.label()}), text_x, y + self.s(8), text_body, theme.text);
            var count_buf: [48]u8 = undefined;
            const count = printZ(&count_buf, "{d} file{s}", .{ top.count, if (top.count == 1) "" else "s" });
            self.typo.draw(count, text_x, y + self.s(10) + self.typo.pxF(text_body), text_small, theme.text_dim);

            // Size and share on the right, the bar between.
            var size_buf: [32]u8 = undefined;
            const pct: f64 = if (all.bytes == 0) 0 else @as(f64, @floatFromInt(top.bytes)) * 100 / @as(f64, @floatFromInt(all.bytes));
            var right_buf: [64]u8 = undefined;
            const right_text = if (pct > 0 and pct < 1)
                printZ(&right_buf, "{s}  ·  <1%", .{format.bytes(&size_buf, top.bytes)})
            else
                printZ(&right_buf, "{s}  ·  {d:.0}%", .{ format.bytes(&size_buf, top.bytes), pct });
            self.typo.drawCentered(right_text, x + content_w - self.typo.measure(right_text, text_body), y, row_h, text_body, theme.text);
            // The widest this column gets, so every bar ends at the same place.
            const right_w = self.typo.measure("999.9 MB  ·  100%", text_body);

            const bar_x = text_x + self.s(130);
            const bar_room = x + content_w - right_w - self.s(16) - bar_x;
            if (bar_room > self.s(20)) {
                const bar_h = self.s(8);
                const bar_y = @round(y + (row_h - bar_h) / 2);
                rl.drawRectangleRounded(.{ .x = bar_x, .y = bar_y, .width = bar_room, .height = bar_h }, 0.5, 4, theme.bar);
                const frac: f32 = @floatCast(@as(f64, @floatFromInt(top.bytes)) / biggest);
                rl.drawRectangleRounded(.{ .x = bar_x, .y = bar_y, .width = @max(bar_h, bar_room * frac), .height = bar_h }, 0.5, 4, color);
            }
            y += row_h;
        }
        if (shown == 0) self.typo.draw("No files.", x, y, text_body, theme.text_dim);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(
            self.typo.fit(&fit_buf, "Click a kind to list its largest files. The kind comes from the extension.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        if (picked) |kind| {
            // Hand the report to Largest Files, which now owns it.
            self.largest_files = .{ .report = report.*, .filter = kind };
            self.file_types = null;
            return;
        }
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeTypes();
    }

    // --- old files ------------------------------------------------------------

    const OldState = struct {
        report: old_mod.Report,
        /// Index into `old_mod.ages`.
        age: usize = 1,
        scroll: f32 = 0,
    };

    const old_age_labels = blk: {
        var labels: [old_mod.ages.len][:0]const u8 = undefined;
        for (old_mod.ages, 0..) |years, i| {
            labels[i] = std.fmt.comptimePrint("{d} year{s} or more", .{ years, if (years == 1) "" else "s" });
        }
        break :blk labels;
    };

    fn openOld(self: *App) void {
        const active = self.scan orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "List old files once it finishes.", .{});
            return;
        }
        if (self.nav.items.len == 0) return;
        const now = Io.Timestamp.now(self.io, .real).toSeconds();
        const report = old_mod.find(self.gpa, self.nav.items[0], now) catch {
            self.notify(.failure, "Couldn't list old files", .{}, "Out of memory.", .{});
            return;
        };
        self.old_files = .{ .report = report };
    }

    fn closeOld(self: *App) void {
        if (self.old_files) |*state| state.report.deinit(self.gpa);
        self.old_files = null;
    }

    fn drawOld(self: *App) void {
        const state = &(self.old_files orelse return);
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
        var fit_buf: [512]u8 = undefined;
        const btn_h = self.typo.pxF(text_body) + self.s(16);

        self.typo.draw("Old Files", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(10);

        // How long since a file last changed.
        const chips = self.drawChips(x, y, content_w, &old_age_labels, state.age);
        if (chips.picked) |index| {
            state.age = index;
            state.scroll = 0;
        }
        y += chips.height + self.s(10);

        const top = &state.report.by_age[state.age];
        const items = top.items.items;
        const years = old_mod.ages[state.age];
        const plural: []const u8 = if (years == 1) "" else "s";
        var total_buf: [32]u8 = undefined;
        const total = format.bytesZ(&total_buf, top.bytes);
        const summary = if (top.count == 0)
            printZ(&buf, "No file in {s} is that old.", .{self.nav.items[0].name})
        else if (top.count > items.len)
            printZ(&buf, "{d} files not changed in {d} year{s}, {s} in all. The largest {d} are listed.", .{ top.count, years, plural, total, items.len })
        else
            printZ(&buf, "{d} file{s} not changed in {d} year{s}, {s} in all.", .{ top.count, if (top.count == 1) "" else "s", years, plural, total });
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // Footer first, so the list knows how much room it has.
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y }, .{ .x = panel.x + panel.width - 1, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y + list.height }, .{ .x = panel.x + panel.width - 1, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(
            self.typo.fit(&fit_buf, "Age is when a file last changed. Old isn't always unused, so check before deleting.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        // Scrollable rows.
        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        const max_scroll = @max(0, @as(f32, @floatFromInt(items.len)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const biggest: f32 = if (items.len == 0) 1 else @floatFromInt(@max(1, items[0].size));
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var action: ?struct { kind: RowAction, node: *Node } = null;
        var i: usize = @intFromFloat(@floor(state.scroll / row_h));
        while (i < items.len) : (i += 1) {
            const ry = list.y + @as(f32, @floatFromInt(i)) * row_h - state.scroll;
            if (ry > list.y + list.height) break;
            const row = rl.Rectangle{ .x = x, .y = ry, .width = content_w, .height = row_h };
            if (self.drawFileRow(items[i], biggest, row)) |kind| action = .{ .kind = kind, .node = items[i] };
            if (i + 1 < items.len) rl.drawLine(.{ .x = x, .y = ry + row_h }, .{ .x = x + content_w, .y = ry + row_h }, 1, theme.border);
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            switch (a.kind) {
                .show => {
                    self.showNode(a.node);
                    self.closeOld();
                },
                .open => self.runOpen(.{ .node = a.node, .size = a.node.size }),
                // The list holds files from the scan, which a delete
                // changes, so close it first.
                .delete => {
                    self.closeOld();
                    self.askDelete(.{ .node = a.node, .size = a.node.size });
                },
                .move, .move_back => {},
            }
            return;
        }

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeOld();
    }

    // --- find by name --------------------------------------------------------

    const FindState = struct {
        result: search_mod.Result = .{},
        /// The text `result` is for.
        searched: TextField = .{},
        /// When the text was last changed; the search runs a moment after
        /// typing stops, so each key doesn't walk the whole drive.
        last_edit: f64 = 0,
        scroll: f32 = 0,
    };

    /// Wait this long after the last key before searching.
    const find_delay_seconds = 0.25;

    fn openFind(self: *App) void {
        const active = self.scan orelse return;
        if (active.isScanning()) {
            self.notify(.info, "A scan is still running", .{}, "Search once it finishes.", .{});
            return;
        }
        if (self.nav.items.len == 0) return;
        self.find = .{};
        self.runFind();
    }

    fn runFind(self: *App) void {
        const state = &(self.find orelse return);
        state.result.deinit(self.gpa);
        state.result = .{};
        state.scroll = 0;
        state.searched.set(self.find_query.slice());
        if (self.nav.items.len == 0) return;
        state.result = search_mod.find(self.gpa, self.nav.items[0], self.find_query.slice()) catch {
            self.notify(.failure, "Couldn't search", .{}, "Out of memory.", .{});
            return;
        };
    }

    fn closeFind(self: *App) void {
        if (self.find) |*state| state.result.deinit(self.gpa);
        self.find = null;
    }

    fn drawFind(self: *App) void {
        const state = &(self.find orelse return);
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
        var fit_buf: [512]u8 = undefined;
        const btn_h = self.typo.pxF(text_body) + self.s(16);

        self.typo.draw("Find by Name", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(10);

        // The search box. It always has the keyboard while Find is open.
        const now = rl.time();
        const enter = input_enabled and (rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter));
        if (input_enabled and self.find_query.takeKeys(self.find_query.buf.len)) state.last_edit = now;
        const pending = !std.mem.eql(u8, self.find_query.slice(), state.searched.slice());
        if (pending and (enter or now - state.last_edit >= find_delay_seconds)) self.runFind();

        const box = rl.Rectangle{ .x = x, .y = y, .width = content_w, .height = btn_h };
        rl.drawRectangleRounded(box, 0.2, 6, theme.bg);
        rl.drawRectangleLines(box, 2, theme.accent);
        const text_x = box.x + self.s(10);
        const text_room = box.width - self.s(24);
        const shown = self.typo.fit(&fit_buf, self.find_query.slice(), text_room, text_body);
        if (self.find_query.len == 0) {
            self.typo.drawCentered("Part of a name, or a pattern like *.iso", text_x, box.y, box.height, text_body, theme.text_dim);
        } else {
            self.typo.drawCentered(shown, text_x, box.y, box.height, text_body, theme.text);
        }
        self.drawCaret(&self.find_query, shown, text_x, box);
        y += btn_h + self.s(10);

        const items = state.result.items.items;
        var total_buf: [32]u8 = undefined;
        const total = format.bytesZ(&total_buf, state.result.bytes);
        const summary = if (state.searched.len == 0)
            printZ(&buf, "Searches all of {s}. Use * for any characters and ? for one: IMG_????.jpg", .{self.nav.items[0].name})
        else if (state.result.count == 0)
            printZ(&buf, "Nothing in {s} has a name like that.", .{self.nav.items[0].name})
        else if (state.result.count > items.len)
            printZ(&buf, "{d} matches, {s} in all. The largest {d} are listed.", .{ state.result.count, total, items.len })
        else
            printZ(&buf, "{d} {s}, {s} in all.", .{ state.result.count, if (state.result.count == 1) "match" else "matches", total });
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // Footer first, so the list knows how much room it has.
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y }, .{ .x = panel.x + panel.width - 1, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y + list.height }, .{ .x = panel.x + panel.width - 1, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(
            self.typo.fit(&fit_buf, "Case is ignored. A folder that matches isn't searched inside.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        // Scrollable rows.
        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        const max_scroll = @max(0, @as(f32, @floatFromInt(items.len)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const biggest: f32 = if (items.len == 0) 1 else @floatFromInt(@max(1, items[0].size));
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var action: ?struct { kind: RowAction, node: *Node } = null;
        var i: usize = @intFromFloat(@floor(state.scroll / row_h));
        while (i < items.len) : (i += 1) {
            const ry = list.y + @as(f32, @floatFromInt(i)) * row_h - state.scroll;
            if (ry > list.y + list.height) break;
            const row = rl.Rectangle{ .x = x, .y = ry, .width = content_w, .height = row_h };
            if (self.drawFileRow(items[i], biggest, row)) |kind| action = .{ .kind = kind, .node = items[i] };
            if (i + 1 < items.len) rl.drawLine(.{ .x = x, .y = ry + row_h }, .{ .x = x + content_w, .y = ry + row_h }, 1, theme.border);
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            switch (a.kind) {
                .show => {
                    self.showNode(a.node);
                    self.closeFind();
                },
                .open => self.runOpen(.{ .node = a.node, .size = a.node.size }),
                // The list holds items from the scan, which a delete
                // changes, so close it first.
                .delete => {
                    self.closeFind();
                    self.askDelete(.{ .node = a.node, .size = a.node.size });
                },
                .move, .move_back => {},
            }
            return;
        }

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeFind();
    }

    fn drawFiles(self: *App) void {
        const state = &(self.largest_files orelse return);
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
        var fit_buf: [512]u8 = undefined;
        const btn_h = self.typo.pxF(text_body) + self.s(16);

        self.typo.draw("Largest Files", x, y, text_heading, theme.text);
        y += self.typo.pxF(text_heading) + self.s(10);

        // Which kind of file to list.
        const selected: usize = if (state.filter) |k| @as(usize, @intFromEnum(k)) + 1 else 0;
        const chips = self.drawChips(x, y, content_w, &kind_filter_labels, selected);
        if (chips.picked) |index| {
            state.filter = if (index == 0) null else @enumFromInt(index - 1);
            state.scroll = 0;
        }
        y += chips.height + self.s(10);

        const top = state.report.get(state.filter);
        const items = top.items.items;
        var total_buf: [32]u8 = undefined;
        const total = format.bytesZ(&total_buf, top.bytes);
        const what: []const u8 = if (state.filter) |k| k.label() else "All";
        const summary = if (top.count == 0)
            printZ(&buf, "No files of this kind in {s}.", .{self.nav.items[0].name})
        else if (top.count > items.len)
            printZ(&buf, "{s}: {d} files, {s} in all. The largest {d} are listed.", .{ what, top.count, total, items.len })
        else
            printZ(&buf, "{s}: {d} files, {s} in all.", .{ what, top.count, total });
        self.typo.draw(self.typo.fit(&fit_buf, summary, content_w, text_status), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + self.s(14);

        // Footer first, so the list knows how much room it has.
        const footer_y = panel.y + panel.height - pad - btn_h;
        const list = rl.Rectangle{ .x = panel.x + 1, .y = y, .width = panel.width - 2, .height = footer_y - self.s(12) - y };
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y }, .{ .x = panel.x + panel.width - 1, .y = list.y }, 1, theme.border);
        rl.drawLine(.{ .x = panel.x + 1, .y = list.y + list.height }, .{ .x = panel.x + panel.width - 1, .y = list.y + list.height }, 1, theme.border);

        var right = panel.x + panel.width - pad;
        const close = self.toolButton(&right, footer_y, .close, "Close", "Close");
        self.typo.drawCentered(
            self.typo.fit(&fit_buf, "The kind of a file comes from its extension.", right - x - self.s(10), text_small),
            x,
            footer_y,
            btn_h,
            text_small,
            theme.text_dim,
        );

        // Scrollable rows.
        const row_h = self.s(12) * 2 + @max(btn_h, self.typo.pxF(text_body) + self.s(4) + self.typo.pxF(text_small));
        const max_scroll = @max(0, @as(f32, @floatFromInt(items.len)) * row_h - list.height);
        if (hovering(list)) state.scroll -= wheel() * self.s(60);
        keyScroll(&state.scroll, list.height);
        state.scroll = std.math.clamp(state.scroll, 0, max_scroll);

        const biggest: f32 = if (items.len == 0) 1 else @floatFromInt(@max(1, items[0].size));
        const saved_input = input_enabled;
        input_enabled = saved_input and rl.pointInRect(rl.mousePosition(), list);
        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y + 1), @intFromFloat(list.width), @intFromFloat(@max(0, list.height - 1)));
        var action: ?struct { kind: RowAction, node: *Node } = null;
        var i: usize = @intFromFloat(@floor(state.scroll / row_h));
        while (i < items.len) : (i += 1) {
            const ry = list.y + @as(f32, @floatFromInt(i)) * row_h - state.scroll;
            if (ry > list.y + list.height) break;
            const row = rl.Rectangle{ .x = x, .y = ry, .width = content_w, .height = row_h };
            if (self.drawFileRow(items[i], biggest, row)) |kind| action = .{ .kind = kind, .node = items[i] };
            if (i + 1 < items.len) rl.drawLine(.{ .x = x, .y = ry + row_h }, .{ .x = x + content_w, .y = ry + row_h }, 1, theme.border);
        }
        rl.endScissor();
        input_enabled = saved_input;

        if (action) |a| {
            switch (a.kind) {
                .show => {
                    self.showNode(a.node);
                    self.closeFiles();
                },
                .open => self.runOpen(.{ .node = a.node, .size = a.node.size }),
                // The list holds files from the scan, which a delete
                // changes, so close it first.
                .delete => {
                    self.closeFiles();
                    self.askDelete(.{ .node = a.node, .size = a.node.size });
                },
                // Files rows have no Move button; folders move.
                .move, .move_back => {},
            }
            return;
        }

        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        if (close or escape or clicked_outside) self.closeFiles();
    }

    /// One file: its name, folder and date, size and kind, and buttons.
    fn drawFileRow(self: *App, node: *Node, biggest: f32, row: rl.Rectangle) ?RowAction {
        self.drawSizeBar(row, node.size, biggest);

        const btn_h = self.typo.pxF(text_body) + self.s(16);
        var right = row.x + row.width;
        const btn_y = @round(row.y + (row.height - btn_h) / 2);
        var result: ?RowAction = null;
        if (self.toolButton(&right, btn_y, .trash, "Delete", "Move to " ++ shell.bin_name)) result = .delete;
        if (self.toolButton(&right, btn_y, .open_folder, "Show in Folder", "Show in Folder")) result = .open;
        if (self.toolButton(&right, btn_y, .show, "Show", "Show in DiskMosaic")) result = .show;

        var name_buf: [512]u8 = undefined;
        var detail_buf: [512]u8 = undefined;
        var date_buf: [64]u8 = undefined;
        var size_buf: [32]u8 = undefined;
        const folder = if (node.parent) |p| scanner.buildPathAlloc(self.gpa, p) catch null else null;
        defer if (folder) |f| self.gpa.free(f);
        const name = printZ(&name_buf, "{s}", .{node.name});
        // Shorten the folder, not the date, when the line is too long.
        var date_line_buf: [96]u8 = undefined;
        const date_line: [:0]const u8 = if (node.modified > 0) blk: {
            const now = Io.Timestamp.now(self.io, .real).toSeconds();
            break :blk printZ(&date_line_buf, "  ·  Changed {s}", .{history_mod.describe(&date_buf, node.modified, now, self.utc_offset)});
        } else "";
        var folder_buf: [512]u8 = undefined;
        var folder_fit_buf: [512]u8 = undefined;
        const text_w = right - self.s(4) - self.s(110) - self.s(12) - row.x;
        const folder_room = text_w - self.typo.measure(date_line, text_small);
        const folder_text = self.typo.fit(&folder_fit_buf, printZ(&folder_buf, "{s}", .{folder orelse ""}), folder_room, text_small);
        const detail = printZ(&detail_buf, "{s}{s}", .{ folder_text, date_line });
        const kind: [:0]const u8 = if (node.is_dir) "Folder" else kind_filter_labels[@as(usize, @intFromEnum(file_types.kindOf(node.name))) + 1];
        self.drawRowText(row, right, name, detail, theme.text_dim, format.bytesZ(&size_buf, node.size), theme.accent, kind, theme.text_dim);
        return result;
    }

    /// Buttons sized to their labels, wrapping onto more lines as needed.
    /// Returns the clicked one and the height used.
    fn drawChips(self: *App, x: f32, y: f32, w: f32, labels: []const [:0]const u8, selected: usize) struct { picked: ?usize, height: f32 } {
        const h = self.typo.pxF(text_small) + self.s(12);
        const gap = self.s(6);
        const chip_pad = self.s(10);
        var cx = x;
        var cy = y;
        var picked: ?usize = null;
        for (labels, 0..) |label, i| {
            const cw = self.typo.measure(label, text_small) + chip_pad * 2;
            if (cx > x and cx + cw > x + w) {
                cx = x;
                cy += h + gap;
            }
            const r = rl.Rectangle{ .x = cx, .y = cy, .width = cw, .height = h };
            const is_selected = i == selected;
            const hovered = hovering(r);
            rl.drawRectangleRounded(r, 0.25, 6, if (is_selected) theme.accent else if (hovered) theme.panel_alt else theme.bar);
            if (!is_selected) rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);
            self.typo.drawCentered(label, cx + chip_pad, cy, h, text_small, if (is_selected) theme.on_accent else theme.text);
            if ((self.focusable(r, true).pressed or (hovered and clicked())) and !is_selected) picked = i;
            cx += cw + gap;
        }
        return .{ .picked = picked, .height = cy + h - y };
    }

    /// Start a Windows cleanup tool for a suggestion.
    fn runTool(self: *App, tool: advice.Action) void {
        switch (tool) {
            .disk_cleanup => self.launchTool("cleanmgr.exe", "Disk Cleanup"),
            .storage_settings => self.launchTool("ms-settings:storagesense", "Storage settings"),
            .performance_options => self.launchTool("SystemPropertiesPerformance.exe", "Performance Options"),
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

    const CardAction = enum { copy_command, run_command, open, show, tool };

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
        if (f.rule.command != null and shell.terminal_supported and self.toolButton(&right, cy, .terminal, "Run in Terminal", "Run the command in a Command Prompt window")) result = .run_command;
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
        // A file is picked in its folder's list, and its tile outlined.
        self.list_selected = node;
        self.list_reveal = true;
        // Tools open from the drive list too.
        self.mode = .browsing;
    }

    // --- settings dialog -----------------------------------------------------

    fn drawSettings(self: *App) void {
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const label_gap = self.s(8);
        const seg_h = self.typo.pxF(text_body) + self.s(16);
        const preview_h = self.typo.pxF(text_body) + self.s(20);
        const tab_h = self.typo.pxF(text_body) + self.s(14);
        const label_h = self.typo.pxF(text_status) + label_gap;

        // Every tab gets the height of the tallest, General, so the panel
        // doesn't jump when switching. In a short window the gaps shrink so
        // the Close button stays on screen.
        const panel_w = @min(sw - self.s(40), self.s(560));
        const section_gaps = 6;
        const fixed_h = pad * 2 + self.typo.pxF(text_heading) + self.s(12) + tab_h +
            (label_h + seg_h) * 4 + label_h + preview_h + seg_h;
        const section_gap = @max(self.s(6), @min(self.s(18), (sh - self.s(20) - fixed_h) / section_gaps));
        const panel_h = fixed_h + section_gap * section_gaps;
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
        y += self.typo.pxF(text_heading) + self.s(12);
        if (self.drawTabs(x, y, content_w, tab_h, &settings_tab_labels, @intFromEnum(self.settings_tab))) |index| {
            self.settings_tab = @enumFromInt(index);
        }
        y += tab_h + section_gap;

        const footer_y = panel.y + panel.height - pad - seg_h;
        const body = rl.Rectangle{ .x = x, .y = y, .width = content_w, .height = footer_y - section_gap - y };
        switch (self.settings_tab) {
            .general => self.drawGeneralSettings(body, seg_h, preview_h, label_gap, section_gap),
            .visualization => self.drawVisualizationSettings(body, label_gap),
            .theme => self.drawThemeSettings(body, seg_h, label_gap, section_gap),
        }

        if (!self.typo.usingTtf()) {
            self.typo.draw("Font file not found - using the built-in font", x, footer_y + (seg_h - self.typo.pxF(text_small)) / 2, text_small, theme.text_dim);
        }

        // Close (bottom right). Escape or a click outside also closes.
        var right = panel.x + panel.width - pad;
        const done = self.toolButton(&right, footer_y, .close, "Close", "Close");
        const clicked_outside = clicked() and !rl.pointInRect(rl.mousePosition(), panel);
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (done or clicked_outside or escape) self.settings_open = false;
    }

    /// A row of tabs with a line under it; the selected one is underlined
    /// in the accent color. Returns the index clicked.
    fn drawTabs(self: *App, x: f32, y: f32, w: f32, h: f32, labels: []const [:0]const u8, selected: usize) ?usize {
        rl.drawLine(.{ .x = x, .y = y + h }, .{ .x = x + w, .y = y + h }, 1, theme.border);
        var result: ?usize = null;
        var tx = x;
        for (labels, 0..) |label, i| {
            const tw = self.typo.measure(label, text_body) + self.s(28);
            const r = rl.Rectangle{ .x = tx, .y = y, .width = tw, .height = h };
            const is_selected = i == selected;
            const hovered = hovering(r);
            if (hovered and !is_selected) rl.drawRectangleRounded(r, 0.2, 4, theme.panel_alt);
            self.typo.drawCentered(label, tx + self.s(14), y, h, text_body, if (is_selected or hovered) theme.text else theme.text_dim);
            if (is_selected) rl.drawRectangleRec(.{ .x = tx + self.s(4), .y = y + h - self.s(3), .width = tw - self.s(8), .height = self.s(3) }, theme.accent);
            if (self.focusable(r, true).pressed or (hovered and clicked())) result = i;
            tx += tw;
        }
        return result;
    }

    /// Font, text size, the size filter, the button type, and a preview.
    fn drawGeneralSettings(self: *App, body: rl.Rectangle, seg_h: f32, preview_h: f32, label_gap: f32, section_gap: f32) void {
        const x = body.x;
        const content_w = body.width;
        var y = body.y;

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

        // Live preview of the current font and size.
        self.typo.draw("Preview", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const preview_box = rl.Rectangle{ .x = x, .y = y, .width = content_w, .height = preview_h };
        rl.drawRectangleRec(preview_box, theme.bg);
        rl.drawRectangleLines(preview_box, 1, theme.border);
        var preview_buf: [256]u8 = undefined;
        const preview = self.typo.fit(&preview_buf, preview_text, content_w - self.s(20), text_body);
        self.typo.drawCentered(preview, x + self.s(10), y, preview_h, text_body, theme.text);
    }

    /// The three ways to draw the map, each as a small picture to click.
    fn drawVisualizationSettings(self: *App, body: rl.Rectangle, label_gap: f32) void {
        const x = body.x;
        var y = body.y;
        self.typo.draw("Visualization", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;

        const gap = self.s(12);
        const card_w = (body.width - gap * 2) / 3;
        const name_h = self.typo.pxF(text_body) + self.s(16);
        const picture_h = @round(@min(self.s(130), card_w * 0.7));
        const card_h = picture_h + name_h;
        const tiles = self.palettes.resolve(self.settings.tiles.slice(), self.today);

        const shapes = [_]ShapeChoice{ .squares, .circles, .spheres };
        var hovered_shape: ?ShapeChoice = null;
        for (shapes, 0..) |shape, i| {
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (card_w + gap), .y = y, .width = card_w, .height = card_h };
            const is_selected = shape == self.settings.shape;
            const hovered = hovering(r);
            if (hovered) hovered_shape = shape;
            rl.drawRectangleRounded(r, 0.06, 6, if (hovered) theme.panel_alt else theme.bar);
            const inner = self.s(10);
            const picture = rl.Rectangle{ .x = r.x + inner, .y = r.y + inner, .width = r.width - inner * 2, .height = picture_h - inner };
            rl.drawRectangleRec(picture, theme.bg);
            self.drawShapeSample(picture, shape, tiles);
            const label = shape.label();
            const lw = self.typo.measure(label, text_body);
            self.typo.drawCentered(label, @round(r.x + (r.width - lw) / 2), r.y + picture_h, name_h, text_body, if (is_selected) theme.text else theme.text_dim);
            rl.drawRectangleLines(r, if (is_selected) 2 else 1, if (is_selected or hovered) theme.accent else theme.border);
            if ((self.focusable(r, true).pressed or (hovered and clicked())) and !is_selected) {
                var next = self.settings;
                next.shape = shape;
                self.applySettings(next);
            }
        }
        y += card_h + self.s(14);

        const described = hovered_shape orelse self.settings.shape;
        const text: []const u8 = switch (described) {
            .squares => "Squares: rectangles fill the whole map, so sizes are the easiest to compare.",
            .circles => "Circles: each item is a circle sized by its space, with gaps between them, so single items stand out.",
            .spheres => "Spheres: the circles, shaded like balls for a sense of depth.",
        };
        _ = self.drawWrapped(text, x, y, body.width, text_status, theme.text_dim);
    }

    /// A small fixed picture of a map drawn as `shape`, in the tile colors.
    fn drawShapeSample(self: *App, area: rl.Rectangle, shape: ShapeChoice, tiles: *const palette_mod.Palette) void {
        _ = self;
        const colors = tiles.colors();
        const color = struct {
            fn at(list: []const palette_mod.Rgb, i: usize) rl.Color {
                return if (list.len == 0) theme.accent else toColor(list[i % list.len]);
            }
        }.at;
        // Keep the picture's shape whatever the card's width.
        const h = area.height - 8;
        const w = @min(area.width - 8, h * 1.6);
        const ox = area.x + (area.width - w) / 2;
        const oy = area.y + 4;
        switch (shape) {
            .squares => {
                const rects = [_][4]f32{
                    .{ 0, 0, 0.56, 1 },
                    .{ 0.56, 0, 0.44, 0.58 },
                    .{ 0.56, 0.58, 0.26, 0.42 },
                    .{ 0.82, 0.58, 0.18, 0.24 },
                    .{ 0.82, 0.82, 0.18, 0.18 },
                };
                for (rects, 0..) |q, i| {
                    const r = rl.Rectangle{ .x = ox + q[0] * w, .y = oy + q[1] * h, .width = q[2] * w, .height = q[3] * h };
                    rl.drawRectangleRec(r, color(colors, i));
                    rl.drawRectangleLines(r, 1, theme.bg);
                }
            },
            .circles, .spheres => {
                // x and y as fractions of the box; the radius of its height.
                const circles = [_][3]f32{
                    .{ 0.29, 0.50, 0.46 },
                    .{ 0.72, 0.30, 0.28 },
                    .{ 0.69, 0.78, 0.20 },
                    .{ 0.91, 0.66, 0.12 },
                    .{ 0.93, 0.89, 0.07 },
                };
                for (circles, 0..) |c, i| {
                    const center = rl.Vector2{ .x = ox + c[0] * w, .y = oy + c[1] * h };
                    const radius = c[2] * h;
                    if (shape == .spheres and !tiles.high_contrast)
                        drawSphere(center, radius, color(colors, i))
                    else
                        rl.drawCircle(center, radius, color(colors, i));
                }
            },
        }
    }

    /// The app theme, the tile palette, and what decides a tile's color.
    fn drawThemeSettings(self: *App, body: rl.Rectangle, seg_h: f32, label_gap: f32, section_gap: f32) void {
        const x = body.x;
        const content_w = body.width;
        var y = body.y;

        // Colors.
        const theme_label = if (self.windowsContrast() != null) "Theme: following Windows' contrast theme" else "Theme";
        self.typo.draw(theme_label, x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const theme_labels = [_][:0]const u8{ ThemeChoice.dark.label(), ThemeChoice.light.label(), ThemeChoice.system.label() };
        const theme_icons = [_]Icon{ .moon, .sun, .system_theme };
        if (self.segmentedIcons(x, y, content_w, seg_h, &theme_labels, &theme_icons, @intFromEnum(self.settings.theme))) |index| {
            var next = self.settings;
            next.theme = @enumFromInt(index);
            self.applySettings(next);
        }
        y += seg_h + section_gap;

        // Tile colors: one swatch per palette, named in the heading, and a
        // link to the editor at the right.
        const swatches_y = y + self.typo.pxF(text_status) + label_gap;
        const swatches = self.paletteSwatches(x, swatches_y, content_w, seg_h, self.settings.tiles.slice());
        const shown = if (swatches.hovered) |i| swatchKey(i) else self.settings.tiles.slice();
        const edit_label = "Edit palettes...";
        const edit_icon_size = @round(self.typo.pxF(text_status) + self.s(2));
        const edit_text_w = if (self.settings.buttons.showsText()) self.typo.measure(edit_label, text_status) else 0;
        const edit_icon_w = if (self.settings.buttons.showsIcon()) edit_icon_size + (if (edit_text_w > 0) self.s(6) else 0) else 0;
        const edit_w = edit_icon_w + edit_text_w;
        var heading_buf: [96]u8 = undefined;
        var name_buf: [64]u8 = undefined;
        var fit_buf: [128]u8 = undefined;
        const heading_text = if (self.windowsContrast() != null and swatches.hovered == null)
            "Tile colors: High contrast, for Windows' contrast theme"
        else
            std.fmt.bufPrint(&heading_buf, "Tile colors: {s}", .{self.palettes.displayName(&name_buf, shown, self.today)}) catch "Tile colors";
        const heading = self.typo.fit(&fit_buf, heading_text, content_w - edit_w - self.s(16), text_status);
        self.typo.draw(heading, x, y, text_status, theme.text_dim);
        if (swatches.clicked) |index| {
            var next = self.settings;
            next.tiles = settings_mod.TileKey.init(swatchKey(index)).?;
            self.applySettings(next);
        }
        const edit_x = x + content_w - edit_w;
        const edit_rect = rl.Rectangle{ .x = edit_x - self.s(4), .y = y - self.s(2), .width = edit_w + self.s(8), .height = self.typo.pxF(text_status) + self.s(4) };
        const edit_hovered = hovering(edit_rect);
        if (self.focusable(edit_rect, true).pressed) self.openPaletteEditor();
        const edit_color = if (edit_hovered) theme.text else theme.accent;
        if (edit_icon_w > 0) self.drawIcon(.edit, edit_x, @round(y + (self.typo.pxF(text_status) - edit_icon_size) / 2), edit_icon_size, edit_color);
        if (edit_text_w > 0) self.typo.draw(edit_label, edit_x + edit_icon_w, y, text_status, edit_color);
        if (edit_hovered and edit_text_w == 0) self.button_tip = .{ .text = "Edit palettes", .anchor = edit_rect };
        if (edit_hovered) {
            const underline_y = @round(y + self.typo.pxF(text_status) + self.s(1));
            if (edit_text_w > 0) rl.drawLine(.{ .x = edit_x + edit_icon_w, .y = underline_y }, .{ .x = edit_x + edit_w, .y = underline_y }, 1, theme.text);
            if (clicked()) self.openPaletteEditor();
        }
        y = swatches_y + seg_h + section_gap;

        // Color tiles by name or by file type.
        self.typo.draw("Color tiles by", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const color_by_labels = [_][:0]const u8{ ColorByChoice.name.label(), ColorByChoice.type.label() };
        if (self.segmented(x, y, content_w, seg_h, &color_by_labels, @intFromEnum(self.settings.color_by))) |index| {
            var next = self.settings;
            next.color_by = @enumFromInt(index);
            self.applySettings(next);
        }
    }

    // --- palette editor --------------------------------------------------------

    fn openPaletteEditor(self: *App) void {
        const in_use = self.palettes.resolve(self.settings.tiles.slice(), self.today);
        const index = (@intFromPtr(in_use) - @intFromPtr(&self.palettes.items[0])) / @sizeOf(palette_mod.Palette);
        self.editor = .{};
        self.selectPalette(index);
    }

    fn closePaletteEditor(self: *App) void {
        if (self.editor == null) return;
        const ed = &self.editor.?;
        self.commitName(ed);
        if (ed.import) |queue| self.gpa.destroy(queue);
        if (ed.dirty) self.savePalettes();
        self.editor = null;
    }

    fn editedPalette(self: *App, ed: *const PaletteEditor) *palette_mod.Palette {
        return &self.palettes.items[ed.selected];
    }

    fn selectPalette(self: *App, index: usize) void {
        if (self.editor == null) return;
        const ed = &self.editor.?;
        self.commitName(ed);
        ed.selected = @min(index, self.palettes.len - 1);
        ed.rule = 0;
        ed.focus = .none;
        ed.name.set(self.editedPalette(ed).name());
        self.selectColor(ed, 0);
    }

    fn selectColor(self: *App, ed: *PaletteEditor, index: usize) void {
        const p = self.editedPalette(ed);
        ed.color = @min(index, p.color_count - 1);
        const c = p.colors()[ed.color];
        ed.hsv = palette_mod.toHsv(c);
        if (ed.focus == .hex) ed.focus = .none;
        setHexText(&ed.hex, c);
    }

    fn setHexText(field: *TextField, c: palette_mod.Rgb) void {
        var buf: [8]u8 = undefined;
        field.set(std.fmt.bufPrint(&buf, "#{X:0>2}{X:0>2}{X:0>2}", .{ c.r, c.g, c.b }) catch "#000000");
    }

    /// Change the edited swatch. `from_hsv` keeps the picker's hue as is.
    fn setEditedColor(self: *App, ed: *PaletteEditor, c: palette_mod.Rgb, from_hsv: bool) void {
        const p = self.editedPalette(ed);
        p.color_buf[ed.color] = c;
        if (!from_hsv) ed.hsv = palette_mod.toHsv(c);
        if (ed.focus != .hex) setHexText(&ed.hex, c);
        ed.dirty = true;
    }

    /// The name box's text, if it is a usable new name.
    fn nameIsValid(self: *const App, ed: *const PaletteEditor) bool {
        const text = std.mem.trim(u8, ed.name.slice(), " ");
        return text.len > 0 and !self.palettes.nameTaken(text, ed.selected);
    }

    /// Apply the name box to the palette, or put the old name back if the
    /// new one is empty or taken. Keeps Settings pointing at a renamed
    /// palette.
    fn commitName(self: *App, ed: *PaletteEditor) void {
        if (ed.focus == .name) ed.focus = .none;
        const p = self.editedPalette(ed);
        if (p.builtin != null or std.mem.eql(u8, ed.name.slice(), p.name())) return;
        if (!self.nameIsValid(ed)) {
            ed.name.set(p.name());
            return;
        }
        var old_buf: [palette_mod.max_name_len + 8]u8 = undefined;
        const old_key = palette_mod.Library.keyOf(p, &old_buf);
        const was_in_use = std.mem.eql(u8, old_key, self.settings.tiles.slice());
        p.setName(ed.name.slice());
        ed.name.set(p.name());
        ed.dirty = true;
        if (was_in_use) self.usePalette(ed.selected);
    }

    fn usePalette(self: *App, index: usize) void {
        var key_buf: [palette_mod.max_name_len + 8]u8 = undefined;
        const key = palette_mod.Library.keyOf(&self.palettes.items[index], &key_buf);
        var next = self.settings;
        next.tiles = settings_mod.TileKey.init(key) orelse return;
        self.applySettings(next);
    }

    fn isInUse(self: *const App, index: usize) bool {
        var key_buf: [palette_mod.max_name_len + 8]u8 = undefined;
        return std.mem.eql(u8, palette_mod.Library.keyOf(&self.palettes.items[index], &key_buf), self.settings.tiles.slice());
    }

    /// A small button at a fixed place. Returns true when clicked.
    fn boxButton(self: *App, r: rl.Rectangle, label: [*:0]const u8, enabled: bool) bool {
        const hovered = enabled and hovering(r);
        rl.drawRectangleRounded(r, 0.25, 6, if (hovered) theme.panel_alt else theme.bar);
        rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);
        const tw = self.typo.measure(label, text_status);
        self.typo.drawCentered(label, r.x + (r.width - tw) / 2, r.y, r.height, text_status, if (enabled) theme.text else rl.fade(theme.text_dim, 0.6));
        return (hovered and clicked()) or self.focusable(r, enabled).pressed;
    }

    /// `boxButton` with an icon, the label, or both, as chosen in Settings.
    /// With the icon alone, the label pops up while the mouse is on it.
    fn iconBoxButton(self: *App, r: rl.Rectangle, icon: Icon, label: [*:0]const u8, enabled: bool) bool {
        const choice = self.settings.buttons;
        const hovered = enabled and hovering(r);
        rl.drawRectangleRounded(r, 0.25, 6, if (hovered) theme.panel_alt else theme.bar);
        rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);
        const color = if (enabled) theme.text else rl.fade(theme.text_dim, 0.6);
        self.drawIconLabel(r, icon, label, text_status, color);
        if (hovering(r) and choice == .icon) self.button_tip = .{ .text = label, .anchor = r };
        return (hovered and clicked()) or self.focusable(r, enabled).pressed;
    }

    /// An icon, `label`, or both (per the Button type setting), centered in `r`.
    fn drawIconLabel(self: *App, r: rl.Rectangle, icon: Icon, label: [*:0]const u8, size: f32, color: rl.Color) void {
        const choice = self.settings.buttons;
        const icon_size = @round(@max(self.typo.pxF(size) + self.s(2), r.height - self.s(12)));
        const gap = self.s(6);
        var w: f32 = 0;
        if (choice.showsIcon()) w += icon_size;
        if (choice.showsText()) w += self.typo.measure(label, size);
        if (choice == .both) w += gap;
        var x = @round(r.x + (r.width - w) / 2);
        if (choice.showsIcon()) {
            self.drawIcon(icon, x, @round(r.y + (r.height - icon_size) / 2), icon_size, color);
            x += icon_size + gap;
        }
        if (choice.showsText()) self.typo.drawCentered(label, x, r.y, r.height, size, color);
    }

    /// "<  value  >". Returns -1 or 1 when an arrow is clicked, else 0.
    fn stepper(self: *App, r: rl.Rectangle, value: [*:0]const u8) i32 {
        rl.drawRectangleRounded(r, 0.25, 6, theme.bar);
        rl.drawRectangleLines(r, 1, theme.border);
        const arrow_w = @min(self.s(24), r.width / 3);
        const left = rl.Rectangle{ .x = r.x, .y = r.y, .width = arrow_w, .height = r.height };
        const right = rl.Rectangle{ .x = r.x + r.width - arrow_w, .y = r.y, .width = arrow_w, .height = r.height };
        var result: i32 = 0;
        for ([_]rl.Rectangle{ left, right }, [_][*:0]const u8{ "<", ">" }, [_]i32{ -1, 1 }) |area, mark, step| {
            const hovered = hovering(area);
            if (hovered) rl.drawRectangleRec(area, theme.panel_alt);
            const mw = self.typo.measure(mark, text_body);
            self.typo.drawCentered(mark, area.x + (area.width - mw) / 2, area.y, area.height, text_body, if (hovered) theme.accent else theme.text_dim);
            if (self.focusable(area, true).pressed or (hovered and clicked())) result = step;
        }
        const vw = self.typo.measure(value, text_status);
        self.typo.drawCentered(value, r.x + (r.width - vw) / 2, r.y, r.height, text_status, theme.text);
        return result;
    }

    /// A text box. Click to type in it; Enter, Esc or a click elsewhere
    /// ends typing. Returns true if the text changed this frame.
    fn textBox(self: *App, ed: *PaletteEditor, r: rl.Rectangle, field: *TextField, which: EditorFocus, max_len: usize, valid: bool) bool {
        const focused = ed.focus == which;
        const hovered = hovering(r);
        rl.drawRectangleRounded(r, 0.2, 6, theme.bg);
        const border = if (!valid) theme.danger else if (focused or hovered) theme.accent else theme.border;
        rl.drawRectangleLines(r, if (focused) 2 else 1, border);

        var changed = false;
        // From the keyboard, Enter or Space starts typing with the text
        // selected, so typing replaces it.
        const key_start = self.focusable(r, true).pressed and !focused;
        if (key_start) {
            ed.focus = which;
            ed.select_all = true;
        } else if (hovered and clicked()) {
            ed.focus = which;
            ed.select_all = false;
            field.anchor = null;
        } else if (focused and clicked() and !ed.focus_set_by_code) {
            ed.focus = .none;
        }
        // A request to select the whole text (after New, or a key that
        // starts typing), so typing replaces it.
        if (ed.focus == which and ed.select_all) {
            field.selectAll();
            ed.select_all = false;
        }
        if (ed.focus == which and input_enabled) {
            changed = field.takeKeys(max_len) or changed;
            if (!key_start and (rl.keyPressed(rl.key_enter) or rl.keyPressed(rl.key_kp_enter) or rl.keyPressed(rl.key_tab))) ed.focus = .none;
        }

        const pad = self.s(8);
        var buf: [96]u8 = undefined;
        const shown = self.typo.fit(&buf, field.slice(), r.width - pad * 2 - self.s(4), text_body);
        self.typo.drawCentered(shown, r.x + pad, r.y, r.height, text_body, theme.text);
        if (ed.focus == which) self.drawCaret(field, shown, r.x + pad, r);
        return changed;
    }

    fn drawPaletteEditor(self: *App) void {
        if (self.editor == null) return;
        const ed = &self.editor.?;
        const sw: f32 = @floatFromInt(rl.screenWidth());
        const sh: f32 = @floatFromInt(rl.screenHeight());
        rl.drawRectangle(0, 0, @intFromFloat(sw), @intFromFloat(sh), theme.overlay);

        const pad = self.s(20);
        const panel_w = @min(sw - self.s(40), self.s(920));
        const panel_h = @min(sh - self.s(20), self.s(780));
        const panel = rl.Rectangle{ .x = @round((sw - panel_w) / 2), .y = @round((sh - panel_h) / 2), .width = panel_w, .height = panel_h };
        rl.drawRectangleRounded(panel, 0.03, 8, theme.panel);
        rl.drawRectangleLines(panel, 1, theme.border);

        // While a question is open, it alone takes input.
        const input_before = input_enabled;
        const modal_open = ed.modal != .none;
        if (modal_open) input_enabled = false;
        defer input_enabled = input_before;

        // Esc ends typing first, then closes the editor.
        const escape = input_enabled and rl.keyPressed(rl.key_escape);
        if (escape and ed.focus != .none) {
            if (ed.focus == .name) self.commitName(ed);
            ed.focus = .none;
        } else if (escape) {
            self.closePaletteEditor();
            return;
        }

        self.typo.draw("Palettes", panel.x + pad, panel.y + pad, text_heading, theme.text);
        const was_naming = ed.focus == .name;

        // Bottom row: Close, and Use Palette.
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const btn_y = panel.y + panel.height - pad - btn_h;
        var right = panel.x + panel.width - pad;
        const done = self.toolButton(&right, btn_y, .close, "Close", "Close");
        if (self.isInUse(ed.selected)) {
            const label = "Tile colors are using this palette";
            const lw = self.typo.measure(label, text_status);
            self.typo.drawCentered(label, right - lw, btn_y, btn_h, text_status, theme.text_dim);
        } else if (self.toolButton(&right, btn_y, .check, "Use Palette", "Use Palette")) {
            self.commitName(ed);
            self.usePalette(ed.selected);
        }

        const top = panel.y + pad + self.typo.pxF(text_heading) + self.s(16);
        const bottom = btn_y - self.s(16);
        const list_w = @min(self.s(240), panel.width * 0.3);
        self.drawPaletteList(ed, .{ .x = panel.x + pad, .y = top, .width = list_w, .height = bottom - top });

        // The selected palette, in two columns: colors, then dates.
        const rx = panel.x + pad + list_w + self.s(20);
        const rw = panel.x + panel.width - pad - rx;
        const col_gap = self.s(20);
        const col_w = (rw - col_gap) / 2;
        self.drawPaletteColors(ed, rx, top, col_w, bottom);
        self.drawPaletteDates(ed, rx + col_w + col_gap, top, col_w, bottom);
        ed.focus_set_by_code = false;

        // A swatch being dragged, on top of everything, under the mouse.
        if (ed.drag == .swatch and ed.drag_moving) {
            const size = self.s(26);
            const m = rl.mousePosition();
            const r = rl.Rectangle{ .x = m.x - size / 2, .y = m.y - size / 2, .width = size, .height = size };
            rl.drawRectangleRec(r, toColor(self.editedPalette(ed).colors()[ed.color]));
            rl.drawRectangleLines(r, 2, theme.text);
        }

        // Leaving the name box (Enter, Tab, or a click elsewhere) saves it.
        if (was_naming and ed.focus != .name) self.commitName(ed);

        const clicked_outside = clicked() and ed.drag == .none and !rl.pointInRect(rl.mousePosition(), panel);
        if (done or clicked_outside) {
            self.closePaletteEditor();
            return;
        }

        if (modal_open) {
            input_enabled = input_before;
            self.drawEditorModal(ed, panel);
        }
    }

    fn drawPaletteList(self: *App, ed: *PaletteEditor, area: rl.Rectangle) void {
        const btn_h = self.typo.pxF(text_status) + self.s(14);
        const gap = self.s(6);
        const list = rl.Rectangle{ .x = area.x, .y = area.y, .width = area.width, .height = area.height - (btn_h + gap) * 2 };
        rl.drawRectangleRec(list, theme.bg);
        rl.drawRectangleLines(list, 1, theme.border);

        const row_h = self.typo.pxF(text_body) + self.s(14);
        const content_h = row_h * @as(f32, @floatFromInt(self.palettes.len));
        if (hovering(list)) ed.list_scroll -= wheel() * row_h * 3;
        ed.list_scroll = std.math.clamp(ed.list_scroll, 0, @max(0, content_h - list.height));

        rl.beginScissor(@intFromFloat(list.x), @intFromFloat(list.y), @intFromFloat(list.width), @intFromFloat(list.height));
        var pick: ?usize = null;
        for (self.palettes.all(), 0..) |*p, i| {
            const y = list.y + @as(f32, @floatFromInt(i)) * row_h - ed.list_scroll;
            if (y + row_h < list.y or y > list.y + list.height) continue;
            const row = rl.Rectangle{ .x = list.x + 1, .y = y, .width = list.width - 2, .height = row_h };
            const hovered = hovering(row) and hovering(list);
            if (i == ed.selected) {
                rl.drawRectangleRec(row, theme.accent);
            } else if (hovered) {
                rl.drawRectangleRec(row, theme.panel_alt);
            }
            if (self.focusable(row, true).pressed or (hovered and clicked())) pick = i;

            // A strip of the palette's colors, then the name.
            const strip_w = self.s(34);
            const strip = rl.Rectangle{ .x = row.x + self.s(8), .y = row.y + self.s(6), .width = strip_w, .height = row_h - self.s(12) };
            const colors = p.colors();
            for (colors, 0..) |c, j| {
                const x0 = @round(strip.x + strip.width * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(colors.len)));
                const x1 = @round(strip.x + strip.width * @as(f32, @floatFromInt(j + 1)) / @as(f32, @floatFromInt(colors.len)));
                rl.drawRectangleRec(.{ .x = x0, .y = strip.y, .width = x1 - x0, .height = strip.height }, toColor(c));
            }
            const text_color = if (i == ed.selected) theme.on_accent else theme.text;
            const note: []const u8 = if (self.palettes.isEdited(i)) "  (changed)" else "";
            var label_buf: [96]u8 = undefined;
            const label = std.fmt.bufPrint(&label_buf, "{s}{s}", .{ p.name(), note }) catch p.name();
            var fit_buf: [128]u8 = undefined;
            const name_x = strip.x + strip_w + self.s(8);
            const shown = self.typo.fit(&fit_buf, label, row.x + row.width - name_x - self.s(6), text_body);
            self.typo.drawCentered(shown, name_x, row.y, row.height, text_body, text_color);
        }
        rl.endScissor();
        if (pick) |i| self.selectPalette(i);

        // Import and Export, at the bottom.
        const half = (area.width - gap) / 2;
        const io_y = area.y + area.height - btn_h;
        if (self.boxButton(.{ .x = area.x, .y = io_y, .width = half, .height = btn_h }, "Import...", ed.import == null)) {
            self.commitName(ed);
            self.importWithDialog();
        }
        if (self.boxButton(.{ .x = area.x + half + gap, .y = io_y, .width = half, .height = btn_h }, "Export...", true)) {
            self.commitName(ed);
            ed.modal = .export_choice;
        }

        // Above them: New, Duplicate, and Delete (or Reset for a built-in).
        const by = io_y - gap - btn_h;
        const bw = (area.width - gap * 2) / 3;
        const p = self.editedPalette(ed);
        const room = self.palettes.len < palette_mod.max_palettes;
        if (self.iconBoxButton(.{ .x = area.x, .y = by, .width = bw, .height = btn_h }, .new_file, "New", room)) {
            var fresh = palette_mod.builtin(.default);
            fresh.setName("New palette");
            fresh.priority = 0;
            fresh.rule_count = 0;
            if (self.palettes.add(fresh)) |i| self.addedPalette(i);
        }
        if (self.iconBoxButton(.{ .x = area.x + bw + gap, .y = by, .width = bw, .height = btn_h }, .copy, "Duplicate", room)) {
            self.commitName(ed);
            if (self.palettes.add(p.*)) |i| self.addedPalette(i);
        }
        const third = rl.Rectangle{ .x = area.x + (bw + gap) * 2, .y = by, .width = bw, .height = btn_h };
        if (p.builtin != null) {
            if (self.iconBoxButton(third, .revert, "Reset", self.palettes.isEdited(ed.selected))) {
                self.palettes.resetBuiltin(ed.selected);
                ed.dirty = true;
                self.selectPalette(ed.selected);
            }
        } else if (self.iconBoxButton(third, .trash, "Delete", true)) {
            const was_in_use = self.isInUse(ed.selected);
            if (self.palettes.remove(ed.selected)) {
                ed.dirty = true;
                if (was_in_use) self.usePalette(self.palettes.indexOfBuiltin(.default));
                // Select the one above it.
                ed.focus = .none;
                ed.selected -= 1;
                ed.name.set(self.palettes.items[ed.selected].name());
                self.selectPalette(ed.selected);
            }
        }
    }

    fn addedPalette(self: *App, index: usize) void {
        if (self.editor == null) return;
        const ed = &self.editor.?;
        ed.dirty = true;
        self.selectPalette(index);
        // Scroll to it.
        const row_h = self.typo.pxF(text_body) + self.s(14);
        ed.list_scroll = @as(f32, @floatFromInt(index + 1)) * row_h;
        // Ready to type a name: typing replaces the suggested one.
        ed.focus = .name;
        ed.focus_set_by_code = true;
        ed.select_all = true;
    }

    // --- import and export -------------------------------------------------------

    /// Import files dropped onto the window. Only while nothing else (like
    /// a delete confirmation) is in the way.
    fn takeDroppedFiles(self: *App, top_at_start: Overlay) void {
        const dropped = rl.droppedFiles() orelse return;
        defer dropped.deinit();
        switch (top_at_start) {
            .none, .settings, .palettes => {},
            else => return,
        }
        for (dropped.paths()) |path_z| {
            const path = std.mem.span(path_z);
            if (std.ascii.endsWithIgnoreCase(path, ".json")) {
                self.importFromFile(path);
                return;
            }
        }
        self.notify(.info, "Nothing to import", .{}, "Drop a palette file (.json) to import its palettes.", .{});
    }

    fn importWithDialog(self: *App) void {
        if (!file_dialog.supported()) {
            self.notify(.info, "Drag a palette file here", .{}, "Drop a palette file (.json) onto the window to import it.", .{});
            return;
        }
        var path_buf: [4096]u8 = undefined;
        switch (file_dialog.openJson(rl.windowHandle(), "Import palettes", &path_buf)) {
            .picked => |path| self.importFromFile(path),
            .cancelled => {},
            .failed => |code| self.notify(.failure, "Couldn't open the file picker", .{}, "Windows reported error {d}.", .{code}),
        }
    }

    fn importFromFile(self: *App, path: []const u8) void {
        if (self.editor == null) self.openPaletteEditor();
        const ed = &self.editor.?;
        if (ed.import != null) {
            self.notify(.info, "Already importing", .{}, "Finish the current import first.", .{});
            return;
        }
        self.commitName(ed);
        const base = std.fs.path.basename(path);
        const text = file_dialog.readFile(self.gpa, path, palette_store.max_file_size) orelse {
            self.notify(.failure, "Couldn't import {s}", .{base}, "It couldn't be read, or is larger than {d} KB.", .{palette_store.max_file_size / 1024});
            return;
        };
        defer self.gpa.free(text);

        const queue = self.gpa.create(ImportQueue) catch {
            self.notify(.failure, "Couldn't import {s}", .{base}, "Out of memory.", .{});
            return;
        };
        queue.* = .{};
        var problem: palette_store.Problem = .{};
        queue.len = palette_store.parse(self.gpa, text, &queue.items, &problem) catch {
            self.gpa.destroy(queue);
            self.notify(.failure, "Couldn't import {s}", .{base}, "{s} Nothing was imported.", .{problem.text()});
            return;
        };
        if (queue.len == 0) {
            self.gpa.destroy(queue);
            self.notify(.info, "Nothing to import", .{}, "{s} has no palettes.", .{base});
            return;
        }
        const n = @min(base.len, queue.source_buf.len);
        @memcpy(queue.source_buf[0..n], base[0..n]);
        queue.source_len = n;
        ed.import = queue;
        self.continueImport();
    }

    /// Import palettes until one needs a question, or all are done.
    fn continueImport(self: *App) void {
        if (self.editor == null) return;
        const editor = &self.editor.?;
        const queue = editor.import orelse return;
        while (queue.next < queue.len) {
            const p = &queue.items[queue.next];
            if (palette_store.alreadyHave(&self.palettes, p)) {
                queue.same += 1;
                queue.next += 1;
                continue;
            }
            const choice = if (palette_store.conflictFor(&self.palettes, p) == null)
                palette_store.ImportChoice.keep_both
            else
                queue.answer_all orelse {
                    editor.modal = .import_question;
                    return;
                };
            self.importOne(queue, choice);
            if (queue.full) break;
        }
        self.finishImport();
    }

    fn importOne(self: *App, queue: *ImportQueue, choice: palette_store.ImportChoice) void {
        const p = queue.items[queue.next];
        const clash = palette_store.conflictFor(&self.palettes, &p);
        switch (palette_store.importPalette(&self.palettes, p, choice)) {
            .added => {
                queue.added += 1;
                queue.last = self.palettes.len - 1;
            },
            .replaced => {
                queue.replaced += 1;
                queue.last = clash;
            },
            .skipped => queue.skipped += 1,
            .full => {
                queue.full = true;
                return;
            },
        }
        queue.next += 1;
    }

    fn answerImport(self: *App, choice: palette_store.ImportChoice) void {
        const ed = &self.editor.?;
        const queue = ed.import orelse return;
        ed.modal = .none;
        if (queue.for_rest) queue.answer_all = choice;
        self.importOne(queue, choice);
        if (queue.full) {
            self.finishImport();
        } else {
            self.continueImport();
        }
    }

    /// Say what was imported, save, and show the last palette imported.
    fn finishImport(self: *App) void {
        const ed = &self.editor.?;
        const queue = ed.import orelse return;
        defer {
            self.gpa.destroy(queue);
            ed.import = null;
        }
        ed.modal = .none;
        const changed = queue.added + queue.replaced;
        if (changed > 0) {
            ed.dirty = true;
            self.savePalettes();
            if (queue.last) |i| {
                self.selectPalette(i);
                const row_h = self.typo.pxF(text_body) + self.s(14);
                ed.list_scroll = @as(f32, @floatFromInt(i)) * row_h;
            }
        }

        var detail_buf: [200]u8 = undefined;
        var w: PartList = .{ .buf = &detail_buf };
        if (queue.added > 0) w.part("{d} added", .{queue.added});
        if (queue.replaced > 0) w.part("{d} replaced", .{queue.replaced});
        if (queue.skipped > 0) w.part("{d} skipped", .{queue.skipped});
        if (queue.same > 0) w.part("{d} already here", .{queue.same});
        if (queue.full) w.part("the rest left out: at most {d} palettes", .{palette_mod.max_palettes});
        const detail = w.text();

        if (changed == 0) {
            self.notify(.info, "Nothing new in {s}", .{queue.source()}, "{s}.", .{detail});
        } else {
            const plural: []const u8 = if (changed == 1) "" else "s";
            self.notify(if (queue.full) .failure else .success, "Imported {d} palette{s}", .{ changed, plural }, "{s}.", .{detail});
        }
    }

    /// Save one palette, or all the new and changed ones, as a file to share.
    fn exportPalettes(self: *App, all: bool) void {
        const ed = &self.editor.?;
        ed.modal = .none;
        self.commitName(ed);

        var list: [palette_mod.max_palettes]palette_mod.Palette = undefined;
        var count: usize = 1;
        var name_buf: [palette_mod.max_name_len + 16]u8 = undefined;
        var suggested: []const u8 = undefined;
        if (all) {
            count = palette_store.changedPalettes(&self.palettes, &list);
            if (count == 0) return;
            suggested = "DiskMosaic palettes.json";
        } else {
            list[0] = self.editedPalette(ed).*;
            suggested = palette_store.exportFileName(&name_buf, list[0].name());
        }

        const buf = self.gpa.alloc(u8, palette_store.max_file_size) catch {
            self.notify(.failure, "Couldn't export", .{}, "Out of memory.", .{});
            return;
        };
        defer self.gpa.free(buf);
        const text = palette_store.format(buf[0 .. buf.len - 1], list[0..count], false) orelse {
            self.notify(.failure, "Couldn't export", .{}, "There is too much to save.", .{});
            return;
        };
        buf[text.len] = 0;
        const text_z = buf[0..text.len :0];

        var path_buf: [4096]u8 = undefined;
        var path: []const u8 = undefined;
        const beside_app = !file_dialog.supported();
        if (beside_app) {
            path = std.fmt.bufPrint(&path_buf, "{s}{s}", .{ app_paths.dataDir(), suggested }) catch return;
        } else {
            switch (file_dialog.saveJson(rl.windowHandle(), "Export palettes", suggested, &path_buf)) {
                .picked => |picked| path = picked,
                .cancelled => return,
                .failed => |code| {
                    self.notify(.failure, "Couldn't open the file picker", .{}, "Windows reported error {d}.", .{code});
                    return;
                },
            }
        }

        const base = std.fs.path.basename(path);
        if (!file_dialog.writeFile(path, text_z)) {
            self.notify(.failure, "Couldn't export", .{}, "{s} couldn't be written there.", .{base});
            return;
        }
        if (all) {
            const plural: []const u8 = if (count == 1) "" else "s";
            self.notify(.success, "Exported {d} palette{s}", .{ count, plural }, "Saved as {s}{s}", .{ base, if (beside_app) ", next to the app." else "." });
        } else {
            self.notify(.success, "Exported \"{s}\"", .{list[0].name()}, "Saved as {s}{s}", .{ base, if (beside_app) ", next to the app." else "." });
        }
        if (beside_app) shell.revealInFolder(self.gpa, path) catch {};
    }

    /// The export choice or an import question, over the editor.
    fn drawEditorModal(self: *App, ed: *PaletteEditor, panel: rl.Rectangle) void {
        rl.drawRectangleRec(panel, rl.fade(theme.bg, 0.6));
        const pad = self.s(20);
        const w = @min(panel.width - self.s(60), self.s(480));
        const btn_h = self.typo.pxF(text_body) + self.s(16);
        const line_h = self.typo.pxF(text_body) + self.s(8);
        const heading_h = self.typo.pxF(text_heading) + self.s(14);
        const gap = self.s(8);

        switch (ed.modal) {
            .none => {},
            .export_choice => {
                const h = pad * 2 + heading_h + line_h + btn_h * 3 + gap * 2;
                const box = self.modalBox(panel, w, h);
                var y = box.y + pad;
                self.typo.draw("Export palettes", box.x + pad, y, text_heading, theme.text);
                y += heading_h;
                self.typo.draw("Save a file you can share or keep as a backup.", box.x + pad, y, text_status, theme.text_dim);
                y += line_h;

                const bw = box.width - pad * 2;
                var label_buf: [128]u8 = undefined;
                const one = std.fmt.bufPrint(label_buf[0..64], "This palette: {s}", .{self.editedPalette(ed).name()}) catch "This palette";
                var fit_buf: [128]u8 = undefined;
                const one_z = self.typo.fit(&fit_buf, one, bw - self.s(24), text_body);
                if (self.boxButton(.{ .x = box.x + pad, .y = y, .width = bw, .height = btn_h }, one_z.ptr, true)) {
                    self.exportPalettes(false);
                    return;
                }
                y += btn_h + gap;
                var scratch: [palette_mod.max_palettes]palette_mod.Palette = undefined;
                const changed = palette_store.changedPalettes(&self.palettes, &scratch);
                const all_label = if (changed == 0)
                    printZ(&label_buf, "All new and changed palettes (none yet)", .{})
                else
                    printZ(&label_buf, "All new and changed palettes ({d})", .{changed});
                if (self.boxButton(.{ .x = box.x + pad, .y = y, .width = bw, .height = btn_h }, all_label.ptr, changed > 0)) {
                    self.exportPalettes(true);
                    return;
                }
                y += btn_h + gap;
                var right = box.x + box.width - pad;
                const cancel = self.button(&right, y, "Cancel");
                const escape = input_enabled and rl.keyPressed(rl.key_escape);
                const outside = clicked() and !rl.pointInRect(rl.mousePosition(), box);
                if (cancel or escape or outside) ed.modal = .none;
            },
            .import_question => {
                const queue = ed.import orelse {
                    ed.modal = .none;
                    return;
                };
                const p = &queue.items[queue.next];
                // How many after this one will also need an answer.
                var more: usize = 0;
                for (queue.items[queue.next + 1 .. queue.len]) |*later| {
                    if (palette_store.conflictFor(&self.palettes, later) != null and !palette_store.alreadyHave(&self.palettes, later)) more += 1;
                }
                const check_h: f32 = if (more > 0) line_h + gap else 0;
                const h = pad * 2 + heading_h + line_h * 2 + check_h + btn_h + gap;
                const box = self.modalBox(panel, w, h);
                var y = box.y + pad;
                const tw = box.width - pad * 2;

                var buf: [160]u8 = undefined;
                var fit_buf: [160]u8 = undefined;
                const title = std.fmt.bufPrint(&buf, "You already have \"{s}\"", .{p.name()}) catch "You already have this palette";
                self.typo.draw(self.typo.fit(&fit_buf, title, tw, text_heading).ptr, box.x + pad, y, text_heading, theme.text);
                y += heading_h;
                const from = std.fmt.bufPrint(&buf, "{s} has a palette with the same name.", .{queue.source()}) catch "";
                self.typo.draw(self.typo.fit(&fit_buf, from, tw, text_status).ptr, box.x + pad, y, text_status, theme.text_dim);
                y += line_h;
                self.typo.draw("Replace yours, keep both, or skip this one?", box.x + pad, y, text_status, theme.text_dim);
                y += line_h;

                if (more > 0) {
                    const size = self.s(16);
                    const tick = rl.Rectangle{ .x = box.x + pad, .y = y + (line_h - size) / 2, .width = size, .height = size };
                    const label = printZ(&buf, "Do the same for the other {d}", .{more});
                    const row = rl.Rectangle{ .x = tick.x, .y = y, .width = size + self.s(8) + self.typo.measure(label.ptr, text_status), .height = line_h };
                    const hovered = hovering(row);
                    rl.drawRectangleLines(tick, 1, if (hovered) theme.accent else theme.border);
                    if (queue.for_rest) {
                        const inset = self.s(4);
                        rl.drawRectangleRec(.{ .x = tick.x + inset, .y = tick.y + inset, .width = size - inset * 2, .height = size - inset * 2 }, theme.accent);
                    }
                    self.typo.drawCentered(label.ptr, tick.x + size + self.s(8), y, line_h, text_status, theme.text);
                    if (self.focusable(row, true).pressed or (hovered and clicked())) queue.for_rest = !queue.for_rest;
                    y += line_h + gap;
                }

                y += gap;
                var right = box.x + box.width - pad;
                const skip = self.button(&right, y, "Skip");
                const keep = self.button(&right, y, "Keep both");
                const replace = self.button(&right, y, "Replace");
                const escape = input_enabled and rl.keyPressed(rl.key_escape);
                if (replace) {
                    self.answerImport(.replace);
                } else if (keep) {
                    self.answerImport(.keep_both);
                } else if (skip or escape) {
                    self.answerImport(.skip);
                }
            },
        }
    }

    /// A dialog box centered on `panel`.
    fn modalBox(self: *App, panel: rl.Rectangle, w: f32, h: f32) rl.Rectangle {
        const box = rl.Rectangle{ .x = @round(panel.x + (panel.width - w) / 2), .y = @round(panel.y + (panel.height - h) / 2), .width = w, .height = h };
        rl.drawRectangleRounded(box, 0.04, 8, theme.panel);
        rl.drawRectangleLines(box, 1, theme.accent);
        _ = self;
        return box;
    }

    fn drawPaletteColors(self: *App, ed: *PaletteEditor, x: f32, top: f32, w: f32, bottom: f32) void {
        var p = self.editedPalette(ed);
        var y = top;
        const label_gap = self.s(6);
        const box_h = self.typo.pxF(text_body) + self.s(14);

        // Name: typed for your own palettes, fixed for built-ins.
        self.typo.draw("Name", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        if (p.builtin != null) {
            var buf: [80]u8 = undefined;
            const name = printZ(&buf, "{s} (built-in)", .{p.name()});
            self.typo.drawCentered(name, x, y, box_h, text_body, theme.text);
        } else {
            const valid = self.nameIsValid(ed);
            _ = self.textBox(ed, .{ .x = x, .y = y, .width = w, .height = box_h }, &ed.name, .name, palette_mod.max_name_len, valid or ed.focus != .name);
            if (!valid and ed.focus == .name) {
                const why = if (std.mem.trim(u8, ed.name.slice(), " ").len == 0) "Type a name" else "Another palette has this name";
                self.typo.draw(why, x, y + box_h + self.s(2), text_small, theme.error_text);
            }
        }
        y += box_h + self.s(16);

        // The swatches, wrapping as needed. Click one to edit it.
        var count_buf: [48]u8 = undefined;
        self.typo.draw(printZ(&count_buf, "Colors ({d} of {d})", .{ p.color_count, palette_mod.max_colors }), x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const size = self.s(26);
        const gap = self.s(6);
        const per_row: usize = @max(1, @as(usize, @intFromFloat((w + gap) / (size + gap))));
        const rows = (p.color_count + per_row - 1) / per_row;
        const swatch_area = rl.Rectangle{ .x = x, .y = y, .width = w, .height = @as(f32, @floatFromInt(rows)) * (size + gap) };
        const mouse = rl.mousePosition();

        // Press a swatch to select it; drag it to move it. The others make
        // room as it passes them.
        if (ed.drag == .swatch) {
            if (!rl.mouseDownLeft()) {
                ed.drag = .none;
            } else {
                if (!ed.drag_moving and @abs(mouse.x - ed.drag_start.x) + @abs(mouse.y - ed.drag_start.y) > self.s(4)) ed.drag_moving = true;
                if (ed.drag_moving) {
                    const target = layout.swatchSlot(mouse.x - swatch_area.x, mouse.y - swatch_area.y, per_row, size + gap, p.color_count);
                    if (p.moveColorTo(ed.color, target)) {
                        ed.color = target;
                        ed.dirty = true;
                    }
                }
            }
        }

        for (p.colors(), 0..) |c, i| {
            const r = rl.Rectangle{
                .x = x + @as(f32, @floatFromInt(i % per_row)) * (size + gap),
                .y = y + @as(f32, @floatFromInt(i / per_row)) * (size + gap),
                .width = size,
                .height = size,
            };
            const lifted = ed.drag == .swatch and ed.drag_moving and i == ed.color;
            if (lifted) {
                // An outline where it will land; the swatch follows the mouse.
                rl.drawRectangleLines(r, 2, theme.accent);
                continue;
            }
            rl.drawRectangleRec(r, toColor(c));
            if (i == ed.color) {
                rl.drawRectangleLines(.{ .x = r.x - 3, .y = r.y - 3, .width = r.width + 6, .height = r.height + 6 }, 2, theme.accent);
            } else if (hovering(r) and ed.drag == .none) {
                rl.drawRectangleLines(r, 1, theme.text);
            } else {
                rl.drawRectangleLines(r, 1, theme.border);
            }
            if (self.focusable(r, true).pressed) self.selectColor(ed, i);
            if (hovering(r) and clicked() and ed.drag == .none) {
                self.selectColor(ed, i);
                ed.drag = .swatch;
                ed.drag_start = mouse;
                ed.drag_moving = false;
            }
        }
        y += @as(f32, @floatFromInt(rows)) * (size + gap) + self.s(2);

        // Add and remove; moving is done by dragging.
        const small = self.typo.pxF(text_status) + self.s(12);
        const bw = (w - gap * 3) / 4;
        const labels = [_][*:0]const u8{ "Add", "Remove" };
        const enabled = [_]bool{ p.color_count < palette_mod.max_colors, p.color_count > palette_mod.min_colors };
        for (labels, enabled, 0..) |label, on, i| {
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (bw + gap), .y = y, .width = bw, .height = small };
            if (!self.boxButton(r, label, on)) continue;
            switch (i) {
                0 => if (p.insertColor(ed.color + 1, p.colors()[ed.color])) self.selectColor(ed, ed.color + 1),
                else => if (p.removeColor(ed.color)) self.selectColor(ed, if (ed.color > 0) ed.color - 1 else 0),
            }
            ed.dirty = true;
        }
        const hint_x = x + (bw + gap) * 2 + self.s(4);
        var hint_buf: [64]u8 = undefined;
        const hint = self.typo.fit(&hint_buf, "Drag a swatch to move it", x + w - hint_x, text_small);
        self.typo.drawCentered(hint, hint_x, y, small, text_small, theme.text_dim);
        y += small + self.s(16);
        p = self.editedPalette(ed);

        // The picker: a saturation/brightness square and a hue bar.
        self.typo.draw("Edit color", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        const bar_w = self.s(18);
        const square_size = @min(w - bar_w - self.s(12), self.s(160));
        const square = rl.Rectangle{ .x = x, .y = y, .width = square_size, .height = square_size };
        const pure = toColor(palette_mod.fromHsv(.{ .h = ed.hsv.h, .s = 1, .v = 1 }));
        const sx: i32 = @intFromFloat(square.x);
        const sy: i32 = @intFromFloat(square.y);
        const si: i32 = @intFromFloat(square_size);
        // White to the pure hue across, then fading to black downward.
        rl.drawGradientH(sx, sy, si, si, rl.rgb(255, 255, 255), pure);
        rl.drawGradientV(sx, sy, si, si, .{ .r = 0, .g = 0, .b = 0, .a = 0 }, rl.rgb(0, 0, 0));
        rl.drawRectangleLines(square, 1, theme.border);

        const bar = rl.Rectangle{ .x = x + square_size + self.s(12), .y = y, .width = bar_w, .height = square_size };
        const hue_stops = [_]u24{ 0xFF0000, 0xFFFF00, 0x00FF00, 0x00FFFF, 0x0000FF, 0xFF00FF, 0xFF0000 };
        for (0..6) |i| {
            const y0: i32 = @intFromFloat(@round(bar.y + bar.height * @as(f32, @floatFromInt(i)) / 6));
            const y1: i32 = @intFromFloat(@round(bar.y + bar.height * @as(f32, @floatFromInt(i + 1)) / 6));
            rl.drawGradientV(@intFromFloat(bar.x), y0, @intFromFloat(bar_w), y1 - y0, toColor(palette_mod.hex(hue_stops[i])), toColor(palette_mod.hex(hue_stops[i + 1])));
        }
        rl.drawRectangleLines(bar, 1, theme.border);

        // Dragging in either one changes the color as the mouse moves.
        if (clicked()) {
            if (hovering(square)) ed.drag = .shade else if (hovering(bar)) ed.drag = .hue;
        }
        if (!rl.mouseDownLeft()) ed.drag = .none;
        switch (ed.drag) {
            .none, .swatch => {},
            .shade => {
                ed.hsv.s = std.math.clamp((mouse.x - square.x) / square.width, 0, 1);
                ed.hsv.v = 1 - std.math.clamp((mouse.y - square.y) / square.height, 0, 1);
                self.setEditedColor(ed, palette_mod.fromHsv(ed.hsv), true);
            },
            .hue => {
                ed.hsv.h = std.math.clamp((mouse.y - bar.y) / bar.height, 0, 0.9999) * 360;
                self.setEditedColor(ed, palette_mod.fromHsv(ed.hsv), true);
            },
        }
        // Markers: a ring in the square, a line across the bar.
        const mark = rl.Vector2{ .x = square.x + ed.hsv.s * square.width, .y = square.y + (1 - ed.hsv.v) * square.height };
        rl.drawArc(mark, self.s(6), 0, 360, 2, rl.rgb(255, 255, 255));
        rl.drawArc(mark, self.s(7.5), 0, 360, 1, rl.rgb(0, 0, 0));
        const hue_y = bar.y + ed.hsv.h / 360 * bar.height;
        rl.drawRectangleLines(.{ .x = bar.x - 2, .y = hue_y - 2, .width = bar.width + 4, .height = 4 }, 2, theme.text);
        y += square_size + self.s(10);

        // The hex box, and how the color stands out on each background.
        const hex_w = @min(w, self.s(120));
        const hex_valid = palette_store.parseHex(ed.hex.slice()) != null;
        if (self.textBox(ed, .{ .x = x, .y = y, .width = hex_w, .height = box_h }, &ed.hex, .hex, 7, hex_valid or ed.focus != .hex)) {
            if (palette_store.parseHex(ed.hex.slice())) |c| self.setEditedColor(ed, c, false);
        }
        if (ed.focus != .hex and !hex_valid) setHexText(&ed.hex, p.colors()[ed.color]);

        const c = p.colors()[ed.color];
        const on_dark = palette_mod.contrast(c, palette_mod.dark_background);
        const on_light = palette_mod.contrast(c, palette_mod.light_background);
        var ratio_buf: [80]u8 = undefined;
        const tx = x + hex_w + self.s(12);
        self.typo.draw(printZ(&ratio_buf, "Dark theme {d:.1}:1", .{on_dark}), tx, y, text_small, theme.text_dim);
        self.typo.draw(printZ(&ratio_buf, "Light theme {d:.1}:1", .{on_light}), tx, y + self.typo.pxF(text_small) + self.s(3), text_small, theme.text_dim);
        y += box_h + self.s(6);
        if (@min(on_dark, on_light) < 3) {
            const which = if (on_dark < on_light) "dark" else "light";
            self.typo.draw(printZ(&ratio_buf, "Below 3:1: hard to see on the {s} background", .{which}), x, y, text_small, theme.warning_text);
        }
        // Room for the warning is kept, so the preview doesn't jump.
        y += self.typo.pxF(text_small) + self.s(14);

        // A sample treemap in this palette, in a window tall enough for it.
        const preview_h = bottom - y - self.typo.pxF(text_status) - label_gap;
        if (preview_h < self.s(60)) return;
        self.typo.draw("Preview", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        self.drawPalettePreview(p, ed.color, .{ .x = x, .y = y, .width = w, .height = preview_h });
    }

    /// Sample folders and files drawn as the treemap would draw them in
    /// palette `p`, following the Color tiles by and Visualization settings.
    /// By name, the folders take the palette's colors in order, so each one
    /// shows, and the largest takes color `first`: the one being edited.
    fn drawPalettePreview(self: *App, p: *const palette_mod.Palette, first: usize, area: rl.Rectangle) void {
        rl.drawRectangleRec(area, theme.bg);
        rl.drawRectangleLines(area, 1, theme.border);
        const inner = rl.Rectangle{ .x = area.x + 2, .y = area.y + 2, .width = area.width - 4, .height = area.height - 4 };
        const layout_area = Rect{ .x = inner.x, .y = inner.y, .w = inner.width, .h = inner.height };

        var sizes: [preview_sample.len]u64 = undefined;
        for (preview_sample, &sizes) |item, *size| size.* = item.size;
        const shape = self.settings.shape;
        var rects: [preview_sample.len]Rect = undefined;
        var circles: [preview_sample.len]circle_pack.Circle = undefined;
        var work: [preview_sample.len]circle_pack.Work = undefined;
        if (shape == .squares)
            treemap.squarify(&sizes, layout_area, &rects)
        else
            circle_pack.pack(&sizes, layout_area, &circles, &work);

        const by_type = self.settings.color_by == .type;
        rl.beginScissor(@intFromFloat(inner.x), @intFromFloat(inner.y), @intFromFloat(inner.width), @intFromFloat(inner.height));
        defer rl.endScissor();
        const colors = p.colors();
        var folder: usize = 0;
        for (preview_sample, 0..) |item, i| {
            const fill = if (!by_type and item.is_dir) colors[(first + folder) % colors.len] else tileFill(p, by_type, item.is_dir, item.name, item.kind);
            if (item.is_dir) folder += 1;
            const tile = if (shape == .squares) rectTile(rects[i]) else circleTile(circles[i], p.high_contrast);
            const t = tile orelse continue;
            self.drawTile(t, fill, item.is_dir, item.name, item.size, p, shape);
        }
    }

    fn ruleSummary(buf: []u8, rule: palette_mod.DateRule) [:0]const u8 {
        return switch (rule) {
            .range => |r| printZ(buf, "{s} {d} to {s} {d}", .{ month_names[r.from.month - 1], r.from.day, month_names[r.to.month - 1], r.to.day }),
            .easter => |e| if (e.before == 0 and e.after == 0)
                printZ(buf, "Easter Sunday", .{})
            else
                printZ(buf, "{d} days before to {d} after Easter", .{ e.before, e.after }),
            .weekday => |wd| printZ(buf, "{s} {s} of {s}, {d} day{s}", .{
                if (wd.nth < 0) "Last" else nth_names[@intCast(wd.nth - 1)],
                weekday_names[@intFromEnum(wd.weekday)],
                month_names[wd.month - 1],
                wd.days,
                if (wd.days == 1) "" else "s",
            }),
        };
    }

    fn drawPaletteDates(self: *App, ed: *PaletteEditor, x: f32, top: f32, w: f32, bottom: f32) void {
        const p = self.editedPalette(ed);
        var y = top;
        const label_gap = self.s(6);
        const row_h = self.typo.pxF(text_status) + self.s(14);
        var buf: [96]u8 = undefined;

        self.typo.draw("Seasonal dates", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;
        self.typo.drawCentered("When Seasonal is picked, it uses this palette on these days.", x, y, row_h, text_small, theme.text_dim);
        y += row_h;

        // Priority: the higher one wins when dates overlap.
        self.typo.drawCentered("Priority", x, y, row_h, text_status, theme.text);
        const step = self.stepper(.{ .x = x + w - self.s(110), .y = y, .width = self.s(110), .height = row_h }, printZ(&buf, "{d}", .{p.priority}));
        if (step != 0) {
            const next = @as(i32, p.priority) + step * 5;
            p.priority = @intCast(std.math.clamp(next, 0, 255));
            ed.dirty = true;
        }
        y += row_h + self.s(10);

        // One row per rule; click to edit it, x to remove it.
        if (p.rule_count == 0) {
            self.typo.drawCentered("No dates: used only when picked by hand.", x, y, row_h, text_status, theme.text_dim);
            y += row_h + self.s(4);
        }
        var remove: ?usize = null;
        for (p.dates(), 0..) |rule, i| {
            const row = rl.Rectangle{ .x = x, .y = y, .width = w, .height = row_h };
            const close = rl.Rectangle{ .x = x + w - row_h, .y = y, .width = row_h, .height = row_h };
            const selected = i == ed.rule;
            const hovered = hovering(row) and !hovering(close);
            rl.drawRectangleRounded(row, 0.25, 6, if (selected) theme.panel_alt else theme.bar);
            rl.drawRectangleLines(row, 1, if (selected or hovered) theme.accent else theme.border);
            self.typo.drawCentered(ruleSummary(&buf, rule), x + self.s(8), y, row_h, text_status, theme.text);
            const close_hovered = hovering(close);
            const xw = self.typo.measure("x", text_body);
            self.typo.drawCentered("x", close.x + (close.width - xw) / 2, y, row_h, text_body, if (close_hovered) theme.error_text else theme.text_dim);
            const pick_key = self.focusable(.{ .x = row.x, .y = row.y, .width = row.width - close.width, .height = row.height }, true).pressed;
            const remove_key = self.focusable(close, true).pressed;
            if (remove_key or (close_hovered and clicked())) remove = i;
            if (pick_key or (hovered and clicked())) ed.rule = i;
            y += row_h + self.s(4);
        }
        if (remove) |i| {
            p.removeRule(i);
            if (ed.rule >= p.rule_count and ed.rule > 0) ed.rule -= 1;
            ed.dirty = true;
        }
        if (self.boxButton(.{ .x = x, .y = y, .width = self.s(130), .height = row_h }, "Add date rule", p.rule_count < palette_mod.max_rules)) {
            if (p.addRule(.{ .range = .{ .from = .{ .month = 1, .day = 1 }, .to = .{ .month = 1, .day = 7 } } })) {
                ed.rule = p.rule_count - 1;
                ed.dirty = true;
            }
        }
        y += row_h + self.s(14);

        if (ed.rule < p.rule_count) y = self.drawRuleEditor(ed, &p.rule_buf[ed.rule], x, y, w);

        // Which palette Seasonal picks on a day, to check the rules.
        const check_h = self.typo.pxF(text_status) + label_gap + row_h + label_gap + self.typo.pxF(text_status);
        self.drawDateCheck(ed, x, @max(y + self.s(8), bottom - check_h), w);
    }

    /// A date, today unless changed, and the palette Seasonal uses on it.
    fn drawDateCheck(self: *App, ed: *PaletteEditor, x: f32, y_in: f32, w: f32) void {
        var y = y_in;
        const label_gap = self.s(6);
        const row_h = self.typo.pxF(text_status) + self.s(14);
        const gap = self.s(8);
        const date = ed.check_date orelse self.today;
        const is_today = std.meta.eql(date, self.today);
        var buf: [96]u8 = undefined;

        self.typo.draw("Check a date", x, y, text_status, theme.text_dim);
        y += self.typo.pxF(text_status) + label_gap;

        // Month, day and year, each with arrows, then a way back to today.
        const today_w = self.s(70);
        const field_w = (w - today_w - gap * 3) / 3;
        const dm = self.stepper(.{ .x = x, .y = y, .width = field_w, .height = row_h }, month_names[date.month - 1]);
        const dd = self.stepper(.{ .x = x + field_w + gap, .y = y, .width = field_w, .height = row_h }, printZ(&buf, "{d}", .{date.day}));
        const dy = self.stepper(.{ .x = x + (field_w + gap) * 2, .y = y, .width = field_w, .height = row_h }, printZ(&buf, "{d}", .{date.year}));
        var next = date;
        if (dm != 0) next = calendar.addMonths(next, dm);
        if (dd != 0) next = calendar.addDays(next, dd);
        if (dy != 0) next = calendar.addMonths(next, @as(i64, dy) * 12);
        if (self.boxButton(.{ .x = x + w - today_w, .y = y, .width = today_w, .height = row_h }, "Today", !is_today)) next = self.today;
        if (!std.meta.eql(next, date)) ed.check_date = if (std.meta.eql(next, self.today)) null else next;
        y += row_h + label_gap;

        const shown = ed.check_date orelse self.today;
        const pick = self.palettes.seasonalFor(shown);
        const when: []const u8 = if (ed.check_date == null) "today" else "on that day";
        const text = printZ(&buf, "Seasonal uses {s}: {s}", .{ when, pick.name() });
        var fit_buf: [128]u8 = undefined;
        self.typo.draw(self.typo.fit(&fit_buf, text, w, text_status), x, y, text_status, theme.text_dim);
    }

    /// The fields for one date rule. Returns the y below them.
    fn drawRuleEditor(self: *App, ed: *PaletteEditor, rule: *palette_mod.DateRule, x: f32, y_in: f32, w: f32) f32 {
        var y = y_in;
        const row_h = self.typo.pxF(text_status) + self.s(14);
        const gap = self.s(8);
        const label_w = self.s(80);
        const field_w = (w - label_w - gap) / 2 - gap / 2;
        var buf: [32]u8 = undefined;
        var buf2: [32]u8 = undefined;

        const kinds = [_][:0]const u8{ "Dates", "Easter", "Weekday" };
        const kind_index: usize = switch (rule.*) {
            .range => 0,
            .easter => 1,
            .weekday => 2,
        };
        if (self.segmented(x, y, w, row_h, &kinds, kind_index)) |k| {
            rule.* = switch (k) {
                0 => .{ .range = .{ .from = .{ .month = 1, .day = 1 }, .to = .{ .month = 1, .day = 7 } } },
                1 => .{ .easter = .{ .before = 7, .after = 0 } },
                else => .{ .weekday = .{ .month = 11, .weekday = .thursday, .nth = 4, .days = 1 } },
            };
            ed.dirty = true;
        }
        y += row_h + gap;

        const fx = x + label_w + gap;
        const fx2 = fx + field_w + gap;
        switch (rule.*) {
            .range => |*r| {
                for ([_]*calendar.MonthDay{ &r.from, &r.to }, [_][:0]const u8{ "From", "To" }) |md, label| {
                    self.typo.drawCentered(label, x, y, row_h, text_status, theme.text);
                    const dm = self.stepper(.{ .x = fx, .y = y, .width = field_w, .height = row_h }, month_names[md.month - 1]);
                    const dd = self.stepper(.{ .x = fx2, .y = y, .width = field_w, .height = row_h }, printZ(&buf, "{d}", .{md.day}));
                    if (dm != 0 or dd != 0) {
                        md.month = @intCast(@mod(@as(i32, md.month) - 1 + dm, 12) + 1);
                        const days: i32 = calendar.daysInMonth(2024, md.month);
                        md.day = @intCast(@mod(std.math.clamp(@as(i32, md.day), 1, days) - 1 + dd, days) + 1);
                        ed.dirty = true;
                    }
                    y += row_h + gap;
                }
            },
            .easter => |*e| {
                for ([_]*u16{ &e.before, &e.after }, [_][:0]const u8{ "Days before", "Days after" }) |value, label| {
                    self.typo.drawCentered(label, x, y, row_h, text_status, theme.text);
                    const d = self.stepper(.{ .x = fx, .y = y, .width = field_w, .height = row_h }, printZ(&buf, "{d}", .{value.*}));
                    if (d != 0) {
                        value.* = @intCast(std.math.clamp(@as(i32, value.*) + d, 0, 366));
                        ed.dirty = true;
                    }
                    y += row_h + gap;
                }
            },
            .weekday => |*wd| {
                self.typo.drawCentered("Which", x, y, row_h, text_status, theme.text);
                const nth_label: [:0]const u8 = if (wd.nth < 0) "Last" else nth_names[@intCast(wd.nth - 1)];
                const dn = self.stepper(.{ .x = fx, .y = y, .width = field_w, .height = row_h }, nth_label);
                const dw = self.stepper(.{ .x = fx2, .y = y, .width = field_w, .height = row_h }, weekday_names[@intFromEnum(wd.weekday)]);
                if (dn != 0) {
                    // 1st..5th, then Last, as a cycle of six.
                    const index: i32 = if (wd.nth < 0) 5 else wd.nth - 1;
                    const next = @mod(index + dn, 6);
                    wd.nth = if (next == 5) -1 else @intCast(next + 1);
                    ed.dirty = true;
                }
                if (dw != 0) {
                    wd.weekday = @enumFromInt(@as(u3, @intCast(@mod(@as(i32, @intFromEnum(wd.weekday)) + dw, 7))));
                    ed.dirty = true;
                }
                y += row_h + gap;
                self.typo.drawCentered("Month", x, y, row_h, text_status, theme.text);
                const dm = self.stepper(.{ .x = fx, .y = y, .width = field_w, .height = row_h }, month_names[wd.month - 1]);
                if (dm != 0) {
                    wd.month = @intCast(@mod(@as(i32, wd.month) - 1 + dm, 12) + 1);
                    ed.dirty = true;
                }
                y += row_h + gap;
                self.typo.drawCentered("For", x, y, row_h, text_status, theme.text);
                const dd = self.stepper(.{ .x = fx, .y = y, .width = field_w, .height = row_h }, printZ(&buf2, "{d} day{s}", .{ wd.days, if (wd.days == 1) "" else "s" }));
                if (dd != 0) {
                    wd.days = @intCast(std.math.clamp(@as(i32, wd.days) + dd, 1, 366));
                    ed.dirty = true;
                }
                y += row_h + gap;
            },
        }
        return y;
    }

    const SwatchResult = struct { clicked: ?usize = null, hovered: ?usize = null };

    /// The Settings swatches: the main built-in palettes, then Seasonal.
    const swatch_count = palette_mod.picker_builtins.len + 1;

    fn swatchKey(index: usize) []const u8 {
        if (index < palette_mod.picker_builtins.len) return @tagName(palette_mod.picker_builtins[index]);
        return palette_mod.seasonal_key;
    }

    /// A row of buttons, one per palette choice, each showing the palette's
    /// colors (as edited) as stripes. Seasonal shows today's palette. A
    /// palette picked in the editor matches none of them.
    fn paletteSwatches(self: *App, x: f32, y: f32, w: f32, h: f32, selected_key: []const u8) SwatchResult {
        const gap = self.s(6);
        const count: f32 = @floatFromInt(swatch_count);
        const seg_w = (w - gap * (count - 1)) / count;
        const inset = self.s(5);
        var result: SwatchResult = .{};

        for (0..swatch_count) |i| {
            const key = swatchKey(i);
            const r = rl.Rectangle{ .x = x + @as(f32, @floatFromInt(i)) * (seg_w + gap), .y = y, .width = seg_w, .height = h };
            const is_selected = std.mem.eql(u8, key, selected_key);
            const hovered = hovering(r);
            rl.drawRectangleRounded(r, 0.25, 6, if (is_selected) theme.accent else if (hovered) theme.panel_alt else theme.bar);
            if (!is_selected) rl.drawRectangleLines(r, 1, if (hovered) theme.accent else theme.border);

            const colors = self.palettes.resolve(key, self.today).colors();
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
            if ((self.focusable(r, true).pressed or (hovered and clicked())) and !is_selected) result.clicked = i;
        }
        return result;
    }

    /// A row of equal-width toggle buttons. Returns the index clicked, if any.
    fn segmented(self: *App, x: f32, y: f32, w: f32, h: f32, labels: []const [:0]const u8, selected: usize) ?usize {
        return self.segmentedIcons(x, y, w, h, labels, null, selected);
    }

    /// `segmented`, with an icon on each button when `seg_icons` is given.
    /// The icons and labels follow the Button type setting.
    fn segmentedIcons(self: *App, x: f32, y: f32, w: f32, h: f32, labels: []const [:0]const u8, seg_icons: ?[]const Icon, selected: usize) ?usize {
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

            const color = if (is_selected) theme.on_accent else theme.text;
            if (seg_icons) |list| {
                self.drawIconLabel(r, list[i], label, text_body, color);
                if (hovered and self.settings.buttons == .icon) self.button_tip = .{ .text = label, .anchor = r };
            } else {
                var buf: [64]u8 = undefined;
                const text = self.typo.fit(&buf, label, seg_w - self.s(12), text_body);
                const tw = self.typo.measure(text, text_body);
                self.typo.drawCentered(text, r.x + (r.width - tw) / 2, r.y, r.height, text_body, color);
            }

            if ((self.focusable(r, true).pressed or (hovered and clicked())) and !is_selected) result = i;
        }
        return result;
    }
};

// --- settings persistence ----------------------------------------------------

/// `diskmosaic.ini` in the data folder (see `app_paths`), NUL-terminated in
/// `buf`.
fn settingsPath(buf: []u8) ?[:0]const u8 {
    return settingsPathNamed(buf, settings_mod.file_name);
}

fn settingsPathNamed(buf: []u8, name: []const u8) ?[:0]const u8 {
    const written = std.fmt.bufPrint(buf[0 .. buf.len - 1], "{s}{s}", .{ app_paths.dataDir(), name }) catch return null;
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
    var text_buf: [settings_mod.max_formatted_len + history_mod.max_entries * (history_mod.key_prefix.len + history_mod.max_key_len + 24)]u8 = undefined;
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

/// The most items the Circles and Spheres views draw: the largest ones.
const max_circles = 1500;

/// One treemap tile on screen, for hovering and its outline.
const TileShape = union(enum) {
    rect: rl.Rectangle,
    circle: struct { center: rl.Vector2, radius: f32 },

    fn contains(self: TileShape, point: rl.Vector2) bool {
        return switch (self) {
            .rect => |r| rl.pointInRect(point, r),
            .circle => |c| blk: {
                const dx = point.x - c.center.x;
                const dy = point.y - c.center.y;
                break :blk dx * dx + dy * dy <= c.radius * c.radius;
            },
        };
    }
};

/// A tile's color: by kind of file, or by folder name with files gray.
fn tileFill(tiles: *const palette_mod.Palette, by_type: bool, is_dir: bool, name: []const u8, kind: file_types.Kind) palette_mod.Rgb {
    if (by_type) return kindColor(tiles, kind);
    if (is_dir) return palette_mod.colorFor(tiles, name);
    return tiles.file orelse toRgb(theme.tile_file);
}

fn rectTile(cell: Rect) ?TileShape {
    if (cell.w < 1 or cell.h < 1) return null;
    return .{ .rect = .{ .x = cell.x, .y = cell.y, .width = cell.w, .height = cell.h } };
}

fn circleTile(c: circle_pack.Circle, high_contrast: bool) ?TileShape {
    // Packed circles touch, so shrinking each leaves a gap; high contrast
    // widens it, so neighbors never blend.
    const gap: f32 = if (high_contrast) 2 else 1;
    const radius = c.r - gap / 2;
    if (radius < 0.75) return null;
    return .{ .circle = .{ .center = .{ .x = c.x, .y = c.y }, .radius = radius } };
}

/// Identifies a circle layout by its sizes and panel.
fn circlesKey(sizes: []const u64, area: Rect) u64 {
    var hasher = std.hash.Wyhash.init(0);
    hasher.update(std.mem.sliceAsBytes(sizes));
    hasher.update(std.mem.asBytes(&area));
    // Never 0, which means "nothing packed yet".
    return hasher.final() | 1;
}

/// A shaded ball: circles that shrink toward a light spot at the upper
/// left, going from a dark rim through `color` to a light center.
fn drawSphere(center: rl.Vector2, radius: f32, color: rl.Color) void {
    const dark = mixColor(color, rl.rgb(0, 0, 0), 0.45);
    const light = mixColor(color, rl.rgb(255, 255, 255), 0.5);
    // Small circles get fewer steps; they would only blur together.
    const steps: usize = @intFromFloat(std.math.clamp(radius / 1.5, 1, 64));
    if (steps < 3) {
        rl.drawCircle(center, radius, color);
        return;
    }
    // Each step's circle stays inside the last: its center moves toward the
    // light spot by less than the radius shrinks.
    const spot = rl.Vector2{ .x = -0.38 * radius, .y = -0.38 * radius };
    for (0..steps) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps - 1));
        const step_color = if (t < 0.55) mixColor(dark, color, t / 0.55) else mixColor(color, light, (t - 0.55) / 0.45);
        const step_center = rl.Vector2{ .x = center.x + spot.x * t, .y = center.y + spot.y * t };
        rl.drawCircle(step_center, radius * (1 - 0.82 * t), step_color);
    }
}

/// `a` moved `t` of the way toward `b`.
fn mixColor(a: rl.Color, b: rl.Color, t: f32) rl.Color {
    const k = std.math.clamp(t, 0, 1);
    const mix = struct {
        fn channel(x: u8, y: u8, f: f32) u8 {
            const fx: f32 = @floatFromInt(x);
            const fy: f32 = @floatFromInt(y);
            return @intFromFloat(@round(fx + (fy - fx) * f));
        }
    };
    return .{ .r = mix.channel(a.r, b.r, k), .g = mix.channel(a.g, b.g, k), .b = mix.channel(a.b, b.b, k), .a = a.a };
}

/// `drawHatch` for a circle: the same diagonal lines, clipped to it.
fn drawHatchCircle(center: rl.Vector2, radius: f32, spacing: f32, color: rl.Color) void {
    const half_sqrt2: f32 = std.math.sqrt1_2;
    // Each line is x + y = k; its distance from the center is d.
    var d = -radius + @mod(radius, spacing * half_sqrt2);
    while (d < radius) : (d += spacing * half_sqrt2) {
        const half_chord = @sqrt(radius * radius - d * d);
        if (half_chord < 1) continue;
        const foot = rl.Vector2{ .x = center.x + d * half_sqrt2, .y = center.y + d * half_sqrt2 };
        const along = half_chord * half_sqrt2;
        rl.drawLine(.{ .x = foot.x - along, .y = foot.y + along }, .{ .x = foot.x + along, .y = foot.y - along }, 1, color);
    }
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

/// The tile color for a kind of file: the palette's colors in order, and
/// the palette's file color (gray) for files of no known kind.
fn kindColor(tiles: *const palette_mod.Palette, kind: file_types.Kind) palette_mod.Rgb {
    if (kind == .other) return tiles.file orelse toRgb(theme.tile_file);
    const colors = tiles.colors();
    return colors[@intFromEnum(kind) % colors.len];
}

/// Joins short phrases with ", ", as in "2 added, 1 skipped".
const PartList = struct {
    buf: []u8,
    len: usize = 0,

    fn part(self: *PartList, comptime fmt: []const u8, args: anytype) void {
        const sep: []const u8 = if (self.len == 0) "" else ", ";
        const written = std.fmt.bufPrint(self.buf[self.len..], "{s}" ++ fmt, .{sep} ++ args) catch return;
        self.len += written.len;
    }

    fn text(self: *const PartList) []const u8 {
        return self.buf[0..self.len];
    }
};

fn printZ(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    const written = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch buf[0..0];
    buf[written.len] = 0;
    return buf[0..written.len :0];
}

/// The last part of a path.
fn baseName(path: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, path, "\\/");
    const slash = std.mem.lastIndexOfAny(u8, trimmed, "\\/") orelse return trimmed;
    return trimmed[slash + 1 ..];
}

/// The last note in the Move and Move Back dialogs. The Store version can't
/// run as administrator (the Store doesn't allow the allowElevation
/// capability), so it can't move folders that Windows protects.
fn adminNote() [:0]const u8 {
    return if (app_paths.isPackaged())
        "Close the app first. The Store version can't move folders in Program Files."
    else
        "Close the app first. Folders in Program Files need DiskMosaic run as administrator.";
}
