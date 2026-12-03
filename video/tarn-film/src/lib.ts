import {Easing, interpolate} from 'remotion';

/** The film runs at 60 frames a second; every time in the source is in seconds. */
export const FPS = 60;
export const W = 1920;
export const H = 1080;
export const f = (t: number) => t * FPS;

export const EASE = {
  out: Easing.bezier(0.16, 1, 0.3, 1),
  soft: Easing.bezier(0.33, 1, 0.68, 1),
  inOut: Easing.bezier(0.65, 0, 0.35, 1),
  in: Easing.bezier(0.55, 0, 0.9, 0.3),
};

/** 0 before t0, 1 after t1, eased in between. */
export const prog = (frame: number, t0: number, t1: number, easing: (k: number) => number = EASE.out) =>
  interpolate(frame, [f(t0), f(t1)], [0, 1], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp', easing});

export const mix = (a: number, b: number, k: number) => a + (b - a) * k;
export const clamp = (x: number, a = 0, b = 1) => Math.min(b, Math.max(a, x));

/** Content that arrives softly at tIn and is gone by tOut: opacity, a little blur and lift. */
export const show = (frame: number, tIn: number, tOut = Infinity, o: {enter?: number; exit?: number; lift?: number; blur?: number} = {}) => {
  const {enter = 0.55, exit = 0.4, lift = 22, blur = 10} = o;
  const a = prog(frame, tIn, tIn + enter);
  const b = Number.isFinite(tOut) ? prog(frame, tOut - exit, tOut, EASE.inOut) : 0;
  const k = a * (1 - b);
  return {opacity: k, filter: k > 0.995 ? 'none' : `blur(${(blur * (1 - k)).toFixed(2)}px)`, translate: `0px ${(lift * (1 - a) - lift * 0.4 * b).toFixed(2)}px`};
};

export const hex = (h: string) => { const n = parseInt(h.slice(1), 16); return [(n >> 16) & 255, (n >> 8) & 255, n & 255]; };
export const mixHex = (a: string, b: string, k: number) => { const p = hex(a), q = hex(b); return `rgb(${p.map((v, i) => Math.round(mix(v, q[i], k))).join(' ')})`; };

export const SERIF = '"Iowan Old Style", Palatino, Georgia, serif';
export const UI = '-apple-system, "SF Pro Text", "Helvetica Neue", system-ui, sans-serif';
export const PIXEL = '"Geist Pixel", ui-monospace, monospace';

/** Where the music's bars fall (the track's first downbeat and bar length, from the analysis). */
export const bar = (n: number) => 1.058 + n * 2.0928;

/** A value that rests at v0 and makes each move [from, to, value] in turn, eased. */
export const track = (frame: number, v0: number, moves: [number, number, number][], easing: (k: number) => number = EASE.inOut) => {
  let v = v0;
  for (const [t0, t1, to] of moves) v += (to - v) * prog(frame, t0, t1, easing);
  return v;
};
