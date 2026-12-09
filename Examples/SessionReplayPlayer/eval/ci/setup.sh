#!/usr/bin/env bash
# Installs eval/ci/run_eval.py's prerequisites on a fresh Linux x86_64 machine (Ubuntu 24.04) from this
# checkout, and prints the environment to export. Idempotent; progress goes to stderr.
#   eval "$(eval/ci/setup.sh [work-dir])"      (default work-dir ~/.cache/replay-eval)
set -euo pipefail
exec 3>&1 1>&2
player=$(cd "$(dirname "$0")/../.." && pwd)
repo=$(git -C "$player" rev-parse --show-toplevel)
work=${1:-$HOME/.cache/replay-eval}
mkdir -p "$work"
need=()
for tool in tesseract ffmpeg curl; do command -v $tool >/dev/null || need+=("$tool"); done
python3 -c 'import venv, ensurepip' 2>/dev/null || need+=(venv)
[[ -d /usr/share/fonts/opentype/inter || -d /usr/share/fonts/truetype/inter ]] || need+=(inter)
[[ ${#need[@]} -eq 0 ]] || { sudo apt-get update -qq && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tesseract-ocr ffmpeg curl python3-venv fonts-inter >/dev/null; }
command -v cloudflared >/dev/null || { curl -fsSL -o "$work/cloudflared.deb" https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb && sudo dpkg -i "$work/cloudflared.deb" >/dev/null; }
command -v revyl >/dev/null || { echo "install the revyl CLI and set REVYL_API_KEY" >&2; exit 1; }
[[ -x $work/venv/bin/python ]] || python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q -r "$player/eval/requirements.txt"
(cd "$player" && npm ci --silent --no-audit --no-fund && npx playwright install --with-deps chromium webkit >/dev/null)
git -C "$repo" fetch -q origin dev/session-replay-viewer:refs/remotes/origin/dev/session-replay-viewer
viewer_sha=$(git -C "$repo" rev-parse --verify "${VIEWER_REF:-origin/dev/session-replay-viewer}^{commit}")
[[ -d $work/viewer ]] || git -C "$repo" worktree add -q --detach "$work/viewer" "$viewer_sha"
if [[ $(cat "$work/viewer/.built" 2>/dev/null) != "$viewer_sha" ]]; then
  git -C "$work/viewer" checkout -q --detach "$viewer_sha"
  (cd "$work/viewer/web/session-replay" && pnpm install --silent --frozen-lockfile &&
    pnpm -r --filter './packages/core' --filter './packages/web' --filter './packages/element' run build >/dev/null)
  mkdir -p "$work/viewer/web/session-replay/packages/core/node_modules"
  ln -sfn "$player/node_modules/@napi-rs" "$work/viewer/web/session-replay/packages/core/node_modules/@napi-rs"
  echo "$viewer_sha" > "$work/viewer/.built"
fi
echo "viewer $viewer_sha" >&2
cat >&3 <<OUT
export PY=$work/venv/bin/python
export V1_BIN=$work/viewer/web/session-replay/packages/core/bin/otel-session-replay.mjs
export WEB_EMBED=$work/viewer/web/session-replay/embed
export VIEWER_SHA=$viewer_sha
export OTEL_METRICS_EXPORTER=none OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
OUT
