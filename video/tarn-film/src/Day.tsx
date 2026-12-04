import React from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {EASE, FPS, SERIF, UI, W, mix, prog, show, track} from './lib';
import {Cursor, Icon, Keycap, Option, TEAL, Tick, glass} from './ui';

/** Day, 7.3 to 22 s. Hold ⌥⌘ and circle a message: the loop you drew becomes Tarn's options,
    Reply becomes the reply, typed. Then the other way in: say what you want in the box.
    The options are the three the app always offers after a circle (Sense.circleOptions), and
    each thing said is one the app sorts as shown (ActIntent): a tone is a reply in it, a
    language a translation, "copy it" the Copy text button. */

const CARD = {x: 510, y: 250, w: 900, h: 392};
const SEL = {x: 536, y: 366, w: 848, h: 256, r: 28};          // what the loop snaps to
const BAR = {x: 960 - 390, y: 730 - 52, w: 780, h: 104, r: 52};
const STATUS = {x: 960 - 225, y: 730 - 52, w: 450, h: 104, r: 52};
const FIELD = {x: 510, y: 794, w: 900, h: 132, r: 34};

// The loop, drawn by hand round the message: a wobbly ellipse that overshoots its start a little.
const LOOP: [number, number][] = Array.from({length: 140}, (_, i) => {
  const a = -2.45 + (i / 139) * (Math.PI * 2 + 0.3);
  const wob = 1 + 0.035 * Math.sin(a * 3 + 1) + 0.02 * Math.sin(a * 5);
  return [960 + 436 * wob * Math.cos(a), 494 + 146 * wob * Math.sin(a) + 6 * Math.sin(a * 2)];
});
const LOOP_D = 'M' + LOOP.map(p => `${p[0].toFixed(1)} ${p[1].toFixed(1)}`).join(' L');

const REPLY = 'No problem! Friday at 11 works for me.'.split(' ');

// What can be typed instead of picking, each over the kind of thing it suits and lit in turn:
// a message in another language, a receipt, a draft of one's own.
const SAID: {from: number; to: number; icon: string; label: string}[] = [
  {from: 17.8, to: 19.1, icon: 'translate', label: '“in English”'},
  {from: 19.1, to: 20.4, icon: 'copy', label: '“copy it”'},
  {from: 20.4, to: 21.75, icon: 'wand', label: '“friendlier”'},
];

const Head: React.FC<{initial: string; name: string; note: string; tint: string}> = ({initial, name, note, tint}) => (
  <div style={{display: 'flex', alignItems: 'center', gap: 20, height: 64}}>
    <div style={{width: 60, height: 60, borderRadius: 30, background: tint, display: 'flex', alignItems: 'center', justifyContent: 'center', font: `600 30px ${UI}`, color: '#fff'}}>{initial}</div>
    <div style={{font: `600 34px ${UI}`, letterSpacing: '-0.01em'}}>{name}</div>
    <div style={{font: `400 28px ${UI}`, opacity: 0.5}}>{note}</div>
  </div>
);

export const Day: React.FC = () => {
  const frame = useCurrentFrame();
  const t = frame / FPS;

  // ---- headline
  const pressed = prog(frame, 8.75, 8.95) * (1 - prog(frame, 9.5, 9.7));
  const headOut = show(frame, -1, 10.0, {exit: 0.5});
  const words: React.ReactNode[] = ['hold', <Keycap key="o" pressed={pressed}>⌥</Keycap>, <Keycap key="c" pressed={pressed}>⌘</Keycap>, 'and', 'circle', 'anything.'];

  // ---- the card
  const cardIn = show(frame, 9.7, 21.95, {enter: 0.7, exit: 0.45, lift: 40});
  const A = show(frame, 9.7, 17.8, {enter: 0.6, exit: 0.25, lift: 0});

  // ---- the loop, and the one shape it becomes: selection → options → "writing" → the reply
  const draw = prog(frame, 10.5, 11.7, EASE.inOut);
  const snap = prog(frame, 11.7, 12.0, EASE.inOut);
  const toBar = prog(frame, 12.2, 12.85, EASE.inOut);
  const toStatus = prog(frame, 13.75, 14.3, EASE.inOut);
  const toField = prog(frame, 14.5, 15.15, EASE.inOut);
  const gone = prog(frame, 17.25, 17.65, EASE.inOut);
  const R = (k: 'x' | 'y' | 'w' | 'h' | 'r') => mix(mix(mix(SEL[k], BAR[k], toBar), STATUS[k], toStatus), FIELD[k], toField);
  const tip = LOOP[Math.round(draw * (LOOP.length - 1))];

  // ---- the cursor: draws the loop, then goes to Reply and clicks on the bar line
  const END = LOOP[LOOP.length - 1], approach = prog(frame, 10.1, 10.5, EASE.inOut);
  const cx = draw <= 0 ? mix(1560, LOOP[0][0], approach) : track(frame, END[0], [[12.25, 12.8, 1150], [13.0, 13.5, 706]]);
  const cy = draw <= 0 ? mix(900, LOOP[0][1], approach) : track(frame, END[1], [[12.25, 12.8, 640], [13.0, 13.5, 748]]);
  const cursorOn = prog(frame, 10.1, 10.4) * (1 - prog(frame, 14.2, 14.6));
  const click = prog(frame, 13.55, 13.62, EASE.in) * (1 - prog(frame, 13.66, 13.85));
  const drawing = draw > 0 && draw < 1;

  const bars = show(frame, 12.65, 13.8, {enter: 0.35, exit: 0.15, lift: 0, blur: 6});
  const status = show(frame, 13.9, 14.55, {enter: 0.3, exit: 0.15, lift: 0, blur: 6});
  const typed = prog(frame, 15.95, 16.3);

  // The stage the pieces float on comes a little closer to whatever is being done.
  const sz = track(frame, 1.14, [[12.2, 13.0, 1.2], [14.5, 15.3, 1.13], [17.3, 18.0, 1.2]]);
  const sy = track(frame, 446, [[12.2, 13.0, 560], [14.5, 15.3, 600], [17.3, 18.0, 520]]);
  const stage: React.CSSProperties = {position: 'absolute', left: 0, top: 0, width: W, height: 1080, transformOrigin: '0 0',
                                     translate: `${(960 - 960 * sz).toFixed(2)}px ${(540 - sy * sz).toFixed(2)}px`, scale: sz.toFixed(4)};

  return (
    <AbsoluteFill>
      <div style={{position: 'absolute', left: 0, top: 268 - 70, width: W, textAlign: 'center', whiteSpace: 'nowrap', font: `400 112px/1.25 ${SERIF}`, letterSpacing: '-0.022em',
                   color: '#fff', textShadow: '0 2px 30px rgba(20,60,120,0.35)', ...headOut}}>
        {words.map((w, i) => (
          <span key={i} style={{display: 'inline-block', margin: '0 0.12em', ...show(frame, 7.65 + i * 0.13, Infinity, {enter: 0.55, lift: 20})}}>{w}</span>
        ))}
      </div>

      <div style={{position: 'absolute', left: 0, top: 96 - 45, width: W, textAlign: 'center', font: `400 76px/1.2 ${SERIF}`, letterSpacing: '-0.02em', color: '#fff',
                   textShadow: '0 2px 30px rgba(20,60,120,0.35)', ...show(frame, 17.35, 21.85, {enter: 0.6, exit: 0.4})}}>or just say what you want.</div>

      <div style={stage}>
      {/* the thing on screen that gets circled */}
      <div style={{position: 'absolute', left: CARD.x, top: CARD.y, width: CARD.w, height: CARD.h, borderRadius: 38, ...glass(0.66), ...cardIn}}>
        <div style={{position: 'absolute', inset: '44px 48px', ...A}}>
          <Head initial="S" name="Sam" note="10:02" tint="#7b6cf2" />
          <div style={{marginTop: 26, font: `400 36px/50px ${UI}`, letterSpacing: '-0.005em'}}>
            Hi! Something came up on Thursday afternoon.<br />Could we move our 3 pm meeting to Friday at 11<br />instead? Sorry for the short notice.
            <div style={{marginTop: 14}}>Thanks, Sam</div>
          </div>
        </div>
        <div style={{position: 'absolute', inset: '44px 48px', ...show(frame, SAID[0].from, SAID[0].to, {enter: 0.35, exit: 0.22, lift: 0})}}>
          <Head initial="C" name="Camille" note="09:14" tint="#e2788f" />
          <div style={{marginTop: 34, font: `400 40px/60px ${UI}`}}>Rendez-vous demain à 9 h devant la gare.<br />N’oublie pas les billets !</div>
        </div>
        <div style={{position: 'absolute', inset: '44px 48px', ...show(frame, SAID[1].from, SAID[1].to, {enter: 0.35, exit: 0.22, lift: 0})}}>
          <div style={{display: 'flex', alignItems: 'center', gap: 16, height: 64, font: `600 34px ${UI}`}}><Icon name="table" size={40} />Corner Cafe<span style={{font: `400 28px ${UI}`, opacity: 0.5}}>receipt.png</span></div>
          <div style={{marginTop: 30, font: `400 38px/58px ${UI}`, fontVariantNumeric: 'tabular-nums'}}>
            {[['Flat white', '2', '7.00'], ['Banana bread', '1', '4.50'], ['Total', '', '11.50']].map(r => (
              <div key={r[0]} style={{display: 'flex', borderTop: r[0] === 'Total' ? '1.5px solid rgba(255,255,255,0.25)' : 'none'}}>
                <span style={{flex: 1}}>{r[0]}</span><span style={{width: 120, textAlign: 'right', opacity: 0.6}}>{r[1]}</span><span style={{width: 200, textAlign: 'right'}}>{r[2]}</span>
              </div>
            ))}
          </div>
        </div>
        <div style={{position: 'absolute', inset: '44px 48px', ...show(frame, SAID[2].from, SAID[2].to + 0.2, {enter: 0.35, exit: 0.22, lift: 0})}}>
          <div style={{display: 'flex', alignItems: 'center', gap: 16, height: 64, font: `600 34px ${UI}`}}>Draft<span style={{font: `400 28px ${UI}`, opacity: 0.5}}>to Priya</span></div>
          <div style={{marginTop: 30, font: `400 38px/58px ${UI}`}}>
            hey priya, thanks for lending me the ladder.<br />i will bring it back on saturday if thats ok
            <span style={{display: 'inline-block', width: 3.5, height: 46, background: TEAL, verticalAlign: '-0.2em', marginLeft: 4, opacity: Math.floor(t / 0.5) % 2 ? 0.2 : 1}} />
          </div>
        </div>
      </div>

      {/* the loop being drawn */}
      <svg width={W} height={1080} style={{position: 'absolute', overflow: 'visible', filter: `drop-shadow(0 0 14px ${TEAL})`}}>
        <path d={LOOP_D} fill="none" stroke={TEAL} strokeWidth={6} strokeLinecap="round" pathLength={1} strokeDasharray="1 1" strokeDashoffset={1 - draw}
          opacity={(draw > 0 ? 1 : 0) * (1 - snap)} />
        {SAID.slice(0, 2).map(v => (
          <rect key={v.from} x={SEL.x} y={SEL.y + 6} width={SEL.w} height={SEL.h - 40} rx={SEL.r} fill="none" stroke={TEAL} strokeWidth={5}
            opacity={prog(frame, v.from + 0.1, v.from + 0.4) * (1 - prog(frame, v.to - 0.25, v.to))} />
        ))}
      </svg>

      {/* one shape: the selection, then the options, then "writing", then the reply itself */}
      <div style={{position: 'absolute', left: R('x'), top: R('y'), width: R('w'), height: R('h'), borderRadius: R('r'), overflow: 'hidden',
                   opacity: snap * (1 - gone), ...glass(0.7 * toBar),
                   boxShadow: `inset 0 0 0 ${mix(5, 1.5, toBar)}px rgba(${Math.round(mix(143, 255, toBar))},${Math.round(mix(233, 255, toBar))},${Math.round(mix(242, 255, toBar))},${mix(1, 0.2, toBar)}), 0 0 ${mix(26, 0, toBar)}px ${TEAL}, 0 34px 90px -24px rgba(0,0,0,${0.6 * toBar})`,
                   backdropFilter: toBar > 0.02 ? 'blur(30px) saturate(1.6)' : 'none'}}>
        <div style={{position: 'absolute', inset: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 14, ...bars}}>
          <Option icon="reply" label="Reply" lit={prog(frame, 13.35, 13.6)} />
          <Option icon="list" label="Summarize" />
          <Option icon="copy" label="Copy text" />
        </div>
        <div style={{position: 'absolute', inset: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 18, font: `500 36px ${UI}`, ...status}}>
          <Icon name="reply" size={36} />
          <span style={{opacity: 0.6 + 0.4 * Math.sin(t * 9)}}>Writing a reply…</span>
        </div>
        <div style={{position: 'absolute', left: 44, right: 44, top: 0, bottom: 0, display: 'flex', alignItems: 'center', font: `400 36px ${UI}`, whiteSpace: 'nowrap', opacity: toField}}>
          <div style={{flex: 1}}>
            {REPLY.map((w, i) => (
              <span key={i} style={{display: 'inline-block', marginRight: '0.27em', ...show(frame, 15.15 + i * 0.075, Infinity, {enter: 0.25, lift: 6, blur: 5})}}>{w}</span>
            ))}
          </div>
          <div style={{display: 'flex', alignItems: 'center', gap: 12, font: `500 32px ${UI}`, opacity: typed}}><Tick size={44} k={typed} />Typed</div>
        </div>
      </div>

      {/* the same box, told in words */}
      <div style={{position: 'absolute', left: BAR.x, top: BAR.y, width: BAR.w, height: BAR.h, borderRadius: BAR.r, ...glass(0.7),
                   ...show(frame, 17.9, 21.9, {enter: 0.4, exit: 0.3, lift: 14})}} />
      <div style={{position: 'absolute', left: BAR.x, top: BAR.y, width: BAR.w, height: BAR.h, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 14, color: '#f4f1ea',
                   ...show(frame, 18.0, 21.85, {enter: 0.35, exit: 0.25, lift: 14, blur: 8})}}>
        {SAID.map(v => (
          <Option key={v.label} icon={v.icon} label={v.label} size={29} lit={prog(frame, v.from + 0.15, v.from + 0.43, EASE.soft) * (1 - prog(frame, v.to - 0.05, v.to + 0.22, EASE.soft))} />
        ))}
      </div>

      <Cursor x={drawing ? tip[0] : cx} y={drawing ? tip[1] : cy} press={click} opacity={cursorOn} />
      </div>
    </AbsoluteFill>
  );
};
