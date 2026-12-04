//! What kind of file a name is (video, images, ...), from its extension,
//! for coloring tiles by file type.
//!
//! Pure: no drawing or file access, so it is unit-testable.

const std = @import("std");

pub const Kind = enum(u4) {
    video,
    images,
    audio,
    documents,
    archives,
    disk_images,
    programs,
    code,
    /// No extension, or one not in the list below.
    other,

    /// The name shown in the legend and tooltips.
    pub fn label(self: Kind) []const u8 {
        return switch (self) {
            .video => "Video",
            .images => "Images",
            .audio => "Audio",
            .documents => "Documents",
            .archives => "Archives",
            .disk_images => "Disk images",
            .programs => "Programs",
            .code => "Code",
            .other => "Other",
        };
    }
};

pub const kind_count = std.enums.values(Kind).len;

/// Bytes of each kind of file in a folder's whole subtree.
pub const Totals = [kind_count]u64;

const by_extension = std.StaticStringMap(Kind).initComptime(.{
    // Video
    .{ "mp4", .video },       .{ "mkv", .video },         .{ "avi", .video },        .{ "mov", .video },
    .{ "wmv", .video },       .{ "flv", .video },         .{ "webm", .video },       .{ "m4v", .video },
    .{ "mpg", .video },       .{ "mpeg", .video },        .{ "m2ts", .video },       .{ "mts", .video },
    .{ "vob", .video },       .{ "3gp", .video },
    // Images
            .{ "jpg", .images },       .{ "jpeg", .images },
    .{ "png", .images },      .{ "gif", .images },        .{ "bmp", .images },       .{ "tif", .images },
    .{ "tiff", .images },     .{ "webp", .images },       .{ "heic", .images },      .{ "heif", .images },
    .{ "raw", .images },      .{ "cr2", .images },        .{ "cr3", .images },       .{ "nef", .images },
    .{ "arw", .images },      .{ "dng", .images },        .{ "psd", .images },       .{ "svg", .images },
    .{ "ico", .images },      .{ "avif", .images },
    // Audio
          .{ "mp3", .audio },        .{ "wav", .audio },
    .{ "flac", .audio },      .{ "aac", .audio },         .{ "ogg", .audio },        .{ "m4a", .audio },
    .{ "wma", .audio },       .{ "opus", .audio },        .{ "aiff", .audio },       .{ "aif", .audio },
    .{ "mid", .audio },       .{ "midi", .audio },
    // Documents
           .{ "pdf", .documents },    .{ "doc", .documents },
    .{ "docx", .documents },  .{ "xls", .documents },     .{ "xlsx", .documents },   .{ "ppt", .documents },
    .{ "pptx", .documents },  .{ "odt", .documents },     .{ "ods", .documents },    .{ "odp", .documents },
    .{ "rtf", .documents },   .{ "txt", .documents },     .{ "md", .documents },     .{ "csv", .documents },
    .{ "epub", .documents },  .{ "one", .documents },     .{ "pst", .documents },    .{ "ost", .documents },
    // Archives
    .{ "zip", .archives },    .{ "rar", .archives },      .{ "7z", .archives },      .{ "tar", .archives },
    .{ "gz", .archives },     .{ "tgz", .archives },      .{ "bz2", .archives },     .{ "xz", .archives },
    .{ "zst", .archives },    .{ "cab", .archives },      .{ "pack", .archives },
    // Disk images
       .{ "iso", .disk_images },
    .{ "img", .disk_images }, .{ "vhd", .disk_images },   .{ "vhdx", .disk_images }, .{ "vmdk", .disk_images },
    .{ "vdi", .disk_images }, .{ "qcow2", .disk_images }, .{ "dmg", .disk_images },  .{ "wim", .disk_images },
    .{ "esd", .disk_images },
    // Programs
    .{ "exe", .programs },      .{ "dll", .programs },     .{ "msi", .programs },
    .{ "msix", .programs },   .{ "appx", .programs },     .{ "sys", .programs },     .{ "so", .programs },
    .{ "dylib", .programs },  .{ "apk", .programs },      .{ "jar", .programs },     .{ "pak", .programs },
    .{ "node", .programs },   .{ "wasm", .programs },
    // Code
        .{ "c", .code },           .{ "h", .code },
    .{ "cpp", .code },        .{ "hpp", .code },          .{ "cs", .code },          .{ "java", .code },
    .{ "py", .code },         .{ "js", .code },           .{ "ts", .code },          .{ "go", .code },
    .{ "rs", .code },         .{ "zig", .code },          .{ "rb", .code },          .{ "php", .code },
    .{ "html", .code },       .{ "css", .code },          .{ "json", .code },        .{ "xml", .code },
    .{ "yml", .code },        .{ "yaml", .code },         .{ "sh", .code },          .{ "ps1", .code },
    .{ "bat", .code },        .{ "sql", .code },          .{ "swift", .code },       .{ "kt", .code },
    .{ "lua", .code },        .{ "obj", .code },          .{ "pdb", .code },         .{ "lib", .code },
    .{ "o", .code },          .{ "a", .code },            .{ "pyc", .code },         .{ "rlib", .code },
    .{ "rmeta", .code },      .{ "map", .code },
});

/// The longest extension in the list, so longer ones skip the lookup.
const max_ext_len = 5;

/// The kind of file `name` is, from its extension (case is ignored).
pub fn kindOf(name: []const u8) Kind {
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return .other;
    // ".gitignore" is a name, not an extension.
    if (dot == 0) return .other;
    const ext = name[dot + 1 ..];
    if (ext.len == 0 or ext.len > max_ext_len) return .other;
    var lower: [max_ext_len]u8 = undefined;
    for (ext, 0..) |c, i| lower[i] = std.ascii.toLower(c);
    return by_extension.get(lower[0..ext.len]) orelse .other;
}

/// The kind with the most bytes in `totals`, or `.other` when it is empty.
/// A tie goes to the kind listed first.
pub fn dominant(totals: *const Totals) Kind {
    var best: usize = kind_count - 1;
    var best_bytes: u64 = 0;
    for (totals, 0..) |bytes, i| {
        if (bytes > best_bytes) {
            best = i;
            best_bytes = bytes;
        }
    }
    return @enumFromInt(best);
}

test "kinds come from the extension, ignoring case" {
    try std.testing.expectEqual(Kind.video, kindOf("Holiday.MP4"));
    try std.testing.expectEqual(Kind.images, kindOf("IMG_0001.jpeg"));
    try std.testing.expectEqual(Kind.audio, kindOf("song.flac"));
    try std.testing.expectEqual(Kind.documents, kindOf("report.final.pdf"));
    try std.testing.expectEqual(Kind.archives, kindOf("backup.tar.gz"));
    try std.testing.expectEqual(Kind.disk_images, kindOf("Win11.iso"));
    try std.testing.expectEqual(Kind.programs, kindOf("pagefile.sys"));
    try std.testing.expectEqual(Kind.code, kindOf("main.zig"));
    try std.testing.expectEqual(Kind.other, kindOf("README"));
    try std.testing.expectEqual(Kind.other, kindOf(".gitignore"));
    try std.testing.expectEqual(Kind.other, kindOf("trailing."));
    try std.testing.expectEqual(Kind.other, kindOf("data.verylongext"));
    try std.testing.expectEqual(Kind.other, kindOf("unknown.xyz"));
}

test "a folder's kind is the one with the most bytes" {
    var totals: Totals = @splat(0);
    try std.testing.expectEqual(Kind.other, dominant(&totals));
    totals[@intFromEnum(Kind.images)] = 500;
    totals[@intFromEnum(Kind.video)] = 900;
    totals[@intFromEnum(Kind.other)] = 800;
    try std.testing.expectEqual(Kind.video, dominant(&totals));
}

test "every listed extension fits the length check" {
    for (by_extension.keys()) |key| try std.testing.expect(key.len <= max_ext_len);
}
