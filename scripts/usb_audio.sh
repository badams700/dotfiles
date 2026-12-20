echo 'blacklist snd_usb_audio' | sudo tee /etc/modprobe.d/zz-delay-usb-audio.conf

sudo tee /etc/systemd/system/delayed-usb-audio.service <<'EOF'
[Unit]
Description=Load USB audio after boot
After=graphical.target

[Service]
Type=simple
ExecStart=/usr/bin/modprobe snd_usb_audio

[Install]
WantedBy=graphical.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable delayed-usb-audio.service
