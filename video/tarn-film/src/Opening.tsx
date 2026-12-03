import React, {useMemo} from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {EASE, SERIF, FPS, W, mix, mixHex, prog, show} from './lib';
import {CELL, HORIZON} from './World';

/** 0 to 7.3 s. The line sits in a chat box; the words leave it; the empty box opens out into the
    horizon and its lid rises into the two peaks, and dawn comes up behind them. */

type P = [number, number];
const resample = (pts: P[], n: number): P[] => {
  const d = [0];
  for (let i = 1; i < pts.length; i++) d.push(d[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  const total = d[d.length - 1], out: P[] = [];
  let j = 1;
  for (let i = 0; i < n; i++) {
    const s = (total * i) / (n - 1);
    while (j < pts.length - 1 && d[j] < s) j++;
    const k = d[j] === d[j - 1] ? 0 : (s - d[j - 1]) / (d[j] - d[j - 1]);
    out.push([mix(pts[j - 1][0], pts[j][0], k), mix(pts[j - 1][1], pts[j][1], k)]);
  }
  return out;
};
const arc = (cx: number, cy: number, r: number, a0: number, a1: number): P[] =>
  Array.from({length: 9}, (_, i) => { const a = mix(a0, a1, i / 8); return [cx + r * Math.cos(a), cy + r * Math.sin(a)] as P; });

const N1 = 30, N2 = 110;
/** The box's outline, starting at the middle of its bottom edge and going round by the left. */
const boxOutline = (cx: number, cy: number, w: number, h: number, r: number): P[] => {
  const x0 = cx - w / 2, x1 = cx + w / 2, y0 = cy - h / 2, y1 = cy + h / 2, q = Math.PI / 2;
  const left = resample([[cx, y1], [x0 + r, y1]], N1);
  const over = resample([...arc(x0 + r, y1 - r, r, q, 2 * q), ...arc(x0 + r, y0 + r, r, 2 * q, 3 * q), ...arc(x1 - r, y0 + r, r, 3 * q, 4 * q), ...arc(x1 - r, y1 - r, r, 0, q)], N2);
  const right = resample([[x1 - r, y1], [cx, y1]], N1);
  return [...left, ...over, ...right];
};
/** The land: the waterline, and over it the two peaks of Tarn's mark, where the picture draws them. */
const Y = HORIZON * CELL;
const LAND: P[] = [
  ...resample([[W / 2, Y], [-80, Y]], N1),
  ...resample([[-80, Y], [536, Y], [784, 434], [956, 688], [1082, 468], [1372, Y], [W + 80, Y]], N2),
  ...resample([[W + 80, Y], [W / 2, Y]], N1),
];

/** line1 sits in the chat box and then leaves it; line2 arrives under it. `italic`: which words of line2 lean. */
export const Opening: React.FC<{line1: string[]; line2: string[]; italic: number[]}> = ({line1: LINE1, line2: LINE2, italic}) => {
  const frame = useCurrentFrame();
  const t = frame / FPS;
  const width1 = useMemo(() => {
    const c = document.createElement('canvas').getContext('2d')!;
    c.font = `100px ${SERIF}`;
    return c.measureText(LINE1.join(' ')).width;
  }, [LINE1]);

  // The box: first a chat box holding the words, then smaller and lower, then the land.
  const leave = prog(frame, 1.35, 2.35, EASE.inOut);
  const open = prog(frame, 3.15, 4.5, EASE.inOut);
  const box = boxOutline(W / 2, mix(540, 610, leave), mix(960, 640, leave), mix(150, 100, leave), mix(46, 34, leave));
  const pts = box.map(([x, y], i) => [mix(x, LAND[i][0], open), mix(y, LAND[i][1], open)]);
  const path = 'M' + pts.map(p => `${p[0].toFixed(1)} ${p[1].toFixed(1)}`).join(' L') + ' Z';
  const boxIn = prog(frame, -0.4, 0.2);
  const fade = 1 - prog(frame, 4.5, 5.4, EASE.inOut);

  // The first line: set in the box, then lifted out of it and grown into the headline.
  const s = mix(0.7, 1.4, leave);
  const x = mix(W / 2 - 480 + 52, W / 2 - (width1 * 1.4) / 2, leave), y = mix(540, 180, leave);
  const dawn = prog(frame, 4.0, 5.3, EASE.inOut);
  const ink = mixHex('#f4f0e7', '#2b2046', dawn);
  const out = show(frame, -1, 7.15, {exit: 0.5});
  const caret = t < 1.3 && Math.floor(t / 0.5) % 2 === 0 && t > 0.95 ? 1 : 0;

  return (
    <AbsoluteFill style={{fontFamily: SERIF}}>
      <svg width={W} height={1080} style={{position: 'absolute', opacity: fade * boxIn}}>
        <path d={path} fill={mixHex('#1c2036', '#231b45', open)} fillOpacity={mix(0.75, 1, open)}
          stroke="#ffffff" strokeOpacity={mix(0.34, 0.0, prog(frame, 3.6, 4.5))} strokeWidth={2.5} />
      </svg>
      {/* the send button of the chat box */}
      <div style={{position: 'absolute', left: W / 2 + 480 - 118, top: 540 - 43, width: 86, height: 86, borderRadius: 30, background: 'rgba(255,255,255,0.14)',
                   display: 'flex', alignItems: 'center', justifyContent: 'center', opacity: boxIn * (1 - prog(frame, 1.2, 1.6))}}>
        <svg viewBox="0 0 24 24" width={44} height={44}><path d="M12 19 V6 M6.5 11 L12 5.5 L17.5 11" fill="none" stroke="#f4f0e7" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" /></svg>
      </div>
      <div style={{position: 'absolute', left: 0, top: 0, ...out}}>
        <div style={{position: 'absolute', left: 0, top: 0, whiteSpace: 'nowrap', fontSize: 100, lineHeight: 1, letterSpacing: '-0.025em', color: ink,
                     transformOrigin: '0 50%', translate: `${x.toFixed(2)}px ${(y - 50).toFixed(2)}px`, scale: s.toFixed(4)}}>
          {LINE1.map((w, i) => (
            <span key={w} style={{display: 'inline-block', marginRight: '0.26em', ...show(frame, -0.2 + i * Math.min(0.3, 0.9 / LINE1.length), Infinity, {enter: 0.5, lift: 14})}}>{w}</span>
          ))}
          <span style={{display: 'inline-block', width: 4, height: 84, background: '#f4f0e7', verticalAlign: '-0.12em', marginLeft: -12, opacity: caret}} />
        </div>
        <div style={{position: 'absolute', left: 0, top: 335 - 70, width: W, textAlign: 'center', whiteSpace: 'nowrap', fontSize: 140, lineHeight: 1, letterSpacing: '-0.025em', color: ink}}>
          {LINE2.map((w, i) => (
            <span key={w} style={{display: 'inline-block', margin: '0 0.13em', fontStyle: italic.includes(i) ? 'italic' : 'normal', ...show(frame, 2.25 + i * 0.27, Infinity, {enter: 0.55, lift: 20})}}>{w}</span>
          ))}
        </div>
      </div>
    </AbsoluteFill>
  );
};
