# logind

Zig 0.17 client for the systemd-logind D-Bus service. The first API is `setBrightness`, which sends a subsystem, device name and raw level to a login1 session. Use `self_session` for the calling process's session, or pass an explicit session path.

The package depends on the Nalume `libdbus` checkout beside the zushell repository. The call uses a private system-bus connection and waits synchronously for a reply. Its reply timeout is two seconds. The caller can read the device separately to verify the resulting level.

```zig
const logind = @import("logind");

try logind.setBrightness(io, logind.self_session, .{
    .subsystem = "backlight",
    .device = device_name,
    .value = raw_level,
});
```

Run `zig build test` for message and validation tests. Run `zig build test-integration` with `dbus-run-session` available for the isolated bus test.
