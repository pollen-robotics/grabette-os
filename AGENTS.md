# Grabette OS (agent notes)

pi-gen fork building the **three** flashable Raspberry Pi OS images of the Grabette
project. Replaces the manual `make install-rpi` / `make install-systemd` bring-up
documented in `packages/{grabette,gripette,casquette}` of the monorepo.

Keep this file up to date.

| Variant | Device | Image | Services enabled |
|---|---|---|---|
| `config.grabette` | grabette, Pi 4 | `grabetteos` (~1.6 GB) | `grabette`, `grabette-bluetooth` |
| `config.gripette` | gripette, Pi Zero 2W | `gripetteos` (~1.3 GB) | `gripette`, `gripette-bluetooth`, `gripette-web` (dashboard, port 8000) |
| `config.casquette` | casquette, Pi Zero 2W | `casquetteos` | `casquette` (dashboard, port 8000), `casquette-bluetooth` |

## Build & test

No credentials needed — `pollen-robotics/grabette` is public.

```bash
GRABETTE_REF=develop ./build-docker.sh -c config.gripette   # or config.grabette
sudo -E GRABETTE_REF=develop ./build.sh -c config.grabette  # native, needs qemu binfmt
```

`GRABETTE_REF` = monorepo branch/tag to bake (default `develop`). `OS_VERSION` =
stamp in `/home/pollen/VERSION.txt` (default `dev`; CI passes the git tag).
Output in `deploy/`. Budget hours: the pi-gen stages take ~25 min, `export-image`
is the long pole.

`sh tests/test-hostname-suffix.sh` covers `common/files/hostname-suffix` on the
host in a second (temp ROOT, fake serial, fake `hostname` on PATH) — no image
build needed. `sh tests/test-gripette-mode.sh` does the same for
`stage-gripette/.../gripette-mode` (temp ROOT, fake `systemctl`).

Verify a built image without flashing (loop-mounts it, plus qemu-chroot runtime
checks — service module imports, script parsing, `systemd-analyze verify`,
`hand-from-hostname` behavior):

```bash
docker run --rm --privileged -v $PWD:/v pi-gen \
  bash /v/verify-image.sh image_<date>-<variant>os.zip <variant>
```

Both variants passed all checks as of 2026-08-26; grabette again (with the speaker
and Gemini 305 checks) on 2026-10-08. **Nothing hardware-dependent is
covered** — camera, motor bus, OAK-D, I2C encoders, BLE provisioning need a real
device (`gripetteos_check` / `grabetteos_check` on the device, then the monorepo's
`make check` / `scripts/check_hardware.py`).

## How the images share one tree

`config` (shared: user, SSH, WPA country) is sourced first, then the `-c` file
sets `IMG_NAME`, `TARGET_HOSTNAME` and `STAGE_LIST`, which ends in the device
stage. Each device stage owns an `EXPORT_IMAGE`, so **only the selected variant
exports an image** (upstream's `stage2/EXPORT_IMAGE` was deleted).

```
common/common-setup.sh          sourced by every stage: monorepo clone, hardened
                                cmdline, journald, BLE-only, hand script,
                                hostname-suffix, VERSION.txt
stage-<variant>/00-<variant>/   00-packages, 00-run.sh (host side), 01-run-chroot.sh
                                (uv venv + import check + enable), files/
```

Shared logic belongs in `common/`; anything a variant does alone belongs in its
stage. Set `OS_NAME` **before** sourcing `common-setup.sh`.

## Invariants (breaking these fails silently or on-device, not at build time)

- **User is `pollen`, checkout at `/home/pollen/grabette`, venv at its root.** Baked
  units hardcode these. `DISABLE_FIRST_BOOT_USER_RENAME=1`; the README tells users
  not to change the username in Imager.
- **HAND comes from the hostname** (`<device>-left|right`), derived on first service
  start by `ExecStartPre=+/usr/local/bin/hand-from-hostname <env-file> <VAR>`.
  It is **append-only** to `/etc/<device>/env` and guarded by a `grep`, because
  per-device lines land in the same file later (gripette's
  `calibrate_zero_local.py` motor offsets, grabette's `GRABETTE_*_SIGN`
  overrides). Never rewrite that file from a build or boot script. grabette's
  angle calibration lives elsewhere, in `~pollen/.grabette/angle_calibration.json`.
  **Exception: both images bake a right hand** into their initial env
  (`GRABETTE_HAND=right` 2026-10-12, `GRIPPER_HAND=right` 2026-11-19; decided:
  no left/right selection in the UI yet), so the hand script is a no-op there
  and the services start on first boot. That gives up fail-closed: a left
  device runs as right until its line is changed.
- **`files/*.service` are copies** of `packages/*/systemd/*.service` with `User=`,
  paths and the `ExecStartPre` hook changed. When the monorepo units change, port
  it here by hand. Same for the Makefile-derived bits (udev rule, polkit rules,
  sudoers, timesyncd, the Orbbec udev rule the Makefile writes inline) —
  `config.txt` and `timesyncd-grabette.conf` are byte-identical copies of the
  monorepo files; keep them that way (`config.txt` once drifted and silently
  left the HAT speaker disabled). Files that need no adaptation are **not**
  copied but installed from the baked checkout in `01-run-chroot.sh` (speaker
  overlay, `aic3104-init.sh`/`.service`), so they cannot drift.
- **Every `make install-*` target must have an equivalent in the stage.**
  Nothing here runs `make`; a target added in the monorepo is silently missing
  from the image until ported. grabette covers install-rpi (incl.
  install-orbbec-sdk), install-udev (both cameras), install-ntp, install-netdev,
  install-poweroff, install-audio (minus `/etc/asound.conf`, written only once
  the card exists), install-systemd. gripette: install-rpi, enable-uart,
  harden-rpi, ensure-ble-only (incl. the bluetoothd no-MIDI drop-in; its
  WirePlumber half has nothing to act on in Lite), install-systemd, install-web.
  casquette: install-rpi, enable-i2c, ensure-ble-only (+ no-MIDI drop-in),
  install-systemd, install-poweroff, install-webcam (uvc-gadget build, units,
  sudoers, dwc2), plus grabette's NTP and polkit rules (casquette has no
  install-ntp/install-netdev yet, but records in sync and runs nmcli as pollen).
  Its webcam files (`casquette-mode`, `casquette-usb-gadget`, the three units,
  `uvc-gadget-casquette.patch`) are byte copies of the monorepo's: diff them.
- **casquette: never bake a device id.** Importing `casquette.config` writes a
  random `~/.cache/casquette/device_id`, the fleet's device identity: the
  build imports only the bare package; `verify-image.sh` checks none is baked.
- **gripette and casquette hide WPA3 from brcmfmac** (`/etc/modprobe.d/rpi-brcmfmac.conf`,
  image-only, no Makefile twin). The Zero 2W cannot finish SAE, so WPA2/WPA3
  transition networks time out ([raspberrypi/linux#7634](https://github.com/raspberrypi/linux/issues/7634)).
  The mask is kernel-specific: `verify-image.sh` fails if the kernel leaves 6.18.
- **Hostnames carry a per-device suffix.** `hostname-suffix` appends the low
  digits of the Pi serial to the baked name on first boot (`grabette-1f9a2b`) so
  units of one variant don't collide on a network — including hand-less variants
  like casquette. It acts only while the hostname has no hyphen, so it can never
  append twice or overwrite a name someone chose. `hand-from-hostname` globs
  `*left*`/`*right*`, which hex can never spell, so the suffix is invisible to it.
- A stage script **without the exec bit is silently skipped** by pi-gen. `chmod +x`
  every new `*-run.sh`. `on_chroot` heredocs need `<<-` with real tab indentation.

## Gotchas already paid for

- `STAGE_LIST` uses `${BASE_DIR:-.}` — `build-docker.sh` sources the config before
  `BASE_DIR` exists, and `set -u` kills the build otherwise.
- New env vars consumed by a stage must be added to `build-docker.sh`'s `docker run
  -e` list, or Docker builds silently see them empty.
- `dtparam=i2c_arm=on` / the i2c3,i2c4 overlays only create kernel buses; the
  `/dev/i2c-N` nodes need `i2c-dev` (`/etc/modules-load.d/i2c-dev.conf`, what
  raspi-config adds on a manual bring-up). Every image before 2026-10-08 lacked
  it — `verify-image.sh` never boots a kernel, so only `grabetteos_check` on a
  device catches this class of bug.
- journald drop-ins in `/etc` and `/usr/lib` merge **by filename**:
  raspberrypi-sys-mods ships `40-rpi-volatile-storage.conf` (`Storage=volatile`),
  so ours is `90-journald-persistent.conf`. Before 2026-10-12 it was `10-…` and
  lost — no image kept logs across reboots. `verify-image.sh` now checks the
  effective value (`systemd-analyze cat-config`), not just our file.
- `build-docker.sh` on an x86 host looks up `qemu-aarch64` by that exact name;
  Ubuntu's `qemu-user-static` only ships `qemu-aarch64-static` (its binfmt
  handler, flags `F`, is what actually matters). A symlink named `qemu-aarch64`
  early on `PATH` satisfies the check.
- In the container: no `unzip` (use `bsdtar`), and `/dev` is a tmpfs so loop
  partition nodes must be `mknod`'d from `/sys/class/block` — `verify-image.sh`
  does both. `systemd-analyze verify` needs a writable `/tmp` (tmpfs over the
  read-only mount).
- Benign build-log noise: `update-alternatives: error: no alternatives for mkvinfo`
  and dbus `system_bus_socket` failures. Both are chroot artifacts, not failures.
- The clone uses `GIT_LFS_SKIP_SMUDGE=1`, then each stage `git lfs pull`s only
  what its dashboard's 3D viewer serves: grabette `packages/grabette/urdf/**`
  (~70 MB), gripette `packages/gripette/urdf/*_viewer/**` (a few MB). A pointer
  file renders nothing while still returning 200. The rest (CAD, PDFs, the
  full gripette URDF) stays out.

## Relationship to upstream pi-gen

Fork of [`RPi-Distro/pi-gen`](https://github.com/RPi-Distro/pi-gen), `arm64`
branch (synced to `ca8aeed`, 2026-06-16). Everything outside `common/`,
`stage-grabette/`, `stage-gripette/` and the `config*` files is stock upstream —
including `stage0`, `stage1/00-boot-files/*` and `stage2/01-sys-tweaks/*`, so
the kernel tracks whatever the Raspberry Pi archive ships (there is **no**
kernel pin; one existed for a BLE-advertising regression in 6.18.34 and was
removed once that was fixed upstream).

Three deliberate divergences, all load-bearing — do not "fix" them by syncing:

| File | Divergence | Why |
|---|---|---|
| `depends`, `scripts/dependencies_check` | `qemu-user-static` instead of upstream's `qemu-user-binfmt` | matches what the CI apt step installs; reverting makes `dependencies_check` fail on the missing `qemu-arm` binary |
| `.gitignore` | un-ignores `config`, `SKIP`, `SKIP_IMAGES` | this repo commits `config*` and the `stage3-5/SKIP` markers |
| `stage2/EXPORT_IMAGE`, `.gitlab-ci.yml` | deleted | export moved into the device stages (one image per variant); GitLab CI unused |

To re-sync: clone upstream `arm64`, `diff -rq` against this tree, and reconcile
only files outside the list above.

## Open items

- Repo is **not pushed**. `origin` is preset to `git@github.com:pollen-robotics/grabette-os.git`;
  create it and push `develop`. CI (matrix over both variants, release on `v*` tags)
  then works with no secrets.
- Image sizes are untuned; grabette's venv (depthai, opencv, rerun, gradio) dominates.

## Conventions

Bare repo + worktrees (`grabette-os.git` + `grabette-os_<branch>`), like the rest of
the workspace. Commits carry `Assisted-by: Claude:<model-id>` when AI-assisted, and
no `Co-Authored-By:` (workspace convention).
