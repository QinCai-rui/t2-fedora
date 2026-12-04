To recover Touch ID after a lockout, boot a T2 kernel from `{project}` and install
the setup tools, fingerprint bridge, and recovery driver for the running kernel:

```sh
pkexec /usr/bin/dnf install t2-touchid t2-touchid-setup "t2-touchid-kmod-$(uname -r)"
```

Follow the [Unlock Touch ID setup guide]({guide}) to import or reuse your
macOS keybag, then enable Unlock Touch ID once. Installing the packages alone
does not enable it.

Each new T2 kernel gets its own recovery driver package. DNF normally installs
it with the kernel if you have `t2-touchid-setup` installed. If there is no
matching driver yet, keep using the previous kernel until the Copr build
finishes. Run the same install command if DNF skips the driver.
