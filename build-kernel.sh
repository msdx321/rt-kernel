#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 [build|config [all|pi4|pi5]] | nconfig pi4|pi5 | shell" >&2
  exit 2
}

cd "$(dirname "${BASH_SOURCE[0]}")"
action=${1:-build}
board=${2:-all}
(( $# <= 2 )) || usage
case "$action:$board" in
  shell:all) (( $# == 1 )) || usage; exec docker compose run --build --rm kernel ;;
  build:all|config:all|build:pi[45]|config:pi[45]|nconfig:pi[45]) ;;
  *) usage ;;
esac
mkdir -p out
exec docker compose run --build --rm kernel /workspace/scripts/build.sh "$action" "$board"
