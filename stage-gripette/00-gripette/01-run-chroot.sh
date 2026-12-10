#!/bin/bash

echo "Installing UV tool..."
rm -Rf /opt/uv
mkdir -p /opt/uv
chown -R pollen:pollen /opt/uv
runuser -u pollen -- curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="/opt/uv" sh
echo 'export PATH=$PATH:/opt/uv' >> /home/pollen/.bashrc

echo "Building the gripette venv (make install-rpi equivalent)..."
chown -R pollen:pollen /home/pollen/grabette
cd /home/pollen/grabette
# The clone skips LFS, but the dashboard's 3D viewer serves the light viewer
# meshes (/urdf/gripette_<hand>_viewer/): fetch those, both hands (a few MB).
runuser -u pollen -- env HOME=/home/pollen \
    git lfs pull --include="packages/gripette/urdf/*_viewer/**"
# --system-site-packages so apt's picamera2/numpy satisfy the dependency tree
# (PyPI picamera2 would otherwise pull a numpy build); numpy skipped for the
# same reason — mirrors packages/gripette/Makefile install-rpi.
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv venv \
    --python /usr/bin/python3 --system-site-packages
runuser -u pollen -- env HOME=/home/pollen /opt/uv/uv sync \
    --package gripette --extra rpi --no-install-package numpy

echo "Verifying imports (chroot-safe, touches no hardware)..."
runuser -u pollen -- /home/pollen/grabette/.venv/bin/python \
    -c "import picamera2, serial, rustypot, gripette; print('all imports OK')"

echo "Building uvc-gadget (UVC gadget userspace, libcamera source), pinned..."
# Upstream of Raspberry Pi's Pi Zero webcam tutorial. The pin is tied to the
# libcamera ABI apt installs: libcamera >= 0.8 (std::span controls, renamed
# Location enums; RPi trixie ships 0.8.0+rpt20261104) needs 84c10c5 or later,
# while libcamera <= 0.7 needs 9dd8eb8 or earlier. Built and checked on a
# Pi Zero 2W against 0.8.0. A libcamera bump breaking this build lands here.
# werror off: upstream builds with -Werror and trips on -Winvalid-offsetof.
UVC_GADGET_COMMIT=84c10c5ec828c70fabb40fd24f6699fe5c1037f1
rm -rf /tmp/uvc-gadget
git clone https://gitlab.freedesktop.org/camera/uvc-gadget.git /tmp/uvc-gadget
git -C /tmp/uvc-gadget checkout "${UVC_GADGET_COMMIT}"
# Local patch (measured on a Pi Zero 2W, see the patch comments):
# - pass the committed frame interval to the gadget driver (VIDIOC_S_PARM):
#   without it the kernel paces every frame at its 15 fps default, capping
#   MJPEG at ~16 fps (30 fps with the patch);
# - UVC_SENSOR_SIZE / UVC_JPEG_QUALITY env overrides (gripette-uvc.service
#   sets them to match the network server's image);
# - full-range JFIF colour space for the MJPEG path.
git -C /tmp/uvc-gadget apply /tmp/uvc-gadget-gripette.patch
rm /tmp/uvc-gadget-gripette.patch
meson setup /tmp/uvc-gadget/build /tmp/uvc-gadget -Dwerror=false
ninja -C /tmp/uvc-gadget/build
meson install -C /tmp/uvc-gadget/build   # -> /usr/local/bin/uvc-gadget + its lib
ldconfig
rm -rf /tmp/uvc-gadget

echo "Enabling gripette services (dashboard included, as make install-systemd)..."
# gripette-mode starts gripette.service (server, default) or
# gripette-webcam.target per GRIPETTE_MODE; gripette.service itself is NOT
# enabled, or both modes would race for the camera at boot.
systemctl enable gripette-mode gripette-bluetooth gripette-web
