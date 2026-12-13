#!/usr/bin/env bash
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
# Hardware-encode every .mov in a folder, one GPU job at a time.
set -euo pipefail
in=${1:?usage: ffmpeg-vaapi.sh IN_DIR OUT_DIR}; out=${2:?usage: ffmpeg-vaapi.sh IN_DIR OUT_DIR}
mkdir -p "$out"
for f in "$in"/*.mov; do
  hrad run --wait --gpu --max 2 --need-disk 5:"$out" -- \
    ffmpeg -hide_banner -nostdin -vaapi_device /dev/dri/renderD128 -i "$f" \
      -vf 'format=nv12,hwupload' -c:v h264_vaapi -qp 22 -c:a copy "$out/$(basename "${f%.*}").mp4"
done
