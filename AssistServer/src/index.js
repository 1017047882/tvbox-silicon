'use strict';
// Yingxia 辅助服务入口（方案 P1：最小辅助链路）。
// 面向局域网的薄 HTTP 网关：订阅导入 + CMS 采集源归一接口。
// 安全边界：无鉴权，仅限局域网使用；日志不记录凭据与带敏感参数的完整链接（方案 6）。

const express = require('express');
const { ERR, sendError } = require('./errors');
const subscription = require('./subscription');
const cms = require('./cms');

const PORT = Number(process.env.PORT || 8787);
const VERSION = '0.1.0';

subscription.loadFromDisk();
const app = express();
app.use(express.json({ limit: '2mb' }));

// 轻量请求日志：只记方法、路径与耗时，不记查询参数（避免敏感链接进日志）。
app.use((req, res, next) => {
  const started = Date.now();
  res.on('finish', () => {
    console.log(`${new Date().toISOString()} ${req.method} ${req.path} -> ${res.statusCode} (${Date.now() - started}ms)`);
  });
  next();
});

app.get('/health', (req, res) => {
  res.json({ ok: true, version: VERSION });
});

// 导入订阅：{ url: "https://..." }。订阅在客户端配置，此处只拉取解析。
app.post('/api/subscriptions', async (req, res, next) => {
  try {
    const url = req.body && typeof req.body.url === 'string' ? req.body.url.trim() : '';
    if (!/^https?:\/\//.test(url)) throw ERR.badRequest('需要提供 http(s) 订阅地址');
    const count = await subscription.importSubscription(url, (u, opts) => fetch(u, opts));
    res.json({ ok: true, imported: count });
  } catch (e) {
    next(e);
  }
});

app.get('/api/sites', (req, res) => {
  res.json({ sites: subscription.listSites() });
});

app.get('/api/sites/:key/home', (req, res, next) => {
  try {
    cms.home(subscription.getSite(req.params.key)).then((r) => res.json(r)).catch(next);
  } catch (e) {
    next(e);
  }
});

app.get('/api/sites/:key/category', (req, res, next) => {
  try {
    const tid = String(req.query.tid || '1');
    const pg = Math.max(1, Number(req.query.pg || 1) || 1);
    cms.category(subscription.getSite(req.params.key), tid, pg).then((r) => res.json(r)).catch(next);
  } catch (e) {
    next(e);
  }
});

app.get('/api/sites/:key/detail', (req, res, next) => {
  try {
    const ids = String(req.query.ids || '');
    if (!ids) throw ERR.badRequest('需要 ids 参数');
    cms.detail(subscription.getSite(req.params.key), ids).then((r) => res.json(r)).catch(next);
  } catch (e) {
    next(e);
  }
});

app.get('/api/sites/:key/search', (req, res, next) => {
  try {
    const wd = String(req.query.wd || '').trim();
    if (!wd) throw ERR.badRequest('需要 wd 参数');
    cms.search(subscription.getSite(req.params.key), wd).then((r) => res.json(r)).catch(next);
  } catch (e) {
    next(e);
  }
});

// 兜底与错误封装
app.use((req, res) => {
  sendError(res, ERR.notFound(`路径不存在：${req.path}`));
});
app.use((err, req, res, next) => {
  sendError(res, err);
});

app.listen(PORT, '0.0.0.0', () => {
  console.log(`Yingxia assist server v${VERSION} listening on 0.0.0.0:${PORT}`);
});
