const std = @import("std");
const dbus = @import("libdbus");
const logind = @import("logind");
const c = dbus.c;

const fixture: logind.Brightness = .{ .subsystem = "backlight", .device = "fixture_panel", .value = 450 };
const session = "/org/freedesktop/login1/session/test";
const service = "org.freedesktop.login1";
const Reply = enum { success, denied, invalid };

fn receive(conn: *dbus.Connection) !dbus.Message {
    var attempts: usize = 0;
    while (attempts < 50) : (attempts += 1) {
        if (c.dbus_connection_read_write(conn.raw(), 50) == 0) return error.Disconnected;
        while (c.dbus_connection_pop_message(conn.raw())) |raw| {
            var msg = dbus.Message.adopt(raw);
            if (msg.kind() == .method_call) return msg;
            msg.deinit();
        }
    }
    return error.TestRequestTimeout;
}

fn respond(conn: *dbus.Connection, mode: Reply) !void {
    var request = try receive(conn);
    defer request.deinit();
    const expectString = std.testing.expectEqualStrings;
    try expectString(service, request.destination().?);
    try expectString(session, request.path().?);
    try expectString("org.freedesktop.login1.Session", request.interface().?);
    try expectString("SetBrightness", request.member().?);
    try expectString("ssu", request.signature().bytes);
    var args = request.iter();
    try expectString(fixture.subsystem, (try args.read(dbus.String)).bytes);
    try expectString(fixture.device, (try args.read(dbus.String)).bytes);
    try std.testing.expectEqual(fixture.value, try args.read(u32));

    var reply = if (mode == .denied)
        try dbus.Message.errorReply(&request, "org.freedesktop.DBus.Error.AccessDenied", "fixture permission denial")
    else
        try dbus.Message.methodReturn(&request);
    defer reply.deinit();
    if (mode == .invalid) {
        var writer = reply.writer();
        defer writer.deinit();
        try writer.write(@as(u32, 0));
        try writer.finish();
    }
    _ = try conn.send(&reply);
    c.dbus_connection_flush(conn.raw());
}

test "SetBrightness receives a reply from a private login1 service" {
    const io = std.testing.io;
    var detail = try dbus.Error.init();
    defer detail.deinit();
    // The build step routes the client's system bus to our private session bus.
    const session_bus = std.c.getenv("DBUS_SESSION_BUS_ADDRESS") orelse return error.TestBusMissing;
    const system_bus = std.c.getenv("DBUS_SYSTEM_BUS_ADDRESS") orelse return error.TestBusMissing;
    try std.testing.expectEqualStrings(std.mem.span(session_bus), std.mem.span(system_bus));
    var conn = try dbus.Connection.connect(io, .session, &detail);
    defer conn.deinit();
    try std.testing.expectEqual(c.DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER, c.dbus_bus_request_name(conn.raw(), service, c.DBUS_NAME_FLAG_DO_NOT_QUEUE, detail.out()));
    for ([_]Reply{ .success, .denied, .invalid }) |mode| {
        var result = try io.concurrent(logind.setBrightness, .{ io, session, fixture });
        defer _ = result.cancel(io) catch {};
        try respond(&conn, mode);
        switch (mode) {
            .success => try result.await(io),
            .denied => try std.testing.expectError(error.PermissionDenied, result.await(io)),
            .invalid => try std.testing.expectError(error.InvalidReply, result.await(io)),
        }
    }
}
