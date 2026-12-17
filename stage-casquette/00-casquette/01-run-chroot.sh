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
# --system-site-packages so apt's picamera2/numpy satisfy the dependency tree
# (PyPI picamera2 would otherwise pull a numpy build); numpy skipped for the
# same reason — mirrors packages/casquette/Makefile install-rpi.
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv venv \
    --python /usr/bin/python3 --system-site-packages
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv sync \
    --package casquette --extra rpi --no-install-package numpy

echo "Verifying imports (chroot-safe, touches no hardware)..."
# Only the package itself: casquette.config persists a random device id in
# ~/.cache at import, which would bake ONE id into every flashed casquette
# (the fleet tells devices apart by it).
# adafruit_extended_bus is only checked as installed: importing it runs
# Blinka's board detection, which fails off a real Pi (CI runner, chroot).
# casquette imports it lazily, at IMU connect.
runuser -u pollen -- /home/pollen/grabette/.venv/bin/python \
    -c "import importlib.util as u, picamera2, numpy, smbus2, casquette; assert u.find_spec('adafruit_extended_bus'); print('all imports OK')"

echo "Building uvc-gadget (UVC gadget userspace, libcamera source), pinned..."
# Same build as GripetteOS (see stage-gripette/00-gripette/01-run-chroot.sh)
# and packages/casquette/Makefile install-webcam: the pin needs libcamera
# >= 0.8 (RPi trixie ships 0.8.0+rpt20261104), and the build fails here, not
# at runtime, if apt ever serves an older one.
# werror off: upstream builds with -Werror and trips on -Winvalid-offsetof.
pkg-config --atleast-version=0.8 libcamera \
    || { echo "libcamera $(pkg-config --modversion libcamera) < 0.8"; exit 1; }
UVC_GADGET_COMMIT=84c10c5ec828c70fabb40fd24f6699fe5c1037f1
rm -rf /tmp/uvc-gadget
git clone https://gitlab.freedesktop.org/camera/uvc-gadget.git /tmp/uvc-gadget
git -C /tmp/uvc-gadget checkout "${UVC_GADGET_COMMIT}"
# Local patch: 30 fps frame pacing (VIDIOC_S_PARM), UVC_SENSOR_SIZE /
# UVC_JPEG_QUALITY env overrides (casquette-uvc.service: full-sensor mode),
# full-range JFIF colour for MJPEG.
git -C /tmp/uvc-gadget apply /tmp/uvc-gadget-casquette.patch
rm /tmp/uvc-gadget-casquette.patch
meson setup /tmp/uvc-gadget/build /tmp/uvc-gadget -Dwerror=false
ninja -C /tmp/uvc-gadget/build
meson install -C /tmp/uvc-gadget/build   # -> /usr/local/bin/uvc-gadget + its lib
ldconfig
rm -rf /tmp/uvc-gadget

echo "Enabling casquette services (make install-systemd equivalent)..."
# casquette-webcam.target is NOT enabled: webcam mode is never persisted, so
# every boot comes up as a normal casquette (the way back from webcam mode).
systemctl enable casquette casquette-bluetooth
