#!/usr/bin/env bash

srcs=(
  /usr/local/share/applications
  /usr/share/applications
)
dest=~/.local/share/applications

mkdir -p "$dest"
cd "$dest" || exit 1

apps=(
  "calibre-ebook-edit.desktop"
  "calibre-ebook-viewer.desktop"
  "calibre-lrfviewer.desktop"
  "cmake-gui.desktop"
  "dev.noctalia.Noctalia.Annotator.desktop"
  "dev.noctalia.Noctalia.desktop"
  "lstopo.desktop"
  "nvtop.desktop"
  "nwg-look.desktop"
  "qt6ct.desktop"
  "qv4l2.desktop"
  "qvidcap.desktop"
  "vkcube.desktop"
  "vkcubepp.desktop"
)

for app in "${apps[@]}"; do
  # Copy from the first system dir that has it, if there's no local copy yet
  if [ ! -f "$app" ]; then
    for src in "${srcs[@]}"; do
      if [ -f "$src/$app" ]; then
        cp "$src/$app" "$app"
        break
      fi
    done
  fi

  if [ -f "$app" ]; then
    sed -i '/^Hidden=/d' "$app"
    sed -i '/^\[Desktop Entry\]/a Hidden=true' "$app"
    echo "Updated: $app"
  else
    echo "Not found: $app"
  fi
done

update-desktop-database "$dest"
