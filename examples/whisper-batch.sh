#!/usr/bin/env bash
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
# Transcribe audio files one after another with a 3 GB cap each.
set -euo pipefail
for f in "$@"; do
  hrad run --wait --max 3 --name whisper -- whisper "$f" --model small --output_format srt
done
