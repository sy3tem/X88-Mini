# X88-Mini — patch build for ophub Armbian

A small patch repository (not a fork of ophub) that builds an ophub-style Armbian
image for the **RK3528 X88-Mini** box with the **LGX6521S (SeekWave SWT6621S /
EA6521S)** WiFi 6 module.

The 6.12 build uses a dedicated **`x88mini`** board profile (`MODEL_ID=r710`,
`MODEL_NAME=X88-Mini`, `BOARD=x88mini`, `FDTFILE=rk3528-x88mini.dtb`) so image
filenames and OS metadata are not confused with the earlier X88 Pro 13 profile.

## Build

Run the **Build X88-Mini ophub image (resolute, 6.12)** workflow from the Actions tab.

The workflow:

1. checks out upstream `ophub/amlogic-s9xxx-armbian` at `efe4bf2` into `ophub/`
   (a clean upstream tree — nothing from ophub is forked here);
2. applies `patches/*.patch` from this repository;
3. calls the patched ophub action (`./ophub`) to rebuild a generic
   `Armbian_26.11.0-trunk_resolute_arm64_6.18.66.img.gz` for board `x88mini`;
4. publishes the result to this repository's GitHub Release
   (tag: `x88mini-ophub-resolute-6.12.81`).

Kernel: **Linux 6.12.81-rk35xx-ophub** from `ophub/kernel`
(`kernel_rk35xx`), selected via model tag `rk35xx/6.12.y` with
`auto_kernel: true`. The 6.12 series has no in-tree SWT6621S driver, so the
out-of-tree source is built with DKMS against the target 6.12 kernel.

## Patches

- `patches/0001-x88mini-ophub-rebuild.patch`
  - adds r710 `X88-Mini` to `model_database.conf` with kernel tag `rk35xx/6.12.y`;
  - reuses the shared ophub `x88pro13` RK3528 `bootloader.bin` when board is
    `x88mini` (`ophub/u-boot` currently has no x88mini directory);
  - copies `different-files/x88mini/bootfs/dtb` after kernel-dtb extraction,
    runs the chroot customization hook, and accepts an ophub module tree with
    more than one directory.
- `patches/0002-x88mini-dtb.patch`
  - adds `x88mini` bootfs config (`armbianEnv.txt` → `rk3528-x88mini.dtb`,
    plus boot.cmd/boot.scr copied from the ophub x88pro13 boot scripts);
  - adds the X88 Mini stock DTB extracted from the JBFW X88-mini image
    (`my_tvbox.dtb`). Root `model = X88-Mini`, compatible remains the stock
    `rockchip,rk3528-hugsun-x88pro-ddr4-v10`; SDIO reset GPIO, 50 MHz SDIO and
    the enabled `seekwcn_sv6160lite` SeekWave node are added.
- `patches/0003-x88mini-swt6621s-rootfs.patch`
  - SWT6621S SDIO firmware under `/usr/lib/firmware/seekwave`;
  - out-of-tree SWT6621S source (`/usr/src/swt6621s-1.1.0`) built by DKMS for
    6.12;
  - `/etc/modules-load.d/swt6621s.conf` so `skw_sdio_lite`, `swt6621s_wifi`,
    `skwbt` load at boot;
  - rootfs customization: root password, first-login disabled, root login shell
    `/bin/bash`, hostname `X88-Mini`, Docker (`docker.io` +
    `docker-compose-v2`, mirror `https://docker.1ms.run`), Nezha Agent
    (`ops.118.im:443`, original client secret).

## What ends up in the image

- Ubuntu 26.04 LTS `resolute` (Armbian-unofficial 26.11.0-trunk rebuild)
- Linux 6.12.81-rk35xx-ophub + SWT6621S DKMS modules (`skw_sdio_lite`,
  `swt6621s_wifi`, `skwbt`) and firmware in `/lib/firmware/seekwave`
- X88-Mini machine name / board metadata (`MODEL_NAME=X88-Mini`,
  `BOARD=x88mini`), hostname `X88-Mini`, root shell `/bin/bash`
- X88 Mini stock DTB (model `X88-Mini`) with SDIO reset GPIO / 50 MHz and the
  enabled SeekWave node

The `Verify X88-Mini ophub image` workflow downloads the release image and
attaches `verify-report.txt` and the `.sha256` file to the release.

## Caveats

- 7.3.11 images did not boot on the hardware and are superseded by this 6.12
  build. `x88mini-ophub-resolute-7.3.11-dtb2` and its predecessor are still on
  the Releases page only as history; do not flash them.
- The board profile is `x88mini`, but the kernel's DTB compatible string is
  intentionally left as the stock `rockchip,rk3528-hugsun-x88pro-ddr4-v10` for
  driver matching.
- The x88mini board still uses the shared ophub `x88pro13` U-Boot blob. The
  X88 Mini stock image's U-Boot embeds an RK3528 EVB U-Boot DT, while ophub's
  x88pro13 bootloader embeds a Hinlink H28K U-Boot DT; if this 6.12 image still
  fails before Linux, that bootloader is the next suspect.
- 6.12 uses DKMS, so the build verifies that the three modules compile for
  6.12.81. Hardware boot/WiFi testing is still required.