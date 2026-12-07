#!/bin/sh
# Colours live only in theme tokens (ADR-0024). Fail on literals elsewhere in src.
# `--self-test` checks the patterns against scripts/fixtures/colors-{pass,fail}.txt.
here=$(cd "$(dirname "$0")" && pwd)

hex='[0-9a-f]{3,8}'
# Named CSS colours used as a value after a colour-ish property.
names='red|blue|green|white|black|yellow|orange|purple|pink|gray|grey|cyan|magenta|brown|navy'
names="$names|teal|lime|maroon|olive|silver|gold|aqua|fuchsia|indigo|violet"
props='(color|background|border|fill|stroke|outline|shadow)[a-z-]*'

# Reads lines on stdin, prints the ones holding a colour literal.
flag() {
  lines=$(cat)
  {
    printf '%s\n' "$lines" | grep -Ei \
      -e "[\"'\`(,[:space:]]#$hex[\"'\`;)]" \
      -e "\\[#$hex" \
      -e '(^|[^[:alnum:]_-])(rgba?|hsla?|oklch|oklab|lab|lch|color)\(' \
      -e "$props[[:space:]]*:[^;]*[[:space:]:'\"]($names)([[:space:];}'\"]|\$)"
    # A bare #hex after a property colon; selectors like `a:hover #add {` end in `{`.
    printf '%s\n' "$lines" | grep -Ei "[a-z-]+:[[:space:]]*[^;{}]*#$hex([^[:alnum:]_-]|\$)" |
      grep -vE '\{[[:space:]]*$'
  } | grep -vE 'href=|url\(#' | sort -t: -k1,1n -u
}

self_test() {
  status=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ -z "$(printf '1:%s\n' "$line" | flag)" ] || { echo "false positive: $line" >&2; status=1; }
  done <"$here/fixtures/colors-pass.txt"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ -n "$(printf '1:%s\n' "$line" | flag)" ] || { echo "missed: $line" >&2; status=1; }
  done <"$here/fixtures/colors-fail.txt"
  return $status
}

scan() {
  cd "$here/.." || exit 1
  found=0
  for file in $(find src -type f \( -name '*.css' -o -name '*.ts' -o -name '*.tsx' \) \
    ! -name theme.css ! -name mob.css ! -path 'src/gen/*' ! -path 'src/fixtures/*'); do
    hits=$(grep -n '' "$file" | flag)
    [ -z "$hits" ] || { printf '%s\n' "$hits" | sed "s|^|$file:|"; found=1; }
  done
  [ "$found" = 0 ] || { echo "colour literals outside theme.css and mob.css" >&2; exit 1; }
}

if [ "${1:-}" = "--self-test" ]; then self_test; else scan; fi
