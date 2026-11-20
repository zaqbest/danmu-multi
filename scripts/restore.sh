#!/usr/bin/env bash
# Restore danmu-multi stack from a backup created by backup.sh.
# Usage: ./restore.sh [backup_dir]        (default: latest under ./backups)
# Env:   RESTORE_DB_DATA_VOLUME=1          also restore the raw MySQL data volume
#        (then SQL dumps are skipped; mysql data dir is replaced entirely)
set -euo pipefail
cd "$(dirname "$0")/.."   # project root (danmu-multi/)

MYSQL_CONTAINER=${MYSQL_CONTAINER:-danmu-multi-mysql}
REDIS_CONTAINER=${REDIS_CONTAINER:-danmu-multi-redis-single}
SERVERS=(danmu-multi-server-1 danmu-multi-server-2 danmu-multi-server-3)
DBS=(danmuapi1 danmuapi2 danmuapi3)
COMPOSE=(docker compose)

if [[ $# -ge 1 ]]; then
  BACKUP_DIR=$1
else
  BACKUP_DIR=$(ls -1d ./backups/*/ 2>/dev/null | sort | tail -1 | sed 's:/$::')
fi
[[ -n "${BACKUP_DIR:-}" && -d "$BACKUP_DIR" ]] || { echo "No backup found. Usage: $0 [backup_dir]" >&2; exit 1; }
[[ -f "$BACKUP_DIR/manifest.txt" ]] || echo "!! warning: $BACKUP_DIR has no manifest.txt"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
confirm() {
  read -r -p "$1 [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }
}

confirm "Restore from $BACKUP_DIR ? This OVERWRITES current data."

TAR_IMAGE=$(docker inspect "$MYSQL_CONTAINER" --format '{{.Config.Image}}' 2>/dev/null \
  || docker inspect "$REDIS_CONTAINER" --format '{{.Config.Image}}')

# ---- ensure mysql & redis are up (needed for credentials / import) ----
log "Starting mysql & redis"
"${COMPOSE[@]}" up -d "$MYSQL_CONTAINER" "$REDIS_CONTAINER"

log "Waiting for mysql to become healthy"
for _ in $(seq 1 60); do
  status=$(docker inspect "$MYSQL_CONTAINER" --format '{{.State.Health.Status}}' 2>/dev/null || echo starting)
  [[ "$status" == "healthy" ]] && break
  sleep 2
done
[[ "${status:-}" == "healthy" ]] || { echo "mysql did not become healthy" >&2; exit 1; }

MYSQL_ROOT_PASSWORD=$(docker exec "$MYSQL_CONTAINER" printenv MYSQL_ROOT_PASSWORD)

# ---- stop app servers (they hold DB connections / app config volumes) ----
log "Stopping app servers"
"${COMPOSE[@]}" stop "${SERVERS[@]}" >/dev/null 2>&1 || true

restore_volume() {
  local vol=$1 tar=$2
  [[ -f "$tar" ]] || { log "  !! $tar not found, skipped"; return; }
  docker volume inspect "$vol" >/dev/null 2>&1 || docker volume create "$vol" >/dev/null
  docker run --rm -v "$vol:/data" -v "$BACKUP_DIR/volumes:/backup:ro" "$TAR_IMAGE" \
    sh -c "rm -rf /data/* /data/.[!.]* /data/..?* 2>/dev/null; tar xzf '/backup/$vol.tar.gz' -C /data"
  log "  -> restored volume $vol"
}

# ---- database restore ----
if [[ "${RESTORE_DB_DATA_VOLUME:-0}" == "1" ]]; then
  log "RESTORE_DB_DATA_VOLUME=1: replacing raw mysql data volume (SQL dumps skipped)"
  "${COMPOSE[@]}" stop "$MYSQL_CONTAINER" >/dev/null
  restore_volume danmu_multi_server_db_data "$BACKUP_DIR/volumes/danmu_multi_server_db_data.tar.gz"
  "${COMPOSE[@]}" up -d "$MYSQL_CONTAINER"
  for _ in $(seq 1 60); do
    status=$(docker inspect "$MYSQL_CONTAINER" --format '{{.State.Health.Status}}' 2>/dev/null || echo starting)
    [[ "$status" == "healthy" ]] && break
    sleep 2
  done
else
  log "Importing SQL dumps"
  for db in "${DBS[@]}"; do
    gz="$BACKUP_DIR/mysql/$db.sql.gz"
    [[ -f "$gz" ]] || { log "  !! $gz not found, skipped"; continue; }
    log "  -> $db"
    docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_ROOT_PASSWORD" \
      -e "DROP DATABASE IF EXISTS \`$db\`; CREATE DATABASE \`$db\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    zcat "$gz" | docker exec -i "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$db"
  done
fi

# ---- volume restore: app config volumes (redis is not backed up) ----
log "Restoring app config volumes"
for i in 1 2 3; do
  restore_volume "danmu_multi_server_app_data_$i" "$BACKUP_DIR/volumes/danmu_multi_server_app_data_$i.tar.gz"
done
# NOTE: danmu_multi_server_db_data volume is intentionally NOT restored here —
# the SQL dumps above already contain the database state, and overwriting the
# raw datadir while mysqld is running would corrupt it. Use
# RESTORE_DB_DATA_VOLUME=1 for a full raw-volume restore instead.

# ---- bring everything back up ----
log "Starting redis & app servers"
"${COMPOSE[@]}" up -d "$REDIS_CONTAINER" "${SERVERS[@]}"
log "Restore complete."
