#!/bin/zsh
# Records the feature video's takes with the real 9B model, one feature per take, and builds:
#   video/out/raw/<take>.mp4        each take exactly as recorded: real time, uncut, no music
#   video/out/tarn-features.mp4     the edited cut (build_feature_timeline.py + render.swift), with music
#
#   video/make_feature_demo.sh take [names…]   record these takes (default: all); a retake = run it again
#   video/make_feature_demo.sh render          rebuild both from the recorded takes
#   video/make_feature_demo.sh render-smart    video/out/tarn-smart.mp4 from the four takes below
#
# The second video (smart options, typing in place, hold to talk, the drop shelf) has four more
# takes: reply (circle a message, Reply is offered first and typed into the other window), fix
# (click in a text box, Fix goes over the words), talk (hold ⌃⌥; props/talk.aiff plays in place of
# the microphone) and shelf (files dragged out of Finder with real mouse events, renamed and
# organized). Tarn types into the Demo Note window for real, which macOS allows only with
# Accessibility: these takes run SIGNED_APP (a copy signed as Tarn itself, so it has Tarn's own
# permissions), started with `open`. They press keys and move the mouse, so a touch of the Mac
# can't be told from the take itself and isn't watched for.
#
# Takes: sky-night sky-dawn sky-day sky-dusk (Tarn's window in each light, no model), circle (⌥⌘ and
# a loop around a message, Reply), write (⌥⌘ and a click after a rough sentence, Fix), quick (the
# quick bar on copied notes, Summarize), files (tidy a messy folder, apply, undo, then a search),
# menubar (the icon's menu).
#
# Each take: waits until nobody has touched the Mac for 60 s (screen unlocked, display awake),
# hides every visible app, starts Tarn's Debug build as this shell's child (it inherits Screen
# Recording) on a throwaway profile in the Pixel sky look, records the whole display with ffmpeg,
# then brings every hidden app back, even when the take fails. If the keyboard or mouse is
# touched during a take, it stops and restores. Nothing in System Settings is changed.
set -u
ROOT=${0:A:h:h}
V=$ROOT/video
APP=${APP:-$ROOT/build/DerivedData/Build/Products/Debug/Tarn.app}
# A models folder of our own: the newer 9B build (no "faster version" banner) and the image add-on
# from Tarn's own models folder, both linked, never copied or changed.
SRC_MODELS="$HOME/Library/Application Support/Tarn/models"
MTP_9B=${MTP_9B:-}
MODELS=${TARN_MODELS_DIR:-${TMPDIR:-/tmp}/tarn-video-models}
FILES_ROOT=${FILES_ROOT:-/private/tmp/tarn-demo}    # the sample "Downloads" folder: a plain path on screen
MUSIC=${MUSIC:-$V/music/in-dreamland.m4a}
LOCK=${LOCK:-}
ALL=(sky-night sky-dawn sky-day sky-dusk circle write quick calendar reminders connectors files menubar)
SMART=(reply fix talk shelf)
SIGNED_APP=${SIGNED_APP:-}
# What is said in the talk take: rambling on purpose, so there is something to clean.
TALK_TEXT="Um, so I was thinking, like, we should probably move the picnic to Sunday, uh, because, you know, it is going to rain on Saturday. And, um, can everyone bring a chair."
MODE=${1:-take}; shift 2>/dev/null
TAKES=(${@:-$ALL})

say() { print -- "[$(date +%H:%M:%S)] $*"; }
cd $V

idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}'; }

render() {
  mkdir -p out/raw
  for f in footage/feat-*.mov; do
    n=${${f:t}#feat-}; n=${n%.mov}
    [[ out/raw/$n.mp4 -nt $f ]] && continue
    say "raw take → out/raw/$n.mp4"
    ffmpeg -v error -y -i $f -an -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p -movflags +faststart out/raw/$n.mp4 || return 1
  done
  python3 build_feature_timeline.py || return 1
  # The end card's backdrop: the pixel tarn at night, as the timeline asks for (without it the card is black).
  [[ -d card-night ]] || node make_card.mjs night card-night || return 1
  [[ render -nt render.swift ]] || swiftc -O -o render render.swift || return 1
  ./render timeline-features.json out/features-silent.mp4 | tail -1
  local dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 out/features-silent.mp4)
  local outro=$(python3 -c "print(max(0, $dur - 3.5))")
  ffmpeg -v error -y -i out/features-silent.mp4 -i "$MUSIC" -filter_complex \
    "[1:a]atrim=0:$dur,asetpts=PTS-STARTPTS,afade=t=in:d=0.8,afade=t=out:st=$outro:d=3.5[m]" \
    -map 0:v -map "[m]" -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -c:a aac -b:a 256k -movflags +faststart out/tarn-features.mp4 || return 1
  rm -f out/features-silent.mp4
  for f in out/tarn-features.mp4 out/raw/*.mp4; do
    say "$V/$f: $(ffprobe -v error -show_entries stream=width,height:format=duration,size -of compact=p=0:nk=1 $f | tr '\n' ' ')"
  done
}
# The second video: the four typing takes, the same edit style, and the voice from the talk take
# mixed in where it was said (the music ducks under it).
render_smart() {
  mkdir -p out/raw
  for n in $SMART; do
    f=footage/feat-$n.mov
    [[ -f $f ]] || { say "take missing: $n"; return 1; }
    [[ out/raw/$n.mp4 -nt $f ]] && continue
    say "raw take → out/raw/$n.mp4"
    ffmpeg -v error -y -i $f -an -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p -movflags +faststart out/raw/$n.mp4 || return 1
  done
  python3 build_smart_timeline.py || return 1
  [[ -d card-night ]] || node make_card.mjs night card-night || return 1
  [[ render -nt render.swift ]] || swiftc -O -o render render.swift || return 1
  ./render timeline-smart.json out/smart-silent.mp4 | tail -1
  local dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 out/smart-silent.mp4)
  local outro=$(python3 -c "print(max(0, $dur - 3.5))")
  local voice=$(cat out/smart-voice.txt 2>/dev/null)
  local music="[1:a]atrim=0:$dur,asetpts=PTS-STARTPTS,afade=t=in:d=0.8,afade=t=out:st=$outro:d=3.5"
  if [[ -n $voice && -f props/talk.aiff ]]; then
    local ms=$(python3 -c "print(int($voice * 1000))")
    ffmpeg -v error -y -i out/smart-silent.mp4 -i "$MUSIC" -i props/talk.aiff -filter_complex \
      "${music}[m];[2:a]aresample=48000,adelay=${ms}:all=1,volume=1.5,apad,asplit=2[v1][v2];[m][v1]sidechaincompress=threshold=0.02:ratio=12:attack=15:release=600[duck];[duck][v2]amix=inputs=2:duration=first:normalize=0[a]" \
      -map 0:v -map "[a]" -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -c:a aac -b:a 256k -movflags +faststart out/tarn-smart.mp4 || return 1
  else
    ffmpeg -v error -y -i out/smart-silent.mp4 -i "$MUSIC" -filter_complex "${music}[m]" \
      -map 0:v -map "[m]" -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -c:a aac -b:a 256k -movflags +faststart out/tarn-smart.mp4 || return 1
  fi
  ffmpeg -v error -y -i out/smart-silent.mp4 -c copy -movflags +faststart out/tarn-smart-no-music.mp4
  rm -f out/smart-silent.mp4
  for f in out/tarn-smart.mp4 out/raw/{reply,fix,talk,shelf}.mp4; do
    say "$V/$f: $(ffprobe -v error -show_entries stream=width,height:format=duration,size -of compact=p=0:nk=1 $f | tr '\n' ' ')"
  done
}
if [[ $MODE == render ]]; then render; exit $?; fi
if [[ $MODE == render-smart ]]; then render_smart; exit $?; fi

# MARK: checks
command -v ffmpeg >/dev/null || { say "ffmpeg missing"; exit 1; }
[[ -x $APP/Contents/MacOS/Tarn ]] || { say "Debug build missing"; exit 1; }
if [[ -n $MTP_9B ]]; then
  mkdir -p $MODELS
  ln -sfn "$MTP_9B" $MODELS/qwen3.5-9b.gguf
  ln -sfn "$SRC_MODELS/qwen3.5-9b.mmproj.gguf" $MODELS/qwen3.5-9b.mmproj.gguf
fi
[[ -f $MODELS/qwen3.5-9b.gguf && -f $MODELS/qwen3.5-9b.mmproj.gguf ]] || { say "model missing in $MODELS (set MTP_9B to the newer 9B file)"; exit 1; }
MODELS_JSON=$(python3 - "$ROOT/Tarn/Resources/catalog.json" <<'PY2'
import json, sys
c = json.load(open(sys.argv[1])); ms = c["models"] if isinstance(c, dict) else c
m = next(x for x in ms if x["id"] == "qwen3.5-9b")
print(json.dumps([{"id": m["id"], "fileName": "qwen3.5-9b.gguf", "sha256": m["file"]["sha256"], "size": m["file"]["size"],
                   "installedAt": "2026-11-03T15:04:58Z", "visionFileName": "qwen3.5-9b.mmproj.gguf", "mtpHeads": True}]))
PY2
)
for tool in stage make_feature_props; do
  [[ -x $tool && $tool -nt $tool.swift ]] || swiftc -O -o $tool $tool.swift || { say "couldn't build $tool"; exit 1; }
done
[[ -x "Demo Note" && "Demo Note" -nt propwin.swift ]] || swiftc -O -o "Demo Note" propwin.swift || { say "couldn't build propwin"; exit 1; }
./stage can-record || { say "this shell has no Screen Recording"; exit 1; }
SCREEN=($(swift -e 'import AppKit; let f = NSScreen.screens[0].frame; print(Int(f.width), Int(f.height))' 2>/dev/null))
SW=${SCREEN[1]:-1470}; SH=${SCREEN[2]:-956}
say "screen ${SW}x${SH} points"

# MARK: state that must be put back
HIDDEN=""; TARN=""; REC=""; PROP=""; LOCKED=""; POINTER0=""
kill_tree() { local p=$1; for c in $(pgrep -P $p 2>/dev/null); do kill_tree $c; done; kill $p 2>/dev/null; }
restore() {
  [[ -n $REC ]] && kill -0 $REC 2>/dev/null && { kill -INT $REC 2>/dev/null; wait $REC 2>/dev/null; }
  REC=""
  if [[ -n $TARN ]] && kill -0 $TARN 2>/dev/null; then kill_tree $TARN; sleep 2; kill -9 $TARN 2>/dev/null; fi
  TARN=""
  [[ -n $PROP ]] && kill $PROP 2>/dev/null; PROP=""
  if [[ -n $HIDDEN ]]; then
    ./stage unhide ${=HIDDEN}
    local still=$(./stage still-hidden ${=HIDDEN})
    [[ -n $still ]] && { sleep 1; ./stage unhide ${=still}; still=$(./stage still-hidden ${=HIDDEN}); }
    say "restored: unhid ${HIDDEN}; still hidden: ${still:-none}"
  fi
  HIDDEN=""
  [[ -n $LOCKED ]] && rm -rf "$LOCK"; LOCKED=""
}
trap 'restore; exit 1' INT TERM
trap restore EXIT

wait_ready() {
  local t0=$SECONDS
  while true; do
    if ! ./stage locked && ! ./stage asleep && (( $(idle) >= 60 )); then return 0; fi
    (( SECONDS - t0 > 1200 )) && { say "the Mac stayed locked, asleep or in use for 20 minutes"; return 1; }
    sleep 10
  done
}

take_lock() {
  [[ -z $LOCK ]] && return 0
  for i in {1..1200}; do
    if mkdir "$LOCK" 2>/dev/null; then
      echo "feature-video (Claude, t3/feature-video-pixel-demo) pid=$$" > "$LOCK/owner"; LOCKED=1; return 0
    fi
    local pid=$(grep -o 'pid=[0-9]*' "$LOCK/owner" 2>/dev/null | head -1 | cut -d= -f2)
    if [[ -n $pid ]] && ! kill -0 $pid 2>/dev/null; then rm -rf "$LOCK"; continue; fi
    (( i % 60 == 1 )) && say "waiting for the lock: $(cat "$LOCK/owner" 2>/dev/null)"
    sleep 1
  done
  return 1
}

# Scene, time of day and the Demo Note window (title, text, x y w h) for each take.
typeset -A SCENE PHASE
for n in $ALL $SMART; do SCENE[$n]=$n; PHASE[$n]=night; done
for p in dawn day dusk night; do SCENE[sky-$p]=sky; PHASE[sky-$p]=$p; done
prop_for() {
  case $1 in
    circle) print -l -- "Message" props/message.txt $(( SW/2 - 470 )) $(( SH/2 - 230 )) 640 330 ;;
    write)  print -l -- "Draft" props/draft.txt $(( SW/2 - 390 )) $(( SH/2 - 160 )) 780 260 ;;
    quick)  print -l -- "Notes" props/notes.txt $(( SW/2 - 410 )) $(( SH/2 - 40 )) 820 360 ;;
    # reply: the message on the left, and an empty reply with the cursor in it on the right.
    reply)  print -l -- "Message" props/message.txt $(( SW/2 - 640 )) $(( SH/2 - 250 )) 620 380 "Reply" props/none.txt $(( SW/2 + 20 )) $(( SH/2 - 250 )) 620 380 ;;
    fix)    print -l -- "Draft" props/draft.txt $(( SW/2 - 390 )) $(( SH/2 - 200 )) 780 260 ;;
    talk)   print -l -- "Notes" props/none.txt $(( SW/2 - 390 )) $(( SH/2 - 230 )) 780 300 ;;
  esac
}

one_take() {
  local name=$1 scene=${SCENE[$1]} phase=${PHASE[$1]}
  # PROFILE_ROOT: somewhere outside ~/Documents for the signed copy, which macOS would otherwise
  # stop with "Tarn would like to access files in your Documents folder" (the take then hangs).
  local P=${PROFILE_ROOT:-$V}/.feature-profile-$name
  rm -rf $P; mkdir -p $P footage
  print '{"onboarded": true, "theme": "pixel", "webSearch": false, "memoryEnabled": false, "screenAsk": false, "screenAskDefaultApplied": true, "screenAskIntroShown": true, "screenRecordingAsked": true, "quickBar": true, "menuBarIcon": true, "autoUpdate": false, "typeIntroShown": true, "talk": true, "shelf": true}' > $P/settings.json
  print -r -- "$MODELS_JSON" > $P/models.json
  # Calendar and Reminders on, against made-up stores; their one-time card counts as seen.
  print '{"calendar": true, "reminders": true, "notes": false, "offered": true}' > $P/local-apps.json
  # -TarnSpeedUp on: faster answers on, and no speed timing of its own during a take.
  # -TarnFakeLocalApps YES: made-up Calendar, Reminders and Notes, never the real ones.
  local args=(-TarnDemo features -TarnFeatureScene $scene -TarnScene $phase -TarnTheme pixel -TarnOffline YES
              -ApplePersistenceIgnoreState YES -TarnSpeedUp on -TarnFakeLocalApps YES)
  [[ $scene == (sky|menubar|connectors) ]] && args+=(-TarnNoPreload YES)
  if [[ $scene == files ]]; then
    rm -rf $FILES_ROOT; mkdir -p $FILES_ROOT
    ./make_feature_props $FILES_ROOT >/dev/null
    args+=(-TarnFeatureFolder $FILES_ROOT/Downloads)
  fi
  [[ $scene == quick ]] && args+=(-TarnFeatureClip "$(<props/notes.txt)")
  local smart=""; [[ " $SMART " == *" $name "* ]] && smart=1
  if [[ $scene == talk ]]; then
    # What is "said": spoken by the Mac's own voice into a file, played in place of the microphone.
    print -r -- "$TALK_TEXT" > props/talk.new
    cmp -s props/talk.new props/talk.txt 2>/dev/null && [[ -f props/talk.aiff ]] || { mv props/talk.new props/talk.txt; /usr/bin/say -o props/talk.aiff "$TALK_TEXT"; }
    rm -f props/talk.new
    args+=(-TarnTalkFile $V/props/talk.aiff)
  fi
  if [[ $scene == shelf ]]; then
    rm -rf $FILES_ROOT; mkdir -p $FILES_ROOT
    ./make_feature_props $FILES_ROOT >/dev/null
    args+=(-TarnFeatureFolder $FILES_ROOT/Downloads)
  fi
  if [[ -n $smart && -z $SIGNED_APP ]]; then say "[$name] needs SIGNED_APP (a copy of the build signed as Tarn itself)"; return 1; fi
  local allowed=(Tarn "Demo Note" Dock "Window Server"); [[ $scene == shelf ]] && allowed+=(Finder)

  wait_ready || return 2
  take_lock || { say "lock busy"; return 2; }
  # The pointer shows in the recording: park it in the menu bar's left end, outside every shot.
  [[ -z $POINTER0 ]] && POINTER0=$(./stage pointer)
  ./stage pointer 40 12
  others=$(pgrep -x llama-server)
  [[ -n $others ]] && { say "another llama-server is running ($others); not starting"; restore; return 2; }
  local t_begin=$SECONDS
  HIDDEN=$(./stage hide)
  say "[$name] hid pids: ${HIDDEN:-none}"
  if [[ -n $smart ]]; then
    # Started by macOS itself, so it runs with Tarn's own permissions (Accessibility), not this shell's.
    open -n --env TARN_DATA_DIR=$P --env TARN_MODELS_DIR=$MODELS "$SIGNED_APP" --args "${args[@]}"
    TARN=""
    for i in {1..40}; do TARN=$(pgrep -n -f "$SIGNED_APP/Contents/MacOS/Tarn"); [[ -n $TARN ]] && break; sleep 0.25; done
    [[ -z $TARN ]] && { say "[$name] the signed copy didn't start"; restore; return 1; }
  else
    TARN_DATA_DIR=$P TARN_MODELS_DIR=$MODELS "$APP/Contents/MacOS/Tarn" "${args[@]}" > $P/stdout.log 2>&1 &
    TARN=$!
  fi
  local ok="" touched=""
  for i in {1..480}; do
    if (( $(idle) < SECONDS - t_begin - 2 )); then touched=1; break; fi
    if grep -q WANT-PROP $P/tour.log 2>/dev/null && [[ -z $PROP ]]; then
      local spec=("${(@f)$(prop_for $scene)}")
      "./Demo Note" "${spec[1]}" "${spec[2]}" ${spec[3]} ${spec[4]} ${spec[5]} ${spec[6]} 21 "${(@)spec[7,-1]}" &
      PROP=$!
      sleep 1.5; touch $P/prop.ack
    fi
    grep -q "^ERROR" $P/tour.log 2>/dev/null && break
    grep -q WAIT-RECORDER $P/tour.log 2>/dev/null && { ok=1; break; }
    kill -0 $TARN 2>/dev/null || break
    sleep 0.5
  done
  if [[ -z $ok ]]; then
    say "[$name] not ready: ${touched:+someone touched the Mac }$(grep -E '^(ERROR|INFO)' $P/tour.log 2>/dev/null | tail -3)"
    restore; return 1
  fi
  local engine=""
  for w in $(pgrep -P $TARN); do e=$(pgrep -P $w -x llama-server); [[ -n $e ]] && engine=$e; done
  [[ -n $LOCKED ]] && echo "feature-video (Claude, t3/feature-video-pixel-demo) pid=$$ tarn=$TARN engine=$engine" > "$LOCK/owner"
  local pre=""
  for i in {1..15}; do
    pre=$(./stage intruders $allowed); [[ -z $pre ]] && break
    # An app that showed itself again while Tarn was loading: hide it again (and bring it back later).
    (( i % 5 == 1 )) && { local more=$(./stage hide app.tarn.mac "Demo Note"); HIDDEN="$HIDDEN $more"; }
    sleep 0.4
  done
  [[ -n $pre ]] && { say "[$name] another window is on screen before recording ($pre)"; restore; return 1; }
  rm -f footage/feat-$name.mov
  ffmpeg -hide_banner -loglevel error -f avfoundation -pixel_format nv12 -framerate 60 -capture_cursor 0 \
    -i "Capture screen 0:none" -c:v h264_videotoolbox -b:v 40M -g 30 -pix_fmt yuv420p -y footage/feat-$name.mov &
  REC=$!
  local START=$(python3 -c 'import time; print(f"{time.time():.3f}")')
  for i in {1..100}; do [[ $(stat -f%z footage/feat-$name.mov 2>/dev/null || echo 0) -gt 200000 ]] && break; sleep 0.05; done
  echo go > $P/tour.ack
  say "[$name] recording"
  local intruded=""
  while kill -0 $TARN 2>/dev/null; do
    if [[ -z $smart ]] && (( $(idle) < SECONDS - t_begin - 2 )); then touched=1; say "[$name] the Mac was touched: stopping"; break; fi
    # Stop recording once the scene is done, while Tarn's window still covers the desktop.
    grep -q "^DONE" $P/tour.log 2>/dev/null && break
    intruded=$(./stage intruders $allowed)
    if [[ -n $intruded ]]; then say "[$name] another window came on screen ($intruded): stopping"; break; fi
    sleep 0.4
  done
  kill -INT $REC 2>/dev/null; wait $REC 2>/dev/null; REC=""
  for i in {1..10}; do kill -0 $TARN 2>/dev/null || break; sleep 0.5; done
  restore
  grep -E "^(TEXT|RESULT|ROW|APPLY|UNDO|HIT|ERROR|INFO read|OPTIONS|SENSE|TYPED|HEARD|INFO finder)" $P/tour.log | sed "s/^/   /"
  if [[ -n $touched || -n $intruded ]] || ! grep -q "^DONE" $P/tour.log; then
    say "[$name] take not usable"; rm -f footage/feat-$name.mov; return 1
  fi
  python3 - $P/tour.log $START > footage/feat-$name.marks <<'PY'
import sys
start = float(sys.argv[2])
for line in open(sys.argv[1]):
    p = line.split()
    if p and p[0] == "MARK":
        print(f"{float(p[1]) - start:.3f} {p[2]}")
    elif p and p[0] == "BOX":
        print(line.strip())
PY
  cp $P/tour.log footage/feat-$name.log
  say "[$name] done: footage/feat-$name.mov"
  return 0
}

failed=()
for n in $TAKES; do
  [[ -n ${SCENE[$n]:-} ]] || { say "unknown take $n"; continue; }
  one_take $n; rc=$?
  (( rc == 2 )) && { say "stopping: the Mac isn't free"; failed+=($n); break; }
  (( rc != 0 )) && failed+=($n)
  sleep 3
done
[[ -n $POINTER0 ]] && ./stage pointer ${=POINTER0}
say "finished; failed or skipped: ${failed:-none}"
