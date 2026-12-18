// 注入到两步路页面上下文中的脚本常量。
// 思路：不加载搜索页/轨迹详情页/路网页等完整页面，只在已通过安全检测的
// 两步路页面里，用页面自带的签名请求组件（window.request：加签 + 响应解密）
// 直接调用站点的数据接口，原生界面只负责展示。
library;

/// 读取当前页面的接口运行环境（是否在两步路域名下、请求组件是否可用）。
const String kApiRuntimeStateJs = r'''
(function () {
  var req = null;
  try { req = window.request || (typeof request !== 'undefined' ? request : null); } catch (e) {}
  var onOrigin = false;
  try { onOrigin = /2bulu\.com$/i.test(location.hostname || ''); } catch (e) {}
  return JSON.stringify({
    href: location.href,
    onOrigin: onOrigin,
    ready: document.readyState !== 'loading',
    loaded: document.readyState === 'complete',
    hasReq: !!(req && typeof req.get === 'function' && typeof req.post === 'function'),
    hasLoadWasm: typeof load_wasm === 'function'
  });
})()
''';

/// 在当前两步路页面补齐接口运行环境：缺什么脚本就动态加载什么，
/// 并初始化 WASM 签名/解密模块。可重复调用。
const String kEnsureApiJs = r'''
(async function () {
  function loadScript(src) {
    return new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = src;
      s.onload = function () { resolve(true); };
      s.onerror = function () { reject(new Error('script load failed')); };
      (document.head || document.documentElement).appendChild(s);
    });
  }
  try {
    if (typeof axios === 'undefined') {
      await loadScript('/js/axios.min.js');
    }
    if (typeof load_wasm === 'undefined') {
      await loadScript('/js/common/encryption.js');
      await loadScript('/js/common/encrypt_wrap.js?v=1.0');
    }
    if (typeof load_wasm === 'function') {
      await load_wasm();
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.get !== 'function' || typeof req.post !== 'function') {
      return JSON.stringify({ ok: false, error: '请求组件未就绪' });
    }
    return JSON.stringify({ ok: true });
  } catch (e) {
    return JSON.stringify({ ok: false, error: String((e && e.message) || e || '') });
  }
})()
''';

/// 直接调用搜索接口（POST /track/track_search_result.htm），返回解析后的卡片列表。
/// 使用前替换 __RB_KW__ 为 JSON 字符串、__RB_PAGE__ 为页码数字。
const String kSearchApiJs = r'''
(async function () {
  try {
    // 断网时立刻返回明确的网络错误，不白等请求超时
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      return JSON.stringify({ ok: false, network: true, error: '网络连接失败，请检查网络后重试' });
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.post !== 'function') {
      return JSON.stringify({ ok: false, error: '页面请求组件未就绪' });
    }
    var page = __RB_PAGE__;
    var fd = new FormData();
    fd.append('key', __RB_KW__);
    fd.append('pageNumber', String(page));
    fd.append('sortType', '0');
    fd.append('minMileage', '');
    fd.append('maxMileage', '');
    fd.append('trackType', '');
    fd.append('firstFindPageTime', '');
    fd.append('areaId', '');
    fd.append('parentId', '');
    var html = await req.post('/track/track_search_result.htm', fd, {
      headers: { 'x-scene-id': '', 'x-captcha-verify-param': '' }
    });
    var txt = typeof html === 'string' ? html : '';
    if (!txt) return JSON.stringify({ ok: false, error: '搜索接口返回为空' });
    if (/noLogin/.test(txt)) return JSON.stringify({ ok: false, needLogin: true });
    if (/captchaContainer/.test(txt)) return JSON.stringify({ ok: false, needCaptcha: true });
    if (/22007|操作过于频繁|访问过于频繁|请求过于频繁/.test(txt)) {
      return JSON.stringify({ ok: false, rateLimited: true, error: '请求过于频繁，请稍后重试' });
    }
    var doc = new DOMParser().parseFromString(txt, 'text/html');
    var items = [];
    var seen = {};
    // 桌面端模板（请求时用桌面 UA）：标题为完整标题，不会被服务端截断成约 15 字 + "..."
    var desktopCards = doc.querySelectorAll('div.guiji_discription');
    if (desktopCards.length) {
      for (var i = 0; i < desktopCards.length; i++) {
        var card = desktopCards[i];
        var da = card.querySelector('a[href*="/track/t-"]');
        var dhref = da ? (da.getAttribute('href') || '') : '';
        if (!/\/track\/t-[^\/]+\.htm/i.test(dhref)) continue;
        if (seen[dhref]) continue;
        seen[dhref] = 1;
        var nameEl = card.querySelector('p.guiji_name');
        var dtitle = (nameEl ? nameEl.textContent : (da ? da.textContent : '')).replace(/\s+/g, ' ').trim();
        if (!dtitle) continue;
        var dparts = [dtitle];
        var lis = card.querySelectorAll('ul li');
        for (var j = 0; j < lis.length; j++) {
          var lt = lis[j].textContent.replace(/\s+/g, ' ').trim();
          if (lt) dparts.push(lt);
        }
        var dimg = card.querySelector('img.guiji_pic') || card.querySelector('img');
        var dthumb = '';
        if (dimg) {
          var dcands = [dimg.getAttribute('src'), dimg.getAttribute('data-src'), dimg.getAttribute('data-original')];
          for (var dc = 0; dc < dcands.length; dc++) {
            var dv = dcands[dc] || '';
            if (dv && !/^data:/.test(dv) && !/track-default\.png/i.test(dv) && !/loading|placeholder/i.test(dv)) { dthumb = dv; break; }
          }
        }
        items.push({ href: dhref, title: dtitle, cardText: dparts.join('\n'), thumb: dthumb });
      }
    } else {
      var links = doc.querySelectorAll('a[href*="/track/t-"]');
      for (var i = 0; i < links.length; i++) {
        var a = links[i];
        var href = a.getAttribute('href') || '';
        if (!/\/track\/t-[^\/]+\.htm/i.test(href)) continue;
        if (seen[href]) continue;
        seen[href] = 1;
        var h4 = a.querySelector('h4') || a.querySelector('p[title]');
        var infoEl = a.querySelector('p.info');
        var locEl = a.querySelector('.locate_caution');
        var title = ((h4 ? h4.textContent : '') || a.textContent || '').replace(/\s+/g, ' ').trim();
        if (!title) continue;
        var parts = [];
        if (h4) parts.push(h4.textContent.replace(/\s+/g, ' ').trim());
        if (infoEl) parts.push(infoEl.textContent.replace(/\s+/g, ' ').trim());
        if (locEl) parts.push(locEl.textContent.replace(/\s+/g, ' ').trim());
        var cardText = parts.length ? parts.join('\n') : title;
        var thumb = '';
        var img = a.querySelector('img');
        if (img) {
          var cands = [img.getAttribute('src'), img.getAttribute('data-src'), img.getAttribute('data-original')];
          for (var c = 0; c < cands.length; c++) {
            var v = cands[c] || '';
            if (v && !/^data:/.test(v) && !/track-default\.png/i.test(v) && !/loading|placeholder/i.test(v)) { thumb = v; break; }
          }
        }
        items.push({ href: href, title: title, cardText: cardText, thumb: thumb });
      }
    }
    // 注意：不在搜索时批量请求每条轨迹的轨迹点接口（get_track_positions_list）。
    // 那是详情接口，一页列表并发 4~5 次会直接耗尽站点频率配额，
    // 导致用户点开任意轨迹详情都提示“请求过于频繁”。列表只展示搜索页已有信息，
    // 爬升/最高海拔在轨迹详情页展示，保证详情首开成功率。
    var totalEl = doc.querySelector('input[name=totalPage]');
    var totalPage = totalEl ? parseInt(totalEl.getAttribute('value') || '0', 10) || 0 : 0;
    var hasMore = items.length > 0 && (totalPage <= 0 || page < totalPage);
    return JSON.stringify({ ok: true, items: items, totalPage: totalPage, hasMore: hasMore });
  } catch (e) {
    var msg = String((e && e.message) || e || '搜索失败');
    var status = (e && e.response && e.response.status) || 0;
    return JSON.stringify({
      ok: false,
      blocked: status === 468 || status === 403 || /468|403/.test(msg),
      error: msg
    });
  }
})()
''';

/// 读取当前页面登录态（Cookie + 页面用户名），无需额外加载页面。
const String kAuthStateJs = r'''
(function () {
  var c = document.cookie || '';
  var hasToken = /(^|;\s*)token=/.test(c) && /(^|;\s*)utoken=/.test(c);
  var el = document.querySelector('.user_name,.user_message,.user1');
  var name = el ? (el.textContent || '').trim() : '';
  var bodyText = document.body ? (document.body.textContent || '') : '';
  var onOrigin = false;
  try { onOrigin = /2bulu\.com$/i.test(location.hostname); } catch (e) {}
  var ready = document.readyState !== 'loading';
  // 明确未登录：页头出现“登录 | 注册”且没有用户名。token/utoken 可能是 HttpOnly，
  // document.cookie 读不到，所以不能用“没读到 token”直接判定未登录。
  var loggedOut = !name && /登录\s*[|｜]?\s*注册/.test(bodyText);
  return JSON.stringify({
    href: location.href,
    onOrigin: onOrigin,
    ready: ready,
    loggedOut: loggedOut,
    logged: hasToken || !!name,
    username: name
  });
})()
''';

/// 读取当前登录用户的数字 ID（用于查询两步路个人资料）。
const String kProfileIdJs = r'''
(async function () {
  try {
    if (!/2bulu\.com$/i.test(location.hostname)) return JSON.stringify({ ok: false });
    var r = await fetch('/api/validIslogin', {
      credentials: 'include',
      headers: { 'X-Requested-With': 'XMLHttpRequest' }
    });
    if (!r.ok) return JSON.stringify({ ok: false });
    var j = await r.json();
    var uid = (j && j.userId) ? String(j.userId) : '';
    return JSON.stringify({ ok: String(j && j.errCode) === '0' && !!uid, userId: uid });
  } catch (e) {
    return JSON.stringify({ ok: false });
  }
})()
''';

/// 读取当前登录用户的昵称与头像。使用前替换 __RB_UID__ / __RB_SIGN__。
const String kProfileInfoJs = r'''
(async function () {
  try {
    var url = '/api/queryH5UserInfo?authType=1&customerId=' +
      encodeURIComponent(__RB_UID__) + '&ver=1&psign=' + encodeURIComponent(__RB_SIGN__);
    var r = await fetch(url, {
      credentials: 'include',
      headers: { 'X-Requested-With': 'XMLHttpRequest' }
    });
    if (!r.ok) return JSON.stringify({ ok: false });
    var j = await r.json();
    var u = (j && j.userInfo) || {};
    var img = document.querySelector('#head_img, img.userlogin_head_img');
    var avatar = (img && img.src) ? String(img.src) : '';
    if (/default_head/i.test(avatar)) avatar = '';
    return JSON.stringify({
      ok: String(j && j.errCode) === '0',
      nickname: u.nickName || '',
      userName: u.userName || '',
      avatar: avatar
    });
  } catch (e) {
    return JSON.stringify({ ok: false });
  }
})()
''';

/// 直接调用附近轨迹接口（列表 + 各轨迹线并行），返回规整后的 JSON。
/// 使用前替换 __RB_LAT__ / __RB_LNG__ 为坐标数字、__RB_PAGE__ 为页码数字。
/// 返回 { ok, error, items: [{id,title,distanceKm,distanceFromPointKm,paths:[[lat,lng],...]}] }
const String kFetchNearbyApiJs = r'''
(async function () {
  function num(v) {
    var n = Number(v);
    return isFinite(n) ? n : null;
  }
  function normalize(data) {
    if (data instanceof ArrayBuffer) {
      return new TextDecoder('utf-8').decode(new Uint8Array(data));
    }
    if (ArrayBuffer.isView(data)) {
      return new TextDecoder('utf-8').decode(data);
    }
    return data;
  }
  function cleanError(msg) {
    var s = String(msg || '').replace(/<[^>]*>/g, ' ').replace(/[\x00-\x1f]/g, ' ').replace(/\s+/g, ' ').trim();
    if (!s || s.length > 80) return '';
    if (/[^\u4e00-\u9fa5A-Za-z0-9\s，。！？、：；,.!?:;()（）\-_]/.test(s)) return '';
    if (/error|exception|undefined|null|typeerror|script/i.test(s)) return '';
    return s;
  }
  try {
    // 断网时立刻返回明确的网络错误，不白等请求超时
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      return JSON.stringify({ ok: false, network: true, error: '网络连接失败，请检查网络后重试' });
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.get !== 'function') {
      return JSON.stringify({ ok: false, error: '页面请求组件未就绪' });
    }
    var lat = num(__RB_LAT__);
    var lng = num(__RB_LNG__);
    var page = num(__RB_PAGE__) || 1;
    var html = normalize(await req.get(location.origin + '/track/find_around_track_list.htm', {
      params: { lat: lat, lng: lng, pageNumber: page, pageSize: 8 }
    }));
    if (typeof html !== 'string') html = String(html);
    var doc = new DOMParser().parseFromString(html, 'text/html');
    var ids = doc.querySelectorAll('input[name="orange_track_id"]');
    var items = [];
    for (var i = 0; i < ids.length; i++) {
      var id = ids[i].getAttribute('value') || '';
      if (!id) continue;
      var li = ids[i].closest('li');
      if (!li) continue;
      var titleEl = li.querySelector('p[title]');
      var title = (titleEl ? titleEl.getAttribute('title') : '') || (titleEl ? titleEl.textContent : '') || '未命名轨迹';
      var kmEl = li.querySelector('.km');
      var km = kmEl ? num((kmEl.textContent || '').replace(/[^\d.]/g, '')) : null;
      var numEl = li.querySelector('.list_left .num');
      var downloads = numEl ? num((numEl.textContent || '').replace(/[^\d]/g, '')) : null;
      var rightP = li.querySelector('.list_right p');
      var nearKm = rightP ? num((rightP.textContent || '').replace(/[^\d.]/g, '')) : null;
      var dm = /(20\d{2})[-\/年](\d{1,2})[-\/月](\d{1,2})/.exec(title);
      var pub = dm ? dm[1] + '-' + ('0' + dm[2]).slice(-2) + '-' + ('0' + dm[3]).slice(-2) : '';
      items.push({ id: id, title: title.trim(), distanceKm: km, distanceFromPointKm: nearKm, paths: [], publishDate: pub, downloads: downloads === null ? null : Math.round(downloads) });
    }
    var hasMore = items.length >= 8;
    if (!items.length) return JSON.stringify({ ok: true, items: [], hasMore: false });

    var next = 0;
    async function worker() {
      while (next < items.length) {
        var k = next++;
        try {
          // 控制并发与节奏：每批 2 个请求并间隔错峰，避免连续请求消耗频率配额，
          // 导致随后打开轨迹详情被站点限流
          await new Promise(function (r) { setTimeout(r, 220); });
          var payload = normalize(await req.get(location.origin + '/track/get_around_track_positions_list.htm', {
            params: { trackId: items[k].id }, decrypt: true, responseType: 'arraybuffer'
          }));
          if (payload && typeof payload === 'string') {
            try { payload = JSON.parse(payload); } catch (e) { payload = null; }
          }
          var segs = payload && payload.trackPositions;
          if (!Array.isArray(segs)) continue;
          // 路网页只需要轨迹折线；爬升/最高海拔不在列表展示，也不再顺带计算
          var paths = [];
          for (var s = 0; s < segs.length; s++) {
            var seg = segs[s];
            if (!Array.isArray(seg)) continue;
            var step = seg.length > 600 ? Math.ceil(seg.length / 600) : 1;
            var path = [];
            for (var p = 0; p < seg.length; p++) {
              if (p % step !== 0) continue;
              var pt = seg[p] || {};
              var la = num(pt.lat !== undefined ? pt.lat : pt.latitude);
              var ln = num(pt.lng !== undefined ? pt.lng : (pt.lon !== undefined ? pt.lon : pt.longitude));
              if (la !== null && ln !== null) path.push([la, ln]);
            }
            if (path.length > 1) paths.push(path);
          }
          items[k].paths = paths;
        } catch (e) {}
      }
    }
    var workers = [];
    for (var w = 0; w < 2 && w < items.length; w++) workers.push(worker());
    await Promise.all(workers);
    return JSON.stringify({ ok: true, items: items, hasMore: hasMore });
  } catch (e) {
    var msg = String((e && e.message) || e || '');
    var status = (e && e.response && e.response.status) || 0;
    var isNetwork = /failed to fetch|networkerror|network error|timeout|timed out|err_|load failed|offline/i.test(msg);
    return JSON.stringify({
      ok: false,
      blocked: !isNetwork && (status === 468 || status === 403 || /468|403/.test(msg)),
      needLogin: !isNetwork && /noLogin|未登录/.test(msg),
      error: cleanError(msg) || (isNetwork ? '网络连接失败，请检查网络后重试' : '附近轨迹读取失败'),
      hasMore: false
    });
  }
})()
''';

/// 路网页「先列表」：只请求附近轨迹列表（标题/距离/下载量/发布日期），不等轨迹线，
/// 一次请求即可返回；轨迹线由 [kFetchNearbyPathsStartJs] 随后按条补齐。
/// 使用前替换 __RB_LAT__ / __RB_LNG__ 为坐标数字、__RB_PAGE__ 为页码数字。
const String kFetchNearbyListJs = r'''
(async function () {
  function num(v) {
    var n = Number(v);
    return isFinite(n) ? n : null;
  }
  function normalize(data) {
    if (data instanceof ArrayBuffer) {
      return new TextDecoder('utf-8').decode(new Uint8Array(data));
    }
    if (ArrayBuffer.isView(data)) {
      return new TextDecoder('utf-8').decode(data);
    }
    return data;
  }
  function cleanError(msg) {
    var s = String(msg || '').replace(/<[^>]*>/g, ' ').replace(/[\x00-\x1f]/g, ' ').replace(/\s+/g, ' ').trim();
    if (!s || s.length > 80) return '';
    if (/[^\u4e00-\u9fa5A-Za-z0-9\s，。！？、：；,.!?:;()（）\-_]/.test(s)) return '';
    if (/error|exception|undefined|null|typeerror|script/i.test(s)) return '';
    return s;
  }
  try {
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      return JSON.stringify({ ok: false, network: true, error: '网络连接失败，请检查网络后重试' });
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.get !== 'function') {
      return JSON.stringify({ ok: false, error: '页面请求组件未就绪' });
    }
    var lat = num(__RB_LAT__);
    var lng = num(__RB_LNG__);
    var page = num(__RB_PAGE__) || 1;
    var html = normalize(await req.get(location.origin + '/track/find_around_track_list.htm', {
      params: { lat: lat, lng: lng, pageNumber: page, pageSize: 8 }
    }));
    if (typeof html !== 'string') html = String(html);
    var doc = new DOMParser().parseFromString(html, 'text/html');
    var ids = doc.querySelectorAll('input[name="orange_track_id"]');
    var items = [];
    for (var i = 0; i < ids.length; i++) {
      var id = ids[i].getAttribute('value') || '';
      if (!id) continue;
      var li = ids[i].closest('li');
      if (!li) continue;
      var titleEl = li.querySelector('p[title]');
      var title = (titleEl ? titleEl.getAttribute('title') : '') || (titleEl ? titleEl.textContent : '') || '未命名轨迹';
      var kmEl = li.querySelector('.km');
      var km = kmEl ? num((kmEl.textContent || '').replace(/[^\d.]/g, '')) : null;
      var numEl = li.querySelector('.list_left .num');
      var downloads = numEl ? num((numEl.textContent || '').replace(/[^\d]/g, '')) : null;
      var rightP = li.querySelector('.list_right p');
      var nearKm = rightP ? num((rightP.textContent || '').replace(/[^\d.]/g, '')) : null;
      var dm = /(20\d{2})[-\/年](\d{1,2})[-\/月](\d{1,2})/.exec(title);
      var pub = dm ? dm[1] + '-' + ('0' + dm[2]).slice(-2) + '-' + ('0' + dm[3]).slice(-2) : '';
      items.push({ id: id, title: title.trim(), distanceKm: km, distanceFromPointKm: nearKm, paths: [], publishDate: pub, downloads: downloads === null ? null : Math.round(downloads) });
    }
    return JSON.stringify({ ok: true, items: items, hasMore: items.length >= 8 });
  } catch (e) {
    var msg = String((e && e.message) || e || '');
    var status = (e && e.response && e.response.status) || 0;
    var isNetwork = /failed to fetch|networkerror|network error|timeout|timed out|err_|load failed|offline/i.test(msg);
    return JSON.stringify({
      ok: false,
      blocked: !isNetwork && (status === 468 || status === 403 || /468|403/.test(msg)),
      needLogin: !isNetwork && /noLogin|未登录/.test(msg),
      error: cleanError(msg) || (isNetwork ? '网络连接失败，请检查网络后重试' : '附近轨迹读取失败'),
      hasMore: false
    });
  }
})()
''';

/// 路网页「后补轨迹线」：后台并发拉取各轨迹折线，结果写入 window.__rbNearbyPathJobs[token]，
/// 由 [kFetchNearbyPathsReadJs] 增量读取。2 并发 + 150 ms 错峰（与一次性接口同为 2 并发，
/// 避免连续请求消耗站点频率配额），每次拿到即续下一条，不再固定空等。
/// 使用前替换 __RB_IDS_JSON__ 为轨迹编号 JSON 数组、__RB_TOKEN_JSON__ 为任务令牌 JSON 字符串。
const String kFetchNearbyPathsStartJs = r'''
(function () {
  var ids = __RB_IDS_JSON__;
  var token = __RB_TOKEN_JSON__;
  var jobs = window.__rbNearbyPathJobs || (window.__rbNearbyPathJobs = {});
  var job = jobs[token] = { done: 0, total: ids.length, finished: false, results: {} };
  var req = window.request || (typeof request !== 'undefined' ? request : null);
  (async function () {
    function num(v) {
      var n = Number(v);
      return isFinite(n) ? n : null;
    }
    function normalize(data) {
      if (data instanceof ArrayBuffer) {
        return new TextDecoder('utf-8').decode(new Uint8Array(data));
      }
      if (ArrayBuffer.isView(data)) {
        return new TextDecoder('utf-8').decode(data);
      }
      return data;
    }
    async function fetchOne(id) {
      var payload = normalize(await req.get(location.origin + '/track/get_around_track_positions_list.htm', {
        params: { trackId: id }, decrypt: true, responseType: 'arraybuffer'
      }));
      if (payload && typeof payload === 'string') {
        try { payload = JSON.parse(payload); } catch (e) { payload = null; }
      }
      var segs = payload && payload.trackPositions;
      if (!Array.isArray(segs)) return null;
      var paths = [];
      for (var s = 0; s < segs.length; s++) {
        var seg = segs[s];
        if (!Array.isArray(seg)) continue;
        var step = seg.length > 600 ? Math.ceil(seg.length / 600) : 1;
        var path = [];
        for (var p = 0; p < seg.length; p++) {
          if (p % step !== 0) continue;
          var pt = seg[p] || {};
          var la = num(pt.lat !== undefined ? pt.lat : pt.latitude);
          var ln = num(pt.lng !== undefined ? pt.lng : (pt.lon !== undefined ? pt.lon : pt.longitude));
          if (la !== null && ln !== null) path.push([la, ln]);
        }
        if (path.length > 1) paths.push(path);
      }
      return paths.length ? paths : null;
    }
    try {
      if (!req || typeof req.get !== 'function') return;
      var next = 0;
      var concurrency = Math.min(2, ids.length);
      var workers = [];
      for (var w = 0; w < concurrency; w++) {
        workers.push((async function (slot) {
          if (slot > 0) await new Promise(function (r) { setTimeout(r, 150 * slot); });
          while (next < ids.length) {
            var k = next++;
            var id = ids[k];
            var out = null;
            for (var attempt = 0; attempt < 2 && out === null; attempt++) {
              try { out = await fetchOne(id); } catch (e) { out = null; }
              if (out === null && attempt === 0) await new Promise(function (r) { setTimeout(r, 150); });
            }
            job.results[String(id)] = out;
            job.done++;
          }
        })(w));
      }
      await Promise.all(workers);
    } finally {
      job.finished = true;
    }
  })();
  return JSON.stringify({ ok: true, total: ids.length });
})()
''';

/// 增量读取并清空指定轨迹线任务已完成的折线（未完成的留在页面里等下次轮询）。
const String kFetchNearbyPathsReadJs = r'''
(function () {
  var jobs = window.__rbNearbyPathJobs || {};
  var key = __RB_TOKEN_JSON__;
  var j = jobs[key];
  if (!j) return JSON.stringify({ ok: false, done: 0, total: 0, finished: true, results: {} });
  var out = j.results || {};
  j.results = {};
  var fin = !!j.finished;
  if (fin) { try { delete jobs[key]; } catch (e) {} }
  return JSON.stringify({ ok: true, done: j.done, total: j.total, finished: fin, results: out });
})()
''';

/// 直接调用轨迹详情相关接口，不再加载轨迹详情页：
/// - /track/get_track_positions_list.htm（轨迹点，解密）
/// - /track/get_track_marker_list_new.htm（地图标注点，解密）
/// - /track/get_track_marks.htm（标注点/相册照片）
/// - fetch 轨迹详情页 HTML 仅用于取完整标题
/// 使用前替换 __RB_TRACK_ID__ 为轨迹编号 JSON 字符串、__RB_SHARE_URL__ 为轨迹详情页地址 JSON 字符串。
/// 返回 { ok, trackId, title, segments, markers, images }
const String kFetchTrackApiJs = r'''
(async function () {
  function num(v) {
    if (v === null || v === undefined || v === '') return null;
    var n = Number(v);
    return isFinite(n) ? n : null;
  }
  function toMs(v) {
    if (v === null || v === undefined || v === '') return null;
    var n = Number(v);
    if (isFinite(n)) return n < 100000000000 ? n * 1000 : n;
    var t = Date.parse(v);
    return isNaN(t) ? null : t;
  }
  function textData(data) {
    if (data instanceof ArrayBuffer) return new TextDecoder('utf-8').decode(new Uint8Array(data));
    if (ArrayBuffer.isView(data)) return new TextDecoder('utf-8').decode(data);
    return data;
  }
  function normalize(data) {
    data = textData(data);
    if (typeof data === 'string') {
      try { return JSON.parse(data); } catch (e) { return data; }
    }
    return data;
  }
  function unwrap(data) {
    var n = normalize(data);
    if (n && n.data !== undefined) return normalize(n.data);
    return n;
  }
  function cleanError(msg) {
    var s = String(msg || '').replace(/<[^>]*>/g, ' ').replace(/[\x00-\x1f]/g, ' ').replace(/\s+/g, ' ').trim();
    if (!s || s.length > 80) return '';
    if (/[^\u4e00-\u9fa5A-Za-z0-9\s，。！？、：；,.!?:;()（）\-_]/.test(s)) return '';
    if (/error|exception|undefined|null|typeerror|script|fetch/i.test(s)) return '';
    return s;
  }
  try {
    // 断网时立刻返回明确的网络错误，不白等请求超时
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      return JSON.stringify({ ok: false, stage: 'offline', network: true, error: '网络连接失败，请检查网络后重试' });
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.get !== 'function') {
      return JSON.stringify({ ok: false, stage: 'page', error: '页面请求组件未就绪' });
    }
    var id = __RB_TRACK_ID__;
    var base = location.origin;
    var opts = { params: { trackId: id, operationCode: '' }, decrypt: true, responseType: 'arraybuffer' };
    function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
    function isRateLimit(p) { return !!p && typeof p === 'object' && Number(p.errorCode) === 22007; }

    // 1) 先只请求轨迹点（唯一必需数据）。遇站点频率限制（22007）退避重试，
    //    不再并发打多个接口，避免“一点详情就请求太频繁”。
    var posPayload = null;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        posPayload = unwrap(await req.get(base + '/track/get_track_positions_list.htm', opts));
      } catch (e) {
        posPayload = null;
        if (attempt < 2) { await sleep(900 + attempt * 700); continue; }
        throw e;
      }
      if (posPayload && typeof posPayload === 'object' && Array.isArray(posPayload.trackPositions)) break;
      if (isRateLimit(posPayload) && attempt < 2) {
        await sleep(1600 + attempt * 1400);
        continue;
      }
      break;
    }
    if (!posPayload || typeof posPayload !== 'object' || !Array.isArray(posPayload.trackPositions)) {
      var msg = '';
      if (posPayload && typeof posPayload === 'object') {
        msg = cleanError(posPayload.message || posPayload.msg || posPayload.error || '');
        if (isRateLimit(posPayload)) msg = '访问过于频繁，请稍后重试';
      }
      var looksLogin = /登录|登陆|login/i.test(JSON.stringify(posPayload || {}).slice(0, 500));
      return JSON.stringify({
        ok: false,
        stage: 'positions',
        rateLimited: isRateLimit(posPayload),
        needLogin: looksLogin,
        error: msg || (looksLogin ? '登录状态已失效，请重新登录' : '轨迹数据读取失败，请稍后重试')
      });
    }

    var rawSegs = posPayload.trackPositions;
    var segments = [];
    for (var s = 0; s < rawSegs.length; s++) {
      var seg = rawSegs[s];
      if (!Array.isArray(seg)) continue;
      var outSeg = [];
      var pushPoint = function (pt) {
        pt = pt || {};
        var la = num(pt.lat !== undefined && pt.lat !== null ? pt.lat : pt.latitude);
        var ln = num(pt.lng !== undefined && pt.lng !== null ? pt.lng : (pt.lon !== undefined && pt.lon !== null ? pt.lon : pt.longitude));
        if (la === null || ln === null) return;
        var ele = num(pt.elev !== undefined && pt.elev !== null ? pt.elev : (pt.ele !== undefined && pt.ele !== null ? pt.ele : (pt.elevation !== undefined && pt.elevation !== null ? pt.elevation : pt.altitude)));
        var tm = toMs(pt.createTime !== undefined && pt.createTime !== null ? pt.createTime : (pt.time !== undefined && pt.time !== null ? pt.time : pt.timestamp));
        outSeg.push([la, ln, ele, tm, num(pt.speed)]);
      };
      // 轨迹点过多时等距抽稀，上限约 4000 点/段，避免 JSON 过大、传输与解析变慢
      var step = seg.length > 4000 ? Math.ceil(seg.length / 4000) : 1;
      for (var p = 0; p < seg.length; p += step) {
        pushPoint(seg[p]);
      }
      if (seg.length > 1 && (seg.length - 1) % step !== 0) {
        pushPoint(seg[seg.length - 1]);
      }
      if (outSeg.length > 0) segments.push(outSeg);
    }
    if (!segments.length) {
      return JSON.stringify({ ok: false, stage: 'empty', error: '该轨迹没有可用的轨迹点' });
    }

    // 只返回必需的轨迹点；标注点/相册改由 kFetchTrackExtrasJs 在首屏展示后再补拉，
    // 单次只发一个请求，显著降低首次打开就被限流的概率。
    return JSON.stringify({
      ok: true,
      trackId: id,
      title: '',
      segments: segments,
      markers: [],
      images: []
    });
  } catch (e) {
    var rawMsg = String((e && e.message) || e || '');
    var m2 = cleanError(rawMsg);
    var status = (e && e.response && e.response.status) || 0;
    var isNetwork = /failed to fetch|networkerror|network error|timeout|timed out|err_|load failed|offline/i.test(rawMsg);
    var blocked = !isNetwork && (status === 468 || status === 403 || /468|403/.test(rawMsg));
    var looksLogin = !isNetwork &&
      (/%>|<html|<!doctype/i.test(rawMsg) || /登录|登陆|login|401/i.test(rawMsg));
    return JSON.stringify({
      ok: false,
      stage: 'exception',
      blocked: blocked,
      needLogin: looksLogin,
      network: isNetwork,
      rateLimited: /22007|频繁|操作过快/.test(rawMsg),
      error: m2 ||
        (looksLogin
          ? '登录状态已失效，请重新登录'
          : (isNetwork ? '网络连接失败，请检查网络后重试' : '轨迹数据读取失败，请稍后重试'))
    });
  }
})()
''';

/// 分阶段加载详情附属模块（标注点 / 相册）。
/// 按需替换 __RB_TRACK_ID__ / __RB_DO_MARKERS__ / __RB_DO_IMAGES__。
/// 每个模块独立返回是否成功（空列表也算成功），失败不影响另一个模块，
/// 且失败状态会被缓存层记录，下次进入只补拉失败的那个模块。
const String kFetchTrackExtrasJs = r'''
(async function () {
  function num(v) {
    if (v === null || v === undefined || v === '') return null;
    var n = Number(v);
    return isFinite(n) ? n : null;
  }
  function textData(data) {
    if (data instanceof ArrayBuffer) return new TextDecoder('utf-8').decode(new Uint8Array(data));
    if (ArrayBuffer.isView(data)) return new TextDecoder('utf-8').decode(data);
    return data;
  }
  function normalize(data) {
    data = textData(data);
    if (typeof data === 'string') {
      try { return JSON.parse(data); } catch (e) { return data; }
    }
    return data;
  }
  function unwrap(data) {
    var n = normalize(data);
    if (n && n.data !== undefined) return normalize(n.data);
    return n;
  }
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  function isRateLimit(p) { return !!p && typeof p === 'object' && Number(p.errorCode) === 22007; }
  function isPlainPayload(p) {
    if (Array.isArray(p)) return true;
    if (p && typeof p === 'object') {
      if (p.errorCode !== undefined && p.errorCode !== null && Number(p.errorCode) !== 0) return false;
      if (/登录|login/i.test(JSON.stringify(p).slice(0, 200))) return false;
      return true;
    }
    return false;
  }
  try {
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      return JSON.stringify({ ok: false, network: true, error: '网络连接失败，请检查网络后重试' });
    }
    var req = window.request || (typeof request !== 'undefined' ? request : null);
    if (!req || typeof req.get !== 'function') {
      return JSON.stringify({ ok: false, error: '页面请求组件未就绪' });
    }
    var id = __RB_TRACK_ID__;
    var base = location.origin;
    var opts = { params: { trackId: id, operationCode: '' }, decrypt: true, responseType: 'arraybuffer' };
    var doMarkers = __RB_DO_MARKERS__;
    var doImages = __RB_DO_IMAGES__;
    var out = { ok: true, markersOk: false, markers: [], imagesOk: false, images: [] };

    if (doMarkers) {
      for (var attempt = 0; attempt < 2; attempt++) {
        var mkPayload = null;
        var thrown = false;
        try {
          mkPayload = unwrap(await req.get(base + '/track/get_track_marker_list_new.htm', opts));
        } catch (e) { thrown = true; }
        if (isRateLimit(mkPayload)) {
          if (attempt < 1) { await sleep(2000); continue; }
          break;
        }
        if (thrown || !isPlainPayload(mkPayload)) {
          if (attempt < 1) { await sleep(700); continue; }
          break;
        }
        var rawMarkers = [];
        if (Array.isArray(mkPayload)) rawMarkers = mkPayload;
        else {
          var keys = ['trackMarkers', 'markerList', 'markers', 'list', 'records', 'result'];
          for (var k = 0; k < keys.length; k++) {
            if (Array.isArray(mkPayload[keys[k]])) { rawMarkers = mkPayload[keys[k]]; break; }
          }
        }
        var markers = [];
        for (var m = 0; m < rawMarkers.length; m++) {
          var mk = rawMarkers[m] || {};
          var mlat = num(mk.latitude !== undefined && mk.latitude !== null ? mk.latitude : mk.lat);
          var mlng = num(mk.longitude !== undefined && mk.longitude !== null ? mk.longitude : (mk.lng !== undefined && mk.lng !== null ? mk.lng : mk.lon));
          if (mlat === null || mlng === null) continue;
          var name = String(mk.text || mk.name || mk.title || '').trim();
          var desc = String(mk.description || mk.desc || mk.remark || '').trim();
          if (!name && !desc) continue;
          if (!name) name = desc.length > 12 ? desc.substring(0, 12) : desc;
          var mele = num(mk.elevation !== undefined && mk.elevation !== null ? mk.elevation : (mk.elev !== undefined && mk.elev !== null ? mk.elev : (mk.ele !== undefined && mk.ele !== null ? mk.ele : mk.altitude)));
          markers.push({ lat: mlat, lng: mlng, name: name, desc: desc, ele: mele });
        }
        out.markersOk = true;
        out.markers = markers;
        break;
      }
    }

    if (doImages) {
      // 与标注点请求错峰，避免连续两个接口触发站点频率限制
      if (doMarkers) await sleep(600);
      for (var attempt2 = 0; attempt2 < 2; attempt2++) {
        var mk2 = null;
        var thrown2 = false;
        try {
          mk2 = unwrap(await req.get(base + '/track/get_track_marks.htm', {
            params: { trackId: id, pageNumber: 1, pageSize: 20 },
            decrypt: true,
            responseType: 'arraybuffer'
          }));
        } catch (e) { thrown2 = true; }
        if (isRateLimit(mk2)) {
          if (attempt2 < 1) { await sleep(2200); continue; }
          break;
        }
        if (thrown2 || !isPlainPayload(mk2)) {
          if (attempt2 < 1) { await sleep(700); continue; }
          break;
        }
        var rawMarks = mk2 && Array.isArray(mk2.markers) ? mk2.markers : [];
        var images = [];
        for (var q = 0; q < rawMarks.length; q++) {
          var item = rawMarks[q] || {};
          var ft = item.fileType;
          var fu = item.fileUrl || (item.file && item.file.fileUrl) || '';
          if (!fu) continue;
          if (ft !== undefined && ft !== null && ft !== '' && Number(ft) !== 0) continue;
          if (/^data:/i.test(fu)) continue;
          if (images.indexOf(fu) < 0) images.push(fu);
          if (images.length >= 12) break;
        }
        out.imagesOk = true;
        out.images = images;
        break;
      }
    }

    return JSON.stringify(out);
  } catch (e) {
    var rawMsg = String((e && e.message) || e || '');
    var status = (e && e.response && e.response.status) || 0;
    var isNetwork = /failed to fetch|networkerror|network error|timeout|timed out|err_|load failed|offline/i.test(rawMsg);
    return JSON.stringify({
      ok: false,
      blocked: !isNetwork && (status === 468 || status === 403 || /468|403/.test(rawMsg)),
      needLogin: !isNetwork && /%>|<html|<!doctype|登录|登陆|login|401/i.test(rawMsg),
      network: isNetwork,
      rateLimited: /22007|频繁|操作过快/.test(rawMsg),
      error: isNetwork ? '网络连接失败，请检查网络后重试' : '附属内容加载失败，请稍后重试'
    });
  }
})()
''';

/// 读取两步路登录页状态：表单、验证码弹窗、图片地址与错误信息。
const String kLoginStateJs = r'''
(function () {
  var popup = document.getElementById('aliyunCaptcha-window-popup');
  var img = document.getElementById('aliyunCaptcha-img');
  var piece = document.getElementById('aliyunCaptcha-puzzle');
  var slider = document.getElementById('aliyunCaptcha-sliding-slider');
  var sr = slider ? slider.getBoundingClientRect() : null;
  var br = img ? img.getBoundingClientRect() : null;
  var u = document.getElementById('username');
  var p = document.getElementById('password');
  var errEl = document.getElementById('login_error_message');
  var layerEl = document.querySelector('.lola-msg .layui-layer-content, .layui-layer-content');
  var paramEl = document.querySelector('input[name="_captchaVerifyParam"]');
  var bodyText = document.body ? (document.body.textContent || '') : '';
  var popupCls = popup && popup.className ? String(popup.className) : '';
  var popupVis = false;
  if (popup) {
    var pcs = window.getComputedStyle(popup);
    popupVis = pcs.display !== 'none' && pcs.visibility !== 'hidden' && parseFloat(pcs.opacity || '1') > 0.05;
  }
  return JSON.stringify({
    href: location.href,
    stale: window.__rbLoginNav === true,
    ready: document.readyState === 'complete',
    hasForm: !!(u && p) && typeof window.login === 'function',
    shown: !!(popupVis && img && img.src && piece && piece.src && sr && sr.width > 0),
    popupCls: popupCls,
    popupVis: popupVis,
    bg: img ? (img.src || '') : '',
    piece: piece ? (piece.src || '') : '',
    bgW: br ? br.width : 0,
    sliderX: sr ? sr.x : 0,
    sliderY: sr ? sr.y : 0,
    sliderW: sr ? sr.width : 0,
    sliderH: sr ? sr.height : 0,
    vw: window.innerWidth,
    vh: window.innerHeight,
    dpr: window.devicePixelRatio,
    paramLen: (paramEl && paramEl.value) ? paramEl.value.length : 0,
    cb: typeof window._captchaCallback,
    uval: (document.getElementById('username') || {}).value || '',
    plen: ((document.getElementById('password') || {}).value || '').length,
    err: errEl ? (errEl.innerText || '').trim() : '',
    layerText: layerEl ? (layerEl.innerText || '').trim().slice(0, 120) : '',
    popupText: popup ? ((popup.innerText || '').slice(0, 160)) : '',
    challenge: /安全检测|正在被调试|客户端异常|人机验证/.test(bodyText)
  });
})()
''';

/// 填写账号密码并触发登录（未通过验证码时会自动弹出滑块）。
/// 使用前替换 __RB_USER__ / __RB_PASS__ 为 JSON 字符串。
const String kLoginFillJs = r'''
(function () {
  var user = __RB_USER__;
  var pass = __RB_PASS__;
  function set(id, val) {
    var el = document.getElementById(id);
    if (!el) return;
    el.focus();
    el.value = val;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  set('username', user);
  set('international_phone', user);
  var ac = document.getElementById('area_code');
  if (ac) ac.value = '86';
  set('password', pass);
  var btn = document.getElementById('login_btn');
  if (!btn) {
    // 移动端登录页：<a class="btn_green login-button" onclick="login();">登录</a>
    var list = document.querySelectorAll('a,span,button');
    for (var i = 0; i < list.length; i++) {
      var oc = list[i].getAttribute('onclick') || '';
      if (/^\s*login\s*\(\s*\)\s*;?\s*$/.test(oc)) { btn = list[i]; break; }
    }
  }
  if (btn) {
    btn.click();
    return JSON.stringify({ ok: true });
  }
  if (typeof window.login === 'function') {
    window.login();
    return JSON.stringify({ ok: true, via: 'fn' });
  }
  return JSON.stringify({ ok: false, error: 'no-btn' });
})()
''';

/// 只保留验证码弹窗可见：把页面其他内容全部隐藏，背景透明。
const String kLoginHidePageJs = r'''
(function () {
  var targets = [
    document.getElementById('aliyunCaptcha-window-popup'),
    document.getElementById('aliyunCaptcha-mask')
  ];
  var any = false;
  for (var i = 0; i < targets.length; i++) {
    var el = targets[i];
    if (!el) continue;
    any = true;
    while (el && el !== document.body) {
      el.setAttribute('data-rb-keep', '1');
      el = el.parentElement;
    }
  }
  var style = document.getElementById('rb-captcha-only-style');
  if (!style) {
    style = document.createElement('style');
    style.id = 'rb-captcha-only-style';
    document.head.appendChild(style);
  }
  style.textContent = any
    ? 'html, body { background: transparent !important; } body > *:not([data-rb-keep="1"]) { display: none !important; }'
    : '';
  return JSON.stringify({ ok: any });
})()
''';

/// 在两步路登录页切换到“手机免注册登录”（短信验证码）标签。
const String kLoginSwitchSmsJs = r'''
(function () {
  var mobile = document.getElementById('mobile');
  if (mobile && mobile.offsetParent !== null) return JSON.stringify({ ok: true, already: true });
  var labels = /^(手机免注册登录|短信验证码登录|短信登录|验证码登录|短信验证码|手机验证码登录|短信登录\/注册)$/;
  var els = document.querySelectorAll('ul.tab li, .tab li, a,button,li,[role="tab"]');
  for (var i = 0; i < els.length; i++) {
    var t = (els[i].innerText || '').replace(/\s+/g, '');
    if (t && t.length <= 10 && labels.test(t)) {
      try { els[i].click(); } catch (e) { continue; }
      return JSON.stringify({ ok: true, text: t });
    }
  }
  return JSON.stringify({ ok: false });
})()
''';

/// 切换短信标签、填入手机号并点击“获取验证码”。
/// 使用前替换 __RB_PHONE__ 为 JSON 字符串。
const String kLoginSendCodeJs = r'''
(function () {
  var phone = __RB_PHONE__;
  if (!phone) return JSON.stringify({ ok: false, error: 'empty-phone' });
  var mobile = document.getElementById('mobile');
  if (!mobile || mobile.offsetParent === null) {
    var labels = /^(手机免注册登录|短信验证码登录|短信登录|验证码登录|短信验证码|手机验证码登录|短信登录\/注册)$/;
    var tabs = document.querySelectorAll('ul.tab li, .tab li, a,button,li,[role="tab"]');
    for (var i = 0; i < tabs.length; i++) {
      var t = (tabs[i].innerText || '').replace(/\s+/g, '');
      if (t && t.length <= 10 && labels.test(t)) {
        try { tabs[i].click(); } catch (e) {}
        break;
      }
    }
  }
  mobile = document.getElementById('mobile');
  if (!mobile || mobile.offsetParent === null) {
    return JSON.stringify({ ok: false, error: 'no-sms-tab' });
  }
  var ac = document.getElementById('areaCode');
  if (ac) ac.value = '86';
  mobile.focus();
  var proto = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
  if (proto && proto.set) {
    proto.set.call(mobile, phone);
  } else {
    mobile.value = phone;
  }
  mobile.dispatchEvent(new Event('input', { bubbles: true }));
  mobile.dispatchEvent(new Event('change', { bubbles: true }));
  var btn = document.getElementById('sendVcode2');
  if (btn) {
    btn.click();
    return JSON.stringify({ ok: true, via: 'btn' });
  }
  if (typeof sendCode === 'function') {
    sendCode();
    return JSON.stringify({ ok: true, via: 'fn' });
  }
  return JSON.stringify({ ok: false, error: 'no-send-btn' });
})()
''';

/// 在短信登录表单填入手机号与验证码并触发登录。
/// 使用前替换 __RB_PHONE__ / __RB_CODE__ 为 JSON 字符串。
const String kLoginSubmitSmsJs = r'''
(function () {
  var phone = __RB_PHONE__;
  var code = __RB_CODE__;
  var mobile = document.getElementById('mobile');
  if (!mobile || mobile.offsetParent === null) {
    var labels = /^(手机免注册登录|短信验证码登录|短信登录|验证码登录|短信验证码|手机验证码登录|短信登录\/注册)$/;
    var tabs = document.querySelectorAll('ul.tab li, .tab li, a,button,li,[role="tab"]');
    for (var i = 0; i < tabs.length; i++) {
      var t = (tabs[i].innerText || '').replace(/\s+/g, '');
      if (t && t.length <= 10 && labels.test(t)) {
        try { tabs[i].click(); } catch (e) {}
        break;
      }
    }
  }
  mobile = document.getElementById('mobile');
  var vcode = document.getElementById('vcode');
  if (!mobile || !vcode) return JSON.stringify({ ok: false, error: 'no-sms-form' });
  var ac = document.getElementById('areaCode');
  if (ac) ac.value = '86';
  var agree = document.getElementById('agree');
  if (agree && (agree.className || '').indexOf('unchecked') >= 0) {
    try { agree.click(); } catch (e) {}
  }
  function set(el, val) {
    el.focus();
    var proto = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
    if (proto && proto.set) {
      proto.set.call(el, val);
    } else {
      el.value = val;
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }
  set(mobile, phone);
  set(vcode, code);
  if (typeof registerLogin === 'function') {
    registerLogin();
    return JSON.stringify({ ok: true, via: 'fn' });
  }
  var forms = document.querySelectorAll('form');
  var btn = forms.length ? forms[0].querySelector('.login-button') : null;
  if (btn) {
    btn.click();
    return JSON.stringify({ ok: true, via: 'btn' });
  }
  return JSON.stringify({ ok: false, error: 'no-login-btn' });
})()
''';

/// 读取短信登录页状态（验证码是否已发送、滑块状态、错误提示）。
const String kLoginSmsStateJs = r'''
(function () {
  var mobile = document.getElementById('mobile');
  var code = document.getElementById('vcode');
  var btn = document.getElementById('sendVcode2');
  var popup = document.getElementById('aliyunCaptcha-window-popup');
  var img = document.getElementById('aliyunCaptcha-img');
  var piece = document.getElementById('aliyunCaptcha-puzzle');
  var slider = document.getElementById('aliyunCaptcha-sliding-slider');
  var sr = slider ? slider.getBoundingClientRect() : null;
  var popupCls = popup && popup.className ? String(popup.className) : '';
  var popupVis = false;
  if (popup) {
    var pcs = window.getComputedStyle(popup);
    popupVis = pcs.display !== 'none' && pcs.visibility !== 'hidden' && parseFloat(pcs.opacity || '1') > 0.05;
  }
  var layerEl = document.querySelector('.lola-msg .layui-layer-content, .layui-layer-content');
  var paramEl = document.querySelector('input[name="_captchaVerifyParam"]');
  var bodyText = document.body ? (document.body.textContent || '') : '';
  return JSON.stringify({
    href: location.href,
    stale: window.__rbLoginNav === true,
    ready: document.readyState === 'complete',
    smsTab: !!(mobile && mobile.offsetParent !== null),
    hasForm: !!(mobile && code),
    shown: !!(popupVis && img && img.src && piece && piece.src && sr && sr.width > 0),
    popupVis: popupVis,
    popupCls: popupCls,
    paramLen: (paramEl && paramEl.value) ? paramEl.value.length : 0,
    sent: !!(btn && /重新获取/.test(btn.innerText || '')),
    btnText: btn ? (btn.innerText || '').trim() : '',
    layerText: layerEl ? (layerEl.innerText || '').trim().slice(0, 120) : '',
    challenge: /安全检测|正在被调试|客户端异常|人机验证/.test(bodyText)
  });
})()
''';

/// 还原被验证码浮层隐藏的登录页内容，便于发送验证码后继续在同一页面提交登录。
const String kLoginRestorePageJs = r'''
(function () {
  var style = document.getElementById('rb-captcha-only-style');
  if (style) style.textContent = '';
  var els = document.querySelectorAll('[data-rb-keep]');
  for (var i = 0; i < els.length; i++) els[i].removeAttribute('data-rb-keep');
  return JSON.stringify({ ok: true });
})()
''';

/// 主动打开验证码弹窗（移动端页面有时按钮 click 不会触发 show）。
const String kLoginShowCaptchaJs = r'''
(function () {
  try {
    if (window._captcha && typeof window._captcha.show === 'function') {
      window._captcha.show();
      return 'ok';
    }
    return 'no-inst';
  } catch (e) {
    return 'err';
  }
})()
''';
