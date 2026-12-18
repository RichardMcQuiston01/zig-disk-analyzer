const std = @import("std");
const builtin = @import("builtin");
const package = @import("build.zig.zon");

/// Where to find a prebuilt raylib: its library and header directories.
const RaylibDirs = struct {
    lib: std.Build.LazyPath,
    include: std.Build.LazyPath,
};

pub fn build(b: *std.Build) void {
    // On a Windows host, default to the GNU ABI so the vendored MinGW-w64
    // raylib links without extra flags. Elsewhere, use the normal native target.
    //
    // Either way, build for the baseline CPU, not the one doing the build.
    // A native build on a CI runner uses instructions (such as AVX-512) that
    // many PCs lack, and crashes there at launch with an illegal instruction.
    // Pass -Dcpu=native for a build only for this machine.
    const target = b.standardTargetOptions(.{
        .default_target = if (builtin.os.tag == .windows) .{ .cpu_model = .baseline, .abi = .gnu } else .{ .cpu_model = .baseline },
    });
    const optimize = b.standardOptimizeOption(.{});

    // -Draylib_path=<dir> overrides; Windows otherwise uses the vendored copy
    // in vendor/raylib; Linux/macOS otherwise use the system raylib (pkg-config).
    const raylib_path = b.option(
        []const u8,
        "raylib_path",
        "Path to a prebuilt raylib (folder containing lib/ and include/)",
    );
    const raylib_dirs: ?RaylibDirs = if (raylib_path) |p| .{
        .lib = .{ .cwd_relative = b.pathJoin(&.{ p, "lib" }) },
        .include = .{ .cwd_relative = b.pathJoin(&.{ p, "include" }) },
    } else if (target.result.os.tag == .windows) .{
        .lib = b.path("vendor/raylib/lib"),
        .include = b.path("vendor/raylib/include"),
    } else null;

    const exe = b.addExecutable(.{
        .name = "diskmosaic",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    linkRaylib(exe.root_module, target, raylib_dirs);

    // The version, for Help > About.
    const options = b.addOptions();
    options.addOption([]const u8, "version", package.version);
    exe.root_module.addOptions("build_options", options);

    // The app icon, for the .exe in File Explorer and for the window's title
    // bar and taskbar button, plus the version details on the .exe's
    // Properties > Details tab. Other systems take these from elsewhere.
    if (target.result.os.tag == .windows) {
        exe.root_module.addWin32ResourceFile(.{
            .file = b.path("assets/diskmosaic.rc"),
            .flags = versionResourceFlags(b),
        });
    }

    // Release builds on Windows are pure GUI apps (no console window behind
    // them). Debug keeps the console so panics and logs stay visible.
    // Compared case-insensitively: 0.16 spells the tag `.Debug`, 0.17 `.debug`.
    const is_debug = std.ascii.eqlIgnoreCase(@tagName(optimize), "debug");
    if (target.result.os.tag == .windows and !is_debug) {
        exe.subsystem = .windows;
    }
    const install_exe = b.addInstallArtifact(exe, .{});
    b.getInstallStep().dependOn(&install_exe.step);

    // On Windows, move a running copy of the app out of the way before
    // installing over it, so building while DiskMosaic is open works.
    if (builtin.os.tag == .windows and target.result.os.tag == .windows) {
        const mover = b.addExecutable(.{
            .name = "move_running_exe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/move_running_exe.zig"),
                .target = b.graph.host,
            }),
        });
        const move_aside = b.addRunArtifact(mover);
        move_aside.has_side_effects = true;
        move_aside.addDirectoryArg(installBinDir(b));
        move_aside.addArg(b.fmt("{s}.exe", .{exe.name}));
        install_exe.step.dependOn(&move_aside.step);
    }

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    const run_step = b.step("run", "Build and run the analyzer");
    run_step.dependOn(&run_cmd.step);

    // Unit tests cover the pure logic and the threaded scanner (no GUI needed).
    const test_step = b.step("test", "Run unit tests");
    inline for (.{
        "src/format.zig",
        "src/treemap.zig",
        "src/model.zig",
        "src/scanner.zig",
        "src/settings.zig",
        "src/typography.zig",
        "src/shell.zig",
        "src/export.zig",
        "src/layout.zig",
        "src/icons.zig",
        "src/advice.zig",
        "src/history.zig",
        "src/system_theme.zig",
        "src/palette.zig",
        "src/palette_store.zig",
        "src/file_dialog.zig",
        "src/calendar.zig",
        "src/file_types.zig",
        "src/trash.zig",
        "src/circle_pack.zig",
        "src/apps.zig",
        "src/leftovers.zig",
        "src/largest.zig",
        "src/search.zig",
        "src/old_files.zig",
        "src/duplicates.zig",
        "src/changes.zig",
        "src/relocate.zig",
        "src/filemgr.zig",
        "src/app_paths.zig",
        "src/regex.zig",
        "src/batch_rename.zig",
        "src/folder_sizes.zig",
    }) |path| {
        const t = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(path),
                .target = target,
                .optimize = optimize,
            }),
        });
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}

/// The install `bin` folder. Zig 0.16 gives its path while configuring;
/// 0.17 only knows it while building, so it is passed as a lazy path.
fn installBinDir(b: *std.Build) std.Build.LazyPath {
    if (@hasDecl(std.Build, "getInstallPath")) return .{ .cwd_relative = b.getInstallPath(.bin, "") };
    return b.graph.path(.install_bin, "");
}

/// Preprocessor defines that give the resource script the version from
/// build.zig.zon, so Properties > Details always matches the package.
fn versionResourceFlags(b: *std.Build) []const []const u8 {
    const version = std.SemanticVersion.parse(package.version) catch
        @panic("build.zig.zon: .version is not a valid semantic version");
    return b.dupeStrings(&.{
        b.fmt("/dDM_VERSION_NUM={d},{d},{d},0", .{ version.major, version.minor, version.patch }),
        b.fmt("/dDM_VERSION_STR=\"{d}.{d}.{d}\"", .{ version.major, version.minor, version.patch }),
    });
}

fn linkRaylib(
    mod: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    raylib_dirs: ?RaylibDirs,
) void {
    if (raylib_dirs) |dirs| {
        mod.addLibraryPath(dirs.lib);
        mod.addIncludePath(dirs.include);
        mod.linkSystemLibrary("raylib", .{ .use_pkg_config = .no, .preferred_link_mode = .static });
    } else {
        mod.linkSystemLibrary("raylib", .{});
    }

    switch (target.result.os.tag) {
        .windows => {
            inline for (.{ "gdi32", "winmm", "opengl32", "user32", "shell32", "kernel32", "advapi32", "dwmapi", "comdlg32" }) |lib| {
                mod.linkSystemLibrary(lib, .{});
            }
        },
        .macos => {
            inline for (.{ "CoreVideo", "IOKit", "Cocoa", "GLUT", "OpenGL" }) |fw| {
                mod.linkFramework(fw, .{});
            }
        },
        else => {
            inline for (.{ "GL", "m", "pthread", "dl", "rt", "X11" }) |lib| {
                mod.linkSystemLibrary(lib, .{});
            }
        },
    }
}
