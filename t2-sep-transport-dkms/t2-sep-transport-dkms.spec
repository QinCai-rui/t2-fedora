%global forgeurl https://github.com/jmurth1234/t2-touchid-linux
%global commit ea46d8a0aef3e73b0e2f747aa18721dbcd265bce
%global date 20260908
%forgemeta

%global debug_package %{nil}

Name:           t2-sep-transport-dkms
Version:        0.1
Release:        1%{?dist}
Summary:        Experimental Apple T2 Secure Enclave transport for DKMS
License:        GPL-2.0-only AND (GPL-2.0-only WITH Linux-syscall-note)
URL:            %{forgeurl}
Source0:        %{forgesource}
Source1:        dkms.conf
Source2:        README.fedora.md
Patch0:         manual-load.patch
ExclusiveArch:  x86_64

%global module_name t2_sep_transport
%global dkms_version %{version}-%{release}
%global module_source %{_usrsrc}/%{module_name}-%{dkms_version}

BuildRequires:  patch
Requires:       dkms
Requires(posttrans): dkms
Requires(preun): dkms

%description
Experimental Apple T2 Secure Enclave transport for Intel Macs. DKMS builds
the module for installed kernels with matching headers and rebuilds it after
kernel updates. The module loads only on request.

%prep
%forgeautosetup -p1
cp -p %{SOURCE2} README.fedora.md

%install
install -d %{buildroot}%{module_source}
install -pm0644 src/Makefile src/t2_sep_transport.c src/t2_sep_transport_uapi.h \
    src/t2_acm_lifecycle.h src/t2_aks_protocol.h %{buildroot}%{module_source}/
sed 's/@VERSION@/%{dkms_version}/g' %{SOURCE1} > %{buildroot}%{module_source}/dkms.conf

%posttrans
module=%{module_name}/%{dkms_version}
if ! /usr/bin/dkms status "$module" | grep -q .; then
    /usr/bin/dkms add "$module" || exit $?
fi

found_headers=0
status=0
for tree in /lib/modules/*; do
    [ -f "$tree/build/Makefile" ] || continue
    found_headers=1
    /usr/bin/dkms install "$module" -k "${tree##*/}" || status=1
done
if [ "$found_headers" -eq 0 ]; then
    echo "No matching kernel-devel packages found. DKMS registered $module for a later build."
fi
exit "$status"

%preun
# Drop this exact version before RPM removes its source. The new version is
# registered in posttrans, after the old version has been removed.
module=%{module_name}/%{dkms_version}
if /usr/bin/dkms status "$module" | grep -q .; then
    /usr/bin/dkms remove "$module" --all
fi

%files
%license LICENSE
%doc README.fedora.md
%{module_source}/

%changelog
* Tue Dec 01 2026 QinCai-rui <git@qincai.xyz> - 0.1-1.20260908gitea46d8a
- Package the experimental T2 SEP transport for DKMS.
