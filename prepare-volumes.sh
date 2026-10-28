#!/usr/bin/env bash
# 准备 danmu 多实例部署（全新建）：创建 volumes、生成 .env、初始化 MySQL 三库
# 用法：在服务器 /opt/apps/danmu-multi/ 执行  bash prepare-volumes.sh
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'

COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"
MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-rikei@1234}"
MYSQL_USER="${MYSQL_USER:-danmuapi}"
MYSQL_PASSWORD="${MYSQL_PASSWORD:-rikei@1234}"

echo "==> 检查 Docker ..."
docker info >/dev/null 2>&1 || { echo -e "${RED}Docker 未运行，请先启动 Docker${NC}"; exit 1; }

if [ ! -f "$COMPOSE_FILE" ]; then
  echo -e "${RED}未找到 $COMPOSE_FILE，请在包含 compose 文件的目录运行${NC}"; exit 1
fi

# ---------------------------------------------------------------------------
# 1. 创建 external volumes（若不存在）
# ---------------------------------------------------------------------------
echo "==> 创建 external volumes（若不存在）..."
VOLUMES=(danmu_multi_server_app_data_1 danmu_multi_server_app_data_2 danmu_multi_server_app_data_3 danmu_multi_server_db_data)
for v in "${VOLUMES[@]}"; do
  if docker volume inspect "$v" >/dev/null 2>&1; then
    echo "  [skip] $v 已存在"
  else
    docker volume create "$v" >/dev/null
    echo -e "  ${GREEN}[ok]${NC}   $v 已创建"
  fi
done

