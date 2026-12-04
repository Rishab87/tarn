import React, {useLayoutEffect, useRef} from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import scene from '../../../website/scene.js';
import {FPS, clamp, prog, EASE} from './lib';

/** Tarn's own pixel tarn (website/scene.js, the picture the app and the site draw), over one day:
    a starry void before dawn, then dawn, day, dusk and night. One picture cell is four film pixels. */
export const CELL = 4;
export const GW = 480;
export const GH = 300;          // 30 rows more sky than the frame shows, for the last tilt up
export const SKY = 30;
export const HORIZON = 200;     // rows from the top of the frame (the picture itself has SKY more above)
export const PEAK = 108;

type Phase = 'void' | 'dawn' | 'day' | 'dusk' | 'night';
/** [from, to, a, b]: the sky turns from a into b between those seconds. */
export const TURNS: [number, number, Phase, Phase][] = [
  [3.5, 5.3, 'void', 'dawn'],
  [7.0, 8.4, 'dawn', 'day'],
  [21.6, 23.1, 'day', 'dusk'],
  [32.1, 33.6, 'dusk', 'night'],
];

const hash = (x: number, y: number) => {
  let h = (Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263)) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
};

/** Before dawn: nothing but a deep sky and a few stars that twinkle. */
const voidSky = (t: number) => {
  const buf = new Uint8ClampedArray(GW * GH * 4);
  for (let y = 0; y < GH; y++) {
    const k = y / GH;
    for (let x = 0; x < GW; x++) {
      const i = (y * GW + x) * 4;
      buf[i] = 7 + 7 * k; buf[i + 1] = 9 + 8 * k; buf[i + 2] = 26 + 16 * k; buf[i + 3] = 255;
      const h = hash(x, y);
      if (h > 0.9968) {
        const tw = 0.55 + 0.45 * Math.sin(t * (1.2 + 2 * hash(y, x)) + h * 400);
        const b = (h > 0.9992 ? 235 : 150) * tw;
        buf[i] = Math.max(buf[i], b * 0.92); buf[i + 1] = Math.max(buf[i + 1], b * 0.95); buf[i + 2] = Math.max(buf[i + 2], b);
      }
    }
  }
  return buf;
};

const picture = (phase: Phase, t: number) =>
  phase === 'void' ? voidSky(t) : scene.render({w: GW, h: GH, phase, dark: false, t, horizon: HORIZON + SKY, peakTop: PEAK + SKY, orb: (SKY + 40) / (HORIZON + SKY), calm: phase === 'night'});

export const skyAt = (t: number): {a: Phase; b: Phase; k: number} => {
  let a: Phase = 'void';
  for (const [t0, t1, from, to] of TURNS) {
    if (t < t0) return {a: from, b: from, k: 0};
    if (t < t1) return {a: from, b: to, k: EASE.inOut(clamp((t - t0) / (t1 - t0)))};
    a = to;
  }
  return {a, b: a, k: 0};
};

export const World: React.FC<{tiltFrom?: number; tiltTo?: number; tilt?: number}> = ({tiltFrom = 1e9, tiltTo = 1e9 + 1, tilt = 0}) => {
  const frame = useCurrentFrame();
  const ref = useRef<HTMLCanvasElement>(null);
  const t = frame / FPS;
  useLayoutEffect(() => {
    const ctx = ref.current!.getContext('2d')!;
    const {a, b, k} = skyAt(t);
    const pa = picture(a, t);
    let out = pa;
    if (k > 0.001) {
      const pb = picture(b, t);
      out = new Uint8ClampedArray(pa.length);
      for (let i = 0; i < pa.length; i++) out[i] = pa[i] + (pb[i] - pa[i]) * k;
    }
    ctx.putImageData(new ImageData(out, GW, GH), 0, 0);
  }, [t]);
  return (
    <AbsoluteFill style={{background: '#070a1c'}}>
      <canvas ref={ref} width={GW} height={GH}
        style={{width: GW * CELL, height: GH * CELL, imageRendering: 'pixelated', position: 'absolute', left: 0, top: 0,
                translate: `0px ${(-SKY * CELL + tilt * prog(frame, tiltFrom, tiltTo, EASE.inOut)).toFixed(2)}px`}} />
    </AbsoluteFill>
  );
};
