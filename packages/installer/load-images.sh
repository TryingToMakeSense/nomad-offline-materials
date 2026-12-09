#!/bin/sh
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
for archive in "$DIR"/payload/*.tar; do
  echo "loading $archive"
  docker load -i "$archive"
done
docker compose -p nomad-installed -f "$DIR/installer/compose.yaml" up -d --pull never admin mysql redis kiwix
