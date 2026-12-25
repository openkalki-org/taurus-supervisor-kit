#!/usr/bin/env bash
# Lint every Python tool in bin/ (including the extension-less kit-* scripts).
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
mapfile -t PY < <(grep -l '^#!/usr/bin/env python3' bin/kit-*)
ruff check bin/*.py "${PY[@]}"
