%global commit ea46d8a0aef3e73b0e2f747aa18721dbcd265bce
%global kernel_release @KERNEL_RELEASE@
%global build_revision @BUILD_REVISION@
%global module_dir %{_prefix}/lib/modules/%{kernel_release}/extra/t2-touchid-setup
%global debug_package %{nil}

Name:           t2-touchid-kmod-%{kernel_release}
Version:        0.1
Release:        %{build_revision}%{?dist}
Summary:        Unlock Touch ID driver for %{kernel_release}
License:        GPL-2.0-only
URL:            https://github.com/jmurth1234/t2-touchid-linux
Source0:        %{url}/archive/%{commit}/t2-touchid-linux-%{commit}.tar.gz
Patch0:         active-trial.patch
ExclusiveArch:  x86_64

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  elfutils-libelf-devel
BuildRequires:  kernel-devel-uname-r = %{kernel_release}
Requires:       kernel-uname-r = %{kernel_release}
Provides:       t2-touchid-kmod
Conflicts:      t2-touchid-setup < 0.1-11
Supplements:    (t2-touchid-setup and kernel-uname-r = %{kernel_release})

%description
Apple T2 Secure Enclave driver used by Unlock Touch ID. It loads only after
Unlock Touch ID is enabled.

%prep
%autosetup -n t2-touchid-linux-%{commit} -p1

%build
%make_build -C src module KDIR=%{_prefix}/src/kernels/%{kernel_release}

%install
install -Dm0644 src/t2_sep_transport_trial.ko %{buildroot}%{module_dir}/t2_sep_transport_trial.ko

%files
%license LICENSE
%{module_dir}/
