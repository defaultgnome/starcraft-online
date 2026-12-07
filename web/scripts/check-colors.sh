#!/bin/sh
# Colours live only in theme tokens (ADR-0024). Fail on literals elsewhere in src.
cd "$(dirname "$0")/.." || exit 1
pattern='#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(|\[#|\[(rgb|hsl)'
hits=$(grep -rnE "$pattern" src \
  --exclude=theme.css --exclude=mob.css --exclude-dir=gen --exclude-dir=fixtures)
if [ -n "$hits" ]; then
  echo "$hits"
  echo "colour literals outside src/styles/theme.css and mob.css" >&2
  exit 1
fi
