#!/bin/bash
# Verify a built GrabetteOS/GripetteOS image without flashing it.
# Runs inside a privileged container: bash /v/verify-image.sh <zip-in-deploy> <variant>
set -u
ZIP="$1"; VARIANT="$2"   # gripette | grabette | casquette
FAIL=0
ck() { # ck "label" <command...>
    local label="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "PASS: $label"; else echo "FAIL: $label"; FAIL=1; fi
}
ckno() { # inverted: passes when the command finds nothing
    local label="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "FAIL: $label"; FAIL=1; else echo "PASS: $label"; fi
}

rm -rf /v/verify && mkdir -p /v/verify
bsdtar -xf "/v/deploy/${ZIP}" -C /v/verify || { echo "ABORT: cannot extract ${ZIP}"; exit 1; }
IMG=$(ls /v/verify/*.img) || { echo "ABORT: no .img extracted"; exit 1; }
LOOP=$(losetup -P -f --show "$IMG") || { echo "ABORT: losetup failed"; exit 1; }
# Docker mounts tmpfs on /dev, so kernel-created partition nodes don't appear;
# create them from sysfs.
for p in /sys/class/block/$(basename "$LOOP")p*; do
    [ -e "/dev/$(basename "$p")" ] && continue
    nr=$(cat "$p/dev")
    mknod "/dev/$(basename "$p")" b "${nr%%:*}" "${nr##*:}"
done
mkdir -p /mnt/vboot /mnt/vroot
mount -o ro "${LOOP}p1" /mnt/vboot || { echo "ABORT: boot mount failed"; exit 1; }
mount -o ro "${LOOP}p2" /mnt/vroot || { echo "ABORT: root mount failed"; exit 1; }
B=/mnt/vboot R=/mnt/vroot

echo "=== common checks ($VARIANT) ==="
ck "cmdline: fsck.mode=force"            grep -q 'fsck.mode=force' $B/cmdline.txt
ckno "cmdline: no serial console"        grep -Eq 'console=(serial0|ttyAMA0|ttyS0)' $B/cmdline.txt
ck "cmdline: real PARTUUID substituted"  grep -q 'root=PARTUUID=' $B/cmdline.txt
ck "journald persistent drop-in"         grep -q 'Storage=persistent' $R/etc/systemd/journald.conf.d/90-journald-persistent.conf
ck "/var/log/journal exists"             test -d $R/var/log/journal
ck "hand-from-hostname installed +x"     test -x $R/usr/local/bin/hand-from-hostname
ck "hostname-suffix installed +x"        test -x $R/usr/local/bin/hostname-suffix
ck "hostname-suffix enabled"             test -L $R/etc/systemd/system/multi-user.target.wants/hostname-suffix.service
ck "monorepo checkout present"           test -f $R/home/pollen/grabette/pyproject.toml
ck "venv python present"                 test -L $R/home/pollen/grabette/.venv/bin/python
ck "venv uses system site-packages"      grep -q 'include-system-site-packages = true' $R/home/pollen/grabette/.venv/pyvenv.cfg
ck "bluetooth BLE-only"                  grep -q '^ControllerMode = le' $R/etc/bluetooth/main.conf
ck "kernel modules installed"            bash -c "ls -d $R/lib/modules/*+rpt-rpi-* >/dev/null"
ck "VERSION.txt"                         grep -q 'OS:' $R/home/pollen/VERSION.txt
ck "pollen user exists"                  grep -q '^pollen:' $R/etc/passwd
ck "pollen in dialout+netdev+video"      bash -c "grep -E '^(dialout|netdev|video):' $R/etc/group | grep -vc pollen | grep -qx 0"
ck "ssh enabled"                         test -L $R/etc/systemd/system/multi-user.target.wants/ssh.service -o -L $R/etc/systemd/system/sshd.service

echo "=== $VARIANT checks ==="
if [ "$VARIANT" = gripette ]; then
    ck "config.txt: miniuart-bt"         grep -q '^\s*dtoverlay=miniuart-bt' $B/config.txt
    ck "config.txt: enable_uart=1"       grep -q '^enable_uart=1' $B/config.txt
    ck "env defaults to right hand"      bash -c "grep -q GRIPPER_CAMERA_MODE=video $R/etc/gripette/env && grep -c ^GRIPPER_HAND= $R/etc/gripette/env | grep -qx 1 && grep -qx GRIPPER_HAND=right $R/etc/gripette/env"
    ck "gripette.service baked"          grep -q 'User=pollen' $R/etc/systemd/system/gripette.service
    ck "gripette.service hand ExecStartPre" grep -q 'ExecStartPre=+/usr/local/bin/hand-from-hostname /etc/gripette/env GRIPPER_HAND' $R/etc/systemd/system/gripette.service
    # gripette-mode starts gripette.service or the webcam target; enabling
    # gripette.service too would race both modes for the camera at boot.
    ck "gripette-mode enabled"           test -L $R/etc/systemd/system/multi-user.target.wants/gripette-mode.service
    ckno "gripette not enabled directly" test -e $R/etc/systemd/system/multi-user.target.wants/gripette.service
    ck "env defaults to server mode"     grep -qx GRIPETTE_MODE=server $R/etc/gripette/env
    ck "config.txt: dwc2 peripheral"     grep -q '^dtoverlay=dwc2,dr_mode=peripheral' $B/config.txt
    ck "mode + gadget scripts +x"        test -x $R/usr/local/bin/gripette-mode -a -x $R/usr/local/bin/gripette-usb-gadget
    ck "uvc-gadget installed"            test -x $R/usr/local/bin/uvc-gadget
    ck "socat installed"                 test -x $R/usr/bin/socat
    ck "gripette-bluetooth enabled"      test -L $R/etc/systemd/system/multi-user.target.wants/gripette-bluetooth.service
    ck "gripette-web enabled"            test -L $R/etc/systemd/system/multi-user.target.wants/gripette-web.service
    ck "gripette-web Nice=10"            grep -qx Nice=10 $R/etc/systemd/system/gripette-web.service
    ck "bluetoothd no-MIDI drop-in"      grep -q -- '--noplugin=midi' $R/etc/systemd/system/bluetooth.service.d/no-midi.conf
    ck "bluetoothd at drop-in path"      test -x $R/usr/libexec/bluetooth/bluetoothd
    ck "brcmfmac WPA3 mask"              grep -qx 'options brcmfmac roamoff=1 feature_disable=0x2282000' $R/etc/modprobe.d/rpi-brcmfmac.conf
    # The mask's bit 25 is SAE_EXT on 6.18 only: a new kernel series must re-check it.
    ck "brcmfmac mask matches kernel 6.18" bash -c "ls -d $R/lib/modules/6.18.*+rpt-rpi-* >/dev/null && ! ls -d $R/lib/modules/* | grep -qv '/6\.18\.'"
    ck "web sudoers 0440"                bash -c "stat -c%a $R/etc/sudoers.d/gripette-web | grep -qx 440"
    ck "web sudoers grants mode switch"  grep -q '/usr/local/bin/gripette-mode webcam' $R/etc/sudoers.d/gripette-web
    ck "check script"                    test -x $R/usr/local/bin/gripetteos_check
    ck "gripette pkg in venv"            ls -d $R/home/pollen/grabette/.venv/lib/python*/site-packages/gripette*
    ck "viewer meshes present"           test -f $R/home/pollen/grabette/packages/gripette/urdf/gripette_right_viewer/robot.urdf
    ckno "viewer meshes not LFS pointers" grep -rlq 'git-lfs.github.com/spec' $R/home/pollen/grabette/packages/gripette/urdf/gripette_left_viewer $R/home/pollen/grabette/packages/gripette/urdf/gripette_right_viewer
elif [ "$VARIANT" = casquette ]; then
    ck "config.txt: i2c_arm on"          grep -q '^dtparam=i2c_arm=on' $B/config.txt
    ck "i2c-dev loaded at boot"          grep -qx 'i2c-dev' $R/etc/modules-load.d/i2c-dev.conf
    ck "pollen in i2c group"             bash -c "grep -E '^i2c:' $R/etc/group | grep -q pollen"
    ck "config.txt: dwc2 peripheral"     grep -q '^dtoverlay=dwc2,dr_mode=peripheral' $B/config.txt
    ck "env file present"                test -f $R/etc/casquette/env
    ck "casquette.service baked"         grep -q 'User=pollen' $R/etc/systemd/system/casquette.service
    ck "casquette enabled"               test -L $R/etc/systemd/system/multi-user.target.wants/casquette.service
    ck "casquette-bluetooth enabled"     test -L $R/etc/systemd/system/multi-user.target.wants/casquette-bluetooth.service
    # Webcam mode is never persisted: a reboot is the way back to normal mode.
    ckno "webcam target not enabled"     bash -c "ls $R/etc/systemd/system/*.wants/casquette-webcam.target"
    ck "mode + gadget scripts +x"        test -x $R/usr/local/bin/casquette-mode -a -x $R/usr/local/bin/casquette-usb-gadget
    ck "uvc-gadget installed"            test -x $R/usr/local/bin/uvc-gadget
    ck "bluetoothd no-MIDI drop-in"      grep -q -- '--noplugin=midi' $R/etc/systemd/system/bluetooth.service.d/no-midi.conf
    ck "brcmfmac WPA3 mask"              grep -qx 'options brcmfmac roamoff=1 feature_disable=0x2282000' $R/etc/modprobe.d/rpi-brcmfmac.conf
    ck "brcmfmac mask matches kernel 6.18" bash -c "ls -d $R/lib/modules/6.18.*+rpt-rpi-* >/dev/null && ! ls -d $R/lib/modules/* | grep -qv '/6\.18\.'"
    ck "NTP pinned to cloudflare"        grep -q 'NTP=time.cloudflare.com' $R/etc/systemd/timesyncd.conf.d/casquette.conf
    ck "polkit wifi scan rule"           grep -q 'wifi.scan' $R/etc/polkit-1/rules.d/10-casquette-wifi-scan.rules
    ck "polkit wifi connect rule"        grep -q 'network-control' $R/etc/polkit-1/rules.d/10-casquette-wifi-connect.rules
    ck "sudoers 0440"                    bash -c "stat -c%a $R/etc/sudoers.d/casquette | grep -qx 440"
    ck "sudoers grants poweroff + webcam" bash -c "grep -q '/usr/bin/systemctl poweroff' $R/etc/sudoers.d/casquette && grep -q '/usr/local/bin/casquette-mode webcam' $R/etc/sudoers.d/casquette"
    ck "check script"                    test -x $R/usr/local/bin/casquetteos_check
    ck "casquette pkg in venv"           ls -d $R/home/pollen/grabette/.venv/lib/python*/site-packages/casquette*
    # The fleet tells casquettes apart by this id: one baked in would be shared.
    ckno "no device id baked in"         test -e $R/home/pollen/.cache/casquette/device_id -o -e $R/root/.cache/casquette/device_id
else
    ck "config.txt: i2c3 overlay"        grep -q 'dtoverlay=i2c3,pins_4_5' $B/config.txt
    ck "config.txt: i2c4 overlay"        grep -q 'dtoverlay=i2c4,pins_8_9' $B/config.txt
    ck "config.txt: i2c_arm on"          grep -q '^dtparam=i2c_arm=on' $B/config.txt
    ck "i2c-dev loaded at boot"          grep -qx 'i2c-dev' $R/etc/modules-load.d/i2c-dev.conf
    ck "env defaults to right hand"      bash -c "grep -c ^GRABETTE_HAND= $R/etc/grabette/env | grep -qx 1 && grep -qx GRABETTE_HAND=right $R/etc/grabette/env"
    ck "grabette.service baked"          grep -q 'User=pollen' $R/etc/systemd/system/grabette.service
    ck "grabette.service hand ExecStartPre" grep -q 'ExecStartPre=+/usr/local/bin/hand-from-hostname /etc/grabette/env GRABETTE_HAND' $R/etc/systemd/system/grabette.service
    ck "grabette enabled"                test -L $R/etc/systemd/system/multi-user.target.wants/grabette.service
    ck "grabette-bluetooth enabled"      test -L $R/etc/systemd/system/multi-user.target.wants/grabette-bluetooth.service
    ck "OAK-D udev rule"                 grep -q 'idVendor}=="03e7"' $R/etc/udev/rules.d/80-movidius.rules
    ck "Gemini 305 udev rule"            grep -q 'idVendor}=="2bc5"' $R/etc/udev/rules.d/99-obsensor-libusb.rules
    ck "config.txt: i2s on"              grep -q '^dtparam=i2s=on' $B/config.txt
    ck "config.txt: speaker overlay"     grep -q '^dtoverlay=tlv320aic3104' $B/config.txt
    ck "speaker overlay compiled"        test -s $B/overlays/tlv320aic3104.dtbo
    ck "aic3104-init enabled"            test -L $R/etc/systemd/system/multi-user.target.wants/aic3104-init.service
    ck "aic3104-init.sh installed +x"    test -x $R/usr/local/bin/aic3104-init.sh
    ck "NTP pinned to cloudflare"        grep -q 'NTP=time.cloudflare.com' $R/etc/systemd/timesyncd.conf.d/grabette.conf
    ck "polkit wifi scan rule"           grep -q 'wifi.scan' $R/etc/polkit-1/rules.d/10-grabette-wifi-scan.rules
    ck "polkit wifi connect rule"        grep -q 'network-control' $R/etc/polkit-1/rules.d/10-grabette-wifi-connect.rules
    ck "poweroff sudoers 0440"           bash -c "stat -c%a $R/etc/sudoers.d/grabette-poweroff | grep -qx 440"
    ck "check script"                    test -x $R/usr/local/bin/grabetteos_check
    ck "grabette pkg in venv"            ls -d $R/home/pollen/grabette/.venv/lib/python*/site-packages/grabette*
    ck "depthai in venv"                 ls -d $R/home/pollen/grabette/.venv/lib/python*/site-packages/depthai*
    ckno "URDF meshes not LFS pointers"  grep -rlq 'git-lfs.github.com/spec' $R/home/pollen/grabette/packages/grabette/urdf
fi

# Writable /tmp for the chroot checks (systemd-analyze needs a working dir);
# the image itself stays read-only.
mount -t tmpfs tmpfs "$R/tmp" || echo "warn: no tmpfs on /tmp"

echo "=== runtime checks (qemu chroot, read-only) ==="
PY=/home/pollen/grabette/.venv/bin/python
case "$VARIANT" in
    gripette)  MODS="gripette, gripette.bluetooth, gripette.webui, dbus, gi" ;;
    casquette) MODS="casquette, casquette.bluetooth, casquette.app.main, picamera2, smbus2, dbus, gi" ;;
    *)         MODS="grabette, grabette.bluetooth, pyorbbecsdk, dbus, gi" ;;
esac
# HOME=/tmp (tmpfs): casquette's settings persist a device id under
# ~/.cache at import, which the read-only image refuses.
ck "service entry modules import" \
    chroot $R env PYTHONDONTWRITEBYTECODE=1 HOME=/tmp $PY -c "import ${MODS}"
ck "on-device scripts parse on image python" \
    chroot $R env PYTHONDONTWRITEBYTECODE=1 $PY -c "import ast,glob; [ast.parse(open(f).read(),f) for f in glob.glob('/home/pollen/grabette/packages/${VARIANT}/scripts/*.py')]"
# The effective value, not our file: a later drop-in (raspberrypi-sys-mods'
# 40-rpi-volatile-storage.conf) once silently overrode it.
ck "journald effective Storage=persistent" \
    chroot $R sh -c "systemd-analyze cat-config systemd/journald.conf | grep '^Storage=' | tail -1 | grep -qx Storage=persistent"
ck "systemd-analyze verify units" \
    chroot $R systemd-analyze verify /etc/systemd/system/${VARIANT}.service /etc/systemd/system/${VARIANT}-bluetooth.service
if [ "$VARIANT" = gripette ]; then
    ck "gripette-web + bluetoothd drop-in verify" \
        chroot $R systemd-analyze verify /etc/systemd/system/gripette-web.service bluetooth.service
    ck "webcam-mode units verify" \
        chroot $R systemd-analyze verify /etc/systemd/system/gripette-mode.service \
            /etc/systemd/system/gripette-webcam.target /etc/systemd/system/gripette-usb-gadget.service \
            /etc/systemd/system/gripette-uvc.service /etc/systemd/system/gripette-motor-bridge.service
    # Links against libcamera + its own lib from /usr/local: a missing ldconfig
    # or lib would only show at runtime otherwise.
    ckno "uvc-gadget libs resolve"       chroot $R sh -c "ldd /usr/local/bin/uvc-gadget | grep 'not found'"
fi
if [ "$VARIANT" = casquette ]; then
    ck "bluetoothd drop-in verify"       chroot $R systemd-analyze verify bluetooth.service
    ck "webcam-mode units verify" \
        chroot $R systemd-analyze verify /etc/systemd/system/casquette-webcam.target \
            /etc/systemd/system/casquette-usb-gadget.service /etc/systemd/system/casquette-uvc.service
    ckno "uvc-gadget libs resolve"       chroot $R sh -c "ldd /usr/local/bin/uvc-gadget | grep 'not found'"
fi
if [ "$VARIANT" = grabette ]; then
    ck "aic3104-init unit + script" \
        chroot $R sh -c "systemd-analyze verify /etc/systemd/system/aic3104-init.service && bash -n /usr/local/bin/aic3104-init.sh"
fi

echo "=== hand-from-hostname behavior (via qemu chroot) ==="
# binfmt_misc with the F flag lets us chroot into the aarch64 rootfs.
# The rootfs is mounted ro — put tmpfs over /tmp and /etc/<variant> so the
# script can write without touching the image.
if [ "$VARIANT" = gripette ]; then EF=/etc/gripette/env; VAR=GRIPPER_HAND; else EF=/etc/grabette/env; VAR=GRABETTE_HAND; fi
if [ "$VARIANT" = casquette ]; then
    echo "SKIP: hand-from-hostname (casquette has no hand)"
elif mount -t tmpfs tmpfs "$R/etc/${VARIANT}"; then
    printf '#!/bin/sh\necho %s-left\n' "$VARIANT" > "$R/tmp/hostname"
    chmod +x "$R/tmp/hostname"
    if chroot $R /bin/sh -c "PATH=/tmp:\$PATH /usr/local/bin/hand-from-hostname $EF $VAR" \
        && grep -q "^${VAR}=left$" "$R$EF"; then
        echo "PASS: hand-from-hostname wrote ${VAR}=left in aarch64 chroot"
    else
        echo "FAIL: hand-from-hostname chroot test"; FAIL=1
    fi
    umount "$R/etc/${VARIANT}"
else
    echo "SKIP: tmpfs overlay for hand test"
fi

umount "$R/tmp" 2>/dev/null
umount /mnt/vboot /mnt/vroot
losetup -d "$LOOP"
rm -rf /v/verify
[ "$FAIL" = 0 ] && echo "=== ALL CHECKS PASSED ===" || echo "=== FAILURES PRESENT ==="
exit $FAIL
