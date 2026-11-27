#!/usr/bin/env bash
# Backup danmu-multi stack: MySQL databases (structure + data) + app config volumes.
# The raw db_data volume is intentionally excluded — the SQL dumps are the
# database backup. Usage: ./backup.sh [backup_root_dir]   (default: ./backups)
set -euo pipefail
cd "$(dirname "$0")/.."   # project root (danmu-multi/)

MYSQL_CONTAINER=${MYSQL_CONTAINER:-danmu-multi-mysql}
REDIS_CONTAINER=${REDIS_CONTAINER:-danmu-multi-redis-single}
DBS=(danmuapi1 danmuapi2)
VOLUMES=(
  danmu_multi_server_app_data_1
  danmu_multi_server_app_data_2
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
    sh -c "MYSQL_PWD='$MYSQL_ROOT_PASSWORD' mysqldump -uroot \
      --single-transaction --triggers --hex-blob \
      '$db'" | gzip > "$DEST/mysql/$db.sql.gz"
  log "  -> mysql/$db.sql.gz ($(du -h "$DEST/mysql/$db.sql.gz" | cut -f1))"
done

# ---- 2. Volume backups (tar via a cached base image, no extra pull) ----
TAR_IMAGE=registry.cn-hangzhou.aliyuncs.com/zaqbest/ubuntu:22.04
for vol in "${VOLUMES[@]}"; do
  if docker volume inspect "$vol" >/dev/null 2>&1; then
    if docker run --rm -v "$vol:/data:ro" -v "$DEST/volumes:/backup" "$TAR_IMAGE" \
      sh -c "tar czf '/backup/$vol.tar.gz' -C /data ."; then
      log "  -> volumes/$vol.tar.gz ($(du -h "$DEST/volumes/$vol.tar.gz" | cut -f1))"
    else
      rc=$?
      if [ "$rc" -eq 1 ]; then
        log "  !! volume $vol had files changed during read (tar exit 1), kept partial backup"
      else
        log "  !! volume $vol backup failed (tar exit $rc)"
        exit "$rc"
      fi
    fi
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
