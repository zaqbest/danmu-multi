---
name: danmu-multi2-to-multi1-import
description: 从 danmu-multi-2 导入缺失作品到 danmu-multi-1，包含检查差异、补全元数据（图片/年份/集数）和导入弹幕的完整流程。
version: 1.0.0
---

# 从 danmu-multi-2 导入缺失作品到 danmu-multi-1

本 Skill 用于将 danmu-multi-2 中有但 danmu-multi-1 中没有的作品完整导入，包括：
1. 比较两端媒体库，找出 multi-2 独有的作品
2. 为新作品补全封面图片、年份、集数等元数据
3. 为新作品添加弹幕数据源
4. 逐集导入弹幕（通过 URL 导入）

## 输入参数

| 参数 | 类型 | 说明 | 必填 |
|------|------|------|------|
| `multi2_only` | `boolean` | 是否只处理 multi-2 独有作品（不处理两端共有的） | 否，默认 true |

## 前置条件

- danmu-multi-1 和 danmu-multi-2 MCP 工具均已连接并正常
- multi-2 中已有目标作品及其弹幕源
- multi-1 中可用的弹幕源（bilibili、tencent、iqiyi、youku 等）已启用

## 执行步骤

### 步骤 0：检查 multi-2 弹幕源启用状态

调用 `danmu-multi-2__get_all_scraper_configs_api_control_scrapers_get`，确认需要使用的源（如 bilibili、tencent、iqiyi、youku 等）的 `isEnabled` 为 `true`。若关键源未启用，先通过 `danmu-multi-2__update_scraper_config_api_control_scrapers__provider__put` 启用后再继续。

### 步骤 1：获取两端媒体库列表

分别调用 multi-1 和 multi-2 的媒体库接口，获取所有作品。

- `danmu-multi-1__get_library_api_control_library_get`
- `danmu-multi-2__get_library_api_control_library_get`

### 步骤 2：比较差异，找出 multi-2 独有作品

按标题匹配两端作品，找出 multi-2 中有但 multi-1 中没有的作品。

### 步骤 3：获取 multi-2 独有作品的详细信息

对于每个独有作品，调用 multi-2 的：
- `danmu-multi-2__get_anime_details_api_control_library_an_8d4070c9` — 获取图片、年份等元数据
- `danmu-multi-2__get_anime_sources_api_control_library_an_840c792f` — 获取数据源（providerName、sourceId、mediaId）
- `danmu-multi-2__get_source_episodes_api_control_library__2f960f3b` — 获取每个源的分集列表（episodeIndex、sourceUrl）

### 步骤 4：在 multi-1 中创建作品条目

调用 `danmu-multi-1__create_anime_entry_api_control_library_anime_post`，传入：
- `title`：作品标题
- `type`：tv_series 或 movie
- `season`：季数
- `year`：年份（可选）

记录返回的 `animeId`。

### 步骤 5：在 multi-1 中添加弹幕数据源

调用 `danmu-multi-1__add_source_api_control_library_anime__an_3ceb8cf6`，传入：
- `animeId`：步骤 4 返回的 ID
- `providerName`：来自 multi-2 的源名称（如 bilibili、tencent）
- `mediaId`：来自 multi-2 源的媒体 ID（可从 sourceUrl 提取）

记录返回的 `sourceId`。

### 步骤 6：补全元数据（图片、年份、集数）

**重要**：`edit_anime` 接口必须显式传 `aliasLocked: false`，否则会因 `alias_locked` 字段 NOT NULL 约束返回 500 错误。

调用 `danmu-multi-1__edit_anime_api_control_library_anime__an_04fe0333`，传入：
- `animeId`
- `title`、`type`、`season`
- `year`
- `episodeCount`
- `imageUrl`：来自 multi-2 的图片地址
- `aliasLocked`: `false`

### 步骤 7：导入弹幕

对每个分集，调用 `danmu-multi-1__url_import_api_control_import_url_post`，传入：
- `sourceId`：步骤 5 返回的 ID
- `episode_index`：分集序号
- `url`：来自 multi-2 的 sourceUrl
- `title`：分集标题（可选）

任务提交后，调用 `danmu-multi-1__get_task_status_api_control_tasks__taskId__get` 查询任务状态，直到 `status` 为 `已完成`。

### 步骤 8：验证弹幕导入

调用 `danmu-multi-1__get_source_episodes_api_control_library__1657e5d0` 确认分集已创建，`commentCount` > 0。

调用 `danmu-multi-1__get_danmaku_api_control_danmaku__episodeId__get` 读取弹幕内容，确认可正常读取。

## 已知注意事项

1. **`aliasLocked` 必填**：`edit_anime` 接口若不传 `aliasLocked: false`，会因数据库 `alias_locked` 字段 NOT NULL 约束返回 500 Internal Server Error。
2. **图片不影响弹幕**：即使图片补全失败，弹幕导入和观看不受影响。
3. **任务异步**：`url_import` 提交后为后台任务，需轮询 `get_task_status` 确认完成。
4. **分集逐个导入**：每个分集需要单独调用 `url_import`，无法批量。

## 示例调用顺序（以三国演义为例）

```text
1. get_library (multi-1)        → 确认三国演义不存在
2. get_library (multi-2)        → 确认三国演义存在 (animeId 2)
3. get_anime_details (multi-2)  → imageUrl, year
4. get_anime_sources (multi-2)  → sourceId 3, providerName bilibili
5. get_source_episodes (multi-2)→ episodeIndex 1-6, sourceUrl
6. create_anime_entry (multi-1) → animeId 71
7. add_source (multi-1)         → sourceId 48
8. edit_anime (multi-1)         → imageUrl, year=1994, episodeCount=4, aliasLocked=false
9. url_import (multi-1) ×4集    → 导入第1、2、5、6集弹幕
10. get_task_status             → 确认所有任务已完成
```
