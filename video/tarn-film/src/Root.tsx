import React from 'react';
import {Composition} from 'remotion';
import {Film, duration} from './Film';
import {FPS} from './lib';

export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="TarnFilm" component={Film} durationInFrames={Math.round(duration('update') * FPS)} fps={60} width={1920} height={1080} defaultProps={{variant: 'update' as const}} />
    <Composition id="TarnIntro" component={Film} durationInFrames={Math.round(duration('intro') * FPS)} fps={60} width={1920} height={1080} defaultProps={{variant: 'intro' as const}} />
  </>
);
