import React, {useEffect, useRef} from 'react';
import {createRoot} from 'react-dom/client';
import {Player, PlayerRef} from '@remotion/player';
import {FPS} from './lib';
import {CHAPTERS, SITE_SECONDS, SiteFilm} from './SiteFilm';

/** The live stage on tarndesk.com: mounts the film's scenes in #stage and ties them to the
    entries under it ([data-chapter]). Built into website/assets/stage.js by `npm run site`.
    The page works without it: the stage keeps its still picture and the entries are plain text. */

const Stage: React.FC<{still: boolean}> = ({still}) => {
  const ref = useRef<PlayerRef>(null);
  useEffect(() => {
    const player = ref.current;
    if (!player) return;
    const entries = [...document.querySelectorAll<HTMLElement>('[data-chapter]')];
    const mark = (t: number) => {
      for (const el of entries) {
        const c = CHAPTERS.find(x => x.id === el.dataset.chapter);
        if (!c) continue;
        const on = t >= c.from && t < c.to;
        el.toggleAttribute('data-active', on);
        el.setAttribute('aria-pressed', on ? 'true' : 'false');
        el.style.setProperty('--played', (on ? (t - c.from) / (c.to - c.from) : 0).toFixed(4));
      }
    };
    const onFrame = (e: {detail: {frame: number}}) => mark(e.detail.frame / FPS);
    player.addEventListener('frameupdate', onFrame);
    const clicks = entries.map(el => {
      const c = CHAPTERS.find(x => x.id === el.dataset.chapter);
      const go = () => {
        if (!c) return;
        // With less motion asked for, a click shows that part's finished picture instead of playing it.
        player.seekTo(Math.round((still ? Math.min(c.to - 1.6, c.from + 9.2) : c.from + 0.25) * FPS));
        if (!still) player.play();
      };
      el.addEventListener('click', go);
      return () => el.removeEventListener('click', go);
    });
    // It plays only while it is on screen.
    const box = document.getElementById('stage');
    let seen: IntersectionObserver | null = null;
    if (!still && box && 'IntersectionObserver' in window) {
      seen = new IntersectionObserver(e => { if (e[0].isIntersecting) player.play(); else player.pause(); }, {threshold: 0.25});
      seen.observe(box);
    }
    document.documentElement.setAttribute('data-stage', 'live');
    mark(player.getCurrentFrame() / FPS);
    return () => { player.removeEventListener('frameupdate', onFrame); clicks.forEach(off => off()); seen?.disconnect(); };
  }, [still]);
  return (
    <Player ref={ref} component={SiteFilm} durationInFrames={Math.round(SITE_SECONDS * FPS)} fps={FPS} compositionWidth={1920} compositionHeight={1080}
      loop autoPlay={!still} initialFrame={still ? Math.round(16.4 * FPS) : 0} controls={false} clickToPlay={false} doubleClickToFullscreen={false} spaceKeyToPlayOrPause={false}
      numberOfSharedAudioTags={0} initiallyMuted acknowledgeRemotionLicense style={{width: '100%', height: '100%'}} />
  );
};

const mount = document.getElementById('stage-live');
if (mount) {
  const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  createRoot(mount).render(<Stage still={still} />);
}
