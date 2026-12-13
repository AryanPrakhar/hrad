#!/usr/bin/env bash
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
# Install hrad to ~/.local/bin (or $PREFIX/bin). Works from a clone or piped from curl.
set -euo pipefail
dest=${PREFIX:-$HOME/.local}/bin
src=${HRAD_SRC:-https://raw.githubusercontent.com/AryanPrakhar/hrad/main/bin/hrad}
here=
# Piped from curl, BASH_SOURCE is empty: never trust the current directory.
if [[ -f ${BASH_SOURCE[0]:-} ]]; then here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); fi
mkdir -p "$dest"
if [[ -n $here && -f $here/bin/hrad ]]; then
  install -m 0755 "$here/bin/hrad" "$dest/hrad"
else
  tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
  curl -fsSL "$src" -o "$tmp"
  install -m 0755 "$tmp" "$dest/hrad"
fi
echo "installed $dest/hrad"
case ":$PATH:" in *":$dest:"*) ;; *) echo "note: add $dest to your PATH" ;; esac
"$dest/hrad" doctor || true
