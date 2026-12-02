# Set up Touch ID lockout recovery

On Fedora with kernel `7.3.6-310.t2.6.1.fc45.x86_64`, install
`t2-touchid-setup` and update the `t2-touchid` bridge from the
[`celery/t2-fedora` Copr](https://copr.fedorainfracloud.org/coprs/celery/t2-fedora/).
For a PR build, use the `touchid-setup-rpms` and `rpm-results` artifacts from
the same run. The notification uses Plasma. Installing the RPM does not load
the driver or start the notification.

Run `t2-touchid-setup` in a terminal as your Fedora desktop user. Choose one
step at a time. Fedora prompts for administrator authentication when needed.
You can also run a step directly, such as `t2-touchid-setup prepare`.

Use this package for a controlled hardware test. After you attempt to enable
the driver, choose **Shut Down**. Warm restart is unverified.

## Export from macOS using a USB drive

1. Mount a USB drive on Fedora that both operating systems can write to.
   For example, use a drive already formatted as FAT32 or exFAT.
2. Choose `prepare` and enter the mounted USB volume's full path. The command
   puts the exporter and the public certificate in `T2-Recovery`. Save the
   certificate fingerprint and exporter SHA-256 separately from the drive.
   The private key stays on Fedora.
3. Eject the drive and shut down. Start macOS and sign in to the account that
   owns the fingerprint. Open Terminal and run these commands. Replace
   `USB` with the volume name. Do not use `sudo` on macOS.

   ```sh
   transfer="/Volumes/USB/T2-Recovery"
   exporter=$(mktemp "${TMPDIR:-/tmp}/t2-touchid-export.XXXXXXXX")
   cp "$transfer/t2-touchid-keybag" "$exporter" && shasum -a 256 "$exporter"
   ```

4. Compare the SHA-256 with the exporter SHA-256 you saved on Fedora. If they
   match, run the local copy. Otherwise, delete the copy and prepare the
   drive again.

   ```sh
   bash "$exporter" export "$transfer"
   rm -f "$exporter"
   ```

5. Compare the certificate fingerprint the exporter prints with the one you
   saved on Fedora. If they match, confirm the export. If the exporter lists
   more than one keybag, choose `user.kb` from the account that owns the
   fingerprint. Save the UID and encrypted keybag SHA-256 it prints
   separately from the drive.
6. Eject the drive and shut down. Start Fedora, mount the drive, and choose
   `import`. Enter the full path to `t2-touchid-keybag.p7m` without quotes,
   followed by the saved UID and SHA-256 when prompted.

If your macOS account can already write to the EFI volume, you can use it
instead. On Fedora, have an administrator copy `/usr/bin/t2-touchid-keybag`
and the public certificate from `pkexec /usr/bin/t2-touchid-keybag init` into
the same folder on EFI. Record the output of
`sha256sum /usr/bin/t2-touchid-keybag` on Fedora. In steps 3 and 6, use the
mounted EFI folder instead of the USB folder. If macOS denies the EFI mount,
use a USB drive.

## Import an existing keybag

If you already have a `t2-touchid-keybag.p7m` made with the current exporter,
choose `import`. Use the UID and SHA-256 from that export.

If you have a raw `user.kb` from this Mac or an older encrypted DER S/MIME
backup, choose `import-existing`. Enter the path to the file and the UID and
account UUID of the macOS account that owns the fingerprint. Use your saved
account details or run this as the matching account on macOS:

```sh
dscl . -read "/Users/$(id -un)" UniqueID GeneratedUID
```

Use `UniqueID` as the UID and `GeneratedUID` as the account UUID. For an older
encrypted backup, also supply the folder containing the original `key.pem` and
`recipient.pem`. If you no longer have those files, make a new export. Fedora
re-encrypts the keybag without writing a decrypted copy and checks that it
belongs to the selected account.

If the earlier RPM already imported a keybag, choose `import-existing`
and press Enter at the file prompt. To migrate an older encrypted keybag,
Fedora checks it against the UID and account UUID you enter. It keeps the
private key in place and replaces the encrypted keybag only after validation.
If the backup lacks the account identifier (`USID`), make a fresh export from
the macOS account that owns the fingerprint.

If a keybag is already configured and you need to replace it, have a Fedora
administrator move `/var/lib/t2-touchid-recovery/keybag` to a private backup
before importing again. Leave the `recipient` directory in place.

## Enable recovery for the test boot

1. After a full shutdown, start the target Fedora kernel with these test boot
   options:

   ```text
   module_blacklist=t2_sep_transport nohibernate sysctl.kernel.kexec_load_disabled=1 mem_sleep_default=deep
   ```

2. Stop any earlier trial notifier. Use a Fedora account that can read the
   KaiT2en system journal. In your Plasma session, run
   `t2-touchid-setup enable` and confirm. The command checks the kernel, the
   SEP's identity-mapped IOMMU group, the imported keybag, and the bridge's
   support for UID-tagged lockout events. It starts the notification after
   successful activation.
3. After a lockout, choose **Unlock Touch ID** and enter your macOS login
   password. The helper does not save the password.
4. Choose **Shut Down** when finished. Do not restart or unload the driver.
