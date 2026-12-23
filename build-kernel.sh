#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 [build|config [all|pi4|pi5|thor]] | nconfig pi4|pi5|thor | shell [thor]" >&2
  exit 2
}

cd "$(dirname "${BASH_SOURCE[0]}")"
action=${1:-build}
board=${2:-all}
(( $# <= 2 )) || usage
service=kernel
[[ $board != thor ]] || service=thor
case "$action:$board" in
  shell:thor|shell:all) [[ ${2:-} != all ]] || usage; exec docker compose run --build --rm "$service" ;;
  build:all|config:all|build:pi[45]|config:pi[45]|nconfig:pi[45]|build:thor|config:thor|nconfig:thor) ;;
  *) usage ;;
esac
mkdir -p out
exec docker compose run --build --rm "$service" /workspace/scripts/build.sh "$action" "$board"
