import React from 'react';
import {AbsoluteFill, Sequence, useCurrentFrame} from 'remotion';
import {FPS, prog} from './lib';
import {World} from './World';
import {Opening} from './Opening';
import {Day} from './Day';
import {Dusk} from './Dusk';
import {Night} from './Night';
import {Chat} from './Chat';

/** The website's live stage (website/index.html): the film's scenes in a loop, without sound and
    without the end card. The opening, then one part for each thing the page lists under it;
    `CHAPTERS` says when each plays, so the page can light the matching entry and jump to it. */
export const SITE_SECONDS = 48.8;
export const CHAPTERS = [
  {id: 'circle', from: 7.3, to: 22.0},
  {id: 'talk', from: 22.0, to: 32.5},
  {id: 'notch', from: 32.5, to: 42.9},
  {id: 'chat', from: 42.9, to: SITE_SECONDS},
];

export const SiteFilm: React.FC = () => {
  const frame = useCurrentFrame();
  // The loop runs from night back to the stars before dawn: a short dip to the dark between them.
  const lit = Math.min(prog(frame, 0, 0.5), 1 - prog(frame, SITE_SECONDS - 0.45, SITE_SECONDS - 0.05));
  return (
    <AbsoluteFill style={{background: '#070a1c'}}>
      <AbsoluteFill style={{opacity: lit}}>
        <World />
        <Sequence name="Opening" durationInFrames={Math.round(7.4 * FPS)}>
          <Opening line1={['now', 'tarn', 'lives']} line2={['outside', 'the', 'chatbox.']} italic={[0]} />
        </Sequence>
        <Day />
        <Dusk />
        <Night />
        <Sequence name="Chat" from={Math.round(42.9 * FPS)}><Chat /></Sequence>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};
