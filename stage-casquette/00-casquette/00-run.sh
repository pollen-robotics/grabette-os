#!/bin/bash

# Casquette host-side setup. Shared work (grabette monorepo clone, crash
# hardening, hostname-suffix, BLE-only, VERSION.txt) lives in
# common/common-setup.sh; the Pi Zero 2W fixes (bluetoothd without MIDI,
# brcmfmac without WPA3) in common/zero2w-setup.sh.

OS_NAME=CasquetteOS
source "$(dirname "${BASH_SOURCE[0]}")/../../common/common-setup.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../../common/zero2w-setup.sh"

echo "Installing casquette boot config (I2C-1 for the BMI088 IMU)..."
install -m 0644 files/config.txt "${ROOTFS_DIR}/boot/firmware/config.txt"

# config.txt brings I2C-1 up in the kernel, but /dev/i2c-1 only exists once
# i2c-dev is loaded — what `make enable-i2c` (raspi-config nonint do_i2c 0)
# adds on a manual bring-up. The IMU backend opens that node.
echo "Loading i2c-dev at boot..."
install -m 0644 files/i2c-dev.conf "${ROOTFS_DIR}/etc/modules-load.d/i2c-dev.conf"

echo "Installing casquette systemd units..."
install -m 0644 files/casquette.service files/casquette-bluetooth.service \
    "${ROOTFS_DIR}/etc/systemd/system/"

echo "Installing /etc/casquette/env..."
install -d -m 0755 "${ROOTFS_DIR}/etc/casquette"
install -m 0644 files/casquette-env "${ROOTFS_DIR}/etc/casquette/env"

echo "Installing check script..."
install -m 0755 files/casquetteos_check.sh "${ROOTFS_DIR}/usr/local/bin/casquetteos_check"
