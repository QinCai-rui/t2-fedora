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
`kernel` with the name of the directory that contains its RPM spec file.

## Optional T2 Secure Enclave transport

The T2 kernel builds `t2_sep_transport` as a loadable module and ships it in
its matching `kernel-modules-extra` RPM. Each T2 kernel needs its own copy of
that RPM to use the transport. With the target kernel running, install
`kernel-modules-extra-$(uname -r)` if needed. PCI discovery does not load the
driver. Loading it without parameters claims the PCI function and reads mailbox
status; it does not enable DMA or create device nodes.

This candidate supports observation only. It rejects `register_ool=1`,
`register_acm=1`, and `probe_capabilities=1` at module load because there is
no verified procedure to revoke a DMA address retained by the SEP. It cannot
unlock Touch ID or replace a working active-mode DKMS trial.

If you intend to switch to observation only, run `dkms status t2_sep_transport`.
If the trial RPM is installed (`rpm -q t2-sep-transport-dkms`), remove it with
`sudo dnf remove t2-sep-transport-dkms`. For a manually registered trial, use
`sudo dkms remove t2_sep_transport/<trial-version> --all`, replacing
`<trial-version>` with the version from `dkms status`. Removing the files does
not replace a running driver. If the active trial is loaded, shut the Mac down
fully before starting the target T2 kernel. Do not restart or force the trial
to unload. Then check `modinfo -n t2_sep_transport`:
the path should contain `kernel/drivers/misc/t2-sep/`, and
`rpm -qf "$(modinfo -n t2_sep_transport)"` should report `kernel-modules-extra`
for the running kernel.

To check the PCI probe, load the module without parameters and inspect the
kernel log for this boot:

```bash
sudo modprobe t2_sep_transport
sudo journalctl -k -b --grep='t2_sep_transport.*mailbox inbox='
```

A `mailbox inbox=` entry confirms that the driver matched the SEP PCI function
and read the status registers. A successful `modprobe` alone only confirms
that the PCI driver registered.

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
