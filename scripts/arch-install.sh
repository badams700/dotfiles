#!/usr/bin/env bash
#
# arch-install.sh
#
# Run from the Arch Linux live ISO, as root, in UEFI mode:
#     bash arch-install.sh
#
# What it sets up:
#   - GPT: 2 GiB ESP mounted at /boot + one ext4 root partition (the rest of the disk, / and /home together)
#   - systemd-boot booting a unified kernel image (UKI), built by mkinitcpio
#   - zram swap, NetworkManager, NTP (systemd-timesyncd), Bluetooth, PipeWire, UFW (deny incoming)
#   - NVIDIA open driver (nvidia-open); the AMD open-source stack if only an AMD GPU is found;
#     or just Mesa (GPU=none, also the automatic fallback in a virtual machine)
#   - Umbriel compositor (AUR), Noctalia shell, noctalia-greeter via greetd
#
# THIS ERASES THE WHOLE TARGET DISK.
#
# Optional environment variables (the script asks for anything that is not set):
#   DISK=/dev/nvme0n1  TARGET_HOST=archbox  NEW_USER=alex  TIMEZONE=Europe/Berlin
#   LOCALE=en_US.UTF-8  KEYMAP=us  AUTO_TZ=y|n  GPU=auto|nvidia|amd|none
#   ESP_SIZE=2G  MIRROR_COUNTRY="Germany"

set -Eeuo pipefail

LOG=/root/arch-install.log

die()  { printf '\n\e[1;31mERROR:\e[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\n\e[1;34m==>\e[0m \e[1m%s\e[0m\n' "$*"; }
warn() { printf '\e[1;33mWARNING:\e[0m %s\n' "$*" >&2; }
# shellcheck disable=SC2154
trap 'rc=$?; die "Failed at line $LINENO (exit code $rc). Log: $LOG"' ERR

# --------------------------------------------------------------------------
# Pre-flight checks
# --------------------------------------------------------------------------
[[ $EUID -eq 0 ]] || die "Run this as root (the live ISO user is already root)."
[[ -r /sys/firmware/efi/fw_platform_size ]] || die "Not booted in UEFI mode. This script only supports UEFI."

for cmd in sgdisk pacstrap genfstab arch-chroot mkfs.ext4 mkfs.fat lsblk blkid wipefs partprobe lspci; do
  command -v "$cmd" >/dev/null || die "Required command not found: $cmd"
done

if ! ping -c 1 -W 3 archlinux.org >/dev/null 2>&1; then
  die "No network. For Wi-Fi run 'iwctl', then: station wlan0 connect \"SSID\". Then re-run this script."
fi

# --------------------------------------------------------------------------
# Configuration (prompts for anything not provided via environment)
# --------------------------------------------------------------------------
ask() { # ask VAR "Prompt" [default]
  local var=$1 prompt=$2 def=${3:-} reply
  [[ -n ${!var:-} ]] && return 0
  read -rp "$prompt${def:+ [$def]}: " reply
  printf -v "$var" '%s' "${reply:-$def}"
}

ask_password() { # ask_password VAR "label"
  local var=$1 label=$2 p1 p2
  while true; do
    read -rsp "Password for $label: " p1; echo
    read -rsp "Repeat password for $label: " p2; echo
    if [[ -n $p1 && $p1 == "$p2" ]]; then break; fi
    echo "Empty or not matching. Try again."
  done
  printf -v "$var" '%s' "$p1"
}

ESP_SIZE=${ESP_SIZE:-2G}
GPU=${GPU:-auto}
MIRROR_COUNTRY=${MIRROR_COUNTRY:-}
DISK=${DISK:-}
TARGET_HOST=${TARGET_HOST:-}
NEW_USER=${NEW_USER:-}
TIMEZONE=${TIMEZONE:-}
LOCALE=${LOCALE:-}
KEYMAP=${KEYMAP:-}
AUTO_TZ=${AUTO_TZ:-}

echo "Available disks:"
lsblk -dpno NAME,SIZE,MODEL -e 7,11
echo
ask DISK "Install to which disk (everything on it will be erased)" ""
[[ -b $DISK ]] || die "$DISK is not a block device."
[[ $(lsblk -dno TYPE "$DISK") == disk ]] || die "$DISK is not a whole disk."

if live_src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null) && [[ -n $live_src ]]; then
  live_parent=$(lsblk -no PKNAME "$live_src" 2>/dev/null | head -n1 || true)
  [[ -n $live_parent && "/dev/$live_parent" == "$DISK" ]] && die "$DISK is the disk you booted the installer from."
fi

ask TARGET_HOST "Hostname" "archlinux"
ask NEW_USER "Username" ""
ask TIMEZONE "Time zone (Region/City)" "UTC"
ask LOCALE "Locale" "en_US.UTF-8"
ask KEYMAP "Console keymap" "us"
ask AUTO_TZ "Auto-set the time zone from your IP address on each network connection? (y/n)" "n"

[[ $NEW_USER =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Invalid username: '$NEW_USER'."
[[ $TARGET_HOST =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "Invalid hostname: '$TARGET_HOST'."
[[ -f /usr/share/zoneinfo/$TIMEZONE ]] || die "Unknown time zone: $TIMEZONE"
grep -Eq "^#?${LOCALE//./\\.} " /etc/locale.gen || die "Locale not found in /etc/locale.gen: $LOCALE"

ROOT_PW="" USER_PW=""
ask_password ROOT_PW "root"
ask_password USER_PW "$NEW_USER"

# CPU microcode
case $(grep -m1 vendor_id /proc/cpuinfo) in
  *AuthenticAMD*) UCODE=amd-ucode ;;
  *GenuineIntel*) UCODE=intel-ucode ;;
  *)              UCODE="" ;;
esac

# GPU detection
GPU_LINES=$(lspci -nn | grep -Ei 'vga|3d|display' || true)
HAS_NVIDIA=n; HAS_AMD=n
grep -qi 'nvidia' <<<"$GPU_LINES" && HAS_NVIDIA=y
grep -Eqi 'amd|ati|radeon' <<<"$GPU_LINES" && HAS_AMD=y
if [[ $GPU == auto ]]; then
  if   [[ $HAS_NVIDIA == y ]]; then GPU=nvidia
  elif [[ $HAS_AMD == y ]];    then GPU=amd
  else
    warn "No NVIDIA or AMD GPU detected (virtual machine or Intel graphics?). Installing Mesa only (GPU=none)."
    GPU=none
  fi
fi
[[ $GPU == nvidia || $GPU == amd || $GPU == none ]] || die "GPU must be auto, nvidia, amd or none."
if [[ $GPU == nvidia && $HAS_NVIDIA == n ]]; then
  warn "GPU=nvidia was requested but no NVIDIA GPU was detected."
fi

# Partition names (nvme0n1p1, mmcblk0p1 vs sda1)
if [[ $DISK == *[0-9] ]]; then SEP=p; else SEP=""; fi
P1=${DISK}${SEP}1
P2=${DISK}${SEP}2

echo
echo "-------------------------------------------------------------"
echo " Disk:        $DISK   (ESP: $P1 $ESP_SIZE at /boot, root: $P2 ext4)"
echo " Host / user: $TARGET_HOST / $NEW_USER"
echo " Time zone:   $TIMEZONE   Locale: $LOCALE   Keymap: $KEYMAP"
echo " Microcode:   ${UCODE:-none}   GPU driver: $GPU"
echo " Auto time zone from IP: $AUTO_TZ"
echo "-------------------------------------------------------------"
read -rp "Type ERASE to wipe $DISK and continue: " confirm
[[ $confirm == ERASE ]] || die "Aborted. Nothing was changed."

exec > >(tee -a "$LOG") 2>&1

# --------------------------------------------------------------------------
# Disk: partition, format, mount
# --------------------------------------------------------------------------
info "Preparing the live environment"
loadkeys "$KEYMAP" || warn "Could not load keymap $KEYMAP"
timedatectl set-ntp true
umount -R /mnt 2>/dev/null || true
if [[ -n $(lsblk -nr -o MOUNTPOINTS "$DISK" | tr -d '[:space:]') ]]; then
  die "Something on $DISK is still mounted. Unmount it and re-run."
fi

if [[ -n $MIRROR_COUNTRY ]] && command -v reflector >/dev/null; then
  info "Ranking mirrors for: $MIRROR_COUNTRY"
  reflector --country "$MIRROR_COUNTRY" --latest 10 --sort rate --save /etc/pacman.d/mirrorlist
fi

info "Partitioning $DISK"
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk -n1:0:+"$ESP_SIZE" -t1:ef00 -c1:ESP  "$DISK"
sgdisk -n2:0:0            -t2:8304 -c2:root "$DISK"
partprobe "$DISK"
udevadm settle
sleep 1

info "Formatting"
mkfs.fat -F32 -n ESP "$P1"
mkfs.ext4 -F -L arch "$P2"

info "Mounting (root first, then the ESP at /boot with restrictive permissions)"
mount "$P2" /mnt
mkdir /mnt/boot
mount -o fmask=0077,dmask=0077 "$P1" /mnt/boot
findmnt -R /mnt

# --------------------------------------------------------------------------
# Base system
# --------------------------------------------------------------------------
BASE_PKGS=(base linux linux-firmware networkmanager sudo nano man-db)
[[ -n $UCODE ]] && BASE_PKGS+=("$UCODE")

SYS_PKGS=(
  zram-generator
  bluez bluez-utils
  pipewire pipewire-pulse pipewire-alsa wireplumber alsa-utils sof-firmware
  ufw
  base-devel git
  mesa vulkan-tools
  greetd polkit xdg-desktop-portal
  foot noto-fonts noto-fonts-emoji ttf-jetbrains-mono nautilus firefox
)

if [[ $GPU == nvidia ]]; then
  GPU_PKGS=(nvidia-open nvidia-utils)
  [[ $HAS_AMD == y ]] && GPU_PKGS+=(vulkan-radeon libva-mesa-driver)
elif [[ $GPU == amd ]]; then
  GPU_PKGS=(vulkan-radeon libva-mesa-driver)
else
  GPU_PKGS=()   # Mesa alone is enough for a VM; the kernel's virtio/vmware/bochs drivers do the rest
fi

info "Installing the base system (this takes a while)"
pacstrap -K /mnt "${BASE_PKGS[@]}" "${SYS_PKGS[@]}" "${GPU_PKGS[@]}"

info "Generating fstab"
genfstab -U /mnt >> /mnt/etc/fstab
grep -qE '/boot[[:space:]]+vfat.*fmask=0077,dmask=0077' /mnt/etc/fstab \
  || die "The /boot line in fstab does not have fmask=0077,dmask=0077. Check /mnt/etc/fstab."
cat /mnt/etc/fstab

# --------------------------------------------------------------------------
# System configuration inside the chroot
# --------------------------------------------------------------------------
info "Writing the chroot configuration script"
cat > /mnt/root/chroot-setup.sh <<'CHROOT'
#!/usr/bin/env bash
set -Eeuo pipefail
warn() { printf '\e[1;33mWARNING:\e[0m %s\n' "$*" >&2; }
step() { printf '\n\e[1;34m  ->\e[0m %s\n' "$*"; }
trap 'rm -f /etc/sudoers.d/99-installer' EXIT

# Expected environment: ROOT_DEV TIMEZONE LOCALE KEYMAP TARGET_HOST NEW_USER GPU AUTO_TZ

step "Time zone, clock, locale, hostname"
ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
hwclock --systohc || warn "hwclock failed (fine in a virtual machine)"
sed -i "s/^#\(${LOCALE//./\\.} \)/\1/" /etc/locale.gen
locale-gen
echo "LANG=$LOCALE"    > /etc/locale.conf
echo "KEYMAP=$KEYMAP"  > /etc/vconsole.conf
echo "$TARGET_HOST"    > /etc/hostname

step "User and sudo"
useradd -m -G wheel -s /bin/bash "$NEW_USER"
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel

step "zram swap"
cat > /etc/systemd/zram-generator.conf <<'ZRAM'
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
swap-priority = 100
ZRAM

step "Firewall defaults (deny incoming, allow outgoing; enabled at boot)"
sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
grep -E '^DEFAULT_(INPUT|OUTPUT)_POLICY' /etc/default/ufw || true

step "mkinitcpio hooks"
if [[ $GPU == nvidia ]]; then
  MODS="nvidia nvidia_modeset nvidia_uvm nvidia_drm"
  # No 'kms' hook, so nouveau is not pulled into the initramfs
  HOOKS="base systemd autodetect microcode modconf keyboard sd-vconsole block filesystems fsck"
else
  MODS=""
  HOOKS="base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck"
fi
sed -i "s/^MODULES=.*/MODULES=(${MODS})/" /etc/mkinitcpio.conf
sed -i "s/^HOOKS=.*/HOOKS=(${HOOKS})/" /etc/mkinitcpio.conf
grep -E '^(MODULES|HOOKS)=' /etc/mkinitcpio.conf

step "UKI preset and kernel command line"
echo "root=UUID=$(blkid -s UUID -o value "$ROOT_DEV") rw quiet" > /etc/kernel/cmdline
cat /etc/kernel/cmdline
cat > /etc/mkinitcpio.d/linux.preset <<'PRESET'
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux"

PRESETS=('default' 'fallback')

default_uki="/boot/EFI/Linux/arch-linux.efi"

fallback_uki="/boot/EFI/Linux/arch-linux-fallback.efi"
fallback_options="-S autodetect"
PRESET

if [[ $GPU == nvidia ]]; then
  step "NVIDIA: pacman hook to rebuild the UKIs when the driver updates"
  mkdir -p /etc/pacman.d/hooks
  cat > /etc/pacman.d/hooks/nvidia.hook <<'HOOK'
[Trigger]
Operation=Install
Operation=Upgrade
Operation=Remove
Type=Package
Target=nvidia-open
Target=linux

[Action]
Description=Updating NVIDIA module in initcpio
Depends=mkinitcpio
When=PostTransaction
NeedsTargets
Exec=/bin/sh -c 'while read -r trg; do case $trg in linux*) exit 0; esac; done; /usr/bin/mkinitcpio -P'
HOOK
fi

step "Building the UKIs"
mkdir -p /boot/EFI/Linux
mkinitcpio -P
rm -f /boot/initramfs-linux*.img
ls -lh /boot/EFI/Linux

step "Installing systemd-boot"
bootctl install
cat > /boot/loader/loader.conf <<'LOADER'
default arch-linux.efi
timeout 3
console-mode max
editor no
LOADER

step "Enabling services"
systemctl enable NetworkManager systemd-timesyncd bluetooth ufw systemd-boot-update
if [[ $GPU == nvidia ]]; then
  systemctl enable nvidia-suspend.service nvidia-resume.service || warn "Could not enable the NVIDIA suspend services"
fi

if [[ $AUTO_TZ == [yY]* ]]; then
  step "Automatic time zone (NetworkManager dispatcher script)"
  cat > /etc/NetworkManager/dispatcher.d/09-timezone <<'TZ'
#!/bin/sh
[ "$2" = "up" ] || exit 0
tz=$(curl -fsS --max-time 10 https://ipapi.co/timezone) || exit 0
case "$tz" in
  *[!A-Za-z0-9_/+-]*|"") exit 0 ;;
esac
[ -f "/usr/share/zoneinfo/$tz" ] && timedatectl set-timezone "$tz"
exit 0
TZ
  chown root:root /etc/NetworkManager/dispatcher.d/09-timezone
  chmod 755 /etc/NetworkManager/dispatcher.d/09-timezone
fi

# ---------------- Desktop: Noctalia, Umbriel, greeter ----------------
step "Noctalia and noctalia-greeter (official repositories)"
for p in noctalia noctalia-greeter; do
  pacman -S --noconfirm --needed "$p" || warn "$p was not found in the repositories"
done

step "AUR helper (yay) and Umbriel"
echo "$NEW_USER ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-installer
chmod 440 /etc/sudoers.d/99-installer

AUR_OK=y
runuser -l "$NEW_USER" -c '
  set -e
  cd ~
  rm -rf yay-bin
  git clone --depth 1 https://aur.archlinux.org/yay-bin.git
  cd yay-bin
  makepkg -si --noconfirm
  cd ~ && rm -rf yay-bin
' || { warn "Could not install yay. Install Umbriel after the first boot (see the notes at the end)."; AUR_OK=n; }

YAY_FLAGS="--noconfirm --needed --answerclean None --answerdiff None --answeredit None"
if [[ $AUR_OK == y ]]; then
  runuser -l "$NEW_USER" -c "yay -S $YAY_FLAGS umbriel-git" \
    || warn "Building umbriel-git failed. Retry after the first boot: yay -S umbriel-git"
  if ! command -v noctalia-greeter-session >/dev/null; then
    runuser -l "$NEW_USER" -c "yay -S $YAY_FLAGS noctalia-greeter-git" \
      || warn "Could not install the Noctalia greeter."
  fi
fi
rm -f /etc/sudoers.d/99-installer

step "greetd with noctalia-greeter"
GREETER=$(command -v noctalia-greeter-session || true)
if [[ -n $GREETER ]]; then
  cat > /etc/greetd/config.toml <<GREETD
[terminal]
vt = 1

[default_session]
command = "$GREETER"
user = "greeter"
GREETD
  # Make sure greetd starts after NetworkManager so the shell sees the network
  mkdir -p /etc/systemd/system/greetd.service.d
  cat > /etc/systemd/system/greetd.service.d/10-network.conf <<'DROPIN'
[Unit]
Wants=NetworkManager.service
After=NetworkManager.service
DROPIN
  [[ -d /var/lib/noctalia-greeter ]] || systemd-tmpfiles --create || true
  if compgen -G '/usr/share/wayland-sessions/*umbriel*' >/dev/null; then
    systemctl enable greetd.service
    echo "greetd enabled."
  else
    warn "No Umbriel session found in /usr/share/wayland-sessions/. greetd was NOT enabled, so you will get a TTY login."
    warn "After installing Umbriel, run: sudo systemctl enable greetd.service"
  fi
else
  warn "noctalia-greeter-session not found; greetd was not configured."
fi

step "Chroot setup finished"
CHROOT
chmod 700 /mnt/root/chroot-setup.sh

info "Configuring the system inside the chroot"
arch-chroot /mnt env \
  ROOT_DEV="$P2" TIMEZONE="$TIMEZONE" LOCALE="$LOCALE" KEYMAP="$KEYMAP" \
  TARGET_HOST="$TARGET_HOST" NEW_USER="$NEW_USER" GPU="$GPU" AUTO_TZ="$AUTO_TZ" \
  bash /root/chroot-setup.sh

info "Setting passwords"
printf 'root:%s\n%s:%s\n' "$ROOT_PW" "$NEW_USER" "$USER_PW" | arch-chroot /mnt chpasswd
unset ROOT_PW USER_PW

# --------------------------------------------------------------------------
# Wrap up
# --------------------------------------------------------------------------
info "Cleaning up"
rm -f /mnt/root/chroot-setup.sh
cp "$LOG" /mnt/root/arch-install.log 2>/dev/null || true
sync
umount -R /mnt

cat <<EOF

=====================================================================
 Installation finished. Remove the USB stick and run: reboot
=====================================================================
After the first boot, check:
  bootctl status; findmnt /boot /; swapon --show; timedatectl
  sudo ufw status verbose        (should be active, deny incoming)
  systemctl --failed
EOF

case $GPU in
  nvidia) echo "  nvidia-smi; cat /sys/module/nvidia_drm/parameters/modeset   (should print Y)" ;;
  amd)    echo "  lspci -k | grep -A3 -Ei 'vga|3d'   (Kernel driver in use: amdgpu)" ;;
  *)      echo "  lspci -k | grep -A3 -Ei 'vga|3d'   (a driver such as virtio-gpu, vmwgfx or i915 should be in use)" ;;
esac

cat <<'EOF'

If Umbriel, Noctalia or the greeter failed to install, the log above says which.
Install them after the first boot from a TTY:
  sudo pacman -S noctalia noctalia-greeter
  yay -S umbriel-git        (yay: git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si)
  sudo systemctl enable greetd.service
Test the session from a TTY with: start-umbriel
The install log is saved at /root/arch-install.log on the new system.
EOF
