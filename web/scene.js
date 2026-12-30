// The 3D laptop on the website. Build: npm i three esbuild, then see build.sh
import * as T from 'three';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';

const stage = document.getElementById('stage'), canvas = document.getElementById('view'), tip = document.getElementById('tip'), sound = document.getElementById('sound');
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
const clamp = (x, a, b) => Math.min(b, Math.max(a, x)), ease = t => t * t * (3 - 2 * t);
const CORAL = '#e2602f';

// ---- music: starts only when the visitor asks for it
const LOOPS = [25.2632, 20.8696, 28.2353, 19.5918];         // seconds, printed by songs.py
const music = {
  on: false, ctx: null, out: null, ana: null, src: null, buf: {}, song: -1, t0: 0, turn: 0, bars: new Uint8Array(64),
  wake() {
    if (!this.ctx) { const A = window.AudioContext || window.webkitAudioContext; if (!A) return false; this.ctx = new A(); this.out = this.ctx.createGain(); this.ana = this.ctx.createAnalyser(); this.ana.fftSize = 128; this.ana.smoothingTimeConstant = .8; this.out.connect(this.ana); this.ana.connect(this.ctx.destination); }
    if (this.ctx.state !== 'running') this.ctx.resume(); return true;
  },
  load(i) { return this.buf[i] ||= fetch(`music/${i + 1}.mp3`).then(r => { if (!r.ok) throw r.status; return r.arrayBuffer(); }).then(b => new Promise((y, n) => this.ctx.decodeAudioData(b, y, n))).catch(e => { delete this.buf[i]; throw e; }); },
  level(v) { if (this.ctx) this.out.gain.setTargetAtTime(Math.pow(v / 100, 1.7) * 1.25, this.ctx.currentTime, .04); },
  async play(i) {
    if (!this.wake()) return false; const mine = ++this.turn; this.on = true;
    let b; try { b = await this.load(i); } catch { if (mine === this.turn) this.on = false; return false; }
    if (mine !== this.turn) return true;
    this.drop(); const c = this.ctx, src = c.createBufferSource(), g = c.createGain(); src.buffer = b; src.loop = true; src.loopStart = .12; src.loopEnd = .12 + LOOPS[i];
    g.gain.setValueAtTime(0, c.currentTime); g.gain.linearRampToValueAtTime(1, c.currentTime + .35); src.connect(g); g.connect(this.out);
    const at = this.song === i ? this.pos || 0 : 0; src.start(0, .12 + at); this.t0 = c.currentTime - at; this.src = [src, g]; this.song = i; this.load((i + 1) % 4).catch(() => { }); return true;
  },
  drop() { if (!this.src) return; const [src, g] = this.src, t = this.ctx.currentTime; g.gain.cancelScheduledValues(t); g.gain.setTargetAtTime(0, t, .09); src.stop(t + .6); this.src = null; },
  stop() { this.turn++; if (this.src) this.pos = this.time(); this.on = false; this.drop(); },
  time() { return this.ctx && this.src ? (this.ctx.currentTime - this.t0) % LOOPS[this.song] : 0; },
};

function start() {
  const r = new T.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'high-performance' });
  r.toneMapping = T.ACESFilmicToneMapping; r.toneMappingExposure = 1.05;
  r.shadowMap.enabled = true; r.shadowMap.type = T.PCFShadowMap;
  const scene = new T.Scene(), cam = new T.PerspectiveCamera(30, 1, 1, 80);

  // ---- light: a dark studio with soft boxes, used only for reflections
  const studio = new T.Scene(); studio.background = new T.Color('#0b2b36');
  const box = (c, i, w, h, x, y, z) => { const m = new T.Mesh(new T.PlaneGeometry(w, h), new T.MeshBasicMaterial({ color: new T.Color(c).multiplyScalar(i), side: T.DoubleSide })); m.position.set(x, y, z); m.lookAt(0, 0, 0); studio.add(m); };
  box('#dff6ff', 9, 9, 5, -7, 9, 1); box('#ffffff', 5, 3, 9, 10, 6, 3); box('#79c6d6', 3, 14, 3, 0, 5, -11); box('#ffb08e', 2.2, 4, 3, 7, 1, 10); box('#04141b', 1, 30, 30, 0, -9, 0);
  const pm = new T.PMREMGenerator(r); scene.environment = pm.fromScene(studio, .03).texture;
  const key = new T.DirectionalLight('#eafaff', 2.1); key.position.set(-5, 11, 4); key.castShadow = true;
  key.shadow.mapSize.set(2048, 2048); key.shadow.radius = 5; key.shadow.bias = -.0004; key.shadow.normalBias = .02;
  Object.assign(key.shadow.camera, { left: -8, right: 8, top: 8, bottom: -8, near: 2, far: 26 }); scene.add(key);

  // ---- laptop, own design: 10 wide, 7 deep, y up
  const lap = new T.Group(); scene.add(lap);
  const metal = new T.MeshPhysicalMaterial({ color: '#1b6374', metalness: .92, roughness: .36, clearcoat: .25, clearcoatRoughness: .5 });
  const dark = new T.MeshStandardMaterial({ color: '#04161d', metalness: .3, roughness: .7 });
  const slab = (w, h, d, rad, bev) => {        // rounded in plan, softly bevelled edge
    const s = new T.Shape(), x = w / 2 - bev, y = d / 2 - bev, q = rad;
    s.moveTo(-x + q, -y); s.lineTo(x - q, -y); s.quadraticCurveTo(x, -y, x, -y + q); s.lineTo(x, y - q); s.quadraticCurveTo(x, y, x - q, y);
    s.lineTo(-x + q, y); s.quadraticCurveTo(-x, y, -x, y - q); s.lineTo(-x, -y + q); s.quadraticCurveTo(-x, -y, -x + q, -y);
    const g = new T.ExtrudeGeometry(s, { depth: h - bev * 2, bevelEnabled: bev > 0, bevelSize: bev, bevelThickness: bev, bevelSegments: 5, curveSegments: 14 });
    g.translate(0, 0, bev); g.rotateX(-Math.PI / 2); return g;   // bottom at y = 0
  };
  const add = (g, m, x, y, z, to = lap) => { const o = new T.Mesh(g, m); o.position.set(x, y, z); o.castShadow = o.receiveShadow = true; to.add(o); return o; };
  add(slab(10, .3, 7, .5, .07), metal, 0, 0, 0);
  add(slab(8.9, .02, 3.42, .16, 0), dark, 0, .291, -1.42);
  // keys
  const rows = [[14, .36], [13, .5], [13, .5], [12, .5], [11, .5]], keys = [];
  let z = -3.05;
  rows.forEach(([n, h], i) => {
    const wide = i ? 1.55 : 1, u = (8.66 - .085 * (n - 1)) / (n - 2 + 2 * wide); let x = -4.33;
    for (let k = 0; k < n; k++) { const w = k === 0 || k === n - 1 ? u * wide : u; keys.push([x + w / 2, z + h / 2, w, h]); x += w + .085; }
    z += h + .085;
  });
  [[.66], [.66], [.66], [.86], [3.4], [.86], [.62], [.0]].reduce((x, [w]) => { if (w) keys.push([x + w / 2, z + .25, w, .5]); return x + w + .085; }, -4.33);
  const kx = keys[keys.length - 1][0] + .31 + .085, kw = (4.33 - kx) / 1;   // last key fills the row
  keys.push([kx + kw / 2, z + .25, kw, .5]);
  const km = new T.MeshPhysicalMaterial({ color: '#17333d', metalness: .15, roughness: .55, clearcoat: .35, clearcoatRoughness: .45 });
  const caps = {};
  keys.forEach(([x, zz, w, h]) => { const id = w.toFixed(3) + h; (caps[id] ||= { g: new RoundedBoxGeometry(w, .14, h, 4, .055), at: [] }).at.push([x, zz]); });
  Object.values(caps).forEach(({ g, at }) => {
    const m = new T.InstancedMesh(g, km, at.length), M = new T.Matrix4(); m.castShadow = m.receiveShadow = true;
    at.forEach(([x, zz], i) => m.setMatrixAt(i, M.makeTranslation(x, .355, zz))); lap.add(m);
  });
  // letters on the keys
  const lg = document.createElement('canvas'); lg.width = 1780; lg.height = 684; const lc = lg.getContext('2d');
  const names = ['esc', ...'············', '', '`', ...'1234567890-', 'delete', 'tab', ...'QWERTYUIOP[', ']', 'caps', ...'ASDFGHJKL;', 'return', 'shift', ...'ZXCVBNM,.', 'shift'];
  const legend = () => { lc.clearRect(0, 0, 1780, 684); lc.fillStyle = '#d3e6e9'; lc.textAlign = 'center'; lc.textBaseline = 'middle'; keys.forEach(([x, zz], i) => { const n = names[i]; if (!n || n === '·') return; lc.font = `500 ${n.length > 1 ? 24 : 38}px Familjen, system-ui, sans-serif`; lc.fillText(n, (x + 4.45) * 200, (zz + 1.42 + 1.71) * 200); }); lgT.needsUpdate = true; };
  const lgT = new T.CanvasTexture(lg); lgT.colorSpace = T.SRGBColorSpace; lgT.anisotropy = 8;
  const lm = new T.Mesh(new T.PlaneGeometry(8.9, 3.42), new T.MeshBasicMaterial({ map: lgT, transparent: true, opacity: .8, depthWrite: false })); lm.rotation.x = -Math.PI / 2; lm.position.set(0, .428, -1.42); lap.add(lm);
  // trackpad
  const PW = 4.3, PD = 2.72, PZ = 1.92;
  const rim = new T.MeshBasicMaterial({ color: '#02090c', toneMapped: false }), rimDark = new T.Color('#02090c'), rimHot = new T.Color('#ff7a48');
  add(slab(PW + .13, .02, PD + .13, .26, 0), rim, 0, .288, PZ);
  const padMat = new T.MeshPhysicalMaterial({ color: '#b9c9cc', metalness: .55, roughness: .34, clearcoat: .6, clearcoatRoughness: .25 });
  const pad = add(slab(PW, .05, PD, .2, .012), padMat, 0, .272, PZ); pad.castShadow = false;
  const ink = document.createElement('canvas'); ink.width = 1024; ink.height = 648; const ic = ink.getContext('2d');
  const inkT = new T.CanvasTexture(ink); inkT.colorSpace = T.SRGBColorSpace; inkT.anisotropy = 8;
  const inkM = new T.Mesh(new T.PlaneGeometry(PW, PD), new T.MeshBasicMaterial({ map: inkT, transparent: true, toneMapped: false, depthWrite: false }));
  inkM.rotation.x = -Math.PI / 2; inkM.position.set(0, .327, PZ); lap.add(inkM);
  const ball = add(new T.SphereGeometry(.17, 40, 28), new T.MeshPhysicalMaterial({ color: CORAL, roughness: .22, clearcoat: 1, clearcoatRoughness: .08 }), 0, 0, 0); ball.visible = false;
  // lid
  const lid = new T.Group(); lid.position.set(0, .26, -3.42); lid.rotation.x = -.27; lap.add(lid);
  const back = add(slab(10, .17, 6.5, .45, .05), metal, 0, 3.25, -.17, lid); back.rotation.x = Math.PI / 2;
  const glass = add(slab(9.84, .012, 6.34, .4, 0), new T.MeshPhysicalMaterial({ color: '#02090c', roughness: .16, metalness: 0, clearcoat: 1, clearcoatRoughness: .05 }), 0, 3.25, 0, lid); glass.rotation.x = Math.PI / 2; glass.castShadow = false;
  const scr = document.createElement('canvas'); scr.width = 1520; scr.height = 950; const c = scr.getContext('2d');
  const scrT = new T.CanvasTexture(scr); scrT.colorSpace = T.SRGBColorSpace; scrT.anisotropy = r.capabilities.getMaxAnisotropy();
  const sm = new T.Mesh(new T.PlaneGeometry(9.44, 5.9), new T.MeshBasicMaterial({ map: scrT, toneMapped: false })); sm.position.set(0, 3.27, .016); lid.add(sm);
  const bar = add(new T.CylinderGeometry(.11, .11, 7.6, 20), dark, 0, .27, -3.45); bar.rotation.z = Math.PI / 2;
  // the light the screen throws on the keys, and a soft shadow on the desk
  const glow = new T.PointLight('#8fe0ea', 5, 9, 1.8); glow.position.set(0, 3.1, -2.6); lap.add(glow);
  const sh = document.createElement('canvas'); sh.width = sh.height = 256; const sc = sh.getContext('2d');
  sc.filter = 'blur(22px)'; sc.fillStyle = '#000'; sc.fillRect(52, 66, 152, 124);
  const shadow = new T.Mesh(new T.PlaneGeometry(17, 14), new T.MeshBasicMaterial({ map: new T.CanvasTexture(sh), transparent: true, opacity: .75, depthWrite: false }));
  shadow.rotation.x = -Math.PI / 2; shadow.position.y = -.03; lap.add(shadow);

  // ---- what the laptop's screen shows
  const songs = [['Harbour Lights', '#f2a65a', '#c8442c'], ['Paper Boats', '#7fd1c4', '#17606b'], ['Slow Monsoon', '#b7a4e6', '#4a3a86'], ['Rooftop Radio', '#f5d06b', '#b5652a']];
  const s = { vol: 45, bri: 100, playing: false, song: 0, prog: .32, hud: '', hudAt: -9, shot: -9, lock: -9, msg: '' };
  let now = 0, dirty = true;
  const wall = document.createElement('canvas'); wall.width = 1520; wall.height = 950; {
    const w = wall.getContext('2d'); let g = w.createLinearGradient(0, 0, 0, 950);
    g.addColorStop(0, '#0f5b6c'); g.addColorStop(.55, '#58a9ab'); g.addColorStop(.72, '#f1b58c'); w.fillStyle = g; w.fillRect(0, 0, 1520, 950);
    w.fillStyle = '#ffe3c2'; w.beginPath(); w.arc(1080, 560, 78, 0, 7); w.fill();
    [['#2f8088', 610, 70, .0042, 1], ['#1b616d', 690, 60, .006, 2.2], ['#0e4552', 770, 54, .0075, 4], ['#062b36', 850, 36, .01, .6]].forEach(([col, y, a, f, p]) => {
      w.fillStyle = col; w.beginPath(); w.moveTo(0, 950); for (let x = 0; x <= 1520; x += 8) w.lineTo(x, y + Math.sin(x * f + p) * a + Math.sin(x * f * 2.3 + p * 2) * a * .35); w.lineTo(1520, 950); w.fill(); });
  }
  const F = (n, b = 700) => c.font = `${b} ${n}px Familjen, system-ui, sans-serif`;
  const rr = (x, y, w, h, q) => { c.beginPath(); c.roundRect(x, y, w, h, q); };
  let painted = -9;
  function paint() {
    if (!dirty && now - s.hudAt > 2.1 && now - s.shot > 3.1 && now - s.lock > 3.1 && now - painted < (music.on ? .045 : .5)) return;
    painted = now; dirty = false;
    c.globalAlpha = 1; c.drawImage(wall, 0, 0);
    c.fillStyle = '#021a22aa'; c.fillRect(0, 0, 1520, 46); c.fillStyle = '#fff'; c.textAlign = 'left'; c.textBaseline = 'middle'; F(24); c.fillText('Trackpad Gestures', 28, 24); c.textAlign = 'right'; c.fillText('◉    9:41', 1492, 24);
    // player
    const [name, a, b] = songs[s.song], X = 390, Y = 250, W = 740, H = 300; let g;
    c.shadowColor = '#0218209a'; c.shadowBlur = 50; c.shadowOffsetY = 22; c.fillStyle = '#f3f6f5'; rr(X, Y, W, H, 34); c.fill(); c.shadowColor = 'transparent';
    g = c.createLinearGradient(X, Y, X + 230, Y + 230); g.addColorStop(0, a); g.addColorStop(1, b); c.fillStyle = g; rr(X + 34, Y + 34, 232, 232, 24); c.fill();
    c.strokeStyle = '#ffffff66'; c.lineWidth = 9; for (let i = 1; i < 5; i++) { c.beginPath(); c.arc(X + 150, Y + 300, 42 * i, Math.PI, 0); }
    c.save(); rr(X + 34, Y + 34, 232, 232, 24); c.clip(); for (let i = 1; i < 6; i++) { c.beginPath(); c.arc(X + 34 + 60 * (s.song + .5), Y + 266, 38 * i, 0, 7); c.stroke(); } c.restore();
    c.textAlign = 'left'; c.fillStyle = '#0a2731'; F(46); c.fillText(name, X + 304, Y + 78); c.fillStyle = '#55707a'; F(26, 500); c.fillText(s.playing ? 'Playing' : 'Paused', X + 304, Y + 124);
    if (music.on && music.ana) { music.ana.getByteFrequencyData(music.bars); c.fillStyle = CORAL; [1, 3, 5, 8, 12, 17].forEach((q, i) => { const h = 6 + music.bars[q] / 255 * 34; rr(X + 616 + i * 14, Y + 142 - h, 8, h, 4); c.fill(); }); }
    c.fillStyle = '#0a273122'; rr(X + 304, Y + 164, 392, 10, 5); c.fill(); c.fillStyle = CORAL; rr(X + 304, Y + 164, 392 * s.prog, 10, 5); c.fill();
    c.fillStyle = '#0a2731'; const m = X + 500, yy = Y + 230;
    if (s.playing) { rr(m - 17, yy - 21, 12, 42, 3); c.fill(); rr(m + 5, yy - 21, 12, 42, 3); c.fill(); } else { c.beginPath(); c.moveTo(m - 14, yy - 23); c.lineTo(m + 24, yy); c.lineTo(m - 14, yy + 23); c.fill(); }
    [-1, 1].forEach(d => { [0, 20].forEach(o => { c.beginPath(); c.moveTo(m + d * (84 + o), yy - 17); c.lineTo(m + d * (106 + o), yy); c.lineTo(m + d * (84 + o), yy + 17); c.fill(); }); });
    // volume and brightness
    const ha = clamp(1.9 - (now - s.hudAt), 0, .25) * 4;
    if (ha > 0 && s.hud) {
      c.globalAlpha = ha; c.fillStyle = '#03212bee'; rr(460, 690, 600, 128, 40); c.fill(); c.fillStyle = '#fff'; F(34); c.textAlign = 'left';
      if (s.hud === 'text') { c.textAlign = 'center'; F(42); c.fillText(s.msg, 760, 756); }
      else { const v = s.hud === 'vol' ? s.vol : s.bri; c.fillText(s.hud === 'vol' ? 'Volume' : 'Brightness', 500, 732); c.textAlign = 'right'; c.fillText(Math.round(v) + '%', 1020, 732); c.fillStyle = '#ffffff33'; rr(500, 770, 520, 16, 8); c.fill(); c.fillStyle = CORAL; rr(500, 770, Math.max(16, 5.2 * v), 16, 8); c.fill(); }
      c.globalAlpha = 1;
    }
    // screenshot: flash, then a small copy in the corner
    const st = now - s.shot;
    if (st < 3) {
      const k = ease(clamp(st / .55, 0, 1)), w = 1520 - (1520 - 300) * k, h = w * .625, x = (1520 - w - 36) * k, y = (950 - h - 36) * k;
      if (st > .08) { c.globalAlpha = clamp((3 - st) * 3, 0, 1); c.shadowColor = '#021820b0'; c.shadowBlur = 40; c.fillStyle = '#fff'; rr(x - 8, y - 8, w + 16, h + 16, 18); c.fill(); c.shadowColor = 'transparent'; c.save(); rr(x, y, w, h, 12); c.clip(); c.drawImage(wall, x, y, w, h); c.fillStyle = '#f3f6f5'; const q = w / 1520; rr(x + X * q, y + Y * q, W * q, H * q, 34 * q); c.fill(); g = c.createLinearGradient(x + X * q, 0, x + (X + 230) * q, 0); g.addColorStop(0, a); g.addColorStop(1, b); c.fillStyle = g; rr(x + (X + 34) * q, y + (Y + 34) * q, 232 * q, 232 * q, 24 * q); c.fill(); c.restore(); }
      c.globalAlpha = clamp(1 - st / .4, 0, 1); c.fillStyle = '#fff'; c.fillRect(0, 0, 1520, 950); c.globalAlpha = 1;
    }
    const lt = now - s.lock;
    if (lt < 3) { c.globalAlpha = Math.min(clamp(lt * 4, 0, 1), clamp((3 - lt) * 3, 0, 1)); c.fillStyle = '#031f29f2'; c.fillRect(0, 0, 1520, 950); c.fillStyle = '#fff'; c.textAlign = 'center'; F(190); c.fillText('9:41', 760, 380); c.lineWidth = 13; c.strokeStyle = '#fff'; c.beginPath(); c.arc(760, 590, 30, Math.PI, 0); c.stroke(); rr(712, 592, 96, 76, 16); c.fill(); F(36, 500); c.fillText('Locked', 760, 726); c.globalAlpha = 1; }
    if (s.bri < 100) { c.fillStyle = `rgba(0,8,12,${(1 - s.bri / 100) * .82})`; c.fillRect(0, 0, 1520, 950); }
    scrT.needsUpdate = true;
  }
  const show = (h, msg) => { s.hud = h; s.msg = msg || ''; s.hudAt = now; dirty = true; };

  function label() { if (sound) { sound.textContent = music.on ? 'Pause music' : 'Play music'; sound.setAttribute('aria-pressed', music.on); } dirty = true; }
  function play() { s.playing = true; music.level(s.vol); music.play(s.song).then(ok => { if (!ok) { s.playing = false; show('text', 'Music could not load'); } label(); }); label(); }
  function pause() { s.playing = false; music.stop(); label(); }
  if (sound) sound.addEventListener('click', () => { stopDemo(); quiet = now + 3; music.on ? pause() : play(); did('play'); });

  // ---- touches. u, v run 0..1 across the trackpad, v up. The demo and the visitor go through the same code.
  const AS = PW / PD; let pts = null, side = 0, fade = 0, lastV = 0;
  function drawInk(alpha) {
    ic.clearRect(0, 0, 1024, 648);
    if (pts && !side && pts.length > 1 && alpha > 0) {
      ic.globalAlpha = alpha; ic.lineCap = ic.lineJoin = 'round'; ic.lineWidth = 26; ic.strokeStyle = CORAL; ic.beginPath();
      pts.forEach(([u, v], i) => ic[i ? 'lineTo' : 'moveTo'](u * 1024, (1 - v) * 648)); ic.stroke(); ic.lineWidth = 7; ic.strokeStyle = '#ffc3a8'; ic.stroke(); ic.globalAlpha = 1;
    }
    if (side && alpha > 0) { const x = side > 0 ? 978 : 46, y = (1 - pts[pts.length - 1][1]) * 648; ic.globalAlpha = alpha; ic.lineCap = 'round'; ic.lineWidth = 16; ic.strokeStyle = '#0a273133'; ic.beginPath(); ic.moveTo(x, 70); ic.lineTo(x, 578); ic.stroke(); ic.strokeStyle = CORAL; ic.beginPath(); ic.moveTo(x, 578); ic.lineTo(x, clamp(y, 70, 578)); ic.stroke(); ic.globalAlpha = 1; }
    inkT.needsUpdate = true;
  }
  const place = (u, v) => ball.position.set((u - .5) * PW, .47, PZ + (.5 - v) * PD);
  function down(u, v) { pts = [[u, v]]; side = u > .9 ? 1 : u < .1 ? -1 : 0; lastV = v; fade = 0; ball.visible = true; place(u, v); drawInk(1); }
  function move(u, v) {
    if (!pts) return; pts.push([u, v]); place(u, v);
    if (side) { const k = side > 0 ? 'vol' : 'bri'; s[k] = clamp(s[k] + (v - lastV) * 110, side > 0 ? 0 : 15, 100); lastV = v; show(k); if (side > 0) music.level(s.vol); if (mine && Math.abs(v - pts[0][1]) > .18) did(side > 0 ? 'vol' : 'bri'); }
    drawInk(1);
  }
  function up() {
    if (!pts) return; ball.visible = false; fade = 1;
    const p = pts.map(([u, v]) => [u * AS, v]), n = p.length, a = p[0], z = p[n - 1]; let len = 0, area = 0, x0 = 9, x1 = -9, y0 = 9, y1 = -9, low = 0;
    p.forEach((q, i) => { const w = p[(i + 1) % n]; if (i) len += Math.hypot(q[0] - p[i - 1][0], q[1] - p[i - 1][1]); area += q[0] * w[1] - w[0] * q[1]; x0 = Math.min(x0, q[0]); x1 = Math.max(x1, q[0]); y0 = Math.min(y0, q[1]); y1 = Math.max(y1, q[1]); if (q[1] < p[low][1]) low = i; });
    const w = x1 - x0, h = y1 - y0, fill = Math.abs(area) / 2 / (w * h || 1);
    if (len < .05) {
      const k = Math.min(2, Math.floor(pts[0][0] * 3)); if (side) { side = 0; }
      if (k !== 1) { s.song = (s.song + (k ? 1 : 3)) % 4; s.prog = 0; }
      if (mine) { const go = k !== 1 || !music.on; go ? play() : pause(); did(k === 1 ? 'play' : 'skip'); }
      else s.playing = k === 1 ? !s.playing : true;
      show('text', k === 1 ? (s.playing ? 'Play' : 'Pause') : k ? 'Next song' : 'Previous song'); return;
    }
    if (side) return;
    if (Math.min(w, h) > .16 && Math.hypot(a[0] - z[0], a[1] - z[1]) < Math.max(w, h) * .45 && fill > .58 && fill < .95) { s.hudAt = -9; s.shot = now; if (mine) did('shot'); }
    else if (h > .2 && w > .2 && low > n * .25 && low < n * .75 && a[1] - y0 > h * .6 && z[1] - y0 > h * .6) { s.hudAt = -9; s.lock = now; if (mine) did('lock'); }
    else show('text', Math.max(w, h) < .3 ? 'Draw it bigger' : 'Your own shape');
    dirty = true;
  }

  // ---- the demo for each part of the page: [seconds, function of 0..1]
  const drag = f => [t => { t === 0 ? down(...f(0)) : move(...f(t)); }, up];
  const line = (u0, v0, u1, v1) => t => [u0 + (u1 - u0) * ease(t), v0 + (v1 - v0) * ease(t)];
  const circle = t => [.5 + .3 / AS * Math.cos(1.57 - t * 6.4), .5 + .3 * Math.sin(1.57 - t * 6.4)];
  const vee = t => t < .5 ? line(.35, .8, .5, .22)(t * 2) : line(.5, .22, .65, .8)(t * 2 - 1);
  const tap = u => [.16, ...drag(() => [u, .5])];
  const G = { volUp: [1.2, ...drag(line(.955, .2, .955, .82))], volDn: [1, ...drag(line(.955, .7, .955, .35))], briDn: [1.1, ...drag(line(.045, .85, .045, .3))], briUp: [1.1, ...drag(line(.045, .3, .045, .9))], prev: tap(.18), play: tap(.5), next: tap(.82), circle: [1.5, ...drag(circle)], vee: [1.2, ...drag(vee)] };
  // each part asks for one thing at a time: [gesture shown, what counts as done, words, words when done]
  const tasks = [
    [['circle', 'shot', 'Your turn: trace the circle', 'That took a screenshot!'], ['play', 'play', 'Now tap the middle for music', 'That is play and pause'], ['volUp', 'vol', 'Slide up this edge for volume', 'That is the volume'], ['next', 'skip', 'Tap the right side to skip', 'Next song!']],
    [['volUp', 'vol', 'Your turn: slide up this edge', 'Louder!'], ['briDn', 'bri', 'Now slide down the left edge', 'That dims the screen']],
    [['play', 'play', 'Your turn: tap the middle', 'That is play and pause'], ['next', 'skip', 'Now tap the right side', 'Next song!']],
    [['circle', 'shot', 'Your turn: trace the circle', 'That took a screenshot!']],
    [['vee', 'lock', 'Your turn: trace the V', 'Locked!']]];
  let part = -1, step = 0, act = null, actAt = 0, waitTo = 1, turnTo = 0, mine = false, quiet = 0, cheer = 0, said = '';
  const task = () => tasks[part][step % tasks[part].length];
  const words = w => { if (w !== said) { said = w; tip.firstElementChild.textContent = w; } };
  function did(what) {
    if (part < 0 || cheer > now) return;
    const t = task(); if (t[1] !== what) return;
    cheer = now + 2.2; words(t[3]); tip.classList.add('yes'); step++; waitTo = cheer + 7; turnTo = 1e9;
  }
  function demo() {
    if (cheer && now > cheer) { cheer = 0; tip.classList.remove('yes'); }
    if (!cheer) words(task()[2]);
    if (mine || calm || cheer || now < quiet) return;
    if (!act) {
      if (now < waitTo) return; const g = task()[0];
      if (music.on && g !== 'circle' && g !== 'vee') { waitTo = now + 2; return; }     // never touch the visitor's music
      act = [g]; actAt = now; G[g][1](0); return;
    }
    const [sec, move1, end] = G[act[0]], t = (now - actAt) / sec;
    if (t < 1) move1(Math.max(t, .001)); else { end(); act = null; waitTo = now + 8; }
  }
  // the dashed guide on the trackpad
  let guided = false;
  function guide() {
    const show1 = part >= 0 && !pts && !act && !mine && !cheer && now - s.shot > 1.2;
    if (!show1) { if (guided) { guided = false; drawInk(0); } return 0; }
    guided = true; const g = task()[0], X = u => u * 1024, Y = v => (1 - v) * 648, beat = calm ? .6 : .5 + .5 * Math.sin(now * 3.4);
    ic.clearRect(0, 0, 1024, 648); ic.lineCap = ic.lineJoin = 'round'; ic.strokeStyle = CORAL; ic.fillStyle = CORAL; let f0;
    const ring = (x, y) => { ic.globalAlpha = 1; ic.beginPath(); ic.arc(x, y, 20, 0, 7); ic.fill(); ic.globalAlpha = .75 * (1 - beat); ic.lineWidth = 8; ic.beginPath(); ic.arc(x, y, 26 + beat * 34, 0, 7); ic.stroke(); };
    if (g === 'play' || g === 'next') { ring(X(g === 'play' ? .5 : .82), Y(.5)); ic.globalAlpha = .16; ic.fillRect(g === 'play' ? 341 : 683, 0, 341, 648); }
    else {
      const edge = g === 'volUp' || g === 'briDn'; f0 = g === 'circle' ? circle : g === 'vee' ? vee : g === 'volUp' ? line(.945, .2, .945, .8) : line(.055, .8, .055, .2);
      if (edge) { ic.globalAlpha = .14 + .1 * beat; ic.fillRect(g === 'volUp' ? 910 : 0, 0, 114, 648); }
      ic.globalAlpha = .9; ic.lineWidth = 13; ic.setLineDash([1, 30]); ic.lineDashOffset = calm ? 0 : -now * 60; ic.beginPath(); for (let i = 0; i <= 60; i++) { const [u, v] = f0(i / 60); ic[i ? 'lineTo' : 'moveTo'](X(u), Y(v)); } ic.stroke(); ic.setLineDash([]);
      if (edge) { const [u, v] = f0(1), d = g === 'volUp' ? -1 : 1; ic.beginPath(); ic.moveTo(X(u) - 24, Y(v) - d * 4); ic.lineTo(X(u), Y(v) + d * 24); ic.lineTo(X(u) + 24, Y(v) - d * 4); ic.stroke(); }
      const [u, v] = f0(0); ring(X(u), Y(v));
    }
    ic.globalAlpha = 1; inkT.needsUpdate = true; return .45 + .55 * beat;
  }
  function stopDemo() { if (act) { pts = null; ball.visible = false; act = null; drawInk(0); } }

  // ---- visitor's own touches
  const ray = new T.Raycaster(), P = new T.Vector2(), par = new T.Vector2();
  function hit(e, loose) {
    const b = canvas.getBoundingClientRect(); P.set((e.clientX - b.left) / b.width * 2 - 1, 1 - (e.clientY - b.top) / b.height * 2); ray.setFromCamera(P, cam);
    if (!loose) { const h = ray.intersectObject(inkM)[0]; return h && [h.uv.x, h.uv.y]; }
    const pl = new T.Plane().setFromNormalAndCoplanarPoint(new T.Vector3(0, 1, 0).transformDirection(inkM.parent.matrixWorld), inkM.getWorldPosition(new T.Vector3())), q = ray.ray.intersectPlane(pl, new T.Vector3());
    if (!q) return null; inkM.worldToLocal(q); return [clamp(q.x / PW + .5, 0, 1), clamp(q.y / PD + .5, 0, 1)];
  }
  canvas.addEventListener('touchstart', e => { if (hit(e.touches[0])) e.preventDefault(); }, { passive: false });
  canvas.addEventListener('pointerdown', e => { const h = hit(e); if (!h || e.button) return; stopDemo(); mine = true; try { canvas.setPointerCapture(e.pointerId); } catch { } down(...h); });
  addEventListener('pointermove', e => {
    if (mine) { const h = hit(e, true); if (h) move(...h); return; }
    if (e.pointerType === 'mouse') { par.set(e.clientX / innerWidth - .5, e.clientY / innerHeight - .5); if (e.target === canvas) canvas.style.cursor = hit(e) ? 'crosshair' : ''; }
  });
  const finish = () => { if (!mine) return; up(); mine = false; quiet = now + 4; };
  addEventListener('pointerup', finish); addEventListener('pointercancel', finish);

  // ---- camera: one view per part of the page
  const views = [[[4.6, 7.4, 15], [0, 1.75, -.3]], [[4.6, 8.6, 14.6], [0, 1.95, -.1]], [[-3.6, 9, 14.6], [0, 1.95, -.1]], [[1.2, 11.4, 13.6], [0, 1.75, 0]], [[-5.6, 7, 14], [0, 1.75, -.2]]].map(v => v.map(a => new T.Vector3(...a)));
  let W = 0, H = 0, at = 0; const look = new T.Vector3(), pos = new T.Vector3(), sp = new T.Vector2();
  function size() {
    W = canvas.clientWidth; H = canvas.clientHeight; r.setPixelRatio(Math.min(devicePixelRatio || 1, 2)); r.setSize(W, H, false); cam.aspect = W / H;
    const wide = W > 860; cam.fov = wide ? clamp(35 * 1.7 / cam.aspect, 33, 52) : clamp(34 / cam.aspect, 40, 76);
    wide ? cam.setViewOffset(W, H, -W * .2, 0, W, H) : cam.setViewOffset(W, H, 0, H * .2, W, H); cam.updateProjectionMatrix();
  }
  addEventListener('resize', size); size();
  let seen = true; new IntersectionObserver(e => { seen = e[0].isIntersecting; if (!seen && music.on) pause(); }).observe(stage);
  const scrollPart = () => clamp(-stage.getBoundingClientRect().top / H, 0, 4);
  at = scrollPart();
  let prev = 0; const spot = new T.Vector3();
  document.addEventListener('visibilitychange', () => { if (document.hidden && music.on) pause(); });
  function frame(ms) {
    requestAnimationFrame(frame); const dt = Math.min(.05, (ms - prev) / 1000 || .016); prev = ms; if (!seen || document.hidden) return; now += dt;
    const want = scrollPart(); at += (want - at) * (calm ? 1 : 1 - Math.exp(-dt * 7));
    const near = Math.round(want); if (near !== part) { part = near; step = 0; cheer = 0; tip.classList.remove('yes'); stopDemo(); waitTo = now + .9; s.bri = 100; s.hudAt = -9; dirty = true; }
    const i = Math.min(3, Math.floor(at)), k = ease(at - i);
    pos.lerpVectors(views[i][0], views[i + 1][0], k); look.lerpVectors(views[i][1], views[i + 1][1], k); cam.position.copy(pos); cam.lookAt(look);
    if (!calm) { sp.lerp(par, 1 - Math.exp(-dt * 5)); lap.rotation.y = sp.x * .16; lap.rotation.x = sp.y * .05; }
    demo();
    if (fade > 0 && !mine && !act) { fade -= dt * 1.4; drawInk(clamp(fade * 1.6, 0, 1)); if (fade <= 0) pts = null; }
    if (music.on && music.src) s.prog = music.time() / LOOPS[music.song]; else if (s.playing && !music.on && !calm) s.prog = (s.prog + dt * .02) % 1;
    const heat = guide(); rim.color.lerpColors(rimDark, rimHot, mine ? 1 : heat);
    spot.set(0, .33, PZ + PD / 2 + .12).applyMatrix4(lap.matrixWorld).project(cam);
    const half = tip.offsetWidth / 2, tx = clamp((spot.x + 1) / 2 * W, half + 12, W - half - 12); tip.style.transform = `translate(${tx - half}px,${(1 - spot.y) / 2 * H + 8}px)`;
    glow.intensity = 5 * s.bri / 100;
    paint(); r.render(scene, cam);
  }
  (document.fonts ? document.fonts.load('700 40px Familjen') : Promise.resolve()).finally(() => { legend(); requestAnimationFrame(frame); setTimeout(() => stage.classList.add('ready'), 60); });
}
try { start(); } catch (e) { stage.classList.add('flat'); console.warn('3D is not available here', e); }
