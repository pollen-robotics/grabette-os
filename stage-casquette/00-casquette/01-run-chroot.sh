#!/bin/bash

echo "Installing UV tool..."
rm -Rf /opt/uv
mkdir -p /opt/uv
chown -R pollen:pollen /opt/uv
runuser -u pollen -- curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="/opt/uv" sh
echo 'export PATH=$PATH:/opt/uv' >> /home/pollen/.bashrc

echo "Building the casquette venv (make install-rpi equivalent)..."
chown -R pollen:pollen /home/pollen/grabette
cd /home/pollen/grabette
# --system-site-packages so apt's picamera2/numpy satisfy the dependency tree.
# numpy is skipped (unlike casquette's Makefile, like gripette's stage) so
# opencv cannot pull a PyPI numpy into the venv that shadows the one apt's
# picamera2 is built against. No LFS pull: casquette serves no meshes.
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv venv \
    --python /usr/bin/python3 --system-site-packages
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv sync \
    --package casquette --extra rpi --no-install-package numpy

echo "Verifying imports (chroot-safe, touches no hardware)..."
# adafruit_extended_bus is only checked as installed: importing it runs
# blinka's board detection, which raises outside a real Pi (casquette itself
# imports it lazily, when the IMU starts).
runuser -u pollen -- /home/pollen/grabette/.venv/bin/python -c "
import importlib.util, picamera2, numpy, cv2, casquette
assert importlib.util.find_spec('adafruit_extended_bus'), 'adafruit_extended_bus missing'
print('all imports OK')"

echo "Enabling casquette services (make install-systemd equivalent)..."
systemctl enable casquette casquette-bluetooth
