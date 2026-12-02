//! What Nanolight learns (learn.zig), end to end: picks in the ranking and
//! the panel, counts kept before recency carried over, what is kept read
//! back, and the synced record against a copy from before (0.2.16, its
//! settings.zig kept below, test-only), both ways round.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const t = std.testing;
const apps = @import("apps.zig");
const Index = apps.Index;
const search = @import("search.zig");
const settings = @import("settings.zig");
const learn = @import("learn.zig");
const view = @import("view.zig");
const font = @import("font.zig");
const tests = @import("tests.zig");

const day = std.time.s_per_day;
const t0: i64 = 1_800_000_000;

fn indexOf(gpa: std.mem.Allocator, names: []const []const u8) !Index {
    var ix: Index = .init(gpa);
    errdefer ix.deinit();
    for (names) |n| {
        var buf: [64]u8 = undefined;
        try ix.add(n, try std.fmt.bufPrint(&buf, "/Applications/{s}.app", .{n}));
    }
    ix.sort();
    return ix;
}

fn top(ix: *const Index, q: []const u8) []const u8 {
    var out: [6]search.Ranked = undefined;
    const n = search.rankApps(q, ix, ix.boost.items, &out);
    return if (n == 0) "" else ix.names.items[out[0].index];
}

test "a pick lifts its app over a slightly better match, never over one named exactly that" {
    var ix = try indexOf(t.allocator, &.{ "Calculator", "Calendar", "Notes", "Notes Helper", "Chess", "Google Chrome" });
    defer ix.deinit();
    // Calculator, used daily: it leads "ca" (and Calendar, by a hair, would
    // without it).
    for (0..30) |d| ix.openedAt(ix.find("Calculator").?, "", null, t0 - @as(i64, @intCast(d)) * day);
    try t.expectEqualStrings("Calculator", top(&ix, "ca"));
    // Calendar, opened once for "ca": it leads "ca" and "c", not "calc".
    ix.openedAt(ix.find("Calendar").?, "ca", null, t0);
    try t.expectEqualStrings("Calendar", top(&ix, "ca"));
    try t.expectEqualStrings("Calendar", top(&ix, "C"));
    try t.expectEqualStrings("Calculator", top(&ix, "calc"));
    // A word's start over a prefix: Chrome for "ch", not Chess.
    try t.expectEqualStrings("Chess", top(&ix, "ch"));
    ix.openedAt(ix.find("Google Chrome").?, "ch", null, t0);
    try t.expectEqualStrings("Google Chrome", top(&ix, "ch"));
    // Notes Helper opened for "notes": still under Notes for "notes", just
    // under it; first for "note", which no app is named.
    ix.openedAt(ix.find("Notes Helper").?, "notes", null, t0);
    var out: [6]search.Ranked = undefined;
    const n = search.rankApps("Notes ", &ix, ix.boost.items, &out);
    try t.expect(n >= 2);
    try t.expectEqualStrings("Notes", ix.names.items[out[0].index]);
    try t.expectEqualStrings("Notes Helper", ix.names.items[out[1].index]);
    try t.expectEqual(out[0].match.score - 1, out[1].match.score);
    try t.expectEqualStrings("Notes Helper", top(&ix, "note"));
    // Used more than Notes Helper, Notes still wins "notes" by its name.
    for (0..10) |_| ix.openedAt(ix.find("Notes").?, "", null, t0);
    try t.expectEqualStrings("Notes", top(&ix, "notes"));
}

test "opening without a text, or with one too long, teaches nothing" {
    var ix = try indexOf(t.allocator, &.{ "Calculator", "Calendar" });
    defer ix.deinit();
    ix.openedAt(1, "", null, t0);
    ix.openedAt(1, "   ", null, t0);
    const long: [40]u8 = @splat('c');
    ix.openedAt(1, &long, null, t0);
    try t.expectEqual(@as(?u32, null), ix.picks.lookup("c"));
}

test "only an app's row teaches: not the answer, a search or Google's words" {
    const gpa = t.allocator;
    var ix = try indexOf(gpa, &.{ "Chess", "Google Chrome", "Calculator" });
    defer ix.deinit();
    var probe: tests.Probe = .{};
    var mem: nanoui.kv.Memory = .{ .gpa = gpa };
    defer mem.deinit();
    var s: view.Nanolight = .{ .index = &ix, .kv = mem.store() };
    defer s.query.deinit();
    s.host = .{ .ctx = &probe, .open = probeOpen, .hide = probeHide };
    s.reveal();
    var tt: ui.Tester = undefined;
    try tt.init(gpa, .init(&s, view.Nanolight.view), .{ .width = view.width, .height = 480, .theme = font.themed(.dark_theme) });
    defer tt.deinit();
    tt.settle(1);
    // The answer, copied; a search for what no app is called.
    for ([_][]const u8{ "2+2", "zqxjv" }) |q| {
        tests.press(&tt, &.{ .{ .command = .select_all }, .{ .command = .delete_backward }, .{ .insert = q } });
        tests.press(&tt, &.{.{ .command = .insert_newline }});
    }
    for (ix.picks.slots) |slot| try t.expectEqual(@as(u8, 0), slot.len);
    try t.expect(!mem.store().has("nanolight.picks"));
    // Chrome, a row down under Chess, for "ch": next time it leads.
    tests.press(&tt, &.{ .{ .command = .select_all }, .{ .command = .delete_backward }, .{ .insert = "ch" } });
    try t.expectEqual(@as(u32, ix.find("Chess").?), s.res.rows[0].app);
    try t.expect(tt.shortcut(.{ .key = ui.Shortcut.down }));
    tests.press(&tt, &.{.{ .command = .insert_newline }});
    try t.expectEqualStrings("/Applications/Google Chrome.app", probe.opened[0..probe.opened_len]);
    try t.expectEqual(@as(?u32, ix.find("Google Chrome").?), ix.picks.lookup("ch"));
    // The panel again, the same text typed.
    s.reveal();
    tests.press(&tt, &.{ .{ .command = .select_all }, .{ .command = .delete_backward }, .{ .insert = "ch" } });
    try t.expectEqual(@as(u32, ix.find("Google Chrome").?), s.res.rows[0].app);
    // Kept, as text and path.
    const kept = (try mem.store().get(gpa, "nanolight.picks")).?;
    defer gpa.free(kept);
    try t.expectEqualStrings("ch\t/Applications/Google Chrome.app\n", kept);
}

fn probeOpen(ctx: *anyopaque, target: []const u8) void {
    const p: *tests.Probe = @ptrCast(@alignCast(ctx));
    @memcpy(p.opened[0..target.len], target);
    p.opened_len = target.len;
}

fn probeHide(_: *anyopaque) void {}

test "counts kept before recency carry over as they ranked, once, then fade" {
    var mem: nanoui.kv.Memory = .{ .gpa = t.allocator };
    defer mem.deinit();
    // As 0.2.16 kept them; Calendar by its name, as older copies did.
    const before = "/Applications/Safari.app\t5\n/Applications/Notes.app\t40\nCalendar\t2\n/Applications/Gone.app\t9\n";
    try mem.put("nanolight.launches", before);
    var ix = try indexOf(t.allocator, &.{ "Safari", "Notes", "Calendar", "Mail" });
    defer ix.deinit();
    ix.starters = &.{ "Mail", "Safari" };
    ix.loadAt(mem.store(), t0);
    const safari = ix.find("Safari").?;
    const notes = ix.find("Notes").?;
    const calendar = ix.find("Calendar").?;
    // Lifted as the counts lifted them (25 a count, up to 250) ...
    try t.expectEqual(@as(u16, 125), ix.boost.items[safari]);
    try t.expectEqual(@as(u16, 250), ix.boost.items[notes]);
    try t.expectEqual(@as(u16, 50), ix.boost.items[calendar]);
    try t.expectEqual(@as(u16, 0), ix.boost.items[ix.find("Mail").?]);
    // ... and suggested in the order they were.
    var out: [5]u32 = undefined;
    try t.expectEqual(@as(usize, 4), ix.suggestions(&out));
    try t.expectEqualSlices(u32, &.{ notes, safari, calendar, ix.find("Mail").? }, out[0..4]);
    // The counts are kept as they were, for a copy from before; the start
    // beside them, at once.
    const counts = (try mem.store().get(t.allocator, "nanolight.launches")).?;
    defer t.allocator.free(counts);
    try t.expectEqualStrings("/Applications/Calendar.app\t2\n/Applications/Notes.app\t40\n/Applications/Safari.app\t5\n", counts);
    try t.expect(mem.store().has("nanolight.recent"));
    // A week on, not started again: faded.
    var later = try indexOf(t.allocator, &.{ "Safari", "Notes", "Calendar", "Mail" });
    defer later.deinit();
    later.loadAt(mem.store(), t0 + 7 * day);
    try t.expectEqual(ix.warm.items[safari], later.warm.items[safari]);
    try t.expectEqual(@as(u16, 88), later.boost.items[safari]);
    try t.expectEqual(@as(u16, 5), later.launches.items[safari]);
    // A brand-new install: nothing lifted, the starters suggested.
    var fresh = try indexOf(t.allocator, &.{ "Safari", "Mail" });
    defer fresh.deinit();
    fresh.starters = &.{ "Mail", "Safari" };
    var empty: nanoui.kv.Memory = .{ .gpa = t.allocator };
    defer empty.deinit();
    fresh.loadAt(empty.store(), t0);
    for (fresh.boost.items) |b| try t.expectEqual(@as(u16, 0), b);
    try t.expectEqual(@as(usize, 2), fresh.suggestions(&out));
    try t.expectEqualStrings("Mail", fresh.names.items[out[0]]);
    try t.expect(!empty.store().has("nanolight.recent"));
}

test "what is kept reads back the same, and the latest used is suggested first" {
    var mem: nanoui.kv.Memory = .{ .gpa = t.allocator };
    defer mem.deinit();
    var ix = try indexOf(t.allocator, &.{ "Safari", "Notes", "Mail", "Maps" });
    defer ix.deinit();
    // Notes used a lot a month ago, Mail twice this week, Maps for "ma".
    for (0..8) |k| ix.openedAt(ix.find("Notes").?, "", mem.store(), t0 - 40 * day + @as(i64, @intCast(k)) * day);
    ix.openedAt(ix.find("Mail").?, "", mem.store(), t0 - 2 * day);
    ix.openedAt(ix.find("Mail").?, "", mem.store(), t0 - day);
    ix.openedAt(ix.find("Maps").?, "ma", mem.store(), t0);
    var back = try indexOf(t.allocator, &.{ "Maps", "Mail", "Safari", "Notes", "Weather" });
    defer back.deinit();
    back.loadAt(mem.store(), t0);
    for ([_][]const u8{ "Safari", "Notes", "Mail", "Maps" }) |name| {
        const a = ix.find(name).?;
        const b = back.find(name).?;
        try t.expectEqual(ix.launches.items[a], back.launches.items[b]);
        try t.expectEqual(ix.warm.items[a], back.warm.items[b]);
        try t.expectEqual(ix.boost.items[a], back.boost.items[b]);
    }
    try t.expectEqual(@as(?u32, back.find("Maps").?), back.picks.lookup("ma"));
    try t.expectEqualStrings("Maps", top(&back, "ma"));
    // Notes was opened most (8), Mail lately (twice): Mail first.
    var out: [3]u32 = undefined;
    _ = back.suggestions(&out);
    try t.expectEqualStrings("Mail", back.names.items[out[0]]);
    try t.expectEqualStrings("Notes", back.names.items[out[1]]);
    try t.expectEqualStrings("Maps", back.names.items[out[2]]);
}

// ----- the synced record, against 0.2.16's settings.zig -----

/// settings.zig as 0.2.16 has it (copied unchanged but for names): what a
/// copy from before reads, merges and sends.
const Old = struct {
    const Launch = struct {
        name: []const u8,
        path: []const u8 = "",
        count: u16,
    };

    const Settings = struct {
        v: u8 = 1,
        hotkey: []const u8,
        suggest: bool,
        at: i64,
        launches: []const Launch = &.{},
    };

    fn encode(gpa: std.mem.Allocator, s: Settings) ![]u8 {
        return std.json.Stringify.valueAlloc(gpa, s, .{});
    }

    fn decode(arena: std.mem.Allocator, body: []const u8) ?Settings {
        const s = std.json.parseFromSliceLeaky(Settings, arena, body, .{ .ignore_unknown_fields = true }) catch return null;
        if (s.v != 1 or s.hotkey.len == 0 or s.hotkey.len > 32) return null;
        return s;
    }

    fn merge(arena: std.mem.Allocator, local: Settings, remote: Settings, prefer_remote: bool) !Settings {
        const theirs = prefer_remote or remote.at > local.at;
        var out: Settings = if (theirs)
            .{ .hotkey = remote.hotkey, .suggest = remote.suggest, .at = remote.at }
        else
            .{ .hotkey = local.hotkey, .suggest = local.suggest, .at = local.at };
        var list: std.ArrayList(Launch) = .empty;
        for ([_][]const Launch{ local.launches, remote.launches }) |side| for (side) |l| {
            if (l.name.len == 0 or l.name.len > 255) continue;
            if (l.path.len > 512) continue;
            for (list.items) |*have| {
                if (launchSame(have.*, l)) {
                    have.count = @max(have.count, l.count);
                    if (have.path.len == 0 and l.path.len > 0) have.path = l.path;
                    break;
                }
            } else try list.append(arena, l);
        };
        std.sort.pdq(Launch, list.items, {}, struct {
            fn f(_: void, a: Launch, b: Launch) bool {
                return std.mem.lessThan(u8, launchSortKey(a), launchSortKey(b));
            }
        }.f);
        out.launches = list.items;
        return out;
    }

    fn same(a: Settings, b: Settings) bool {
        if (!std.mem.eql(u8, a.hotkey, b.hotkey) or a.suggest != b.suggest or a.at != b.at or a.launches.len != b.launches.len) return false;
        for (a.launches, b.launches) |x, y| if (x.count != y.count or !launchSame(x, y)) return false;
        return true;
    }

    fn launchSame(a: Launch, b: Launch) bool {
        if (a.path.len > 0 and b.path.len > 0) return std.mem.eql(u8, a.path, b.path);
        return std.mem.eql(u8, a.name, b.name);
    }

    fn launchSortKey(l: Launch) []const u8 {
        if (l.path.len > 0) return l.path;
        return l.name;
    }
};

fn count(launches: anytype, path: []const u8) ?u16 {
    for (launches) |l| if (std.mem.eql(u8, l.path, path)) return l.count;
    return null;
}

fn warmOf(launches: []const settings.Launch, path: []const u8) ?i64 {
    for (launches) |l| if (std.mem.eql(u8, l.path, path)) return l.warm;
    return null;
}

const safari_path = "/Applications/Safari.app";
const notes_path = "/Applications/Notes.app";
const mail_path = "/Applications/Mail.app";

test "a copy from before takes this one's record, and sends nothing back for it" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // In the order a merge leaves it (by path), as on the server.
    const new: settings.Settings = .{ .hotkey = "opt_space", .suggest = true, .at = 200, .launches = &.{
        .{ .name = "Notes", .path = notes_path, .count = 2, .warm = t0 - 9 * day },
        .{ .name = "Safari", .path = safari_path, .count = 5, .warm = t0 + 3 * day },
    } };
    const body = try settings.encode(a, new);
    // It reads it, `warm` passed over, and keeps the higher counts.
    const theirs = Old.decode(a, body).?;
    try t.expectEqual(@as(?u16, 5), count(theirs.launches, safari_path));
    const here: Old.Settings = .{ .hotkey = "cmd_space", .suggest = false, .at = 100, .launches = &.{
        .{ .name = "Safari", .path = safari_path, .count = 3 },
        .{ .name = "Mail", .path = mail_path, .count = 4 },
    } };
    const merged = try Old.merge(a, here, theirs, false);
    try t.expectEqualStrings("opt_space", merged.hotkey);
    try t.expectEqual(@as(?u16, 5), count(merged.launches, safari_path));
    try t.expectEqual(@as(?u16, 4), count(merged.launches, mail_path));
    // Nothing new on its side: it sends nothing (the record keeps `warm`).
    try t.expect(Old.same(try Old.merge(a, .{ .hotkey = "x", .suggest = true, .at = 1 }, theirs, false), theirs));
    // A first sync there: the account's choices, as before.
    try t.expectEqualStrings("opt_space", (try Old.merge(a, .{ .hotkey = "ctrl_space", .suggest = false, .at = 900 }, theirs, true)).hotkey);
    // What it sends reads here, no `warm` in it.
    const sent = settings.decode(a, try Old.encode(a, merged)).?;
    try t.expectEqual(@as(?i64, 0), warmOf(sent.launches, safari_path));
}

test "this copy takes a record from before, keeps its recency, and starts one for counts it never saw" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Sent by a copy from before: Mail opened 7 times there, never here.
    const old: Old.Settings = .{ .hotkey = "opt_space", .suggest = false, .at = 300, .launches = &.{
        .{ .name = "Safari", .path = safari_path, .count = 9 },
        .{ .name = "Mail", .path = mail_path, .count = 7 },
    } };
    const theirs = settings.decode(a, try Old.encode(a, old)).?;
    var ix = try indexOf(t.allocator, &.{ "Safari", "Notes", "Mail" });
    defer ix.deinit();
    ix.openedAt(ix.find("Safari").?, "", null, t0 - 30 * day);
    ix.openedAt(ix.find("Notes").?, "", null, t0 - day);
    const here: settings.Settings = .{ .hotkey = "cmd_space", .suggest = true, .at = 100, .launches = &.{
        .{ .name = "Safari", .path = safari_path, .count = 1, .warm = ix.warm.items[ix.find("Safari").?] },
        .{ .name = "Notes", .path = notes_path, .count = 1, .warm = ix.warm.items[ix.find("Notes").?] },
    } };
    for ([_]bool{ false, true }) |first| {
        const m = try settings.merge(a, here, theirs, first);
        try t.expectEqualStrings("opt_space", m.hotkey);
        try t.expectEqual(@as(?u16, 9), count(m.launches, safari_path));
        try t.expectEqual(@as(?u16, 7), count(m.launches, mail_path));
        // Its recency kept, none made up; so it differs, and goes back up.
        try t.expectEqual(here.launches[0].warm, warmOf(m.launches, safari_path).?);
        try t.expectEqual(@as(?i64, 0), warmOf(m.launches, mail_path));
        try t.expect(!settings.same(m, theirs));
        // Taken here: Mail lifts as the copy from before ranks it (7
        // counts, 175 points), from now; Safari keeps its own, faded month.
        var mem: nanoui.kv.Memory = .{ .gpa = t.allocator };
        defer mem.deinit();
        var took = try indexOf(t.allocator, &.{ "Safari", "Notes", "Mail" });
        defer took.deinit();
        @memcpy(took.warm.items, ix.warm.items);
        @memcpy(took.launches.items, ix.launches.items);
        took.syncedAt(m.launches, mem.store(), t0);
        try t.expectEqual(@as(u16, 175), took.boost.items[took.find("Mail").?]);
        try t.expectEqual(@as(u16, 9), took.launches.items[took.find("Safari").?]);
        try t.expectEqual(ix.warm.items[ix.find("Safari").?], took.warm.items[took.find("Safari").?]);
        try t.expect(took.boost.items[took.find("Safari").?] < 25);
        try t.expect(mem.store().has("nanolight.recent"));
        // Synced again, Mail isn't started again.
        const w = took.warm.items[took.find("Mail").?];
        took.syncedAt(m.launches, null, t0 + day);
        try t.expectEqual(w, took.warm.items[took.find("Mail").?]);
    }
}

test "two copies that keep recency merge it by the later, either way round, and settle" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const here: settings.Settings = .{ .hotkey = "cmd_space", .suggest = true, .at = 100, .launches = &.{
        .{ .name = "Safari", .path = safari_path, .count = 5, .warm = t0 - 20 * day },
        .{ .name = "Notes", .path = notes_path, .count = 1, .warm = t0 },
    } };
    const there: settings.Settings = .{ .hotkey = "opt_space", .suggest = false, .at = 200, .launches = &.{
        .{ .name = "Safari", .path = safari_path, .count = 2, .warm = t0 - day },
        .{ .name = "Mail", .path = mail_path, .count = 3, .warm = t0 + 2 * day },
    } };
    const m = try settings.merge(a, here, there, false);
    try t.expectEqual(@as(?u16, 5), count(m.launches, safari_path));
    try t.expectEqual(@as(?i64, t0 - day), warmOf(m.launches, safari_path));
    try t.expectEqual(@as(?i64, t0 + 2 * day), warmOf(m.launches, mail_path));
    try t.expect(settings.same(m, try settings.merge(a, there, here, false)));
    // Through JSON and merged again: the same, so nothing more is sent.
    const back = settings.decode(a, try settings.encode(a, m)).?;
    try t.expect(settings.same(m, back));
    try t.expect(settings.same(back, try settings.merge(a, m, back, false)));
}
