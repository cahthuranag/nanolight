//! The speed-test screen: Apple's measurements, or its current status.
const network = @import("network_quality.zig");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const pview = @import("view.zig");
const Palette = pview.Palette;

pub const height: f32 = pview.header_h + pview.footer_h + 2 + 158;

pub fn keys(s: *pview.Nanolight, c: *ui.Context) void {
    if (c.shortcut(.{ .key = ui.Shortcut.escape })) return s.dismissSpeedTest();
    const ret = !c.input.repeat and (c.input.key == .enter or for (c.input.ops) |op| {
        if (op == .command and op.command == .insert_newline) break true;
    } else false);
    if (s.speed_status != .running and ret) s.startSpeedTest();
}

pub fn panel(c: *ui.Context, s: *pview.Nanolight, p: Palette) void {
    {
        const bar = ui.div(c).row().wFull().h(pview.header_h).px(18).gap(12).itemsCenter();
        defer bar.end();
        const back = ui.div(c).size(26, 26).center().rounded(7).bg(p.tile).control();
        if (back.clicked()) s.dismissSpeedTest();
        ui.icon(c, "chevron.left", .{ .size = 13, .color = p.sub });
        back.end();
        ui.text(c, "Network Speed Test", .{ .size = 17, .weight = .semibold, .color = p.text });
        ui.spacer(c);
    }
    ui.div(c).wFull().h(1).bg(p.hair).end();
    const body = ui.div(c).column().wFull().h(158).px(22).py(14).gap(10).itemsCenter();
    defer body.end();
    switch (s.speed_status) {
        .idle => {},
        .running => {
            ui.text(c, "Measuring your connection…", .{ .size = 16, .weight = .medium, .color = p.text });
            ui.text(c, "Apple's test uses internet data. This can take up to 20 seconds.", .{ .size = 12.5, .color = p.sub, .wrap = true });
        },
        .complete => {
            const m = s.speed_metrics.?;
            const row = ui.div(c).row().wFull().gap(12).grow().itemsCenter();
            defer row.end();
            metric(c, p, "Download", m.download_mbps);
            metric(c, p, "Upload", m.upload_mbps);
            if (m.idle_ms) |v| ui.textf(c, .{ .size = 12, .color = p.sub }, "Idle latency · {d:.1} ms", .{v});
            if (m.responsiveness_rpm) |v| ui.textf(c, .{ .size = 12, .color = p.sub }, "Responsiveness · {d:.0} RPM", .{v});
        },
        .failed => ui.text(c, s.speed_failure.note(), .{ .size = 14, .color = p.text, .wrap = true }),
    }
    if (s.speed_status == .complete or s.speed_status == .failed) {
        const again = ui.div(c).row().h(30).px(12).gap(6).itemsCenter().rounded(8).bg(p.tile).control();
        if (again.clicked()) s.startSpeedTest();
        ui.icon(c, "arrow.clockwise", .{ .size = 12, .color = p.text });
        ui.text(c, "Run Again", .{ .size = 12, .weight = .medium, .color = p.text });
        again.end();
    }
    ui.div(c).wFull().h(1).bg(p.hair).end();
    const footer = ui.div(c).row().wFull().h(pview.footer_h).px(16).gap(8).itemsCenter();
    defer footer.end();
    ui.icon(c, "speedometer", .{ .size = 13, .color = p.sub });
    ui.text(c, "Apple networkQuality", .{ .size = 12, .color = p.sub.alpha(0.8) });
    ui.spacer(c);
    ui.text(c, if (s.speed_status == .running) "Cancel" else "Close", .{ .size = 12, .color = p.sub.alpha(0.8) });
    @import("font.zig").kbd(c, "esc");
}

fn metric(c: *ui.Context, p: Palette, label: []const u8, value: f64) void {
    const tile = ui.div(c).column().wFull().grow().gap(4).px(14).py(10).rounded(10).bg(p.tile).itemsCenter();
    defer tile.end();
    ui.textf(c, .{ .size = 24, .weight = .semibold, .color = p.text, .tabular = true }, "{d:.1}", .{value});
    ui.textf(c, .{ .size = 11, .weight = .medium, .color = p.sub }, "{s} Mbps", .{label});
}
