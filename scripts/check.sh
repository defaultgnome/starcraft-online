#!/bin/sh
# Every gate, locally and in CI. Pre-commit hook: git config core.hooksPath scripts/hooks
# Usage: scripts/check.sh [--fast]   (--fast: format, line/function scans, colours; no builds)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
fast=0
[ "${1:-}" != "--fast" ] || fast=1

line_columns_max=100
function_lines_max=70

step() {
  printf '\n==> %s\n' "$1"
}

fail() {
  printf 'check failed: %s\n' "$1" >&2
  exit 1
}

zig_format() {
  zig fmt --check build.zig build.zig.zon engine server data tools migrations
}

# Generated files must equal what `zig build gen` writes, and no stale data-*.json may remain.
generated_current() {
  rm -f zig-out/gen/data-*.json
  zig build
  zig build gen
  git add --intent-to-add web/src/gen web/public/data
  git diff --exit-code -- web/src/gen web/public/data
  expected=$(cd zig-out/gen && ls data-*.json)
  actual=$(cd web/public && ls data/data-*.json | sed 's|^data/||')
  [ "$expected" = "$actual" ] || fail "web/public/data holds [$actual], gen writes [$expected]"
}

web_install() {
  [ -d web/node_modules ] || (cd web && pnpm install --frozen-lockfile)
}

# Tracked sources checked for width: no generated files or verbatim vendor CSS.
width_sources() {
  git ls-files '*.zig' '*.zon' '*.ts' '*.tsx' '*.sh' '*.yml' |
    grep -v -e '^web/src/gen/' -e '^web/src/styles/'
}

# Card text in ZON is exempt: ZON has no string concatenation, and a multiline literal would put
# line breaks into the text players read.
line_width() {
  # shellcheck disable=SC2046
  over=$(awk -v max="$line_columns_max" '
    FILENAME ~ /\.zon$/ && /^ *\.([a-z_]+_)?text = "/ { next }
    /^ *\.url = "/ { next }
    length($0) > max { print FILENAME ":" FNR ": " length($0) " columns" }' $(width_sources))
  [ -z "$over" ] || { printf '%s\n' "$over" >&2; fail "lines over $line_columns_max columns"; }
}

# A fn opens at indent N and closes at the next line that is `}` at indent N. Test blocks are
# not fns, so they are exempt, as are fns returning `type`. Prints file:line:name:length.
function_length() {
  # shellcheck disable=SC2046
  over=$(awk -v max="$function_lines_max" '
    FNR == 1 { delete start; delete name }
    {
      indent = match($0, /[^ ]/) - 1
      if (match($0, /^ *(pub |export |inline |extern |noinline )*fn [A-Za-z_0-9]+/)) {
        text = substr($0, RSTART, RLENGTH); sub(/.*fn /, "", text)
        # Type constructors (`fn Name(...) type`) are namespaces for their own methods: exempt.
        if ($0 ~ /\) type \{[ ]*$/) next
        # One-line bodies close on the same line.
        if ($0 ~ /\{.*\}[ ]*$/ && $0 !~ /\{[ ]*$/) next
        start[indent] = FNR; name[indent] = text
      } else if ($0 ~ /^ *}[ ]*$/ && (indent in start)) {
        length_lines = FNR - start[indent] + 1
        if (length_lines > max) print FILENAME ":" start[indent] ":" name[indent] ":" length_lines
        delete start[indent]
      }
    }' $(git ls-files '*.zig'))
  [ -z "$over" ] || { printf '%s\n' "$over" >&2; fail "functions over $function_lines_max lines"; }
}

web_checks() {
  web_install
  (cd web && pnpm format:check)
  (cd web && sh scripts/check-colors.sh --self-test && pnpm lint:colors)
  (cd web && pnpm test)
}

step "zig fmt";            zig_format
step "line width <= $line_columns_max"; line_width
step "function length <= $function_lines_max"; function_length
if [ "$fast" = 1 ]; then
  step "web format + colours"; web_checks
  printf '\ncheck --fast: ok\n'
  exit 0
fi
step "zig build";          zig build
step "zig build test";     zig build test
step "generated files current"; generated_current
step "web format + colours"; web_checks
# vite build bundles zig-out/bin/engine.wasm from the zig build above
step "web build";          (cd web && pnpm build)
printf '\ncheck: ok\n'
