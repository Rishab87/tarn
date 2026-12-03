import React from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {EASE, FPS, SERIF, UI, W, mix, prog, show, track} from './lib';
import {Cursor, Icon, Option, TEAL, Tick, glass} from './ui';

/** Night, 32.5 to 43 s. Start dragging files and the notch opens for them; let go, one click on
    Rename & organize, and they come back named and sorted, with one Undo. The words in the notch
    are the app's own. */

const FILES = [
  {name: 'IMG_2291.png', kind: 'img', x: 470, y: 470, r: -9},
  {name: 'scan0004.pdf', kind: 'pdf', x: 790, y: 560, r: 6},
  {name: 'download.pdf', kind: 'pdf', x: 1110, y: 462, r: -4},
  {name: 'untitled.txt', kind: 'txt', x: 1430, y: 556, r: 10},
  {name: 'notes (3).txt', kind: 'txt', x: 630, y: 800, r: 5},
  {name: 'IMG_2304.png', kind: 'img', x: 1270, y: 808, r: -7},
];
const FOLDERS = [
  {name: 'Receipts', files: ['Corner Cafe Receipt.png', 'Electricity bill Nov 2026.pdf']},
  {name: 'Travel', files: ['E-ticket Pune to Goa.pdf', 'Goa Trip Packing List.txt']},
  {name: 'Documents', files: ['Book club Jan 2027.txt', 'Banana bread recipe.png']},
];

// The notch's shapes: [width, height, corner].
const CLOSED = [300, 50, 22], ZONE = [700, 176, 48], PANEL = [1100, 344, 54], WORK = [900, 196, 48], DONE = [780, 128, 44];

const Page: React.FC<{kind: string}> = ({kind}) => (
  <svg viewBox="0 0 110 132" width={110} height={132} style={{display: 'block', filter: 'drop-shadow(0 10px 18px rgba(0,0,0,0.45))'}}>
    <path d="M10 4 H74 L102 32 V120 a8 8 0 0 1 -8 8 H18 a8 8 0 0 1 -8 -8 V12 a8 8 0 0 1 8 -8 z" fill="#f3f1ec" />
    <path d="M74 4 V24 a8 8 0 0 0 8 8 H102 z" fill="#cfccc4" />
    {kind === 'img' ? <><rect x="24" y="52" width="62" height="46" rx="4" fill="#9fb7e8" /><path d="M24 92 L44 70 L58 84 L68 76 L86 94 V98 H24 z" fill="#5b7bc0" /><circle cx="72" cy="64" r="5" fill="#fff6d8" /></> : null}
    {kind === 'pdf' ? <><rect x="22" y="78" width="46" height="24" rx="5" fill="#e0564f" /><path d="M24 50 H84 M24 62 H70" stroke="#b9b6ae" strokeWidth="5" strokeLinecap="round" /></> : null}
    {kind === 'txt' ? <path d="M24 52 H86 M24 66 H86 M24 80 H86 M24 94 H62" stroke="#b9b6ae" strokeWidth="5" strokeLinecap="round" /> : null}
  </svg>
);

export const Night: React.FC = () => {
  const frame = useCurrentFrame();
  const t = frame / FPS;

  // ---- the notch: closed → the place to drop → the options → working → done
  const toZone = prog(frame, 36.55, 37.05, EASE.inOut), toPanel = prog(frame, 37.6, 38.2, EASE.inOut);
  const toWork = prog(frame, 38.85, 39.3, EASE.inOut), toDone = prog(frame, 39.9, 40.45, EASE.inOut), back = prog(frame, 42.25, 42.7, EASE.inOut);
  const N = (i: number) => mix(mix(mix(mix(mix(CLOSED[i], ZONE[i], toZone), PANEL[i], toPanel), WORK[i], toWork), DONE[i], toDone), CLOSED[i], back);
  const notchIn = prog(frame, 32.8, 33.4), notchOut = prog(frame, 42.6, 43.0, EASE.inOut);
  const over = prog(frame, 37.12, 37.3);          // the files are over it: "Let go"
  const zone = show(frame, 36.85, 37.6, {enter: 0.3, exit: 0.15, lift: 0, blur: 6});
  const panel = show(frame, 38.0, 38.9, {enter: 0.35, exit: 0.15, lift: 0, blur: 6});
  const work = show(frame, 39.1, 39.95, {enter: 0.3, exit: 0.15, lift: 0, blur: 6});
  const done = show(frame, 40.2, 42.3, {enter: 0.35, exit: 0.2, lift: 0, blur: 6});
  const reading = Math.min(6, 1 + Math.floor(prog(frame, 39.0, 39.85, EASE.inOut) * 5.99));

  // ---- the cursor: picks the files up, carries them to the notch, lets go, clicks once
  const cx = track(frame, 1600, [[35.5, 36.0, 830], [36.45, 37.3, 1150], [38.15, 38.62, 660], [39.0, 39.5, 780]]);
  const cy = track(frame, 960, [[35.5, 36.0, 600], [36.45, 37.3, 118], [38.15, 38.62, 176], [39.0, 39.5, 470]]);
  const cursorOn = prog(frame, 35.4, 35.7) * (1 - prog(frame, 39.1, 39.5));
  const hold = prog(frame, 36.0, 36.06) * (1 - prog(frame, 37.45, 37.55));
  const click = prog(frame, 38.66, 38.73, EASE.in) * (1 - prog(frame, 38.77, 38.95));
  const gather = prog(frame, 36.06, 36.45, EASE.inOut);
  const swallow = prog(frame, 37.45, 37.78, EASE.in);

  const headOut = show(frame, -1, 34.95, {exit: 0.5});
  const HEAD = ['drop', 'files', 'on', 'the', 'notch.'];

  return (
    <AbsoluteFill>
      <div style={{position: 'absolute', left: 0, top: 300 - 70, width: W, textAlign: 'center', whiteSpace: 'nowrap', font: `400 112px/1.25 ${SERIF}`, letterSpacing: '-0.022em', color: '#fff', ...headOut}}>
        {HEAD.map((w, i) => (
          <span key={i} style={{display: 'inline-block', margin: '0 0.12em', fontStyle: i === 4 ? 'italic' : 'normal', ...show(frame, 33.0 + i * 0.13, Infinity, {enter: 0.55, lift: 20})}}>{w}</span>
        ))}
      </div>

      {/* what comes back out: folders, with the new names */}
      {FOLDERS.map((fo, i) => (
        <div key={fo.name} style={{position: 'absolute', left: 960 + (i - 1) * 590 - 275, top: 420, width: 550, height: 300, borderRadius: 40, padding: '40px 44px', boxSizing: 'border-box',
                                   ...glass(0.62), ...show(frame, 40.35 + i * 0.14, 42.5 + i * 0.05, {enter: 0.6, exit: 0.3, lift: -70})}}>
          <div style={{display: 'flex', alignItems: 'center', gap: 18, font: `600 48px ${UI}`, color: '#9fd2ff'}}><Icon name="folder" size={58} /><span style={{color: '#f4f1ea'}}>{fo.name}</span></div>
          {fo.files.map(n => <div key={n} style={{marginTop: 24, font: `400 34px ${UI}`, opacity: 0.85, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis'}}>{n}</div>)}
        </div>
      ))}

      {/* the notch */}
      <div style={{position: 'absolute', left: W / 2 - N(0) / 2, top: 0, width: N(0), height: N(1), borderRadius: `0 0 ${N(2)}px ${N(2)}px`, background: '#000', overflow: 'hidden', color: '#f4f1ea',
                   boxShadow: `inset 0 -1.5px 0 rgba(255,255,255,0.12), 0 0 0 ${3.5 * over * (1 - toPanel)}px ${TEAL}, 0 30px 80px -20px rgba(0,0,0,0.7)`,
                   translate: `0px ${(-70 * (1 - notchIn) - 70 * notchOut).toFixed(2)}px`}}>
        <div style={{position: 'absolute', inset: 0, display: 'flex', alignItems: 'center', justifyContent: 'flex-start', gap: 20, paddingTop: 34, paddingLeft: 78, font: `500 44px ${UI}`, ...zone}}>
          <Icon name="folder" size={50} />
          <span>{over > 0.5 ? 'Let go' : 'Drop here for Tarn'}</span>
        </div>
        <div style={{position: 'absolute', inset: '64px 46px 0', ...panel}}>
          <div style={{font: `600 42px/50px ${UI}`}}>6 files</div>
          <div style={{display: 'flex', gap: 12, marginTop: 24}}>
            <Option icon="wand" label="Rename & organize" size={34} lit={prog(frame, 38.5, 38.7)} />
            <Option icon="list" label="Summarize" size={34} />
            <Option icon="table" label="Extract table" size={34} />
          </div>
          <div style={{marginTop: 26, font: `400 30px ${UI}`, opacity: 0.55}}>Read on this Mac. One Undo puts every file back.</div>
        </div>
        <div style={{position: 'absolute', inset: '66px 56px 0', ...work}}>
          <div style={{font: `500 38px ${UI}`}}>Reading and naming {reading} of 6…</div>
          <div style={{marginTop: 24, height: 10, borderRadius: 5, background: 'rgba(255,255,255,0.16)'}}>
            <div style={{width: `${(100 * prog(frame, 39.0, 39.9, EASE.inOut)).toFixed(2)}%`, height: 10, borderRadius: 5, background: TEAL}} />
          </div>
        </div>
        <div style={{position: 'absolute', inset: '30px 44px 14px', display: 'flex', alignItems: 'center', gap: 20, font: `500 42px ${UI}`, ...done}}>
          <Tick size={54} k={prog(frame, 40.3, 40.7)} />
          <span style={{flex: 1}}>Tidied 6 files.</span>
          <span style={{padding: '12px 28px', borderRadius: 18, background: 'rgba(255,255,255,0.16)', font: `500 34px ${UI}`}}>Undo</span>
        </div>
      </div>

      {/* the files, lying about; then in the hand; then gone into the notch */}
      {FILES.map((fl, i) => {
        const inn = show(frame, 34.75 + i * 0.09, Infinity, {enter: 0.55, lift: -46, blur: 6});
        const hx = cx + (i - 2.5) * 5, hy = cy + 20 - i * 4;
        const x = mix(mix(fl.x, hx, gather), W / 2, swallow), y = mix(mix(fl.y, hy, gather), 30, swallow);
        const drift = gather < 0.01 ? 5 * Math.sin(t * 1.1 + i * 2.1) : 0;
        return (
          <div key={fl.name} style={{position: 'absolute', left: x - 110, top: y - 118 + drift, width: 220, textAlign: 'center', rotate: `${mix(fl.r, (i - 2.5) * 2.2, gather).toFixed(2)}deg`,
                                     scale: mix(mix(1.3, 0.95, gather), 0.12, swallow).toFixed(4), opacity: inn.opacity * (1 - prog(frame, 37.62, 37.78)), filter: inn.filter, translate: inn.translate}}>
            <div style={{display: 'inline-block'}}><Page kind={fl.kind} /></div>
            <div style={{marginTop: 8, font: `500 24px ${UI}`, color: '#fff', textShadow: '0 2px 10px rgba(0,0,0,0.7)', whiteSpace: 'nowrap', opacity: 1 - gather}}>{fl.name}</div>
          </div>
        );
      })}
      <div style={{position: 'absolute', left: cx + 34, top: cy - 62, width: 52, height: 52, borderRadius: 26, background: '#e5484d', color: '#fff', font: `700 30px/52px ${UI}`, textAlign: 'center',
                   scale: (gather * (1 - swallow)).toFixed(3)}}>6</div>

      <Cursor x={cx} y={cy} press={Math.max(hold, click)} opacity={cursorOn} />
    </AbsoluteFill>
  );
};
