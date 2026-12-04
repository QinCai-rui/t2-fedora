To recover Touch ID after a lockout, boot a T2 kernel from `{project}` and install
the setup tools and fingerprint bridge:

```sh
pkexec /usr/bin/dnf install t2-touchid t2-touchid-unlock
```

Run `t2-touchid-unlock` and follow the [setup guide]({guide}). If Fedora already
has a saved keybag, you can reuse it. Enable Unlock Touch ID once. Installing
the packages alone does not enable it.

If you already use `t2-touchid-setup`, a normal upgrade installs
`t2-touchid-unlock` and keeps your keybag and opt-in.

New T2 kernels include the recovery driver in `kernel-modules-core`. It
updates with the kernel. If you boot an older T2 kernel without the driver,
install the matching package:

```sh
pkexec /usr/bin/dnf install "t2-touchid-kmod-$(uname -r)"
```
