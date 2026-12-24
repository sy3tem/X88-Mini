# X88-Mini — patch build for ophub Armbian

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
   (default tag: `x88mini-ophub-resolute-7.3.11-dtb2`).

Kernel: **Linux 7.3.11-edge-rockchip64** from the `kernel_rk35xx` release in
[`sy3tem/x88pro`](https://github.com/sy3tem/x88pro/releases/tag/kernel_rk35xx),
repacked in the ophub `kernel_rk35xx` layout. ophub/kernel itself does not ship
a 7.x kernel.

## Patches

- `patches/0001-x88pro13-ophub-rebuild.patch` — sets the x88pro13 model to
  `rk35xx/7.3.y`; rebuilds `rebuild` to copy the board DTB after kernel-dtb
  extraction, run a chroot customization hook, and accept an edge module tree
  with more than one directory.
- `patches/0002-x88pro13-dtb.patch` — **X88 Mini stock DTB** extracted from the
  JBFW X88-mini image (`my_tvbox.dtb`, model `Rockchip RK3528 X88PRO DDR4 V10
  Board`, compatible `rockchip,rk3528-hugsun-x88pro-ddr4-v10`), plus SDIO reset
  GPIO, 50 MHz SDIO, and an enabled `seekwcn_sv6160lite` SeekWave node. The file
  name/path is still `rk3528-x88pro13.dtb` because the ophub board profile is
  still `x88pro13`.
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
  `docker-compose-v2`, registry mirror `https://docker.1ms.run`), Nezha Agent
  (`ops.118.im:443`, original client secret)
- X88 Mini stock DTB with SDIO reset GPIO / 50 MHz and the enabled SeekWave node

The `Verify X88-Mini ophub image` workflow downloads the release image and
attaches `verify-report.txt` and the `.sha256` file to the release.

## Caveats

- Earlier `x88mini-ophub-resolute-7.3.11` used the X88 Pro 13 DTB
  (`X88 Pro 13`) and failed to boot on the X88 Mini. The `-dtb2` release uses
  the X88 Mini stock DTB instead; on-device boot/WiFi testing is still required.
- The custom `rebuild` hook still has an optional DKMS path: on the 7.3.11 edge
  kernel it detects the in-tree SWT modules and skips DKMS.
- ophub/kernel has no 7.x kernels; this repo uses the repacked edge kernel
  package from `sy3tem/x88pro`. Re-pack or bump `kernel_repo`/`armbian_kernel`
  if that changes.
