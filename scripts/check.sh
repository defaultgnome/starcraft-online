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
# Bounded random-game run in the full check (ARCHITECTURE section 14: about a minute at most).
fuzz_seconds=${FUZZ_SECONDS:-60}
case $fuzz_seconds in '' | *[!0-9]*) printf 'FUZZ_SECONDS must be a number\n' >&2; exit 1 ;; esac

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

# Rules versions with live data: one data-<label>.json per RulesVersion member, labels as the
# build lists them (`zig build` writes zig-out/gen/versions.txt). Path loops below assume no
# spaces in tracked paths.
version_labels() {
  cat zig-out/gen/versions.txt
}

# Generated files must equal what `zig build gen` writes. Data JSON of older live versions stays
# (one per RulesVersion member); a data-*.json no version names is stale. Reads the index only.
generated_current() {
  rm -f zig-out/gen/data-*.json
  zig build
  zig build gen
  git diff --exit-code -- web/src/gen web/public/data
  untracked=$(git ls-files --others --exclude-standard web/src/gen web/public/data)
  [ -z "$untracked" ] || fail "untracked generated files: $untracked"
  for file in $(cd zig-out/gen && ls data-*.json); do
    git ls-files --error-unmatch "web/public/data/$file" >/dev/null 2>&1 ||
      fail "web/public/data/$file is not tracked"
  done
  allowed=$(version_labels | sed 's/.*/data-&.json/')
  [ -n "$allowed" ] || fail "no rules version labels found in rules_version.zig"
  for file in $(cd web/public/data && ls data-*.json); do
    printf '%s\n' "$allowed" | grep -qxF "$file" ||
      fail "web/public/data/$file belongs to no RulesVersion"
  done
  for file in $allowed; do
    [ -f "web/public/data/$file" ] || fail "web/public/data/$file is missing"
  done
}

# Every tracked data ZON file must be imported (outside `//` comments) by a data/**/*.zig, as a
# path relative to that .zig's directory, or it is silently dead.
zon_imported() {
  missing=""
  imports=$(for zig in $(git ls-files 'data/*.zig'); do
    dir=$(dirname "$zig")
    grep -v '^ *//' "$zig" | grep -o '@import("[^"]*\.zon")' |
      sed 's/@import("\(.*\)")/\1/' | sed "s|^|$dir/|"
  done | sed -e 's|/\./|/|g' -e ':a' -e 's|[^/.][^/]*/\.\./||' -e 'ta')
  for zon in $(git ls-files 'data/*.zon'); do
    printf '%s\n' "$imports" | grep -qxF "$zon" || missing="$missing $zon"
  done
  [ -z "$missing" ] || fail "data files no data/*.zig imports:$missing"
}

# A server file with tests needs a `_ = @import("...<file>");` (or `_ = <name>;`) in a test block of
# another server file: Zig runs the tests of files only that way. Files that are build modules
# of their own (build.zig `tested`) are exempt.
server_tests_listed() {
  missing=""
  for file in $(git ls-files 'server/src/*.zig'); do
    base=$(basename "$file")
    case "$base" in main.zig | api.zig | envelope.zig) continue ;; esac
    grep -q '^test ' "$file" || continue
    name=${base%.zig}
    others=$(git ls-files 'server/src/*.zig' | grep -vxF "$file")
    # shellcheck disable=SC2086
    cat $others | grep -v '^ *//' | grep -q "_ = \(@import(\"[^\"]*$base\")\|$name\);" ||
      missing="$missing $file"
  done
  [ -z "$missing" ] || fail "server files with tests not in any test block:$missing"
}

# Handlers reach the database through a seam (`Auth`, `auth/accounts.zig`, `games/access.zig`,
# ...), so access rules live in one place. Test blocks may still set up rows directly: only
# top-level imports count.
handlers_use_seams() {
  # shellcheck disable=SC2046
  found=$(grep -n '^\(pub \)\?const .*@import("[^"]*store/' $(git ls-files \
    'server/src/*handlers.zig' 'server/src/*/channel.zig') /dev/null) || true
  [ -z "$found" ] || fail "handlers import store/* directly:
$found"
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
  (cd web && pnpm lint)
  (cd web && sh scripts/check-colors.sh --self-test && pnpm lint:colors)
  (cd web && pnpm test)
}

step "zig fmt";            zig_format
step "line width <= $line_columns_max"; line_width
step "handlers use seams";  handlers_use_seams
step "function length <= $function_lines_max (Zig; web via lint)"; function_length
if [ "$fast" = 1 ]; then
  step "web format + colours"; web_checks
  printf '\ncheck --fast: ok\n'
  exit 0
fi
step "zig build";          zig build
step "zig build test";     zig build test
step "random games, ${fuzz_seconds}s"; zig build fuzz -Dseconds="$fuzz_seconds"
step "generated files current"; generated_current
step "data files imported"; zon_imported
step "server tests listed"; server_tests_listed
step "web format + colours"; web_checks
step "web engine tests";   (cd web && pnpm test:wasm)
step "web build";          (cd web && pnpm build)
step "engine.wasm in the web build"; ls web/dist/assets/engine-*.wasm >/dev/null ||
  fail "web/dist has no assets/engine-*.wasm"
printf '\ncheck: ok\n'
