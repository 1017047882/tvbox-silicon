# Yingxia 辅助服务（AssistServer）

面向局域网的薄 HTTP 网关：为 iOS 10.3 旧版客户端（Yingxia Legacy）执行"跑不动的源逻辑"。
P1 范围：订阅导入 + CMS 采集源（苹果CMS V10，type 0 XML / type 1 JSON）归一接口。
P2 将接入 JS/JAR/Python/Node 运行时（复用上游 Runtime hosts）。

## 架构分层（重要）

客户端按源类型自动分级，**服务端关闭不影响直连能力**：

| 分级 | 源类型 | 执行位置 |
| --- | --- | --- |
| Tier 0 直连 | CMS type 0/1、M3U/TXT 直播、直链 m3u8/mp4 | **客户端内置解析**，服务端关闭照常使用 |
| Tier 1 辅助 | JS/drpy、JAR、Python、Node/CatPaw（P2 接入） | 服务端执行 |

客户端与本服务使用同一套归一化数据模型（classes / category / detail.play_groups）。
本服务的 CMS 适配层额外提供：聚合搜索调度、结果缓存、老设备 TLS 握手兜底（服务端转发）。

## 接口约定

| 方法 | 路径 | 说明 | 成功返回 |
| --- | --- | --- | --- |
| GET | `/health` | 存活探测 | `{ok:true, version}` |
| POST | `/api/subscriptions` | 导入订阅 `{url}` | `{ok, imported}` |
| GET | `/api/sites` | 已导入的源列表 | `{sites:[{key,name,type}]}` |
| GET | `/api/sites/:key/home` | 分类列表 | `{classes:[{type_id,type_name}]}` |
| GET | `/api/sites/:key/category?tid=&pg=` | 分类内容分页 | `{page,pagecount,list:[{id,name,pic,remark}]}` |
| GET | `/api/sites/:key/detail?ids=` | 详情与选集（含直链播放地址） | `{vod:{id,name,pic,play_groups:[{flag,episodes:[{name,url}]}]}}` |
| GET | `/api/sites/:key/search?wd=` | 搜索 | `{list:[...]}` |

错误统一为 HTTP 4xx/5xx + `{error:{code,message,retryable}}`；`code ∈ {timeout, upstream, parse, not_found, bad_request, subscribe_fetch, subscribe_parse, internal}`，客户端按 `retryable` 决定重试入口。

边界参数（环境变量可调）：上游超时 10s；每源并发 2、排队上限 8，队满返回 `upstream` 可重试错误。

## 飞牛 NAS（fnOS）部署

1. 把 `AssistServer/` 目录上传到 NAS（如 `/vol1/1000/yingxia/assist`）。
2. fnOS 的 Docker → Compose → 新建，导入本目录 `docker-compose.yml`，启动。
3. 验证（在 NAS 的 SSH 或局域网任一机器）：

```sh
curl http://<NAS地址>:8787/health
curl -X POST http://<NAS地址>:8787/api/subscriptions -H 'Content-Type: application/json' \
     -d '{"url":"https://你的订阅地址/box.json"}'
curl http://<NAS地址>:8787/api/sites
```

4. 防火墙放行 8787 端口（仅局域网）。

## Windows 备用节点

Windows 上装 Docker Desktop 后，同目录 `docker compose up -d --build` 即可，端口同样 8787。
建议 NAS 与 Windows 用固定内网 IP，客户端在设置页填当前节点的 `http://IP:8787`。

## 安全边界（方案 6）

- 无鉴权，**仅限局域网**，不要暴露公网；如需跨网段先加反代 + Token。
- 日志只记方法、路径与耗时，不记录查询参数（订阅凭据/敏感链接不入日志）。
- 媒体只透传直链地址给客户端播放；缓存结果不含凭据。
