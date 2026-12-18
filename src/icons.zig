//! Toolbar icons as vector shapes.
//!
//! Each icon is a short list of strokes in a unit square (0..1 on both axes,
//! y pointing down). The UI scales them to the button and draws them with
//! raylib, so they stay sharp at any display scale and need no image files.
//! Pure data, so the shapes are unit-testable without a window.

const std = @import("std");

pub const Icon = enum {
    drive,
    rescan,
    refresh,
    export_file,
    analyze,
    up,
    settings,
    open_folder,
    show,
    copy,
    close,
    disk_cleanup,
    scan,
    new_file,
    revert,
    check,
    edit,
    trash,
    moon,
    sun,
    system_theme,
    squares,
    circles,
    spheres,
    apps,
    files,
    move_drive,
    duplicates,
    changes,
    terminal,
    previous,
    next,
    new_folder,
    move_files,
    file_manager,
    measure,
    subfolders,

    pub fn shapes(self: Icon) []const Shape {
        return switch (self) {
            .drive => &drive_shapes,
            .rescan => &rescan_shapes,
            .refresh => &refresh_shapes,
            .export_file => &export_shapes,
            .analyze => &analyze_shapes,
            .up => &up_shapes,
            .settings => &settings_shapes,
            .open_folder => &open_folder_shapes,
            .show => &show_shapes,
            .copy => &copy_shapes,
            .close => &close_shapes,
            .disk_cleanup => &disk_cleanup_shapes,
            .scan => &scan_shapes,
            .new_file => &new_file_shapes,
            .revert => &revert_shapes,
            .check => &check_shapes,
            .edit => &edit_shapes,
            .trash => &trash_shapes,
            .moon => &moon_shapes,
            .sun => &sun_shapes,
            .system_theme => &system_theme_shapes,
            .squares => &squares_shapes,
            .circles => &circles_shapes,
            .apps => &apps_shapes,
            .files => &files_shapes,
            .move_drive => &move_drive_shapes,
            .duplicates => &duplicates_shapes,
            .changes => &changes_shapes,
            .spheres => &spheres_shapes,
            .terminal => &terminal_shapes,
            .previous => &previous_shapes,
            .next => &next_shapes,
            .new_folder => &new_folder_shapes,
            .move_files => &move_files_shapes,
            .file_manager => &file_manager_shapes,
            .measure => &measure_shapes,
            .subfolders => &subfolders_shapes,
        };
    }
};

pub const Line = struct { x1: f32, y1: f32, x2: f32, y2: f32 };

/// Part of a circle's outline. Angles are in degrees, 0 pointing right and
/// growing clockwise on screen, with `start < end`.
pub const Arc = struct { cx: f32, cy: f32, radius: f32, start: f32, end: f32 };

/// A filled circle.
pub const Dot = struct { cx: f32, cy: f32, radius: f32 };

/// An arrowhead: two strokes meeting at the tip, which points along
/// `direction` (degrees, same convention as `Arc`).
pub const Head = struct { x: f32, y: f32, direction: f32, size: f32 };

pub const Shape = union(enum) {
    line: Line,
    arc: Arc,
    dot: Dot,
    head: Head,
};

/// Half the angle between an arrowhead's two strokes.
pub const head_spread_degrees: f32 = 42;

/// The two strokes of an arrowhead, each running from the tip backwards.
pub fn headLines(arrow: Head) [2]Line {
    var lines: [2]Line = undefined;
    for (&lines, [_]f32{ -head_spread_degrees, head_spread_degrees }) |*stroke, spread| {
        const angle = std.math.degreesToRadians(arrow.direction + 180 + spread);
        stroke.* = .{
            .x1 = arrow.x,
            .y1 = arrow.y,
            .x2 = arrow.x + arrow.size * @cos(angle),
            .y2 = arrow.y + arrow.size * @sin(angle),
        };
    }
    return lines;
}

fn line(x1: f32, y1: f32, x2: f32, y2: f32) Shape {
    return .{ .line = .{ .x1 = x1, .y1 = y1, .x2 = x2, .y2 = y2 } };
}

fn arc(cx: f32, cy: f32, radius: f32, start: f32, end: f32) Shape {
    return .{ .arc = .{ .cx = cx, .cy = cy, .radius = radius, .start = start, .end = end } };
}

fn dot(cx: f32, cy: f32, radius: f32) Shape {
    return .{ .dot = .{ .cx = cx, .cy = cy, .radius = radius } };
}

fn head(x: f32, y: f32, direction: f32, size: f32) Shape {
    return .{ .head = .{ .x = x, .y = y, .direction = direction, .size = size } };
}

/// An arrowhead at the clockwise end of an arc. It points along the circle,
/// turned a little inward so it looks like it follows the curve.
fn arcHead(comptime a: Arc, size: f32) Shape {
    const radians = std.math.degreesToRadians(a.end);
    return head(a.cx + a.radius * @cos(radians), a.cy + a.radius * @sin(radians), a.end + 90 + 18, size);
}

// A disk drive: a flat box with an activity light.
const drive_shapes = [_]Shape{
    line(0.08, 0.30, 0.92, 0.30),
    line(0.92, 0.30, 0.92, 0.72),
    line(0.92, 0.72, 0.08, 0.72),
    line(0.08, 0.72, 0.08, 0.30),
    line(0.22, 0.51, 0.52, 0.51),
    dot(0.74, 0.51, 0.07),
};

// Two arrows chasing each other round a circle: scan everything again.
const rescan_top = Arc{ .cx = 0.5, .cy = 0.5, .radius = 0.36, .start = 195, .end = 330 };
const rescan_bottom = Arc{ .cx = 0.5, .cy = 0.5, .radius = 0.36, .start = 15, .end = 150 };
const rescan_shapes = [_]Shape{
    .{ .arc = rescan_top },
    arcHead(rescan_top, 0.24),
    .{ .arc = rescan_bottom },
    arcHead(rescan_bottom, 0.24),
};

// One arrow most of the way round a circle: reload this folder.
const refresh_arc = Arc{ .cx = 0.5, .cy = 0.54, .radius = 0.33, .start = 30, .end = 300 };
const refresh_shapes = [_]Shape{
    .{ .arc = refresh_arc },
    arcHead(refresh_arc, 0.22),
};

// An arrow dropping into a tray: save to a file.
const export_shapes = [_]Shape{
    line(0.12, 0.62, 0.12, 0.88),
    line(0.12, 0.88, 0.88, 0.88),
    line(0.88, 0.88, 0.88, 0.62),
    line(0.5, 0.08, 0.5, 0.64),
    head(0.5, 0.66, 90, 0.28),
};

// An arrow from one drive to another: move to another drive.
const move_drive_shapes = [_]Shape{
    line(0.06, 0.62, 0.40, 0.62),
    line(0.40, 0.62, 0.40, 0.90),
    line(0.40, 0.90, 0.06, 0.90),
    line(0.06, 0.90, 0.06, 0.62),
    line(0.60, 0.62, 0.94, 0.62),
    line(0.94, 0.62, 0.94, 0.90),
    line(0.94, 0.90, 0.60, 0.90),
    line(0.60, 0.90, 0.60, 0.62),
    arc(0.50, 0.50, 0.30, 200, 340),
    head(0.78, 0.40, 60, 0.20),
};

// A page with a folded corner and lines of text: files.
const files_shapes = [_]Shape{
    line(0.18, 0.06, 0.60, 0.06),
    line(0.60, 0.06, 0.82, 0.28),
    line(0.82, 0.28, 0.82, 0.94),
    line(0.82, 0.94, 0.18, 0.94),
    line(0.18, 0.94, 0.18, 0.06),
    line(0.60, 0.06, 0.60, 0.28),
    line(0.60, 0.28, 0.82, 0.28),
    line(0.32, 0.50, 0.68, 0.50),
    line(0.32, 0.66, 0.68, 0.66),
    line(0.32, 0.82, 0.56, 0.82),
};

// An arrow up and an arrow down: what grew and shrank since the last scan.
const changes_shapes = [_]Shape{
    line(0.30, 0.88, 0.30, 0.12),
    line(0.30, 0.12, 0.12, 0.32),
    line(0.30, 0.12, 0.48, 0.32),
    line(0.70, 0.12, 0.70, 0.88),
    line(0.70, 0.88, 0.52, 0.68),
    line(0.70, 0.88, 0.88, 0.68),
};

// Two pages, one behind the other: duplicate files.
const duplicates_shapes = [_]Shape{
    line(0.10, 0.06, 0.56, 0.06),
    line(0.10, 0.06, 0.10, 0.70),
    line(0.10, 0.70, 0.28, 0.70),
    line(0.56, 0.06, 0.56, 0.24),
    line(0.30, 0.26, 0.72, 0.26),
    line(0.72, 0.26, 0.90, 0.44),
    line(0.90, 0.44, 0.90, 0.94),
    line(0.90, 0.94, 0.30, 0.94),
    line(0.30, 0.94, 0.30, 0.26),
    line(0.44, 0.60, 0.76, 0.60),
    line(0.44, 0.76, 0.76, 0.76),
};

// Four tiles in a grid: installed apps.
const apps_shapes = squareOutline(0.10, 0.10, 0.36) ++ squareOutline(0.54, 0.10, 0.36) ++
    squareOutline(0.10, 0.54, 0.36) ++ squareOutline(0.54, 0.54, 0.36);

fn squareOutline(x: f32, y: f32, side: f32) [4]Shape {
    return .{
        line(x, y, x + side, y),
        line(x + side, y, x + side, y + side),
        line(x + side, y + side, x, y + side),
        line(x, y + side, x, y),
    };
}

// A magnifying glass: look for things to clean up.
const analyze_shapes = [_]Shape{
    arc(0.42, 0.42, 0.28, 0, 360),
    line(0.62, 0.62, 0.90, 0.90),
};

// An arrow leaving a folder level: go to the parent folder.
const up_shapes = [_]Shape{
    line(0.5, 0.90, 0.5, 0.14),
    head(0.5, 0.10, 270, 0.40),
};

// Three sliders.
const settings_shapes = [_]Shape{
    line(0.08, 0.22, 0.92, 0.22),
    dot(0.66, 0.22, 0.11),
    line(0.08, 0.50, 0.92, 0.50),
    dot(0.32, 0.50, 0.11),
    line(0.08, 0.78, 0.92, 0.78),
    dot(0.60, 0.78, 0.11),
};

// A folder outline with its tab.
const open_folder_shapes = [_]Shape{
    line(0.08, 0.22, 0.38, 0.22),
    line(0.38, 0.22, 0.48, 0.34),
    line(0.48, 0.34, 0.92, 0.34),
    line(0.92, 0.34, 0.92, 0.82),
    line(0.92, 0.82, 0.08, 0.82),
    line(0.08, 0.82, 0.08, 0.22),
};

// An eye: two lids and a pupil.
const show_shapes = [_]Shape{
    arc(0.5, 0.86, 0.56, 220, 320),
    arc(0.5, 0.14, 0.56, 40, 140),
    dot(0.5, 0.5, 0.13),
};

// Two overlapping pages.
const copy_shapes = [_]Shape{
    // Back page, only the parts the front page doesn't cover.
    line(0.34, 0.30, 0.34, 0.08),
    line(0.34, 0.08, 0.90, 0.08),
    line(0.90, 0.08, 0.90, 0.64),
    line(0.90, 0.64, 0.70, 0.64),
    // Front page.
    line(0.10, 0.30, 0.66, 0.30),
    line(0.66, 0.30, 0.66, 0.90),
    line(0.66, 0.90, 0.10, 0.90),
    line(0.10, 0.90, 0.10, 0.30),
};

// A terminal window: its frame, a > prompt and a cursor.
const terminal_shapes = [_]Shape{
    line(0.08, 0.16, 0.92, 0.16),
    line(0.92, 0.16, 0.92, 0.84),
    line(0.92, 0.84, 0.08, 0.84),
    line(0.08, 0.84, 0.08, 0.16),
    line(0.24, 0.36, 0.42, 0.50),
    line(0.42, 0.50, 0.24, 0.64),
    line(0.50, 0.66, 0.72, 0.66),
};

// A chevron pointing left: the previous page.
const previous_shapes = [_]Shape{head(0.34, 0.5, 180, 0.42)};

// A chevron pointing right: the next page.
const next_shapes = [_]Shape{head(0.66, 0.5, 0, 0.42)};

// A folder with a plus at its upper right: make a new folder.
const new_folder_shapes = [_]Shape{
    line(0.06, 0.30, 0.30, 0.30),
    line(0.30, 0.30, 0.38, 0.40),
    line(0.38, 0.40, 0.70, 0.40),
    line(0.70, 0.40, 0.70, 0.84),
    line(0.70, 0.84, 0.06, 0.84),
    line(0.06, 0.84, 0.06, 0.30),
    line(0.67, 0.22, 0.93, 0.22),
    line(0.80, 0.09, 0.80, 0.35),
};

// A page with an arrow leaving it to the right: move to the other side.
const move_files_shapes = [_]Shape{
    line(0.08, 0.14, 0.48, 0.14),
    line(0.48, 0.14, 0.48, 0.36),
    line(0.48, 0.64, 0.48, 0.86),
    line(0.48, 0.86, 0.08, 0.86),
    line(0.08, 0.86, 0.08, 0.14),
    line(0.28, 0.50, 0.90, 0.50),
    head(0.92, 0.50, 0, 0.22),
};

// Two panes side by side, each with rows: the File Manager.
const file_manager_shapes = [_]Shape{
    line(0.06, 0.14, 0.94, 0.14),
    line(0.94, 0.14, 0.94, 0.86),
    line(0.94, 0.86, 0.06, 0.86),
    line(0.06, 0.86, 0.06, 0.14),
    line(0.50, 0.14, 0.50, 0.86),
    line(0.16, 0.36, 0.40, 0.36),
    line(0.16, 0.54, 0.40, 0.54),
    line(0.60, 0.36, 0.84, 0.36),
    line(0.60, 0.54, 0.84, 0.54),
};

// A ruler with tick marks along its top edge: measure folder sizes.
const measure_shapes = [_]Shape{
    line(0.06, 0.32, 0.94, 0.32),
    line(0.94, 0.32, 0.94, 0.68),
    line(0.94, 0.68, 0.06, 0.68),
    line(0.06, 0.68, 0.06, 0.32),
    line(0.22, 0.32, 0.22, 0.46),
    line(0.36, 0.32, 0.36, 0.46),
    line(0.50, 0.32, 0.50, 0.56),
    line(0.64, 0.32, 0.64, 0.46),
    line(0.78, 0.32, 0.78, 0.46),
};

// A folder tree: a box at the top with a line down its left side and two
// boxes branching off it. Search this folder and the ones under it.
const subfolders_shapes = [_]Shape{
    line(0.06, 0.08, 0.42, 0.08),
    line(0.42, 0.08, 0.42, 0.28),
    line(0.42, 0.28, 0.06, 0.28),
    line(0.06, 0.28, 0.06, 0.08),
    line(0.20, 0.28, 0.20, 0.80),
    line(0.20, 0.46, 0.52, 0.46),
    line(0.20, 0.80, 0.52, 0.80),
    line(0.52, 0.36, 0.94, 0.36),
    line(0.94, 0.36, 0.94, 0.56),
    line(0.94, 0.56, 0.52, 0.56),
    line(0.52, 0.56, 0.52, 0.36),
    line(0.52, 0.70, 0.94, 0.70),
    line(0.94, 0.70, 0.94, 0.90),
    line(0.94, 0.90, 0.52, 0.90),
    line(0.52, 0.90, 0.52, 0.70),
};

// An X.
const close_shapes = [_]Shape{
    line(0.18, 0.18, 0.82, 0.82),
    line(0.82, 0.18, 0.18, 0.82),
};

// A drive with a scrubbing brush resting on it: Windows' Disk Cleanup.
const disk_cleanup_shapes = [_]Shape{
    // Drive.
    line(0.06, 0.62, 0.94, 0.62),
    line(0.94, 0.62, 0.94, 0.92),
    line(0.94, 0.92, 0.06, 0.92),
    line(0.06, 0.92, 0.06, 0.62),
    dot(0.80, 0.77, 0.06),
    // Brush back, handle and knob.
    line(0.40, 0.14, 0.90, 0.14),
    line(0.90, 0.14, 0.90, 0.30),
    line(0.90, 0.30, 0.40, 0.30),
    line(0.40, 0.30, 0.40, 0.14),
    line(0.40, 0.22, 0.18, 0.14),
    dot(0.12, 0.12, 0.09),
    // Bristles.
    line(0.48, 0.30, 0.48, 0.50),
    line(0.65, 0.30, 0.65, 0.50),
    line(0.82, 0.30, 0.82, 0.50),
};

// A play button: start scanning this drive.
const scan_shapes = [_]Shape{
    arc(0.5, 0.5, 0.42, 0, 360),
    line(0.40, 0.29, 0.40, 0.71),
    line(0.40, 0.71, 0.72, 0.50),
    line(0.72, 0.50, 0.40, 0.29),
};

// A page with a folded corner and a plus: a new palette.
const new_file_shapes = [_]Shape{
    line(0.18, 0.08, 0.60, 0.08),
    line(0.60, 0.08, 0.82, 0.30),
    line(0.82, 0.30, 0.82, 0.92),
    line(0.82, 0.92, 0.18, 0.92),
    line(0.18, 0.92, 0.18, 0.08),
    line(0.60, 0.08, 0.60, 0.30),
    line(0.60, 0.30, 0.82, 0.30),
    line(0.50, 0.46, 0.50, 0.78),
    line(0.34, 0.62, 0.66, 0.62),
};

/// An arrowhead at the counterclockwise end of an arc, pointing back along it.
fn arcTailHead(comptime a: Arc, size: f32) Shape {
    const radians = std.math.degreesToRadians(a.start);
    return head(a.cx + a.radius * @cos(radians), a.cy + a.radius * @sin(radians), a.start - 90 - 18, size);
}

// The refresh arrow, mirrored to turn counterclockwise: undo the changes.
const revert_arc = Arc{ .cx = 0.5, .cy = 0.54, .radius = 0.33, .start = -120, .end = 150 };
const revert_shapes = [_]Shape{
    .{ .arc = revert_arc },
    arcTailHead(revert_arc, 0.22),
};

// A check mark: use this.
const check_shapes = [_]Shape{
    line(0.12, 0.52, 0.40, 0.80),
    line(0.40, 0.80, 0.88, 0.22),
};

// A pencil, point down to the left: edit.
const edit_shapes = [_]Shape{
    line(0.304, 0.824, 0.864, 0.264),
    line(0.176, 0.696, 0.736, 0.136),
    line(0.864, 0.264, 0.736, 0.136),
    line(0.304, 0.824, 0.12, 0.88),
    line(0.176, 0.696, 0.12, 0.88),
    // The band above the eraser.
    line(0.764, 0.364, 0.636, 0.236),
};

// A waste bin with its lid: delete.
const trash_shapes = [_]Shape{
    line(0.10, 0.22, 0.90, 0.22),
    line(0.38, 0.22, 0.38, 0.10),
    line(0.38, 0.10, 0.62, 0.10),
    line(0.62, 0.10, 0.62, 0.22),
    line(0.20, 0.22, 0.26, 0.90),
    line(0.26, 0.90, 0.74, 0.90),
    line(0.74, 0.90, 0.80, 0.22),
    line(0.42, 0.36, 0.42, 0.76),
    line(0.58, 0.36, 0.58, 0.76),
};

// A crescent: one circle with a second circle cut out of its upper right.
// The arcs end where the two circles cross.
const moon_shapes = [_]Shape{
    arc(0.5, 0.5, 0.38, 6.97, 263.03),
    arc(0.68, 0.32, 0.30, 48.90, 221.10),
};

// A circle with eight rays.
const sun_shapes = blk: {
    var list: [9]Shape = undefined;
    list[0] = arc(0.5, 0.5, 0.20, 0, 360);
    for (1..9) |i| {
        const angle = std.math.degreesToRadians(@as(f32, @floatFromInt(i - 1)) * 45);
        list[i] = line(0.5 + 0.31 * @cos(angle), 0.5 + 0.31 * @sin(angle), 0.5 + 0.44 * @cos(angle), 0.5 + 0.44 * @sin(angle));
    }
    break :blk list;
};

// Half sun, half moon, apart, with a dotted line between: follow Windows.
const system_theme_shapes = blk: {
    var list: [11]Shape = undefined;
    // Left: half a sun, with three rays.
    list[0] = arc(0.42, 0.5, 0.22, 90, 270);
    for (1..4, [_]f32{ 135, 180, 225 }) |i, degrees| {
        const angle = std.math.degreesToRadians(degrees);
        list[i] = line(0.42 + 0.30 * @cos(angle), 0.5 + 0.30 * @sin(angle), 0.42 + 0.40 * @cos(angle), 0.5 + 0.40 * @sin(angle));
    }
    // Right: half a crescent. The inner arc meets the outer one at its
    // ends, (0.58, 0.28) and (0.58, 0.72).
    list[4] = arc(0.58, 0.5, 0.22, -90, 90);
    list[5] = arc(0.3175, 0.5, 0.3425, -39.97, 39.97);
    // The dotted split.
    for (6..11) |i| {
        const top = 0.06 + @as(f32, @floatFromInt(i - 6)) * 0.2;
        list[i] = line(0.5, top, 0.5, top + 0.08);
    }
    break :blk list;
};

// A small treemap: a box split into four rectangles of different sizes.
const squares_shapes = [_]Shape{
    line(0.10, 0.14, 0.90, 0.14),
    line(0.90, 0.14, 0.90, 0.86),
    line(0.90, 0.86, 0.10, 0.86),
    line(0.10, 0.86, 0.10, 0.14),
    line(0.56, 0.14, 0.56, 0.86),
    line(0.56, 0.58, 0.90, 0.58),
    line(0.74, 0.58, 0.74, 0.86),
};

// Three packed circles of different sizes, touching.
const circles_shapes = [_]Shape{
    arc(0.38, 0.56, 0.30, 0, 360),
    arc(0.77, 0.29, 0.17, 0, 360),
    arc(0.78, 0.74, 0.12, 0, 360),
};

// A ball: an outline, a shading arc along the lower right, and a light
// spot at the upper left.
const spheres_shapes = [_]Shape{
    arc(0.5, 0.5, 0.40, 0, 360),
    arc(0.5, 0.5, 0.28, 10, 80),
    dot(0.37, 0.37, 0.08),
};

fn inUnitSquare(x: f32, y: f32) bool {
    return x >= 0 and x <= 1 and y >= 0 and y <= 1;
}

test "every icon has shapes that stay inside the unit square" {
    for (std.enums.values(Icon)) |icon| {
        const list = icon.shapes();
        try std.testing.expect(list.len > 0);
        for (list) |shape| {
            switch (shape) {
                .line => |l| try std.testing.expect(inUnitSquare(l.x1, l.y1) and inUnitSquare(l.x2, l.y2)),
                .arc => |a| {
                    try std.testing.expect(a.start < a.end);
                    // Check points along the drawn part of the circle.
                    var step: f32 = 0;
                    while (step <= 1) : (step += 0.05) {
                        const angle = std.math.degreesToRadians(a.start + (a.end - a.start) * step);
                        try std.testing.expect(inUnitSquare(a.cx + a.radius * @cos(angle), a.cy + a.radius * @sin(angle)));
                    }
                },
                .dot => |d| {
                    try std.testing.expect(inUnitSquare(d.cx - d.radius, d.cy - d.radius));
                    try std.testing.expect(inUnitSquare(d.cx + d.radius, d.cy + d.radius));
                },
                .head => |h| for (headLines(h)) |l| {
                    try std.testing.expect(inUnitSquare(l.x1, l.y1) and inUnitSquare(l.x2, l.y2));
                },
            }
        }
    }
}

test "an arrowhead's strokes trail behind the tip" {
    // Pointing down: both strokes go up from the tip, one to each side.
    const lines = headLines(.{ .x = 0.5, .y = 0.5, .direction = 90, .size = 0.2 });
    try std.testing.expect(lines[0].y2 < 0.5 and lines[1].y2 < 0.5);
    try std.testing.expect((lines[0].x2 - 0.5) * (lines[1].x2 - 0.5) < 0);
}
