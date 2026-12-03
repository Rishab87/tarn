import React from 'react';
import {AbsoluteFill, Sequence, staticFile, useCurrentFrame, interpolate} from 'remotion';
import {Audio} from '@remotion/media';
import {FPS, f} from './lib';
import {World} from './World';
import {Opening} from './Opening';
import {Day} from './Day';
import {Dusk} from './Dusk';
import {Night} from './Night';
import {End} from './End';

export const DURATION = 48.6;

const Music: React.FC = () => {
  const frame = useCurrentFrame();
  return <Audio src={staticFile('ending.m4a')} loop volume={interpolate(frame, [f(46.6), f(48.5)], [0.8, 0], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'})} />;
};

/** A few small game sounds, quiet under the music: [second, file, volume]. */
const SOUNDS: [number, string, number][] = [
  [13.62, 'blip', 0.22], [16.0, 'ok', 0.19],
  [28.72, 'drop', 0.14], [28.9, 'drop', 0.12], [30.55, 'ok', 0.19],
  [37.48, 'drop', 0.15], [38.73, 'blip', 0.22], [40.3, 'ok', 0.19],
];

export const Film: React.FC = () => (
  <AbsoluteFill style={{background: '#070a1c'}}>
    <World tiltFrom={42.5} tiltTo={44.9} tilt={120} />
    <Sequence name="Opening" durationInFrames={Math.round(7.4 * FPS)}><Opening /></Sequence>
    <Day />
    <Dusk />
    <Night />
    <End />
    <Music />
    {SOUNDS.map(([at, file, volume]) => (
      <Sequence key={at} from={Math.round(at * FPS)} durationInFrames={FPS} name={file}><Audio src={staticFile(`${file}.wav`)} volume={volume} /></Sequence>
    ))}
  </AbsoluteFill>
);
