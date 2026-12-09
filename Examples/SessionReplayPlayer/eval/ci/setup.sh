#!/usr/bin/env bash
# Installs eval/ci/run_eval.py's prerequisites on a fresh Linux x86_64 machine (Ubuntu 24.04) from this
# checkout, and prints the environment to export. Idempotent; progress goes to stderr.
#   eval "$(eval/ci/setup.sh [work-dir])"      (default work-dir ~/.cache/replay-eval)
set -euo pipefail
exec 3>&1 1>&2
player=$(cd "$(dirname "$0")/../.." && pwd)
repo=$(git -C "$player" rev-parse --show-toplevel)
work=${1:-$HOME/.cache/replay-eval}
viewer_ref=${VIEWER_REF:-9df897b5ef7f1cd73e996bcbd35601b16c91daa5}
web_viewer_ref=${WEB_VIEWER_REF:-f5ba90940fcb94ab6ce0b18e64bb98ffee1b4c59}
mkdir -p "$work"
need=()
for tool in tesseract ffmpeg curl; do command -v $tool >/dev/null || need+=("$tool"); done
python3 -c 'import venv, ensurepip' 2>/dev/null || need+=(venv)
[[ ${#need[@]} -eq 0 ]] || { sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tesseract-ocr ffmpeg curl python3-venv >/dev/null; }
command -v cloudflared >/dev/null || { curl -fsSL -o "$work/cloudflared.deb" https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb && sudo dpkg -i "$work/cloudflared.deb" >/dev/null; }
command -v revyl >/dev/null || { echo "install the revyl CLI and set REVYL_API_KEY" >&2; exit 1; }
[[ -x $work/venv/bin/python ]] || python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q -r "$player/eval/requirements.txt"
(cd "$player" && npm ci --silent --no-audit --no-fund && npx playwright install --with-deps chromium webkit >/dev/null)
git -C "$repo" fetch -q origin dev/session-replay-viewer:refs/remotes/origin/dev/session-replay-viewer
[[ -d $work/viewer ]] || git -C "$repo" worktree add -q --detach "$work/viewer" "$viewer_ref"
git -C "$work/viewer" checkout -q --detach "$viewer_ref"
(cd "$work/viewer/web/session-replay" && pnpm install --silent --frozen-lockfile && pnpm -r --filter './packages/core' run build >/dev/null)
mkdir -p "$work/viewer/web/session-replay/packages/core/node_modules"
ln -sfn "$player/node_modules/@napi-rs" "$work/viewer/web/session-replay/packages/core/node_modules/@napi-rs"
[[ -d $work/web-viewer ]] || git -C "$repo" worktree add -q --detach "$work/web-viewer" "$web_viewer_ref"
git -C "$work/web-viewer" checkout -q --detach "$web_viewer_ref"
(cd "$work/web-viewer/web/session-replay" && pnpm install --silent --frozen-lockfile &&
  pnpm -r --filter './packages/core' --filter './packages/web' --filter './packages/element' run build >/dev/null)
cat >&3 <<OUT
export PY=$work/venv/bin/python
export V1_BIN=$work/viewer/web/session-replay/packages/core/bin/otel-session-replay.mjs
export WEB_EMBED=$work/web-viewer/web/session-replay/embed
export OTEL_METRICS_EXPORTER=none OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
OUT
