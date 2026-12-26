#!/usr/bin/env bash
set -euo pipefail

# HeimaoCam — install & load the virtual camera (v4l2loopback) so the swapped
# face can be selected as a camera in WhatsApp Web / Zoom / Meet / Discord.

KERNEL="$(uname -r)"
DEVICE_NR="${DLC_VCAM_NR:-99}"
LABEL="${DLC_VCAM_LABEL:-HeimaoCam}"

echo "HeimaoCam — setup virtual camera (v4l2loopback)"
echo "Kernel: $KERNEL"

is_loaded() {
  [ -e "/sys/class/video4linux/video${DEVICE_NR}/name" ] 2>/dev/null
}

describe_device() {
  cat "/sys/class/video4linux/video${DEVICE_NR}/name" 2>/dev/null || echo "(unknown)"
}

if is_loaded; then
  echo ""
  echo "Device /dev/video${DEVICE_NR} sudah ada: $(describe_device)"
  echo "Selesai. Langsung pakai: nyalakan Virtual camera lalu Start Live."
  exit 0
fi

# Try loading an already-installed module first (no build needed).
if modinfo v4l2loopback >/dev/null 2>&1; then
  echo ""
  echo "Modul v4l2loopback ditemukan, memuat…"
  sudo modprobe v4l2loopback \
    "video_nr=${DEVICE_NR}" \
    "card_label=${LABEL}" \
    exclusive_caps=1 \
    max_buffers=2
  if is_loaded; then
    echo ""
    echo "OK: virtual camera siap di /dev/video${DEVICE_NR} ($(describe_device))"
    echo "Langkah selanjutnya:"
    echo "  1. Jalankan ./run_heimaocam.sh"
    echo "  2. Pilih sumber, nyalakan Virtual camera, Start Live"
    echo "  3. Di Chrome/WA Web: ikon kamera -> Camera -> pilih '${LABEL}'"
    exit 0
  fi
  echo "Modul dimuat tapi /dev/video${DEVICE_NR} belum muncul; cek 'dmesg | tail'." >&2
  exit 1
fi

# Module not built yet: install DKMS + the exact headers for this kernel.
echo ""
echo "Modul v4l2loopback belum terpasang. Perlu menginstall header kernel"
echo "yang cocok (${KERNEL}) lalu membangun modul via DKMS (butuh password sudo)."
echo ""
echo "Menjalankan:"
echo "  sudo apt-get update"
echo "  sudo apt-get install -y v4l2loopback-dkms linux-headers-${KERNEL} linux-headers-${KERNEL%-*}-common"

sudo apt-get update
# linux-headers-<ver>-common exists for Kali's rolling kernels; fall back to the
# generic meta-package if the exact common package name is not resolvable.
if ! sudo apt-get install -y \
     "v4l2loopback-dkms" \
     "linux-headers-${KERNEL}" \
     "linux-headers-${KERNEL%-*}-common"; then
  echo "Mencoba header meta-package sebagai cadangan…"
  sudo apt-get install -y "v4l2loopback-dkms" "linux-headers-amd64"
fi

if ! modinfo v4l2loopback >/dev/null 2>&1; then
  echo ""
  echo "GAGAL: modul v4l2loopback masih belum tersedia." >&2
  echo "DKMS butuh header kernel yang persis cocok dengan kernel yang sedang" >&2
  echo "berjalan (${KERNEL}). Jika apt tidak menyediakannya, boot ke kernel" >&2
  echo "yang didukung (mis. linux-image-amd64) lalu jalankan skrip ini lagi." >&2
  exit 1
fi

sudo modprobe v4l2loopback \
  "video_nr=${DEVICE_NR}" \
  "card_label=${LABEL}" \
  exclusive_caps=1 \
  max_buffers=2

if is_loaded; then
  echo ""
  echo "OK: virtual camera siap di /dev/video${DEVICE_NR} ($(describe_device))"
  echo ""
  echo "Langkah selanjutnya:"
  echo "  1. Jalankan ./run_heimaocam.sh"
  echo "  2. Pilih sumber, nyalakan Virtual camera, Start Live"
  echo "  3. Di Chrome/WA Web: ikon kamera -> Camera -> pilih '${LABEL}'"
else
  echo "Modul dimuat tapi /dev/video${DEVICE_NR} belum muncul; cek 'dmesg | tail'." >&2
  exit 1
fi
