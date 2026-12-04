# Set up Unlock Touch ID

Unlock Touch ID lets you use your macOS login password to unlock the
fingerprint sensor after a lockout on Fedora. It needs a file from your
macOS account called a keybag. You can export it to a USB drive or reuse
a keybag you already saved.

You need a Fedora T2 kernel from the
[`celery/t2-fedora` Copr](https://copr.fedorainfracloud.org/coprs/celery/t2-fedora/)
and a KDE Plasma session for the notification. With the Copr enabled, install
the tools and the driver that matches the running kernel:

```sh
pkexec /usr/bin/dnf install t2-touchid t2-touchid-setup "t2-touchid-kmod-$(uname -r)"
```

If `t2-touchid` is already installed, update it from the same repository.
Installing the packages does not enable Unlock Touch ID.

Each T2 kernel has its own `t2-touchid-kmod` package. DNF normally installs
it with the kernel when `t2-touchid-setup` is installed. If Copr is still
building the driver for a new kernel, use the previous kernel until the
build finishes. If you disabled weak dependencies in DNF, install the
matching driver package by name: `t2-touchid-kmod-$(uname -r)`.

Run `t2-touchid-setup` in a terminal as your Fedora desktop user. Choose one
step at a time. Fedora prompts for administrator authentication when needed.
You can also run a step directly, such as `t2-touchid-setup prepare`.

If this is your first setup and you don't have a backup, start with
[Export from macOS using a USB drive](#export-from-macos-using-a-usb-drive).
If you imported a keybag into this Fedora installation before or
have a separate copy, see [Reuse an existing keybag](#reuse-an-existing-keybag).

## Export from macOS using a USB drive

1. Mount a USB drive on Fedora that both operating systems can write to.
   For example, use a drive already formatted as FAT32 or exFAT.
2. Choose `prepare` and enter the mounted USB volume's full path. The command
   puts the export script and public certificate in `T2-Recovery`. Save the
   certificate fingerprint and export script SHA-256 somewhere other than
   the drive.
   The private key stays on Fedora.
3. Eject the drive and shut down. Start macOS and sign in to the account
   where you enrolled your fingerprint. Open Terminal and run these commands.
   Replace `USB` with the volume name. Do not use `sudo` on macOS.

   ```sh
   transfer="/Volumes/USB/T2-Recovery"
   exporter=$(mktemp "${TMPDIR:-/tmp}/t2-touchid-export.XXXXXXXX")
   cp "$transfer/t2-touchid-keybag" "$exporter" && shasum -a 256 "$exporter"
   ```

4. Compare the SHA-256 with the export script SHA-256 you saved on Fedora. If
   they match, run the local copy. Otherwise, delete the copy and prepare
   the drive again.

   ```sh
   bash "$exporter" export "$transfer"
   rm -f "$exporter"
   ```

5. Compare the certificate fingerprint the exporter prints with the one you
   saved on Fedora. If they match, confirm the export. If the exporter lists
   more than one keybag, choose `user.kb` for the account where you enrolled
   your fingerprint. Save the UID and encrypted keybag SHA-256 it prints
   separately from the drive.
6. Eject the drive and shut down. Start Fedora, mount the drive, and choose
   `import`. Enter the full path to `t2-touchid-keybag.p7m` without quotes,
   followed by the saved UID and SHA-256 when prompted.

## Reuse an existing keybag

Choose `import-existing`, then choose the option that describes what you have:

- **Reuse the keybag saved by a previous Touch ID setup on this Fedora installation.**
  Setup keeps a copy of the macOS keybag when it imports it. You do not need
  a USB drive or a file path. This includes imports made with the earlier
  `t2-touchid-recovery` package.
- **Import a separate keybag file.** Enter the path to a copy of
  `user.kb` from this Mac or to an encrypted backup. If you use an encrypted
  backup, you also need its original `key.pem` and `recipient.pem`.

If you followed the USB export steps above, use `import` with the UID and
SHA-256 from that export.

If Fedora already verified the saved file's macOS account, setup reuses it
without asking for the account IDs again. If you choose a separate backup or
the saved file is in an older format, setup asks for the UID and account UUID
of the macOS account where you enrolled your fingerprint. Use your saved
account details or run this command in macOS Terminal as that account:

```sh
dscl . -read "/Users/$(id -un)" UniqueID GeneratedUID
```

Use `UniqueID` as the UID and `GeneratedUID` as the account UUID. If you no
longer have the keys for your encrypted backup, or if import says the keybag
has no macOS account ID, make a new USB export.

If a keybag is already configured and you need to replace it, have a Fedora
administrator move `/var/lib/t2-touchid-recovery/keybag` to a private backup
before importing again. Leave the `recipient` directory in place.

## Enable Unlock Touch ID

Start the supported Fedora kernel as usual. You don't need a separate boot
entry or special kernel options.

1. Open a terminal in KDE Plasma and run `t2-touchid-setup enable`. Your
   Fedora account needs permission to read the system log for
   `kait2en-t2-touchid.service`. After you confirm, Fedora asks for
   administrator authentication. Enable it once. The driver starts at
   boot, and the notification starts when you sign in to KDE Plasma.
2. After a lockout, choose **Unlock Touch ID** and enter your macOS login
   password. Fedora may separately ask for administrator authentication.
   Unlock Touch ID does not save your macOS password.

The driver stays loaded until you restart or shut down. While it is
active, Fedora cannot hibernate. The driver supports suspend-to-idle. Deep sleep
requires passthrough DMA for the Apple T2 Secure Enclave. If Touch ID
stops responding after deep sleep, restart Fedora and use suspend-to-idle.

Setup stops if another driver already controls the Secure Enclave or if
this boot has memory reserved for `kdump`, Fedora's kernel crash dumps.
Stopping `kdump` does not release the reservation.

To turn off Unlock Touch ID, run these commands in a KDE Plasma terminal,
then restart Fedora:

```sh
systemctl --user disable --now t2-touchid-recovery-notify.service
pkexec /usr/bin/systemctl disable --now t2-touchid-unlock.service
```
