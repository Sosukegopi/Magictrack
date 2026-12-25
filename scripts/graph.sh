#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

GRAPHIFY="$ROOT/.venv.nosync/bin/graphify"
if [[ ! -x "$GRAPHIFY" ]]; then
    echo "error: graphify not found at $GRAPHIFY" >&2
    exit 1
fi

"$GRAPHIFY" extract "$ROOT" --code-only --force
"$GRAPHIFY" cluster-only "$ROOT" --no-label
echo "Updated $ROOT/graphify-out/GRAPH_REPORT.md, graph.json, and graph.html"
