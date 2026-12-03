//! Export a scanned folder as a compact JSON summary.
//!
//! The full tree can hold millions of files, far too many to hand to a person
//! or an AI assistant. The export keeps only what explains where the space
//! went: folders above a size cutoff (nested), the largest files in each, the
//! newest file date in each, and a breakdown by file type. Everything below
//! the cutoffs is rolled into counts and byte totals, so the numbers still
//! add up.
//!
//! Pure: it reads a finished `Node` tree and appends text to a buffer, with
//! no raylib or filesystem, so it is unit-testable. Only call it once the scan
//! has stopped, because it reads `size` and `children` without the scan lock.

const std = @import("std");
const model = @import("model.zig");
const format = @import("format.zig");

const Node = model.Node;

pub const Options = struct {
    /// Folders at least this large get their own entry.
    min_folder_bytes: u64 = 100 * 1024 * 1024,
    /// Files at least this large are listed by name.
    min_file_bytes: u64 = 10 * 1024 * 1024,
    max_files_per_folder: usize = 15,
    max_types_per_folder: usize = 5,
    /// When the export was made, in Unix seconds. 0 leaves the date out.
    exported_at: i64 = 0,
};

pub const format_version = 1;

/// Explains the fields to whoever (or whatever) reads the file.
const about_text =
    "Disk usage summary for one folder. Sizes are file sizes in bytes, with a readable copy in 'size'. " ++
    "'folders' nests only the subfolders at or above min_folder_bytes; 'small_folders' totals the rest. " ++
    "'largest_files' lists files directly in that folder at or above min_file_bytes; 'other_files' totals the rest. " ++
    "'file_count', 'folder_count', 'newest_file' and 'types' cover the folder's whole subtree. " ++
    "'newest_file' is the latest modified date of any file inside, so an old date suggests the folder is no longer in use. " ++
    "Links and junctions are not followed and count as 0 bytes.";

const TypeStat = struct {
    bytes: u64 = 0,
    files: u64 = 0,
};

const TypeMap = std.StringHashMapUnmanaged(TypeStat);

const NamedType = struct {
    ext: []const u8,
    stat: TypeStat,
};

/// What the export says about one folder at or above the cutoff.
const Summary = struct {
    node: *const Node,
    // Whole subtree.
    file_count: u64 = 0,
    folder_count: u64 = 0,
    newest_file: i64 = 0,
    types: TypeMap = .empty,
    // Direct children.
    big_folders: std.ArrayList(*Summary) = .empty,
    small_folder_count: u64 = 0,
    small_folder_bytes: u64 = 0,
    big_files: std.ArrayList(*const Node) = .empty,
    other_file_count: u64 = 0,
    other_file_bytes: u64 = 0,
};

/// Append the JSON summary of `root` to `out`. `root_path` is shown as the
/// top folder's name. Temporary memory comes from `gpa` and is freed before
/// returning; only `out` keeps what was written.
pub fn writeJson(
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root: *const Node,
    root_path: []const u8,
    options: Options,
) !void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const summary = try summarize(arena, root, options);

    try out.appendSlice(gpa, "{\"tool\":\"diskmosaic\"");
    try out.print(gpa, ",\"format_version\":{d}", .{format_version});
    if (options.exported_at > 0) {
        var date_buf: [10]u8 = undefined;
        try out.print(gpa, ",\"exported_on\":\"{s}\"", .{dateString(&date_buf, options.exported_at)});
    }
    try out.print(gpa, ",\"min_folder_bytes\":{d},\"min_file_bytes\":{d}", .{ options.min_folder_bytes, options.min_file_bytes });
    try out.appendSlice(gpa, ",\n\"about\":");
    try writeString(gpa, out, about_text);
    try out.appendSlice(gpa, ",\n\"root\":");
    try writeFolder(gpa, arena, out, summary, root_path, 0, options);
    try out.appendSlice(gpa, "\n}\n");
}

// --- gathering ---------------------------------------------------------------

fn summarize(arena: std.mem.Allocator, node: *const Node, options: Options) !*Summary {
    const summary = try arena.create(Summary);
    summary.* = .{ .node = node };

    for (node.children.items) |child| {
        if (child.is_dir) {
            summary.folder_count += 1;
            if (child.size >= options.min_folder_bytes) {
                const sub = try summarize(arena, child, options);
                try summary.big_folders.append(arena, sub);
                try absorb(arena, summary, sub);
            } else {
                summary.small_folder_count += 1;
                summary.small_folder_bytes += child.size;
                try accumulate(arena, summary, child);
            }
        } else {
            try countFile(arena, summary, child);
            if (child.size >= options.min_file_bytes) {
                try summary.big_files.append(arena, child);
            } else {
                summary.other_file_count += 1;
                summary.other_file_bytes += child.size;
            }
        }
    }

    std.mem.sort(*Summary, summary.big_folders.items, {}, summaryLargerFirst);
    std.mem.sort(*const Node, summary.big_files.items, {}, nodeLargerFirst);
    // Files past the per-folder limit join the unnamed total.
    if (summary.big_files.items.len > options.max_files_per_folder) {
        for (summary.big_files.items[options.max_files_per_folder..]) |file| {
            summary.other_file_count += 1;
            summary.other_file_bytes += file.size;
        }
        summary.big_files.shrinkRetainingCapacity(options.max_files_per_folder);
    }
    return summary;
}

/// Add everything under `folder` (a folder below the cutoff) to `into`.
fn accumulate(arena: std.mem.Allocator, into: *Summary, folder: *const Node) !void {
    for (folder.children.items) |child| {
        if (child.is_dir) {
            into.folder_count += 1;
            try accumulate(arena, into, child);
        } else {
            try countFile(arena, into, child);
        }
    }
}

fn countFile(arena: std.mem.Allocator, into: *Summary, file: *const Node) !void {
    into.file_count += 1;
    into.newest_file = @max(into.newest_file, file.modified);

    var ext_buf: [max_ext_len + 1]u8 = undefined;
    const ext = extensionOf(file.name, &ext_buf);
    const slot = try into.types.getOrPut(arena, ext);
    if (!slot.found_existing) {
        // The lookup key lives in a stack buffer; keep our own copy.
        slot.key_ptr.* = try arena.dupe(u8, ext);
        slot.value_ptr.* = .{};
    }
    slot.value_ptr.bytes += file.size;
    slot.value_ptr.files += 1;
}

/// Fold a subfolder's whole-subtree totals into its parent.
fn absorb(arena: std.mem.Allocator, into: *Summary, sub: *const Summary) !void {
    into.file_count += sub.file_count;
    into.folder_count += sub.folder_count;
    into.newest_file = @max(into.newest_file, sub.newest_file);

    var it = sub.types.iterator();
    while (it.next()) |entry| {
        // Keys are arena-owned already, so they can be shared.
        const slot = try into.types.getOrPut(arena, entry.key_ptr.*);
        if (!slot.found_existing) slot.value_ptr.* = .{};
        slot.value_ptr.bytes += entry.value_ptr.bytes;
        slot.value_ptr.files += entry.value_ptr.files;
    }
}

const max_ext_len = 10;
const no_extension = "(none)";

/// The lowercased extension with its dot, like `.log`. Names with no
/// extension, or with one that is too long, all digits (a version number such
/// as `lib.so.1`), or not plain letters and digits, all share `(none)`.
fn extensionOf(name: []const u8, buf: *[max_ext_len + 1]u8) []const u8 {
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return no_extension;
    const ext = name[dot + 1 ..];
    if (dot == 0 or ext.len == 0 or ext.len > max_ext_len) return no_extension;
    buf[0] = '.';
    var has_letter = false;
    for (ext, 0..) |c, i| {
        if (!std.ascii.isAlphanumeric(c)) return no_extension;
        if (std.ascii.isAlphabetic(c)) has_letter = true;
        buf[i + 1] = std.ascii.toLower(c);
    }
    if (!has_letter) return no_extension;
    return buf[0 .. ext.len + 1];
}

fn summaryLargerFirst(_: void, a: *Summary, b: *Summary) bool {
    return a.node.size > b.node.size;
}

fn nodeLargerFirst(_: void, a: *const Node, b: *const Node) bool {
    return a.size > b.size;
}

fn typeLargerFirst(_: void, a: NamedType, b: NamedType) bool {
    if (a.stat.bytes != b.stat.bytes) return a.stat.bytes > b.stat.bytes;
    // Stable output when sizes tie (hash map order is arbitrary).
    return std.mem.lessThan(u8, a.ext, b.ext);
}

// --- writing -----------------------------------------------------------------

fn writeFolder(
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    out: *std.ArrayList(u8),
    summary: *const Summary,
    name: []const u8,
    depth: usize,
    options: Options,
) !void {
    var size_buf: [32]u8 = undefined;
    var date_buf: [10]u8 = undefined;

    // One folder per line, indented by depth, so the file is readable in a
    // text editor without spending much on whitespace.
    try out.append(gpa, '\n');
    try out.appendNTimes(gpa, ' ', depth);
    try out.appendSlice(gpa, "{\"name\":");
    try writeString(gpa, out, name);
    try out.print(gpa, ",\"bytes\":{d},\"size\":\"{s}\"", .{ summary.node.size, format.bytes(&size_buf, summary.node.size) });
    try out.print(gpa, ",\"file_count\":{d},\"folder_count\":{d}", .{ summary.file_count, summary.folder_count });
    if (summary.newest_file > 0) {
        try out.print(gpa, ",\"newest_file\":\"{s}\"", .{dateString(&date_buf, summary.newest_file)});
    }
    if (summary.node.unreadable) try out.appendSlice(gpa, ",\"unreadable\":true");

    // File types, largest first.
    var types: std.ArrayList(NamedType) = .empty;
    var it = summary.types.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.bytes == 0) continue;
        try types.append(arena, .{ .ext = entry.key_ptr.*, .stat = entry.value_ptr.* });
    }
    std.mem.sort(NamedType, types.items, {}, typeLargerFirst);
    const shown_types = types.items[0..@min(types.items.len, options.max_types_per_folder)];
    if (shown_types.len > 0) {
        try out.appendSlice(gpa, ",\"types\":[");
        for (shown_types, 0..) |t, i| {
            if (i > 0) try out.append(gpa, ',');
            try out.appendSlice(gpa, "{\"ext\":");
            try writeString(gpa, out, t.ext);
            try out.print(gpa, ",\"size\":\"{s}\",\"files\":{d}}}", .{ format.bytes(&size_buf, t.stat.bytes), t.stat.files });
        }
        try out.append(gpa, ']');
    }

    if (summary.big_files.items.len > 0) {
        try out.appendSlice(gpa, ",\"largest_files\":[");
        for (summary.big_files.items, 0..) |file, i| {
            if (i > 0) try out.append(gpa, ',');
            try out.appendSlice(gpa, "{\"name\":");
            try writeString(gpa, out, file.name);
            try out.print(gpa, ",\"size\":\"{s}\"", .{format.bytes(&size_buf, file.size)});
            if (file.modified > 0) {
                try out.print(gpa, ",\"modified\":\"{s}\"", .{dateString(&date_buf, file.modified)});
            }
            try out.append(gpa, '}');
        }
        try out.append(gpa, ']');
    }
    if (summary.other_file_count > 0) {
        try out.print(gpa, ",\"other_files\":{{\"count\":{d},\"size\":\"{s}\"}}", .{
            summary.other_file_count,
            format.bytes(&size_buf, summary.other_file_bytes),
        });
    }
    if (summary.small_folder_count > 0) {
        try out.print(gpa, ",\"small_folders\":{{\"count\":{d},\"size\":\"{s}\"}}", .{
            summary.small_folder_count,
            format.bytes(&size_buf, summary.small_folder_bytes),
        });
    }

    if (summary.big_folders.items.len > 0) {
        try out.appendSlice(gpa, ",\"folders\":[");
        for (summary.big_folders.items, 0..) |sub, i| {
            if (i > 0) try out.append(gpa, ',');
            try writeFolder(gpa, arena, out, sub, sub.node.name, depth + 1, options);
        }
        try out.append(gpa, ']');
    }
    try out.append(gpa, '}');
}

/// Write `text` as a JSON string. File names on Windows can hold bytes that
/// are not valid UTF-8; those names are written with `?` for every non-ASCII
/// byte so the file as a whole stays valid JSON.
fn writeString(gpa: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    const valid = std.unicode.utf8ValidateSlice(text);
    try out.append(gpa, '"');
    for (text) |c| {
        switch (c) {
            '"' => try out.appendSlice(gpa, "\\\""),
            '\\' => try out.appendSlice(gpa, "\\\\"),
            '\n' => try out.appendSlice(gpa, "\\n"),
            '\r' => try out.appendSlice(gpa, "\\r"),
            '\t' => try out.appendSlice(gpa, "\\t"),
            0...8, 11, 12, 14...31, 127 => try out.print(gpa, "\\u{x:0>4}", .{c}),
            else => try out.append(gpa, if (c >= 0x80 and !valid) '?' else c),
        }
    }
    try out.append(gpa, '"');
}

/// `YYYY-MM-DD` (UTC) for a Unix time in seconds.
pub fn dateString(buf: *[10]u8, unix_seconds: i64) []const u8 {
    const secs: u64 = if (unix_seconds > 0) @intCast(unix_seconds) else 0;
    const epoch_seconds = std.time.epoch.EpochSeconds{ .secs = secs };
    const year_day = epoch_seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{
        @as(u32, year_day.year),
        @as(u32, month_day.month.numeric()),
        @as(u32, month_day.day_index) + 1,
    }) catch buf[0..0];
}

/// A file name for the export: `diskmosaic-export-<folder>-<date>.json`, using
/// only characters every filesystem accepts.
pub fn fileName(buf: []u8, folder_path: []const u8, unix_seconds: i64) []const u8 {
    // Trailing separators, and the colon of a bare drive such as `C:\`.
    const trimmed = std.mem.trimEnd(u8, folder_path, "/\\:");
    // Split on either separator ourselves: `std.fs.path.basename` only
    // knows the separator of the system the app was built for.
    const base = if (std.mem.lastIndexOfAny(u8, trimmed, "/\\")) |i| trimmed[i + 1 ..] else trimmed;

    var safe_buf: [48]u8 = undefined;
    var safe_len: usize = 0;
    for (base) |c| {
        if (safe_len == safe_buf.len) break;
        safe_buf[safe_len] = if (std.ascii.isAlphanumeric(c) or c == '-' or c == '_') c else '_';
        safe_len += 1;
    }
    const safe: []const u8 = if (safe_len == 0) "root" else safe_buf[0..safe_len];

    var date_buf: [10]u8 = undefined;
    return std.fmt.bufPrint(buf, "diskmosaic-export-{s}-{s}.json", .{ safe, dateString(&date_buf, unix_seconds) }) catch buf[0..0];
}

// --- tests -------------------------------------------------------------------

const TestTree = struct {
    arena: std.mem.Allocator,

    fn dir(self: TestTree, parent: ?*Node, name: []const u8) !*Node {
        const node = try self.arena.create(Node);
        node.* = .{ .name = name, .is_dir = true, .parent = parent };
        if (parent) |p| try p.children.append(self.arena, node);
        return node;
    }

    fn file(self: TestTree, parent: *Node, name: []const u8, size: u64, modified: i64) !void {
        const node = try self.arena.create(Node);
        node.* = .{ .name = name, .size = size, .parent = parent, .modified = modified };
        try parent.children.append(self.arena, node);
        var ancestor: ?*Node = parent;
        while (ancestor) |a| : (ancestor = a.parent) a.size += size;
    }
};

const day: i64 = 86_400;

test "export nests big folders and rolls up the rest" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const tree = TestTree{ .arena = arena_state.allocator() };

    // Users/{big/{video.MP4=600, a.log=300, b.log=50, deep/{old.iso=400}},
    //        small/{note.txt=20, sub/{x.txt=5}}, top.bin=90, README=3}
    const root = try tree.dir(null, "C:\\Users");
    const big = try tree.dir(root, "big");
    try tree.file(big, "video.MP4", 600, 20_000 * day);
    try tree.file(big, "a.log", 300, 19_000 * day);
    try tree.file(big, "b.log", 50, 19_500 * day);
    const deep = try tree.dir(big, "deep");
    try tree.file(deep, "old.iso", 400, 15_000 * day);
    const small = try tree.dir(root, "small");
    try tree.file(small, "note.txt", 20, 20_100 * day);
    const sub = try tree.dir(small, "sub");
    try tree.file(sub, "x.txt", 5, 100 * day);
    try tree.file(root, "top.bin", 90, 18_000 * day);
    try tree.file(root, "README", 3, 18_000 * day);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writeJson(gpa, &out, root, "C:\\Users", .{
        .min_folder_bytes = 400,
        .min_file_bytes = 100,
        .exported_at = 20_200 * day,
    });

    // It must be valid JSON that a reader can load.
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, out.items, .{});
    defer parsed.deinit();
    const top = parsed.value.object;
    try std.testing.expectEqualStrings("diskmosaic", top.get("tool").?.string);
    try std.testing.expectEqualStrings("2025-04-22", top.get("exported_on").?.string);

    const r = top.get("root").?.object;
    try std.testing.expectEqualStrings("C:\\Users", r.get("name").?.string);
    try std.testing.expectEqual(@as(i64, 1468), r.get("bytes").?.integer);
    try std.testing.expectEqual(@as(i64, 8), r.get("file_count").?.integer);
    try std.testing.expectEqual(@as(i64, 4), r.get("folder_count").?.integer);
    // Newest file anywhere below: small/note.txt.
    try std.testing.expectEqualStrings("2025-01-12", r.get("newest_file").?.string);
    // No direct file reaches the cutoff, so both are only counted.
    try std.testing.expect(r.get("largest_files") == null);
    try std.testing.expectEqual(@as(i64, 2), r.get("other_files").?.object.get("count").?.integer);
    try std.testing.expectEqualStrings("93 B", r.get("other_files").?.object.get("size").?.string);
    // `small` (25 bytes) is below the folder cutoff.
    try std.testing.expectEqual(@as(i64, 1), r.get("small_folders").?.object.get("count").?.integer);
    try std.testing.expectEqualStrings("25 B", r.get("small_folders").?.object.get("size").?.string);
    // Types cover the whole subtree, largest first, extensions lowercased.
    const types = r.get("types").?.array.items;
    try std.testing.expectEqualStrings(".mp4", types[0].object.get("ext").?.string);
    try std.testing.expectEqualStrings(".iso", types[1].object.get("ext").?.string);
    try std.testing.expectEqualStrings(".log", types[2].object.get("ext").?.string);
    try std.testing.expectEqual(@as(i64, 2), types[2].object.get("files").?.integer);

    const folders = r.get("folders").?.array.items;
    try std.testing.expectEqual(@as(usize, 1), folders.len);
    const b = folders[0].object;
    try std.testing.expectEqualStrings("big", b.get("name").?.string);
    try std.testing.expectEqual(@as(i64, 1350), b.get("bytes").?.integer);
    try std.testing.expectEqual(@as(i64, 4), b.get("file_count").?.integer);
    const files = b.get("largest_files").?.array.items;
    try std.testing.expectEqual(@as(usize, 2), files.len);
    try std.testing.expectEqualStrings("video.MP4", files[0].object.get("name").?.string);
    try std.testing.expectEqualStrings("2024-10-04", files[0].object.get("modified").?.string);
    try std.testing.expectEqualStrings("a.log", files[1].object.get("name").?.string);
    try std.testing.expectEqual(@as(i64, 1), b.get("other_files").?.object.get("count").?.integer);

    const d = b.get("folders").?.array.items[0].object;
    try std.testing.expectEqualStrings("deep", d.get("name").?.string);
    try std.testing.expectEqualStrings("2011-01-26", d.get("newest_file").?.string);
    try std.testing.expect(d.get("folders") == null);
}

test "export caps the files listed per folder" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const tree = TestTree{ .arena = arena_state.allocator() };

    const root = try tree.dir(null, "/data");
    try tree.file(root, "a.bin", 500, 0);
    try tree.file(root, "b.bin", 400, 0);
    try tree.file(root, "c.bin", 300, 0);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writeJson(gpa, &out, root, "/data", .{ .min_file_bytes = 1, .max_files_per_folder = 2 });

    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, out.items, .{});
    defer parsed.deinit();
    const r = parsed.value.object.get("root").?.object;
    try std.testing.expectEqual(@as(usize, 2), r.get("largest_files").?.array.items.len);
    try std.testing.expectEqualStrings("300 B", r.get("other_files").?.object.get("size").?.string);
    // No dates were known, so none are written.
    try std.testing.expect(r.get("newest_file") == null);
    try std.testing.expect(parsed.value.object.get("exported_on") == null);
}

test "names are escaped so the export stays valid JSON" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const tree = TestTree{ .arena = arena_state.allocator() };

    const root = try tree.dir(null, "/r");
    try tree.file(root, "say \"hi\"\\\x01.bin", 50, 0);
    try tree.file(root, "caf\u{00E9}.bin", 40, 0);
    try tree.file(root, "bad\xff\xfe.bin", 30, 0);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try writeJson(gpa, &out, root, "/r", .{ .min_file_bytes = 1 });

    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, out.items, .{});
    defer parsed.deinit();
    const files = parsed.value.object.get("root").?.object.get("largest_files").?.array.items;
    try std.testing.expectEqualStrings("say \"hi\"\\\x01.bin", files[0].object.get("name").?.string);
    try std.testing.expectEqualStrings("caf\u{00E9}.bin", files[1].object.get("name").?.string);
    try std.testing.expectEqualStrings("bad??.bin", files[2].object.get("name").?.string);
}

test "extensionOf groups odd names under (none)" {
    var buf: [max_ext_len + 1]u8 = undefined;
    try std.testing.expectEqualStrings(".log", extensionOf("Setup.LOG", &buf));
    try std.testing.expectEqualStrings(".gz", extensionOf("backup.tar.gz", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf("README", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf(".gitignore", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf("trailing.", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf("v1.2 final", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf("libfoo.so.1", &buf));
    try std.testing.expectEqualStrings(".mp4", extensionOf("clip.mp4", &buf));
    try std.testing.expectEqualStrings(no_extension, extensionOf("x.averyveryverylongextension", &buf));
}

test "dateString and fileName" {
    var date_buf: [10]u8 = undefined;
    try std.testing.expectEqualStrings("1970-01-01", dateString(&date_buf, 0));
    try std.testing.expectEqualStrings("2024-02-29", dateString(&date_buf, 1_709_210_000));

    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("diskmosaic-export-Users-2024-02-29.json", fileName(&buf, "C:\\Users", 1_709_210_000));
    try std.testing.expectEqualStrings("diskmosaic-export-My_Files-2024-02-29.json", fileName(&buf, "/home/me/My Files/", 1_709_210_000));
    try std.testing.expectEqualStrings("diskmosaic-export-C-2024-02-29.json", fileName(&buf, "C:\\", 1_709_210_000));
    try std.testing.expectEqualStrings("diskmosaic-export-root-2024-02-29.json", fileName(&buf, "/", 1_709_210_000));
}
