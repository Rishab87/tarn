/* motion.js: a small, deterministic motion engine for videos made in code.

   Every visible property is a pure function of time t (seconds). The film defines window.FILM and
   window.seek(t); seek can be called for any t, in any order, and must draw the same frame every
   time. So: no CSS transitions or animations, no timers, no Date or performance.now, no
   Math.random, and no state carried from one frame to the next. scripts/render.py calls seek for
   every (sub)frame and screenshots the page.

   <script src="motion.js"></script> puts everything on window.M. See ../reference/engine.md. */
(function () {
  'use strict';

  // ---------- numbers
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
  const lerp = (a, b, k) => a + (b - a) * k;
  /** 0 before a, 1 after b, straight in between. */
  const seg = (t, a, b) => clamp((t - a) / (b - a));
  /** t folded into [0, T): the time inside a looping film. */
  const wrap = (t, T) => ((t % T) + T) % T;

  // ---------- easings, for what isn't a spring (opacity, blur, draw-ons). Exact 0 and 1 at the ends.
  const ease = {
    linear: k => clamp(k),
    in: k => (k = clamp(k)) * k * k,
    out: k => 1 - Math.pow(1 - clamp(k), 3),
    inOut: k => ((k = clamp(k)) < 0.5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2),
    outQuint: k => 1 - Math.pow(1 - clamp(k), 5),
    outExpo: k => ((k = clamp(k)) >= 1 ? 1 : 1 - Math.pow(2, -10 * k)),
    inOutSine: k => -(Math.cos(Math.PI * clamp(k)) - 1) / 2,
  };

  // ---------- springs
  // A damped spring (unit mass) solved in closed form, so any t is computed directly.
  // {response, damping}: response = period in seconds of the undamped swing (Apple's "response",
  // roughly how long a move takes); damping = damping ratio (1 = no overshoot).
  // Overshoot by damping: 0.9 → 0.15%, 0.85 → 0.6%, 0.8 → 1.5%, 0.7 → 4.6%, 0.6 → 9.5%.
  const SPRING = {
    snap: { response: 0.3, damping: 0.86 },  // presses, toggles, small things
    ui: { response: 0.42, damping: 0.9 },    // a container changing size, radius or colour
    soft: { response: 0.55, damping: 1 },    // big panels, blocks of text
    lazy: { response: 0.5, damping: 0.95 },  // the trailing edge of a stretch, follow-through
    hand: { response: 0.5, damping: 1 },     // cursor travel
    camera: { response: 0.9, damping: 1 },   // camera moves
  };

  /** Offset from the target after d seconds, for a spring that starts x0 away from it moving at v0
      (units per second). */
  function springOffset(d, x0, v0, s) {
    const w0 = (2 * Math.PI) / s.response, z = s.damping;
    if (Math.abs(z - 1) < 1e-6) return Math.exp(-w0 * d) * (x0 + (v0 + w0 * x0) * d);
    if (z < 1) {
      const wd = w0 * Math.sqrt(1 - z * z);
      return Math.exp(-z * w0 * d) * (x0 * Math.cos(wd * d) + ((v0 + z * w0 * x0) / wd) * Math.sin(wd * d));
    }
    const r = w0 * Math.sqrt(z * z - 1), r1 = -z * w0 + r, r2 = -z * w0 - r;
    const a = (v0 - r2 * x0) / (r1 - r2);
    return a * Math.exp(r1 * d) + (x0 - a) * Math.exp(r2 * d);
  }
  /** 0 → 1 response of a spring let go at d = 0 (0 for d ≤ 0). */
  const spring = (d, s = SPRING.ui) => (d <= 0 ? 0 : 1 - springOffset(d, 1, 0, s));

  /** A value carried by a spring whose target changes over time.
      keys: [[t0, v0], [t1, v1], [t2, v2, spring?], ...] in time order. It rests at v0; from each
      later key on, its target is vi. Each change adds its own spring response, so a move that
      starts before the previous one settles stays smooth (position and speed carry over).
      Values can be numbers or arrays of numbers. Returns t => value. */
  function track(keys, s = SPRING.ui) {
    if (Array.isArray(keys[0][1])) {
      const parts = keys[0][1].map((_, j) => track(keys.map(([t, v, sp]) => [t, v[j], sp]), s));
      return t => parts.map(f => f(t));
    }
    const k = keys.map(([t, v, sp]) => [t, v, sp || s]);
    return t => {
      let v = k[0][1];
      for (let i = 1; i < k.length; i++) v += (k[i][1] - k[i - 1][1]) * spring(t - k[i][0], k[i][2]);
      return v;
    };
  }

  /** track() for a film that loops every T seconds; key times in [0, T) and the last key returns to
      v0. The tails of the previous loops are added in, so position and speed match at the seam. */
  function loopTrack(keys, T, s = SPRING.ui, loops = 3) {
    if (Array.isArray(keys[0][1])) {
      const parts = keys[0][1].map((_, j) => loopTrack(keys.map(([t, v, sp]) => [t, v[j], sp]), T, s, loops));
      return t => parts.map(f => f(t));
    }
    const first = keys[0][1];
    if (Math.abs(keys[keys.length - 1][1] - first) > 1e-9) console.error('loopTrack: the last key must return to the first value', keys);
    const f = track(keys, s);
    return t => {
      t = wrap(t, T);
      let v = first;
      for (let n = 0; n < loops; n++) v += f(t + n * T) - first;
      return v;
    };
  }

  /** A bar that moves between positions and stretches on the way: the edge in front rides `lead`,
      the edge behind rides `trail` (slower), so it reaches ahead and the back catches up.
      keys: [[t, left, right], ...]. T: loop length, if the film loops. Returns t => [left, right].
      For tab indicators, toggle knobs, selection highlights. */
  function edges(keys, lead = SPRING.snap, trail = SPRING.lazy, T = 0) {
    const L = keys.map((k, i) => [k[0], k[1], i ? (k[1] < keys[i - 1][1] ? lead : trail) : null]);
    const R = keys.map((k, i) => [k[0], k[2], i ? (k[2] > keys[i - 1][2] ? lead : trail) : null]);
    const l = T ? loopTrack(L, T) : track(L), r = T ? loopTrack(R, T) : track(R);
    return t => [l(t), r(t)];
  }

  /** Direct manipulation. While held (down ≤ t ≤ up) the value is held(t), usually computed from
      the cursor's position. After `up` it springs from wherever it was, at the speed it was moving,
      to `rest` (default: where it was let go). Before `down` it's before(t), or held(down). */
  function drag(t, { down, up, held, rest, before, spring: s = SPRING.snap }) {
    if (t < down) return before ? before(t) : held(down);
    if (t <= up) return held(t);
    const h = 1 / 480, x = held(up), v = (x - held(up - h)) / h;
    return (rest ?? x) + springOffset(t - up, x - (rest ?? x), v, s);
  }

  /** Past [lo, hi] the value follows more and more slowly (iOS overscroll), so a slider dragged past
      its end stretches instead of stopping dead. It never goes more than `dim` past the limit. */
  function rubber(x, lo, hi, dim, c = 0.55) {
    const f = d => (1 - 1 / ((d * c) / dim + 1)) * dim;
    return x > hi ? hi + f(x - hi) : x < lo ? lo - f(lo - x) : x;
  }

  // ---------- content inside a morphing container
  /** Opacity, blur, lift and scale for content that comes in at tIn and is gone by tOut. It waits
      `delay` after tIn so the container makes room first, and finishes leaving by tOut, so old and
      new content never overlap. Leave tOut out for content that stays. Returns {o, blur, y, s};
      pass it to apply(). */
  function show(t, tIn, tOut = Infinity, { delay = 0.06, enter = 0.24, exit = 0.12, blur = 6, lift = 6, scale = 0.97 } = {}) {
    const a = ease.out(seg(t, tIn + delay, tIn + delay + enter));
    const b = Number.isFinite(tOut) ? ease.in(seg(t, tOut - exit, tOut)) : 0;
    const k = a * (1 - b);
    return { o: k, blur: blur * (1 - k), y: lift * (1 - a) - lift * 0.5 * b, s: lerp(scale, 1, a) - (1 - scale) * b };
  }
  /** Writes show()'s result onto an element. `pre` goes in front of the transform (for example
      'translate(-50%, -50%)' for centred content). */
  function apply(el, st, pre = '') {
    el.style.opacity = st.o.toFixed(4);
    el.style.filter = st.blur > 0.05 ? `blur(${st.blur.toFixed(2)}px)` : 'none';
    el.style.transform = `${pre} translateY(${st.y.toFixed(2)}px) scale(${st.s.toFixed(4)})`;
    el.style.visibility = st.o < 0.002 ? 'hidden' : 'visible';
  }

  // ---------- cursor
  /** How far the button is pressed at t (0..1): down over the 50 ms before each click, back up from
      60 to 200 ms after it. T: loop length, so clicks near the seam work. */
  function press(t, clicks, T = 0) {
    let p = 0;
    for (const c of clicks) {
      for (const d of T ? [t - c, t - c + T, t - c - T] : [t - c]) {
        p = Math.max(p, Math.min(ease.in(seg(d, -0.05, 0)), 1 - ease.out(seg(d, 0.06, 0.2))));
      }
    }
    return p;
  }
  /** A held press, for drags: down over the 50 ms before `down`, held, then up 60 to 200 ms after `up`. */
  const hold = (t, down, up) => Math.min(ease.in(seg(t, down - 0.05, down)), 1 - ease.out(seg(t, up + 0.06, up + 0.2)));

  /** Hand-like moves with set arrival times: keys [[t, x, y], ...] means "be at (x, y) at t". Each
      move takes the last `maxDur` seconds before its key (or the whole gap if shorter) on a
      minimum-jerk curve (speed rises and falls like a reaching hand) with a slight bow, and rests
      otherwise. For long moves and drags, where a spring would flick. Returns t => [x, y]. */
  function glide(keys, { maxDur = 0.6, bow = 0.06 } = {}) {
    const mj = k => k * k * k * (10 - 15 * k + 6 * k * k);
    return t => {
      if (t <= keys[0][0]) return [keys[0][1], keys[0][2]];
      for (let i = 1; i < keys.length; i++) {
        const [t1, x1, y1] = keys[i], [t0, x0, y0] = keys[i - 1];
        if (t <= t1) {
          const u = seg(t, Math.max(t0, t1 - maxDur), t1), k = mj(u), arc = bow * Math.sin(Math.PI * u);
          return [lerp(x0, x1, k) - arc * (y1 - y0), lerp(y0, y1, k) + arc * (x1 - x0)];
        }
      }
      const last = keys[keys.length - 1];
      return [last[1], last[2]];
    };
  }

  /** Cursor path and presses. Default: keys [[t, x, y, spring?], ...], it sets off for (x, y) at t
      (leave ~0.45 s before a click), x and y on slightly different springs so paths curve.
      {glide: true}: keys are arrival times instead (see glide), better for long moves and drags.
      clicks: click times; holds: [[down, up], ...] for drags. T: loop length (for glide, end the
      keys at [T, x0, y0]). Returns t => {x, y, press}. */
  function cursorPath(keys, clicks = [], { sx = SPRING.hand, sy = { response: 0.58, damping: 1 }, T = 0, holds = [], glide: arrive = false, maxDur, bow } = {}) {
    let pos;
    if (arrive) {
      const g = glide(keys, { maxDur, bow });
      pos = t => g(T ? wrap(t, T) : t);
    } else {
      const X = keys.map(k => [k[0], k[1], k[3]]), Y = keys.map(k => [k[0], k[2], k[3]]);
      const x = T ? loopTrack(X, T, sx) : track(X, sx), y = T ? loopTrack(Y, T, sy) : track(Y, sy);
      pos = t => [x(t), y(t)];
    }
    return t => {
      const [x, y] = pos(t);
      return { x, y, press: Math.max(press(t, clicks, T), ...holds.map(([d, u]) => hold(T ? wrap(t, T) : t, d, u)), 0) };
    };
  }
  /** A macOS-style arrow, tip at (0, 0), 30 px tall. Put it in a screen-space layer above the camera,
      scaled to about frame height / 560 (2.6 at 1440, 1.9 at 1080). */
  const cursorSVG = `<svg viewBox="-2 -2 22 30" width="22" height="30" style="overflow:visible">
    <defs><filter id="cursor-shadow" x="-50%" y="-50%" width="200%" height="200%"><feDropShadow dx="0" dy="1.2" stdDeviation="1.1" flood-opacity="0.35"/></filter></defs>
    <path d="M0 0 L0 22.2 L5.3 17.1 L8.9 25.6 L12.6 24.1 L9.1 15.8 L16.2 15.8 Z" fill="#111" stroke="#fff" stroke-width="1.7" stroke-linejoin="round" filter="url(#cursor-shadow)"/></svg>`;

  // ---------- camera
  /** Camera keys [[t, zoom, x, y], ...]: from t it heads for `zoom`, with scene point (x, y) at the
      centre of the frame. Zoom springs in log space, so zooming in and out feel alike. T: loop
      length. Returns t => {z, x, y}. */
  function camera(keys, s = SPRING.camera, T = 0) {
    const K = keys.map(([t, z, x, y, sp]) => [t, [Math.log(z), x, y], sp]);
    const f = T ? loopTrack(K, T, s) : track(K, s);
    return t => { const [lz, x, y] = f(t); return { z: Math.exp(lz), x, y }; };
  }
  /** The transform for the scene container (give it transform-origin: 0 0). */
  const cameraCSS = (c, W, H) => `translate(${W / 2}px, ${H / 2}px) scale(${c.z.toFixed(5)}) translate(${(-c.x).toFixed(3)}px, ${(-c.y).toFixed(3)}px)`;
  /** Where scene point (x, y) lands on screen under camera c. */
  const toScreen = (c, W, H, x, y) => [W / 2 + (x - c.x) * c.z, H / 2 + (y - c.y) * c.z];

  // ---------- music
  /** Beat grid (BPM and first beat from `audio.py analyze`). g.b(n): time of beat n (2.5 = the "and"
      of beat 2); g.bar(n): time of bar n; g.at(t): beat number at t. */
  function grid(bpm, offset = 0, perBar = 4) {
    const beat = 60 / bpm;
    return { bpm, beat, offset, b: n => offset + n * beat, bar: n => offset + n * perBar * beat, at: t => (t - offset) / beat };
  }

  // ---------- text and randomness
  /** Seeded random numbers (mulberry32): the same seed gives the same sequence, every frame. */
  function rng(seed = 1) {
    let a = seed >>> 0;
    return () => {
      a = (a + 0x6d2b79f5) >>> 0;
      let t = a;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  /** Typing at about cps characters a second with a little human unevenness. Returns
      {text: t => what's typed by t, keys: [time of each keystroke], end}. Put keys in CUES. */
  function typing(str, t0, { cps = 24, seed = 7 } = {}) {
    const r = rng(seed), keys = [];
    let t = t0;
    for (let i = 0; i < str.length; i++) { keys.push(t); t += (1 / cps) * (0.65 + 0.7 * r()); }
    return { keys, end: t, text: tt => str.slice(0, keys.filter(k => k <= tt).length) };
  }

  // ---------- colour, mixed in OKLab so midpoints don't go muddy or grey
  const toLin = c => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
  const toSrgb = c => (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055);
  /** '#rrggbb' → [L, a, b] */
  function oklab(hex) {
    const n = parseInt(hex.slice(1), 16);
    const r = toLin(((n >> 16) & 255) / 255), g = toLin(((n >> 8) & 255) / 255), b = toLin((n & 255) / 255);
    const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
  }
  /** [L, a, b] → 'rgb(r g b)' */
  function rgb([L, A, B]) {
    const l = (L + 0.3963377774 * A + 0.2158037573 * B) ** 3;
    const m = (L - 0.1055613458 * A - 0.0638541728 * B) ** 3;
    const s = (L - 0.0894841775 * A - 1.291485548 * B) ** 3;
    const c = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s];
    return 'rgb(' + c.map(v => Math.round(clamp(toSrgb(clamp(v))) * 255)).join(' ') + ')';
  }
  /** Colour between hex a and b (k from 0 to 1). */
  const mix = (a, b, k) => { const p = oklab(a), q = oklab(b); return rgb(p.map((v, i) => lerp(v, q[i], k))); };
  /** track() for colours: keys [[t, '#rrggbb'], ...]. T: loop length. Returns t => 'rgb(…)'. */
  function colorTrack(keys, s = SPRING.ui, T = 0) {
    const K = keys.map(([t, c, sp]) => [t, oklab(c), sp]);
    const f = T ? loopTrack(K, T, s) : track(K, s);
    return t => rgb(f(t));
  }

  // ---------- DOM
  const $ = sel => document.querySelector(sel);
  /** Sets several styles. Write every property you animate on every frame, not only when it
      changes: a frame must never depend on the one drawn before it. */
  const css = (el, st) => { for (const k in st) el.style[k] = st[k]; };
  /** Sets text only when it differs (cheap to call every frame). */
  const text = (el, s) => { if (el.textContent !== s) el.textContent = s; };

  // ---------- start + preview
  /** Call once, after defining window.FILM ({width, height, fps, duration, loop?, bpm?, offset?,
      audio?, cuts?}) and window.seek. Waits for fonts and images, draws t = 0, then sets
      window.ready (the renderer waits for it). Opened in a browser without ?render, it adds
      preview controls: space plays, ←/→ steps a frame (shift: a beat), click the bar to jump,
      L toggles looping, ?t=1.5 opens at 1.5 s. Preview is the only place a clock is used. */
  function start() {
    const F = window.FILM, stage = $('#stage');
    css(stage, { width: F.width + 'px', height: F.height + 'px' });
    const rendering = new URLSearchParams(location.search).has('render');
    const images = [...document.images].map(i => i.decode().catch(() => {}));
    Promise.all([document.fonts.ready, ...images]).then(() => {
      window.seek(0);
      window.ready = true;
      if (!rendering) preview(F, stage);
    });
  }

  function preview(F, stage) {
    const style = document.createElement('style');
    style.textContent = `html,body{margin:0;background:#161616;height:100%;overflow:hidden}
      #stage{position:absolute;left:50%;top:calc(50% - 22px)}
      #hud{position:fixed;left:0;right:0;bottom:0;height:44px;display:flex;align-items:center;gap:14px;padding:0 16px;
        font:12px/1 ui-monospace,Menlo,monospace;color:#bbb;background:#1f1f1f;user-select:none}
      #hud-bar{flex:1;height:6px;background:#3a3a3a;cursor:pointer;position:relative}
      #hud-fill{position:absolute;left:0;top:0;bottom:0;background:#e8e8e8}`;
    document.head.appendChild(style);
    const hud = document.createElement('div');
    hud.id = 'hud';
    hud.innerHTML = '<div id="hud-bar"><div id="hud-fill"></div></div><div id="hud-time"></div>';
    document.body.appendChild(hud);
    const fit = () => {
      const k = Math.min(innerWidth / F.width, (innerHeight - 44) / F.height);
      stage.style.transform = `translate(-50%, -50%) scale(${k})`;
    };
    fit();
    addEventListener('resize', fit);
    const audio = F.audio ? new Audio(F.audio) : null;
    const g = F.bpm ? grid(F.bpm, F.offset || 0) : null;
    let t = +(new URLSearchParams(location.search).get('t') || 0), playing = false, wall0 = 0, film0 = 0, looping = F.loop !== false;
    const draw = () => {
      window.seek(t);
      $('#hud-fill').style.width = (100 * t) / F.duration + '%';
      $('#hud-time').textContent = `${t.toFixed(3)} s  f ${Math.round(t * F.fps)}${g ? `  beat ${g.at(t).toFixed(2)}` : ''}${looping ? '  loop' : ''}${playing ? '' : '  · space to play'}`;
    };
    const tick = now => {
      if (!playing) return;
      t = film0 + (now - wall0) / 1000;
      if (t >= F.duration) {
        if (looping) { t = 0; film0 = 0; wall0 = now; if (audio) audio.currentTime = 0; }
        else { t = F.duration; playing = false; if (audio) audio.pause(); }
      }
      draw();
      requestAnimationFrame(tick);
    };
    const play = on => {
      playing = on;
      if (on) {
        if (t >= F.duration) t = 0;
        film0 = t;
        wall0 = performance.now();
        if (audio) { audio.currentTime = t; audio.play().catch(() => {}); }
        requestAnimationFrame(tick);
      } else if (audio) audio.pause();
      draw();
    };
    addEventListener('keydown', e => {
      const step = e.shiftKey && g ? g.beat : 1 / F.fps;
      if (e.code === 'Space') { e.preventDefault(); play(!playing); }
      else if (e.key === 'ArrowRight') { play(false); t = Math.min(F.duration, t + step); draw(); }
      else if (e.key === 'ArrowLeft') { play(false); t = Math.max(0, t - step); draw(); }
      else if (e.key === 'l' || e.key === 'L') { looping = !looping; draw(); }
      else if (e.key === 'Home') { play(false); t = 0; draw(); }
    });
    $('#hud-bar').addEventListener('click', e => {
      const r = e.currentTarget.getBoundingClientRect();
      t = F.duration * clamp((e.clientX - r.left) / r.width);
      if (playing) play(true); else draw();
    });
    draw();
  }

  window.M = {
    clamp, lerp, seg, wrap, ease, SPRING, spring, springOffset, track, loopTrack, edges, drag, rubber,
    show, apply, press, hold, glide, cursorPath, cursorSVG, camera, cameraCSS, toScreen, grid, rng, typing,
    oklab, rgb, mix, colorTrack, $, css, text, start,
  };
})();
