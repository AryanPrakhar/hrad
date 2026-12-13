#!/usr/bin/env bash
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
# Render a .blend animation through the hrad queue, leaving two cores free.
set -euo pipefail
blend=${1:?usage: blender-render.sh FILE.blend [OUT_DIR]}; out=${2:-renders}
mkdir -p "$out"
cores=$(( $(nproc) > 2 ? $(nproc) - 2 : 1 ))
hrad run --wait --max "${MAX_GB:-6}" --cpu-quota $(( cores * 100 )) --need-disk 10:"$out" -- \
  blender -b "$blend" -o "$(realpath "$out")/frame_####" -F PNG -a
