# /// script
# dependencies = ["numpy"]
# ///
"""Writes the film's three small game sounds into public/ (square waves, like the music):
blip (a click), ok (three rising notes, for "typed" and "tidied") and drop (a falling note)."""
import numpy as np, wave
SR = 44100
def square(freq, dur, duty=0.5):
    t = np.arange(int(SR * dur)) / SR
    ph = np.cumsum(np.full_like(t, 1.0) * (freq if np.isscalar(freq) else 0) / SR) if np.isscalar(freq) else np.cumsum(freq / SR)
    return np.where((ph % 1) < duty, 1.0, -1.0)
def env(x, attack=0.004, release=0.05):
    n = len(x); e = np.ones(n)
    a = int(SR * attack); r = int(SR * release)
    e[:a] = np.linspace(0, 1, a); e[-r:] = np.linspace(1, 0, r) ** 2
    return x * e
def write(name, x):
    x = np.clip(x * 0.5, -1, 1)
    with wave.open(f'public/{name}.wav', 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x * 32767).astype('<i2').tobytes())
write('blip', env(square(1318.5, 0.045, 0.25), release=0.03))
notes = [1046.5, 1318.5, 1568.0]          # C6 E6 G6
write('ok', np.concatenate([env(square(f, 0.075, 0.25), release=0.04 if i < 2 else 0.12) if i < 2 else env(square(f, 0.2, 0.25), release=0.16) for i, f in enumerate(notes)]))
n = int(SR * 0.16)
write('drop', env(square(np.linspace(880, 330, n), 0.16, 0.5), release=0.1))
print('ok')
