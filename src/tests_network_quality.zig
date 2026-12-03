//! Matching, result ordering and the explicit speed-test panel; no network is run.
const std = @import("std");
const font = @import("font.zig");
const network = @import("network_quality.zig");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const Index = @import("apps.zig").Index;
const view = @import("view.zig");
const results = @import("results.zig");
const press = @import("tests.zig").press;

const Stub = struct {
    starts: usize = 0,
    stops: usize = 0,

    fn host(st: *Stub) view.Host {
        return .{ .ctx = st, .open = open, .hide = hide, .speed_test = speedTest };
    }

    fn open(_: *anyopaque, _: []const u8) void {}
    fn hide(_: *anyopaque) void {}

    fn speedTest(ctx: *anyopaque, start: bool) void {
        const st: *Stub = @ptrCast(@alignCast(ctx));
        if (start) st.starts += 1 else st.stops += 1;
    }
};

test "speedtest is first on Mac and leaves the search available" {
    const gpa = std.testing.allocator;
    var ix: Index = .init(gpa);
    defer ix.deinit();
    var r: results.Results = .{};
    const web = [_][]const u8{"speedtest"};
    r.build("speedtest", &ix, &.{}, &web, &.{});
    if (@import("builtin").os.tag == .macos) {
        try std.testing.expectEqual(results.Kind.speed_test, r.rows[0].kind);
        try std.testing.expectEqualStrings("Network", r.section(0).?);
        var has_google = false;
        for (r.slice()) |row| has_google = has_google or row.kind == .search_web;
        try std.testing.expect(has_google);
    } else {
        for (r.slice()) |row| try std.testing.expect(row.kind != .speed_test);
        try std.testing.expectEqual(results.Kind.search_web, r.rows[0].kind);
    }
    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("", results.url(&buf, .speed_test, "speedtest"));
}

test "the Mac speed-test row runs only on Return; completion, retry and Escape" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    var ix: Index = .init(gpa);
    defer ix.deinit();
    var stub: Stub = .{};
    var s: view.Nanolight = .{ .index = &ix };
    defer s.query.deinit();
    s.host = stub.host();
    s.reveal();
    var t: ui.Tester = undefined;
    try t.init(gpa, .init(&s, view.Nanolight.view), .{ .width = view.width, .height = view.max_height, .theme = font.themed(.light) });
    defer t.deinit();
    t.settle(1);

    press(&t, &.{.{ .insert = "speedtest" }});
    try std.testing.expectEqual(results.Kind.speed_test, s.res.rows[0].kind);
    try std.testing.expectEqual(@as(usize, 0), stub.starts);
    try std.testing.expect(t.hasText("Run Speed Test"));

    press(&t, &.{.{ .command = .insert_newline }});
    try std.testing.expectEqual(@as(usize, 1), stub.starts);
    try std.testing.expectEqual(network.Status.running, s.speed_status);
    try std.testing.expect(t.hasText("Measuring your connection…"));
    try std.testing.expectEqualStrings("speedtest", s.query.text());

    s.speedTestCompleted(.{ .download_mbps = 125.0, .upload_mbps = 42.0, .idle_ms = 17.4, .responsiveness_rpm = 825 });
    t.settle(1);
    try std.testing.expectEqual(network.Status.complete, s.speed_status);
    try std.testing.expect(t.hasText("125.0"));
    try std.testing.expect(t.hasText("42.0"));
    try std.testing.expect(t.hasText("Idle latency · 17.4 ms"));
    try std.testing.expect(t.hasText("Responsiveness · 825 RPM"));

    press(&t, &.{.{ .command = .insert_newline }});
    try std.testing.expectEqual(@as(usize, 2), stub.starts);
    try std.testing.expectEqual(network.Status.running, s.speed_status);
    s.speedTestFailed(.test_failed);
    t.settle(1);
    try std.testing.expectEqual(network.Status.failed, s.speed_status);
    try std.testing.expect(t.hasText("Apple's networkQuality test failed. Check your connection and try again."));

    _ = t.shortcut(.{ .key = ui.Shortcut.escape });
    t.settle(1);
    try std.testing.expectEqual(@as(usize, 1), stub.stops);
    try std.testing.expectEqual(network.Status.idle, s.speed_status);
    try std.testing.expectEqualStrings("speedtest", s.query.text());
    try std.testing.expect(t.hasText("Run Speed Test"));
}
