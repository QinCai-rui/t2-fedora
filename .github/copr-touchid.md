To recover Touch ID after a lockout, boot a T2 kernel from `{project}` that
includes the recovery driver in `kernel-modules-core`. Install the setup tools
and fingerprint bridge:

```sh
pkexec /usr/bin/dnf install t2-touchid t2-touchid-unlock
```

Run `t2-touchid-unlock` and follow the [setup guide]({guide}). If Fedora already
has a saved keybag, you can reuse it. Enable Unlock Touch ID once. Installing
the packages alone does not enable it.

The recovery driver updates with the kernel.
