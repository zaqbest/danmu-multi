### git repo
https://github.com/l429609201/misaka_danmu_server

### danmu sources
https://github.com/l429609201/Misaka-Scraper-Resources
https://gitee.com/l429609201/Misaka-Scraper-Resources

###
https://gitee.com/l429609201/Misaka-Scraper-Resources/tree/v3.0.1 服务端需大于v2.9.0s

### 定时备份 (crontab)

备份脚本：`scripts/backup.sh`  
备份内容：MySQL 数据库逻辑备份（danmuapi1, danmuapi2）+ 应用配置卷（app_data_1, app_data_2）  
备份目录：默认 `./backups/<YYYYMMDD-HHMMSS>/`（脚本会自动切换到项目根目录）

#### 1. 赋予执行权限
```bash
chmod +x scripts/backup.sh
```

#### 2. 添加 crontab 任务
编辑 crontab：
```bash
crontab -e
```

添加以下内容（示例：每天凌晨 2 点执行，日志写入项目 logs 目录）：
```cron
PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

# Danmu-multi 每日定时备份
0 3 * * * /opt/danmu-multi/scripts/backup.sh >> /opt/danmu-multi/logs/backup.log 2>&1
```
