import React from 'react';
import {Composition} from 'remotion';
import {DURATION, Film} from './Film';
import {FPS} from './lib';

export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="TarnFilm" component={Film} durationInFrames={Math.round(DURATION * FPS)} fps={60} width={1920} height={1080} />
  </>
);
