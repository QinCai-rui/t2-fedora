# Fedora kernel for T2 Macs

This project builds a patched kernel and supporting packages for Intel Macs with
the Apple T2 Security Chip. Packages target Fedora 45 on x86_64. See the
[T2 Linux hardware support matrix](https://wiki.t2linux.org/state/) for
model-specific support.

## Installation

To install Fedora, follow the
[T2 Linux Fedora installation guide](https://wiki.t2linux.org/distributions/fedora/installation/).
For Wi-Fi and Bluetooth firmware, see the
[T2 Linux firmware guide](https://wiki.t2linux.org/guides/wifi/).

For an existing Fedora 45 installation, check the
[Fedora COPR project](https://copr.fedorainfracloud.org/coprs/celery/t2-fedora/)
for a successful build before enabling the repository:

```bash
sudo dnf copr enable celery/t2-fedora
```

## Build from source

Clone the repository and its patch submodule:

```bash
git clone --recursive https://github.com/QinCai-rui/t2-fedora.git
cd t2-fedora
```

Build the kernel with Podman:

```bash
podman run --rm --privileged -v "$PWD":/repo:z ghcr.io/t2linux/fedora-ci:45 /repo/build-packages.sh kernel
```

The build writes its output to `builddir/`. To build a supporting package, replace
`kernel` with the name of the directory that contains its RPM spec file. The
Touch ID recovery trial uses a separate build in PR CI.

## Touch ID recovery trial

The [opt-in Touch ID recovery package](t2-touchid-recovery/README.md) imports a
macOS keybag and restores access to an enrolled fingerprint after a lockout.

## Kernel updates

Builds track stable Fedora kernel updates and pin the
[T2 patch set](https://github.com/QinCai-rui/linux-t2-patches) to a specific
commit. A new kernel series requires patches for that series. If a build fails,
its GitHub issue links to the COPR build log.

## Credits

This project draws on
[mikeeq/mbp-fedora-kernel](https://github.com/mikeeq/mbp-fedora-kernel) and the
work of the [T2 Linux patch contributors](https://github.com/t2linux/linux-t2-patches/graphs/contributors).

This is an independent project. The Fedora Project does not provide or support
these packages.
