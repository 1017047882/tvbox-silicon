'use strict';
// 订阅与源的存储：文件持久化（容器 volume /app/data）+ 内存缓存。
// 客户端把订阅 URL 推送到服务端，服务端拉取并解析出 sites 列表；
// 订阅本身仍只在客户端配置，服务端只是执行器。

const fs = require('fs');
const path = require('path');
const { ERR } = require('./errors');

const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, '..', 'data');
const STORE_FILE = path.join(DATA_DIR, 'subscriptions.json');

// 内存态：{ subscriptions: [{ name, url, fetchedAt }], sites: [{key,name,type,api,ext,sourceUrl}] }
let state = { subscriptions: [], sites: [] };

function ensureDir() {
  fs.mkdirSync(DATA_DIR, { recursive: true });
}

function persist() {
  ensureDir();
  fs.writeFileSync(STORE_FILE, JSON.stringify(state, null, 2), 'utf8');
}

function loadFromDisk() {
  try {
    if (fs.existsSync(STORE_FILE)) {
      const raw = JSON.parse(fs.readFileSync(STORE_FILE, 'utf8'));
      if (raw && Array.isArray(raw.sites)) state = raw;
    }
  } catch (e) {
    // 损坏的存储文件不阻断启动，等待下一次导入覆盖
    console.warn('[subscription] 存储文件读取失败，忽略：', e.message);
  }
}

// 拉取并导入一个 TVBox 订阅。兼容 {"sites":[...]} 与裸数组两种形态。
async function importSubscription(url, fetchImpl) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 15000);
  let resp;
  try {
    resp = await fetchImpl(url, { signal: ctrl.signal });
  } catch (e) {
    clearTimeout(timer);
    throw ERR.fetchSubscribe(e.name === 'AbortError' ? '订阅拉取超时' : `订阅拉取失败：${e.message}`);
  }
  clearTimeout(timer);
  if (!resp.ok) throw ERR.fetchSubscribe(`订阅地址返回 HTTP ${resp.status}`);

  let body;
  try {
    body = JSON.parse(await resp.text());
  } catch (e) {
    throw ERR.subscribeParse('订阅不是合法 JSON');
  }
  const sites = Array.isArray(body) ? body : body.sites;
  if (!Array.isArray(sites) || sites.length === 0) {
    throw ERR.subscribeParse('订阅中没有 sites 列表');
  }

  const clean = sites
    .filter((s) => s && s.key && s.api)
    .map((s) => ({
      key: String(s.key),
      name: String(s.name || s.key),
      type: Number(s.type || 0),
      api: String(s.api),
      ext: s.ext ? String(s.ext) : undefined,
      sourceUrl: url,
    }));

  state.subscriptions = state.subscriptions.filter((s) => s.url !== url);
  state.subscriptions.push({ name: body.name || url, url, fetchedAt: new Date().toISOString() });
  state.sites = state.sites.filter((s) => s.sourceUrl !== url).concat(clean);
  persist();
  return clean.length;
}

function listSites() {
  return state.sites.map((s) => ({ key: s.key, name: s.name, type: s.type, api: s.api }));
}

function getSite(key) {
  const site = state.sites.find((s) => s.key === key);
  if (!site) throw ERR.notFound(`源不存在：${key}`);
  return site;
}

module.exports = { importSubscription, listSites, getSite, loadFromDisk, DATA_DIR };
