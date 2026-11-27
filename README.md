# MAG Batting Simulator 1.0

Everything from the plan in one build:

| Area | What it does |
|---|---|
| Ball tracking 2.1 | Picks the ball's straight flight path instead of the nearest bright blob; checks round shape, ball size and ball color; confirms hits with the bat's crack (microphone); measures the tee distance with LiDAR |
| Ballpark | 3D Smoky Mountain ballpark (day / sunset / night), USSSA fences per kid, ball flight with air drag, home run fireworks, scoreboard |
| Big screen | Plug in HDMI (or AirPlay) and the ballpark goes full screen on the TV/projector while the phone keeps the camera. No TV yet? Use the **Field** tab on the phone |
| Kids | Profiles with emoji or photo, color, bats, birthday → USSSA age group |
| Fun | Announcer, crowd, badges, Home Run Derby, Target Zones, Beat Your Best, team mode with automatic hitter rotation |
| Coaching | Slow-mo replay, swing analysis with skeleton and notes, drawing tools, side-by-side compare, save to Photos, progress charts, spray chart, session summary |
| Setup | First-launch guide (what you need, garage diagram, permissions, add players), then a 5-step Setup wizard; light check; heat protection |
| Look | MAG app icon, app named "MAG Batting Simulator" |

---

## 1. Update the code on GitHub

1. Open your `batting-sim` repo → **Add file → Upload files**.
2. Drag in everything from this `batsim` folder (`.github`, `BatSim`, `project.yml`, `README.md`).
3. **Commit changes.**
4. Your repo still has an old `BatSim/ContentView.swift` from Phase 1–2. You can leave it: the build skips it automatically. (Or delete it on GitHub to tidy up.)

## 2. Build (free, as many times as needed)

- Watch the **Actions** tab. Green check → download **BatSim-ipa**.
- **Red X → don't install anything.** Open the run → **build** → **Build (unsigned)**, copy the lines that say `error:` and send them to Claude. Fixing build errors costs nothing; only installing on the phone uses an Apple slot.

## 3. Install

Same as before: Sideloadly → drag in **BatSim.ipa** → Start. Keep the same Apple ID and don't turn on "change bundle ID", so it replaces the existing app instead of using a new slot.

First launch asks for **Camera**, **Microphone** (bat crack), and later **Photos** (only when you save a clip).

---

## 4. First-time setup in the garage

The app now walks you through this on first launch (and again any time from **Settings → Show the first-time guide**). In short:

1. **Players** tab → **Add player** for each kid: name, avatar, bats, birthday (sets the USSSA age group, or pick one).
2. **Hit** tab → **Setup** (yellow button). Walk through the 5 steps:
   1. Place the tripod: 6–8 ft from the tee, opposite the hitter, lens at tee height, something dark behind the tee
   2. Check the light
   3. Set the tee: ball on the tee → **Tap the ball now** → tap the ball on screen
   4. Measure the distance with LiDAR (the camera pauses for a few seconds)
   5. Test swing
3. Tap a kid's name at the top to make them the batter.

## 5. Hitting

- Wait for green **READY**, then hit. No buttons between swings.
- The hit shows on the right: outcome, speed, launch angle, direction, distance.
- **▶︎ Replay** for slow-mo, **🦴 Analyze swing** for the skeleton and coaching notes.
- **Games** → Free hitting, Home Run Derby, Target Zones, Beat Your Best.
- **Settings** → team mode (auto-rotate hitters every N swings), announcer and crowd, time of day, park name.
- **Progress** → charts, spray chart, badges, recent hits (tap to replay), **End session & summary**.

## If tracking acts up

| Problem | Try |
|---|---|
| "Ignored: no bat sound" on real hits | Settings → turn off **Confirm hits with the bat sound** (or the garage is noisy) |
| Hits not detected | Re-run **Set tee** (tripod moved?); dark backdrop behind the tee; more light |
| Wrong ball picked / jumpy path | A bright or white ball against a dark background works best. **Optic-yellow baseballs** make it much more reliable; re-do **Set tee** with the new ball so it learns the color |
| Image flickers | Some LED lights flicker at 240 fps; try shutter 1/500 (slider icon, bottom right) |
| Phone gets hot | The app drops to 120 fps automatically; a small clip-on fan helps |

Send screenshots of a bad replay (the red circles show what it tracked) and Claude can tune it.
