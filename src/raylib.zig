//! Minimal raylib binding via the stable C ABI.
//!
//! We declare only the raylib functions this app uses, as `extern` C
//! functions, rather than depending on a third-party Zig binding. raylib's C
//! ABI is very stable across versions, so this decouples the app from Zig
//! binding-version churn. Struct layouts match raylib 5.5's `raylib.h`. The
//! library itself is linked by `build.zig`.

pub const Color = extern struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,
};

pub const Vector2 = extern struct {
    x: f32,
    y: f32,
};

pub const Rectangle = extern struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
};

pub const Image = extern struct {
    data: ?*anyopaque,
    width: c_int,
    height: c_int,
    mipmaps: c_int,
    format: c_int,
};

pub const Texture = extern struct {
    id: c_uint,
    width: c_int,
    height: c_int,
    mipmaps: c_int,
    format: c_int,
};

pub const GlyphInfo = extern struct {
    value: c_int,
    offset_x: c_int,
    offset_y: c_int,
    advance_x: c_int,
    image: Image,
};

pub const Font = extern struct {
    base_size: c_int,
    glyph_count: c_int,
    glyph_padding: c_int,
    texture: Texture,
    recs: ?[*]Rectangle,
    glyphs: ?[*]GlyphInfo,
};

// ConfigFlags bit values (raylib 4.x/5.x, stable).
pub const flag_vsync_hint: c_uint = 0x00000040;
pub const flag_window_resizable: c_uint = 0x00000004;
pub const flag_msaa_4x_hint: c_uint = 0x00000020;
pub const flag_window_highdpi: c_uint = 0x00002000;

pub const mouse_button_left: c_int = 0;
pub const mouse_button_right: c_int = 1;
pub const key_null: c_int = 0;
pub const key_escape: c_int = 256;
pub const key_f2: c_int = 291;
pub const key_f5: c_int = 294;
pub const key_f6: c_int = 295;
pub const key_f7: c_int = 296;
pub const key_a: c_int = 65;
pub const key_c: c_int = 67;
pub const key_v: c_int = 86;
pub const key_x: c_int = 88;
pub const key_enter: c_int = 257;
pub const key_tab: c_int = 258;
pub const key_space: c_int = 32;
pub const key_backspace: c_int = 259;
pub const key_kp_enter: c_int = 335;
pub const key_left_control: c_int = 341;
pub const key_right_control: c_int = 345;
pub const key_left_alt: c_int = 342;
pub const key_right_alt: c_int = 346;
pub const key_left_super: c_int = 343;
pub const key_right_super: c_int = 347;
pub const key_comma: c_int = 44;
pub const key_e: c_int = 69;
pub const key_f: c_int = 70;
pub const key_z: c_int = 90;
pub const key_h: c_int = 72;
pub const key_q: c_int = 81;
pub const key_t: c_int = 84;
pub const key_right: c_int = 262;
pub const key_left: c_int = 263;
pub const key_down: c_int = 264;
pub const key_up: c_int = 265;
pub const key_delete: c_int = 261;
pub const key_page_up: c_int = 266;
pub const key_page_down: c_int = 267;
pub const key_home: c_int = 268;
pub const key_end: c_int = 269;
pub const key_f10: c_int = 299;
pub const key_left_shift: c_int = 340;
pub const key_right_shift: c_int = 344;
pub const key_menu: c_int = 348;

pub const texture_filter_point: c_int = 0;
pub const texture_filter_bilinear: c_int = 1;

// --- extern C declarations ---------------------------------------------------

extern fn InitWindow(width: c_int, height: c_int, title: [*:0]const u8) void;
extern fn CloseWindow() void;
extern fn WindowShouldClose() bool;
extern fn SetTargetFPS(fps: c_int) void;
extern fn SetConfigFlags(flags: c_uint) void;
extern fn GetWindowScaleDPI() Vector2;
extern fn SetWindowSize(width: c_int, height: c_int) void;
extern fn SetWindowPosition(x: c_int, y: c_int) void;
extern fn GetCurrentMonitor() c_int;
extern fn GetMonitorWidth(monitor: c_int) c_int;
extern fn GetMonitorHeight(monitor: c_int) c_int;
extern fn GetMonitorPosition(monitor: c_int) Vector2;
extern fn SetExitKey(key: c_int) void;
extern fn SetWindowMinSize(width: c_int, height: c_int) void;

extern fn BeginDrawing() void;
extern fn EndDrawing() void;
extern fn ClearBackground(color: Color) void;
extern fn GetScreenWidth() c_int;
extern fn GetScreenHeight() c_int;
extern fn GetTime() f64;

extern fn DrawRectangle(x: c_int, y: c_int, w: c_int, h: c_int, color: Color) void;
extern fn DrawRectangleRec(rec: Rectangle, color: Color) void;
extern fn DrawRectangleLinesEx(rec: Rectangle, thick: f32, color: Color) void;
extern fn DrawRectangleRounded(rec: Rectangle, roundness: f32, segments: c_int, color: Color) void;
extern fn DrawRectangleRoundedLinesEx(rec: Rectangle, roundness: f32, segments: c_int, line_thick: f32, color: Color) void;
extern fn DrawLineEx(start: Vector2, end: Vector2, thick: f32, color: Color) void;
extern fn DrawCircleV(center: Vector2, radius: f32, color: Color) void;
extern fn DrawRectangleGradientV(x: c_int, y: c_int, w: c_int, h: c_int, top: Color, bottom: Color) void;
extern fn DrawRectangleGradientH(x: c_int, y: c_int, w: c_int, h: c_int, left: Color, right: Color) void;
extern fn DrawRing(center: Vector2, inner_radius: f32, outer_radius: f32, start_angle: f32, end_angle: f32, segments: c_int, color: Color) void;

extern fn GetFontDefault() Font;
extern fn LoadFontEx(file_name: [*:0]const u8, font_size: c_int, codepoints: ?[*]c_int, codepoint_count: c_int) Font;
extern fn IsFontValid(font: Font) bool;
extern fn UnloadFont(font: Font) void;
extern fn DrawTextEx(font: Font, text: [*:0]const u8, position: Vector2, font_size: f32, spacing: f32, tint: Color) void;
extern fn MeasureTextEx(font: Font, text: [*:0]const u8, font_size: f32, spacing: f32) Vector2;
extern fn SetTextureFilter(texture: Texture, filter: c_int) void;

extern fn GetMousePosition() Vector2;
extern fn IsMouseButtonPressed(button: c_int) bool;
extern fn IsMouseButtonDown(button: c_int) bool;
extern fn GetMouseWheelMove() f32;
extern fn GetMouseDelta() Vector2;
extern fn IsKeyPressed(key: c_int) bool;
extern fn IsKeyPressedRepeat(key: c_int) bool;
extern fn IsKeyDown(key: c_int) bool;
extern fn GetCharPressed() c_int;
extern fn GetClipboardText() ?[*:0]const u8;
const FilePathList = extern struct {
    capacity: c_uint,
    count: c_uint,
    paths: [*][*:0]u8,
};
extern fn IsFileDropped() bool;
extern fn LoadDroppedFiles() FilePathList;
extern fn UnloadDroppedFiles(files: FilePathList) void;
extern fn CheckCollisionPointRec(point: Vector2, rec: Rectangle) bool;

extern fn BeginScissorMode(x: c_int, y: c_int, w: c_int, h: c_int) void;
extern fn EndScissorMode() void;
extern fn Fade(color: Color, alpha: f32) Color;

extern fn GetWindowHandle() ?*anyopaque;
extern fn OpenURL(url: [*:0]const u8) void;
extern fn SetClipboardText(text: [*:0]const u8) void;
extern fn FileExists(file_name: [*:0]const u8) bool;
extern fn MakeDirectory(dir_path: [*:0]const u8) c_int;
extern fn GetApplicationDirectory() [*:0]const u8;
extern fn LoadFileText(file_name: [*:0]const u8) ?[*:0]u8;
extern fn UnloadFileText(text: [*:0]u8) void;
extern fn SaveFileText(file_name: [*:0]const u8, text: [*:0]u8) bool;

// --- ergonomic Zig wrappers --------------------------------------------------

pub fn initWindow(width: i32, height: i32, title: [*:0]const u8) void {
    InitWindow(@intCast(width), @intCast(height), title);
}
pub fn closeWindow() void {
    CloseWindow();
}
pub fn windowShouldClose() bool {
    return WindowShouldClose();
}
pub fn setTargetFps(fps: i32) void {
    SetTargetFPS(@intCast(fps));
}
pub fn setConfigFlags(flags: c_uint) void {
    SetConfigFlags(flags);
}
pub fn setExitKey(key: c_int) void {
    SetExitKey(key);
}
pub fn setWindowMinSize(width: i32, height: i32) void {
    SetWindowMinSize(@intCast(width), @intCast(height));
}
/// The display scale of the monitor the window is on: 1.0 at 100%, 1.5 at
/// 150%, and so on. Clamped to a sane range in case the system reports junk.
pub fn windowScaleDpi() f32 {
    const scale = GetWindowScaleDPI().x;
    if (!(scale >= 1.0)) return 1.0; // also catches NaN
    return @min(scale, 4.0);
}
pub fn setWindowSize(width: i32, height: i32) void {
    SetWindowSize(@intCast(width), @intCast(height));
}
pub fn setWindowPosition(x: i32, y: i32) void {
    SetWindowPosition(@intCast(x), @intCast(y));
}
pub const MonitorArea = struct { x: i32, y: i32, width: i32, height: i32 };
/// Position and size, in pixels, of the monitor the window is on.
pub fn currentMonitorArea() MonitorArea {
    const monitor = GetCurrentMonitor();
    const pos = GetMonitorPosition(monitor);
    return .{
        .x = @intFromFloat(pos.x),
        .y = @intFromFloat(pos.y),
        .width = @intCast(GetMonitorWidth(monitor)),
        .height = @intCast(GetMonitorHeight(monitor)),
    };
}

pub fn beginDrawing() void {
    BeginDrawing();
}
pub fn endDrawing() void {
    EndDrawing();
}
pub fn clearBackground(color: Color) void {
    ClearBackground(color);
}
pub fn screenWidth() i32 {
    return @intCast(GetScreenWidth());
}
pub fn screenHeight() i32 {
    return @intCast(GetScreenHeight());
}
/// Seconds since the window was opened.
pub fn time() f64 {
    return GetTime();
}

pub fn drawRectangle(x: i32, y: i32, w: i32, h: i32, color: Color) void {
    DrawRectangle(@intCast(x), @intCast(y), @intCast(w), @intCast(h), color);
}
pub fn drawRectangleRec(rec: Rectangle, color: Color) void {
    DrawRectangleRec(rec, color);
}
pub fn drawRectangleLines(rec: Rectangle, thick: f32, color: Color) void {
    DrawRectangleLinesEx(rec, thick, color);
}
pub fn drawRectangleRounded(rec: Rectangle, roundness: f32, segments: i32, color: Color) void {
    DrawRectangleRounded(rec, roundness, @intCast(segments), color);
}
pub fn drawRectangleRoundedLines(rec: Rectangle, roundness: f32, segments: i32, thick: f32, color: Color) void {
    DrawRectangleRoundedLinesEx(rec, roundness, @intCast(segments), thick, color);
}
pub fn drawLine(start: Vector2, end: Vector2, thick: f32, color: Color) void {
    DrawLineEx(start, end, thick, color);
}
pub fn drawCircle(center: Vector2, radius: f32, color: Color) void {
    DrawCircleV(center, radius, color);
}
/// Part of a circle's outline, `thick` pixels wide. Angles are in degrees,
/// 0 pointing right and growing clockwise on screen.
pub fn drawArc(center: Vector2, radius: f32, start_angle: f32, end_angle: f32, thick: f32, color: Color) void {
    DrawRing(center, radius - thick / 2, radius + thick / 2, start_angle, end_angle, 32, color);
}

pub fn fontDefault() Font {
    return GetFontDefault();
}
/// Load a TTF/OTF at an exact pixel size with the given code points.
pub fn loadFontEx(file_name: [*:0]const u8, pixel_size: i32, codepoints: []c_int) Font {
    return LoadFontEx(file_name, @intCast(pixel_size), codepoints.ptr, @intCast(codepoints.len));
}
pub fn isFontValid(font: Font) bool {
    return IsFontValid(font);
}
pub fn unloadFont(font: Font) void {
    UnloadFont(font);
}
pub fn drawTextEx(font: Font, text: [*:0]const u8, position: Vector2, font_size: f32, spacing: f32, tint: Color) void {
    DrawTextEx(font, text, position, font_size, spacing, tint);
}
pub fn measureTextEx(font: Font, text: [*:0]const u8, font_size: f32, spacing: f32) Vector2 {
    return MeasureTextEx(font, text, font_size, spacing);
}
pub fn setTextureFilter(texture: Texture, filter: c_int) void {
    SetTextureFilter(texture, filter);
}

pub fn mousePosition() Vector2 {
    return GetMousePosition();
}
pub fn mousePressedLeft() bool {
    return IsMouseButtonPressed(mouse_button_left);
}
pub fn mouseDownLeft() bool {
    return IsMouseButtonDown(mouse_button_left);
}
pub fn mouseMoved() bool {
    const d = GetMouseDelta();
    return d.x != 0 or d.y != 0;
}
pub fn mouseWheel() f32 {
    return GetMouseWheelMove();
}
pub fn keyPressed(key: c_int) bool {
    return IsKeyPressed(key);
}
pub fn pointInRect(point: Vector2, rec: Rectangle) bool {
    return CheckCollisionPointRec(point, rec);
}

pub fn beginScissor(x: i32, y: i32, w: i32, h: i32) void {
    BeginScissorMode(@intCast(x), @intCast(y), @intCast(w), @intCast(h));
}
pub fn endScissor() void {
    EndScissorMode();
}
pub fn fade(color: Color, alpha: f32) Color {
    return Fade(color, alpha);
}

pub fn mousePressedRight() bool {
    return IsMouseButtonPressed(mouse_button_right);
}
/// Native window handle (HWND on Windows).
pub fn windowHandle() ?*anyopaque {
    return GetWindowHandle();
}
/// Open a URL or path with the system's default handler.
/// Put UTF-8 `text` on the system clipboard.
pub fn setClipboardText(text: [*:0]const u8) void {
    SetClipboardText(text);
}
pub fn openUrl(url: [*:0]const u8) void {
    OpenURL(url);
}

pub fn fileExists(file_name: [*:0]const u8) bool {
    return FileExists(file_name);
}
/// Create a folder and any missing above it. True if it exists afterwards.
pub fn makeDirectory(dir_path: [*:0]const u8) bool {
    return MakeDirectory(dir_path) == 0;
}
/// Directory of the running executable, with a trailing path separator.
pub fn applicationDirectory() [*:0]const u8 {
    return GetApplicationDirectory();
}
/// Read a text file. Free the result with `unloadFileText`.
pub fn loadFileText(file_name: [*:0]const u8) ?[*:0]u8 {
    return LoadFileText(file_name);
}
pub fn unloadFileText(text: [*:0]u8) void {
    UnloadFileText(text);
}
pub fn saveFileText(file_name: [*:0]const u8, text: [:0]u8) bool {
    return SaveFileText(file_name, text.ptr);
}

pub fn drawGradientV(x: i32, y: i32, w: i32, h: i32, top: Color, bottom: Color) void {
    DrawRectangleGradientV(@intCast(x), @intCast(y), @intCast(w), @intCast(h), top, bottom);
}
pub fn drawGradientH(x: i32, y: i32, w: i32, h: i32, left: Color, right: Color) void {
    DrawRectangleGradientH(@intCast(x), @intCast(y), @intCast(w), @intCast(h), left, right);
}
/// True on the first press and again while the key is held (auto-repeat).
pub fn keyPressedOrRepeat(key: c_int) bool {
    return IsKeyPressed(key) or IsKeyPressedRepeat(key);
}
pub fn keyDown(key: c_int) bool {
    return IsKeyDown(key);
}
/// The next typed character (a Unicode code point), or 0 when none is left
/// this frame.
pub fn charPressed() u21 {
    const c = GetCharPressed();
    return if (c > 0 and c <= 0x10FFFF) @intCast(c) else 0;
}
pub fn clipboardText() ?[*:0]const u8 {
    return GetClipboardText();
}

/// Files dropped onto the window this frame. Call `deinit` when done.
pub const DroppedFiles = struct {
    list: FilePathList,

    pub fn paths(self: *const DroppedFiles) []const [*:0]u8 {
        return self.list.paths[0..self.list.count];
    }
    pub fn deinit(self: DroppedFiles) void {
        UnloadDroppedFiles(self.list);
    }
};
pub fn droppedFiles() ?DroppedFiles {
    if (!IsFileDropped()) return null;
    return .{ .list = LoadDroppedFiles() };
}

pub fn rgb(r: u8, g: u8, b: u8) Color {
    return .{ .r = r, .g = g, .b = b, .a = 255 };
}
