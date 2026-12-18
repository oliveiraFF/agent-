// 知识星图 —— 宿主无关的只读模块，知识宇宙与个人控制台共用同一份实现。
//   亮星 = 页面；金色实线 = 真实链接；白细线 = 同目录相邻；金色虚线 + 空心星 = 尚未创建。
//   星的位置由路径哈希决定：同一页永远落在同一个方位。
// 用法：
//   KBSky.mount(hostElement, graph, { onOpen(path), recent:[paths] })
//   graph = { nodes:[{id,label,group,ghost?}], links:[{source,target,kind}] }
//   KBSky.graphFromNotes(notes)  // notes = [{path,title,dir,body,mtime}]，控制台用
(function (global) {
  'use strict';
  const NAMES = {
    '00_Inbox': '收集箱', '01_Raw': '原文', '02_Notes': '笔记', '03_Wiki': 'Wiki', '04_Output': '产出',
    '05_Publish': '发布', '_staging': '待审', '_meta': '规则与工具', '_ops': '运维',
    '(根目录)': '根目录', '根目录': '根目录', '未创建': '未创建',
  };
  const regionName = n => NAMES[n] || n;
  const esc = s => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const RM = matchMedia('(prefers-reduced-motion: reduce)');
  const hash = s => { let h = 2166136261; for (const ch of String(s)) { h ^= ch.codePointAt(0); h = Math.imul(h, 16777619); } return h >>> 0; };
  const seeded = a => () => { a |= 0; a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
  const gauss = r => (r() + r() + r() + r() - 2) * .9;
  const clamp = (v, a, b) => v < a ? a : v > b ? b : v;
  const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
  const dist3 = (a, b) => Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z);

  // ---------- 状态 ----------
  let host = null, canvas = null, ctx = null, tip = null, ui = null;
  let W = 0, H = 0, DPR = 1, F = 600;
  let stars = [], byId = new Map(), regions = [], folderEdges = [], realEdges = [], ghostEdges = [], dustPageEdges = [];
  let recentIds = new Set(), graphInfo = { stars: 0, links: 0, ghosts: 0, regions: 0 };
  let running = false, raf = 0, needsDraw = true, lastFrame = 0, introStart = 0, signature = '';
  let hover = null, selected = null, region = null, hlMix = 0, labelRects = [];
  let dragging = null, pointers = new Map(), pinch = null, flight = null, observer = null;
  let onOpen = null;
  const cam = { yaw: .6, pitch: -.2, dist: 1650, tx: 0, ty: 0, tz: 0 };
  let home = { tx: 0, ty: 0, tz: 0, dist: 1650 };

  // ---------- 样式（模块自带；宿主只负责尺寸） ----------
  function injectStyle() {
    if (document.getElementById('kbsky-style')) return;
    const css = `
.kbsky-root{position:relative;overflow:hidden;background:#07090f;border-radius:16px;border:1px solid #22252f}
.kbsky-canvas{position:absolute;inset:0;width:100%;height:100%;display:block;cursor:grab;touch-action:none}
.kbsky-canvas.dragging{cursor:grabbing}
.kbsky-canvas.pointing{cursor:pointer}
.kbsky-tip{position:absolute;left:0;top:0;z-index:4;display:none;max-width:320px;padding:7px 11px;pointer-events:none;border:1px solid rgba(236,238,245,.16);border-radius:9px;background:rgba(13,16,25,.94);box-shadow:0 20px 50px rgba(2,3,8,.8);font:13px/1.5 -apple-system,"PingFang SC",sans-serif;color:#eceef5}
.kbsky-tip b{display:block;font-weight:600}
.kbsky-tip small{display:block;font:11px ui-monospace,monospace;color:#8a90a6;word-break:break-all}
.kbsky-back{position:absolute;top:12px;left:16px;z-index:3;display:flex;align-items:center;gap:12px}
.kbsky-back[hidden]{display:none}
.kbsky-back button{padding:6px 12px;border:1px solid rgba(236,238,245,.16);border-radius:9px;background:rgba(13,16,25,.78);color:#eceef5;font:13px -apple-system,"PingFang SC",sans-serif;cursor:pointer}
.kbsky-back button:hover{border-color:rgba(232,163,61,.42);color:#f2b95f}
.kbsky-back span{font:400 17px "Songti SC",STSong,serif;letter-spacing:.2em;text-shadow:0 0 12px #05070e;color:#eceef5}
.kbsky-index{position:absolute;left:16px;bottom:14px;z-index:3;max-height:calc(100% - 110px);overflow:auto}
.kbsky-index ul{margin:0;padding:0;list-style:none}
.kbsky-index button{display:flex;align-items:baseline;gap:10px;width:100%;padding:2px 8px 2px 0;border:0;background:none;color:#a8adbd;text-align:left;white-space:nowrap;text-shadow:0 0 8px #05070e,0 0 2px #05070e;cursor:pointer;font:13px -apple-system,"PingFang SC",sans-serif}
.kbsky-index button:hover,.kbsky-index button.on{color:#f2b95f}
.kbsky-index b{font:400 15px "Songti SC",STSong,serif;letter-spacing:.12em}
.kbsky-index em{font:11px ui-monospace,monospace;font-style:normal;color:#8a90a6}
.kbsky-foot{position:absolute;right:16px;bottom:12px;z-index:2;text-align:right;pointer-events:none;text-shadow:0 0 8px #05070e,0 0 2px #05070e;font:13px/1.6 -apple-system,"PingFang SC",sans-serif}
.kbsky-legend{display:flex;flex-wrap:wrap;justify-content:flex-end;gap:4px 14px;margin:0;padding:0;list-style:none;font-size:12px;color:#a8adbd}
.kbsky-legend li{display:inline-flex;align-items:center;gap:7px}
.kbsky-legend i{width:14px;height:2px;display:inline-block;border-radius:2px}
.kbsky-legend .real{background:#f2b95f}
.kbsky-legend .folder{background:rgba(232,236,250,.5)}
.kbsky-legend .ghost{background:repeating-linear-gradient(90deg,#e8a33d 0 3px,transparent 3px 5px)}
.kbsky-stats{margin:6px 0 0;font:12px ui-monospace,monospace;color:#a8adbd}
.kbsky-hint{margin:2px 0 0;font-size:12px;color:#8a90a6}
@media(max-width:1020px){.kbsky-legend{display:none}.kbsky-index{bottom:40px}.kbsky-hint{display:none}}
`;
    const style = document.createElement('style');
    style.id = 'kbsky-style';
    style.textContent = css;
    document.head.appendChild(style);
  }

  function buildUI() {
    host.classList.add('kbsky-root');
    host.innerHTML = `
<canvas class="kbsky-canvas" role="img" aria-label="知识星图：每颗星是一个页面，拖动旋转、滚轮缩放、点星阅读"></canvas>
<div class="kbsky-tip" role="status"></div>
<div class="kbsky-back" hidden><button type="button">← 回到全景</button><span></span></div>
<nav class="kbsky-index" aria-label="星域"><ul></ul></nav>
<div class="kbsky-foot">
  <ul class="kbsky-legend" aria-label="图例"><li><i class="real"></i>真实链接</li><li><i class="folder"></i>同目录相邻</li><li><i class="ghost"></i>尚未创建</li></ul>
  <p class="kbsky-stats"></p>
  <p class="kbsky-hint">拖动旋转 · 滚轮缩放 · 点一颗星阅读</p>
</div>`;
    canvas = host.querySelector('.kbsky-canvas');
    ctx = canvas.getContext('2d');
    tip = host.querySelector('.kbsky-tip');
    ui = {
      back: host.querySelector('.kbsky-back'),
      where: host.querySelector('.kbsky-back span'),
      regionList: host.querySelector('.kbsky-index ul'),
      stats: host.querySelector('.kbsky-stats'),
    };
    ui.back.querySelector('button').addEventListener('click', () => { if (region) goHome(); else goHome(); });
    bind();
  }

  // ---------- 背景暗星（模块级一次） ----------
  const dust = [], dustEdges = [];
  (function buildDust() {
    const r = seeded(20261106), N = 620;
    for (let i = 0; i < N; i++) {
      const y = 1 - (i / (N - 1)) * 2, rad = Math.sqrt(Math.max(0, 1 - y * y)), th = i * Math.PI * (3 - Math.sqrt(5));
      const R = 620 + Math.pow(r(), .7) * 1350 + Math.sin(i * .7) * 120;
      dust.push({ x: Math.cos(th) * rad * R + (r() - .5) * 90, y: y * R * .82 + (r() - .5) * 90, z: Math.sin(th) * rad * R + (r() - .5) * 90, ph: r() * 6.28, sp: .4 + r() * 1.4, b: .5 + r() * .5, s: r() < .1 ? 2.3 : 1.05 + r() * .7, bright: r() < .05, born: 0, sx: 0, sy: 0, f: 0, ok: false, k: 0, sc: 0 });
    }
    const seen = new Set();
    for (let i = 0; i < N; i++) {
      const near = [];
      for (let j = 0; j < N; j++) if (j !== i) near.push([dist3(dust[i], dust[j]), j]);
      near.sort((a, b) => a[0] - b[0]);
      for (let k = 0; k < 3; k++) {
        const [d, j] = near[k];
        if (d > 460) continue;
        const key = Math.min(i, j) + ':' + Math.max(i, j);
        if (!seen.has(key)) { seen.add(key); dustEdges.push([dust[i], dust[j]]); }
      }
    }
  })();

  const glow = {};
  function sprite(key, core, edge) {
    if (glow[key]) return glow[key];
    const c = document.createElement('canvas'); c.width = c.height = 96;
    const g = c.getContext('2d'), grd = g.createRadialGradient(48, 48, 0, 48, 48, 48);
    grd.addColorStop(0, core); grd.addColorStop(.1, core); grd.addColorStop(.28, edge + '66');
    grd.addColorStop(.6, edge + '18'); grd.addColorStop(1, edge + '00');
    g.fillStyle = grd; g.fillRect(0, 0, 96, 96);
    return (glow[key] = c);
  }
  const SPR = () => ({ white: sprite('w', '#f4f6ff', '#b9c8ff'), warm: sprite('h', '#fff4dc', '#ffcf86'), amber: sprite('a', '#ffe2b0', '#e8a33d'), cool: sprite('c', '#e3e9ff', '#8fa6e8') });

  const backdrop = (function () {
    const w = 2048, h = 1200, c = document.createElement('canvas'); c.width = w; c.height = h;
    const g = c.getContext('2d'), r = seeded(77);
    const sky = g.createLinearGradient(0, 0, 0, h);
    sky.addColorStop(0, '#04060d'); sky.addColorStop(.5, '#070a16'); sky.addColorStop(1, '#04060c');
    g.fillStyle = sky; g.fillRect(0, 0, w, h);
    const bandY = x => h * .5 + Math.sin(x / w * Math.PI * 2) * h * .17;
    g.globalCompositeOperation = 'lighter';
    for (let i = 0; i < 70; i++) {
      const x = r() * w, y = bandY(x) + gauss(r) * h * .12, R = 90 + r() * 240;
      const col = r() < .75 ? '70,84,150' : '150,104,84';
      for (const dx of [0, -w, w]) {
        const grd = g.createRadialGradient(x + dx, y, 0, x + dx, y, R);
        grd.addColorStop(0, `rgba(${col},.055)`); grd.addColorStop(1, `rgba(${col},0)`);
        g.fillStyle = grd; g.fillRect(x + dx - R, y - R, R * 2, R * 2);
      }
    }
    for (let i = 0; i < 5200; i++) {
      const inBand = i < 3400, x = r() * w, y = inBand ? bandY(x) + gauss(r) * h * .13 : r() * h;
      const a = (inBand ? .12 : .1) + r() * r() * .6, s = r() < .02 ? 1.4 : .7;
      g.fillStyle = `rgba(${200 + r() * 55 | 0},${205 + r() * 45 | 0},255,${a})`;
      g.fillRect(x, y, s, s);
    }
    return c;
  })();

  // ---------- notes → graph（控制台用） ----------
  function graphFromNotes(notes) {
    const list = Array.isArray(notes) ? notes : [];
    const nodes = list.map(n => ({ id: n.path, label: n.title || n.path, group: n.dir || '根目录' }));
    const byPath = new Map(), byName = new Map();
    for (const n of nodes) {
      byPath.set(n.id, n.id); byPath.set(n.id.replace(/\.md$/i, ''), n.id);
      const title = String(n.label).toLowerCase();
      if (!byName.has(title)) byName.set(title, n.id);
      const base = (n.id.split('/').pop() || '').replace(/\.md$/i, '').toLowerCase();
      if (!byName.has(base)) byName.set(base, n.id);
    }
    const resolve = t => {
      t = String(t).split('|')[0].split('#')[0].trim();
      if (!t) return null;
      return byPath.get(t) || byPath.get(t + '.md') || byName.get((t.split('/').pop() || '').replace(/\.md$/i, '').toLowerCase()) || null;
    };
    const links = [], seen = new Set(), ghosts = new Map();
    for (const n of list) {
      const re = /\[\[([^\]]+)\]\]/g; let m;
      while ((m = re.exec(String(n.body || '')))) {
        const target = resolve(m[1]);
        const raw = String(m[1]).split('|')[0].split('#')[0].trim();
        if (!raw) continue;
        const to = target || ('ghost:' + raw);
        if (to === n.path) continue;
        const key = n.path < to ? n.path + '|' + to : to + '|' + n.path;
        if (seen.has(key)) continue;
        seen.add(key);
        if (target) links.push({ source: n.path, target, kind: 'link' });
        else if (raw.length < 120) { ghosts.set(to, raw); links.push({ source: n.path, target: to, kind: 'ghost' }); }
      }
    }
    for (const [id, label] of ghosts) nodes.push({ id, label, group: '未创建', ghost: true });
    const now = Date.now();
    const recent = list.filter(n => { const t = Date.parse(n.mtime || ''); return isFinite(t) && now - t < 864e5; }).map(n => n.path);
    return { nodes, links, recent };
  }

  // ---------- 布局 ----------
  function buildSky(graph, opts) {
    const data = graph || { nodes: [], links: [] };
    recentIds = new Set(opts && opts.recent ? opts.recent : (data.recent || []));
    const groups = new Map();
    for (const n of data.nodes) if (!n.ghost) { if (!groups.has(n.group)) groups.set(n.group, []); groups.get(n.group).push(n); }
    const order = [...groups.keys()].sort((a, b) => groups.get(b).length - groups.get(a).length || a.localeCompare(b));
    stars = []; byId = new Map(); regions = []; labelRects = [];
    const N = order.length;
    order.forEach((name, i) => {
      const members = groups.get(name);
      const y = N === 1 ? 0 : 1 - (i + .5) / N * 2, rad = Math.sqrt(1 - y * y), th = i * 2.39996 + (hash(name) % 100) / 100;
      const R = 640 + (hash(name) % 110);
      const rg = { name, title: regionName(name), x: Math.cos(th) * rad * R, y: y * R * .72, z: Math.sin(th) * rad * R, radius: 0, stars: [], count: members.length };
      regions.push(rg);
      const spread = 88 + Math.sqrt(members.length) * 44, subCenters = new Map();
      for (const n of members) {
        const parts = n.id.split('/'), sub = parts.length > 2 ? parts[1] : '';
        if (!subCenters.has(sub)) {
          const r = seeded(hash(name + '/' + sub));
          subCenters.set(sub, sub ? { x: gauss(r) * spread * 1.1, y: gauss(r) * spread * 1.1, z: gauss(r) * spread * 1.1 } : { x: 0, y: 0, z: 0 });
        }
        const c = subCenters.get(sub), r = seeded(hash(n.id));
        const s = { id: n.id, label: n.label, group: name, ghost: false, nb: new Set(), deg: 0, region: rg,
          x: rg.x + c.x + gauss(r) * spread * .62, y: rg.y + c.y + gauss(r) * spread * .62, z: rg.z + c.z + gauss(r) * spread * .62,
          ph: r() * 6.28, born: 0, sx: 0, sy: 0, f: 0, sc: 0, ok: false, k: 0, a: 1, temp: r(), r: 4, dp: 0 };
        stars.push(s); byId.set(s.id, s); rg.stars.push(s);
      }
      for (let it = 0; it < 14; it++) for (let a = 0; a < rg.stars.length; a++) for (let b = a + 1; b < rg.stars.length; b++) {
        const A = rg.stars[a], B = rg.stars[b], d = dist3(A, B) || 1, min = 66;
        if (d >= min) continue;
        const p = (min - d) / d / 2, dx = (A.x - B.x) * p, dy = (A.y - B.y) * p, dz = (A.z - B.z) * p;
        A.x += dx; A.y += dy; A.z += dz; B.x -= dx; B.y -= dy; B.z -= dz;
      }
      rg.radius = Math.max(70, ...rg.stars.map(s => dist3(s, rg)));
    });
    ghostEdges = [];
    for (const n of data.nodes.filter(n => n.ghost)) {
      const from = (data.links || []).find(l => l.target === n.id || l.source === n.id);
      const anchor = from && byId.get(from.source === n.id ? from.target : from.source);
      const r = seeded(hash(n.id)), base = anchor || { x: 0, y: 0, z: 0 };
      const s = { id: n.id, label: n.label, group: '未创建', ghost: true, nb: new Set(), deg: 0, region: anchor ? anchor.region : null,
        x: base.x + (r() - .5) * 150, y: base.y + (r() - .5) * 150, z: base.z + (r() - .5) * 150,
        ph: r() * 6.28, born: 0, sx: 0, sy: 0, f: 0, sc: 0, ok: false, k: 0, a: 1, temp: .5, r: 2.4, dp: 0 };
      stars.push(s); byId.set(s.id, s);
    }
    realEdges = [];
    for (const l of data.links || []) {
      const a = byId.get(l.source), b = byId.get(l.target);
      if (!a || !b) continue;
      a.deg++; b.deg++; a.nb.add(b); b.nb.add(a);
      (l.kind === 'ghost' ? ghostEdges : realEdges).push([a, b]);
    }
    folderEdges = [];
    for (const rg of regions) {
      const list = rg.stars;
      if (list.length < 2) continue;
      const seen = new Set(), inTree = [list[0]], rest = list.slice(1);
      const add = (a, b) => { const k = a.id < b.id ? a.id + '|' + b.id : b.id + '|' + a.id; if (!seen.has(k)) { seen.add(k); folderEdges.push([a, b]); } };
      while (rest.length) {
        let best = Infinity, bi = 0, from = null;
        for (const a of inTree) rest.forEach((b, i) => { const d = dist3(a, b); if (d < best) { best = d; bi = i; from = a; } });
        add(from, rest[bi]); inTree.push(rest[bi]); rest.splice(bi, 1);
      }
      for (const a of list) {
        const near = list.filter(b => b !== a).sort((p, q) => dist3(a, p) - dist3(a, q));
        if (near[1]) add(a, near[1]);
      }
    }
    dustPageEdges = [];
    for (const s of stars) {
      if (s.ghost) continue;
      const near = dust.map(d => [dist3(s, d), d]).sort((a, b) => a[0] - b[0]);
      dustPageEdges.push([s, near[0][1]], [s, near[1][1]]);
    }
    const extent = Math.max(420, ...regions.map(r => Math.hypot(r.x, r.y, r.z) + r.radius));
    home = { tx: 0, ty: 0, tz: 0, dist: fitDist(extent) };
    if (!running) Object.assign(cam, home);
    const r = seeded(9);
    for (const d of dust) d.born = .15 + (Math.hypot(d.x, d.y, d.z) / 2000) * 1.5 + r() * .5;
    for (const s of stars) s.born = .7 + (Math.hypot(s.x, s.y, s.z) / 900) * .9 + r() * .4;
    introStart = RM.matches ? 0 : performance.now();
    graphInfo = { stars: stars.filter(s => !s.ghost).length, links: realEdges.length, ghosts: stars.filter(s => s.ghost).length, regions: regions.length };
    hover = null; selected = null; region = null;
    renderRegions(); renderStats(); syncBack();
    needsDraw = true;
  }
  const fitDist = extent => clamp(extent * F / (Math.min(W, H) * .46), 700, 3400);

  let cy = 1, sy = 0, cp = 1, sp = 0;
  function project(p) {
    const x0 = p.x - cam.tx, y0 = p.y - cam.ty, z0 = p.z - cam.tz;
    const x1 = x0 * cy + z0 * sy, z1 = -x0 * sy + z0 * cy;
    const y1 = y0 * cp - z1 * sp, z2 = y0 * sp + z1 * cp;
    const depth = z2 + cam.dist;
    if (depth < 40) { p.ok = false; return; }
    const s = F / depth;
    p.sx = W / 2 + x1 * s; p.sy = H / 2 + y1 * s; p.sc = s; p.dp = depth;
    p.f = clamp(1.15 - depth / (cam.dist * 2.1), .08, 1) * smooth(40, 170, depth);
    p.ok = p.sx > -240 && p.sx < W + 240 && p.sy > -240 && p.sy < H + 240;
  }
  function resize() {
    if (!canvas) return;
    const r = canvas.getBoundingClientRect();
    if (!r.width || !r.height) return;
    DPR = Math.min(2, window.devicePixelRatio || 1);
    W = r.width; H = r.height;
    canvas.width = Math.round(W * DPR); canvas.height = Math.round(H * DPR);
    F = Math.min(W, H) * .95;
    if (regions.length) {
      const extent = Math.max(420, ...regions.map(g => Math.hypot(g.x, g.y, g.z) + g.radius));
      home.dist = fitDist(extent);
    }
    needsDraw = true;
  }

  // ---------- 绘制 ----------
  function draw(now) {
    if (!ctx) return;
    const t = now / 1000;
    const intro = introStart ? (now - introStart) / 1000 : 99;
    if (intro > 4) introStart = 0;
    cy = Math.cos(cam.yaw); sy = Math.sin(cam.yaw); cp = Math.cos(cam.pitch); sp = Math.sin(cam.pitch);
    ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over';
    const bw = backdrop.width, bh = backdrop.height, scale = Math.max(1, H * 1.25 / bh), tile = bw * scale;
    let bx = -((cam.yaw / (Math.PI * 2)) * tile % tile); if (bx > 0) bx -= tile;
    const by = clamp(-(bh * scale - H) / 2 + cam.pitch * 220, H - bh * scale, 0);
    for (let x = bx; x < W; x += tile) ctx.drawImage(backdrop, x, by, tile, bh * scale);

    const hl = hover || selected;
    const targetMix = hl ? 1 : 0;
    hlMix += (targetMix - hlMix) * (RM.matches ? 1 : .14);
    if (Math.abs(targetMix - hlMix) > .004) needsDraw = true;
    const dim = 1 - hlMix * .72;
    const related = s => hl && (s === hl || hl.nb.has(s));
    const regionDim = s => region && s.region !== region ? .3 : 1;

    for (const d of dust) { project(d); d.k = introStart ? smooth(d.born, d.born + .7, intro) : 1; }
    for (const s of stars) { project(s); s.k = introStart ? smooth(s.born, s.born + .7, intro) : 1; }

    ctx.globalCompositeOperation = 'lighter'; ctx.lineCap = 'round';
    const buckets = [new Path2D(), new Path2D(), new Path2D(), new Path2D()];
    const addSeg = (a, b) => {
      if (!a.ok && !b.ok) return;
      const k = Math.min(a.k, b.k); if (k <= 0) return;
      const f = (a.f + b.f) / 2, i = Math.min(3, f * 4 | 0);
      buckets[i].moveTo(a.sx, a.sy); buckets[i].lineTo(a.sx + (b.sx - a.sx) * k, a.sy + (b.sy - a.sy) * k);
    };
    for (const e of dustEdges) addSeg(e[0], e[1]);
    for (const e of dustPageEdges) addSeg(e[0], e[1]);
    const ba = [.035, .07, .11, .17];
    ctx.lineWidth = 1;
    for (let i = 0; i < 4; i++) { ctx.strokeStyle = `rgba(150,168,228,${ba[i] * dim})`; ctx.stroke(buckets[i]); }

    const dustGlow = SPR().cool;
    ctx.fillStyle = '#c3cff5';
    for (const d of dust) {
      if (!d.ok || d.k <= 0) continue;
      const tw = RM.matches ? 1 : .68 + .32 * Math.sin(t * d.sp + d.ph);
      ctx.globalAlpha = Math.min(1, d.b * Math.max(.3, d.f) * tw * d.k * (.5 + dim * .5));
      const sz = d.s * clamp(d.sc * 1.9, .8, 2.6);
      if (d.bright) { const g = sz * 6.5; ctx.drawImage(dustGlow, d.sx - g / 2, d.sy - g / 2, g, g); }
      else { ctx.beginPath(); ctx.arc(d.sx, d.sy, sz * .62, 0, 6.283); ctx.fill(); }
    }
    ctx.globalAlpha = 1;

    for (const [a, b] of folderEdges) {
      if (!a.ok && !b.ok) continue;
      const k = Math.min(a.k, b.k); if (k <= 0) continue;
      const lit = hl && (a === hl || b === hl);
      ctx.strokeStyle = `rgba(232,236,250,${(lit ? .75 : .34 * dim) * Math.min(a.f, b.f) * Math.min(regionDim(a), regionDim(b)) + .02})`;
      ctx.lineWidth = lit ? 1.3 : 1;
      ctx.beginPath(); ctx.moveTo(a.sx, a.sy); ctx.lineTo(a.sx + (b.sx - a.sx) * k, a.sy + (b.sy - a.sy) * k); ctx.stroke();
    }
    ctx.setLineDash([3, 5]);
    for (const [a, b] of ghostEdges) {
      if (!a.ok && !b.ok) continue;
      const k = Math.min(a.k, b.k); if (k <= 0) continue;
      const lit = hl && (a === hl || b === hl);
      ctx.strokeStyle = `rgba(232,163,61,${(lit ? .8 : .34 * dim) * Math.min(a.f, b.f)})`;
      ctx.lineWidth = 1;
      ctx.beginPath(); ctx.moveTo(a.sx, a.sy); ctx.lineTo(a.sx + (b.sx - a.sx) * k, a.sy + (b.sy - a.sy) * k); ctx.stroke();
    }
    ctx.setLineDash([]);
    for (const [a, b] of realEdges) {
      if (!a.ok && !b.ok) continue;
      const k = Math.min(a.k, b.k); if (k <= 0) continue;
      const lit = hl && (a === hl || b === hl);
      const al = (lit ? 1 : .78 * (hl ? .3 : 1)) * Math.max(.3, Math.min(a.f, b.f)) * Math.min(regionDim(a), regionDim(b));
      const ex = a.sx + (b.sx - a.sx) * k, ey = a.sy + (b.sy - a.sy) * k;
      ctx.strokeStyle = `rgba(232,163,61,${al * .22})`; ctx.lineWidth = lit ? 6 : 4;
      ctx.beginPath(); ctx.moveTo(a.sx, a.sy); ctx.lineTo(ex, ey); ctx.stroke();
      ctx.strokeStyle = `rgba(242,185,95,${al})`; ctx.lineWidth = lit ? 1.8 : 1.15;
      ctx.beginPath(); ctx.moveTo(a.sx, a.sy); ctx.lineTo(ex, ey); ctx.stroke();
    }
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over';

    const spr = SPR();
    const zr = clamp(Math.pow(cam.dist > 0 ? 1650 / cam.dist : 1, .35), .85, 2);
    const list = stars.filter(s => s.ok && s.k > 0).sort((a, b) => b.dp - a.dp);
    for (const s of list) {
      const target = (hl ? (related(s) ? 1 : .22) : 1) * regionDim(s);
      s.a += (target - s.a) * (RM.matches ? 1 : .16);
      const fade = Math.max(.38, s.f) * s.a * s.k;
      const isHl = s === hl;
      const r0 = (s.ghost ? 2.4 : 4 + Math.sqrt(s.deg) * 1.7) * Math.min(2.4, zr * clamp(s.sc * 2.4, .85, 2.4)) * (isHl ? 1.2 : 1);
      s.r = r0;
      if (s.ghost) {
        ctx.globalAlpha = fade; ctx.strokeStyle = 'rgba(232,163,61,.8)'; ctx.lineWidth = 1; ctx.setLineDash([2, 2]);
        ctx.beginPath(); ctx.arc(s.sx, s.sy, r0 + 1, 0, 6.283); ctx.stroke(); ctx.setLineDash([]);
        continue;
      }
      const tw = RM.matches ? 1 : .86 + .14 * Math.sin(t * 1.3 + s.ph);
      const img = s.deg >= 4 ? spr.amber : s.temp > .66 ? spr.warm : s.temp < .25 ? spr.cool : spr.white;
      const sz = Math.min(92, r0 * 7.5) * (isHl ? 1.15 : 1);
      ctx.globalCompositeOperation = 'lighter';
      ctx.globalAlpha = fade * tw;
      ctx.drawImage(img, s.sx - sz / 2, s.sy - sz / 2, sz, sz);
      if (s.deg >= 3 || isHl) {
        const L = Math.min(isHl ? 58 : 34, r0 * (isHl ? 6 : 4.2));
        ctx.strokeStyle = `rgba(255,240,214,${.5 * fade})`; ctx.lineWidth = .8;
        ctx.beginPath(); ctx.moveTo(s.sx - L, s.sy); ctx.lineTo(s.sx + L, s.sy); ctx.moveTo(s.sx, s.sy - L); ctx.lineTo(s.sx, s.sy + L); ctx.stroke();
      }
      if (recentIds.has(s.id)) {
        const pulse = RM.matches ? .5 : .5 + .5 * Math.sin(t * 1.6 + s.ph);
        ctx.strokeStyle = `rgba(232,163,61,${(.25 + pulse * .5) * fade})`; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.arc(s.sx, s.sy, r0 * 2 + pulse * 3, 0, 6.283); ctx.stroke();
      }
    }
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over';
    if (selected && selected.ok) {
      const R = Math.min(34, selected.r * 2.4 + 8);
      ctx.strokeStyle = 'rgba(242,185,95,.9)'; ctx.lineWidth = 1.2;
      ctx.beginPath();
      for (let i = 0; i < 4; i++) { const a = i * Math.PI / 2 + (RM.matches ? 0 : t * .4) + .4; ctx.moveTo(selected.sx + Math.cos(a) * R, selected.sy + Math.sin(a) * R); ctx.arc(selected.sx, selected.sy, R, a, a + .9); }
      ctx.stroke();
    }
    drawLabels(intro);
  }

  function drawLabels(intro) {
    if (!ctx) return;
    labelRects = [];
    ctx.textBaseline = 'middle'; ctx.textAlign = 'center';
    const placed = [];
    const free = (x, y, w, h) => {
      for (const p of placed) if (Math.abs(p.x - x) < (p.w + w) / 2 + 4 && Math.abs(p.y - y) < (p.h + h) / 2 + 2) return false;
      placed.push({ x, y, w, h }); return true;
    };
    const halo = (text, x, y, color) => {
      ctx.lineWidth = 3.5; ctx.lineJoin = 'round'; ctx.strokeStyle = 'rgba(5,7,14,.86)';
      ctx.strokeText(text, x, y); ctx.fillStyle = color; ctx.fillText(text, x, y);
    };
    const hl = hover || selected;
    const names = [];
    for (const s of stars) {
      if (!s.ok || s.k <= 0) continue;
      let pri = 0;
      if (s === hl) pri = 5;
      else if (hl && hl.nb.has(s)) pri = 4;
      else if (region && s.region === region) pri = 3;
      else if (!hl && !region && s.deg >= 3) pri = 2;
      else if (!hl && cam.dist < home.dist * .55) pri = 1;
      if (pri) names.push([pri, s]);
    }
    names.sort((a, b) => b[0] - a[0] || b[1].deg - a[1].deg);
    ctx.font = '12px -apple-system,"PingFang SC",sans-serif';
    for (const [pri, s] of names) {
      const y = s.sy + (s.r || 4) * 1.6 + 11, w = ctx.measureText(s.label).width;
      if (!free(s.sx, y, w, 16)) continue;
      ctx.globalAlpha = (pri >= 3 ? 1 : .78) * Math.max(.55, s.f) * s.k;
      halo(s.label, s.sx, y, s === hl ? '#fff3d6' : s.ghost ? '#c9a067' : '#d8dcec');
    }
    const k = introStart ? smooth(2, 3.2, intro) : 1;
    if (k > 0) for (const g of [...regions].map(rg => { project(rg); return rg; }).filter(rg => rg.ok).sort((a, b) => a.dp - b.dp)) {
      if (region && g !== region) continue;
      const big = clamp(g.sc * 44, 15, 26);
      const y = g.sy - clamp(g.radius * g.sc, 22, 200) - 12;
      ctx.font = `400 ${big}px "Songti SC","STSong","Noto Serif SC",serif`;
      if ('letterSpacing' in ctx) ctx.letterSpacing = big * .32 + 'px';
      const w = ctx.measureText(g.title).width;
      if (free(g.sx, y, w, big + 16)) {
        ctx.globalAlpha = (hl ? .55 : 1) * k * Math.max(.5, g.f);
        halo(g.title, g.sx, y, '#f0ead8');
        if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
        ctx.font = '11px ui-monospace,monospace';
        ctx.globalAlpha *= .85;
        halo(`${g.count} 个页面`, g.sx, y + big * .5 + 10, '#a8adbd');
        labelRects.push({ x: g.sx - w / 2 - 8, y: y - big / 2 - 4, w: w + 16, h: big + 24, region: g });
      }
      if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
    }
    ctx.globalAlpha = 1;
  }

  // ---------- 飞行/交互 ----------
  function fly(to, ms = 1000) {
    if (RM.matches) { Object.assign(cam, to); needsDraw = true; return; }
    flight = { from: { tx: cam.tx, ty: cam.ty, tz: cam.tz, dist: cam.dist }, to, start: performance.now(), ms };
  }
  function stepFlight(now) {
    if (!flight) return;
    const k = clamp((now - flight.start) / flight.ms, 0, 1), e = k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2;
    const { from, to } = flight;
    cam.tx = from.tx + (to.tx - from.tx) * e; cam.ty = from.ty + (to.ty - from.ty) * e; cam.tz = from.tz + (to.tz - from.tz) * e;
    cam.dist = from.dist * Math.pow(to.dist / from.dist, e);
    if (k >= 1) flight = null;
  }
  function pick(x, y) {
    let best = null, bd = Infinity;
    for (const s of stars) {
      if (!s.ok) continue;
      const d = Math.hypot(s.sx - x, s.sy - y), lim = Math.max(16, (s.r || 3) + 6);
      if (d < lim && d < bd && s.a > .15) { bd = d; best = s; }
    }
    return best;
  }
  const pos = e => { const r = canvas.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  const regionAt = (x, y) => (labelRects.find(l => x >= l.x && x <= l.x + l.w && y >= l.y && y <= l.y + l.h) || {}).region || null;

  function enterRegion(g) {
    selected = null; region = g;
    fly({ tx: g.x, ty: g.y, tz: g.z, dist: clamp(g.radius * 3.4, 340, 900) });
    syncBack(); renderRegions(); needsDraw = true;
  }
  function goHome() { selected = null; region = null; hover = null; fly(home); syncBack(); renderRegions(); needsDraw = true; }
  function syncBack() {
    if (!ui) return;
    const on = !!(selected || region);
    ui.back.hidden = !on;
    ui.where.textContent = region ? region.title : selected && selected.region ? selected.region.title : '';
    needsDraw = true;
  }
  function openStar(s) {
    selected = s;
    if (s.ghost) { syncBack(); needsDraw = true; return; }
    fly({ tx: s.x, ty: s.y, tz: s.z, dist: Math.max(320, Math.min(cam.dist, 620)) }, 520);
    syncBack();
    if (onOpen) onOpen(s.id);
  }
  function renderRegions() {
    if (!ui) return;
    ui.regionList.innerHTML = regions.map((g, i) => `<li><button type="button" data-region="${i}" class="${region === g ? 'on' : ''}"><b>${esc(g.title)}</b><em>${g.count}</em></button></li>`).join('');
  }
  function renderStats() {
    if (!ui) return;
    ui.stats.textContent = `${graphInfo.stars} 个页面 · ${graphInfo.links} 条链接 · ${graphInfo.ghosts} 个未创建`;
  }

  function frame(now) {
    if (!running) return;
    if (!W || !H) resize();
    if (!W || !H) { raf = requestAnimationFrame(frame); return; }
    if (now - lastFrame < 33) { raf = requestAnimationFrame(frame); return; }
    lastFrame = now;
    stepFlight(now);
    if (RM.matches || performance.now() - introStart < 4200 || hover || selected || region) needsDraw = true;
    if (needsDraw || dragging || flight) { needsDraw = false; draw(now); }
    raf = requestAnimationFrame(frame);
  }

  function bind() {
    ui.regionList.addEventListener('click', e => {
      const b = e.target.closest('[data-region]');
      if (b && regions[+b.dataset.region]) enterRegion(regions[+b.dataset.region]);
    });
    canvas.addEventListener('pointerdown', e => {
      if (!running) return;
      canvas.setPointerCapture(e.pointerId);
      pointers.set(e.pointerId, pos(e));
      const [x, y] = pos(e);
      if (pointers.size === 2) { const [a, b] = [...pointers.values()]; pinch = { d: Math.hypot(a[0] - b[0], a[1] - b[1]), dist: cam.dist }; dragging = null; return; }
      dragging = { x, y, sx: x, sy: y, moved: false }; flight = null;
    });
    canvas.addEventListener('pointermove', e => {
      if (!running || !canvas) return;
      const [x, y] = pos(e);
      if (pointers.has(e.pointerId)) pointers.set(e.pointerId, [x, y]);
      if (pinch && pointers.size === 2) {
        const [a, b] = [...pointers.values()];
        cam.dist = clamp(pinch.dist * pinch.d / Math.max(20, Math.hypot(a[0] - b[0], a[1] - b[1])), 220, home.dist * 1.8);
        needsDraw = true; return;
      }
      if (dragging) {
        const dx = x - dragging.x, dy = y - dragging.y;
        if (Math.hypot(x - dragging.sx, y - dragging.sy) > 4) { dragging.moved = true; canvas.classList.add('dragging'); }
        if (dragging.moved) {
          const k = .0042 * Math.min(1.2, cam.dist / 1200 + .25);
          cam.yaw += dx * k; cam.pitch = clamp(cam.pitch + dy * k, -1.25, 1.25);
          needsDraw = true; tip.style.display = 'none';
        }
        dragging.x = x; dragging.y = y; return;
      }
      if (e.pointerType === 'touch') return;
      const h = pick(x, y), rg = h ? null : regionAt(x, y);
      if (h !== hover || rg !== region) needsDraw = true;
      hover = h;
      canvas.classList.toggle('pointing', !!(h || rg));
      if (h) {
        tip.innerHTML = `<b>${esc(h.label)}</b><small>${esc(h.ghost ? '尚未创建的页面' : h.id)}</small>`;
        tip.style.display = 'block';
        tip.style.transform = `translate(${Math.min(W - 330, x + 16)}px,${Math.min(H - 70, y + 16)}px)`;
      } else tip.style.display = 'none';
    });
    const end = e => {
      pointers.delete(e.pointerId);
      if (pointers.size < 2) pinch = null;
      const d = dragging; dragging = null; canvas.classList.remove('dragging'); return d;
    };
    canvas.addEventListener('pointerup', e => {
      const d = end(e);
      if (!d || d.moved || !running) return;
      const [x, y] = pos(e), h = pick(x, y);
      tip.style.display = 'none';
      if (h) { openStar(h); return; }
      const rg = regionAt(x, y);
      if (rg) { enterRegion(rg); return; }
      if (region) goHome();
    });
    canvas.addEventListener('pointercancel', end);
    canvas.addEventListener('pointerleave', () => { if (!dragging) { hover = null; tip.style.display = 'none'; needsDraw = true; } });
    canvas.addEventListener('dblclick', e => { const [x, y] = pos(e); if (!pick(x, y)) goHome(); });
    canvas.addEventListener('wheel', e => {
      e.preventDefault(); flight = null;
      cam.dist = clamp(cam.dist * Math.exp(e.deltaY * .0011), 220, home.dist * 1.8);
      needsDraw = true;
    }, { passive: false });
  }

  // ---------- 生命周期 ----------
  function graphSignature(graph) {
    return (graph.nodes || []).map(n => n.id).join('|') + '#' + (graph.links || []).length;
  }
  function mount(el, graph, opts) {
    const g = graph || { nodes: [], links: [] };
    if (el === host && running) {
      const sig = graphSignature(g);
      if (sig === signature) { onOpen = opts && opts.onOpen || onOpen; return; }
      signature = sig;
      resize(); buildSky(g, opts);
      return;
    }
    stop();
    injectStyle();
    host = el;
    onOpen = opts && opts.onOpen || null;
    signature = graphSignature(g);
    buildUI();
    resize(); buildSky(g, opts); resize();
    running = true;
    if ('ResizeObserver' in window) {
      observer = new ResizeObserver(() => { if (running && canvas && document.body.contains(canvas)) resize(); });
      observer.observe(el);
    }
    raf = requestAnimationFrame(frame);
  }
  function stop() {
    running = false;
    if (observer) { observer.disconnect(); observer = null; }
    if (raf) cancelAnimationFrame(raf);
    raf = 0; host = null; canvas = null; ctx = null; tip = null; ui = null; onOpen = null; signature = '';
  }
  function sync(selector, graph, opts) {
    const el = typeof selector === 'string' ? document.querySelector(selector) : selector;
    if (!el) { if (host) stop(); return false; }
    mount(el, graph || { nodes: [], links: [] }, opts || {});
    return true;
  }

  global.KBSky = {
    sync, mount, stop,
    graphFromNotes,
    info: () => ({ ...graphInfo }),
    settle: () => { introStart = 0; needsDraw = true; if (ctx) draw(performance.now()); },
    select: path => { const s = byId.get(path); if (!s) return false; openStar(s); return true; },
    focusRegion: i => { if (regions[i]) enterRegion(regions[i]); },
    home: goHome,
    active: () => running,
  };
})(window);
