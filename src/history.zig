//! When each drive was last scanned all the way through.
//!
//! Saved in `diskmosaic.ini` next to the settings, one line per drive:
//! `last_scan.<key>=<unix seconds>`. The key is the drive's volume ID on
//! Windows (so a USB drive keeps its date when it gets another letter) and its
//! path elsewhere. Pure data and text, so it is unit-testable.

const std = @import("std");
const builtin = @import("builtin");

pub const key_prefix = "last_scan.";
pub const max_entries = 64;
pub const max_key_len = 200;

const Entry = struct {
    key_buf: [max_key_len]u8 = undefined,
    key_len: usize = 0,
    /// Unix seconds, UTC.
    time: i64 = 0,

    fn key(self: *const Entry) []const u8 {
        return self.key_buf[0..self.key_len];
    }
};

pub const History = struct {
    entries: [max_entries]Entry = undefined,
    len: usize = 0,

    /// When `key` was last scanned, or null if never.
    pub fn get(self: *const History, key: []const u8) ?i64 {
        for (self.entries[0..self.len]) |*entry| {
            if (std.mem.eql(u8, entry.key(), key)) return entry.time;
        }
        return null;
    }

    /// Record a scan of `key` at `time`. Keys that can't be saved on one line
    /// are ignored. When full, the entry scanned longest ago makes room.
    pub fn set(self: *History, key: []const u8, time: i64) void {
        if (!validKey(key)) return;
        for (self.entries[0..self.len]) |*entry| {
            if (std.mem.eql(u8, entry.key(), key)) {
                entry.time = time;
                return;
            }
        }
        var slot: *Entry = undefined;
        if (self.len < max_entries) {
            slot = &self.entries[self.len];
            self.len += 1;
        } else {
            slot = &self.entries[0];
            for (self.entries[1..]) |*entry| {
                if (entry.time < slot.time) slot = entry;
            }
        }
        @memcpy(slot.key_buf[0..key.len], key);
        slot.key_len = key.len;
        slot.time = time;
    }
};

fn validKey(key: []const u8) bool {
    if (key.len == 0 or key.len > max_key_len) return false;
    return std.mem.indexOfAny(u8, key, "\r\n") == null;
}

/// Read the `last_scan.` lines from the settings file's text; other lines
/// are skipped. The value is split off at the last `=`, since a path used as
/// a key may itself contain one.
pub fn parse(text: []const u8) History {
    var result: History = .{};
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t");
        if (!std.mem.startsWith(u8, line, key_prefix)) continue;
        const eq = std.mem.lastIndexOfScalar(u8, line, '=') orelse continue;
        const key = line[key_prefix.len..eq];
        const time = std.fmt.parseInt(i64, std.mem.trim(u8, line[eq + 1 ..], " \t"), 10) catch continue;
        result.set(key, time);
    }
    return result;
}

/// Write the `last_scan.` lines into `buf`. Returns the bytes written, or
/// null if `buf` is too small.
pub fn format(buf: []u8, history: *const History) ?usize {
    var used: usize = 0;
    for (history.entries[0..history.len]) |*entry| {
        const line = std.fmt.bufPrint(buf[used..], "{s}{s}={d}\n", .{ key_prefix, entry.key(), entry.time }) catch return null;
        used += line.len;
    }
    return used;
}

const month_names = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

/// A scan time for people: "Today, 3:05 PM", "Yesterday, 9:12 AM", or
/// "Dec 4, 2026". `utc_offset` is the local time zone's offset in seconds.
pub fn describe(buf: []u8, time: i64, now: i64, utc_offset: i64) []const u8 {
    const local = time + utc_offset;
    const local_now = now + utc_offset;
    const day = @divFloor(local, std.time.s_per_day);
    const today = @divFloor(local_now, std.time.s_per_day);

    const secs_of_day: u64 = @intCast(@mod(local, std.time.s_per_day));
    const hour24 = secs_of_day / 3600;
    const minute = (secs_of_day % 3600) / 60;
    const hour12 = if (hour24 % 12 == 0) 12 else hour24 % 12;
    const am_pm = if (hour24 < 12) "AM" else "PM";

    if (day == today) {
        return std.fmt.bufPrint(buf, "Today, {d}:{d:0>2} {s}", .{ hour12, minute, am_pm }) catch buf[0..0];
    }
    if (day == today - 1) {
        return std.fmt.bufPrint(buf, "Yesterday, {d}:{d:0>2} {s}", .{ hour12, minute, am_pm }) catch buf[0..0];
    }
    if (day < 0) return std.fmt.bufPrint(buf, "Unknown", .{}) catch buf[0..0];
    const epoch_day = std.time.epoch.EpochDay{ .day = @intCast(day) };
    const year_day = epoch_day.calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    return std.fmt.bufPrint(buf, "{s} {d}, {d}", .{
        month_names[@intFromEnum(month_day.month) - 1],
        month_day.day_index + 1,
        year_day.year,
    }) catch buf[0..0];
}

/// The local time zone's offset from UTC in seconds, right now. Windows
/// only; elsewhere times are shown in UTC.
pub fn localUtcOffset() i64 {
    if (builtin.os.tag != .windows) return 0;
    var utc: win32.SYSTEMTIME = undefined;
    var local: win32.SYSTEMTIME = undefined;
    win32.GetSystemTime(&utc);
    win32.GetLocalTime(&local);
    // Read close together, so the difference is the offset to within a
    // second; round to the nearest minute to drop that second.
    const diff = systemTimeSeconds(local) - systemTimeSeconds(utc);
    return @divFloor(diff + 30, 60) * 60;
}

fn systemTimeSeconds(t: win32.SYSTEMTIME) i64 {
    return daysFromCivil(t.year, t.month, t.day) * std.time.s_per_day +
        @as(i64, t.hour) * 3600 + @as(i64, t.minute) * 60 + @as(i64, t.second);
}

/// Days since 1970-01-01 for a date in the Gregorian calendar.
fn daysFromCivil(year_in: i64, month: i64, day: i64) i64 {
    const year = if (month <= 2) year_in - 1 else year_in;
    const era = @divFloor(year, 400);
    const year_of_era = year - era * 400;
    const month_index = if (month > 2) month - 3 else month + 9;
    const day_of_year = @divFloor(153 * month_index + 2, 5) + day - 1;
    const day_of_era = year_of_era * 365 + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100) + day_of_year;
    return era * 146097 + day_of_era - 719468;
}

const win32 = struct {
    const SYSTEMTIME = extern struct {
        year: u16,
        month: u16,
        day_of_week: u16,
        day: u16,
        hour: u16,
        minute: u16,
        second: u16,
        milliseconds: u16,
    };
    extern "kernel32" fn GetSystemTime(time: *SYSTEMTIME) callconv(.winapi) void;
    extern "kernel32" fn GetLocalTime(time: *SYSTEMTIME) callconv(.winapi) void;
};

test "set, get, and replace" {
    var history: History = .{};
    try std.testing.expectEqual(@as(?i64, null), history.get("C:\\"));
    history.set("C:\\", 100);
    history.set("D:\\", 200);
    history.set("C:\\", 300);
    try std.testing.expectEqual(@as(?i64, 300), history.get("C:\\"));
    try std.testing.expectEqual(@as(?i64, 200), history.get("D:\\"));
    try std.testing.expectEqual(@as(usize, 2), history.len);
    // Keys that would break the file are refused.
    history.set("bad\nkey", 1);
    history.set("", 1);
    try std.testing.expectEqual(@as(usize, 2), history.len);
}

test "when full, the oldest scan makes room" {
    var history: History = .{};
    var key_buf: [16]u8 = undefined;
    for (0..max_entries) |i| {
        const key = try std.fmt.bufPrint(&key_buf, "k{d}", .{i});
        history.set(key, @intCast(1000 + i));
    }
    history.set("k0", 1); // now the oldest
    history.set("new", 5000);
    try std.testing.expectEqual(@as(usize, max_entries), history.len);
    try std.testing.expectEqual(@as(?i64, null), history.get("k0"));
    try std.testing.expectEqual(@as(?i64, 5000), history.get("new"));
    try std.testing.expectEqual(@as(?i64, 1001), history.get("k1"));
}

test "parse round-trips format and ignores other lines" {
    var history: History = .{};
    history.set("\\\\?\\Volume{0e5f6c3a-1b2c-4d5e-8f90-123456789abc}\\", 1_764_806_400);
    history.set("/mnt/a=b", 42);
    var buf: [1024]u8 = undefined;
    const used = format(&buf, &history).?;
    var text_buf: [1200]u8 = undefined;
    const text = try std.fmt.bufPrint(&text_buf, "# settings\nfont=arial\n{s}last_scan.broken=abc\n", .{buf[0..used]});
    const parsed = parse(text);
    try std.testing.expectEqual(@as(usize, 2), parsed.len);
    try std.testing.expectEqual(@as(?i64, 1_764_806_400), parsed.get("\\\\?\\Volume{0e5f6c3a-1b2c-4d5e-8f90-123456789abc}\\"));
    try std.testing.expectEqual(@as(?i64, 42), parsed.get("/mnt/a=b"));
}

test "describe: today, yesterday, and older dates" {
    var buf: [40]u8 = undefined;
    // 2026-12-04 15:05:00 UTC.
    const now: i64 = 1_796_396_700;
    try std.testing.expectEqualStrings("Today, 3:05 PM", describe(&buf, now, now, 0));
    try std.testing.expectEqualStrings("Today, 12:00 AM", describe(&buf, now - 15 * 3600 - 5 * 60, now, 0));
    try std.testing.expectEqualStrings("Yesterday, 11:59 PM", describe(&buf, now - 15 * 3600 - 6 * 60, now, 0));
    try std.testing.expectEqualStrings("Dec 2, 2026", describe(&buf, now - 2 * std.time.s_per_day, now, 0));
    try std.testing.expectEqualStrings("Feb 29, 2024", describe(&buf, 1_709_210_000, now, 0));
    // Five hours behind UTC, 3:05 PM UTC is 10:05 AM local.
    try std.testing.expectEqualStrings("Today, 10:05 AM", describe(&buf, now, now, -5 * 3600));
}

test "daysFromCivil matches known dates" {
    try std.testing.expectEqual(@as(i64, 0), daysFromCivil(1970, 1, 1));
    try std.testing.expectEqual(@as(i64, 19782), daysFromCivil(2024, 2, 29));
    try std.testing.expectEqual(@as(i64, 20791), daysFromCivil(2026, 12, 4));
}
