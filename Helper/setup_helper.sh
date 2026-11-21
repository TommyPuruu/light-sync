#!/bin/zsh
# Crea il venv dell'helper (lo stesso che l'app crea da sola al primo avvio).
set -euo pipefail
VENV="${1:-$HOME/Library/Application Support/TapoTune/venv}"
HERE="${0:A:h}"
# Preferisce un Python recente (python-kasa >= 0.10 richiede 3.11+); altrimenti quello di sistema (3.9).
PY="${PYTHON:-}"
if [[ -z "$PY" ]]; then
  for c in /opt/homebrew/bin/python3.{14,13,12,11} /usr/local/bin/python3.{14,13,12,11} /usr/bin/python3; do
    [[ -x "$c" ]] && { PY="$c"; break; }
  done
fi
mkdir -p "${VENV:h}"
"$PY" -m venv "$VENV"
"$VENV/bin/pip" install --quiet --upgrade pip
"$VENV/bin/pip" install --quiet -r "$HERE/requirements.txt"
touch "$VENV/.tapotune-ok"
echo "OK: venv pronto in $VENV (Python: $PY)"
"$VENV/bin/python" -c "import kasa, importlib.metadata as m; print('python-kasa', m.version('python-kasa'))"
