#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/tmp/vesper-cache}"
task_python="${VESPER_PYTHON:-$(command -v python3)}"
# The app's own TMDB key, kept outside the repository. CI passes it as a secret instead.
task_keys="${VESPER_KEYS_FILE:-$HOME/.config/vesper/keys.env}"
if [[ -f "$task_keys" ]]; then
    set -a; source "$task_keys"; set +a
fi
"$task_python" -B Scripts/PrepareAetherEngine.py
if [[ "$(uname -s)" == "Darwin" ]]; then
    exec bash Scripts/BuildXcodeIPA.sh
fi
xtool dev build -c release --triple arm64-apple-ios27.0 --ipa
"$task_python" -B Scripts/OptimizeIPA.py xtool/Vesper.ipa
