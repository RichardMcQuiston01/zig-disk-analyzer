//! Disk Usage Analyzer — entry point.
//!
//! Opens a resizable window, builds the app, and runs the render loop. The
//! heavy work (scanning) happens on a background thread owned by the app, so
//! the UI stays responsive and fills in live as the scan progresses.

const std = @import("std");
const Io = std.Io;
const rl = @import("raylib.zig");
const ui = @import("ui.zig");

const base_width = 1200;
const base_height = 760;
const base_min_width = 880;
const base_min_height = 560;

/// On a high-DPI display the UI is drawn larger (see `Typography`), so the
/// window has to grow by the same factor or everything would be cramped.
/// The size is capped to the monitor, and the window is re-centered.
fn fitWindowToDisplayScale() void {
    const scale = rl.windowScaleDpi();
    const monitor = rl.currentMonitorArea();
    // Leave room for the taskbar and title bar.
    const max_w: f32 = @as(f32, @floatFromInt(monitor.width)) * 0.92;
    const max_h: f32 = @as(f32, @floatFromInt(monitor.height)) * 0.86;
    const usable = monitor.width > 0 and monitor.height > 0;

    const scaled = struct {
        fn dim(base: i32, factor: f32, limit: f32, limited: bool) i32 {
            const want = @as(f32, @floatFromInt(base)) * factor;
            return @intFromFloat(@round(if (limited) @min(want, limit) else want));
        }
    };
    const width = scaled.dim(base_width, scale, max_w, usable);
    const height = scaled.dim(base_height, scale, max_h, usable);
    rl.setWindowMinSize(@min(width, scaled.dim(base_min_width, scale, max_w, usable)), @min(height, scaled.dim(base_min_height, scale, max_h, usable)));

    if (scale > 1.0) {
        rl.setWindowSize(width, height);
        if (usable) {
            rl.setWindowPosition(
                monitor.x + @divTrunc(monitor.width - width, 2),
                monitor.y + @divTrunc(monitor.height - height, 2),
            );
        }
    }
}

pub fn main() !void {
    var debug_allocator: std.heap.DebugAllocator(.{}) = .init;
    defer _ = debug_allocator.deinit();
    const gpa = debug_allocator.allocator();

    // One io instance for drive enumeration on the main thread. Each scan
    // spawns its own io on its worker thread.
    var threaded = Io.Threaded.init(gpa, .{});
    defer threaded.deinit();
    const io = threaded.io();

    rl.setConfigFlags(rl.flag_window_resizable | rl.flag_vsync_hint | rl.flag_msaa_4x_hint);
    rl.initWindow(base_width, base_height, "Disk Usage Analyzer");
    defer rl.closeWindow();
    fitWindowToDisplayScale();
    rl.setTargetFps(60);
    rl.setExitKey(rl.key_null); // don't close the window on ESC

    var app = try ui.App.init(gpa, io);
    defer app.deinit();

    while (!rl.windowShouldClose()) {
        app.frame();
    }
}
