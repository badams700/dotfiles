```
curl -s https://repo.cider.sh/ARCH-GPG-KEY | sudo pacman-key --add -
sudo pacman-key --lsign-key A0CD6B993438E22634450CDD2A236C3F42A61682
echo '[cidercollective]' | sudo tee -a /etc/pacman.conf
echo 'SigLevel = Required TrustedOnly' | sudo tee -a /etc/pacman.conf
echo 'Server = https://repo.cider.sh/arch' | sudo tee -a /etc/pacman.conf
sudo pacman -Syu
```
```
sudo pacman -S yay
```
```
yay -S --needed 1password adw-gtk-theme baobab base-devel bazaar blanket blender btrfs-assistant cava \
cider claude-desktop cmake constrict curtail ddcutil-service decibels deja-dup discord dysk epic-games-launcher-bin extra-cmake-modules ffmpeg ffmpegthumbnailer \
file-roller flatpak flatseal ghostty gimp git gnome-calculator gnome-calendar gnome-characters gnome-clocks gnome-disk-utility gnome-font-viewer \
gnome-maps gnome-text-editor go gpu-screen-recorder handbrake impression jre-openjdk kimageformats libappindicator loupe luciole mission-center \
noctalia noctalia-greeter noto-fonts noto-fonts-emoji npm ntfs-3g ntfsprogs nwg-look obs-studio obsidian onlyoffice-bin openrgb pacman-contrib \
papers papirus-icon-theme papirus-folders planify power-profiles-daemon prismlauncher protonplus proton-vpn-cli python-tomlkit qbittorrent \
qdiskinfo qemu-full qt6ct-kde rpi-imager sbsigntools showtime simple-wireplumber-gui snapshot stow swtpm systemd-ukify terminus-font thunderbird tpm2-tools ttf-jetbrains-mono \
ttf-jetbrains-mono-nerd ttf-noto-nerd umbriel video-trimmer virt-manager visual-studio-code-bin vlc wget zoom
```
```
flatpak install flathub io.github.maniacx.BudsLink com.github.tenderowl.frog com.makemkv.MakeMKV org.vinegarhq.Sober io.github.amit9838.mousam com.stremio.Stremio io.github.aandrew_me.ytdn
```
```
sudo -v && wget -nv -O- https://download.calibre-ebook.com/linux-installer.sh | sudo sh /dev/stdin
```
```
wget -P ~/.config https://raw.githubusercontent.com/badams700/linux-setup/main/Files/chrome-flags.conf
wget -P ~/Desktop https://raw.githubusercontent.com/badams700/linux-setup/main/Files/steam_dev.cfg
mkdir ~/.config/fastfetch
wget -P ~/.config/fastfetch https://raw.githubusercontent.com/badams700/linux-setup/main/Files/config.jsonc
echo 'FONT=ter-132b' | sudo tee -a /etc/vconsole.conf
```
```
papirus-folders -C palebrown --theme Papirus-Dark
```
