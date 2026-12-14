#!/usr/bin/env python3
"""Run Castle DOOM's --autotest scripts and check what they log.

Usage (Linux, needs an X display; CI wraps it in xvfb-run):
    xvfb-run -a -s "-screen 0 1280x800x24" python3 tools/run_autotests.py ./castle-doom out

Every test runs the game with its own config directory (XDG_CONFIG_HOME), so
saves and settings never leak between tests or into the developer's own.
A test fails when the game exits with an error, logs an exception, misses an
expected log line, or a check on its saved game fails. Logs and screenshots
end up in the output directory (CI keeps them as an artifact).

Golden screenshots: the screenshots named in GOLDEN are compared with the
references in tools/golden/ (320x180 PNGs, scaled down from CI's own
1600x900 screenshots, so the comparison tolerates software GL's small
differences and the FPS text); a screenshot fails when more than
GOLDEN_MAX_CHANGED of its pixels differ by more than GOLDEN_PIXEL in some
channel, and writes golden-diff-NAME.png next to it. Needs Pillow (CI
installs python3-pil); without it the comparison is skipped.
    run_autotests.py EXE OUT --update-golden     # write OUT's screenshots as references
"""

import json
import os
import re
import shutil
import subprocess
import sys
import time

TIMEOUT = 300  # seconds per run; software GL runs at about 12 FPS


def save_json(config, slot):
    with open(os.path.join(config, 'castle-doom', 'save%d.json' % slot)) as f:
        return json.load(f)


def check_donut(config):
    """MAP05's donut: pillar 54 and ring 53 end at floor 0, the ring in GRASS1."""
    s = save_json(config, 2)
    floors, texs = s['sectorFloor'], s['sectorFloorTex']
    assert floors[54] == 0 and floors[53] == 0, 'donut floors %s %s' % (floors[54], floors[53])
    assert texs[53] == 'GRASS1', 'ring texture %s' % texs[53]


def check_crusher(config):
    """MAP04's slow crusher on a barrel: 1/8 speed, stopped, resumed."""
    c = [save_json(config, n)['sectorCeiling'][82] for n in (3, 4, 5)]
    speeds = [[m['speed'] for m in save_json(config, n)['movers'] if m['sector'] == 82] for n in (3, 4, 5)]
    phases = [[m['phase'] for m in save_json(config, n)['movers'] if m['sector'] == 82] for n in (3, 4, 5)]
    assert all(s == [0.125] for s in speeds), 'crusher speeds %s' % speeds
    assert phases[1] == [3], 'crusher not in stasis: %s' % phases
    assert c[0] < 56 and abs(c[1] - c[0]) <= 1 and c[2] < c[1] - 4, 'crusher ceilings %s' % c


def check_options(config):
    """Doom's options and sound pages change and remember the settings."""
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['mouseSensitivity'] == 6 and s['sfxVolume'] == 14, 'settings %s' % s


def check_typed_name(config):
    """Doom's save page takes a typed name (digits type, they do not pick a slot)."""
    d = save_json(config, 1)['description']
    assert d == 'MY BASE 1', 'description %r' % d


def check_keyboard_name(config):
    """A save name typed after the on-screen keyboard came up (touch mode)."""
    d = save_json(config, 2)['description']
    assert d == 'E1M1  0/29  0:XY', 'description %r' % d


def check_dehacked(config):
    """tools/testdata/test.deh: Misc initial health / bullets, Ammo 0 max ammo."""
    s = save_json(config, 1)
    p = s.get('player', s)
    assert p['health'] == 50 and p['ammo'][0] == 20 and p['maxAmmo'][0] == 100, \
        'player %s %s %s' % (p['health'], p['ammo'], p['maxAmmo'])


def check_pause(config):
    """The game stands still while paused (pointer lock cancelled), runs after resuming."""
    t = [save_json(config, n)['tic'] for n in (1, 2, 3)]
    assert t[1] - t[0] <= 10, 'tics while paused: %s' % t
    assert t[2] - t[1] >= 20, 'tics after resuming: %s' % t


# name, map, demo script, expected log regexes, extra arguments, check
TESTS = [
    ('menu', 'MENU', None, [r'AutoTest'], [], None),
    ('save-round-trip', 'E1M1',
     'K,D,W:1.5,G:480:712,A:0,U,W:0.6,X,SAVE:1,S,LOAD:1,W:0.3,S,Q',
     [r'Save: E1M1: restored \d+ actors', r'Gib: '], ['--fixed-step'], None),
    ('knockback', 'E1M1', 'K,SHOTS,C:5,W:1,A:180,W:0.3,X,W:1.5,S,Q',
     [r'Push: player by \d+ damage'], ['--fixed-step'], None),
    ('door-crush', 'E1M1', 'Y,G:480:712,A:0,U,W:1.5,CORPSE:3004:72,W:7,S,Q',
     [r'Crush: POSS .* crushed to gibs'], [], None),
    ('melee-turn', 'E1M1', 'Y,K,SHOTS,C:1,W:1,A:0,P:3001:55,T:12,W:0.1,X,W:0.3,S,Q',
     [r'Turn: from'], ['--fixed-step'], None),
    ('arch-vile', 'E1M1', 'Y,P:3001:250,D,W:2,P:64:200,W:4,S,Q',
     [r'Raise: Arch-vile raised TROO'], [], None),
    ('texture-memory', 'E1M1', 'W:0.5,N,W:2,S,Q',
     [r'Graphics: Freed [1-9]\d* textures'], [], None),
    ('donut', 'MAP05', 'Y,G:-64:408,A:-90,W:0.3,U,W:9,SAVE:2,S,Q',
     [r'Donut: pillar 54 and ring 53'], ['--fixed-step'], check_donut),
    ('crusher', 'MAP04',
     # A barrel under it (not the player: the camera's collision with a
     # descending ceiling depends on the frame rate).
     'Y,G:704:1600,A:90,W:0.2,P:2035:192,W:0.1,LINE:269,W:2,SAVE:3,LINE:269:74,W:2,SAVE:4,'
     'LINE:269,W:2,SAVE:5,Q',
     [r'Line: line 269 special 74'], [], check_crusher),
    # The Nuked OPL3 library (data/lib, built by tools/build_nuked_opl3.sh)
    # loads and renders the intro of the level's song.
    ('map-component', 'MAPCOMPONENT', None,
     [r'DoomMap: E1M1 from castle-data:/wads/freedoom1.wad: 182 sectors, \d+ things shown',
      r'AutoTest: Design shows E1M1: camera at the player start \(-416, 256\)', r'AutoTest: Design screenshot saved'], [], None),
    ('inspector', 'E1M1', 'W:1,INSPECTOR,W:1.5,S,INSPECTOR,W:0.3,Q',
     [r'AutoTest: Inspector toggled', r'Inspector: Opened', r'AutoTest: Saved screenshot 1',
      r'Inspector: Closed'], [], None),
    ('music-opl3', 'E1M1', 'W:6,Q',
     [r'Music: Nuked OPL3 loaded from', r'Playing the first \d+\.\d s of D_E1M1'], [], None),
    ('title-pages', 'MENUTITLE', None, [r'Menu screenshot MENUTITLE'], [], None),
    ('read-this', 'MENUREADTHIS', None, [r'Menu screenshot MENUREADTHIS'], [], None),
    ('ingame-save-load', 'E1M1',
     'W:0.3,KEY:F2,W:0.3,S,KEY:DOWN,KEY:DOWN,KEY:ENTER,KEY:ENTER,W:0.5,KEY:F3,W:0.3,S,KEY:ESCAPE,'
     'KEY:F3,KEY:DOWN,KEY:DOWN,KEY:ENTER,W:1,Q',
     [r'Save: Saved E1M1 to castle-config:/save3\.json', r'Save: Loading castle-config:/save3\.json',
      r'Save: E1M1: restored'], [], None),
    ('ingame-options', 'E1M1',
     'W:0.3,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:RIGHT,KEY:DOWN,KEY:ENTER,'
     'KEY:LEFT,W:0.2,S,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,KEY:DOWN,KEY:DOWN,KEY:ENTER,'
     'KEY:DOWN,KEY:ENTER,W:0.3,S,KEY:ESCAPE,Q',
     [r'Saved screenshot 2'], [], check_options),
    ('typed-save-name', 'E1M1',
     'W:0.3,KEY:F2,KEY:ENTER,' + ','.join(['KEY:BACKSPACE'] * 16) +
     ',TYPE:MY BASE 1,KEY:ENTER,W:0.3,KEY:F3,W:0.3,S,KEY:ESCAPE,Q',
     [r'Save: Saved E1M1 to castle-config:/save1\.json'], [], check_typed_name),
    ('pointer-lock-pause', 'E1M1', 'W:0.5,SAVE:1,UNLOCK,W:2,S,SAVE:2,RESUME,W:1,SAVE:3,Q',
     [r'PointerLock: Cancelled by the user, pausing'], [], check_pause),
    # Doom's mouse sensitivity formula: 0.088 degrees a pixel at the default 5.
    ('mouse-sensitivity', 'E1M1', 'W:0.3,Q',
     [r'MouseLook: Sensitivity 5: 0\.0879 degrees a pixel'], [], None),
    ('click-prompt', 'E1M1', 'W:0.3,CLICKPROMPT,W:0.3,S,Q', [r'Saved screenshot 1'], [], None),
    ('palette', 'E1M1', 'W:0.5,S,INVUL,W:0.3,S,PALMAP,W:0.3,S,Q',
     [r'Graphics: Palette lookup images made', r'Saved screenshot 3'], [], None),
    ('fuzz', 'E1M1', 'Y,W:1,P:58:250,W:0.2,S,INVIS,W:0.3,S,Q',
     [r'Spawn: SARG', r'Saved screenshot 2'], ['--fixed-step'], None),
    # A -deh patch: a 1 HP imp dies to one bullet, Freedoom's DEHACKED lump
    # is read too, the patch's par time (999 s) is what the intermission uses.
    ('dehacked', 'E1M1', 'Y,W:0.3,SAVE:1,SHOTS,P:3001:300,W:0.3,X,W:0.5,Q',
     [r'DeHackEd: DEHACKED lump: \d+ values applied', r'DeHackEd: test\.deh: 14 values applied',
      r'Shot: .* hit TROO \(-\d+ health left\)'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'test.deh')],
     check_dehacked),
    # The thing under the crosshair selected in the inspector, and CGE's
    # profiler with the map load stages (--profile).
    # Debug drawing (GameDebugDraw): every wireframe over E1M1, then
    # without the subsectors.
    ('debug-draw', 'E1M1', 'Y,W:0.3,P:3001:250,X,T:20,X,T:-40,DEBUG:all,W:0.2,S,DEBUG:subsectors,W:0.1,S,Q',
     [r'Debug: subsectors shown \(2817 segments\), blocking shown \(1094 segments\), actors shown, shots shown',
      r'Debug: subsectors hidden'], ['--fixed-step'], None),
    ('select-thing', 'E1M1', 'Y,P:3001:300,W:0.5,SELECT,W:0.5,S,PROFILE,Q',
     [r'Select: TROO_\d+: TROO, state \w+, 60 health, action \w*, \d+ tics left, target player',
      r'- Load E1M1 \(DoomWorld\)', r'- Build geometry', r'- Spawn things'],
     ['--profile', '--fixed-step'], None),
    # Video options: field of view, UI scale and render scale, saved.
    ('video-settings', 'E1M1', 'W:0.3,FOV:110,UISCALE:150,RENDERSCALE:50,W:0.3,S,Q',
     [r'Settings: Video: field of view 110, window, UI scale 150%, render scale 50%', r'Saved screenshot 1'],
     [], None),
    # Boom's ANIMATED and SWITCHES lumps from a PWAD (tools/make_boom_wad.py):
    # E1M1's line 753 switch turns into STARTAN3.
    ('boom-lumps', 'E1M1', 'Y,G:2064:-260,A:90,W:0.5,U,W:0.5,S,Q',
     [r'Graphics: ANIMATED lump: 2 animations, 2 of them in this WAD', r'Graphics: SWITCHES lump: 2 switches',
      r'Switch: line 753: SW1BRN1 -> STARTAN3'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boom.wad')], None),
    # CASTLE_DOOM_LOG writes a log of only some categories (GameLogFilter).
    ('log-filter', 'E1M1', 'Y,SHOTS,W:0.3,X,W:0.3,Q',
     [r'Log: Categories Load,Shot \(CASTLE_DOOM_LOG\) also go to', r'Shot: '],
     ['ENV:CASTLE_DOOM_LOG=Load,Shot'], lambda config: check_log_filtered(config)),
    # Key rebinding: the Controls page binds Q to "Use" (saved), and in a
    # game BIND moves fire to F and forward to I.
    ('controls-page', 'MENUCONTROLS', None, [r'Settings: Keys: .*use Q / Space;', r'Settings: Mouse: .*use Right;'], [],
     lambda config: check_keys(config, 'use', ['Q', 'Space'])),
    ('key-bindings', 'E1M1', 'Y,SHOTS,BIND:fire:F,BIND:forward:I,W:0.3,F:1,KEY:F,W:0.3,S,Q',
     [r'Settings: Keys: forward I / Up;.* fire F;', r'Shot: ', r'Saved screenshot 1 at E1M1 \(player -[1-3]\d\d\.'],
     ['--fixed-step'], lambda config: check_keys(config, 'fire', ['F', 'None'])),
    # The Controls page's hotkeys page binds K to light diminishing; in a
    # game Q selects the rocket launcher, R the next weapon, L turns the
    # light diminishing off and F (no longer bound) does nothing.
    ('controls-hotkeys', 'MENUCONTROLSHOTKEYS', None, [r'Settings: Keys: .*lightDiminish K;'], [],
     lambda config: check_keys(config, 'lightDiminish', ['K', 'None'])),
    ('hotkey-bindings', 'E1M1',
     'Y,K,BIND:weapon5:Q,BIND:nextWeapon:R,BIND:lightDiminish:L,W:0.3,KEY:Q,W:1.5,SAVE:1,'
     'KEY:R,W:1.5,SAVE:2,KEY:L,KEY:F,W:0.3,Q',
     [r'Settings: Keys: .*weapon5 Q;.*nextWeapon R;.*lightDiminish L;'], [],
     lambda config: check_hotkeys(config)),
    # Mouse bindings: the right button fires and the left one uses, so a
    # left click spends no bullet and a right one does; the wheel still
    # changes weapons (pistol -> fist). The Controls page (MENUCONTROLS
    # above) also binds the right button to Use.
    ('mouse-bindings', 'E1M1',
     'Y,MBIND:fire:Right,MBIND:use:Left,W:0.5,MOUSE:Left,W:1,SAVE:1,MOUSE:Right,W:1,SAVE:2,'
     'MOUSE:WheelUp,W:1.5,SAVE:3,Q',
     [r'Settings: Mouse: fire Right; .*use Left;'], [],
     lambda config: check_mouse(config)),
    # Gamepad bindings (GameSettings.Pad): the right trigger fires, RB
    # changes weapon, then Y is bound to fire and LT to the automap.
    ('gamepad-bindings', 'E1M1',
     'Y,K,SHOTS,W:1,PADDOWN:RT,W:0.2,PADUP:RT,PADDOWN:RB,PADUP:RB,PADBIND:fire:Y,PADBIND:automap:LT,'
     'PADDOWN:Y,W:0.2,PADUP:Y,PADDOWN:LT,W:0.1,PADUP:LT,W:0.3,S,Q',
     [r'Gamepad: RT: fire', r'Gamepad: RB: nextWeapon', r'Settings: Gamepad: fire Y;.* automap LT;',
      r'Gamepad: Y: fire', r'Gamepad: LT: automap', r'Shot: '], [],
     lambda config: check_pad(config, 'fire', ['Y', 'None'])),
    ('controls-pad', 'MENUCONTROLSPAD', None, [r'Settings: Gamepad: fire RT / Y;'], [],
     lambda config: check_pad(config, 'fire', ['RT', 'Y'])),
    # Touch controls (GameTouch) with the mouse as fingers: the stick walks
    # forward, a drag turns right, FIRE shoots, MENU pauses.
    ('touch-controls', 'E1M1',
     'Y,W:0.3,S,SAVE:1,TDOWN:1:0.2:0.5,TMOVE:1:0.2:0.65,W:1,TUP:1,SAVE:2,'
     'TDOWN:2:0.6:0.5,TMOVE:2:0.65:0.5,TMOVE:2:0.7:0.5,TUP:2,W:0.1,SAVE:3,SHOTS,'
     'TDOWN:3:0.904:0.388,W:0.3,TUP:3,TDOWN:4:0.955:0.92,TUP:4,W:0.3,S,Q',
     [r'Touch: Finger 1 down', r'Shot: ', r'Touch: Button MENU'], ['--touch', '--fixed-step'],
     lambda config: check_touch(config)),
    # In touch mode (Android) the save page's name asks for the on-screen
    # keyboard (GameTouch.ShowTextKeyboard, CGE's keyboard service), which
    # goes away when the name is saved.
    ('touch-keyboard', 'E1M1',
     'TOUCH,W:0.5,KEY:F2,KEY:DOWN,KEY:ENTER,W:0.2,KEY:BACKSPACE,KEY:BACKSPACE,TYPE:XY,KEY:ENTER,W:0.5,Q',
     [r'Keyboard: On-screen keyboard shown for "E1M1  0/29  0:00"', r'Keyboard: On-screen keyboard hidden',
      r'Save: Saved E1M1 to castle-config:/save2\.json'], [],
     lambda config: check_keyboard_name(config)),
    # The left-handed touch layout at 125%: the stick takes the right side
    # (a finger at 80% of the width walks east), FIRE is on the left (at
    # 0.12:0.44 in a 16:9 window), MENU stays at the top right (0.944:0.9).
    ('touch-layout', 'E1M1',
     'Y,TOUCHLAYOUT:left,TOUCHSIZE:125,W:0.3,S,SAVE:1,TDOWN:1:0.8:0.5,TMOVE:1:0.8:0.65,W:1,TUP:1,SAVE:2,SHOTS,'
     'TDOWN:3:0.12:0.44,W:0.3,TUP:3,TDOWN:4:0.944:0.9,TUP:4,W:0.3,Q',
     [r'Settings: Touch: left-handed, size 125%', r'Shot: ', r'Touch: Button MENU'], ['--touch', '--fixed-step'],
     lambda config: check_touch_walk(config)),
    ('controls-touch', 'MENUCONTROLSTOUCH', None, [r'Settings: Touch: left-handed, size 125%'], [],
     lambda config: check_touch_settings(config)),
    # The touch layout editor (Controls -> Touch -> Edit...) drags FIRE to
    # the screen's middle; in a game FIRE placed at 0.5:0.3 at half
    # opacity shoots there.
    ('touch-edit', 'MENUTOUCHEDIT', None, [r'Settings: Touch: .*opacity 50%, fire at 0\.500 0\.500'], [],
     lambda config: check_touch_places(config)),
    ('touch-places', 'E1M1',
     'Y,TOUCHPOS:fire:0.5:0.3,TOUCHOPACITY:50,W:0.3,S,SHOTS,TDOWN:1:0.5:0.3,W:0.3,TUP:1,W:0.3,Q',
     [r'Settings: Touch: .*opacity 50%, fire at 0\.500 0\.300', r'Shot: '], ['--touch', '--fixed-step'], None),
    # UMAPINFO from a PWAD (tools/make_umapinfo_wad.py): E1M1 renamed with a
    # story text after its intermission, then E1M3 without intermission
    # ending the game with the bunny.
    ('umapinfo', 'E1M1', 'Y,W:0.5,E,W:2,U,U,U,U,U,W:1,U,W:0.5,U,W:3,E,W:2,S,Q',
     [r'MapInfo: UMAPINFO: 2 maps', r'Message: T1: Test Hangar', r'Finale: Finale after E1M1',
      r'Load: E1M3: map parsed', r'Message: Third Test', r'MapInfo: E1M3: no intermission',
      r'Finale: Finale after E1M3 \(stage 2\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'umapinfo.wad')], None),
    # The in-game Options -> Video page (drawn in the HU font): two steps
    # of field of view and one of UI scale, applied and saved.
    ('video-menu', 'E1M1',
     'W:0.5,KEY:ESCAPE,W:0.2,KEY:DOWN,KEY:ENTER,W:0.2,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,'
     'W:0.2,KEY:RIGHT,KEY:RIGHT,KEY:DOWN,KEY:RIGHT,W:0.2,S,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,W:0.3,Q',
     [r'Settings: Video: field of view 100, window, UI scale 110%'], [],
     lambda config: check_video(config, 100, 110)),
    # UMAPINFO episodes and boss actions: New Game's fifth (text) episode
    # starts E1M3; killing E1M1's imps lowers sector 98 (tag 1, special 23).
    ('umapinfo-episode', 'MENUKEYS', 'W:1,S,Q', [r'Load: E1M3: map parsed', r'Message: Third Test'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'umapinfo.wad'),
      '--menukeys', 'E,D,D,D,D,E,E'], None),
    # ZDoom MAPINFO (tools/make_mapinfo_wad.py, the new syntax): E1M1's
    # exit picture behind its statistics, E1M3's enter picture while
    # "Entering", cluster 1's exit text, then E1M3 ends with the bunny.
    ('mapinfo', 'E1M1', 'Y,W:0.5,E,W:3,S,U,W:0.5,S,U,W:1,U,W:0.5,U,W:3,E,W:2,Q',
     [r'MapInfo: MAPINFO: 2 maps', r'MapInfo: episode "MapInfo Episode"', r'Message: E1M1: MapInfo Hangar',
      r'Finale: Finale after E1M1', r'Load: E1M3: map parsed', r'Message: E1M3: Waste Disposal',
      r'MapInfo: E1M3: no intermission', r'Finale: Finale after E1M3 \(stage 2\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mapinfo.wad'), '--fixed-step'],
     None),
    ('intermission', 'E1M1',
     'Y,W:0.5,E,W:3,U,W:0.5,U,W:0.5,U,W:0.5,U,W:0.5,S,U,W:0.5,S,U,W:0.2,S,U,W:1,S,W:2.2,S,W:1.1,S,W:1.4,S,W:2,S,Q',
     [r'MapInfo: intermission TestEnd: 5 actions \(image TITLEPIC, text screen FLOOR4_8, scroller CREDIT, '
      r'fader TITLEPIC, wiper Crossfade\), then TestEnd2',
      r'MapInfo: E1M1: .*ends with the intermission TestEnd',
      r'Finale: Intermission TestEnd, action 1: image TITLEPIC, 70 tics',
      r'Finale: Intermission TestEnd, action 3: scroller CREDIT, 100 tics',
      r'Finale: Intermission TestEnd links to TestEnd2',
      r'Wipe: Melt started', r'Finale: Intermission TestEnd, action 5: wiper Crossfade',
      r'Wipe: Crossfade started', r'Wipe: Crossfade done', r'Wipe: Burn started',
      r'Finale: Intermission TestEnd2, action 3: image CREDIT, 0 tics'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'intermission.wad'), '--fixed-step'],
     None),
    ('intermission-vanilla', 'E1M2', 'Y,W:0.5,E,W:3,U,W:0.5,U,W:2.5,S,Q',
     [r'Finale: Intermission Inter_Bunny: the vanilla ending'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'intermission.wad'), '--fixed-step'],
     None),
    ('mapinfo-episode', 'MENUKEYS', 'W:1,S,Q', [r'Load: E1M3: map parsed'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mapinfo.wad'),
      '--menukeys', 'E,E,E'], None),
    # LANGUAGE lump (tools/make_language_wad.py): MAPINFO's lookups name
    # E1M1, its music and cluster text, an episode; GOTSHELLS replaced.
    ('language', 'E1M1', 'Y,G:416:864,W:0.3,E,W:3,U,W:0.5,U,W:1,U,W:0.5,U,W:3,Q',
     [r'Strings: LANGUAGE lump: 6 strings', r'MapInfo: episode "Language Episode"',
      r'MapInfo: E1M1: "E1M1: Language Hangar" next E1M2, secret , music D_E1M5',
      r'Message: E1M1: Language Hangar', r'Message: Picked up language shells\.',
      r'Finale: Finale after E1M1', r'Load: E1M2: map parsed', r'Message: E1M2: Communications Center'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'language.wad')], None),
    # MAPINFO include and intermission scripts (tools/make_include_wad.py):
    # the maps come from an included lump, the pictures from "$LUMP"s.
    ('mapinfo-include', 'E1M1', 'Y,W:0.5,E,W:3,U,W:0.5,U,W:2,Q',
     [r'MapInfo: E1M1: "Included Hangar" next E1M2.*exit picture CREDIT',
      r'MapInfo: E1M2: .*enter picture TITLEPIC', r'Load: E1M2: map parsed'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'include.wad')], None),
    # Intermission scripts (tools/make_wiscript_wad.py: visible splat,
    # pointer and animation patches): Doom's built-in E1 map after E1M1,
    # and IN_TEST (MAPINFO exitpic / enterpic) after E1M2.
    ('wiscript-vanilla', 'E1M1', 'Y,W:0.5,E,W:3,S,U,W:0.2,S,Q',
     [r'Intermission: E1M1: exit script with 9 spots, 10 animations'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'wiscript.wad'), '--fixed-step'],
     None),
    ('wiscript', 'E1M2', 'Y,W:0.5,E,W:3,S,U,W:0.2,S,Q',
     [r'Intermission: E1M2: exit script with 3 spots, 3 animations',
      r'Intermission: E1M3: enter script with 3 spots, 3 animations'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'wiscript.wad'), '--fixed-step'],
     None),
    ('umapinfo-boss', 'E1M1', 'Y,W:0.5,D,W:4,SAVE:1,Q',
     [r'BossDeath: E1M1: all TROO dead, UMAPINFO special 23 on tag 1'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'umapinfo.wad')],
     lambda config: check_floor(config, 98, -124)),
    ('generalized', 'E1M1',
     'Y,G:480:712,A:0,U,W:0.5,SAVE:1,G:0:256,A:0,F:0.4,W:1,SAVE:2,G:2064:-260,A:90,U,W:2,SAVE:3,'
     'G:832:1440,A:90,U,W:0.5,K,U,W:1,SAVE:4,G:300:1400,A:90,F:1,W:1,SAVE:5,'
     'LINE:618:12168,LINE:997:14088,W:1,SAVE:6,Q',
     [r'Generalized: line 537: door open, wait, close, delay 35 tics, turbo, DR, monsters too',
      r'Generalized: line 593: lift to lowest neighbour floor, delay 105 tics, normal, WR',
      r'Generalized: line 753: floor down to lowest neighbour floor, change texture \(trigger model\), fast, S1',
      r'Message: Blue key needed for this door',
      r'Generalized: line 421: locked door',
      r'Generalized: line 1002: door open, delay 35 tics, normal, W1',
      r'Generalized: line 618: crusher', r'Generalized: line 997: lift to perpetual'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'generalized.wad')],
     lambda config: check_generalized(config)),
    ('scrollers', 'E1M1', 'Y,G:-240:256,A:0,W:0.1,SAVE:1,W:1,SAVE:2,G:-440:200,A:-90,W:0.3,S,Q',
     [r'Map: E1M1: scrollers: 2 walls, 1 floors, 1 ceilings, 1 carrying floors'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'scroll.wad')],
     lambda config: check_carry(config)),
    ('boom-extended', 'E1M1',
     'W:2,SAVE:1,Y,LINE:593:142,LINE:618:150,LINE:753:156,LINE:528:153,LINE:997:199,W:2,SAVE:2,Q',
     [r'Message: A secret is revealed!', r'Line: line 593 special 142 tag 1: activated',
      r'Line: line 997 special 199 tag 6: activated'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boomext.wad')],
     lambda config: check_boom_extended(config)),
    ('boom-teleport', 'MAP07', 'Y,A:30,W:0.3,LINE:941:209,W:0.5,Q',
     [r'Teleport: player silently to \(1528, 536\), angle 75'], [], None),
    # UDMF (tools/make_udmf_wad.py): E1M1 in the zdoom namespace with
    # Hexen actions and no nodes (built), then in the doom namespace with
    # ZNODES; both look like the vanilla map.
    ('udmf', 'E1M1',
     'Y,W:0.3,S,LINE:829,LINE:1045,W:2,SAVE:1,G:480:712,A:0,U,W:1.5,S,LINE:911,W:0.3,SAVE:2,Q',
     [r'Map: E1M1: UDMF, namespace "zdoom": 1311 vertices, 1175 linedefs, 1829 sidedefs, 182 sectors, '
      r'293 things, BUILT nodes',
      r'Map: E1M1: 47 Hexen-style line specials translated(?!,)',
      r'Udmf: line 829: floor by value, tag 9, 8, 40', r'Udmf: line 1045: light to value, tag 9, 200',
      r'Generalized: line 537: door open, wait, close, delay 150 tics, slow, DR, monsters too',
      r'Teleport: player to \(1000, -900\) by line 911', r'Things: 210 things spawned, 29 monsters'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf.wad'), '--fixed-step'],
     lambda config: check_udmf(config)),
    # Rendering stage 1 (docs/RENDERING_ROADMAP.md): UDMF's light colour,
    # fog, flat rotation / scale and side scale / offset / light.
    ('udmf-look', 'E1M1',
     'Y,G:-280:256,A:180,W:0.3,S,G:-416:256,LOOK:-70,W:0.2,S,LOOK:0,A:0,G:-300:256,W:0.2,S,'
     'G:-416:256,A:0,P:3001:110,W:0.2,S,Q',
     [r'Map: E1M1: UDMF look: 1 coloured sectors, 1 fogged, 1 placed flats, 2 placed sides, 1 own lights',
      r'Map: E1M1: 2 sectors colour or fog their things'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-look.wad'), '--fixed-step'],
     None),
    # GLDEFS (tools/make_gldefs_wad.py): red lamps instead of the built-in
    # light, a blue pulse on imps.
    ('gldefs', 'E1M1', 'DLIGHTS,Y,G:416:864,A:180,LOOK:-15,W:0.5,S,LOOK:0,G:-416:256,A:0,P:3001:160,W:0.3,S,'
     'DLIGHTS,G:0:2168,A:0,W:0.3,S,Q',
     [r'Lights: GLDEFS: 3 lights, 2 frame bindings, 3 brightmaps', r'Lights: GLDEFS: not supported: glow',
      r'Lights: 8 dynamic lights', r'Graphics: Brightmap BMSTRIPE on texture BASE2',
      r'Graphics: Brightmap BMCHECK on flat AQF054'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'gldefs.wad'), '--fixed-step'],
     None),
    # UDMF light things (udmf-look.wad: green, a magenta pulse) and the
    # smooth light mode.
    ('udmf-lights', 'E1M1', 'DLIGHTS,Y,G:-416:256,A:0,W:0.5,S,SMOOTHLIGHT,W:0.2,S,Q',
     [r'Map: E1M1: 2 light things, 1 not supported \(subtractive or spot lights\)',
      r'Lights: 8 dynamic lights', r'Settings: Light mode smooth'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-look.wad'), '--fixed-step'],
     None),
    # ACS scripts (code/doomacs.pas; tools/make_acs.py's test program in
    # udmf-acs.wad): the open and enter scripts, a used line's
    # ACS_Execute, a game saved during a script's delay and loaded.
    ('udmf-acs', 'E1M1', 'Y,W:0.2,SAVE:4,W:2,S,SAVE:1,LINE:1052,W:0.5,S,SAVE:2,LOAD:4,W:2,SAVE:3,Q',
     [r'Acs: E1M1: BEHAVIOR in the ACSe format: 3 scripts, 1 functions, 10 strings',
      r'Acs: E1M1: 2 constant line specials in the scripts',
      r'Acs: script 1 \(open\) started', r'Acs: script 3 \(enter\) started',
      r'Message: Hello from ACS', r'Message: Welcome', r'Acs: script 1: Floor_RaiseByValue \(10, 16, 32, 0, 0\)',
      r'Message: Floor at 32', r'Message: Imps: 10', r'Acs: line 1052: ACS_Execute 2',
      r'Acs: script 2: Light_ChangeToValue \(9, 200, 0, 0, 0\)', r'Message: Seven', r'Message: Twice 14',
      r'Message: Array 30', r'Message: Init 100'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-acs.wad'), '--fixed-step'],
     lambda config: check_udmf_acs(config)),
    # Slopes (udmf-slopes.wad): the ramp seen from the start room, walked
    # up (the player's height in saves 1 and 2), an imp standing on it
    # (save 3), Plane_Align's ceiling of sector 99.
    ('slopes', 'E1M1',
     'Y,W:0.3,G:-416:256,A:0,W:0.3,S,G:-224:150,A:90,W:0.3,SAVE:1,S,F:1,W:0.5,SAVE:2,G:-224:150,A:90,'
     'P:3001:150,W:0.2,SAVE:3,G:-224:256,A:0,LOOK:30,W:0.3,S,Q',
     [r'Map: E1M1: slopes: 5 floors, 2 ceilings'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-slopes.wad'), '--fixed-step'],
     lambda config: check_slopes(config)),
    # Thing actions and floor scrollers (udmf-things.wad): ACS's SpawnSpot
    # and Spawn at the start, Thing_Spawn / Thing_Damage / Thing_SpawnNoFog
    # / Thing_Remove by line, Scroll_Floor carrying the player east.
    ('udmf-things', 'E1M1',
     'Y,W:0.5,SAVE:1,LINE:829,W:0.5,G:-416:256,A:45,S,SAVE:2,LINE:1045,W:1,SAVE:3,LINE:1046,W:0.2,LINE:1052,'
     'W:0.3,SAVE:4,G:-224:200,W:1,SAVE:5,LINE:830,W:2,SAVE:6,LINE:900,W:0.3,SAVE:7,LINE:1047,W:0.3,LINE:1048,'
     'W:0.6,SAVE:8,W:3,SAVE:9,G:-416:200,A:90,LINE:1050,LINE:1051,SAVE:10,W:0.1,SAVE:11,Q',
     [r'Acs: SpawnSpot ShotgunGuy at things 20: 1', r'Acs: Spawn Medikit at \(-352, 192\): 1',
      r'Message: Spawned 2', r'Udmf: Thing_Spawn \(20, 5, 64, 21, 0\): 1 things',
      r'Udmf: Thing_Damage \(21, 1000, 0, 0, 0\): 1 things', r'Udmf: Thing_SpawnNoFog \(20, 4, 0, 22, 0\): 1 things',
      r'Udmf: Thing_Remove \(22, 0, 0, 0, 0\): 1 things',
      r'Map: E1M1: scrollers: 0 walls, 1 floors, 0 ceilings, 1 carrying floors',
      r'Map: E1M1: 1 friction lines, 1 pushers', r'Message: Shells 20',
      r'Udmf: line 830: Pillar_Build, tag 12, 16, 0', r'Udmf: Thing_Move \(31, 20, 0, 0, 0\): 1 things',
      r'Acs: line 1047: ACS_Execute -1', r'Message: Hello by name', r'Udmf: line 1048: Plat_UpByValue, tag 9',
      r'Udmf: Thing_Projectile \(40, 127, 64, 80, 0\): 1 things',
      r'Udmf: Thing_ProjectileGravity \(40, 10, 64, 40, 48\): 1 things'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-things.wad'), '--fixed-step'],
     lambda config: check_udmf_things(config)),
    # Hexen-format maps (hexen.wad, tools/make_hexen_wad.py): E1M1 in
    # the binary format with 16-byte lines and 20-byte things: its
    # BEHAVIOR runs, line actions spawn and kill an imp by thing id, the
    # imp 81's thing action lights sector 141 when it dies, and line 1049
    # is named 50 by Line_SetIdentification (no special left).
    ('hexen-format', 'E1M1',
     'Y,W:0.5,SAVE:1,LINE:829,W:0.5,G:-416:256,A:45,S,SAVE:2,LINE:1045,W:1,SAVE:3,LINE:830,W:2,SAVE:4,D,W:0.5,'
     'SAVE:5,Q',
     [r'Map: E1M1: Hexen format: 1196 vertices, 1175 linedefs, 1829 sidedefs, 182 sectors, 295 things, '
      r'BEHAVIOR of 326 bytes', r'Map: E1M1: 56 Hexen-style line specials translated',
      r'Map: E1M1: VANILLA nodes, 682 subsector polygons, total area 6712683',
      r'Acs: SpawnSpot ShotgunGuy at things 20: 1', r'Message: Spawned 2',
      r'Udmf: Thing_Spawn \(20, 5, 64, 21, 0\): 1 things', r'Udmf: Thing_Damage \(21, 232, 0, 0, 0\): 1 things',
      r'Udmf: line 830: Pillar_Build, tag 12, 16, 0',
      r'Acs: TROO \(thing id 0\): Light_ChangeToValue \(9, 64, 0, 0, 0\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'hexen.wad'), '--fixed-step'],
     lambda config: check_hexen_format(config)),
    # hexen.wad's E1M2: polyobjects in a Hexen-format map without nodes
    # (built at load), moved by their lines, with SNDSEQ sounds.
    ('hexen-poly', 'E1M2',
     'Y,G:-416:200,A:90,W:0.3,LINE:829,W:1,SAVE:1,LINE:830,W:1,SAVE:2,S,Q',
     [r'Map: E1M2: no BSP nodes, building them', r'Map: E1M2: BUILT nodes',
      r'Map: E1M2: polyobject 1: 4 lines at \(-416, 384\) in sector 140',
      r'Map: E1M2: polyobject 2: 4 lines at \(-416, 120\) in sector 140',
      r'Sound: polyobject 1: PolyStone starts \(DSSTNMOV\)',
      r'Udmf: Polyobj_RotateLeft \(1, 32, 64, 0, 0\): polyobject 1'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'hexen.wad'), '--fixed-step'],
     lambda config: check_hexen_poly(config)),
    # 3D floors, vertex heights (udmf-3dfloor4.wad): a slab in the
    # corridor east of the start room whose top is a triangular control
    # sector's sloped ceiling (zceiling on its vertices), walked up.
    ('3d-vertex-heights', 'E1M1',
     'Y,G:-224:150,A:90,LOOK:-20,W:0.3,S,SAVE:1,LOOK:0,F:1,W:0.3,SAVE:2,Q',
     [r'Map: E1M1: slopes: 0 floors, 1 ceilings', r'Map: E1M1: 1 3D floors'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-3dfloor4.wad'), '--fixed-step'],
     lambda config: check_vertex_heights(config)),
    # MBF21 (mbf21.wad: a COMPLVL lump saying mbf21, line 834 with the
    # binary-map bit 0x2000): the player walking east stops at the line.
    ('mbf21-lines', 'E1M1',
     'Y,G:-300:256,A:0,W:0.3,F:1,W:0.3,SAVE:1,Q',
     [r'DeHackEd: MBF21 on \(COMPLVL lump\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21.wad'), '--fixed-step'],
     lambda config: check_line_blocking(config)),
    # MBF21 DeHackEd (mbf21.deh): the zombieman's E1M8BOSS bit makes its
    # death run E1M8's boss action too.
    ('mbf21-boss', 'E1M8',
     'Y,W:0.5,P:3004:100,W:0.2,D,W:2,Q',
     [r'DeHackEd: MBF21 on \(an MBF21 DeHackEd patch\)', r'DeHackEd: mbf21\.deh: 21 values applied, 0 not supported',
      r'BossDeath: E1M8: all POSS dead, action floorlower on tag 666'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21.deh')], None),
    # MBF21's code pointers with frame arguments (mbf21.deh): the
    # zombieman fires rockets (A_MonsterProjectile), the imp three bullets
    # (A_MonsterBulletAttack), the demon bites for 10 (A_MonsterMeleeAttack).
    ('mbf21-attacks', 'E1M1',
     'Y,W:0.3,A:0,P:3004:300,P:3001:200,P:3002:70,W:5,Q',
     [r'Mbf21: POSS: A_MonsterProjectile, thing 34', r'Mbf21: TROO: A_MonsterBulletAttack, 3 bullets of 3 x 1\.\.5',
      r'Mbf21: SARG: A_MonsterMeleeAttack, 10 x 1\.\.1 within 64'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21.deh'), '--fixed-step'], None),
    # MBF21's per-frame pointers (mbf21.deh): the zombieman shot dead
    # alerts monsters (A_NoiseAlert) and leaves an imp (A_SpawnObject),
    # whose death hurts around it (A_RadiusDamage).
    ('mbf21-frames', 'E1M1',
     'Y,K,C:3,W:1,A:0,P:3004:150,W:0.1,X,W:1.5,A:0,X,W:1,X,W:1.5,Q',
     [r'Mbf21: POSS: A_NoiseAlert', r'Mbf21: POSS: A_SpawnObject, thing 12 \(TROO\) at -331 256',
      r'Mbf21: TROO: A_RadiusDamage, 64 within 128'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21.deh'), '--fixed-step'], None),
    # TERRAIN (terrain.wad): the player steps down into the FWATER1 pool
    # (sector 141, floor -16): a splash, the eye sinks by the footclip,
    # the water hurts; an imp walking in splashes; walking backwards
    # into it from the east shows the splash (golden); a rocket fired
    # into the water splashes.
    ('terrain', 'E1M1',
     'Y,G:-280:256,A:0,W:0.3,F:0.3,W:1,SAVE:1,A:180,P:3001:130,W:3,D,'
     'G:-160:256,A:0,LOOK:-30,W:0.5,B:0.45,W:0.1,S,LOOK:0,'
     'K,C:5,G:-224:150,A:90,W:1,LOOK:-60,W:0.3,X,W:0.3,Q',
     [r'Terrain: TERRAIN: 3 terrains, 1 splashes, 3 floors; 10 sectors have friction',
      r'Terrain: player splashes in Water \(sector 141, Water at', r'Terrain: Eye 31 above the feet',
      r'Terrain: Player hurt by Water \(damage type Slime\): 2', r'Terrain: TROO splashes in Water \(sector 141',
      r'Terrain: MISL splashes in Water \(sector 141'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'terrain.wad'), '--fixed-step'],
     lambda config: check_terrain(config)),
    # TERRAIN's footsteps (terrain.wad): left and right steps on the start
    # room's ice, the pool's step sound with a quiet splash; a zombieman
    # killed in the pool drops its clip with a splash.
    ('terrain-steps', 'E1M1',
     'Y,G:-500:256,A:0,W:0.3,F:0.8,W:0.5,G:-224:150,A:90,W:0.3,F:1.2,W:0.3,A:270,P:3004:60,W:0.3,D,W:0.5,Q',
     [r'Terrain: Footstep on Slippery: world/stepl \(DSPSTOP\), every 14 tics',
      r'Terrain: Footstep on Slippery: world/stepr \(DSSWTCHN\), every 14 tics',
      r'Terrain: Footstep on Water: world/drip \(DSPLASMA\), every 18 tics',
      r'Terrain: player\'s step splashes in Water \(sector 141', r'Terrain: CLIP splashes in Water \(sector 141'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'terrain.wad'), '--fixed-step'],
     None),
    # MBF21's jumps (mbf21jump.deh): the shotgun guy, closer than 256,
    # turns to fuzz and checks it, finds, checks and clears its tracer;
    # the demon (90 health) checks its health and sight and stops being
    # solid; the flags survive a load.
    ('mbf21-jumps', 'E1M1',
     'Y,W:0.3,A:0,P:9:200,W:2,SAVE:1,S,P:3002:300,W:2,SAVE:2,LOAD:2,W:0.5,SAVE:3,Q',
     [r'Mbf21: SPOS: A_JumpIfTargetCloser 256 \(at 200\), to state 763',
      r'Mbf21: SPOS: A_AddFlags 262144 0, flags now 4456454 0', r'Mbf21: SPOS: A_JumpIfFlagsSet 262144 0, to state 765',
      r'Mbf21: SPOS: A_FindTracer, the player at', r'Mbf21: SPOS: A_JumpIfTracerInSight, to state 767',
      r'Mbf21: SPOS: A_JumpIfTracerCloser 512 \(at \d+\), to state 768', r'Mbf21: SPOS: A_ClearTracer',
      r'Mbf21: SARG: A_JumpIfHealthBelow 100 \(health 90\), to state 769',
      r'Mbf21: SARG: A_JumpIfTargetInSight, to state 770', r'Mbf21: SARG: A_RemoveFlags 2 0, flags now 4194308 0'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21jump.deh'), '--fixed-step'],
     lambda config: check_mbf21_jumps(config)),
    # MBF21's weapon pointers (mbf21weapon.deh): the pistol (silent, 2
    # bullets a shot) fires three exact bullets a cycle while the trigger
    # is held (A_RefireTo); the shotgun fires a rocket, starts its flash,
    # alerts, jumps and ends its attack (A_CheckAmmo); the fist reaches
    # an imp 100 away.
    ('mbf21-weapons', 'E1M1',
     'Y,K,SHOTS,C:2,W:1,A:0,PADDOWN:RT,W:1,PADUP:RT,W:1,SAVE:1,C:3,W:1,A:180,X,W:1.5,SAVE:2,'
     'C:1,W:1,A:0,P:3001:100,W:0.1,X,W:1,Q',
     [r'Mbf21: Weapon: A_WeaponSound, DSPISTOL', r'Mbf21: Weapon: A_WeaponBulletAttack, 3 bullets of 5 x 1\.\.1',
      r'Mbf21: Weapon: A_ConsumeAmmo, 2, 398 left', r'Mbf21: Weapon: A_RefireTo', r'Mbf21: Weapon: to state 13 \(4 frames\)',
      r'Mbf21: Weapon: A_WeaponProjectile, thing 34', r'Mbf21: Weapon: A_GunFlashTo, state 30',
      r'Mbf21: Weapon: A_WeaponAlert', r'Mbf21: Weapon: to state 28 \(2 frames\)',
      r'Mbf21: Weapon: A_CheckAmmo, 100 is less than 1000', r'Mbf21: Weapon: to state 18, the attack ends',
      r'Mbf21: Weapon: A_WeaponMeleeAttack, 3 damage within 128', r'Shot: .* range 128: hit TROO'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21weapon.deh'), '--fixed-step'],
     lambda config: check_mbf21_weapons(config)),
    # Projectiles play their flight frames from the state table: the
    # revenant's rocket homes on the player stepping aside (A_Tracer, every
    # fourth tic); with mbf21missile.deh the imp's fireball seeks its
    # tracer (A_SeekTracer).
    ('revenant-tracer', 'E1M1',
     'Y,G:-416:256,A:0,W:0.3,P:66:450,W:1.5,L:0.6,W:0.3,S,W:2,Q',
     [r'Tracer: FATB homing, angle 1[0-6]\d\.\d'], ['--fixed-step'], None),
    ('mbf21-missiles', 'E1M1',
     'Y,G:-416:256,A:0,W:0.3,P:3001:400,W:1,L:0.6,W:2,Q',
     [r'Mbf21: BAL1: A_SeekTracer, turned -6\.5'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21missile.deh'), '--fixed-step'],
     None),
    # MBF's friends (FRIEND:type:dist spawns one with MF_FRIEND): the imp
    # goes for a zombieman, which turns on it and dies; nobody hurts the
    # player (no god mode); then it walks back to the player.
    ('friends', 'E1M1',
     'G:-416:256,A:0,W:0.3,FRIEND:3001:80,P:3004:350,W:6,SAVE:1,G:-100:256,A:180,W:4,SAVE:2,S,Q',
     [r'Friend: TROO spawned on the player\'s side', r'Friend: TROO at \(-?\d+, 256\) goes for POSS',
      r'Infight: POSS turns on TROO', r'Infight: TROO killed POSS'],
     ['--fixed-step'], lambda config: check_friends(config)),
    # MBF's helper dogs: -dogs 3 puts friendly dogs (thing 888) at the
    # other players' starts; they follow the player and bite a zombieman.
    ('helper-dogs', 'E1M1', 'Y,W:0.5,A:0,P:3004:350,W:6,SAVE:1,Q',
     [r'Friend: A helper dog at \(-416, 304\)', r'Friend: A helper dog at \(-464, 258\)',
      r'Friend: A helper dog at \(-416, 208\)', r'Friend: DOGS at \(-?\d+, -?\d+\) goes for POSS',
      r'Infight: DOGS killed POSS', r'Things: 209 things spawned, 29 monsters'],
     ['-dogs', '3', '--fixed-step'], lambda config: check_helper_dogs(config)),
    # MBF's monster backing (-monster-backing): an imp keeps away from the
    # player's fist (about 190), comes close once BACKING turns it off;
    # a friendly imp backs away from a demon (melee only) within 128.
    ('monster-backing', 'E1M1', 'Y,K,C:1,W:1,G:-416:256,A:0,P:3001:150,W:3,SAVE:1,BACKING,W:3,SAVE:2,Q',
     [r'Backing: TROO at \(-266, 256\) backs away from the player\'s melee weapon \(150 away\)',
      r'Backing: Monster backing off'],
     ['--monster-backing', '--fixed-step'], lambda config: check_monster_backing(config)),
    ('monster-backing-friend', 'E1M1', 'Y,G:-416:256,A:0,W:0.3,FRIEND:3001:60,P:3002:300,W:4,S,Q',
     [r'Friend: TROO at \(-356, 256\) goes for SARG', r'Backing: TROO at \(-?\d+, -?\d+\) backs away from SARG'],
     ['--monster-backing', '--fixed-step'], None),
    # MBF's smarter moves (P_SmartMove, on by default): an imp backing from
    # the fist stays on the lift the player stands on; an imp keeps out
    # from under the lift turned into a crusher (LINE:593:25); a helper dog
    # following the player jumps down a 64-unit ledge (line 164), and with
    # --no-smart-moves it stays up there.
    ('smart-moves-lift', 'E1M1', 'Y,K,C:1,W:1,G:150:256,A:180,W:6,P:3001:60,W:3,SAVE:1,Q',
     [r'SmartMove: TROO at \(-?\d+, 256\) stays on the lift'], ['--monster-backing', '--fixed-step'], None),
    ('smart-moves-crusher', 'E1M1', 'Y,G:128:400,A:270,W:0.2,LINE:593:25,W:0.3,P:3001:300,W:5,Q',
     [r'SmartMove: TROO at \(128, 191\) keeps out from under a crusher'], ['--fixed-step'], None),
    ('smart-moves-dog', 'E1M1', 'Y,D,W:1,G:1400:540,A:180,W:0.3,FRIEND:888:150,W:3,SAVE:1,SMARTMOVES,'
     'G:1400:540,A:180,W:0.3,FRIEND:888:150,W:3,SAVE:2,Q',
     [r'SmartMove: DOGS jumps down from -96 to -160', r'SmartMove: Smart moves off'], ['--fixed-step'],
     lambda config: check_smart_moves_dog(config)),
    # dogs.wad (tools/make_dogs_wad.py): DOGS sprites and sounds, a sleeping
    # zombieman facing away from the player and a friendly dog in front of
    # it: the hostile monster goes for the friend (P_LookForTargets).
    ('dogs', 'E1M1', 'Y,W:0.3,S,W:4,S,Q',
     [r'Friend: POSS at \(-300, 256\) sees a friendly DOGS and goes for it',
      r'Friend: DOGS at \(-224, 300\) goes for POSS', r'Infight: DOGS killed POSS',
      r'!Missing sound lump DSDG'],
     ['-file', 'tools/testdata/dogs.wad', '--fixed-step'], None),
    # MBF21's bits (mbf21bits.deh): the fist pushes nothing (NOTHRUST), the
    # zombieman's sounds are heard everywhere (FULLVOLSOUNDS); the rocket
    # rips through two imps (RIP, a projectile's bits).
    ('mbf21-bits', 'E1M1',
     'Y,K,SHOTS,C:1,W:1,A:0,P:3001:55,W:0.1,X,W:1,P:3004:200,W:0.2,D,W:0.5,Q',
     [r'Shot: .* hit TROO', r'!Push: TROO', r'Sound: POSS: \w+ at full volume'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21bits.deh'), '--fixed-step'],
     None),
    ('mbf21-rip', 'E1M1',
     'Y,K,C:5,W:1,A:0,P:3001:150,P:3001:300,W:0.1,X,W:1.5,Q',
     [r'Mbf21: MISL rips through TROO'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21bits.deh'), '--fixed-step'],
     None),
    # MBF21's A_HealChase (mbf21jump.deh): an imp raises a zombieman's
    # corpse, which then attacks at once (a jump into its missile state).
    ('mbf21-heal', 'E1M1',
     'Y,W:0.3,A:0,CORPSE:3004:150,W:2,P:3001:250,W:3,Q',
     [r'Mbf21: TROO: A_HealChase, to state 771', r'Raise: TROO raised POSS',
      r'Mbf21: POSS: A_JumpIfTargetCloser 200 \(at \d+\), to state 184'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'mbf21jump.deh'), '--fixed-step'], None),
    # ZDoom's blocking flags (udmf-block.wad): line 834 at x -256 stops
    # the player walking east, bullets both ways and a rocket (it
    # explodes at the line, close to the player); an imp spawned behind
    # it is not seen in 3D.
    ('line-blocking', 'E1M1',
     'Y,SHOTS,G:-300:256,A:0,W:0.3,F:1,W:0.3,SAVE:1,X,W:0.3,G:-224:256,A:180,W:0.2,X,W:0.3,'
     'K,C:5,G:-300:256,A:0,W:1,X,W:1,SAVE:2,G:-224:256,A:180,W:0.1,P:3001:100,SIGHT,Q',
     [r'Shot: angle 0\.0 slope 0\.000 range 2048: wall at \(-260, 256',
      r'Shot: angle -180\.0 slope 0\.000 range 2048: wall at \(-252, 256',
      r'Push: player by (1\d\d|[6-9]\d) damage',
      r'Sight: TROO at \(-3\d\d, 2\d\d, z 0\) sector 140: 2D True, 3D False'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-block.wad'), '--fixed-step'],
     lambda config: check_line_blocking(config)),
    # 3D floors (udmf-3dfloor.wad): a translucent slab over the start
    # room the player walks under and a solid step in the corridor east
    # of it (sector 141) the player climbs onto; a shot up into the slab
    # stops at its bottom (64) and an imp spawned in the corridor stands
    # on the step (save 3).
    ('3d-floors', 'E1M1',
     'Y,W:0.3,G:-416:256,A:0,W:0.3,SAVE:1,S,F:0.8,W:1,SAVE:2,S,A:180,W:0.3,S,'
     'SHOTS,G:-416:256,A:0,LOOK:45,W:0.3,X,W:0.3,G:-224:120,A:90,LOOK:0,W:0.2,P:3001:130,W:1,SAVE:3,Q',
     [r'Map: E1M1: 2 3D floors', r'Shot: angle 0\.0 slope 1\.000 range 2048: wall at \(-39\d, 256, 6\d\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-3dfloor.wad'), '--fixed-step'],
     lambda config: check_3d_floors(config)),
    # ACS libraries (udmf-acslib.wad): the map's imports from TESTLIB,
    # LOADACS's AUTOLIB on E1M1 and on the IWAD's E1M2, a load that keeps
    # the library's variables without running its open script again.
    ('acs-libraries', 'E1M1', 'W:0.3,SAVE:1,E,W:1,U,U,U,U,U,W:2,SAVE:2,LOAD:1,W:0.3,SAVE:3,Q',
     [r'Acs: library TESTLIB in the ACSe format: 2 scripts, 1 functions, 3 strings', r'Acs: LOADACS: AUTOLIB',
      r'Acs: library AUTOLIB in the ACSE format', r'Acs: script 10 \(open\) of TESTLIB started',
      r'Message: Sum 12', r'Message: Count 101', r'Message: Library string', r'Message: Library open',
      r'Message: Named in library', r'Message: Autoloaded', r'Load: E1M2'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-acslib.wad'), '--fixed-step'],
     lambda config: check_acs_libraries(config)),
    # Thing specials (udmf-things.wad): the imp 81 lights sector 141 when
    # it dies, the shells 110 sector 99 when picked up; a load keeps the
    # shells' special.
    ('thing-specials', 'E1M1', 'Y,W:0.3,SAVE:1,D,W:0.5,SAVE:2,G:416:864,W:0.3,SAVE:3,LOAD:2,W:0.3,SAVE:4,Q',
     [r'Acs: TROO \(thing id 0\): Light_ChangeToValue \(9, 64, 0, 0, 0\)',
      r'Acs: SHEL \(thing id 0\): Light_ChangeToValue \(12, 220, 0, 0, 0\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-things.wad'), '--fixed-step'],
     lambda config: check_thing_specials(config)),
    # Polyobjects (udmf-poly.wad): a slab placed in the start room by its
    # start spot moves north 32 (line 829), turns a quarter (830), stops
    # against the player in the way of its sliding door (831), finishes
    # and comes back once the player steps aside; a shot hits it; a load
    # restores it in the middle of a move.
    ('polyobjects', 'E1M1',
     'Y,SHOTS,G:-416:200,A:90,W:0.3,S,LINE:829,W:1,SAVE:1,S,LINE:830,W:1,SAVE:2,S,G:-372:416,A:90,W:0.1,'
     'LINE:831,W:0.8,SAVE:3,G:-416:200,A:90,W:3,SAVE:4,S,X,W:0.3,LOAD:3,W:0.1,SAVE:5,G:-416:200,A:90,W:3,'
     'LINE:1046,W:3,SAVE:6,S,Q',
     [r'Map: E1M1: polyobject 1: 4 lines at \(-416, 384\) in sector 140',
      r'Map: E1M1: polyobject 2: 4 lines at \(-416, 120\) in sector 140',
      r'Udmf: Polyobj_MoveToSpot \(1, 32, 41, 0, 0\): polyobject 1',
      r'Sound: SNDSEQ: 1 sequences, SNDINFO: 2 sounds',
      r'Sound: polyobject 1: PolyStone starts \(DSSTNMOV\)', r'Sound: polyobject 1: PolyStone stops \(DSPSTOP\)',
      r'Udmf: Polyobj_Move \(2, 16, 192, 32, 0\): polyobject 2',
      r'Udmf: Polyobj_Move \(1, 16, 64, 32, 0\): polyobject 1',
      r'Udmf: Polyobj_RotateLeft \(1, 32, 64, 0, 0\): polyobject 1',
      r'Udmf: Polyobj_DoorSlide \(1, 16, 0, 48, 35\): polyobject 1',
      r'Shot: angle 90\.0 slope 0\.000 range 2048: wall at \(-416, 380, '],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-poly.wad'), '--fixed-step'],
     lambda config: check_polyobjects(config)),
    # 3D floors, stage 3 (udmf-3dfloor2.wad): water in the start room
    # (tinted view, swimming up to float at the surface, down again), a
    # sloped slab lighting the corridor under it at 255 and an imp there.
    # 3D floors, the rest (udmf-3dfloor3.wad): the start room's water
    # tinted green by its control sector's fadecolor and drawn from
    # inside (type 2 + 4: the surface over the view when looking up), a
    # falling imp ball fired in it slowed by the water (an eighth of the
    # gravity), and the slab's side seen from the corridor.
    ('3d-water-inside', 'E1M1',
     'Y,G:-416:200,A:90,W:0.3,S,LOOK:50,W:0.2,S,LOOK:0,LINE:1051,W:0.03,SAVE:1,G:-224:256,A:180,W:0.3,S,Q',
     [r'Map: E1M1: 1 3D floors',
      r'Water: View in a swimmable 3D floor \(sector 140, control 182\), tint 0\.18824 0\.62745 0\.25098 0\.45',
      r'Udmf: Thing_ProjectileGravity \(40, 10, 64, 40, 48\): 1 things'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-3dfloor3.wad'), '--fixed-step'],
     lambda config: check_water_inside(config)),
    # udmf-3dfloor5.wad: water in the pit east of the lift whose top flat
    # is TERRAIN's Water: the player walking off the lift splashes at its
    # surface, so does an imp's fireball at the swimming player; a solid
    # slab filling the corridor east of the start room keeps the start
    # room's shot from the sectors beyond (18 sectors, 38 without).
    ('3d-water-splash', 'E1M1',
     'Y,G:150:256,A:0,F:0.5,W:0.2,S,W:1.3,A:180,P:3001:250,W:8,S,SAVE:1,G:-416:256,A:0,W:0.5,X,W:1,Q',
     [r'Map: E1M1: 3 3D floors',
      r'Terrain: player splashes in Water \(3D floor 0 in sector 17, Water at 208 256\)',
      r'Terrain: BAL1 splashes in Water \(3D floor 0 in sector 17',
      r'Noise: Shot heard in 18 sectors \(\d+ new\); line openings closed by 3D floors: 1'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-3dfloor5.wad'), '--fixed-step'],
     lambda config: check_3d_water_splash(config)),
    ('3d-water', 'E1M1',
     'Y,G:-416:256,A:0,W:0.3,S,LOOK:89,F:0.6,W:0.5,LOOK:30,W:0.1,SAVE:1,S,LOOK:-60,F:0.4,W:0.3,SAVE:2,G:-224:150,A:90,LOOK:0,'
     'W:0.5,S,P:3001:120,W:0.5,SAVE:3,Q',
     [r'Map: E1M1: slopes: 0 floors, 1 ceilings', r'Map: E1M1: 2 3D floors',
      r'Water: Swimming \(sector 140, z 0\.0, eye 41\.0\)',
      r'Water: View in a swimmable 3D floor \(sector 140, control 182\)',
      r'Water: Out of the water \(sector 141'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-3dfloor2.wad'), '--fixed-step'],
     lambda config: check_3d_water(config)),
    ('udmf-doom', 'E1M1', 'W:0.3,S,Q',
     [r'Map: E1M1: UDMF, namespace "doom": .* XGLN nodes',
      r'Map: E1M1: XGLN nodes, 682 subsector polygons, total area 6712683'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-doom.wad'), '--fixed-step'],
     None),
    ('friction', 'E1M1',
     'Y,G:-480:256,A:0,W:0.2,F:1.5,SAVE:1,W:1.5,SAVE:2,G:-224:200,A:90,W:0.2,SAVE:3,F:1,SAVE:4,Q',
     [r'Map: E1M1: 2 friction lines, 2 pushers'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'friction.wad'), '--fixed-step'],
     lambda config: check_friction(config)),
    # MBF's monster friction: an imp in the mud corridor (141) walks at
    # half its speed (about 25 units in a second, 48 on a normal floor).
    ('monster-friction', 'E1M1', 'Y,G:-224:150,A:90,W:0.2,P:3001:200,SAVE:1,W:1,SAVE:2,Q',
     [r'Map: E1M1: 2 friction lines, 2 pushers'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'friction.wad'), '--fixed-step'],
     lambda config: check_monster_friction(config)),
    ('pushers', 'E1M1', 'Y,G:900:-500,A:0,W:0.2,SAVE:1,W:1,SAVE:2,G:1064:-900,A:0,W:0.2,SAVE:3,W:1,SAVE:4,Q',
     [r'Map: E1M1: 2 friction lines, 2 pushers'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'friction.wad'), '--fixed-step'],
     lambda config: check_pushers(config)),
    # Boom's displacement / accelerative scrollers driven by the lift
    # (tools/make_dynscroll_wad.py): the corridor floor carries the player
    # while the lift moves, the south wall speeds up while it goes down.
    ('dynscrollers', 'E1M1', 'Y,G:-240:256,A:0,W:0.3,SAVE:1,LINE:593,W:2,SAVE:2,W:5,SAVE:3,Q',
     [r'Map: E1M1: scrollers: .* \(2 displacement, 1 accelerative\)'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'dynscroll.wad'), '--fixed-step'],
     lambda config: check_dynscrollers(config)),
    # Boom's deep water (tools/make_water_wad.py): the corridor east of the
    # start room is a 96-unit pool drawn at the start room's heights; the
    # player sinks to its real floor, the view goes under water (WATERMAP
    # tint) and back.
    ('deep-water', 'E1M1', 'Y,G:-400:256,A:0,W:0.5,S,G:-240:256,A:0,W:1.5,SAVE:1,S,G:-400:256,A:0,W:0.5,Q',
     [r'Map: E1M1: 1 deep water lines for 1 sectors', r'Water: View under water \(sector 141, control 140\)',
      r'Water: Colormap WATERMAP: tint', r'Water: View normal'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'water.wad'), '--fixed-step'],
     lambda config: check_deep_water(config)),
    # Per-sector skies (tools/make_skies_wad.py): the sky behind the start
    # room's west window is SKY3, the rest of the map keeps SKY1.
    ('sector-skies', 'E1M1',
     'Y,G:-450:256,A:180,LOOK:30,W:0.3,S,G:-600:240,A:90,LOOK:60,W:0.3,S,G:-580:240,A:180,LOOK:25,W:0.3,S,Q',
     [r'Map: E1M1: sky transfer of line 829 covers only 1 of 19 sky sectors',
      r'Geometry: E1M1: 1 sky sectors show their own sky',
      r'Geometry: E1M1: 1 sky gaps between sky sectors drawn in their own sky'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'skies.wad'), '--fixed-step'],
     None),
    # Boom's sky offsets (skies-offset.wad): sector 29's SKY3 turned a
    # quarter of its width and its row 32 at the horizon; the main transfer
    # gives the other sky sectors SKY1 turned an eighth of a turn.
    ('sky-offsets', 'E1M1', 'Y,G:-600:240,A:90,LOOK:60,W:0.3,S,G:1600:1000,A:0,LOOK:25,W:0.3,S,Q',
     [r'Map: E1M1: sky transfer: line 1046 gives SKY1 to 18 of 19 sky sectors',
      r'Map: E1M1: sky transfer offsets 8192, 60', r'Geometry: E1M1: 1 sky sectors show their own sky'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'skies-offset.wad'), '--fixed-step'],
     None),
    # Random maps (DoomRandomMap): seed 42's first map, its exit switch
    # (where the log line says to stand), the second map's locked door
    # without and with the key (K), a save of the first loaded back; then
    # New Game -> RANDOM MAPS on both IWADs.
    ('random-maps', 'E1M1',
     'Y,W:0.5,S,SAVE:1,G:-576:-688,A:270,W:0.3,S,U,W:3,U,U,U,U,U,W:2,'
     'G:592:392,A:90,W:0.3,U,W:0.5,K,U,W:1.5,S,G:64:-624,A:270,W:0.3,U,W:1.5,F:0.8,W:0.3,S,'
     'SAVE:2,LOAD:1,W:0.5,Q',
     [r'Random: seed 42: E1M1 "Iron Refinery": 1472 x 1472, 24 rooms .* 11 doors, 0 stairs, 0 windows, 1 secrets, '
      r'no locked door, .*switch line 1 at -576 -688 facing 270',
      r'Random: seed 42: E1M2 "Black Refinery": .* 5 stairs, 4 windows, 1 secrets, '
      r'locked door 26 at 592 392 facing 90 with its key \(type 5\)',
      r'MapInfo: UMAPINFO: 8 maps', r'Message: R1: Iron Refinery', r'Map: E1M1: VANILLA nodes, \d+ subsector polygons, total area 2166784',
      r'Intermission: E1M1: exit script', r'Load: E1M2: map parsed', r'Message: R2: Black Refinery',
      r'Message: Blue key needed for this door', r'Message: A secret is revealed!', r'Save: Loading .*save1\.json'],
     ['-random', '42', '--fixed-step'], lambda config: check_random(config)),
    # Level statistics (L) above the status bar and the automap's title;
    # the first exit is a new best time, the second (a save loaded, then
    # slower) is not.
    ('level-stats', 'E1M1',
     'W:0.3,KEY:L,W:0.5,S,M,W:0.3,S,M,SAVE:1,W:1,E,W:3,S,U,U,U,U,U,W:2,LOAD:1,W:3,E,W:3,S,Q',
     [r'Stats: Overlay shown', r'Stats: freedoom1\.wad E1M1 skill 3: time 0:0\d, a new best',
      r'Stats: freedoom1\.wad E1M1 skill 3: time 0:0\d, best 0:0\d'],
     ['--fixed-step'], lambda config: check_stats(config)),
    ('gamma', 'E1M1',
     'Y,G:480:712,A:0,W:0.5,S,KEY:F11,KEY:F11,W:0.3,S,KEY:F11,KEY:F11,W:0.3,S,KEY:F11,W:0.3,SAVE:1,Q',
     [r'Settings: Gamma 2 \(exponent 0\.625\)', r'Settings: Gamma 4', r'Message: Gamma correction OFF'],
     ['--fixed-step'], lambda config: check_gamma(config, 0)),
    ('gamma-menu', 'E1M1',
     'W:0.5,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:RIGHT,KEY:RIGHT,W:0.3,KEY:ESCAPE,KEY:ESCAPE,W:0.3,Q',
     [r'Settings: Gamma 2 \(exponent 0\.625\)'], [], lambda config: check_gamma(config, 2)),
    ('captions', 'E1M1',
     'Y,CAPTIONS,G:480:712,A:0,U,W:0.3,S,A:90,P:3001:200,A:0,W:0.3,X,W:0.5,S,Q',
     [r'Settings: Captions on', r'Caption: Door opens, ahead \(DSDOROPN\)',
      r'Caption: Serpentipede sees you, left \(DSBGSIT1\)'],
     ['--fixed-step'], lambda config: check_captions(config)),
    ('captions-menu', 'E1M1',
     'W:0.5,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:ENTER,W:0.3,S,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,W:0.3,G:480:712,A:0,U,W:0.3,Q',
     [r'Settings: Captions on', r'Caption: Door opens, ahead'], [], lambda config: check_captions(config)),
    ('sound-options', 'E1M1',
     'Y,SOUNDLOG,CHANNELS:2,PITCHSHIFT,P:3001:150,T:120,P:3001:150,T:120,P:3001:150,W:1,SOUNDMENU,W:0.3,S,Q',
     [r'Settings: Sound: 2 channels, pitch shifts off, stereo', r'Settings: Sound: 2 channels, pitch shifts on, stereo',
      r'Sound: DSBGSIT1 pitch \d+ \(x[01]\.\d+\)',
      r'Sound: DSBGSIT1 \(priority 98\) takes the channel of DSBGSIT1'],
     ['--fixed-step'], lambda config: check_sound_options(config, 2, True)),
    ('sound-options-menu', 'E1M1',
     'W:0.5,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,'
     'KEY:RIGHT,KEY:RIGHT,KEY:RIGHT,KEY:RIGHT,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:LEFT,W:0.3,S,'
     'KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,W:0.3,Q',
     [r'Settings: Sound: 12 channels, pitch shifts on, reversed stereo'], [],
     lambda config: check_sound_options(config, 12, True, 'reversed')),
    # Stereo modes (Settings.Stereo): reversed swaps the imp fireball's
    # separation of sound-falloff (0.75 on the right) to the left, mono
    # puts every sound in the middle; the title screen's Options panel
    # sets channels, pitch shifts and stereo too.
    ('sound-stereo', 'E1M1',
     'Y,SOUNDLOG,STEREO:reversed,W:0.3,A:0,P:3001:150,A:90,W:1,STEREO:mono,G:-416:-300,A:90,W:0.2,'
     'P:3001:500,W:0.2,D,W:0.5,Q',
     [r'Settings: Sound: 8 channels, pitch shifts off, reversed stereo',
      r'Sound: DSFIRSHT at .*: volume 1\.00, separation -0\.75',
      r'Settings: Sound: 8 channels, pitch shifts off, mono',
      r'Sound: DSBGSIT1 at .*: volume .*, separation 0\.00',
      r'!Sound: DS\w+ at .*separation 0\.[1-9]'],
     ['--fixed-step'], lambda config: check_sound_options(config, 8, False, 'mono')),
    ('options-sound', 'MENUSOUND', None,
     [r'Settings: Sound: 10 channels, pitch shifts on, reversed stereo'], [],
     lambda config: check_sound_options(config, 10, True, 'reversed')),
    # Screen wipe options (Settings.Wipe): a crossfade into the
    # intermission and on into E1M2, then no wipe at all, and the Video
    # page's SCREEN WIPE row (the last: Up from the first) set to burn.
    ('wipe-options', 'E1M1',
     'Y,WIPE:crossfade,W:0.5,E,W:0.4,S,W:2,U,U,U,U,U,W:0.3,S,W:2,WIPE:none,E,W:1,S,Q',
     [r'Settings: Screen wipe crossfade', r'Wipe: Crossfade started', r'Wipe: Crossfade done',
      r'Load: E1M2', r'Settings: Screen wipe none', r'Wipe: No wipe \(the screen wipe is off\)',
      r'!Wipe: Melt started'],
     ['--fixed-step'], lambda config: check_wipe(config, 'none')),
    ('wipe-menu', 'E1M1',
     'Y,W:0.5,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,KEY:UP,'
     'KEY:RIGHT,KEY:RIGHT,W:0.3,S,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,W:0.3,E,W:0.5,S,Q',
     [r'Settings: Screen wipe crossfade', r'Settings: Screen wipe burn', r'Wipe: Burn started'],
     ['--fixed-step'], lambda config: check_wipe(config, 'burn')),
    ('photo-mode', 'E1M1',
     'Y,W:0.5,S,SAVE:1,PHOTO,W:0.5,S,LOOK:20,F:2,W:3.5,S,KEY:O,W:0.3,S,SAVE:2,Q',
     [r'Photo: Photo mode on at \(-416, 256, 40\), the game is paused',
      r'Photo: Photo mode off, back at the player'],
     ['--fixed-step'], lambda config: check_photo(config)),
    ('dynamic-lights', 'E1M1',
     'DLIGHTS,Y,K,C:5,W:1,A:0,W:0.3,S,X,W:0.3,S,W:0.5,S,Q',
     [r'Settings: Dynamic lights on', r'Lights: 6 dynamic lights: 6 lamps, 0 shots',
      r'Lights: 8 dynamic lights: 6 lamps, 2 shots', r'Lights: 7 dynamic lights: 6 lamps, 1 shots'],
     ['--fixed-step'], lambda config: check_setting(config, 'dynamicLights', True)),
    ('dynamic-lights-menu', 'E1M1',
     'W:0.5,KEY:ESCAPE,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:DOWN,KEY:ENTER,W:0.3,S,KEY:ESCAPE,KEY:ESCAPE,KEY:ESCAPE,W:0.3,Q',
     [r'Settings: Dynamic lights on'], [], lambda config: check_setting(config, 'dynamicLights', True)),
    ('options-dynamic-lights', 'MENUDLIGHTS', None, [r'Settings: Dynamic lights on'], [],
     lambda config: check_setting(config, 'dynamicLights', True)),
    ('lamp-lights', 'E1M1', 'DLIGHTS,Y,G:416:864,A:180,LOOK:-15,W:0.5,S,DLIGHTS,W:0.5,S,Q',
     [r'Lights: 7 dynamic lights: 7 lamps, 0 shots', r'Lights: No dynamic lights'], ['--fixed-step'], None),
    ('custom-game', 'MENUKEYS', 'W:1,Q',
     [r'Menu: Custom game: freedoom1\.wad, PWADs none, map E1M3, skill 2, random seed 42',
      r'Random: seed 42: E1M3', r'Skill: Skill 2', r'Load: E1M3: map parsed'],
     ['--menukeys', 'E,D,D,D,D,D,E,S,D,D,D,R,R,D,L,D,E,4,2,E,S,D,E'], None),
    ('custom-game-doom2', 'MENUKEYS', 'W:1,Q',
     [r'Menu: Custom game: freedoom2\.wad, PWADs none, map MAP02, skill 3, random seed none',
      r'Load: MAP02: map parsed'],
     ['--menukeys', 'E,D,D,D,D,D,E,R,S,D,D,D,R,D,D,D,E'], None),
    # The map editor (GameViewEdit): a raised platform drawn in E1M1's
    # start room, an imp added, the PWAD exported, a play-test standing on
    # the platform, back with the game's EDIT, undo.
    ('editor', 'E1M1',
     'VIEW:-416:256:2,S,DRAW:-480:192:-352:192:-352:288:-480:288,KEY:PageUp,KEY:PageUp,KEY:PageUp,'
     'KEY:B,KEY:F,THING:3001,MOUSE:-300:300,KEY:A,MODE:s,CLICK:-416:256,KEY:H,S,EXPORT,PLAY,W:2,S,EDIT,'
     'W:0.3,KEY:Ctrl+Z,KEY:H,S,Q',
     [r'Editor: Imported E1M1: 985 vertices, 1175 lines, 1829 sides, 182 sectors, 292 things',
      r'Editor: Room drawn: sector 182 with 4 corners, floor 0, ceiling 128',
      r'Editor: Sector 182 floor 24, ceiling 128', r'Editor: Sector 182 light 208',
      r'Editor: Added Imp at -288, 288', r'Editor: Exported E1M1: 989 vertices, 1179 lines',
      r'Editor: Play-test E1M1', r'Saved screenshot 1 at E1M1 \(player -416\.00 256\.00 2\d\.\d\d\)',
      r'Editor: Back to E1M1', r'Editor: Undone'], ['--edit'], lambda config: check_editor_wad(config)),
    # The editor's selection and picker: two walls get STARBR1 from the
    # picture picker, five things are box-selected, copied, pasted and the
    # copies deleted, and a room in the void gets an alcove through its
    # east wall and a closet against its west wall.
    ('editor-select', 'E1M1',
     'VIEW:-416:256:2,MODE:l,CLICK:-512:320,SHIFTCLICK:-256:320,KEY:Space,TYPE:STAR,S,KEY:Enter,'
     'MODE:t,BOX:-520:120:-300:400,KEY:Ctrl+C,MOUSE:-416:-200,KEY:Ctrl+V,S,KEY:Delete,'
     'VIEW:-2800:128:1.5,DRAW:-3000:0:-2744:0:-2744:256:-3000:256,DRAW:-2744:64:-2680:64:-2680:192:-2744:192,'
     'DRAW:-3000:160:-2936:160:-2936:224:-3000:224,MODE:s,CLICK:-2968:192,S,EXPORT,Q',
     [r'Editor: Picker: Wall texture for 2 lines', r'Editor: Wall texture STARBR1 on 2 lines',
      r'Editor: Box selected 5 things', r'Editor: Pasted 5 things at -416, -192', r'Editor: Deleted 5 things',
      r'Editor: Room drawn: sector 183 with 4 corners', r'Editor: Room drawn: sector 184 with 4 corners',
      r'Editor: Exported E1M1: 997 vertices, 1189 lines, 1848 sides, 185 sectors, 292 things'],
     ['--edit'], lambda config: check_map_wad(os.path.join(os.path.dirname(config), 'editor-select_e1m1.wad'),
                                              'E1M1', 185, 292)),
    # Cutting sectors, deleting a sector and a vertex, flags: a room in the
    # void cut in two, a corner cut off and deleted, Secret and Blocks
    # monsters on the cut line, Ambush on the player start, the room's
    # corner vertex dissolved into a diagonal wall.
    ('editor-cut', 'E1M1',
     'VIEW:-2800:128:1.5,DRAW:-3000:0:-2744:0:-2744:256:-3000:256,CUT:-2872:0:-2872:256,'
     'CUT:-3000:64:-2936:64:-2936:0,S,MODE:s,CLICK:-2968:32,KEY:Delete,MODE:l,CLICK:-2872:128,KEY:6,KEY:2,S,'
     'MODE:t,VIEW:-416:256:2,CLICK:-416:256,KEY:4,S,MODE:v,VIEW:-2800:128:1.5,CLICK:-3000:256,KEY:Delete,S,EXPORT,Q',
     [r'Editor: Sector 182 cut in two: sector 183 with 2 points', r'Editor: Sector 182 cut in two: sector 184 with 3 points',
      r'Editor: Deleted 1 sectors', r'Editor: Line 1180: Secret on', r'Editor: Line 1180: Blocks monsters on',
      r'Editor: Thing 157: Ambush \(deaf\) on', r'Editor: Deleted 1 vertices, 1 joining their lines',
      r'Editor: Exported E1M1: 992 vertices, 1183 lines, 1838 sides, 184 sectors, 292 things'],
     ['--edit'], lambda config: check_editor_cut(config)),
    # The properties panel (E: typed floor and light), sectors copied and
    # pasted twice (Ctrl+C / Ctrl+V in sectors mode), two-sided lines
    # flipped (F) and a typed texture offset.
    # The editor on a UDMF map (udmf-things.wad): the start room (140)
    # raised to 24, a line's arg0 set, exported as TEXTMAP with its
    # BEHAVIOR and play-tested (the scripts run, the player stands at 24).
    ('editor-udmf', 'E1M1',
     'VIEW:-416:256:0.5,MODE:s,CLICK:-416:240,KEY:E,TYPE:24,KEY:Enter,KEY:E,MODE:l,CLICK:-512:192,KEY:E,KEY:Down,'
     'TYPE:7,KEY:Enter,S,EXPORT,PLAY,W:1.5,SAVE:1,Q',
     [r'Editor: Imported E1M1: \d+ vertices, 1175 lines, \d+ sides, 182 sectors, \d+ things, '
      r'UDMF namespace "zdoom" with scripts', r'Editor: Sector 140: Floor height 24',
      r'Editor: Line 829: Arg 0 7', r'Editor: Exported E1M1', r'Editor: Play-test E1M1',
      r'Map: E1M1: UDMF, namespace "zdoom"', r'Message: Spawned 2'],
     ['--edit', '-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-things.wad')],
     lambda config: check_editor_udmf(config)),
    # The editor reads a Hexen-format map as UDMF ("zdoom"), exports it
    # as a TEXTMAP with its BEHAVIOR and play-tests it (the open script
    # runs again).
    ('editor-hexen', 'E1M1',
     'VIEW:-416:256:0.5,MODE:s,CLICK:-416:240,KEY:E,TYPE:24,KEY:Enter,KEY:E,S,EXPORT,PLAY,W:1.5,SAVE:1,Q',
     [r'Editor: Imported E1M1: \d+ vertices, 1175 lines, \d+ sides, 182 sectors, \d+ things, '
      r'UDMF namespace "zdoom" \(from the Hexen format\) with scripts', r'Editor: Sector 140: Floor height 24',
      r'Editor: Exported E1M1', r'Map: E1M1: UDMF, namespace "zdoom"', r'Message: Spawned 2'],
     ['--edit', '-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'hexen.wad')],
     lambda config: check_editor_hexen(config)),
    # UDMF fields in the properties panel (udmf-things.wad): line 829's
    # arg1 and repeat flag, sector 140's light colour (typed in hex) and
    # the player start's thing id, all written to the exported TEXTMAP;
    # the play-test sees the sector coloured.
    ('editor-udmf-fields', 'E1M1',
     'VIEW:-416:256:0.5,MODE:l,CLICK:-512:192,KEY:E,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,TYPE:9,KEY:Enter,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,TYPE:1,KEY:Enter,'
     'KEY:Down,TYPE:Greet,KEY:Enter,KEY:Down,TYPE:0.5,KEY:Enter,KEY:Down,KEY:Down,KEY:Down,TYPE:0.5,KEY:Enter,'
     'S,KEY:Escape,'
     'MODE:s,CLICK:-416:240,KEY:E,KEY:Down,KEY:Down,KEY:Down,KEY:Down,KEY:Down,TYPE:FF8040,KEY:Enter,S,KEY:Escape,'
     'MODE:t,CLICK:-416:256,KEY:E,KEY:Down,KEY:Down,KEY:Down,KEY:Down,TYPE:77,KEY:Enter,KEY:Escape,EXPORT,PLAY,W:1,Q',
     [r'Editor: Line 829: Arg 1 9', r'Editor: Line 829: Repeat 1', r'Editor: Line 829: Script name Greet',
      r'Editor: Line 829: Alpha 0\.5', r'Editor: Line 829: Mid X scale 0\.5',
      r'Editor: Sector 140: Light colour FF8040',
      r'Editor: Thing \d+: Thing id 77', r'Editor: Exported E1M1',
      r'Map: E1M1: UDMF look: 1 coloured sectors'],
     ['--edit', '-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-things.wad')],
     lambda config: check_editor_udmf_fields(config)),
    # The panel's side fields and typed textures (udmf-things.wad): line
    # 834's back side (bottom texture, top X scale 2, mid X offset 16),
    # its front's top scale and upper texture (a wrong name refused),
    # sector 140's flats, in the exported TEXTMAP; the long list scrolls.
    ('editor-sides', 'E1M1',
     'VIEW:-300:256:0.5,MODE:l,CLICK:-256:256,KEY:E,KEY:Up,TYPE:BROWN1,KEY:Enter,KEY:Up,KEY:Up,KEY:Up,KEY:Up,KEY:Up,TYPE:NOSUCH,KEY:Enter,KEY:BackSpace,KEY:BackSpace,KEY:BackSpace,KEY:BackSpace,KEY:BackSpace,KEY:BackSpace,TYPE:COMPTALL,KEY:Enter,'
     'KEY:Up,KEY:Up,KEY:Up,KEY:Up,TYPE:2,KEY:Enter,KEY:Up,KEY:Up,KEY:Up,KEY:Up,KEY:Up,KEY:Up,KEY:Up,KEY:Up,TYPE:16,KEY:Enter,KEY:Up,KEY:Up,KEY:Up,KEY:Up,TYPE:0.5,KEY:Enter,S,KEY:Escape,'
     'MODE:s,CLICK:-416:240,KEY:E,KEY:Up,TYPE:FLOOR7_2,KEY:Enter,KEY:Up,TYPE:GRASS1,KEY:Enter,S,KEY:Escape,EXPORT,Q',
     [r'Editor: Line 834: Back lower BROWN1', r'Editor: No texture NOSUCH', r'Editor: Line 834: Front upper COMPTALL',
      r'Editor: Line 834: Back top X scale 2\.0', r'Editor: Line 834: Back mid X offset 16\.0',
      r'Editor: Line 834: Top X scale 0\.5', r'Editor: Sector 140: Ceiling flat FLOOR7_2',
      r'Editor: Sector 140: Floor flat GRASS1', r'Editor: Exported E1M1'],
     ['--edit', '-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'udmf-things.wad')],
     lambda config: check_editor_sides(config)),
    ('editor-props', 'E1M1',
     'VIEW:-416:256:0.5,DRAW:-480:192:-352:192:-352:288:-480:288,MODE:s,CLICK:-416:240,KEY:E,TYPE:24,KEY:Enter,'
     'KEY:Down,KEY:Down,TYPE:255,KEY:Enter,S,KEY:E,KEY:Ctrl+C,MOUSE:-416:-300,KEY:Ctrl+V,MOUSE:-900:256,KEY:Ctrl+V,S,'
     'MODE:l,CLICK:-480:240,KEY:F,CLICK:-352:240,KEY:F,KEY:E,KEY:Down,KEY:Down,TYPE:16,KEY:Enter,S,EXPORT,Q',
     [r'Editor: Sector 182: Floor height 24', r'Editor: Sector 182: Light 255', r'Editor: Copied 1 sectors',
      r'Editor: Pasted 1 sectors at -416, -288', r'Editor: Pasted 1 sectors at -896, 256',
      r'Editor: Flipped 1 lines: line 1176 front sector 140', r'Editor: Line 1176: Front X offset 16'],
     ['--edit'], lambda config: check_editor_props(config)),
    # Copying sectors with their holes and inner lines: sector 173 (a ring
    # around sector 130, two lines inside it) alone (130 cut out as a
    # hole) and then with 130 (the hole filled), pasted east of the map.
    ('editor-copy', 'E1M1',
     'VIEW:1600:1000:0.5,MODE:s,CLICK:1400:1000,KEY:Ctrl+C,MOUSE:4600:1000,KEY:Ctrl+V,VIEW:4600:1000:0.5,S,'
     'KEY:Ctrl+Z,VIEW:1600:1000:0.5,CLICK:1400:1000,SHIFTCLICK:1680:1080,KEY:Ctrl+C,MOUSE:4600:1000,KEY:Ctrl+V,'
     'VIEW:4600:1000:0.5,S,EXPORT,Q',
     [r'Editor: Copied 1 sectors, 1 holes, 2 inner lines',
      r'Editor: Pasted 1 sectors at 4608, 992 \(1 holes, 2 inner lines\)',
      r'Editor: Copied 2 sectors, 1 holes, 2 inner lines',
      r'Editor: Pasted 2 sectors at 4608, 992 \(0 holes, 2 inner lines\)',
      r'Editor: Exported E1M1: 1007 vertices, 1199 lines, 1864 sides, 184 sectors, 292 things'],
     ['--edit'], lambda config: check_editor_copy(config)),
    # The 3D preview (F5: the "Doom Map" component on the editor's WADs,
    # rebuilt after an edit), a back side's offset typed in the
    # properties panel, and a PWAD opened (Ctrl+O; OPEN with --upload).
    ('editor-preview', 'E1M1',
     'VIEW:-300:256:0.6,MOUSE:-416:256,KEY:F5,W:1,S,MODE:s,CLICK:-300:200,KEY:PageUp,KEY:PageUp,KEY:PageUp,W:1.5,S,'
     'KEY:F5,DRAW:-480:192:-352:192:-352:288:-480:288,MODE:l,CLICK:-480:240,KEY:E,KEY:Down,KEY:Down,KEY:Down,'
     'KEY:Down,TYPE:8,KEY:Enter,S,EXPORT,OPEN:upload:/generalized.wad,S,Q',
     [r'Editor: 3D preview of E1M1 from -416, 256 facing 90', r'DoomMap: E1M1 from freedoom1\.wad \+ edited E1M1: 182 sectors',
      r'Editor: Sector 140 floor 24', r'Editor: 3D preview of E1M1 rebuilt', r'Editor: 3D preview closed',
      r'Editor: Line 1178: Back X offset 8',
      r'Editor: Opened generalized\.wad: editing E1M1: 985 vertices'],
     ['--edit', '--upload', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'generalized.wad')],
     lambda config: check_editor_preview(config)),
    # Aligning a wall's texture in the 3D preview (O over it, arrows,
    # Shift: 8 units, Enter ends; one undo step).
    ('editor-align', 'E1M1',
     'VIEW:-300:256:0.6,MOUSE:-416:256,KEY:F5,W:1,S,ALIGN3D:0.5:0.5,KEY:Left,KEY:Left,KEY:Left,KEY:Shift+Up,'
     'W:1,S,KEY:Enter,EXPORT,KEY:Ctrl+Z,W:1,S,Q',
     [r'Editor: Aligning line 919 front side', r'Editor: Line 919 front offsets 115, 8',
      r'Editor: Alignment done', r'Editor: Undone'],
     ['--edit'], lambda config: check_editor_align(config)),
    ('editor-menu', 'MENUKEYS', 'W:0.5,S,Q',
     [r'Menu: Custom game \(map editor\): freedoom1\.wad, PWADs none, map E1M1',
      r'Editor: Imported E1M1', r'Saved editor screenshot 1 of E1M1'],
     ['--menukeys', 'E,D,D,D,D,D,E,D,D,D,D,D,D,D,E'], None),
    ('editor-key', 'E1M1', 'W:0.5,KEY:F7,W:0.2,MODE:t,CLICK:-416:256,S,Q',
     [r'Editor: Opened from the game on E1M1', r'Editor: Imported E1M1', r'Editor: Mode Things',
      r'Saved editor screenshot 1 of E1M1'], [], None),
    # A file the browser's picker would give (--upload keeps its bytes as
    # upload:/NAME), loaded from memory like a PWAD.
    ('upload', 'E1M1', 'W:0.3,Q',
     [r'WAD: Uploaded upload:/boom\.wad', r'Loaded upload:/boom\.wad', r'Graphics: ANIMATED lump: 2 animations'],
     ['--upload', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boom.wad'),
      '-file', 'upload:/boom.wad'], None),
    ('photo-controls', 'E1M1',
     'Y,P:3001:300,W:0.2,SAVE:1,PADDOWN:Y,PADUP:Y,W:0.2,KEY:Plus,KEY:Plus,KEY:Plus,KEY:[,KEY:[,W:3.5,S,SAVE:2,'
     'KEY:E,W:1.5,SAVE:3,S,PADDOWN:Y,PADUP:Y,W:0.3,SAVE:4,Q',
     [r'Gamepad: Y: photo', r'Photo: Field of view 75', r'Photo: Tilt -10', r'Photo: The game runs',
      r'Photo: Photo mode off, back at the player'],
     ['--fixed-step'], lambda config: check_photo_running(config)),
    ('photo-touch', 'E1M1',
     'TOUCH,W:0.5,TDOWN:1:0.80:0.92,TUP:1,W:0.3,TDOWN:2:0.2:0.3,TMOVE:2:0.2:0.45,W:1,TUP:2,W:2.5,S,'
     'TDOWN:1:0.80:0.92,TUP:1,W:0.3,Q',
     [r'Touch: Button PHOTO', r'Photo: Photo mode on', r'Photo: Photo mode off'], ['--fixed-step'], None),
    ('random-menu', 'MENUKEYS', 'W:1,Q', [r'Random: seed \d+: E1M1', r'Load: E1M1: map parsed', r'Message: R1: '],
     ['--menukeys', 'E,D,D,D,D,E,E'], None),
    ('random-menu-doom2', 'MENUKEYS', 'W:1,Q', [r'Random: seed \d+: MAP01', r'Load: MAP01: map parsed', r'Message: R1: '],
     ['-iwad', 'castle-data:/wads/freedoom2.wad', '--menukeys', 'E,D,E,E'], None),
    ('boom-elevators', 'E1M1',
     'Y,W:0.3,LINE:618:232,LINE:753:236,LINE:593:212,W:4,SAVE:1,LINE:593:212,W:0.2,SAVE:2,Q',
     [r'Line: line 618 special 232 tag 2: activated', r'Line: line 593 special 212 tag 1: activated'],
     [], lambda config: check_elevators(config)),
    ('translucency', 'E1M1', 'Y,G:-450:256,A:180,LOOK:30,W:0.3,S,Q',
     [r'Map: E1M1: 3 translucent lines'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'translucent.wad'), '--fixed-step'],
     None),
    ('sound-falloff', 'E1M1',
     'Y,SOUNDLOG,W:0.3,A:0,P:3001:150,A:90,W:1,G:-416:-300,A:90,W:0.2,P:3001:500,W:0.2,D,G:480:712,A:0,U,W:1,Q',
     [r'Sound: DSFIRSHT at .*: volume 1\.00, separation 0\.75',
      r'Sound: DSBGSIT1 at \(-416, 200\): volume 0\.67, separation 0\.00',
      r'Sound: DSSGTDTH at .*: out of range, not played',
      r'Sound: DSDOROPN at \(552, 712\): volume 1\.00, separation 0\.00'],
     ['--fixed-step'], None),
    ('sound-channels', 'E1M1', 'Y,W:0.3,SOUNDLOG,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,P:3001:100,T:36,D,W:1,K,C:4,W:1,PADDOWN:RT,W:0.5,PADUP:RT,W:0.3,Q',
     [r'Sound: DSBGSIT1 \(priority 98\) takes the channel of DSBGSIT1 \(priority 98\)',
      r'Sound: DSSLOP replaces DSBGSIT1 \(the same origin\)',
      r'Sound: DSSLOP \(priority 78\) takes the channel of DSSLOP \(priority 78\)',
      r'Sound: DSPISTOL replaces DSPISTOL \(the same origin\)'],
     ['--fixed-step'], None),
    ('sound-falloff-boss', 'E1M8', 'Y,SOUNDLOG,W:0.3,D,W:0.5,Q',
     [r'Sound: DSBRSDTH at \(1152, -1568\): volume 0\.12',
      r'!out of range'],
     ['--fixed-step'], None),
    ('weapon-switch', 'E1M1', 'Y,W:0.6,S,W:1,K,C:3,W:0.3,S,W:1.5,C:8,W:1.5,S,W:0.12,S,Q',
     [r'DeHackEd: weaponswitch.deh: 8 values applied',
      r'Weapon: Raised PISG in 31 tics', r'Weapon: Lowered PISG in 31 tics',
      r'Weapon: Raised SHTG in 16 tics', r'Weapon: Raised SAWG in 16 tics'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'weaponswitch.deh'), '--fixed-step'],
     None),
    ('weapon-ready', 'E1M1', 'Y,K,SOUNDLOG,C:8,W:1.5,C:2,W:1.5,S,W:0.17,S,C:3,W:1.2,X,W:1.5,Q',
     [r'Weapon: Raised SAWG in 16 tics', r'Weapon: SAWG ready: DSSAWIDL every 8 tics',
      r'Sound: DSSAWIDL replaces DSSAWIDL \(the same origin\)',
      r'Weapon: PISG ready frame 763 runs A_WeaponSound every 12 tics',
      r'Mbf21: Weapon: A_WeaponSound, DSSWTCHN',
      r'Weapon: SHTG ready frame 18 runs A_ReFire \(it fires while the trigger is held\)'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'weaponready.deh'), '--fixed-step'],
     None),
    ('weapon-ready-jumps', 'E1M1',
     'Y,K,SHOTS,WIPE:none,C:2,W:1.5,S,W:0.23,S,SAVE:1,W:0.23,S,LOAD:1,W:0.05,S,C:3,W:1.2,S,C:4,W:1,Q',
     [r'Weapon: PISG ready frame 764 runs A_WeaponJump every 7 tics',
      r'Weapon: PISG ready frames jump to state 765 \(2 frames\)',
      r'Weapon: PISG back to its ready frames \(state 10\)',
      r'Weapon: SHTG ready frame 18: A_Light2, extra light 2 at rest',
      r'Weapon: CHGG ready frame 49 runs A_CheckAmmo every 1 tics',
      r'Weapon: CHGG ready frames jump to the attack state 52',
      r'Shot: angle 0.0 slope 0.000 range 2048: wall'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'readyjump.deh'), '--fixed-step'],
     lambda config: check_ready_jump(config)),
    ('weapon-ready-vanilla', 'E1M1', 'Y,K,SOUNDLOG,C:8,W:1.5,X,W:1,C:2,W:1.5,Q',
     [r'Weapon: SAWG ready: DSSAWIDL every 8 tics', r'Sound: DSSAWFUL replaces DSSAWIDL',
      r'!Weapon: PISG ready'],
     ['--fixed-step'], None),
    ('weapon-switch-vanilla', 'E1M1', 'Y,W:1,K,C:3,W:1.5,Q',
     [r'Weapon: Raised PISG in 16 tics', r'Weapon: Lowered PISG in 16 tics', r'Weapon: Raised SHTG in 16 tics'],
     ['--fixed-step'], None),
    ('bex-rename', 'E1M1', 'Y,SHOTS,A:0,P:3001:120,W:0.5,S,X,W:0.5,K,C:3,W:1,X,W:0.5,Q',
     [r'DeHackEd: bex-rename.deh: sprite TROO is now POSS',
      r'DeHackEd: bex-rename.deh: sound DSSHOTGN is now DSPISTOL',
      r'DeHackEd: bex-rename.deh: 3 values applied, 1 not supported',
      r'Sound: DSPISTOL plays DSSHOTGN \(BEX rename\)',
      r'Sound: DSSHOTGN plays DSPISTOL \(BEX rename\)',
      r'Shot: .*hit TROO'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'bex-rename.deh'), '--fixed-step'],
     None),
    ('translucent-things', 'E1M1', 'Y,A:0,P:3001:120,W:0.1,S,Q',
     [r'DeHackEd: translucent.deh: 2 values applied'],
     ['-deh', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'translucent.deh'), '--fixed-step'],
     None),
    ('transfers', 'E1M1', 'Y,G:-300:256,A:0,W:0.2,F:1,W:0.3,SAVE:1,D,G:900:-500,A:90,LOOK:45,W:0.3,S,Q',
     [r'Map: E1M1: sky transfer: line 1016 gives STARTAN3 \(mirrored\) to 19 of 19 sky sectors',
      r'Map: E1M1: 2 light transfer lines',
      r'Teleport: player through line 834 to line 679 at \(728, -384\), angle 270'],
     ['-file', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'transfer.wad'), '--fixed-step'],
     lambda config: check_floor_y(config, -380)),
    ('icon-of-sin', 'MAP30', 'Y,G:-2208:3000,A:90,W:12,S,D,W:4,Q',
     [r'BrainAwake:', r'BrainDeath: Level exit'], [], None),
]


def check_generalized(config):
    """tools/testdata/generalized.wad: Boom's generalized doors, lifts, floor,
    locked door, crusher and perpetual lift moved E1M1's sectors."""
    s = [None] + [save_json(config, n) for n in range(1, 7)]
    assert s[1]['sectorCeiling'][48] > -60, 'turbo door 48 not open: %s' % s[1]['sectorCeiling'][48]
    assert s[2]['sectorFloor'][98] < 0, 'lift 98 not down: %s' % s[2]['sectorFloor'][98]
    assert [s[3]['sectorFloor'][i] for i in (76, 126, 129)] == [136, 144, 136], \
        'switch floors %s' % [s[3]['sectorFloor'][i] for i in (76, 126, 129)]
    assert s[3]['sectorFloorTex'][129] == 'CEIL5_1', 'texture change %s' % s[3]['sectorFloorTex'][129]
    assert s[4]['sectorCeiling'][71] > -100, 'blue door 71 not open: %s' % s[4]['sectorCeiling'][71]
    assert s[5]['sectorCeiling'][77] > -128, 'W1 door 77 not opening'
    kinds = sorted((m['sector'], m['kind'], m['perpetual']) for m in s[6]['movers'] if m['sector'] in (103, 145))
    assert kinds == [(103, 4, True), (145, 1, True)], 'crusher / perpetual lift %s' % kinds


def check_udmf(config):
    """tools/testdata/udmf.wad: Floor_RaiseByValue(9, 8, 40) and
    Light_ChangeToValue(9, 200) on sector 141; Teleport(5, 0) to the
    destination with thing id 5."""
    a, b = save_json(config, 1), save_json(config, 2)
    assert a['sectorFloor'][141] == 40, 'floor %s' % a['sectorFloor'][141]
    assert a['sectorLight'][141] == 200, 'light %s' % a['sectorLight'][141]
    assert (round(b['player']['x']), round(b['player']['y'])) == (1000, -900), \
        'not teleported: (%s, %s)' % (b['player']['x'], b['player']['y'])


def check_udmf_acs(config):
    """tools/testdata/udmf-acs.wad: the open script raises sector 140 by 32
    after counting map variable 0 to 3; script 2 (line 1052) lights
    sector 141 200, gives it FLOOR7_2 and adds 1 to world variable 0; a
    game saved during the open script's delay goes on after a load."""
    early, a, b, c = (save_json(config, n) for n in (4, 1, 2, 3))
    running = [s[0] for s in early['acs']['scripts']]
    assert running == [1], 'scripts in the early save: %s' % running
    assert early['sectorFloor'][140] == 0, 'raised too soon: %s' % early['sectorFloor'][140]
    assert a['sectorFloor'][140] == 32, 'floor %s' % a['sectorFloor'][140]
    assert a['acs']['scripts'] == [] and a['acs']['mapVars'][0] == 3, 'open script: %s' % a['acs']
    assert b['sectorLight'][141] == 200 and b['sectorFloorTex'][141] == 'FLOOR7_2', \
        'script 2: light %s, floor %s' % (b['sectorLight'][141], b['sectorFloorTex'][141])
    assert b['acsGlobals']['world'] == [1], 'world variables %s' % b['acsGlobals']
    assert c['sectorFloor'][140] == 32 and c['acs']['mapVars'][0] == 3, \
        'not resumed after the load: floor %s, %s' % (c['sectorFloor'][140], c['acs'])
    assert c['acsGlobals']['world'] == [], 'world variables after the load %s' % c['acsGlobals']


def check_slopes(config):
    """tools/testdata/udmf-slopes.wad: sector 141's floor is (y - 128) / 4;
    the player walks up it and an imp spawned on it stands at that height."""
    a, b, c = (save_json(config, n) for n in (1, 2, 3))
    za, zb = a['player']['z'], b['player']['z']
    ya, yb = a['player']['y'], b['player']['y']
    assert abs(za - (ya - 128) / 4) < 3, 'start of the ramp: z %s at y %s' % (za, ya)
    assert yb > 300 and abs(zb - (yb - 128) / 4) < 3, 'up the ramp: z %s at y %s' % (zb, yb)
    imps = [t for t in c['actors'] if t.get('type') == 3001 and abs(t['x'] + 224) < 40]
    assert imps, 'no imp on the ramp'
    assert abs(imps[0]['z'] - (imps[0]['y'] - 128) / 4) < 1, 'imp at z %s, y %s' % (imps[0]['z'], imps[0]['y'])


def check_acs_libraries(config):
    """tools/testdata/udmf-acslib.wad: the saves keep the libraries'
    variables (libcount 101, libtext string 1 of library 1) per map."""
    saves = [save_json(config, n) for n in (1, 2, 3)]

    def libs(save):
        return {row[0]: row[1] for row in save.get('acs', {}).get('libraries', [])}
    for n in (0, 2):
        got = libs(saves[n])
        assert got.get('TESTLIB', [])[:2] == [101, 65537] and 'AUTOLIB' in got, 'save %d: %s' % (n + 1, got)
    assert saves[1]['map'] == 'E1M2' and list(libs(saves[1])) == ['AUTOLIB'], 'E1M2: %s' % libs(saves[1])


def check_thing_specials(config):
    """tools/testdata/udmf-things.wad: sector lights after the imp's death
    (141: 64) and the shells' pickup (99: 220); each special runs once."""
    saves = [save_json(config, n) for n in (1, 2, 3, 4)]
    lights = [(s['sectorLight'][141], s['sectorLight'][99]) for s in saves]
    assert lights[0][0] != 64 and lights[0][1] != 220, 'lit before: %s' % lights
    assert lights[1] == (64, lights[0][1]) and lights[2] == (64, 220) and lights[3] == lights[1], lights
    left = [[a['thingSpecial'] for a in s['actors'] if a.get('thingSpecial')] for s in saves]
    assert len(left[0]) == 2 and left[1] == [[112, 12, 220, 0, 0, 0]] and left[2] == [] and left[3] == left[1], left


def check_hexen_format(config):
    """tools/testdata/hexen.wad's E1M1: the things by thing id and the
    actions of lines and things in the saves."""
    saves = [save_json(config, n) for n in range(1, 6)]

    def tid(save, t):
        return [a for a in save['actors'] if a.get('tid') == t]
    assert [a['type'] for a in tid(saves[0], 30)] == [9], 'no shotgun guy from SpawnSpot'
    imp = tid(saves[1], 21)
    assert imp and imp[0]['type'] == 3001 and abs(imp[0]['x'] + 320) < 1, 'no imp from Thing_Spawn: %s' % imp
    assert tid(saves[2], 21)[0]['health'] <= 0, 'Thing_Damage did not kill the imp'
    assert (saves[3]['sectorFloor'][99], saves[3]['sectorCeiling'][99]) == (46, 46), 'Pillar_Build'
    assert saves[3]['sectorLight'][141] != 64 and saves[4]['sectorLight'][141] == 64, \
        'thing action: light %s' % saves[4]['sectorLight'][141]


def check_hexen_poly(config):
    """hexen.wad's E1M2: polyobject 1 moved north, then turned; 2 mirrors."""
    places = [save_json(config, n)['polyobjs'] for n in (1, 2)]
    assert places[0] == [[-416, 416, 0], [-416, 88, 0]], places
    assert places[1] == [[-416, 416, 90], [-416, 88, 270]], places


def check_polyobjects(config):
    """tools/testdata/udmf-poly.wad: polyobject 1 after each move: north
    to y 416, turned 90, its slide pushing the player standing in its way
    east, finished and back at -416, a load in the middle of the slide
    keeping the place and the move, then sent to the map spot at (-480,
    300); polyobject 2 mirrors its moves (south, turned the other way,
    sliding west)."""
    saves = [save_json(config, n) for n in range(1, 7)]
    places = [s['polyobjs'][0] for s in saves]
    mirror = [s['polyobjs'][1] for s in saves]
    assert places[0] == [-416, 416, 0] and mirror[0] == [-416, 88, 0], (places, mirror)
    assert places[1] == [-416, 416, 90] and mirror[1] == [-416, 88, 270], (places, mirror)
    assert saves[2]['player']['x'] > -368, 'player not pushed: %s' % saves[2]['player']
    assert -416 < places[2][0] and mirror[2][0] < -416, (places, mirror)
    assert places[3] == [-416, 416, 90] and mirror[3] == [-416, 88, 270] and not saves[3]['polyMoves'], \
        'doors did not come back: %s %s' % (places, mirror)
    assert places[4][0] == places[2][0] and saves[4]['polyMoves'], 'load lost the move: %s %s' % (places, saves[4])
    assert [round(v) for v in places[5][:2]] == [-480, 300], 'not at the spot: %s' % places


def check_water_inside(config):
    """udmf-3dfloor3.wad: the imp ball rising in the water loses an
    eighth of a unit a tic (in the air it would lose 1)."""
    balls = [a for a in save_json(config, 1)['actors'] if a.get('effect') == 4 and abs(a['x'] + 416) < 1]
    assert balls, 'no imp ball'
    vz = balls[0]['velocity'][2]
    assert 5.4 < vz < 6, 'not slowed by the water: velocity %s' % vz
    assert 32 < balls[0]['z'] < 64, 'ball out of the water: z %s' % balls[0]['z']


def check_vertex_heights(config):
    """udmf-3dfloor4.wad: the player stands on the slab's sloped top,
    8 + (y - 128) / 8, at the ramp's foot and after walking up it."""
    for n in (1, 2):
        p = save_json(config, n)['player']
        top = 8 + (p['y'] - 128) / 8
        assert abs(p['z'] - top) < 2.5, 'save %d: z %s, slab top %s' % (n, p['z'], top)
    assert save_json(config, 2)['player']['z'] > 25, 'did not walk up the ramp'


def check_line_blocking(config):
    """udmf-block.wad: the player walking east stops before x -256."""
    x = save_json(config, 1)['player']['x']
    assert -290 < x < -256, 'not stopped by the blockplayers line: x %s' % x


def check_3d_water_splash(config):
    """udmf-3dfloor5.wad: the player in the pit's water."""
    a = save_json(config, 1)
    assert a['player']['z'] < -100, 'not in the pit: %s' % a['player']


def check_3d_water(config):
    """tools/testdata/udmf-3dfloor2.wad: afloat with the feet 8 under the
    water's top (64) after swimming up, back at the floor after swimming
    down, an imp standing under the corridor's slab."""
    a, b, c = (save_json(config, n) for n in (1, 2, 3))
    assert abs(a['player']['z'] - 56) < 1, 'not afloat: %s' % a['player']
    assert abs(b['player']['z']) < 2, 'not back down: %s' % b['player']
    imps = [t for t in c['actors'] if t.get('type') == 3001 and abs(t['x'] + 224) < 40]
    assert imps and abs(imps[0]['z']) < 0.5, 'imp not under the slab: %s' % imps


def check_3d_floors(config):
    """tools/testdata/udmf-3dfloor.wad: the player stays on the floor under
    the start room's slab (64..80) and stands on the step (0..24) in 141."""
    a, b = save_json(config, 1), save_json(config, 2)
    assert abs(a['player']['z']) < 4, 'under the slab: z %s' % a['player']['z']
    assert b['player']['x'] > -256 and abs(b['player']['z'] - 24) < 3, \
        'on the step: %s, %s, z %s' % (b['player']['x'], b['player']['y'], b['player']['z'])
    imps = [t for t in save_json(config, 3)['actors'] if t.get('type') == 3001 and abs(t['x'] + 224) < 40]
    assert imps and abs(imps[0]['z'] - 24) < 0.5, 'imp not on the step: %s' % imps


def check_udmf_things(config):
    """tools/testdata/udmf-things.wad: things by thing id, ACS's
    inventory and a pillar in the saves."""
    saves = [save_json(config, n) for n in range(1, 10)]

    def tid(save, t):
        return [a for a in save['actors'] if a.get('tid') == t]
    assert [a['type'] for a in tid(saves[0], 30)] == [9], 'no shotgun guy from SpawnSpot'
    assert [a['type'] for a in tid(saves[0], 31)] == [2012], 'no medikit from Spawn'
    imp = tid(saves[1], 21)
    assert imp and imp[0]['type'] == 3001 and imp[0]['health'] > 0, 'no imp from Thing_Spawn: %s' % imp
    assert abs(imp[0]['x'] + 320) < 1 and abs(imp[0]['y'] - 320) < 1, 'imp not at the map spot'
    assert tid(saves[2], 21)[0]['health'] <= 0, 'Thing_Damage did not kill the imp'
    assert not tid(saves[3], 22), 'Thing_Remove left the zombieman'
    assert saves[4]['player']['x'] > -224 + 10, 'Scroll_Floor did not carry: x %s' % saves[4]['player']['x']
    p = saves[0]['player']
    assert p['ammo'][1] == 20 and p['weapons'] & 4, 'GiveInventory: shells %s, weapons %s' % (p['ammo'][1], p['weapons'])
    assert (saves[5]['sectorFloor'][99], saves[5]['sectorCeiling'][99]) == (46, 46), \
        'Pillar_Build: %s / %s' % (saves[5]['sectorFloor'][99], saves[5]['sectorCeiling'][99])
    kit = tid(saves[6], 31)
    assert kit and (round(kit[0]['x']), round(kit[0]['y'])) == (-320, 320), 'Thing_Move: %s' % kit
    assert (saves[7]['sectorFloor'][141], saves[8]['sectorFloor'][141]) == (32, 0), \
        'Plat_UpByValue: %s, %s' % (saves[7]['sectorFloor'][141], saves[8]['sectorFloor'][141])
    # Thing_Projectile (a rocket, effect 7) and Thing_ProjectileGravity
    # (an imp ball, effect 4) from map spot 40, 32 above the floor, north.
    p10, p11 = save_json(config, 10), save_json(config, 11)

    def shots(save, effect):
        return [x for x in save['actors'] if x.get('effect') == effect and abs(x['x'] + 416) < 1]
    rocket, ball = shots(p10, 7), shots(p10, 4)
    assert rocket and abs(rocket[0]['velocity'][1] - 10) < 0.01 and abs(rocket[0]['z'] - 32) < 0.5, \
        'no rocket from Thing_Projectile: %s' % rocket
    assert ball and abs(ball[0]['velocity'][1] - 5) < 0.01 and 4 <= ball[0]['velocity'][2] <= 6, \
        'no ball from Thing_ProjectileGravity: %s' % ball
    later = shots(p11, 4)
    assert later and later[0]['velocity'][2] <= ball[0]['velocity'][2] - 2 and later[0]['z'] > ball[0]['z'], \
        'the ball does not fall: %s' % later


def check_carry(config):
    """tools/testdata/scroll.wad: sector 141's 253 floor carries the player north."""
    a, b = save_json(config, 1)['player'], save_json(config, 2)['player']
    assert b['y'] - a['y'] > 50 and abs(b['x'] - a['x']) < 1, \
        'player not carried north: (%s, %s) -> (%s, %s)' % (a['x'], a['y'], b['x'], b['y'])


def check_boom_extended(config):
    """tools/testdata/boomext.wad: Boom's sector bits (secret 128, damage 64)
    and numbered line types 142, 150, 156, 153 and 199 on E1M1."""
    a, b = save_json(config, 1), save_json(config, 2)
    assert a['sectorSpecial'][140] == 64, 'secret bit not cleared: %s' % a['sectorSpecial'][140]
    assert a['player']['health'] < 100, 'no damage from the Boom sector: %s' % a['player']['health']
    assert b['sectorFloor'][98] > 12, '142 did not raise sector 98: %s' % b['sectorFloor'][98]
    crushers = [m for m in b['movers'] if m['sector'] == 103]
    assert crushers and crushers[0]['silent'], '150: no silent crusher on 103: %s' % crushers
    assert all(b['sectorSpecial'][i] & 31 == 3 for i in (76, 126, 129)), '156: no strobe'
    assert b['sectorFloorTex'][77] != a['sectorFloorTex'][77], '153: floor texture unchanged'
    assert b['sectorCeiling'][145] <= a['sectorCeiling'][145], '199 raised a ceiling'


def check_friction(config):
    """tools/testdata/friction.wad: on the ice of sector 140 the player starts
    slowly (a normal floor reaches x = -49) and slides on after the walk;
    in the mud of sector 141 a second's walk covers far less than 160."""
    p = [None] + [save_json(config, n)['player'] for n in range(1, 5)]
    assert p[1]['x'] < -200, 'ice: no slow start, x %s' % p[1]['x']
    assert p[2]['x'] - p[1]['x'] > 30, 'ice: no slide, %s -> %s' % (p[1]['x'], p[2]['x'])
    walked = p[4]['y'] - p[3]['y']
    assert 20 < walked < 120, 'mud: walked %s' % walked


def check_terrain(config):
    """terrain.wad: the player stands in the pool (floor -16)."""
    p = save_json(config, 1)['player']
    assert -18 < p['z'] < -14 and -256 < p['x'] < -190, 'not in the pool: %s %s %s' % (p['x'], p['y'], p['z'])


def check_friends(config):
    """The player was not hurt; the friend followed the player east and
    stopped within 128."""
    a, b = save_json(config, 1), save_json(config, 2)
    assert a['player']['health'] == 100, 'player hurt: %s' % a['player']['health']
    friends = [t for t in b['actors'] if t.get('flags') and t['flags'][0] & 0x40000000]
    assert len(friends) == 1, 'friends: %s' % friends
    d = abs(friends[0]['x'] - b['player']['x'])
    assert friends[0]['x'] > -260 and d < 140, 'friend at %s, player at %s' % (friends[0]['x'], b['player']['x'])


def check_smart_moves_dog(config):
    """The first dog jumped down to the lower floor (-160); the second,
    with smart moves off, stayed on the ledge (-96)."""
    a, b = save_json(config, 1), save_json(config, 2)
    dogs_a = [round(t['z']) for t in a['actors'] if t.get('type') == 888]
    dogs_b = sorted(round(t['z']) for t in b['actors'] if t.get('type') == 888)
    assert a['smartMoves'] is True and b['smartMoves'] is False, 'setting: %s %s' % (
        a.get('smartMoves'), b.get('smartMoves'))
    assert dogs_a == [-160], 'first dog: %s' % dogs_a
    assert dogs_b == [-160, -96], 'dogs after smart moves off: %s' % dogs_b


def check_monster_backing(config):
    """The imp held off from the fist while backing was on, and came
    close after it was turned off (the setting saved both times)."""
    def imp_distance(save):
        imps = [a for a in save['actors'] if a.get('type') == 3001 and abs(a['y'] - 256) < 100 and -500 < a['x'] < 0]
        assert len(imps) == 1, 'imps: %s' % imps
        return abs(imps[0]['x'] - save['player']['x'])
    a, b = save_json(config, 1), save_json(config, 2)
    assert a['monsterBacking'] is True and b['monsterBacking'] is False, 'setting: %s %s' % (
        a.get('monsterBacking'), b.get('monsterBacking'))
    assert imp_distance(a) > 160, 'imp too close while backing: %s' % imp_distance(a)
    assert imp_distance(b) < 90, 'imp still away: %s' % imp_distance(b)


def check_helper_dogs(config):
    """Three friendly dogs in the save, and the player not hurt."""
    a = save_json(config, 1)
    assert a['player']['health'] == 100, 'player hurt: %s' % a['player']['health']
    dogs = [t for t in a['actors'] if t.get('flags') and t['flags'][0] & 0x40000000]
    assert len(dogs) == 3, 'dogs: %s' % dogs


def check_mbf21_weapons(config):
    """mbf21weapon.deh: three pistol cycles took 2 bullets each; the
    shotgun's MBF21 frames took no shells."""
    a = save_json(config, 1)['player']['ammo']
    b = save_json(config, 2)['player']['ammo']
    assert a[0] == 394, 'bullets after the pistol: %s' % a
    assert b[1] == a[1], 'shells: %s -> %s' % (a, b)


def check_mbf21_jumps(config):
    """mbf21jump.deh: the shotgun guy keeps MF_SHADOW, the demon loses
    MF_SOLID (it no longer collides), also after the load (the spawned
    ones are the last of their kind)."""
    for n in (1, 2, 3):
        actors = save_json(config, n)['actors']
        spos = [a for a in actors if a.get('type') == 9]
        assert spos and spos[-1].get('flags', [0])[0] & 262144, 'save %d: shotgun guy not fuzz: %s' % (n, spos)
        if n > 1:
            sarg = [a for a in actors if a.get('type') == 3002]
            assert sarg and not sarg[-1]['collides'] and not sarg[-1]['flags'][0] & 2, \
                'save %d: demon still solid: %s' % (n, sarg)


def check_monster_friction(config):
    """The imp spawned last (at 350) walks south through the mud."""
    a = [save_json(config, n)['actors'] for n in (1, 2)]
    i = len(a[0]) - 1
    assert a[0][i]['sprite'] == 'TROO', 'not the imp: %s' % a[0][i]['sprite']
    walked = a[0][i]['y'] - a[1][i]['y']
    assert 15 < walked < 35, 'mud walk: %s units' % walked


def check_pushers(config):
    """tools/testdata/friction.wad: the current of sector 144 carries the
    player west, the point pusher in sector 106 pushes them east."""
    p = [None] + [save_json(config, n)['player'] for n in range(1, 5)]
    assert p[2]['x'] < p[1]['x'] - 30, 'current: %s -> %s' % (p[1]['x'], p[2]['x'])
    assert p[4]['x'] > p[3]['x'] + 30, 'point pusher: %s -> %s' % (p[3]['x'], p[4]['x'])


def check_dynscrollers(config):
    """tools/testdata/dynscroll.wad: nothing moves before the lift does;
    with the lift down the accelerative wall keeps a speed, the floor has
    moved and carried the player; with the lift back up the speed is gone
    and the wall has moved further."""
    s = [None] + [save_json(config, n) for n in range(1, 4)]
    sc = [None] + [x['scrollers'] for x in s[1:]]
    assert all(v == 0 for row in sc[1] for v in row[:2] + row[3:]), 'moved early: %s' % sc[1]
    assert s[2]['sectorFloor'][98] < 0, 'lift not down: %s' % s[2]['sectorFloor'][98]
    accel = [i for i in range(3) if abs(sc[2][i][0]) + abs(sc[2][i][1]) > 100]
    assert len(accel) == 1, 'no accelerative speed: %s' % sc[2]
    a = accel[0]
    assert any(abs(sc[2][i][3]) + abs(sc[2][i][4]) > 100 for i in range(3) if i != a), 'floor still: %s' % sc[2]
    assert abs(s[2]['player']['y'] - s[1]['player']['y']) > 30, 'not carried: %s' % s[2]['player']
    assert s[3]['sectorFloor'][98] == 12, 'lift not back: %s' % s[3]['sectorFloor'][98]
    assert abs(sc[3][a][0]) + abs(sc[3][a][1]) < 1e-3, 'speed kept: %s' % sc[3][a]
    assert abs(sc[3][a][3]) > abs(sc[2][a][3]), 'wall stopped early: %s -> %s' % (sc[2][a], sc[3][a])


def check_deep_water(config):
    """The player stands on the pool's real floor (-96), not on the water
    surface drawn at 0."""
    p = save_json(config, 1)['player']
    assert p['z'] < -90, 'not in the water: z %s' % p['z']


def check_elevators(config):
    """Boom's elevators keep the gap between floor and ceiling (sector 103
    down to the next lower floor, tag 3 to the switch sector's floor 160);
    the 212 toggle puts the lift's floor (98) at its ceiling and back."""
    a, b = save_json(config, 1), save_json(config, 2)
    f, c = a['sectorFloor'], a['sectorCeiling']
    assert (f[103], c[103]) == (8, 136), 'elevator down: %s %s' % (f[103], c[103])
    assert (f[76], c[76]) == (160, 160), 'elevator to the front floor: %s %s' % (f[76], c[76])
    assert f[98] == c[98] == 128, 'toggle up: %s' % f[98]
    assert b['sectorFloor'][98] == 12, 'toggle down: %s' % b['sectorFloor'][98]


def check_random(config):
    """Random maps: the saves name the generated PWAD like any other, on
    its first map and, after the exit switch, its second."""
    s1, s2 = save_json(config, 1), save_json(config, 2)
    assert s1['wads'][-1] == 'random:/42', 'wads: %s' % s1['wads']
    assert s1['map'] == 'E1M1' and s2['map'] == 'E1M2', 'maps: %s %s' % (s1['map'], s2['map'])


def check_stats(config):
    """The overlay stays on and E1M1's best time is the first, faster
    exit's."""
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['showStats'] is True, 'showStats: %s' % s['showStats']
    best = s['bestTimes'].get('freedoom1.wad E1M1 skill 3')
    assert best is not None and best <= 3, 'bestTimes: %s' % s['bestTimes']


def check_photo_running(config):
    """Paused, the tics stand still; running (E), they go on; the player
    stays where photo mode began."""
    s = [save_json(config, n) for n in (1, 2, 3, 4)]
    assert s[1]['tic'] - s[0]['tic'] < 5, 'paused: tics %s -> %s' % (s[0]['tic'], s[1]['tic'])
    assert s[2]['tic'] - s[1]['tic'] > 30, 'running: tics %s -> %s' % (s[1]['tic'], s[2]['tic'])
    for k in ('x', 'y'):
        assert abs(s[0]['player'][k] - s[3]['player'][k]) < 1, 'player moved: %s' % s[3]['player']


def check_setting(config, key, value):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s.get(key) == value, '%s: %s' % (key, s.get(key))


def check_photo(config):
    """The player is back where photo mode started and the world stood
    still meanwhile (about 6 s of photo mode, 0.3 s of play after it)."""
    before, after = save_json(config, 1), save_json(config, 2)
    for k in ('x', 'y'):
        assert abs(before['player'][k] - after['player'][k]) < 1, \
            'player moved: %s -> %s' % (before['player'], after['player'])
    assert after['tic'] - before['tic'] < 40, 'tics %s -> %s' % (before['tic'], after['tic'])


def check_captions(config):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['captions'] is True, 'captions: %s' % s['captions']


def check_sound_options(config, channels, pitch, stereo='stereo'):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['soundChannels'] == channels, 'soundChannels: %s' % s['soundChannels']
    assert s['pitchShift'] is pitch, 'pitchShift: %s' % s['pitchShift']
    assert s['stereo'] == stereo, 'stereo: %s' % s['stereo']


def check_ready_jump(config):
    """Saved in the pistol's fidget chain (state 765, 16 tics long)."""
    with open(os.path.join(config, 'castle-doom', 'save1.json')) as f:
        s = json.load(f)
    p = s['player']
    assert p['readyState'] == 765, 'readyState: %s' % p['readyState']
    assert 0 <= s['tic'] - p['readyStart'] < 16, 'ready start %s at tic %s' % (p['readyStart'], s['tic'])


def check_wipe(config, style):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['wipe'] == style, 'wipe: %s' % s['wipe']


def check_gamma(config, level):
    """The gamma level saved: five F11 presses go around to 0, two steps
    of the Options page's slider give 2."""
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        s = json.load(f)
    assert s['gamma'] == level, 'gamma: %s' % s['gamma']


def check_floor_y(config, below):
    """The player ended south of y = below (a line teleport moved them there)."""
    p = save_json(config, 1)['player']
    assert p['y'] < below, 'player at (%s, %s), not teleported' % (p['x'], p['y'])


def check_floor(config, sector, height):
    with open(os.path.join(config, 'castle-doom', 'save1.json')) as f:
        save = json.load(f)
    assert abs(save['sectorFloor'][sector] - height) < 0.5, \
        'sector %d floor %s, expected %s' % (sector, save['sectorFloor'][sector], height)


def check_video(config, fov, ui_scale):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['fieldOfView'] == fov and settings['uiScale'] == ui_scale, \
        'saved video settings %s, %s' % (settings['fieldOfView'], settings['uiScale'])


def check_keys(config, action, keys):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['keys'][action] == keys, 'keys.%s is %s' % (action, settings['keys'][action])


def check_hotkeys(config):
    """Q gave the rocket launcher (4), R the plasma rifle after it (5), L
    turned the light diminishing off and F, unbound, left it off."""
    weapons = [save_json(config, n)['player']['weapon'] for n in (1, 2)]
    assert weapons == [4, 5], 'weapons %s' % weapons
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['diminish'] is False, 'diminish %s' % settings['diminish']


def check_mouse(config):
    """Bullets 50 after the left click (use), 49 after the right (fire),
    then the fist (0) after the wheel; settings.json keeps the buttons."""
    bullets = [save_json(config, n)['player']['ammo'][0] for n in (1, 2)]
    assert bullets == [50, 49], 'bullets %s' % bullets
    weapon = save_json(config, 3)['player']['weapon']
    assert weapon == 0, 'weapon %s' % weapon
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['mouse'].get('fire') == 'Right' and settings['mouse'].get('use') == 'Left', \
        'mouse %s' % settings['mouse']


def check_touch_walk(config):
    """The stick on the right walked the player east."""
    p = [save_json(config, n)['player'] for n in (1, 2)]
    assert p[1]['x'] - p[0]['x'] > 300, 'stick: %s -> %s' % (p[0]['x'], p[1]['x'])


def check_touch_settings(config):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['touchLeftHanded'] is True and settings['touchSize'] == 125, \
        'touch %s %s' % (settings['touchLeftHanded'], settings['touchSize'])


def check_touch_places(config):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    fire = settings['touchButtons'].get('fire')
    assert fire and abs(fire[0] - 0.5) < 0.01 and abs(fire[1] - 0.5) < 0.01, 'fire %s' % fire
    assert settings['touchOpacity'] == 50, 'opacity %s' % settings['touchOpacity']


def check_pad(config, action, buttons):
    with open(os.path.join(config, 'castle-doom', 'settings.json')) as f:
        settings = json.load(f)
    assert settings['pad'][action] == buttons, 'pad.%s is %s' % (action, settings['pad'][action])


def check_touch(config):
    """The touch stick moved the player east (the start faces east), the
    look finger's drag of a tenth of the width turned 18 degrees right."""
    p = [None] + [save_json(config, n)['player'] for n in range(1, 4)]
    assert p[2]['x'] - p[1]['x'] > 300, 'stick: %s -> %s' % (p[1]['x'], p[2]['x'])
    turned = p[2]['angle'] - p[3]['angle']
    assert 15 < turned < 21, 'look: turned %s' % turned


def read_wad(path):
    """A WAD's directory: [(name, bytes)]."""
    import struct
    with open(path, 'rb') as f:
        data = f.read()
    ident, count, offset = struct.unpack_from('<4sii', data, 0)
    assert ident in (b'PWAD', b'IWAD'), 'not a WAD'
    lumps = []
    for i in range(count):
        pos, size, name = struct.unpack_from('<ii8s', data, offset + 16 * i)
        lumps.append((name.rstrip(b'\0').decode(), data[pos:pos + size]))
    return lumps


def check_map_wad(path, mapname, sectors, things):
    """A PWAD of one map with a usable vanilla BSP: every lump, every seg
    on its line, every node child in range, the root last."""
    import struct
    lumps = read_wad(path)
    names = [n for n, _ in lumps]
    assert names == [mapname, 'THINGS', 'LINEDEFS', 'SIDEDEFS', 'VERTEXES', 'SEGS', 'SSECTORS',
                     'NODES', 'SECTORS', 'REJECT', 'BLOCKMAP'], 'lumps %s' % names
    d = dict(lumps)
    assert len(d['SECTORS']) // 26 == sectors, '%d sectors' % (len(d['SECTORS']) // 26)
    assert len(d['THINGS']) // 10 == things, '%d things' % (len(d['THINGS']) // 10)
    nsegs = len(d['SEGS']) // 12
    nsubs = len(d['SSECTORS']) // 4
    nnodes = len(d['NODES']) // 28
    nlines = len(d['LINEDEFS']) // 14
    nverts = len(d['VERTEXES']) // 4
    assert nsegs and nsubs and nnodes, 'empty BSP'
    covered = 0
    for i in range(nsubs):
        count, first = struct.unpack_from('<HH', d['SSECTORS'], i * 4)
        assert count > 0 and first == covered, 'subsector %d' % i
        covered += count
    assert covered == nsegs, 'segs not all in subsectors'
    for i in range(nsegs):
        v1, v2, angle, line, side, off = struct.unpack_from('<HHHHHh', d['SEGS'], i * 12)
        assert v1 < nverts and v2 < nverts and line < nlines and side in (0, 1), 'seg %d' % i
    for i in range(nnodes):
        c0, c1 = struct.unpack_from('<HH', d['NODES'], i * 28 + 24)
        for c in (c0, c1):
            if c & 0x8000:
                assert c & 0x7fff < nsubs, 'node %d' % i
            else:
                assert c < i, 'node %d child %d not before it' % (i, c)
    return d


def check_editor_wad(config):
    """The editor's export: E1M1 with the new sector (182, floor 24,
    light 208) and the imp."""
    import struct
    out = os.path.dirname(config)
    d = check_map_wad(os.path.join(out, 'editor_e1m1.wad'), 'E1M1', 183, 293)
    floor, ceiling = struct.unpack_from('<hh', d['SECTORS'], 182 * 26)
    light = struct.unpack_from('<h', d['SECTORS'], 182 * 26 + 20)[0]
    assert (floor, ceiling, light) == (24, 128, 208), 'sector 182: %d %d %d' % (floor, ceiling, light)
    x, y, angle, kind, flags = struct.unpack_from('<hhhhh', d['THINGS'], 292 * 10)
    assert (x, y, kind) == (-288, 288, 3001), 'thing 292: %d %d %d' % (x, y, kind)


def check_editor_cut(config):
    """The cut map's PWAD: a usable BSP, the player start with Ambush."""
    import struct
    d = check_map_wad(os.path.join(os.path.dirname(config), 'editor-cut_e1m1.wad'), 'E1M1', 184, 292)
    x, y, angle, kind, flags = struct.unpack_from('<hhhhh', d['THINGS'], 157 * 10)
    assert (kind, flags & 8) == (1, 8), 'thing 157: type %d flags %d' % (kind, flags)


def check_editor_copy(config):
    """The copied ring and its middle in the exported PWAD: the two new
    sectors (182 the ring, 183 the middle) have lines on both sides of each
    other, and the ring's two inner lines have it on both sides."""
    import struct
    d = check_map_wad(os.path.join(os.path.dirname(config), 'editor-copy_e1m1.wad'), 'E1M1', 184, 292)
    side_sec = [struct.unpack_from('<H', d['SIDEDEFS'], i * 30 + 28)[0] for i in range(len(d['SIDEDEFS']) // 30)]
    between = inner = 0
    for i in range(len(d['LINEDEFS']) // 14):
        sf, sb = struct.unpack_from('<HH', d['LINEDEFS'], i * 14 + 10)
        if sb == 0xFFFF:
            continue
        pair = {side_sec[sf], side_sec[sb]}
        if pair == {182, 183}:
            between += 1
        if pair == {182}:
            inner += 1
    assert between >= 8, 'ring and middle share %d lines' % between
    assert inner == 2, 'ring has %d inner lines' % inner


def check_editor_udmf(config):
    """The exported UDMF map: TEXTMAP, the BEHAVIOR kept, sector 140's
    floor 24, line 829's arg0 7 with its Thing_Spawn kept, the map spot's
    id and the thing specials; the play-test stands on the raised floor."""
    import re
    lumps = read_wad(os.path.join(os.path.dirname(config), 'editor-udmf_e1m1.wad'))
    assert [n for n, _ in lumps] == ['E1M1', 'TEXTMAP', 'BEHAVIOR', 'ENDMAP'], [n for n, _ in lumps]
    text = lumps[1][1].decode('latin-1')
    assert text.startswith('namespace = "zdoom";'), text[:40]
    blocks = re.findall(r'(\w+) // (\d+)\n\{\n(.*?)\}', text, re.S)
    sec = [b for k, n, b in blocks if k == 'sector' and n == '140'][0]
    assert 'heightfloor = 24;' in sec, sec
    line = [b for k, n, b in blocks if k == 'linedef' and n == '829'][0]
    assert 'special = 135;' in line and 'arg0 = 7;' in line and 'arg1 = 5;' in line and 'playeruse = true;' in line, line
    assert 'id = 20;' in text and text.count('special = 112;') == 2, 'thing ids or specials lost'
    p = save_json(config, 1)['player']
    assert abs(p['z'] - 24) < 2, 'play-test not on the raised floor: %s' % p


def check_editor_hexen(config):
    """The editor's export of hexen.wad's E1M1: UDMF with the BEHAVIOR,
    the raised start room, line 1049's id from Line_SetIdentification,
    the thing ids and thing actions kept; the play-test on the floor."""
    lumps = read_wad(os.path.join(os.path.dirname(config), 'editor-hexen_e1m1.wad'))
    assert [n for n, _ in lumps] == ['E1M1', 'TEXTMAP', 'BEHAVIOR', 'ENDMAP'], [n for n, _ in lumps]
    text = lumps[1][1].decode('latin-1')
    assert text.startswith('namespace = "zdoom";'), text[:40]
    blocks = re.findall(r'(\w+) // (\d+)\n\{\n(.*?)\}', text, re.S)
    sec = [b for k, n, b in blocks if k == 'sector' and n == '140'][0]
    assert 'heightfloor = 24;' in sec, sec
    line = [b for k, n, b in blocks if k == 'linedef' and n == '1049'][0]
    assert 'id = 50;' in line and 'special' not in line, line
    line = [b for k, n, b in blocks if k == 'linedef' and n == '829'][0]
    assert 'special = 135;' in line and 'arg1 = 5;' in line and 'playeruse = true;' in line, line
    assert 'id = 20;' in text and text.count('special = 112;') == 2, 'thing ids or specials lost'
    p = save_json(config, 1)['player']
    assert abs(p['z'] - 24) < 2, 'play-test not on the raised floor: %s' % p


def check_editor_udmf_fields(config):
    """The panel's UDMF fields in the exported TEXTMAP."""
    lumps = read_wad(os.path.join(os.path.dirname(config), 'editor-udmf-fields_e1m1.wad'))
    text = lumps[1][1].decode('latin-1')
    blocks = re.findall(r'(\w+) // (\d+)\n\{\n(.*?)\}', text, re.S)
    line = [b for k, n, b in blocks if k == 'linedef' and n == '829'][0]
    assert 'arg1 = 9;' in line and 'repeatspecial = true;' in line, line
    assert 'arg0str = "Greet";' in line and 'alpha = 0.5;' in line, line
    front = int(re.search(r'sidefront = (\d+);', line).group(1))
    side = [b for k, n, b in blocks if k == 'sidedef' and n == str(front)][0]
    assert 'scalex_mid = 0.5;' in side, side
    sec = [b for k, n, b in blocks if k == 'sector' and n == '140'][0]
    assert 'lightcolor = %d;' % 0xFF8040 in sec, sec
    assert any('id = 77;' in b and 'type = 1;' in b for k, n, b in blocks if k == 'thing'), 'no thing id 77'


def check_editor_sides(config):
    """Line 834's sides and sector 140's flats in the exported TEXTMAP."""
    lumps = read_wad(os.path.join(os.path.dirname(config), 'editor-sides_e1m1.wad'))
    text = lumps[1][1].decode('latin-1')
    blocks = re.findall(r'(\w+) // (\d+)\n\{\n(.*?)\}', text, re.S)
    line = [b for k, n, b in blocks if k == 'linedef' and n == '834'][0]
    sides = {}
    for key in ('sidefront', 'sideback'):
        num = re.search(key + r' = (\d+);', line).group(1)
        sides[key] = [b for k, n, b in blocks if k == 'sidedef' and n == num][0]
    assert 'texturebottom = "BROWN1";' in sides['sideback'], sides['sideback']
    assert 'scalex_top = 2.0;' in sides['sideback'] and 'offsetx_mid = 16.0;' in sides['sideback'], sides['sideback']
    assert 'texturetop = "COMPTALL";' in sides['sidefront'] and 'scalex_top = 0.5;' in sides['sidefront'], \
        sides['sidefront']
    sec = [b for k, n, b in blocks if k == 'sector' and n == '140'][0]
    assert 'texturefloor = "GRASS1";' in sec and 'textureceiling = "FLOOR7_2";' in sec, sec


def check_editor_props(config):
    """Typed values, pasted sectors and a flipped line in the exported PWAD:
    sector 182 (floor 24, light 255) and its two copies, line 1176 turned
    to face sector 140 with an X offset of 16."""
    import struct
    d = check_map_wad(os.path.join(os.path.dirname(config), 'editor-props_e1m1.wad'), 'E1M1', 185, 292)
    for sec in (182, 183, 184):
        floor, ceil = struct.unpack_from('<hh', d['SECTORS'], sec * 26)
        light, = struct.unpack_from('<h', d['SECTORS'], sec * 26 + 20)
        assert (floor, ceil, light) == (24, 128, 255), 'sector %d: %d %d %d' % (sec, floor, ceil, light)
    v1, v2, flags, special, tag, front, back = struct.unpack_from('<HHHHHHH', d['LINEDEFS'], 1176 * 14)
    xoff, = struct.unpack_from('<h', d['SIDEDEFS'], front * 30)
    sector, = struct.unpack_from('<H', d['SIDEDEFS'], front * 30 + 28)
    assert (sector, xoff) == (140, 16), 'line 1176 front: sector %d, x offset %d' % (sector, xoff)


def check_editor_preview(config):
    """The exported WAD before the PWAD was opened: line 1178's back side
    with the typed X offset 8."""
    import struct
    d = check_map_wad(os.path.join(os.path.dirname(config), 'editor-preview_e1m1.wad'), 'E1M1', 183, 292)
    v1, v2, flags, special, tag, front, back = struct.unpack_from('<HHHHHHH', d['LINEDEFS'], 1178 * 14)
    assert back != 0xFFFF, 'line 1178 is one-sided'
    xoff, = struct.unpack_from('<h', d['SIDEDEFS'], back * 30)
    assert xoff == 8, 'line 1178 back X offset %d' % xoff


def check_editor_align(config):
    """The texture aligned in the 3D preview: line 919's front side moved
    from offsets (112, 0) to (115, 8) in the exported WAD."""
    import struct
    d = check_map_wad(os.path.join(os.path.dirname(config), 'editor-align_e1m1.wad'), 'E1M1', 182, 292)
    v1, v2, flags, special, tag, front, back = struct.unpack_from('<HHHHHHH', d['LINEDEFS'], 919 * 14)
    xoff, yoff = struct.unpack_from('<hh', d['SIDEDEFS'], front * 30)
    assert (xoff, yoff) == (115, 8), 'line 919 front offsets %d, %d' % (xoff, yoff)


def export_test(exe, out):
    """--export-map, --export-gltf and --export-x3d: E1M1 as a PWAD with
    its BSP built anew, and its geometry as glTF and X3D with textures,
    things (crossed sprite quads) and the sky."""
    import json
    config = os.path.join(out, 'config-export')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    env = dict(os.environ, XDG_CONFIG_HOME=config)
    start = time.time()
    problems = []
    for args in (['--export-map', 'E1M1', os.path.join(out, 'export-e1m1.wad')],
                 ['--export-gltf', 'E1M1', os.path.join(out, 'export-e1m1.gltf')],
                 ['--export-x3d', 'MAP01', os.path.join(out, 'export-map01.x3d')]):
        p = subprocess.run([exe] + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=TIMEOUT)
        log = p.stdout.decode('utf-8', 'replace')
        with open(os.path.join(out, 'export-%s.log' % args[0][2:]), 'w') as f:
            f.write(log)
        if p.returncode != 0:
            problems.append('%s: exit code %d' % (args[0], p.returncode))
        if re.search(r'Exception|Warning: (Editor|Export)', log):
            problems.append('%s: %s' % (args[0], re.search(r'.*(Exception|Warning).*', log).group(0)))
    try:
        check_map_wad(os.path.join(out, 'export-e1m1.wad'), 'E1M1', 182, 292)
    except Exception as e:
        problems.append('PWAD: %s' % e)
    try:
        with open(os.path.join(out, 'export-e1m1.gltf')) as f:
            g = json.load(f)
        assert g['asset']['version'] == '2.0'
        size = os.path.getsize(os.path.join(out, 'export-e1m1.bin'))
        assert g['buffers'][0]['byteLength'] == size, 'bin size'
        for v in g['bufferViews']:
            assert v['byteOffset'] + v['byteLength'] <= size, 'buffer view out of the bin'
        prims = g['meshes'][0]['primitives']
        assert len(prims) == len(g['materials']) > 100, '%d primitives' % len(prims)
        for img in g['images']:
            assert os.path.exists(os.path.join(out, img['uri'])), 'missing %s' % img['uri']
        tris = sum(g['accessors'][p['indices']]['count'] for p in prims) // 3
        assert tris > 5000, '%d triangles' % tris
        names = [img['name'] for img in g['images']]
        assert 'SKY1' in names and 'TROOA1' in names, 'no sky or imp sprite: %s' % names[:5]
        with open(os.path.join(out, 'export-export-gltf.log')) as f:
            m = re.search(r'Export: E1M1: \d+ triangles in \d+ materials, (\d+) things, sky SKY1', f.read())
        assert m and int(m.group(1)) > 150, 'things / sky not exported: %s' % (m and m.group(0))
    except Exception as e:
        problems.append('glTF: %s' % e)
    x3d = os.path.join(out, 'export-map01.x3d')
    if not os.path.exists(x3d) or 'IndexedTriangleSet' not in open(x3d).read():
        problems.append('X3D: no geometry in %s' % x3d)
    return problems, time.time() - start


def check_log_filtered(config):
    with open(os.path.join(config, 'castle-doom', 'castle-doom-filtered.log')) as f:
        log = f.read()
    for rx in [r'^Load: E1M1: map parsed', r'^Shot: ']:
        assert re.search(rx, log, re.M), 'missing in the filtered log: %s' % rx
    for rx in [r'^Graphics: ', r'^Music: ', r'^Things: ']:
        assert not re.search(rx, log, re.M), 'filtered category still logged: %s' % rx


# Tests whose screenshots move (monsters, scrollers, the inspector's
# FPS) and whose entries do not say --fixed-step themselves: run one tic
# a frame so the screenshots can be golden ones too.
# icon-of-sin stays out: what the brain spawns depends on random numbers
# that other code (sounds, music) also draws, so CI and a local run see
# different monsters.
FIXED_STEP = {'inspector', 'gamepad-bindings', 'umapinfo-episode', 'mapinfo-episode',
              'scrollers'}

GOLDEN_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'golden')
GOLDEN_SIZE = (320, 180)
GOLDEN_PIXEL = 40
GOLDEN_MAX_CHANGED = 0.015
# Screenshots that come out the same on every run: menus, still views,
# map loads, and the moving scenes of the tests run with --fixed-step
# (one tic a frame, a fixed random seed).
GOLDEN = [
    'weapon-ready_1.png', 'weapon-ready_2.png',
    'weapon-ready-jumps_1.png', 'weapon-ready-jumps_2.png', 'weapon-ready-jumps_3.png',
    'weapon-ready-jumps_4.png', 'weapon-ready-jumps_5.png', 'sound-options_1.png', 'sound-options-menu_1.png',
    'options-sound_menusound.png',
    'wipe-options_1.png', 'wipe-options_2.png', 'wipe-options_3.png', 'wipe-menu_1.png', 'wipe-menu_2.png',
    'weapon-switch_1.png', 'weapon-switch_2.png', 'weapon-switch_3.png', 'weapon-switch_4.png',
    'intermission_1.png', 'intermission_2.png', 'intermission_3.png', 'intermission_4.png',
    'intermission_5.png', 'intermission_6.png', 'intermission_7.png', 'intermission_8.png',
    'intermission-vanilla_1.png',
    'monster-backing-friend_1.png',
    'sky-offsets_1.png',
    'sky-offsets_2.png',
    '3d-water-splash_1.png',
    '3d-water-splash_2.png',
    'dogs_1.png',
    'dogs_2.png',
    'friends_1.png',
    'revenant-tracer_1.png',
    'editor-sides_edit_1.png', 'editor-sides_edit_2.png',
    'terrain_1.png',
    'mbf21-jumps_1.png',
    'debug-draw_1.png', 'debug-draw_2.png',
    'wiscript-vanilla_1.png', 'wiscript-vanilla_2.png', 'wiscript_1.png', 'wiscript_2.png',
    'inspector_1.png', 'gamepad-bindings_1.png', 'touch-controls_2.png', 'umapinfo-episode_1.png',
    'mapinfo-episode_1.png', 'scrollers_1.png',
    'menu_menu.png', 'title-pages_menutitle.png', 'read-this_menureadthis.png',
    'controls-page_menucontrols.png', 'controls-hotkeys_menucontrolshotkeys.png',
    'controls-touch_menucontrolstouch.png', 'touch-layout_1.png', 'touch-edit_menutouchedit.png',
    'touch-places_1.png', 'map-component_design.png',
    'palette_1.png', 'palette_2.png', 'palette_3.png', 'fuzz_1.png', 'fuzz_2.png',
    'glbsp-v2_1.png', 'glbsp-v5_1.png', 'boom-lumps_1.png', 'umapinfo_1.png',
    'click-prompt_1.png', 'door-crush_1.png', 'ingame-options_1.png', 'ingame-options_2.png',
    'ingame-save-load_1.png', 'ingame-save-load_2.png', 'typed-save-name_1.png',
    'pointer-lock-pause_1.png', 'texture-memory_1.png', 'video-menu_1.png',
    'video-settings_1.png', 'settings-1_1.png', 'phase2-download_1.png', 'arch-vile_1.png',
    'save-round-trip_1.png', 'save-round-trip_2.png', 'knockback_1.png', 'melee-turn_1.png',
    'donut_1.png', 'select-thing_1.png', 'key-bindings_1.png', 'translucency_1.png',
    'translucent-things_1.png', 'bex-rename_1.png', 'transfers_1.png', 'touch-controls_1.png',
    'controls-pad_menucontrolspad.png', 'deep-water_1.png', 'deep-water_2.png',
    'mapinfo_1.png', 'mapinfo_2.png', 'sector-skies_1.png', 'sector-skies_2.png', 'sector-skies_3.png',
    'random-maps_1.png', 'random-maps_2.png', 'random-maps_3.png', 'random-maps_4.png',
    'level-stats_1.png', 'level-stats_2.png', 'level-stats_3.png', 'level-stats_4.png',
    'gamma_1.png', 'gamma_2.png', 'gamma_3.png', 'captions_1.png', 'captions_2.png', 'captions-menu_1.png',
    'photo-mode_1.png', 'photo-mode_2.png', 'photo-mode_3.png', 'photo-mode_4.png',
    'dynamic-lights_1.png', 'dynamic-lights_2.png', 'dynamic-lights_3.png', 'dynamic-lights-menu_1.png',
    'photo-controls_1.png', 'photo-controls_2.png', 'photo-touch_1.png',
    'options-dynamic-lights_menudlights.png', 'lamp-lights_1.png', 'lamp-lights_2.png',
    'custom-game_menu1.png', 'custom-game_menu2.png', 'custom-game-doom2_menu1.png',
    'editor_edit_1.png', 'editor_edit_2.png', 'editor_edit_3.png', 'editor-menu_edit_1.png',
    'editor-key_edit_1.png', 'editor-cut_edit_1.png', 'editor-cut_edit_2.png', 'editor-cut_edit_3.png',
    'editor-cut_edit_4.png', 'custom-wads_menu1.png', 'custom-wads_menu2.png', 'custom-wads_menu3.png',
    'custom-wads_menu4.png', 'editor-select_edit_1.png', 'editor-select_edit_2.png', 'editor-select_edit_3.png',
    'editor-props_edit_1.png', 'editor-props_edit_2.png', 'editor-props_edit_3.png',
    'stored-uploads_menu1.png', 'stored-uploads_menu2.png',
    'editor-preview_edit_1.png', 'editor-preview_edit_2.png', 'editor-preview_edit_3.png', 'editor-preview_edit_4.png',
    'stored-files_menu1.png', 'stored-files_menu2.png', 'stored-files_menu3.png',
    'editor-pick_edit_1.png', 'editor-pick_edit_2.png', 'editor-pick_edit_3.png', 'editor-pick_edit_4.png',
    'editor-align_edit_1.png', 'editor-align_edit_2.png', 'editor-align_edit_3.png',
    'ghost-race_1.png', 'ghost-race_2.png', 'ghost-race_3.png',
    'udmf_1.png', 'udmf_2.png', 'udmf-acs_1.png', 'udmf-acs_2.png', 'udmf-things_1.png', 'editor-copy_edit_1.png', 'editor-copy_edit_2.png', 'editor-udmf_edit_1.png', 'slopes_1.png', 'slopes_2.png', 'slopes_3.png', '3d-floors_1.png', '3d-floors_2.png', '3d-floors_3.png', 'polyobjects_1.png', 'polyobjects_2.png', 'polyobjects_3.png', 'polyobjects_4.png', 'polyobjects_5.png', '3d-water_1.png', '3d-water_2.png', '3d-water_3.png', 'udmf-doom_1.png', 'udmf-look_1.png', 'udmf-look_2.png', 'udmf-look_3.png', 'udmf-look_4.png',
    'gldefs_1.png', 'gldefs_2.png', 'gldefs_3.png',
    'udmf-lights_1.png', 'udmf-lights_2.png',
    'hexen-format_1.png', 'hexen-poly_1.png', 'editor-hexen_edit_1.png',
    '3d-water-inside_1.png', '3d-water-inside_2.png', '3d-water-inside_3.png',
    'editor-udmf-fields_edit_1.png', 'editor-udmf-fields_edit_2.png', '3d-vertex-heights_1.png',
]


def golden_compare(out, update=False):
    """Compare OUT's golden screenshots with tools/golden (or write them).
    Returns a list of (name, problem) for the ones that differ."""
    try:
        from PIL import Image, ImageChops
    except ImportError:
        print('golden screenshots skipped (no Pillow)')
        return []
    problems = []
    for name in GOLDEN:
        shot = os.path.join(out, name)
        ref = os.path.join(GOLDEN_DIR, name)
        if not os.path.exists(shot):
            continue  # its test did not run
        small = Image.open(shot).convert('RGB').resize(GOLDEN_SIZE, Image.BILINEAR)
        if update:
            os.makedirs(GOLDEN_DIR, exist_ok=True)
            small.save(ref, optimize=True)
            continue
        if not os.path.exists(ref):
            problems.append((name, 'no reference in tools/golden'))
            continue
        diff = ImageChops.difference(small, Image.open(ref).convert('RGB'))
        r, g, b = diff.split()
        worst = ImageChops.lighter(ImageChops.lighter(r, g), b)
        hist = worst.histogram()
        changed = sum(hist[GOLDEN_PIXEL + 1:]) / float(GOLDEN_SIZE[0] * GOLDEN_SIZE[1])
        if changed > GOLDEN_MAX_CHANGED:
            worst.point(lambda v: 255 if v > GOLDEN_PIXEL else 0).save(
                os.path.join(out, 'golden-diff-' + name))
            problems.append((name, '%.1f%% of the pixels changed (golden-diff-%s)' % (100 * changed, name)))
    return problems


def run_game(exe, out, name, mapname, demo, extra, config):
    args = [exe, '--autotest', mapname, os.path.join(out, name)]
    if demo:
        args += ['--demo', demo]
    env = dict(os.environ, XDG_CONFIG_HOME=config)
    # 'ENV:NAME=value' items of a test's extra arguments set the environment.
    for item in extra:
        if item.startswith('ENV:'):
            key, _, value = item[4:].partition('=')
            env[key] = value
        else:
            args.append(item)
    start = time.time()
    try:
        p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           env=env, timeout=TIMEOUT)
        log, code = p.stdout.decode('utf-8', 'replace'), p.returncode
    except subprocess.TimeoutExpired as e:
        log, code = (e.stdout or b'').decode('utf-8', 'replace') + '\nTIMEOUT\n', -1
    with open(os.path.join(out, name + '.log'), 'w') as f:
        f.write(log)
    return log, code, time.time() - start


def run_test(exe, out, test):
    name, mapname, demo, expected, extra, check = test
    config = os.path.join(out, 'config-' + name)
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    log, code, secs = run_game(exe, out, name, mapname, demo, extra, config)
    problems = []
    if code != 0:
        problems.append('exit code %d' % code)
    for line in log.splitlines():
        if re.search(r'Exception|Runtime error|Access violation', line):
            problems.append(line.strip())
            break
    for rx in expected:
        # '!regex': a line that must not be there.
        if rx.startswith('!'):
            if re.search(rx[1:], log):
                problems.append('unexpected log line /%s/' % rx[1:])
        elif not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if check and not problems:
        try:
            check(config)
        except Exception as e:  # assertion or missing save
            problems.append('check: %s' % e)
    return problems, secs


def crash_test(exe, out):
    """The CRASH demo command raises: the report (GameCrash) is logged with
    the last log lines and the game exits with code 1."""
    config = os.path.join(out, 'config-crash-report')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    log, code, secs = run_game(exe, out, 'crash-report', 'E1M1', 'W:0.3,CRASH,W:1,Q', [], config)
    problems = []
    if code != 1:
        problems.append('exit code %d, expected 1' % code)
    for rx in [r'Warning: Crash: Castle DOOM [\d.]+ stopped on an error:',
               r'Exception: Test crash from the CRASH demo command', r'its last lines:\n  ',
               r'Crash: Report saved to .*crash-report\.txt']:
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    # The saved report reaches back to the map's load (the ring buffer
    # keeps 100 lines; CGE's own memory only 10).
    report = os.path.join(config, 'castle-doom', 'crash-report.txt')
    if not os.path.exists(report):
        problems.append('no %s' % report)
    else:
        with open(report) as f:
            text = f.read()
        if not re.search(r'\n  Load: E1M1: map parsed', text):
            problems.append('crash-report.txt does not reach the map load (%d lines)' % len(text.splitlines()))
    return problems, secs


def demo_test(exe, out):
    """Demos (DoomDemo): a run on E1M1 recorded at the real frame rate
    (walking, shooting, a weapon change, the door; the zombies shoot back
    with the world's own random numbers) plays back in sync under
    --fixed-step, and a copy with one shot taken out is caught; a run
    with cheats recorded into the save storage plays back from there and
    as an upload; two levels of random maps."""
    problems = []
    start = time.time()
    demo = os.path.join(out, 'demo-record.cdemo')
    if os.path.exists(demo):
        os.remove(demo)
    config = os.path.join(out, 'config-demo')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    log, code, _ = run_game(exe, out, 'demo-record', 'E1M1',
                            'W:0.5,F:1.5,T:30,X,W:0.5,X,W:0.5,G:480:712,A:0,U,W:2,F:2,X,W:1,C:2,X,W:2,Q',
                            ['--record', demo], config)
    if code != 0:
        problems.append('recording: exit code %d' % code)
    m = re.search(r'Demo: Recorded .*: tic (\d+), (.*)', log)
    if not m:
        problems.append('recording: no "Demo: Recorded" line')
        return problems, time.time() - start
    log, code, _ = run_game(exe, out, 'demo-playback', 'E1M1', 'W:14,Q',
                            ['--playdemo', demo, '--fixed-step'], config)
    if code != 0:
        problems.append('playback: exit code %d' % code)
    if not re.search(r'Demo: Finished .* at tic %s, in sync: %s' % (m.group(1), re.escape(m.group(2))), log):
        problems.append('playback: not "in sync" at tic %s (%s)' % (m.group(1), m.group(2)))
    with open(demo) as f:
        lines = f.read().split('\n')
    del lines[lines.index('F')]
    bad = os.path.join(out, 'demo-tampered.cdemo')
    with open(bad, 'w') as f:
        f.write('\n'.join(lines))
    log, code, _ = run_game(exe, out, 'demo-tampered', 'E1M1', 'W:14,Q', ['--playdemo', bad], config)
    if not re.search(r'Warning: Demo: Out of sync at tic \d+', log):
        problems.append('tampered: no "Out of sync" warning')
    # Cheats are recorded (X lines): god mode, all weapons, two spawned
    # monsters, kill all; recorded in memory and kept in the save storage
    # like the browser does (castle-config:), played back from there and
    # as an upload (the browser's file picker).
    config2 = os.path.join(out, 'config-demo-cheats')
    shutil.rmtree(config2, ignore_errors=True)
    os.makedirs(config2)
    log, code, _ = run_game(exe, out, 'demo-cheats-record', 'E1M1',
                            'W:0.5,Y,K,C:5,W:1,A:0,P:3001:300,W:0.5,X,W:1.5,INVUL,P:3004:250,W:0.5,D,W:1,Q',
                            ['--record', 'castle-config:/last-demo.cdemo'], config2)
    m = re.search(r'Demo: Recorded .*: tic (\d+), (.*)', log)
    kept = os.path.join(config2, 'castle-doom', 'last-demo.cdemo')
    if not m or not re.search(r'Demo: Kept castle-config:/last-demo\.cdemo', log) or not os.path.exists(kept):
        problems.append('cheats: not recorded and kept in castle-config:')
    else:
        with open(kept) as f:
            cheats = [l.split(' ')[1] for l in f.read().split('\n') if l.startswith('X ')]
        if cheats != ['Y', 'K', 'P', 'INVUL', 'P', 'D']:
            problems.append('cheats: recorded %s' % cheats)
        for name, args in (('demo-cheats-playback', ['--playdemo', 'castle-config:/last-demo.cdemo']),
                           ('demo-cheats-upload', ['--upload', kept, '--playdemo', 'upload:/last-demo.cdemo'])):
            log, code, _ = run_game(exe, out, name, 'E1M1', 'W:14,Q', args + ['--fixed-step'], config2)
            if not re.search(r'Demo: Finished .* at tic %s, in sync: %s' % (m.group(1), re.escape(m.group(2))), log):
                problems.append('%s: not "in sync" at tic %s (%s)' % (name, m.group(1), m.group(2)))
            if len(re.findall(r'Spawn: ', log)) != 2:
                problems.append('%s: the two spawns were not replayed' % name)
    log, code, _ = run_game(exe, out, 'demo-not-a-demo', 'E1M1', 'W:1,Q',
                            ['--upload', os.path.join(out, 'demo-cheats-record.log'),
                             '--playdemo', 'upload:/demo-cheats-record.log'], config2)
    if code != 0 or not re.search(r'Warning: Demo: Cannot play upload:/demo-cheats-record\.log: .* not a Castle DOOM demo', log):
        problems.append('not a demo: no warning or exit code %d' % code)
    # Two levels of random maps: E1M1's exit switch, the intermission
    # (played back by itself), some of E1M2.
    demo2 = os.path.join(out, 'demo-levels.cdemo')
    if os.path.exists(demo2):
        os.remove(demo2)
    log, code, _ = run_game(exe, out, 'demo-levels-record', 'E1M1',
                            'W:0.5,X,W:0.5,G:-576:-688,A:270,W:0.3,U,W:3,U,U,U,U,U,W:2,F:1,X,W:0.5,T:90,X,W:1.5,Q',
                            ['-random', '42', '--record', demo2], config)
    ends = re.findall(r'Demo: Recorded (E1M\d) of .*: tic (\d+), (.*)', log)
    if [e[0] for e in ends] != ['E1M1', 'E1M2']:
        problems.append('levels: recorded %s, expected E1M1 and E1M2' % [e[0] for e in ends])
    else:
        log, code, _ = run_game(exe, out, 'demo-levels-playback', 'E1M1', 'W:40,Q',
                                ['--playdemo', demo2, '--fixed-step'], config)
        for name, tic, summary in ends:
            if not re.search(r'Demo: Finished %s of .* at tic %s, in sync: %s' % (name, tic, re.escape(summary)), log):
                problems.append('levels: %s not in sync at tic %s' % (name, tic))
    return problems, time.time() - start


def custom_wads_test(exe, out):
    """The custom game page's recent WAD sets and PWADs page: a game with
    boom.wad is remembered, the next run's RECENT row loads it again, the
    PWADs page lists and removes it."""
    config = os.path.join(out, 'config-custom-wads')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    boom = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boom.wad')
    run_game(exe, out, 'custom-wads-1', 'E1M1', 'W:0.3,Q', ['-file', boom], config)
    log, code, _ = run_game(exe, out, 'custom-wads', 'MENUKEYS', None,
                            ['--menukeys', 'E,D,D,D,D,D,E,D,D,R,S,U,E,S,E,S,X,S,Q'], config)
    problems = []
    if code != 0:
        problems.append('exit code %d' % code)
    for rx in (r'Menu: Recent WADs 1/1: freedoom1\.wad \+ boom\.wad', r'Loaded file:.*boom\.wad',
               r'Menu: PWADs: boom\.wad removed', r'Menu: PWADs: none'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if re.search(r'Exception', log):
        problems.append(re.search(r'.*Exception.*', log).group(0))
    return problems, time.time() - start


def stored_uploads_test(exe, out):
    """Files picked in the browser outlive the page (the upload store; on
    the desktop --upload keeps them in castle-config:/uploads/): a game
    with an uploaded boom.wad is remembered, the next run brings it back
    through RECENT without --upload (restored from the store), and Delete
    on RECENT forgets the set and the stored file."""
    config = os.path.join(out, 'config-stored-uploads')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    problems = []
    boom = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boom.wad')
    kept = os.path.join(config, 'castle-doom', 'uploads', 'boom.wad')
    run_game(exe, out, 'stored-uploads-1', 'E1M1', 'W:0.3,Q', ['--upload', boom, '-file', 'upload:/boom.wad'], config)
    if not os.path.exists(kept):
        problems.append('upload:/boom.wad not kept in castle-config:/uploads/')
    log, code, _ = run_game(exe, out, 'stored-uploads', 'MENUKEYS', None,
                            ['--menukeys', 'E,D,D,D,D,D,E,D,D,R,S,DEL,S,Q'], config)
    if code != 0:
        problems.append('exit code %d' % code)
    for rx in (r'Menu: Recent WADs 1/1: freedoom1\.wad \+ boom\.wad',
               r'WAD: Restored upload:/boom\.wad \(\d+ bytes\) from the stored uploads',
               r'WAD: Loaded upload:/boom\.wad', r'Menu: Recent WADs: forgot freedoom1\.wad \+ boom\.wad, 0 left',
               r'WAD: Forgot upload:/boom\.wad'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if os.path.exists(kept):
        problems.append('the forgotten upload is still stored')
    if re.search(r'Exception', log):
        problems.append(re.search(r'.*Exception.*', log).group(0))
    return problems, time.time() - start


def stored_files_test(exe, out):
    """The stored files page (custom game -> PWADS -> STORED FILES...):
    a file kept by --upload is listed, Enter adds it as a PWAD, Delete
    forgets it."""
    config = os.path.join(out, 'config-stored-files')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    problems = []
    boom = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'testdata', 'boom.wad')
    run_game(exe, out, 'stored-files-1', 'E1M1', 'W:0.3,Q', ['--upload', boom], config)
    log, code, _ = run_game(exe, out, 'stored-files', 'MENUKEYS', None,
                            ['--menukeys', 'E,D,D,D,D,D,E,D,E,D,E,S,E,S,D,E,DEL,S,Q'], config)
    if code != 0:
        problems.append('exit code %d' % code)
    for rx in (r'Menu: Stored files: boom\.wad', r'WAD: Restored upload:/boom\.wad',
               r'WAD: Loaded upload:/boom\.wad', r'WAD: Forgot upload:/boom\.wad', r'Menu: Stored files: none'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if os.path.exists(os.path.join(config, 'castle-doom', 'uploads', 'boom.wad')):
        problems.append('the forgotten file is still stored')
    if re.search(r'Exception', log):
        problems.append(re.search(r'.*Exception.*', log).group(0))
    return problems, time.time() - start


def ghost_test(exe, out):
    """Ghosts (--ghost): a run of E1M1 recorded into the save storage
    (like the browser's ?record=1) ends with "exit"; racing it shows the
    see-through ghost walking ahead, logs its finish and the player's
    time against it, which the intermission shows under PAR."""
    config = os.path.join(out, 'config-ghost')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    problems = []
    url = 'castle-config:/last-demo.cdemo'
    log, code, _ = run_game(exe, out, 'ghost-record', 'E1M1', 'W:0.3,F:2,T:-90,F:1.5,E,W:1,Q',
                            ['--fixed-step', '--record', url], config)
    kept = os.path.join(config, 'castle-doom', 'last-demo.cdemo')
    if code != 0 or not os.path.exists(kept):
        problems.append('recording: exit code %d, no %s' % (code, kept))
        return problems, time.time() - start
    with open(kept) as f:
        lines = f.read().split('\n')
    ends = [l for l in lines if l.startswith('E ')]
    if len(ends) != 1 or not ends[0].endswith(' exit'):
        problems.append('recording: end lines %s' % ends)
    if lines[0] != 'CASTLEDOOMDEMO 2' or not any(l.startswith('T 1 =') or l == 'T 1' for l in lines):
        problems.append('recording: not the compact format')
    log, code, _ = run_game(exe, out, 'ghost-race', 'E1M1', 'W:1,S,W:0.6,S,W:2.5,E,W:7,S,Q',
                            ['--fixed-step', '--ghost', url], config)
    if code != 0:
        problems.append('race: exit code %d' % code)
    for rx in (r'Ghost: Ghost of castle-config:/last-demo\.cdemo: 1 levels',
               r'Ghost: Racing a ghost on E1M1: \d+ points, it finishes at tic \d+ \(0:03\)',
               r'Ghost: The ghost finished E1M1 at tic \d+', r'Message: The ghost finished in 0:03',
               r'Ghost: E1M1: you finished at tic \d+, the ghost at tic \d+: [\d.]+ s behind'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if re.search(r'Exception', log):
        problems.append(re.search(r'.*Exception.*', log).group(0))
    return problems, time.time() - start


def editor_pick_test(exe, out):
    """The map editor's picking in the 3D preview (Space / PICK3D: the
    wall part under the mouse gets the picker's texture, only that part)
    and its map list (a PWAD with several maps: the random maps of seed
    42, written by --random-wad, opened with OPEN)."""
    import struct
    config = os.path.join(out, 'config-editor-pick')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    problems = []
    wad = os.path.join(out, 'editor-pick-random42.wad')
    env = dict(os.environ, XDG_CONFIG_HOME=config)
    subprocess.run([exe, '-random', '42', '--random-wad', wad], stdout=subprocess.PIPE,
                   stderr=subprocess.STDOUT, env=env, timeout=TIMEOUT)
    if not os.path.exists(wad):
        return ['--random-wad wrote nothing'], time.time() - start
    log, code, _ = run_game(exe, out, 'editor-pick', 'E1M1',
                            'VIEW:-300:256:0.6,MOUSE:-416:256,KEY:F5,W:1,PICK3D:0.5:0.5,S,TYPE:BROWN,KEY:Enter,'
                            'W:1,S,EXPORT,OPEN:upload:/editor-pick-random42.wad,S,KEY:Down,KEY:Down,KEY:Enter,'
                            'KEY:M,S,KEY:Escape,Q',
                            ['--edit', '--upload', wad], config)
    if code != 0:
        problems.append('exit code %d' % code)
    for rx in (r'Editor: Picked line 919 \(front side, middle\) in the 3D preview',
               r'Editor: Wall texture A-BROWN1 on 1 lines', r'Editor: Map list: 8 maps',
               r'Editor: Editing E1M3: 253 vertices', r'Editor: Map list: 36 maps'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    if re.search(r'Exception', log):
        problems.append(re.search(r'.*Exception.*', log).group(0))
    try:
        d = check_map_wad(os.path.join(out, 'editor-pick_e1m1.wad'), 'E1M1', 182, 292)
        v1, v2, flags, special, tag, front, back = struct.unpack_from('<HHHHHHH', d['LINEDEFS'], 919 * 14)
        upper, lower, middle = [d['SIDEDEFS'][front * 30 + o:front * 30 + o + 8].rstrip(b'\0').decode()
                                for o in (4, 12, 20)]
        if middle != 'A-BROWN1' or upper == 'A-BROWN1' or lower == 'A-BROWN1':
            problems.append('line 919 front: upper %s, lower %s, middle %s' % (upper, lower, middle))
    except Exception as e:
        problems.append('exported WAD: %s' % e)
    return problems, time.time() - start


def settings_test(exe, out):
    """Volumes set in one run are loaded by the next."""
    config = os.path.join(out, 'config-settings')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    start = time.time()
    run_game(exe, out, 'settings-1', 'E1M1', 'VOL:5:12,SOUNDMENU,W:0.3,S,Q', [], config)
    log, code, _ = run_game(exe, out, 'settings-2', 'E1M1', 'W:0.3,Q', [], config)
    problems = []
    if not re.search(r'Settings: Sound 5, music 12', log):
        problems.append('second run did not load the saved volumes')
    if code != 0:
        problems.append('exit code %d' % code)
    return problems, time.time() - start


def phase2_download_test(exe, out):
    """Freedoom Phase 2 fetched as freedoom2.zip (what the web build does)."""
    import functools, http.server, threading, zipfile
    serve = os.path.join(out, 'serve')
    os.makedirs(serve, exist_ok=True)
    wad = os.path.join(os.path.dirname(exe), 'data', 'wads', 'freedoom2.wad')
    with zipfile.ZipFile(os.path.join(serve, 'freedoom2.zip'), 'w', zipfile.ZIP_DEFLATED) as z:
        z.write(wad, 'freedoom2.wad')
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=serve)
    httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    config = os.path.join(out, 'config-phase2')
    shutil.rmtree(config, ignore_errors=True)
    os.makedirs(config)
    try:
        log, code, secs = run_game(exe, out, 'phase2-download', 'MAP01', 'W:1,S,Q',
                                   ['--wad-base-url', 'http://127.0.0.1:%d/' % httpd.server_port], config)
    finally:
        httpd.shutdown()
    problems = []
    if code != 0:
        problems.append('exit code %d' % code)
    for rx in (r'WAD: Downloaded http://127\.0\.0\.1:\d+/freedoom2\.zip',
               r'Loaded freedoom2-zip:/freedoom2\.wad', r'Saved screenshot 1 at MAP01'):
        if not re.search(rx, log):
            problems.append('missing log line /%s/' % rx)
    return problems, secs


def glbsp_nodes_test(exe, out):
    """E1M1 with only glBSP GL nodes (V1, V2, V3, V5; tools/make_glnodes.py).
    Skipped when glbsp is not installed."""
    if not shutil.which('glbsp'):
        return [], 0, True
    wads = os.path.join(out, 'glnodes')
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'make_glnodes.py'),
                    wads], check=True, stdout=subprocess.DEVNULL)
    problems = []
    secs = 0
    for v in (1, 2, 3, 5):
        config = os.path.join(out, 'config-glbsp-v%d' % v)
        shutil.rmtree(config, ignore_errors=True)
        os.makedirs(config)
        log, code, s = run_game(exe, out, 'glbsp-v%d' % v, 'E1M1', 'W:0.3,S,Q',
                                ['-file', os.path.join(wads, 'e1m1_gl_v%d.wad' % v)], config)
        secs += s
        if code != 0:
            problems.append('V%d: exit code %d' % (v, code))
        # V1 GL vertices are whole map units, so its area is a little off.
        for rx in (r'glBSP GL nodes V%d, \d+ GL vertices' % v,
                   r'GL_V%d nodes, 717 subsector polygons, total area 6[67]\d{5}' % v,
                   r'Saved screenshot 1 at E1M1'):
            if not re.search(rx, log):
                problems.append('V%d: missing log line /%s/' % (v, rx))
    return problems, secs, False


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    exe, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    only = [a for a in sys.argv[3:] if not a.startswith('--')]
    update_golden = '--update-golden' in sys.argv[3:]
    os.makedirs(out, exist_ok=True)
    results = []
    for test in TESTS:
        if only and test[0] not in only:
            continue
        if test[0] in FIXED_STEP and '--fixed-step' not in test[4]:
            test = test[:4] + (list(test[4]) + ['--fixed-step'],) + test[5:]
        problems, secs = run_test(exe, out, test)
        results.append((test[0], problems, secs))
        print('%-16s %s (%.0f s)%s' % (test[0], 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'phase2-download' in only:
        problems, secs = phase2_download_test(exe, out)
        results.append(('phase2-download', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('phase2-download', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'glbsp-nodes' in only:
        problems, secs, skipped = glbsp_nodes_test(exe, out)
        if skipped:
            print('%-16s skipped (glbsp not installed)' % 'glbsp-nodes', flush=True)
        else:
            results.append(('glbsp-nodes', problems, secs))
            print('%-16s %s (%.0f s)%s' % ('glbsp-nodes', 'FAIL' if problems else 'ok', secs,
                                            ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'crash-report' in only:
        problems, secs = crash_test(exe, out)
        results.append(('crash-report', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('crash-report', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'demo' in only:
        problems, secs = demo_test(exe, out)
        results.append(('demo', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('demo', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'export' in only:
        problems, secs = export_test(exe, out)
        results.append(('export', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('export', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'custom-wads' in only:
        problems, secs = custom_wads_test(exe, out)
        results.append(('custom-wads', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('custom-wads', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'stored-uploads' in only:
        problems, secs = stored_uploads_test(exe, out)
        results.append(('stored-uploads', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('stored-uploads', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'stored-files' in only:
        problems, secs = stored_files_test(exe, out)
        results.append(('stored-files', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('stored-files', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'editor-pick' in only:
        problems, secs = editor_pick_test(exe, out)
        results.append(('editor-pick', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('editor-pick', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'ghost' in only:
        problems, secs = ghost_test(exe, out)
        results.append(('ghost', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('ghost', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    if not only or 'settings' in only:
        problems, secs = settings_test(exe, out)
        results.append(('settings', problems, secs))
        print('%-16s %s (%.0f s)%s' % ('settings', 'FAIL' if problems else 'ok', secs,
                                        ''.join('\n    ' + p for p in problems)), flush=True)
    golden = golden_compare(out, update_golden)
    if update_golden:
        print('golden screenshots written to %s' % GOLDEN_DIR)
    else:
        results.append(('golden', ['%s: %s' % g for g in golden], 0))
        print('%-16s %s%s' % ('golden', 'FAIL' if golden else 'ok',
                              ''.join('\n    %s: %s' % g for g in golden)), flush=True)
    failed = [r for r in results if r[1]]
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a') as f:
            f.write('## Autotests: %d of %d passed\n\n| Test | Result |\n|---|---|\n' %
                    (len(results) - len(failed), len(results)))
            for name, problems, secs in results:
                f.write('| %s | %s |\n' % (name, '; '.join(problems) if problems else 'ok (%.0f s)' % secs))
    print('%d of %d autotests passed' % (len(results) - len(failed), len(results)))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
