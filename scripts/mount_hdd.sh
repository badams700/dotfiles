#!/usr/bin/env bash
set -e

UUID="c90a3ce9-9bd5-4963-b8f0-f084b339f275"
MOUNTPOINT="/mnt/HDD"

# Clean up the delayed-mount approach if it was set up
sudo systemctl disable delayed-hdd-mount.service 2>/dev/null || true
sudo rm -f /etc/systemd/system/delayed-hdd-mount.service

sudo mkdir -p "$MOUNTPOINT"

# Mount unit: no [Install] section, so it never starts at boot by itself
sudo tee /etc/systemd/system/mnt-HDD.mount >/dev/null <<EOF
[Unit]
Description=HDD ($MOUNTPOINT)

[Mount]
What=/dev/disk/by-uuid/$UUID
Where=$MOUNTPOINT
Type=ext4
Options=defaults,exec,rw,noatime
TimeoutSec=30
EOF

# Automount unit: the lazy trigger that mounts on first access
sudo tee /etc/systemd/system/mnt-HDD.automount >/dev/null <<EOF
[Unit]
Description=Automount HDD ($MOUNTPOINT)

[Automount]
Where=$MOUNTPOINT
TimeoutIdleSec=300

[Install]
WantedBy=local-fs.target
EOF

sudo systemctl daemon-reload
sudo systemctl disable mnt-HDD.mount 2>/dev/null || true
sudo systemctl enable --now mnt-HDD.automount

echo "Done. Check with: systemctl status mnt-HDD.automount"
echo "Then 'ls $MOUNTPOINT' to trigger the mount."
