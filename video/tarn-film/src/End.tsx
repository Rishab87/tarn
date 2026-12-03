import React from 'react';
import {AbsoluteFill, useCurrentFrame} from 'remotion';
import {EASE, SERIF, W, prog, show} from './lib';

/** 43 s to the end. The frame tilts up into the night sky and the name comes out of the stars. */
export const End: React.FC<{tagline: React.ReactNode; small: string}> = ({tagline, small}) => {
  const frame = useCurrentFrame();
  const star = prog(frame, 45.6, 46.25, EASE.soft);
  return (
    <AbsoluteFill style={{fontFamily: SERIF, color: '#f4f0e7', textAlign: 'center'}}>
      {/* one shooting star, in the picture's own big pixels */}
      <div style={{position: 'absolute', left: 1500 - 520 * star, top: 90 + 210 * star, width: 72, height: 4, background: 'linear-gradient(90deg, #fff, rgba(255,255,255,0))',
                   rotate: '-22deg', opacity: (star > 0 && star < 1 ? 1 : 0) * Math.sin(Math.PI * star), imageRendering: 'pixelated'}} />
      <div style={{position: 'absolute', left: 0, top: 36, width: W, fontSize: 270, lineHeight: '300px', letterSpacing: '-0.04em',
                   ...show(frame, 43.5, Infinity, {enter: 1.0, lift: 30, blur: 16})}}>tarn</div>
      <div style={{position: 'absolute', left: 0, top: 338, width: W, fontSize: 60, lineHeight: '76px', letterSpacing: '-0.015em', ...show(frame, 44.5, Infinity, {enter: 0.8})}}>
        {tagline}
      </div>
      <div style={{position: 'absolute', left: 0, top: 428, width: W, fontSize: 40, lineHeight: '52px', color: '#b9bcd8', ...show(frame, 45.1, Infinity, {enter: 0.8})}}>{small}</div>
    </AbsoluteFill>
  );
};
