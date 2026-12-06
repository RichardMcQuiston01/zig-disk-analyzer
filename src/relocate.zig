//! Move a folder to another drive and leave a directory junction in its
//! place, so apps and Windows still find it at the old path. Windows only.
//!
//! The steps, in an order that never leaves the files only half there:
//!   1. Rename the folder to `<name>.dm-moving`. This fails at once if an
//!      app has it open or Windows wants administrator rights, before any
//!      time is spent copying. It also stops anything writing to it.
//!   2. Copy that folder to `<drive>\Moved Apps\<name>`.
//!   3. Check the copy has the same number of files and bytes.
//!   4. Make a junction at the old path that points to the copy.
//!   5. Delete the renamed original, freeing its space.
//! If step 2, 3 or 4 fails or is cancelled, the copy is deleted and the
//! folder is renamed back, so nothing changes.
//!
//! The rules for which folders and drives can be used, the paths, and the
//! junction's data are pure functions with tests. The rest calls Win32.

const std = @import("std");
const builtin = @import("builtin");

const is_windows = builtin.os.tag == .windows;

/// The folder on the other drive that moved folders go in.
pub const moved_folder_name = "Moved Apps";
/// Added to a folder's name while it is being moved.
pub const moving_suffix = ".dm-moving";

// --- which folders can be moved -------------------------------------------------

pub const Refusal = enum {
    not_windows,
    drive_root,
    windows_folder,
    store_apps,
    system_folder,
    user_profile,
    already_moved,
    in_moved_folder,

    pub fn describe(self: Refusal) []const u8 {
        return switch (self) {
            .not_windows => "Moving folders to another drive works on Windows only.",
            .drive_root => "A whole drive can't be moved.",
            .windows_folder => "Windows' own folders can't be moved.",
            .store_apps => "Microsoft Store apps can be moved in Settings > Apps > Installed apps instead.",
            .system_folder => "Program Files, ProgramData and Users hold many apps; move one app's folder inside instead.",
            .user_profile => "A whole user profile can't be moved this way.",
            .already_moved => "This folder is already a link to somewhere else.",
            .in_moved_folder => "This folder is already on the drive it was moved to.",
        };
    }
};

/// Why `path` (a full Windows path such as `C:\Games\Old`) can't be moved,
/// or null if it can. Checks the path only; `start` also checks the disk.
pub fn checkSource(path: []const u8) ?Refusal {
    const p = std.mem.trimEnd(u8, path, "\\/");
    if (p.len < 3 or p[1] != ':') return .drive_root;
    var parts = std.mem.tokenizeAny(u8, p[2..], "\\/");
    var names: [3][]const u8 = undefined;
    var depth: usize = 0;
    while (parts.next()) |part| : (depth += 1) {
        if (std.ascii.eqlIgnoreCase(part, "WindowsApps")) return .store_apps;
        if (std.mem.endsWith(u8, part, moving_suffix)) return .already_moved;
        if (depth < names.len) names[depth] = part;
    }
    if (depth == 0) return .drive_root;
    const top = names[0];
    if (std.ascii.eqlIgnoreCase(top, "Windows")) return .windows_folder;
    if (std.ascii.eqlIgnoreCase(top, moved_folder_name)) return .in_moved_folder;
    // Folders of many apps: what's inside them can move, but not they.
    for ([_][]const u8{ "Program Files", "Program Files (x86)", "ProgramData", "Users" }) |name| {
        if (std.ascii.eqlIgnoreCase(top, name) and depth == 1) return .system_folder;
    }
    if (std.ascii.eqlIgnoreCase(top, "Users") and depth == 2) return .user_profile;
    // Windows' own, at any depth.
    for ([_][]const u8{ "$Recycle.Bin", "System Volume Information", "Recovery" }) |name| {
        if (std.ascii.eqlIgnoreCase(top, name)) return .system_folder;
    }
    return null;
}

/// `<letter>:\Moved Apps\<folder name>` in `buf`.
pub fn destinationFor(buf: []u8, letter: u8, source: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimEnd(u8, source, "\\/");
    const slash = std.mem.lastIndexOfAny(u8, trimmed, "\\/") orelse return null;
    const name = trimmed[slash + 1 ..];
    if (name.len == 0) return null;
    return std.fmt.bufPrint(buf, "{c}:\\{s}\\{s}", .{ std.ascii.toUpper(letter), moved_folder_name, name }) catch null;
}

// --- which drives it can go to ---------------------------------------------------

pub const Target = struct {
    letter: u8,
    free: u64,
    problem: ?Problem,

    pub const Problem = enum {
        same_drive,
        not_fixed,
        not_ntfs,
        low_space,

        pub fn describe(self: Problem) []const u8 {
            return switch (self) {
                .same_drive => "the folder is already here",
                .not_fixed => "removable or network drive",
                .not_ntfs => "not NTFS",
                .low_space => "not enough free space",
            };
        }
    };
};

/// A drive can hold the folder when it's another fixed NTFS (or ReFS)
/// drive with room for it and 1 GB to spare.
pub fn judge(letter: u8, source_letter: u8, fixed: bool, file_system: []const u8, free: u64, needed: u64) Target {
    const problem: ?Target.Problem = if (std.ascii.toUpper(letter) == std.ascii.toUpper(source_letter))
        .same_drive
    else if (!fixed)
        .not_fixed
    else if (!std.ascii.eqlIgnoreCase(file_system, "NTFS") and !std.ascii.eqlIgnoreCase(file_system, "ReFS"))
        .not_ntfs
    else if (free < needed +| spare_bytes)
        .low_space
    else
        null;
    return .{ .letter = std.ascii.toUpper(letter), .free = free, .problem = problem };
}

const spare_bytes: u64 = 1 << 30;

/// Every drive letter in use, judged for holding `needed` bytes from the
/// folder at `source`. Writes up to 26 into `out`.
pub fn listTargets(out: *[26]Target, source: []const u8, needed: u64) []Target {
    if (!is_windows or source.len < 2) return out[0..0];
    var n: usize = 0;
    const mask = win32.GetLogicalDrives();
    for (0..26) |i| {
        if (mask & (@as(u32, 1) << @intCast(i)) == 0) continue;
        const letter: u8 = 'A' + @as(u8, @intCast(i));
        const root = [_:0]u16{ letter, ':', '\\' };
        const fixed = win32.GetDriveTypeW(&root) == win32.drive_fixed;
        var fs_wide: [32:0]u16 = @splat(0);
        var fs_buf: [96]u8 = undefined;
        var fs_name: []const u8 = "";
        if (fixed and win32.GetVolumeInformationW(&root, null, 0, null, null, null, &fs_wide, fs_wide.len) != 0) {
            const len = std.mem.indexOfScalar(u16, &fs_wide, 0) orelse fs_wide.len;
            fs_name = fs_buf[0..std.unicode.wtf16LeToWtf8(&fs_buf, fs_wide[0..len])];
        }
        var free: u64 = 0;
        if (fixed) _ = win32.GetDiskFreeSpaceExW(&root, &free, null, null);
        out[n] = judge(letter, source[0], fixed, fs_name, free, needed);
        n += 1;
    }
    return out[0..n];
}

// --- the junction's data ----------------------------------------------------------

const reparse_tag_mount_point: u32 = 0xA0000003;

/// Fill `out` with a REPARSE_DATA_BUFFER for a junction to `target`, a full
/// path such as `D:\Moved Apps\Game` in UTF-16. Returns the bytes used.
pub fn mountPointData(out: []u8, target: []const u16) ?usize {
    const prefix = [_]u16{ '\\', '?', '?', '\\' };
    const sub_bytes = (prefix.len + target.len) * 2;
    const print_bytes = target.len * 2;
    const path_bytes = sub_bytes + 2 + print_bytes + 2;
    const data_len = 8 + path_bytes;
    if (data_len > std.math.maxInt(u16) or out.len < 8 + data_len) return null;

    std.mem.writeInt(u32, out[0..4], reparse_tag_mount_point, .little);
    std.mem.writeInt(u16, out[4..6], @intCast(data_len), .little);
    std.mem.writeInt(u16, out[6..8], 0, .little);
    std.mem.writeInt(u16, out[8..10], 0, .little); // substitute name offset
    std.mem.writeInt(u16, out[10..12], @intCast(sub_bytes), .little);
    std.mem.writeInt(u16, out[12..14], @intCast(sub_bytes + 2), .little); // print name offset
    std.mem.writeInt(u16, out[14..16], @intCast(print_bytes), .little);
    var at: usize = 16;
    for (prefix) |unit| at = putUnit(out, at, unit);
    for (target) |unit| at = putUnit(out, at, unit);
    at = putUnit(out, at, 0);
    for (target) |unit| at = putUnit(out, at, unit);
    at = putUnit(out, at, 0);
    return at;
}

fn putUnit(out: []u8, at: usize, unit: u16) usize {
    std.mem.writeInt(u16, out[at..][0..2], unit, .little);
    return at + 2;
}

// --- running a move -----------------------------------------------------------------

pub const Phase = enum(u8) { starting, copying, checking, linking, cleaning, undoing };

pub const Step = enum {
    /// Renaming the folder: an app has it open, or it needs administrator rights.
    release,
    /// The destination already exists.
    destination_exists,
    /// Making `Moved Apps` or a folder in the copy.
    create,
    copy,
    /// The folder has a link inside it, which can't be copied safely.
    contains_link,
    /// The copy's files or bytes don't match.
    verify,
    link,
};

pub const Outcome = union(enum) {
    moved: struct {
        /// Files of the original that couldn't be deleted.
        leftover_files: u64,
    },
    cancelled: struct { restored: bool },
    failed: struct {
        step: Step,
        code: u32,
        /// Whether the folder is back where it was. If not, it is at
        /// `<path>.dm-moving`.
        restored: bool,
    },
};

/// A move, run on its own thread with `run`. The UI reads the progress
/// fields while it runs, and `outcome` once `done` is set.
pub const Job = struct {
    gpa: std.mem.Allocator,
    /// The folder, e.g. `C:\Games\Old`.
    source: []const u8,
    /// Where it goes, e.g. `D:\Moved Apps\Old`.
    destination: []const u8,
    /// The folder's size from the scan, for the progress bar.
    expected_bytes: u64,

    phase: std.atomic.Value(u8) = .init(@intFromEnum(Phase.starting)),
    /// Bytes of finished files.
    bytes_done: std.atomic.Value(u64) = .init(0),
    /// Bytes of the file being copied.
    current_bytes: std.atomic.Value(u64) = .init(0),
    files_done: std.atomic.Value(u64) = .init(0),
    /// Set to 1 to cancel the copy; read by Windows during each file.
    cancel: i32 = 0,
    done: std.atomic.Value(bool) = .init(false),
    outcome: Outcome = .{ .cancelled = .{ .restored = true } },

    pub fn requestCancel(self: *Job) void {
        @atomicStore(i32, &self.cancel, 1, .release);
    }

    pub fn cancelled(self: *Job) bool {
        return @atomicLoad(i32, &self.cancel, .acquire) != 0;
    }

    pub fn currentPhase(self: *const Job) Phase {
        return @enumFromInt(self.phase.load(.acquire));
    }

    pub fn progressBytes(self: *const Job) u64 {
        return self.bytes_done.load(.acquire) + self.current_bytes.load(.acquire);
    }

    pub fn run(self: *Job) void {
        self.outcome = if (is_windows) windowsMove(self) else .{ .failed = .{ .step = .release, .code = 50, .restored = true } };
        self.done.store(true, .release);
    }

    fn setPhase(self: *Job, phase: Phase) void {
        self.phase.store(@intFromEnum(phase), .release);
    }
};

/// What a Win32 error code means, for the message after a failed move.
pub fn describeError(code: u32) []const u8 {
    return switch (code) {
        2, 3 => "the folder or a file in it no longer exists",
        5 => "access denied (an app may have it open, or it needs DiskMosaic to run as administrator)",
        32, 33 => "a file in it is open in another app",
        39, 112 => "the drive is full",
        80, 183 => "the destination already exists",
        50 => "this only works on Windows",
        206 => "a path in it is too long",
        1117, 23 => "the drive reported a read or write error",
        1223, 1235 => "it was cancelled",
        4390 => "the drive doesn't support links",
        else => "Windows reported an error",
    };
}

// --- Windows ----------------------------------------------------------------------

/// Paths are passed with the `\\?\` prefix so they may be longer than 260.
const PathBuf = struct {
    units: []u16,
    len: usize = 0,

    fn set(self: *PathBuf, path: []const u8) bool {
        const prefix = [_]u16{ '\\', '\\', '?', '\\' };
        @memcpy(self.units[0..prefix.len], &prefix);
        self.len = prefix.len;
        return self.append(path);
    }

    /// Add `text` (WTF-8) to the end.
    fn append(self: *PathBuf, text: []const u8) bool {
        if (text.len * 2 + 1 > self.units.len - self.len) return false;
        const n = std.unicode.wtf8ToWtf16Le(self.units[self.len..], text) catch return false;
        self.len += n;
        self.units[self.len] = 0;
        return true;
    }

    /// Add `\` and `name` (UTF-16, as Windows listed it).
    fn push(self: *PathBuf, name: []const u16) bool {
        if (self.len + 1 + name.len + 1 > self.units.len) return false;
        self.units[self.len] = '\\';
        @memcpy(self.units[self.len + 1 ..][0..name.len], name);
        self.len += 1 + name.len;
        self.units[self.len] = 0;
        return true;
    }

    fn truncate(self: *PathBuf, len: usize) void {
        self.len = len;
        self.units[len] = 0;
    }

    fn z(self: *const PathBuf) [*:0]const u16 {
        return self.units[0..self.len :0].ptr;
    }

    /// The path without the `\\?\` prefix, for the junction.
    fn plain(self: *const PathBuf) []const u16 {
        return self.units[4..self.len];
    }
};

const max_path_units = 32767;

const Failure = struct { step: Step, code: u32 };

/// The steps of a move and how each failure is undone, over a file system
/// `fs` with these methods (each returns a Win32 error code on failure):
///   destinationExists() bool
///   makeMovedFolder() ?u32       `<drive>\Moved Apps`, if missing
///   release() ?u32               rename the folder to `<name>.dm-moving`
///   copy(job) ?Failure           copy it to the destination
///   verify() ?Failure            compare the copy's files and bytes
///   link() ?u32                  make the junction at the old path
///   removeCopy() void            delete the destination
///   restore() bool               rename the folder back
///   removeOriginal() u64         delete `<name>.dm-moving`; returns failures
/// Kept apart from Win32 so the order and the undoing can be tested.
fn moveSteps(fs: anytype, job: *Job) Outcome {
    if (fs.destinationExists()) return .{ .failed = .{ .step = .destination_exists, .code = 183, .restored = true } };
    if (fs.makeMovedFolder()) |code| return .{ .failed = .{ .step = .create, .code = code, .restored = true } };

    // 1. Let go of the folder.
    if (fs.release()) |code| return .{ .failed = .{ .step = .release, .code = code, .restored = true } };

    // 2-4. Copy, check, link; on any failure, undo.
    const failure: ?Failure = blk: {
        job.setPhase(.copying);
        if (fs.copy(job)) |f| break :blk f;
        if (job.cancelled()) break :blk .{ .step = .copy, .code = cancelled_code };
        job.setPhase(.checking);
        if (fs.verify()) |f| break :blk f;
        job.setPhase(.linking);
        if (fs.link()) |code| break :blk .{ .step = .link, .code = code };
        break :blk null;
    };
    if (failure) |f| {
        job.setPhase(.undoing);
        fs.removeCopy();
        const restored = fs.restore();
        if (f.code == cancelled_code) return .{ .cancelled = .{ .restored = restored } };
        return .{ .failed = .{ .step = f.step, .code = f.code, .restored = restored } };
    }

    // 5. Free the space.
    job.setPhase(.cleaning);
    return .{ .moved = .{ .leftover_files = fs.removeOriginal() } };
}

const cancelled_code: u32 = 1223;

fn windowsMove(job: *Job) Outcome {
    const gpa = job.gpa;
    const store = gpa.alloc(u16, (max_path_units + 1) * 3) catch return .{ .failed = .{ .step = .release, .code = 8, .restored = true } };
    defer gpa.free(store);
    var fs: WindowsFs = .{
        .source = .{ .units = store[0 .. max_path_units + 1] },
        .moving = .{ .units = store[max_path_units + 1 ..][0 .. max_path_units + 1] },
        .dest = .{ .units = store[(max_path_units + 1) * 2 ..][0 .. max_path_units + 1] },
    };
    if (!fs.source.set(job.source) or !fs.moving.set(job.source) or !fs.moving.append(moving_suffix) or !fs.dest.set(job.destination)) {
        return .{ .failed = .{ .step = .release, .code = 206, .restored = true } };
    }
    return moveSteps(&fs, job);
}

const WindowsFs = struct {
    source: PathBuf,
    moving: PathBuf,
    dest: PathBuf,
    /// Set once the move has made the destination, so an undo never
    /// deletes a folder it didn't make.
    made_dest: bool = false,

    fn destinationExists(self: *WindowsFs) bool {
        return win32.GetFileAttributesW(self.dest.z()) != win32.invalid_attributes;
    }

    fn makeMovedFolder(self: *WindowsFs) ?u32 {
        const full = self.dest.len;
        const slash = std.mem.lastIndexOfScalar(u16, self.dest.units[0..full], '\\') orelse return null;
        self.dest.truncate(slash);
        defer {
            // truncate only moved the end marker; put the path back.
            self.dest.units[slash] = '\\';
            self.dest.truncate(full);
        }
        if (win32.CreateDirectoryW(self.dest.z(), null) != 0) return null;
        const code = win32.GetLastError();
        return if (code == win32.error_already_exists) null else code;
    }

    fn release(self: *WindowsFs) ?u32 {
        return if (win32.MoveFileExW(self.source.z(), self.moving.z(), 0) != 0) null else win32.GetLastError();
    }

    fn copy(self: *WindowsFs, job: *Job) ?Failure {
        if (win32.CreateDirectoryW(self.dest.z(), null) == 0) return .{ .step = .create, .code = win32.GetLastError() };
        self.made_dest = true;
        var copier: Copier = .{ .job = job, .from = &self.moving, .to = &self.dest };
        copier.copyFolder() catch return copier.failure;
        return null;
    }

    fn verify(self: *WindowsFs) ?Failure {
        var original: Count = .{};
        var copied: Count = .{};
        original.walk(&self.moving) catch return .{ .step = .verify, .code = original.code };
        copied.walk(&self.dest) catch return .{ .step = .verify, .code = copied.code };
        if (original.files != copied.files or original.bytes != copied.bytes) return .{ .step = .verify, .code = 0 };
        return null;
    }

    fn link(self: *WindowsFs) ?u32 {
        makeJunction(&self.source, &self.dest) catch return win32.GetLastError();
        return null;
    }

    fn removeCopy(self: *WindowsFs) void {
        if (!self.made_dest) return;
        var remover: Remover = .{};
        remover.removeTree(&self.dest);
    }

    fn restore(self: *WindowsFs) bool {
        return win32.MoveFileExW(self.moving.z(), self.source.z(), 0) != 0;
    }

    fn removeOriginal(self: *WindowsFs) u64 {
        var remover: Remover = .{};
        remover.removeTree(&self.moving);
        return remover.failures;
    }
};

/// Copy the folder at `from` into the existing folder at `to`.
const Copier = struct {
    job: *Job,
    from: *PathBuf,
    to: *PathBuf,
    failure: Failure = .{ .step = .copy, .code = 0 },

    fn fail(self: *Copier, step: Step, code: u32) error{Failed} {
        self.failure = .{ .step = step, .code = code };
        return error.Failed;
    }

    fn copyFolder(self: *Copier) error{Failed}!void {
        var code: u32 = 0;
        var listing = Listing.open(self.from, &code) orelse return self.fail(.copy, code);
        defer listing.close();
        while (listing.next() catch return self.fail(.copy, listing.code)) |entry| {
            if (self.job.cancelled()) return self.fail(.copy, cancelled_code);
            if (entry.attributes & win32.attr_reparse_point != 0) return self.fail(.contains_link, 0);
            const from_len = self.from.len;
            const to_len = self.to.len;
            defer {
                self.from.truncate(from_len);
                self.to.truncate(to_len);
            }
            if (!self.from.push(entry.name) or !self.to.push(entry.name)) return self.fail(.copy, 206);
            if (entry.attributes & win32.attr_directory != 0) {
                if (win32.CreateDirectoryW(self.to.z(), null) == 0) return self.fail(.create, win32.GetLastError());
                try self.copyFolder();
                // Hidden, system and read-only, as the original had; set
                // after the copy so a read-only folder could be filled.
                const kept = entry.attributes & (win32.attr_readonly | win32.attr_hidden | win32.attr_system);
                if (kept != 0) _ = win32.SetFileAttributesW(self.to.z(), kept | win32.attr_directory);
            } else {
                self.job.current_bytes.store(0, .release);
                if (win32.CopyFileExW(self.from.z(), self.to.z(), progress, self.job, &self.job.cancel, win32.copy_file_fail_if_exists) == 0) {
                    return self.fail(.copy, win32.GetLastError());
                }
                self.job.current_bytes.store(0, .release);
                _ = self.job.bytes_done.fetchAdd(entry.size, .acq_rel);
                _ = self.job.files_done.fetchAdd(1, .acq_rel);
            }
        }
    }

    fn progress(
        _: i64,
        transferred: i64,
        _: i64,
        _: i64,
        _: u32,
        _: u32,
        _: ?*anyopaque,
        _: ?*anyopaque,
        data: ?*anyopaque,
    ) callconv(.winapi) u32 {
        const job: *Job = @ptrCast(@alignCast(data orelse return 0));
        job.current_bytes.store(@intCast(@max(0, transferred)), .release);
        return 0; // PROGRESS_CONTINUE
    }
};

/// Files and bytes under a folder, for checking the copy.
const Count = struct {
    files: u64 = 0,
    bytes: u64 = 0,
    code: u32 = 0,

    fn walk(self: *Count, path: *PathBuf) error{Failed}!void {
        var listing = Listing.open(path, &self.code) orelse return error.Failed;
        defer listing.close();
        while (listing.next() catch {
            self.code = listing.code;
            return error.Failed;
        }) |entry| {
            if (entry.attributes & win32.attr_directory != 0 and entry.attributes & win32.attr_reparse_point == 0) {
                const len = path.len;
                defer path.truncate(len);
                if (!path.push(entry.name)) {
                    self.code = 206;
                    return error.Failed;
                }
                try self.walk(path);
            } else {
                self.files += 1;
                self.bytes += entry.size;
            }
        }
    }
};

/// Delete a folder and everything in it, carrying on past files that
/// can't be deleted. Links inside are removed, never followed.
const Remover = struct {
    failures: u64 = 0,

    fn removeTree(self: *Remover, path: *PathBuf) void {
        const attributes = win32.GetFileAttributesW(path.z());
        if (attributes == win32.invalid_attributes) return;
        if (attributes & win32.attr_reparse_point == 0) {
            var code: u32 = 0;
            if (Listing.open(path, &code)) |opened| {
                var listing = opened;
                defer listing.close();
                while (listing.next() catch null) |entry| {
                    const len = path.len;
                    defer path.truncate(len);
                    if (!path.push(entry.name)) {
                        self.failures += 1;
                        continue;
                    }
                    if (entry.attributes & win32.attr_directory != 0) {
                        self.removeTree(path);
                    } else {
                        _ = win32.SetFileAttributesW(path.z(), win32.attr_normal);
                        if (win32.DeleteFileW(path.z()) == 0) self.failures += 1;
                    }
                }
            }
        }
        _ = win32.SetFileAttributesW(path.z(), win32.attr_directory_only);
        if (win32.RemoveDirectoryW(path.z()) == 0) self.failures += 1;
    }
};

/// Turn `at` into a junction to `target`: make an empty folder there and
/// attach the link to it.
fn makeJunction(at: *PathBuf, target: *const PathBuf) error{Failed}!void {
    if (win32.CreateDirectoryW(at.z(), null) == 0) return error.Failed;
    const ok = blk: {
        const handle = win32.CreateFileW(at.z(), win32.generic_write, 0, null, win32.open_existing, win32.flag_open_reparse_point | win32.flag_backup_semantics, null);
        if (handle == win32.invalid_handle) break :blk false;
        defer _ = win32.CloseHandle(handle);
        var data: [16 + (max_path_units + 8) * 4]u8 = undefined;
        const size = mountPointData(&data, target.plain()) orelse break :blk false;
        var returned: u32 = 0;
        break :blk win32.DeviceIoControl(handle, win32.fsctl_set_reparse_point, &data, @intCast(size), null, 0, &returned, null) != 0;
    };
    if (!ok) {
        const code = win32.GetLastError();
        _ = win32.RemoveDirectoryW(at.z());
        win32.SetLastError(code);
        return error.Failed;
    }
}

/// The entries of one folder, without `.` and `..`.
const Listing = struct {
    handle: ?*anyopaque,
    data: win32.WIN32_FIND_DATAW = undefined,
    first: bool = true,
    /// The Win32 error when `open` or `next` fails.
    code: u32 = 0,

    const Entry = struct { name: []const u16, attributes: u32, size: u64 };

    /// Null on failure, with the error in `code`.
    fn open(path: *PathBuf, code: *u32) ?Listing {
        const len = path.len;
        defer path.truncate(len);
        if (!path.push(&[_]u16{'*'})) {
            code.* = 206;
            return null;
        }
        var listing: Listing = .{ .handle = null };
        listing.handle = win32.FindFirstFileExW(path.z(), win32.find_ex_info_basic, &listing.data, 0, null, win32.find_first_ex_large_fetch);
        if (listing.handle == win32.invalid_handle) {
            code.* = win32.GetLastError();
            return null;
        }
        return listing;
    }

    fn close(self: *Listing) void {
        _ = win32.FindClose(self.handle);
    }

    /// The next entry, null at the end, or an error with its code in `code`.
    fn next(self: *Listing) error{Failed}!?Entry {
        while (true) {
            if (self.first) {
                self.first = false;
            } else if (win32.FindNextFileW(self.handle, &self.data) == 0) {
                const code = win32.GetLastError();
                if (code == win32.error_no_more_files) return null;
                self.code = code;
                return error.Failed;
            }
            const len = std.mem.indexOfScalar(u16, &self.data.cFileName, 0) orelse self.data.cFileName.len;
            const name = self.data.cFileName[0..len];
            if (std.mem.eql(u16, name, &[_]u16{'.'}) or std.mem.eql(u16, name, &[_]u16{ '.', '.' })) continue;
            return .{
                .name = name,
                .attributes = self.data.dwFileAttributes,
                .size = (@as(u64, self.data.nFileSizeHigh) << 32) | self.data.nFileSizeLow,
            };
        }
    }
};

const win32 = struct {
    const invalid_handle: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
    const invalid_attributes: u32 = 0xFFFFFFFF;
    const attr_readonly: u32 = 0x1;
    const attr_hidden: u32 = 0x2;
    const attr_system: u32 = 0x4;
    const attr_directory: u32 = 0x10;
    const attr_normal: u32 = 0x80;
    const attr_reparse_point: u32 = 0x400;
    /// Directory with no other attributes, so a read-only folder can go.
    const attr_directory_only: u32 = 0x10;
    const error_no_more_files: u32 = 18;
    const error_already_exists: u32 = 183;
    const drive_fixed: u32 = 3;
    const generic_write: u32 = 0x40000000;
    const open_existing: u32 = 3;
    const flag_open_reparse_point: u32 = 0x00200000;
    const flag_backup_semantics: u32 = 0x02000000;
    const fsctl_set_reparse_point: u32 = 0x000900A4;
    const copy_file_fail_if_exists: u32 = 0x1;
    const find_ex_info_basic: u32 = 1;
    const find_first_ex_large_fetch: u32 = 2;

    const WIN32_FIND_DATAW = extern struct {
        dwFileAttributes: u32,
        ftCreationTime: [2]u32,
        ftLastAccessTime: [2]u32,
        ftLastWriteTime: [2]u32,
        nFileSizeHigh: u32,
        nFileSizeLow: u32,
        dwReserved0: u32,
        dwReserved1: u32,
        cFileName: [260]u16,
        cAlternateFileName: [14]u16,
    };

    const ProgressRoutine = *const fn (i64, i64, i64, i64, u32, u32, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.winapi) u32;

    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
    extern "kernel32" fn SetLastError(code: u32) callconv(.winapi) void;
    extern "kernel32" fn GetLogicalDrives() callconv(.winapi) u32;
    extern "kernel32" fn GetDriveTypeW(root: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn GetVolumeInformationW(
        root: [*:0]const u16,
        name: ?[*]u16,
        name_size: u32,
        serial: ?*u32,
        max_component: ?*u32,
        flags: ?*u32,
        fs_name: ?[*]u16,
        fs_name_size: u32,
    ) callconv(.winapi) i32;
    extern "kernel32" fn GetDiskFreeSpaceExW(dir: [*:0]const u16, free_to_caller: ?*u64, total: ?*u64, total_free: ?*u64) callconv(.winapi) i32;
    extern "kernel32" fn GetFileAttributesW(path: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn SetFileAttributesW(path: [*:0]const u16, attributes: u32) callconv(.winapi) i32;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, security: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn RemoveDirectoryW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn CopyFileExW(
        from: [*:0]const u16,
        to: [*:0]const u16,
        progress: ?ProgressRoutine,
        data: ?*anyopaque,
        cancel: ?*i32,
        flags: u32,
    ) callconv(.winapi) i32;
    extern "kernel32" fn FindFirstFileExW(
        pattern: [*:0]const u16,
        info_level: u32,
        data: *WIN32_FIND_DATAW,
        search_op: u32,
        filter: ?*anyopaque,
        flags: u32,
    ) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn FindNextFileW(handle: ?*anyopaque, data: *WIN32_FIND_DATAW) callconv(.winapi) i32;
    extern "kernel32" fn FindClose(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn CreateFileW(
        path: [*:0]const u16,
        access: u32,
        share: u32,
        security: ?*anyopaque,
        disposition: u32,
        flags: u32,
        template: ?*anyopaque,
    ) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn CloseHandle(handle: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn DeviceIoControl(
        handle: ?*anyopaque,
        code: u32,
        in: ?*const anyopaque,
        in_size: u32,
        out: ?*anyopaque,
        out_size: u32,
        returned: ?*u32,
        overlapped: ?*anyopaque,
    ) callconv(.winapi) i32;
};

// --- tests --------------------------------------------------------------------------

test "folders that can't be moved are refused" {
    try std.testing.expectEqual(@as(?Refusal, .drive_root), checkSource("C:\\"));
    try std.testing.expectEqual(@as(?Refusal, .windows_folder), checkSource("C:\\Windows\\System32"));
    try std.testing.expectEqual(@as(?Refusal, .store_apps), checkSource("C:\\Program Files\\WindowsApps\\Some.App"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("C:\\Program Files"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("c:\\users\\"));
    try std.testing.expectEqual(@as(?Refusal, .system_folder), checkSource("C:\\$Recycle.Bin\\S-1-5"));
    try std.testing.expectEqual(@as(?Refusal, .user_profile), checkSource("C:\\Users\\me"));
    try std.testing.expectEqual(@as(?Refusal, .in_moved_folder), checkSource("D:\\Moved Apps\\Game"));
    try std.testing.expectEqual(@as(?Refusal, .already_moved), checkSource("C:\\Games\\Old.dm-moving"));
}

test "app and game folders can be moved" {
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Program Files\\Old App"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Program Files (x86)\\Steam\\steamapps\\common\\Game"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Users\\me\\AppData\\Local\\Programs\\Tool"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\Games"));
    try std.testing.expectEqual(@as(?Refusal, null), checkSource("C:\\ProgramData\\Vendor\\"));
}

test "the destination is the folder's name under Moved Apps" {
    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("D:\\Moved Apps\\Old Game", destinationFor(&buf, 'd', "C:\\Games\\Old Game\\").?);
    try std.testing.expectEqual(@as(?[]const u8, null), destinationFor(&buf, 'D', "C:\\"));
}

test "drives are judged by type, file system and space" {
    const gb: u64 = 1 << 30;
    try std.testing.expectEqual(@as(?Target.Problem, null), judge('D', 'C', true, "NTFS", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .same_drive), judge('c', 'C', true, "NTFS", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .not_fixed), judge('E', 'C', false, "", 0, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .not_ntfs), judge('F', 'C', true, "exFAT", 50 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, .low_space), judge('G', 'C', true, "NTFS", 10 * gb, 10 * gb).problem);
    try std.testing.expectEqual(@as(?Target.Problem, null), judge('H', 'C', true, "ReFS", 12 * gb, 10 * gb).problem);
}

test "the junction data names the target twice, after its header" {
    const target = std.unicode.utf8ToUtf16LeStringLiteral("D:\\X");
    var out: [64]u8 = undefined;
    const size = mountPointData(&out, target).?;
    // Header 8, mount point fields 8, "\??\D:\X" (8 units) + 0, "D:\X" (4) + 0.
    try std.testing.expectEqual(@as(usize, 16 + 18 + 10), size);
    try std.testing.expectEqual(reparse_tag_mount_point, std.mem.readInt(u32, out[0..4], .little));
    try std.testing.expectEqual(@as(u16, @intCast(size - 8)), std.mem.readInt(u16, out[4..6], .little));
    try std.testing.expectEqual(@as(u16, 16), std.mem.readInt(u16, out[10..12], .little));
    try std.testing.expectEqual(@as(u16, 18), std.mem.readInt(u16, out[12..14], .little));
    try std.testing.expectEqual(@as(u16, 8), std.mem.readInt(u16, out[14..16], .little));
    try std.testing.expectEqual(@as(u16, '\\'), std.mem.readInt(u16, out[16..18], .little));
    try std.testing.expectEqual(@as(u16, '?'), std.mem.readInt(u16, out[18..20], .little));
    try std.testing.expectEqual(@as(u16, 'D'), std.mem.readInt(u16, out[24..26], .little));
    try std.testing.expectEqual(@as(u16, 0), std.mem.readInt(u16, out[32..34], .little));
    try std.testing.expectEqual(@as(u16, 'D'), std.mem.readInt(u16, out[34..36], .little));
    try std.testing.expectEqual(@as(?usize, null), mountPointData(out[0..20], target));
}

/// A file system that only records what was done, and fails where told.
const FakeFs = struct {
    exists: bool = false,
    fail_release: bool = false,
    fail_copy: bool = false,
    cancel_during_copy: bool = false,
    fail_verify: bool = false,
    fail_link: bool = false,
    fail_restore: bool = false,
    leftovers: u64 = 0,
    // What state the folder ended in.
    released: bool = false,
    copied: bool = false,
    linked: bool = false,
    original_removed: bool = false,

    fn destinationExists(self: *FakeFs) bool {
        return self.exists;
    }
    fn makeMovedFolder(_: *FakeFs) ?u32 {
        return null;
    }
    fn release(self: *FakeFs) ?u32 {
        if (self.fail_release) return 32;
        self.released = true;
        return null;
    }
    fn copy(self: *FakeFs, job: *Job) ?Failure {
        self.copied = true;
        if (self.cancel_during_copy) job.requestCancel();
        return if (self.fail_copy) .{ .step = .copy, .code = 112 } else null;
    }
    fn verify(self: *FakeFs) ?Failure {
        return if (self.fail_verify) .{ .step = .verify, .code = 0 } else null;
    }
    fn link(self: *FakeFs) ?u32 {
        if (self.fail_link) return 4390;
        self.linked = true;
        return null;
    }
    fn removeCopy(self: *FakeFs) void {
        self.copied = false;
    }
    fn restore(self: *FakeFs) bool {
        if (self.fail_restore) return false;
        self.released = false;
        return true;
    }
    fn removeOriginal(self: *FakeFs) u64 {
        self.original_removed = true;
        return self.leftovers;
    }
};

fn testJob() Job {
    return .{ .gpa = std.testing.allocator, .source = "C:\\Games\\Old", .destination = "D:\\Moved Apps\\Old", .expected_bytes = 0 };
}

test "a move copies, links, then frees the original" {
    var fs: FakeFs = .{ .leftovers = 2 };
    var job = testJob();
    const outcome = moveSteps(&fs, &job);
    try std.testing.expectEqual(@as(u64, 2), outcome.moved.leftover_files);
    try std.testing.expect(fs.copied and fs.linked and fs.original_removed);
    try std.testing.expectEqual(Phase.cleaning, job.currentPhase());
}

test "nothing changes when the folder can't be let go of or the destination exists" {
    var busy: FakeFs = .{ .fail_release = true };
    var job = testJob();
    var outcome = moveSteps(&busy, &job);
    try std.testing.expectEqual(Step.release, outcome.failed.step);
    try std.testing.expectEqual(@as(u32, 32), outcome.failed.code);
    try std.testing.expect(outcome.failed.restored and !busy.copied);

    var taken: FakeFs = .{ .exists = true };
    outcome = moveSteps(&taken, &job);
    try std.testing.expectEqual(Step.destination_exists, outcome.failed.step);
    try std.testing.expect(!taken.released and !taken.copied);
}

test "a failure after the rename deletes the copy and puts the folder back" {
    const cases = [_]struct { fs: FakeFs, step: Step }{
        .{ .fs = .{ .fail_copy = true }, .step = .copy },
        .{ .fs = .{ .fail_verify = true }, .step = .verify },
        .{ .fs = .{ .fail_link = true }, .step = .link },
    };
    for (cases) |case| {
        var fs = case.fs;
        var job = testJob();
        const outcome = moveSteps(&fs, &job);
        try std.testing.expectEqual(case.step, outcome.failed.step);
        try std.testing.expect(outcome.failed.restored);
        try std.testing.expect(!fs.copied and !fs.released and !fs.linked and !fs.original_removed);
        try std.testing.expectEqual(Phase.undoing, job.currentPhase());
    }
}

test "cancelling undoes the move, and a failed undo is reported" {
    var fs: FakeFs = .{ .cancel_during_copy = true };
    var job = testJob();
    var outcome = moveSteps(&fs, &job);
    try std.testing.expect(outcome.cancelled.restored);
    try std.testing.expect(!fs.copied and !fs.released and !fs.linked);

    var stuck: FakeFs = .{ .fail_link = true, .fail_restore = true };
    job = testJob();
    outcome = moveSteps(&stuck, &job);
    try std.testing.expect(!outcome.failed.restored);
    try std.testing.expect(!stuck.original_removed);
}
