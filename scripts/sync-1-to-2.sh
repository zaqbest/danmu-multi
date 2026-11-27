#!/usr/bin/env bash
# 将 danmu-multi-1 (danmuapi1 / app_data_1) 完整恢复到 danmu-multi-2 (danmuapi2 / app_data_2)
# 参考 scripts/restore.sh 逻辑，但数据源来自运行中的 multi-1 而非备份目录。
#
# 用法:
#   chmod +x scripts/sync-1-to-2.sh
#   ./scripts/sync-1-to-2.sh
#
# 注意:
#   - 该操作会覆盖 multi-2 的数据库 danmuapi2 及 app config 卷 app_data_2。
#   - 执行期间 multi-2 服务会被短暂停止。
set -euo pipefail
cd "$(dirname "$0")/.."   # project root (danmu-multi/)

MYSQL_CONTAINER=${MYSQL_CONTAINER:-danmu-multi-mysql}
REDIS_CONTAINER=${REDIS_CONTAINER:-danmu-multi-redis-single}
SOURCE_SERVER=danmu-multi-server-1
TARGET_SERVER=danmu-multi-server-2
SOURCE_DB=danmuapi1
TARGET_DB=danmuapi2
SOURCE_VOLUME=danmu_multi_server_app_data_1
TARGET_VOLUME=danmu_multi_server_app_data_2

TAR_IMAGE=registry.cn-hangzhou.aliyuncs.com/zaqbest/ubuntu:22.04

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# ---- 探测 compose 命令 ----
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  echo "未找到 docker compose 或 docker-compose 命令" >&2
  exit 1
fi

# ---- 确保 mysql & redis 运行 ----
log "启动 mysql & redis（如未运行）"
"${COMPOSE[@]}" up -d "$MYSQL_CONTAINER" "$REDIS_CONTAINER"

log "等待 mysql 变为 healthy"
for _ in $(seq 1 60); do
  status=$(docker inspect "$MYSQL_CONTAINER" --format '{{.State.Health.Status}}' 2>/dev/null || echo starting)
  [[ "$status" == "healthy" ]] && break
  sleep 2
done
[[ "${status:-}" == "healthy" ]] || { echo "mysql 未能变为 healthy" >&2; exit 1; }

MYSQL_ROOT_PASSWORD=$(docker exec "$MYSQL_CONTAINER" printenv MYSQL_ROOT_PASSWORD)

# ---- 停止目标服务器（避免 DB 连接和 volume 占用）----
log "停止目标服务器 $TARGET_SERVER"
"${COMPOSE[@]}" stop "$TARGET_SERVER" >/dev/null 2>&1 || true

# ---- 1. 数据库恢复：导出 danmuapi1 -> 导入 danmuapi2 ----
log "导出数据库 $SOURCE_DB 并恢复到 $TARGET_DB"

docker exec "$MYSQL_CONTAINER" \
  sh -c "MYSQL_PWD='$MYSQL_ROOT_PASSWORD' mysqldump -uroot \
    --single-transaction --triggers --hex-blob \
    '$SOURCE_DB'" | gzip > /tmp/danmu_sync_1_to_2.sql.gz

log "  重建目标数据库 $TARGET_DB"
docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_ROOT_PASSWORD" \
  -e "DROP DATABASE IF EXISTS \`$TARGET_DB\`; CREATE DATABASE \`$TARGET_DB\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"

log "  导入 SQL 到 $TARGET_DB"
zcat /tmp/danmu_sync_1_to_2.sql.gz | docker exec -i "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_ROOT_PASSWORD" "$TARGET_DB"

rm -f /tmp/danmu_sync_1_to_2.sql.gz
log "  数据库恢复完成"

# ---- 2. App 配置卷恢复：app_data_1 -> app_data_2 ----
log "恢复配置卷 $SOURCE_VOLUME -> $TARGET_VOLUME"

# 确保目标卷存在
docker volume inspect "$TARGET_VOLUME" >/dev/null 2>&1 || docker volume create "$TARGET_VOLUME"

docker run --rm \
  -v "$SOURCE_VOLUME:/source:ro" \
  -v "$TARGET_VOLUME:/target" \
  "$TAR_IMAGE" \
  sh -c "rm -rf /target/* /target/.[!.]* /target/..?* 2>/dev/null; cp -a /source/. /target/"

log "  配置卷恢复完成"

# ---- 3. 启动目标服务器 ----
log "启动 $TARGET_SERVER"
"${COMPOSE[@]}" up -d "$TARGET_SERVER"

log "================================================"
log "同步完成：$SOURCE_DB -> $TARGET_DB"
log "             $SOURCE_VOLUME -> $TARGET_VOLUME"
log "请访问 multi-2 管理界面验证数据是否正常。"