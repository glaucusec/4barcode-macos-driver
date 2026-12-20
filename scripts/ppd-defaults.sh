#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./scripts/ppd-defaults.sh PPD_FILE

Prints the default choice of each user-visible option (*OpenUI) in a PPD,
one KEYWORD=CHOICE per line. install.sh uses it to keep a queue's defaults
when it loads a new PPD. Only values made of letters, digits and . _ - @ are
printed. Exits non-zero if the file cannot be read.
USAGE
}

[[ $# -eq 1 && "$1" != "-h" && "$1" != "--help" ]] || { usage; [[ $# -eq 1 ]] && exit 0 || exit 2; }
[[ -r "$1" ]] || { echo "Cannot read PPD: $1" >&2; exit 1; }

awk '
  /^\*OpenUI \*/ {
    key = $2; sub(/^\*/, "", key); sub(/[\/:].*$/, "", key); ui[key] = 1; next
  }
  /^\*Default[A-Za-z0-9]+:/ {
    key = $1; sub(/^\*Default/, "", key); sub(/:$/, "", key)
    value = $2; gsub(/"/, "", value)
    if (value ~ /^[A-Za-z0-9._@-]+$/) defaults[key] = value
  }
  END {
    for (key in ui) if (key in defaults) print key "=" defaults[key]
  }
' "$1" | sort
