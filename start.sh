#!/usr/bin/env bash
set -euo pipefail

run() { /usr/bin/time -p "$@"; }
PROJECT_DIR="$(run pwd -P)"
PORT="${PORT:-3000}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && (( PORT > 0 && PORT < 65536 )) || { echo "Invalid PORT: $PORT" >&2; exit 1; }
SOURCE_DIR="$PROJECT_DIR/public"
BUILD_DIR="$PROJECT_DIR/dist"
WEB_META_DIR="${OPENCODE_WEB_DIR:-/home/runner/work/_temp/omgithub-web}"

run test -f "$SOURCE_DIR/index.html"
# This project is dependency-free static HTML/JS; copying to dist is its build step.
if [[ ! -f "$BUILD_DIR/index.html" || "$SOURCE_DIR/index.html" -nt "$BUILD_DIR/index.html" ]]; then
  run mkdir -p "$BUILD_DIR"
  run cp -R "$SOURCE_DIR/." "$BUILD_DIR/"
fi
run test -f "$BUILD_DIR/index.html"
run mkdir -p "$WEB_META_DIR"
run node -e 'const fs=require("node:fs"); const path=require("node:path"); const [project,directory,file]=process.argv.slice(1); fs.writeFileSync(file, JSON.stringify({project,directory:path.resolve(directory)}, null, 2)+"\\n")' \
  "$PROJECT_DIR" "$BUILD_DIR" "$WEB_META_DIR/deployment-output.json"
echo "Serving $BUILD_DIR on 0.0.0.0:$PORT"
run python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILD_DIR"
