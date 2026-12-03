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
import {Chat} from './Chat';

/** Two films from the same scenes. "update": for people who know Tarn ("now tarn lives outside
    the chatbox"). "intro": for everyone else, with the site's own line at both ends and a short
    scene of the chat before the end. */
export type Variant = 'update' | 'intro';
const CHAT = 5.8;                        // how long the intro's chat scene is; the ending moves by this much
export const duration = (v: Variant) => 48.6 + (v === 'intro' ? CHAT : 0);

const Music: React.FC<{end: number}> = ({end}) => {
  const frame = useCurrentFrame();
  return <Audio src={staticFile('ending.m4a')} loop volume={interpolate(frame, [f(end - 2.0), f(end - 0.1)], [0.8, 0], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'})} />;
};

/** A few small game sounds, quiet under the music: [second, file, volume]. */
const SOUNDS: [number, string, number][] = [
  [13.62, 'blip', 0.22], [16.0, 'ok', 0.19],
  [28.72, 'drop', 0.14], [28.9, 'drop', 0.12], [30.55, 'ok', 0.19],
  [37.48, 'drop', 0.15], [38.73, 'blip', 0.22], [40.3, 'ok', 0.19],
];

export const Film: React.FC<{variant: Variant}> = ({variant}) => {
  const intro = variant === 'intro', shift = intro ? CHAT : 0;
  return (
    <AbsoluteFill style={{background: '#070a1c'}}>
      <World tiltFrom={42.5 + shift} tiltTo={44.9 + shift} tilt={120} />
      <Sequence name="Opening" durationInFrames={Math.round(7.4 * FPS)}>
        {intro ? <Opening line1={['tarn', 'is', 'an', 'ai', 'that', 'lives']} line2={['on', 'your', 'mac.']} italic={[0, 1, 2]} />
               : <Opening line1={['now', 'tarn', 'lives']} line2={['outside', 'the', 'chatbox.']} italic={[0]} />}
      </Sequence>
      <Day />
      <Dusk />
      <Night />
      {intro ? <Sequence name="Chat" from={Math.round(42.9 * FPS)} durationInFrames={Math.round((CHAT + 0.2) * FPS)}><Chat /></Sequence> : null}
      <Sequence name="End" from={Math.round(shift * FPS)}>
        {intro ? <End tagline={<>an ai that lives <i>on your mac.</i></>} small="free · tarndesk.com" />
               : <End tagline={<>now <i>outside</i> the chatbox.</>} small="tarndesk.com" />}
      </Sequence>
      <Music end={duration(variant)} />
      {SOUNDS.map(([at, file, volume]) => (
        <Sequence key={at} from={Math.round(at * FPS)} durationInFrames={FPS} name={file}><Audio src={staticFile(`${file}.wav`)} volume={volume} /></Sequence>
      ))}
      {intro ? <Sequence from={Math.round((42.9 + 2.75) * FPS)} durationInFrames={FPS} name="ok"><Audio src={staticFile('ok.wav')} volume={0.19} /></Sequence> : null}
    </AbsoluteFill>
  );
};
