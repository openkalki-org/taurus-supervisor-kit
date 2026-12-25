#!/usr/bin/env bash
# Build the white paper PDF from docs/WHITEPAPER.md.
# Usage: docs/build-pdf.sh <out.pdf>
# Needs: pandoc, and tectonic or xelatex. Not needed to use the kit.
#
# The Markdown file starts with a plain title block (title, subtitle, author,
# status line) so that it reads well on its own and has no YAML front matter
# to leak into the body. For the PDF, that block is replaced by pandoc's own
# title page fields, set below.
set -euo pipefail
OUT="${1:?usage: docs/build-pdf.sh <out.pdf>}"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/WHITEPAPER.md"
VERSION="$(sed -n 's/^Technical note, version \([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' "$SRC" | head -1)"
ENGINE=tectonic; command -v tectonic >/dev/null || ENGINE=xelatex
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
# body = everything from the Abstract heading on
awk 'f || /^## Abstract/ {f=1; print}' "$SRC" > "$TMP/body.md"
cat > "$TMP/meta.yaml" <<EOF
title: "Keeping a supervisor agent on track"
subtitle: "A failure taxonomy and a small kit of mechanisms for agent teams on Taurus"
author: "Robin Dey, OpenKalki (openkalki@proton.me)"
date: "Technical note, version ${VERSION}. Draft. The kit is untested in production."
lang: en-GB
papersize: a4
fontsize: 11pt
geometry: margin=2.5cm
colorlinks: true
header-includes:
  - \usepackage{xurl}
EOF
# One level down: '## 1. Introduction' becomes a top-level section.
pandoc "$TMP/body.md" --metadata-file="$TMP/meta.yaml" --shift-heading-level-by=-1 \
  --pdf-engine="$ENGINE" -o "$OUT"
echo "wrote $OUT"
