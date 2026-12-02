# Touch ID recovery trial

This RPM requires the exact kernel it was built for and the `t2-touchid` bridge
with UID-tagged lockout events. The notification uses Plasma. Installation does
not load the driver or enable the notification.

## Import your macOS keybag

1. On Fedora, run `pkexec /usr/bin/t2-touchid-keybag init > recipient.pem`.
   Copy `recipient.pem` and `/usr/bin/t2-touchid-keybag` to macOS. Compare the
   certificate fingerprint before exporting. The private key stays on Fedora.
2. On macOS, mount the EFI partition and run
   `bash t2-touchid-keybag export /path/to/user.kb recipient.pem`. Pass the EFI
   mount path as the last argument if it is not `/Volumes/EFI`. Use `id -u` in
   the account that owns the selected keybag to find its numeric UID. Record
   that UID and the printed SHA-256 separately from the EFI partition.
3. On Fedora, run `pkexec /usr/bin/t2-touchid-keybag import MACOS_UID SHA256`,
   using the UID and hash you recorded. The import checks the hash and keybag
   format and saves the keybag encrypted.

If you selected the wrong keybag, have an administrator move
`/var/lib/t2-touchid-recovery/keybag` to a private backup before importing again.

## Enable recovery for the test boot

Start the target kernel after a full shutdown with these test boot options:

```text
module_blacklist=t2_sep_transport nohibernate sysctl.kernel.kexec_load_disabled=1
```

With deep sleep selected, run `pkexec /usr/bin/t2-touchid-recovery-enable`.
Stop any earlier trial notifier, then run
`systemctl --user start t2-touchid-recovery-notify.service`. The desktop user
needs read access to the KaiT2en system journal.

After a lockout, choose **Unlock Touch ID** and enter your macOS login password.
The helper uses the imported keybag. It does not store the password.

Choose **Shut Down** when finished. Do not restart or try to unload the active
driver. The warm-restart path is unverified.
