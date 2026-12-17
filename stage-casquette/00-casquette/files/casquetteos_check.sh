#!/bin/sh
# Quick CasquetteOS sanity check. For the full hardware diagnostic (camera
# capture + IMU) run:  make -C ~/grabette/packages/casquette check
rc=0
mode=$(casquette-mode)
echo "mode: $mode"
if [ "$mode" = webcam ]; then
    mode_units="casquette-usb-gadget casquette-uvc"
else
    mode_units="casquette"
fi
for svc in $mode_units casquette-bluetooth; do
    state=$(systemctl is-active "$svc" || true)
    echo "$svc: $state"
    [ "$state" = active ] || rc=1
done
echo "--- /etc/casquette/env ---"
cat /etc/casquette/env 2>/dev/null || { echo "missing"; rc=1; }
echo "--- I2C bus 1 (IMU, PiSugar) ---"
ls -l /dev/i2c-1 2>/dev/null || { echo "/dev/i2c-1 missing (i2c_arm / i2c-dev?)"; rc=1; }
exit $rc
