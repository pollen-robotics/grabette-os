#!/bin/bash

# Casquette host-side setup. Shared work (grabette monorepo clone, crash
# hardening, hostname suffix, BLE-only, VERSION.txt) lives in
# common/common-setup.sh. Mirrors packages/casquette/Makefile install-rpi,
# install-systemd, install-poweroff and install-webcam.

OS_NAME=CasquetteOS
source "$(dirname "${BASH_SOURCE[0]}")/../../common/common-setup.sh"

echo "Installing casquette boot config (I2C bus 1, dwc2 peripheral)..."
install -m 0644 files/config.txt "${ROOTFS_DIR}/boot/firmware/config.txt"

# config.txt brings I2C bus 1 up in the kernel, but /dev/i2c-1 only exists
# once i2c-dev is loaded — what `raspi-config nonint do_i2c 0` (make
# enable-i2c) adds on a manual bring-up. The IMU and the PiSugar open it.
echo "Loading i2c-dev at boot..."
install -m 0644 files/i2c-dev.conf "${ROOTFS_DIR}/etc/modules-load.d/i2c-dev.conf"

echo "Installing casquette systemd units..."
install -m 0644 files/casquette.service files/casquette-bluetooth.service \
    "${ROOTFS_DIR}/etc/systemd/system/"

# Byte copies of the monorepo's packages/casquette/{webcam,systemd} files:
# keep them in sync (diff them) when those change.
echo "Installing the USB webcam mode (casquette-mode + units)..."
install -m 0755 files/casquette-mode files/casquette-usb-gadget "${ROOTFS_DIR}/usr/local/bin/"
install -m 0644 files/casquette-webcam.target files/casquette-usb-gadget.service \
    files/casquette-uvc.service "${ROOTFS_DIR}/etc/systemd/system/"
# Applied to uvc-gadget by 01-run-chroot.sh (the chroot can't see files/).
install -m 0644 files/uvc-gadget-casquette.patch "${ROOTFS_DIR}/tmp/"

echo "Disabling bluetoothd's BLE MIDI plugin..."
install -d -m 0755 "${ROOTFS_DIR}/etc/systemd/system/bluetooth.service.d"
install -m 0644 files/bluetooth-no-midi.conf \
    "${ROOTFS_DIR}/etc/systemd/system/bluetooth.service.d/no-midi.conf"

echo "Hiding WPA3 from brcmfmac (WPA2/WPA3 transition networks, rpi linux#7634)..."
install -m 0644 files/rpi-brcmfmac.conf "${ROOTFS_DIR}/etc/modprobe.d/rpi-brcmfmac.conf"

echo "Installing NTP config for multi-device recording sync..."
install -d -m 0755 "${ROOTFS_DIR}/etc/systemd/timesyncd.conf.d"
install -m 0644 files/timesyncd-casquette.conf \
    "${ROOTFS_DIR}/etc/systemd/timesyncd.conf.d/casquette.conf"

echo "Installing polkit rules for WiFi scan/connect from the dashboard..."
# The dashboard's Network page runs nmcli as pollen; stock stage2 already
# adds the first user to netdev.
install -d -m 0755 "${ROOTFS_DIR}/etc/polkit-1/rules.d"
install -m 0644 files/10-casquette-wifi-scan.rules files/10-casquette-wifi-connect.rules \
    "${ROOTFS_DIR}/etc/polkit-1/rules.d/"

echo "Installing /etc/casquette/env defaults..."
install -d -m 0755 "${ROOTFS_DIR}/etc/casquette"
install -m 0644 files/casquette-env "${ROOTFS_DIR}/etc/casquette/env"

echo "Installing scoped sudoers for the dashboard (power off, webcam switch)..."
install -m 0440 files/sudoers-casquette "${ROOTFS_DIR}/etc/sudoers.d/casquette"
# Fail the build if the sudoers file is malformed (a bad file locks out sudo).
on_chroot <<- EOF
	visudo -cf /etc/sudoers.d/casquette
EOF

echo "Installing check script..."
install -m 0755 files/casquetteos_check.sh "${ROOTFS_DIR}/usr/local/bin/casquetteos_check"
