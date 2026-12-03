import React, {useMemo} from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {EASE, FPS, SERIF, UI, W, mix, prog, show} from './lib';
import {Keycap, TEAL, Tick, glass} from './ui';

/** Dusk, 22 to 32.5 s. Hold ⌃⌥ and ramble: the words come out as they are said; on letting go
    the filler words drop into the lake and what is left closes up into the clean sentence, typed. */

const SAID: {w: string; clean?: string; filler?: boolean}[] = [
  {w: 'um,', filler: true}, {w: 'so', filler: true}, {w: 'I'}, {w: 'was'}, {w: 'thinking,', clean: 'thinking'}, {w: 'like,', filler: true},
  {w: 'we'}, {w: 'should'}, {w: 'probably'}, {w: 'move'}, {w: 'the'}, {w: 'picnic'}, {w: 'to'}, {w: 'Sunday,'},
  {w: 'because,', clean: 'because'}, {w: 'you', filler: true}, {w: 'know,', filler: true}, {w: 'it’s'}, {w: 'going'}, {w: 'to'},
  {w: 'rain'}, {w: 'on'}, {w: 'Saturday', clean: 'Saturday.'},
];
const FONT = `500 58px ${UI}`;
const SPACE = 17, LINE = 84, MAXW = 1420;
const GLYPH = 70, PAD_X = 64, PAD_Y = 46;   // a line of this type is 70 px tall; the glass's padding round the sentence
const SPEAK0 = 24.6, PER = 0.145, LET_GO = 28.26, FALL = 0.36, G = 2400, CLOSE0 = 29.15, CLOSE1 = 29.95;

type Spot = {x: number; y: number; w: number};
const flow = (widths: number[], top: number): Spot[] => {
  const lines: number[][] = [[]];
  let run = 0;
  widths.forEach((w, i) => {
    if (run + w > MAXW && lines[lines.length - 1].length) { lines.push([]); run = 0; }
    lines[lines.length - 1].push(i); run += w + SPACE;
  });
  const out: Spot[] = [];
  lines.forEach((line, n) => {
    const total = line.reduce((a, i) => a + widths[i], 0) + SPACE * (line.length - 1);
    let x = W / 2 - total / 2;
    for (const i of line) { out[i] = {x, y: top + n * LINE, w: widths[i]}; x += widths[i] + SPACE; }
  });
  return out;
};

export const Dusk: React.FC = () => {
  const frame = useCurrentFrame();
  const t = frame / FPS;
  const {messy, clean, box} = useMemo(() => {
    const c = document.createElement('canvas').getContext('2d')!;
    c.font = FONT;
    const mw = SAID.map(s => c.measureText(s.w).width);
    const kept = SAID.map((s, i) => ({s, i})).filter(k => !k.s.filler);
    const cw = kept.map(k => c.measureText(k.s.clean ?? k.s.w).width);
    const cleanSpots = flow(cw, 206);
    const cleanBy: Record<number, Spot> = {};
    kept.forEach((k, n) => { cleanBy[k.i] = cleanSpots[n]; });
    // The glass the clean sentence lands in is measured from the sentence, so it always holds it.
    const x0 = Math.min(...cleanSpots.map(q => q.x)), x1 = Math.max(...cleanSpots.map(q => q.x + q.w));
    const y0 = Math.min(...cleanSpots.map(q => q.y)), y1 = Math.max(...cleanSpots.map(q => q.y)) + GLYPH;
    const box = {left: x0 - PAD_X, top: y0 - PAD_Y, width: x1 - x0 + 2 * PAD_X, height: y1 - y0 + 2 * PAD_Y};
    return {messy: flow(mw, 150), clean: cleanBy, box};
  }, []);

  const pressed = prog(frame, 23.45, 23.65) * (1 - prog(frame, LET_GO, LET_GO + 0.2));
  const headOut = show(frame, -1, 24.6, {exit: 0.5});
  const words: React.ReactNode[] = ['hold', <Keycap key="c" pressed={pressed}>⌃</Keycap>, <Keycap key="o" pressed={pressed}>⌥</Keycap>, 'and', 'just', 'talk.'];

  const close = prog(frame, CLOSE0, CLOSE1, EASE.inOut);
  const field = prog(frame, 29.9, 30.5, EASE.inOut);
  const all = show(frame, -1, 32.35, {exit: 0.45});
  const pill = show(frame, 24.2, 32.3, {enter: 0.5, exit: 0.4, lift: 30});
  const listening = t < LET_GO;
  const typed = prog(frame, 30.5, 30.85);

  return (
    <AbsoluteFill>
      <div style={{position: 'absolute', left: 0, top: 268 - 70, width: W, textAlign: 'center', whiteSpace: 'nowrap', font: `400 112px/1.25 ${SERIF}`, letterSpacing: '-0.022em',
                   color: '#fff', textShadow: '0 2px 30px rgba(30,10,60,0.4)', ...headOut}}>
        {words.map((w, i) => (
          <span key={i} style={{display: 'inline-block', margin: '0 0.12em', ...show(frame, 22.5 + i * 0.13, Infinity, {enter: 0.55, lift: 20})}}>{w}</span>
        ))}
      </div>

      <div style={{position: 'absolute', inset: 0, ...all}}>
        {/* where the clean sentence lands */}
        <div style={{position: 'absolute', ...box, borderRadius: 44, ...glass(0.6), opacity: field}} />

        {SAID.map((s, i) => {
          const a = messy[i], b = clean[i];
          const born = SPEAK0 + i * PER;
          const inn = show(frame, born, Infinity, {enter: 0.3, lift: 16, blur: 8});
          if (s.filler) {
            // Marked, then let go of: it falls into the lake.
            const mark = prog(frame, LET_GO + 0.05, LET_GO + 0.3);
            const d = Math.max(0, t - (LET_GO + FALL + (i % 5) * 0.06));
            const fall = (G / 2) * d * d;
            const y = a.y + fall;
            const sunk = Math.min(1, Math.max(0, (y - 830) / 90));
            return (
              <span key={i} style={{position: 'absolute', left: a.x, top: y, font: FONT, whiteSpace: 'nowrap', color: `rgb(${Math.round(mix(255, 255, mark))} ${Math.round(mix(255, 150, mark))} ${Math.round(mix(255, 190, mark))})`,
                                    rotate: `${((i % 2 ? 1 : -1) * 14 * Math.min(1, d * 2.2)).toFixed(2)}deg`, opacity: inn.opacity * (1 - sunk), filter: inn.filter, translate: inn.translate}}>{s.w}</span>
            );
          }
          const x = mix(a.x, b.x, close), y = mix(a.y, b.y, close);
          const swap = s.clean ? prog(frame, CLOSE0 + 0.15, CLOSE1 - 0.1) : 0;
          return (
            <span key={i} style={{position: 'absolute', left: x, top: y, font: FONT, whiteSpace: 'nowrap', color: '#fff', ...inn, opacity: inn.opacity * (1 - 0.5 * Math.sin(Math.PI * close))}}>
              {s.clean ? (<><span style={{opacity: 1 - swap, position: 'absolute'}}>{s.w}</span><span style={{opacity: swap}}>{s.clean}</span></>) : s.w}
            </span>
          );
        })}

        {/* rings on the water where the dropped words went in */}
        {SAID.map((s, i) => s.filler ? i : -1).filter(i => i >= 0).map(i => {
          const hit = LET_GO + FALL + (i % 5) * 0.06 + Math.sqrt((846 - messy[i].y) / (G / 2));
          const k = prog(frame, hit, hit + 0.9, EASE.soft);
          return (
            <div key={i} style={{position: 'absolute', left: messy[i].x + messy[i].w / 2 - 80, top: 846, width: 160, height: 28, borderRadius: '50%',
                                 border: '4px solid rgba(255,214,170,0.9)', scale: `${(0.2 + 1.3 * k).toFixed(3)} ${(0.2 + 1.3 * k).toFixed(3)}`, opacity: (k > 0 ? 1 : 0) * (1 - k)}} />
          );
        })}
      </div>

      {/* Tarn's own pill at the bottom of the screen */}
      <div style={{position: 'absolute', left: W / 2 - 230, top: 930, width: 460, height: 96, borderRadius: 48, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 22,
                   font: `500 36px ${UI}`, ...glass(0.66), ...pill}}>
        {typed > 0.01 ? (
          <><Tick size={46} k={typed} /><span style={{opacity: typed}}>Typed</span></>
        ) : (
          <>
            <div style={{display: 'flex', alignItems: 'center', gap: 6, height: 50}}>
              {Array.from({length: 9}, (_, n) => {
                const live = listening ? 0.25 + 0.75 * Math.abs(Math.sin(t * (6.2 + n * 0.9) + n * 1.7)) * (0.5 + 0.5 * Math.sin(t * 2.3 + n)) : 0.16;
                return <div key={n} style={{width: 6, height: 50 * Math.max(0.14, live), borderRadius: 3, background: TEAL}} />;
              })}
            </div>
            {listening ? <span>Listening…</span> : null}
          </>
        )}
      </div>
    </AbsoluteFill>
  );
};
