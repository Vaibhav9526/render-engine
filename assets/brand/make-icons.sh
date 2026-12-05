#!/bin/sh
set -eu

brand_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
iconset="$brand_dir/AppIcon.iconset"
work_dir=$(mktemp -d "$brand_dir/.make-icons.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT
trap 'exit 1' HUP INT TERM

mkdir "$work_dir/AppIcon.iconset"
/usr/bin/sips -s format png "$brand_dir/AppIcon.svg" --out "$work_dir/master.png" >/dev/null

# The 64 px and 1024 px images are the 32 pt and 512 pt Retina variants.
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        name="icon_${size}x${size}"
        if [ "$scale" -eq 2 ]; then
            name="${name}@2x"
        fi
        pixels=$((size * scale))
        /usr/bin/sips -z "$pixels" "$pixels" "$work_dir/master.png" \
            --out "$work_dir/AppIcon.iconset/$name.png" >/dev/null
    done
done

/usr/bin/iconutil -c icns "$work_dir/AppIcon.iconset" -o "$work_dir/AppIcon.icns"
mkdir -p "$iconset"
mv "$work_dir/AppIcon.iconset/"*.png "$iconset/"
mv "$work_dir/AppIcon.icns" "$brand_dir/AppIcon.icns"
