//! Zig client for the org.freedesktop.login1 D-Bus service.
const std = @import("std");
const dbus = @import("libdbus");

const destination = "org.freedesktop.login1";
const session_interface = "org.freedesktop.login1.Session";
const timeout_ms = 2000;

pub const self_session = "/org/freedesktop/login1/session/self";

pub const Brightness = struct {
    subsystem: [:0]const u8,
    device: [:0]const u8,
    value: u32,
};

/// Write the specified device's raw brightness on a login1 session using an
/// existing BusRuntime. Supports std.Io cancellation.
pub fn setBrightnessOn(bus: *dbus.BusRuntime, session: [:0]const u8, brightness: Brightness) !void {
    var request = try brightnessRequest(session, brightness);
    defer request.deinit();
    try sendBrightness(bus, &request);
}

/// Write the specified device's raw brightness on a login1 session via a
/// short-lived BusRuntime on the system bus. Supports std.Io cancellation.
pub fn setBrightness(io: std.Io, session: [:0]const u8, brightness: Brightness) !void {
    var request = try brightnessRequest(session, brightness);
    defer request.deinit();
    var detail = try dbus.Error.init();
    defer detail.deinit();
    const bus = dbus.BusRuntime.connect(std.heap.smp_allocator, io, .system, &detail) catch |err| switch (err) {
        error.ConnectFailed => return classify(detail.name()),
        error.OutOfMemory => return err,
        else => return error.LogindUnavailable,
    };
    defer bus.deinit();
    try sendBrightness(bus, &request);
}

fn sendBrightness(bus: *dbus.BusRuntime, request: *const dbus.Message) !void {
    var reply = bus.call(request, .{ .timeout = .{ .milliseconds = timeout_ms } }) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled => return err,
        error.Disconnected => return error.LogindUnavailable,
        else => return error.LogindCallFailed,
    };
    defer reply.deinit();
    if (reply.kind() == .error_reply) return classify(reply.errorName());
    if (reply.kind() != .method_return or reply.signature().bytes.len != 0) return error.InvalidReply;
}

fn brightnessRequest(session: [:0]const u8, brightness: Brightness) !dbus.Message {
    if (!validString(brightness.subsystem)) return error.InvalidSubsystem;
    if (!validString(brightness.device)) return error.InvalidDeviceName;
    var request = dbus.Message.methodCall(.{
        .destination = destination,
        .path = session,
        .interface = session_interface,
        .member = "SetBrightness",
    }) catch |err| switch (err) {
        error.InvalidPath => return error.InvalidSessionPath,
        else => return err,
    };
    errdefer request.deinit();
    var writer = request.writer();
    defer writer.deinit();
    try writer.write(dbus.String{ .bytes = brightness.subsystem });
    try writer.write(dbus.String{ .bytes = brightness.device });
    try writer.write(brightness.value);
    try writer.finish();
    return request;
}

fn validString(value: []const u8) bool {
    return value.len != 0 and std.mem.indexOfScalar(u8, value, 0) == null and std.unicode.utf8ValidateSlice(value);
}

fn classify(error_name: ?[]const u8) anyerror {
    const qualified = error_name orelse return error.LogindUnavailable;
    const name = if (std.mem.lastIndexOfScalar(u8, qualified, '.')) |i| qualified[i + 1 ..] else qualified;
    const cases = .{
        .{ "AccessDenied", error.PermissionDenied },
        .{ "InteractiveAuthorizationRequired", error.PermissionDenied },
        .{ "NotInControl", error.PermissionDenied },
        .{ "SessionNotActive", error.PermissionDenied },
        .{ "NoReply", error.LogindTimeout },
        .{ "Timeout", error.LogindTimeout },
        .{ "TimedOut", error.LogindTimeout },
        .{ "FileNotFound", error.DeviceGone },
        .{ "NoSuchDevice", error.DeviceGone },
        .{ "NoMemory", error.OutOfMemory },
        .{ "ServiceUnknown", error.LogindUnavailable },
        .{ "UnknownMethod", error.LogindUnavailable },
        .{ "UnknownObject", error.LogindUnavailable },
        .{ "NoSuchSession", error.LogindUnavailable },
        .{ "Disconnected", error.LogindUnavailable },
        .{ "NoServer", error.LogindUnavailable },
        .{ "BadAddress", error.LogindUnavailable },
    };
    inline for (cases) |entry| {
        if (std.mem.eql(u8, name, entry[0])) return entry[1];
    }
    return error.LogindCallFailed;
}

const fixture: Brightness = .{ .subsystem = "backlight", .device = "intel_backlight", .value = 450 };

test "SetBrightness addresses the session and encodes ssu" {
    var request = try brightnessRequest(self_session, fixture);
    defer request.deinit();
    const expectString = std.testing.expectEqualStrings;
    try expectString("org.freedesktop.login1", request.destination().?);
    try expectString(self_session, request.path().?);
    try expectString("org.freedesktop.login1.Session", request.interface().?);
    try expectString("SetBrightness", request.member().?);
    try expectString("ssu", request.signature().bytes);
    var iter = request.iter();
    try expectString(fixture.subsystem, (try iter.read(dbus.String)).bytes);
    try expectString(fixture.device, (try iter.read(dbus.String)).bytes);
    try std.testing.expectEqual(fixture.value, try iter.read(u32));
}

test "invalid values fail before connecting to the system bus" {
    const io = std.testing.io;
    const expectError = std.testing.expectError;
    try expectError(error.InvalidSessionPath, setBrightness(io, "invalid", fixture));
    try expectError(error.InvalidSessionPath, setBrightness(io, "/valid\x00extra", fixture));
    try expectError(error.InvalidDeviceName, setBrightness(io, self_session, .{ .subsystem = "backlight", .device = "panel\x00extra", .value = 450 }));
    try expectError(error.InvalidSubsystem, setBrightness(io, self_session, .{ .subsystem = "\xff", .device = "panel", .value = 450 }));
}

test "preserve permission, timeout, missing device and unavailable errors" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(error.PermissionDenied, classify("org.freedesktop.login1.SessionNotActive"));
    try expectEqual(error.LogindTimeout, classify("org.freedesktop.DBus.Error.NoReply"));
    try expectEqual(error.DeviceGone, classify("org.freedesktop.DBus.Error.FileNotFound"));
    try expectEqual(error.LogindUnavailable, classify("org.freedesktop.DBus.Error.ServiceUnknown"));
    try expectEqual(error.LogindCallFailed, classify("org.freedesktop.DBus.Error.Failed"));
}
