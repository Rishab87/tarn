# The pixel launch films

A day at the tarn, in Remotion: before dawn a line sits in a chat box, the box opens out into
the mountains, and each time of day shows one thing Tarn does outside its window. Two films
come from the same scenes:

- **TarnFilm** (49 s), for people who know Tarn: "now tarn lives outside the chatbox."
- **TarnIntro** (54 s), for everyone else: it opens and ends on the site's line, "an ai that
  lives on your mac", and adds six seconds of the chat ("and it chats. privately.") before the end.

| Time | Sky | What happens |
|---|---|---|
| 0 – 7 s | stars, then dawn | "now tarn lives outside the chatbox." The chat box becomes the two peaks. |
| 7 – 22 s | day | Hold ⌥⌘ and circle a message: the loop becomes the options, Reply becomes the reply. Then: it offers what fits. |
| 22 – 32 s | dusk | Hold ⌃⌥ and talk: the filler words fall into the lake, the rest closes up, typed. |
| 32 – 43 s | night | Drag files: the notch opens, one click, they come back named and sorted, one Undo. |
| 43 – 49 s | night | The name in the stars. (TarnIntro: the chat first, then the name, 6 s later.) |

The sky is Tarn's own pixel scene, drawn live from `website/scene.js` (`src/World.tsx`). The
interface on top is drawn for the film, not recorded: it uses the app's real words and the options
the app really offers for each kind of thing (`Sense.options` in `Tarn/Model/Smart.swift`), but
the messages, files and timings are made up. The real recordings are the feature videos
(`video/make_feature_demo.sh`).

    npm i
    npx remotion studio                                   # preview
    npx remotion render TarnFilm out/tarn-film.mp4 --codec=h264 --crf=15
    npx remotion render TarnIntro out/tarn-intro.mp4 --codec=h264 --crf=15

Music: "Ending" by Juhani Junkala (CC0, from OpenGameArt's "5 Chiptunes (Action)"), in `public/`.
Remotion is free for individuals and teams of up to three; larger companies need a licence.
