#!/bin/sh
# Headless Chrome screenshot for comparing a page with its mockup.
# Usage: shot.sh <url> <out.png> [phone]   (CHROME: binary, SIZE: viewport as W,H)
exec node "$(dirname "$0")/shot.mjs" "$@"
