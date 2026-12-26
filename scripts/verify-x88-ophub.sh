#!/usr/bin/env bash
# Inspect the X88-Mini ophub image produced by the GitHub Actions rebuild.
# Reads the .img.gz from the given directory and prints a verification report.
set -euo pipefail

ART_DIR="${1:?usage: verify-x88-ophub.sh ARTIFACT_DIR}"
IMG="$(find "$ART_DIR" -maxdepth 1 -type f -name '*x88mini*.img.gz' | head -n 1)"
[ -n "$IMG" ] || { echo "artifact .img.gz missing" >&2; exit 1; }

echo "== artifact =="
ls -l "$IMG"
sha256sum "$IMG"
gzip -t "$IMG"
echo "gzip stream: OK"

RAW="$(mktemp /tmp/x88-edge-XXXXXX.img)"
LOOP=""
MNT=()
cleanup() {
  for m in "${MNT[@]}"; do sudo umount "$m" 2>/dev/null || true; done
  [ -n "$LOOP" ] && sudo losetup -d "$LOOP" 2>/dev/null || true
  rm -f "$RAW"
}
trap cleanup EXIT

gzip -dc "$IMG" > "$RAW"
LOOP="$(sudo losetup --find --show --partscan "$RAW")"
echo "loop: $LOOP"
sudo partprobe "$LOOP" 2>/dev/null || true
sleep 1
sudo lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT "$LOOP" || true

ROOT=""
BOOT=""
for part in $(lsblk -ln -o NAME "$LOOP" | grep -E 'p[0-9]+$'); do
  dev="/dev/$part"
  mnt="/mnt/$part"
  sudo mkdir -p "$mnt"
  if sudo mount -o ro "$dev" "$mnt" 2>/dev/null; then
    MNT+=("$mnt")
    if sudo test -f "$mnt/etc/os-release"; then ROOT="$mnt"; fi
    if sudo test -f "$mnt/armbianEnv.txt" || sudo test -d "$mnt/dtb/rockchip"; then BOOT="$mnt"; fi
  fi
done
if [ -z "$ROOT" ]; then echo "FAIL: rootfs partition with /etc/os-release not found" >&2; exit 1; fi
if [ -z "$BOOT" ] && sudo test -d "$ROOT/boot/dtb/rockchip"; then BOOT="$ROOT/boot"; fi
if [ -z "$BOOT" ]; then echo "FAIL: boot partition not found" >&2; exit 1; fi
echo "root mount: $ROOT; boot mount: $BOOT"

FAIL=0
ok()  { echo "PASS: $*"; }
bad() { echo "FAIL: $*"; FAIL=$((FAIL + 1)); }

echo "== os-release =="
sudo grep -E '^(PRETTY_NAME|VERSION_ID|VERSION_CODENAME|UBUNTU_CODENAME)=' "$ROOT/etc/os-release" || true
if sudo grep -Eq '^(VERSION_CODENAME|UBUNTU_CODENAME)="?resolute"?$' "$ROOT/etc/os-release"; then
  ok "Ubuntu resolute"
else
  bad "expected Ubuntu resolute"
fi

echo "== kernel / modules =="
KVER="$(ls -d "$ROOT"/usr/lib/modules/* 2>/dev/null | head -n 1 | xargs -r basename)"
echo "kernel module tree: $KVER"
case "$KVER" in
  6.12.*) ok "6.12 kernel ($KVER)" ;;
  *) bad "expected a 6.12.x kernel, got '$KVER'" ;;
esac
for mod in skw_sdio_lite swt6621s_wifi skwbt; do
  hit="$(sudo find "$ROOT/usr/lib/modules/$KVER" -type f -name "${mod}.ko*" | head -n 1 || true)"
  if [ -n "$hit" ]; then ok "module $mod: ${hit#$ROOT}"; else bad "missing module $mod"; fi
done
if sudo test -s "$ROOT/etc/modules-load.d/swt6621s.conf"; then
  echo "--- modules-load.d/swt6621s.conf"
  sudo cat "$ROOT/etc/modules-load.d/swt6621s.conf"
  for mod in skw_sdio_lite swt6621s_wifi; do
    if sudo grep -qx "$mod" "$ROOT/etc/modules-load.d/swt6621s.conf"; then
      ok "$mod in modules-load"
    else
      bad "$mod missing from modules-load"
    fi
  done
  if sudo grep -qx 'skwbt' "$ROOT/etc/modules-load.d/swt6621s.conf"; then
    bad "skwbt must not be auto-loaded from modules-load"
  else
    ok "skwbt not in modules-load"
  fi
else
  bad "modules-load config missing"
fi
if sudo grep -Eq '^[[:space:]]*blacklist[[:space:]]+skwbt[[:space:]]*$' "$ROOT/etc/modprobe.d/skwbt-blacklist.conf" 2>/dev/null; then
  ok "skwbt blacklisted (Bluetooth disabled in r2/r3)"
else
  bad "skwbt blacklist missing"
fi

echo "== SWT6621S firmware =="
FW="$ROOT/usr/lib/firmware/seekwave"
sudo ls -l "$FW" 2>/dev/null || true
for fw in SWT6621S_IRAM_SDIO.bin SWT6621S_DRAM_SDIO.bin SWT6621S_NV_SDIO.bin SWT6621S_SEEKWAVE_R00001.bin sv6160lite.nvbin SWT6621_IRAM_SDIO.bin SWT6621_DRAM_SDIO.bin EA6521QF_SEEKWAVE_R00005.bin EA6621QT_SEEKWAVE_R00005.bin; do
  if sudo test -s "$FW/$fw"; then ok "firmware file $fw"; else bad "missing firmware file $fw"; fi
done
sha256_is() {
  local file="$1" want="$2" label="$3" got
  got="$(sudo sha256sum "$file" 2>/dev/null | cut -d' ' -f1)"
  if [ "$got" = "$want" ]; then
    ok "$label sha256 matches"
  else
    bad "$label sha256: got '${got:-missing}', want '$want'"
  fi
}
sha256_is "$FW/SWT6621_DRAM_SDIO.bin" 8b1fab4f36529de1338c64499c633881844920c9f57a8ef0d1987cc5c609352c "SV6160 non-lite DRAM"
sha256_is "$FW/SWT6621_IRAM_SDIO.bin" 74a8bf8881a38d9c41249e3ad4721a1524a89a6addf4f71e905edaa0042e5d4b "SV6160 non-lite IRAM"
sha256_is "$FW/EA6521QF_SEEKWAVE_R00005.bin" 3dd9aeda258dd278e0a0955adaa51c2893e58b5f8810e67dbce9ec6b13fb5fdf "EA6521QF calibration"

echo "== wifi module config =="
for f in "$ROOT"/etc/modules-load.d/*swt* "$ROOT"/etc/modules-load.d/*ea6621s* "$ROOT"/etc/modprobe.d/*swt* "$ROOT"/etc/modprobe.d/skwbt-blacklist.conf; do
  sudo test -f "$f" || continue
  echo "--- ${f#$ROOT}"
  sudo cat "$f"
done
if sudo grep -RqsiE 'swt6621s|1ffe.*6621' "$ROOT/usr/lib/modules/$KVER/modules.alias" 2>/dev/null; then
  ok "swt6621s module aliases present (udev autoload)"
else
  echo "INFO: no swt6621s module alias found in modules.alias"
fi
sudo find "$ROOT/usr/lib/firmware/seekwave" -maxdepth 1 -type f -name 'SWT6621S_IRAM_SDIO*' -printf '%f\n' 2>/dev/null || true
if sudo grep -q '^alias sdio:c\*v0000d0000\* skw_sdio_lite$' "$ROOT/usr/lib/modules/$KVER/modules.alias" 2>/dev/null; then
  ok "skw_sdio_lite has the 0000:0000 SDIO alias"
else
  bad "skw_sdio_lite 0000:0000 SDIO alias missing"
fi

echo "== SV6160 source patches =="
SRC="$ROOT/usr/src/swt6621s-1.1.0/src"
if sudo test -d "$SRC"; then
  if sudo grep -Fq '.vendor = 0x0000, .device = 0x0000' "$SRC/seekwaveplatform_lite/sdio/skw_sdio_main.c"; then
    ok "SDIO id_table has 0000:0000 match"
  else
    bad "SDIO id_table 0000:0000 match missing"
  fi
  if sudo grep -Fq 'SV6621S_WIRELESS' "$SRC/seekwaveplatform_lite/sdio/skw_sdio_rx.c" && ! sudo grep -Fq 'SV6160_WIRELESS' "$SRC/seekwaveplatform_lite/sdio/skw_sdio_rx.c"; then
    ok "SV6160 uses sv6621s_wireless platform name"
  else
    bad "SV6160 wifi platform name is not sv6621s_wireless"
  fi
  for sf in seekwaveplatform_lite/skwutil/skw_boot.c seekwaveplatform_lite/skwutil/skw_boot.h seekwaveplatform_lite/sdio/skw_sdio_rx.c include/linux/platform_data/skw_platform_data.h swt6621s_wifi/skw_core.c; do
    if sudo grep -q 'KERNEL_VERSION(6, 12, 0)' "$SRC/$sf"; then
      ok "6.12 service_ready guard in ${sf##*/}"
    else
      bad "6.12 service_ready guard missing in $sf"
    fi
  done
  if sudo grep -Fq 'i == SKW_CMD_SET_SPD_ACTION && skw_fw_ver->cmd[i] == V2' "$SRC/swt6621s_wifi/skw_core.c"; then
    ok "cmd 58 V2 compatibility present"
  else
    bad "cmd 58 V2 compatibility missing"
  fi
  if sudo grep -Fq 'u16 *chan;' "$SRC/swt6621s_wifi/skw_cfg80211.c" && sudo grep -Fq '*chan |= BIT(15)' "$SRC/swt6621s_wifi/skw_cfg80211.c"; then
    ok "SV6160 u16 scan channel encoding present"
  else
    bad "SV6160 u16 scan channel encoding missing"
  fi
  if sudo grep -Fq 'static inline int skw_to_freq(u16 chan)' "$SRC/swt6621s_wifi/skw_cfg80211.h" && \
     sudo grep -Fq 'freq = skw_to_freq(hdr->chan);' "$SRC/swt6621s_wifi/skw_msg.c" && \
     sudo grep -Fq 'int freq = skw_to_freq(hdr->chan);' "$SRC/swt6621s_wifi/skw_msg.c" && \
     ! sudo grep -Fq 'to_nl80211_band(hdr->band)' "$SRC/swt6621s_wifi/skw_msg.c"; then
    ok "SV6160 5GHz scan report frequency mapping present"
  else
    bad "SV6160 5GHz scan report frequency mapping missing"
  fi
  if ! sudo sed -n '/struct skw_join_param {/,/} __packed/p' "$SRC/swt6621s_wifi/skw_cfg80211.h" | grep -q 'u8 band;' && \
     ! sudo grep -Fq 'params->band = band;' "$SRC/swt6621s_wifi/skw_cfg80211.c"; then
     ok "SV6160 join_param has no extra band field"
   else
     bad "SV6160 join_param extra band field still present"
   fi
  if sudo sed -n '/struct skw_join_resp {/,/} __packed/p' "$SRC/swt6621s_wifi/skw_cfg80211.h" | grep -q 'u8 peer_idx;' && \
     ! sudo sed -n '/struct skw_join_resp {/,/} __packed/p' "$SRC/swt6621s_wifi/skw_cfg80211.h" | grep -q 'multicast_idx'; then
     ok "SV6160 join_resp has 1-byte peer_idx layout"
   else
     bad "SV6160 join_resp layout is not the 1-byte peer_idx form"
   fi
  if sudo grep -Fq 'u32 priv_used[2];' "$SRC/swt6621s_wifi/skw_rx.h" && \
     sudo grep -Fq 'u16 credit;' "$SRC/swt6621s_wifi/skw_rx.h" && \
     sudo grep -Fq 'u32 rssi:11;' "$SRC/swt6621s_wifi/skw_rx.h" && \
     sudo grep -Fq '#define SKW_SDIO_RX_DESC_MSDU_OFFSET      0' "$SRC/swt6621s_wifi/skw_rx.h"; then
     ok "EA6x full RX descriptor layout with zero RX offsets present"
   else
     bad "EA6x full RX descriptor layout with zero RX offsets missing"
   fi
  if sudo grep -Fq 'to_skw_iface(skw, desc->inst_id)' "$SRC/swt6621s_wifi/skw_rx.h" && \
     ! sudo grep -Fq 'desc->sniff_flag' "$SRC/swt6621s_wifi/skw_rx.h"; then
     ok "monitor RX detection uses inst_id/iftype"
   else
     bad "monitor RX detection still uses sniff_flag"
   fi
  if ! sudo sed -n '/struct skw_tx_desc_hdr {/,/} __packed/p' "$SRC/swt6621s_wifi/skw_tx.h" | grep -Eq 'lmac_id|eth_type' && \
     ! sudo grep -Fq 'desc_hdr->lmac_id = iface->lmac_id;' "$SRC/swt6621s_wifi/skw_core.c" && \
     ! sudo grep -Fq 'desc_hdr->eth_type = proto;' "$SRC/swt6621s_wifi/skw_tx.h"; then
     ok "EA6x 4-byte TX descriptor layout present"
   else
     bad "TX descriptor still has lite-only lmac_id/eth_type fields"
   fi
  if sudo grep -Fq 'tx_bytes += skw->hw.align;' "$SRC/swt6621s_wifi/skw_tx.c" && \
     ! sudo grep -Fq 'tx_bytes += 512;' "$SRC/swt6621s_wifi/skw_tx.c"; then
     ok "TX vring EOF length uses hw.align in tx_bytes"
   else
     bad "TX vring EOF length uses hard-coded 512"
   fi
  if sudo grep -Fq 'skw_add_credit(skw, 0, ((struct skw_rx_desc *)data)->credit);' "$SRC/swt6621s_wifi/skw_rx.h" && \
     ! sudo grep -Fq 'atomic_set(&skw->hw.lmac[lmac_id].fw_credit, 0);' "$SRC/swt6621s_wifi/skw_core.c"; then
     ok "RX descriptor credit reclaim present and fw_credit preserved on unbind"
   else
     bad "RX descriptor credit reclaim missing or fw_credit still cleared on unbind"
   fi
  if ! sudo sed -n '/struct skw_ba_action {/,/} __packed/p' "$SRC/swt6621s_wifi/skw_msg.h" | grep -q 'lmac_id' && \
     ! sudo grep -Fq 'ba->lmac_id' "$SRC/swt6621s_wifi/skw_msg.c" && \
     sudo grep -Fq 'ctx = &skw->hw.lmac[iface->lmac_id].peer_ctx[ba->peer_idx];' "$SRC/swt6621s_wifi/skw_msg.c" && \
     ! sudo grep -Fq 'tx_ba.lmac_id' "$SRC/swt6621s_wifi/skw_core.c"; then
     ok "EA6x 8-byte BA action layout and iface-lmac ctx lookup present"
   else
     bad "BA action layout still uses lite-only lmac_id fields"
   fi
  if ! sudo grep -Fq 'struct skw_rx_rate_desc' "$SRC/swt6621s_wifi/skw_cfg80211.h" && \
     ! sudo grep -Fq 'get_sta_resp.rx_rate' "$SRC/swt6621s_wifi/skw_cfg80211.c" && \
     sudo grep -Fq 'skw_set_rate_info(&ctx->peer->rx.rate, &sinfo->rxrate);' "$SRC/swt6621s_wifi/skw_cfg80211.c" && \
     sudo grep -Fq 'skw_desc_get_rx_rate(skw, &peer->rx.rate, desc->sbw, desc->ppdu_mode,' "$SRC/swt6621s_wifi/skw_rx.c"; then
     ok "RX rate reported from EA RX descriptor (no lite get_sta rx_rate)"
   else
     bad "RX rate still uses lite get_sta rx_rate or per-RX update missing"
   fi
else
  bad "SWT6621S source directory missing"
fi

echo "== dtb / boot config =="
echo "--- armbianEnv.txt"
sudo cat "$BOOT/armbianEnv.txt" || true
if sudo grep -Eq '^fdtfile=rockchip/rk3528-x88mini\.dtb$' "$BOOT/armbianEnv.txt" 2>/dev/null; then
  ok "armbianEnv fdtfile is rk3528-x88mini.dtb"
else
  bad "armbianEnv fdtfile is not rk3528-x88mini.dtb"
fi
DTB="$BOOT/dtb/rockchip/rk3528-x88mini.dtb"
if sudo test -s "$DTB"; then
  ok "dtb exists: rk3528-x88mini.dtb"
  model="$(fdtget -t s "$DTB" / model 2>&1 || true)"
  echo "model: $model"
  case "$model" in
    *"X88-Mini"*) ok "machine model is X88-Mini" ;;
    *) bad "unexpected DTB model: $model" ;;
  esac
  compat="$(fdtget -t s "$DTB" / compatible 2>&1 || true)"
  echo "compatible: $compat"
  case "$compat" in
    *rockchip,rk3528-hugsun-x88pro-ddr4-v10*) ok "X88 Mini stock DTB compatible" ;;
    *) bad "unexpected DTB compatible: $compat" ;;
  esac
  rgres="$(fdtget -t x "$DTB" /sdio-pwrseq reset-gpios 2>&1 || true)"
  echo "sdio-pwrseq reset-gpios: $rgres"
  case "$rgres" in
    *FDT_ERR*|"") bad "sdio-pwrseq reset-gpios missing in dtb" ;;
    *) ok "sdio-pwrseq has reset-gpios" ;;
  esac
  node="$(fdtget -t s "$DTB" /seekwcn-sv6160lite compatible 2>&1 || true)"
  echo "seekwcn-sv6160lite compatible: $node"
  case "$node" in
    *seekwave,sv6160lite*) ok "SeekWave node present in dtb" ;;
    *) bad "SeekWave node missing in dtb" ;;
  esac
  node_status="$(fdtget -t s "$DTB" /seekwcn-sv6160lite status 2>&1 || true)"
  echo "seekwcn-sv6160lite status: $node_status"
  if [ "$node_status" = "okay" ]; then ok "SeekWave node enabled"; else bad "SeekWave node not enabled"; fi
  drmode="$(fdtget -t s "$DTB" /usbdrd/dwc3@fe500000 dr_mode 2>&1 || true)"
  echo "dwc3@fe500000 dr_mode: $drmode"
  if [ "$drmode" = "host" ]; then ok "DWC3 USB3 is host mode"; else bad "DWC3 USB3 dr_mode is '$drmode', expected host"; fi
  maxfreq="$(fdtget -t x "$DTB" /mmc@ffc10000 max-frequency 2>&1 || true)"
  echo "sdio0 max-frequency: $maxfreq"
  if [ "$maxfreq" = "2faf080" ]; then ok "sdio0 at 50 MHz"; else echo "INFO: sdio0 max-frequency=$maxfreq"; fi
else
  bad "rk3528-x88mini.dtb missing"
fi
sudo find "$BOOT/dtb/rockchip/overlay" -maxdepth 1 -name '*wifi-sv6160lite*' -o -name '*wifi-aic8800*' 2>/dev/null | sed "s#^$BOOT#/boot#" || true

echo "== ophub metadata =="
sudo cat "$ROOT/etc/ophub-release" 2>/dev/null || true
sudo grep -E '^(BOARD|VERSION|LINUXFAMILY|BRANCH|KERNEL_VERSION)=' "$ROOT/etc/armbian-release" 2>/dev/null || true
if sudo grep -Eq '^(BOARD|BOARD_NAME)="?x88mini"?$' "$ROOT/etc/armbian-release" 2>/dev/null; then
  ok "ophub board x88mini"
else
  bad "ophub board metadata x88mini missing"
fi
if sudo grep -Eq "^MODEL_NAME='X88-Mini'$" "$ROOT/etc/ophub-release" 2>/dev/null; then
  ok "ophub model name X88-Mini"
else
  bad "ophub model name X88-Mini missing"
fi
if sudo grep -Eisq 'x88pro13|X88 Pro 13' "$ROOT/etc/armbian-release" "$ROOT/etc/ophub-release" "$BOOT/armbianEnv.txt"; then
  bad "old x88pro13 identity still present in metadata"
else
  ok "no old x88pro13 identity in metadata"
fi
UBOOTIMG="$ROOT/usr/lib/u-boot/bootloader.bin"
if sudo test -s "$UBOOTIMG"; then
  echo "bootloader size: $(sudo stat -c %s "$UBOOTIMG"), sha256: $(sudo sha256sum "$UBOOTIMG" | cut -d' ' -f1)"
  if [ "$(sudo stat -c %s "$UBOOTIMG")" = "16777216" ]; then
    ok "bootloader.bin present (16 MiB)"
  else
    bad "unexpected bootloader.bin size"
  fi
else
  bad "bootloader.bin missing from /usr/lib/u-boot"
fi

echo "== login policy =="
ROOT_SHELL="$(sudo awk -F: '$1=="root"{print $7}' "$ROOT/etc/passwd")"
if [ "$ROOT_SHELL" = "/bin/bash" ]; then
  ok "root login shell is /bin/bash"
else
  bad "root login shell is '$ROOT_SHELL', expected /bin/bash"
fi
if [ "$(sudo cat "$ROOT/etc/hostname" 2>/dev/null)" = "X88-Mini" ]; then
  ok "hostname is X88-Mini"
else
  bad "hostname is not X88-Mini"
fi
ROOT_HASH="$(sudo awk -F: '$1=="root"{print $2}' "$ROOT/etc/shadow")"
if python3 - "$ROOT_HASH" <<'PY'
import sys, crypt
h = sys.argv[1]
print("root hash prefix:", h[:3])
raise SystemExit(0 if crypt.crypt("hao123.com@@@", h) == h else 1)
PY
then
  ok "root password matches prior password"
else
  bad "root password does not match prior password"
fi
if sudo test -e "$ROOT/root/.not_logged_in_yet"; then
  bad "first-login sentinel still present"
else
  ok "first-login sentinel removed"
fi
if sudo test -e "$ROOT/etc/profile.d/armbian-check-first-login.sh"; then
  bad "first-login profile hook still present"
else
  ok "first-login profile hook removed"
fi
if sudo test -e "$ROOT/tmp/customize-image.sh"; then
  bad "customize-image.sh left in /tmp"
else
  ok "customize-image.sh removed from image /tmp"
fi

echo "== docker =="
if sudo test -x "$ROOT/usr/bin/docker"; then ok "docker binary present"; else bad "docker binary missing"; fi
DOCKER_PKG="$(sudo awk 'BEGIN{RS="";FS="\n"} $1=="Package: docker.io" {print $0; exit}' "$ROOT/var/lib/dpkg/status" || true)"
if [ -n "$DOCKER_PKG" ]; then
  echo "$DOCKER_PKG" | grep -E '^(Version|Status):' || true
  ok "docker.io package registered"
else
  bad "docker.io package not registered"
fi
if sudo test -s "$ROOT/etc/docker/daemon.json"; then
  sudo cat "$ROOT/etc/docker/daemon.json"
  ok "docker daemon.json present"
else
  bad "docker daemon.json missing"
fi
for unit in docker containerd; do
  if sudo test -L "$ROOT/etc/systemd/system/multi-user.target.wants/${unit}.service"; then
    ok "${unit}.service enabled"
  else
    bad "${unit}.service not enabled"
  fi
done
if sudo grep -q '^docker:.*\broot\b' "$ROOT/etc/group"; then ok "root in docker group"; else bad "root not in docker group"; fi

echo "== nezha agent =="
if sudo test -x "$ROOT/opt/nezha/agent/nezha-agent"; then ok "nezha-agent binary present"; else bad "nezha-agent missing"; fi
if sudo test -s "$ROOT/opt/nezha/agent/config.yml"; then
  ok "nezha config present"
  echo "config server: $(sudo grep '^server:' "$ROOT/opt/nezha/agent/config.yml" || true)"
  if sudo grep -q '^client_secret: rubFos1woDjK3nMsyNQ9qy1yG6GcGZHv$' "$ROOT/opt/nezha/agent/config.yml"; then
    ok "nezha client_secret matches prior config"
  else
    bad "nezha client_secret differs"
  fi
else
  bad "nezha config missing"
fi
if sudo test -L "$ROOT/etc/systemd/system/multi-user.target.wants/nezha-agent.service"; then
  ok "nezha-agent.service enabled"
else
  bad "nezha-agent.service not enabled"
fi

echo "== build traces =="
for f in root/.bash_history root/.viminfo usr/local/sbin/x88mini-customize.sh root/x88mini-customize.log; do
  if sudo test -e "$ROOT/$f"; then bad "trace present: /$f"; else ok "trace absent: /$f"; fi
done

echo "== summary: FAIL=$FAIL =="
[ "$FAIL" -eq 0 ]
