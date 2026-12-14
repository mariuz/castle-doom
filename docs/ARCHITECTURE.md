# Castle DOOM: how it works

This document explains how a Doom WAD becomes a playable Castle Game Engine
(CGE) game, unit by unit, and which engine features each part relies on. It is
written for someone who knows Doom's data formats or CGE, but not necessarily
both. Everything is Object Pascal (FPC), compiled with the CGE build tool.

Contents

1. [Big picture](#1-big-picture)
2. [Coordinates and units](#2-coordinates-and-units)
3. [DoomWad: the archive](#3-doomwad-the-archive)
4. [DoomGraphics: patches, textures, flats, sprites](#4-doomgraphics-patches-textures-flats-sprites)
5. [DoomMap: map lumps and the BSP](#5-doommap-map-lumps-and-the-bsp)
6. [DoomGeometry: from sectors to X3D scenes](#6-doomgeometry-from-sectors-to-x3d-scenes)
7. [DoomThings and DoomActors: sprites as billboards](#7-doomthings-and-doomactors-sprites-as-billboards)
8. [DoomWorld: the game simulation](#8-doomworld-the-game-simulation)
9. [DoomSound: DMX sound effects](#9-doomsound-dmx-sound-effects)
10. [DoomMusic: MUS/MIDI on an OPL3](#10-doommusic-musmidi-on-an-opl3)
11. [DoomHud: the status bar](#11-doomhud-the-status-bar)
12. [Views: menu and play](#12-views-menu-and-play)
13. [The player: TCastleWalkNavigation](#13-the-player-tcastlewalknavigation)
14. [Custom URL protocols: the glue that makes the engine cache work](#14-custom-url-protocols)
15. [Testing without a human: --autotest and --demo](#15-testing-without-a-human)
16. [Platforms: desktop, WebAssembly, CI](#16-platforms-desktop-webassembly-ci)
17. [Performance notes](#17-performance-notes)
18. [Known gaps and ideas](#18-known-gaps-and-ideas)
19. [CGE API index](#19-cge-api-index)

---

## 1. Big picture

```
freedoom1.wad ──► DoomWad ──► DoomGraphics ─────────────┐ (textures, flats, sprites,
    (lumps)          │              │                    │  HUD graphics, GENMIDI)
                     │              ▼                    │
                     │        doomgfx: URLs ──► TImageTextureNode (CGE texture cache)
                     ▼                                   │
                 DoomMap ──► DoomGeometry ──► TCastleScene per chunk ──► TCastleViewport
              (vertices,       (X3D nodes                 ▲
               lines, sectors,  built in code)            │
               BSP, things)                               │
                     │                                    │
                     └──► DoomWorld ──► DoomActors (TCastleTransform + TSpriteBatch quads)
                            (35 Hz tic:   │
                             doors, lifts,└──► DoomSound (doomsfx: URLs, TCastleSoundSource)
                             monsters,         DoomMusic (doommus: URLs, LoopingChannel)
                             pickups,
                             weapons)
                                  ▲
                 GameViewPlay ────┘ (TCastleView: navigation, HUD, input)
                 GameViewMenu       (TCastleView: Doom menu (DoomMenu), options)
```

Three ideas carry the whole design:

1. **Doom data stays in Doom's own structures.** `DoomMap` keeps vertices,
   linedefs, sidedefs, sectors, things and the BSP as plain records in Doom
   units. The game logic in `DoomWorld` works on those records, exactly like
   the original `p_*.c` files did, and only the *presentation* is CGE.
2. **Geometry is generated, not loaded.** There is no model file. `DoomGeometry`
   builds X3D node graphs (`TIndexedTriangleSetNode`, `TUnlitMaterialNode`,
   `TColorNode`...) in Pascal and hands them to `TCastleScene.Load(RootNode)`.
   Movable sectors get their own scene and are regenerated in place.
3. **Everything the engine loads goes through URLs.** Textures, sound effects
   and music are served by custom URL protocols (`doomgfx:`, `doomsfx:`,
   `doommus:`) registered with `RegisterUrlProtocol`. That lets us use the
   engine's normal loaders and caches (one GL texture per URL, shared by all
   scenes) without ever writing a file to disk.

Sizes, for orientation (lines of Pascal):

| Unit | Lines | Role |
|---|---:|---|
| `doomworld.pas` | 2763 | game logic: movers, specials, AI, weapons, pickups |
| `doommusic.pas` | 1700 | MUS/MIDI parsing, the OPL3 driver and the FM synthesizer |
| `doomopl3.pas` | 170 | Nuked OPL3 as a runtime-loaded shared library |
| `doomgeometry.pas` | 930 | map to X3D scenes |
| `doomgraphics.pas` | 765 | WAD graphics decoding, texture URLs |
| `gameviewplay.pas` | 2000 | viewport, navigation, the 2D layer from `data/play.castle-user-interface`, input, test harness |
| `doomworldstatus.pas` | 130 | `TDoomWorldStatus`: the game's state as published properties for the inspector |
| `doommaptransform.pas` | 300 | `TDoomMapTransform`: a level from a WAD as a transform in any design ("Doom Map" in the editor) |
| `gameviewdesign.pas` | 80 | `--autotest MAPCOMPONENT`: shows `data/mapcomponent.castle-user-interface` and screenshots it |
| `doommap.pas` | 677 | map lumps, BSP queries, subsector polygons |
| `doomthings.pas` | 363 | thing type table (info.c reduced) |
| `gameviewmenu.pas` | 780 | title screen: Doom menu and options |
| `doommenu.pas` | 420 | Doom's menu from `M_*` graphics |
| `doomintermission.pas` | 500 | intermission screen |
| `doomwiscript.pas` | 300 | intermission scripts (episode maps: animations, splats, pointer) |
| `doomrandommap.pas` | 1280 | random maps: a PWAD of eight generated levels from a seed (`random:/SEED`) |
| `doomdemo.pas` | 410 | demo files: recording and playing back what the world received |
| `doomfinale.pas` | 520 | finale text, end pictures, bunny scroller, cast call |
| `doommapinfo.pas` | 1000 | UMAPINFO and ZDoom (Z)MAPINFO: per-map names, music, sky, par, next maps, story texts, endings |
| `doomstates.pas` | 230 | vanilla's state table and mobjinfo rows (`doomstates_table.inc`, generated from info.c): what DeHackEd edits and the things' sequences come from |
| `doomdehacked.pas` | 560 | DeHackEd patches (`DEHACKED` lumps, `-deh` files): BEX strings, things, frames, code pointers, Misc, Ammo, par times, BEX sprite and sound renames |
| `doomautomap.pas` | 210 | automap drawn with 2D primitives |
| `doomfont.pas` | 130 | STCFN text |
| `doomactors.pas` | 248 | sprite billboards with animation |
| `doomwad.pas` | 225 | WAD directory and palette |
| `doomhud.pas` | 193 | status bar composition |
| `doomsound.pas` | 424 | DMX to WAV, positional sound with Doom's falloff and separation |
| `doomcaptions.pas` | 260 | closed captions for sounds |
| `gameinitialize.pas` | 47 | window, views, command line |

---

## 2. Coordinates and units

Doom maps are 2D (X right, Y up on the automap) with heights as a separate Z.
CGE is Y-up. The conversion, used everywhere through `DoomToCge` /
`CgeToDoom` in `DoomGeometry`:

```
CGE.X =  Doom.X
CGE.Y =  Doom.Z   (height)
CGE.Z = -Doom.Y
```

This is a proper rotation (determinant +1), so winding order and texture
orientation survive. One Doom map unit is one CGE unit; nothing is scaled. The
player is 56 units tall with the eye at 41, exactly Doom's numbers, so
`TCastleWalkNavigation.PreferredHeight = 41` and `ClimbHeight = 24` (Doom's
maximum step) carry over directly.

Angles: Doom angles are degrees counter-clockwise from east. The view converts
the camera direction with `atan2(-Dir.Z, Dir.X)` and back with
`DoomToCge(cos a, sin a, 0)`.

Time: the simulation runs at Doom's 35 tics per second (`TicRate`), driven from
the view's `Update` by accumulating `SecondsPassed`, so door speeds, monster
reaction times and animation durations use the original tic counts.

---

## 3. DoomWad: the archive

A WAD is a 12-byte header (`IWAD`/`PWAD`, lump count, directory offset),
lump data, and a directory of 16-byte entries (offset, size, 8-char name).
`TDoomWad` reads the whole file into a `TMemoryStream` (29 MB for Freedoom)
and keeps a `TWadLump` array. `LumpPointer` returns a pointer straight into
that memory, so decoding never copies.

The file is fetched with CGE's `Download('castle-data:/wads/freedoom1.wad')`.
`castle-data:` is the engine's URL scheme for the project's `data/` folder;
it works identically on desktop (a directory) and on the web (the build tool
packs `data/` into a zip the browser downloads before start).

Several files can be stacked (`AddFile`): the IWAD first, then PWADs, exactly
like Doom's `-file`. The merged directory keeps a file index per lump and
`FindLump` searches from the last file backwards, so a PWAD's `E1M1`,
`TEXTURE1`, sprites, flats, sounds or music replace the IWAD's. Sprite and
flat ranges (`S_START`/`SS_START`, `F_START`/`FF_START`) are scanned across
all files in `DoomGraphics`. Plain file paths from the command line are
turned into `file://` URLs with `FilenameToUriSafe`.

Also here: the 256-colour `PLAYPAL` palette (as `TVector4Byte`), the list of map
marker lumps (`E1M1`... or `MAP01`...), and a flag for Doom 2 style naming.

---

## 4. DoomGraphics: patches, textures, flats, sprites

Doom has three picture formats:

- **Patches** (sprites, HUD graphics, texture building blocks): column-based
  with transparent gaps ("posts"). `DrawPatchInto` decodes them into a CGE
  `TRGBAlphaImage`, converting rows because CGE images store the bottom row
  first (OpenGL convention) while Doom counts from the top.
- **Wall textures**: not stored as images at all. `TEXTURE1`/`TEXTURE2` list
  textures as compositions of patches (named through `PNAMES`) at offsets.
  `ComposeTexture` blits the patches into a fresh image.
- **Flats** (floors, ceilings): raw 64x64 palette indices.

Every decoded picture is a `TDoomImage`: the image, its size, the sprite
offsets (`LeftOffset`, `TopOffset`), whether it has transparent pixels, and a
URL like `doomgfx:/tex/STARTAN3.tga`. When something needs a texture node it
calls `TDoomImage.MakeTextureNode(Clamp)` which returns a *new*
`TImageTextureNode` pointing at that URL, plus a `TTexturePropertiesNode` with
`magNearest` magnification (crisp Doom texels), trilinear minification,
anisotropy, and repeat or clamp wrapping. New node per use is deliberate: CGE
does not allow one X3D node inside several `TCastleScene`s, but it does share
the GPU texture between nodes with the same URL through its texture cache.

The `doomgfx:` protocol's read handler writes the image as uncompressed 32-bit
TGA into a `TMemoryStream` (`WriteTga`). It was PNG at first; PNG encoding and
decoding in pure Pascal was so slow under WebAssembly that loading a level
triggered Chrome's "page unresponsive" dialog. TGA is a header and a memcpy.

Sprite lookup follows Doom's naming: `TROOA2A8` is sprite `TROO`, frame `A`,
rotation 2, and the same lump mirrored for rotation 8. `IndexSprites` builds a
dictionary from `prefix+frame+rotation` to lump and mirror flag; `Sprite()`
falls back to rotation 0 (all angles) when needed.

Animated flats and walls use Doom's fixed table (`NUKAGE1..3`, `BFALL1..4`...)
at 8 tics a frame, or a PWAD's Boom `ANIMATED` lump instead (`ParseAnimatedLump`:
ranges with their own speed, `TAnimGroup.Speed`).
Each `TAnimGroup` keeps the list of `TImageTextureNode`s that show one of its
frames; every 8 tics `AnimationTic` sets a new URL on each of them, which the
engine picks up from the cache.

---

## 5. DoomMap: map lumps and the BSP

`TDoomMap.Create(Wad, 'E1M1')` reads the lumps that follow the map marker:
`THINGS`, `LINEDEFS`, `SIDEDEFS`, `VERTEXES`, `SEGS`, `SSECTORS`, `NODES`,
`SECTORS`.

The BSP comes in several formats, all loaded into the same structures
(`Nodes`, `Segs`, `Subsectors`, extra `Vertices`), so nothing downstream
cares which one a map used (`TDoomMap.NodesFormat` tells):

| Format | Where | Notes |
|---|---|---|
| vanilla | `NODES` (28-byte), `SEGS`, `SSECTORS` | 16-bit indices, child bit 15 = subsector |
| `XNOD` / `ZNOD` | `NODES` | ZDoom extended: 32-bit indices, extra fixed-point vertices, child bit 31; `Z` = zlib-compressed |
| `XGLN` / `ZGLN` | `NODES` or `SSECTORS` | GL nodes: closed subsectors with minisegs (linedef `FFFF`), only v1 stored per seg |
| `XGL2` / `ZGL2` | same | as XGLN with 32-bit linedef numbers |
| `XGL3` / `ZGL3` | same | as XGL2 with 16.16 fixed-point partition lines |
| glBSP V1, V2, V3, V5 | `GL_VERT`, `GL_SEGS`, `GL_SSECT`, `GL_NODES` after a `GL_<map>` marker (in the WAD or a `.gwa` given with `-file`) | used when `NODES` and `SSECTORS` are empty (glBSP `-xn`); GL vertices (V1 16-bit, V2+ fixed) appended after `VERTEXES`, seg vertex flag bit 15 / 30 (V3) / 31 (V5), V3 headers `gNd3`, V5 32-bit subsectors and node children (`LoadGlNodes`) |

`LoadExtendedNodes` reads them with a bounds-checked cursor, decompresses
`Z*` variants with FPC's `zstream` (the same unit CGE's Tiled loader uses, so
it works in WebAssembly), maps seg vertex numbers (original `VERTEXES` first,
new vertices appended) and closes GL segs (`v2` = next seg's `v1` around the
subsector). Node children are normalized to a `NodeSubsector` flag
(`$40000000`) regardless of format. Minisegs have `Linedef = -1`;
`SideSector` returns -1 for them. Sidedef numbers are read unsigned with
`$FFFF` meaning "none", so maps with more than 32767 sidedefs work.
`tools/make_znodes.py` converts Freedoom's E1M1 into all six formats; each
must log the same "682 subsector polygons, total area 6712683" as vanilla.

### UDMF maps (`DoomUdmf`, `TDoomMap.LoadUdmf`)

A map marker followed by `TEXTMAP` is a UDMF map (the text format of
UZDoom / GZDoom maps; its lumps end at `ENDMAP`, so `DoomWad` takes a
`TEXTMAP` after a marker as a map too). `TUdmfMap` tokenizes the text
(comments, quoted strings with escapes, numbers incl. hex) into blocks
of key / value pairs without raising (the web build cannot catch an
exception; `Error` names the line), and `LoadUdmf` fills the same
arrays as the binary lumps: vertices (floats), sectors (`heightfloor`,
`texturefloor`, `lightlevel` 160 by default, `id` as the tag), sides,
lines (the boolean flags as `ML_*` bits) and things (`skill1`..`skill5`,
`ambush`, `single` as Doom's flags; `id` as `Tid`). The nodes come
from `ZNODES` (`LoadExtendedNodes`; one made for another `TEXTMAP`,
seen from its vertex count, is dropped) or `BuildNodes` runs
`DoomNodeBuilder` on the rounded vertices (split points appended,
the builder's root-first nodes reversed into Doom's root-last order).

Namespaces `hexen`, `zdoom`, `eternity` and `vavoom` use Hexen's line
actions: a number, five arguments and activation flags
(`playercross`, `playeruse`, `impact`, `monstercross`, `repeatspecial`...).
The world only knows Doom's and Boom's specials, so
`TranslateHexenLine` rewrites each line at load time: doors, locked
doors (ZDoom lock numbers to Boom's key bits), floors, ceilings,
crushers, lifts and stairs as Boom generalized types (trigger from the
flags, a used line with tag 0 as D1 / DR, speeds and delays in the
nearest of Boom's four buckets), exits, teleports, elevators, donuts,
stops and light changes as the Doom / Boom number for that trigger, and
what needs exact arguments as the world's own `UdmfSpecial*` types
(numbered from 100000, run by `ApplyUdmfSpecial` in
`doomworld_udmf.inc` from `TDoomLinedef.Args` and `Trigger`).
Everything downstream (dynamic sectors, scrollers, transfers, saves)
then works unchanged. `ResolveUdmfLinks` runs once the BSP exists:
a teleport to a thing id gives the destination's sector a fresh tag
(or uses its tag), `Teleport_Line` copies its tag to the destination
line, `TranslucentLine` sets the opacity of lines by id.
`TranslateZDoomSectorSpecial` maps ZDoom's sector types (65..81 =
Doom's 1..17, 1024 secret, 256..768 damage, 2048 friction, 4096
pushers) to Doom's with Boom's bits. Actions without a translation
(polyobjects, slopes, 3D floors, portals...) are counted and
logged.

### Line blocking flags

ZDoom's `blockplayers`, `blockeverything`, `blockprojectiles`,
`blockhitscan`, `blocksight` and `blockuse` (UDMF booleans; the Hexen
format's 0x4000 and 0x8000 are the first two) become `ML_BLOCKPLAYERS`
... `ML_BLOCKUSE` in `TDoomLinedef.Flags`, bits above Doom's 16 so a
binary Doom map's stray high bits never set them. The player's
collision walls (`TDoomGeometry`'s invisible walls and blocking middle
textures) take blocking, blockplayers and blockeverything; monsters'
`TryMove2D` blocking, blockmonsters and blockeverything;
`LineBlocksMissile` blockprojectiles; `TraceLineAttack` and
`AimLineAttack` blockhitscan; `CheckSight` blocksight; the use trace
blockuse (each also blockeverything).

### MBF21

`DoomMap.Mbf21Compat` is on when `ApplyDehacked` sees `-complevel 21`
(`Mbf21Forced`), a `COMPLVL` lump saying mbf21 or an MBF21 patch
(`Doom version = 2021`, or MBF21 thing fields). Binary Doom maps then
read line bits 0x1000 / 0x2000 as `ML_BLOCKLANDMONSTERS` (walking
monsters, `TryMove2D`) and `ML_BLOCKPLAYERS`. DeHackEd's thing fields
`Infighting group`, `Projectile group`, `Splash group`, `Melee range`
(fixed point), `Fast speed` and `MBF21 Bits` (names or a number,
`Mbf21*` constants in `DoomThings`) fill `TThingInfo`; the world uses
them in `InfightImmune` (no retaliation within a group or against
DMGIGNORED), `ProjectileImmune` (the species or the group; -1: none),
`RadiusDamage` (BOSS / NORADIUSDMG unless the explosion has
FORCERADIUSDMG, the shooter's splash group), the chase's melee range
and missile chance (RANGEHALF, SHORTMRANGE, HIGHERMPROB), Nightmare's
speed, LOGRAV falls and `BossDeath` (the MAP07 / E?M? boss bits). MBF21's code pointer names come after vanilla's in `TStateAction`
(`tools/make_states.py`'s `MBF21_ACTIONS`); a frame's `Args1`..`Args8`
go to `DoomStates.StateArgs` (with `StateArgsSet`, so `StateArg` gives a
pointer's default for a missing one), and `TFrameSeq.ActionStates`
keeps the state an entry's action comes from, so `TThingInfo.AttackState`
knows where the attack's arguments are. The world runs the three
monster attacks (`Mbf21Attack`: `A_MonsterProjectile` through
`SpawnMissileOf` with the thing number mapped to this port's missile
kinds, `A_MonsterBulletAttack`, `A_MonsterMeleeAttack`). Per-frame
pointers run when an actor enters a frame of a state sequence
(`TDoomActor.FrameEntered`, set by `PlayStates` and `AnimateTic`;
`TDoomWorld.Mbf21FrameAction` with `CurrentActionState`'s arguments):
`A_SpawnObject` (a map thing through `SpawnMonster`, or a missile kind
with the given velocity), `A_RadiusDamage`, `A_NoiseAlert`.

Jumps stay on the walked sequences: `JumpToState` walks the thing's
chain from the target state (stopping at its entry states, like
`DoomThings.ApplyStateTable`) and plays it in the AI state of the chain
that holds it (`DoomStates.ChainReaches`: the see chain walks, the
missile and melee chains attack, the pain chain hurts; the missile
state itself starts `MonsterAttack`), else in the current one; a
walking or idle chain that ends returns to `PlayMove` / the idle frames
(`TicActors`), and the frame a jump lands on runs its own pointer at
once (up to 16 in a tic). The conditions (`Mbf21FrameAction`) read the
target or tracer through `OtherPosition` (a nil `Target` / a set
`TracerSet` with a nil `Tracer` is the player). Each actor keeps its
own `Flags` (mobjinfo's MF_*) and `Flags2` (the MBF21 bits, read by the
world instead of `TThingInfo.Mbf21Bits`); `A_AddFlags` /
`A_RemoveFlags` change them and `TDoomActor.ApplyFlags` shows fuzz,
translucency and solidity. `A_HealChase` in the walk
(`HealChaseState`) makes `VileTryRaise` play the given heal state and
sound. Saves keep `flags` (when they differ from the thing's), `tracer`
and each sequence's `actionStates`. Missiles play their spawn state's
frames too (`EffectFlySeqs`, started by `StartFlyFrames` on their first
tic), so `A_Tracer` (the revenant's rocket, every fourth tic) and
MBF21's `A_SeekTracer` steer them; a monster missile's tracer is its
shooter's target. Projectiles take DeHackEd's MBF21 bits through
`MobjMbf21Bits` (RIP: through bodies). Monsters keep a target for 100
tics (`Threshold`) unless the Arch-vile or NOTHRESHOLD; the weapons'
MBF21 bits act through `WeaponHasBit` (only with MBF21 on) and
`AmmoAutoSwitch`. MBF's friends (`MobjFlagFriend` in an actor's
`Flags`) are handled at the top of `TicMonster` by `TicFriend`: an
enemy from `FindEnemyFor`, else following the player; their `Target`
is never nil while they fight (nil would mean the player). Hostile
monsters that see no player look for a friend (`LookForFriend`, the
same `FindEnemyFor`, only while `FHaveFriends`, counted once a tic in
`TicActors`). MBF's helper dogs (thing 888, the state table's MBF rows)
spawn at the other players' starts up to `HelperDogs` (`-dogs N`,
`SpawnHelperDog`). MBF's monster backing (`FMonsterBacking`, from the
`MonsterBacking` option, saved, toggled by the recorded demo command
`BACKING`) turns the chase step around when `BacksAway` says the target
is a melee attacker close by. MBF's smarter moves (`FSmartMoves`,
saved, toggled by `SMARTMOVES`) check each successful chase step:
off a lift the target shares (`SectorIsLift`) or newly under a moving
ceiling (`UnderDamage`) it is taken back (old position, height and
sector) and the next try turns; a helper dog's move may drop up to 128
(`FDropoffLimit`, read by `TryMove2D`) and `DogAtLedge` keeps it going
past the 128 where friends stop.

Weapons fire through the same walked sequences: `DoFireWeapon` starts
the weapon's attack frames (`FCurWeaponSeq`, a copy of
`FWeaponSeqs[W]`), `AdvanceWeaponFrames` runs each reached frame's
pointer (`RunWeaponFrame`, with its `ActionStates` entry for MBF21's
arguments) and `Mbf21WeaponAction` the ten MBF21 weapon pointers. A
weapon jump (`FWeaponJump`, set by `A_WeaponJump`, `A_CheckAmmo`,
`A_RefireTo`) makes `JumpWeapon` walk the chain from the state up to
the weapon's ready / raise / lower state and restart the attack's clock
on it (the flash keeps its own); a jump to one of those states ends the
attack. `A_GunFlashTo` replaces the flash playing (`FCurFlashSeq`).
`A_RefireTo` reads `Player.FireHeld` (set by every `DoFireWeapon`, so
also before a cycle's first shot, unlike `Refire`, the accuracy flag).
`AmmoCost` is DeHackEd's `Ammo per shot` when a patch gives one, else
vanilla's; a SILENT weapon (`Weapons[W].Mbf21Bits`) makes no noise.

### Hexen-format maps (`TDoomMap.LoadLumps`)

A binary map with a `BEHAVIOR` lump among its lumps is in Hexen's
format (ZDoom maps before UDMF): `LINEDEFS` are 16 bytes (vertices,
flags, an action byte, five argument bytes, sides), `THINGS` 20 (id,
x, y, height, angle, type, flags, action, five arguments); sectors,
sides and vertices are Doom's. `LoadLumps` reads them into the records
`LoadUdmf` fills for the `zdoom` namespace and passes each line through
`ApplyHexenLine` (shared with `LoadUdmf`: polyobject start lines, then
`TranslateHexenLine`). The flags' bits 10..12 (the SPAC) and 0x200 /
0x2000 become the `Ua*` activation (`HexenActivation`; a line without
an action and without those bits gets none), the low nine bits stay
Doom's; a line's id comes from the action that sets one
(`HexenLineId`: `Line_SetIdentification`, which then leaves no action,
`TranslucentLine`, `Teleport_Line`, the polyobject lines'
`Plane_Align`...); thing flags 256 / 512 / 1024 (single, coop,
deathmatch; none of them: all) become `MTF_NOTSINGLE`; sector types are
ZDoom's (`TranslateZDoomSectorSpecial`). After the nodes are read,
`Udmf` is set, so the UDMF passes (links, slopes, 3D floors,
polyobjects) and the world's Hexen-style handling apply unchanged
(`HexenFormat` tells the formats apart). A binary map whose `NODES`
and `SSECTORS` are empty (and no GL nodes) gets `BuildNodes`, as a
UDMF map without `ZNODES` does.

### Slopes (`TDoomMap.BuildSlopes`, `FloorAt` / `CeilingAt`)

A sector's floor or ceiling may be a plane (`TSectorSlope`): a
gradient (DX, DY) from an origin (OX, OY), added to `FloorHeight` /
`CeilingHeight`, which stays the height at the origin, so every mover
works unchanged and moves the whole plane. `BuildSlopes` runs after the
UDMF links: UDMF's plane equations are re-origined at a vertex of the
sector, `Plane_Align` lines (translated to the static `UdmfPlaneAlign`)
put the plane through the line at the neighbour's height and through
the sector's farthest vertex at its own, `Plane_Copy` lines and the
9510 / 9511 things copy another sector's plane (its gradient and
origin height), 9500 / 9501 put the plane through the lines with an
id and the thing (its height above the plane), 9502 / 9503 tilt it
through the thing towards its angle by arg0 degrees, and a triangular
sector with
`zfloor` / `zceiling` on its vertices gets the plane through its
corners. Everything that needs a height at a place asks
`FloorAt(Sec, X, Y)` / `CeilingAt`: `DoomGeometry` for each flat
corner and each wall end (walls carry four heights), and the world for
actors, spawns and teleports; `TDoomWorld.LineOpening` gives a line's
opening at the point (projected on the line) where a move, sight line,
aim, hitscan or missile crosses it. The player walks on the drawn
geometry (CGE's walk navigation), so ramps need no more code there.
Movers' targets (`LowestFloorSurrounding`...) still read the sectors'
heights, which on a slope are the origins'.

### Polyobjects (`TDoomMap.BuildPolyobjs`, `TDoomWorld.TicPolys`)

A polyobject is a set of one-sided lines drawn somewhere out of the
way, an anchor thing (9300) at its pivot and a start spot (9301-9303)
where it belongs, both naming it by their angle. At load
`BuildPolyobjs` keeps each vertex relative to the anchor and
`PlacePolyobj` writes the vertices at the polyobject's X, Y and Angle,
so every user of `Vertices` and `Linedefs` (the geometry's chunk of the
start spot's sector, made dynamic; the 2D queries, to which the line
grid adds the polyobjects' lines on every query) sees it where it is
now. The BSP and the subsectors stay as built (with the lines at their
drawn place), which is fine: nothing walks or draws there. The world's
`TPolyMove` list turns or slides a polyobject a step a tic through
`TryPlacePoly`, which puts the step back when the player or a solid
thing is in the way and thrusts that out along the touching wall's
outward side. `PolyAction` starts the same action, mirrored, on the
polyobject's mirror.

### 3D floors (`TDoomMap.Build3dFloors`, `Floors3D`)

A `Sector_Set3dFloor` line (DoomUdmf's static `UdmfSet3dFloor`, args
kept) puts a slab in every sector tagged `arg0 + arg4 * 256`: its
bottom is the line's front sector's (the control's) floor, its top the
control's ceiling. `Floors3D` lists them (target, control, line, solid
for types 0 and 1, alpha from `arg3`) and `SectorFloors3D[S]` indexes
them per target. `DoomGeometry.EmitFlats` adds the slab's top and
bottom faces to the target's flats in the target's light (translucent
when alpha < 1, collidable when solid), `Emit3dFloorSides` the sides
wherever a neighbour does not hold the same slab (the control line's
middle texture, clipped to the opening), and `AssignChunks` makes the
control sectors dependencies of those chunks. The player stands on
the slabs through the walk navigation's collision. The simulation asks
`FloorAtZ` / `CeilingAtZ` with the height whose side counts (an
actor's feet + 24, `SlabSideZ`: a slab whose middle is below is a
floor, above a ceiling; `LineOpening` takes that height for moves)
and `SlabHit` (a segment sampled every 8 units against the slabs of
the sectors it passes) for missiles, hitscans, autoaim and sight. A
slab's heights come from `SlabTop` / `SlabBottom` (the control's
planes, so sloped slabs work everywhere). Light: `LightAt` gives the
control's light up to the top of the lowest slab that casts it, which
the floor flat, the wall pieces under it (`EmitWall` splits the quad)
and things there use. Swimmable slabs are not solid; the world's
`UpdateWaterView` tints the view while the eye is in one (in the
control sector's `fadecolor`, else its `lightcolor`, else sea blue)
and sets `Swimming`, which the play view turns into gravity-free
movement. Things whose middle is in the water (`InWater`) fall by
`WaterFall`: an eighth of the gravity down to a sinking speed of 0.5
(corpses a third of it), a faster fall losing an eighth a tic; that
covers gravity missiles and falling corpses of floating monsters. A
slab of type bit 4 (`RenderInside`) is drawn from inside too: its top
and bottom once more facing the other way (`AddReversed`) and its
sides on the lines where the neighbour lacks it, facing in
(`Emit3dFloorSides`). A fall or a missile from above through a
swimmable slab's surface (`WaterSurfaceCrossed`) splashes with the
TERRAIN of the slab's top flat (`WaterSlabSplash` -> `SplashOf`; a
floor under such water does not splash). `NoiseAlert` skips a line
whose opening the solid slabs of its two sides fill from the bottom
up (`SlabsCloseLine`, at the line's middle).

### ACS scripts (`DoomAcs`, `doomworld_acs.inc`)

A UDMF map's `BEHAVIOR` lump (`TDoomMap.Behavior`) holds ACC's compiled
scripts. `TAcsModule` reads Hexen's `ACS\0` (a directory at the end:
scripts as number + type * 1000, strings), ZDoom's `ACSE` (32-bit
p-codes) and `ACSe` (byte p-codes, byte arguments) chunk formats, and
the chunks ACC hides before an `ACS\0` directory (an `ACSE` / `ACSe`
marker just before it). `TAcsVM` keeps the running scripts
(`TAcsInstance`: pc, a stack whose bottom holds the locals, call
frames, a state: running, delayed, waiting for a tag or a script,
suspended) and runs each a tic at a time from `TDoomWorld.RunTic`,
after the movers, like ZDoom's thinker: until it delays, waits, ends,
or runs 500000 instructions (stopped as a runaway). The p-code numbers
are generated from ACC's `pcode.h` (`doomacs_pcodes.inc`, by
`tools/make_acs_pcodes.py`); an unknown one stops its script with a
log line, the known ones the game has no use for drop their arguments
(logged once). Nothing raises: the web build cannot catch exceptions.

Libraries: the VM holds a list of modules (`TAcsLoaded`), the map's
BEHAVIOR first (an empty one when the map has none), then the
libraries its `LOAD` chunk names and those of the WADs' `LOADACS`
lumps (`LoadAcsNames`), read by lump name (`TAcsHost.LibraryData`).
Each module has its own map variables and arrays; `Link` maps
imported variables (`MIMP` / `AIMP` against `MEXP`) and functions
(address 0, by `FNAM` name) to the module that has them. An instance
runs in `Module` (switched by calls into a library's function and back
by its frame's `ReturnModule`). A string number's high 16 bits name
its module, as in ZDoom (`TAGSTRING`; `MSTR`, `ASTR`, `ATAG` tag
initial values); dynamic strings start at `AcsDynamicStringBase`.

The world is reached through `TAcsHost`: `TWorldAcsHost` forwards to
`TDoomWorld.Acs*`. A line action from a script (`LSPEC*`) is
translated like a UDMF line (`TranslateHexenLine`, walk-over and
repeatable) and applied with `ApplySpecial` on a borrowed line (the
one that started the script, else line 0) whose record is put back
afterwards; a teleport to a thing id tags the destination's sector for
the call. `ACS_Execute` and its kin are the world's `UdmfAcs*` line
types (`AcsLineAction`), and from scripts the VM runs them itself.
The same borrowing (`TDoomWorld.RunHexenSpecial`) runs a UDMF thing's
own special once when the monster dies or the item is picked up
(`RunThingSpecial`), where ACS_* actions are allowed too.
Random numbers come from `TDoomWorld.Random`, so demos replay. Map
variables and arrays live in the VM (with the user variables of
things by thing id, `userVars`), world and global ones in
`TAcsGlobals` (cleared by a new game, with the CVars scripts set);
both are in saves (`acs`, `acsGlobals`), and a save restores the running scripts instead of
starting the open ones. `TAcsModule.ConstCalls` walks the reachable
code for line actions with constant arguments (and texture changes),
so `ComputeDynamicSectors` gives their sectors their own chunks.

Two things are derived that Doom's renderer never needed:

**Subsector polygons.** Doom draws floors as screen-space spans, so a subsector
is just a list of segs. For a 3D mesh we need the actual convex polygon. The
classic trick (also used by GL ports) is in `BuildSubsectorPolygons`: start
from the map's bounding rectangle, walk the BSP from the root to each
subsector, and at every node clip the polygon by the node's partition line
(keeping the right side for child 0, the left for child 1, matching
`R_PointOnSide`); at the leaf clip by each seg's line. The result is the
subsector's convex polygon, counter-clockwise in Doom coordinates. Floors are
fanned from it directly; ceilings use the reversed order.

**Per-sector lists** of linedefs and subsectors, plus the neighbour searches
from `p_spec.c` (`LowestFloorSurrounding`, `NextHighestFloor`,
`LowestCeilingSurrounding`...) that door, lift and floor specials need.

`SubsectorAt`/`SectorAt` walk the BSP (`R_PointInSubsector`) and are used for
the player's sector, monster positions and teleport destinations.

### Random maps (`DoomRandomMap`)

`TDoomWad.AddFile('random:/SEED')` does not download anything: it calls
`BuildRandomWad`, which returns the bytes of an ordinary PWAD (eight maps
in vanilla format and a UMAPINFO), and the WAD reads its directory like
any file's. Everything else (map loading, saves naming the WADs, the
remembered WAD list, `-file`) therefore works unchanged, and
`--random-wad FILE` just writes those bytes out.

The generator avoids needing a node builder by making the BSP first. A
map is a rectangle on a 32-unit grid; `TMapGen.Split` cuts it
recursively with axis-aligned lines (guillotine cuts) until the pieces
are room sized. Each cut becomes a node (a vertical cut at x = c is the
partition (c, y0) + (0, h), so its right child, Doom's child 0, is the
east part; a horizontal one runs east and has the south part on the
right), each final piece is one rectangular sector and one subsector,
and nodes are written children first, so the root is last. Rooms that
share part of a wall (`FindLinks`) are joined by a random spanning tree
of openings from the start room, plus some loops; an opening is a
two-sided line in the middle of the shared interval, and every other
piece of wall is two one-sided lines back to back (one per room), so
each room's segs run clockwise around exactly its rectangle and
`BuildSubsectorPolygons` clips the root's box down to it. `TestRandomMaps`
checks that the polygons cover the whole map. Vertices are shared
between all lines through them; REJECT is all zeros and BLOCKMAP is
built from the lines' boxes (128-unit blocks), so other ports play the
PWAD too.

Rooms are sectors and the BSP leaves are kept apart (`TLeaf`: a
rectangle of one sector, with its parent node), because doors are
carved out of rooms after the split: `CarveDoor` cuts a 16-unit slab off
one room's leaf along the shared wall and cuts that slab at the
opening's ends (`CarveLeaf` puts a new node in the leaf's place), and
the middle piece becomes a closed door sector (ceiling at its floor).
Every leaf stays a convex rectangle, so the tree is still a valid BSP;
the slab's other pieces stay part of the room, joined to it by
invisible two-sided lines. Lines are then made per pair of touching
leaves: invisible inside one sector, two-sided where an opening record
(`TOpening`: room to room, or room to door with the door special,
facing the room so it can be used) says so, back-to-back walls
elsewhere (the door's jambs). The locked door goes on the first opening
back from the exit that no loop gets around (`ReachesExit`), with its
key in the deepest room still reachable without it.

Stairs, windows and secret closets reuse the same carving (`CarveSlab`:
a slab of a room's leaf along a wall, cut at the interval's ends). A
tree link with a height change of 48 to 96 gets stairs: the slab is
24 units per step deep and cut into one sector per step, at most 20
units apart, carved into the room that is not the start (one flight per
room, so two slabs never meet). A window is a 16-unit sector in a
closed wall with its floor 40 above both rooms. A secret closet is an
80-unit slab in a plain wall split into a 64-unit closet (sector
special 9, a prize in it) and a door whose face is the wall's own
texture, its room-side line flagged secret (32). Thing spots skip any
leaf of another sector inside their room (`SpotClear`). The random stream is a xorshift32 seeded from the seed and the
map number, independent of `System.Random`.

### The map editor's data (`DoomEditMap`, `DoomNodeBuilder`)

`TDoomEditMap` holds a map as the WAD's own records in plain arrays
(`Vertices`, `Lines`, `Sides`, `Sectors`, `Things`, whole units), read
by `LoadFromWad` straight from the map's lumps (the node builder's split
vertices dropped), from a Hexen-format map (`HexenMapToUdmf` writes
its binary lumps as a `zdoom` TEXTMAP, read like one and saved as
UDMF; `FromHexen`) or from a UDMF map's
TEXTMAP (`LoadUdmf`: the fields the records have, Doom's flag bits from
UDMF's booleans, a Hexen namespace's arg0 as the line's Tag; every
other assignment kept as text in the record's `Udmf`, so `WriteLumps`
writes the map back as TEXTMAP + BEHAVIOR + ENDMAP), and changed by the
editor's operations, each of which first pushes a copy of all five
arrays on the undo stack (`Snapshot`; dynamic arrays of records copy
cheaply). Its queries are Doom Builder's: `SectorAt` casts a ray to the
east and takes the side of the nearest line it crosses (no BSP needed
while editing), `NearestVertex` / `NearestLine` / `NearestThing` pick.
`DrawSector` takes a polygon, turns it clockwise (so each new line's
front, its right side, faces in), refuses crossings, vertices inside and
self-intersections, finds the sector around it from a point just inside
its first new edge and makes two-sided walls there (one-sided ones in
the void); an edge on an existing one-sided line (both ends on its
vertices) makes that line two-sided instead, joining the room to the
map. `MakeDoor` flips the sector's two-sided lines so the door is at
their back (DR doors open the back sector), gives them special 1 and
DOOR3 above, and closes the ceiling.

`WriteLumps` / `SaveToWad` write the map as a PWAD (THINGS ... BLOCKMAP,
an empty REJECT) through `DoomWadWriter` (shared with the random maps)
after `TNodeBuilder` built its BSP: the usual recursive idbsp-style
build over segs (one per line side), each node partitioned along one of
at most 160 candidate segs by the fewest splits and the best balance,
until every set is convex and of one sector; split points are rounded to
whole units (the 16-bit format) and new vertices appended to VERTEXES;
nodes are numbered parent first and written reversed, so the root is
last. The unit test round-trips E1M1 and MAP01 through it (the same
lines, the polygons' area within 0.2%, the same sector at 3000 points
inside the map), and the exported E1M1 plays in dsda-doom.

`edit:/MAP` is a WAD URL like `random:/SEED`: `TDoomWad.AddFile` takes
the bytes `RegisterEditedWad` kept in memory, `RemoveLastFile` takes the
file off the stack again. The play-test stacks it on the game's WADs;
the menu and the editor remove it when they start.

---

## 6. DoomGeometry: from sectors to X3D scenes

### Chunks

A `TMapChunk` owns two `TCastleScene`s, one with `Collides = true` for solid
geometry and one with `Collides = false` for things you can walk through
(masked middle textures such as grates), both with `PreciseCollisions = true`
so the walk navigation and ray casts hit actual triangles.

The level is split into one **static chunk** plus one chunk per **dynamic
sector**. `DoomWorld.ComputeDynamicSectors` marks a sector dynamic when any
linedef special can move it or change its light: tagged sectors of every
special, back sectors of manual doors, sectors reached by stair builders,
donut neighbours, and sectors with light effects. A wall between a static and a
dynamic sector lives in the dynamic sector's chunk. `FSectorDependents` records
which chunks must be rebuilt when a sector changes; `SectorChanged` marks
them, `FlushDirty` regenerates them once per frame.

### Batches and nodes

Inside a chunk, triangles are grouped into `TGeomBatch`es: one per atlas
page (`UseTextureAtlas`, the default) plus one per texture that stays out of
the atlas (switches, whose texture is swapped in place; scrolling walls,
with their texture transform; animated textures, whose URL changes), or
one per texture with `--no-atlas`. Each batch becomes one `TShapeNode` with:

- `TIndexedTriangleSetNode` geometry, `Solid = true` (back-face culling),
- `TCoordinateNode`, `TTextureCoordinateNode` (in texture repeats, as if
  each wall had its own texture), the `doom_light` and `doom_tile` vertex
  attributes (`TFloatVertexAttributeNode`: the light, and the texture's
  rectangle in the atlas page, (0, 0, 1, 1) with an own texture),
- `TAppearanceNode` with `TUnlitMaterialNode` (Doom has no lighting model)
  and `AlphaMode = amMask` when the texture has transparent pixels (alpha
  test, no sorting problems),
- Boom's translucent middle textures (260): `TDoomMap.BuildTranslucency`
  gives each line its opacity (`LineAlpha`): the 260 line alone, or every
  line with its tag; the default map is the WAD's `TRANMAP` or Boom's 66%,
  and a 260 line whose middle texture names a 64 KB lump uses that map
  (and draws no middle texture). A map's opacity is estimated from how it
  mixes the palette (`TranslucencyMapAlpha`: the median foreground weight
  of sampled pairs). Such middle textures get their own batch outside the
  atlas, an `UnlitMaterial` with `Transparency` 1 - opacity and
  `AlphaMode` blend (the masked holes stay holes); one-sided walls stay
  opaque.
- a `TTextureTransformNode` for scrolling walls and flats: `TDoomMap.BuildScrollers`
  (Boom's `P_SpawnScrollers`) gives each sidedef, floor and ceiling its speed a
  tic from vanilla 48, Boom 85 and 250-255 (254 projects the control line's
  vector on each tagged wall, 255 uses the side's own offsets), the batch key
  carries the texture translation a tic (`ScrollPerTic`, so each speed is its
  own shape) and `UpdateScroll` sets the translation's fraction from the tics
  since the level start. Boom's carrying floors (252, 253) live in
  `TDoomMap.Carry`: `TDoomWorld.TicCarry` adds it each tic to the momentum of
  the player and of monsters and barrels standing on the floor (the knockback
  momentum, so Doom's friction gives twice the floor's speed, like Boom).
  Boom's displacement (245-249) and accelerative (214-218) scrollers are
  250-254 whose amount each tic is the line's rate times the change of the
  control sector's (the line's front sector) floor + ceiling height;
  accelerative ones add it to a speed they keep (`T_Scroll`). They are
  `TDoomMap.DynScrollers` (a surface with one also keeps its constant
  speed there, as a scroller without control), run by
  `TDoomWorld.TicScrollers` into the map's `SideOffset` / `FloorOffset` /
  `CeilingOffset` and this tic's `CarryNow`; the surfaces they move
  (`SideDynamic`...) get a batch of their own keyed by the sidedef or
  sector (`DynIndex`), whose translation `UpdateScroll` takes from those
  offsets. Their speeds, last heights and offsets are saved
  (`scrollers`).
- Boom's deep water (242, `R_FakeFlat`): `TDoomMap.HeightSec` gives each
  tagged sector its control sector (the 242 line's front sector) and
  `WaterColormaps` the colormaps the line's front side names (lower:
  under water, middle, upper: above the control's ceiling; a name counts
  as a colormap between `C_START` / `C_END` or at exactly a colormap's
  size). Such sectors are dynamic (own chunks, which also depend on the
  control sector). `TMapChunk.Generate` emits their flats and the lines
  touching them twice: with the real heights into an invisible
  collision-only batch (`SceneCollision`; the navigation walks on the real
  floor), and with the heights they are drawn at into non-colliding
  (passable) batches, `TDoomGeometry.ApplyFakeSectors` temporarily
  rewriting those sectors' heights, flats and light for the current
  `WaterView` and `RestoreSectors` putting them back. Normally the sector
  is drawn at the control's floor and ceiling; with the eye below the
  control's floor (`wvUnder`, `TDoomWorld.UpdateWaterView`, from the
  sector the player is in) its real floor in the control's floor flat and
  a ceiling just under the water surface in the control's ceiling flat
  and light; above the control's ceiling the opposite. A change of view
  regenerates those sectors. The colormap of the viewer's region
  replaces COLORMAP like Boom's fullcolormap: `TDoomGraphics` stacks
  COLORMAP and the WADs' other colormaps (`FindExtraColormaps`: between
  `C_START` / `C_END`, or colormap-sized) in the colormap lookup image,
  64 rows each, the shaders add `doom_colormap_base` (the block,
  `TDoomLighting.ColormapBlock`, set by the play view from the world's
  `ColormapName` through `TDoomGraphics.ColormapBlock`) to their row
  (invulnerability keeps COLORMAP's row 32), and the weapon sprite is
  lit through the same block (`ColormapCopy`). Without palette mapping
  (`PALMAP`) the colormap is a screen tint instead
  (`TDoomWad.ColormapTint`: row 0 fitted as a blend towards one colour;
  the play design's `ColormapTint` rectangle, over the 3D view and the
  weapon, under the HUD), as for 3D-floor water. Things need nothing:
  the drawn surfaces hide what is below or above them.

The atlas (`TDoomGraphics.BuildAtlas`, called by `TDoomGeometry.Create`
with every texture and flat the map's sidedefs and sectors name): pages
2048 wide, shelves of decreasing image height, each image in a block
whose origin and size are multiples of 8 texels, the image 4 texels in
and the rest of the block its wrapped continuation (so filtering at a
tile's edge sees the wrapped neighbour, and the page's mipmaps up to
level 3 never average two tiles), trimmed to a power-of-two height, a new
page when one is full (Freedoom's largest map needs about 3 M texels, one
page); served as `doomgfx:/atlas/<map>_<n>.tga`. The page's
`TImageTextureNode` clamps, magnifies with nearest (Doom's unfiltered
look up close) and carries `TDoomLighting.AtlasTextureEffect`, a
`PLUG_texture_color` that samples at `tile.xy + fract(uv) * tile.zw` (a
texture-level effect: group effects are plugged before CGE adds the
texture code). When CGE upgrades the shaders to GLSL 1.40 / 3.00 es
(OpenGL 3.1+, OpenGL ES 3, WebGL 2: `AtlasMipmapsAvailable`) the page
has mipmaps with trilinear minification and the effect samples with
`textureGrad`, the gradients taken from the unwrapped coordinate
(`uv * tile.zw`) so `fract`'s jump does not select the smallest mipmap
along every seam, clamped to level 3; otherwise (and with
`--no-atlas-mipmaps`) there are no mipmaps and plain `texture2D`
samples, linear when minified. E1M1 at the door: 21 map draw
calls instead of 151, geometry built in 63 ms instead of 96-244.

`Generate` fills the batch lists and either builds nodes and calls
`Scene.Load(Root, true)` (first time, or when vertex counts changed) or just
calls `CoordinateNode.SetPoint`, `TextureCoordinateNode.SetPoint`,
`ColorNode.SetColor` on the existing nodes. That in-place path is what a door
uses every tic while moving: a few hundred vertices, no scene reload.

### Walls

For each side of each linedef `EmitLineSide` emits up to three quads following
`r_segs.c`:

- one-sided: the middle texture from floor to ceiling,
- two-sided: a lower part (our floor to the neighbour's higher floor), an upper
  part (neighbour's lower ceiling to our ceiling, skipped when both ceilings
  are sky), and the masked middle texture clipped to one texture height.

Texture pegging follows the original rules. With `TexTopZ` the world height of
texture row 0, v coordinates are `1 - (TexTopZ - z) / TextureHeight`:

| part | default | with the unpegged flag |
|---|---|---|
| one-sided middle | top at ceiling | bottom at floor (`ML_DONTPEGBOTTOM`) |
| upper | bottom at the neighbour's ceiling | top at our ceiling (`ML_DONTPEGTOP`) |
| lower | top at the neighbour's floor | top at our ceiling (`ML_DONTPEGBOTTOM`) |
| masked middle | top at the lower ceiling | bottom at the higher floor |

plus the sidedef's x/y offsets. Horizontal u runs from the side's start vertex
(v1 for the front side, v2 for the back side, as Doom does).

Dynamic chunks always emit upper and lower parts even when their height is
zero, so the vertex count never changes while a door moves.

Light: every vertex carries a `doom_light` vertex attribute (an X3D
`FloatVertexAttribute`, two floats): the sector's light level and a kind,
`DoomLightWall` plus Doom's "fake contrast" (-1 for east-west walls, +1 for
north-south ones), `DoomLightPlane` for floors and ceilings, or
`DoomLightFullBright` (the sky). The colour comes from `DoomLighting`, see
"Light diminishing" below.

### Sky, collisions, switches

The sky is a textured cylinder scene that follows the camera (updated every
frame in `Update`). Doom maps 1024 sky columns around a full turn, so the
256-wide texture repeats 4 times. Vertically texture row R sits at the slope
(100 - R) / 160 from the eye (Doom's `skytexturemid` 100 and 160-pixel focal
length), the texture repeats downwards (Doom wraps it below the horizon) and
row 0 is stretched upwards. It is full bright (only the invulnerability
colormap changes it). Sky ceilings and sky floors are simply not drawn; sky
floors get collision triangles in the invisible collision scene.

### Light diminishing (`DoomLighting`)

(The smooth light mode, `TDoomLighting.Smooth` / `doom_smooth`, keeps
these curves but skips their integer steps: the light in fractions of
16, the distances unrounded, and the texel between two colormap rows.
UDMF light things are `TDoomMap.MapLights`, fixed lights the view
considers with the lamps.)

(GLDEFS: `DoomGldefs` reads the WADs' light definitions into
`GlLights` / `GlBindings` / `GlBrightmaps`; `TViewPlay.UpdateDynamicLights`
takes a thing's bound light (by sprite and frame) before the built-in
`LampDynamicLight` / `SpriteDynamicLight` tables, with pulse and
flicker radii from `GldefsRadius` by the world's tic. Its brightmaps
are coded into the texels' alpha by `TDoomGraphics.ApplyBrightmap`;
a surface drawing such an image has `BrightmapLightFlag` added to its
light, which tells the shader to read the alpha as brightness.)

(UDMF maps add two per-vertex attributes to the map geometry:
`doom_color`, the sector's `lightcolor` that multiplies the
colormapped texel of lit surfaces, and `doom_fade`, its `fadecolor`
and a fog density from the sector light, mixed in by the eye distance.
Sprites get them as uniforms of their group's effect: the world gives
each actor its sector's look (`LightActor`, `TSpriteBatch.LookFor`)
and the groups are keyed by light, kind and look. Binary maps get white and no
fog, so their pixels do not change. `TMapChunk.SetLook` sets them per
surface; the UVs take UDMF's per-part offsets and scales and the flats'
`FlatTexCoord` rotation, panning and scale.)

Doom lights a pixel by choosing one of 32 colormaps from `COLORMAP`
(r_main.c): the sector light gives `lightnum = light / 16` (+1 / -1 fake
contrast on walls, + the gun flash's `extralight`), the start colormap is
`(15 - lightnum) * 4`, and the nearer the pixel the brighter the colormap:

- walls and sprites by their projected scale: index `min(2560 / depth, 47)`
  (2560 = 160, the projection of a 320-pixel view, << 4), colormap
  `start - index / 2`;
- floors and ceilings by distance: index `min(depth / 16, 127)`, colormap
  `start - (160 / (index + 1)) / 2`;
- full-bright frames and the sky: colormap 0.

`DoomLighting` does this per pixel as a CGE shader effect (`TEffectNode` with
a vertex and a fragment `TEffectPartNode`). The vertex part writes the eye
depth (`-vertex_eye.z`, in Doom units since the world is not scaled; the
camera's 90 degree horizontal field of view is Doom's) and the light into a
varying; `PLUG_fragment_modify` computes the colormap with Doom's integer
steps and then looks the colour up in the real `COLORMAP`: the lit pixel is
rounded to 6 bits per channel and finds its `PLAYPAL` index in a 512x512
lookup image (`doom_index_lut`; cell (r + 64 (b mod 8), g + 64 (b div 8)),
exact palette colours first, the nearest palette colour elsewhere), and that
index and the colormap pick the colour from a 256x34 image of the
`COLORMAP` rows through `PLAYPAL` (`doom_colormap_lut`). `TDoomGraphics`
builds both from the WAD (`MakeLuts`) and serves them as
`doomgfx:/lut/index<n>.tga` / `colormap<n>.tga`; each effect gets fresh
nearest-filtered texture nodes with those URLs. `PaletteMapped := false`
(demo command `PALMAP`) goes back to multiplying the colour by
`(32 - colormap) / 32`, the old approximation. Map geometry gets a `GeometryEffect` in each scene root and reads
the `doom_light` attribute; each `TSpriteBatch` scene has one `SpriteEffect`
whose `doom_sprite` uniform holds the scene's light group and kind (normal,
full bright, or fuzz, which leaves the spectre's black alone), and
`TSpriteGroup.ShapeFor` sets it on each shape's `Appearance.effects`
(a group effect in the root would do as well now that the quads are merged
by the game itself).

Uniforms shared by all effects (`doom_extra_light`, `doom_fixed_colormap`,
`doom_diminish`) live on every effect node; `DoomLightingInstance` keeps a
list of them (removed again through `AddDestructionNotification`) and sends
a changed value to all. `TViewPlay.Update` sets `ExtraLight` from
`Player.ExtraLight` (A_Light1 / A_Light2 of the flash frames) and
`FixedColormap` from `TDoomWorld.FixedColormap` (R_SetupFrame: the inverted
greys of invulnerability, `COLORMAP` row 32, colormap 1 for the light amplification visor, both
blinking in the last 4 seconds). `F` switches diminishing off (each sector
then gets colormap `start / 2`). The player's weapon is a 2D image control,
lit with `WeaponColormap` (`spritelights[MAXLIGHTSCALE - 1]` of the player's
sector), or the fixed colormap: `TDoomGraphics.ColormapCopy` maps the patch
through that `COLORMAP` row on the CPU (a new copy only when the frame or the
level changes); the flash image uses row 0 (full bright) or the fixed one.
Without the palette mapping (`PALMAP`) the image's colour is multiplied
instead.

Two-sided lines flagged impassable (fences, ledges) get invisible quads in a
dedicated collision scene (`Visible = false`, `Pickable = false`,
`Collides = true`).

Switch textures get a private batch per line, so `FlipSwitch` can change
just that wall's node URL (log `Switch: line N: A -> B`).
`TDoomGraphics.SwitchPartner` names the other texture: vanilla's
`SW1xxx` / `SW2xxx` pairs, or the pairs of a Boom `SWITCHES` lump
(`ParseSwitchesLump`, up to the game's episode number: 2 for Doom 1,
3 for Doom 2), which then replaces the rule.

---

## 7. DoomThings and DoomActors: sprites as billboards

`DoomThings` is Doom's `info.c` reduced to what the port needs: for each
`THINGS` type number, the sprite prefix, radius, height, whether it blocks,
hangs from the ceiling or floats, idle/move/attack/pain/death frame letters,
health, speed, pain chance, attack kind, damage dice, pickup kind and sounds.
`PickupMessage` has the original messages.

A `TDoomActor` is a `TCastleTransform`; its quad is not drawn by a scene
of its own but by a `TSpriteBatch`: one `TCastleScene` per light group
(sector light div 16, what the shader rounds to) and kind (normal, full
bright, fuzz), and in it one `TSpriteShape` per sprite texture holding the
quads of every thing showing that texture (four vertices and six indices a
quad; the `TTexturePropertiesNode` has `GuiTexture`: no power-of-two resize
and no mipmaps, nearest filtering, since resizing hundreds of odd-sized
sprites on the CPU made the web build crawl). So a draw call is a texture in
a light: E1M1 at the door draws 35 sprite draw calls in 9 scenes instead of
104 scenes of one quad each. The shapes persist: `UpdateMembership` moves a
thing's quad between shapes when its frame, light group or visibility
changes (the last quad of a shape takes the freed slot), only a texture new
to a light group adds a shape to the scene (`ShapeFor`, a `ChangedAll`;
it calls `BeforeNodesFree` first because CGE's `ChangedAll` leaves its
`TransformationDirty` list pointing at the freed shape tree, which crashed
the next frame), and `TSpriteBatch.Flush` sends the frame's coordinate and
index changes once per world update. The actor's own child `TCastleScene`
holds an invisible copy of the quad for collisions and picking
(`FScene.Visible := false`, a `TCastleBillboard` turns it); the drawn quad
is written in world space each tic (`WriteCorners`, skipped when nothing
moved) along `TSpriteBatch.Right`, the horizontal axis for the view angle
the world sets each tic, like Doom's screen-aligned sprites. CGE's dynamic
batching was tried first and dropped: it merges 8 textures a pass, and its
pool shapes switching appearances every frame relinked the per-scene
sprite shaders continuously (the program cache frees a program at its last
reference), 40 ms a frame in the browser. The quad's size and position
come from the patch's width, height and offsets (Doom's origin is at the
feet). `UpdateRotation` picks one of the 8 rotation sprites with Doom's
formula `(angle_to_thing - thing_angle + 202.5°) / 45°`, and `ApplySprite`
sets the quad's coordinates (mirrored if needed) and the texture node's URL.
Spectres (`Fuzz`, Doom's `MF_SHADOW`) get `AlphaMode = amBlend` and the
fuzz kind in `doom_sprite`: the `DoomLighting` shader replaces each opaque
texel with black whose opacity follows `R_DrawFuzzColumn`'s `fuzzoffset`
table (`FuzzOffsets`, 50 entries; 0.7 where Doom would copy the pixel from
below, 0.3 from above), indexed by the screen pixel in Doom's 320x200 grain
(`doom_fuzz_scale` = view height / 200) and a start (`doom_fuzz_phase`) that
changes every tic, like Doom's never-reset `fuzzpos`. Doom itself darkens
the shifted background with colormap 6; a shader cannot read the pixels
behind, so the shift shows up as dark and light specks. The view draws the
player's weapon (and flash) the same way during partial invisibility:
`FuzzCopy` makes a black copy of the image with the same pattern, column by
column from the top, every tic (normal again in the blinking last seconds).

Gamma correction (Doom's `usegamma`, `F11` / the `gamma` action, Options ->
Brightness, `Settings.Gamma` 0..4): the same fragment code ends with
`pow(color, doom_gamma)`, the exponent `TDoomLighting.GammaExponent` =
1 / (1 + 0.3 level) (1, 0.77, 0.63, 0.53, 0.45), so dark colours brighten
most like Doom's gamma tables. Every lit shape uses that effect, so one
uniform covers walls, flats, sprites and the sky; the 2D weapon is scaled
by the curve's gain at mid grey, and the status bar and menus stay as
drawn.

Dynamic lights (`Settings.DynamicLights`, Options -> Video or the title
screen's Options panel): the same fragment code has eight point lights,
the uniform arrays `doom_dlights[8]` (world position in CGE coordinates,
radius) and `doom_dlight_colors[8]`, with `doom_dlight_count` (the loop
stops there, so no lights cost one comparison) and `doom_view` (the
camera's world to eye matrix, `Camera.WorldInverseTransform`); the vertex
plugs pass the eye-space position (`doom_eye`). Each light adds a
smoothstep falloff to its radius; the sum lowers the colormap level by
up to 24 rows (brighter in Doom's own steps) and adds texel * colour.
`TViewPlay.UpdateDynamicLights` picks, every frame, the eight nearest
of: missiles, bright effects and dying actors with a sprite in
`SpriteDynamicLight`'s table (MISL, BAL1, PLSS, BFS1, BEXP...; an
explosion shrinks and dims with `TDoomActor.SequenceProgress`), monsters
in a full-bright attack frame (`TDoomActor.FrameBright`), the player's
gun flash, and decorations in `LampDynamicLight`'s table (COLU, TLMP,
CAND, CBRA, the torches, FCAN...; they rank 400 units further away, so
shots and flashes take the slots first). `TDoomLighting.SetDynamicLights`
sends the arrays only when a light changed and the view matrix only
while there are lights: one field per shader a frame instead of every
light. The log says `Lights: 8 dynamic lights: 6 lamps, 2 shots,
explosions and flashes` whenever those counts change.

Animation is a frame sequence (`PlaySequence('ABCD', tics, loop)`) advanced by
`AnimateTic`; `SequenceDone` tells the world when a one-shot sequence (pain,
death, explosion, bullet puff) finished.

`Collides` is set for solid things so the walk navigation bumps into barrels
and monsters; `Pickable` only for monsters and barrels so bullets pass through
decorations. Brightness comes from the sector light through the material's
`EmissiveColor` (fullbright for explosions, projectiles, some powerups).

---

## 8. DoomWorld: the game simulation

`TDoomWorld` owns the map, geometry, actors and movers, and runs `RunTic` 35
times per second. The view calls `Update` every frame with the player's feet
position (camera minus 41) and facing.

**Sector movers** (`TSectorMover`) move a sector's floor or ceiling toward a
target at a speed in units per tic, optionally wait and return, or cycle
forever (crushers, perpetual lifts). Every move calls `SetHeight`, which writes
the sector record and calls `Geometry.SectorChanged`. Doors coming down on the
player or a monster reverse like in Doom; crushers hurt instead. Each mover
has a `TCastleTransform` emitter in the sector's middle so door and lift sounds
are positional.

**Linedef specials** are handled in `ApplySpecial` by activation kind (use,
walk-over, shoot) with the vanilla special numbers: manual and locked doors
(1, 26-28, 31-34, 117, 118), switch and walk-over doors (2-4, 16, 29, 42, 46,
50, 61, 63, 75, 76, 86, 90, 99, 103, 105-116, 133-137), lifts (10, 21, 53, 54,
62, 87-89, 120-123), floors (5, 14, 15, 18-20, 22, 23, 30, 36-38, 45, 55-60,
64-71, 82-84, 91-98, 101, 102, 119, 128-132, 140), ceilings and crushers (6,
25, 40, 41, 43, 44, 49, 72-74, 77, 141), stairs (7, 8, 100, 127), lights (12,
13, 17, 35, 79-81, 104, 138, 139), teleporters (39, 97), exits (11, 51, 52,
124) and gun triggers (24, 46, 47). One-time specials are cleared after use;
switch textures flip, repeatable ones flip back after a second.

Boom's **generalized types** (specials 0x2F80-0x7FFF) are decoded by
`DoomGeneralized` (`DecodeGeneralized`: trigger W1/WR/S1/SR/G1/GR/D1/DR,
speed, monster flag, then per kind the target, direction, texture and
special change with its trigger or numeric model, crush, door kind and
delay, key, lift target and delay, stair step and texture rule, silent
crusher) and run by `ApplyGeneralized` (`doomworld_generalized.inc`, called
first by `ApplySpecial`) with the vanilla movers: `DoDoor` takes a speed
(the blazing sounds from 4x up), `DoLiftTo` any low and high heights and
wait, `DoFloor` returns its mover so the change can set `ChangeSpecial` /
`NewSpecial`, ceilings may set `NewCeilingTex`, `DoStairs` builds down and
ignores the texture when asked, and `TDoomMap` has the next-lower floor
and next ceiling searches. Non-manual types need a tag, D types act on the
sector behind the line and never flip a switch, locked doors check cards
and skulls (`GenKeyOk`, Boom's `PD_*` messages), and monsters trigger only
lines with the monster bit (W lines join `FMonsterCrossLines`, S and D
lines are bumped). Floors do not crush (no floor here checks what stands
on it). Each activation logs `Generalized: line N: <description>`.

Boom's numbered line types run from `BoomExtended` inside `ApplySpecial`
with the same helpers: floors (142-144, 147-149, 158-161, 176-180, 219-222),
texture and type changes (153, 154, 189, 190 from the line's front sector,
239-241 from a neighbour at the same height, `ChangeFloorTo`), donuts (146,
155, 191), perpetual lifts and stops (162, 163, 181, 182), ceilings and
crushers (145, 150-152, 164-168, 183-188, 199-206; the "lower" ones never
raise), close-wait-open doors (175, 196), lights (156, 157, 169-173,
192-194; strobing sets special 3 in the low bits, `StartStrobe`), teleports
(174, 195) and Boom's silent teleports (207-210: no fog, the view keeps
its angle to the line), gun exits (197, 198), elevators (227-238:
`DoElevator`, a `mkElevator` mover that moves the floor and keeps the
ceiling `Gap` above it, at 4 units a tic) and the instant plat toggles
(211, 212: `DoToggle`, a `mkToggle` mover left in stasis with the
original floor in `ReturnTarget`; each use puts the floor at the ceiling,
crushing once with 10 damage, or back), line-to-line teleports (243,
244, MBF's reversed 262 / 263 and monster-only 264-269: `LineTeleport`,
EV_SilentLineTeleport's mapping of the crossing point onto the other
line with the tag, height above the floor kept, view and momentum turned
by the lines' angle, plus 180 unless reversed) and monsters through the
silent teleports (207, 208, 268, 269: `TeleportActor` without fog).
Light transfers (213 floor, 261 ceiling) are `TDoomMap.FloorLightSector`
/ `CeilingLightSector`: the flats take that sector's light, depend on it
in the geometry's chunks and are dynamic when it is. The sky transfer
(271, 272 mirrored: the line's front upper texture) replaces the level's
one sky cylinder (`TDoomGeometry.Create`'s `SkyFlipped`) when it covers
more than half of the sky sectors. Every sky sector keeps its own sky in
`TDoomMap.SectorSky` / `SectorSkyFlipped`, and those whose sky is not
the cylinder's (`TDoomGeometry.SectorOwnSky`: a transfer covering fewer
sectors, or the map's sky under a transfer covering most) get their sky
ceiling drawn (`EmitFlats` into a `SkyBatch`, passable, never in the
deep water's collision pass) with `DoomLighting.SkyTextureEffect`: each
vertex's Doom position goes into the `doom_tile` attribute, and the
fragment samples the sky by the direction from the eye (the effect's
`doom_sky_eye`, sent every frame by `TMapChunk.UpdateScroll`) the way
`BuildSky` maps the cylinder (4 tiles a turn, row R at the slope
(Mid - R) / 160, row 0 stretched up, rows repeating down), so the two
meet without a seam and, unlike the open-topped cylinder, have no hole
straight up. A transfer line's front side offsets act like Boom's
r_plane.c: X is added to the view angle as a fixed-point number (X /
65536 of a turn, `SkyOffsetOf` in texture widths), Y gives the row at
the horizon, Mid = Y - 28 (100 for the plain sky; `SkyMidOf`, kept
within one texture height so equal looks compare equal): the cylinder
is turned and its rows moved, a per-sector sky gets `doom_sky_offset` /
`doom_sky_mid`, and different offsets make a sector's sky its own.
Upper walls between two sky sectors are skipped (the sky hack): the
cylinder's sky shows there, unless the higher sector has a sky of its
own, whose sky batch then gets the gap as a quad (`EmitLineSide`), the
way Doom's sky plane of that sector comes down to the lower ceiling.

MBF's translucent things: `BitsValue` knows MBF's bit names up to 31
(`TRANSLUCENT`) and numbers with bit 31 set; `TThingInfo.Translucent`
puts a thing's quads in sprite groups of their own (`GroupFor`'s
translucency, scene names ending `_Translucent`) whose shapes blend at
66% like Boom's TRANMAP (fuzz wins over translucency).

Sector specials give damaging floors (5, 7, 16, 4, 11), secrets (9) and light
effects (blink, strobe, glow, flicker) animated in `TicLights`. Boom's sector
types keep those in the low 5 bits (`and 31` everywhere a light or vanilla
type is read) and add damage in bits 5-6 (5, 10 or 20 every 32 tics, the
last through a radiation suit too, 5 times in 256) and a secret in bit 7
(`SectorSecretBit`), which `TicPlayer` clears on entry, keeping the rest.

Boom's friction and pushers come from `TDoomMap.BuildFrictionAndPushers`
(P_SpawnFriction, P_SpawnPushers): a 223 line gives its tagged sectors a
friction (0xD000 + 0x1EB8 * length / 0x80, up to 1) and a move factor
(Boom's movefactor / 2048), used where the sector type has the friction
bit (256, `FrictionAt`); 224 (wind), 225 (current) and 226 (a 5001 push
or 5002 pull thing in the tagged sector) are `Pushers`, active while the
sector has the push bit (512). The momentum they act on is the knockback
one: `TicPushers` adds wind (half on the floor), current (only on the
floor) and point pushes ((strength - distance / 2) / 256 a tic, within
twice the strength and in sight) to the player's `PlayerPushV` and the
`VelX` / `VelY` of monsters and barrels, and both decay by `FrictionAt`.
The player's own walk is CGE's: the view sets the navigation's
`MoveSpeed` to 290 times `PlayerMoveFactor` (ice: the move factor; mud:
Boom's top speed with MBF's up to 8x faster thrust once moving, at least
0.15) and reports the measured walk (`PlayerWalkVX` / `VY`, Doom units a
tic, without the push it applied); on ice `TicPlayerPush` turns
friction - 0.90625 of it into momentum each tic, so the top speed is
Boom's and the player slides on after the walk.

**Using** (E/Space) traces 64 units ahead and picks the closest crossing line,
continuing through passable lines without specials, with the "oof" sound on a
blocked wall, following `P_UseLines`. **Walk-over** triggers compare the
player's position between tics against special lines (segment intersection).

**Pickups** check the 2D box overlap used by Doom and apply Doom's amounts:
health and armour caps, ammo per weapon, backpack, keys, powerups, weapon
auto-switch.

**Monsters** have a `Target` (nil means the player). `TicMonster`,
`MonsterAttack`, `MonsterHitscan` and `SpawnMissile` all aim at
`TargetPosition`. `DamageActor` takes the attacker: damage from a monster
makes the victim turn on it (`P_DamageMobj`), damage from the player turns it
back on the player, environmental damage (crushers, barrels) retargets nobody.
Monster missiles carry their `Shooter` and hit any other monster except the
shooter's own species (passed through, as in `PIT_CheckThing`); zombie
hitscans hit the first monster standing in the line of fire; splash damage is
blamed on the rocket's shooter and ignored by cyberdemons and spider
masterminds. Dead targets drop the monster back to the player. When the last
monster of a boss type dies, `BossDeath` runs Doom's `A_BossDeath` table:
E1M8 barons / E4M8 spiders / MAP07 mancubi lower the tag 666 floors, MAP07
arachnotrons raise tag 667 by the shortest lower texture, E4M6 cyberdemons
blaze-open tag 666, Keen opens tag 666 doors, E2M8 and E3M8 end the level.

Three monsters have their own attack code, following `p_enemy.c`:

- **Lost soul** (`StartSkullCharge`, `TicCharge`): `A_SkullAttack` sends it
  at the target's middle at 20 units per tic (`Charging`, a 3 s safety
  limit). Each tic it checks the player and every solid monster in its path
  and slams the first one for 3d8 (`PIT_CheckThing` with `MF_SKULLFLY`); a
  wall stops it (`TryMove2D` fails); floors and ceilings bounce it
  (`P_ZMovement`); any damage taken stops the charge. It charges from range
  like a missile attacker, with half the distance in the range check.
- **Pain Elemental** (`PainShootSkull`): `A_PainAttack` spawns a lost soul
  `4 + 3 * (31 + 16) / 2` units ahead and starts its charge at once; nothing
  spawns when more than 20 souls are alive, and a soul whose spot is blocked
  dies immediately. `A_PainDie` releases three souls at +90, +180 and +270
  degrees. (Vanilla can spawn souls through walls; a sight check refuses it.)
- **Arch-vile** (`VileTryRaise`, `VileStartAttack`, `FollowVileFire`,
  `VileAttack`): while chasing, a corpse within reach (radii + speed) whose
  spot is free is raised: the vile plays its heal frames `[`, `\`, `]` with
  `DSSLOP`, and the corpse plays its death frames backwards (as `asPain`)
  and returns at full health. Cyberdemons, spiders, lost souls, viles, Keen
  and the boss brain cannot be raised. The attack (frames G to P, 9 tics
  each, only within 14x64 units) lights a `FIRE` effect that stays 24 units
  in front of the target; on frame O, if the vile still sees the target, the
  target takes 20 damage, the fire jumps between them and explodes for 70
  (`RadiusDamage` blamed on the vile), and the player is thrown about 50
  units up (`PlayerKnockUp`, applied by the view under the ceiling).
- **Icon of Sin** (`BrainAwake`, `TicBrainShooter`, `BrainSpit`,
  `TicSpawnCube`, `StartBrainDeath`, `TicBrainDeath`): the shooter (89) and
  the spawn spots (87) are `tkBossSpot` things, kept as hidden actors so the
  save code handles them like any other. The shooter wakes when it sees the
  player or on any shot (`NoiseAlert`; Doom's sound flood reaches it in
  practice), plays `DSBOSSIT`, waits 181 tics and then calls `A_BrainSpit`
  every 150 tics: on skills 1-2 only every other time, the next spot in
  THINGS order gets a `BOSF` cube (`ekSpawnShot`, speed 10, no clipping)
  whose `Target` is the spot and whose `ReactionTics` is the flight time.
  On arrival the cube becomes `FIRE` (`ekSpawnFire`, `DSTELEPT`) and a
  monster picked with `A_SpawnFly`'s table (imp 50/256, demon 40, spectre
  30, pain elemental 10, cacodemon 30, arch-vile 2, revenant 10,
  arachnotron 20, mancubus 30, hell knight 24, baron 10); `P_TeleportMove`
  on MAP30 telefrags whatever stands there, the player included. The brain
  (88) is a monster with speed 0, pain chance 255 (`BBRN` B for 36 tics,
  `DSBOSPN` at full volume) and no kill count; rockets reach it with splash
  damage through the opening in its wall. Its death (`A_BrainScream`)
  spawns a row of `MISL` explosions 320 units in front of it, more every
  other tic, `DSBOSDTH`, and 120 tics later requests the normal exit.

Monsters sleep until they notice the player. Every shot calls `NoiseAlert`
(`P_NoiseAlert` / `P_RecursiveSound`): starting at the player's sector, the
sound crosses every two-sided line whose opening is above zero (a closed
door stops it) and an `ML_SOUNDBLOCK` line only if it has not crossed one
yet; every sector reached is flagged in `FSectorSound` (Doom's
`soundtarget`) for the rest of the level, and the flags are saved. Doom
recurses; a work list with "revisit only with fewer blocks" gives the same
set without deep recursion. Idle monsters run `MonsterLook` (`A_Look`)
every 10 tics: a flagged sector wakes them at once, but an `MTF_AMBUSH`
monster also needs a line of sight; otherwise `P_LookForPlayers` applies:
the player must be within 90 degrees of the monster's facing (or within 64
units) and visible (`CheckSight`, `P_CheckSight`: the `REJECT` bit for
the two sectors, then every line crossed by the 2D segment: a one-sided or
closed line blocks, and a two-sided one narrows the vertical window seen
from the eye at 3/4 of the viewer's height, top and bottom slopes being
height differences per whole distance, until they meet; the lines can be
taken in any order, so there is no BSP walk). `SightClear` (2D only)
remains for the Pain Elemental's spawn spot. Awake, they chase with Doom-style 2D movement (`TryMove2D`:
one-sided and blocking lines, openings too low, steps higher than 24, drop-offs
unless floating, other solid things, the player), try other directions when
blocked, open doors in their way, set off the walk-over lines Doom allows
monsters (`MonsterCrossLines`: door raise 4, lifts 10 and 88, teleporters 39
and 97 and the monster-only 125 / 126, checked against a per-map list of
such lines after every step; `TeleportActor` moves them to the tagged
sector's teleport destination with fog at both ends and refuses while the
spot is occupied, except on MAP30 where monsters telefrag), and attack when close (melee), when they
have line of sight (hitscan: `MonsterHitscan` turns to the target, takes
the slope to its middle when `SightToTarget` passes, and traces every pellet
with Doom's random spread through `TraceLineAttack`, a Doom-units line
attack that stops at the first wall, opening edge or body, so monsters in
the way are hit and walls get puffs), or by spawning
a projectile actor (`SpawnMissile`: imp, cacodemon, baron, cyberdemon,
revenant, mancubus, arachnotron). Projectiles fly as actors (`TicMissile`),
explode on walls, floors, ceilings or the player, with splash damage for
rockets. Damage applies pain (chance from the table) or death (death
sequence, then a corpse that no longer collides); zombies drop ammo; barrels
explode with radius damage.

**Weapons** shoot like Doom's p_pspr.c, in Doom units, from 36 units above
the player's feet (`P_LineAttack`'s `z + height / 2 + 8`). `PlayerAim` is
`P_BulletSlope`: `AimLineAttack` (`P_AimLineAttack` / `PTR_AimTraverse`)
collects the lines and shootable bodies along the player's angle over 1024
units, sorts them by distance and walks them, narrowing the slope window
(-100/160 .. 100/160, Doom's view) at every floor or ceiling step of an
opening and stopping at one-sided lines and closed doors; the first body
whose visible part is in the window gives the slope to its middle. Doom
tries straight ahead, then 5.625 degrees to each side. Bullets keep the
player's angle with that slope; without a target the slope follows the
camera's pitch (0 without mouse look, as in Doom). `PlayerLineAttack` traces
the shot with `TraceLineAttack` (shared with the monsters), damages the
body or puffs the wall, and shoots every gun-activated line the shot
crossed (`PTR_ShootTraverse`). Pistol and chaingun are accurate on the first
shot and spread +-5.6 degrees when the trigger is held, the shotgun's 7
pellets spread +-5.6 degrees, the super shotgun's 20 +-11.2 degrees and in
slope; damage is 5, 10 or 15 per bullet. Fist and chainsaw aim and trace
over 64 / 65 units (2..20 damage, the fist x10 with berserk; the saw plays
its hit sound only when it hits). `DebugShots` (demo command `SHOTS`) logs
every shot. The rocket launcher, plasma gun and BFG spawn real projectile
actors (`SpawnPlayerMissile`: `MISL`, `PLSS`, `BFS1` sprites) with the same
autoaim (`P_SpawnPlayerMissile` turns the missile to the angle that found
the target), 32 units above the feet; they hit monsters and barrels
(`FromPlayer` missiles never hit the player), and explode on walls, floors
and ceilings;
rockets add 128-unit splash damage, the BFG ball launches after Doom's 40-tic
charge and on impact sprays 40 tracers over 90° from the player (`BfgSpray`,
15d7 each, with the green `BFE2` flash on every target). Weapon animation
runs from the state table: `BuildWeaponSeqs` walks each weapon's attack
and flash chains (`DoomStates.Weapons`, d_items.c's weaponinfo, which
DeHackEd's "Weapon N" edits) at map load; `FireWeapon` starts the attack
sequence and `AdvanceWeaponFrames` runs the action of each frame as it is
reached (`WeaponAction`: A_FirePistol, A_FireShotgun2, A_FireMissile,
A_FireBFG..., the SSG's open / load / close sounds, A_ReFire restarting
the attack while the trigger is held), so the shot falls on the frame
that carries the code pointer and a patched pointer changes what the
weapon fires. The flash sequence's A_Light1 / A_Light2 / A_Light0 set
the extra light. The projectiles' speed, size, damage dice, sounds and
frames come from their mobjinfo rows (`SyncProjectileInfos`).

The player record (`TPlayerState`) holds health, armour, ammo, weapons, keys,
powerup timers, messages, screen-flash intensities and the status-bar face
state.

### TERRAIN (`DoomTerrain`, `TDoomWorld.LoadTerrain`)

`TTerrainTable` reads every `TERRAIN` lump in load order: `splash`
blocks (ZDoom's small / base / chunk classes, their sounds, the chunk
velocity shifts), `terrain` blocks (splash, footclip, liquid, damage
amount / time mask / on land / allowprotection, friction: ZDoom's 1.0 is
Doom's friction, `TerrainFriction` turns it into Boom's friction and
move factor; the footstep sounds, step times in tics and volume; the
damage type), `floor [optional] FLAT
TERRAIN` and `defaultterrain`; `ifheretic` / `ifhexen` / `ifstrife` /
`ifchex` blocks are skipped up to their `endif`. A floor names its
terrain by name and resolves it on lookup, so the order of definitions
does not matter. The world loads the table at each level's start when
the WADs have one (`LoadTerrain`, also SNDINFO for the logical sound
names), caches each sector's terrain with the flat it was looked up for
(`SectorTerrain`; a floor whose flat changes gets the new terrain), and
gives sectors without Boom friction their terrain's
(`FTerrainFriction`, read by `HasFriction` wherever the friction bit
was). `TerrainSplash` runs where the player lands (`TicPlayerTerrain`:
last tic's height above the floor, not on a moving floor), a monster
steps down (`TDoomActor.LastZ`, its height at the end of the last tic:
the move code puts it on the highest floor under its radius, the floor
snap on its centre's) and a missile hits the floor; it spawns the
splash's classes as effect actors (`SplashInfo` maps ZDoom's
WaterSplash, LavaSplash, SludgeChunk... to their sprites, a puff when
the WAD has none; chunks fly and fall, gone on landing) and plays the
sound. Splash actors are not saved. Footclip lowers a monster's sprite
(`TDoomActor.FootClip`, the floor hides its feet) and the player's eye
(`PlayerFootClip`; `TViewPlay` moves the camera down by the change and
sets the walk navigation's preferred height, so it is no fall).
Footsteps run in `TicPlayerTerrain` too: while the player moves (the
distance since last tic, `FStepLastX/Y`) within 4 of the floor, every
walking or running step time of `FTic` a step sound plays (one sound,
or left and right in turn, `FStepRightFoot`) with a small splash that
does not alert monsters (`SplashOf`'s `Alert`). A monster's dropped
item is put on the floor and splashes there (`DropItem`'s caller).

---

### Save games

`TDoomWorld.SaveState` (`doomworld_save.inc`, included into `doomworld.pas`
so it can read private fields) returns the whole level as a `TJSONObject`
(FPC's `fpjson`, the same library CGE's component serializer uses, so it
compiles for the web too):

| Part | Saved as |
|---|---|
| map, tic, BFG countdown, player start | scalars |
| player | health, armour, ammo and max ammo, weapon and key bitmasks, stats, powerup timers, position, angle |
| sectors | parallel arrays: floor, ceiling, light, original light, special, floor and ceiling flats |
| linedefs | special (one-shot specials are cleared after use) and flags (`ML_MAPPED` automap reveal) |
| sidedefs | only the ones that differ from the WAD (flipped switches): `[index, upper, lower, middle]` |
| movers | every field of each active `TSectorMover` |
| switch and light timers | arrays |
| actors | type number or effect kind, sprite prefix, position, state, health, AI and missile fields, collision flags, animation (`TDoomActor.GetAnimation`), and `target` / `shooter` / `fire` as indexes into the saved list |

`LoadState` calls `LoadMapCore` with the JSON: the map is parsed from the
WAD, dynamic sectors are computed from the *original* specials (a cleared
one-shot special may still have a moving sector), the sector / line / side
state is applied **before** `TDoomGeometry` builds the scenes (so walls,
flats and switch textures come out right), `SpawnThings` is skipped, and
`RestoreDynamicState` recreates the player, movers, timers and actors and
then resolves the actor references. The view adds the camera (position,
direction including pitch, up), level time, the WAD list and a description,
and writes compact JSON through `GameSaveStorage` to `castle-config:/save1..6.json`
or `quicksave.json`; `ReadSaveFile` reads it back and parses with `GetJSON`.
Loading refuses a save made with a different IWAD / PWAD set. The title
screen's "Continue (quick save)" and `-loadgame N` load the save's WADs
first, then hand the URL to the play view (`PendingSaveUrl`).

On the desktop `castle-config:` is the user config directory (next to the
log) and `GameSaveStorage` uses `UrlSaveStream` / `Download`. In the browser
CGE maps `castle-config:` to an in-memory file system that disappears on
reload, so under `{$ifdef WASI}` the unit talks to JavaScript instead: JOB
(FPC's `job.js` WebAssembly-to-JS object bridge, which CGE's web target
already uses for WebGL and the DOM) gives `JSWindow` from
`CastleInternalJobWeb`; `ReadJSPropertyObject('localStorage', TJSObject)`
returns the `Storage`, `setItem` stores the JSON under
`castle-doom:` + the URL, and `getItem` is read with `InvokeJSValueResult`
because it returns `null` for a missing key (the typed string call raises
on `null`). If `localStorage` throws (blocked storage) the code falls back
to the in-memory `castle-config:` and logs a warning. Six slots plus the
quick save are under 1 MB, well inside the usual 5 MB per origin.

### Demos (`DoomDemo`)

Doom's demos store each tic's key presses, which works because its
player physics runs in the tic. Here CGE's walk navigation moves the
camera every frame, so a demo stores what `TDoomWorld` receives
instead. `Update` writes one line per frame: the feet position, angle,
camera position and direction, the walking speed (Boom ice) and the
number of tics the frame runs (counted before running them, so the
checksum lines of those tics follow it). The player's actions are the
public input methods (`UseInFront`, `FireWeapon`, `SelectWeapon`,
`NextWeapon`, `ReleaseFire`, `StopPush`), which record a line and call
the `Do*` versions the simulation itself uses; a frame that ran no tics
is written only when an action follows it. During playback those
public methods ignore the live input, and `Update` takes its inputs and
tic count from the demo, applying the actions in their recorded order
before the next update; the view only shows the recorded camera.

The world draws its random numbers from `TDoomWorld.Random`: System's
`Random` normally (so the fixed-step autotests keep their sequences),
a xorshift stream seeded from the demo while one records or plays,
because the HUD's face and the screen melt draw System's numbers at
frame times. A recording starts from `SaveJson` of the level, which the
recording session also loads (`LoadState`), so both sides start from
the same state; `SyncHash` (FNV of the tic, the player's health,
armour, kills and weapon, and every actor's position, health and state)
is written every 35 tics and compared during playback.

A recording goes on through the levels that follow an intermission: the
level's end line (`E`) is written when the intermission starts, and the
next level starts with an `L` line holding its saved state (reloaded in
the recording session like the first one). Playback reads a level's
events up to the next `L` (`TDemoPlayer.Next` stops there), moves
through the intermission by itself and loads the next `L` state when the
view starts the next map (`TViewPlay.ContinueDemo`). Any other map
change (loading a game, restarting after death, a warp key) ends the
demo.

The demo script's cheats that change the world (`K`, `Y`, `P`, `CORPSE`,
`D`, `V`, `INVIS`, `INVUL`, `AMP`, `LINE`) go through `TDoomWorld.Cheat`,
which records an `X` line with the command and its two numbers and calls
`DoCheat`, what playback calls too; the other script commands only
change the view (screenshots, settings, the automap) or go through the
recorded input methods.

In the browser there is no file to write and no save dialog, so a
recording to a `castle-config:` URL (`LastDemoUrl`,
`castle-config:/last-demo.cdemo`; Options -> Record demo... on the web,
`?record=1`, and `--record` with that URL on the desktop) stays in
memory (`TDemoRecorder.CreateInMemory`, `Text`): `TViewPlay.KeepDemo`
writes it to the save storage (localStorage, up to 3 million
characters; an exception for a full storage would stop the
WebAssembly program) after each level and, when the recording ends,
hands it to the page's `castleDoomDownload` (`PageDownload` in
`GameSaveStorage`). `OpenDemo` reads a demo from a file, an `upload:/`
URL (Play demo... in the browser opens the page's file picker with
kind `demo`, `--upload FILE` on the desktop) or a `castle-config:` URL
(`?playdemo=last`), and `TDemoPlayer.CreateFromText` refuses a text
that is not a demo through `Valid` / `Error` instead of an exception.
The save bundle and the home page's "Your saves" carry
`last-demo.cdemo` too (the page plays it with `play/?playdemo=last` and
downloads it).

Format 2 (`CASTLEDOOMDEMO 2`) keeps long recordings small: an update
line writes `=` for a value with the same bits as the line before and
leaves out the unchanged values at the end (a level's first update is
whole), and the saved states (`state`, `L`) are `CompactJSON`: each
float in the fewest digits that `Val` reads back as the same Double
(FpJson's `AsJSON` writes `0.0000000000000000E+000`), and an array of
objects as `{"#keys":[[...],...],"#rows":[[shape, values...],...]}`
(the actors). `TDemoPlayer` expands states with `ExpandJSON` before
anyone sees them, so `LoadState` gets the same JSON as the recorder
had; format 1 still reads.

Ghosts (`--ghost FILE`, `?ghost=last`): `ReadGhostTracks` reads every
level of a demo into tracks (the feet and angle of each update, keyed by
the world's tic when that frame began, from the state's `tic`; the
finish is an `E` line ending in `exit`, which `StopRecording` writes
when the level was finished, or one followed by a next level).
`TViewPlay.StartGhost` reads them once per game (a recording to the
same URL replaces the file later) and gives the loaded map's track to
`TDoomWorld.SetGhost`, which makes a `TDoomActor` from a private
`PLAY` thing info (translucent, not solid, not pickable) under
`Things` but outside `FActors`, so saves, `SyncHash` and demos never
see it; `TicGhost` puts it where the recording was at the current tic
(so a loaded game or a restart finds the right place), plays `ABCD`
while it moves and logs `Ghost:` lines. `LogGhostResult` compares the
world's tic at the exit with the ghost's (`DoomDemo.GhostResultLog` for
the log, `GhostResultLine` for the screen) and `TDoomIntermission.Start`
gets that line, drawn right-aligned under PAR once the time is counted.

## 9. DoomSound: DMX sound effects

Doom sound lumps (`DS*`) are DMX format: a small header (format 3, sample rate,
sample count) and 8-bit unsigned PCM with 16 padding bytes on each side.
`DmxToWav` wraps that into a WAV in memory. The `doomsfx:` protocol serves
`doomsfx:/DSPISTOL` that way, so a `TCastleSound` with that `Url` loads like
any WAV.

`TDoomSounds.Play` uses `SoundEngine.Play` (non-positional: the player's
weapon, pickups, UI). `PlayAt(Lump, Transform)` plays a sound from a
transform (an actor, a mover's emitter) the way Doom's
`S_AdjustSoundParams` does (`DoomSoundParams`, unit-tested by
`TestSoundFalloff`): the approximate 2D distance `adx + ady - min / 2`
gives full volume within 160 units, then `(1200 - d) / 1040`, and
nothing beyond 1200 (the sound is not started, `S_CLIPPING_DIST`); on
the eighth map (E?M8, MAP08) the volume never drops below 15 of 127 and
nothing is cut. The separation is `0.75 * sin` of the angle from the
listener's facing, negative on the left, none straight behind (Doom has
no front / back). The engine's distance model and full panning would
differ, so each sound gets a channel (`TDoomSoundChannel`): its own
small transform under the emitter's world with a `TCastleSoundSource`,
placed 16 units from the listener in the front direction whose sine is
the separation, and a `TCastlePlayingSoundSource` whose `Volume` is the
volume. `UpdateListener` (each frame from `TViewPlay.Update`, with the
camera's place and yaw) moves the channels as their emitters move,
stops the ones that leave the range (`S_UpdateSounds`) and frees the
finished ones; a new sound from an emitter stops its last one (one
channel per origin), and a freed emitter stops its sound (P_RemoveMobj).
Before the first listener update (and for an emitter outside a world)
the old behaviour plays: a `TCastleSoundSource` on the emitter with
`ReferenceDistance`/`MaxDistance` 200/1800. Every sound also takes one
of Doom's eight channels (`MaxChannels`, `S_getChannel`; the channel
list holds the positional and the other sounds alike): `PlayOwn` (the
player's weapons, pickups, pain: Doom's player-origin sounds) replaces
the player's last sound, `PlayAt` its emitter's, and when all eight are
busy the new sound takes the first channel whose priority (sounds.c's,
`DoomStates.SoundPriority` from `VanillaSoundPriorities`, which
`tools/make_states.py` reads from sounds.c; lower wins) is not better,
else it is not played. `Play` (menus, the boss brain, monsters heard
everywhere) has no origin. A channel is busy for its sound's length from
the DMX header (`Duration`), in the game time `Advance` is given (the
play and menu views, every frame), not until the engine says it stopped
(there is no sound device in the autotests). `SOUNDLOG` in a demo logs
each positional sound's volume and separation (`Sound: DSDOROPN at
(552, 712): volume 1.00, separation 0.00` or `out of range, not
played`) and the channels (`DSPISTOL replaces DSPISTOL (the same
origin)`, `DSBGSIT1 (priority 98) takes the channel of DSBGSIT1
(priority 98)`, `... not played: 8 channels hold better sounds`).
The channel count, pitch shifts and stereo mode are options
(`Settings.SoundChannels` 1..32, `Settings.PitchShift`,
`Settings.Stereo`; the F4 page's CHANNELS, PITCH SHIFT and STEREO,
`TViewPlay.SetSoundOptions`, and the title screen's Options panel row,
`TViewMenu.ApplySoundOptions`; log `Settings: Sound: 8 channels, pitch
shifts off, stereo`). `TDoomSounds.Stereo` passes each separation
through `StereoSeparation` before a channel is placed: unchanged,
0 (mono: every channel straight ahead) or negated (reversed); the
`SOUNDLOG` lines show the result. `DoomPitch` is Doom 1.2's rule (128 = unchanged: the saw's
sounds 128 + 8 - (R and 15), DSITEMUP / DSTINK none, the rest 128 + 16 -
(R and 31)) on the sounds' own random numbers (M_Random's role: the
world's and the demos' are untouched); the playing sound's `Pitch` is
pitch / 128, as Chocolate Doom resamples, and the channel ends that much
sooner or later (`SOUNDLOG` logs `DSPISTOL pitch 140 (x1.094)`).

Closed captions: both calls report the sound through `OnPlay` (lump,
emitter or nil). `TViewPlay.SoundPlayed` turns it into a line with
`DoomCaptions`: a caption per lump for doors, lifts, switches,
explosions, teleports (`CaptionForLump`; without a position only the
Icon of Sin's sounds), else, for a `TDoomActor` emitter, the monster's
cast name (`CC_*` strings, so Freedoom's names) and which of its
`SeeSound` / `AttackSound` / `PainSound` / `DeathSound` slots the lump
is (so DeHackEd changes stay right). `CaptionDirection` gives ahead /
left / right / behind from the player's facing (none within 64 units),
sounds past 1200 units are not captioned, and `TCaptionList` keeps three
lines for three seconds of game time (a repeated caption moves down).
The view draws them in the HU font under the message line
(`CaptionText` in the play design) while `Settings.Captions` is on
(Options -> Sound Volume -> Captions, or F4); the log says `Caption: Door opens, ahead
(DSDOROPN)`.

On Windows the engine needs `OpenAL32.dll` next to the executable;
`castle-engine package` adds it, for a local run copy it from the engine's
`bin` folder. On the web the engine uses Web Audio automatically.

---

## 10. DoomMusic: MUS/MIDI on an OPL3

The engine has no MIDI playback, and Doom music was never recorded audio: it is
note data (MUS, or plain MIDI in Freedoom) played on the sound card's Yamaha
OPL2 FM chip using the instrument bank in the `GENMIDI` lump. `DoomMusic`
recreates that pipeline in software, with the chip itself emulated by Nuked
OPL3 when its shared library is there (`DoomOpl3`: `data/lib/libnukedopl3.so`
/ `nukedopl3.dll` / `libnukedopl3.dylib`, built from the LGPL sources by
`tools/build_nuked_opl3.sh` and never compiled into the MIT program; loaded
with `DynLibs`, three entry points: `OPL3_Reset`, `OPL3_WriteReg`,
`OPL3_GenerateStream`) and by the built-in FM model otherwise (the web build
always: no dynamic linking in WebAssembly; `--fm-synth` forces it):

1. `ParseMus` / `ParseMidi` turn the lump into a time-stamped event list
   (note on/off, program, volume, expression, pitch bend). MUS runs at 140 Hz
   with channel 15 as percussion; MIDI tracks are merged by tick and converted
   to seconds through the tempo map. The merge uses a hand-written stable
   merge sort because `Generics.Defaults` comparer types differ between FPC
   3.2 and the main branch used for WebAssembly.
2. `LoadGenMidi` reads the 175 instruments (128 melodic, 47 percussion), each
   with up to two voices of modulator/carrier parameters, feedback/connection,
   note offset, fine tuning, fixed pitch.
3. `TSongRenderer` owns the events, the channel state, the timeline and the
   WAV writer (`RenderDoomSong` renders a whole song at once;
   `NewSongRenderer` picks the subclass). `TOplSongRenderer` drives the
   emulated chip like Doom's DMX driver: OPL3 mode (register 0x105) for 18
   two-operator channels, one per GENMIDI voice (two for double-voice
   instruments, the second detuned by the fine tuning); a note writes the
   instrument's operator bytes to 0x20 / 0x40 / 0x60 / 0x80 / 0xE0 of both
   slots, feedback and connection to 0xC0 (with both output bits), the
   carrier's total level attenuated by velocity, channel volume and
   expression (0.75 dB per step; the modulator too when the operators add),
   and the F-number / block for the note's frequency (with the channel's
   pitch bend) to 0xA0 / 0xB0 with key on. Note off clears key on (the
   release runs on the chip) and frees the voice; the oldest voice is
   stolen when all 18 play. Samples come from `OPL3_GenerateStream` at the
   song's 22050 Hz (the chip resamples from its 49716 Hz), rendered between
   events. `TFmSongRenderer` is the built-in model: up to 36 voices, each two operators
   with 32-bit fixed-point phase accumulators, 2048-entry wave tables for the
   four OPL waveforms, ADSR envelopes with YM3812 timings and rate scaling,
   key-scale level, total level, feedback (up to 2 cycles of phase), FM
   modulation (up to 4 cycles), vibrato and tremolo LFOs updated every 32
   samples. Output is 22050 Hz mono with one fixed gain for every song
   (Freedoom's tracks peak at 3.4 .. 8 in synth units; 5.5 maps to 0.89)
   and a soft limiter above 0.7, written as WAV.
4. The `doommus:` protocol serves `doommus:/D_E1M1.wav`; a `TCastleSound` with
   that URL is assigned to `SoundEngine.LoopingChannel[0]`, the engine's
   music channel, which loops it.

Rendering a 2-minute track takes a few seconds natively (Nuked OPL3; about
a second with the FM model) and longer in WebAssembly, so it is not done in
one go: `TDoomMusic.Update` (called every frame by both views) renders 2048
samples at a time for at most `RenderBudget` (12 ms) per frame, 40 ms while
a song's first seconds are awaited (`StartIntro` asks for them, nothing
plays yet); `TryStartIntro` plays the first 8 seconds as `D_XXX_INTRO.wav`
as soon as they are rendered (about 10 frames, no stall; rendering them at
once in `Play` was 100-300 ms), and the finished song then takes over at
the same position
(`TCastlePlayingSound.InitialOffset` = time since the intro started, looping,
priority 1). The fixed gain is what makes the two identical where they
overlap; per-song normalization would need the whole song first. When a song is queued, the
intermission track is queued after it, so it is ready at the level's exit,
and `GameViewPlay` then queues the next map's song (`Prefetch`), so the next
level plays it at once with no intro to synthesize; a prefetch in progress
gives way to a song that is needed now. Finished songs stay in memory
(`FReady`, served by `ReadMusic`) while they are the current, the
intermission or the prefetched one; `ReleaseUnneeded` frees the others (and
their `TCastleSound`) on every `Play` / `Prefetch`. Set the environment variable
`CASTLE_DOOM_DUMP_MUSIC` to a folder to get the WAV files for listening.

---

## 11. DoomHud: the status bar

`TDoomStatusBar` is a `TCastleImageControl` (`SmoothScaling = false`,
`Stretch = true`) showing a 320x32 image composed from the WAD's HUD patches:
`STBAR`, `STARMS`, big red digits `STTNUM*` and the percent sign, small yellow
digits `STYSNUM*` and grey `STGNUM*` for the arms panel, the key icons
`STKEYS*`, and the face (`STFST*` idle variants, `STFKILL*` pain, `STFOUCH*`
big hits, `STFEVL*` grin, `STFGOD0`, `STFDEAD0`), at the pixel positions from
`st_stuff.c`. The image is rebuilt only when a signature string of the shown
values changes. The view stretches it to the viewport width (10:1).

Player messages use Doom's own font: `TDoomFontText` (`doomfont.pas`)
composes the `STCFN033..095` glyph patches (upper case, 4-pixel spaces,
8-pixel lines) into an image and shows it scaled to the viewport's 200-line
grid. The intermission (`doomintermission.pas`) is the same idea at full
screen: a 320x200 image rebuilt every tic from `WIMAP0..2` or `INTERPIC`, the
`WILVxx`/`CWILVxx` level-name graphics, `WIF`/`WIENTER`, `WIOSTK`/`WIOSTI`/
`WIOSTS`/`WITIME`/`WIPAR` and the `WINUM` digits at `wi_stuff.c` positions,
with Doom's count-up (2% per tic, pistol click every 4 tics, explosion at the
end, one-second pauses), par times, the ENTERING screen, and use/fire to skip.
The control is kept 4:3 and centred on the viewport. The episode maps
come from intermission scripts (`doomwiscript.pas`, ZDoom's text format:
`Background`, `Splat`, `Pointer`, `Spots`, `Animation x y tics { frames }`,
`Pic`, `IfEntering` / `IfLeaving` / `IfVisited` and their `IfNot` forms):
Doom's E1-E3 are built in as script text from `wi_stuff.c`'s tables
(`VanillaWiScript`), a MAPINFO `exitpic` / `enterpic = "$LUMP"` loads a
PWAD's (`TMapInfoEntry.ExitScript` / `EnterScript`). `DrawScript` draws
the animations (looping; conditional ones play once and keep the last
frame), and on the ENTERING screen the splat on every level up to the
finished one in the spots' order and the blinking pointer (`(tic and 31)
< 20`) on the next one, the first pointer patch that fits on the screen.
Freedoom's `WISPLAT`, `WIURH*` and `WIA*` patches are blank 1x1
pictures (its episode maps have no level spots), so only PWADs show them
(test PWAD `tools/testdata/wiscript.wad`).

The finale (`doomfinale.pas`, `f_finale.c`) is a third such screen. Doom 1
goes to it straight from ExM8 (`G_DoCompleted` skips the intermission
there); Doom 2 after the intermission of MAP06, 11, 20, 30 and the secret
exits of MAP15 and MAP31 (`G_WorldDone`). Stages: the text typed over a
tiled flat from (10, 10) with 11-pixel lines at 3 tics per character (a key
completes it, a second key moves on; Doom 1 also moves on 250 tics after the
text); the end picture (`CREDIT` or `HELP2`, `VICTORY2`, `ENDPIC`); the
bunny scroller (`PFUB2` sliding off to `PFUB1` from tic 230 at half a pixel
per tic, then `END0`..`END6` from tic 1130 with pistol clicks; Freedoom's
END patches carry offsets that put "TO BE CONTINUED..." in the corner);
and the cast call on `BOSSBACK`: the 17 members in Doom's order, drawn
front-facing at (160, 170) with their walk frames, an attack every 12
frames, the death frames on a key, then the next one, the name centred at
y = 180. After a Doom 2 text the view loads the next map; after the end
picture, the bunny or the cast (Esc) it returns to the title.

A PWAD's UMAPINFO lump (`DoomMapInfo`, read by `LoadMapInfo` when the
play view starts, after DeHackEd) is asked first everywhere these tables
are: `NextMapName` (`next`, `nextsecret`, which falls back to `next`),
`TDoomStrings.LevelName` (`label: levelname`, `label = clear` for the
name alone), `ParTime`, `TDoomMusic.LumpForMap`, `SkyTextureName` and
the intermission's name picture (`levelpic`; a renamed level without
one shows none rather than the vanilla level's). When an entry sets a
story text (`intertext` / `intertextsecret`, `clear` removes a default
one) or `endgame = true`, `MapInfoDecidesFinale` is true: the text comes
after the intermission in Doom 1 too, on `interbackdrop` (a flat) with
`intermusic`, then the game ends with `endpic`, `endbunny` or `endcast`,
or goes on to the next map. `endgame = false` turns a Doom 1 ExM8 into
an ordinary exit, `nointermission` skips the stats screen. `episode`
entries extend (or, after `episode = clear`, replace) the New Game
episode list (`TDoomMenuScreen.SetupEpisodes`, built after vanilla's
ExM1 / `M_EPIn` episodes; a missing patch shows the name as text) and
`EpisodeMap` gives the start map. `bossaction` entries replace a map's
vanilla `BossDeath` table: the last monster of the type runs the line
special on the tag through line 0. `interbackdrop` may also name a patch
(drawn at the top left when no flat has the name), and `exitpic` /
`enterpic` replace the intermission's background behind the statistics
of the finished map / behind "Entering" the next one.

Without a UMAPINFO lump, ZDoom's ZMAPINFO or else MAPINFO is read into
the same entries (`ParseZMapInfo`, one parser for both syntaxes: a key's
values are the tokens after it, and an optional `=`, on its line, a
trailing comma continuing them; blocks are braces or, in the old syntax,
run to the next top-level keyword, `cluster N` counting as one only when
a brace follows; `;` starts a comment). Map titles, `titlepatch`, `next` /
`secretnext` (with ZDoom's `EndGame1`...`EndGameC`, `EndPic, NAME`,
`EndTitle`), `sky1`, `par`, `music`, `nointermission`, `exitpic` /
`enterpic` and `defaultmap` / `adddefaultmap` become the UMAPINFO
fields; clusters become story texts: a map whose next map is in another
cluster (or that ends the game) gets its cluster's `exittext`, else the
next cluster's `entertext` (`exittextislump` reads a lump), on the
cluster's `flat` or `pic` with its `music`. `episode MAP { name, key,
picname }` and `clearepisodes` are entries added after the maps (a
clearing entry first), so the menu builds them like UMAPINFO's.
`intermission Name { ... }` blocks (`ReadIntermission`, global like the
entries: `IntermissionByName`, `MapInfoIntermissions`, cleared by each
`LoadMapInfo`, a later block replacing one of the same name) hold
actions, each `Key = value, value` inside its braces: `Image`,
`TextScreen`, `Scroller`, `Fader`, `Wiper`, `GotoTitle` and `Cast` (all
of a block's Cast blocks make one action: Doom's cast call), with
`Background` (`, 1` a tiled flat), `Background2`, `Music`, `Sound`,
`Time` (seconds, or tics when negative; 0 or none waits for a key),
`Draw` / `DrawConditional` patches, `Text` (a "$" lookup, a lump of that
name, or the text) / `TextLump`, `Position`, `TextSpeed` (tics a
character), `ScrollDirection`, `InitialDelay`, `ScrollTime` and
`FadeType`; then `Link = Other`. A map's `next = EndSequence, "Name"`
sets `EndSequence` (and `EndGame`); `EndTitle` is `Inter_Titlescreen`.
`TDoomFinale` (stage `fsSequence`, after the cluster's story text) plays
the actions in order (`NextAction`, log `Finale: Intermission TestEnd,
action 1: image TITLEPIC, 70 tics`), each for its time or until a key (a
key first completes a typing text), drawing in `ComposeAction`: the
background patch or tiled flat, the draws, the typed text, the scroller's
two pictures sliding a screen's width (height) over its scroll time
after its delay, the fader's brightness. A wiper (`WipeType` Melt,
Crossfade or Burn) asks the view for a wipe (`WipeRequest`): the
finale stops on its old screen until `TViewPlay.FinaleWipe` has
captured it (`BeginWipe(Kind)`) and called `WipeStarted`, then goes on.
The same request makes vanilla's melt from the story text to the end
picture, the bunny or the cast (F_Ticker's `wipegamestate = -1`).
`TDoomWipe` draws the melt, a crossfade (the old screen's alpha falls
over 32 tics) and a burn (here a dissolve: 32 x 20 cells of the old
screen, each gone at a random tic within 40). `GotoTitle` ends, `Cast` runs the cast call; after the last action
the link plays (32 at most), else the game ends. Doom's own names
(`Inter_Pic1`..`3`, `Inter_Bunny`, `Inter_Cast`, `Inter_Titlescreen`)
play the vanilla endings unless the PWAD defines them.
`gameinfo`, `skill` and other ports' blocks are skipped.
`include "LUMP"` splices the lump's text into the tokenizer's text right
after the name (16 includes at most, so a lump including itself stops
with an error), and `exitpic` / `enterpic = "$LUMP"` read a ZDoom
intermission script (the vanilla episode maps' format): its
`Background` is the picture, and DoomIntermission draws the rest.

LANGUAGE lookups (`map E1M1 lookup "NAME"`, `"$NAME"`, `exittext =
lookup, "NAME"`) of titles, cluster texts, episode names and music
resolve through a `TDoomStrings` that `LoadMapInfo` makes for the
parse: a `$MUSIC_X` value names `D_` plus the string (ZDoom's rule), a
looked-up title is shown as it is (`LabelClear`, like the vanilla
`HUSTR` strings that carry their own "E1M1: "), and a map looking up its
own vanilla title (`HUSTR_E1M1`, `HUSTR_1` for MAP01) keeps the vanilla
name and intermission patch; an unknown name leaves the vanilla value.
`ParseLanguage` reads ZDoom's LANGUAGE syntax (`[enu default]` sections,
`NAME = "text" "joined";`, `$ifgame(doom2)` prefixes, C comments):
English sections (`enu`, `en`, `eng`) beat `[default]` within a lump,
other languages are skipped. `TDoomStrings` reads the LANGUAGE and
DEHACKED lumps in the WADs' order, so a PWAD's LANGUAGE also replaces
Freedoom's BEX strings and the messages the game asks for by their BEX
names (`GOTSHELLS`, `C1TEXT`...); ZDoom-only names are kept for lookups.

The texts are not in Doom's WADs but in the executable; Freedoom puts its
own (BSD-licensed) story, background flats and cast names in a `DEHACKED`
lump as Boom BEX strings (`E1TEXT`, `C1TEXT`, `BGFLATE1`, `BGFLAT06`,
`CC_ZOMBIE`...). `TDoomStrings` (`doomdehacked.pas`) reads every
`DEHACKED` lump in load order (a PWAD's override the IWAD's), keeps only the
`[STRINGS]` section, joins lines ending in a backslash and turns `\n` into
newlines. Without a text (an IWAD with no `DEHACKED`) the text stage is
skipped; flats fall back to vanilla's, cast names to Doom's.

The same `TDoomStrings` (one per WAD set, created by each view) feeds the
other texts: `TDoomWorld.Text(Key, Default)` for pickup messages
(`PickupMessageKey` maps every pickup to its `GOT*` name) and locked
doors / switches (`PD_BLUEK` / `PD_BLUEO`...), `LevelName` for the title
shown when a level starts and at the bottom left of the automap
(`HUSTR_E1M1`, Doom 2's `HUSTR_1`), the automap's `AMSTR_GRIDON/OFF`, and in
the title menu the `NIGHTMARE` question and the quit question (a random
`QUITMSG`..`QUITMSG14` plus `DOSY`, `M_QuitDOOM`). Every call passes the
vanilla text as the fallback. Player messages are also logged
(`Message:`), which the tests use.

The weapon sprite and muzzle flash are two more `TCastleImageControl`s placed
with Doom's formula (`x1 = centerx + (1 - 160 - leftoffset) * scale`,
`WEAPONTOP = 32`) and bobbed with the camera speed. A weapon change goes
through `TDoomWorld.ChangeWeapon`: `Player.WeaponSwitch` 1 lowers the sprite
(`WeaponOffset`, added to `WEAPONTOP`) once the current attack has
finished, swaps in `PendingWeapon` at 96, then 2 raises it back to 0;
`FireWeapon` refuses meanwhile and the bob stops. Every level starts at
96 (raising). Both run through the weapon's deselect / select chains
from the state table (`FDownSeqs` / `FUpSeqs`, built with the attack
chains in `BuildWeaponSeqs`, so DeHackEd's "Deselect frame" / "Select
frame" and the frames' sprites, tics and pointers count):
`StepWeaponSwitch` enters a frame (its sprite shows, `Player.SwitchFrame`
/ `SwitchFrameTics`, saved), moves 6 pixels when its pointer is
`A_Lower` / `A_Raise` (each tic in vanilla, whose frames are one-tic
loops), waits its tics, goes on (a looping chain starts over, the end of
another finishes the move); a chain without those pointers moves 6 a
tic. The log says `Weapon: Lowered PISG in 16 tics` / `Raised ...`. At
rest the ready chain (`FReadySeqs`, "Bobbing frame") gives the frame by
the level's tic (`SetReadyFrame`: the chainsaw's SAWG C / D), counted
from `Player.ReadyStart` (0 unless a jump came back). When a
ready frame starts, `RunReadyFrame` runs its pointer: `A_WeaponReady`
plays DSSAWIDL for the chainsaw in S_SAW only (state 67, as vanilla
checks), other pointers go through `WeaponAction` like attack frames;
the log says `Weapon: SAWG ready: DSSAWIDL every 8 tics`
or `PISG ready frame 763 runs A_WeaponSound every 12 tics` once per
raise. The chain's `A_Light1` / `A_Light2` / `A_Light0` give
`Player.ExtraLight` at rest (held up to the frame shown, in a loop
also from its end: `SHTG ready frame 18: A_Light2, extra light 2 at
rest`). `A_ReFire` with the trigger held starts the attack
(`StartAttack`, after the ammo check), MBF21's `A_WeaponJump`,
`A_CheckAmmo` and `A_RefireTo` jump (`ReadyJumpTo`): to the attack
state the weapon fires, to the ready state its loop starts over, to
another state that chain (`Player.ReadyState`, walked to the
ready / attack states; `TFrameSeq.EndState` says which it reached)
plays by the tics since `ReadyStart` and its pointers run, until it
reaches the ready state (back to the loop) or the attack state (an
attack); a chain that ends elsewhere stays on its last frame. Both
fields are saved (`readyState`, `readyStart`); an attack or a raise
clears the jump. `A_CheckReload` and `A_GunFlashTo` are skipped there.

The screen melt (`doomwipe.pas`, `f_wipe.c`): `TViewPlay.BeginWipe` renders
the old screen into a GPU texture and keeps it there: a `TDrawableImage` of
the window size, `RenderToImageBegin` (an FBO with the texture as colour and
a depth renderbuffer, so the 3D view renders correctly), `RenderContext.Clear`,
`Container.RenderControl(Self, ...)` for the whole view, `RenderToImageEnd`.
Nothing is read back to the CPU. That matters in the browser: CGE does not
implement pixel read-back for WebGL yet (`SaveScreen_NoFlush` has a "TODO:
web" where `glReadPixels` would be, so `SaveScreen` gives an empty image), and
an FBO with a colour renderbuffer (`TGLRenderToTexture.Buffer = tbNone`)
raised an exception there, which FPC's WebAssembly target cannot catch.
The texture goes to `TDoomWipe`, a full-size control in front of
everything whose `Render` draws it as 160 vertical strips with
`TDrawableImage.Draw(ScreenRect, ImageRect)`, each strip shifted down by its
own offset on the 200-line grid. `wipe_initMelt` gives every column a start
delay of 0..15 tics differing by at most one from its neighbour;
`wipe_doMelt` moves a column 1, 2, 4, 8, 16 pixels and then 8 per tic, so it
takes about a second. The level keeps running underneath (Doom freezes it).
Melts start at level → intermission (`StartIntermission`), into a finale
(`StartFinale`) and at a new map: `StartMap` captures the intermission or
finale screen before the "LOADING" frame and `LoadPendingMap` starts the
melt once the level is in. The frame that starts a melt does not advance it
(it can contain a whole level load), later frames follow real time with at
most 8 tics per frame, so a slow first second in the browser gives a short
melt rather than a long one. The wipe's kind is the player's
(`Settings.Wipe`, the Video page's SCREEN WIPE): `BeginWipe` without a
kind and `LoadPendingMap` use it, and with none `BeginWipe` only stops a
running wipe and `StartMap` captures nothing. The finale asks for Doom's
own melts with `DefaultWipeRequest`, which `FinaleWipe` turns into the
setting; a MAPINFO `Wiper`'s named kind stays, unless wipes are off.
The screen tints follow
`ST_doPaletteStuff`: `TDoomWorld.PaletteIndex` picks PLAYPAL palette 1..8
(red, from `DamageCount` or the fading berserk), 9..12 (gold, `BonusCount`)
or 13 (radiation suit), and one full-size `TCastleRectangleControl` draws it.
Doom's palettes are palette 0 blended towards a single colour, so
`TDoomWad.PaletteTint` recovers that colour and the blend amount from the
black and white entries (Freedoom: red 1/9..8/9, gold 1/8..4/8, green 1/8),
and an alpha-blended rectangle reproduces the palette shift exactly. The
help panel is a `TCastleLabel`.

Key bindings: `GameSettings.Keys` holds two keys per `TGameAction`
(forward, backward, strafes, turns, run, fire, use, automap; the seven
weapon slots, next / previous weapon; the hotkeys: light diminishing,
mouse look, music, help, automap grid and reveal, next / previous map,
screenshot, quick save / load, level statistics, gamma; JSON `keys` with `KeyToStr` names; a
stored file without the newer actions keeps its keys, and the new
actions' defaults that clash with them are dropped in `ReadKeys`).
`TViewPlay.ApplyKeyBindings` assigns the walk navigation's
`Input_Forward`... from them (with the action's mouse button or wheel
direction, `Settings.Mouse`: one per action, `mouse` in the JSON, fire
on the left button and weapons on the wheel by default) and rewrites
the help panel when they differ from the defaults; `Press` handles every
other action through `EventIs` (a key or a mouse event), and a key bound to a navigation action does nothing else (the
automap's fixed + / - zoom included). Esc, F1-F4 (menus) and F8 (the
inspector) cannot be bound. Gamepad bindings:
`GameSettings.Pad` holds two `TPadButton`s per `TPadAction` (fire, use,
automap, next and previous weapon; JSON `pad` with the Xbox names A, RT,
DPadUp...); the triggers count as buttons past half way. The title
screen's Controls page (`ControlsPanel`, a row per action built in
`BuildControlsRows`, in three pages of `ControlsPageNames` switched by
`ButtonControlsPage`) binds the next key pressed through `BindKey`, which
takes the key away from any other action; its Gamepad button swaps in the pad rows (`PadList`),
which bind the next controller button (`BindPad`; the triggers are
polled in `TViewMenu.Update`, Start cancels and cannot be bound).

---

### The automap

`TDoomAutomap` (`doomautomap.pas`) is a `TCastleUserInterface` whose `Render`
override draws straight with CGE's immediate 2D primitives: `DrawRectangle`
for the black background and one `DrawPrimitive2D(pmLines, ...)` call per
colour group (red one-sided and secret lines, brown floor-height changes,
yellow ceiling-height changes, grey two-sided lines and dimmed unseen lines
when the reveal cheat is on), plus the player arrow from Doom's
`player_arrow` line list rotated by the player angle. It is inserted above the
viewport and below the HUD, follows the player, zooms with +/- or the wheel
and can show a 128-unit grid. Lines become visible when the player's sector or
a neighbouring sector has been visited (`DoomWorld.RevealAutomap` sets
`ML_MAPPED`, a cheap stand-in for Doom marking rendered segs).

## 12. Views: menu and play

CGE structures an application as `TCastleView`s pushed on the window's
container. `GameInitialize` creates the window (`TCastleWindow`), parses the
command line, creates both views and shows the menu.

`TViewMenu` loads a WAD set (`TDoomWad`, `TDoomGraphics`, `TDoomSounds`,
`TDoomMusic`), plays the title track and shows Doom's menu,
`TDoomMenuScreen` (`doommenu.pas`). Its screen is the design
`data/menu.castle-user-interface` (`DesignUrl`): the black background,
the menu screen, the Options panel (a `TCastleVerticalGroup` of rows of
`TCastleButton`s and `TCastleLabel`s named `ButtonPhase1`, `MapLabel`...)
and the Phase 2 download line; `Start` takes them by name and assigns
the click handlers and the run-time texts. Like the status bar and the intermission
it composes a 320x200 `TRGBAlphaImage` (dimmed `TITLEPIC`, then `M_*`
patches drawn with their offsets like `V_DrawPatch`) and shows it 4:3 with
`SmoothScaling := false`; it is recomposed only when something changes (the
skull blinks every 8 tics). Pages and positions are `m_menu.c`'s: main
(`M_NGAME`, `M_OPTION`, `M_LOADG`, `M_QUITG` at 97,64), episodes (only for
ExMy WADs that have `M_EPIn`), skill (`M_JKILL`..`M_NMARE`, Nightmare asks
"are you sure" in the STCFN font), and Load Game (the `M_LS*` border and
each save's description). Keys come from the view (`HandleKey`: arrows,
Enter, Escape / Backspace, Y / N); the control handles mouse hover and click
itself by mapping the pointer through its `RenderRect` into Doom pixels.
Chosen actions come back through `OnAction` (new game with episode and
skill, load slot, options, quit).

New Game's episode list ends with "Random maps" and, on the title screen
(not in the in-game menu), "Custom game": a text page (`mpCustom`, the
HU font under `M_NEWG`) with the game (IWAD), PWADs, map, skill, random
seed and Start. The page keeps the skill and the seed itself (the seed's
digits are typed like a save name); the rest it asks of the view with
`maCustom` and `CustomItem` / `CustomDelta` (`GAME` cycles Freedoom
Phase 1, Phase 2 and the last IWAD opened, `PWADS` adds one through the
file dialog, `CLEAR` drops them, `MAP` steps through the WAD's maps,
`START`; `OPENIWAD` (Enter on GAME) opens an IWAD file, `RECENT`
steps through the recent WAD sets, the user config's `wads/recent0..7`
kept newest first by `RememberWads`, and `PWADS` opens the PWADs page,
`mpPwads`: the PWADs in load order with `PWADMOVE` (left / right),
`PWADREMOVE` (Enter, Delete) and `PWADADD`, reopened like the custom
page after each reload, `ShowPwadsPage`). `TViewMenu.CustomGameAction` does them with the Options
panel's own code (`LoadWads`, `ClickAddPwad`, `ClickPrevMap`...) and
`ShowCustomPage` writes the rows back (`CustomGame`, `CustomPwads`,
`CustomMap`) and reopens the page, since loading WADs sets the menu up
anew (after a Phase 2 download too). Start adds `random:/SEED` to the
PWADs when a seed is set and starts the chosen map (log `Menu: Custom
game: freedoom1.wad, PWADs none, map E1M3, skill 2, random seed 42`).
In the browser Open IWAD / Add PWAD call the page's `castleDoomOpenFile`
(`tools/patch_web_page.py`: a hidden `<input type=file>`); the chosen
file waits in the page until `PollPickedFile` (each menu `Update`)
takes its name and its bytes as a binary string and `RegisterUpload`
keeps them as `upload:/NAME`, which `TDoomWad.AddFile` reads from
memory. Those bytes outlive the page through an upload store
(`GameSaveStorage.InstallUploadStore` sets DoomWad's `OnKeepUpload`,
`OnRestoreUpload`, `OnForgetUpload`): the page script keeps each picked
file in IndexedDB (database `castle-doom-files`, read when the page
loads) and `castleDoomStoredFile(name)` gives it back as a binary
string, so an `upload:/NAME` missing from memory (`FindUpload`, behind
`WadUrlAvailable`, `UploadText` and `AddFile`) is restored before it is
used; on the desktop the store is `castle-config:/uploads/`, which
`--upload FILE` fills for tests. `LoadWads` still checks
`WadUrlAvailable` first and leaves out a file the store lost with a
message instead of raising (an exception would stop the WebAssembly
program). The recent sets keep uploads now; Delete on RECENT
(`RECENTFORGET`, `TViewMenu.ForgetRecent`) drops the set shown and,
through `ForgetUpload`, the stored files no other recent set names.
CGE's `UserConfig` (the last and recent WADs) lives in `castle-config:`,
which the browser only keeps in memory, so `LoadUserConfig` /
`SaveUserConfig` (`GameSaveStorage`) copy its file from / to
localStorage around `UserConfig.Load` / `Save`.

"Options" shows the CGE part: buttons (`TCastleButton` in
`TCastleHorizontalGroup`/`TCastleVerticalGroup` on a `TCastleRectangleControl`)
for the volumes, video, controls, saves and demos, "Continue (quick
save)" and "Custom game..." (`ClickCustomGame`), which opens the custom
game page above: the game, WADs, map and skill are chosen only there
now (its handlers are the old buttons' `ClickPhase1`, `ClickOpenIwad`,
`ClickPrevMap`...). The PWADs page's last row, STORED FILES..., opens
`mpStored`: the upload store's files with their sizes
(`GameSaveStorage.StoredUploads`: the page script's
`castleDoomStoredFiles` in the browser, `castle-config:/uploads/` on
the desktop); Enter adds one as a PWAD (`STOREDADD`, restored through
`FindUpload`), Delete forgets it (`STOREDFORGET`, `ForgetUpload`). The command line accepts Doom's `-iwad FILE`, `-file PWAD...`,
`-warp MAP` and `-skill 1..5`.

The skill reaches `TDoomWorld.Skill` (0..4 like `gameskill`) through
`TViewPlay.Skill`. `SpawnThings` picks the `MTF_EASY` / `MTF_NORMAL` /
`MTF_HARD` flag from it; `GiveAmmo` doubles ammo on skills 0 and 4,
`DamagePlayer` halves damage on 0; Nightmare makes imp / cacodemon / baron
balls fly at 20, demons walk twice as fast, removes the wake-up reaction
delay and the pause after an attack, and `NightmareRespawn` brings corpses
back at their map spot (`SpawnX`/`SpawnY` in `TDoomActor`) after 12 seconds
with a 4/256 chance every 32 tics, with teleport fog at both ends. The skill
and the spawn spots are part of the save. Starting hands
the WAD objects to `TViewPlay` and sets `Container.View`. (A view cannot
change the container's view from inside its own `Start`; the autotest path
uses `WaitForRenderAndCall` for that.)

`TViewPlay` has `DesignUrl = castle-data:/play.castle-user-interface`:
CGE loads that design before `Start` and inserts its root into the view.
The design is the whole 2D layer, in drawing order: the automap, the
palette flash rectangle, the weapon and its muzzle flash, the status bar
(`TDoomStatusBar`), the crosshair, the message / click prompt / automap
title texts (`TDoomFontText`), the info and help labels, the
`TDoomWorldStatus` entry for the inspector, the intermission and finale
screens, the loading text, Doom's in-game menu on its dark panel
(`TDoomMenuScreen`) and the screen melt (`TDoomWipe`). The game's own
controls are registered with `RegisterSerializableComponent` in their
units' `initialization` (needed to load the design, and what lets the CGE
editor place them; `editor_units` in `CastleEngineManifest.xml` lists the
units, so "Restart Editor (With Custom Components)" builds an editor that
knows them). `CreateUi` creates in code what is not layout: the
`TCastleViewport` with a `TCastleCamera` (90° horizontal field of view,
near plane 4 units), inserted behind the design, and the
`TCastleWalkNavigation`; it takes the design's controls by name
(`DesignedComponent`) and wires the run-time parts (the WAD graphics into
the status bar and texts, the menu's `OnAction`). A control that needs the
WAD renders nothing without it, so the design opens in the editor as
boxes. It then calls `StartMap`, which shows a "Loading" overlay
for one frame (`WaitForRenderAndCall`) before the synchronous
`DoomWorld.LoadMap`, places the camera at the player start, and starts the
level music. `Update` converts the camera to Doom coordinates, runs the world,
applies teleports, auto-fire, flashes, messages and the weapon sprite. The
intermission is a text overlay with Doom's kills/items/secrets/time;
continuing loads the next map from `NextMapName` (Doom 1 episodes and secret
levels, Doom 2's MAP31/32 detours) keeping the inventory.

---

## 13. The player: TCastleWalkNavigation

The player is not a `TCastleTransform`; it is the viewport's camera moved by
`TCastleWalkNavigation` with:

- `Gravity = true`, `PreferredHeight = 41`, `Radius = 14` (Doom's 16 minus a
  margin so 56-unit-high openings stay passable with the collision sphere),
- `ClimbHeight = 24` (Doom's step), `MoveSpeed = 290` units/s (Doom's walk;
  Shift doubles it through `Input_Run`),
- `FallSpeedStart`/`FallSpeedIncrease`/`GrowSpeed` tuned for Doom units so
  lifts carry the player and drops feel right,
- `HeadBobbing = 0.03`, `MouseLook = true`, WASD bound through
  `Input_Forward.Assign(keyW, keyArrowUp)` etc., jump/crouch/fly inputs
  cleared,
- `FallingEffect = false`: CGE turns the view during long falls (it once
  made the player face elsewhere after walking off E1M1's start ledge).

Photo mode (`gaPhoto`, `O`; `TViewPlay.SetPhotoMode`) keeps the camera's
pose, then turns `Gravity`, `CheckCollisions` (honoured by
`TCastleNavigation.MoveAllowed`), `PreferGravityUpForMoving` and head
bobbing off, so the same navigation flies where it looks through walls.
`Update` returns before the camera is read into the world
(`UpdatePhoto`): no `TDoomWorld.Update`, so nothing moves and a demo
being recorded sees no frames, and the HUD controls are hidden each
frame. `Press` lets only the photo key / Esc, the screenshot (with the
hint hidden), gamma, light diminishing and mouse look through. Leaving
puts the camera back (`SetView`, `CancelFalling`) and forgets the last
walk (`FWalkKnown`), so the flight is no momentum of the player's; a map
change, the view's `Stop` and the browser's pointer-lock cancel leave
photo mode first. Inside it, use toggles `FPhotoRunning`: `UpdatePhoto`
then feeds the world the pose photo mode began with (so the player
stands still while monsters move and shoot; a push is stopped through
`StopPush`, so a recorded demo stays in sync, a teleport moves that
pose, death ends photo mode). `PhotoZoom` narrows the camera's field
of view in 5-degree steps (10..120) and `PhotoTilt` turns its up vector
around the direction, with `PreferGravityUpForRotations` off so mouse
look keeps the tilt; leaving restores both. The gamepad's `gpaPhoto`
(Y), the touch button `tbPhoto` (top right, left of MAP) and, inside,
the pad's and touch's use / weapon buttons do the same, and the sticks
or the touch stick fly the camera (`ApplyTouch` moves along the view
direction there).
- `UseGameController` for the sticks. In the game a button press runs
  the actions bound to it (`TViewPlay.PadPressed` through
  `PadButtonOfEvent`), the triggers have no events and are edge-detected
  every frame (`CheckPadTriggers`), and fire is held while any of its
  buttons is (`GamepadFireHeld`); Start is Esc. In menus the D-pad, A and
  B are the arrows, Enter and Esc (`GamepadKey`). The demo commands
  `PADDOWN` / `PADUP` hold a button (`SimulatedPadHeld`, plus a press
  event for buttons that have one).
  CGE reads controllers on Windows and Linux; in the browser
  `GameGamepad` polls `navigator.getGamepads()` through JOB every frame
  (`ApplicationProperties.OnUpdate`) and feeds CGE's explicit controller
  backend (`TExplicitControllerManagerBackend`: count, axes, triggers,
  buttons of the Gamepad API's standard mapping, Y flipped so forward is
  positive), so the views see the same `TGameController` events.

Touch controls (`GameTouch`): `TDoomTouchControls`, a full-size control
of the play design (`TouchControls`, over the HUD and under the menus),
keeps a list of fingers in its own pixels. A finger landing on a round
button presses it (fire is held, the others call `OnButton` at once:
use, previous / next weapon, automap, menu), one landing on the left 40%
becomes a floating stick (its centre follows a finger pushed beyond the
radius, 0.13 of the smaller side; a full push is Doom's running speed),
any other turns and looks: half a turn per width of drag, also while
dragging the fire button. `TViewPlay.ApplyTouch` moves the camera with
the navigation's own `Move` (collisions, steps) and turns it with
`ProcessMouseLookDelta`; mouse look is off while the controls show, the
help panel and the click prompt are hidden and the crosshair stays.
Where the fingers come from: on the desktop the control's `Press` /
`Motion` / `Release` take the mouse (or CGE's finger indexes) when
`--touch` is given; in the browser CGE's backend reports every pointer
as finger 0, so the page script added by `tools/patch_web_page.py`
tracks touch pointers itself, keeps them from the engine (a capture
listener on `window`) while the game asks every frame
(`castleDoomTouches(1)`, from `PollTouches`; a menu, the intermission,
or half a second without asking lets taps through as clicks), and
answers whether the last pointer was a finger (`TouchMode`, which shows
or hides the controls) and where each finger is. `LeftHanded` mirrors
the layout (the stick zone becomes the right 40%, the buttons move left,
"<" and ">" trade places so "<" stays left, MAP and MENU stay top
right) and `SizePercent` scales the stick and buttons (both from
`Settings.TouchLeftHanded` / `TouchSize`, set every frame by the play
view and on the Controls page's Touch mode). `SetButtonPlace` gives a
button a place of its own (fractions of the size, `Settings.TouchPlaces`,
not mirrored), `Opacity` fades the drawing, and with `Editing` on (the
menu's layout editor, `TViewMenu.ShowTouchEditor`) a finger on a button
drags it and `OnButtonMoved` reports where it was dropped.

Collisions use the map chunks' `PreciseCollisions` triangles, the invisible
blocking-line scene, and the actors' bounding boxes (`Collides`). The
navigation itself is what blocks walking through walls, steps the player up
stairs and drops them off ledges; the world only needs the resulting
position.

---

## 14. Custom URL protocols

`RegisterUrlProtocol(Protocol, ReadEvent, WriteEvent)` from `CastleDownload`
lets any URL scheme be answered by a Pascal callback returning a `TStream`
and a MIME type. The port registers three:

| Scheme | Example | Content | Consumer |
|---|---|---|---|
| `doomgfx:` | `doomgfx:/tex/STARTAN3.tga`, `/flat/FLOOR4_8.tga`, `/patch/STBAR.tga` | 32-bit TGA | `TImageTextureNode.SetUrl` |
| `doomsfx:` | `doomsfx:/DSPISTOL` | WAV, 8-bit mono | `TCastleSound.Url` |
| `doommus:` | `doommus:/D_E1M1.wav` | WAV, 16-bit mono 22050 Hz | `TCastleSound.Url` on the looping channel |

Why not write files? The engine's texture cache (`TTexturesVideosCache`) and
sound buffer cache key on the URL, so one GPU texture or one OpenAL buffer
serves every node that uses it, including the hundreds of sprite scenes; the
WAD stays the single source of truth; and it works the same on the web where
there is no writable file system.

---

## 15. Testing without a human

`--fixed-step` (autotests of moving scenes) caps every frame at one tic
of game time, keeps frames at least that long and seeds `Random` at each
map load, so those runs are reproducible frame by frame.

`tools/run_autotests.py` also compares 35 screenshots with the
golden references in `tools/golden/` (320x180, from software GL;
`--update-golden` rewrites them from a run's output directory): more
than 1.5 % of the pixels off by more than 40 fails the `golden` row and
leaves `golden-diff-NAME.png`.

The game can drive itself for smoke tests and screenshots:

```
castle-doom --autotest E1M1 out/e1m1 --demo "G:480:712,A:0,U,W:1.5,F:1.5,S,T:180,S,X,S,E,W:1,S,U,W:1,S,Q"
```

`--autotest MAP PREFIX` starts that map directly (`MENU` screenshots the title
screen instead); without `--demo` it saves four screenshots turning 90° each
and quits. `--demo` runs a comma-separated script: `F:sec`/`B:sec`/`L:sec`/
`R:sec` hold a movement key (through `Container.Pressed.KeyDown`, so the real
navigation and collisions are exercised), `T:deg` turn, `A:deg` absolute
angle, `G:x:y` teleport to Doom coordinates, `U` use, `X` fire, `E` exit the
level, `N` next map, `SAVE:n` / `LOAD:n` save or load slot n (0 = quick
save), `MENU:n` open the save (1) or load (2) slot menu (0 closes it),
`K` give all weapons/ammo/keys, `Y` god mode,
`P:type:dist` spawn an awake monster of that THINGS type in front,
`C:n` select weapon n,
`M` toggle automap, `I` reveal all map lines, `Z:f` zoom the automap by f,
`V` make every monster fight the nearest other species, `D` kill all monsters
(boss triggers), `S` screenshot (`PREFIX_n.png`), `W:sec` wait, `Q` quit.
The log (`%LOCALAPPDATA%\castle-doom\castle-doom.log` on Windows) records
map/geometry/thing load times, music render times, and every screenshot with
the player position.

---

### A level as a component

`TDoomMapTransform` (`doommaptransform.pas`) is a `TCastleTransform` with
published `Wad`, `MapName`, `Things`, `Monsters`, `Skill` (whose
THINGS flags show), `ExtraLight` (added to every sector's light before
the geometry is built) and `Pwads` (a `TStrings` of URLs stacked on the
WAD, e.g. a map editor export), plus read-only `SectorCount`,
`LineCount` and `ThingCount` for the inspector; `ExportGltf` /
`ExportX3D` write what it shows (`DoomExport`). Setting them marks it dirty and
its next `Update` builds the level: `TDoomWad`, `TDoomGraphics`,
`TDoomMap`, a `TDoomGeometry` with every sector static (one chunk; the
atlas and the lighting effects as in the game) under a `Map` child, the
things as `TDoomActor`s in a `TSpriteBatch` under `Things` / `Sprites`.
Each `Update` turns the sprites to the viewport's `MainCamera` and
advances their idle frames at 35 tics a second. Errors are checked, not
raised (an absent WAD or map logs a warning and leaves the component
empty), so it works in the editor and on the web. `StartEye` /
`StartDirection` give a camera the player start. The design
`data/mapcomponent.castle-user-interface` (a viewport, a camera and the
component on E1M1) is what `--autotest MAPCOMPONENT` (`GameViewDesign`)
shows and screenshots, and what the editor shows for the same file;
the autotest then sets skill 5, no monsters and extra light 96, waits
for the rebuild, screenshots again and exports glTF.

### The map editor (`GameViewEdit`)

`TViewEdit` is a view drawing `TDoomEditMap` from above in its `Render`
(window pixels: `ScreenOf` / `DoomOf` with a centre and a scale; the
grid, the lines by kind with front ticks, vertex squares, thing boxes of
their radius with their facing, the room being drawn) and four labels
over it. Mouse presses pick by mode and start a drag that takes one
`Snapshot` when it first moves and then moves the vertices (or the
thing) from their original places by the snapped offset; a vertex
dropped on another merges (`MergeVertex`). Keys are in `HandleKey`.
The menu (`StartEditor`, from `--edit` or the custom page's EDIT MAP)
and the game (`OpenEditor`, the `editor` action, F7) hand it their WAD,
graphics, sounds and music and the map name; `Fresh` imports anew,
otherwise (back from a play-test, `PlayTesting`) the edited map stays.
`PlayTest` registers the PWAD, stacks `edit:/MAP` on the WAD and starts
the play view on it. The selection is `FSelected` (the last one picked:
the keys step its values and give them to all) and `FMore`; `Render`
marks it by index each frame. A press on nothing (or with Ctrl) starts
a box (`SelectBox`: a line needs both ends inside, a sector all its
lines' ends); edits of the selection run between
`TDoomEditMap.BeginChange` / `EndChange`, one undo step. The picker
(`FPicker`, drawn last in `Render` with `FallbackFont`) filters
`TDoomWad.TextureNames` / `FlatNames` by the typed text and makes a
`TDrawableImage` thumbnail per name the first time it is shown.
`DrawSector` before validating splits the lines that new corners lie on
(`SplitLineAtPoint`) and adds the existing vertices that lie on new
edges as corners (`AddVerticesOnEdge`), so a room against a wall shares
that wall's pieces; it captures the map first and restores it when it
refuses the room, then pushes that capture as the undo step.
`SplitSector` cuts a sector along a path whose ends lie on its walls:
it splits the lines the ends fall on, checks the path stays inside the
sector, then walks from the path's end along the sector's walls with
the sector on the right (at a junction the wall turning furthest right,
the first counter-clockwise from where it came from) back to the path's
start; the path and that chain enclose the part on the path's right,
which gets a new sector (the chain's sides and the pillars inside it),
and the path becomes two-sided lines. `DeleteSector` drops the lines
only it has and turns shared ones into the neighbour's one-sided walls
(flipped to face it), `DissolveVertex` joins its two lines when they
continue each other with the same sectors, and `Compact` drops the
sides and vertices no line uses afterwards. The properties panel
(`FProps`, `E`) lists the mode's typed values (`PropName` /
`PropValue` / `SetPropValue`: sector heights keep the ceiling at or
above the floor, light stays in 0..255, a vertex typed onto another
joins it like a drag) and `ApplyProp` sets the typed number on the
whole selection as one undo step. In UDMF maps the panel adds fields
kept in each record's `Udmf` text (`LineUdmfProps` in Hexen-special
namespaces: arg1..arg4, the line id and the activation booleans;
`ThingUdmfProps`: id, height and, with Hexen's specials, the special
and its arguments; `SectorUdmfProps`: light and fade colours, typed
and shown in hex, plane light and rotation), read and written with
`UdmfFieldText` / `SetUdmfFieldText` (a value equal to the field's
default removes the line); lines in any UDMF namespace also get
`LineLookProps` (alpha and both sides' per-part offsets and scales;
`TUdmfProp.Side` names the side whose text a field lives in, -1 the
line's own). After the UDMF fields come texture fields in any map
format (`TexField`: lines' upper / middle / lower on both sides,
sectors' flats; `ApplyProp` checks a typed name against the WADs'
textures or flats, `-` clears a wall texture). A list longer than the
screen scrolls around the chosen field (`RenderProps`). Values go
through the panel as text (`UdmfPropText` shows, `UdmfValueOf` checks
and formats: booleans 1 / 0, colours in hex, floats with a dot,
strings quoted). A vertex read with a fraction keeps it
through moves by whole units (`UdmfText`'s `Coord` writes the new
whole position plus the fraction it was read with). `FlipLines` swaps a two-sided line's
ends and sides together, so the geometry stays and only which sector is
in front changes. Copying sectors keeps each one's `SectorLoops` (its
walls as edges with the sector on the right, chained into loops, the
largest, its outline, first; the others are holes), its inner lines
(`SectorInnerLines`: the sector on both sides, with their values and
sides) and values, the copied sectors sorted largest first; a paste
draws each outline with `DrawSector` at the mouse, gives the new sector
those values, cuts out the holes no other copied sector fills (drawn as
a room and deleted, which leaves one-sided walls facing the sector)
and adds the inner lines back (`AddInnerLine`, which joins their ends
to vertices there or splits the walls they lie on); a hole another
copied sector fills is drawn with that one, later, inside it. The 3D preview (`F5`, `TogglePreview`) is a
`TCastleViewport` over the right of the view (a camera at the mouse,
or the selected thing, at eye height, and a flying walk navigation)
holding a `TDoomMapTransform`; `BuildPreview` writes the map's PWAD
(`RegisterEditedWad`), stacks `edit:/MAP` on the editor's own `Wad`
and has the component build from that `Wad` and `Graphics`
(`UseLoadedWads`: a second `TDoomGraphics` cannot register `doomgfx:`
again), then takes the PWAD off; `LogAction`, which every edit calls,
marks it dirty and `Update` rebuilds it half a second after the last
edit. Clicks and the wheel over it belong to its navigation
(`InPreview`). `Ctrl+O` (`OpenWadFile`) opens a PWAD: the desktop's file
dialog, or in the browser the page's picker (`PageOpenFile('editwad')`,
taken by `PollEditFile` through `PageTakeFile`, both in
`GameSaveStorage` now and shared with the menu); `UseWadFile` finds its
maps from its directory alone (`DoomWad.WadFileMapNames`: a PWAD cannot
be a `TDoomWad` by itself, it has no palette), stacks it on the
editor's `Wad` (it stays there until the WADs are loaded again) and
loads its first map; with several, the map list (`M`, `OpenMapList`,
drawn by `RenderMapList`) shows the file's own maps. Space over the
preview (`PickInPreview`) turns the mouse into a ray
(`TCastleViewport.PositionToRay`) and asks `TDoomEditMap.RayHit`, which
works on the edited data rather than the rendered scene: it sorts the
ray's crossings with every line and walks them from the eye's sector,
meeting the current sector's floor or ceiling between two crossings, a
one-sided wall (middle) or a two-sided line where the ray passes below
the next sector's floor (lower) or above its ceiling (upper); the hit
line's side facing the eye and the part go to `FPickSide` /
`FPickPart`, so `PickerApply` changes only that texture. `O` over
the preview (`StartAlign`) takes the wall the same way, snapshots the
map once (the whole alignment is one undo step) and hides the
preview's navigation (`FPreviewNav.Exists`), so the arrows reach
`AlignKey`: left / right add to / take from the side's X offset (a
bigger one moves the texture left, as in Doom), up / down its Y
offset, Shift by 8; every nudge logs and so rebuilds the preview. In an autotest the demo script drives the editor
(`RunStep`: `VIEW`, `MODE`, `CLICK`, `DRAG`, `DRAW`, `MOUSE`, `KEY`, `TYPE`,
`THING`, `EXPORT`, `GLTF`, `X3D`, `PLAY`, `S`, `W`, `Q`); `PLAY` hands
the rest of the script to the game (`AutoTestDemo`) and the game's
`EDIT` (or the editor key) hands its rest back. In the browser `F2`
calls the page's `castleDoomDownload` (`tools/patch_web_page.py`) with
the PWAD as a binary string; glTF / X3D need files and stay desktop
only.

### Levels as 3D models (`DoomExport`)

`ExportMapGeometry` builds the level's `TDoomGeometry` without the atlas
(`UseTextureAtlas` off for the call, every sector static), so each
`TGeomBatch` is one texture; it gathers the batches of all chunks by
image and opacity (skipping the deep water's collision-only and the
per-sector sky batches), turns the light attribute into vertex colours
(level / 255, walls with Doom's fake contrast of 16, full bright 1) and
writes the textures as PNG beside the model. glTF 2.0 gets one mesh
with a primitive per texture (positions, texture coordinates with v
flipped, colours, 32-bit indices in one `.bin`), unlit materials
(`KHR_materials_unlit`), nearest-texel repeating samplers, `MASK` for
masked textures and `BLEND` for Boom's translucent ones; X3D gets a
`Shape` per texture with an `UnlitMaterial` whose emissive texture is
the image (`TextureProperties` with nearest filtering) and `alphaMode`,
saved by CGE's `SaveNode`. Coordinates are CGE's (Y up, 1 unit = 1
Doom unit). The things a single-player game on skill 3 starts with
(`CollectThings`: no player starts, teleport destinations or invisible
markers) become two crossed double-sided quads each with their front
sprite (rotation 1, mirrored when the sprite says so), placed by its
offsets on the floor (or under the ceiling when hanging) and coloured
by their sector's light: glTF has no billboards. The sky
(`CollectSky`, maps with a sky ceiling) is a 32-sided cylinder around
the map's middle, half its diagonal and 256 units away, from the
lowest floor to 256 above the highest ceiling, the sky texture four
times around at full brightness. The unit test reads both back with
`LoadNode`.

### The engine's inspector

F8 opens Castle Game Engine's inspector in every build (`GameInitialize`
sets `TCastleContainer.InputInspector.Key`; the engine itself registers
the key only in debug builds). What it shows is arranged for it: the
viewport's items are grouped under `Map` (`Chunk<n>_Solid` /
`_Passable`, `LineCollision`, `Sky`), `Things` (each `TDoomActor` is
named `<SPRITE>_<serial>` and publishes `ThingType`, `SpriteName`,
`CurrentFrame`, `ActorState`, `HitPoints`, `IsAwake`, `DoomPositionX/Y/Z`,
`DoomSector`, `ActionName` (the frame's code pointer), `TicsLeft`,
`TargetName` (`player` or another thing's name) and `ReactionTime` for
the properties pane) and `Sprites` (the batch
scenes `SpritesLight<n>[_Bright|_Fuzz]`); the views and their controls
carry names, and `TDoomWorldStatus` (an invisible control in the play
view) publishes the map, tic, player health, armor, position, angle,
kills, items, secrets, thing and sector counts. The demo command
`INSPECTOR` sends F8, so an autotest can screenshot it.

The inspector's F9 "auto-select Transform" picks the monster or barrel
under the mouse (the screen's centre with mouse look): a thing's
invisible collision quad is pickable and transient, so the ray's path
yields the `TDoomActor` itself; the map chunks' `_Passable` scenes (no
precise collisions, so a ray would hit their whole bounding box) are not
pickable. The demo command `SELECT` does the same from the camera
(`TViewPlay.SelectInInspector`, opening the inspector and setting its
`SelectedComponent`), `SELECT:name` picks a thing by name; both log a
`Select:` line with the state, health, action, tics left and target.

`--profile` turns on CGE's `Profiler`: `LoadMapCore` measures `Load
<map> (DoomWorld)` with the stages `Parse map`, `Build geometry` and
`Spawn things` (the engine's own scene and octree work nests inside)
and logs the tree after each load; `PROFILE` in a demo logs the whole
summary. The per-tic costs stay in the `Perf:` / `PerfView:` lines.

`CASTLE_DOOM_LOG=Load,Music` (`GameLogFilter`, desktop) writes
`castle-doom-filtered.log` next to the saves with only those categories
(the word before the first `: `), every warning and the lines that
continue a kept one. It is a copy fed from
`ApplicationProperties.OnLog`: CGE has no log filter, and the generated
`CastleAutoGenerated` unit starts the log before any game unit could
hand `InitializeLog` a filtering stream.

## 16. Platforms: desktop, WebAssembly, CI

The same code builds for Windows, Linux and the browser. `castle-engine
compile --target=web` compiles the Pascal to WebAssembly with FPC's `wasm32`
cross-compiler and a small Pas2js glue program, and packs `data/` into
`castle-doom_data.zip`; `castle-engine-output/web/dist/` is a static site.
Things that differ on the web and shaped the code:

- All loading is synchronous from the in-memory data zip, so `Download()` of
  `castle-data:` and the custom protocols work unchanged.
- Sound uses Web Audio; it needs a user gesture, which the START click is.
- Crash report: the page patch also wraps `console.log` before the
  game's script loads (keeping the last 200 lines) and shows them in an
  overlay (`castle-doom-crash`, with a "Copy report" button using
  `navigator.clipboard`) on the window's error event, which a stopped
  WebAssembly program raises. On the desktop `GameCrash` is the
  `Application.OnException` handler: it keeps the last 100 log lines
  (`ApplicationProperties.OnLog`), writes the report to the log and to
  `crash-report.txt` in the config directory, copies it to the
  clipboard and shows its newest 20 lines in a continue / quit dialog.
- Installable: `pages/manifest.webmanifest` and the icons
  (`tools/make_web_icons.py`) are linked from both pages (the play
  page's link comes from `tools/patch_web_page.py`).
- Offline: `pages/sw.js` is the site's service worker (registered by
  both pages; the play page's registration comes from
  `tools/patch_web_page.py`). It fetches the game's own files on install,
  then serves GETs network first and keeps a copy of each, which it
  returns when the network fails.
- The render resolution option: CGE's page sizes the canvas to the
  display's pixels in a ResizeObserver; `tools/patch_web_page.py` (run by
  the Web workflow on `dist/index.html`) multiplies that by
  `window.castleDoomScale` and adds `castleDoomSetScale(percent)`, which
  `GameSettings.ApplyWindowSettings` calls through JOB. CGE sees the
  smaller drawing buffer and resizes; CSS stretches the canvas back.
  On the desktop `GameSettings.ApplyWindowSettings` also sets the frame
  rate cap (`ApplicationProperties.LimitFPS`) and v-sync, through
  `wglSwapIntervalEXT` or `glXSwapIntervalMESA` / `EXT` (CGE does it only
  on macOS).
  The other video options (`GameSettings`): the camera's horizontal
  field of view, the UI scale (CastleSettings.xml's 1600x900 reference
  size divided by it) and fullscreen (desktop only; the page has its
  own button).
- No threads, so music is rendered on the main thread (a few seconds per
  track); the "Loading" overlay is drawn first.
- Heavy pure-Pascal work is slower: PNG was replaced by TGA for textures.
- The web target needs the generated `castleautogenerated.pas` in the project
  (`castle-engine generate-program`), committed to the repository.
- CGE has no game controller backend for the browser; `GameGamepad` polls
  the Gamepad API through JOB and feeds CGE's explicit backend (section 13).

Android (`castle-engine package --os=android --cpu=aarch64`, in CGE's
Docker image): the same code with OpenGL ES. What differs:
`GameSettings` has no swap interval there (desktop GL only),
`AtlasMipmapsAvailable` asks for ES 3.0, `GameInitialize` turns the
touch controls on for good when `ApplicationProperties.TouchDevice` (CGE
reports real finger indexes, so `TDoomTouchControls` gets multi-touch
through its `Press` / `Motion` / `Release`), Freedoom Phase 2 is in the
APK (no download), file dialogs are not available, and Nuked OPL3 is not
packaged (the FM synthesizer plays). Typing a save name (or the custom
page's seed) asks for the on-screen keyboard: `TDoomMenuScreen` calls
`OnEditingChange` when it starts or stops typing (and on a tap while
typing, since Android's Back closes the keyboard), the views pass that
to `GameTouch.ShowTextKeyboard` / `HideTextKeyboard`, which in touch mode
send CGE's `castle-show-keyboard` / `castle-hide-keyboard` messages to
its Android `keyboard` service (declared in the manifest); the keys it
sends arrive as ordinary key presses (`castle-key-down`). The manifest declares the `Sound`
dependency: CGE adds Android's sound service (OpenAL) only when it sees
sound files in `data/`, and the game's sounds come from the WAD. Only
64-bit ARM is built: FPC 3.2.2's 32-bit ARM code generator emits VFP
immediates (e.g. 1/2048) its assembler rejects.

`.github/workflows/build.yml` packages Windows, Linux and macOS on
GitHub's runners (FPC and CGE from castle-build-ci), the MSI with WiX and
the Android APK and App Bundle (`--package-format=android-app-bundle`) inside the CGE Docker image
(`kambi/castle-engine-cloud-builds-tools:cge-unstable`), and attaches
them to a GitHub Release on `v*` tags (or `release_tag`). `.github/workflows/web.yml` builds FPC's
main branch with the `wasm32-wasip1` cross-compiler and Pas2js from source
(cached by FPC commit), compiles the web target with `wasm-opt` optimization,
and deploys `pages/index.html` plus the game to GitHub Pages. It runs on
every branch and uploads the site as the `web-site` artifact; only `main`
deploys.

---

## 17. Performance notes

- Level load is dominated by texture decoding the first time a texture is
  seen; E1M1 loads in about 100 ms natively (map 2 ms, geometry 70 ms, things
  20 ms).
- Static geometry is one scene with one shape per atlas page (plus the
  switch, scrolling and animated textures); dynamic sectors are small
  scenes. Release builds run at 100+ FPS at 1600x900.
- The 2D queries (sight, monster and missile moves, hitscans, the player's
  crossings and use) ask `TDoomMap`'s line grid for their candidates
  (`LinesInBox`, `LinesNearSegment`): 128-unit cells like Doom's BLOCKMAP,
  built from the vertices at load (a PWAD's own BLOCKMAP lump may be
  missing or broken, so it is not read). A segment visits only the cells
  along it, row by row; the result is a superset in ascending line order,
  so the exact tests and their first-hit rules are unchanged. Each caller
  has its own result buffer (`FLinesSight`, `FLinesMove`...), and the ones
  that run line specials inside their loop take a local list.
- Music rendering is the slowest single step (about 1 s per track natively,
  4x more on the web). Options if needed: lower `SampleRate`, render only the
  first minute, or cache rendered WAVs.

---

## 18. Known gaps and ideas

- DeHackEd (`ApplyDehacked`, before each game's world is made): the
  `DEHACKED` lumps, then `-deh` / `-bex` files, reset and then patch the
  state table (`DoomStates.ResetStates`: "Frame N" sprite, subnumber,
  duration and next; "Pointer N (Frame M)" and BEX `[CODEPTR]` the code
  pointer) and the thing table in place (`ResetThingInfos`; "Thing N" is
  mobjinfo row N - 1: its stats go to `TThingInfo`, its frames, sounds
  and bits to `DoomStates.Mobjs`), `DehMisc`, `DehMaxAmmo` /
  `DehClipAmmo` (pickups give a clip, boxes 5, weapons 2) and `[PARS]`
  (`DehackedParTime`, used by the intermission). Then
  `ApplyStateTable` derives every thing's sequences again. "Weapon N"
  sets a weapon's ammo type and entry frames; projectile rows (things
  this port has no thing for) also take "Speed", "Width", "Height" and
  "Missile damage" (any row). BEX `[SPRITES]` / `[SOUNDS]` renames
  ("TROO = POSS"; sounds without Doom's "DS", as Boom writes them, a
  full lump name or the table's number on the left) go to
  `DoomStates.RenameSprite` / `RenameSound`: the tables keep their
  vanilla names, and `TDoomGraphics.Sprite` / `HasSpriteFrame` and
  `TDoomSounds.Sound` pass the name they are asked for through
  `RenamedSprite` / `RenamedSound` once, so the names in the code (menu
  and intermission sounds, item sprites) follow too and two swapped
  names do not swap back (log `Sound: DSPISTOL plays DSSHOTGN (BEX
  rename)`). Cheats and "Text" sections are counted as not supported.
- The state table (`DoomStates`): `tools/make_states.py` turns
  linuxdoom-1.10's `info.c`, `info.h` and `sounds.h` into
  `doomstates_table.inc` (138 sprite names, 967 states with sprite,
  frame, tics, action and next, 137 mobjinfo rows with their entry
  states, sounds, stats and flags, 109 sound names; `TStateAction` is
  every code pointer). `WalkStates` follows a chain from an entry state
  until S_NULL, a state already seen (`Loop`), another entry state of the
  same thing or a forever state (`Forever`), giving a `TFrameSeq`: per
  frame the sprite, letter, tics, full-bright bit and action.
  `DoomThings.ApplyStateTable` fills each thing's `Seqs[skIdle..skRaise]`
  (and the legacy `IdleFrames`... strings), its sprite, sounds, flags
  (solid, float, ceiling, shadow) and, from the attack code pointer found
  in the missile or melee chain (`AttackAction`), the attack kind, damage
  dice, pellet count and attack sound (`AttackOf`). `TDoomActor.PlayStates`
  plays a sequence with each frame's own tics, sprite and brightness and
  exposes `CurrentAction`; `DoomWorld` dispatches `MonsterAttack`,
  `SpawnMissile`'s projectile, the hitscan pellets and the Arch-vile's
  blast frame on those actions instead of on thing numbers, so a patch
  giving a monster another's code pointer gives it that attack. Walking
  frames now play as vanilla's chains do (each image twice at 3-4 tics),
  the pain frames as the table has them, and muzzle flashes are
  full-bright where the table (or Freedoom's `DEHACKED` lump) marks them.
- No demo playback. The in-game menus (save / load slots) are still drawn by `GameViewPlay`, not by
  `DoomMenu`.
- The built-in FM synth (web, or without the library) approximates the OPL2
  (envelope shapes and the modulation index are estimates, not a
  register-accurate emulation); the OPL3 driver's volume curve is a
  logarithmic approximation of DMX's table.

---

## 19. CGE API index

Where each engine feature is used, as a map for learning the engine:

| CGE feature | Unit | Used for |
|---|---|---|
| `TCastleWindow`, `Application`, `Window.ParseParameters` | GameInitialize | window and command line |
| `TCastleView`, `Container.View`, `WaitForRenderAndCall` | GameViewMenu, GameViewPlay | screens, deferred work |
| `Container.LoadSettings('castle-data:/CastleSettings.xml')` | GameInitialize | UI scaling |
| `Download`, `castle-data:`, `FilenameToUriSafe` | DoomWad | reading WADs from data or user files |
| `TCastleWindow.FileDialog`, `UserConfig` (`CastleConfig`) | GameViewMenu | picking and remembering user WADs |
| `RegisterUrlProtocol`, `TUrlReadEvent` | DoomGraphics, DoomSound, DoomMusic | in-memory assets |
| `TRGBAlphaImage`, `PixelPtr`, `RawPixels` | DoomGraphics, DoomHud | decoding and composing pictures |
| `TImageTextureNode`, `TTexturePropertiesNode`, `magNearest`, `bmClampToEdge` | DoomGraphics | texture nodes |
| `TX3DRootNode`, `TShapeNode`, `TAppearanceNode`, `TUnlitMaterialNode`, `TIndexedTriangleSetNode`, `TCoordinateNode`, `TTextureCoordinateNode`, `TTextureTransformNode`, `AlphaMode` | DoomGeometry, DoomActors | building geometry in code |
| `TCastleScene.Load(RootNode, true)`, `PreciseCollisions`, `Collides`, `Pickable`, `Visible` | DoomGeometry, DoomActors | scenes and collision flags |
| `SetPoint`/`SetColor` on coordinate/colour nodes | DoomGeometry | updating moving sectors in place |
| `TCastleTransform`, `Translation`, `AddBehavior`, `FindBehavior` | DoomActors, DoomSound | things and sound emitters |
| `TCastleScene.BeforeNodesFree`, `KeepExistingBegin` / `FreeIfUnused`, `TAppearanceNode.SetEffects`, `TMFVec3f.Items` / `TMFInt32.Items` + `Changed` | DoomActors | the merged sprite shapes |
| `TCastleViewport`, `Items`, `Camera`, `DynamicBatching` | GameViewPlay | rendering |
| `TCastleCamera.SetView`, `Direction`, `Perspective.FieldOfView/FieldOfViewAxis`, `ProjectionNear` | GameViewPlay | the player's eye |
| `TEffectNode`, `TEffectPartNode` (`PLUG_vertex_eye_space`, `PLUG_fragment_modify`), custom `TSFFloat` / `TSFVec2f` uniform fields, `TFloatVertexAttributeNode`, `AddDestructionNotification` | DoomLighting, DoomGeometry, DoomActors | light diminishing |
| `TCastleWalkNavigation` and its properties, `Input_*.Assign/MakeClear` | GameViewPlay | player movement |
| `TCastleSound`, `SoundEngine.Play`, `TCastleSoundSource`, `SoundEngine.LoopingChannel[0]` | DoomSound, DoomMusic | effects and music |
| `TCastleImageControl` (`Image`, `SmoothScaling`, `Stretch`), `TCastleLabel`, `TCastleRectangleControl`, `TCastleCrosshair`, `TCastleButton`, layout groups, `Anchor` | DoomHud, DoomMenu, GameViewPlay, GameViewMenu | 2D UI |
| `TCastleUserInterface.Press` / `Motion` overrides, `RenderRect`, `InputKey` | DoomMenu, GameViewMenu | menu mouse input, scripted menu keys |
| `Container.Pressed`, `Container.MousePressed`, `TInputPressRelease.IsKey/IsMouseButton/MouseWheelScroll` | GameViewPlay | input |
| `UrlSaveStream`, `Download`, `castle-config:` | GameSaveStorage | writing and reading save games (desktop) |
| JOB (`Job.Js`, `CastleInternalJobWeb.JSWindow`, `ReadJSPropertyObject`, `InvokeJSValueResult`, `InvokeJSNoResult`) | GameSaveStorage | `localStorage` saves on the web |
| `Controllers`, `TGameController.AxisLeft/AxisRightTrigger/InternalPressedToReport`, `TExplicitControllerManagerBackend.SetCount/SetAxis*/SetButton`, `ApplicationProperties.OnUpdate`, JOB `ReadJSPropertyValue` / `InvokeJSTypeOf` | GameGamepad | gamepads; the browser's Gamepad API fed into CGE |
| FPC `fpjson` / `jsonparser` (`TJSONObject`, `GetJSON`) | doomworld_save.inc, GameViewPlay | save game format |
| `TCastleUserInterface.Render`, `DrawPrimitive2D`, `DrawRectangle`, `RenderRect` | DoomAutomap | immediate-mode 2D drawing |
| `Container.Fps`, `WritelnLog`, `WritelnWarning`, `Application.MainWindow.SaveScreen` | GameViewPlay, everywhere | diagnostics and screenshots |
| `TCastleContainer.InputInspector.Key`, `Container.EventPress(InputKey(...))`, component `Name`s, `published` properties on `TCastleTransform` / `TCastleUserInterface` descendants | GameInitialize, DoomWorld, DoomActors, GameViewPlay | the F8 inspector in every build and what it shows |
| `TGLRenderToTexture` (`tbNone`), `Container.RenderControl`, `SaveScreen_NoFlush`, `TDrawableImage.Draw(ScreenRect, ImageRect)`, `TCastleUserInterface.Render` / `RenderRect` | GameViewPlay, DoomWipe | the screen melt (off-screen capture works under WebGL) |
| `castle-engine compile/package/generate-program`, `--target=web` | CI | builds |


Debug drawing (`gamedebugdraw.pas`): a `Debug` transform under the
viewport's Items holds four line scenes (`TLineSetNode` in `lmPair`
mode, unlit, `RenderLayer := rlFront` so the map never hides them, not
pickable, no collisions): `DebugSubsectors` (each subsector's polygon
at its floor, built once per map), `DebugBlocking` (one-sided and
`ML_BLOCKING` lines at floor and ceiling), `DebugActors` (every live
actor's radius x height box, rebuilt each frame while shown) and
`DebugShots` (`TDoomWorld.ShotTrail`, the player's last 16 hitscans).
They start hidden; the inspector's Exists checkboxes or the `DEBUG:...`
demo command show them.