#!/usr/bin/env bash
# Runs every test and example with goose run, then with goose run --debug,
# then builds and runs examples/quickstart.goose. Stops at the first failure.
set -euo pipefail
cd "$(dirname "$0")/.."
GOOSE="${GOOSE:-goose}"
files=(test/*.goose examples/*.goose)
for mode in "" "--debug"; do
    for f in "${files[@]}"; do
        echo "== goose run $mode $f"
        (cd "$(dirname "$f")" && "$GOOSE" run $mode "$(basename "$f")" > /dev/null)
    done
done
echo "== goose build examples/quickstart.goose"
(cd examples && "$GOOSE" build quickstart.goose && ./quickstart > /dev/null)
echo "all tests passed"
