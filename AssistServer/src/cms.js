'use strict';
// CMS 采集源适配层（苹果CMS V10：type 0 = XML API，type 1 = JSON API）。
// 本层只做 HTTP 转发与结构归一，不执行任何插件代码；JS/JAR/Python/Node
// 运行时类源的执行属 P2（复用上游 Runtime hosts）。
//
// 归一化输出（客户端唯一需要理解的形态）：
//   home     → { classes: [{ type_id, type_name }] }
//   category → { page, pagecount, list: [{ id, name, pic, remark }] }
//   detail   → { vod: { id, name, pic, play_groups: [{ flag, episodes: [{ name, url }] }] } }
//   search   → { list: [...] }

const { XMLParser } = require('fast-xml-parser');
const { ERR } = require('./errors');

const XML_OPTS = {
  ignoreAttributes: false,
  attributeNamePrefix: '@_',
  parseTagValue: false,
  parseAttributeValue: false,
  trimValues: true,
};
const parser = new XMLParser(XML_OPTS);

const UPSTREAM_TIMEOUT_MS = Number(process.env.UPSTREAM_TIMEOUT_MS || 10000);
const PER_SITE_CONCURRENCY = Number(process.env.PER_SITE_CONCURRENCY || 2);
const PER_SITE_QUEUE_MAX = Number(process.env.PER_SITE_QUEUE_MAX || 8);

// 极简每源信号量：限制单源并发与排队深度，避免上游被打爆（方案 4.2）。
const semaphores = new Map(); // key → { active, queue: [] }

function withSiteSlot(key, fn) {
  let sem = semaphores.get(key);
  if (!sem) {
    sem = { active: 0, queue: [] };
    semaphores.set(key, sem);
  }
  return new Promise((resolve, reject) => {
    const start = () => {
      sem.active += 1;
      fn().then(resolve, reject).finally(() => {
        sem.active -= 1;
        if (sem.queue.length > 0) sem.queue.shift()();
      });
    };
    if (sem.active < PER_SITE_CONCURRENCY) {
      start();
    } else if (sem.queue.length < PER_SITE_QUEUE_MAX) {
      sem.queue.push(start);
    } else {
      reject(ERR.upstream('该源任务队列已满，请稍后重试'));
    }
  });
}

async function fetchUpstream(url) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), UPSTREAM_TIMEOUT_MS);
  let resp;
  try {
    resp = await fetch(url, {
      signal: ctrl.signal,
      headers: { 'User-Agent': 'Mozilla/5.0 (YingxiaAssist/0.1)' },
    });
  } catch (e) {
    clearTimeout(timer);
    throw e.name === 'AbortError' ? ERR.timeout() : ERR.upstream(e.message);
  }
  clearTimeout(timer);
  if (!resp.ok) throw ERR.upstream(`源站返回 HTTP ${resp.status}`);
  return resp.text();
}

// ---- 播放地址解析："第01集$url1#第02集$url2" → episodes ----
function parsePlayUrl(raw) {
  const episodes = [];
  if (!raw) return episodes;
  for (const item of String(raw).split('#')) {
    const idx = item.indexOf('$');
    if (idx <= 0) continue;
    episodes.push({ name: item.slice(0, idx), url: item.slice(idx + 1) });
  }
  return episodes;
}

function playGroups(from, urls) {
  const flags = String(from || '').split('$$$').filter(Boolean);
  const groups = String(urls || '').split('$$$').filter(Boolean);
  const out = [];
  for (let i = 0; i < groups.length; i++) {
    out.push({ flag: flags[i] || `线路${i + 1}`, episodes: parsePlayUrl(groups[i]) });
  }
  return out;
}

// ---- XML 形态 ----
function xmlClasses(rss) {
  const tys = rss.class && rss.class.ty ? rss.class.ty : [];
  return (Array.isArray(tys) ? tys : [tys]).map((t) => ({ type_id: String(t['@_id']), type_name: String(t['#text'] || '') }));
}

function xmlVideos(rss) {
  const list = rss.list || {};
  const videos = list.video ? (Array.isArray(list.video) ? list.video : [list.video]) : [];
  return {
    page: Number(list['@_page'] || 1),
    pagecount: Number(list['@_pagecount'] || 1),
    videos: videos.map((v) => ({
      id: String(v.id || ''),
      name: String(v.name || ''),
      pic: String(v.pic || ''),
      remark: String(v.note || ''),
      groups: v.dl && v.dl.dd ? playGroups('', '') : [],
      dl: v.dl || null,
    })),
  };
}

function xmlDetailVod(rss) {
  const { videos } = xmlVideos(rss);
  if (videos.length === 0) throw ERR.parse('详情为空');
  const v = videos[0];
  const dds = v.dl && v.dl.dd ? (Array.isArray(v.dl.dd) ? v.dl.dd : [v.dl.dd]) : [];
  return {
    id: v.id,
    name: v.name,
    pic: v.pic,
    play_groups: dds.map((dd) => ({ flag: String(dd['@_flag'] || ''), episodes: parsePlayUrl(dd['#text']) })),
  };
}

// ---- JSON 形态 ----
function jsonClasses(body) {
  return (body.class || []).map((c) => ({ type_id: String(c.type_id), type_name: String(c.type_name || '') }));
}

function jsonList(body) {
  return {
    page: Number(body.page || 1),
    pagecount: Number(body.pagecount || 1),
    videos: (body.list || []).map((v) => ({
      id: String(v.vod_id || ''),
      name: String(v.vod_name || ''),
      pic: String(v.vod_pic || ''),
      remark: String(v.vod_remarks || ''),
      dl: { from: v.vod_play_from, urls: v.vod_play_url },
    })),
  };
}

function jsonDetailVod(body) {
  const { videos } = jsonList(body);
  if (videos.length === 0) throw ERR.parse('详情为空');
  const v = videos[0];
  return {
    id: v.id,
    name: v.name,
    pic: v.pic,
    play_groups: playGroups(v.dl.from, v.dl.urls),
  };
}

// ---- 对外接口 ----
async function home(site) {
  return withSiteSlot(site.key, async () => {
    if (site.type === 0) {
      const rss = parser(await fetchUpstream(site.api + '?ac=videolist'));
      return { classes: xmlClasses(rss.rss || rss) };
    }
    const body = JSON.parse(await fetchUpstream(site.api + '?ac=list'));
    return { classes: jsonClasses(body) };
  });
}

async function category(site, tid, pg) {
  return withSiteSlot(site.key, async () => {
    if (site.type === 0) {
      const rss = parser(await fetchUpstream(`${site.api}?ac=videolist&t=${encodeURIComponent(tid)}&pg=${pg}`));
      const { page, pagecount, videos } = xmlVideos(rss.rss || rss);
      return { page, pagecount, list: videos.map((v) => ({ id: v.id, name: v.name, pic: v.pic, remark: v.remark })) };
    }
    const body = JSON.parse(await fetchUpstream(`${site.api}?ac=list&t=${encodeURIComponent(tid)}&pg=${pg}`));
    const { page, pagecount, videos } = jsonList(body);
    return { page, pagecount, list: videos.map((v) => ({ id: v.id, name: v.name, pic: v.pic, remark: v.remark })) };
  });
}

async function detail(site, ids) {
  return withSiteSlot(site.key, async () => {
    if (site.type === 0) {
      const rss = parser(await fetchUpstream(`${site.api}?ac=videodetail&ids=${encodeURIComponent(ids)}`));
      return { vod: xmlDetailVod(rss.rss || rss) };
    }
    const body = JSON.parse(await fetchUpstream(`${site.api}?ac=detail&ids=${encodeURIComponent(ids)}`));
    return { vod: jsonDetailVod(body) };
  });
}

async function search(site, wd) {
  return withSiteSlot(site.key, async () => {
    if (site.type === 0) {
      const rss = parser(await fetchUpstream(`${site.api}?ac=videolist&wd=${encodeURIComponent(wd)}`));
      const { videos } = xmlVideos(rss.rss || rss);
      return { list: videos.map((v) => ({ id: v.id, name: v.name, pic: v.pic, remark: v.remark })) };
    }
    const body = JSON.parse(await fetchUpstream(`${site.api}?ac=list&wd=${encodeURIComponent(wd)}`));
    const { videos } = jsonList(body);
    return { list: videos.map((v) => ({ id: v.id, name: v.name, pic: v.pic, remark: v.remark })) };
  });
}

module.exports = { home, category, detail, search };
