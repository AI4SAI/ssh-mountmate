# Linux compatibility policy

The AI4SAI v0.0.2 candidate sets Ubuntu 22.04 as a required supported userspace
on both x64 and ARM64. It also targets Ubuntu 20.04 by building the application
and its embedded patched rclone inside `ubuntu:20.04`, independently of the
GitHub runner host. Required glibc symbols must not exceed **2.31**; libstdc++
and C++ ABI ceilings are **GLIBCXX_3.4.28** and **CXXABI_1.3.12**. Both executables
are checked, including rclone after it is extracted by the installed application.
The x64 build uses the compiler's generic CPU target, not `target-cpu=native`.

The already published AI4SAI **v0.0.1** predates this policy. Its Linux x64 package
requires glibc 2.43 and does not work on Ubuntu 22.04 or 24.04. Its tag and assets
are preserved; a compatibility fix must be a new release. The version in this
source tree is a candidate until the owner signs and publishes it.

## Required build and runtime checks

`.github/workflows/linux-compatibility.yml` is shared by the release and rewrite
workflows. Each architecture is built once on native hardware in Ubuntu 20.04
userspace. The workflow runs the existing workspace tests and archives the exact
onefile ZIP, its hashes, the build environment, ABI report and prebuilt integration
test programs. Runtime jobs install runtime libraries only; they do not compile
a replacement binary or test program.

The same ZIP must pass on **Ubuntu 20.04, 22.04, 24.04 and 26.04**, for **x64 and
ARM64**. All eight jobs block release aggregation and local signing. Checks cover:

- Executable loading, version, embedded rclone extraction/hash and dynamic ABI.
- X11 window/notification/tray/icon/single-instance behavior and Wayland startup,
  notification delivery and tray capability reporting.
- Real SFTP/FUSE mount, refresh, upload digest, unmount, changed host-key rejection
  and multi-algorithm SSH authentication.
- OpenSSH transport, concurrent login mounts, interactive sharing and transfer UI.
- Packaged update commit, failed-health rollback and update during a real active
  mount with a queued upload.

Container images pin the Ubuntu release, while apt installs that release's
available security updates. CI records the resolved image digest and userspace
versions. The hosted kernel is shared with the containers: these checks establish
userspace/ABI compatibility, not certification of every older kernel, GPU driver,
desktop or hardware device. Native desktops remain useful manual acceptance targets.

## Runtime dependencies

On Ubuntu 20.04/22.04, install the desktop libraries and mount tools with:

```sh
sudo apt update
sudo apt install libgtk-3-0 libayatana-appindicator3-1 libxkbcommon0 \
  libxkbcommon-x11-0 libwayland-client0 libwayland-cursor0 libwayland-egl1 \
  libegl1 libgl1 libgl1-mesa-dri libfuse2 fuse3 openssh-client
```

The graphical session needs X11 or Wayland; notifications/tray support depends on
the desktop's services. Newer Ubuntu releases may resolve the GTK package through
a `t64` transition. Distribution detection in the dependency dialog supplies mount
tool commands; it is not evidence that every listed distribution runs the binary.
Other distributions need compatible glibc, GTK 3, XKB/Wayland/OpenGL and FUSE libraries.
Alpine/musl and Ubuntu 18.04/glibc 2.27 are not covered by this build baseline.

## Reproduce the check

Run the release workflow for an explicit source ref to build all six platforms,
or the Linux compatibility workflow for just the two Linux packages and eight
runtime environments. Follow the exact returned run ID with `gh run watch`.
Download that run's architecture ZIP and `Linux-compatibility-evidence-ARCH`
artifact, check `SHA256SUMS.txt`, extract `test-tools.tar.gz`, then run inside the
chosen Ubuntu userspace with its runtime dependencies and FUSE access:

```sh
bash tests/rust_linux_compatibility_smoke.sh \
  release/SSHMountMate-linux-x64.zip test-tools
```

Build caches include the Ubuntu 20.04 userspace identity; rclone additionally
fingerprints the native compiler and source patches. The ABI gate runs even on
cache hits. To raise the minimum supported userspace, change the declared policy,
build environment, ABI ceilings, runtime matrix and local signing gate together.
Do not use a floating `ubuntu-latest` image to produce Linux release executables.

The owner-local signing procedure in [update-signing.md](update-signing.md) is
unchanged in custody: only the owner-local key can authorize an update manifest.
Linux compatibility evidence adds required checks before signing; CI artifacts
remain unsigned candidates.
