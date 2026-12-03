import React from 'react';
import {UI} from './lib';

/** The dark glass Tarn's floating pieces are made of in the app. */
export const glass = (alpha = 0.6): React.CSSProperties => ({
  background: `rgba(20, 22, 32, ${alpha})`,
  backdropFilter: 'blur(30px) saturate(1.6)',
  WebkitBackdropFilter: 'blur(30px) saturate(1.6)',
  boxShadow: 'inset 0 0 0 1.5px rgba(255,255,255,0.17), 0 34px 90px -24px rgba(0,0,0,0.6)',
  color: '#f4f1ea',
});

export const TEAL = '#8fe9f2';

export const Keycap: React.FC<{children: React.ReactNode; size?: number; ink?: string; pressed?: number}> = ({children, size = 96, ink = '#ffffff', pressed = 0}) => (
  <span style={{
    display: 'inline-flex', alignItems: 'center', justifyContent: 'center', width: size, height: size, margin: `0 ${size * 0.07}px`,
    borderRadius: size * 0.24, font: `500 ${size * 0.52}px ${UI}`, color: ink, verticalAlign: 'middle',
    background: 'rgba(255,255,255,0.14)', boxShadow: `inset 0 0 0 ${size * 0.03}px ${ink}, 0 ${size * 0.09 * (1 - pressed)}px 0 0 ${ink}`,
    translate: `0px ${(size * 0.09 * pressed - size * 0.06).toFixed(2)}px`,
  }}>{children}</span>
);

export const Cursor: React.FC<{x: number; y: number; press?: number; opacity?: number}> = ({x, y, press = 0, opacity = 1}) => (
  <svg viewBox="-2 -2 22 30" width={22} height={30}
    style={{position: 'absolute', left: 0, top: 0, overflow: 'visible', translate: `${x.toFixed(2)}px ${y.toFixed(2)}px`, scale: String(2.5 * (1 - 0.12 * press)), transformOrigin: '0 0', opacity,
            filter: 'drop-shadow(0 3px 5px rgba(0,0,0,0.4))'}}>
    <path d="M0 0 L0 22.2 L5.3 17.1 L8.9 25.6 L12.6 24.1 L9.1 15.8 L16.2 15.8 Z" fill="#111" stroke="#fff" strokeWidth={1.7} strokeLinejoin="round" />
  </svg>
);

const stroke = {fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round' as const, strokeLinejoin: 'round' as const};
export const ICONS: Record<string, React.ReactNode> = {
  reply: <path {...stroke} d="M10 7 L4 12 L10 17 M4 12 H14 a6 6 0 0 1 6 6 v1" />,
  list: <path {...stroke} d="M4 7 H20 M4 12 H20 M4 17 H14" />,
  copy: <g {...stroke}><rect x="8" y="8" width="12" height="12" rx="2.5" /><path d="M16 8 V6 a2 2 0 0 0 -2 -2 H6 a2 2 0 0 0 -2 2 v8 a2 2 0 0 0 2 2 h2" /></g>,
  translate: <g {...stroke}><circle cx="12" cy="12" r="8.5" /><path d="M3.5 12 H20.5 M12 3.5 c3.2 3 3.2 14 0 17 M12 3.5 c-3.2 3 -3.2 14 0 17" /></g>,
  table: <g {...stroke}><rect x="3.5" y="5" width="17" height="14" rx="2.5" /><path d="M3.5 10 H20.5 M3.5 14.5 H20.5 M9.5 5 V19 M15 5 V19" /></g>,
  explain: <g {...stroke}><path d="M9 18 h6 M10 21 h4 M8.5 15 a6.5 6.5 0 1 1 7 0 c-0.6 0.5 -1 1.2 -1 2 h-5 c0 -0.8 -0.4 -1.5 -1 -2 z" /></g>,
  fix: <g {...stroke}><circle cx="12" cy="12" r="8.5" /><path d="M8 12.4 L11 15.2 L16.2 9.4" /></g>,
  shorter: <path {...stroke} d="M5 5 L10 10 M10 5 V10 H5 M19 19 L14 14 M14 19 V14 H19" />,
  more: <path {...stroke} d="M4 6 H20 M4 10.5 H20 M4 15 H13 M16 17 l2.5 2.5 l4 -5" />,
  undo: <path {...stroke} d="M9 8 L4.5 12 L9 16 M4.5 12 H14.5 a5 5 0 0 1 0 10 H12" transform="translate(0 -3)" />,
  wand: <path {...stroke} d="M5 19 L15 9 M17 4 v3 M15.5 5.5 h3 M19.5 11 v2 M18.5 12 h2 M9 4.5 v2 M8 5.5 h2" />,
  folder: <path {...stroke} d="M3.5 8 a2 2 0 0 1 2 -2 h3.6 l2 2 H18.5 a2 2 0 0 1 2 2 v7 a2 2 0 0 1 -2 2 h-13 a2 2 0 0 1 -2 -2 z" />,
};

export const Icon: React.FC<{name: string; size?: number}> = ({name, size = 34}) => (
  <svg viewBox="0 0 24 24" width={size} height={size} style={{display: 'block', flex: 'none'}}>{ICONS[name]}</svg>
);

/** One option in Tarn's box: an icon and a word. */
export const Option: React.FC<{icon: string; label: string; lit?: number; size?: number}> = ({icon, label, lit = 0, size = 36}) => (
  <div style={{display: 'flex', alignItems: 'center', gap: size * 0.3, padding: `${size * 0.34}px ${size * 0.62}px`, borderRadius: size * 0.5,
               background: `rgba(255,255,255,${(0.1 + 0.22 * lit).toFixed(3)})`, font: `500 ${size}px ${UI}`, letterSpacing: '-0.01em', whiteSpace: 'nowrap'}}>
    <Icon name={icon} size={size * 0.95} />
    <span>{label}</span>
  </div>
);

export const Tick: React.FC<{size?: number; k?: number}> = ({size = 40, k = 1}) => (
  <svg viewBox="0 0 24 24" width={size} height={size} style={{display: 'block', flex: 'none'}}>
    <circle cx="12" cy="12" r="10" fill={TEAL} opacity={k} />
    <path d="M7.4 12.4 L10.7 15.6 L16.6 9" fill="none" stroke="#0f2a30" strokeWidth={2.4} strokeLinecap="round" strokeLinejoin="round" strokeDasharray={16} strokeDashoffset={16 * (1 - k)} />
  </svg>
);
