# X88-Mini — patch build for ophub Armbian

> **EXPERIMENTAL branch `x88mini-7.3-mainline-dtb` (tag `x88mini-ophub-resolute-7.3.11-dtb3`).**
> This is a boot-test candidate for the 7.3.11-edge kernel using the kernel's own mainline
> `rk3528-x88pro.dtb` (model set to X88-Mini, `seekwcn-sv6160lite` enabled) instead of the
> earlier vendor DTBs. It is a prerelease probe, not a replacement for the 6.12.81 r2 image.

A small patch repository (not a fork of ophub) that builds an ophub-style Armbian
image for the **RK3528 X88-Mini (X88 Mini 13)** box with the **LGX6521S
(SeekWave SWT6621S / EA6521S)** WiFi 6 module.

## Build

Run the **Build X88-Mini ophub image (resolute, 7.3)** workflow from the Actions tab.

The workflow:

1. checks out upstream `ophub/amlogic-s9xxx-armbian` at `efe4bf2` into `ophub/`
   (a clean upstream tree — nothing from ophub is forked here);
2. applies `patches/*.patch` from this repository;
3. calls the patched ophub action (`./ophub`) to rebuild a generic
   `Armbian_26.11.0-trunk_resolute_arm64_6.18.66.img.gz` for board `x88pro13`;
4. publishes the result to this repository's GitHub Release
   (this branch's tag: `x88mini-ophub-resolute-7.3.11-dtb3`, prerelease).

Kernel: **Linux 7.3.11-edge-rockchip64** from the `kernel_rk35xx` release in
[`sy3tem/x88pro`](https://github.com/sy3tem/x88pro/releases/tag/kernel_rk35xx),
repacked in the ophub `kernel_rk35xx` layout. ophub/kernel itself does not ship
a 7.x kernel.

## Patches

- `patches/0001-x88pro13-ophub-rebuild.patch` — sets the x88pro13 model to
  `rk35xx/7.3.y`; rebuilds `rebuild` to copy the board DTB after kernel-dtb
  extraction, run a chroot customization hook, and accept an edge module tree
  with more than one directory.
- `patches/0002-x88pro13-dtb.patch` — **7.3 mainline `rk3528-x88pro.dtb`** from
  the 7.3.11-edge-rockchip64 dtb package (model changed to `X88-Mini`,
  `seekwcn-sv6160lite` set okay). It keeps the mainline `power-domains` links
  for USB/EHCI/OHCI/xHCI and SDIO, sdio-pwrseq reset GPIO, 50 MHz SDIO and
  `dr_mode = "host"`. The file name/path is still `rk3528-x88pro13.dtb`
  because the ophub board profile is still `x88pro13`.
- `patches/0003-x88pro13-swt6621s-rootfs.patch` — SWT6621S SDIO firmware under
  `/usr/lib/firmware/seekwave`; the armbian/drivers SWT6621S DKMS source as a
  fallback for kernels without the in-tree driver; and the rootfs customization
  script.

## What ends up in the image

- Ubuntu 26.04 LTS `resolute` (Armbian-unofficial 26.11.0-trunk rebuild)
- Linux 7.3.11 edge with the in-tree SWT6621S modules
  (`skw_sdio_lite`, `swt6621s_wifi`, `skwbt`) and firmware in
  `/lib/firmware/seekwave`
- Earlier X88PRO13 customizations: root login policy (root password
  `hao123.com@@@`, no first-login wizard), Docker (`docker.io` +
  `docker-compose-v2`, registry mirror `https://docker.1ms.run`).
- 7.3 mainline rk3528-x88pro DTB (model `X88-Mini`, seekwcn node enabled)

The `Verify X88-Mini ophub image` workflow downloads the release image and
attaches `verify-report.txt` and the `.sha256` file to the release.

## Caveats

- Earlier `x88mini-ophub-resolute-7.3.11` used the X88 Pro 13 DTB
  (`X88 Pro 13`) and failed to boot on the X88 Mini. The `-dtb2` release used
  the X88 Mini stock DTB and also failed. The `-dtb3` candidate switches to
  the kernel's own mainline x88pro DTB; on-device boot testing is still required.
- The previous 7.3 attempts used vendor DTBs that had only 1 power-domain
  reference (vs 40 in the mainline x88pro DTB); mainline RK3528 needs those
  power-domain links (see armbian/build commit 95695a103).
- The custom `rebuild` hook still has an optional DKMS path: on the 7.3.11 edge
  kernel it detects the in-tree SWT modules and skips DKMS.
- ophub/kernel has no 7.x kernels; this repo uses the repacked edge kernel
  package from `sy3tem/x88pro`. Re-pack or bump `kernel_repo`/`armbian_kernel`
  if that changes.
