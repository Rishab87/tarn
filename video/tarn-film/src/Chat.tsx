import React from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {SERIF, UI, W, prog, show} from './lib';
import {glass} from './ui';

/** The intro film only, six seconds at night before the ending: and it chats, privately. The
    window is drawn after the app's own (the serif answers, "Ask Tarn anything…", the water it
    counts); times here are seconds from the start of this scene. */

const ANSWER = 'A quick spinach fried rice: scramble the eggs, add the rice, then wilt the spinach in at the end. Ten minutes, one pan.'.split(' ');
const FACTS = ['on your Mac', 'works offline', 'no account'];
const WIN = {x: 370, y: 206, w: 1180, h: 604};

export const Chat: React.FC = () => {
  const frame = useCurrentFrame();
  const all = show(frame, 0.1, 5.75, {enter: 0.7, exit: 0.45, lift: 40});
  const saved = prog(frame, 2.75, 2.95);
  return (
    <AbsoluteFill>
      <div style={{position: 'absolute', left: 0, top: 70, width: W, textAlign: 'center', font: `400 84px/1.2 ${SERIF}`, letterSpacing: '-0.02em', color: '#f4f0e7',
                   ...show(frame, 0.15, 5.65, {enter: 0.6, exit: 0.4})}}>and it chats. <i>privately.</i></div>

      <div style={{position: 'absolute', left: WIN.x, top: WIN.y, width: WIN.w, height: WIN.h, borderRadius: 40, ...glass(0.66), ...all}}>
        <div style={{position: 'absolute', left: 34, top: 30, display: 'flex', gap: 12}}>
          {['#ff5f57', '#febc2e', '#28c840'].map(c => <div key={c} style={{width: 20, height: 20, borderRadius: 10, background: c}} />)}
        </div>
        <div style={{position: 'absolute', right: 30, top: 20, height: 46, padding: '0 20px', borderRadius: 23, background: 'rgba(255,255,255,0.1)', display: 'flex', alignItems: 'center', gap: 10,
                     font: `500 24px ${UI}`, scale: (1 + 0.08 * saved * (1 - prog(frame, 2.95, 3.3))).toFixed(4)}}>
          <svg viewBox="0 0 24 24" width={24} height={24}><path d="M12 3 C8 8.5 6 11.5 6 14.5 a6 6 0 0 0 12 0 C18 11.5 16 8.5 12 3 z" fill="#8fd3ee" /></svg>
          {saved > 0.5 ? '1 mL saved' : '0 mL saved'}
        </div>

        <div style={{position: 'absolute', right: 56, top: 104, padding: '18px 30px', borderRadius: 28, background: 'rgba(255,255,255,0.11)', font: `400 34px ${UI}`,
                     ...show(frame, 0.55, Infinity, {enter: 0.4, lift: 18})}}>What can I cook with eggs, rice and spinach?</div>

        <div style={{position: 'absolute', left: 64, top: 226, width: 1040, font: `400 40px/58px ${SERIF}`}}>
          {ANSWER.map((w, i) => (
            <span key={i} style={{display: 'inline-block', marginRight: '0.25em', ...show(frame, 1.0 + i * 0.065, Infinity, {enter: 0.25, lift: 6, blur: 5})}}>{w}</span>
          ))}
        </div>
        <div style={{position: 'absolute', left: 64, top: 418, font: `400 24px ${UI}`, opacity: 0.5 * prog(frame, 2.6, 2.9)}}>9 words a second, on your Mac</div>

        <div style={{position: 'absolute', left: 44, right: 44, bottom: 40, height: 96, borderRadius: 34, background: 'rgba(255,255,255,0.08)', boxShadow: 'inset 0 0 0 1.5px rgba(255,255,255,0.12)',
                     display: 'flex', alignItems: 'center', padding: '0 20px 0 34px', font: `400 32px ${UI}`}}>
          <span style={{flex: 1, opacity: 0.45}}>Ask Tarn anything…</span>
          <span style={{font: `500 26px ${UI}`, marginRight: 22}}>Recommended (9B)</span>
          <div style={{width: 60, height: 60, borderRadius: 30, background: 'rgba(255,255,255,0.16)', display: 'flex', alignItems: 'center', justifyContent: 'center'}}>
            <svg viewBox="0 0 24 24" width={32} height={32}><path d="M12 19 V6 M6.5 11 L12 5.5 L17.5 11" fill="none" stroke="#f4f0e7" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" /></svg>
          </div>
        </div>
      </div>

      <div style={{position: 'absolute', left: 0, top: 852, width: W, display: 'flex', justifyContent: 'center', gap: 22}}>
        {FACTS.map((fact, i) => (
          <div key={fact} style={{padding: '18px 36px', borderRadius: 40, font: `500 38px ${UI}`, whiteSpace: 'nowrap', ...glass(0.6), ...show(frame, 2.95 + i * 0.22, 5.6 + i * 0.04, {enter: 0.45, exit: 0.3, lift: 24})}}>{fact}</div>
        ))}
      </div>
    </AbsoluteFill>
  );
};
