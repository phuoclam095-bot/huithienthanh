/* ============================================================================
 * CheckLive — bảng theo dõi theo UID Telegram
 * Dữ liệu: trang KHÔNG chứa khoá cơ sở dữ liệu. Người dùng đăng nhập bằng
 *   Telegram Login Widget; n8n xác minh chữ ký bằng bot token rồi cấp token
 *   phiên. Mọi yêu cầu gửi token phiên qua webhook n8n (cfg.WEBHOOK_URL);
 *   server tự suy ra UID Telegram và chỉ trả dữ liệu của đúng UID đó.
 * Thao tác thêm / sửa / tạm dừng / xóa: webhook chỉ cho đúng UID sở hữu.
 * Thông báo đẩy: OneSignal Web SDK v16 (tuỳ chọn) — gắn thiết bị với UID (OneSignal.login)
 *   để chỉ nhận thông báo của nick thuộc UID đó; bấm thông báo mở link (?nick=… / link FB).
 * PWA: manifest + service worker + cài ứng dụng
 * Ghi chú: mọi chữ hiển thị cho người dùng đều bằng tiếng Việt đơn giản, không dùng thuật ngữ kỹ thuật.
 * ========================================================================== */
(function () {
  'use strict';

  var DEFAULTS = {
    WEBHOOK_URL: '',
    ONESIGNAL_APP_ID: '',
    TELEGRAM_BOT_USERNAME: 'Dvfb_live_bot',
    SITE_NAME: 'CheckLive',
    SITE_TAGLINE: 'Cập nhật trạng thái tự động',
    POLL_SECONDS: 20,
    SHOW_NOTES: true,
    SHOW_PAUSED: true,
  };
  var cfg = Object.assign({}, DEFAULTS, window.CHECKLIVE_CONFIG || {});
  var SESSION_KEY = 'checklive-web-session';

  var STATUS = {
    live: { tone: 'live', label: 'LIVE' },
    die: { tone: 'die', label: 'DIE' },
    pending: { tone: 'wait', label: 'ĐANG CHỜ' },
    unknown: { tone: 'wait', label: 'CHƯA RÕ' },
  };
  var KIND = { username: 'Username', profile: 'Hồ sơ', page: 'Trang' };
  // Logo + màu thương hiệu thật của từng ứng dụng (SVG nội tuyến, không cần tải ảnh ngoài)
  var BRAND_ICONS = {
    facebook: '<span class="brand-badge brand-fb" aria-hidden="true"><svg viewBox="0 0 24 24"><path fill="#fff" d="M13.5 21v-7h2.3l.35-2.7H13.5V9.6c0-.78.22-1.3 1.33-1.3h1.42V5.88c-.25-.03-1.1-.1-2.08-.1-2.06 0-3.47 1.26-3.47 3.57v2H8.4V14h2.3v7h2.8z"/></svg></span>',
    instagram: '<span class="brand-badge brand-ig" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="1.9"><rect x="5" y="5" width="14" height="14" rx="4.2"/><circle cx="12" cy="12" r="3.4"/><circle cx="16.9" cy="7.1" r="1.05" fill="#fff" stroke="none"/></svg></span>',
    tiktok: '<span class="brand-badge brand-tt" aria-hidden="true"><svg viewBox="0 0 24 24"><path fill="#25F4EE" d="M14.2 4.2h2.3c.25 1.9 1.5 3.4 3.5 3.8v2.4c-1.4-.05-2.6-.5-3.6-1.25v5.35a5.35 5.35 0 1 1-5.35-5.35c.32 0 .63.03.93.08v2.55a2.9 2.9 0 1 0 2.05 2.78V4.2z"/><path fill="#FE2C55" d="M13.6 4.6h2.3c.25 1.9 1.5 3.4 3.5 3.8v2.4c-1.4-.05-2.6-.5-3.6-1.25v5.35a5.35 5.35 0 1 1-5.35-5.35c.32 0 .63.03.93.08v2.55a2.9 2.9 0 1 0 2.05 2.78V4.6z"/><path fill="#fff" d="M13.9 4.4h2.3c.25 1.9 1.5 3.4 3.5 3.8v2.4c-1.4-.05-2.6-.5-3.6-1.25v5.35a5.35 5.35 0 1 1-5.35-5.35c.32 0 .63.03.93.08v2.55a2.9 2.9 0 1 0 2.05 2.78V4.4z"/></svg></span>',
  };
  var PLATFORMS = {
    facebook: { label: 'Facebook' },
    instagram: { label: 'Instagram' },
    tiktok: { label: 'TikTok' },
  };
  var TABS = [
    { id: 'all', label: 'Tất cả', icon: '📋' },
    { id: 'live', label: 'LIVE', icon: '🟢' },
    { id: 'die', label: 'DIE', icon: '🔴' },
    { id: 'wait', label: 'Đang chờ', icon: '⏳' },
    { id: 'paused', label: 'Tạm dừng', icon: '⏸' },
  ];
  var PALETTES = [
    ['#6366f1', '#06b6d4'], ['#8b5cf6', '#ec4899'], ['#0ea5e9', '#22d3ee'],
    ['#f59e0b', '#ef4444'], ['#10b981', '#0ea5e9'], ['#f43f5e', '#8b5cf6'],
    ['#14b8a6', '#6366f1'], ['#eab308', '#f97316'],
  ];
  var ARROW_SVG = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 17 17 7M9 7h8v9"/></svg>';
  var THEME_KEY = 'checklive-theme';

  var state = {
    targets: [],
    ownerUid: '',
    ownerName: '',
    token: '',
    platformFilter: 'all',
    paywall: null,
    paywallBlocked: false,
    payment: null,
    paymentStarting: false,
    payPrice: 30000,
    payDays: 30,
    payMonths: 1,
    payPackages: { '1': 30000, '3': 80000, '6': 150000, '12': 300000 },
    access: null,
    telegramNotify: true,
    tgPrefBusy: false,
    filter: 'all',
    search: '',
    sortBy: 'created',
    onlyNotes: false,
    setup: false,
    libError: false,
    error: null,
    loaded: false,
    lastSync: null,
    conn: 'connecting',
    highlightUrl: null,
    flashUrl: null,
    newUrls: {},
    pendingScroll: null,
    deepLinkWanted: null,
  };

  var pollingTimer = null;
  var payPollTimer = null;
  var payClockTimer = null;
  var renderTimer = null;
  var flashTimer = null;
  var oneSignal = null;
  var deferredPrompt = null;
  var lastListSig = '';
  var lastTabsSig = '';
  var lastPlatformSig = '';
  var editingUrl = null;
  var deletingUrl = null;
  var addingBusy = false;
  var tgBusy = false;
  var loggingIn = false;
  var notifyBusy = false;

  /* ------------------------------------------------------------------ helpers */
  function $(sel, root) { return (root || document).querySelector(sel); }
  function esc(v) {
    return String(v == null ? '' : v)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }
  function pad(n) { return String(n).padStart(2, '0'); }
  function webhookUrl() {
    var url = String(cfg.WEBHOOK_URL || '').trim();
    if (!/^https?:\/\/[^\s]+$/i.test(url)) return '';
    if (url.indexOf('YOUR-') !== -1 || url.indexOf('YOUR_') !== -1) return '';
    return url;
  }
  function isConfigured() {
    return !!webhookUrl();
  }
  // Gửi yêu cầu dạng form (không gây preflight CORS) tới webhook n8n.
  // Trả về {ok:true,...} hoặc {ok:false, error:'network'} — không bao giờ ném lỗi ra ngoài.
  function webCall(payload) {
    var url = webhookUrl();
    if (!url) return Promise.resolve({ ok: false, error: 'disabled' });
    var data = Object.assign({}, payload || {});
    // Token phiên đăng nhập được gửi tự động; server tự suy ra UID, không nhận UID từ trình duyệt.
    if (state.token && data.token === undefined) data.token = state.token;
    var body = new URLSearchParams();
    Object.keys(data).forEach(function (k) {
      var v = data[k];
      if (v !== undefined && v !== null) body.set(k, String(v));
    });
    return fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body.toString(),
      cache: 'no-store',
    }).then(function (res) {
      if (!res || !res.ok) throw new Error('HTTP ' + (res ? res.status : '?'));
      return res.json();
    }).then(function (data) {
      if (data && typeof data === 'object') return data;
      return { ok: false, error: 'network' };
    }).catch(function (err) {
      console.warn('webhook error', err);
      return { ok: false, error: 'network' };
    });
  }
  function oneSignalConfigured() {
    var id = String(cfg.ONESIGNAL_APP_ID || '').trim();
    return id.length > 8 && id.indexOf('YOUR_') === -1;
  }
  function validTelegramUid(uid) {
    return /^-?[0-9]{3,30}$/.test(String(uid || '').trim());
  }
  function isLoggedIn() {
    return !!state.token && validTelegramUid(state.ownerUid);
  }
  function applyUidUi() {
    var logged = isLoggedIn();
    var needsSetup = !!state.setup || !!state.libError;
    var paywall = logged && !!state.paywall;
    var paywallBlocked = paywall && !!state.paywallBlocked;
    var gate = $('#uid-gate');
    if (gate) gate.hidden = logged || needsSetup;
    var content = $('#app-content');
    if (content) content.hidden = (!logged && !needsSetup) || (paywallBlocked && !needsSetup);
    var pw = $('#paywall');
    if (pw) pw.hidden = !(paywall && !needsSetup);
    // Nút thanh toán luôn có cho khách (dùng thử / đã trả phí); admin được miễn phí nên ẩn.
    var payBtn = $('#btn-payment');
    if (payBtn) {
      var isAdmin = !!(state.access && state.access.reason === 'admin');
      payBtn.hidden = !logged || needsSetup || isAdmin || paywall;
    }
    updateBulkButtons();
    if (!logged && !needsSetup) startTelegramLogin(false);
  }
  function fmtAbs(ts) {
    var n = Number(ts);
    if (!n) return '—';
    var d = new Date((n + 7 * 3600) * 1000);
    return pad(d.getUTCHours()) + ':' + pad(d.getUTCMinutes()) + ':' + pad(d.getUTCSeconds()) + ' ' + pad(d.getUTCDate()) + '/' + pad(d.getUTCMonth() + 1) + '/' + d.getUTCFullYear();
  }
  function fmtClock(ts) {
    var d = ts ? new Date(ts) : new Date();
    return pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
  }
  function fmtDur(ms) {
    var v = Math.max(0, Math.round(Number(ms) || 0));
    if (v < 1000) return String(Math.round(v / 10) / 100).replace('.', ',') + ' giây';
    var total = Math.max(0, Math.round(v / 1000));
    var units = [
      [Math.floor(total / 86400), 'ngày'],
      [Math.floor((total % 86400) / 3600), 'giờ'],
      [Math.floor((total % 3600) / 60), 'phút'],
      [total % 60, 'giây'],
    ];
    var start = 0;
    while (start < units.length - 1 && !units[start][0]) start += 1;
    var parts = [];
    for (var i = start; i < units.length; i++) parts.push(units[i][0] + ' ' + units[i][1]);
    return parts.join(' ');
  }
  function safeUrl(raw) {
    var v = String(raw || '').trim();
    return /^https?:\/\//i.test(v) ? v : '#';
  }
  function safeAvatarUrl(raw) {
    var v = String(raw || '').trim();
    if (!/^https?:\/\//i.test(v) || v.length > 1200) return '';
    return v;
  }
  function prettyUrl(raw) {
    return String(raw || '').replace(/^https?:\/\/(www\.|m\.)?/i, '').replace(/\/+$/, '');
  }
  function hashCode(str) {
    var h = 0;
    for (var i = 0; i < str.length; i++) h = ((h << 5) - h + str.charCodeAt(i)) | 0;
    return Math.abs(h);
  }
  function paletteFor(t) {
    return PALETTES[hashCode(String(t.handle || t.url || t.display_name || 'x')) % PALETTES.length];
  }
  function displayName(t) {
    var nm = String(t.display_name || '').trim();
    if (nm) return nm;
    if (t.kind === 'username' && t.handle) return '@' + t.handle;
    if (t.handle) return 'ID ' + t.handle;
    return t.url || 'Nick';
  }
  function initialOf(t) {
    var nm = String(t.display_name || t.handle || '?').trim();
    var m = nm.match(/[A-Za-zÀ-ỹ0-9]/);
    return (m ? m[0] : '?').toUpperCase();
  }
  function uidOf(t) {
    var uid = String(t.fb_uid || '').trim();
    if (uid) return uid;
    if (t.kind === 'profile' || t.kind === 'page') return String(t.handle || '').trim();
    return '';
  }
  function viewOf(t) {
    var st = String(t.status || 'pending').toLowerCase();
    var base = STATUS[st] || STATUS.unknown;
    if (t.paused) return { tone: 'paused', label: 'TẠM DỪNG', base: base };
    return base;
  }
  function changeLabel(t) {
    var st = String(t.status || 'pending').toLowerCase();
    var lc = Number(t.live_count || 0);
    var dc = Number(t.die_count || 0);
    if (st === 'die') return lc > 0 ? 'LIVE → DIE' : 'DIE';
    if (st === 'live') return dc > 0 ? 'DIE → LIVE' : 'LIVE';
    return 'Đổi trạng thái';
  }
  // Chỉ hiện "Thời gian xử lý" trên thẻ khi nick đã từng chuyển đổi LIVE ↔ DIE.
  function hasStatusTransition(t) {
    var st = String(t.status || 'pending').toLowerCase();
    var lc = Number(t.live_count || 0);
    var dc = Number(t.die_count || 0);
    return (st === 'die' && lc > 0) || (st === 'live' && dc > 0);
  }
  // Thời gian xử lý = từ lúc thêm nick (created_at) đến lúc chuyển đổi trạng thái (last_changed_at),
  // KHÔNG phải thời gian webhook dò nick chạy (last_latency_ms chỉ là thời gian dò nội bộ).
  function processingMs(t) {
    if (!t || !hasStatusTransition(t)) return null;
    var start = Number(t.created_at || 0);
    var end = Number(t.last_changed_at || 0);
    if (!start || !end || end < start) return null;
    return Math.max(0, (end - start) * 1000);
  }
  function normalizeRow(row) {
    var r = row || {};
    var out = {};
    Object.keys(r).forEach(function (k) { out[k] = r[k]; });
    out.url = String(r.url || '').trim();
    out.handle = String(r.handle || '').trim();
    out.kind = String(r.kind || '').trim().toLowerCase();
    out.platform = String(r.platform || 'facebook').trim().toLowerCase();
    out.display_name = r.display_name == null ? null : String(r.display_name);
    out.fb_uid = r.fb_uid == null ? null : String(r.fb_uid);
    out.avatar_url = r.avatar_url == null ? null : String(r.avatar_url);
    out.note = r.note == null ? null : String(r.note);
    out.status = String(r.status || 'pending').toLowerCase();
    out.paused = !!r.paused;
    out.last_checked_at = r.last_checked_at == null ? null : Number(r.last_checked_at);
    out.last_changed_at = r.last_changed_at == null ? null : Number(r.last_changed_at);
    out.last_latency_ms = r.last_latency_ms == null ? null : Number(r.last_latency_ms);
    out.live_count = r.live_count == null ? 0 : Number(r.live_count);
    out.die_count = r.die_count == null ? 0 : Number(r.die_count);
    out.created_at = r.created_at == null ? 0 : Number(r.created_at);
    return out;
  }
  function findTarget(url) {
    for (var i = 0; i < state.targets.length; i++) {
      if (state.targets[i].url === url) return state.targets[i];
    }
    return null;
  }
  function matchesPlatform(t, f) {
    var p = String(t.platform || 'facebook').trim().toLowerCase();
    var want = f || state.platformFilter || 'all';
    return want === 'all' || p === want;
  }
  function matchesSearch(t) {
    if (!state.search) return true;
    var hay = [t.display_name, t.handle, t.fb_uid, t.note, t.url, t.status, viewOf(t).label, t.kind, t.platform]
      .filter(Boolean).join(' ').toLowerCase();
    return hay.indexOf(state.search) !== -1;
  }
  function matchesFilter(t, f) {
    if (f === 'all') return true;
    if (f === 'paused') return !!t.paused;
    if (t.paused) return false;
    var st = String(t.status || 'pending').toLowerCase();
    if (f === 'live') return st === 'live';
    if (f === 'die') return st === 'die';
    if (f === 'wait') return st !== 'live' && st !== 'die';
    return true;
  }
  function sortTargets(list) {
    var arr = list.slice();
    var byUrl = function (a, b) { return String(a.url || '').localeCompare(String(b.url || '')); };
    var createdDesc = function (a, b) { return (Number(b.created_at || 0) - Number(a.created_at || 0)) || byUrl(a, b); };
    if (state.sortBy === 'changed') {
      arr.sort(function (a, b) {
        return (Number(b.last_changed_at || 0) - Number(a.last_changed_at || 0)) || createdDesc(a, b);
      });
    } else if (state.sortBy === 'name') {
      arr.sort(function (a, b) {
        return displayName(a).localeCompare(displayName(b), 'vi', { sensitivity: 'base' }) || createdDesc(a, b);
      });
    } else {
      arr.sort(createdDesc);
    }
    return arr;
  }
  function countTargets(list) {
    var c = { all: list.length, live: 0, die: 0, wait: 0, paused: 0 };
    list.forEach(function (t) {
      if (t.paused) { c.paused += 1; return; }
      if (t.status === 'live') c.live += 1;
      else if (t.status === 'die') c.die += 1;
      else c.wait += 1;
    });
    return c;
  }

  /* ------------------------------------------------------------------ theme */
  function applyTheme(theme) {
    var t = theme === 'light' ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', t);
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', t === 'light' ? '#f2f5fb' : '#0b1220');
    try { localStorage.setItem(THEME_KEY, t); } catch (e) { /* ignore */ }
  }
  function initTheme() {
    var saved = null;
    try { saved = localStorage.getItem(THEME_KEY); } catch (e) { /* ignore */ }
    if (saved !== 'light' && saved !== 'dark') {
      saved = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
    }
    applyTheme(saved);
  }
  function toggleTheme() {
    applyTheme(document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark');
  }

  /* ------------------------------------------------------------------ connection UI */
  function setConn(mode) {
    state.conn = mode;
    var eb = $('.eyebrow');
    if (!eb) return;
    eb.classList.remove('is-live', 'is-poll', 'is-off');
    var text = 'Đang kết nối…';
    if (mode === 'live') { eb.classList.add('is-live'); text = 'Đang cập nhật trực tiếp'; }
    else if (mode === 'poll') { eb.classList.add('is-poll'); text = 'Tự động làm mới mỗi ' + Number(cfg.POLL_SECONDS || 20) + ' giây'; }
    else if (mode === 'off') { eb.classList.add('is-off'); text = 'Mất kết nối — đang thử lại…'; }
    $('#conn-text').textContent = text;
  }

  /* ------------------------------------------------------------------ render: stats / tabs */
  function renderStats(counts) {
    // Hàng thống kê riêng đã bỏ để tránh lặp với các tab lọc trạng thái (số lượng nằm ngay trên tab).
    var total = $('#stat-total');
    if (!total) return;
    total.textContent = String(counts.all);
    $('#stat-live').textContent = String(counts.live);
    $('#stat-die').textContent = String(counts.die);
    $('#stat-wait').textContent = String(counts.wait);
    $('#stat-paused').textContent = String(counts.paused);
  }
  function renderTabs(countsBySearch) {
    var host = $('#tabs');
    if (!host) return;
    var sig = TABS.map(function (t) { return t.id + ':' + (countsBySearch[t.id] || 0); }).join('|') + '|' + state.filter;
    if (sig === lastTabsSig) return;
    lastTabsSig = sig;
    host.innerHTML = TABS.map(function (t) {
      var active = state.filter === t.id;
      return '<button class="tab' + (active ? ' active' : '') + '" type="button" role="tab" aria-selected="' + (active ? 'true' : 'false') + '" data-filter="' + t.id + '">' +
        '<span aria-hidden="true">' + t.icon + '</span>' + esc(t.label) +
        '<span class="tab-count">' + (countsBySearch[t.id] || 0) + '</span></button>';
    }).join('');
  }
  function renderPlatformTabs(list) {
    var host = $('#platform-tabs');
    if (!host) return;
    var counts = { all: list.length, facebook: 0, instagram: 0, tiktok: 0 };
    list.forEach(function (t) {
      var p = String(t.platform || 'facebook').toLowerCase();
      if (counts[p] != null) counts[p] += 1;
    });
    var order = [
      { id: 'all', label: 'Tất cả' },
      { id: 'facebook', label: 'Facebook' },
      { id: 'instagram', label: 'Instagram' },
      { id: 'tiktok', label: 'TikTok' },
    ];
    var sig = state.platformFilter + '|' + order.map(function (p) { return p.id + ':' + (counts[p.id] || 0); }).join('|');
    if (sig === lastPlatformSig) return;
    lastPlatformSig = sig;
    host.innerHTML = order.map(function (p) {
      var active = state.platformFilter === p.id;
      var ic = p.id === 'all' ? '<span class="brand-badge brand-all" aria-hidden="true">🌐</span>' : BRAND_ICONS[p.id];
      return '<button class="ptab ptab-' + p.id + (active ? ' active' : '') + '" type="button" role="tab" aria-selected="' + (active ? 'true' : 'false') + '" data-platform="' + p.id + '">' +
        ic + '<span>' + esc(p.label) + '</span><span class="tab-count">' + (counts[p.id] || 0) + '</span></button>';
    }).join('');
  }

  /* ------------------------------------------------------------------ render: card */
  function cardHtml(t) {
    var v = viewOf(t);
    var name = displayName(t);
    var uid = uidOf(t);
    var palette = paletteFor(t);
    var avatarUrl = safeAvatarUrl(t.avatar_url);
    var pfKey = (t.platform && PLATFORMS[t.platform]) ? t.platform : 'facebook';
    var kindLabel = (BRAND_ICONS[pfKey] || BRAND_ICONS.facebook) + ' ' + PLATFORMS[pfKey].label + (pfKey === 'facebook' && KIND[t.kind] ? ' · ' + KIND[t.kind] : '');
    var handleText = (t.kind === 'username' && t.handle && (t.platform && t.platform !== 'facebook' || t.display_name)) ? '@' + t.handle : '';
    var classes = ['card', 'tone-' + v.tone];
    if (state.highlightUrl && state.highlightUrl === t.url) classes.push('is-highlight');
    if (state.flashUrl && state.flashUrl === t.url) classes.push('is-flash');
    if (state.newUrls[t.url]) classes.push('is-new');

    var noteHtml = (cfg.SHOW_NOTES && t.note)
      ? '<div class="card-note"><span class="ico" aria-hidden="true">📝</span><span>' + esc(t.note) + '</span></div>'
      : '';

    var meta = [];
    if (t.last_changed_at) {
      meta.push('<span class="meta-chip is-change" title="Thời gian đổi trạng thái">🔄 ' + esc(changeLabel(t)) + ': <b>' + esc(fmtAbs(t.last_changed_at)) + '</b></span>');
    }
    if (t.last_checked_at) {
      meta.push('<span class="meta-chip" title="Lần kiểm tra gần nhất">✅ Kiểm tra: ' + esc(fmtAbs(t.last_checked_at)) + '</span>');
    }
    var procMs = processingMs(t);
    if (procMs != null) {
      meta.push('<span class="meta-chip" title="Từ lúc thêm vào đến khi chuyển đổi trạng thái">⚡ Thời gian xử lý: <b>' + esc(fmtDur(procMs)) + '</b></span>');
    }
    if (!meta.length) meta.push('<span class="meta-chip">🕒 Chưa có lần kiểm tra nào</span>');

    var toggleLabel = t.paused ? '▶️ Theo dõi tiếp' : '⏸ Tạm dừng';
    var toggleClass = t.paused ? ' chip-resume' : ' chip-pause';
    var actions =
      '<div class="card-actions">' +
        '<button class="chip-btn chip-check" type="button" data-act="check" data-url="' + esc(t.url) + '" title="Kiểm tra trạng thái nick này ngay">⚡ Kiểm tra ngay</button>' +
        '<button class="chip-btn' + toggleClass + '" type="button" data-act="toggle" data-url="' + esc(t.url) + '" title="' + (t.paused ? 'Bật lại theo dõi nick này' : 'Tạm dừng theo dõi nick này') + '">' + toggleLabel + '</button>' +
        '<button class="chip-btn" type="button" data-act="edit" data-url="' + esc(t.url) + '" title="Sửa tên hiển thị / ghi chú">✏️ Sửa</button>' +
        '<button class="chip-btn chip-share" type="button" data-act="share" data-url="' + esc(t.url) + '" title="Gửi / sao chép link Facebook của nick">📤 Gửi link</button>' +
        '<button class="chip-btn chip-danger" type="button" data-act="delete" data-url="' + esc(t.url) + '" title="Xóa nick khỏi danh sách theo dõi">🗑 Xóa</button>' +
      '</div>';

    return '<article class="' + classes.join(' ') + '" data-url="' + esc(t.url) + '" style="--a1:' + palette[0] + ';--a2:' + palette[1] + '">' +
      '<div class="card-head">' +
        '<div class="avatar' + (avatarUrl ? ' has-img' : '') + '" aria-hidden="true">' +
          (avatarUrl ? '<img class="avatar-img" src="' + esc(avatarUrl) + '" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer" onerror="this.parentNode.classList.remove(\'has-img\');this.remove();">' : '') +
          '<span class="avatar-initial">' + esc(initialOf(t)) + '</span>' +
        '</div>' +
        '<div class="who">' +
          '<h3 class="name"><span class="name-text" title="' + esc(name) + '">' + esc(name) + '</span>' +
            (uid ? '<span class="uid-chip" title="UID Facebook">🆔 ' + esc(uid) + '</span>' : '') +
          '</h3>' +
          '<div class="sub"><span class="kind-chip platform-chip platform-' + pfKey + '">' + kindLabel + '</span>' +
            (handleText ? '<span class="handle" title="' + esc(handleText) + '">' + esc(handleText) + '</span>' : '') +
          '</div>' +
        '</div>' +
        '<span class="pill" title="Trạng thái hiện tại"><span class="pill-dot" aria-hidden="true"></span>' + esc(v.label) + '</span>' +
      '</div>' +
      noteHtml +
      '<a class="card-link" href="' + esc(safeUrl(t.url)) + '" target="_blank" rel="noopener noreferrer" title="Mở ' + esc(PLATFORMS[pfKey].label) + ': ' + esc(t.url) + '">' +
        '<span class="ico" aria-hidden="true">🔗</span><span class="link-text">' + esc(prettyUrl(t.url)) + '</span>' + ARROW_SVG +
      '</a>' +
      '<div class="meta">' + meta.join('') + '</div>' +
      actions +
    '</article>';
  }

  /* ------------------------------------------------------------------ render: notice / empty */
  function noticeHtml() {
    if (state.setup) {
      return '<div class="notice-card is-warn"><div class="notice-icon">⚙️</div><div class="notice-body">' +
        '<strong>Trang chưa được kết nối dữ liệu</strong>' +
        '<p>Vui lòng liên hệ quản trị viên để cấu hình nguồn dữ liệu. Sau khi hoàn tất, tải lại trang để xem danh sách nick.</p>' +
        '<div class="notice-actions"><button class="btn btn-primary" type="button" data-action="reload">🔄 Tải lại trang</button></div></div></div>';
    }
    if (state.libError) {
      return '<div class="notice-card is-error"><div class="notice-icon">📡</div><div class="notice-body">' +
        '<strong>Không tải được dữ liệu</strong>' +
        '<p>Không thể kết nối tới nguồn dữ liệu. Vui lòng kiểm tra mạng rồi thử lại.</p>' +
        '<div class="notice-actions"><button class="btn btn-primary" type="button" data-action="reload">🔄 Tải lại trang</button></div></div></div>';
    }
    if (state.error) {
      return '<div class="notice-card is-error"><div class="notice-icon">⚠️</div><div class="notice-body">' +
        '<strong>Không tải được dữ liệu</strong>' +
        '<p>Vui lòng kiểm tra kết nối mạng và thử lại. Nếu tình trạng vẫn tiếp diễn, hãy liên hệ quản trị viên.</p>' +
        '<div class="notice-actions"><button class="btn btn-primary" type="button" data-action="retry">🔄 Thử lại</button></div></div></div>';
    }
    return '';
  }
  function renderNotice() {
    var host = $('#notice');
    var html = noticeHtml();
    if (!html) { host.hidden = true; host.innerHTML = ''; return; }
    host.hidden = false;
    if (host.innerHTML !== html) host.innerHTML = html;
  }
  function emptyHtml(hasAnyTargets) {
    if (hasAnyTargets) {
      return '<div class="empty-card"><div class="empty-icon">🔍</div><h3>Không có nick phù hợp</h3>' +
        '<p>Không tìm thấy nick nào khớp bộ lọc hoặc từ khoá hiện tại. Thử đổi bộ lọc hoặc xoá từ khoá tìm kiếm.</p>' +
        '<div class="empty-actions"><button class="btn btn-primary" type="button" data-action="clear-filters">🧹 Xoá bộ lọc &amp; tìm kiếm</button></div></div>';
    }
    return '<div class="empty-card"><div class="empty-icon">📭</div><h3>Chưa có nick nào đang theo dõi</h3>' +
      '<p>Bấm <b>Thêm link theo dõi</b> để thêm link Facebook, Instagram hoặc TikTok kèm ghi chú, hoặc nhắn bot Telegram bằng <b>/add &lt;link&gt; &lt;ghi chú&gt;</b>. Danh sách và trạng thái sẽ tự cập nhật tại đây.</p>' +
      '<div class="empty-actions"><button class="btn btn-primary" type="button" data-action="open-add">➕ Thêm link theo dõi</button>' +
      '<button class="btn btn-tg" type="button" data-action="open-telegram">🔔 Nhận thông báo Telegram</button></div></div>';
  }

  function renderAccessBanner() {
    var el = $('#access-banner');
    if (!el) return;
    var a = state.access || null;
    var html = '';
    if (a && a.reason === 'trial' && a.trial_ends_at) {
      var left = Math.max(0, Number(a.trial_ends_at) - Math.floor(Date.now() / 1000));
      var h = Math.floor(left / 3600), m = Math.floor((left % 3600) / 60);
      html = '🎁 <strong>Bạn đang dùng thử miễn phí</strong> — còn <strong>' + h + ' giờ ' + m + ' phút</strong> (hết hạn ' + esc(fmtAbs(a.trial_ends_at)) + '). Gia hạn <strong>' + esc(fmtVnd(a.price || state.payPrice || 30000)) + '/' + esc(String(a.days || state.payDays || 30)) + ' ngày</strong> bằng mã VietQR — hệ thống tự cộng dồn ngày và kích hoạt.';
    } else if (a && a.reason === 'paid' && a.paid_until) {
      html = '✅ <strong>Gói sử dụng còn hạn</strong> đến ' + esc(fmtAbs(a.paid_until)) + ' — cảm ơn bạn đã gia hạn CheckLive. Gia hạn sớm được cộng dồn thêm ngày.';
    }
    el.hidden = !html;
    if (html) {
      el.innerHTML = '<div class="access-banner-row"><div>' + html + '</div><button class="btn btn-pay btn-banner-pay" type="button" data-action="open-pay">💳 Thanh toán / Gia hạn</button></div>';
    } else {
      el.innerHTML = '';
    }
  }

  function setBulkMenu(open) {
    var menu = $('#bulk-menu');
    var btn = $('#btn-more-actions');
    if (menu) menu.hidden = !open;
    if (btn) btn.setAttribute('aria-expanded', open ? 'true' : 'false');
  }
  function updateBulkButtons() {
    var show = isLoggedIn() && !state.setup && !state.paywallBlocked && state.targets.length > 0;
    var wrap = $('#bulk-menu-wrap');
    if (wrap) wrap.hidden = !show;
    if (!show) setBulkMenu(false);
  }

  function renderReferralBanner() {
    var el = $('#referral-banner');
    if (!el) return;
    var a = state.access || null;
    var code = a && a.referral_code ? String(a.referral_code).trim() : '';
    var wallet = Number(a && a.wallet_balance || 0);
    if (!code) { el.hidden = true; el.innerHTML = ''; return; }
    el.hidden = false;
    el.innerHTML = '<div class="access-banner-row"><div>🎁 Mã giới thiệu của bạn: <strong class="ref-code">' + esc(code) + '</strong>' +
      '<button class="link-btn ref-copy-btn" type="button" data-action="copy-ref" data-code="' + esc(code) + '">Sao chép</button>' +
      ' · 💰 Ví hoa hồng: <strong class="ref-wallet">' + esc(fmtVnd(wallet)) + '</strong>' +
      '<span> — nhận 10% mỗi lần người được giới thiệu nạp tiền.</span></div></div>';
  }

  /* ------------------------------------------------------------------ render main */
  function render() {
    renderAccessBanner();
    renderReferralBanner();
    updateBulkButtons();
    var all = sortTargets(state.targets);
    renderNotice();

    var sortSel = $('#sort-by');
    if (sortSel && sortSel.value !== state.sortBy) sortSel.value = state.sortBy;
    var notesBtn = $('#toggle-notes');
    if (notesBtn) {
      notesBtn.classList.toggle('is-active', !!state.onlyNotes);
      notesBtn.setAttribute('aria-pressed', state.onlyNotes ? 'true' : 'false');
    }

    var searched = all.filter(matchesSearch);
    renderPlatformTabs(searched);
    var platformScoped = searched.filter(function (t) { return matchesPlatform(t); });
    var countsBySearch = countTargets(platformScoped);
    renderTabs(countsBySearch);

    var visible = platformScoped.filter(function (t) { return matchesFilter(t, state.filter); });
    if (state.onlyNotes) visible = visible.filter(function (t) { return !!(t.note && String(t.note).trim()); });
    if (cfg.SHOW_PAUSED === false) visible = visible.filter(function (t) { return !t.paused; });

    var listEl = $('#list');
    var emptyEl = $('#empty');
    if (visible.length) {
      var sig = visible.map(function (t) {
        return [t.url, t.display_name, t.handle, t.kind, t.fb_uid, t.note, t.status, t.paused ? 1 : 0,
          t.last_checked_at, t.last_changed_at, t.created_at, t.live_count, t.die_count,
          state.highlightUrl === t.url ? 1 : 0, state.flashUrl === t.url ? 1 : 0, state.newUrls[t.url] ? 1 : 0].join('~');
      }).join('||');
      if (sig !== lastListSig) {
        lastListSig = sig;
        listEl.innerHTML = visible.map(cardHtml).join('');
      }
      emptyEl.hidden = true;
      emptyEl.innerHTML = '';
    } else {
      lastListSig = '';
      listEl.innerHTML = '';
      emptyEl.hidden = false;
      var ehtml = emptyHtml(all.length > 0);
      if (emptyEl.innerHTML !== ehtml) emptyEl.innerHTML = ehtml;
    }

    var updated = $('#updated-text');
    if (state.setup) updated.textContent = 'Trang chưa được kết nối dữ liệu';
    else if (state.lastSync) updated.textContent = 'Cập nhật lúc ' + fmtClock(state.lastSync) + ' · ' + all.length + ' nick đang theo dõi';
    else if (state.error || state.libError) updated.textContent = 'Chưa tải được dữ liệu';
    else updated.textContent = 'Đang tải dữ liệu…';

    var fc = $('#footer-count');
    if (fc) fc.textContent = state.lastSync ? ('Cập nhật lần cuối: ' + fmtClock(state.lastSync)) : '';
  }
  function scheduleRender() {
    if (renderTimer) return;
    renderTimer = setTimeout(function () { renderTimer = null; render(); }, 40);
  }

  /* ------------------------------------------------------------------ toasts */
  function toast(tone, ico, title, text, ms) {
    var host = $('#toasts');
    if (!host) return;
    while (host.children.length >= 3) host.removeChild(host.firstChild);
    var el = document.createElement('div');
    el.className = 'toast toast-' + (tone || 'warn');
    el.innerHTML = '<span class="toast-ico" aria-hidden="true">' + esc(ico) + '</span><div><strong>' + esc(title) + '</strong>' +
      (text ? '<span>' + esc(text) + '</span>' : '') + '</div>';
    host.appendChild(el);
    setTimeout(function () {
      el.classList.add('is-out');
      setTimeout(function () { if (el.parentNode) el.parentNode.removeChild(el); }, 240);
    }, ms || 5600);
  }
  function changeDetail(t) {
    var parts = [];
    if (t.fb_uid) parts.push('UID ' + t.fb_uid);
    if (t.last_changed_at) parts.push('Đổi trạng thái lúc ' + fmtAbs(t.last_changed_at));
    var procMs = processingMs(t);
    if (procMs != null) parts.push('Thời gian xử lý ' + fmtDur(procMs));
    return parts.join(' · ');
  }
  function toastForChange(prev, t) {
    var name = displayName(t);
    if (!prev && String(t.status || '').toLowerCase() === 'pending') { toast('live', '➕', name + ' đã được thêm vào theo dõi', 'Hệ thống sẽ kiểm tra ở lượt quét tới.'); return; }
    if (prev && !prev.paused && t.paused) { toast('warn', '⏸', name + ' đã tạm dừng theo dõi', ''); return; }
    if (prev && prev.paused && !t.paused) { toast('live', '▶️', name + ' đã theo dõi tiếp', ''); return; }
    var tail = changeDetail(t);
    if (t.status === 'live') toast('live', '🟢', name + ' vừa LIVE', tail, 6500);
    else if (t.status === 'die') toast('die', '🔴', name + ' vừa DIE', tail, 6500);
    else toast('warn', '⏳', name + ' vừa cập nhật', tail);
  }

  /* ------------------------------------------------------------------ realtime / fetch */
  function flashCard(url) {
    if (!url) return;
    state.flashUrl = url;
    if (flashTimer) clearTimeout(flashTimer);
    flashTimer = setTimeout(function () { state.flashUrl = null; scheduleRender(); }, 1400);
  }
  function startPolling() {
    if (pollingTimer) clearInterval(pollingTimer);
    var sec = Math.max(5, Number(cfg.POLL_SECONDS || 20));
    pollingTimer = setInterval(function () {
      if (!isConfigured() || !isLoggedIn() || state.paywallBlocked || document.hidden) return;
      fetchTargets({ silent: true });
    }, sec * 1000);
  }

  /* ------------------------------------------------------------------ đăng nhập Telegram + phiên */
  function getSession() {
    var token = '', uid = '', name = '';
    try {
      var raw = localStorage.getItem(SESSION_KEY);
      if (raw) {
        var obj = JSON.parse(raw);
        if (obj && typeof obj === 'object') {
          token = String(obj.token || '').trim();
          uid = String(obj.uid || '').trim();
          name = String(obj.name || '').trim();
        }
      }
    } catch (e) { token = ''; uid = ''; name = ''; }
    if (!token || !validTelegramUid(uid)) return { token: '', uid: '', name: '' };
    return { token: token, uid: uid, name: name };
  }
  function saveSession(session) {
    try {
      if (session && session.token) localStorage.setItem(SESSION_KEY, JSON.stringify({ token: session.token, uid: session.uid, name: session.name || '' }));
      else localStorage.removeItem(SESSION_KEY);
    } catch (e) { /* ignore */ }
  }
  function stopPayPolling() {
    if (payPollTimer) { clearInterval(payPollTimer); payPollTimer = null; }
    if (payClockTimer) { clearInterval(payClockTimer); payClockTimer = null; }
  }
  function clearSession() {
    stopPayPolling();
    saveSession(null);
    state.token = '';
    state.ownerUid = '';
    state.ownerName = '';
    state.targets = [];
    state.paywall = null;
    state.paywallBlocked = false;
    state.payment = null;
    state.paymentStarting = false;
    state.access = null;
    state.telegramNotify = true;
    state.tgPrefBusy = false;
    state.loaded = false;
    state.lastSync = null;
    state.highlightUrl = null;
    state.error = null;
    lastListSig = '';
    lastTabsSig = '';
  }
  function authExpired() {
    clearSession();
    applyUidUi();
    scheduleRender();
    syncOneSignalUid();
    toast('warn', '🔐', 'Phiên đăng nhập hết hạn', 'Vui lòng đăng nhập lại bằng Telegram.');
  }
  var loginPollTimer = null;
  var loginCode = '';
  var loginExpiresAt = 0;
  var loginStarting = false;
  function stopLoginPolling() {
    if (loginPollTimer) { clearInterval(loginPollTimer); loginPollTimer = null; }
  }
  function setLoginStatus(text, showRefresh) {
    var hint = $('#tg-login-hint');
    if (hint) hint.textContent = text || '';
    // Nút "Tạo mã mới" ngoài cổng đăng nhập đã ẩn: bấm "Mở Telegram để đăng nhập" sẽ tự tạo mã mới khi mã cũ hết hạn.
    var refresh = $('#tg-login-refresh');
    if (refresh) refresh.hidden = true;
  }
  function updateLoginLink() {
    var link = $('#tg-login-link');
    if (!link) return;
    var base = 'https://t.me/' + encodeURIComponent(tgBotUsername());
    link.href = loginCode ? (base + '?start=cl_' + encodeURIComponent(loginCode)) : (base + '?start=cl');
  }
  function completeTelegramLogin(res) {
    stopLoginPolling();
    loginCode = '';
    loginExpiresAt = 0;
    var session = { token: String(res.token), uid: String(res.uid), name: String(res.name || '') };
    saveSession(session);
    state.token = session.token;
    state.ownerUid = session.uid;
    state.ownerName = session.name;
    state.targets = [];
    state.loaded = false;
    state.lastSync = null;
    state.error = null;
    lastListSig = '';
    lastTabsSig = '';
    stopPayPolling();
    state.paywall = null;
    state.paywallBlocked = false;
    state.payment = null;
    state.paymentStarting = false;
    state.access = null;
    state.telegramNotify = true;
    state.tgPrefBusy = false;
    applyUidUi();
    syncOneSignalUid();
    setConn('connecting');
    loadMemberAndTargets();
    toast('live', '✅', 'Đăng nhập thành công', session.name ? ('Xin chào ' + session.name) : 'Bạn đã đăng nhập bằng Telegram.');
  }
  function pollTelegramLogin(code) {
    return webCall({ op: 'login_check', code: code, token: '' }).then(function (res) {
      if (loginCode !== code) return;
      if (res && res.ok === true && res.status === 'confirmed' && res.token && validTelegramUid(res.uid)) {
        completeTelegramLogin(res);
        return;
      }
      if (res && res.error === 'expired') {
        stopLoginPolling();
        loginCode = '';
        setLoginStatus('Mã đăng nhập đã hết hạn. Bấm “Mở Telegram để đăng nhập” để tạo mã mới rồi bấm Start.', false);
      } else if (res && (res.error === 'used' || res.error === 'code')) {
        stopLoginPolling();
        loginCode = '';
        setLoginStatus('Mã đăng nhập không còn hiệu lực. Bấm “Mở Telegram để đăng nhập” để tạo mã mới.', false);
      } else if (res && res.error === 'network') {
        setLoginStatus('Mất kết nối tạm thời — đang thử lại…');
      }
    });
  }
  function startLoginPolling() {
    stopLoginPolling();
    var code = loginCode;
    loginPollTimer = setInterval(function () {
      if (!loginCode || loginCode !== code) return;
      if (Date.now() > loginExpiresAt + 15000) {
        stopLoginPolling();
        loginCode = '';
        setLoginStatus('Mã đăng nhập đã hết hạn. Bấm “Mở Telegram để đăng nhập” để tạo mã mới rồi bấm Start.', false);
        return;
      }
      pollTelegramLogin(code);
    }, 2000);
  }
  function startTelegramLogin(force) {
    if (!isConfigured() || isLoggedIn()) return;
    if (loginStarting) return;
    if (!force && loginCode && loginPollTimer && Date.now() < loginExpiresAt - 5000) return;
    stopLoginPolling();
    loginStarting = true;
    setLoginStatus('Đang tạo mã đăng nhập…', false);
    webCall({ op: 'login_start', token: '' }).then(function (res) {
      loginStarting = false;
      if (!res || res.ok !== true || !res.code) {
        setLoginStatus('Chưa tạo được mã đăng nhập. Kiểm tra kết nối mạng rồi bấm “Mở Telegram để đăng nhập” để thử lại.', false);
        return;
      }
      loginCode = String(res.code);
      loginExpiresAt = (Number(res.expires_at) || 0) * 1000 || (Date.now() + 10 * 60 * 1000);
      updateLoginLink();
      setLoginStatus('1. Bấm “Mở Telegram để đăng nhập”.\n2. Trong Telegram bấm Start (hoặc gửi /start).\nTrang sẽ tự đăng nhập ngay khi nhận xác nhận — không cần nhập UID hay xác minh điện thoại trên trình duyệt.', false);
      startLoginPolling();
      // Nếu người dùng vừa bấm nút trước khi mã tạo xong, mở lại Telegram với mã mới
      if (force === 'open') {
        var link = $('#tg-login-link');
        if (link) { try { window.open(link.href, '_blank', 'noopener'); } catch (e) { /* ignore */ } }
      }
    });
  }
  function logoutSession() {
    var token = state.token;
    if (token) webCall({ op: 'logout', token: token });
    stopLoginPolling();
    loginCode = '';
    loginExpiresAt = 0;
    clearSession();
    closeAllModals();
    applyUidUi();
    scheduleRender();
    syncOneSignalUid();
    toast('live', '🚪', 'Đã đăng xuất', 'Bạn có thể đăng nhập lại bằng Telegram bất cứ lúc nào.');
  }
  function fetchTargets(opts) {
    opts = opts || {};
    if (!isConfigured() || !isLoggedIn() || state.paywallBlocked) return Promise.resolve();
    var wantedUid = state.ownerUid;
    return webCall({ op: 'targets' })
      .then(function (res) {
        if (state.ownerUid !== wantedUid) return; // phiên vừa đổi → bỏ kết quả cũ
        if (res && res.error === 'auth') { authExpired(); return; }
        if (res && res.error === 'payment_required') { showPaywall(res); return; }
        if (!res || res.ok !== true) throw new Error((res && res.error) || 'network');
        var data = res.targets;
        if (typeof data === 'string') { try { data = JSON.parse(data); } catch (e) { data = []; } }
        var rows = Array.isArray(data) ? data : [];
        var prevByUrl = {};
        state.targets.forEach(function (t) { prevByUrl[t.url] = t; });
        var list = rows.map(normalizeRow).filter(function (t) { return !!t.url; });
        var firstLoad = !state.loaded;
        state.targets = list;
        state.error = null;
        state.loaded = true;
        state.lastSync = Date.now();
        setConn('poll');
        if (!firstLoad) {
          list.forEach(function (t) {
            var prev = prevByUrl[t.url];
            if (!prev) {
              toastForChange(null, t);
              return;
            }
            if (prev.status !== t.status || !!prev.paused !== !!t.paused) {
              flashCard(t.url);
              toastForChange(prev, t);
            }
          });
        }
        applyDeepLink(false);
        scheduleRender();
      })
      .catch(function (err) {
        if (state.ownerUid !== wantedUid) return;
        state.error = err;
        setConn('off');
        scheduleRender();
        console.warn('fetch error', err);
        if (opts.manual) toast('warn', '⚠️', 'Không làm mới được', 'Kiểm tra kết nối mạng và thử lại.');
      });
  }

  /* ------------------------------------------------------------------ dùng thử miễn phí + thanh toán VietQR 30k/tháng */
  function fmtVnd(n) {
    var v = Math.max(0, Math.round(Number(n) || 0));
    try { return v.toLocaleString('vi-VN') + 'đ'; } catch (e) { return String(v) + 'đ'; }
  }
  function updatePayClock() {
    var el = $('#pay-countdown');
    if (!el) return;
    var pay = state.payment || {};
    var exp = Number(pay.expires_at || 0);
    if (!exp) { el.textContent = ''; return; }
    var left = Math.max(0, exp - Math.floor(Date.now() / 1000));
    if (left <= 0) { el.textContent = 'Mã QR đã hết hiệu lực — bấm “Tạo mã mới”.'; return; }
    var m = Math.floor(left / 60), s = left % 60;
    el.textContent = 'Mã QR còn hiệu lực: ' + pad(m) + ':' + pad(s);
  }
  function renderPaywallPayment(pay) {
    if (!pay) return;
    var qr = $('#pay-qr'); if (qr) qr.src = String(pay.qr_url || '');
    var amt = $('#pay-amount'); if (amt) amt.textContent = fmtVnd(pay.amount);
    var code = $('#pay-code'); if (code) code.textContent = String(pay.code || '—');
    var bank = $('#pay-bank'); if (bank) bank.textContent = String(pay.bank_code || 'VietinBank');
    var acc = $('#pay-account'); if (acc) acc.textContent = String(pay.bank_account_no || '');
    var holder = $('#pay-holder'); if (holder) holder.textContent = String(pay.bank_account_name || '');
    var status = $('#pay-status'); if (status) status.textContent = 'Đang chờ xác nhận chuyển khoản… Hệ thống tự kiểm tra mỗi 5 giây.';
    updatePayClock();
  }
  function payMonthsNow() {
    var m = Math.round(Number(state.payMonths || 1));
    return [1, 3, 6, 12].indexOf(m) !== -1 ? m : 1;
  }
  function normalizePackages(p) {
    var defaults = { '1': 30000, '3': 80000, '6': 150000, '12': 300000 };
    var out = {};
    ['1', '3', '6', '12'].forEach(function (k) {
      var v = p && Number(p[k]);
      out[k] = (v > 0 ? v : defaults[k]);
    });
    return out;
  }
  function packagePrice(months) {
    var m = String(months || 1);
    var v = state.payPackages && Number(state.payPackages[m]);
    if (v > 0) return v;
    var defaults = { '1': Number(state.payPrice || 30000), '3': 80000, '6': 150000, '12': 300000 };
    return defaults[m] || Number(state.payPrice || 30000);
  }
  function renderPaywallTerms() {
    var wrap = $('#pay-terms-wrap');
    if (wrap) wrap.hidden = false;
    var labels = { '1': '1 tháng', '3': '3 tháng', '6': '6 tháng', '12': '12 tháng' };
    var btns = document.querySelectorAll('#pay-terms .pay-term');
    Array.prototype.forEach.call(btns, function (b) {
      var m = String(Number(b.getAttribute('data-months')) || 1);
      var active = m === String(payMonthsNow());
      b.innerHTML = esc(labels[m] || (m + ' tháng')) + '<small>' + esc(fmtVnd(packagePrice(m))) + '</small>';
      b.classList.toggle('is-active', active);
      b.setAttribute('aria-pressed', active ? 'true' : 'false');
      b.disabled = !!state.paymentStarting;
    });
    var hint = $('#pay-terms-hint');
    if (hint) {
      var months = payMonthsNow();
      var total = packagePrice(months);
      var monthlyTotal = Number(state.payPrice || 30000) * months;
      var save = Math.max(0, monthlyTotal - total);
      var totalDays = Number(state.payDays || 30) * months;
      hint.textContent = months === 1
        ? 'Thanh toán một lần — ngày sử dụng được cộng dồn, không tự động trừ tiền.'
        : ('Gói ' + months + ' tháng · ' + fmtVnd(total) + (save > 0 ? (' (tiết kiệm ' + fmtVnd(save) + ')') : '') + ' = ' + totalDays + ' ngày — thanh toán một lần, không tự động trừ tiền.');
    }
  }
  function renderPaywallCopy() {
    var blocked = !!state.paywallBlocked;
    var price = Number(state.payPrice || 30000);
    var days = Number(state.payDays || 30);
    var months = payMonthsNow();
    var total = packagePrice(months);
    var totalDays = days * months;
    var title = $('#pay-title');
    var desc = $('#pay-desc');
    var hint = $('#pay-initial-hint');
    var start = $('#pay-start');
    if (blocked) {
      if (title) title.textContent = 'Dùng thử miễn phí đã kết thúc';
      if (desc) desc.innerHTML = 'Gia hạn chỉ <strong>' + esc(fmtVnd(price)) + '/' + esc(String(days)) + ' ngày</strong> để tiếp tục xem, thêm nick và nhận cảnh báo. Gói đang chọn: <strong>' + esc(fmtVnd(total)) + ' / ' + esc(String(months)) + ' tháng (' + esc(String(totalDays)) + ' ngày)</strong>. Bấm nút bên dưới để tạo mã QR VietQR — hệ thống <strong>tự cộng dồn ngày và kích hoạt ngay</strong> khi nhận đúng số tiền.';
      if (hint) hint.textContent = 'Bấm nút để tạo mã VietQR ' + fmtVnd(total) + ' cho ' + months + ' tháng (' + totalDays + ' ngày). Ngày sử dụng được cộng dồn.';
    } else {
      var a = state.access || {};
      var extra = '';
      if (a.reason === 'paid' && a.paid_until) extra = ' Gói hiện tại còn hạn đến ' + fmtAbs(a.paid_until) + '.';
      else if (a.reason === 'trial' && a.trial_ends_at) extra = ' Bạn đang dùng thử đến ' + fmtAbs(a.trial_ends_at) + '.';
      if (title) title.textContent = '💳 Thanh toán / Gia hạn sử dụng';
      if (desc) desc.innerHTML = 'Gói đang chọn: <strong>' + esc(fmtVnd(total)) + ' / ' + esc(String(months)) + ' tháng (' + esc(String(totalDays)) + ' ngày)</strong>.' + esc(extra) + ' Mỗi lần thanh toán được <strong>cộng dồn thêm ' + esc(String(totalDays)) + ' ngày</strong> — bấm nút bên dưới để tạo mã QR VietQR, hệ thống tự kích hoạt khi nhận đủ tiền.';
      if (hint) hint.textContent = 'Bấm nút để tạo mã VietQR ' + fmtVnd(total) + ' cho ' + months + ' tháng. Ngày sử dụng được cộng dồn; không tự động trừ tiền.';
    }
    if (start && !state.paymentStarting) start.textContent = '💳 Tạo mã QR thanh toán ' + fmtVnd(total);
    renderPaywallTerms();
  }
  function renderPaymentState() {
    var pay = state.payment || null;
    var initial = $('#pay-initial'); if (initial) initial.hidden = !!pay;
    var area = $('#pay-qr-area'); if (area) area.hidden = !pay;
    var check = $('#pay-check'); if (check) check.hidden = !pay;
    var nw = $('#pay-new'); if (nw) nw.hidden = !pay;
    var close = $('#pay-close'); if (close) close.hidden = !!state.paywallBlocked;
    renderPaywallTerms();
    var start = $('#pay-start');
    if (start && !state.paymentStarting) {
      start.disabled = false;
      start.textContent = '💳 Tạo mã QR thanh toán ' + fmtVnd(packagePrice(payMonthsNow()));
    }
    if (pay) renderPaywallPayment(pay);
  }
  function pollPayStatus(code) {
    if (!code || !state.payment || state.payment.code !== code) return Promise.resolve();
    return webCall({ op: 'payment_status', code: code }).then(function (res) {
      if (!state.payment || state.payment.code !== code) return;
      if (res && res.error === 'auth') { authExpired(); return; }
      if (res && res.ok === true && res.status === 'paid') {
        stopPayPolling();
        state.paywall = null;
        state.paywallBlocked = false;
        state.payment = null;
        state.paymentStarting = false;
        applyUidUi();
        toast('live', '✅', 'Thanh toán thành công', 'Đã cộng dồn ngày và kích hoạt gói sử dụng — cảm ơn bạn!');
        loadMemberAndTargets();
        return;
      }
      if (res && res.ok === true && res.status === 'expired') {
        stopPayPolling();
        var el = $('#pay-countdown'); if (el) el.textContent = 'Mã QR đã hết hiệu lực — bấm “Tạo mã mới”.';
        var st = $('#pay-status'); if (st) st.textContent = 'Mã thanh toán đã hết hạn. Bấm “Tạo mã mới” để lấy mã khác.';
        var chk = $('#pay-check'); if (chk) chk.hidden = true;
        var nw = $('#pay-new'); if (nw) nw.hidden = false;
        return;
      }
      if (res && res.ok === true && res.status === 'pending') {
        var st2 = $('#pay-status'); if (st2) st2.textContent = 'Đang chờ xác nhận chuyển khoản… Hệ thống tự kiểm tra mỗi 5 giây.';
      }
    });
  }
  function startPaywall() {
    if (!isLoggedIn() || state.paymentStarting) return;
    state.paymentStarting = true;
    stopPayPolling();
    var start = $('#pay-start');
    if (start) { start.disabled = true; start.textContent = '⏳ Đang tạo mã QR…'; }
    var hint = $('#pay-initial-hint');
    if (hint) hint.textContent = 'Đang tạo mã QR thanh toán…';
    var months = payMonthsNow();
    var total = packagePrice(months);
    var totalDays = Number(state.payDays || 30) * months;
    var refEl = $('#pay-ref-code');
    var refCode = refEl ? String(refEl.value || '').trim().toUpperCase() : '';
    webCall({ op: 'payment_start', months: months, ref_code: refCode }).then(function (res) {
      state.paymentStarting = false;
      var startBtn = $('#pay-start');
      if (startBtn) { startBtn.disabled = false; startBtn.textContent = '💳 Tạo mã QR thanh toán ' + fmtVnd(total); }
      if (res && res.error === 'auth') { authExpired(); return; }
      if (!res || res.ok !== true) {
        var msg = (res && res.error === 'admin') ? 'Tài khoản quản trị không cần thanh toán.'
          : ((res && res.error === 'bank') ? 'Chưa cấu hình tài khoản ngân hàng nhận tiền. Vui lòng liên hệ quản trị viên.'
          : (res && res.error === 'ref_code') ? 'Mã giới thiệu không hợp lệ. Vui lòng kiểm tra lại hoặc để trống.'
          : ((res && res.error === 'ref_self') ? 'Không thể dùng mã giới thiệu của chính mình.'
          : (res && res.message ? String(res.message) : 'Chưa tạo được mã thanh toán. Vui lòng thử lại.')));
        if (hint) hint.textContent = msg;
        renderPaywallTerms();
        return;
      }
      state.payment = res;
      if (hint) hint.textContent = 'Bấm nút để tạo mã VietQR ' + fmtVnd(total) + '. Mỗi lần gia hạn cộng thêm ' + totalDays + ' ngày; nếu đang còn hạn hoặc còn dùng thử thì được cộng dồn tiếp.';
      renderPaymentState();
      var code = String(res.code || '');
      payPollTimer = setInterval(function () { if (state.payment && state.payment.code === code) pollPayStatus(code); }, 5000);
      payClockTimer = setInterval(updatePayClock, 1000);
    });
  }
  function showPaywall(info, opts) {
    opts = opts || {};
    state.paywallBlocked = opts.blocked !== false;
    var blocked = state.paywallBlocked;
    state.paywall = info || { ok: false, error: 'payment_required' };
    state.payPrice = Number((info && info.price) || (state.access && state.access.price) || 30000);
    state.payDays = Number((info && info.days) || (state.access && state.access.days) || 30);
    state.payPackages = normalizePackages((info && info.packages) || (state.access && state.access.packages));
    state.payMonths = 1;
    var refEl = $('#pay-ref-code'); if (refEl) refEl.value = '';
    stopPayPolling();
    state.payment = null;
    state.paymentStarting = false;
    if (blocked) {
      state.targets = [];
      state.loaded = false;
      state.lastSync = null;
      lastListSig = '';
      lastTabsSig = '';
    }
    renderPaywallCopy();
    renderPaymentState();
    applyUidUi();
    scheduleRender();
  }
  function openPayment() {
    if (!isLoggedIn()) return;
    if (state.access && state.access.reason === 'admin') return;
    if (state.paywall) return;
    var info = {
      ok: true,
      price: Number((state.access && state.access.price) || state.payPrice || 30000),
      days: Number((state.access && state.access.days) || state.payDays || 30),
    };
    showPaywall(info, { blocked: false });
    // Khách vừa bấm nút Thanh toán → tạo mã QR ngay; còn màn hình hết hạn tự hiện thì phải bấm nút mới tạo.
    startPaywall();
  }
  function closePayment() {
    if (!state.paywall || state.paywallBlocked) return;
    if (payClockTimer) { clearInterval(payClockTimer); payClockTimer = null; }
    if (!state.payment) stopPayPolling();
    state.paywall = null;
    state.paywallBlocked = false;
    state.paymentStarting = false;
    applyUidUi();
    scheduleRender();
  }
  function loadMemberAndTargets() {
    if (!isConfigured() || !isLoggedIn()) return Promise.resolve();
    return webCall({ op: 'member' }).then(function (res) {
      if (res && res.error === 'auth') { authExpired(); return; }
      if (res && res.error === 'payment_required') { showPaywall(res); return; }
      if (res && res.ok === true) {
        state.access = res;
        if (state.paywall && state.paywallBlocked) {
          stopPayPolling();
          state.paywall = null;
          state.paywallBlocked = false;
          state.payment = null;
          state.paymentStarting = false;
        }
        applyUidUi();
        fetchTargets();
        return;
      }
      fetchTargets();
    });
  }

  /* ------------------------------------------------------------------ modals */
  function openModal(id) {
    var m = $(id);
    if (!m) return;
    m.hidden = false;
    var first = m.querySelector('input, textarea') || m.querySelector('button.btn-primary') || m.querySelector('button');
    if (first && first.focus) setTimeout(function () { try { first.focus(); } catch (e) { /* ignore */ } }, 60);
  }
  function closeModal(id) {
    var m = $(id);
    if (m) m.hidden = true;
  }
  function closeAllModals() {
    Array.prototype.forEach.call(document.querySelectorAll('.modal'), function (m) {
      if (m.id === 'paywall') return; // paywall có luồng đóng riêng (không đóng khi đang bị chặn)
      m.hidden = true;
    });
  }

  /* ------------------------------------------------------------------ actions (UID sở hữu, không cần PIN) */
  function callAction(action, url, extra) {
    if (!isConfigured()) return Promise.resolve({ ok: false, error: 'network' });
    if (!isLoggedIn()) return Promise.resolve({ ok: false, error: 'auth' });
    extra = extra || {};
    return webCall({
      op: 'action',
      action: action,
      url: url,
      note: extra.note == null ? '' : String(extra.note),
      name: extra.name == null ? '' : String(extra.name),
    }).then(function (res) {
      if (!res) return { ok: false, error: 'network' };
      if (res.error === 'auth') { authExpired(); return { ok: false, error: 'auth' }; }
      if (res.error === 'payment_required') { showPaywall(res); return { ok: false, error: 'payment_required' }; }
      if (res.error === 'uid' || res.error === 'network') return { ok: false, error: res.error };
      if (res.ok === true || res.error) return res;
      return { ok: false, error: 'network' };
    });
  }
  function actionErrorText(res) {
    var e = res && res.error;
    var m = res && res.message ? String(res.message) : '';
    if (e === 'auth') return ['🔐', 'Phiên đăng nhập hết hạn', 'Vui lòng đăng nhập lại bằng Telegram.'];
    if (e === 'payment_required') return ['💳', 'Cần gia hạn sử dụng', 'Dùng thử miễn phí đã kết thúc — quét mã QR để gia hạn 30.000đ/tháng.'];
    if (e === 'uid') return ['🆔', 'Cần UID Telegram', 'Nhập UID Telegram của bạn để xem và thao tác trên danh sách của bạn.'];
    if (e === 'not_found') return ['🔎', 'Nick không còn trong danh sách', 'Có thể nick vừa được xóa ở nơi khác.'];
    if (e === 'rate') return ['⏳', 'Vừa kiểm tra xong', m || 'Nick vừa được kiểm tra ít giây trước — thử lại sau 15 giây.'];
    if (e === 'exists') return ['📋', 'Nick đã có trong danh sách', m || 'Nick này đã được theo dõi rồi.'];
    if (e === 'share') return ['🔗', 'Không mở được link chia sẻ', m || 'Hãy mở link trên Facebook, bấm vào trang cá nhân rồi sao chép link dạng facebook.com/ten.nick hoặc facebook.com/profile.php?id=... rồi dán lại.'];
    if (e === 'url' || e === 'reserved' || e === 'empty') return ['⚠️', 'Link chưa hợp lệ', m || 'Hãy kiểm tra lại link Facebook.'];
    if (e === 'action') return ['⚠️', 'Thao tác chưa được hỗ trợ', 'Hãy tải lại trang rồi thử lại.'];
    return ['⚠️', 'Không thực hiện được', m || 'Kiểm tra kết nối mạng và thử lại.'];
  }
  function showActionError(res) {
    var t = actionErrorText(res);
    toast('warn', t[0], t[1], t[2]);
  }
  function afterSuccess(msg) {
    fetchTargets({ silent: true });
    if (msg) toast(msg.tone || 'live', msg.ico || '✅', msg.title || 'Đã thực hiện', msg.text || '');
  }
  function tryAction(action, url, extra, msg, onDone) {
    return callAction(action, url, extra).then(function (res) {
      if (res && res.ok) {
        afterSuccess(msg);
        if (typeof onDone === 'function') onDone(res);
        return true;
      }
      showActionError(res);
      if (typeof onDone === 'function') onDone(res);
      return false;
    });
  }

  /* ------------------------------------------------------------------ edit / delete / share */
  function openEdit(url) {
    var t = findTarget(url);
    if (!t) return;
    editingUrl = url;
    var nameEl = $('#edit-name');
    var noteEl = $('#edit-note');
    if (nameEl) nameEl.value = String(t.display_name || '');
    if (noteEl) noteEl.value = String(t.note || '');
    openModal('#edit-modal');
  }
  function submitEdit(e) {
    if (e) e.preventDefault();
    if (!editingUrl) return;
    var url = editingUrl;
    var nameEl = $('#edit-name');
    var noteEl = $('#edit-note');
    var name = nameEl ? String(nameEl.value || '').trim() : '';
    var note = noteEl ? String(noteEl.value || '').trim() : '';
    editingUrl = null;
    closeModal('#edit-modal');
    tryAction('edit', url, { name: name, note: note }, { tone: 'live', ico: '✏️', title: 'Đã lưu thay đổi', text: 'Tên hiển thị và ghi chú đã được cập nhật.' });
  }
  function openDelete(url) {
    var t = findTarget(url);
    if (!t) return;
    deletingUrl = url;
    var body = $('#confirm-body');
    if (body) body.innerHTML = 'Nick <strong>' + esc(displayName(t)) + '</strong> sẽ bị xóa khỏi danh sách theo dõi. Bạn có chắc không?';
    openModal('#confirm-modal');
  }
  function confirmDelete() {
    if (!deletingUrl) return;
    var url = deletingUrl;
    var t = findTarget(url);
    deletingUrl = null;
    closeModal('#confirm-modal');
    tryAction('delete', url, {}, { tone: 'warn', ico: '🗑', title: 'Đã xóa khỏi danh sách theo dõi', text: t ? displayName(t) : '' });
  }
  function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(text).then(function () { return true; }).catch(function () { return fallbackCopy(text); });
    }
    return Promise.resolve(fallbackCopy(text));
  }
  function fallbackCopy(text) {
    try {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      var ok = document.execCommand('copy');
      document.body.removeChild(ta);
      return !!ok;
    } catch (e) { return false; }
  }
  function shareTarget(url) {
    var t = findTarget(url);
    var link = safeUrl(url);
    if (link === '#') return;
    var name = t ? displayName(t) : 'CheckLive';
    if (navigator.share) {
      navigator.share({ title: name + ' — CheckLive', text: name + ' · CheckLive', url: link }).then(function () {
        toast('live', '📤', 'Đã mở chia sẻ', 'Chọn ứng dụng để gửi link.');
      }).catch(function (err) {
        if (err && err.name === 'AbortError') return;
        copyText(link).then(function (ok) {
          if (ok) toast('live', '📋', 'Đã sao chép link', link);
          else toast('warn', '📤', 'Không chia sẻ được', 'Hãy mở Facebook rồi sao chép link thủ công.');
        });
      });
      return;
    }
    copyText(link).then(function (ok) {
      if (ok) toast('live', '📋', 'Đã sao chép link', link);
      else toast('warn', '📤', 'Không sao chép được', 'Hãy mở Facebook rồi sao chép link thủ công.');
    });
  }
  function handleCardAction(act, url) {
    var t = findTarget(url);
    if (act === 'share') { shareTarget(url); return; }
    if (act === 'edit') { openEdit(url); return; }
    if (act === 'delete') { openDelete(url); return; }
    if (act === 'check') {
      if (!t) return;
      tryAction('check', url, {}, { tone: 'live', ico: '⚡', title: 'Đã kiểm tra ngay', text: displayName(t) + ' vừa được kiểm tra trạng thái.' });
      return;
    }
    if (act === 'toggle') {
      if (!t) return;
      if (t.paused) tryAction('resume', url, {}, { tone: 'live', ico: '▶️', title: 'Đã theo dõi tiếp', text: displayName(t) });
      else tryAction('pause', url, {}, { tone: 'warn', ico: '⏸', title: 'Đã tạm dừng theo dõi', text: displayName(t) });
    }
  }

  /* ------------------------------------------------------------------ add link */
  function setAddError(message) {
    var el = $('#add-error');
    if (!el) return;
    el.hidden = !message;
    el.textContent = message || '';
  }
  function setAddBusy(busy) {
    addingBusy = !!busy;
    var btn = $('#add-submit');
    if (!btn) return;
    btn.disabled = !!busy;
    btn.textContent = busy ? '⏳ Đang thêm…' : '➕ Thêm vào theo dõi';
  }
  function openAddModal() {
    if (!isLoggedIn()) { authExpired(); return; }
    setAddError('');
    setAddBusy(false);
    var url = $('#add-url'); if (url) url.value = '';
    var note = $('#add-note'); if (note) note.value = '';
    openModal('#add-modal');
  }
  function submitAdd(e) {
    if (e) e.preventDefault();
    if (addingBusy) return;
    var urlEl = $('#add-url');
    var noteEl = $('#add-note');
    var raw = urlEl ? String(urlEl.value || '') : '';
    var note = noteEl ? String(noteEl.value || '').trim() : '';
    var lines = raw.split(/\r?\n/).map(function (x) { return x.trim(); }).filter(function (x) { return !!x; });
    if (!lines.length) { setAddError('Hãy dán ít nhất một link Facebook, Instagram hoặc TikTok.'); if (urlEl) urlEl.focus(); return; }
    if (lines.length > 20) { setAddError('Mỗi lần chỉ thêm tối đa 20 link. Hãy chia thành nhiều lần.'); if (urlEl) urlEl.focus(); return; }
    for (var i = 0; i < lines.length; i++) {
      if (/\s/.test(lines[i])) {
        setAddError('Dòng ' + (i + 1) + ': Link không được chứa khoảng trắng.');
        if (urlEl) urlEl.focus();
        return;
      }
    }
    if (note.length > 300) note = note.slice(0, 300);
    setAddError('');
    setAddBusy(true);
    var okCount = 0;
    var errors = [];
    var failLines = [];
    var chain = Promise.resolve();
    lines.forEach(function (rawUrl) {
      chain = chain.then(function () {
        return callAction('add', rawUrl, { note: note }).then(function (res) {
          if (res && res.ok) {
            okCount += 1;
          } else {
            failLines.push(rawUrl);
            errors.push(rawUrl + ' — ' + ((res && res.message) ? String(res.message) : actionErrorText(res)[2]));
          }
        });
      });
    });
    return chain.then(function () {
      setAddBusy(false);
      if (okCount > 0) {
        afterSuccess({
          tone: 'live', ico: '➕',
          title: okCount === 1 ? 'Đã thêm vào danh sách theo dõi' : ('Đã thêm ' + okCount + ' nick'),
          text: okCount === 1 ? 'Nick sẽ được kiểm tra ngay và tự cập nhật ở lượt quét tới.' : 'Các nick sẽ được kiểm tra ngay và tự cập nhật ở lượt quét tới.'
        });
      }
      if (!errors.length) {
        if (urlEl) urlEl.value = '';
        if (noteEl) noteEl.value = '';
        setAddError('');
        closeModal('#add-modal');
      } else {
        if (urlEl) urlEl.value = failLines.join('\n');
        var shown = errors.slice(0, 4).join(' · ') + (errors.length > 4 ? (' · … và ' + (errors.length - 4) + ' lỗi khác') : '');
        setAddError((okCount ? ('Đã thêm ' + okCount + ' link. Còn lỗi: ') : '') + shown);
      }
    });
  }

  /* ------------------------------------------------------------------ Telegram alerts */
  function tgBotUsername() {
    var u = String(cfg.TELEGRAM_BOT_USERNAME || '').trim().replace(/^@+/, '');
    return u || 'Dvfb_live_bot';
  }
  function applyTelegramConfig() {
    var user = tgBotUsername();
    var botUrl = 'https://t.me/' + encodeURIComponent(user) + '?start=checklive';
    var open = $('#tg-open-bot');
    if (open) open.href = botUrl;
    var gateOpen = $('#gate-open-bot');
    if (gateOpen) gateOpen.href = botUrl;
    var hint = $('#tg-bot-hint');
    if (hint) hint.textContent = 'Bot: @' + user;
  }
  function setTgError(message) {
    var el = $('#tg-error');
    if (!el) return;
    el.hidden = !message;
    el.textContent = message || '';
  }
  function setTgBusy(busy, mode) {
    tgBusy = !!busy;
    var submit = $('#tg-submit');
    var retest = $('#tg-retest');
    var change = $('#tg-change');
    if (submit) submit.disabled = !!busy;
    if (retest) {
      retest.disabled = !!busy;
      retest.textContent = (busy && mode === 'retest') ? '⏳ Đang gửi thử…' : '📨 Gửi thử lại';
    }
    if (change) change.disabled = !!busy;
  }
  function syncTelegramModal() {
    applyTelegramConfig();
    var session = getSession();
    var stepBot = $('#tg-step-bot');
    var stepForm = $('#tg-step-form');
    var savedBox = $('#tg-saved');
    var showSaved = !!session.uid;
    if (savedBox) savedBox.hidden = !showSaved;
    // UID lấy từ phiên đăng nhập Telegram — không còn nhập tay
    if (stepBot) stepBot.hidden = true;
    if (stepForm) stepForm.hidden = true;
    if (session.uid) {
      var su = $('#tg-saved-uid'); if (su) su.textContent = session.uid;
      var sn = $('#tg-saved-name'); if (sn) sn.textContent = session.name ? ' · ' + session.name : '';
    }
    setTgError('');
  }
  function renderTelegramPref() {
    var enabled = state.telegramNotify !== false;
    var busy = !!state.tgPrefBusy;
    var dot = $('#tg-pref-dot');
    if (dot) dot.className = 'notify-dot ' + (enabled ? 'is-on' : 'is-off');
    var st = $('#tg-pref-status');
    if (st) st.textContent = busy ? 'Đang kiểm tra cài đặt…' : (enabled ? 'Đang bật thông báo Telegram' : 'Đã tắt thông báo Telegram');
    var hint = $('#tg-pref-hint');
    if (hint) hint.textContent = enabled
      ? 'Bạn sẽ nhận cảnh báo LIVE/DIE qua Telegram. Có thể tắt bất cứ lúc nào; thông báo trên ứng dụng không bị ảnh hưởng.'
      : 'Bạn đang tắt cảnh báo Telegram. Thông báo trên ứng dụng (nếu đã bật) vẫn hoạt động bình thường.';
    var btn = $('#tg-pref-toggle');
    if (btn) {
      btn.disabled = busy;
      btn.textContent = busy ? '⏳ Đang lưu…' : (enabled ? '🔕 Tắt thông báo Telegram' : '🔔 Bật thông báo Telegram');
      btn.className = 'btn' + (enabled ? '' : ' btn-primary');
      btn.setAttribute('aria-pressed', enabled ? 'true' : 'false');
    }
  }
  function loadTelegramPref() {
    if (!isConfigured() || !isLoggedIn()) return;
    state.tgPrefBusy = true;
    renderTelegramPref();
    webCall({ op: 'notify_pref' }).then(function (res) {
      state.tgPrefBusy = false;
      if (res && res.error === 'auth') { authExpired(); return; }
      if (res && res.ok === true) state.telegramNotify = res.enabled !== false;
      renderTelegramPref();
    });
  }
  function toggleTelegramPref() {
    if (!isLoggedIn() || state.tgPrefBusy) return;
    var next = state.telegramNotify === false;
    state.tgPrefBusy = true;
    state.telegramNotify = next;
    renderTelegramPref();
    webCall({ op: 'notify_pref', enabled: next ? '1' : '0' }).then(function (res) {
      state.tgPrefBusy = false;
      if (res && res.error === 'auth') { authExpired(); return; }
      if (!res || res.ok !== true) {
        state.telegramNotify = !next;
        renderTelegramPref();
        toast('warn', '⚠️', 'Chưa lưu được cài đặt', 'Kiểm tra kết nối mạng và thử lại.');
        return;
      }
      state.telegramNotify = res.enabled !== false;
      renderTelegramPref();
      if (state.telegramNotify) toast('live', '🔔', 'Đã bật thông báo Telegram', 'Bạn sẽ nhận cảnh báo LIVE/DIE qua Telegram.');
      else toast('warn', '🔕', 'Đã tắt thông báo Telegram', 'Bạn sẽ không nhận cảnh báo qua Telegram nữa; thông báo trên ứng dụng vẫn giữ nguyên.');
    });
  }
  function openTelegramModal() {
    if (!isLoggedIn()) { applyUidUi(); scheduleRender(); return; }
    setTgBusy(false);
    syncTelegramModal();
    openModal('#telegram-modal');
    loadTelegramPref();
  }
  function callTelegramJoin(name, test) {
    if (!isConfigured() || !isLoggedIn()) return Promise.resolve({ ok: false, error: 'auth' });
    return webCall({ op: 'join', name: name || '', test: test !== false ? '1' : '0' }).then(function (res) {
      if (res && typeof res === 'object' && res.ok === true) return res;
      if (res && res.error === 'auth') { authExpired(); return { ok: false, error: 'auth', message: 'Phiên đăng nhập hết hạn.' }; }
      if (res && res.error === 'payment_required') { showPaywall(res); return { ok: false, error: 'payment_required', message: 'Dùng thử miễn phí đã kết thúc — hãy gia hạn để tiếp tục.' }; }
      if (res && res.error) return { ok: false, error: res.error, message: res.message };
      return { ok: false, error: 'network' };
    });
  }
  function tgResultToast(res) {
    var test = res && res.test;
    if (test === 'sent') toast('live', '📨', 'Đã lưu UID & gửi tin thử', 'Kiểm tra Telegram của bạn để xem tin nhắn thử.');
    else if (test === 'rate_limited') toast('warn', '⏳', 'Đã lưu UID', 'Tin thử vừa được gửi ít phút trước — hãy kiểm tra Telegram của bạn.');
    else if (test === 'no_bot') toast('warn', '💾', 'Đã lưu UID', 'Chưa gửi được tin thử vì bot chưa được kết nối. Liên hệ quản trị viên.');
    else if (test === 'failed') toast('warn', '⚠️', 'Đã lưu UID nhưng chưa gửi được tin thử', 'Hãy bấm Start trong bot Telegram rồi bấm Gửi thử lại.');
    else toast('live', '💾', 'Đã lưu UID Telegram', 'Bạn sẽ nhận cảnh báo khi nick đổi trạng thái.');
  }
  function registerTelegram(name, mode) {
    if (tgBusy) return;
    var session = getSession();
    if (!session.uid || !session.token) {
      setTgError('Vui lòng đăng nhập bằng Telegram trước.');
      applyUidUi();
      return;
    }
    var cleanName = String(name || session.name || '').replace(/\s+/g, ' ').trim().slice(0, 60);
    setTgError('');
    setTgBusy(true, mode);
    callTelegramJoin(cleanName, true).then(function (res) {
      setTgBusy(false);
      if (!res || res.ok !== true) {
        setTgError((res && res.message) ? String(res.message) : 'Không gửi được tin thử. Kiểm tra kết nối mạng và thử lại.');
        return;
      }
      var savedUid = String(res.uid || session.uid);
      var savedName = cleanName || session.name;
      saveSession({ token: session.token, uid: savedUid, name: savedName });
      state.ownerUid = savedUid;
      state.ownerName = savedName;
      state.token = session.token;
      syncTelegramModal();
      tgResultToast(res);
    });
  }
  function submitTelegram(e) {
    if (e) e.preventDefault();
    retestTelegram();
  }
  function changeTelegramUid() {
    logoutSession();
  }
  function retestTelegram() {
    if (tgBusy) return;
    var session = getSession();
    if (!session.uid) { applyUidUi(); scheduleRender(); return; }
    registerTelegram(session.name, 'retest');
  }

  /* ------------------------------------------------------------------ PWA install */
  function isStandalone() {
    return (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches) || window.navigator.standalone === true;
  }
  function isIOS() {
    return /iphone|ipad|ipod/i.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  }
  function initInstall() {
    var btn = $('#btn-install');
    if (!btn) return;
    if (isStandalone()) { btn.hidden = true; return; }
    window.addEventListener('beforeinstallprompt', function (e) {
      e.preventDefault();
      deferredPrompt = e;
      btn.hidden = false;
    });
    window.addEventListener('appinstalled', function () {
      deferredPrompt = null;
      btn.hidden = true;
      toast('live', '📲', 'Đã cài ứng dụng', 'CheckLive đã được thêm vào thiết bị của bạn.');
    });
    if (isIOS()) btn.hidden = false;
  }
  function onInstallClick() {
    var btn = $('#btn-install');
    if (deferredPrompt) {
      deferredPrompt.prompt();
      var p = deferredPrompt.userChoice;
      if (p && p.then) p.then(function () { deferredPrompt = null; if (btn) btn.hidden = true; });
      else { deferredPrompt = null; if (btn) btn.hidden = true; }
      return;
    }
    if (isIOS()) {
      openTip('📲 Cài CheckLive trên iPhone / iPad', '<ol><li>Mở trang này bằng <strong>Safari</strong>.</li><li>Bấm nút <strong>Chia sẻ</strong> (khung vuông có mũi tên lên).</li><li>Chọn <strong>Thêm vào Màn hình chính</strong> → <strong>Thêm</strong>.</li><li>Mở ứng dụng <strong>CheckLive</strong> từ màn hình chính, vào <strong>Cài đặt thông báo</strong> (nút 🔔) rồi bấm <strong>Bật thông báo</strong>.</li></ol>');
      return;
    }
    openTip('📲 Cài ứng dụng', '<p>Mở menu trình duyệt (⋮ hoặc ⋯) → chọn <strong>Cài ứng dụng</strong> / <strong>Thêm vào màn hình chính</strong>.</p><p>Nếu chưa thấy mục này, hãy dùng Chrome/Edge trên Android hoặc Safari trên iPhone (iOS 16.4+).</p>');
  }

  /* ------------------------------------------------------------------ OneSignal push */
  function notifySupported() {
    return oneSignalConfigured() && ('Notification' in window) && !!window.isSecureContext;
  }
  function syncOneSignalUid() {
    if (!oneSignal) return;
    try {
      if (isLoggedIn() && typeof oneSignal.login === 'function') {
        var p = oneSignal.login(String(state.ownerUid));
        if (p && typeof p.catch === 'function') p.catch(function (err) { console.warn('push login error', err); });
      } else if (typeof oneSignal.logout === 'function') {
        var q = oneSignal.logout();
        if (q && typeof q.catch === 'function') q.catch(function (err) { console.warn('push logout error', err); });
      }
    } catch (e) { console.warn('push login exception', e); }
  }
  function notifyIosNeedsInstall() {
    return isIOS() && !isStandalone();
  }
  function notifyState() {
    var perm = 'default';
    try { if (window.Notification && Notification.permission) perm = Notification.permission; } catch (e) { /* ignore */ }
    var granted = false;
    var optedIn = null;
    try { granted = !!(oneSignal && oneSignal.Notifications && oneSignal.Notifications.permission); } catch (e) { granted = false; }
    try {
      var ps = oneSignal && oneSignal.User && oneSignal.User.PushSubscription;
      if (ps && typeof ps.optedIn === 'boolean') optedIn = ps.optedIn;
    } catch (e) { /* ignore */ }
    if (granted) perm = 'granted';
    return { perm: perm, granted: granted, optedIn: optedIn, enabled: !!(granted && optedIn !== false) };
  }
  function notifyInitFailed() {
    oneSignal = null;
    var bell = $('#btn-bell'); if (bell) bell.hidden = true;
    var nb = $('#btn-notify'); if (nb) nb.hidden = true;
    var statusEl = $('#notify-status'); if (statusEl) statusEl.textContent = 'Chưa bật được thông báo';
    var hintEl = $('#notify-hint');
    if (hintEl) hintEl.textContent = 'Không kết nối được dịch vụ thông báo hoặc tên miền này chưa được cấu hình. Vui lòng tải lại trang hoặc liên hệ quản trị viên.';
    var toggle = $('#notify-toggle'); if (toggle) { toggle.disabled = true; toggle.textContent = '🔔 Bật thông báo'; }
  }
  function syncNotifyUi() {
    var bell = $('#btn-bell');
    var btn = $('#btn-notify');
    if (!notifySupported()) {
      if (bell) bell.hidden = true;
      if (btn) btn.hidden = true;
      return;
    }
    if (bell) bell.hidden = false;
    if (btn) btn.hidden = false;
    var st = notifyState();
    var iosBlocked = notifyIosNeedsInstall();
    if (bell) {
      bell.classList.toggle('is-on', st.enabled);
      bell.title = st.enabled ? 'Thông báo đang bật — bấm để cài đặt' : 'Cài đặt thông báo trên ứng dụng';
      bell.setAttribute('aria-pressed', st.enabled ? 'true' : 'false');
    }
    if (btn) {
      btn.classList.toggle('is-on', st.enabled);
      btn.textContent = st.enabled ? '🔔 Thông báo ứng dụng: Đang bật' : '🔔 Nhận thông báo trên ứng dụng';
    }
    var iphoneEl = $('#notify-iphone');
    if (iphoneEl) iphoneEl.hidden = !iosBlocked;
    var dotEl = $('#notify-dot');
    var statusEl = $('#notify-status');
    var hintEl = $('#notify-hint');
    var toggle = $('#notify-toggle');
    var mode = 'idle';
    var title = 'Chưa bật thông báo';
    var hint = 'Bấm “Bật thông báo” để nhận tin ngay trên thiết bị này khi nick đổi trạng thái. Khi được hỏi, hãy chọn “Cho phép”.';
    var btnText = '🔔 Bật thông báo';
    var disabled = false;
    if (!oneSignal) {
      mode = 'idle';
      title = 'Đang chuẩn bị thông báo…';
      hint = 'Vui lòng đợi trong giây lát rồi thử lại.';
      btnText = '⏳ Đang chuẩn bị…';
      disabled = true;
    } else if (iosBlocked) {
      mode = 'warn';
      title = 'Cần cài ứng dụng vào Màn hình chính';
      hint = 'Trên iPhone / iPad, hãy cài ứng dụng vào Màn hình chính rồi mở từ biểu tượng CheckLive để bật thông báo.';
      btnText = '📲 Cài ứng dụng trước';
      disabled = true;
    } else if (st.perm === 'denied') {
      mode = 'blocked';
      title = 'Thông báo đang bị chặn';
      hint = 'Mở phần cài đặt của trình duyệt cho trang này, chọn cho phép Thông báo rồi quay lại đây.';
      btnText = '🔕 Đang bị chặn';
      disabled = true;
    } else if (st.enabled) {
      mode = 'on';
      title = 'Đã bật thông báo trên thiết bị này';
      hint = 'Bạn sẽ nhận thông báo mỗi khi nick theo dõi đổi LIVE / DIE — kể cả khi không mở ứng dụng.';
      btnText = '🔕 Tắt thông báo';
    } else if (st.granted) {
      mode = 'off';
      title = 'Thông báo đang tắt trên thiết bị này';
      hint = 'Thiết bị đã cho phép thông báo nhưng bạn đang tắt nhận tin. Bấm “Bật thông báo” để nhận lại.';
    }
    if (notifyBusy) {
      btnText = '⏳ Đang xử lý…';
      disabled = true;
    }
    if (statusEl) statusEl.textContent = title;
    if (hintEl) hintEl.textContent = hint;
    if (dotEl) dotEl.className = 'notify-dot' + (mode === 'on' ? ' is-on' : mode === 'warn' ? ' is-warn' : mode === 'blocked' ? ' is-off' : '');
    if (toggle) {
      toggle.textContent = btnText;
      toggle.disabled = disabled;
      toggle.className = 'btn ' + (mode === 'on' ? 'btn-danger' : 'btn-primary');
    }
  }
  function setNotifyBusy(busy) {
    notifyBusy = !!busy;
    syncNotifyUi();
  }
  function openNotifyModal() {
    syncNotifyUi();
    openModal('#notify-modal');
  }
  function initOneSignal() {
    var bell = $('#btn-bell');
    if (!bell) return;
    if (!notifySupported()) {
      syncNotifyUi();
      return;
    }
    // Không để nút bị kẹt ở "Đang chuẩn bị thông báo…" nếu SDK không tải/khởi tạo được
    var watchdog = setTimeout(function () {
      if (!oneSignal) {
        console.warn('push init timeout');
        notifyInitFailed();
      }
    }, 12000);
    window.OneSignalDeferred = window.OneSignalDeferred || [];
    window.OneSignalDeferred.push(function (OneSignal) {
      try {
        var swDir = new URL('./push/onesignal/', document.baseURI).pathname;
        var initPromise = OneSignal.init({
          appId: String(cfg.ONESIGNAL_APP_ID).trim(),
          serviceWorkerPath: swDir + 'OneSignalSDKWorker.js',
          serviceWorkerParam: { scope: swDir },
          allowLocalhostAsSecureOrigin: true,
          welcomeNotification: {
            disable: false,
            title: 'CheckLive — đã bật thông báo',
            message: 'Bạn sẽ nhận thông báo khi nick theo dõi đổi LIVE / DIE.',
          },
        });
        Promise.resolve(initPromise).then(function () {
          clearTimeout(watchdog);
          oneSignal = OneSignal;
          syncOneSignalUid();
          try {
            if (OneSignal.Notifications && OneSignal.Notifications.addEventListener) OneSignal.Notifications.addEventListener('permissionChange', syncNotifyUi);
            if (OneSignal.User && OneSignal.User.PushSubscription && OneSignal.User.PushSubscription.addEventListener) OneSignal.User.PushSubscription.addEventListener('change', syncNotifyUi);
          } catch (e) { /* ignore */ }
          syncNotifyUi();
        }).catch(function (err) {
          clearTimeout(watchdog);
          console.warn('push init error', err);
          notifyInitFailed();
        });
      } catch (err) {
        clearTimeout(watchdog);
        console.warn('push init exception', err);
        notifyInitFailed();
      }
    });
    syncNotifyUi();
  }
  function toggleNotify() {
    if (notifyBusy) return;
    if (!oneSignal) {
      toast('warn', '🔔', 'Đang chuẩn bị thông báo…', 'Thử bấm lại sau 1–2 giây.');
      syncNotifyUi();
      return;
    }
    var st = notifyState();
    if (notifyIosNeedsInstall()) {
      toast('warn', '📲', 'Hãy cài ứng dụng trước', 'Trên iPhone / iPad, cài ứng dụng vào Màn hình chính rồi mở từ biểu tượng CheckLive để bật thông báo.');
      syncNotifyUi();
      return;
    }
    var ps = null;
    try { ps = oneSignal.User && oneSignal.User.PushSubscription ? oneSignal.User.PushSubscription : null; } catch (e) { ps = null; }
    if (st.enabled) {
      setNotifyBusy(true);
      Promise.resolve().then(function () {
        if (ps && typeof ps.optOut === 'function') return ps.optOut();
        return null;
      }).then(function () {
        notifyBusy = false;
        toast('warn', '🔕', 'Đã tắt thông báo trên thiết bị này', 'Bạn có thể bật lại bất cứ lúc nào trong Cài đặt thông báo.');
        syncNotifyUi();
      }).catch(function () {
        notifyBusy = false;
        toast('warn', '🔔', 'Chưa tắt được thông báo', 'Vui lòng thử lại.');
        syncNotifyUi();
      });
      return;
    }
    if (st.perm === 'denied') {
      syncNotifyUi();
      toast('warn', '🔕', 'Thông báo đang bị chặn', 'Mở phần cài đặt của trình duyệt cho trang này, cho phép Thông báo rồi thử lại.');
      return;
    }
    setNotifyBusy(true);
    var ask = st.granted ? Promise.resolve(true) : Promise.resolve(oneSignal.Notifications.requestPermission());
    ask.then(function (ok) {
      var st2 = notifyState();
      if (!(ok || st2.granted)) return { granted: false };
      if (ps && typeof ps.optIn === 'function') return Promise.resolve(ps.optIn()).then(function () { return { granted: true }; });
      return { granted: true };
    }).then(function (res) {
      notifyBusy = false;
      if (res && res.granted) {
        syncOneSignalUid();
        toast('live', '🔔', 'Đã bật thông báo trên ứng dụng', 'Bạn sẽ nhận thông báo khi nick đổi trạng thái, kèm link mở nhanh.');
      } else {
        var st3 = notifyState();
        var denied = st3.perm === 'denied';
        toast('warn', '🔕', denied ? 'Thông báo đang bị chặn' : 'Chưa bật thông báo', denied
          ? 'Mở phần cài đặt của trình duyệt cho trang này, cho phép Thông báo rồi bật lại.'
          : 'Bạn có thể bật lại bất cứ lúc nào trong Cài đặt thông báo.');
      }
      syncNotifyUi();
    }).catch(function () {
      notifyBusy = false;
      toast('warn', '🔔', 'Không bật được thông báo', 'Vui lòng thử lại.');
      syncNotifyUi();
    });
  }

  /* ------------------------------------------------------------------ tip modal */
  function openTip(title, html) {
    var m = $('#tip-modal');
    if (!m) return;
    $('#tip-title').textContent = title;
    $('#tip-body').innerHTML = html;
    openModal('#tip-modal');
  }

  /* ------------------------------------------------------------------ deep link (?nick= / ?uid= / ?filter=) */
  function targetMatchesKey(t, key, isUid) {
    var k = String(key || '').trim();
    if (!k) return false;
    var kl = k.toLowerCase();
    if (isUid) return String(t.fb_uid || '') === k || String(t.handle || '').toLowerCase() === kl || (t.url || '').indexOf(k) !== -1;
    return t.url === k || String(t.handle || '').toLowerCase() === kl.replace(/^@/, '') ||
      String(t.fb_uid || '') === k || String(t.display_name || '').toLowerCase() === kl ||
      (t.url || '').toLowerCase() === kl || (t.url || '').toLowerCase().indexOf(kl) !== -1;
  }
  function applyDeepLink(scroll) {
    var params;
    try { params = new URLSearchParams(location.search); } catch (e) { return; }
    var f = params.get('filter');
    if (f && ['all', 'live', 'die', 'wait', 'paused'].indexOf(f) !== -1 && state.filter !== f) state.filter = f;
    var pf = String(params.get('platform') || '').toLowerCase();
    if (PLATFORMS[pf] && state.platformFilter !== pf) state.platformFilter = pf;
    var nick = params.get('nick') || params.get('url');
    var uid = params.get('uid');
    if (!nick && !uid) return;
    var key = nick || uid;
    var found = null;
    for (var i = 0; i < state.targets.length; i++) {
      if (targetMatchesKey(state.targets[i], key, !nick && !!uid)) { found = state.targets[i]; break; }
    }
    if (found) {
      var was = state.highlightUrl;
      state.highlightUrl = found.url;
      if (scroll !== false && was !== found.url) {
        setTimeout(function () {
          var el = document.querySelector('.card.is-highlight');
          if (el && el.scrollIntoView) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
        }, 140);
      }
      if (state.filter !== 'all' && !matchesFilter(found, state.filter)) state.filter = 'all';
    } else if (state.loaded && scroll !== false && state.deepLinkWanted !== key + '|' + state.targets.length) {
      state.deepLinkWanted = key + '|' + state.targets.length;
      toast('warn', '🔎', 'Không tìm thấy nick trong danh sách', 'Có thể nick đã bị xoá khỏi danh sách theo dõi.');
    }
  }

  function logoutOtherDevices() {
    if (!isLoggedIn()) return;
    webCall({ op: 'logout_all' }).then(function (res) {
      if (res && res.error === 'auth') { authExpired(); return; }
      if (!res || res.ok !== true) {
        toast('warn', '⚠️', 'Chưa đăng xuất được thiết bị khác', 'Kiểm tra kết nối mạng và thử lại.');
        return;
      }
      var n = Number(res.revoked) || 0;
      toast('live', '🛡️', 'Đã đăng xuất thiết bị khác', n > 0 ? (n + ' phiên khác đã bị đăng xuất. Thiết bị này vẫn đăng nhập.') : 'Không có phiên nào khác đang đăng nhập.');
    });
  }
  function bulkPause(resume) {
    if (!isLoggedIn()) return;
    if (!state.targets.length) { toast('warn', '📭', 'Chưa có nick nào', 'Hãy thêm link theo dõi trước.'); return; }
    var action = resume ? 'resume_all' : 'pause_all';
    if (resume) {
      tryAction(action, '', {}, { tone: 'live', ico: '▶️', title: 'Đã theo dõi tiếp tất cả', text: 'Tất cả nick trong danh sách đã được theo dõi tiếp.' });
    } else {
      tryAction(action, '', {}, { tone: 'warn', ico: '⏸', title: 'Đã tạm dừng tất cả', text: 'Tất cả nick trong danh sách đang tạm dừng theo dõi.' });
    }
  }
  function exportCsv() {
    var rows = state.targets || [];
    if (!rows.length) { toast('warn', '📭', 'Chưa có nick để xuất', 'Danh sách đang trống.'); return; }
    var cell = function (v) { return '"' + String(v == null ? '' : v).replace(/"/g, '""') + '"'; };
    var header = ['Tên hiển thị', 'Nền tảng', 'UID', 'Link', 'Trạng thái', 'Tạm dừng', 'Ghi chú', 'Kiểm tra gần nhất', 'Đổi trạng thái gần nhất'];
    var lines = [header.map(cell).join(',')];
    rows.forEach(function (t) {
      var pf = (t.platform && PLATFORMS[t.platform]) ? PLATFORMS[t.platform].label : 'Facebook';
      lines.push([
        displayName(t), pf, uidOf(t), t.url, viewOf(t).label, t.paused ? 'Có' : 'Không', t.note || '',
        t.last_checked_at ? fmtAbs(t.last_checked_at) : '', t.last_changed_at ? fmtAbs(t.last_changed_at) : ''
      ].map(cell).join(','));
    });
    try {
      var blob = new Blob(['\ufeff' + lines.join('\r\n')], { type: 'text/csv;charset=utf-8;' });
      var url = URL.createObjectURL(blob);
      var a = document.createElement('a');
      a.href = url;
      a.download = 'checklive-nick-' + new Date().toISOString().slice(0, 10) + '.csv';
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(function () { URL.revokeObjectURL(url); }, 1200);
      toast('live', '⬇️', 'Đã xuất CSV', rows.length + ' nick đã được xuất ra tệp.');
    } catch (e) {
      toast('warn', '⚠️', 'Không xuất được CSV', 'Trình duyệt không hỗ trợ tải tệp.');
    }
  }

  /* ------------------------------------------------------------------ events */
  function bindEvents() {
    var tabs = $('#tabs');
    if (tabs) tabs.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('.tab') : null;
      if (!b) return;
      state.filter = b.getAttribute('data-filter') || 'all';
      scheduleRender();
    });
    var platformTabs = $('#platform-tabs');
    if (platformTabs) platformTabs.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('.ptab') : null;
      if (!b) return;
      var p = b.getAttribute('data-platform') || 'all';
      if (p !== 'all' && !PLATFORMS[p]) p = 'all';
      state.platformFilter = p;
      scheduleRender();
    });
    var search = $('#search');
    if (search) search.addEventListener('input', function () {
      state.search = String(search.value || '').trim().toLowerCase();
      scheduleRender();
    });
    var listEl = $('#list');
    if (listEl) listEl.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('[data-act]') : null;
      if (!b) return;
      handleCardAction(b.getAttribute('data-act'), b.getAttribute('data-url'));
    });
    var theme = $('#btn-theme');
    if (theme) theme.addEventListener('click', toggleTheme);
    var refresh = $('#btn-refresh');
    if (refresh) refresh.addEventListener('click', function () {
      refresh.classList.add('is-spinning');
      setTimeout(function () { refresh.classList.remove('is-spinning'); }, 700);
      if (state.setup || state.libError) { location.reload(); return; }
      fetchTargets({ manual: true });
    });
    var install = $('#btn-install');
    if (install) install.addEventListener('click', onInstallClick);
    var bell = $('#btn-bell');
    if (bell) bell.addEventListener('click', openNotifyModal);
    var btnNotify = $('#btn-notify');
    if (btnNotify) btnNotify.addEventListener('click', openNotifyModal);
    var notifyToggle = $('#notify-toggle');
    if (notifyToggle) notifyToggle.addEventListener('click', toggleNotify);

    var btnAdd = $('#btn-add-target');
    if (btnAdd) btnAdd.addEventListener('click', openAddModal);
    var btnTg = $('#btn-telegram');
    if (btnTg) btnTg.addEventListener('click', openTelegramModal);
    var tgLoginLink = $('#tg-login-link');
    if (tgLoginLink) tgLoginLink.addEventListener('click', function (e) {
      if (!loginCode || Date.now() >= loginExpiresAt - 5000) {
        e.preventDefault();
        startTelegramLogin('open');
      }
    });
    var tgLoginRefresh = $('#tg-login-refresh');
    if (tgLoginRefresh) tgLoginRefresh.addEventListener('click', function () { startTelegramLogin(true); });
    var payCheck = $('#pay-check');
    if (payCheck) payCheck.addEventListener('click', function () {
      if (state.payment && state.payment.code) pollPayStatus(state.payment.code);
    });
    var payStart = $('#pay-start');
    if (payStart) payStart.addEventListener('click', startPaywall);
    var payTerms = $('#pay-terms');
    if (payTerms) payTerms.addEventListener('click', function (e) {
      var b = e.target && e.target.closest ? e.target.closest('.pay-term') : null;
      if (!b || state.paymentStarting) return;
      var m = Math.max(1, Math.min(12, Number(b.getAttribute('data-months')) || 1));
      if (m === payMonthsNow() && state.payment) return;
      state.payMonths = m;
      if (state.payment) {
        // Đổi thời hạn khi đã có QR (bấm Thanh toán / Gia hạn tạo QR ngay) → tạo lại mã đúng số tiền mới
        stopPayPolling();
        state.payment = null;
        renderPaywallCopy();
        renderPaymentState();
        startPaywall();
      } else {
        renderPaywallCopy();
      }
    });
    var payNew = $('#pay-new');
    if (payNew) payNew.addEventListener('click', function () { state.payment = null; state.paymentStarting = false; startPaywall(); });
    var payClose = $('#pay-close');
    if (payClose) payClose.addEventListener('click', closePayment);
    var btnPayment = $('#btn-payment');
    if (btnPayment) btnPayment.addEventListener('click', openPayment);
    var payLogout = $('#pay-logout');
    if (payLogout) payLogout.addEventListener('click', logoutSession);
    var editForm = $('#edit-form');
    if (editForm) editForm.addEventListener('submit', submitEdit);
    var confirmOk = $('#confirm-ok');
    if (confirmOk) confirmOk.addEventListener('click', confirmDelete);
    var addForm = $('#add-form');
    if (addForm) addForm.addEventListener('submit', submitAdd);
    var tgForm = $('#tg-form');
    if (tgForm) tgForm.addEventListener('submit', submitTelegram);
    var tgChange = $('#tg-change');
    if (tgChange) tgChange.addEventListener('click', changeTelegramUid);
    var tgRetest = $('#tg-retest');
    if (tgRetest) tgRetest.addEventListener('click', retestTelegram);
    var tgPrefToggle = $('#tg-pref-toggle');
    if (tgPrefToggle) tgPrefToggle.addEventListener('click', toggleTelegramPref);
    var tgLogoutOthers = $('#tg-logout-others');
    if (tgLogoutOthers) tgLogoutOthers.addEventListener('click', logoutOtherDevices);

    var sortBy = $('#sort-by');
    if (sortBy) sortBy.addEventListener('change', function () {
      state.sortBy = String(sortBy.value || 'created');
      scheduleRender();
    });
    var toggleNotes = $('#toggle-notes');
    if (toggleNotes) toggleNotes.addEventListener('click', function () {
      state.onlyNotes = !state.onlyNotes;
      scheduleRender();
    });
    var btnMoreActions = $('#btn-more-actions');
    if (btnMoreActions) btnMoreActions.addEventListener('click', function (e) {
      e.stopPropagation();
      var menu = $('#bulk-menu');
      setBulkMenu(!(menu && !menu.hidden));
    });
    var btnPauseAll = $('#btn-pause-all');
    if (btnPauseAll) btnPauseAll.addEventListener('click', function () { setBulkMenu(false); bulkPause(false); });
    var btnResumeAll = $('#btn-resume-all');
    if (btnResumeAll) btnResumeAll.addEventListener('click', function () { setBulkMenu(false); bulkPause(true); });
    var btnExport = $('#btn-export');
    if (btnExport) btnExport.addEventListener('click', function () { setBulkMenu(false); exportCsv(); });
    var btnSupport = $('#btn-support');
    if (btnSupport) btnSupport.addEventListener('click', function () { openModal('#support-modal'); });

    document.addEventListener('click', function (e) {
      var target = e.target;
      var closeBtn = target && target.closest ? target.closest('[data-close]') : null;
      if (closeBtn) {
        var m = closeBtn.closest('.modal');
        if (m) closeModal('#' + m.id);
        return;
      }
      if (!(target && target.closest && target.closest('#bulk-menu-wrap'))) setBulkMenu(false);
      if (target && target.classList && target.classList.contains('modal')) {
        if (target.id === 'paywall') closePayment(); else closeModal('#' + target.id);
        return;
      }
      var b = target && target.closest ? target.closest('[data-action]') : null;
      if (!b) return;
      var act = b.getAttribute('data-action');
      if (act === 'retry') fetchTargets({ manual: true });
      else if (act === 'reload') location.reload();
      else if (act === 'open-add') openAddModal();
      else if (act === 'open-telegram') openTelegramModal();
      else if (act === 'open-pay') openPayment();
      else if (act === 'open-support') openModal('#support-modal');
      else if (act === 'copy-ref') {
        var refCode = String(b.getAttribute('data-code') || '');
        copyText(refCode).then(function (ok) {
          if (ok) toast('live', '📋', 'Đã sao chép mã giới thiệu', refCode);
          else toast('warn', '⚠️', 'Không sao chép được', 'Hãy chọn và sao chép mã thủ công.');
        });
      }
      else if (act === 'clear-filters') {
        state.filter = 'all'; state.search = ''; state.platformFilter = 'all';
        var s = $('#search'); if (s) s.value = '';
        scheduleRender();
      }
    });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') { setBulkMenu(false); closePayment(); closeAllModals(); }
    });
    window.addEventListener('hashchange', function () { applyDeepLink(true); scheduleRender(); });
    window.addEventListener('popstate', function () { applyDeepLink(true); scheduleRender(); });
    window.addEventListener('online', function () { if (isConfigured() && !state.paywallBlocked) fetchTargets({ silent: true }); });
    document.addEventListener('visibilitychange', function () {
      if (!document.hidden && isConfigured() && !state.paywallBlocked) {
        if (!state.paywall && isLoggedIn()) loadMemberAndTargets();
        else fetchTargets({ silent: true });
      }
      if (!document.hidden && state.payment && state.payment.code) {
        updatePayClock();
        pollPayStatus(state.payment.code);
      }
    });
  }

  /* ------------------------------------------------------------------ SW + boot */
  function registerSW() {
    if (!('serviceWorker' in navigator) || !window.isSecureContext) return;
    window.addEventListener('load', function () {
      navigator.serviceWorker.register('./sw.js', { scope: './' }).catch(function (err) {
        console.warn('SW register failed', err);
      });
    });
  }
  function applyConfigToDom() {
    var name = String(cfg.SITE_NAME || 'CheckLive').trim() || 'CheckLive';
    var tag = String(cfg.SITE_TAGLINE || '').trim();
    document.title = name + (tag ? ' — ' + tag : '');
    var sn = $('#site-name'); if (sn) sn.textContent = name;
    var st = $('#site-tagline'); if (st) st.textContent = tag;
    var supportLink = $('#support-link');
    if (supportLink) {
      var su = String(cfg.SUPPORT_URL || '').trim();
      if (/^https?:\/\//i.test(su)) supportLink.href = su;
    }
    applyTelegramConfig();
  }
  function boot() {
    initTheme();
    applyConfigToDom();
    var session = getSession();
    state.token = session.token;
    state.ownerUid = session.uid;
    state.ownerName = session.name;
    bindEvents();
    registerSW();
    initOneSignal();
    initInstall();

    try {
      var params = new URLSearchParams(location.search);
      var f = params.get('filter');
      if (f && ['all', 'live', 'die', 'wait', 'paused'].indexOf(f) !== -1) state.filter = f;
      var p = String(params.get('platform') || '').toLowerCase();
      if (PLATFORMS[p]) state.platformFilter = p;
    } catch (e) { /* ignore */ }

    if (!isConfigured()) {
      state.setup = true;
      setConn('connecting');
      applyUidUi();
      scheduleRender();
      return;
    }
    applyUidUi();
    setConn('connecting');
    if (isLoggedIn()) loadMemberAndTargets();
    else scheduleRender();
    startPolling();
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
