//! Dates, Easter, and the date rules that pick a seasonal palette.
//!
//! No drawing code, so the rules and the Easter calculation can be
//! unit-tested. All dates are in the Gregorian calendar.

const std = @import("std");

pub const Date = struct {
    year: i32,
    /// 1 to 12.
    month: u8,
    /// 1 to 31.
    day: u8,
};

pub const Weekday = enum(u3) { sunday, monday, tuesday, wednesday, thursday, friday, saturday };

/// A month and day, as in "Dec 25", for rules that repeat every year.
pub const MonthDay = struct {
    month: u8,
    day: u8,
};

/// When a palette applies. Three kinds cover the built-in palettes and the
/// common holidays that move.
pub const DateRule = union(enum) {
    /// From one date to another, both included. May wrap past the new year,
    /// as in Dec 26 to Mar 19.
    range: struct { from: MonthDay, to: MonthDay },
    /// Some days before Easter Sunday to some days after it, both included.
    easter: struct { before: u16 = 0, after: u16 = 0 },
    /// The nth weekday of a month (nth 1 to 5, or -1 for the last one), for
    /// `days` days starting that day, as in the 4th Thursday of November.
    weekday: struct { month: u8, weekday: Weekday, nth: i8, days: u16 = 1 },

    /// True if `date` falls inside this rule.
    pub fn matches(self: DateRule, date: Date) bool {
        const today = dayNumber(date);
        switch (self) {
            .range => |r| {
                const md = monthDayKey(date.month, date.day);
                const from = monthDayKey(r.from.month, r.from.day);
                const to = monthDayKey(r.to.month, r.to.day);
                return if (from <= to) (md >= from and md <= to) else (md >= from or md <= to);
            },
            .easter => |e| {
                const sunday = dayNumber(easter(date.year));
                return today >= sunday - e.before and today <= sunday + e.after;
            },
            .weekday => |w| {
                // A run of days can spill into the next year, so check the
                // rule in last year's calendar too.
                for ([_]i32{ date.year, date.year - 1 }) |year| {
                    const first = nthWeekday(year, w.month, w.weekday, w.nth) orelse continue;
                    const start = dayNumber(first);
                    if (today >= start and today < start + @as(i64, w.days)) return true;
                }
                return false;
            },
        }
    }
};

fn monthDayKey(month: u8, day: u8) u16 {
    return @as(u16, month) * 32 + day;
}

/// Days since 1970-01-01.
pub fn dayNumber(date: Date) i64 {
    return daysFromCivil(date.year, date.month, date.day);
}

/// Days since 1970-01-01 for a year, month (1 to 12) and day.
pub fn daysFromCivil(year_in: i64, month: i64, day: i64) i64 {
    const year = if (month <= 2) year_in - 1 else year_in;
    const era = @divFloor(year, 400);
    const year_of_era = year - era * 400;
    const month_index = if (month > 2) month - 3 else month + 9;
    const day_of_year = @divFloor(153 * month_index + 2, 5) + day - 1;
    const day_of_era = year_of_era * 365 + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100) + day_of_year;
    return era * 146097 + day_of_era - 719468;
}

/// The date `days` after 1970-01-01. The inverse of `daysFromCivil`.
pub fn fromDayNumber(days: i64) Date {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const day_of_era = z - era * 146097;
    const year_of_era = @divFloor(day_of_era - @divFloor(day_of_era, 1460) + @divFloor(day_of_era, 36524) - @divFloor(day_of_era, 146096), 365);
    const day_of_year = day_of_era - (365 * year_of_era + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100));
    const month_index = @divFloor(5 * day_of_year + 2, 153);
    const day = day_of_year - @divFloor(153 * month_index + 2, 5) + 1;
    const month = if (month_index < 10) month_index + 3 else month_index - 9;
    const year = year_of_era + era * 400 + @as(i64, if (month <= 2) 1 else 0);
    return .{ .year = @intCast(year), .month = @intCast(month), .day = @intCast(day) };
}

/// The local date for a time in Unix seconds and a UTC offset in seconds.
pub fn localDate(unix_seconds: i64, utc_offset: i64) Date {
    return fromDayNumber(@divFloor(unix_seconds + utc_offset, std.time.s_per_day));
}

pub fn weekdayOf(date: Date) Weekday {
    // 1970-01-01 was a Thursday.
    return @enumFromInt(@as(u3, @intCast(@mod(dayNumber(date) + 4, 7))));
}

pub fn daysInMonth(year: i32, month: u8) u8 {
    return switch (month) {
        4, 6, 9, 11 => 30,
        2 => if (@mod(year, 4) == 0 and (@mod(year, 100) != 0 or @mod(year, 400) == 0)) 29 else 28,
        else => 31,
    };
}

/// `date` moved by `days`, crossing months and years as needed.
pub fn addDays(date: Date, days: i64) Date {
    return fromDayNumber(dayNumber(date) + days);
}

/// `date` moved by `months`. A day past the end of the new month becomes
/// its last day, so Jan 31 plus one month is Feb 28 (or 29).
pub fn addMonths(date: Date, months: i64) Date {
    const index = @as(i64, date.year) * 12 + date.month - 1 + months;
    const year: i32 = @intCast(@divFloor(index, 12));
    const month: u8 = @intCast(@mod(index, 12) + 1);
    return .{ .year = year, .month = month, .day = @min(date.day, daysInMonth(year, month)) };
}

/// The nth `weekday` of a month (nth 1 to 5, or -1 for the last), or null
/// if the month has no such day, like a 5th Monday in most months.
pub fn nthWeekday(year: i32, month: u8, weekday: Weekday, nth: i8) ?Date {
    if (month < 1 or month > 12) return null;
    if (nth == -1) {
        const last: Date = .{ .year = year, .month = month, .day = daysInMonth(year, month) };
        const back = @mod(@as(i32, @intFromEnum(weekdayOf(last))) - @intFromEnum(weekday), 7);
        return .{ .year = year, .month = month, .day = @intCast(last.day - back) };
    }
    if (nth < 1 or nth > 5) return null;
    const first: Date = .{ .year = year, .month = month, .day = 1 };
    const ahead = @mod(@as(i32, @intFromEnum(weekday)) - @intFromEnum(weekdayOf(first)), 7);
    const day = 1 + ahead + 7 * (@as(i32, nth) - 1);
    if (day > daysInMonth(year, month)) return null;
    return .{ .year = year, .month = month, .day = @intCast(day) };
}

/// Easter Sunday, by the "anonymous Gregorian" algorithm.
pub fn easter(year: i32) Date {
    const a = @mod(year, 19);
    const b = @divFloor(year, 100);
    const c = @mod(year, 100);
    const d = @divFloor(b, 4);
    const e = @mod(b, 4);
    const f = @divFloor(b + 8, 25);
    const g = @divFloor(b - f + 1, 3);
    const h = @mod(19 * a + b - d - g + 15, 30);
    const i = @divFloor(c, 4);
    const k = @mod(c, 4);
    const l = @mod(32 + 2 * e + 2 * i - h - k, 7);
    const m = @divFloor(a + 11 * h + 22 * l, 451);
    const month = @divFloor(h + l - 7 * m + 114, 31);
    const day = @mod(h + l - 7 * m + 114, 31) + 1;
    return .{ .year = year, .month = @intCast(month), .day = @intCast(day) };
}

fn ymd(year: i32, month: u8, day: u8) Date {
    return .{ .year = year, .month = month, .day = day };
}

test "easter matches known years" {
    try std.testing.expectEqual(ymd(2000, 4, 23), easter(2000));
    try std.testing.expectEqual(ymd(2008, 3, 23), easter(2008));
    try std.testing.expectEqual(ymd(2011, 4, 24), easter(2011));
    try std.testing.expectEqual(ymd(2024, 3, 31), easter(2024));
    try std.testing.expectEqual(ymd(2025, 4, 20), easter(2025));
    try std.testing.expectEqual(ymd(2026, 4, 5), easter(2026));
    try std.testing.expectEqual(ymd(2027, 3, 28), easter(2027));
    try std.testing.expectEqual(ymd(2038, 4, 25), easter(2038));
}

test "day numbers round-trip" {
    try std.testing.expectEqual(@as(i64, 0), dayNumber(ymd(1970, 1, 1)));
    try std.testing.expectEqual(@as(i64, 20791), dayNumber(ymd(2026, 12, 4)));
    var n: i64 = -1000;
    while (n < 40000) : (n += 1) {
        try std.testing.expectEqual(n, dayNumber(fromDayNumber(n)));
    }
}

test "adding days and months" {
    try std.testing.expectEqual(Date{ .year = 2027, .month = 1, .day = 1 }, addDays(.{ .year = 2026, .month = 12, .day = 31 }, 1));
    try std.testing.expectEqual(Date{ .year = 2024, .month = 2, .day = 29 }, addDays(.{ .year = 2024, .month = 3, .day = 1 }, -1));
    try std.testing.expectEqual(Date{ .year = 2025, .month = 2, .day = 28 }, addMonths(.{ .year = 2025, .month = 1, .day = 31 }, 1));
    try std.testing.expectEqual(Date{ .year = 2025, .month = 12, .day = 15 }, addMonths(.{ .year = 2026, .month = 1, .day = 15 }, -1));
    // A year from Feb 29 is Feb 28.
    try std.testing.expectEqual(Date{ .year = 2025, .month = 2, .day = 28 }, addMonths(.{ .year = 2024, .month = 2, .day = 29 }, 12));
}

test "local date uses the offset" {
    // 2026-12-04 03:00 UTC is still Dec 3 five hours behind UTC.
    const t: i64 = 20791 * std.time.s_per_day + 3 * 3600;
    try std.testing.expectEqual(ymd(2026, 12, 4), localDate(t, 0));
    try std.testing.expectEqual(ymd(2026, 12, 3), localDate(t, -5 * 3600));
}

test "weekdays and nth weekdays" {
    try std.testing.expectEqual(Weekday.friday, weekdayOf(ymd(2026, 12, 4)));
    // US Thanksgiving 2026: the 4th Thursday of November.
    try std.testing.expectEqual(ymd(2026, 11, 26), nthWeekday(2026, 11, .thursday, 4).?);
    // US Memorial Day 2026: the last Monday of May.
    try std.testing.expectEqual(ymd(2026, 5, 25), nthWeekday(2026, 5, .monday, -1).?);
    // Feb 2026 has no 5th Monday.
    try std.testing.expectEqual(@as(?Date, null), nthWeekday(2026, 2, .monday, 5));
    try std.testing.expectEqual(@as(u8, 29), daysInMonth(2024, 2));
    try std.testing.expectEqual(@as(u8, 28), daysInMonth(2100, 2));
}

test "rules match their dates" {
    const christmas: DateRule = .{ .range = .{ .from = .{ .month = 12, .day = 1 }, .to = .{ .month = 12, .day = 25 } } };
    try std.testing.expect(christmas.matches(ymd(2026, 12, 4)));
    try std.testing.expect(!christmas.matches(ymd(2026, 12, 26)));

    const winter: DateRule = .{ .range = .{ .from = .{ .month = 12, .day = 26 }, .to = .{ .month = 3, .day = 19 } } };
    try std.testing.expect(winter.matches(ymd(2026, 12, 31)));
    try std.testing.expect(winter.matches(ymd(2027, 1, 15)));
    try std.testing.expect(winter.matches(ymd(2027, 3, 19)));
    try std.testing.expect(!winter.matches(ymd(2027, 3, 20)));

    // Palm Sunday to Easter Sunday 2026: Mar 29 to Apr 5.
    const holy_week: DateRule = .{ .easter = .{ .before = 7 } };
    try std.testing.expect(!holy_week.matches(ymd(2026, 3, 28)));
    try std.testing.expect(holy_week.matches(ymd(2026, 3, 29)));
    try std.testing.expect(holy_week.matches(ymd(2026, 4, 5)));
    try std.testing.expect(!holy_week.matches(ymd(2026, 4, 6)));

    const thanksgiving: DateRule = .{ .weekday = .{ .month = 11, .weekday = .thursday, .nth = 4 } };
    try std.testing.expect(thanksgiving.matches(ymd(2026, 11, 26)));
    try std.testing.expect(!thanksgiving.matches(ymd(2026, 11, 27)));

    // A run that crosses into January: the last Monday of December for 10 days.
    const late: DateRule = .{ .weekday = .{ .month = 12, .weekday = .monday, .nth = -1, .days = 10 } };
    try std.testing.expect(late.matches(ymd(2027, 1, 6))); // 2026-12-28 + 9 days
    try std.testing.expect(!late.matches(ymd(2027, 1, 7)));
}
