#!/bin/sh
# Quick CasquetteOS sanity check. For the full hardware diagnostic
# (camera + BMI088 IMU) run:  make -C ~/grabette/packages/casquette check
rc=0
for svc in casquette casquette-bluetooth; do
    state=$(systemctl is-active "$svc" || true)
    echo "$svc: $state"
    [ "$state" = active ] || rc=1
done
echo "--- i2c-1 ---"
ls -l /dev/i2c-1 2>/dev/null || { echo "/dev/i2c-1 missing (i2c-dev not loaded?)"; rc=1; }
echo "--- API ---"
curl -fsS -o /dev/null http://localhost:8001/docs && echo "port 8001 up" || { echo "port 8001 down"; rc=1; }
exit $rc
