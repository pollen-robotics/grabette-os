# Pi Zero 2W fixes shared by the gripette and casquette stages (not grabette,
# a Pi 4). Sourced by those stages' 00-run.sh, after common-setup.sh — NOT
# executable on its own. Neither file has a Makefile twin for casquette; both
# come from what the Zero 2W needs for BLE WiFi provisioning to work.

ZERO2W_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Disabling bluetoothd's BLE MIDI plugin (ensure-ble-only equivalent)..."
install -d -m 0755 "${ROOTFS_DIR}/etc/systemd/system/bluetooth.service.d"
install -m 0644 "${ZERO2W_DIR}/files/bluetooth-no-midi.conf" \
    "${ROOTFS_DIR}/etc/systemd/system/bluetooth.service.d/no-midi.conf"

echo "Hiding WPA3 from brcmfmac (WPA2/WPA3 transition networks, rpi linux#7634)..."
install -m 0644 "${ZERO2W_DIR}/files/rpi-brcmfmac.conf" \
    "${ROOTFS_DIR}/etc/modprobe.d/rpi-brcmfmac.conf"
