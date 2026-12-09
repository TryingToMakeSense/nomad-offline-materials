#!/bin/sh
# NOMAD installer bootstrap for a bare offline Ubuntu.
# POSIX shell only: no Python, no network, no package downloads.
set -eu

PACKAGE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PAYLOAD="$PACKAGE_DIR/payload"
REPORT="$PACKAGE_DIR/installation-report.txt"
PACKAGING_FINGERPRINT=${NOMAD_PACKAGING_FINGERPRINT:-0D0231F7215E81E8550F680EC3FCC66CC0735DBA}
NOMAD_ADMIN_PORT=${NOMAD_ADMIN_PORT:-8080}
export NOMAD_ADMIN_PORT

say() { printf '%s\n' "$*"; }
fail() { say "REFUSED: $*"; say "verdict=fail"; exit 1; }

[ "$(id -u)" = "0" ] || fail "root privileges are required"
[ -f "$PACKAGE_DIR/package-manifest.json" ] || fail "package manifest is missing"
[ -f "$PACKAGE_DIR/installer/compose.yaml" ] || fail "compose file is missing"

if [ ! -f "$PACKAGE_DIR/checksums.sha256" ] || [ ! -f "$PACKAGE_DIR/checksums.sha256.asc" ]; then
  fail "package signature is missing"
fi
if [ ! -f "$PACKAGE_DIR/installer/packaging-key.gpg" ]; then
  fail "packaging public key is missing"
fi
say "verifying package signature"
if ! signature_status=$(gpgv --status-fd 1 \
    --keyring "$PACKAGE_DIR/installer/packaging-key.gpg" \
    "$PACKAGE_DIR/checksums.sha256.asc" \
    "$PACKAGE_DIR/checksums.sha256" 2>/dev/null); then
  fail "package signature is invalid"
fi
printf '%s\n' "$signature_status" | grep -q "VALIDSIG $PACKAGING_FINGERPRINT" \
  || fail "package was not signed by the expected key"
( cd "$PACKAGE_DIR" && sha256sum -c checksums.sha256 >/dev/null ) || fail "package checksum mismatch"

. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "unsupported distribution: ${ID:-unknown}" ;; esac
case "$(uname -m)" in x86_64|amd64) ;; *) fail "unsupported architecture: $(uname -m)" ;; esac

free_kb=$(df -Pk / | awk 'NR==2 {print $4}')
[ "$free_kb" -ge 8388608 ] || fail "at least 8 GiB free is required"

if [ -f "$PACKAGE_DIR/payload.sha256" ]; then
  say "verifying payload digests"
  ( cd "$PACKAGE_DIR" && sha256sum -c payload.sha256 >/dev/null ) || fail "payload digest mismatch"
fi

if [ -f "$PACKAGE_DIR/installer.sha256" ]; then
  say "verifying installer digests"
  ( cd "$PACKAGE_DIR" && sha256sum -c installer.sha256 >/dev/null ) || fail "installer digest mismatch"
else
  fail "installer digest list is missing"
fi

STORAGE=${NOMAD_STORAGE_PATH:-/var/lib/nomad/storage}
mkdir -p "$STORAGE"
had_content=no
if [ -d "$STORAGE" ] && [ -n "$(ls -A "$STORAGE" 2>/dev/null)" ]; then
  had_content=yes
fi
printf '%s\n' "$NOMAD_ADMIN_PORT" > "$STORAGE/.admin_port"
content_state=absent
if [ -d "$PAYLOAD/content" ]; then
  say "placing content in $STORAGE"
  if [ "${NOMAD_REFRESH_CONTENT:-0}" = "1" ]; then
    cp -a "$PAYLOAD/content/." "$STORAGE/" || fail "content placement failed"
    content_state=refreshed
  else
    cp -a -n "$PAYLOAD/content/." "$STORAGE/" || fail "content placement failed"
    if [ "$had_content" = yes ]; then
      content_state=preserved
    else
      content_state=placed
    fi
  fi
fi
collections_state=absent
collections_indexed=skipped
if [ -d "$PAYLOAD/collections" ]; then
  say "placing material collections in $STORAGE/kb_uploads/collections"
  mkdir -p "$STORAGE/kb_uploads/collections"
  cp -a -n "$PAYLOAD/collections/." "$STORAGE/kb_uploads/collections/" || fail "collection placement failed"
  collections_state=placed
  media_root=$(CDPATH= cd -- "$PACKAGE_DIR/.." && pwd)
  python_bin=""
  for candidate in "${NOMAD_PYTHON:-}" "$media_root/Installer/python/bin/python3" "$(command -v python3 2>/dev/null || true)"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      python_bin="$candidate"
      break
    fi
  done
  if [ -n "$python_bin" ] && [ -f "$media_root/Installer/Modules/index-collections.py" ]; then
    say "indexing collections into the capability libraries"
    if "$python_bin" "$media_root/Installer/Modules/index-collections.py" "$STORAGE" >/dev/null 2>&1; then
      collections_indexed=done
    else
      collections_indexed=failed
    fi
  fi
fi
export NOMAD_STORAGE_PATH="$STORAGE"

if [ ! -x /usr/bin/dockerd ]; then
  say "installing Docker from local packages"
  dpkg -i "$PAYLOAD"/ubuntu-packages/*.deb >/dev/null 2>&1 || fail "Docker installation from local debs failed"
fi

if ! /usr/bin/docker info >/dev/null 2>&1; then
  say "starting the Docker daemon"
  nohup /usr/bin/dockerd >/var/log/dockerd.log 2>&1 &
  i=0
  while [ "$i" -lt 20 ]; do
    sleep 2
    /usr/bin/docker info >/dev/null 2>&1 && break
    i=$((i + 1))
  done
  /usr/bin/docker info >/dev/null 2>&1 || fail "Docker daemon did not start"
fi

for archive in "$PAYLOAD"/*.tar; do
  say "loading $(basename "$archive")"
  /usr/bin/docker load -i "$archive" >/dev/null || fail "failed to load $(basename "$archive")"
done

images_verified=0
if [ -f "$PAYLOAD/images.txt" ]; then
  say "verifying image identities"
  while IFS='|' read -r archive image config_id index_id; do
    [ -n "$image" ] || continue
    actual_id=$(/usr/bin/docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)
    if [ "$actual_id" != "sha256:$config_id" ] && [ "$actual_id" != "sha256:$index_id" ]; then
      fail "image identity mismatch: $image"
    fi
    images_verified=$((images_verified + 1))
  done < "$PAYLOAD/images.txt"
fi

mirror_state=absent
mirror_zim="$STORAGE/zim/wikipedia_en_100_mini_2026-01.zim"
if [ ! -f "$mirror_zim" ]; then
  mirror_zim=$(ls "$STORAGE"/zim/*.zim 2>/dev/null | head -1 || true)
fi
if [ -n "$mirror_zim" ] && [ -f "$mirror_zim" ]; then
  mirror_root="$STORAGE/mirror"
  mirror_www="$mirror_root/www/Crosstalk-Solutions/project-nomad/raw/refs/heads/main/install"
  mkdir -p "$mirror_root/pki" "$mirror_www"
  if [ ! -f "$mirror_root/pki/github.pem" ]; then
    say "preparing the local content mirror certificate"
    /usr/bin/docker run --rm -u 0 -v "$mirror_root/pki:/pki" -v "$PACKAGE_DIR/installer:/opt/installer:ro" \
      --entrypoint sh mysql:8.0 /opt/installer/make-mirror-certs.sh /pki >/dev/null \
      || fail "mirror certificate generation failed"
  fi
  cp "$mirror_zim" "$mirror_www/wikipedia_en_100_mini_2026-01.zim" || fail "could not stage the mirror ZIM"
  mirror_state=running
fi

say "starting services"
mirror_service=""
[ "$mirror_state" = "running" ] && mirror_service="zim-mirror"
/usr/bin/docker compose -p project-nomad -f "$PACKAGE_DIR/installer/compose.yaml" up -d --pull never admin mysql redis kiwix $mirror_service >/dev/null || fail "stack failed to start"

i=0
health=""
while [ "$i" -lt 120 ]; do
  sleep 5
  health=$(/usr/bin/docker exec nomad_admin curl -s http://localhost:8080/api/health 2>/dev/null || true)
  [ "$health" = '{"status":"ok"}' ] && break
  i=$((i + 1))
done

kiwix=$(/usr/bin/docker exec nomad_admin curl -s -o /dev/null -w '%{http_code}' http://nomad_kiwix:8080/ 2>/dev/null || true)

if [ "$health" != '{"status":"ok"}' ]; then
  say "REFUSED: admin health did not become ready"
  say "verdict=fail"
  exit 1
fi

if [ "$mirror_state" = "running" ]; then
  say "checking the local content mirror"
  mirror_check=$(/usr/bin/docker exec nomad_admin node -e 'const https=require("https");https.get("https://github.com/Crosstalk-Solutions/project-nomad/raw/refs/heads/main/install/wikipedia_en_100_mini_2026-01.zim",r=>{let n=0;r.on("data",c=>n+=c.length);r.on("end",()=>console.log(r.statusCode+" "+n));}).on("error",()=>console.log("error"));' 2>/dev/null || true)
  case "$mirror_check" in
    200\ [1-9]*) mirror_state=ready ;;
    *) mirror_state=failed ;;
  esac
  [ "$mirror_state" = "ready" ] || fail "the local content mirror did not serve the ZIM"
fi

content_services="none"
{
  say "NOMAD offline installation report"
  say "distro=${PRETTY_NAME:-unknown}"
  say "architecture=$(uname -m)"
  say "docker=$(/usr/bin/docker info --format '{{.ServerVersion}}')"
  say "admin_health=$health"
  say "admin_port=$NOMAD_ADMIN_PORT"
  say "kiwix_http=$kiwix"
  say "storage=$STORAGE"
  say "content=$content_state"
  say "images_verified=$images_verified"
  say "content_mirror=$mirror_state"
  say "collections=$collections_state"
  say "collections_indexed=$collections_indexed"
  say "services=admin,mysql,redis,kiwix"
  say "boundaries=disk-collector and updater excluded; stock NOMAD capabilities are installed from the Command Center using the placed content"
  say "verdict=pass"
} | tee "$REPORT"

[ "$kiwix" = "200" ] || fail "Kiwix did not answer"
