#!/usr/bin/env bash
# Backup danmu-multi stack: MySQL databases (structure + data) + app config volumes.
# The raw db_data volume is intentionally excluded — the SQL dumps are the
# database backup. Usage: ./backup.sh [backup_root_dir]   (default: ./backups)
set -euo pipefail
cd "$(dirname "$0")/.."   # project root (danmu-multi/)

MYSQL_CONTAINER=${MYSQL_CONTAINER:-danmu-multi-mysql}
REDIS_CONTAINER=${REDIS_CONTAINER:-danmu-multi-redis-single}
DBS=(danmuapi1 danmuapi2 danmuapi3)
VOLUMES=(
  danmu_multi_server_app_data_1
  danmu_multi_server_app_data_2
  danmu_multi_server_app_data_3
)

BACKUP_ROOT=${1:-./backups}
STAMP=$(date +%Y%m%d-%H%M%S)
DEST="$BACKUP_ROOT/$STAMP"
mkdir -p "$DEST/mysql" "$DEST/volumes"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# ---- credentials (read from running container, fallback to env) ----
if docker ps --format '{{.Names}}' | grep -qx "$MYSQL_CONTAINER"; then
  MYSQL_ROOT_PASSWORD=$(docker exec "$MYSQL_CONTAINER" printenv MYSQL_ROOT_PASSWORD)
else
  MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD env var required when mysql container is not running}
fi

# ---- 1. MySQL logical backup ----
log "Dumping databases: ${DBS[*]}"
for db in "${DBS[@]}"; do
  docker exec "$MYSQL_CONTAINER" \
    mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" \
      --single-transaction --triggers --hex-blob \
      "$db" | gzip > "$DEST/mysql/$db.sql.gz"
  log "  -> mysql/$db.sql.gz ($(du -h "$DEST/mysql/$db.sql.gz" | cut -f1))"
done

# ---- 2. Volume backups (tar via an already-pulled image, no extra pull) ----
TAR_IMAGE=$(docker inspect "$MYSQL_CONTAINER" --format '{{.Config.Image}}' 2>/dev/null \
  || docker inspect "$REDIS_CONTAINER" --format '{{.Config.Image}}')
log "Using image for tar: $TAR_IMAGE"
for vol in "${VOLUMES[@]}"; do
  if docker volume inspect "$vol" >/dev/null 2>&1; then
    docker run --rm -v "$vol:/data:ro" -v "$DEST/volumes:/backup" "$TAR_IMAGE" \
      sh -c "tar czf '/backup/$vol.tar.gz' -C /data ."
    log "  -> volumes/$vol.tar.gz ($(du -h "$DEST/volumes/$vol.tar.gz" | cut -f1))"
  else
    log "  !! volume $vol not found, skipped"
  fi
done

# ---- manifest ----
{
  echo "backup_time=$(date -Iseconds)"
  echo "databases=${DBS[*]}"
  echo "volumes=${VOLUMES[*]}"
  docker inspect "$MYSQL_CONTAINER" --format 'mysql_image={{.Config.Image}}' 2>/dev/null || true
  docker inspect "$REDIS_CONTAINER" --format 'redis_image={{.Config.Image}}' 2>/dev/null || true
} > "$DEST/manifest.txt"

log "Backup complete: $DEST"
