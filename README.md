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
   (current tag: `x88mini-ophub-resolute-6.12.81-r4`).

Kernel: **Linux 6.12.81-rk35xx-ophub** from `ophub/kernel`
(`kernel_rk35xx`), selected via model tag `rk35xx/6.12.y` with
`auto_kernel: true`. The 6.12 series has no in-tree SWT6621S driver, so the
out-of-tree source is built with DKMS against the target 6.12 kernel.

The earlier `x88mini-ophub-resolute-6.12.81` image (same kernel, but without
the WiFi/USB3 fixes below), `...6.12.81-r2` (without the 5GHz scan-report
fix), and `...6.12.81-r3` (no working WiFi association / 4-way handshake) are
superseded by r4.

## Hardware fixes in r2/r3 (2026-12-25)

The LGX6521S module in this box is an **SV6160 (non-lite)**, not an
SV6160LITE. The SWT6621S "lite" driver needed these changes:

- **SDIO id**: the card reports MANFID `0000:0000`. Add an explicit id_table
  match for it because `SDIO_DEVICE(0, 0)` is the SDIO id_table sentinel.
- **Platform device name**: use `sv6621s_wireless1` for the SV6160 path too,
  matching the registered `swt6621s_wifi` platform driver (the old
  `sv6160_wireless1` name never probed).
- **Firmware and calibration**: add non-lite `SWT6621_DRAM_SDIO.bin`
  (236,648 B) and `SWT6621_IRAM_SDIO.bin` (494,200 B) plus
  `EA6521QF_SEEKWAVE_R00005.bin`. The running firmware reports itself as
  `trunk_W23.20.2-rev33209... 20241205-01:04:23`.
- **6.12 probe deferral**: enable the `service_ready` field/callback guards
  for 6.12 (they were `>= 7.3` only) in `skw_boot.c/.h`, `skw_sdio_rx.c`,
  `skw_platform_data.h` and `skw_core.c`.
- **Command 58**: accept the optional `SKW_CMD_SET_SPD_ACTION` V2 response
  from the SV6160 firmware instead of failing the version check.
- **Scan channel encoding**: the SV6160 firmware expects the EA6x21QX wire
  format - a `u16` array of channel numbers with the passive flag in bit 15.
  The lite driver sent a packed 3-byte `skw_scan_chan_info` array: one
  channel worked, but two or more channels were misaligned and asserted
  (`BSPASSERT:mms_interface.c-969`). `skw_scan()` now sends the SV6160
  encoding.
- **5GHz scan reports**: the SV6160 firmware's `skw_mgmt_hdr.band` does not
  match the Lite driver's `to_nl80211_band()` assumptions; 5GHz results (e.g.
  channel 40) were logged as `skw_event_scan_report: invalid, freq: 0,
  channel: 40` and dropped. Add `skw_to_freq(chan)` (channel > 14 means 5GHz,
  matching the EA6x21QX driver) and use it for scan reports and mgmt RX.
- **Bluetooth disabled (r2/r3/r4)**: auto-loading `skwbt` triggers a CP assert on this
  firmware. It is blacklisted in `/etc/modprobe.d/skwbt-blacklist.conf`
  and removed from `/etc/modules-load.d/swt6621s.conf`. `skwbt.ko` is still
  built, but Bluetooth is not available in r2/r3/r4.
- **USB3**: DTB `/usbdrd/dwc3@fe500000` changed from `dr_mode = "otg"` to
  `dr_mode = "host"`. With `otg` the controller fell into device mode and no
  xHCI existed; with `host` xHCI registers root hubs on Bus 3 (480M) and
  Bus 4 (5000M).

## WiFi association fixes in r4 (2026-12-26)

The SV6160 non-lite firmware also uses EA6x21QX wire formats for the
association and data paths, not the lite-driver layouts:

- **join parameter layout**: remove the extra `u8 band` after `bandwidth` in
  `struct skw_join_param` (it shifted every following field by one byte and
  made the firmware reject every join with ack status 2).
- **join response layout**: `struct skw_join_resp` is one byte (`peer_idx`);
  bind lmac 0, set `default_multicast = peer_idx`, and look up the peer ctx
  on lmac 0.  (The lite struct also had `lmac_id`, `inst` and `multicast_idx`.)
- **RX descriptor**: use the full 56-byte EA6x `struct skw_rx_desc`
  (`priv_used[2]`, `msdu_len` from word 2, `credit`, `rssi`, ...), and set all
  RX descriptor offsets to 0.  The lite struct was only the trailing
  word-13..17 subset and the SDIO MSDU offset of 52 caused garbage
  `inst_id`/`peer_idx`/`tid` fields — EAPOL never reached `wpa_supplicant`.
- **monitor RX false positive**: `is_skw_monitor_data()` must look at
  `desc->inst_id -> vif iftype == MONITOR` (after pulling the RX desc), not
  at the unrelated `skw_sniffer_desc.sniff_flag`.  The old check swallowed
  normal data and logged `skw_netif_monitor_rx: iface not valid`; null checks
  for `iface->ndev` / `ieee80211_ptr` are kept.
- **TX descriptor layout**: `struct skw_tx_desc_hdr` ends at
  `msdu_len:12; rsv:4` (4 bytes); the lite-only `lmac_id:2`, `rsv:2` and
  `u16 eth_type` fields are removed (the extra 2 bytes broke EAPOL M2/M4).
- **TX credit accounting**: reclaim `desc->credit` from every RX data
  descriptor in `skw_data_add_credit()` (the lite version was empty).  Also
  remove the lite-only `fw_credit = 0` reset in `skw_lmac_unbind_iface()`:
  after the initial 60 startup credits were spent, a disconnect zeroed the
  credits and every subsequent rejoin had `credit[0] == 0`, so ARP/NDP/
  DHCPv6 data could not be transmitted even though the 4-way handshake
  (which uses the command path) succeeded.
- **BA action layout**: `struct skw_ba_action` also had lite-only
  `lmac_id`/`resv[3]` fields (13 bytes).  Use the EA6x 8-byte layout
  (`action, peer_idx, tid, status_code, ssn, win_size`), drop the
  `tx_ba.lmac_id` assignments, and look up the peer ctx with
  `iface->lmac_id`.  This fixes the remaining
  `skw_event_ba_action: diferent lmac id ... ba lmac id:4` error (the value
  4 was actually the firmware's EA peer_idx) and aligns BA setup/aggregation
  with the non-lite firmware.
- **RX rate reporting**: the non-lite GET_STA response is 158 bytes and has
  no lite-only `struct skw_rx_rate_desc rx_rate`; our old 172-byte read
  produced `SKW_CMD_GET_STA expect len: 172, recv len: 158` and
  `skw_desc_get_rx_rate: illegal 11B_SHORT`, so `iw link` showed
  `rx bitrate: (unknown)`.  Remove `rx_rate` from `skw_get_sta_resp`,
  report the stored `peer->rx.rate` in `skw_get_station`, and update it per
  RX descriptor in `skw_ampdu_reorder()` with `skw_desc_get_rx_rate()` using
  `desc->sbw/ppdu_mode/gi_type/dcm/data_rate` (nss 1), matching the
  `skw_desc_get_rx_rate` call inside Android's EA `skw.ko` RX reorder path.

## WiFi hardware verification in r4 (2026-12-26)

- After a DKMS rebuild + module reload, association to a 5GHz WPA2 network
  completes: `wpa_supplicant` reaches `4WAY_HANDSHAKE`, receives M3, sends
  M4, logs `WPA: Key negotiation completed ... [PTK=CCMP GTK=CCMP]` and
  `CTRL-EVENT-CONNECTED`; DHCP4 gives a lease.
- With the credit fixes, the same connection passes IPv4 ping to the LAN
  gateway and a public host, IPv6 ping to a public IPv6 host, and an IPv6
  HTTPS request (`curl -6` returns HTTP 200).  No new `hw_adma_tx fail`,
  `BSPASSERT` or kernel Oops occurs.  After the BA-action layout fix the
  `skw_event_ba_action` mismatch count is 0 across a clean reboot; with the
  Ethernet cable unplugged, `wlan0` auto-connected by itself on 5GHz and
  carried all IPv4/IPv6 traffic.  Link signal measured -25..-26 dBm and TX
  rate 68.8..86.0 Mbps (HE-MCS5..7) while sampled.  After the RX-rate fix,
  `iw dev wlan0 link` reports `rx bitrate: 286.7 MBit/s 40MHz HE-MCS 11
  HE-NSS 1`; both the GET_STA length warning and `illegal 11B_SHORT` count
  are 0.
- `nmcli connection down/up` (WiFi reconnect without reloading the driver)
  keeps `credit[0]` nonzero (e.g. 71 → 60), restores global IPv6 addresses
  and the IPv6 default route within ~2 seconds, and IPv4/IPv6 ping plus
  IPv6 curl succeed again.  Before these fixes a reconnect left
  `credit[0] == 0`, which looked like “IPv6 not obtained” because ARP/NDP
  could no longer be sent.

Hardware verification on 2026-12-25 after a reboot:

- `wlan0` appears automatically, radio is unblocked; full-band
  `iw dev wlan0 scan`, two-channel `iw dev wlan0 scan freq 2412 2417`, and
  `nmcli device wifi list --rescan yes` all return APs with **0 new
  `UCOM BSPASSERT EVENT`** entries in the kernel journal.
- `/sys/kernel/debug/usb/fe500000.dwc3/mode` is `host`; the DWC3 xHCI
  root hubs are registered (Bus 3 480M, Bus 4 5000M). No external USB3
  device was attached during that test.
- WiFi association was not yet tested in r2/r3.
- After the 5GHz scan-report fix was rebuilt and the driver reloaded
  (2026-12-25): `iw dev wlan0 scan freq 5200` returned 6 BSS (was 0), full-band
  `iw dev wlan0 scan` returned 11 BSS (was 3), and `nmcli` listed the 5GHz WPA2
  APs. The `skw_event_scan_report: invalid` log count dropped to 0 and
  `UCOM BSPASSERT EVENT` stayed 0.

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
    the enabled `seekwcn_sv6160lite` SeekWave node are added; DWC3 at
    `/usbdrd/dwc3@fe500000` is set to `dr_mode = "host"`.
- `patches/0003-x88mini-swt6621s-rootfs.patch`
  - SWT6621S lite and non-lite SV6160 SDIO firmware plus the EA6521QF
    calibration under `/usr/lib/firmware/seekwave`;
  - out-of-tree SWT6621S source (`/usr/src/swt6621s-1.1.0`) built by DKMS for
    6.12, with the SV6160 fixes described above;
  - `/etc/modules-load.d/swt6621s.conf` loads only `skw_sdio_lite` and
    `swt6621s_wifi`; `/etc/modprobe.d/skwbt-blacklist.conf` blacklists
    `skwbt`;
  - rootfs customization: root password, first-login disabled, root login shell
    `/bin/bash`, hostname `X88-Mini`, Docker (`docker.io` +
    `docker-compose-v2`, mirror `https://docker.1ms.run`).

## What ends up in the image

- Ubuntu 26.04 LTS `resolute` (Armbian-unofficial 26.11.0-trunk rebuild)
- Linux 6.12.81-rk35xx-ophub + SWT6621S DKMS modules (`skw_sdio_lite`,
  `swt6621s_wifi`, plus built-but-blacklisted `skwbt`) and firmware in
  `/lib/firmware/seekwave`
- X88-Mini machine name / board metadata (`MODEL_NAME=X88-Mini`,
  `BOARD=x88mini`), hostname `X88-Mini`, root shell `/bin/bash`
- X88 Mini stock DTB (model `X88-Mini`) with SDIO reset GPIO / 50 MHz, the
  enabled SeekWave node, and DWC3 USB3 set to host mode

The `Verify X88-Mini ophub image` workflow downloads the release image and
attaches `verify-report.txt` and the `.sha256` file to the release.

## Caveats

- 7.3.11 images did not boot on the hardware and are superseded by this 6.12
  build. `x88mini-ophub-resolute-7.3.11-dtb2` and its predecessor are still on
  the Releases page only as history; do not flash them.
- The earlier `x88mini-ophub-resolute-6.12.81` (and `...-dtb2`) release is also
  superseded: it lacks the WiFi/SV6160 and USB3 fixes; r2 also lacks the 5GHz
  scan-report fix.
- The board profile is `x88mini`, but the kernel's DTB compatible string is
  intentionally left as the stock `rockchip,rk3528-hugsun-x88pro-ddr4-v10` for
  driver matching.
- The x88mini board still uses the shared ophub `x88pro13` U-Boot blob. The
  X88 Mini stock image's U-Boot embeds an RK3528 EVB U-Boot DT, while ophub's
  x88pro13 bootloader embeds a Hinlink H28K U-Boot DT; if this 6.12 image still
  fails before Linux, that bootloader is the next suspect.
- Bluetooth is not enabled in r2/r3/r4: `skwbt` remains blacklisted because it
  triggers a CP assert on SV6160 with this firmware. Only WiFi is fixed.
