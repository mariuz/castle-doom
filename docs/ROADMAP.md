# Roadmap: what is still missing

Status as of October 2026. Each item says what is missing, why it matters,
where it would go in the code, and a rough size (S = hours, M = a day,
L = several days). Items inside a section are in suggested order.

## Done since the first release

- ACS's built-in functions (`CALLFUNC`): their numbers come from
  GZDoom's `p_acs.cpp` (`tools/make_acs_pcodes.py`'s third argument,
  `Acsf*` in `doomacs_pcodes.inc`); `TAcsVM.CallFunc` runs the named
  script actions (`ACS_NamedExecute`, `...Always`, `...WithResult`,
  `...Locked...`, `...Suspend`, `...Terminate`), the maths (`Sqrt`,
  `FixedSqrt`, `VectorLength`, `Floor`, `Round`, `Ceil`), strings
  (`strcmp`, `stricmp`, `StrLeft`, `StrRight`, `StrMid`, `GetChar`),
  things (`CheckSight`, `UniqueTID`, `IsTIDUsed`, `GetActorVelX/Y/Z`,
  `DamageActor`, `SpawnForced`, `SpawnSpotForced`,
  `SpawnSpotFacingForced`), `GetWeapon` and `PlaySound`; the others
  are logged once and return 0. `acs.wad`'s `ACS_FUNC` lump (from
  `tools/make_acs.py`'s `functions_program`) is checked by `TestAcs`.

- UDMF, the rest (more): the slope things 9500-9503 (`BuildSlopes`),
  the returning platforms (`Plat_UpWaitDownStay`,
  `Plat_UpNearestWaitDownStay`, `Plat_DownByValue`, `Plat_UpByValue`
  as `UdmfPlat*` lifts) and named ACS scripts (the `SNAM` chunk:
  numbers -1, -2...; `TAcsModule.NamedScript`; a UDMF line's
  `arg0str`, `TDoomMap.LineArg0Str`; `SCRIPTWAITNAMED`).
  `udmf-slopes.wad` and `udmf-things.wad` cover them.

- Polyobjects, the rest: their sound sequences (StartLine's arg2,
  ExplicitLine's arg3: SNDSEQ's door sequence of that number, its
  logical sounds named by SNDINFO; `DoomSoundSeq`, read when a map has
  polyobjects: log `Sound: SNDSEQ: 1 sequences, SNDINFO: 2 sounds` and
  `polyobject 1: PolyStone starts (DSSTNMOV)`; a repeating sound plays
  once) and their walls redrawn when the sector they stand in changes
  (`TDoomGeometry.SectorChanged`). `udmf-poly.wad` has a SNDINFO and a
  SNDSEQ; unit test `TestSoundSeq`.

- MBF21, stage 1: the compatibility switch (`-complevel 21`, a
  `COMPLVL` lump, an MBF21 patch; `Mbf21Compat`), binary maps' line
  bits 0x1000 / 0x2000 (block land monsters, block players), DeHackEd's
  MBF21 thing fields (groups, melee range, fast speed) and bits (radius
  damage, boss immunity, missile range and chance, low gravity, boss
  deaths) in the world. `tools/make_mbf21_wad.py`, `mbf21.deh`;
  autotests `mbf21-lines`, `mbf21-boss`, unit test `TestMbf21`. Left:
  the code pointers and frame arguments (`Args1..8`, A_SpawnObject,
  A_MonsterProjectile, the A_Jump* family...), which need monsters to
  follow state numbers instead of walked sequences, and the RIP,
  LONGMELEE, NOTHRESHOLD and FULLVOLSOUNDS bits.

- MBF's friends: MF_FRIEND (`MobjFlagFriend`; DeHackEd's `FRIEND`
  bit, the THINGS flag 128 unless 256 marks junk flags, UDMF's
  `friend`). `TicFriend` / `FindEnemyFor`: a friend goes for the
  nearest hostile monster it sees within 2048 (every 10 tics), and with
  none wakes on seeing the player and walks back to within 128 of
  them; hostile monsters of its own species turn on it and its
  missiles hit them (`ProjectileImmune`); friends and their missiles
  never hurt the player (`FriendSource` in `DamagePlayer` and the
  missiles' player check), never turn on the player or on each other,
  are skipped by the player's autoaim and do not count as kills. The
  demo cheat `FRIEND:type:dist` spawns one. Autotest `friends`
  (golden). Helper dogs: thing 888 with MBF's rows after vanilla's in
  the state table (`tools/make_states.py`: TNT1, the dog's 31 states,
  its five sounds, MT_PUSH / MT_PULL / MT_DOGS), `-dogs N` spawning
  them at the other players' starts (`SpawnHelperDog`; autotest
  `helper-dogs`); hostile monsters that see no player go for a friend
  they see (`LookForFriend`; `tools/testdata/dogs.wad` with generated
  DOGS sprites and sounds, autotest `dogs` with goldens). Left: monster
  backing (done, see below), MBF's dog jumping across gaps.

- Finale wipes (`TDoomFinale.WipeRequest` / `WipeStarted`,
  `TViewPlay.FinaleWipe`, `TDoomWipe`'s `wkCrossfade` / `wkBurn`): the
  story text melts into the end picture, bunny or cast like vanilla,
  and an intermission's `Wiper` gives its `WipeType` (Melt, Crossfade,
  Burn; ZDoom's fire burn is a cell dissolve here). Autotest
  `intermission` (goldens mid-melt, mid-crossfade and mid-burn).

- Doom's sound channels (`DoomSound`'s `FreeChannel`, S_getChannel):
  eight at most, one per origin (the player's own sounds through
  `PlayOwn`, an emitter's), a busy set losing its first sound of no
  better priority (sounds.c's table, generated into
  `VanillaSoundPriorities`), each channel busy for its DMX length in
  game time. Autotest `sound-channels`, unit test `TestSoundChannels`.

- Screen wipe options: Melt, Crossfade, Burn or none (ZDoom's
  `wipetype`) on Options -> Video -> SCREEN WIPE and in `settings.json`
  (`wipe`); Doom's own wipes (level end, next map, finales' story
  texts) follow it, a MAPINFO `Wiper` keeps its kind unless wipes are
  off (`TViewPlay.BeginWipe`, `DoomFinale.DefaultWipeRequest`).
  Autotests `wipe-options`, `wipe-menu` (goldens), unit test
  `TestWipeStyles`.

- Sound options: the channel count (1..32) and Doom 1.2's random pitch
  shifts on the F4 page and in `settings.json` (`DoomSound.DoomPitch`,
  `TViewPlay.SetSoundOptions`). Autotests `sound-options` (golden),
  `sound-options-menu` (golden), unit test `TestSoundChannels`.

- The ghost's time on the intermission screen: the race's result
  (`DoomDemo.GhostResultLine`) under PAR beside the best time
  (`TDoomIntermission.Start`'s `GhostLine`). The `ghost` autotest's
  third screenshot (golden), unit test `TestDemoFile`.

- Sound options, the rest: a stereo / mono / reversed switch
  (`DoomSound.StereoSeparation`, `Settings.Stereo`, the F4 page's
  STEREO row) and the title screen's Options panel row for channels,
  pitch shifts and stereo (`TViewMenu.ApplySoundOptions`). Autotests
  `sound-stereo`, `options-sound` (golden), `sound-options-menu`
  (golden), unit test `TestSoundChannels`.

- The weapons' select / deselect / ready chains from the state table
  (`TDoomWorld.StepWeaponSwitch`, `SetReadyFrame`): DeHackEd's "Select
  frame", "Deselect frame" and "Bobbing frame" chains give the sprites
  and timing of a weapon change (A_Lower / A_Raise move 6 pixels each
  time they run) and the frames at rest (the chainsaw's SAWG C / D from
  the table). `tools/testdata/weaponswitch.deh`; autotests
  `weapon-switch` (goldens), `weapon-switch-vanilla`, unit test
  `TestWeaponChains`.

- The ready frames' code pointers (`TDoomWorld.RunReadyFrame`): the
  chainsaw's idle DSSAWIDL from A_WeaponReady in S_SAW, and DeHackEd
  ready frames with other pointers (A_WeaponSound, flashes, attacks)
  run when the frame starts.
  `tools/testdata/weaponready.deh`; autotests `weapon-ready` (goldens),
  `weapon-ready-vanilla`, unit test `TestWeaponChains`.

- Weapon lights at rest and ready-frame jumps (`TDoomWorld.SetReadyFrame`,
  `ReadyJumpTo`): A_Light1 / A_Light2 on ready frames light the view
  at rest; A_ReFire there fires while the trigger is held; MBF21's
  A_WeaponJump, A_CheckAmmo and A_RefireTo move the ready frames to
  their state (a fidget chain that returns to the ready state, or the
  attack), kept in saves. `tools/testdata/readyjump.deh`; autotest
  `weapon-ready-jumps` (goldens), unit test `TestWeaponChains`.

- MAPINFO's `intermission` blocks (`DoomMapInfo.ReadIntermission`,
  `TDoomFinale`'s `fsSequence`): Image, TextScreen, Scroller, Fader,
  Wiper, GotoTitle and Cast actions with backgrounds (patches or tiled
  flats), draws, music, sounds, times (seconds, negative tics, none =
  a key), typed texts from strings, lumps or LANGUAGE, scroll
  directions and delays, fades and `Link`; `next = EndSequence,
  "Name"` after a map (and `EndTitle`); Doom's own `Inter_*` names
  fall back to the vanilla endings. `tools/make_intermission_wad.py`;
  autotests `intermission` (goldens), `intermission-vanilla`, unit test
  `TestIntermission`. `Wiper` melts, crossfades or burns (see below). Left:
  `TextColor` / `TextDelay`, the cast's own members.

- Doom's sound falloff (`S_AdjustSoundParams`, `DoomSound`'s
  `DoomSoundParams`): full volume within 160 units of Doom's
  approximate distance, linear to silence at 1200 (not started beyond,
  stopped when the emitter leaves the range), at least 15 / 127 and
  never cut on the eighth maps, 0.75 stereo separation; each sound
  plays through a channel transform kept beside the listener, so the
  engine's distance model and panning do not change it, and one
  emitter plays one sound at a time. Demo `SOUNDLOG`; autotests
  `sound-falloff`, `sound-falloff-boss`, unit test `TestSoundFalloff`.
  Left: Doom's eight-channel limit with its priorities.

- BEX renaming: DeHackEd's `[SPRITES]` and `[SOUNDS]` sections
  (`DoomDehacked`'s `BexRename`) rename vanilla sprite prefixes (four
  characters) and sound lumps (Boom's names without "DS"; a full lump
  name or the table's number also works), kept in `DoomStates`
  (`RenameSprite`, `RenamedSprite`...) and applied where the WAD is
  read (`TDoomGraphics.Sprite`, `TDoomSounds.Sound`), so every thing,
  weapon and menu sound follows. Autotest `bex-rename` (golden: the
  imp drawn as a zombieman; the pistol and shotgun swap sounds), unit
  test `TestBexRenames`.

- MBF's smarter moves (P_SmartMove; on by default as in MBF,
  `--no-smart-moves` turns them off; world state, saved as
  `smartMoves`, the demo command `SMARTMOVES` toggles it): a monster on a
  lift (a moving lift floor, or a lift / floor-to-lowest line tagging
  its sector: `SectorIsLift`, P_IsOnLift's list) whose target stands in
  a sector of the same tag takes back a step off the lift 230 times in
  256; a step that puts it under a moving ceiling or crusher it was not
  under (`UnderDamage`, its own sector only) is taken back always when
  that comes down, 200 times in 256 when it goes up; the next try picks
  another direction. Helper dogs (888) following their side within 144
  may drop ledges up to 128 (`FDropoffLimit`, 235 times in 256), and do
  not stop at 128 from the player while such a ledge is 16 ahead
  (`DogAtLedge`, since our monsters do not keep walking a direction the
  way MBF's do). Log `SmartMove: ...`; autotests `smart-moves-lift`,
  `smart-moves-crusher` (E1M1's lift made a crusher by `LINE:593:25`),
  `smart-moves-dog` (line 164's 64-unit ledge, and smart moves off).

- Boom specials, the last one: an upper wall between two sky sectors
  is skipped (Doom's sky hack), so the higher sector's sky plane comes
  down to the lower ceiling there; when that sector has a sky of its
  own (per-sector skies), `EmitLineSide` now draws the gap in it (a
  quad in its `SkyBatch`) instead of leaving the cylinder's sky (log
  `Geometry: E1M1: 1 sky gaps between sky sectors drawn in their own
  sky`; `skies.wad`'s sector 29 next to sector 40, autotest
  `sector-skies`'s third golden).

- TERRAIN, the rest: footsteps (GZDoom's `MakeFootsteps`):
  `stepsounds`, else `leftstepsounds` / `rightstepsounds` in turn, every
  `walkingsteptime` / `runningsteptime` (seconds, as tics; faster than 12
  units a tic is running) while the player moves on the floor, each step
  with a small splash that alerts nobody (`SplashOf`'s `Alert`);
  `stepvolume` is read (the sound player has no volume per sound yet),
  `stepdistance` is not used. `damagetype` shows in the hurt log (the
  player has no damage factors to apply it to). A dropped item lands at
  once (vanilla's ONFLOORZ) and splashes on a splashing floor, like
  ZDoom's tossed items landing. `terrain.wad`'s ice and water have
  steps (DSPSTOP / DSSWTCHN, DSPLASMA) and the water damage type Slime;
  autotest `terrain-steps`, unit test `TestTerrain`.

- MBF's monster backing (`-monster-backing`, off by default as in
  MBF's `monster_backing`; world state, saved, the demo command
  `BACKING` toggles it): a monster with a missile attack (not a lost
  soul) steps away from its target instead of towards it when that
  fights in melee only and is within 128, or is the player within 192
  holding a FLEEMELEE weapon (the fist and the chainsaw by default;
  `TDoomWorld.BacksAway`, P_NewChaseDir's check); friends do not back
  from friends and already keep within 128 of the player (`TicFriend`).
  Log `Backing: TROO at (...) backs away from ...`; autotests
  `monster-backing` (the fist, and the switch saved and turned off),
  `monster-backing-friend` (a friendly imp and a demon).

- Boom specials, the rest (colormaps, sky offsets): deep water's
  colormaps remap the palette like Boom's fullcolormap: TDoomGraphics
  stacks COLORMAP and every other colormap of the WADs (the lumps
  between C_START and C_END, and colormap-sized lumps; `ColormapBlock`)
  in the colormap lookup image, 64 rows each, and the shaders' row
  `doom_colormap_base` picks the one the view is in
  (`TDoomLighting.ColormapBlock`, set by the play view from the world's
  `ColormapName`; invulnerability keeps COLORMAP's row 32); the weapon
  sprite is lit through it too (`ColormapCopy`'s block), and the screen
  tint stays only without palette mapping (`PALMAP`) and for 3D-floor
  water. A sky transfer line's front side offsets act like Boom's
  r_plane.c: X turns the sky by X / 65536 of a turn, Y puts texture row
  Y - 28 at the horizon (`SkyOffsetOf` / `SkyMidOf`; the cylinder is
  turned and its rows moved, a per-sector sky's shader gets
  `doom_sky_offset` / `doom_sky_mid`). `water.wad`'s WATERMAP has 32
  light levels now; `skies-offset.wad` (`tools/make_skies_wad.py`),
  autotest `sky-offsets` (goldens), unit tests `TestDeepWater`,
  `TestSectorSkies`.

- 3D floors, the rest (splashes, sound): falling into a swimmable
  slab's water splashes with the TERRAIN of its top flat (the control
  sector's ceiling flat; `TDoomMap.WaterSurfaceCrossed`,
  `TDoomWorld.WaterSlabSplash`: the player, monsters falling and
  missiles going in, which fly on; no floor splash under such water),
  and a shot's sound does not pass a line whose opening solid slabs
  fill (`TDoomMap.SlabsCloseLine`, at the line's middle; log `Noise:
  ...; line openings closed by 3D floors: N`). Test map
  `udmf-3dfloor5.wad` (water in the pit east of E1M1's lift, TERRAIN's
  Water on FWATER1, a slab filling the corridor east of the start
  room), autotest `3d-water-splash` (goldens), unit test
  `Test3dWaterSplash`.

- MBF21, the bits left: DeHackEd's "MBF21 Bits" on any mobjinfo row
  (`DoomStates.MobjMbf21Bits`, copied to the projectiles' infos by
  `SyncProjectileInfos`); RIP (a missile goes through bodies, hurting
  each (2..5) x damage every tic it passes, `RipLog`), LONGMELEE and the
  revenant (no missile within 196; the revenant also counts half the
  distance), Doom's threshold (`TDoomActor.Threshold`: 100 tics after
  turning on an attacker, counted down by the chase; the Arch-vile and
  NOTHRESHOLD have none; nobody turns on an Arch-vile; saved),
  full-volume sight and death sounds (`PlayThingSound`: the spider, the
  cyberdemon, FULLVOLSOUNDS). Weapons: MBF21's default bits
  (`ResetStates`), P_GiveAmmo's switch away from an AUTOSWITCHFROM
  weapon (`AmmoAutoSwitch`, vanilla's fist / pistol rule) and, with
  MBF21 on (`WeaponHasBit`), NOAUTOSWITCHTO, NOTHRUST and NOAUTOFIRE
  (`FNoAutofire` until the trigger is let go). The harness takes
  `!regex` for a line that must not appear. `mbf21bits.deh`; autotests
  `mbf21-bits`, `mbf21-rip`, unit test `TestMbf21`. Left: the
  projectiles' other MBF21 thing fields (groups); FLEEMELEE acts with
  MBF's monster backing (see above).

- Projectiles with state frames: a missile plays its spawn state's
  frames from the state table (`EffectFlySeqs`, filled by
  `SyncProjectileInfos`; `TDoomWorld.StartFlyFrames` on its first tic),
  so its code pointers run through `Mbf21FrameAction`: vanilla's
  `A_Tracer` (every fourth tic a puff and a turn of up to 16.875
  degrees towards the tracer, the climb nudged by 1/8; the revenant's
  2-tic frames meet those tics only when fired on an even tic, so half
  the rockets home, like vanilla's) and MBF21's `A_SeekTracer`,
  `A_SpawnObject`... on missiles. Every monster missile gets its
  shooter's target as tracer (`SpawnMissileOf`). `mbf21missile.deh`;
  autotests `revenant-tracer` (golden), `mbf21-missiles`, unit test
  `TestMbf21`. Left: player missiles' tracers (A_WeaponProjectile's
  autoaim target) and the death frames' pointers.

- MBF21, the weapons: the ten weapon pointers on the attack frames
  (`TDoomWorld.Mbf21WeaponAction`, arguments from the frame's state:
  `RunWeaponFrame` passes `TFrameSeq.ActionStates`); jumps
  (`A_WeaponJump`, `A_CheckAmmo`, `A_RefireTo`) replace the attack
  frames playing (`FCurWeaponSeq`, `JumpWeapon`: the chain from the
  state up to the ready / raise / lower state, whose own states end the
  attack), `A_GunFlashTo` the flash playing (`FCurFlashSeq`);
  `A_RefireTo` reads the trigger (`Player.FireHeld`, set by every
  `DoFireWeapon`, cleared by `ReleaseFire`, so demos replay it); ammo
  per shot (`AmmoCost`, DeHackEd's `Ammo per shot`, also for vanilla
  pointers) and the weapons' `MBF21 Bits` (`SILENT`: no noise alert).
  Autotests release fire after a script step only while no pad fire is
  held (`PADDOWN:RT` holds the trigger through the tics).
  `mbf21weapon.deh`; autotest `mbf21-weapons`, unit test `TestMbf21`.
  Left: NOTHRUST, NOAUTOFIRE, FLEEMELEE and the auto-switch bits.

- TERRAIN lumps (`DoomTerrain`, `TDoomWorld.LoadTerrain`): ZDoom's
  splash / terrain / floor / defaultterrain definitions (`ifdoom` read,
  other games' blocks skipped, `modify`, later lumps override). By
  sector floor flat (`SectorTerrain`, cached until the flat changes):
  splashes where the player lands (a fall or a step down, not a
  lowering floor), monsters step down and missiles hit the floor
  (`TerrainSplash`: small for missiles and light things, else a base
  and a chunk thrown up; ZDoom's splash classes drawn with their
  SPSH / LVAS / SLDG sprites, a puff without them; sounds through
  SNDINFO; the player's alert monsters unless `noalert`); footclip
  (monsters drawn lower, `TDoomActor.FootClip`; the player's eye,
  `PlayerFootClip`); damage (every `damagetimemask` + 1 tics, or on
  landing, a radiation suit protecting with `allowprotection`) and
  friction (`TerrainFriction`, where the sector has no Boom friction).
  `tools/make_terrain_wad.py` (a 16-deep FWATER1 pool in E1M1's
  corridor 141, generated SPSH sprites); autotest `terrain` (golden),
  unit test `TestTerrain`. (Splashes on 3D-floor water, footsteps,
  damage types and dropped items are done, see above.)

- MBF21, stage 3a: the jumps on the walked sequences
  (`TDoomWorld.JumpToState`): a jump plays the thing's chain from the
  target state (`WalkStates` up to the next entry state) in the AI
  state of the chain holding it (`DoomStates.ChainReaches`: walking,
  attacking, in pain; a jump to the missile state attacks), else in
  the current one, and back to the thing's own frames when it ends;
  S_NULL removes the thing. `A_JumpIfHealthBelow`,
  `A_JumpIfTargetInSight`, `A_JumpIfTargetCloser`, the tracer jumps,
  `A_JumpIfFlagsSet`; `A_AddFlags` / `A_RemoveFlags` on the actor's own
  `Flags` / `Flags2` (MF_SHADOW, MF_TRANSLUCENT and MF_SOLID shown,
  the MBF21 bits read from the actor); `A_HealChase` (any monster
  raises corpses with its heal state and sound); `A_FindTracer` (the
  player within range and view), `A_ClearTracer`, `A_SeekTracer`
  (turns the thing; a missile's flight with it). Saves keep the flags,
  the tracer and the frames' argument states. `mbf21jump.deh` (Keen's
  states as free frames); autotests `mbf21-jumps` (golden),
  `mbf21-heal`, unit test `TestMbf21`. Left: the weapon pointers, the
  attack chains entered mid-way (their frames play, the attack does
  not), missiles' own frames (`A_SeekTracer` on a missile, vanilla's
  `A_Tracer`), RIP, LONGMELEE, NOTHRESHOLD and FULLVOLSOUNDS.

- MBF21, stage 2b: per-frame code pointers run as an actor enters a
  frame (`TDoomActor.FrameEntered`, `TDoomWorld.Mbf21FrameAction`):
  `A_SpawnObject`, `A_RadiusDamage`, `A_NoiseAlert`; `mbf21.deh`'s
  zombieman death spawns an imp whose death hurts around it (autotest
  `mbf21-frames`, unit test `TestMbf21`).

- MBF21, stage 2a: DeHackEd frame arguments (`Args1..8`,
  `DoomStates.StateArgs` / `StateArg`), every MBF21 code pointer name
  (`tools/make_states.py`'s `MBF21_ACTIONS`), and the three monster
  attacks run with their arguments (`TDoomWorld.Mbf21Attack`,
  `SpawnMissileOf`; the attack's state is `TThingInfo.AttackState`).
  `mbf21.deh` gives the zombieman rockets, the imp bullets and the demon
  a fixed bite; autotest `mbf21-attacks`, unit test `TestMbf21`.

- 3D floors, vertex heights: a slab's top or bottom follows its
  control sector's planes, so a triangular control sector with
  `zceiling` / `zfloor` on its vertices (`BuildSlopes`) gives a sloped
  slab the player walks up; test map `udmf-3dfloor4.wad`, autotest
  `3d-vertex-heights` (golden), unit test `Test3dWater`.

- Line blocking flags: ZDoom's blockplayers, blockeverything,
  blockprojectiles, blockhitscan, blocksight and blockuse (UDMF; the
  Hexen format's 0x4000 / 0x8000) honoured by the player's collision,
  monster moves, missiles, hitscans and autoaim, sight and use
  (`ML_BLOCKPLAYERS`...). Test map `udmf-block.wad`, autotest
  `line-blocking`, unit test `TestLineBlocking`. Left: MBF21's
  binary-map bits (block land monsters 0x1000, block players 0x2000)
  behind a compatibility switch.

- Map editor, UDMF fields: the properties panel (`E`) edits the
  fields UDMF maps keep as text: line arg1..arg4, ids and activation
  flags (Hexen-special namespaces), thing ids, heights, specials and
  arguments, sector light / fade colours (hex), plane light and
  rotation (`TViewEdit.UdmfPropText`, `UdmfFieldText` /
  `SetUdmfFieldText`); fractional vertices keep their fraction when
  moved. Autotest `editor-udmf-fields` (goldens), unit test
  `TestEditUdmf`. Then the rest: line alpha, the front side's per-part
  offsets (top, middle, bottom) and middle scaling (kept in the side's
  UDMF text, `TUdmfProp.OnSide`), fractions typed with a dot and
  string fields (`arg0str`, the script name) in the panel; values are
  handled as text (`UdmfPropText`, `UdmfValueOf`). Then the back
  side's per-part offsets and scales and the front's top / bottom
  scaling (`TUdmfProp.Side`: -1 the record, 0 / 1 the front / back
  side's text; appended after the original nine so scripts keep their
  places), texture names typed in the panel (lines: both sides' upper,
  middle and lower; sectors: the flats; at the end of the list, any
  map format, checked against the WADs' names: `TexField`,
  `SetTexProp`) and a panel that scrolls around the chosen field
  (`RenderProps`). Autotest `editor-sides` (goldens).

- Hexen-format maps: the binary format with a `BEHAVIOR` lump
  (16-byte linedefs, 20-byte things) read by `TDoomMap.LoadLumps`
  into the UDMF loader's records (`ApplyHexenLine`, `HexenActivation`,
  `HexenLineId`), so scripts, polyobjects, thing ids and actions work;
  binary maps without nodes get them built; the map editor reads them
  as `zdoom` UDMF (`HexenMapToUdmf`) and saves them as UDMF.
  `tools/make_hexen_wad.py` writes `hexen.wad` (E1M1 from
  udmf-things.wad's TEXTMAP with E1M1's nodes, E1M2 the polyobjects
  without nodes); autotests `hexen-format`, `hexen-poly`,
  `editor-hexen` with goldens, unit test `TestHexenFormat`. Left:
  ZDoom's extra Hexen-format line flags (`blockplayers`,
  `blockeverything` are kept by the editor, not used by the game) and
  `Line_SetIdentification`'s more flags.

- 3D floors (UDMF, stage 3): slabs follow sloped control sectors
  (`TDoomMap.SlabTop` / `SlabBottom` read the control's plane wherever
  a height is needed: the drawn faces and sides, `FloorAtZ`,
  `SlabHit`); a slab casts its control sector's light down to its top
  unless its flags have bit 1 (`LightBelow`, `LightAt`): the target's
  floor, the parts of walls under it (`EmitWall` splits a wall at the
  slab's top, `FWallSec`) and things there (`LightActor`); swimmable
  slabs (type 2, `Swimmable`, `WaterSlabAt`) tint the view while the
  eye is in them and make the player swim while the feet are
  (`TDoomWorld.Swimming`: the view turns gravity off and moves where it
  looks, floating with the feet 8 under the surface, `SwimSurface`).
  Test map `udmf-3dfloor2.wad`, unit test `Test3dWater`, autotest
  `3d-water` (goldens).

- 3D floors, the rest (part): the water's view tint takes the control
  sector's `fadecolor` (or `lightcolor`); things in water sink slowly
  (`TDoomWorld.InWater` / `WaterFall`, after GZDoom: an eighth of the
  gravity, sinking speed 0.5, corpses a third); slabs with type bit 4
  are drawn from inside too (`TFloor3D.RenderInside`). Test map
  `udmf-3dfloor3.wad` (green water drawn from inside, a falling imp
  ball fired in it), autotest `3d-water-inside` (goldens), unit test
  `Test3dWater`. (Vertex heights, splashes and sound are done, see
  above.)

- Polyobjects (UDMF, stage 1): `TDoomMap.BuildPolyobjs` gathers each
  polyobject's lines (`Polyobj_StartLine`'s loop of joined lines or the
  numbered `Polyobj_ExplicitLine` ones, taken out of the translated
  specials), finds its anchor (9300) and start spot (9301 plain, 9302
  crushing, 9303 hurting) by their angle, and keeps its vertices
  relative to the anchor (`Polyobjs`, `PolyOfLine`). `PlacePolyobj` puts
  them at X, Y turned by Angle; the lines' sides belong to the spot's
  sector, which `ComputeDynamicSectors` makes dynamic, so its chunk
  redraws them as they move. The line grid leaves them out and
  `LinesInBox` / `LinesNearSegment` always add them (still in ascending
  order), so moves, sight, shots and missiles meet them where they are.
  Hexen's 2, 3, 4, 6, 7, 8 and 90-93 become `UdmfPoly*` actions run by
  `TDoomWorld.PolyAction` / `TicPolys` (`TPolyMove`: turning, moving,
  sliding and swinging doors with their wait and way back, the OR_
  ones taking over a moving polyobject); `TryPlacePoly` refuses a step
  that would touch the player or a solid thing (3 damage a tic when it
  crushes or hurts). ACS's `PolyWait` waits (`asPolyWait`, the host's
  `PolyBusy`); saves keep `polyobjs` and `polyMoves`. Test map
  `udmf-poly.wad` (a slab placed in E1M1's start room, three west-wall
  lines), unit test `TestPolyobjs`, autotest `polyobjects` (goldens).
  Stage 2: mirrors (StartLine's arg1, ExplicitLine's arg2: the mirror
  turns the other way and moves the opposite way, `FPolyMirrorDepth`
  stops loops), `Polyobj_MoveToSpot` / `OR_MoveToSpot` (86, 59: straight
  to a thing or map spot by id), things in the way thrust out along the
  touching wall's outward side (`PlayerPushVX` / an actor's velocity)
  as they stop the step, walls in the heights and light of the sector
  the anchor point is in now (`CurSector`, set by `PlacePolyobj`) and
  start / stop sounds from the polyobject's place (`PolySound`: doors
  `DSDOROPN` / `DSDORCLS`, the rest `DSPSTART` / `DSPSTOP`). The
  movers reset with the map. `udmf-poly.wad` gained polyobject 2
  mirroring 1 and a map spot (autotest `polyobjects`, unit test
  `TestPolyobjs`).

- The map editor on UDMF maps: `TDoomEditMap.LoadFromWad` reads a
  TEXTMAP (`LoadUdmf`, DoomUdmf's parser, which now remembers quoted
  values) into the same records: Doom's flag bits from UDMF's line and
  thing booleans, a line's Tag from arg0 in Hexen-special namespaces
  (`HexenNamespace`; the panel says "Arg 0") or from its id, heights
  and coordinates rounded (`RoundedVertices`; an unmoved vertex keeps
  its written fraction, `XText` / `YText`). Every other assignment stays
  as text on its record (`Udmf`) and `WriteLumps` writes TEXTMAP
  (`UdmfText`), the map's BEHAVIOR unchanged and ENDMAP; ports build
  the nodes. `MakeDoor` makes `Door_Raise` in Hexen namespaces. Unit
  test `TestEditUdmf` (three namespaces read, edited, written and read
  back by DoomMap), autotest `editor-udmf` (a raised room, arg0, the
  exported TEXTMAP checked, a play-test running the scripts).

- Thing specials (UDMF): a thing's `special` and `arg0..4`
  (`TDoomThing.Special`, `TDoomActor.ThingSpecial` / `ThingArgs`, saved
  as `thingSpecial`) run once through `TDoomWorld.RunThingSpecial` when
  a monster dies (`KillActor`) or an item is picked up
  (`CheckPickups`): `RunHexenSpecial`, what scripts' line actions use,
  on a borrowed line, ACS_* actions included. `udmf-things.wad` gives
  E1M1's imp 81 and shells 110 `Light_ChangeToValue` (unit test
  `TestThingSpecials`, autotest `thing-specials`).

- ACS libraries: `TAcsVM` holds several modules (`TAcsLoaded`: the
  map's BEHAVIOR first, then libraries from its `LOAD` chunk and the
  WADs' `LOADACS` lumps, found by lump name through
  `TAcsHost.LibraryData`; up to 15). `Link` points imported map
  variables and arrays (`MIMP`, `AIMP`) at the exporting module's
  (`MEXP`) and imported functions (`FUNC` entries without an address)
  at the library's of the same name (`FNAM`); a running script keeps the
  module its code comes from (`Module`, saved with its frames'
  modules). Library strings carry the module number in their high 16
  bits (`TAGSTRING`, `MSTR`, `ASTR`, `ATAG`; direct p-codes take the
  running module's), named scripts are numbered across all modules,
  script numbers find the map's first. Every module's open scripts run
  at the level start; a map without BEHAVIOR still runs its LOADACS
  libraries. Saves keep each library's variables (`libraries`). Test
  map `udmf-acslib.wad` (`tools/make_acs.py`'s library programs), unit
  test `TestAcsLibraries`, autotest `acs-libraries`.

- UDMF, the rest (more): `Thing_Projectile` / `Thing_ProjectileGravity`
  (`UdmfThingProjectile*`: Doom's projectiles by ZDoom spawn number from
  each thing or map spot with the id, at the spot's height, with the
  given byte angle and speeds in eighths; `TDoomWorld.SpawnProjectile`,
  `TDoomActor.MissileGravity` saved as `missileGravity`) and the rarer
  ACS functions: `GetCVar` (the `GETCVAR` p-code too), `SetCVar`,
  `GetCVarString` / `SetCVarString` and the user CVar forms (values
  scripts set live in `TAcsGlobals`, saved and kept across levels;
  `skill` is the game's), user variables and arrays of things by id
  (`Get` / `SetUserVariable`, `Get` / `SetUserArray`, saved with the
  VM's state as `userVars`), `SetHudClipRect` / `SetHudWrapWidth`
  accepted (messages are plain). `udmf-things.wad` fires a rocket and a
  falling imp ball from map spot 40 (lines 1050, 1051), `acs.wad`'s
  `ACS_FUNC` tests the functions (`TestAcs`).

- UDMF, the rest (more): `Thing_Move` (`UdmfThingMove`: a thing by
  id, or the player, to the first thing or map spot with the other id,
  with teleport fog unless told not to) and `Plane_Copy` / ZDoom's
  `CopyFloorPlane` / `CopyCeilingPlane` things (9510, 9511) in
  `TDoomMap.BuildSlopes`. `udmf-slopes.wad` and `udmf-things.wad`
  test them (`TestSlopes`, autotests `slopes`, `udmf-things`).

- UDMF, the rest (more): pillars (`Pillar_Build` / `BuildAndCrush` /
  `Open` as DoomUdmf's `UdmfPillarBuild` / `Open`, a `mkPillar` mover
  taking floor and ceiling to their targets together, saved with
  `ceilTarget` / `ceilSpeed`), `Sector_SetFriction` / `Wind` /
  `Current` as Boom's friction and pushers with the given amount and
  angle (`UdmfFriction`, `UdmfWind`, `UdmfCurrent` in
  `BuildFrictionAndPushers`), and ACS's inventory (`GiveInventory`,
  `TakeInventory`, `CheckInventory`, `ClearInventory` on the player's
  ammo, weapons, keys, health and armor by ZDoom class name:
  `TDoomWorld.AcsInventory`). `udmf-things.wad` and its autotest cover
  them.

- UDMF, the rest (part): Hexen's thing actions become DoomUdmf's
  `UdmfThing*` types, run by `TDoomWorld.ThingAction` from lines and
  scripts alike (`Thing_Spawn` / `NoFog` at the things or map spots
  with a thing id, ZDoom spawn numbers of Doom's monsters; `Remove`,
  `Destroy`, `Damage`, `Activate`; `DamageThing`, `HealThing` on the
  player; log `Udmf: Thing_Spawn (20, 5, 64, 21, 0): 1 things`), map spots
  (9001, 9013) stay markers in `TDoomMap.Things`, `Scroll_Floor` /
  `Scroll_Ceiling` are static scrollers (`UdmfScrollFloor` / `Ceiling`
  in `BuildScrollers`, floors carrying too), and ACS spawns by class
  name (`Spawn`, `SpawnSpot`, `SpawnSpotFacing`: Doom's monsters and
  the common items, `TWorldAcsHost.Spawn` / `SpawnSpot`). Test map
  `udmf-things.wad` (`tools/make_udmf_wad.py`, its script from
  `tools/make_acs.py`'s `spawn_program`), autotest `udmf-things`
  (golden), `TestUdmf` checks the translations.

- Map editor, the rest: copying sectors with their holes and inner
  lines (`TDoomEditMap.SectorLoops`, `SectorInnerLines`,
  `AddInnerLine`; a paste draws the outlines largest first, cuts the
  holes no copied sector fills and adds the inner lines; log `Editor:
  Pasted 2 sectors at 4608, 992 (0 holes, 2 inner lines)`, autotest
  `editor-copy` with goldens), and the things and the sky in the glTF /
  X3D export (`DoomExport.CollectThings`: two crossed sprite quads per
  thing of a skill 3 single-player game; `CollectSky`: a cylinder with
  the sky texture; log `Export: E1M1: ... 209 things, sky SKY1`; the
  harness's `export` checks the glTF's images).

- Slopes (rendering roadmap item 4): `TDoomSector.FloorSlope` /
  `CeilingSlope` hold a plane as a gradient from an origin, relative to
  the sector's height, so movers move the whole plane;
  `TDoomMap.FloorAt` / `CeilingAt` give the height at a point and
  `BuildSlopes` makes them from UDMF's `floorplane_*` /
  `ceilingplane_*` (re-origined into the sector), `Plane_Align` (181,
  DoomUdmf's static `UdmfPlaneAlign`: the other sector's height at the
  line, the own one at the farthest vertex) and `zfloor` / `zceiling` of
  triangular sectors (log `Map: E1M1: slopes: 2 floors, 1 ceilings`).
  `DoomGeometry` gives flats a height per corner and walls a bottom and
  top per end; the walk navigation climbs them on the geometry, and the
  world reads heights at the point (`TDoomWorld.LineOpening` at the
  crossing for moves, sight, aim, hitscans and missiles; actors,
  spawns, teleports). Test map `udmf-slopes.wad`
  (`tools/make_udmf_wad.py`), unit test `TestSlopes`, autotest `slopes`
  (goldens). Left: `Plane_Copy`, slope things, sloped 3D floors.

- 3D floors (UDMF, stage 1): `Sector_Set3dFloor` (160, DoomUdmf's
  static `UdmfSet3dFloor`) lines make `TDoomMap.Floors3D` (target sector
  by tag, the line's front sector as the control, solid or not, alpha);
  `DoomGeometry` draws each slab's top (the control's ceiling and
  ceiling flat), bottom (its floor and floor flat) and the sides where a
  neighbour lacks the slab (the control line's middle texture), opaque
  or translucent, in the target's light; the player stands on and walks
  under them through the walk navigation's collision, and a moving
  control sector makes its targets dynamic. Test map
  `udmf-3dfloor.wad` (a translucent slab over E1M1's start room, a step
  in the corridor east of it), unit test `Test3dFloors`, autotest
  `3d-floors` (goldens). Stage 2: the simulation sees solid slabs.
  `TDoomMap.FloorAtZ` / `CeilingAtZ` give the floor and ceiling on an
  actor's side of each slab (`TDoomWorld.SlabSideZ`: feet + 24, a
  flyer's middle), used by moves (`LineOpening`'s `Z`), standing,
  floating and charging skulls; `SlabHit` stops missiles, hitscans
  (the puff at the slab), autoaim and sight (seen when the target's
  middle or top is clear); map things spawn on the slab their UDMF
  height reaches. The `3d-floors` autotest shoots up into the slab and
  spawns an imp onto the step. Left: light under slabs, swimmable,
  vertex-height and sloped slabs, sounds through slabs.

- ACS scripts (UDMF, the rest): `DoomAcs` reads a UDMF map's
  `BEHAVIOR` lump in Hexen's `ACS\0`, ZDoom's `ACSE` / `ACSe` layouts
  (also behind an `ACS\0` header as ACC writes them; `SPTR`, `STRL` /
  encrypted `STRE`, `FUNC`, `SVCT`, `MINI`, `ARAY` / `AINI`) and runs
  its scripts in `TAcsVM` a tic at a time (the p-code numbers from
  ACC's `pcode.h`, `tools/make_acs_pcodes.py`): open and enter scripts
  at the level start, death scripts, and the `ACS_*` line actions
  (`UdmfAcs*` types; ZDoom lock numbers for the locked one). Delays,
  tag and script waits, prints and HUD messages (as player messages),
  variables and arrays of every scope, functions, `switch`, line
  actions with computed arguments (translated like a line's and run on
  a borrowed line, `doomworld_acs.inc`), `ChangeFloor` / `Ceiling`,
  `SetLineTexture` / `Blocking` / `Special`, `ThingCount` (ZDoom's
  spawn numbers and class names of Doom's monsters, things by `tid`),
  sector and actor queries, `SetMusic`. Unknown p-codes stop their
  script (logged); ones for features the game lacks (inventory,
  fonts, fades, spawning) are skipped. Constant line actions found in
  the code make their sectors dynamic. The VM's state is in saves
  (`acs`, `acsGlobals`). Test lumps from `tools/make_acs.py` (a small
  assembler; `acs.wad` in four layouts, `udmf-acs.wad`), unit test
  `TestAcs`, autotest `udmf-acs` (goldens).

- Light things and a smooth light mode (rendering roadmap items 8 and
  9): UDMF things 9800-9804 / 9810-9814 (point, pulse, flicker,
  sector, random flicker; arg0..2 colour, arg3 / arg4 radii, a pulse's
  cycle and a flicker's chance from the angle), 9825 and 9830 (Vavoom
  lights) become `TDoomMap.MapLights` (the floor height + the thing's
  at load; subtractive and spot lights counted only, log `Map: E1M1: 2
  light things, 1 not supported`), considered by
  `UpdateDynamicLights` with the lamps' priority. The smooth light mode
  (`Settings.SmoothLight`, `settings.json`'s `smoothLight`, Options ->
  Video -> LIGHT MODE, `SMOOTHLIGHT` in a demo; log `Settings: Light
  mode smooth`) runs Doom's curves without the 16 light steps and the
  integer distance bands and blends two colormap rows; the Video page
  got 14-unit rows to fit its ninth. Autotest `udmf-lights` (goldens),
  `TestUdmf` checks the lights; the `video-menu` and
  `dynamic-lights-menu` goldens show the new row.

- GLDEFS brightmaps (rendering roadmap item 12): `TDoomGraphics`
  codes a texture's or flat's brightmap (a PNG or Doom patch lump,
  scaled to the image, brightness from its brightest channel) into
  the alpha of its opaque texels (255 dark .. 130 full, `BrightmapAlpha`,
  still above the 0.5 alpha test), so the atlas pages and the own
  textures carry it; `DoomGeometry` adds `BrightmapLightFlag` (1000)
  to the light of surfaces drawing such an image, and only there the
  shader reads the alpha back and moves the colormap row toward 0.
  Log `Graphics: Brightmap BMSTRIPE on texture BASE2`; `gldefs.wad`
  brightmaps BASE2 (patch stripes) and AQF054 (PNG checkerboard),
  autotest `gldefs` (third golden: sector 74 at light 128), unit test
  `TestGldefs`. Sprite brightmaps are left.

- GLDEFS lights (`DoomGldefs`, rendering roadmap item 8): every `GLDEFS`
  lump of the loaded WADs is parsed (no exceptions) into lights
  (point, pulse, flicker, flicker2, sector; colour, size, secondary
  size, interval, chance, offset as forward / up / sideways), frame
  bindings (`object Class { frame TROOAB { light NAME } }`: a sprite
  and optionally frame letters) and brightmap entries, `#include`
  lumps read by name; `TViewPlay.UpdateDynamicLights` asks
  `GldefsLightFor` first, so a bound light replaces the built-in lamp
  or missile light (decorations keep the lamps' lower priority), and
  pulse / flicker radii come from `GldefsRadius` by time, without the
  world's random numbers (demos stay in sync). The log says `Lights:
  GLDEFS: 3 lights, 2 frame bindings, 1 brightmaps` and what it does
  not support. Test WAD `tools/make_gldefs_wad.py` (red lamps, a blue
  pulse on imps), autotest `gldefs` (goldens), unit test `TestGldefs`.

- Rendering stage 1 (`docs/RENDERING_ROADMAP.md` items 1-3): UDMF's
  per-part wall offsets and scales (`TDoomSidedef.PartOffsetX` ...,
  0 = 1 via `ScaleOr1`), floors' and ceilings' panning, scale and
  rotation (`TDoomSector.FloorLook` / `CeilingLook`, `FlatTexCoord`),
  side and plane light (`SideLightLevel`, `PlaneLightLevel`) and the
  sector's `lightcolor` / `fadecolor` as two new vertex attributes
  (`doom_color`, `doom_fade`: the colour multiplies the colormapped
  texel, the fog mixes in by distance, denser in darker sectors);
  binary maps keep the defaults, so every existing golden stays.
  Things in such sectors take the colour and fog as well: each actor
  carries its sector's look (`TDoomActor.Look`, an index of
  `TSpriteBatch.LookFor`), the sprite groups are keyed by it and their
  effect gets `doom_sprite_color` / `doom_sprite_fade` (log `Map: E1M1:
  2 sectors colour or fog their things`). The log says `Map: E1M1: UDMF
  look: 1 coloured sectors, 1 fogged, ...`; test map `udmf-look.wad` (`tools/make_udmf_wad.py`), autotest
  `udmf-look` (goldens), unit test `TestUdmf`.

- UDMF maps (`DoomUdmf`, `TDoomMap.LoadUdmf`): a map marker followed
  by `TEXTMAP` is parsed without exceptions (comments, quoted strings,
  hex numbers; `Error` names the line), its vertices, sectors, sides,
  lines and things filled in (skill / single-player flags, thing ids,
  ZDoom's teleport destinations 9043 / 9044), REJECT kept and the
  nodes read from `ZNODES` (any ZDoom format, rebuilt when its vertex
  count does not match) or built by `DoomNodeBuilder` (log `BUILT
  nodes`). The `hexen` / `zdoom` namespaces' actions go through
  `TranslateHexenLine`: doors, locked doors (ZDoom's lock numbers),
  floors, ceilings, crushers, lifts, stairs and their `Generic_*`
  forms become Boom generalized types (the speed and delay buckets
  nearest), exits, teleports, elevators, donuts, stops and lights
  Doom's / Boom's numbers by trigger, and the rest the world's own
  `UdmfSpecial*` types (floor / ceiling by or to a height, light to or
  by a value, `doomworld_udmf.inc`; scrolling walls); teleports to a
  thing id tag the destination's sector, `Teleport_Line` and
  `TranslucentLine` find lines by id, UDMF `alpha` makes lines
  translucent. ZDoom sector types map to Doom's with Boom's bits. The
  log names what is not supported (`... not supported: ACS_Execute`).
  Also: generalized G1 / GR lines now fire when shot. Test maps from
  `tools/make_udmf_wad.py` (Freedoom's E1M1 in both namespaces), unit
  test `TestUdmf`, autotests `udmf` and `udmf-doom` (goldens). The
  steps toward UZDoom's rendering are in `docs/RENDERING_ROADMAP.md`.

- Map editor, texture alignment: `O` over the 3D preview takes the wall
  under the mouse; the arrows move that side's texture offsets (Shift:
  8 units) and the preview follows, Enter ends, one undo step. Autotest
  `editor-align` (goldens, the exported WAD read back).

- Map editor, picking in 3D and the map list: Space over the 3D
  preview selects the wall part, floor or ceiling the mouse points at
  (`TDoomEditMap.RayHit` on the edited data) and opens the picker on
  just that part; `M` lists the maps, and a PWAD with several maps
  opens with its own list. Harness test `editor-pick` (goldens, the
  exported WAD read back), unit test `TestEditFlipOutline`.

- Custom game page, the Options panel and stored files: the Options
  panel's game, map, skill and WAD buttons gave way to one "Custom
  game..." button that opens the custom game page; the PWADs page's
  STORED FILES... lists the upload store's files with their sizes
  (`GameSaveStorage.StoredUploads`, `castleDoomStoredFiles` in the
  page script), Enter adds one as a PWAD, Delete forgets it. Harness
  test `stored-files` (goldens), unit test `TestCustomGamePage`.

- Map editor, 3D preview, back sides and opening PWADs: `F5` shows the
  map in a viewport beside the 2D view (the "Doom Map" component built
  from the editor's WADs and graphics with the map's PWAD stacked on
  them, `TDoomMapTransform.UseLoadedWads`; a flying camera; rebuilt
  half a second after each edit); the properties panel types the back
  side's offsets too; `Ctrl+O` opens a PWAD file (the page's picker in
  the browser, `GameSaveStorage.PageOpenFile`) and edits its first map
  (`DoomWad.WadFileMapNames`). Autotest `editor-preview` (goldens, the
  exported WAD read back), unit test `TestUploads`.

- Custom game page, stored files and forgetting sets: files picked in
  the browser are kept in IndexedDB by the page script and restored by
  name when a recent set, a save or a demo names `upload:/NAME`
  (DoomWad's upload store hooks, `GameSaveStorage.InstallUploadStore`;
  `castle-config:/uploads/` on the desktop), so the recent sets keep
  them; Delete on RECENT forgets the set shown and the stored files only
  it used. Harness test `stored-uploads` (goldens), unit test
  `TestUploads`.

- Map editor, typed values, flipping and copying sectors: `E` opens a
  properties panel (sector floor / ceiling height, light, special, tag;
  line special, tag, front X / Y offset; thing angle, type, X, Y; vertex
  X, Y) where Up / Down choose a value and a typed number is set on the
  whole selection; `F` flips the selected two-sided lines
  (`TDoomEditMap.FlipLines`); Ctrl+C / Ctrl+V in sectors mode copy the
  selected sectors' outlines (`SectorOutline`) and values and draw them
  again at the mouse. Autotest `editor-props` (goldens, the exported
  WAD read back), unit test `TestEditFlipOutline`.

- Mobile, the on-screen keyboard and the App Bundle: on Android the
  Doom menu's save names (and the custom page's seed) bring up the
  phone's keyboard through CGE's `keyboard` service
  (`GameTouch.ShowTextKeyboard`, called from the menu's
  `OnEditingChange`; a tap asks again after Back closed it), and CI's
  `build-android` job also packages an Android App Bundle (`.aab`, a
  release asset) for stores. Autotest `touch-keyboard` (the log's
  `Keyboard:` lines in touch mode and the typed name in the save).

- Demos, ghosts and a smaller format: `--ghost FILE` (the browser's
  `?ghost=last`, the home page's "Race its ghost") reads every level's
  run of a demo (`ReadGhostTracks`: the feet and angle of each recorded
  frame by tic) and `TDoomWorld.SetGhost` draws it as a translucent
  `PLAY` sprite outside `FActors` (no save, no checksum), walking
  frames while it moves; the log says when it finished and, at the
  level's end, your time against it. A level's end line says `exit`
  when it was finished. Format 2 (`CASTLEDOOMDEMO 2`, format 1 still
  plays) writes `=` for update values equal to the line before and
  leaves the unchanged ones at the end out, and writes the saved
  states as `CompactJSON` (floats in the fewest digits that read back
  exactly, arrays of objects as key tables, `ExpandJSON` on reading):
  the harness's E1M1 demo went from 175 to 50 KB. Unit test
  `TestDemoCompact`, harness test `ghost` (goldens).

- Demos, cheats and the browser: the demo script's world cheats (`K`,
  `Y`, `P`, `CORPSE`, `D`, `V`, `INVIS`, `INVUL`, `AMP`, `LINE`) go
  through `TDoomWorld.Cheat` and are recorded as `X` lines, so a
  recording that uses them plays back in sync; in the browser Options
  -> Record demo... records into memory, keeps the demo in the save
  storage (`castle-config:/last-demo.cdemo`, also in the save bundle)
  and downloads it when the game ends, Play demo... opens a `.cdemo`
  through the page's file picker, and the home page's "Your saves"
  plays (`play/?playdemo=last`) or downloads the last one. Harness test
  `demo` (cheats recorded into `castle-config:`, played back from there
  and as an upload), unit test `TestDemoFile`.

- Map editor, cuts, deletion and flags: a path drawn across a sector
  from wall to wall (N, its points, Enter; ends on a line's middle
  split it) cuts the sector in two (`TDoomEditMap.SplitSector`: the
  part on the path's right, found by walking the sector's walls from
  the path's end with the sector on the right, becomes a new sector,
  pillars inside it too); Delete removes the selected lines, sectors
  (a wall shared with another sector stays as that sector's one-sided
  wall) or vertices (`DissolveVertex`: two lines through it join into
  one); number keys toggle the selected lines' flags (impassable ...
  shown on automap) or things' (skills, ambush, multiplayer), shown in
  a panel. Autotest `editor-cut` (goldens), unit test
  `TestEditCutDelete`.

- Custom game page, the rest: Enter on GAME opens an IWAD file; PWADS
  opens a page listing the PWADs in load order (left / right move one,
  Enter or Delete removes it, ADD PWAD... adds one); a RECENT row steps
  through the last eight WAD sets played (the user config, newest
  first); in the browser Open IWAD / Add PWAD use the page's file
  picker (`castleDoomOpenFile`) and keep the file in memory as
  `upload:/NAME` (`TDoomWad`'s upload registry, `--upload FILE` on the
  desktop). Autotests `custom-wads` (goldens), `upload`, unit tests
  `TestCustomGamePage`, `TestUploads`.

- Map editor, the next steps: a picture picker for wall textures and
  flats (Space; thumbnails made from the WAD's images as they are shown,
  typed letters filter the names, arrows / wheel / Enter / a click),
  multiple selection (Shift+click toggles, a drag on nothing or a
  Ctrl+drag selects a box, Ctrl+A everything of the mode; moving,
  heights, light, flats, textures, specials, tags, doors, thing types,
  angles and deletion act on all of it as one undo step through
  `TDoomEditMap.BeginChange`), copy and paste of things (Ctrl+C /
  Ctrl+V), and rooms against walls: corners on a line split it, existing
  vertices on a new edge become corners, an edge along a wall of the
  void joins through it, one along a line of the sector the room is in
  gives that side to the room, and a refused room leaves the map as it
  was. Autotest `editor-select` (goldens), unit test `TestEditWalls`.

- Map editor (`GameViewEdit` over `DoomEditMap`): `F7` in a game, the
  custom game page's EDIT MAP or `--edit [MAP]` imports a map of the
  loaded WADs (vanilla format; Hexen and UDMF maps are refused) and
  shows it from above. Vertices, lines, sectors and things are selected
  and dragged on a grid; rooms are drawn as polygons (inside a sector:
  two-sided walls; in the void: one-sided; on existing one-sided walls:
  joined to the map); sector heights, light, flats, special, tag and
  "make door", line textures, special, tag and splitting, things'
  type, angle and deletion; 100 steps of undo / redo. `F9` play-tests
  (the map's PWAD stacked as `edit:/MAP`), `F2` exports it with a BSP of
  its own (`DoomNodeBuilder`, vanilla SEGS / SSECTORS / NODES, a real
  BLOCKMAP; checked in dsda-doom), `--export-map MAP FILE` without the
  editor. glTF / X3D export of a level (`DoomExport`, `F3` / `F4`,
  `--export-gltf` / `--export-x3d`), and `TDoomMapTransform` with
  published `Pwads`, `Skill`, `Monsters`, `ExtraLight`, read-only counts
  and `ExportGltf` / `ExportX3D`. Autotests `editor`, `editor-menu`,
  `editor-key` (goldens), `export`, `map-component`; unit tests
  `TestEditRoundTrip`, `TestEditOperations`, `TestSceneExport`.

- Photo mode, the rest: the gamepad's Y (the `photo` pad action) and a
  PHOTO touch button enter and leave it; inside, use (E / Space, A,
  USE) lets the game run behind the free camera while the player stands
  where photo mode began, + / - (or the wheel, the bumpers, the touch
  weapon buttons) zoom from 120 down to 10 degrees, [ / ] tilt the
  camera, and the sticks or the touch stick fly it. Autotests
  `photo-controls`, `photo-touch` (goldens), unit tests
  `TestPadBindings`, `TestTouchControls`.

- Dynamic lights, the rest: lamps, torches, candles and burning barrels
  light their surroundings (ranked behind shots and flashes), explosions
  fade over their frames, eight lights instead of four (uniform arrays;
  the positions are sent only when they change, the camera as one view
  matrix a frame) and a "Dynamic lights" button on the title screen's
  Options panel. Autotests `lamp-lights`, `options-dynamic-lights`
  (goldens), unit test `TestDynamicLights`.

- Custom game page: New Game -> Custom game (title screen) is a text
  page of Doom's menu with the game (Freedoom Phase 1, Phase 2 or the
  last IWAD opened), PWADs (right adds one through the file dialog, left
  clears), map, skill, a random seed typed in (random maps on top of the
  chosen game) and Start. Autotests `custom-game` and `custom-game-doom2`
  (goldens), unit test `TestCustomGamePage`.

- Dynamic lights: Options -> Video -> Dynamic lights (`settings.json`'s
  `dynamicLights`, off by default) lets rockets, fireballs, plasma, BFG
  balls, barrel explosions and the player's and monsters' muzzle
  flashes light the walls, floors and sprites around them: the four
  nearest go to the lighting shader as eye-space point lights that
  lower the colormap level (brighter, Doom's own way) and add their
  colour. Autotests `dynamic-lights` and `dynamic-lights-menu`
  (goldens), unit test `TestDynamicLights`.

- Photo mode: the `photo` action (`O`) pauses the world, hides the HUD,
  weapon, messages and help, and lets the camera fly where it looks
  through walls (no gravity, no collisions; Shift is faster); `O` or
  Esc puts it back at the player, and the screenshot key saves the
  view without the hint. Autotest `photo-mode` (goldens; the player's
  place and the tic count in its saves), unit test `TestKeyBindings`.

- Closed captions: Options -> Sound Volume -> Captions in Doom's menu (also F4) (`settings.json`'s
  `captions`) shows a line per sound heard under the messages, "Door
  opens, ahead" or "Serpentipede sees you, left": doors, lifts,
  switches, explosions and the Icon of Sin by sound lump, monsters by
  their cast name and the sound's slot (sight, attack, pain, death),
  with the direction from the player's facing; three lines, three
  seconds each, nothing past Doom's 1200-unit hearing distance
  (`DoomCaptions`, `TDoomSounds.OnPlay`). Autotests `captions`
  (goldens) and `captions-menu`, unit test `TestCaptions`.

- Gamma correction: Doom's five `usegamma` levels on `F11` (the
  `gamma` action) and as Options -> Brightness in Doom's menu, kept in
  `settings.json`; the lighting shader raises the final colour to
  1 / (1 + 0.3 level), the 2D weapon follows at mid grey (the status
  bar and menus stay as they are). Autotest `gamma` (goldens), unit
  test `TestGamma`.

- Level statistics and best times: the `stats` action (`L`) shows kills,
  items, secrets and the level time above the status bar (above the
  automap's title too); each level's best time per WADs, map and skill
  is kept in `settings.json` and shown on the intermission, "NEW BEST
  TIME!" when beaten (not by a demo's playback). Autotest `level-stats`
  (goldens), unit test `TestBestTimes`.

- Demos across levels and in the menu: a recording goes on after each
  intermission (an `L` line with the next level's saved state), the
  playback goes through the intermissions by itself, and the title
  screen's Options panel records the next game or plays a demo file
  (desktop file dialogs). The harness test `demo` records and replays
  two levels of random maps.

- Random maps, stairs, windows and secrets: height changes of 48 to 96
  between rooms are climbed by stairs (one sector per step, carved like
  the doors), some closed walls get windows (seen and shot through, not
  walked through), and every map hides a secret closet or two behind a
  wall-textured door with a prize. The unit test climbs the stairs and
  enters the closets; the `random-maps` autotest opens one.

- Recording demos (`DoomDemo`): `--record FILE` / `--playdemo FILE`. The
  player moves through CGE's walk navigation, so a demo stores what the
  world receives rather than key presses: each frame's update (position,
  angle, camera, walking speed and how many tics it ran) and the
  player's actions in order (use, fire, fire released, weapon changes,
  a knockback the walls stopped). Playback feeds them back with the same
  tic counts and the world's own random stream (`TDoomWorld.Random`;
  System.Random is shared with the HUD and the melt), from the level's
  saved state (the recording reloads it too). A checksum of the player
  and the actors every second finds where a playback goes out of sync.
  Harness test `demo` (recorded at the real frame rate, replayed under
  `--fixed-step`, a tampered copy caught), unit test `TestDemoFile`.

- Random maps, doors and keys: about a third of the openings get a door
  (a 16-unit door sector carved out of one room's leaf, which stays a
  valid BSP because every leaf is still a rectangle), and from the
  second map on the exit sits behind a locked door (blue, yellow, red in
  turn) on an opening no loop gets around, its key in the deepest room
  before it. The unit test opens doors like Doom (lowest neighbouring
  ceiling - 4) and checks that the exit is cut off without the key and
  the key is not; the `random-maps` autotest tries the door without and
  with the key.

- Random maps (`DoomRandomMap`): `random:/SEED` is a PWAD the game makes
  instead of reading it: eight maps (E1M1..E1M8 over Doom 1 IWADs,
  MAP01..MAP08 over Doom 2's) cut from a rectangle by recursive
  guillotine splits on a 32-unit grid, so every room is a rectangular
  sector and the cuts are the BSP's nodes (no node builder needed). A
  random spanning tree of openings plus some loops connects the rooms
  (floor steps of at most 24), the exit switch is in the room farthest
  from the start, and monsters, weapons, ammo, health, armour, nukage
  and sky rooms scale with the map number; UMAPINFO names the maps and
  ends the set. New Game's last episode "RANDOM MAPS" (a new seed each
  time), `-random [SEED]`, the page URL's `random=SEED`, and
  `--random-wad FILE` to write the PWAD (it plays in dsda-doom too: real
  BLOCKMAP and segs). Saves name the URL, so loading one regenerates the
  same maps. Autotests `random-maps` (goldens), `random-menu`,
  `random-menu-doom2`, unit test `TestRandomMaps`.

- Profiled the actors on a 300+ monster map (Phase 2 MAP11, everything
  awake): 2.2 ms a tic, of which the actor-vs-actor collision loop was
  0.2 ms (so no thing grid yet) and new sprite shapes most: each one
  rebuilt its group scene's shape tree (about 0.8 ms, 610 shapes in the
  first 10 s). `TSpriteGroup` now collects a frame's new shapes and adds
  them in one change (`AddPending`, from `TSpriteBatch.Flush`): actors
  1.35 ms a tic, and no stall when a horde first shows up.

- Debug drawing (`GameDebugDraw`): wireframes of the subsector
  polygons, the blocking lines, the actors' boxes and the player's last
  hitscans, four scenes under a `Debug` group that the inspector's Exists
  checkboxes or the `DEBUG:...` demo command switch, drawn in front of
  the map. Autotest `debug-draw` (goldens).

- Inspector in the browser: F8 opens and closes CGE's inspector on the
  live page (checked in headless Chromium); while it is open mouse look
  (the pointer lock) is off so its panels take the mouse, back on when
  it closes on the desktop, after the next click in the browser
  (`TViewPlay.CheckInspector`, log `Inspector: Opened` / `Closed`).
  Found on the way: a page URL with `map=` but no `demo=` ran the
  desktop's screenshot autotest and stopped the program on its first
  file write; it now just starts that map.

- Intermission scripts (`DoomWiScript`): the episode maps' animations,
  visited-level splats and blinking pointer, from ZDoom's script format;
  Doom's E1-E3 built in from `wi_stuff.c`'s tables, PWADs' through
  MAPINFO `exitpic` / `enterpic = "$LUMP"`. Test PWAD
  `tools/testdata/wiscript.wad`, autotests `wiscript-vanilla` and
  `wiscript` (goldens), unit test `TestWiScript`.

- Every screenshot a regression check: the autotests whose screenshots
  were not golden (moving monsters, scrollers, the inspector's FPS) run
  with `--fixed-step` (the harness's `FIXED_STEP` set adds it) and their
  screenshots joined `GOLDEN`; two runs differ by at most 0.08% of the
  pixels. Not `icon-of-sin`: its spawns vary between CI and local runs.

- Touch layout editor: Controls -> Touch -> Edit... shows the controls
  over a dark backdrop and a finger (the mouse) drags each button to a
  place of its own (`TDoomTouchControls.Editing`, `SetButtonPlace`;
  settings.json's `touchButtons`, fractions of the screen, not
  mirrored); Reset puts them back, and an opacity setting (25-100%)
  fades them. Autotests `touch-edit` and `touch-places` (goldens), unit
  test `TestTouchControls`.

- MAPINFO `include` (the lump's text parsed in place, 16 at most) and
  ZDoom intermission scripts in `exitpic` / `enterpic = "$LUMP"` (their
  `Background` picture). Test PWAD `tools/testdata/include.wad`,
  autotest `mapinfo-include`, unit test `TestZMapInfo`.
- Longer crash reports: `GameCrash` keeps the last 100 log lines
  (`ApplicationProperties.OnLog`), saves the report as
  `crash-report.txt` in the config directory and copies it to the
  clipboard (the dialog shows the newest 20); the web overlay keeps 200
  console lines and has a "Copy report" button. Autotest `crash-report`.

- Mouse bindings and the touch layout: each action has a mouse button
  or wheel direction (`Settings.Mouse`, the Controls page's third
  column), the touch controls mirror for the left hand and scale from
  75 to 150% (`TDoomTouchControls.LeftHanded` / `SizePercent`, the
  Controls page's Touch mode). Autotests `mouse-bindings`,
  `touch-layout`, `controls-touch` (goldens).

- More bindable actions: the weapon slots, next / previous weapon and
  the hotkeys are `TGameAction`s (30 in all) on the Controls page's
  three pages (Movement, Weapons, Hotkeys); stored settings keep their
  keys over the new defaults. Autotests `controls-hotkeys` (golden
  screenshot) and `hotkey-bindings`, unit test `TestKeyBindings`.

- LANGUAGE lumps (`DoomMapInfo.ParseLanguage`): `TDoomStrings` reads
  them with the DEHACKED lumps in WAD order, so MAPINFO's `lookup` /
  `$NAME` titles, cluster texts, episode names and `$MUSIC_` music
  resolve, and a PWAD's strings replace the game's messages and texts.
  Test PWAD `tools/testdata/language.wad`, autotest `language`, unit
  test `TestLanguage`.

- Per-sector skies: every sky sector keeps the sky its 271 / 272 gives
  it (`TDoomMap.SectorSky`); the ones not shown by the sky cylinder get
  their ceilings drawn with a sky effect that maps the texture by the
  view direction like the cylinder (`DoomLighting.SkyTextureEffect`).
  Test PWAD `tools/testdata/skies.wad`, autotest `sector-skies` (golden
  screenshots), unit test `TestSectorSkies`.
- MBF's monster friction: monsters on Boom mud walk at
  (1 + movefactor) / 2 of their speed (ice's momentum is below Doom's
  stop speed there). Autotest `monster-friction`.

- ZDoom MAPINFO / ZMAPINFO (`ParseZMapInfo`, old and new syntax) into
  the UMAPINFO entries: maps, `defaultmap`, clusters as story texts,
  episodes, EndGame targets, enter / exit pictures; and the rest of
  UMAPINFO (`exitpic`, `enterpic`, patch backdrops). Test PWAD
  `tools/testdata/mapinfo.wad`, autotests `mapinfo` (golden screenshots)
  and `mapinfo-episode`, unit test `TestZMapInfo`.

- Android builds: CI's `build-android` job packages a 64-bit ARM APK in
  CGE's Docker image (Android SDK, NDK, FPC cross-compilers) and the
  release attaches it; release signing comes from repository secrets
  when they exist, else the APK is debug-signed. On Android the touch
  controls are always on, Phase 2 is in the package and the desktop GL
  calls are left out. Not yet tried on a device from here (no emulator in
  the cloud container).

- Boom's displacement (245-249) and accelerative (214-218) scrollers:
  runtime scrollers (`TDoomMap.DynScrollers`, `TDoomWorld.TicScrollers`)
  move walls, flats and carrying floors by the control sector's height
  changes; their surfaces draw from offsets kept in the map and saved.
  Test PWAD `tools/testdata/dynscroll.wad`, autotest `dynscrollers`,
  unit test `TestDynScrollers`.
- Boom's deep water (242): tagged sectors drawn at their control sector's
  heights, under water with the real floor and the control's flats and
  light, above its ceiling the other way round; the real heights collide
  (an invisible scene per chunk), the drawn ones do not, and the
  colormaps the line names tint the screen. Test PWAD
  `tools/testdata/water.wad`, autotest `deep-water` (golden screenshots),
  unit test `TestDeepWater`.

- Touch controls (`GameTouch`): in the browser on phones and tablets
  (and with `--touch` on the desktop) a floating stick on the left
  walks and runs, a drag elsewhere turns and looks, and round buttons
  fire (dragging it aims), use, change weapons, toggle the automap and
  open the menu. CGE's web backend has no multi-touch (every pointer is
  finger 0), so the page script from `tools/patch_web_page.py` tracks the
  fingers and keeps them from the engine while the game is played; the
  controls show after a touch and hide after mouse use. Demo commands
  `TOUCH`, `TDOWN` / `TMOVE` / `TUP`; autotest `touch-controls` (a golden
  screenshot), unit test `TestTouchControls`. CGE's falling effect (a
  turn of the view during long falls) is off now.
- Gamepad button rebinding: `GameSettings.Pad` (two buttons for fire,
  use, automap, next and previous weapon; the triggers count as buttons),
  saved as `settings.json`'s `pad`, rebound on the Controls page's
  Gamepad half. Demo commands `PADDOWN` / `PADUP` / `PADBIND`; autotests
  `gamepad-bindings` and `controls-pad` (`MENUCONTROLSPAD`), unit test
  `TestPadBindings`.

- Boom's last line types: line-to-line teleports (243, 244, MBF's 262 /
  263 reversed and the monster-only 264-269; `LineTeleport` maps the
  crossing point onto the tagged exit line, keeps the height above the
  floor and turns view and momentum with the lines), monsters through
  Boom's silent teleports (207, 208), floor and ceiling light transfers
  (213, 261: `FloorLightSector` / `CeilingLightSector`) and the sky
  transfer (271, 272, mirrored; it replaces the one sky when it covers
  most sky sectors). Test PWAD `tools/testdata/transfer.wad`
  (`tools/make_transfer_wad.py`), autotest `transfers` (a golden
  screenshot of the transferred sky), unit test `TestTransfers`.

- Boom elevators (227-238: floor and ceiling together at 4 units a tic,
  to the next higher or lower floor or the line's front sector's floor,
  a new mover kind `mkElevator`) and the instant plat toggles (211, 212:
  `mkToggle`, a mover in stasis keeping the original floor; the floor
  jumps to the ceiling, crushing once, and back). Autotest
  `boom-elevators`.
- MBF's translucent things: DeHackEd's `Bits` know MBF's names up to bit
  31 (`TRANSLUCENT`, also as an unsigned number); such things are drawn
  in their own blended sprite groups at Boom's 66%. Test patch
  `tools/testdata/translucent.deh`, autotest `translucent-things` (a
  golden screenshot), unit test `TestTranslucentBits`.

- Boom translucency (260): middle textures drawn at the default map's
  opacity (the WAD's `TRANMAP`, else Boom's 66%) or a custom map's,
  estimated from its colour table; the 260 line alone or every line with
  its tag. Test PWAD `tools/testdata/translucent.wad`
  (`tools/make_translucent_wad.py`, needs numpy), autotest
  `translucency` (a golden screenshot), unit test `TestTranslucency`.

- Boom friction and pushers: 223 friction lines (ice and mud, with the
  sector type's friction bit), 224 wind, 225 currents and 226 point
  pushers / pullers (with the push bit) act on the knockback momentum of
  the player, monsters and barrels; the player's walk on ice feeds that
  momentum (a slow start, then a slide) and mud slows the navigation.
  Test PWAD `tools/testdata/friction.wad` (`tools/make_friction_wad.py`),
  autotests `friction` and `pushers`, unit test `TestFriction`.

- Boom's numbered line types 142-210, 219-222 and 239-241 (floors,
  texture and type changes, donuts, lifts, ceilings, crushers, doors,
  lights with strobing, teleports, silent teleports, gun exits) in
  `ApplySpecial`'s `BoomExtended`, and Boom's sector types (damage bits
  5-6, secret bit 7, the vanilla light types in the low bits). Test PWAD
  `tools/testdata/boomext.wad` (`tools/make_boomext_wad.py`), autotests
  `boom-extended` and `boom-teleport`.

- Boom scrollers: walls (85, 254, 255), floors and ceilings (250, 251,
  253) and carrying floors (252, 253) from `TDoomMap.BuildScrollers`;
  scrolling flats and walls get their own shapes with a texture
  transform at their speed, `TDoomWorld.TicCarry` pushes the player,
  monsters and barrels. Vanilla 48 scrolled the wrong way until now (the
  transform's sign was inverted); every direction was measured from
  screenshot pairs. Test PWAD `tools/testdata/scroll.wad`
  (`tools/make_scroll_wad.py`), autotest `scrollers`, unit test
  `TestScrollers`.

- Boom generalized linedefs (specials 0x2F80-0x7FFF): `DoomGeneralized`
  decodes the bit fields and `ApplyGeneralized`
  (`doomworld_generalized.inc`) runs floors, ceilings (crushing too),
  doors, locked doors (cards, skulls, any or all keys), lifts (perpetual
  too), stairs (down, any texture) and crushers with the vanilla movers,
  texture and special changes by trigger or numeric model, manual D
  types, monster flags and Boom's tag rule. Test PWAD
  `tools/testdata/generalized.wad` (`tools/make_generalized_wad.py`),
  autotest `generalized`, unit test `TestGeneralized`.

- Line grid for the 2D queries: `TDoomMap` builds 128-unit cells of the
  linedefs at load (from the vertices, like Doom's BLOCKMAP; a PWAD's
  own lump is not trusted) and `LinesInBox` / `LinesNearSegment` give
  the candidates in ascending order, so `CheckSight`, `SightClear`,
  `TryMove2D`, `TraceLineAttack`, `AimLineAttack`, `TicMissile`,
  `CheckCrossings`, `PlayerLineAttack` and `UseInFront` keep their exact
  tests and first-hit rules (the fixed-step golden screenshots are
  unchanged). Phase 2's MAP12 (7245 lines) with its monsters awake:
  actors 7.8 -> 1.1 ms per tic. Unit test `TestLineGrid` compares 8000
  random queries with a full scan.

- UMAPINFO level names as text on the intermission: a map with a
  `levelname` and no `levelpic` shows its name in the HU font above
  "FINISHED" and below "ENTERING" (`TDoomIntermission.DrawLevelName`),
  as Boom ports do, instead of nothing.

- `DynamicBatching` measured and kept: CGE's batching still merges what
  the atlas and the sprite batches leave (E1M1 door spot 67 -> 56 draw
  calls, start 97 -> 81, MAP01 start similar), and a 10-second walk links
  the same shader programs with it on or off (76 / 80), so only its
  "Consider increasing MergeSlots" log line remains (`MergeSlots` is a
  constant in `CastleInternalBatchShapes`).

- V-sync and a frame rate cap (desktop): `GameSettings.VSync` and
  `FrameCap` (35, 60, 120, 144 or none; `ApplicationProperties.LimitFPS`)
  in `settings.json`, on the title screen's Options panel and the
  in-game Video page. CGE sets the swap interval itself only on macOS,
  so `ApplySwapInterval` calls `wglSwapIntervalEXT` (Windows) or
  `glXSwapIntervalMESA` / `glXSwapIntervalEXT` (Linux) through CGE's
  OpenGL unit and logs which (`Settings: V-sync on (glXSwapIntervalEXT)`
  under xvfb). The browser always draws on its own refresh. Demo
  commands `VSYNC` and `FPSCAP:n`.

- Installable web app: `pages/manifest.webmanifest` (name, start
  `play/`, standalone display, colours) with icons made from Freedoom's
  status bar face by `tools/make_web_icons.py`, linked from the home
  page and (through `tools/patch_web_page.py`) the play page, copied by
  the Web workflow and kept by the service worker. Chrome's own check
  (`Page.getInstallabilityErrors` over CDP) finds no errors on either
  page.

- Fixed-step autotests: `--fixed-step` caps CGE's `SecondsPassed` at one
  tic (`Fps.MaxSensibleSecondsPassed`), keeps every frame at least a
  tic long (`TViewPlay.Update` sleeps the rest) and seeds `Random` the
  same way at each map load, so the world, the walk navigation and the
  demo's waits advance exactly 1/35 s a frame and two runs give the same
  screenshots (apart from the FPS text). The save round trip, knockback,
  melee turn, donut, select-thing and key-bindings autotests use it, and
  their 7 screenshots joined the golden ones (35 now).

- Crash reporting in release builds: `GameCrash` sets
  `Application.OnException`, so an uncaught exception on the desktop is
  logged (`Warning: Crash: ...`) with the log file's place and its last
  lines and shown in a dialog that offers to continue or quit (autotests
  log it and exit with code 1). In the browser, where any exception stops
  the WebAssembly program, the page (patched by
  `tools/patch_web_page.py`) keeps the last 40 console lines and shows
  them over the page on the window's error event. The demo command
  `CRASH` raises a test exception; autotest `crash-report`.

- Offline web build: `pages/sw.js`, a service worker at the site root
  (the Web workflow copies it; the home page and the play page, through
  `tools/patch_web_page.py`, register it), fetches the game's files when
  it installs (the first visit's page loaded them before the worker saw
  the requests) and then answers every same-site and Bootstrap CDN GET
  network first, keeping a copy, and from the copy when the network
  fails (query strings ignored, a directory as its `index.html`). Tested
  with Playwright: after one online visit, E1M2 and the home page load
  with the browser offline.

- UMAPINFO episodes and boss actions: `episode = patch, name, key` adds
  a New Game episode starting at that map (its patch, or the name in
  the HU font when the patch is missing), `episode = clear` drops the
  ones before it, vanilla's included (`TDoomMenuScreen.SetupEpisodes`,
  `EpisodeMap`); `bossaction = ZDoomClass, special, tag` replaces the
  map's vanilla boss deaths: when the last monster of that type dies,
  the line special acts on the tag (run through line 0 like `LINE`).
  Class names map to THINGS types (`MapInfoThingType`); unlike ports
  that need A_BossDeath in the death frames, any monster type works.
  Autotests `umapinfo-episode` and `umapinfo-boss`.

- Golden screenshots in CI: `tools/run_autotests.py` compares 28 of the
  autotests' screenshots (the menus, the title and Read This! pages,
  the Controls page, the map component, the palette effects, fuzz, the
  node formats, the in-game menus, Boom and UMAPINFO maps...) with
  320x180 references in `tools/golden/`, made from CI's own screenshots
  (`--update-golden`). A screenshot fails when more than 1.5 % of its
  pixels differ by more than 40 in a channel, which software GL's small
  run-to-run differences (at most 0.6 %, the FPS text) stay under; the
  failure writes `golden-diff-NAME.png`, which CI uploads with the rest.

- Video options in the game: Doom's in-game Options page has a "Video"
  item (the HU font, as Doom has no patch for it) opening a Video page
  in the style of the sound page: field of view and UI scale
  thermometers with their values, and fullscreen on / off on the
  desktop or the render resolution thermometer in the browser. Changes
  apply at once and are saved (`maSettings`); autotest `video-menu`.

- UMAPINFO: `DoomMapInfo` parses a PWAD's UMAPINFO lump (`ParseUMapInfo`:
  quoted strings, numbers, identifiers, lists, comments; unknown keys
  skipped) and the game asks it first for the next and secret map, the
  level name and label, par time, music, sky, the intermission's name
  picture, the story text after a map (with its backdrop and music),
  the end of the game (picture, bunny, cast call), `endgame = false` and
  `nointermission`. `tools/make_umapinfo_wad.py` writes the test PWAD;
  unit test `TestUMapInfo`, autotest `umapinfo`.

- Key rebinding: `GameSettings` holds two keys for each action (move
  forward / backward, strafe, turn, run, fire, use, automap), saved in
  `settings.json`'s `keys`. The title screen's Options -> Controls...
  page (`ControlsPanel` in the menu design, rows built in code) binds
  the next key pressed (Backspace clears, Esc cancels, function keys and
  Esc cannot be bound; a key moves from the action that had it). The
  play view assigns the navigation's inputs from them, fires and uses
  with the bound keys, and a bound key no longer triggers the fixed
  hotkey it shadows (F, M, digits...); the help panel's first lines show
  the bindings. `BIND:action:key` and `RESETKEYS` in a demo; autotests
  `controls-page` (the `MENUCONTROLS` screenshot) and `key-bindings`.

- Log filtering: `CASTLE_DOOM_LOG=Load,Shot` (`GameLogFilter`, desktop)
  writes `castle-doom-filtered.log` next to the saves with only those
  categories, every warning and the continuation lines of kept messages
  (`CASTLE_DOOM_LOG_FILE` picks another path). The main log stays
  complete: CGE's generated `CastleAutoGenerated` starts it before game
  code runs, so the filter is a copy fed from `ApplicationProperties.OnLog`.
  Unit test `TestLogFilter`, autotest `log-filter`.

- Boom `ANIMATED` and `SWITCHES` lumps: a PWAD's `ANIMATED` replaces
  the vanilla animation table (flat and texture ranges, each with its
  own tics per frame), and its `SWITCHES` pairs (up to the game's
  episode number) replace the `SW1*` / `SW2*` rule for which textures
  are switches and what they turn into. `tools/make_boom_wad.py` writes
  the test PWAD (`tools/testdata/boom.wad`); unit test `TestBoomLumps`,
  autotest `boom-lumps`.

- Video options: the title screen's Options panel sets the field of
  view (60-120, Doom's 90 by default), the UI scale (50-200 %, the text
  and panels; CastleSettings.xml's reference size divided by it),
  fullscreen (desktop) and, in the browser, the render resolution
  (25-100 % of the canvas' pixels: the page's canvas sizing script,
  patched by `tools/patch_web_page.py` in the Web workflow, multiplies
  the size by it). They are saved in `settings.json`; `FOV`, `UISCALE`,
  `RENDERSCALE` and `FULLSCREEN` set them from a demo (autotest
  `video-settings`). At 50 % SwiftShader draws E1M1 at about three
  times the frame rate.

- Live thing inspection and profiler sections: the inspector's F9
  auto-select ("Transform") picks the monster or barrel under the
  crosshair (the collision quads are transient, so the actor is what is
  selected; the passable map chunks, which a ray hit by their bounding
  box, are no longer pickable), and `SELECT` / `SELECT:name` in a demo
  does it from the camera or by name (log `Select:`). Things publish
  `ActionName`, `TicsLeft`, `TargetName` and `ReactionTime` too.
  `--profile` turns on CGE's profiler: each map load logs `Load <map>
  (DoomWorld)` with `Parse map`, `Build geometry` and `Spawn things`
  and the engine's work inside them; `PROFILE` logs the summary
  (autotest `select-thing`).

- DeHackEd weapons and projectiles: `DoomStates.Weapons` (d_items.c's
  weaponinfo: ammo type and up / down / ready / attack / flash states)
  and the player's weapon animation runs on the state table:
  `BuildWeaponSeqs` walks the attack and flash chains at each map load,
  `AdvanceWeaponFrames` runs each frame's code pointer as it is reached
  (the shot on A_FirePistol's frame, the chaingun's two shots a cycle,
  the SSG's open / load / close sounds, A_ReFire while the trigger is
  held, A_Light1 / A_Light2 for the flash light), and the HUD shows the
  frame's sprite. "Weapon N" sets the ammo type and entry frames; the
  projectiles (imp, cacodemon, baron, revenant, mancubus, arachnotron
  and cyberdemon shots, the player's rocket, plasma and BFG ball) take
  speed, size, damage dice, sounds and frames from their mobjinfo rows,
  which "Thing N" edits ("Speed", "Width", "Height", "Missile damage").
  `tools/testdata/test.deh` makes the pistol fire the shotgun's seven
  pellets (`FRAME 14 = A_FireShotgun`) and the imp fireball fast and
  harmless.

- Atlas mipmaps: tiles sit in 8-aligned blocks padded with 4 texels of
  their wrapped content, so the page's mipmaps up to level 3 keep the
  tiles apart, and the atlas effect samples with `textureGrad` using the
  gradients of the unwrapped coordinate (clamped to level 3), so the
  repeat seam does not pick the smallest mipmap. On when CGE upgrades the
  shaders (OpenGL 3.1+, OpenGL ES 3, WebGL 2), log `Atlas: ... page(s),
  mipmapped`; `--no-atlas-mipmaps` turns it off. Far floors and gratings
  shimmer less (E1M1's start room grating), with no visible seams.
- A Doom level as a CGE component: `TDoomMapTransform`
  (`doommaptransform.pas`, registered as "Doom Map" for the editor) is a
  `TCastleTransform` with published `Wad` and `MapName` (and `Things`)
  that builds the level in its first `Update`: the WAD, its graphics,
  the map, `TDoomGeometry` with every sector static (one chunk, the
  atlas, the lighting effects) and the things as `TDoomActor` billboards
  that face the viewport's camera and play their idle frames at 35 tics
  a second. Bad URLs or map names log a warning instead of raising (the
  editor shows an empty component; the web build survives).
  `data/mapcomponent.castle-user-interface` is a design with a viewport,
  a camera and the component on E1M1; `--autotest MAPCOMPONENT prefix`
  (`GameViewDesign`) shows it with the camera at the player start and
  screenshots it (autotest `map-component`), which is what the editor's
  3D view shows for the same design.
- The menu view is a design too: `data/menu.castle-user-interface` holds
  the black background, Doom's menu (`TDoomMenuScreen`), the Options
  panel (the WAD / map / skill / volume rows of buttons and labels, the
  own-WADs and save-transfer rows, the WAD and licence lines) and the
  Phase 2 download line; `TViewMenu.Start` only assigns the handlers and
  the run-time texts. The title, menu and Options screenshots are
  pixel-identical to the code-built ones. Both views now come from
  designs; the viewport and navigation stay in code.
- The project opens in the CGE editor: the game's controls
  (`TDoomStatusBar`, `TDoomFontText`, `TDoomMenuScreen`, `TDoomAutomap`,
  `TDoomIntermission`, `TDoomFinale`, `TDoomWipe`, `TDoomWorldStatus`) are
  registered with `RegisterSerializableComponent` and listed as
  `editor_units` in the manifest, and the play view's whole 2D layer is
  `data/play.castle-user-interface` (loaded through `DesignUrl`, the
  viewport inserted behind it in code); `TDoomStatusBar` got a default
  constructor and a `Graphics` property for it. The screenshots are
  pixel-identical to the code-built layout. The menu view is still code.
- Inspectable in Castle Game Engine's tools: the F8 inspector works in
  every build (CGE registers its key only through `InitializeDebug`,
  which the generated program calls in debug builds alone, so the
  release packages had no inspector; `GameInitialize` sets
  `TCastleContainer.InputInspector.Key`). Its hierarchy is grouped and
  named: the viewport holds `Map` (`Chunk<n>_Solid` / `_Passable`,
  `LineCollision`, `Sky`), `Things` (every `TDoomActor` named
  `<SPRITE>_<n>`, with published `ThingType`, `SpriteName`,
  `CurrentFrame`, `ActorState`, `HitPoints`, `IsAwake`, `DoomPosition*`,
  `DoomSector` in the properties pane) and `Sprites`
  (`SpritesLight<n>[_Bright|_Fuzz]` batch scenes); the views and their
  controls (`Viewport`, `Camera`, `Navigation`, `StatusBar`, `Automap`,
  `HelpLabel`...) carry names, and the invisible `DoomWorldStatus`
  control publishes the map, tic, player health / armor / position,
  kills, items, secrets, thing and sector counts. Demo command
  `INSPECTOR` (sends F8), autotest `inspector` screenshots it.
- Map texture atlas: each level's wall textures and flats are packed into
  atlas pages (2048 wide, trimmed to a power-of-two height, more pages
  when full; E1M1: 150 images in one 2048x1024 page) with a 1-texel
  border of their wrapped edges, and a chunk draws all of them in one
  shape per page (`TDoomGraphics.BuildAtlas`, `doomgfx:/atlas/`,
  `TGeomBatch.AtlasPage`): the `doom_tile` vertex attribute carries each
  vertex's tile rectangle and a texture effect (`PLUG_texture_color`)
  samples at `tile.xy + fract(uv) * tile.zw`, so walls and flats repeat
  as before. Switches, scrolling walls and animated textures keep their
  own shapes; nearest up close and, since the atlas mipmaps (below),
  trilinear far away. E1M1 door spot: map 151
  -> 21 draw calls (12 with everything in view), the frame 186 -> 56,
  geometry built in 63 ms instead of 96-244 (fewer shapes), and the
  textures keep their real sizes (no power-of-two resize). `--no-atlas`
  returns to one shape per texture (with mipmaps).
- Unit tests for the node formats, the MIDI / MUS parsers and the
  synthesizers' envelope: `tests/castle_doom_tests.lpr` (18 cases, about
  20 s) loads E1M1 from every generated node-format PWAD (XNOD, ZNOD,
  XGLN, ZGL2, XGL3, ZGL3 and glBSP V1, V2, V3, V5: format, 682 / 717
  subsectors, the polygon areas, the start sector; the WADs come from
  `tools/make_znodes.py` and `tools/make_glnodes.py` into
  `tools/testdata/nodes/`, gitignored, CI generates them first), parses
  a hand-made MUS (program, note on with volume, delay, note off at 0.5
  s) and Freedoom's MIDI D_E1M1 (sorted times, several channels, a few
  minutes), rejects each as the other, and renders the MUS with both
  synthesizers: sound while the note is held, a tenth of it a second
  after the release. `ParseMus` / `ParseMidi` are in `DoomMusic`'s
  interface for that.
- Music without the start stall: the first 8 seconds of a song are no
  longer rendered at once when a level, a warp, a loaded game or the title
  starts (100-300 ms natively, more on the web); `TDoomMusic.Update`
  renders them in its per-frame slices (with a 40 ms budget while nothing
  plays) and `TryStartIntro` starts the intro as soon as they are there
  (log `ready after N ms`: about 10 frames), the rest as before.
- Sprites merged by texture in persistent shapes: within each
  `TSpriteBatch` scene (light group and kind) a `TSpriteShape` holds the
  quads of every thing showing one texture (four vertices and six indices
  per quad, written in world space each tic, flushed once a frame); a
  thing changing frame, light or visibility edits the lists, and only a
  texture new to a light group adds a shape (`ChangedAll`). This replaces
  CGE's dynamic batching for the sprites, which merged 8 textures a pass
  and whose pool shapes relinked the per-scene sprite shader programs
  about 7 times a second (the program cache frees a program at its last
  reference; `getShaderParameter` was 40 ms a frame in the browser). E1M1
  door spot: sprites 73 -> 35 draw calls (104 before any batching), the
  frame 224 -> 186, the world update 7 -> 2 ms, no relinks during play
  (`CASTLE_DOOM_LOG_SHADERS=1` counts them).
- Nuked OPL3 as a dynamically linked library (LGPL 2.1, kept out of the MIT
  code): `tools/build_nuked_opl3.sh` fetches `opl3.c` at a pinned commit and
  builds `data/lib/libnukedopl3.so` / `nukedopl3.dll` / `libnukedopl3.dylib`
  (CI does it in every package job, with the licence and a README next to
  the library); `DoomOpl3` loads it at runtime (`data/lib`, next to the exe,
  `CASTLE_DOOM_OPL3`), and `TOplSongRenderer` programs it the way DMX did
  (18 two-operator channels, the GENMIDI operator bytes written to the
  registers, F-number / block from the note, volume as total-level
  attenuation, pitch bend, double voices with fine tuning). The built-in
  model (`TFmSongRenderer`) stays as the fallback, `--fm-synth` forces it,
  and the web build keeps it (no dynamic linking there). The unit test
  renders a song with both, the `music-opl3` autotest checks the library
  loads in CI.
- Sprite batching: the things' quads are drawn from `TSpriteBatch` scenes,
  one per light group (sector light div 16) and kind (normal, full bright,
  fuzz), where CGE's dynamic batching merges the quads with the same
  texture; the light effect sits on each quad's appearance (a group effect
  gives every shape its own `State.Effects` list, compared by pointer, so
  nothing merged). Each actor keeps an invisible quad of its own for
  collisions and picking, and turns its drawn quad toward the view angle
  itself (`TDoomActor.UpdateTransform`). E1M1 at the door spot: 104 sprite
  draw calls in 104 scenes -> 73 draw calls in 9 scenes (CGE merges at
  most `MergeSlots` = 8 texture groups per pass, the next limit). Found on
  the way: CGE's `ChangedAll` leaves `TransformationDirty` pointing at the
  freed shape tree, so `TSpriteBatch.Attach` calls `BeforeNodesFree` first.
- Gamepads and a click prompt: on the desktop (CGE reads controllers on
  Windows and Linux) and in the browser (`GameGamepad` polls
  `navigator.getGamepads()` through JOB every frame, about 45 calls a
  pad, and feeds CGE's explicit controller backend with the standard
  mapping: sticks with Y flipped, trigger values, 16 buttons; pads show
  up after a button press, as the Gamepad API requires; a cross-origin
  iframe without `allow="gamepad"` is detected through
  `document.permissionsPolicy` because the call would throw and stop the
  WebAssembly program; unit test `TestWebPadMapping`, and the Web
  workflow now builds every branch and uploads the site as the
  `web-site` artifact so a branch can be tried in a browser before it
  deploys) the sticks move and look (`UseGameController`), the
  right trigger fires, A / X use, the bumpers switch weapons, View opens
  the automap and Menu Doom's menu; in menus and the intermission the
  D-pad, A and B act as arrows, Enter and Esc (`GameGamepad` turns
  buttons into the keys the views already handle). In the browser a
  "CLICK TO LOOK AROUND WITH THE MOUSE" prompt (Doom font) shows while
  mouse look is on but the pointer is not locked. The first download
  already had a progress bar (CGE's page) and the Phase 2 download its
  own progress line. Demo command `CLICKPROMPT`, autotest `click-prompt`.
- Unit tests: `tests/castle_doom_tests.lpr` (FPCUnit, console runner)
  checks the parsers without a window: both Freedoom WADs and PLAYPAL,
  E1M1's BSP (682 subsectors, polygon area 6712683, point-in-sector),
  MAP01, MUS to WAV rendering (header, rate, length) and rejecting junk,
  Freedoom's DEHACKED lump (par times, strings) and a `-deh` patch over
  it. Built with `castle-engine simple-compile`, run in the CI autotest
  job before the game autotests (about 3 s).
- glBSP GL nodes: maps whose BSP is only in glBSP's `GL_VERT` /
  `GL_SEGS` / `GL_SSECT` / `GL_NODES` lumps (after `GL_<map>`, in the
  WAD or a `.gwa` loaded with `-file`) load in all of glBSP's versions
  (V1, V2, V3, V5). `tools/make_glnodes.py` builds the test WADs with the
  real glBSP; autotest `glbsp-nodes` (CI installs glbsp).
- Music ahead of time: every level start queues the next map's song
  behind the intermission's (`TDoomMusic.Prefetch`), so it is rendered in
  frame slices while the level is played and the next level starts it at
  once ("Playing D_E1M2, rendered before") instead of synthesizing an
  8-second intro first (115-230 ms natively, more in WebAssembly). Songs
  no one will play soon are freed (`ReleaseUnneeded`; about 5 MB each);
  they used to stay in memory for the whole session.
- DeHackEd patches: `-deh` / `-bex` files and the WADs' `DEHACKED` lumps
  change the thing table ("Thing N": hit points, speed, width, height,
  mass, pain chance), the Misc values (initial health and bullets,
  bonus / armor / soulsphere / megasphere limits, armor classes, IDKFA
  armor, BFG cells per shot), "Ammo N" limits and clip sizes, and
  `[PARS]` par times, so Freedoom's own par times now show on the
  intermission. Autotest `dehacked` with `tools/testdata/test.deh`.
- DeHackEd frames and code pointers: `DoomStates` holds vanilla's state
  table (`tools/make_states.py` generates `doomstates_table.inc` from
  linuxdoom-1.10's info.c: 967 states, 137 mobjinfo rows, sprite and
  sound names, every code pointer as `TStateAction`); "Frame N" (sprite
  number, subnumber, duration, next frame), "Pointer N (Frame M)", BEX
  `[CODEPTR]` and a thing's frame, sound and bits fields edit it, and
  `ApplyStateTable` walks each thing's chains into per-frame sequences
  (sprite, tics, full bright, action) that `TDoomActor.PlayStates` plays.
  Attacks dispatch on the chain's code pointer (`AttackAction`:
  A_PosAttack one bullet, A_SPosAttack three, A_TroopAttack the imp
  fireball, A_SkullAttack the charge, A_VileAttack on the frame carrying
  it...), so a patch can give a monster another's attack. Side effects:
  walking animations at vanilla's rate (each frame twice), vanilla pain
  frames, full-bright muzzle flashes (Freedoom's lump marks the
  zombieman's and chaingunner's, which now show). Not covered: weapons'
  frames (the player's weapon animations are still the port's own),
  "Sprite" / "Sound" renumbering, thing fields of rows this port has no
  thing for (the player, projectiles), new monsters made from decoration
  rows (their AI stays the decoration's: none). Unit tests
  `TestVanillaTable`, `TestDerivedSequences` and the patched expectations
  in `TestPatchFile`; `test.deh` edits a frame, a pointer and a
  `[CODEPTR]` line.
- Windows installer: CI builds `castle-doom-<version>-win64-x86_64.msi`
  with WiX (`tools/make_msi_wxs.py`): Program Files, a Start menu
  shortcut, upgrades replace the older version.
- Mouse look sensitivity follows Doom's formula in radians per pixel
  (it was 0.15 radians, 8.6 degrees, per pixel: far too fast with a
  1000 DPI mouse); autotest `mouse-sensitivity`.
- macOS packages: CI builds `Castle DOOM.app` for Intel (x86_64) and
  Apple Silicon (aarch64) on GitHub's macOS runners and attaches both
  zips to releases (not signed or notarized: the first start needs
  right-click > Open).
- Palette-mapped weapon: the player's weapon and its flash go through
  the same `COLORMAP` rows as the world (`TDoomGraphics.ColormapCopy`,
  one copy per sprite frame and light level), so the light level,
  the visor and invulnerability's inverted row 32 match the walls exactly.
  Textures were already unfiltered up close (nearest magnification); far
  away they keep mipmaps, which Doom did not have, to avoid shimmer.
- Column fuzz: spectres and the weapon under partial invisibility are
  drawn as black specks in `R_DrawFuzzColumn`'s `fuzzoffset` pattern
  (50 entries of +1 / -1, at Doom's 320x200 grain, starting elsewhere
  every tic) instead of an evenly translucent silhouette. Spectres do it
  in the `DoomLighting` shader, the weapon with a fuzz copy of its
  image. Autotest `fuzz`.
- Palette-mapped lighting: the `DoomLighting` shader rounds each lit
  pixel to its `PLAYPAL` index (a 512x512 lookup image, 6 bits per
  channel, nearest palette colour for the rest) and takes the colour from
  the real `COLORMAP` row for its light level (a 256x34 image), so walls,
  flats and sprites show Doom's exact colours and banding, and
  invulnerability uses `COLORMAP` row 32 itself. Both images are made from
  the WAD and served as `doomgfx:/lut/...`. Demo command `PALMAP` switches
  back to the old multiply for comparison; autotest `palette`.
- Typed save names like `M_SaveSelect`: choosing a slot on Doom's save
  page edits its name with the `_` cursor (a new save starts with the
  map, kills and time, an old one with its name), letters / digits /
  punctuation in Doom's uppercase, 23 at most, Backspace, Enter saves,
  Esc cancels the edit; 1-6 do not pick slots while typing. Demo
  commands `TYPE:text` and `KEY:BACKSPACE`; autotest `typed-save-name`.
- Doom's menus in the game: Esc (and, in the browser, losing the pointer
  lock) opens Doom's main menu over the paused game (New Game, Options,
  Load, Save, Read This!, Quit), Esc again or a click beside the items
  resumes. Options (`M_OPTTTL`): End Game (asks `ENDGAME`), Messages on /
  off (`M_MSGON` / `M_MSGOFF`; off hides player messages but its own),
  Mouse Sensitivity (0..9 thermometer, a new setting) and Sound Volume
  (`M_SVOL`, effects and music on 16-step `M_THERM*` thermometers, also F4).
  Everything is remembered in the settings. In-game New Game goes through
  the title view's episode / skill start; Quit Game quits on the desktop
  and goes to the title in the browser. The text PAUSED and volume
  overlays are gone. Demo command `CORPSE:type:dist`; autotest
  `ingame-options`; the crusher and door tests no longer depend on the
  frame rate.
- Doom's title loop and menus: the title pages cycle like
  `D_DoAdvanceDemo` without the demos (Phase 1: TITLEPIC 170 tics,
  CREDIT 200, HELP2 200; Phase 2: TITLEPIC 11 s, CREDIT) and the menu
  appears with the first key or click, over the current page (Esc on the
  main menu closes it again; back from a game it is open at once). Read
  This! in the Phase 1 main menu and `F1` everywhere show HELP1 / HELP2
  (Phase 2: HELP). The in-game F2 / F3 menus are Doom's save and load
  pages (`M_SAVEG` / `M_LOADG`, slot borders, skull, arrows / Enter /
  Esc / mouse) drawn over the game by the same `TDoomMenuScreen` in
  overlay mode. Demo command `KEY:name`; autotests `title-pages`,
  `read-this`, `ingame-save-load`.
- Smaller first download on the web: the web workflow takes
  `freedoom2.wad` out of the data zip and publishes it as
  `play/freedoom2.zip` (10 MB instead of 28 MB uncompressed); choosing
  Freedoom Phase 2 (Options, a Phase 2 save, a MAPxx command line)
  downloads it with `TCastleDownload` (progress shown on the menu),
  mounts it with `TCastleZip.RegisterUrlProtocol` and carries on with
  what was asked. Saves keep naming `castle-data:/wads/freedoom2.wad`.
  The same path runs on the desktop with `--wad-base-url URL` (an
  autotest serves the zip locally). The level loading text was already
  there ("LOADING MAPxx..." for a frame before the synchronous build).
- Autotests in CI: `tools/run_autotests.py` runs 12 demo scripts (title
  menu, save round trip with gibs, knockback, door crushing a corpse,
  melee turn, Arch-vile raise, texture memory, MAP05 donut, MAP04 crusher
  stasis, pointer-lock pause, Icon of Sin death, settings persistence),
  each with its own `XDG_CONFIG_HOME`, and checks the log (no exception,
  the expected lines) and some saves' JSON. The `autotest` job in
  `build.yml` builds on Ubuntu with apt's FPC and the CGE snapshot, runs
  them under `xvfb-run` (Mesa), writes a summary table and keeps logs and
  screenshots as an artifact. About 1.5 minutes of tests.
- Esc and pointer lock like CGE's FPS examples (castle-engine.io/web
  "Pointer lock"): Esc pauses with a Doom-font PAUSED screen (click / Enter
  resume, Esc again goes to the title menu). In the browser Esc belongs to
  the browser and only releases the mouse, so the pointer lock's
  user-cancelled listener (`Container.PointerLock.AddUserCancelledListener`)
  opens the same pause; resuming with a click re-enables mouse look inside
  that user gesture, and a left click in the game while mouse look is
  wanted but lost takes the mouse back instead of firing. Before, Esc on
  the web left the game running with a free cursor and clicks never
  locked the mouse again.
- Memory: decoded wall textures and flats belong to the level that last
  asked for them (`TDoomGraphics.BeginLevel` / `ReleaseUnused`, a cache
  hit marks the whole animation group); once a new level's geometry is
  built, the rest are freed, and animation groups refill dropped frames
  when used again. E1M1 -> E1M2 -> E1M3 -> E1M1 frees 3-4.6 MB of
  decoded images at each change and ends with the same 120 textures and
  48 flats E1M1 started with (`Graphics: Freed ...` log line). Sprites
  and HUD patches stay cached (shared by all maps).
- Saves move between browsers and computers: a "Your saves" section on
  the home page lists the saves in this site's localStorage (same origin
  as `/play/`), exports them with the settings as one JSON bundle and
  imports one back (asking before it replaces slots); plain page
  JavaScript, no WebAssembly code. The desktop build reads and writes the
  same bundle (Options: *Export saves...* / *Import saves...*, or
  `--export-saves FILE` / `--import-saves FILE`; `GameSaveBundle`). Only
  the known file names are accepted.
- Settings that stay: sound effect and music volume on Doom's 0..15
  scales (F4 in the game opens a Doom-style sound volume menu with
  thermometer bars; the title Options panel has the same two rows), music
  on / off (`J`), light diminishing (`F`) and mouse look (`M`) are
  remembered in `settings.json` next to the saves (`GameSettings`, through
  `GameSaveStorage`: a castle-config: file on the desktop, localStorage on
  the web). The defaults keep the old mix (effects 15, music 8).
- The sky like Doom's: texture row 100 at eye height and one row per
  1/160 of slope (r_plane's `skytexturemid` with Doom's 160-pixel focal
  length; the sky used to be twice as tall), repeated downwards the way
  Doom wraps it below the horizon and row 0 stretched upwards for mouse
  look. Sky floors (`F_SKY1` as a floor flat, E2/E3 and a few Doom II
  maps) are not drawn, so the sky shows through like r_plane draws any
  sky plane; they still collide (the invisible collision scene). Demo
  command `LOOK:deg` pitches the view.
- The last vanilla sector specials: the donut (9, `EV_DoDonut`: the pillar
  lowers to the outer floor, the ring rises to it and takes its texture;
  MAP05), raise to the shortest lower texture (30 / 96, "-" ignored like
  Boom), perpetual platforms and crushers stopped by 54 / 89 / 57 / 74 go
  into stasis and resume where they were on the next start (53 / 87 and
  the crusher starts; `P_ActivateInStasis`), slow crushers drop to 1/8
  speed while something is under them until they reach the bottom
  (`T_MoveCeiling`; fast ones do not), the silent crusher (141) does not
  grind and clunks at both ends, and 57 (W1 crusher stop) exists. The
  demo command `LINE:n[:special]` activates any line for tests.
- Knockback and crushed corpses like Doom: every hit with an inflictor
  pushes by damage * 12.5 / mass (`P_DamageMobj`, info.c masses; a small
  killing hit from 64+ units below sometimes throws the target forward);
  monsters, corpses and barrels slide with `P_XYMovement`'s friction (none
  in the air, so a shot cacodemon drifts to the wall) and corpses slide off
  ledges; the player is pushed too (rocket blasts, demon bites; god mode
  and invulnerability still push), through the view's collision-checked
  move. The player's chainsaw and telefrags do not push. A ceiling coming
  down turns corpses (a quarter of their height) into `POL5` gibs that do
  not block doors, removes dropped items, and crushers hurt 10 every 4 tics
  (they hurt every tic before). Barrels block doors and get crushed; the
  Arch-vile does not raise crushed gibs (no "ghosts").
- Melee turns the player like Doom: a punch that finds a target faces it
  (`A_Punch`), the chainsaw pulls the view towards it 4.5 degrees a tic or
  jumps to 4.29 degrees short of it (`A_Saw`, the familiar jitter); the
  world asks the view to turn through `PlayerTurn`. During invulnerability
  the weapon and its flash are drawn in the inverted colormap too
  (inverted copies of the sprites; partial invisibility's fuzz still wins,
  as in `R_DrawPSprite`).
- Gibs and flying like Doom: a zombieman, shotgun guy, chaingunner, imp or
  SS killed with its health below minus its spawn health bursts
  (`XDEATH` frames, `DSSLOP`, `Gib:` log lines). Flyers follow
  `P_ZMovement`: they float 4 units a tic towards the target's height only
  when it is steeper than 1:3 away (far cacodemons keep their altitude),
  `P_Move`'s `floatok` lifts them over steps and under low ceilings in
  their way (`MF_INFLOAT`), they keep their height while in pain instead of
  dropping to the floor, and dead cacodemons and pain elementals fall under
  gravity (lost souls stay where they die). Hanging things do not bob in
  vanilla, so nothing to do there.
- The player shoots like Doom: `P_AimLineAttack` autoaim (straight ahead,
  then 5.625 degrees to each side, the slope window narrowed by the
  openings on the way), bullets and pellets traced in Doom units through
  `TraceLineAttack` with Doom's spreads (pistol and chaingun accurate on the
  first shot), melee over 64 units, missiles autoaimed too, and every
  gun-activated line the shot crosses is triggered. No more ray casts
  against the camera-facing sprite quads.
- The status bar face sits where Doom draws it (patch offsets applied).
- Doom's light diminishing as a shader instead of fog (`DoomLighting`):
  r_main.c's colormap arithmetic per pixel (walls and sprites by projected
  scale, floors and ceilings by distance, fake contrast, 32 integer
  colormap steps, so the light bands of the original show), the gun
  flash's extra light, the inverted colormap of invulnerability and the
  light amplification visor (which now lasts its 120 s). The weapon sprite
  is lit by the player's sector. `F` turns diminishing off (flat sector
  light).
- Monster bullets are traced like Doom (`P_AimLineAttack` / `P_LineAttack`):
  the monster faces its target, aims at its middle when in sight, and every
  pellet gets Doom's +-22.4 degree spread (+-45 degrees more against an
  invisible player); `TraceLineAttack` finds the first wall (one-sided, or
  above / below an opening) or body (monster, barrel, player) on the line,
  in Doom units. Monsters in the line of fire take the shot and fight back,
  misses leave puffs on the walls, and ledges block shots. Melee attacks also
  need a line of sight.
- The screen melt renders the old screen into a GPU texture
  (`TDrawableImage.RenderToImageBegin`, `Container.RenderControl`) and draws
  that, with no pixel read-back, so it works in the browser too (CGE has no
  WebGL `glReadPixels` yet); it skips the frame that started it, then follows
  real time.
- Music without the stall: the first 8 s of a song are rendered at once and
  played, the rest a slice per frame (12 ms budget, `TSongRenderer`), and the
  finished song takes over at the same position; the intermission track is
  prefetched. One fixed gain with a soft limiter for every song. No more seconds-long freeze at every level start in the
  browser (E1M1 used to block for 4 s there).
- Web performance: sprites are GUI textures (no power-of-two resize, no
  mipmaps on the CPU); the browser build went from about 2 to about 22 FPS
  on E1M1 with the world at full tic rate. `Perf:` / `PerfView:` log lines
  every 10 s show where the time goes.
- Palette flashes from `PLAYPAL` (`ST_doPaletteStuff`): `damagecount` /
  `bonuscount` like Doom, berserk red fading out, the radiation suit green.
  Each palette is palette 0 blended towards one colour, so
  `TDoomWad.PaletteTint` solves that colour and amount from the black and
  white entries and the view draws one full-screen rectangle with it.
- 3D sight checks (`CheckSight`, Doom's `P_CheckSight`): the `REJECT` table
  first, then the line from the viewer's eye (3/4 of its height) to the
  target with the vertical window narrowed at every opening crossed (higher
  floor, lower ceiling); monsters no longer see or shoot over ledges and
  out of pits. Used for waking (`MonsterLook`, ambush), attack decisions,
  the Arch-vile, the Icon of Sin shooter and the player's autoaim. On E1M1
  the two zombies in the pit below the start room no longer wake by sight.
- Fuzz: spectres are drawn as a dark translucent silhouette whose opacity
  changes every tic (`TDoomActor.Fuzz`: `AlphaMode = amBlend`, black
  unlit material, random `Transparency`), and with partial invisibility the
  player's weapon is drawn the same way, blinking back in the last seconds.
- BEX strings everywhere: pickup messages (`GOT*`), locked door / switch
  messages (`PD_*K` / `PD_*O`), the level title on entering a map and at the
  bottom of the automap (`HUSTR_E1M1`, `HUSTR_1`), the automap grid toggle
  (`AMSTR_GRIDON/OFF`), the Nightmare question (`NIGHTMARE`) and a quit
  question with a random quit message (`QUITMSG*` + `DOSY`, new in the
  title menu) come from the WAD's `DEHACKED`, so Freedoom's own wording is
  used; vanilla texts remain the fallback. The weapon is hidden on the
  automap. CI jobs have timeouts (a hung runner sat 2.5 hours once).
- Weapon raise / lower and the screen melt: switching weapons (keys,
  running out of ammo, a new weapon picked up, berserk) lowers the old one
  6 pixels per tic, swaps it out of view and raises the new one (`A_Lower` /
  `A_Raise`); no firing meanwhile; every level starts with the weapon coming
  up. Level → intermission, intermission → next level and the finales melt
  the old screen down in 160 columns like `f_wipe.c` (`DoomWipe`).
- Monsters use teleporters and walk-over lines like in Doom
  (`P_CrossSpecialLine` for non-players): crossing a 39 / 97 teleporter or a
  monster-only 125 / 126 from the front teleports them with fog at both
  ends (refused while something stands on the destination, except on MAP30
  where they telefrag), and they can trigger the walk-over door raise (4)
  and lifts (10, 88). Monster closets and teleport traps (MAP07's arena,
  many Freedoom maps) now work.
- Finales: the story text typed over a flat (3 tics per character, a key
  shows it all), then Doom 1's end picture (`CREDIT`, `VICTORY2`, `ENDPIC`)
  or the E3M8 bunny scroller with THE END, Doom 2's texts after MAP06, 11,
  20 and the MAP15 / MAP31 secret exits (the game then goes on), and the
  MAP30 cast call (each member walks, attacks now and then, dies on a key
  press). Texts, background flats and cast names come from the WAD's
  `DEHACKED` lump (BEX `[STRINGS]`, `DoomDehacked`), so Freedoom's own
  story is shown; music `D_VICTOR` / `D_READ_M` / `D_BUNNY` / `D_EVIL`.
- Sound propagation and ambush monsters: a player's shot floods from the
  player's sector through open two-sided lines (closed doors stop it,
  `ML_SOUNDBLOCK` lines let it through once) and marks the sectors it
  reaches (`NoiseAlert`, saved with the game). Idle monsters look every 10
  tics (`MonsterLook`, Doom's `A_Look`): a heard sector wakes them, except
  `MTF_AMBUSH` monsters, which also need a line of sight; otherwise they
  must see the player in their front half circle (or within melee range).
  The 3000-unit sight limit is gone. The log says why each one woke
  (`Wake:`) and how far each new noise went (`Noise:`).
- Persistent web saves: in the browser the save JSON goes to the page's
  `localStorage` (`GameSaveStorage`, through the JOB JavaScript bridge that
  CGE's web target already uses), keyed `castle-doom:castle-config:/saveN.json`,
  so saves on the Pages site survive reloads; the desktop still writes
  `castle-config:` files.
- Icon of Sin (MAP30): the boss shooter (89) wakes on sight or any shot,
  says `DSBOSSIT`, and after 181 tics spits a cube every 150 tics (every
  other one on the two easy skills) at the spawn spots (87) in turn; cubes
  fly through walls and become fire plus a random monster with Doom's odds,
  which telefrags anything in the spot (the player too). The brain (88)
  screams on pain, does not count as a kill, and its death sets off a row
  of explosions and ends the level 120 tics later. Cube flights, the target
  index and the death countdown are saved.
- Doom menu and skill levels: the title screen is Doom's own menu drawn from
  the WAD's `M_*` graphics over a dimmed `TITLEPIC` (`DoomMenu`): New Game,
  episode select (Doom 1 WADs), skill select with the Nightmare confirmation,
  Load Game with the six save slots, skull cursor, menu sounds, keyboard and
  mouse. The old engine-button screen is now the Options page (WADs, map,
  skill). Skills follow vanilla: thing flags (`MTF_EASY` / `NORMAL` / `HARD`),
  double ammo on 1 and 5, half damage on 1, and Nightmare's fast projectiles,
  fast demons, no reaction delay, attacks back to back and monster respawn
  (12 s, teleport fog). `-skill 1..5`; the skill is saved with the game.
- Save / load: F2 / F3 slot menus (6 slots, Doom font), F6 / F9 quick save /
  load, "Continue (quick save)" on the title screen, `-loadgame N`. The whole
  level state is JSON (`TDoomWorld.SaveState` / `LoadState` in
  `doomworld_save.inc`): player, sectors, lines, changed sidedefs, movers,
  switch timers, light timers, every actor with animation and references,
  camera and level time; saves record their WADs and refuse other WAD sets.
  Files are `castle-config:/save1..6.json` and `quicksave.json` (about
  120 KB for a map).
- Lost soul, Pain Elemental and Arch-vile behave like Doom: lost souls charge
  at 20 units/tic and slam whatever they hit (`StartSkullCharge`,
  `TicCharge`); Pain Elementals spit souls (refused above 20, killed at once
  when spawned into a blocked spot) and release three on death
  (`PainShootSkull`); Arch-viles raise corpses they touch with the heal
  frames and reversed death frames (`VileTryRaise`), and attack with a fire
  that tracks the target, then 20 damage + 70 splash + an upward throw if
  they still see it (`VileStartAttack`, `FollowVileFire`, `VileAttack`).
- ZDoom extended nodes: `XNOD`/`ZNOD` in NODES and the GL variants
  `XGLN`/`ZGLN`/`XGL2`/`ZGL2`/`XGL3`/`ZGL3` (in NODES or, as ZDBSP writes
  them, in SSECTORS), zlib via FPC's `zstream` (works on the web too); node
  children normalized to a format-independent flag; sidedef indices above
  32767 accepted. `tools/make_znodes.py` converts E1M1 to all six formats
  for testing; every format yields the same 682 polygons / 6,712,683 area.
- Doom's text font (`DoomFont`: STCFN patches composed into an image) for the
  player messages and the loading screen; the real intermission screen
  (`DoomIntermission`): WIMAP/INTERPIC background, WILV/CWILV level names,
  FINISHED, kills/items/secrets/time/par with Doom's count-up and sounds, the
  ENTERING screen, skip with use/fire.
- Monster infighting: monsters keep a `Target` (nil = player); damage from
  another monster retargets them, monster missiles hit other monsters (passing
  through the shooter's own species like Doom), zombie hitscans hit whoever
  stands in the line of fire, splash damage is attributed to the shooter,
  cyberdemons and spiders ignore splash.
- Boss-death triggers (`BossDeath`): E1M8 barons, E4M8 spiders and MAP07
  mancubi lower tag 666 floors; MAP07 arachnotrons raise tag 667 by the
  shortest lower texture; E4M6 cyberdemons blaze-open tag 666 doors; Keen
  opens tag 666 doors; E2M8 / E3M8 end the level.
- External WADs: `-iwad FILE`, `-file PWAD...`, `-warp MAP` on the command
  line, "Open IWAD..." / "Add PWAD..." / "Last WADs" in the menu (native file
  dialog, paths remembered in the user config). `TDoomWad` stacks files; lumps
  are looked up from the last file backwards so PWAD maps, textures, sprites
  (S_START/SS_START ranges), flats, sounds and music override the IWAD's.
- Automap (Tab): `DoomAutomap` draws seen linedefs with `DrawPrimitive2D` in
  Doom's colours, player arrow, zoom (+/-, wheel), 128-unit grid (G), reveal
  all (I). Lines are revealed per visited sector and its neighbours.
- Player projectiles: rockets, plasma balls and the BFG ball (40-tic charge,
  100d8 direct hit, 40-tracer spray over 90°) are real `TDoomActor` missiles
  (`SpawnPlayerMissile`, `BfgSpray`); rockets keep their splash damage.

## 1. Gameplay fidelity (vanilla behaviour not yet reproduced)

| Item | Why | Where | Size |
|---|---|---|---|
| **True fuzz from the background**: Doom's fuzz copies the pixel one row above or below, darkened by colormap 6; the shader cannot read the framebuffer, so the pattern is black specks instead. A screen-space pass (render the spectres into a mask, then shift and darken the scene there) would be exact. | Exact spectre look. | `DoomLighting`, `GameViewPlay` | M |
| **Item respawn / deathmatch starts**: not applicable to single player, but the flags are parsed. | Only if multiplayer ever happens. | - | - |

## 2. Presentation

| Item | Why | Where | Size |
|---|---|---|---|
| **DeHackEd new monsters**: frames, code pointers, weapons, projectiles and BEX `[SPRITES]` / `[SOUNDS]` renaming are done (see above); the weapons' bobbing / select / deselect chains are done too; new monsters built from decoration rows (no AI for them) are not. | The rest of what mods change. | `DoomDehacked`, `DoomThings` | M |
| **Browser frame rate**, measured (headless Chromium + SwiftShader on the live page, Chrome CPU profile, `PerfView:` statistics): a frame on E1M1 at the door spot draws 255 shapes = 255 draw calls (map 151 of its 206 per-texture shapes, sprites 104, one scene each); per frame the CPU time is ~94 ms in wasm (game logic 13 ms, the rest CGE's per-shape rendering and the music synth slice) + ~66 ms in the JOB JS bridge (`HaveSharedArrayBuffer`, `decode`, `Invoke_*`, then the WebGL calls: `bindBuffer`, `enable/disableVertexAttribArray`, `activeTexture`, `uniform*`), i.e. about 0.6 ms per shape, so the frame rate is the number of draw calls. Tried and reverted: splitting the static map geometry into 1024-unit cells for frustum culling (151 -> 249 map draw calls: textures repeat per cell and a 90-degree view covers most cells of a flat level). Done: (1) sprites in one scene per (light group, kind), each texture's quads merged by us in one persistent shape (`TSpriteBatch` / `TSpriteShape`; E1M1 door spot: sprites 104 -> 35 draw calls, 104 -> 9 scenes, the whole frame 255 -> 186 draw calls; CGE's own dynamic batching was tried in between: 8 merge slots a pass and shader relinks every frame from its pool shapes); (2) the map in a texture atlas with `fract` wrapping in the shader, padded tiles and no mipmaps (one shape per chunk and page: the frame 186 -> 56 draw calls, 12 for the map alone). Left: in CGE for the web, vertex array objects and cached uniform locations to cut WebGL calls per shape (every call crosses wasm -> JS); the atlas mipmaps are done (see above). | Playable speed on the Pages site. | `DoomActors`, CGE web renderer, `DoomGeometry` | M each |

## 3. Audio

| Item | Why | Where | Size |
|---|---|---|---|
| **OPL3 details** after Nuked OPL3 (done, see above): DMX's exact volume curve (a 128-entry table; the port uses 0.75 dB per total-level step from the linear product of velocity, volume and expression), its voice-stealing order and the OPL2 vibrato / tremolo depth bits, compared by ear or against a recording of the original driver. | Closer to the original mix. | `TOplSongRenderer` | S |
| **Stereo panning** for positional sounds is done by the engine, but Doom's `S_CLIPPING_DIST` falloff curve could be matched more closely. | Minor. | `DoomSound` | S |
| **PC speaker** sounds (`DP*`) are ignored on purpose; no change planned. | - | - | - |

## 4. Content and formats

| Item | Why | Where | Size |
|---|---|---|---|
| **UDMF, the rest**: maps load and play, ACS scripts run (done, see above); thing actions, `Thing_Move`, floor scrollers, pillars, friction / wind / current, `Plane_Copy`, ACS spawning and inventory done too; ACS's ACSF functions (CVars, user variables), `Thing_Projectile`, ACS libraries (`LOAD`, `LOADACS`) and thing specials done too; polyobjects (stage 1) done too; left are polyobjects' rest, the UDMF fields the map editor's panel does not edit yet (the back side's per-part ones), and the rendering fields (`docs/RENDERING_ROADMAP.md`). Also glBSP's `GL_LEVEL` markers for map names over 5 letters. | UZDoom maps that run their scripts. | `DoomUdmf`, `DoomMap`, `DoomWorld`, `DoomEditMap` | L (ACS), S-M others |
| **Rendering toward UZDoom**: per-wall texture offsets and scaling, coloured light and fog, brightmaps, GLDEFS lights, slopes, 3D floors, PK3 / long texture names, models, portals, post-processing; the staged plan with CGE mappings and tests is `docs/RENDERING_ROADMAP.md`. | Modern maps look as meant. | `DoomGeometry`, `DoomLighting`, `DoomActors`, `DoomWad` | S-L each |
| **Boom/MBF specials**: generalized, numbered, scrolling, friction / pusher, translucency, elevator, line teleport and transfer types, displacement and accelerative scrollers and deep water are done, per-sector skies, MBF's monster friction, deep water's colormaps as a palette remapping, the sky offsets of a transfer line and the sky behind upper walls between sky sectors of different skies too (see above); nothing left from Boom's list. | Big community map support. | `DoomMap`, `DoomGeometry`, `DoomLighting` | S each |
| **Demo playback** of `DEMO1..3` lumps (needs tic-exact movement; the player is driven by CGE's navigation, so this would need a Doom-style player physics mode). | Attract mode; hard. | large | L |
| **Heretic / Hexen games**: Hexen's map format is read (ZDoom-style maps for Doom, see above); the games themselves (their things, actions, classes, hubs) are out of scope unless someone wants them. | - | - | - |

## 5. Engine and tooling

| Item | Why | Where | Size |
|---|---|---|---|
| **More unit tests**: `DoomGeometry`'s sector chunks (needs the graphics cache without a window), the automap and HUD composition, the save file's round trip through `doomworld_save.inc` on a world without a viewport. | Faster, finer regression checks. | `tests/castle_doom_tests.lpr` | S |
| **Mobile, the rest**: Android builds, the on-screen keyboard and the App Bundle are done (see above); left are testing on devices (pause / resume and the GL context, the keyboard, performance), release signing keys in the repository's secrets (CI already uses them when they exist: `ANDROID_KEYSTORE_BASE64`...), 32-bit ARM (needs an FPC with a fixed ARM code generator), the browser's on-screen keyboard on phones (a focused `<input>` from the page script), and iOS (`castle-engine package --target=ios` on a macOS runner, needs Apple signing). | CGE's mobile support is a selling point. | `CastleEngineManifest.xml`, `.github/workflows/build.yml` | M |
| **Web gamepads in CGE itself**: the game's `GameGamepad` polls the Gamepad API through JOB (done, see above); a real `CastleInternalGameControllersWeb` backend inside CGE (`gamepadconnected` events, `mapping` other than `standard`) would serve every CGE web game. Best contributed upstream. | One less game-side workaround. | CGE `castlegamecontrollers`, `castlewindow_webassembly.inc` | M |
| **Performance**: `TicActors` on Phase 2's MAP11 (325 monsters, 835 actors, all awake) was profiled (see above): the actor-vs-actor loop of `TryMove2D` is 0.2 ms of the tic and sight 0.05 ms, so a thing grid waits until a map needs it; left are the sprite changes themselves (`AnimateTic` -> `ApplySprite`: the collision quad's coordinates, 0.3 ms, and the batch's dictionary lookup per frame change) and merging per-sector dynamic chunks that never actually move. | Headroom on big maps. | `DoomActors`, `DoomGeometry` | S-M |

## 6. Inspectability (Castle Game Engine's tools)

What the F8 inspector shows is done (see above). The rest makes the
project at home in the CGE editor and the inspector more useful during
play.

| Item | Why | Where | Size |
|---|---|---|---|
| **Try the designs in the CGE editor** on Windows (the editor is not built in CI): "Restart Editor (With Custom Components)", open `data/play.castle-user-interface` and `data/menu.castle-user-interface`, fix what the editor cannot show (the Doom controls render nothing without a WAD; a `Graphics`-less preview, e.g. a placeholder image, would help). | The editor workflow end to end. | the `Doom*` controls | S |
| **The map component in the editor**: `TDoomMapTransform` with its skill, monsters, extra light and PWADs properties is done (see above); try it in the editor on Windows (it builds in the design's first `Update`), give it a bounding box for the editor's camera framing, and editing in the editor's 3D view (vertex and thing gizmos writing back to a `DoomEditMap`, the route the in-game editor prepared). | A Freedoom level edited in the CGE editor. | `DoomMapTransform`, `DoomEditMap` | M |
| **More profiler sections**: the map load stages are done (see above); the atlas build and the music intro inside them, and the save / load paths, would tell more. Per-tic phases do not fit CGE's profiler tree (one node per call), so they stay in the `Perf:` lines. | Finer load timings. | `DoomGraphics`, `DoomMusic`, `GameViewPlay` | S |
| **Filter the main log too**: the filtered log is a second file (see above); filtering the main log and the inspector's Log tab needs CGE to let a game choose the log stream before `CastleAutoGenerated` initializes it (an upstream change). | One readable log. | CGE `CastleLog` | S |

## 7. Other suggested improvements

| Item | Why | Where | Size |
|---|---|---|---|
| **MAPINFO, the rest**: UMAPINFO, the common ZDoom MAPINFO keys, LANGUAGE, `include` and the intermission scripts' backgrounds are done (see above); `intermission` blocks are done too (see above); left are hubs, the per-map flags of other ports, intermission actions' text colours and the cast call's own members (`CastClass`). | Fuller PWAD support. | `DoomMapInfo`, `DoomIntermission`, `DoomFinale` | M |

## 8. New features (suggested)

| Item | Why | Where | Size |
|---|---|---|---|
| **Random maps, the next steps**: doors, a locked exit door, stairs, windows and secret closets are done (see above); left are more keys (a second lock on later maps, keys in side branches), lifts for height changes over 96, teleporters, outdoor areas with pillars, rooms that are not rectangles (cut a rectangle's corner with a diagonal node), and a seed typed in the menu. | More varied random levels; the BSP-from-splits idea keeps working as long as every leaf stays convex. | `DoomRandomMap`, `DoomMenu` | M |
| **Demos, the rest**: recording, playback, several levels, the menu, cheats, the browser, ghosts and the compact format are done (see above); left are choosing between several kept demos in the browser, a ghost picked from the menu (Options -> Race ghost...), the ghost's time on the intermission screen, and ghosts of random maps and PWADs (the race loads the IWAD's map today). | Replays; races. | `DoomDemo`, `GameViewPlay`, `GameViewMenu` | S |
| **Map editor, the rest**: done (see above: the 2D editor, play-test, exports with things and sky, the picture picker, multiple selection, rooms against walls, cuts, deletion, flags, typed values, flipping, copying sectors with holes, the 3D preview, opening PWADs, picking in 3D, the map list, texture alignment). UDMF maps load and save as UDMF and the panel edits their fields (see above); the back side's per-part fields, top / bottom scaling and typed texture names are done too. | A complete small editor. | `GameViewEdit`, `DoomEditMap`, `DoomExport` | M |

## Suggested next three

1. A ghost picked from the menu (S): Options -> Race ghost... opens a
   demo file (the browser's picker or `castle-config:` demos) and races
   it on the next game, as `--ghost` does (`GameViewMenu`, `DoomDemo`).
2. Several kept demos in the browser (S): `castle-config:` keeps only
   `last-demo.cdemo`; keep the last few with their maps and dates and
   let Play demo... / Race ghost... choose one (`DoomDemo`,
   `GameViewMenu`, `GameSaveStorage`).
3. The ghost's split times (S): while racing, a short message at each
   key pickup or secret says how far ahead or behind the ghost was at
   the same place (the tic of the track's nearest point to the pickup;
   `TDoomWorld.TicGhost`, `DoomDemo`'s tracks).

Mobile, the rest**: Android builds, the on-screen keyboard and the App Bundle are done (see above); left are testing on devices (pause / resume and the GL context, the keyboard, performance), release signing keys in the repository's secrets (CI already uses them when they exist: `ANDROID_KEYSTORE_BASE64`...), 32-bit ARM (needs an FPC with a fixed ARM code generator), the browser's on-screen keyboard on phones (a focused `<input>` from the page script), and iOS (`castle-engine package --target=ios` on a macOS runner, needs Apple signing). | CGE's mobile support is a selling point. | `CastleEngineManifest.xml`, `.github/workflows/build.yml` | M |
| **Web gamepads in CGE itself**: the game's `GameGamepad` polls the Gamepad API through JOB (done, see above); a real `CastleInternalGameControllersWeb` backend inside CGE (`gamepadconnected` events, `mapping` other than `standard`) would serve every CGE web game. Best contributed upstream. | One less game-side workaround. | CGE `castlegamecontrollers`, `castlewindow_webassembly.inc` | M |
| **Performance**: `TicActors` on Phase 2's MAP11 (325 monsters, 835 actors, all awake) was profiled (see above): the actor-vs-actor loop of `TryMove2D` is 0.2 ms of the tic and sight 0.05 ms, so a thing grid waits until a map needs it; left are the sprite changes themselves (`AnimateTic` -> `ApplySprite`: the collision quad's coordinates, 0.3 ms, and the batch's dictionary lookup per frame change) and merging per-sector dynamic chunks that never actually move. | Headroom on big maps. | `DoomActors`, `DoomGeometry` | S-M |

## 6. Inspectability (Castle Game Engine's tools)

What the F8 inspector shows is done (see above). The rest makes the
project at home in the CGE editor and the inspector more useful during
play.

| Item | Why | Where | Size |
|---|---|---|---|
| **Try the designs in the CGE editor** on Windows (the editor is not built in CI): "Restart Editor (With Custom Components)", open `data/play.castle-user-interface` and `data/menu.castle-user-interface`, fix what the editor cannot show (the Doom controls render nothing without a WAD; a `Graphics`-less preview, e.g. a placeholder image, would help). | The editor workflow end to end. | the `Doom*` controls | S |
| **The map component in the editor**: `TDoomMapTransform` with its skill, monsters, extra light and PWADs properties is done (see above); try it in the editor on Windows (it builds in the design's first `Update`), give it a bounding box for the editor's camera framing, and editing in the editor's 3D view (vertex and thing gizmos writing back to a `DoomEditMap`, the route the in-game editor prepared). | A Freedoom level edited in the CGE editor. | `DoomMapTransform`, `DoomEditMap` | M |
| **More profiler sections**: the map load stages are done (see above); the atlas build and the music intro inside them, and the save / load paths, would tell more. Per-tic phases do not fit CGE's profiler tree (one node per call), so they stay in the `Perf:` lines. | Finer load timings. | `DoomGraphics`, `DoomMusic`, `GameViewPlay` | S |
| **Filter the main log too**: the filtered log is a second file (see above); filtering the main log and the inspector's Log tab needs CGE to let a game choose the log stream before `CastleAutoGenerated` initializes it (an upstream change). | One readable log. | CGE `CastleLog` | S |

## 7. Other suggested improvements

| Item | Why | Where | Size |
|---|---|---|---|
| **MAPINFO, the rest**: UMAPINFO, the common ZDoom MAPINFO keys, LANGUAGE, `include` and the intermission scripts' backgrounds are done (see above); `intermission` blocks are done too (see above); left are hubs, the per-map flags of other ports, intermission actions' text colours and the cast call's own members (`CastClass`). | Fuller PWAD support. | `DoomMapInfo`, `DoomIntermission`, `DoomFinale` | M |

## 8. New features (suggested)

| Item | Why | Where | Size |
|---|---|---|---|
| **Random maps, the next steps**: doors, a locked exit door, stairs, windows and secret closets are done (see above); left are more keys (a second lock on later maps, keys in side branches), lifts for height changes over 96, teleporters, outdoor areas with pillars, rooms that are not rectangles (cut a rectangle's corner with a diagonal node), and a seed typed in the menu. | More varied random levels; the BSP-from-splits idea keeps working as long as every leaf stays convex. | `DoomRandomMap`, `DoomMenu` | M |
| **Demos, the rest**: recording, playback, several levels, the menu, cheats, the browser, ghosts and the compact format are done (see above); left are choosing between several kept demos in the browser, a ghost picked from the menu (Options -> Race ghost...), the ghost's time on the intermission screen, and ghosts of random maps and PWADs (the race loads the IWAD's map today). | Replays; races. | `DoomDemo`, `GameViewPlay`, `GameViewMenu` | S |
| **Map editor, the rest**: done (see above: the 2D editor, play-test, exports with things and sky, the picture picker, multiple selection, rooms against walls, cuts, deletion, flags, typed values, flipping, copying sectors with holes, the 3D preview, opening PWADs, picking in 3D, the map list, texture alignment). UDMF maps load and save as UDMF and the panel edits their fields (see above); the back side's per-part fields, top / bottom scaling and typed texture names are done too. | A complete small editor. | `GameViewEdit`, `DoomEditMap`, `DoomExport` | M |

## Suggested next three

1. The ghost's time on the intermission screen (S): a race's result
   ("0.71 s behind") is only logged today; show it under TIME / PAR
   next to the best time (`DoomIntermission`, `TViewPlay`'s ghost).
2. A ghost picked from the menu (S): Options -> Race ghost... opens a
   demo file (the browser's picker or `castle-config:` demos) and races
   it on the next game, as `--ghost` does (`GameViewMenu`, `DoomDemo`).
3. Several kept demos in the browser (S): `castle-config:` keeps only
   `last-demo.cdemo`; keep the last few with their maps and dates and
   let Play demo... / Race ghost... choose one (`DoomDemo`,
   `GameViewMenu`, `GameSaveStorage`).

Mobile, the rest (testing on devices, the release signing keys) needs
a device and the repository's secrets.

Still worth doing but out of this repository's hands: the browser frame
rate's remaining cost is in CGE's web renderer (vertex array objects,
cached uniform locations), best contributed upstream.
