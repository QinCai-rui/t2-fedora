# Apple T2 SEP transport for Fedora

`t2-sep-transport-dkms` is an opt-in, experimental driver package for Intel
Macs with an Apple T2 chip. It contains only the kernel transport from
[t2-touchid-linux](https://github.com/jmurth1234/t2-touchid-linux). It does not
install a Touch ID unlock helper or change PAM or `fprintd`.

The driver has no PCI autoload alias. An unlock helper must load it explicitly.
DKMS needs `kernel-devel` for each kernel you intend to use. After installing
the RPM, check the build for your running kernel:

```sh
dkms status t2_sep_transport
modinfo -F vermagic t2_sep_transport
```

If you registered a development build of this module with DKMS, remove that
registration before installing the RPM. This keeps DKMS from choosing between
two versions of the same module.
