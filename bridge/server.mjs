// 本机真实取数桥接服务（性能优化版）。
// - 托管 Flutter Web 构建产物（同源）：gzip 压缩 + ETag/304 + Cache-Control + 内存缓存
// - /api/*：复用一个常驻工作标签页（不反复新建/关闭标签），事件无关的快速轮询，
//   识别到人机验证立即快速失败；登录态用 Cookie 直读（毫秒级），未登录直接返回 needLogin；
//   结果带内存缓存与并发合并，重复请求零等待。
import http from 'node:http';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const WEB = path.join(ROOT, 'build', 'web');
const CDP = 'http://127.0.0.1:9336';
const PORT = 8097;
const ORIGIN = 'https://www.2bulu.com';
const scripts = JSON.parse(fs.readFileSync(path.join(ROOT, '.bridge_scripts.json'), 'utf8'));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function parseJson(s) {
  if (s && typeof s === 'object') return s;
  try {
    return typeof s === 'string' ? JSON.parse(s) : null;
  } catch {
    return null;
  }
}

function cleanError(raw, fallback = '操作失败，请稍后重试') {
  let s = String(raw ?? '').trim();
  if (!s) return fallback;
  if (/<[a-z!/][^>]*>/i.test(s) || /%>|\u0000|\uFFFD/.test(s)) {
    if (/登录|登陆|login/i.test(s)) return '登录状态已失效，请重新登录';
    return fallback;
  }
  s = s.replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim();
  if (!s || s.length > 100) return fallback;
  if (/error|exception|undefined|typeerror|stack|fetch/i.test(s)) return fallback;
  return s;
}

function withTimeout(promise, ms, label = '操作') {
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${label}超时`)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

// ---------------------------------------------------------------- 常驻 CDP 工作页

class Worker {
  constructor() {
    this.tab = null;
    this.ws = null;
    this.send = null;
    this.pending = new Map();
    this.seq = 0;
    this.connecting = null;
  }

  async ensure() {
    if (this.ws && this.ws.readyState === 1 && this.send && this.tab) return;
    if (this.connecting) return this.connecting;
    this.connecting = (async () => {
      const tab = await withTimeout(
        fetch(`${CDP}/json/new?${encodeURIComponent('about:blank')}`, { method: 'PUT' }).then((r) => r.json()),
        6000,
        '连接取数浏览器',
      );
      const ws = new WebSocket(tab.webSocketDebuggerUrl);
      await withTimeout(
        new Promise((res, rej) => {
          ws.onopen = res;
          ws.onerror = () => rej(new Error('CDP 连接失败'));
        }),
        6000,
        '连接取数浏览器',
      );
      const pending = new Map();
      let seq = 0;
      const send = (method, params = {}, timeoutMs = 15000) =>
        new Promise((resolve, reject) => {
          const id = ++seq;
          const timer = setTimeout(() => {
            pending.delete(id);
            reject(new Error(`${method} 超时`));
          }, timeoutMs);
          pending.set(id, {
            resolve: (v) => { clearTimeout(timer); resolve(v); },
            reject: (e) => { clearTimeout(timer); reject(e); },
          });
          try {
            ws.send(JSON.stringify({ id, method, params }));
          } catch (e) {
            clearTimeout(timer);
            pending.delete(id);
            reject(e);
          }
        });
      ws.onmessage = (ev) => {
        let x;
        try { x = JSON.parse(typeof ev.data === 'string' ? ev.data : Buffer.from(ev.data).toString()); } catch { return; }
        if (x.id && pending.has(x.id)) {
          const p = pending.get(x.id);
          pending.delete(x.id);
          if (x.error) p.reject(new Error(x.error.message || 'CDP error'));
          else p.resolve(x.result);
        }
      };
      ws.onclose = () => {
        if (this.ws === ws) {
          this.ws = null;
          this.tab = null;
          this.send = null;
          for (const p of pending.values()) p.reject(new Error('CDP 连接已关闭'));
          pending.clear();
        }
      };
      this.tab = tab;
      this.ws = ws;
      this.send = send;
      this.seq = 0;
      await send('Page.enable').catch(() => {});
      await send('Runtime.enable').catch(() => {});
      await send('Network.enable').catch(() => {});
      // 避免后台标签页定时器节流 / 冻结（不抢用户焦点、不激活标签页）
      await send('Emulation.setFocusEmulationEnabled', { enabled: true }).catch(() => {});
      await send('Page.setWebLifecycleState', { state: 'active' }).catch(() => {});
    })().finally(() => {
      this.connecting = null;
    });
    return this.connecting;
  }

  async eval(js, awaitPromise = false, timeoutMs = 15000) {
    await this.ensure();
    const r = await withTimeout(
      this.send('Runtime.evaluate', {
        expression: js,
        returnByValue: true,
        awaitPromise,
        userGesture: true,
      }, timeoutMs),
      timeoutMs + 1000,
      '页面脚本执行',
    );
    if (!r || r.exceptionDetails) return null;
    return r.result?.value ?? null;
  }

  async navigate(url) {
    await this.ensure();
    // 已在目标页时不再重载：重载窗口期旧页面仍会通过 href/ready 校验，
    // 此时注入取数脚本会因导航中断而失败。
    try {
      const cur = await this.eval('location.href', false, 2000);
      if (cur && String(cur) === url) return;
    } catch { /* 读取失败时按需要导航处理 */ }
    await withTimeout(this.send('Page.navigate', { url }, 10000), 11000, '页面跳转');
  }

  /** 直接通过 CDP 读取两步路 Cookie，毫秒级判断登录态，无需加载页面。 */
  async cookies() {
    await this.ensure();
    const r = await withTimeout(this.send('Network.getCookies', { urls: [ORIGIN + '/'] }, 4000), 5000, '读取登录态');
    return r?.cookies || [];
  }
}

const worker = new Worker();

// 所有涉及工作页导航的操作串行执行；缓存命中不进入队列。
let chain = Promise.resolve();
function enqueue(fn) {
  const run = chain.then(fn, fn);
  chain = run.then(() => {}, () => {});
  return run;
}

// ---------------------------------------------------------------- 缓存与并发合并

function makeMemo(ttlMs, max = 200) {
  const map = new Map();
  return {
    get(key) {
      const e = map.get(key);
      if (!e) return null;
      if (Date.now() - e.at > ttlMs) {
        map.delete(key);
        return null;
      }
      return e.v;
    },
    set(key, v) {
      map.set(key, { v, at: Date.now() });
      while (map.size > max) map.delete(map.keys().next().value);
    },
  };
}

const searchCache = makeMemo(3 * 60 * 1000);
const detailCache = makeMemo(10 * 60 * 1000, 60);
const nearbyCache = makeMemo(3 * 60 * 1000, 60);
const inflight = new Map();

function memoized(cache, key, task, accept = (v) => v && !v.error) {
  const hit = cache.get(key);
  if (hit) return Promise.resolve(hit);
  if (inflight.has(key)) return inflight.get(key);
  const p = task()
    .then((v) => {
      if (accept(v)) cache.set(key, v);
      return v;
    })
    .finally(() => inflight.delete(key));
  inflight.set(key, p);
  return p;
}

// ---------------------------------------------------------------- 登录态

let authCache = null;
let authAt = 0;

async function readAuth(force = false) {
  if (!force && authCache && Date.now() - authAt < 1500) return authCache;
  try {
    const cookies = await worker.cookies();
    const byName = {};
    for (const c of cookies) byName[c.name] = c.value;
    let username = '';
    try { username = decodeURIComponent(byName.cookie_username || ''); } catch { username = byName.cookie_username || ''; }
    const logged = (!!byName.token && !!byName.utoken) || !!username;
    authCache = { cdp: true, logged, username };
    authAt = Date.now();
    return authCache;
  } catch (e) {
    return { cdp: false, logged: false, username: '', error: '取数浏览器未连接（请确认 Edge 调试窗口已启动）' };
  }
}

// ---------------------------------------------------------------- 页面身份校验

function hrefMatches(actualHref, targetUrl) {
  if (!actualHref) return false;
  try {
    const a = new URL(actualHref);
    const t = new URL(targetUrl);
    if (a.host !== t.host) return false;
    if (a.pathname !== t.pathname) return false;
    const tId = t.searchParams.get('trackId');
    if (tId) return a.searchParams.get('trackId') === tId;
    return true;
  } catch {
    return false;
  }
}

/** 自适应轮询间隔：先快后慢，结果一出现立刻返回。 */
function backoffIntervals(base = 70, cap = 320) {
  let delay = base;
  return () => {
    const d = delay;
    delay = Math.min(cap, Math.round(delay * 1.45));
    return d;
  };
}

// ---------------------------------------------------------------- 搜索

async function runSearch(keyword, page) {
  const kw = String(keyword || '').trim();
  const pageNum = Math.max(1, Number(page) || 1);
  const kwEnc = encodeURIComponent(encodeURIComponent(kw));
  const searchUrl = `${ORIGIN}/track/search-${kwEnc}.htm`;

  await worker.navigate(searchUrl);
  const started = Date.now();
  const nextDelay = backoffIntervals(60, 280);
  let challengeAt = 0;
  let emptyHits = 0;
  let state = null;

  while (Date.now() - started < 14000) {
    await sleep(nextDelay());
    const s = parseJson(await worker.eval(scripts.kSearchSnapshotJs, false, 4000));
    if (!s) continue;
    // 忽略上一页残留下来的快照：必须是当前关键词的 search/list 页
    const href = String(s.href || '');
    if (!/\/track\/(search|list)-/.test(href)) continue;
    if (!/\/track\/(search|list)-.*-----?\d*\.htm/i.test(href) && !href.includes('/track/search-')) continue;
    state = s;
    if (s.challenge) {
      if (!challengeAt) challengeAt = Date.now();
      // 真正的 JS 挑战通常 1~2 秒内自动跳转；长时间停留说明被拦截，立即失败
      if (s.loaded && Date.now() - challengeAt > 2200) {
        return { error: '两步路人机验证未通过，请在浏览器窗口完成验证后重试', code: 'challenge' };
      }
      continue;
    }
    challengeAt = 0;
    if (s.error) return { error: cleanError(s.error, '搜索失败，请稍后重试') };
    const items = s.items || [];
    if (items.length > 0) break;
    // 只有页面明确写出“暂无/没有找到”才算空结果；卡片是异步渲染的，
    // 不能因为 readyState=complete 且尚无卡片就提前判空。
    if (s.loaded && s.empty === true) {
      emptyHits++;
      if (emptyHits >= 2) break;
    }
  }

  if (!state) {
    return { error: '搜索超时，请检查网络或两步路人机验证后重试', code: 'timeout' };
  }
  if (state.challenge) {
    return { error: '两步路人机验证未通过，请在浏览器窗口完成验证后重试', code: 'challenge' };
  }
  if (state.error) return { error: cleanError(state.error, '搜索失败，请稍后重试') };
  // 页面尚未渲染出结果（含冷启动慢导致的空快照）：明确报超时，不能当成“没有结果”
  if ((state.items || []).length === 0 && state.empty !== true) {
    return { error: '搜索超时，请稍后重试', code: 'timeout' };
  }

  // 第 2 页起：复用已通过验证的页面上下文翻页，等待 URL 切到 list 页并渲染出新结果
  if (pageNum > 1) {
    const beforeHref = String(state.href || '');
    const nextJs = scripts.kNextPageJs
      .replace('__RB_PAGE__', String(pageNum))
      .replace('__RB_KW__', JSON.stringify(kwEnc));
    let clicked = null;
    try {
      clicked = await worker.eval(nextJs, false, 4000);
    } catch { clicked = null; }
    if (!clicked) {
      return { error: '该关键词没有更多结果', code: 'no_more' };
    }
    // 等 URL 切换到 list 页（最多 4 秒）
    const navStart = Date.now();
    let moved = false;
    while (Date.now() - navStart < 4000) {
      await sleep(100);
      const cur = await worker.eval('location.href', false, 2000).catch(() => null);
      if (cur && /\/login\.htm/i.test(String(cur))) {
        // 未登录时两步路把翻页重定向到登录页
        return { error: '登录后才能加载更多，请先登录两步路', code: 'needLogin' };
      }
      if (cur && cur !== beforeHref && /\/track\/list-/.test(cur)) {
        moved = true;
        break;
      }
    }
    if (!moved) {
      return { error: '翻页失败，请稍后重试', code: 'page_timeout' };
    }
    const pStart = Date.now();
    const pNext = backoffIntervals(70, 300);
    let pageState = null;
    let pChallengeAt = 0;
    while (Date.now() - pStart < 8000) {
      await sleep(pNext());
      const s = parseJson(await worker.eval(scripts.kSearchSnapshotJs, false, 4000));
      if (!s) continue;
      const snapHref = String(s.href || '');
      if (/\/login\.htm/i.test(snapHref)) {
        return { error: '登录后才能加载更多，请先登录两步路', code: 'needLogin' };
      }
      if (!/\/track\/list-/.test(snapHref)) continue;
      if (s.challenge) {
        if (!pChallengeAt) pChallengeAt = Date.now();
        if (s.loaded && Date.now() - pChallengeAt > 2200) {
          return { error: '翻页触发了人机验证，请在浏览器窗口完成验证后重试', code: 'challenge' };
        }
        continue;
      }
      pageState = s;
      if ((s.items || []).length > 0) break;
      if (s.loaded) break;
    }
    if (!pageState) {
      const lastHref = await worker.eval('location.href', false, 2000).catch(() => '');
      if (/\/login\.htm/i.test(String(lastHref || ''))) {
        return { error: '登录后才能加载更多，请先登录两步路', code: 'needLogin' };
      }
      return { error: '加载更多超时，请重试', code: 'timeout' };
    }
    if (pageState.challenge) return { error: '翻页触发了人机验证，请重试', code: 'challenge' };
    state = pageState;
  }

  const items = state.items || [];
  return { items, empty: !!state.empty && items.length === 0, hasMore: items.length > 0 };
}

async function apiSearch(keyword, page = 1) {
  const kw = String(keyword || '').trim();
  if (!kw) return { error: '关键词为空' };
  const p = Math.max(1, Number(page) || 1);
  const key = `search|${kw}|${p}`;
  // 只缓存非空成功结果：空列表可能是页面还没渲染完的瞬态，不缓存
  const accept = (v) => v && !v.error && Array.isArray(v.items) && v.items.length > 0;
  return memoized(searchCache, key, () => enqueue(() => runSearch(kw, p)), accept);
}

// ---------------------------------------------------------------- 详情

async function runDetail(href) {
  const url = href.startsWith('http') ? href : ORIGIN + (href.startsWith('/') ? '' : '/') + href;
  await worker.navigate(url);
  const started = Date.now();
  const nextDelay = backoffIntervals(70, 280);
  let challengeAt = 0;
  let ready = false;

  while (Date.now() - started < 10000) {
    await sleep(nextDelay());
    const st = parseJson(await worker.eval(scripts.kDetailStateJs, false, 4000));
    if (!st || !hrefMatches(st.href, url)) continue;
    if (st.needLogin) {
      return { needLogin: true, error: '登录后才能查看轨迹线，请先登录两步路' };
    }
    if (st.challenge) {
      if (!challengeAt) challengeAt = Date.now();
      if (Date.now() - challengeAt > 2400) {
        return { error: '两步路人机验证未通过，请在浏览器窗口完成验证后重试', code: 'challenge' };
      }
      continue;
    }
    challengeAt = 0;
    if (st.ready) {
      ready = true;
      break;
    }
  }
  if (!ready) return { error: '详情页加载超时，请稍后重试', code: 'timeout' };

  let data = null;
  for (let attempt = 0; attempt < 2 && !data; attempt++) {
    try {
      data = parseJson(await worker.eval(scripts.kFetchTrackJs, true, 15000));
    } catch {
      data = null;
    }
    if (!data) await sleep(200);
  }
  if (!data) return { error: '读取轨迹数据超时，请重试', code: 'timeout' };
  if (data.ok === true) return { detail: data };
  if (data.needLogin) return { needLogin: true, error: cleanError(data.error, '登录状态已失效，请重新登录') };
  return { error: cleanError(data.error, '轨迹数据读取失败，请稍后重试') };
}

async function apiDetail(href) {
  if (!href) return { error: '缺少轨迹链接' };
  // 未登录直接秒回 needLogin：不打开详情页、不等待页面加载，也不把加密回包抛给界面
  const auth = await readAuth();
  if (!auth.cdp) {
    return { error: cleanError(auth.error, '无法连接取数浏览器') };
  }
  if (!auth.logged) {
    return { needLogin: true, error: '登录后才能查看轨迹线，请先登录两步路' };
  }
  const key = `detail|${href}`;
  const p = memoized(detailCache, key, () => enqueue(() => runDetail(href)));
  return p.then((res) => {
    if (res && res.needLogin) {
      authCache = null;
    }
    return res;
  });
}

// ---------------------------------------------------------------- 附近轨迹

async function runNearby(lat, lng, page = 1) {
  const url = `${ORIGIN}/track/track_nearby_map.htm?lng=${lng}&lat=${lat}&page=${Number(page) || 1}&remark=%E5%9C%B0%E5%9B%BE%E9%80%89%E7%82%B9`;
  await worker.navigate(url);
  const started = Date.now();
  const nextDelay = backoffIntervals(70, 280);
  let challengeAt = 0;
  let ready = false;
  while (Date.now() - started < 10000) {
    await sleep(nextDelay());
    const st = parseJson(await worker.eval(scripts.kDetailStateJs, false, 4000));
    if (!st || !hrefMatches(st.href, url)) continue;
    if (st.challenge) {
      if (!challengeAt) challengeAt = Date.now();
      if (Date.now() - challengeAt > 2400) {
        return { error: '两步路人机验证未通过，请稍后重试', code: 'challenge' };
      }
      continue;
    }
    if (st.ready) {
      ready = true;
      break;
    }
  }
  if (!ready) return { error: '附近地图加载超时，请重试', code: 'timeout' };
  let data = null;
  for (let attempt = 0; attempt < 2 && !data; attempt++) {
    try {
      data = parseJson(await worker.eval(scripts.kFetchNearbyJs, true, 18000));
    } catch {
      data = null;
    }
    if (!data) await sleep(200);
  }
  if (!data) return { error: '读取附近轨迹超时，请重试', code: 'timeout' };
  if (data.ok !== true) return { error: cleanError(data.error, '附近轨迹加载失败，请稍后重试') };
  return { items: data.items || [], hasMore: !!data.hasMore };
}

async function apiNearby(lat, lng, page = 1) {
  const la = Number(lat);
  const ln = Number(lng);
  if (!isFinite(la) || !isFinite(ln)) return { error: '坐标无效' };
  const p = Math.max(1, Number(page) || 1);
  const key = `nearby|${la.toFixed(4)}|${ln.toFixed(4)}|${p}`;
  return memoized(nearbyCache, key, () => enqueue(() => runNearby(la, ln, p)));
}

// ---------------------------------------------------------------- 城市定位

let cityCache = null;
let cityAt = 0;

async function runCity() {
  const url = `${ORIGIN}/track/track_nearby_map.htm?lng=114.3055&lat=30.5928&remark=%E6%AD%A6%E6%B1%89`;
  await worker.navigate(url);
  const start = Date.now();
  let injected = false;
  let readyAt = 0;
  while (Date.now() - start < 7500) {
    await sleep(readyAt ? 100 : 150);
    if (!injected) {
      const st = parseJson(await worker.eval(scripts.kDetailStateJs, false, 3000));
      if (!st || !hrefMatches(st.href, url) || st.challenge) continue;
      if (!st.ready) continue;
      injected = true;
      readyAt = Date.now();
      try {
        await worker.eval(`(function(){
          if (window.__rbCityDone) return 'started';
          window.__rbCityDone = true;
          window.__rbCity = '';
          function finish(city){ window.__rbCity = city || ''; }
          function run(){
            try{
              var cs = new AMap.CitySearch();
              cs.getLocalCity(function(status, result){
                finish(status==='complete' && result ? (result.city||'') : '');
              });
              setTimeout(function(){ finish(''); }, 5000);
            }catch(e){ finish(''); }
          }
          if (typeof AMap!=='undefined' && AMap.CitySearch){ run(); return 'started'; }
          var s = document.createElement('script');
          s.src = 'https://webapi.amap.com/maps?v=2.0&key=5fa5366a49162e3eb9114897168acdd8&plugin=AMap.CitySearch';
          s.onload = function(){ setTimeout(run, 60); };
          s.onerror = function(){ finish(''); };
          document.head.appendChild(s);
          return 'started';
        })()`, false, 3000);
      } catch { /* 注入失败后继续轮询，超时兜底 */ }
      continue;
    }
    const res = parseJson(await worker.eval(`JSON.stringify({city: window.__rbCity||''})`, false, 2000));
    const city = (res?.city || '').trim();
    if (city) return { city };
    if (Date.now() - readyAt > 5200) break;
  }
  return { error: '无法获取所在城市' };
}

async function apiCity() {
  if (cityCache && Date.now() - cityAt < 6 * 60 * 60 * 1000) return cityCache;
  const key = 'city';
  const p = memoized({ get: () => (cityCache && Date.now() - cityAt < 6 * 3600 * 1000 ? cityCache : null), set: (v) => { cityCache = v; cityAt = Date.now(); } }, key, () => enqueue(runCity));
  return p;
}

// ---------------------------------------------------------------- 登录入口

async function apiLogin() {
  try {
    const r = await withTimeout(
      fetch(`${CDP}/json/new?${encodeURIComponent(`${ORIGIN}/login.htm`)}`, { method: 'PUT' }).then((x) => x.json()),
      5000,
      '打开登录页',
    );
    if (!r || !r.id) return { opened: false, error: '无法打开登录页' };
    return { opened: true };
  } catch (e) {
    return { opened: false, error: cleanError(e, '无法打开登录页') };
  }
}

// ---------------------------------------------------------------- 静态资源（gzip + 缓存）

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.map': 'application/json; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.wasm': 'application/wasm',
  '.bin': 'application/octet-stream',
  '.symbols': 'text/plain; charset=utf-8',
  '.frag': 'text/plain; charset=utf-8',
  '.vert': 'text/plain; charset=utf-8',
};

const COMPRESSIBLE = new Set([
  '.html', '.js', '.mjs', '.css', '.json', '.svg', '.txt', '.xml', '.map', '.wasm', '.bin', '.ttf', '.otf',
]);
const NO_CACHE_FILES = new Set([
  'index.html', 'flutter_bootstrap.js', 'main.dart.js', 'flutter_service_worker.js', 'version.json', 'manifest.json', '.last_build_id',
]);

const fileCache = new Map(); // absPath -> { mtimeMs, raw, gz, etag }

async function loadFile(absPath) {
  const st = await fsp.stat(absPath);
  if (!st.isFile()) throw new Error('not file');
  const hit = fileCache.get(absPath);
  if (hit && hit.mtimeMs === st.mtimeMs) return hit;
  const raw = await fsp.readFile(absPath);
  const ext = path.extname(absPath).toLowerCase();
  let gz = null;
  if (raw.length > 1024 && COMPRESSIBLE.has(ext)) {
    try { gz = zlib.gzipSync(raw, { level: 6 }); } catch { gz = null; }
  }
  const etag = `W/"${raw.length.toString(16)}-${Math.floor(st.mtimeMs).toString(16)}"`;
  const entry = { mtimeMs: st.mtimeMs, raw, gz, etag };
  if (fileCache.size > 120) fileCache.clear();
  fileCache.set(absPath, entry);
  return entry;
}

async function serveStatic(req, res, pathname) {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405); res.end('method not allowed'); return;
  }
  let rel = decodeURIComponent(pathname);
  if (rel === '/' || rel === '') rel = '/index.html';
  // 目录/越界保护
  const normalized = path.normalize(rel).replace(/^([/\\])+/, '');
  let file = path.join(WEB, normalized);
  if (!file.startsWith(WEB)) { res.writeHead(403); res.end('forbidden'); return; }

  let entry = null;
  try {
    entry = await loadFile(file);
  } catch {
    // SPA 回退到 index.html；带扩展名的静态资源直接 404，避免把 HTML 当 JS 返回
    if (path.extname(rel)) { res.writeHead(404); res.end('not found'); return; }
    file = path.join(WEB, 'index.html');
    try { entry = await loadFile(file); } catch { res.writeHead(404); res.end('not found'); return; }
  }

  const ext = path.extname(file).toLowerCase();
  const base = path.basename(file);
  const isNoCache = NO_CACHE_FILES.has(base) || rel === '/' || rel === '/index.html';
  const useGz = !!entry.gz && /\bgzip\b/.test(req.headers['accept-encoding'] || '');
  const body = useGz ? entry.gz : entry.raw;

  res.setHeader('Content-Type', MIME[ext] || 'application/octet-stream');
  res.setHeader('Content-Length', body.length);
  res.setHeader('ETag', entry.etag);
  res.setHeader('Vary', 'Accept-Encoding');
  res.setHeader('Cache-Control', isNoCache ? 'no-cache' : 'public, max-age=86400');
  if (useGz) res.setHeader('Content-Encoding', 'gzip');
  if (req.headers['if-none-match'] === entry.etag) {
    res.writeHead(304);
    res.end();
    return;
  }
  res.writeHead(200);
  if (req.method === 'HEAD') { res.end(); return; }
  res.end(body);
}

// ---------------------------------------------------------------- HTTP 路由

function json(res, obj, extraHeaders = {}) {
  const body = Buffer.from(JSON.stringify(obj));
  res.writeHead(200, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-store',
    'Access-Control-Allow-Origin': '*',
    ...extraHeaders,
  });
  res.end(body);
}

const server = http.createServer(async (req, res) => {
  const u = new URL(req.url, `http://127.0.0.1:${PORT}`);
  try {
    if (u.pathname.startsWith('/api/')) {
      const started = Date.now();
      let out;
      if (u.pathname === '/api/search') {
        out = await apiSearch(u.searchParams.get('keyword'), Number(u.searchParams.get('page')) || 1);
      } else if (u.pathname === '/api/detail') {
        out = await apiDetail(u.searchParams.get('href'));
      } else if (u.pathname === '/api/nearby') {
        out = await apiNearby(u.searchParams.get('lat'), u.searchParams.get('lng'), Number(u.searchParams.get('page')) || 1);
      } else if (u.pathname === '/api/status') {
        const fast = u.searchParams.get('fast') === '1';
        const auth = await readAuth(!fast);
        out = fast
          ? { cdp: auth.cdp, logged: auth.logged, username: auth.username, error: auth.error }
          : { cdp: auth.cdp, logged: auth.logged, username: auth.username, error: auth.error };
      } else if (u.pathname === '/api/login') {
        out = await apiLogin();
      } else if (u.pathname === '/api/city') {
        out = await apiCity();
      } else {
        res.writeHead(404); res.end('not found'); return;
      }
      json(res, out, { 'X-Bridge-Ms': String(Date.now() - started) });
      return;
    }
    await serveStatic(req, res, u.pathname);
  } catch (e) {
    json(res, { error: cleanError(e?.message || e, '服务内部错误') });
  }
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`bridge ready at http://127.0.0.1:${PORT}/ (worker reuse + gzip + cache)`);
});
