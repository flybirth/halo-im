# LINKX Android Keep Alive

This UTS module keeps the Android OpenIM process alive with a visible foreground-service notification.

- The service starts only after LINKX has an authenticated session.
- The user's explicit off switch is persisted and respected.
- `BOOT_COMPLETED` restores the foreground service after a reboot when it was enabled.
- Huawei auto-start and Android battery settings remain user-controlled; the module only opens the relevant system screen.
- Android force-stop always disables receivers and services until the user opens the app again.

The foreground service preserves an already initialized OpenIM connection. It is not an OEM push channel and does not claim delivery after force-stop.
