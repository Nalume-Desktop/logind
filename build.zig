const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dbus = b.dependency("libdbus", .{ .target = target, .optimize = optimize }).module("libdbus");
    const module = b.addModule("logind", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "libdbus", .module = dbus }},
    });
    const tests = b.addTest(.{ .root_module = module });
    b.default_step.dependOn(&tests.step);
    b.step("test", "Test logind messages without a bus").dependOn(&b.addRunArtifact(tests).step);

    const integration = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/integration_tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "logind", .module = module },
            .{ .name = "libdbus", .module = dbus },
        },
    }) });
    const run = b.addSystemCommand(&.{ "dbus-run-session", "--", "sh", "-ec", "DBUS_SYSTEM_BUS_ADDRESS=\"$DBUS_SESSION_BUS_ADDRESS\" exec \"$1\"", "logind-test" });
    run.addArtifactArg(integration);
    b.step("test-integration", "Exercise the logind client on an isolated bus").dependOn(&run.step);
}
