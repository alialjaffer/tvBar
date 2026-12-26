#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
trap '' HUP

folder="${DESTINATION:-/Applications}"
staged="$folder/.tvBar-new.app"

rm -rf "$staged"
ditto build/tvBar.app "$staged"
pkill -ax tvBar || true
for _ in {1..50}; do
    pgrep -ax tvBar > /dev/null || break
    sleep 0.1
done
rm -rf "$folder/tvBar.app"
mv "$staged" "$folder/tvBar.app"
open "$folder/tvBar.app"
