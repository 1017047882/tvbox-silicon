'use strict';
// CI 冒烟用假 CMS JSON 上游：模拟一个最小苹果CMS V10 站点（type 1）。
// 提供 /box.json（TVBox 订阅）与 /api.php?ac=...（CMS API），端口 8799。

const http = require('http');

const SUB = JSON.stringify({
  name: 'fixture',
  sites: [{ key: 'fixture', name: 'Fixture CMS', type: 1, api: 'http://127.0.0.1:8799/api.php' }],
});

const HOME = JSON.stringify({ class: [{ type_id: 1, type_name: '电影' }], list: [] });
const CATEGORY = JSON.stringify({
  page: 1,
  pagecount: 1,
  list: [{ vod_id: 101, vod_name: 'Fixture 影片', vod_pic: 'http://127.0.0.1:8799/pic.jpg', vod_remarks: 'HD' }],
});
const DETAIL = JSON.stringify({
  list: [{
    vod_id: 101,
    vod_name: 'Fixture 影片',
    vod_pic: 'http://127.0.0.1:8799/pic.jpg',
    vod_play_from: 'm3u8',
    vod_play_url: '第01集$http://fixture-vod.example.com/e1.m3u8#第02集$http://fixture-vod.example.com/e2.m3u8',
  }],
});
const SEARCH = JSON.stringify({
  page: 1,
  pagecount: 1,
  list: [{ vod_id: 101, vod_name: 'test Fixture 影片', vod_pic: '', vod_remarks: '' }],
});

const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  res.setHeader('Content-Type', 'application/json');
  let body = '{}';
  if (u.pathname === '/box.json') body = SUB;
  else if (u.pathname === '/api.php') {
    const ac = u.searchParams.get('ac');
    if (ac === 'list' && u.searchParams.get('wd')) body = SEARCH;
    else if (ac === 'list' && u.searchParams.get('t')) body = CATEGORY;
    else if (ac === 'list') body = HOME;
    else if (ac === 'detail') body = DETAIL;
  }
  res.end(body);
});

server.listen(8799, '127.0.0.1', () => console.log('fixture cms on 8799'));
