# Touch ID recovery trial

Download the `touchid-recovery-rpms` artifact from the PR's **Build** run.
Install the binary RPM on Fedora with kernel `7.3.6-310.t2.6.1.fc45.x86_64`.
For the trial, use the `t2-touchid` bridge from the same run's `rpm-results`
artifact. The notification uses Plasma. Installation does not load the driver
or enable the notification.

Use this package only for a controlled hardware test. Before you enable the
driver, plan to shut the Mac down when the test ends. Warm restart is unverified.

## Import your macOS keybag

1. On Fedora, run `pkexec /usr/bin/t2-touchid-keybag init > recipient.pem`.
   Copy `recipient.pem` and `/usr/bin/t2-touchid-keybag` to macOS. The private
   key stays on Fedora.
2. On macOS, run `openssl x509 -in recipient.pem -noout -fingerprint -sha256`
   and compare the fingerprint with the one Fedora printed. Mount the EFI
   partition. In the macOS account that owns the keybag, run
   `bash t2-touchid-keybag export /path/to/user.kb recipient.pem`. Pass the EFI
   mount path as the last argument if it is not `/Volumes/EFI`. Record the
   printed UID and SHA-256 separately from the EFI partition.
3. On Fedora, run `pkexec /usr/bin/t2-touchid-keybag import MACOS_UID SHA256`,
   using the UID and hash you recorded. The import checks the hash and verifies
   that the keybag's user identifier matches the macOS account in the export.

If you selected the wrong keybag, have an administrator move
`/var/lib/t2-touchid-recovery/keybag` to a private backup before importing again.
If you previously imported a bare keybag without account metadata, move it to
a private backup and export the keybag again with the new script.

## Enable recovery for the test boot

Start the target kernel after a full shutdown with these test boot options:

```text
module_blacklist=t2_sep_transport nohibernate sysctl.kernel.kexec_load_disabled=1
```

Select deep sleep. The activation command requires an identity-mapped IOMMU
group for the SEP.

Before activation, run this as your desktop user:

```sh
journalctl -b -u kait2en-t2-touchid.service -n 1 --grep='recovery lockout protocol uid-v1'
```

Continue if the journal shows the bridge opened a BiometricKit session with the
expected protocol. Run `pkexec /usr/bin/t2-touchid-recovery-enable`. Stop any
earlier trial notifier, then run
`systemctl --user start t2-touchid-recovery-notify.service`.

After a lockout, choose **Unlock Touch ID** and enter your macOS login password.
The helper uses the imported keybag. It does not store the password.

Choose **Shut Down** when finished. Do not restart or try to unload the active
driver. The warm-restart path is unverified.
