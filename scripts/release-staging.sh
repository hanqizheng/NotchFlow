#!/usr/bin/env bash
# Shared by the app/CLI and DMG/checksum builds. Callers run with set -e.
begin_staging() {
  mkdir -p "$1"
  STAGE="$(mktemp -d "$1/.notchflow.XXXXXXXX")"
  PUBLISH_DEST="$1"
  PUBLISHING=0
  trap 'exit 1' HUP INT TERM
}

publish_pair() {
  local artifact
  [[ -e "$STAGE/$1" && -e "$STAGE/$2" ]] || return 1
  PAIR=("$1" "$2")
  mkdir "$STAGE/previous"
  PUBLISHING=1
  for artifact in "${PAIR[@]}"; do
    if [[ -e "$PUBLISH_DEST/$artifact" ]]; then
      mv "$PUBLISH_DEST/$artifact" "$STAGE/previous/$artifact"
    fi
    mv "$STAGE/$artifact" "$PUBLISH_DEST/$artifact"
  done
  PUBLISHING=0
}

finish_staging() {
  local artifact
  if [[ "$PUBLISHING" == 1 ]]; then
    for artifact in "${PAIR[@]}"; do
      if [[ ! -e "$STAGE/$artifact" && -e "$PUBLISH_DEST/$artifact" ]]; then
        mv "$PUBLISH_DEST/$artifact" "$STAGE/$artifact" || return 1
      fi
      if [[ -e "$STAGE/previous/$artifact" ]]; then
        mv "$STAGE/previous/$artifact" "$PUBLISH_DEST/$artifact" || return 1
      fi
    done
  fi
  rm -rf "$STAGE"
}
