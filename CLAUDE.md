# CLAUDE.md

Working notes for agents (and humans) on Castle DOOM: a Doom WAD port to
Castle Game Engine (CGE) in Object Pascal (FPC). Read `docs/ARCHITECTURE.md`
for how the code works; this file is about *working on it*.

## What this is

- Freedoom Phase 1/2 WADs in `data/wads/` are read directly; textures,
  sprites, sounds and music are decoded from the WAD at runtime and served to
  the engine through custom URL protocols (`doomgfx:`, `doomsfx:`, `doommus:`).
- Map geometry is generated as X3D nodes (`DoomGeometry`), things are billboard
  sprites (`DoomActors`), gameplay runs at 35 tics/s in `DoomWorld`.
- Music is OPL3 emulation: Nuked OPL3 (LGPL) is **not in the repository**;
  `tools/build_nuked_opl3.sh` downloads it at a pinned commit and builds the
  shared library into `data/lib/` (gitignored; CI runs the script in every
  package job and the autotest job). Without it the built-in FM model plays
  (and always on the web). Keep it that way: no LGPL code compiled in.
- Published at https://github.com/mariuz/castle-doom (MIT), web build at
  https://mariuz.github.io/castle-doom/ (GitHub Pages), native packages on the
  Releases page (built by CI on `v*` tags).

## Build and run (Windows, this machine)

CGE 7.0-alpha.3 snapshot with bundled FPC 3.2.2 is installed at
`C:\castle-engine` but is **not on PATH**. Use PowerShell from the project
root (`C:\Users\User\castlegamedoom`; the path must stay short, see pitfalls):

```powershell
$env:PATH = "C:\castle-engine\bin;C:\castle-engine\tools\contrib\fpc\bin;" + $env:PATH
castle-engine compile --mode=release      # or --mode=debug (range checks, slow music)
.\castle-doom.exe
```

Local sound needs `OpenAL32.dll` and `wrap_oal.dll` from `C:\castle-engine\bin`
next to the exe (they are copied already, gitignored). `castle-engine package`
bundles them for distribution.

Linux/macOS: install CGE, then the same `castle-engine compile`. Web:
`castle-engine compile --target=web` needs FPC main branch with the
`wasm32-wasip1` cross-compiler and Pas2js; the CI workflow
`.github/workflows/web.yml` shows the exact recipe (it builds them from source).

## Build and test in a Linux cloud container

No CGE there by default, but it builds: `apt-get install -y fpc libgtk-3-dev
libgtk2.0-dev libopenal1 libpng-dev xvfb`, `git clone --depth 1 --branch
snapshot https://github.com/castle-engine/castle-engine.git <dir>` (keep it
outside the repo, e.g. the scratchpad), then from inside `<dir>` run
`./tools/build-tool/castle-engine_compile.sh` (it needs `castle-fpc.cfg` in the current directory),
then from the project root `CASTLE_ENGINE_PATH=<dir> <dir>/tools/build-tool/castle-engine
compile --mode=release` (delete the stray `link*.res` it leaves). Autotests
run under `xvfb-run -a -s "-screen 0 1280x800x24" ./castle-doom --autotest ...`
(software GL, about 12 FPS, no sound); the log goes to stdout.

## Android package (Docker, also in the cloud container)

CGE's image `kambi/castle-engine-cloud-builds-tools:cge-unstable` (about
18 GB unpacked) has FPC's Android cross-compilers, the SDK and the NDK;
CI's `build-android` job runs `castle-engine package --os=android
--cpu=aarch64 --mode=release` in it. In the cloud container start
`dockerd` first, and since containers neither reach the agent proxy nor
trust its CA, run with `--network host -e HTTPS_PROXY -v
/root/.ccr:/ccr:ro`, import `/ccr/agent-proxy-ca.crt` into a copy of the
JDK's `cacerts` with `keytool` and point Gradle at it and the proxy
through `JAVA_TOOL_OPTIONS` (`-Djavax.net.ssl.trustStore=...
-Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=PORT`); keep `/root/.gradle`
on a mounted directory, because Maven Central answers 429 to the first
burst and a second run finishes. Without `AndroidSigningProperties.txt`
the APK is debug-signed (`castle-doom-X-android-debug.apk`);
`--package-format=android-app-bundle` makes the `.aab` (CI builds both). Inspect it
with the image's `aapt2 dump badging` and `apksigner verify`; there is no
emulator here (no KVM), so it is only run on real devices.

## Testing without watching the window

`tools/run_autotests.py EXE OUTDIR [test...]` runs the regression suite
(the CI `autotest` job does exactly this under `xvfb-run`): each test in
its own `XDG_CONFIG_HOME`, failing on exceptions, missing log lines or
wrong save contents. Add a test there when a feature gets a demo recipe
below. It then compares the screenshots listed in `GOLDEN` with
`tools/golden/` (row `golden`; needs Pillow, CI installs `python3-pil`).
A change that alters one of those pictures on purpose needs new
references: download CI's `autotest-output` artifact of the change
(`gh api repos/mariuz/castle-doom/actions/runs/RUN/artifacts`, then
`.../actions/artifacts/ID/zip`), unzip it and run `python3 -c "import
sys; sys.argv=['x']; sys.path.insert(0,'tools'); import run_autotests as r;
r.golden_compare('DIR', update=True)"` (or the harness with
`--update-golden`), so the references stay CI's own rendering; a local
xvfb run matches them too. Screenshots of moving scenes need
`--fixed-step` in the test's extra arguments (or the test's name in the
harness's `FIXED_STEP` set; each frame then advances exactly one tic
and the random seed is fixed, so two runs agree; the waits take about
3x longer in real time under software GL). Every screenshot the suite
takes is in `GOLDEN` now except `icon-of-sin_1.png` (the brain's spawns
draw random numbers other code shares, so CI saw other monsters than a
local run): a new test's screenshots belong there too, after two runs
agree, here and in CI.

Unit tests (FPCUnit, no window, about 20 s, 68 cases) cover the parsers,
every node format, the line grid, Boom's generalized types, scrollers, friction, translucency, random maps, the map editor's data, node builder and exports, and both music synthesizers:
`castle-engine simple-compile tests/castle_doom_tests.lpr` then
`tests/castle_doom_tests --all --format=plain` from the project root (exit
code 1 on a failure; CI runs them before the autotests). The node-format
cases read `tools/testdata/nodes/*.wad` (gitignored): generate them once
with `python3 tools/make_znodes.py tools/testdata/nodes/` and `python3
tools/make_glnodes.py tools/testdata/nodes` (needs `glbsp`), else they
print "skipped". A stale `castle-engine-output/compilation/.../*.ppu` can
make the test build miss a changed unit interface: delete it (the
test build finds the game's units through those files, so compile the
game first). Add a case
there when changing `DoomWad`, `DoomMap`, `DoomMusic`, `DoomStates` or `DoomDehacked`.

The autotest harness is the main verification tool; use it after every change:

```powershell
.\castle-doom.exe --autotest E1M1 C:\TMP\sp\shot --demo "G:480:712,A:0,U,W:1.5,F:1.5,S,T:180,S,X,S,Q"
.\castle-doom.exe --autotest MAP01 C:\TMP\sp\d2 --demo "W:0.5,S,E,W:1,S,U,W:1,S,N,W:1,S,Q"
.\castle-doom.exe --autotest MENU C:\TMP\sp\m          # title screen screenshot
.\castle-doom.exe --autotest MENUKEYS C:\TMP\sp\k --menukeys "E,E,D,E" --demo "W:1,S,Q"
.\castle-doom.exe --autotest E1M1 C:\TMP\sp\n -skill 5 --demo "Y,D,W:25,Q"   # grep Respawn:
```

Menu screenshots: `MENU`, `MENUEPISODE`, `MENUSKILL`, `MENUNIGHTMARE`,
`MENULOAD`, `MENUOPTIONS`, `MENUCONTROLS`, `MENUDOOM2` save `<prefix>_<name>.png`.
`MENUKEYS` drives the Doom menu with `--menukeys` (U up, D down, E enter,
X escape, Y / N, S screenshot); the game it starts then runs `--demo`. Mouse
hover is disabled in menu autotests (the real cursor over the window would
move the selection). `-skill N` is Doom's 1..5; the log prints `Skill: Skill N`
and `Things: ... N monsters` (E1M1: 17 / 29 / 46 for skills 1-2 / 3 / 4-5).

Script commands: `F/B/L/R:sec` move, `T:deg` turn, `A:deg` absolute angle,
`G:x:y` go to Doom coordinates, `U` use, `X` fire, `E` exit level, `N` next
map, `K` give all weapons/ammo/keys, `C:n` select weapon n (1 fist, 2 pistol,
3 shotgun, 4 chaingun, 5 rockets, 6 plasma, 7 BFG, 8 chainsaw, 9 SSG),
`M` toggle automap, `I` reveal all map lines, `Z:f` zoom automap by f,
`V` force infighting (nearest other species), `D` kill all monsters (boss
triggers; grep the log for `Infight:` and `BossDeath:`), `Y` god mode,
`P:type:dist` spawn an awake monster (THINGS type) dist units in front
(e.g. `Y,P:3001:250,D,W:2,P:64:200` raises an imp with an Arch-vile; grep
`PainSkull:`, `Raise:`, `VileAttack:`),
`S` screenshot, `W:sec` wait, `Q` quit. Then read the screenshots (PNG)
and the log at `%LOCALAPPDATA%\castle-doom\castle-doom.log` (grep for
`Warning|Exception|Load:|Music|AutoTest`). Useful E1M1 spots: player start
(-416, 256); door at x=544..560, y=680..744 (stand at 480,712 facing angle 0);
WR lift square 64..192 x 192..320 (stand at 0,256 facing 0 and walk).

Player messages are logged as `Message:`; E1M1 pickups for a quick check:
`Y,G:416:864,W:0.3,G:2192:576,W:0.3,Q` gives "Picked up some shotgun
shells." and "Blue passcard secured!" (Freedoom's BEX strings). Menu
screenshots also take `MENUQUIT` (the quit question).

Lighting (`DoomLighting`): `DIM` toggles light diminishing (the `F` key),
`INVUL[:tics]` gives invulnerability (inverted greys), `AMP[:tics]` the
light amplification visor (colormap 1); `INVUL:1` / `AMP:1` end them. `Y`
is a separate god mode flag now, so god-mode screenshots keep normal
colours. Fire (`X`) and screenshot after `W:0.03` to see the flash light.
The light goes through the real `COLORMAP` (log `Graphics: Palette lookup
images made`); `PALMAP` toggles back to the old multiply, so
`W:0.5,S,PALMAP,W:0.3,S` gives a before / after pair.
Comparing several screenshots is easier as one grid image (PIL in Python).

`SHOTS` in a demo logs every player shot (`Shot:` angle, slope, range,
what it hit). Autoaim checks on E1M1: `Y,SHOTS,P:3001:300,W:0.3,X` hits an
imp ahead (slope about -0.025); from the lift, `Y,SHOTS,G:160:256,A:0,W:0.3,
P:3001:300,W:0.1,X` aims down at slope -0.26; from (-200, 256) the same imp
is hidden by the lift's edge and nothing is aimed at (Doom does the same).
`SHOTS` also logs melee turns (`Turn:`): `Y,K,SHOTS,C:1,W:1,A:0,P:3001:55,T:12,X`
punches an imp 12 degrees aside and turns onto it; `C:8` saws instead.
It logs knockback too (`Push:`): `K,SHOTS,C:5,W:1,A:180,W:0.3,X,W:1.5,S`
fires a rocket into the wall behind the start and the player ends near
(-350, 256). Crushed corpses log `Crush:`; a zombie killed in the E1M1 door
is squashed when it closes: `Y,G:480:712,A:0,U,W:1.5,CORPSE:3004:72,W:7,Q`
(`CORPSE:type:dist` spawns and kills in one frame; `P` then `D` lets the
monster walk out of the doorway first when frames are slow).

`SIGHT` in a demo logs, for every monster within 2500 units, the 2D and
3D line of sight to the player and the REJECT bit (`Sight:` lines).
`INVIS` in a demo gives partial invisibility (the weapon turns to fuzz);
`P:58:180` spawns a spectre to look at (both use Doom's `fuzzoffset`
specks; the `fuzz` autotest takes one screenshot of each).

Gibs: `D` deals 100000 damage, so it gibs every zombie, sergeant, imp and
SS (grep `Gib:`); `Y,P:3005:350` from the lift top (`G:160:256,A:0`) shows a
cacodemon rising out of the pit, and `D` then drops its corpse.

In the game, Esc -> Options -> Video is a text-drawn page of
`DoomMenu` (`mpVideo`; items named `T:...` are drawn in the HU font):
`KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER`
reaches it (autotest `video-menu`).
Video options (`GameSettings`, also in `settings.json`): `FOV:deg`,
`UISCALE:percent`, `RENDERSCALE:percent`, `FULLSCREEN`, `VSYNC` and
`FPSCAP:n` (0 = no cap) in a demo
change and save them like the title screen's Options panel (log
`Settings: Video: field of view 110, window, UI scale 150%, render scale
50%`; autotest `video-settings`). The render scale only acts in the
browser, through the page patch `tools/patch_web_page.py` (test it on a
downloaded `web-site` artifact: `castleDoomSetScale(50)` in the console
logs `Drawing buffer width/height changed`).
Key bindings (`GameSettings.Keys`, `settings.json`'s `keys`):
`BIND:action:key` (action as in the JSON: `forward`, `fire`, `use`...;
key as `KeyToStr` names it: `F`, `Space`, `Up`) and `RESETKEYS` in a
demo, logged as `Settings: Keys: forward W / Up; ...`; `KEY:name` now
presses any key by that name. `MENUCONTROLS` screenshots the Controls
page after binding Q to Use (autotests `controls-page`, `key-bindings`),
`MENUCONTROLSHOTKEYS` its third page (Movement / Weapons / Hotkeys)
after binding K to light diminishing. The weapon keys and hotkeys are
actions too (`weapon1`..`weapon7`, `nextWeapon`, `prevWeapon`,
`lightDiminish`, `mouseLook`, `music`, `help`, `grid`, `revealMap`,
`nextMap`, `prevMap`, `screenshot`, `quickSave`, `quickLoad`, `stats`, `gamma`, `photo`, `editor`):
`BIND:weapon5:Q,KEY:Q` selects the rocket launcher (autotest
`hotkey-bindings`, unit test `TestKeyBindings`). Each action also has
one mouse binding (`GameSettings.Mouse`, `settings.json`'s `mouse`:
Left, Middle, Right, Button4, Button5, WheelUp, WheelDown; defaults
fire Left, nextWeapon WheelUp, prevWeapon WheelDown): `MBIND:action:button`
binds and `MOUSE:button` clicks through `Press` (log `Settings: Mouse:
fire Left; ...`; autotest `mouse-bindings`; the Controls page's third
column catches the next click in `TViewMenu.PreviewPress`).
Level statistics: `KEY:L` toggles the overlay (`Settings.ShowStats`,
`settings.json`'s `showStats`; log `Stats: Overlay shown`); each level's
end stores its best time per WADs, map and skill (`bestTimes`, keys
like `freedoom1.wad E1M1 skill 3`; log `Stats: ... time 0:02, a new
best` or `best 0:02`), shown on the intermission under TIME / PAR
(autotest `level-stats` with goldens, unit test `TestBestTimes`).
Gamma: `KEY:F11` steps `Settings.Gamma` 0..4 (`settings.json`'s
`gamma`, the `gamma` action; Doom menu Options -> BRIGHTNESS slider);
log `Settings: Gamma 2 (exponent 0.625)` and `Message: Gamma correction
level 2`. The shader's `doom_gamma` is `TDoomLighting.GammaExponent`
(autotests `gamma` with goldens and `gamma-menu`, unit test `TestGamma`).
Closed captions: `CAPTIONS` in a demo toggles `Settings.Captions`
(`settings.json`'s `captions`; Doom menu Options -> Sound Volume ->
CAPTIONS, also on F4's page); the log says `Caption: Door opens, ahead (DSDOROPN)` per line
shown (only while on). Monster names come from the `CC_*` strings
(Freedoom: `Serpentipede sees you, left`). Autotests `captions` (goldens)
and `captions-menu`, unit test `TestCaptions`.
Dynamic lights: `DLIGHTS` in a demo toggles `Settings.DynamicLights`
(`settings.json`'s `dynamicLights`, Options -> Video -> DYNAMIC LIGHTS);
the log says `Lights: 8 dynamic lights: 6 lamps, 2 shots, explosions
and flashes` whenever those counts change (E1M1's start sees six of its
COLU lamps). A rocket from the E1M1 start:
`DLIGHTS,Y,K,C:5,W:1,A:0,W:0.3,X,W:0.3,S` (the shot leaves a few frames
after `X`); the lamps at (160, 864) and (480, 864):
`DLIGHTS,Y,G:416:864,A:180,LOOK:-15,W:0.5,S` (autotests
`dynamic-lights`, `dynamic-lights-menu`, `lamp-lights` and
`options-dynamic-lights` (`--autotest MENUDLIGHTS`, the title screen's
button) with goldens, unit test `TestDynamicLights`). A test that toggles a saved
setting needs a fresh config directory (the harness gives one).
Photo mode: `PHOTO` in a demo (or `KEY:O`, the `photo` action) pauses
the world and frees the camera (`F:sec` flies where it looks, `LOOK:deg`
tilts); the log says `Photo: Photo mode on at (-416, 256, 40), the game
is paused` and `Photo mode off, back at the player`. Autotest
`photo-mode` (goldens; its saves check the player's place and the tics).
Inside it `KEY:E` lets the game run (`Photo: The game runs`),
`KEY:Plus` / `KEY:Minus` zoom (`Photo: Field of view 85`) and `KEY:[` /
`KEY:]` tilt (`Photo: Tilt -5`); the pad's Y is `PADDOWN:Y,PADUP:Y` and
the touch PHOTO button `TDOWN:1:0.80:0.92,TUP:1` (autotests
`photo-controls`, `photo-touch` with goldens).
Settings (`GameSettings`, `settings.json` next to the saves; the log
prints `Settings:` when one is loaded): `VOL:sfx:music` sets both volumes
like the F4 menu (and saves them), `SOUNDMENU` opens that menu for a
screenshot. Autotests load the settings too, so delete the file after
testing volumes.

Save transfer: `--export-saves FILE` / `--import-saves FILE` write or
read the bundle and quit (they still open a window, so use `xvfb-run` in
the cloud; `Save: Exported N files`). The home page's "Your saves" JS
(`pages/index.html`) is tested with the preinstalled Playwright
(`require($(npm root -g)/playwright)`, Chromium) against
`python -m http.server` in `pages/`: seed localStorage with keys
`castle-doom:castle-config:/save1.json`..., click export, `setInputFiles`
the import.

Texture memory: each map load logs `Graphics: Freed N textures and flats
of earlier levels (K KB); ... cached`; walk maps with `N` and come back
with `LOAD:n` to check that released textures (and animated flats) return.

Freedoom Phase 2 on demand (the web build has only Phase 1 in its data):
`--wad-base-url http://127.0.0.1:PORT/` makes the desktop fetch
`freedoom2.zip` from there like the browser does from the page's
directory (log `WAD: Downloading` / `Downloaded` / `Loaded
freedoom2-zip:/freedoom2.wad`); the `phase2-download` autotest serves it
from a local HTTP server.

Menus: `MENUTITLE` (title pages without the menu) and `MENUREADTHIS`
(F1) are menu screenshots too; the other `MENU*` open the menu first.
In a game, `KEY:name` presses UP / DOWN / LEFT / RIGHT / ENTER / ESCAPE /
BACKSPACE / F1..F4 through `Press`, e.g. `KEY:F2,KEY:DOWN,KEY:ENTER,KEY:ENTER`
saves slot 2 from Doom's save page (the first Enter starts editing the
name, the second keeps it); `TYPE:text` types characters (no commas).

Pause / pointer lock: `UNLOCK` does what the browser's Esc does (cancels
the pointer lock, so Doom's menu opens over the paused game; log
`PointerLock:`), `RESUME` closes it like Esc or a click beside it. The save's `tic` must not move while paused.

Crash reports: `CRASH` in a demo raises a test exception; on the
desktop `GameCrash` logs `Warning: Crash: Castle DOOM ... stopped on an
error:` with the last log lines (a 100-line ring buffer), saves it as
`crash-report.txt` in the config directory (log `Crash: Report saved
to`) and exits with code 1 in autotests (else it copies the report to
the clipboard and shows a continue / quit dialog; autotest
`crash-report`). In the browser `play/?map=E1M1&demo=W:2,CRASH` stops
the program and the page shows the `castle-doom-crash` overlay with the
last 200 console lines and a `castle-doom-crash-copy` button (test it
with Playwright on a page holding `CRASH_NEW` from
`tools/patch_web_page.py`, granting `clipboard-read`).
Offline web build: `pages/sw.js` (service worker; the play page
registers it through `tools/patch_web_page.py`). Test it on a `web-site`
artifact with `pages/index.html` and `pages/sw.js` copied in (the CI
artifact already has them): load `play/?map=E1M1` with Playwright, wait
for `navigator.serviceWorker.ready`, `context.setOffline(true)`, then
`play/?map=E1M2` must log `Load: E1M2`. Installable: `pages/manifest.webmanifest`
and `pages/icon-*.png` (`tools/make_web_icons.py`); check with a CDP
session's `Page.getInstallabilityErrors` (an empty list) on both pages.

`CLICKPROMPT` shows the browser's "click to look around" prompt in an
autotest (it is hidden in autotests otherwise). Gamepads (`GameGamepad`)
log `Gamepad: Controller N: name` at startup (and on the web whenever the
pad list changes); there is no controller in the cloud container, so the
desktop mapping is only read, and the unit test `TestWebPadMapping` feeds
a fake browser pad through `ApplyWebPads`. The web build polls
`navigator.getGamepads()` itself (log `Gamepad: Browser Gamepad API`);
Playwright can fake a pad with `page.addInitScript` replacing
`navigator.getGamepads` by a function returning `[{id, connected: true,
mapping: 'standard', axes: [...], buttons: [{pressed, value}, ...]}]`
(a time-driven script: e.g. the right trigger pressed after 15 s with
demo `Y,SHOTS` logs `Shot:` lines, Start opens the menu). The Web
workflow builds every branch; download its `web-site` artifact
(`gh api repos/mariuz/castle-doom/actions/artifacts` works here, `gh run`
does not), unzip it into an empty directory, serve it with `python3 -m
http.server` and point Playwright at `play/?map=...`.
Gamepad bindings (`GameSettings.Pad`, `settings.json`'s `pad`):
`PADBIND:action:button` (`fire`, `use`, `automap`, `nextWeapon`,
`prevWeapon`; buttons A, B, X, Y, LB, RB, LT, RT, LS, RS, DPadUp...,
View) and `PADDOWN:button` / `PADUP:button` (held, with a press event
for non-triggers) in a demo; the log says `Gamepad: RT: fire` per
press. `MENUCONTROLSPAD` screenshots the Controls page's gamepad half
(autotests `gamepad-bindings`, `controls-pad`).
Touch controls (`GameTouch`): `--touch` (or `TOUCH` in a demo) shows
them on the desktop, where the mouse is one finger; `TDOWN:id:x:y`,
`TMOVE:id:x:y` and `TUP:id` place fingers (x, y fractions of the
window, y up): the stick takes the left 40%, FIRE is at about
`0.904:0.388` and MENU at `0.955:0.92` in a 16:9 window (log `Touch:
Button ...`; autotest `touch-controls`, unit test `TestTouchControls`).
`TOUCHLAYOUT:left|right` and `TOUCHSIZE:75..150` (`settings.json`'s
`touchLeftHanded`, `touchSize`; the Controls page's Touch mode,
`MENUCONTROLSTOUCH`) mirror the stick and buttons (MAP and MENU stay
top right) and scale them; at left / 125% FIRE is at `0.12:0.44`
(autotests `touch-layout`, `controls-touch`, both with goldens).
`TOUCHPOS:button:x:y` (`fire`, `use`, `prevWeapon`, `nextWeapon`,
`automap`, `menu`; fractions, y up; `TOUCHPOS:fire:reset`) places a
button and `TOUCHOPACITY:25..100` fades them (`settings.json`'s
`touchButtons`, `touchOpacity`; autotest `touch-places`). In touch mode
typing a save name logs `Keyboard: On-screen keyboard shown for "..."`
and `... hidden` (Android's keyboard service; autotest `touch-keyboard`). The layout
editor (Controls -> Touch -> Edit..., `TViewMenu.ShowTouchEditor`) is a
`TDoomTouchControls` with `Editing` on: `MENUTOUCHEDIT` drags FIRE to
the middle (autotest `touch-edit`, log `Settings: Touch: ..., fire at
0.500 0.500`).
In the browser the page script (`tools/patch_web_page.py`) tracks the
fingers; Playwright tests them with `hasTouch: true` and CDP
`Input.dispatchTouchEvent` (several touch points at once).

2D queries (sight, moves, missiles, hitscans, crossings, use) take
their candidate lines from `TDoomMap.LinesInBox` / `LinesNearSegment`
(a 128-unit grid, ascending line order); a new linedef scan in the
simulation should too. MAP12 of Phase 2 (7245 lines) with its monsters
awake: `-skill 4 --demo "Y,X,W:1,X,W:12,PERF,Q"` logs `actors` about
1 ms per tic (7.8 before the grid). MAP11 (835 actors) with the same
demo logs about 1.35 ms (2.3 before new sprite shapes were added to
their scenes once a frame); to find where a tic goes, wrap parts of
`TicActors` in `CastleTimeUtils.Timer` / `TimerSeconds` sums logged
every 350 tics (temporary code: the timers themselves roughly double
the total).

Profiling: `PERF` logs a `PerfView:` line at once (also every 10 s): our
per-frame costs, CGE's FPS (`only render` = without display waits) and the
last frame's render statistics (shapes, scenes, draw calls). `NOSPRITES`
and `NOMAP` toggle the things' batch scenes / the map geometry to see what
each costs, `PALMAP` the palette lookup. E1M1 at `G:480:712,A:0` draws
about 56 shapes: 21 map (one per chunk and atlas page; `--no-atlas` gives
the old 151, one per texture per chunk) and 35 sprites (the 104 visible
quads merged per texture and light group by `TSpriteBatch`; before it
they were 104 in 104 scenes). The log's `Atlas:` lines give the page
count and sizes (E1M1: 150 images, one 2048x1024 page; `, mipmapped`
when the shaders are upgraded to GLSL 1.40 / 3.00 es, so the atlas
samples its mipmaps with `textureGrad`; `--no-atlas-mipmaps` for the old
unmipmapped look). `SPRITESTATS` logs how many sprites are shown and how many
distinct texture|light group|kind combinations they have (the sprite
draw calls if all were in view: 208 and 87 on E1M1).
`CASTLE_DOOM_LOG_SHADERS=1` logs every shader compile and link; during
play the count must stay at the level's initial ~70 (it grew by 7 a
second with CGE's dynamic batching, which is why the sprites are merged
by the game). In the browser the same runs through the
page URL: `play/?map=E1M1&demo=G:480:712,A:0,W:30,PERF` (`S` only logs,
`Q` ends the demo; `warp=` and `skill=` work too). A headless Chromium with
SwiftShader (Playwright, `--use-angle=swiftshader`) loads the live page in
the cloud container; its software GL exaggerates fill cost, so trust the
draw-call counts and a CDP CPU profile (wasm vs JS glue time), not its FPS.

`LOOK:deg` pitches the view (negative looks down), for sky and floor
screenshots.

The play view's 2D layer is `data/play.castle-user-interface` and the
menu view's screen `data/menu.castle-user-interface` (CGE editor
designs: drawing order is the children's order, anchors are
`HorizontalAnchorParent/Self` + `TranslationPersistent`, a button's
handler is assigned in code); `CreateUi` / `TViewMenu.Start` take the
controls by name with `DesignedComponent` and wire the WAD graphics and
the handlers. A new control must be registered (`RegisterSerializableComponent`
in its unit's `initialization`) or the design will not load, and a
design-time class needs a `Create(AOwner)` constructor that works without
a WAD. `editor_units` in the manifest lists those units; on Windows,
"Project -> Restart Editor (With Custom Components)" in the CGE editor
builds an editor that shows them (CI does not build the editor). Check a
layout change with a before / after screenshot comparison (PIL
`ImageChops.difference`): the HUD must stay pixel-identical except the
face and the scene behind the help panel, and the `MENU`, `MENUOPTIONS`
and `MENUTITLE` screenshots entirely.

`--autotest MAPCOMPONENT prefix` loads `data/mapcomponent.castle-user-interface`
(a viewport with a camera and a `TDoomMapTransform` on E1M1, the "Doom
Map" editor component), moves the camera to the player start and saves
`prefix_design.png` (autotest `map-component`; the log says `DoomMap:
E1M1 from ...: 182 sectors, 209 things shown`). The component builds in
its first `Update`, so a view must wait for `Built` before using
`StartEye`; a design's viewport needs a camera (`"Camera": "Camera"`
referencing a `TCastleCamera` child of `Items`), else `Viewport.Camera`
is nil.

The engine's inspector: `INSPECTOR` in a demo sends F8 (`W:1,INSPECTOR,
W:1.5,S` screenshots it; autotest `inspector`; the log says `Inspector:
Opened` / `Closed`, mouse look is off while it is open). In the
browser, Playwright's `page.keyboard.press('F8')` after
`canvas.focus()` opens it (`page.screenshot` captures the page; the
game's own `S` cannot). A page URL with `map=` and no `demo=` is a
plain game on that map (like `warp=`). F8 works in release builds
only because `GameInitialize` sets `TCastleContainer.InputInspector.Key`
(CGE registers it in `InitializeDebug`, debug builds only). Keep the tree
readable: new scenes and transforms get a `Name` (owner-less components
need no unique names; owned ones must be unique per owner), new actor or
world state worth seeing goes into the `published` properties of
`TDoomActor` or `TDoomWorldStatus` (read-only getters are fine), and
things belong under the `Things` group, map scenes under `Map`.
Debug drawing (`GameDebugDraw`, the `Debug` group under Items):
`DEBUG:subsectors|blocking|actors|shots|all|off` toggles wireframes of
the subsector polygons (cyan), the blocking lines at floor and ceiling
(red), the actors' boxes (yellow) and the player's last 16 hitscans
(`TDoomWorld.ShotTrail`), drawn in front of the map (`rlFront`); the
inspector's Exists checkboxes on `DebugSubsectors`... do the same (log
`Debug: subsectors shown (2817 segments), ...` on E1M1; autotest
`debug-draw` with goldens).
`SELECT` in a demo selects the thing under the crosshair in the
inspector (what its F9 "Transform" auto-select does), `SELECT:name` one
by name (log `Select: TROO_12: TROO, state chase, 60 health, action
A_Chase, ...`); a new map scene that should not block that ray needs
`Pickable := false` (a scene without `PreciseCollisions` is hit by its
whole bounding box). `--profile` turns on CGE's profiler (each map load
logs its stage tree; `PROFILE` in a demo logs the summary); autotest
`select-thing`.

Sector specials: `LINE:n[:special]` activates linedef n (as another
special with the same tag if given; `Line:` log). MAP05's donut:
`Y,G:-64:408,A:-90,W:0.3,U,W:9,SAVE:2` (grep `Donut:`; sectors 54 and 53
end at floor 0, 53 in GRASS1). MAP04's slow crusher with a barrel under
it (`P:2035:192` from the south; a god-mode player under it is flaky: the
camera's collision with the ceiling depends on the frame rate), stopped
and resumed:
`Y,G:704:1600,A:90,W:0.2,P:2035:192,W:0.1,LINE:269,W:2,SAVE:3,LINE:269:74,W:2,SAVE:4,LINE:269,W:2,SAVE:5`
(sector 82's ceiling and mover speed 0.125 in the saves). Reading a save's
JSON (`sectorFloor`, `sectorCeiling`, `movers`) is the easy way to check
heights.

Monster wake-up: grep `Wake:` (sprite, position, `saw` / `heard` /
`heard and saw (ambush)`) and `Noise:` (sectors a new shot reached). On
E1M1, `Y,X,W:1,G:480:712,A:0,U,W:1.5,X,W:2,Q` gives 38 sectors from the
start (the two ambush zombies wake) and then 60 beyond the door.

Screen melt: the log says `Wipe: Melt started` / `Melt done`. Five `U`
presses already finish an intermission (and load the next map), so take
melt screenshots right after them: `E,W:2,U,U,U,U,U,W:0.2,S,W:0.2,S`.

Finales: `E` exits the level, `U` presses a key on the intermission /
finale. `--autotest E1M8 p --demo "E,W:4,S,U,W:0.5,S,U,W:0.5,S,Q"` shows
the typing, the full text and the CREDIT picture; E3M8 with `E,W:1,U,W:0.3,U,W:35,S,Q`
the bunny with THE END; MAP30 with `E,W:1` and five `U,W:0.3` reaches the
cast call. Do not press `U` on the last screen of a game-ending finale in a
script: it returns to the title and the demo (and `Q`) stops running.

Monster teleports: MAP07 has a room of monster-only 126 lines in open
space; `--autotest MAP07 p --demo "Y,G:-1089:1064,A:189,P:3001:150,W:3,S,Q"`
spawns an imp that walks over one; grep `Teleport:` (it lands at
(-1312, 256)).

Icon of Sin: `--autotest MAP30 prefix --demo "Y,G:-2208:3000,A:90,W:12,S,D,W:4,Q"`
puts the player in the arena facing the face; grep `BrainAwake:`,
`BrainSpit:`, `BrainSpawn:`, `BrainDeath:` (`D` kills the brain too, and the
level exits 120 tics later).

Save games: `SAVE:n` / `LOAD:n` (0 = quick save) and `MENU:1|2|0` in a demo
script, `-loadgame N` on the command line (works with `--autotest X prefix`
for screenshots). Files: `%LOCALAPPDATA%\castle-doom\save1..6.json`,
`quicksave.json`; log lines start with `Save:` ("restored N actors, M
movers"). A good round trip on E1M1:
`K,D,W:1.5,G:480:712,A:0,U,W:0.6,X,SAVE:1,S,E,W:0.5,U,U,U,W:2,X,S,LOAD:1,W:0.3,S`
(HUD values after the load must equal the ones at the save). When adding
state to `TDoomWorld`, `TDoomActor` or `TSectorMover`, add it to
`doomworld_save.inc` too.

Boom lumps: `tools/testdata/boom.wad` (`tools/make_boom_wad.py`) has an
`ANIMATED` and a `SWITCHES` lump; with `-file` it logs `Graphics:
ANIMATED lump: 2 animations` and `SWITCHES lump: 2 switches`, and the
E1M1 switch at `G:2064:-260,A:90` then `U` logs `Switch: line 753:
SW1BRN1 -> STARTAN3` (without it, `-> SW2BRN1`); autotest `boom-lumps`,
unit test `TestBoomLumps`.
UMAPINFO: `tools/testdata/umapinfo.wad` (`tools/make_umapinfo_wad.py`)
renames E1M1 to `T1: Test Hangar` (next E1M3, par 123, D_E1M5, SKY2, a
story text after the intermission); E1M3 skips the intermission and
ends with the bunny. With `-file` the log says `MapInfo: UMAPINFO: 2
maps` and a summary line per map; autotest `umapinfo`, unit test
`TestUMapInfo` (which reloads plain Freedoom at the end: the entries are
global). It also adds a fifth New Game episode, "TEST EPISODE" in text,
starting E1M3 (`--autotest MENUKEYS p -file ... --menukeys
"E,D,D,D,D,E,E"`; `MENU*` autotests load `-file` PWADs too), and makes
the last imp's death on E1M1 lower sector 98 to -124 (`BossDeath: ...
UMAPINFO special 23 on tag 1`); autotests `umapinfo-episode`,
`umapinfo-boss`.
ZDoom MAPINFO: `tools/testdata/mapinfo.wad` (`tools/make_mapinfo_wad.py`,
the new syntax; the unit test `TestZMapInfo` also parses an old-style
text) gives E1M1 a title, SKY3 from `defaultmap`, par 77, TITLEPIC
behind its statistics (`exitpic`) and cluster 1's exit text on
FLOOR7_2; E1M3 keeps its vanilla name (`lookup`), shows CREDIT while
"Entering" it and ends with the bunny (`EndGame3`); `clearepisodes`
and one episode starting E1M3. The log says `MapInfo: MAPINFO: 2 maps`
and a summary per entry (autotests `mapinfo` with golden screenshots of
the two intermission pictures: `E,W:3,S,U,W:0.5,S` under
`--fixed-step`, and `mapinfo-episode`). MAPINFO `intermission` blocks:
`tools/testdata/intermission.wad` (`tools/make_intermission_wad.py`)
ends E1M1 with `next = EndSequence, "TestEnd"`: after the cluster text,
TITLEPIC with M_NGAME drawn over it, a text screen typed from a lump,
CREDIT scrolling to HELP1, a fade and a crossfade, then its `Link`
TestEnd2 (HELP1, a burn, CREDIT until a key; do not press `U` there in
a script: the game ends; log `Wipe: Crossfade started` / `Burn done`,
and `Melt started` from the story text, as Doom melts it);
log `MapInfo: intermission TestEnd: 5 actions (...)` and `Finale:
Intermission TestEnd, action 1: image TITLEPIC, 70 tics` per action
(autotest `intermission` with goldens under `--fixed-step`, unit test
`TestIntermission`); E1M2 names Doom's `Inter_Bunny` (`Finale:
Intermission Inter_Bunny: the vanilla ending`, autotest
`intermission-vanilla`).
LANGUAGE lumps: `tools/testdata/language.wad`
(`tools/make_language_wad.py`) has a LANGUAGE and a MAPINFO that looks
its strings up: E1M1 "E1M1: Language Hangar", music `$MUSIC_LNG`
(D_E1M5), a looked-up cluster text, a "Language Episode" and a new
GOTSHELLS (`Y,G:416:864,W:0.3` logs `Message: Picked up language
shells.`); the log says `Strings: LANGUAGE lump: 6 strings` (autotest
`language`, unit test `TestLanguage`). MAPINFO `include` and intermission scripts:
`tools/testdata/include.wad` (`tools/make_include_wad.py`) has a
MAPINFO that only includes MAPINF2, whose E1M1 exits on `"$IN_EXIT"`
(Background CREDIT) and E1M2 enters on `"$IN_ENTER"` (TITLEPIC); a
self-including LOOPINF tests the limit (autotest `mapinfo-include`,
unit test `TestZMapInfo`). Intermission scripts (`DoomWiScript`):
Freedoom's splat, pointer and animation patches are blank, so
`tools/testdata/wiscript.wad` (`tools/make_wiscript_wad.py`) gives
visible ones; `E1M1 ... --fixed-step --demo "Y,W:0.5,E,W:3,S,U,W:0.2,S,Q"`
shows Doom's built-in E1 map (log `Intermission: E1M1: exit script with
9 spots, 10 animations`), E1M2 the PWAD's `IN_TEST` (autotests
`wiscript-vanilla`, `wiscript` with goldens, unit test `TestWiScript`). UMAPINFO wins when a WAD has
both.
Boom generalized lines: `tools/testdata/generalized.wad`
(`tools/make_generalized_wad.py`) turns E1M1's door, lift, switch, blue
door and tag-5 W1 doors into generalized types; with `-file` each use
logs `Generalized: line N: <decoded type>` (autotest `generalized`
checks the heights in its saves). Any line can try a generalized value
by number: `LINE:593:21008` lowers the lift's ceiling to its floor
(0x5210, crushing); decode values with `DecodeGeneralized` (unit test
`TestGeneralized`).
Boom scrollers: `tools/testdata/scroll.wad` (`tools/make_scroll_wad.py`)
scrolls two start-room walls (254, 255) and sector 141's floor and
ceiling (253, 250), which carries the player north (`G:-240:256` then
`W:1`: about 100 units; autotest `scrollers`, unit test `TestScrollers`;
the log says `Map: E1M1: scrollers: 2 walls, 1 floors, 1 ceilings, 1
carrying floors`). Scroll directions are checked by comparing two
screenshots a few tics apart under `--fixed-step` (a wall seen from the
front: texture offset growing = moving left).
Boom's numbered line types and sector types: `tools/testdata/boomext.wad`
(`tools/make_boomext_wad.py`) makes E1M1's start sector 192 (secret bit +
damage 10): `W:2,SAVE:1` gives "A secret is revealed!", health 90 and
special 64; `LINE:593:142`, `LINE:618:150`, `LINE:753:156`, ... try the
numbered types on E1M1's tags (autotest `boom-extended`). Silent
teleports: `--autotest MAP07 p --demo "Y,A:30,W:0.3,LINE:941:209,W:0.5,Q"`
logs `Teleport: player silently to (1528, 536), angle 75` (autotest
`boom-teleport`).
Boom friction and pushers: `tools/testdata/friction.wad`
(`tools/make_friction_wad.py`) makes E1M1's start room ice, the corridor
east of it (141) mud, sector 144 a westward current and puts a point
pusher at (1000, -900); the log says `Map: E1M1: 2 friction lines, 2
pushers` (autotests `friction` and `pushers` read the player's position
in their saves; unit test `TestFriction`). Walk tests need `--fixed-step`
and a clear spot: at (-224, 140) the slow mud walk sticks on the
corridor's corner.
Boom translucency: `tools/testdata/translucent.wad`
(`tools/make_translucent_wad.py`, needs numpy) makes the start room's
west window grate (line 1052) 66% opaque and, through line 832's custom
map `TRANSL25`, the east corridor's grate (837) a quarter opaque (log
`Map: E1M1: 3 translucent lines`; autotest `translucency` with a golden
screenshot from `G:-450:256,A:180,LOOK:30`, unit test `TestTranslucency`).
Boom elevators and toggles: `Y,W:0.3,LINE:618:232,LINE:753:236,LINE:593:212,W:4,SAVE:1`
on E1M1 lowers sector 103 with its ceiling (8 / 136), brings tag 3 to the
switch sector's floor (160) and jumps the lift's floor (98) to its
ceiling; another `LINE:593:212` puts it back at 12 (autotest
`boom-elevators`). MBF translucent things: `-deh
tools/testdata/translucent.deh` makes the imp (by name) and the
zombieman (bit 31 as a number) see-through (`Y,A:0,P:3001:120,W:0.1,S`;
autotest `translucent-things` with a golden screenshot, unit test
`TestTranslucentBits`).
Boom line teleports and transfers: `tools/testdata/transfer.wad`
(`tools/make_transfer_wad.py`) makes E1M1's start-room edge (line 834) a
243 to line 679 (`G:-300:256,A:0,F:1` logs `Teleport: player through
line 834 to line 679 at (728, -384), angle 270`), lights the start room
like sector 133 (213, 261) and makes STARTAN3 the mirrored sky (272;
autotest `transfers` with a golden screenshot of the sky, unit test
`TestTransfers`). `LINE:834:263` tries the reversed type from wherever
the player stands (the position is projected on the source line).
Boom's displacement / accelerative scrollers:
`tools/testdata/dynscroll.wad` (`tools/make_dynscroll_wad.py`) flips two
of E1M1's lift lines so the lift (98) controls a 248 (floor + carry of
sector 141) and a 218 (wall 911); the log says `scrollers: ... (2
displacement, 1 accelerative)`, `Y,G:-240:256,A:0,W:0.3,SAVE:1,LINE:593,W:2,SAVE:2`
carries the player while the lift moves, and the saves' `scrollers`
rows are [speed x, speed y, last control height, offset x, offset y]
(autotest `dynscrollers`, unit test `TestDynScrollers`). Boom's scale is
large: a 128-unit control line moves 4 units per unit of height change.
Per-sector skies: `tools/testdata/skies.wad` (`tools/make_skies_wad.py`)
puts a 271 with SKY3 on sector 29 only (behind the start room's west
window); the log says `sky transfer of line 829 covers only 1 of 19 sky
sectors` and `Geometry: E1M1: 1 sky sectors show their own sky`
(autotest `sector-skies` with golden screenshots through the window and
looking up inside sector 29, unit test `TestSectorSkies`; its third
screenshot, `G:-580:240,A:180,LOOK:25`, sees the gap above sector 40's
lower sky ceiling in sector 29's sky: log `1 sky gaps between sky
sectors drawn in their own sky`).
`skies-offset.wad` (same script) adds Boom's sky offsets: line 829's
side x 4096 / y 60 on sector 29's SKY3 and line 1046 a 271 giving the
other 18 sky sectors SKY1 with 8192 / 60 (log `Map: E1M1: sky transfer
offsets 8192, 60`; autotest `sky-offsets` with goldens). MBF monster
friction: an imp spawned in `friction.wad`'s mud corridor walks half as
far (autotest `monster-friction` reads the actors in its saves).
Boom deep water: `tools/testdata/water.wad` (`tools/make_water_wad.py`)
makes the corridor east of E1M1's start room (141) a 96-unit pool
controlled by the start room (242 on line 829, WATERMAP colormap);
`G:-240:256` sinks the player to z -96 and logs `Water: View under
water (sector 141, control 140)` and the colormap's tint (autotest
`deep-water` with golden screenshots, unit test `TestDeepWater`). With
palette mapping (the default) the colormap remaps the palette instead
of tinting: log `Graphics: Palette lookup images made (... COLORMAP and
1 more: WATERMAP)` and `Water: Colormap block 1 (WATERMAP)`; `PALMAP`
brings the tint back. A
deep water sector's sides need lower textures for the pool's walls, or
nothing is drawn there (Doom's HOM).
Random maps (`DoomRandomMap`): `-random SEED` (or `-file random:/SEED`)
generates eight maps over the IWAD's E1M1..E1M8 / MAP01..MAP08; the
log prints one `Random: seed N: E1M1 "Name": ...` line per map with
its rooms, doors, monsters and where to stand for the exit switch
(`switch line L at X Y facing A`: `G:X:Y,A:A,U` exits), its stairs,
windows and secret closets and, from the second map on, where to stand
for the locked door (`locked door 26 at X Y facing A`; `K` gives the
keys). Seed 42's E1M1 is "Iron Refinery" (24 rooms, 11 doors, switch at
-576 -688 facing 270), its E1M2 "Black Refinery" has a blue door at 592
392 facing 90, stairs at `G:-768:-192,A:0` and a secret closet behind
the wall at `G:64:-624,A:270` (`U` opens it; autotest `random-maps` with
goldens). To find such spots on another seed, write the PWAD with
`--random-wad` and read its LINEDEFS / SIDEDEFS (Python `struct`): the
secret door's line has flag 32, stairs have `STEP` lower textures. A generator change moves every seed's
maps, so the autotest's expected line and goldens change with it
(regenerate them, and check the maps in the unit test
`TestRandomMaps`: full polygon area, all things reachable through
opened doors, one exit, the exit cut off by the locked door and its key
before it).
`--random-wad FILE` writes the PWAD and quits (open a window: use
`xvfb-run`); `apt-get install -y prboom-plus` gives
`/usr/games/dsda-doom` to try it in another port (`-iwad ... -file
FILE -warp 1 1` under `xvfb-run`). New Game's last episode is
"RANDOM MAPS" (a clock seed; Doom 2 IWADs then get an episode page with
"CAMPAIGN" first; autotests `random-menu`, `random-menu-doom2`, the
`MENU*` autotests honour `-iwad`). After "Random maps" comes "Custom
game" (title screen only): `--menukeys` also takes `L` / `R` (arrows),
`B` (Backspace), digits and `Q` (quit, when no game starts); `E,D,D,D,D,D,E` opens the page on Phase 1,
then `D,D,D,R,R` picks E1M3, `D,L` skill 2, `D,E,4,2,E` the seed 42 and
`D,E` starts (log `Menu: Custom game: freedoom1.wad, PWADs none, map
E1M3, skill 2, random seed 42`; autotests `custom-game`,
`custom-game-doom2` with goldens, unit test `TestCustomGamePage`).
Its rows are GAME (Enter: an IWAD file), PWADS (Enter: the PWADs page,
left / right order, Enter removes; log `Menu: PWADs: a.wad removed`),
RECENT (the user config's last WAD sets; log `Menu: Recent WADs 1/2:
...`), MAP, SKILL, RANDOM SEED, START, EDIT MAP; the harness's
`custom-wads` plays a game with `-file boom.wad`, then in a second run
on the same config brings it back through RECENT and removes it on the
PWADs page. Browser files: `--upload FILE` keeps a file's bytes as
`upload:/NAME` like the page's picker (`-file upload:/boom.wad`;
autotest `upload`) and copies it to `castle-config:/uploads/`, the
desktop's stand-in for the page's IndexedDB store: a later run restores
`upload:/NAME` from there (log `WAD: Restored upload:/boom.wad`), and
Delete on RECENT (`--menukeys` `DEL`) forgets the set and the stored
file (harness `stored-uploads`); the PWADs page's STORED FILES...
lists the store (`--menukeys` `E,D,D,D,D,D,E,D,E,D,E` reaches it; log
`Menu: Stored files: boom.wad`; Enter adds, `DEL` forgets; harness
`stored-files`). The Options panel has no WAD / map / skill buttons any
more: "Custom game..." opens the page (in the browser check
`castleDoomStoredFile('boom.wad')` after a reload with Playwright); the page's `castleDoomOpenFile` is tested with
Playwright's `filechooser` event on a patched CGE template page.
Map editor (`GameViewEdit` over `DoomEditMap`, docs in ARCHITECTURE):
`--autotest E1M1 p --edit --demo "..."` opens it (`--edit [MAP]` alone
for a user; `KEY:F7` or `EDIT` in a game demo opens it on that map and
hands it the rest of the script). Its script: `VIEW:x:y:scale` (screen
centre in Doom units, pixels a unit), `MODE:v|l|s|t`, `CLICK:x:y`,
`DRAG:x1:y1:x2:y2`, `MOUSE:x:y`, `DRAW:x:y:x:y...` (a room), `KEY:name`
(`KEY:Shift+PageUp`, `KEY:Ctrl+Z`), `THING:type` (what `A` adds),
`EXPORT[:file]` (default `p_e1m1.wad`), `GLTF` / `X3D[:file]`, `PLAY`
(the rest runs in the game), `S` (`p_edit_N.png`), `W:sec`, `Q`,
`SHIFTCLICK:x:y` (add to the selection), `BOX:x1:y1:x2:y2` (box
select, adding), `TYPE:text` (the picker's filter; `KEY:Space` opens
it on the selected lines or sectors, `KEY:Enter` applies); log
lines start with `Editor:` (autotest `editor-select` has the picker,
box select, copy / paste and rooms against walls). `CUT:x:y:x:y...`
cuts a sector along a path from wall to wall (Enter on a drawn path
whose ends lie on walls does the same; `DRAW` always closes a room),
`KEY:Delete` deletes the selection, `KEY:1`..`KEY:9` toggle flags of
the selected lines or things (autotest `editor-cut`). `KEY:E` opens the
properties panel (`KEY:Down` picks a value, `TYPE:24,KEY:Enter` sets
it on the selection), `KEY:F` flips two-sided lines, `KEY:Ctrl+C` /
`KEY:Ctrl+V` in sectors mode copy sectors to the mouse, with their
holes and inner lines (log `Editor: Copied 1 sectors, 1 holes, 2 inner
lines`; E1M1's sector 173 is a ring around 130 with two lines inside:
autotest `editor-copy` with goldens) (autotest
`editor-props`, which reads the exported WAD back). `KEY:F5` toggles the
3D preview from the mouse's spot (log `Editor: 3D preview of E1M1 from
-416, 256 facing 90`, then `... rebuilt` half a second after an edit;
`DoomMap:` names the WADs `freedoom1.wad + edited E1M1`), the panel's
fields 5 and 6 on a line are the back side's offsets, and
`OPEN:upload:/NAME` (after `--upload FILE`) opens a PWAD like `Ctrl+O`
(autotest `editor-preview`). In the browser `play/?map=E1M1&demo=W:2,EDIT,MOUSE:-416:256,KEY:F5,W:600`
opens the editor with the preview; a script's `KEY:Ctrl+O` is no user
gesture, so the page's picker stays shut: in Playwright press
`Control+O` after `canvas.focus()` and answer the `filechooser` event.
`PICK3D:fx:fy` is Space over the preview at that fraction of it (log
`Editor: Picked line 919 (front side, middle) in the 3D preview`, then
the picker on that part only), `KEY:M` the map list (`Editor: Map list:
36 maps`); a PWAD with several maps for tests is `--random-wad FILE`'s
(harness `editor-pick`). `ALIGN3D:fx:fy` is `O` there (align that wall:
`KEY:Left` / `KEY:Shift+Up`... log `Editor: Line 919 front offsets
115, 8`, `KEY:Enter` ends; autotest `editor-align`). UDMF maps open too
(`--edit -file tools/testdata/udmf-things.wad`; log `Editor: Imported
E1M1: ..., UDMF namespace "zdoom" with scripts`) and export as TEXTMAP +
BEHAVIOR + ENDMAP with every field kept (autotest `editor-udmf`, unit
test `TestEditUdmf`). In UDMF maps the panel lists more fields after
the base ones (lines in `zdoom`: 6 base, then Arg 1..4, Line id and
the activation booleans; sectors: 5 base, then Light colour (typed
in hex: `TYPE:FF8040`), Fade colour, plane light and rotation; things:
4 base, then Thing id, Height, Special, Arg 0..4): `KEY:Down` x6,
`TYPE:9,KEY:Enter` logs `Editor: Line 829: Arg 1 9`; after the
activation booleans come Script name (`TYPE:Greet`, any character),
Alpha and the front side's Mid / Top / Bottom offsets and Mid scale
(fractions: `TYPE:0.5`) (autotest `editor-udmf-fields` with goldens
checks the exported TEXTMAP). Then the front's top / bottom scales and
the back side's 12 fields, and last the texture fields (lines: Front
upper ... Back lower; sectors: Floor flat, Ceiling flat; any format):
`KEY:Up` from the first field wraps to the last, so on line 834 of
udmf-things.wad `KEY:Up,TYPE:BROWN1,KEY:Enter` sets the back side's
lower texture (a wrong name logs `Editor: No texture NOSUCH`; autotest
`editor-sides` with goldens). A zdoom line has 51 fields; the panel
scrolls. A clear spot in E1M1's start room for a
room: `DRAW:-480:192:-352:192:-352:288:-480:288` (autotest `editor`
raises it to 24 and play-tests standing on it; its exported WAD is
checked with Python `struct`, `check_map_wad`). `--export-map MAP FILE`,
`--export-gltf MAP FILE` and `--export-x3d MAP FILE` quit after writing
(harness `export`; like `--random-wad` they open a window first, so use `xvfb-run`). To check an exported PWAD in
another port: `dsda-doom -iwad data/wads/freedoom1.wad -file FILE -warp
1 1` under `xvfb-run`, screenshot with PIL's `ImageGrab`. To look at a
glTF / X3D export, a ten-line CGE program (`TCastleScene.Load`, a
camera at `(-416, 41, -256)` looking +X, `SaveScreen`) built with
`castle-engine simple-compile` renders it. The test build sees changed
`code/` units only through the game's `.ppu` files; `simple-compile
tests/castle_doom_tests.lpr --compiler-option=-Fucode` compiles them
from source instead.
Demos (`DoomDemo`, the world records and replays itself): `--record
FILE` (or Options -> Record demo...) records the next game started,
level after level (each from its saved state, reloaded so the playback
starts alike; log `Demo: Recording ...` and, at each level's end, `Demo:
Recorded E1M1 of FILE: tic N, kills ...`; a load, a restart after death
or leaving the game ends it), `--playdemo FILE` (Options -> Play
demo...) loads the demo's WADs and plays it, going through the
intermissions by itself (log `Demo: Finished E1M1 of FILE at tic N, in
sync: ...` per level, or `Warning: Demo: Out of sync at tic T` from the
first wrong checksum: one a second). A demo
holds what the world receives (each frame's update with its tic count,
the player's position, angle and camera, then use, fire, weapon
changes) and runs on the world's own random numbers, so it plays back
in sync at any frame rate; the demo-script cheats that change the
world (`K`, `Y`, `P`, `CORPSE`, `D`, `V`, `INVIS`, `INVUL`, `AMP`,
`LINE`) go through `TDoomWorld.Cheat` and are recorded too (`X`
lines; a new one belongs in its `CheatCommands`). A
new input from the view into the world must go through a `TDoomWorld`
method that records it (like `ReleaseFire`, `StopPush`), and a new
random draw in the simulation through `TDoomWorld.Random`. A
`castle-config:` URL records in memory and keeps the demo in the save
storage like the browser does (`--record castle-config:/last-demo.cdemo`,
log `Demo: Kept ...`; the web's Record demo... and `?record=1` use
that URL, `?playdemo=last` plays it); `--playdemo` takes files,
`castle-config:` and `upload:/` URLs (`--upload FILE` first, what the
browser's Play demo... picker does). The harness
test `demo` records E1M1 at the real frame rate, replays it under
`--fixed-step`, checks that a copy with one shot removed is caught,
records a run with cheats into `castle-config:` and replays it from
there and as an upload, and
records and replays two levels of random seed 42; unit test
`TestDemoFile`. Format 2 (`=` values, `CompactJSON` states; unit
test `TestDemoCompact`) is what is written; format 1 still plays.
Ghosts: `--ghost FILE` (or `castle-config:` / `upload:/` URLs;
`?ghost=last` in the browser) races a demo's run on each level it
has; the log says `Ghost: Racing a ghost on E1M1: 136 points, it
finishes at tic 136 (0:03) at 156 206`, `The ghost finished ...` and
at the exit `Ghost: E1M1: you finished at tic 161, the ghost at tic
136: 0.71 s behind` (the intermission shows it under PAR: `0.71 S
BEHIND THE GHOST`, the harness's `ghost-race_3.png`; a level's `E`
line ends in `exit` when it was finished; harness test `ghost` records under `--fixed-step`, so its
goldens are stable). In the browser, test it on a `web-site` artifact with
Playwright: `play/?map=E1M1&demo=W:2,Y,P:3001:300,W:2,E&record=1`
keeps `castle-doom:castle-config:/last-demo.cdemo` in localStorage.
Sound falloff (`DoomSound`, Doom's `S_AdjustSoundParams`): `SOUNDLOG`
in a demo logs each positional sound (`Sound: DSBGSIT1 at (-416, 200):
volume 0.67, separation 0.00`, `... out of range, not played` beyond
1200 units; separation negative on the left, at most 0.75); E1M8 and
MAP08 keep far sounds at 0.12 (autotests `sound-falloff`,
`sound-falloff-boss`, unit test `TestSoundFalloff`). It also logs
Doom's eight channels: `DSPISTOL replaces DSPISTOL (the same origin)`
(the player's own sounds, `PlayOwn`), `DSBGSIT1 (priority 98) takes
the channel of DSBGSIT1 (priority 98)` (ten imps spawned around the
start; autotest `sound-channels`, unit test `TestSoundChannels`). There is no sound
device in the cloud container, so only the numbers are tested there.
Sound options: `CHANNELS:n` (1..32) and `PITCHSHIFT` in a demo change
and save `Settings.SoundChannels` / `PitchShift` (`settings.json`'s
`soundChannels`, `pitchShift`; F4's CHANNELS and PITCH SHIFT rows); the
log says `Settings: Sound: 2 channels, pitch shifts on` and, with
`SOUNDLOG`, `Sound: DSBGSIT1 pitch 116 (x0.906)` per shifted sound
(autotests `sound-options`, `sound-options-menu` with goldens, unit
test `TestSoundChannels`). `STEREO:stereo|mono|reversed` sets
`Settings.Stereo` (`settings.json`'s `stereo`, F4's STEREO row, the
last); with `SOUNDLOG` the separations come out swapped or 0.00
(autotest `sound-stereo`). `--autotest MENUSOUND prefix` clicks the
title screen's Options panel to 10 channels, pitch shifts on and
reversed stereo (`prefix_menusound.png`; autotest `options-sound`).
Weapon changes: the log says `Weapon: Lowered PISG in 16 tics` and
`Raised SHTG in 16 tics`; `-deh tools/testdata/weaponswitch.deh` makes
the pistol rise in 31 tics as PISG B and go down as the shotgun's sprite
in a two-frame loop (autotests `weapon-switch` with goldens,
`weapon-switch-vanilla`, unit test `TestWeaponChains`). Ready frames:
the chainsaw logs `Weapon: SAWG ready: DSSAWIDL every 8 tics` (with
`SOUNDLOG`, `DSSAWIDL replaces DSSAWIDL` each cycle); `-deh
tools/testdata/weaponready.deh` gives the pistol a PISG B ready frame
with A_WeaponSound (`PISG ready frame 763 runs A_WeaponSound every 12
tics`) and the shotgun's a skipped A_ReFire (autotests `weapon-ready`
with goldens, `weapon-ready-vanilla`). `-deh
tools/testdata/readyjump.deh` lights the shotgun at rest (`SHTG ready
frame 18: A_Light2, extra light 2 at rest`), jumps the pistol's ready
loop to a fidget chain and back (`PISG ready frames jump to state 765
(2 frames)`, `back to its ready frames (state 10)`; saves hold
`readyState` / `readyStart`) and makes the chaingun fire at rest
through A_CheckAmmo (`jump to the attack state 52`; autotest
`weapon-ready-jumps` with goldens). Screenshots right after `LOAD`
need `WIPE:none`, or they catch the melt.
BEX renames: `-deh tools/testdata/bex-rename.deh` draws the imp with
POSS (`[SPRITES] TROO = POSS`) and swaps the pistol's and shotgun's
sounds (`[SOUNDS]`; log `DeHackEd: bex-rename.deh: sprite TROO is now
POSS` and, at the first play, `Sound: DSPISTOL plays DSSHOTGN (BEX
rename)`; autotest `bex-rename` with a golden, unit test
`TestBexRenames`).
External WADs: `-iwad FILE -file PWAD... -warp MAP` work together with
`--autotest`; a PWAD that replaces E1M1 with E1M2's lumps is an easy override
test (E1M1 must then log 2231 vertices). `-deh PATCH...` (or `-bex`) applies
DeHackEd patches after the WADs' `DEHACKED` lumps; the log prints `DeHackEd:
<source>: N values applied, M not supported` for each.
`tools/testdata/test.deh` makes the imp 1 HP, the start 50 health and 20
bullets, E1M1's par 999 s, the imp's first attack frame 1 tic, gives the
imp the demon's bite (`Pointer 1 (Frame 454)`, A_SargAttack) and the
zombieman the sergeant's three pellets (`[CODEPTR] FRAME 185 =
A_SPosAttack`), the pistol the shotgun's seven (`FRAME 14 =
A_FireShotgun`: `Y,SHOTS,W:1,X,W:2,Q` logs 7 `Shot:` lines) and the
imp fireball fast (speed 20) with 1 damage die; the log says `test.deh:
14 values applied`. Weapons animate from the state table
(`DoomStates.Weapons`, `TDoomWorld.BuildWeaponSeqs`). The state table behind frames and code pointers is
`code/doomstates_table.inc`, generated by `tools/make_states.py` from
linuxdoom-1.10's `info.c`, `info.h` and `sounds.h` (fetch them from
github.com/id-Software/DOOM into a scratch directory; only the numbers
are used): regenerate rather than edit, and note `Raise` is a reserved
word (the field is `RaiseState`). Freedoom's own `DEHACKED` lump makes
frames 185, 419, 685, 687, 689 full bright and trims the SSG flash, so
the log says `DEHACKED lump: 34 values applied`.

Music prefetch: `W:90,E,W:1,U,U,U,U,U,W:3,Q` on E1M1 (software GL renders
songs slowly, so wait long) logs `Rendered D_E1M2` during the level and
`Playing D_E1M2, rendered before` on the next one; `Music: Released` lines
show freed songs; the intro log line (`Playing the first 8.x s of ...
while the rest renders (ready after N ms)`) says how long after the
level start the music began: a few frames, it is rendered in slices.

Set `CASTLE_DOOM_DUMP_MUSIC=<dir>` to write rendered music WAVs for analysis
(a pitch-grid/level check script lived in the scratchpad as `analyze_wav.py`:
Goertzel on semitone vs quarter-tone frequencies). The log says which
synthesizer runs: `Music: Nuked OPL3 loaded from <path>` (or why not) at
startup and `Rendered D_E1M1 with Nuked OPL3 / the built-in FM synthesizer`
per song; `--fm-synth` forces the built-in one, `CASTLE_DOOM_OPL3=<file>`
points at another library build. Nuked renders about 1.6x slower than the FM
model (E1M1's 132 s song: 5 s of CPU, in 12 ms slices per frame), so a demo
waiting for `Rendered` under xvfb needs `W:80`. The unit test `TestOpl3Synth`
renders a song with both and expects them to differ; the `music-opl3`
autotest only checks the library loads.

## Pitfalls learned the hard way

- **Long paths break the build.** FPC/castle-engine fail silently-ish
  ("manifest not found", `EFCreateError`) when the project path is near Win32's
  260-char limit. Keep the project at a short path; do not build from inside
  the Claude scratch workspace. Git Bash resolves junctions to the long real
  path, so run the build tool from PowerShell.
- **Do not add `standalone_source` to `CastleEngineManifest.xml`**; the build
  tool generates the program file. `castleautogenerated.pas` and the
  `castle_doom_standalone.*` files *are* committed because the web target needs
  `CastleAutoGenerated` to exist.
- **One X3D node must not live in two `TCastleScene`s** (the engine warns).
  Create a fresh `TImageTextureNode` per use via `TDoomImage.MakeTextureNode`;
  sharing happens through the URL cache.
- **Moving X3D nodes between scenes**: `RemoveChildren` keeps `Node.Scene`
  (the next scene warns "already part of another TCastleScene"), so call
  `Node.UnregisterScene` after it; and `AddChildren` rebuilds the shape
  tree (`ChangedAll`) without clearing the scene's `TransformationDirty`
  list, so a transform changed earlier in the same frame leaves a dangling
  pointer and the next `Update` dies with a corrupt depth (`EOutOfMemory`
  from `FinishTransformationChanges`). Call `Scene.BeforeNodesFree` before
  adding (`TSpriteGroup.ShapeFor`). CGE's dynamic batching never merges
  shapes under a group `Effect` node (`State.Effects` is compared by
  pointer), keeps only 8 open texture groups per pass (`MergeSlots`), and
  its pool shapes, switching appearances every frame, make the renderer
  drop and relink shader programs (the cache frees a program at its last
  reference; effect nodes are hashed by pointer) -- unusable with
  per-shape effects on the web.
- **The walk navigation can drop the player through the floor** on a slow
  frame (CI's `icon-of-sin` once logged a feet Z of -1e23 and NaN
  transforms: a long frame stepped the fall through MAP30's floor and
  CGE's `FallSpeedIncrease` then grew it without bound). `TViewPlay.Update`
  puts the feet back on the sector floor and cancels the fall (log
  `Player: Below the floor`); a timeout of an autotest with a huge Z in
  its screenshot line is that.
- **GLSL in effects**: do not name a sampler parameter `texture`: CGE
  renames `texture2D` to `texture` on newer GLSL and the parameter shadows
  it ("no matching function for call to texture(sampler2D, vec2)"). A
  texture-level effect (`TImageTextureNode.SetEffects`) is what reaches
  `PLUG_texture_color`; group effects are plugged before the texture code
  exists. FPC refuses a `for` counter in a routine that has nested
  routines ("Illegal counter variable"): loop in a separate method.
- **`TCastleContainer.SetView` cannot be called inside `TCastleView.Start`**;
  use `WaitForRenderAndCall`.
- **`TCastleWalkNavigation.MoveForward` does not move by itself** (it needs the
  key's pressure value); the demo harness simulates keys with
  `Container.Pressed.KeyDown/KeyUp`.
- **`TKey` name clash**: CGE's `CastleKeysMouse.TKey` vs the project; Doom keys
  are `TDoomKey`.
- **Reserved words**: `Program` cannot be a field name (`Prog` is used).
- **Pascal evaluates every argument**: `BoolToStr(X = nil, 'a', X.Field)` or
  `IfThen(...)` still dereferences `X`; branch with `if` instead (this
  crashed the Arch-vile log line once).
- **Test windows open on the user's desktop**; a stray key press reaches the
  game (one run started MAP03 instead of MAP02 via the menu's arrow keys).
  Rerun before suspecting the code.
- **FPC main branch (web) differs from 3.2.2**: `Generics.Defaults`
  `TComparison<T>` is an anonymous-function type there, so `@Function`
  comparers fail; `DoomMusic` uses its own merge sort. Prefer plain code over
  generics tricks.
- **PNG is too slow in WebAssembly** for hundreds of textures per level
  (caused Chrome's "page unresponsive"); the `doomgfx:` protocol serves TGA.
- **Web build toolchain**: FPC's `make install` installs a bare `pas2js` into
  `fpc/bin` that shadows the real one (error `can't find unit "System"`);
  the workflow deletes it. The `actions/cache` post step does not run on
  failure, so the toolchain is saved explicitly with `actions/cache/save`.
- **Node formats**: vanilla and all ZDoom extended variants load (see
  ARCHITECTURE section 5). After touching `DoomMap`, run
  `python tools/make_znodes.py C:\TMP\sp` and load each generated
  `e1m1_*.wad` with `-file`; the log must show "682 subsector polygons, total
  area 6712683" for every format. glBSP GL nodes: `python tools/make_glnodes.py
  DIR` (needs `glbsp`, apt) writes `e1m1_gl_v1/2/3/5.wad`; glBSP builds its
  own BSP, so they log 717 subsector polygons, area 6713389 (V1 6691431: its
  GL vertices are whole units); the `glbsp-nodes` autotest checks them.
  UDMF maps (`TEXTMAP`) load: `python3 tools/make_udmf_wad.py`
  writes `tools/testdata/udmf.wad` (E1M1 in the `zdoom` namespace,
  Hexen actions, no nodes: log `Map: E1M1: UDMF, namespace "zdoom":
  ... BUILT nodes` and `46 Hexen-style line specials translated, 1
  not supported: ACS_Execute`) and `udmf-doom.wad` (`doom` namespace,
  XGLN in `ZNODES`). On the first, `Y,LINE:829,LINE:1045,W:2,SAVE:1`
  raises sector 141's floor 40 and sets its light 200 (`Udmf:` lines)
  and `LINE:911` teleports to the thing with id 5 at (1000, -900)
  (autotests `udmf`, `udmf-doom` with goldens; unit test `TestUdmf`).
  `docs/RENDERING_ROADMAP.md` is the plan for UZDoom-style rendering;
  `udmf-look.wad` (same script) tests its stage 1: sector 140 lit
  orange with its floor turned 45 degrees and scaled, 141 in blue fog
  (log `Map: E1M1: UDMF look: 1 coloured sectors, 1 fogged, 1 placed
  flats, 2 placed sides, 1 own lights` and `2 sectors colour or fog
  their things`: an imp spawned in sector 140 turns orange; autotest
  `udmf-look`). GLDEFS: `tools/testdata/gldefs.wad`
  (`tools/make_gldefs_wad.py`) makes E1M1's lamps red and gives imps a
  blue pulse light (log `Lights: GLDEFS: 3 lights, 2 frame bindings, 3
  brightmaps`; the `DLIGHTS` recipes above show it; autotest `gldefs`,
  unit test `TestGldefs`); its brightmaps show only in dark places:
  `G:0:2168,A:0` (sector 74, light 128) sees BASE2's bright stripes
  (log `Graphics: Brightmap BMSTRIPE on texture BASE2`). UDMF light
  things: `udmf-look.wad` has a green point light, a magenta pulse and
  a subtractive one (log `Map: E1M1: 2 light things, 1 not supported`);
  `WIPE:melt|crossfade|burn|none` in a demo sets the screen wipe
  (`settings.json`'s `wipe`, Options -> Video -> SCREEN WIPE, the
  page's last row: `KEY:UP` from the first; log `Settings: Screen wipe
  crossfade`, `Wipe: Crossfade started`, or `Wipe: No wipe (the screen
  wipe is off)`; autotests `wipe-options`, `wipe-menu` with goldens,
  unit test `TestWipeStyles`).
  `SMOOTHLIGHT` in a demo toggles the smooth light mode
  (`settings.json`'s `smoothLight`, Options -> Video -> LIGHT MODE; log
  `Settings: Light mode smooth`; autotest `udmf-lights`).
  ACS (`DoomAcs`): `udmf-acs.wad` (same script) has a BEHAVIOR from
  `tools/make_acs.py`, a small p-code assembler whose test program
  also fills `tools/testdata/acs.wad` (the four lump layouts, unit
  test `TestAcs`); the log says `Acs: E1M1: BEHAVIOR in the ACSe
  format: 3 scripts, ...`, `Acs: script 1 (open) started` and
  `script N prints "..."`; the open script raises the start room 32
  ("Floor at 32") and `LINE:1052` starts script 2 ("Seven"; sector
  141 light 200, FLOOR7_2). Saves hold the VM (`acs`: map variables,
  running scripts as [number, pc, state, ...]; `acsGlobals`). Autotest
  `udmf-acs` (goldens) saves during a delay and loads it. The p-code
  numbers come from ACC's `pcode.h` via `tools/make_acs_pcodes.py`
  (regenerate rather than edit `doomacs_pcodes.inc`; GZDoom's
  `src/playsim/p_acs.cpp` as the third argument adds the `Acsf*`
  numbers of `CALLFUNC`'s functions). `acs.wad`'s `ACS_FUNC` lump runs
  them in `TestAcs` (`tools/make_acs.py`'s `functions_program`).
  ACS libraries: `udmf-acslib.wad` (same script) LOADs TESTLIB and
  imports its variables and function, and its LOADACS loads AUTOLIB
  (log `Acs: library TESTLIB in the ACSe format: ...`, `LOADACS:
  AUTOLIB`, `script 10 (open) of TESTLIB started`; messages `Sum 12`,
  `Count 101`, `Library string`, `Autoloaded`, also on E1M2); saves
  hold `acs.libraries` (autotest `acs-libraries`, unit test
  `TestAcsLibraries`).
  Slopes: `udmf-slopes.wad` (same script) raises sector 141 (the
  corridor east of the start room) from 0 at y 128 to 64 at y 384
  (floorplane fields), slopes sector 99's ceiling by a `Plane_Align`
  on line 836 and corner (-384, 64) of the triangular sector 165 by
  `zfloor`, and copies planes to sectors 173 (`Plane_Copy` on line 101)
  and 130 (a 9511 thing), and slopes sectors 29 (a 9500 thing from line
  1049, id 50) and 169 (a 9502 thing); log `Map: E1M1: slopes: 5
  floors, 2 ceilings`.
  `G:-224:150,A:90,F:1` walks up the ramp (the player's `z` in a save
  is about (y - 128) / 4); autotest `slopes` (goldens), unit test
  `TestSlopes`. Code that needs a height at a place uses
  `TDoomMap.FloorAt` / `CeilingAt`, and a line's opening at a point
  `TDoomWorld.LineOpening`, not `Sectors[S].FloorHeight`.
  3D floors: `udmf-3dfloor.wad` (same script) puts a translucent slab
  (64..80, alpha 160) over the start room (140) and a solid step (0..24)
  in sector 141 (log `Map: E1M1: 2 3D floors`);
  `Y,G:-416:256,A:0,W:0.3,SAVE:1,F:0.8,W:1,SAVE:2` walks under the
  first onto the second (save 2's `z` about 24; autotest `3d-floors`
  with goldens, unit test `Test3dFloors`). The player collides with
  slabs through the drawn geometry, the simulation through
  `FloorAtZ` / `CeilingAtZ` / `SlabHit`: the test's `SHOTS,...,LOOK:45,X`
  under the slab logs `wall at (-391, 256, 60)` and `P:3001:130` in the
  corridor stands on the step (z 24 in save 3).
  3D floors, stage 3: `udmf-3dfloor2.wad` (same script) fills the start
  room with swimmable water (0..64, light 96: log `Water: Swimming
  (sector 140, z 0.0, eye 41.0)`, `View in a swimmable 3D floor`;
  `LOOK:89,F:0.6` floats the player at z 56, straight up so the spot does not depend on timing) and puts a sloped slab
  (top 72..96, light 255) over the corridor east of it (autotest
  `3d-water` with goldens, unit test `Test3dWater`). `udmf-3dfloor3.wad`
  (same script) makes that water green (the control's `fadecolor`; log
  `View in a swimmable 3D floor (sector 140, control 182), tint 0.18824
  0.62745 0.25098 0.45`) and drawn from inside (type 6), and has
  udmf-things.wad's lines: `LINE:1051` fires the falling imp ball from
  map spot 40 in the water, which loses only an eighth a tic (autotest
  `3d-water-inside` with goldens). `udmf-3dfloor4.wad` (same script)
  takes a slab's top from a triangular control sector's vertex
  heights (8 + (y - 128) / 8 over the corridor 141):
  `G:-224:150,A:90,F:1` walks up it (autotest `3d-vertex-heights`).
  `udmf-3dfloor5.wad` (same script) fills the pit east of the lift
  (sectors 17, 142) with water up to -80 whose top flat FWATER1 is
  TERRAIN's Water (make_terrain_wad.py's lump and sprites) and the
  corridor 141 with a solid slab: `Y,G:150:256,A:0,F:0.5` falls in
  (`Terrain: player splashes in Water (3D floor 0 in sector 17, ...)`;
  `G` right before `F`, or the lift lowers first), an imp's fireball
  logs `BAL1 splashes`, and a shot in the start room reaches 18
  sectors, not 38 (`Noise: ...; line openings closed by 3D floors: 1`;
  autotest `3d-water-splash` with goldens, unit test
  `Test3dWaterSplash`). Monsters never walk off drops over 24, so a
  falling-monster splash needs a push.
  Polyobjects: `udmf-poly.wad` (same script) draws a 64 x 16 slab out
  in the void and places it at (-416, 384) in the start room (log `Map:
  E1M1: polyobject 1: 4 lines at (-416, 384) in sector 140`); from
  `G:-416:200,A:90`, `LINE:829` moves it north 32, `LINE:830` turns it
  a quarter and `LINE:831` slides it east 48 and back after a second
  (`Udmf: Polyobj_DoorSlide (1, 16, 0, 48, 35): polyobject 1`),
  pushing a player in its way; polyobject 2 (at (-416, 120)) mirrors
  each move (`Polyobj_Move (2, 16, 192, 32, 0)`) and `LINE:1046` sends 1
  to map spot 41 at (-480, 300) (`Polyobj_MoveToSpot`); its SNDSEQ
  door sequence 1 plays through SNDINFO's names (log `Sound:
  polyobject 1: PolyStone starts (DSSTNMOV)`, unit test
  `TestSoundSeq`); saves
  hold `polyobjs` ([x, y, angle]) and `polyMoves` (autotest
  `polyobjects` with goldens, unit test `TestPolyobjs`).
  Thing actions: `udmf-things.wad` (same script) has a map spot (id 20)
  at (-320, 320); `LINE:829` spawns an imp there (`Thing_Spawn`, id
  21), `LINE:1045` kills it (`Thing_Damage`), `LINE:1046` /
  `LINE:1052` spawn and remove a zombieman, line 898 makes sector 141's
  floor carry east (`Scroll_Floor`) and its open script spawns a
  shotgun guy (`SpawnSpot`, id 30) and a medikit (`Spawn`, id 31; log
  `Message: Spawned 2`), then gives a shotgun and 20 shells
  (`Message: Shells 20`); `LINE:830` builds a pillar in sector 99 (id
  12: floor and ceiling meet at 46), which also has friction and wind
  (log `1 friction lines, 1 pushers`); `LINE:900` moves the medikit
  to the spot (`Thing_Move`), `LINE:1047` runs the named script
  "Greet" (`arg0str`; log `Acs: line 1047: ACS_Execute -1`, `Message:
  Hello by name`) and `LINE:1048` raises sector 141 by 32 and back
  (`Plat_UpByValue`); from `G:-416:200,A:90`, `LINE:1050` fires a
  rocket north from map spot 40 (32 above the floor, `Thing_Projectile`)
  and `LINE:1051` a falling imp ball (`Thing_ProjectileGravity`; the
  saves' actors with `effect` 7 / 4 and `missileGravity`). Thing
  specials: the imp 81 at (848, 1056) lights sector 141 to 64 when it
  dies (`D`) and the shells at `G:416:864` sector 99 to 220 (log `Acs:
  TROO (thing id 0): Light_ChangeToValue (9, 64, 0, 0, 0)`; autotest
  `thing-specials`, unit test `TestThingSpecials`). Saves keep actors' ids (`tid`)
  and pillars' ceiling targets; autotest `udmf-things` (golden).
  Hexen-format maps (binary, a `BEHAVIOR` among the map's lumps):
  `tools/make_hexen_wad.py` writes `tools/testdata/hexen.wad` from
  udmf-things.wad's and udmf-poly.wad's TEXTMAPs (arguments are bytes:
  1045's damage is 232; line 1049 gets `Line_SetIdentification(50)`):
  E1M1 with E1M1's nodes logs `Map: E1M1: Hexen format: 1196
  vertices, ... BEHAVIOR of 326 bytes` and runs the same recipes as
  udmf-things.wad (autotest `hexen-format`), E1M2 has no nodes (`no
  BSP nodes, building them`, any binary map now) and the polyobjects
  (`G:-416:200,A:90,LINE:829...`; autotest `hexen-poly`); `--edit`
  reads it as `zdoom` UDMF (`Editor: Imported E1M1: ..., UDMF
  namespace "zdoom" (from the Hexen format) with scripts`) and exports
  a TEXTMAP (autotest `editor-hexen`); unit test `TestHexenFormat`
  compares it with udmf-things.wad line by line.
  ZDoom's blocking flags (`ML_BLOCKPLAYERS` ... `ML_BLOCKUSE`, bits
  above Doom's 16 so binary Doom maps never set them): `udmf-block.wad`
  (same script) flags line 834 (x -256, start room / corridor 141)
  blockplayers, blockhitscan, blocksight and blockprojectiles and the
  west window 1045 blockeverything and blockuse; from `G:-300:256,A:0`
  `F:1` stops at x about -272, `SHOTS,X` logs `wall at (-260, 256, ...)`
  and a rocket explodes at the line (autotest `line-blocking`, unit
  test `TestLineBlocking`). MBF21 (stage 1): on with `-complevel 21`,
  a `COMPLVL` lump saying mbf21 or an MBF21 patch (log `DeHackEd: MBF21
  on (COMPLVL lump)`); `tools/make_mbf21_wad.py` writes `mbf21.wad`
  (COMPLVL + E1M1's line 834 with the binary bit 0x2000, block players:
  autotest `mbf21-lines`), `tools/testdata/mbf21.deh` gives the imp
  groups, a 128 melee range, a fast speed and NORADIUSDMG+RANGEHALF and
  the zombieman E1M8BOSS (on E1M8 `Y,W:0.5,P:3004:100,W:0.2,D` logs
  `BossDeath: E1M8: all POSS dead`; autotest `mbf21-boss`, unit test
  `TestMbf21`, which calls `ClearDehackedFiles`). Stage 2a: the patch
  also makes the zombieman fire rockets (`A_MonsterProjectile`, Args1
  34), the imp three bullets (`A_MonsterBulletAttack`) and the demon bite
  for 10 (`A_MonsterMeleeAttack`): `Y,W:0.3,A:0,P:3004:300,P:3001:200,
  P:3002:70,W:5` logs `Mbf21: POSS: A_MonsterProjectile, thing 34` and
  the like (autotest `mbf21-attacks`); its per-frame pointers make the
  zombieman's death alert monsters (`A_NoiseAlert`) and leave an imp
  (`A_SpawnObject`), and the imp's death hurt around it
  (`A_RadiusDamage`): shoot it (`Y,K,C:3,W:1,A:0,P:3004:150,W:0.1,X,...`;
  `D` gibs, so the death frames never play) for `Mbf21: POSS:
  A_SpawnObject, thing 12 (TROO) at -331 256` (autotest `mbf21-frames`). Stage 3a,
  jumps: `tools/testdata/mbf21jump.deh` (Keen's states 763..777 as
  free frames) turns the shotgun guy to fuzz when closer than 256 and
  runs the tracer pointers, makes the demon (90 health) non-solid after
  `A_JumpIfHealthBelow` / `A_JumpIfTargetInSight`, the zombieman attack
  at once when closer than 200 and the imp raise corpses
  (`A_HealChase`): `Y,W:0.3,A:0,P:9:200,W:2` logs `Mbf21: SPOS:
  A_JumpIfTargetCloser 256 (at 200), to state 763` and the rest
  (autotest `mbf21-jumps` with a golden; saves hold `flags` and
  `tracer`), `Y,W:0.3,A:0,CORPSE:3004:150,W:2,P:3001:250,W:3` logs
  `Raise: TROO raised POSS` (autotest `mbf21-heal`). Weapons:
  `tools/testdata/mbf21weapon.deh` makes the pistol silent and 2
  bullets a shot with MBF21 pointers on all its frames (three exact
  bullets, `A_RefireTo` while held), the shotgun fire a rocket, flash,
  alert, jump and end early, the fist reach 128: `Y,K,SHOTS,C:2,W:1,
  A:0,PADDOWN:RT,W:1,PADUP:RT` logs `Mbf21: Weapon: A_RefireTo` and
  `to state 13 (4 frames)` (autotest `mbf21-weapons`). A held fire in a
  demo script is `PADDOWN:RT` (`X` fires for one frame). Missiles play
  their flight frames: `Y,G:-416:256,A:0,W:0.3,P:66:450,W:1.5,L:0.6`
  logs `Tracer: FATB homing, angle ...` (the revenant's rocket, autotest
  `revenant-tracer`), `-deh tools/testdata/mbf21missile.deh` with
  `P:3001:400` instead `Mbf21: BAL1: A_SeekTracer, turned -6.5`
  (autotest `mbf21-missiles`). `tools/testdata/mbf21bits.deh`: the
  zombieman FULLVOLSOUNDS (`Sound: POSS: ... at full volume`), the rocket
  RIP (`Mbf21: MISL rips through TROO`, autotest `mbf21-rip`) and the
  fist NOTHRUST (no `Push: TROO` after a punch; autotest `mbf21-bits`:
  the harness's `!regex` is a line that must not appear). MBF's
  friends: `FRIEND:type:dist` in a demo spawns a monster with
  MF_FRIEND; `G:-416:256,A:0,W:0.3,FRIEND:3001:80,P:3004:350,W:6` logs
  `Friend: TROO at (...) goes for POSS` and `Infight: TROO killed
  POSS`, and the player is not hurt (autotest `friends`, golden).
  Monster backing: `--monster-backing` (the demo command `BACKING`
  toggles it, saved as `monsterBacking`); `Y,K,C:1,W:1,G:-416:256,A:0,
  P:3001:150,W:3` logs `Backing: TROO at (-266, 256) backs away from
  the player's melee weapon` and the imp stays about 190 away (autotests
  `monster-backing`, `monster-backing-friend`). MBF's smarter moves are
  on by default (`--no-smart-moves`, demo `SMARTMOVES`, saved as
  `smartMoves`; log `SmartMove:`): an imp backing off the E1M1 lift
  `stays on the lift` (wait for the lift to come back up after `G`
  onto it: `W:6`), `LINE:593:25` makes the lift a crusher an imp
  `keeps out from under`, and a friendly dog `jumps down from -96 to
  -160` at line 164 (`Y,D,W:1,G:1400:540,A:180,W:0.3,FRIEND:888:150`;
  autotests `smart-moves-lift`, `smart-moves-crusher`, `smart-moves-dog`).
  Helper dogs: `-dogs N` (0..3) puts friendly dogs (thing 888) at the
  other players' starts (log `Friend: A helper dog at (-416, 304)`;
  autotest `helper-dogs`); Freedoom has no DOGS sprites or DSDG*
  sounds, `tools/testdata/dogs.wad` (`tools/make_dogs_wad.py`) brings
  them and a sleeping zombieman facing away from the player with a
  friendly dog before it, which it goes for (`Friend: POSS at (-300,
  256) sees a friendly DOGS and goes for it`: hostile monsters look for
  friends when they see no player; autotest `dogs`, goldens). MBF's
  extra state-table rows (TNT1, the dog's states, sprites, sounds,
  MT_PUSH / MT_PULL / MT_DOGS) come from `tools/make_states.py`
  (`MBF_STATES`, `MBF_MOBJS`...), after vanilla's, so vanilla's numbers
  stay. MBF21's code pointer names are
  appended by `tools/make_states.py` (`MBF21_ACTIONS`), its frame
  arguments are `DoomStates.StateArgs` / `StateArg`.
- **TERRAIN** (`DoomTerrain`): `tools/testdata/terrain.wad`
  (`tools/make_terrain_wad.py`) makes E1M1's corridor 141 a 16-deep
  FWATER1 pool (Water: footclip 10, 2 damage every 16 tics, a splash
  with generated SPSH sprites) and AQF054 (the start room and nine
  more) ice; the log says `Terrain: TERRAIN: 3 terrains, 1 splashes, 3
  floors; 10 sectors have friction`. `Y,G:-280:256,A:0,W:0.3,F:0.3`
  steps into the pool (`Terrain: player splashes in Water (sector
  141, ...)`, `Eye 31 above the feet`, `Player hurt by Water: 2`); an
  imp walking in logs `TROO splashes`, a rocket `MISL splashes`
  (autotest `terrain` with a golden, unit test `TestTerrain`). The
  corridor is only x -256..-190 wide but runs y 128..384: fire along
  it (`G:-224:150,A:90,LOOK:-60`). Its ice has left / right footsteps
  and the water a step sound: `Y,G:-500:256,A:0,W:0.3,F:0.8` logs
  `Terrain: Footstep on Slippery: world/stepl (DSPSTOP), every 14 tics`
  then `world/stepr`; in the pool `player's step splashes`, and a
  zombieman killed there `CLIP splashes` (autotest `terrain-steps`).
  The walk's height wobbles about a unit around the floor, so floor
  checks for the player need a few units of slack.
- **`{$ifdef WASI}` code only compiles in CI** (the web toolchain is not
  installed here). Keep such blocks small, read FPC's
  `packages/wasm-job/src/job.js.pas` for the JOB API before writing them,
  and check the Web workflow log after pushing. JOB's typed calls raise on a
  JS `null` (use `InvokeJSValueResult` for `localStorage.getItem`;
  `InvokeJSObjectResult` / `ReadJSPropertyObject` return `nil` for it),
  and a `null` read as a value is a `TJOB_Object` whose `Value` is `nil`,
  so check that before using it (`navigator.getGamepads()` is mostly
  nulls). `InvokeJSTypeOf` is useless: the JavaScript side maps the
  typeof *text* through its result mapper, so it always says "string";
  test for a function with `ReadJSPropertyValue` being a non-nil
  `TJOB_Object` (`GameGamepad.HasFunction`). To test the deployed page,
  open https://mariuz.github.io/castle-doom/play/ in the browser pane;
  the browser console shows the CGE log; a branch's build is the Web
  workflow's `web-site` artifact (see Gamepads above).
- **WebGL read-back in CGE**: colour read-back (`SaveScreen_NoFlush`,
  `Container.SaveScreen`) was a "TODO: web" that gave an empty image in the
  browser. castle-engine/castle-engine PR #738 fixed it and is merged into
  CGE `master` (merge commit a7c126b, 2026-10-08), but the web build uses the
  `snapshot` **tag** (not a branch; `git ls-remote ... snapshot`), which
  still points at c463cb6 from before the merge. Until the tag moves, keep
  screen captures on the GPU (`TDrawableImage.RenderToImageBegin` +
  `Container.RenderControl`, as the melt does). Depth read-back
  (`SaveScreenDepth_NoFlush`) is PR #739 (open). `TGLRenderToTexture` with
  `tbNone` raised an exception in the browser.
- **JOB Variant casts can crash WebAssembly**: converting a non-null
  `glGetParameter(GL_FRAMEBUFFER_BINDING)` result with
  `TJSWebGLFramebuffer.Cast(Variant)` aborts the program with "function
  signature mismatch" (a `null` result through `VarIsNull` is fine). Track
  such state in Pascal instead of querying it back.
- **Testing an engine patch on the web**: a throwaway branch whose
  `web.yml` curls the patched CGE files over the snapshot (pin the fork
  commit SHA in the raw.githubusercontent.com URL: branch URLs are cached
  for minutes; curl every file the patch touches), uploads
  `castle-engine-output/web/dist` as an artifact (no deploy job, and a
  different `concurrency` group so it cannot cancel the Pages deploy), and
  runs on push to that branch; `gh run download` it and serve it with
  `python -m http.server` (a `.claude/launch.json` entry) to open in the
  browser pane. Focus the canvas with JS (`canvas.focus()`) instead of a
  click, which can hit a menu item. The pane renders slowly (about 2 FPS), so
  a hook that fires at frame N takes a while; read the result with the
  console tool. Its filter is a plain substring, not a regex. Delete the
  branch afterwards.
- **Exceptions abort the WebAssembly program**: FPC's wasm32 target has no
  setjmp/longjmp, so any raised exception (even inside `try`/`except`)
  stops the web build ("Runtime error 217", "LONGJMP not supported"). Code
  that runs on the web must check conditions instead of relying on
  exceptions; test new web paths on the live page and watch the console.
- **Web performance**: watch the `Perf:` / `PerfView:` lines in the browser
  console. Textures that are resized to powers of two or mipmapped are CPU
  work in WebAssembly; sprites use `GuiTexture`.
- **FPC 3.2.2 for 32-bit ARM** (Android `arm`) emits `vmov.f64 dN,#imm`
  for constants such as 1/2048 that VFP cannot encode, and the assembler
  stops ("garbage following instruction"); only 64-bit ARM is packaged.
  Desktop-GL names (`CastleGL`, `GLFeatures.Version_3_1`, GLX / WGL) do not
  exist on Android's OpenGL ES: guard them with `ANDROID` (FPC also
  defines `LINUX` there).
- **FPC on wasm32**: loop counters must be 32-bit (`Int64` loop variables do
  not compile there).
- **Pointer lock on the web**: the browser keeps Esc and only releases the
  mouse; the game learns it through
  `Container.PointerLock.AddUserCancelledListener` (then pauses), and may
  ask for the lock again only inside a user gesture (a click / key press
  handler), so mouse look is re-enabled from `Press`, never from `Update`.
- CGE log goes to `%LOCALAPPDATA%\castle-doom\castle-doom.log`; `WritelnLog`
  also reaches the browser console on the web. `CASTLE_DOOM_LOG=Load,Shot`
  writes a second log with only those categories (and warnings) to
  `castle-doom-filtered.log` beside it (`CASTLE_DOOM_LOG_FILE` for another
  path; autotest `log-filter`, which also shows the harness's
  `ENV:NAME=value` extra arguments). The full log cannot be filtered:
  `castleautogenerated.pas` starts it before any game unit runs.

## Conventions

- CGE style: 2-space indent, `begin`/`end` on their own lines, PascalCase
  identifiers (even `String`, `Boolean`), no `with`. Units are `Doom*` for
  engine-independent logic and `Game*` for CGE views.
- Doom coordinates everywhere in the simulation (X, Y map, Z height, degrees
  counter-clockwise from east, 35 tics/s); convert only at the CGE boundary
  with `DoomToCge`/`CgeToDoom`.
- Linedef/sector special numbers follow vanilla Doom; keep the big `case` in
  `TDoomWorld.ApplySpecial` grouped by activation (use / cross / shoot).
- When adding a feature that moves or re-lights a sector, make sure
  `ComputeDynamicSectors` marks it dynamic, otherwise the static chunk will not
  update.
- Keep the README feature list, `pages/index.html` controls and the help panel
  in `GameViewPlay` in sync when adding keys.

## Git / CI

- Jobs have `timeout-minutes`; if a run still hangs, `gh run cancel <id>`
  then `gh run rerun <id>` once the cancel has gone through.
- `main` is the only branch; every push builds Windows, Linux and macOS
  (x86_64 and aarch64) packages in `build.yml`, each on its own runner
  with FPC and the CGE snapshot from castle-build-ci (the CGE Docker image
  was dropped: Docker Hub's pull rate limit failed every third run), plus a Windows MSI (WiX 5 on `windows-latest`, source from
  `tools/make_msi_wxs.py`; WiX does not run on Linux, so only CI tests it),
  and deploys the web build (`web.yml`). Tags `vX.Y.Z` create a
  GitHub Release with the packages; when a session cannot push tags, run
  `Build` by hand (workflow_dispatch) with `release_tag=vX.Y.Z`, which
  creates the tag and the release (notes from `docs/CHANGELOG.md`). Check runs with
  `gh run list --repo mariuz/castle-doom` and `gh run view <id> --log-failed`.
- Commit messages: imperative summary, then what/why; end with the
  `Co-Authored-By` line when an agent wrote the change.

## What to work on next

`docs/ROADMAP.md` is the prioritized list of missing features with pointers
into the code and size estimates. Pick from its "Suggested next three" unless
the user asks for something specific, and update the roadmap when an item is
done.
