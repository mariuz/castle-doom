{ The Doom game world on top of the map geometry: things, sector movers
  (doors, lifts, floors, ceilings, stairs), linedef specials (switches,
  walk-over triggers, teleports, exits), pickups, monster AI, projectiles,
  player weapons and damage.

  Everything runs at Doom's 35 tics per second, driven from the view's Update.
  Positions are kept in Doom units/coordinates; the CGE transforms are
  updated from them. }
unit DoomWorld;

interface

uses SysUtils, Classes, Generics.Collections, FpJson,
  CastleVectors, CastleTransform, CastleScene, CastleUtils,
  DoomWad, DoomGraphics, DoomMap, DoomGeometry, DoomThings, DoomActors, DoomSound, DoomDehacked, DoomLighting, DoomStates,
  DoomGeneralized, DoomDemo, DoomUdmf, DoomAcs, DoomSoundSeq, DoomTerrain;

const
  TicRate = 35;
  TicSeconds = 1 / TicRate;
  PlayerRadius = 16;
  PlayerHeight = 56;
  { LineOpening without a height: 3D floors do not count. }
  NoSlabZ = -1e30;
  { Player hitscans kept for the debug drawing. }
  MaxShotTrail = 16;
  PlayerViewHeight = 41;

type
  TAmmoType = (amClip, amShell, amCell, amMisl, amNoAmmo);
  TWeapon = (wpFist, wpPistol, wpShotgun, wpChaingun, wpMissile, wpPlasma, wpBfg, wpChainsaw, wpSuperShotgun);
  TWeapons = set of TWeapon;
  TDoomKey = (keyBlue, keyYellow, keyRed, skullBlue, skullYellow, skullRed);
  TKeys = set of TDoomKey;

  TPlayerState = record
    Health, Armor, ArmorType: Integer;
    Ammo, MaxAmmo: array [TAmmoType] of Integer;
    Weapons: TWeapons;
    Weapon: TWeapon;
    Keys: TKeys;
    Dead: Boolean;
    Message: String;
    MessageTics: Integer;
    { 0..1, red/yellow screen flashes for the view. }
    { Doom's damagecount / bonuscount: the red and gold palette flashes
      (ST_doPaletteStuff), counting down one per tic. }
    DamageCount, BonusCount: Integer;
    Kills, Items, Secrets: Integer;
    TotalKills, TotalItems, TotalSecrets: Integer;
    BerserkTics, InvulnerableTics, InvisibleTics, RadSuitTics, LightAmpTics: Integer;
    { The god mode cheat (Doom's CF_GODMODE): no damage, but unlike the
      invulnerability sphere no inverted colormap. }
    GodMode: Boolean;
    { Feet position and facing (Doom coordinates / degrees). }
    X, Y, Z: Single;
    Angle: Single;
    Sector: Integer;
    { Weapon animation: the attack frames' total and tics left, the
      frame index reached (its code pointer has run), the elapsed tic the
      gun flash started at (-1 none), the sprites of the weapon and flash
      frames (from the state table; '' for the weapon's usual sprite). }
    AttackTics, AttackTotal, AttackFrame, FlashStart: Integer;
    WeaponFrame: Char;
    FlashFrame: Char;
    WeaponSprite, FlashSprite: String;
    { The gun flash's extra light (A_Light1 / A_Light2), 0..2 light steps. }
    ExtraLight: Integer;
    Refire: Boolean;
    { The trigger is held (every frame the view fires; MBF21's A_RefireTo):
      unlike Refire, also before the first shot of a cycle. }
    FireHeld: Boolean;
    { Weapon change (A_Lower / A_Raise): 0 ready, 1 lowering, 2 raising;
      the offset below WEAPONTOP in Doom pixels (0 up .. 96 out of view);
      the weapon that comes up once the old one is down. }
    WeaponSwitch: Integer;
    WeaponOffset: Single;
    PendingWeapon: TWeapon;
    { Where the switch is in the weapon's deselect / select chain (the
      frame index and the tics left in it; 0 tics: the frame is entered
      next tic) and the tic it began at (for the log). }
    SwitchFrame, SwitchFrameTics: Integer;
    SwitchStart: Int64;
    { The ready frames playing: 0 the weapon's own loop, else the state a
      ready frame's jump (A_WeaponJump, A_CheckAmmo, A_RefireTo) went to,
      played until it reaches the ready or attack state; and the tic that
      chain (or the own loop, after a jump came back) started at. }
    ReadyState: Integer;
    ReadyStart: Int64;
    { Status bar face: tics left for the "ouch" / "evil grin" expressions. }
    FaceTics: Integer;
    FaceState: Integer;
  end;

  { A player hitscan for the debug drawing (TDoomWorld.ShotTrail). }
  TShotTrailItem = record
    X1, Y1, Z1, X2, Y2, Z2: Single;
    Hit: Boolean;
  end;

  TDoomWorld = class;

  { Projectiles and visual effects spawned by the world (not in THINGS). }
  TEffectKind = (ekPuff, ekBlood, ekTeleFog, ekBarrelExplosion,
    ekBal1, ekBal2, ekBal7, ekRocket, ekRevenantRocket, ekFatShot, ekArachPlasma,
    ekPlasmaBall, ekBfgBall, ekVileFire,
    { Icon of Sin: the spawn cube, its fire, the explosions when the brain dies. }
    ekSpawnShot, ekSpawnFire, ekBrainExplosion);

  { mkElevator: Boom's elevators (227-238), floor and ceiling together;
    mkToggle: Boom's instant plat toggles (211, 212), kept in stasis
    with the original floor in ReturnTarget. }
  TMoverKind = (mkDoor, mkLift, mkFloor, mkCeiling, mkCrusher, mkElevator, mkToggle, mkPillar);

  { A polyobject moving (TDoomMap.Polyobjs): turning (Speed degrees a tic,
    signed) or sliding (Speed units a tic along DX, DY); Left of this leg
    (degrees / units, < 0 forever) of Total. Doors wait Delay tics
    (Phase 1) and go back (Phase 2). }
  TPolyMoveKind = (pkRotate, pkMove, pkSlide, pkSwing);
  TPolyMove = record
    Poly: Integer;
    Kind: TPolyMoveKind;
    Speed, DX, DY, Left, Total: Single;
    Delay, Wait, Phase: Integer;
  end;
  { mpStasis: a stopped perpetual lift or crusher (EV_StopPlat,
    EV_CeilingCrushStop) that a new start resumes (P_ActivateInStasis). }
  TMoverPhase = (mpMoving, mpWaiting, mpDone, mpStasis);

  TSectorMover = class
  public
    World: TDoomWorld;
    Sector: Integer;
    Kind: TMoverKind;
    MovesCeiling: Boolean;
    Target: Single;
    Speed: Single; { units per tic }
    Direction: Integer;
    WaitTics: Integer; { how long to wait at Target before returning }
    WaitLeft: Integer;
    HasReturn: Boolean;
    ReturnTarget: Single;
    Perpetual: Boolean;
    Phase: TMoverPhase;
    { The phase to resume when leaving mpStasis. }
    StasisPhase: TMoverPhase;
    { Crushers: their own speed; slow ones go at 1/8 of it while something
      is under them (T_MoveCeiling), back at full speed from the bottom. }
    NormalSpeed: Single;
    SlowsWhenCrushing: Boolean;
    { Silent crusher (141): no grinding, a stop sound at both ends. }
    Silent: Boolean;
    StartSound, StopSound, MoveSound: String;
    Emitter: TCastleTransform;
    { Floor / ceiling texture to apply when done (numeric/trigger change
      types; the ceiling one for Boom's generalized ceilings). }
    NewFloorTex, NewCeilingTex: String;
    { Boom's generalized change types: the sector special when done. }
    ChangeSpecial: Boolean;
    NewSpecial: Integer;
    { Elevators: the ceiling's height above the floor, kept while moving. }
    Gap: Single;
    { Pillars: where the ceiling goes and how fast (the floor: Target,
      Speed). }
    CeilTarget, CeilSpeed: Single;
    constructor Create(const AWorld: TDoomWorld; const ASector: Integer; const AKind: TMoverKind);
    destructor Destroy; override;
    procedure Start;
    procedure Tic;
    function Height: Single;
    procedure SetHeight(const H: Single);
  end;
  TSectorMoverList = {$ifdef FPC}specialize{$endif} TObjectList<TSectorMover>;

  TButtonTimer = record
    Line: Integer;
    TicsLeft: Integer;
  end;

  TActivation = (acUse, acCross, acShoot);

  TAcsSpots = array of TVector3;

  TDoomWorld = class
  strict private
    { Set by a failed TryMove2D when only the mover's height was wrong
      (P_TryMove's floatok), with the floor height of the opening. }
    FFloatOk: Boolean;
    { Some living monster is a friend this tic (TicActors). }
    FHaveFriends: Boolean;
    { MBF's monster_backing (from MonsterBacking, saved; the demo command
      BACKING toggles it). }
    FMonsterBacking: Boolean;
    { MBF's P_SmartMove (staying on lifts, avoiding crushing ceilings; on
      by default as in MBF; saved, the demo command SMARTMOVES toggles
      it) and the drop a move may take (24; 128 for a jumping dog). }
    FSmartMoves: Boolean;
    FDropoffLimit: Single;
    { Line grid query results (TDoomMap.LinesInBox / LinesNearSegment),
      one buffer per caller so that none overwrites another's. }
    FLinesSight, FLinesMove, FLinesShot, FLinesMissile: TLineList;
    FFloatZ: Single;
    { MBF21 jumps and flag changes logged (a cap: they repeat every walk). }
    FJumpLogs: Integer;
    { Boom's deep water: the colormap of the viewer's region and its tint. }
    FColormapName: String;
    FColormapTint: TVector4;
    { A swimmable 3D floor the eye is in (-1 none); the player swims. }
    FWaterSlab: Integer;
    FSwimming: Boolean;
    FSwimSurface: Single;
    FWad: TDoomWad;
    FGraphics: TDoomGraphics;
    FSounds: TDoomSounds;
    FMap: TDoomMap;
    FGeometry: TDoomGeometry;
    FItems: TCastleRootTransform;
    { The viewport's tree as the engine's inspector (F8) shows it: the map
      scenes under "Map", the things under "Things", the sprite batch
      scenes under "Sprites". }
    FMapGroup, FThingsGroup, FSpritesGroup: TCastleTransform;
    { The scenes the things are drawn in (DoomActors). }
    FSpriteBatch: TSpriteBatch;
    FActors: TDoomActorList;
    FMovers: TSectorMoverList;
    FButtons: array of TButtonTimer;
    FTic: Int64;
    FTicAccum: Single;
    { Time spent per stage (seconds), logged as "Perf:" every 10 s. }
    FPerf: array [0..7] of Double;
    FPerfTics, FPerfFrames: Integer;
    FPerfClock: Double;
    FExitRequested: Boolean;
    FSecretExit: Boolean;
    FLightSectors: array of Integer;
    FLightTimers: array of Integer;
    FLightPhase: array of Integer;
    FPlayerEmitter: TCastleTransform;
    FOldPlayerX, FOldPlayerY: Single;
    FRayOrigin, FRayDir: TVector3;
    FHaveRay: Boolean;
    FDoomStartX, FDoomStartY, FDoomStartAngle: Single;
    FHaveStart: Boolean;
    FBfgCountdown: Integer;
    { The weapons' attack and flash frames from the state table. }
    FWeaponSeqs, FFlashSeqs: array [TWeapon] of TFrameSeq;
    { The deselect (A_Lower), select (A_Raise) and ready (A_WeaponReady)
      chains of each weapon, from the live state table. }
    FDownSeqs, FUpSeqs, FReadySeqs: array [TWeapon] of TFrameSeq;
    { A_ReFire reached with the trigger held: the attack starts over. }
    FRefirePending: Boolean;
    { The attack and flash frames playing (the weapon's own, or a chain
      an MBF21 weapon jump started), and the state a pointer asked to
      jump to this frame (-1 none). }
    FCurWeaponSeq, FCurFlashSeq: TFrameSeq;
    FWeaponJump: Integer;
    { MBF21's NOAUTOFIRE: the held trigger waits for a release. }
    FNoAutofire: Boolean;
    { The ready frames' sounds and code pointers were logged since the
      weapon came up (once, not every cycle). }
    FReadyLogged: Boolean;
    { The chain of Player.ReadyState (walked once per state) and how many
      ready jumps ran this tic (a chain jumping to itself stops at 16). }
    FReadyJumpSeq: TFrameSeq;
    FReadyJumpFor, FReadyJumps: Integer;
    { A jump and its return were logged since the weapon came up. }
    FReadyJumpLogged: Boolean;
    { Demos (DoomDemo): the recorder or the player (the view owns them),
      the world's own random numbers while one runs, and the last
      checksum a replayed tic made. }
    FDemoRec: TDemoRecorder;
    FDemoPlay: TDemoPlayer;
    FOwnRandom: Boolean;
    FRandState: Cardinal;
    FCheckTic: Int64;
    FCheckHash: Cardinal;
    FDemoDesync: Boolean;
    { --ghost: a recording's path through this level drawn as a
      see-through player (not one of FActors: no save, no checksum). }
    FGhost: TDoomActor;
    FSectorLook: array of Integer;
    FGhostTrack: TGhostTrack;
    FGhostIndex: Integer;
    FGhostMoving, FGhostFinished: Boolean;
    FReplayCameraPos, FReplayCameraDir: TVector3;
    { Icon of Sin: next spawn spot, A_BrainSpit's "easy" toggle, tics left
      until the dead brain ends the level, and where it was. }
    FBrainTargetIndex: Integer;
    FBrainEasy: Boolean;
    FBrainDeathTics: Integer;
    FBrainX, FBrainY: Single;
    { Sector heard the player fire (Doom's sector_t.soundtarget). }
    FSectorSound: array of Boolean;
    { Lines whose special monsters may trigger by walking over them. }
    FMonsterCrossLines: array of Integer;
    FDynamic: array of Boolean;
    { ACS (DoomAcs, doomworld_acs.inc): the map's scripts, the host that
      runs their actions here, the world and global variables (kept for
      the game), what was logged once, and which side of its line the
      player set off the last special from. }
    FAcs: TAcsVM;
    FPolyMoves: array of TPolyMove;
    { Where polyobject sounds come from; how deep mirrored actions go. }
    FPolyEmitter: TCastleTransform;
    FPolyMirrorDepth: Integer;
    { The WADs' SNDINFO and SNDSEQ (polyobjects' sounds). }
    FSoundSeqs: TSoundSequences;
    { TERRAIN: the WADs' table (nil without one), each sector's terrain
      (-1 none) cached with the floor flat it was found for, the sectors
      whose friction is their terrain's, and the splash actor classes
      drawn here (sprite and frames; pointers stay valid for the level). }
    FTerrain: TTerrainTable;
    FSectorTerrain: array of Integer;
    FSectorTerrainFlat: array of String;
    FTerrainFriction: array of Boolean;
    FSplashClasses: TStringList;
    FSplashInfos: array of TThingInfo;
    { The player's height last tic (a landing: from above the floor). }
    FPlayerLastZ: Single;
    { Footsteps (TicPlayerTerrain): where the player was last tic, and
      which foot steps next. }
    FStepLastX, FStepLastY: Single;
    FStepRightFoot: Boolean;
    FPlayerFootClip: Single;
    FAcsHost: TAcsHost;
    FAcsGlobals: TAcsGlobals;
    FAcsLogged: TStringList;
    FActivationSide: Integer;
    procedure ComputeDynamicSectors;
    { The two sides' floor and ceiling heights where (X, Y), projected on
      the line, lies (they differ along a line on slopes), and the
      opening between them. }
    { Z (not NoSlabZ): the height whose side of the 3D floors counts. }
    procedure LineOpening(const Line: Integer; const X, Y: Single;
      out OpenBottom, OpenTop, LowFloor: Single; out FloorsDiffer, CeilingsDiffer: Boolean;
      const Z: Single = NoSlabZ);
    procedure SpawnThings;
    { The height whose side of a 3D floor an actor is on: its feet plus a
      step (a flyer's middle). }
    function SlabSideZ(const A: TDoomActor): Single;
    { LoadMap, optionally restoring a saved game (State <> nil). }
    procedure LoadMapCore(const MapName: String; const KeepInventory: Boolean; const State: TJSONObject);
    procedure RestoreMapState(const State: TJSONObject);
    procedure RestoreDynamicState(const State: TJSONObject);
    procedure RunTic;
    procedure TicActors;
    procedure TicGhost(const Steps: Integer);
    { UDMF sectors' light colour and fog for the things in them
      (TSpriteBatch.LookFor indices, 0 = none). }
    procedure BuildSectorLooks;
    { A thing's light and look from sector Sec. }
    procedure LightActor(const A: TDoomActor; const Sec: Integer);
    procedure TicMonster(const A: TDoomActor);
    { Height of a flying monster: P_ZMovement's floating towards the target,
      and its corpse falling (lost souls stay where they die). }
    { A thing's middle in a swimmable 3D floor. }
    function InWater(const A: TDoomActor): Boolean;
    { MBF's friends: on the player's side (MF_FRIEND). }
    function IsFriend(const A: TDoomActor): Boolean;
    { A friend, or a missile a friend fired. }
    function FriendSource(const A: TDoomActor): Boolean;
    { The nearest hostile monster a friend sees (within 2048), nil none. }
    function FindEnemyFor(const A: TDoomActor): TDoomActor;
    { A friend without an enemy: wakes on seeing the player or an enemy,
      walks back to within 128 of the player. True when the chase should
      not go on (no target to chase). }
    function TicFriend(const A: TDoomActor): Boolean;
    { A helper dog following the player within 144 with a ledge up to 128
      deep 16 units ahead (MBF's dog_jumping): it keeps going to jump. }
    function DogAtLedge(const A: TDoomActor): Boolean;
    function LookForFriend(const A: TDoomActor): Boolean;
    { MBF's P_NewChaseDir: A (a monster with a missile attack, not a lost
      soul) backs away from its target when that fights in melee only and
      is within 128, or is the player within 192 with a FLEEMELEE weapon
      (the fist, the chainsaw); friends do not back from friends. }
    function BacksAway(const A: TDoomActor; const Dist: Single; out Why: String): Boolean;
    { MBF's P_IsOnLift: Sec's floor is a moving lift, or a lift line
      (vanilla's and Boom's lift and floor-to-lowest types) tags it. }
    function SectorIsLift(const Sec: Integer): Boolean;
    { MBF's P_IsUnderDamage: the direction (1 up, -1 down) of a moving
      ceiling or crusher over A's sector, 0 none. }
    function UnderDamage(const A: TDoomActor): Integer;
    procedure SpawnHelperDog(const X, Y, Angle: Single);
    { TERRAIN (LoadTerrain at the level's start). }
    procedure LoadTerrain;
    procedure TicPlayerTerrain(const Sec: Integer);
    { The terrain of the sector's floor flat, -1 none. }
    function SectorTerrain(const Sec: Integer): Integer;
    { The info drawing a ZDoom splash class (WaterSplash...), nil none. }
    function SplashInfo(const SplashClass: String): PThingInfo;
    function SpawnSplashActor(const SplashClass: String; const X, Y, Z: Single): TDoomActor;
    { A thing (Who; nil = the player) lands or a missile hits the floor
      at (X, Y, Z) in sector Sec: its terrain's splash, if any. }
    procedure SplashOf(const T: Integer; const X, Y, Z: Single; const Where: String;
      const Small: Boolean; const Who: TDoomActor; const What: String; const Alert: Boolean = true);
    { A splash where a fall or a missile from OldZ to NewZ went into a
      swimmable 3D floor's water (its top flat's terrain). }
    function WaterSlabSplash(const Sec: Integer; const X, Y, OldZ, NewZ: Single; const Small: Boolean;
      const Who: TDoomActor; const What: String): Boolean;
    procedure TerrainSplash(const X, Y, Z: Single; const Sec: Integer; const Small: Boolean;
      const Who: TDoomActor; const What: String);
    { How deep a thing standing at that place sinks (its terrain's
      footclip), 0 off the floor. }
    function FootClipAt(const Sec: Integer; const X, Y, Z: Single): Single;
    { The sector has Boom friction (its type's bit) or its terrain's. }
    function HasFriction(const Sec: Integer): Boolean;
    procedure WaterFall(const A: TDoomActor; const SinkSpeed: Single);
    procedure TicFloat(const A: TDoomActor);
    { P_XYMovement for knocked-back monsters, corpses and barrels. }
    procedure TicPush(const A: TDoomActor);
    procedure TicPlayerPush;
    procedure AddLightSector(const Sec: Integer);
    { Boom's elevators: floor and ceiling of Sec to floor height Target. }
    procedure DoElevator(const Sec: Integer; const Target: Single);
    { Hexen's pillars: floor and ceiling to their targets at once. }
    procedure DoPillar(const Sec: Integer; const FloorTarget, CeilTarget, Speed: Single);
    { Boom's instant plat toggle (EV_DoPlat toggleUpDn): the floor jumps to
      the ceiling, crushing what is there, and back on the next use. }
    procedure DoToggle(const Sec: Integer);
    { Boom's light strobing lines (156, 172, 193). }
    procedure StartStrobe(const Sec: Integer);
    { EV_DoChange: the sector takes Model's floor texture and special. }
    procedure ChangeFloorTo(const Sec, Model: Integer);
    { P_FindModelFloorSector: a neighbour with its floor at Height, -1. }
    function FloorModel(const Sec: Integer; const Height: Single): Integer;
    { Boom's carrying floors (252, 253): things standing on them gain
      momentum each tic (T_Scroll's sc_carry). }
    procedure TicCarry;
    { Boom's displacement and accelerative scrollers (T_Scroll with a
      control sector): the map's offsets and this tic's carry. }
    procedure TicScrollers;
    { Boom's deep water: the viewer's region (TDoomGeometry.WaterView)
      and its colormap's tint (ColormapTint). }
    procedure UpdateWaterView(const EyeZ: Single);
    { The offset of what runtime scroller I moves (saves). }
    function ScrollerOffset(const I: Integer): TVector2;
    procedure RestoreScrollers(const Arr: TJSONArray);
    { Boom's wind, currents and point pushers (T_Pusher). }
    procedure TicPushers;
    { The momentum kept each tic on the floor of Sec: Boom's friction
      where the sector type has the friction bit, Doom's elsewhere. }
    function FrictionAt(const Sec: Integer): Single;
    procedure TicMissile(const A: TDoomActor);
    procedure TicMovers;
    procedure TicLights;
    procedure TicPlayer;
    procedure RevealAutomap;
    procedure TicButtons;
    procedure CheckPickups;
    procedure CheckCrossings;
    function TryMove2D(const A: TDoomActor; const NX, NY: Single; out BlockedByLine: Integer): Boolean;
    function LineBlocksMissile(const Line: Integer; const X, Y, Z: Single): Boolean;
    function SightClear(const X1, Y1, X2, Y2: Single): Boolean;
    { P_CheckSight: REJECT, then the 2D line plus the vertical window through
      every opening on the way, from an eye at EyeZ to a target from Z2 to
      Z2 + H2. }
    function CheckSight(const X1, Y1, EyeZ: Single; const S1: Integer;
      const X2, Y2, Z2, H2: Single; const S2: Integer): Boolean;
    { Monster A can see the player / its current target. }
    function SightToPlayer(const A: TDoomActor): Boolean;
    function SightToTarget(const A: TDoomActor): Boolean;
    { A_Look: True when an idle monster notices the player. }
    function MonsterLook(const A: TDoomActor; out Reason: String): Boolean;
    procedure MonsterAttack(const A: TDoomActor);
    procedure MonsterHitscan(const A: TDoomActor);
    { P_LineAttack in Doom units: from (X, Y, Z) along Angle (degrees) with
      Slope (height per unit of distance) up to Range. Returns the nearest
      body hit (a shootable actor, or the player when HitPlayer) or, when
      none comes first, the wall point (HitWall). Shooter is never hit. }
    procedure TraceLineAttack(const Shooter: TDoomActor; const X, Y, Z, Angle, Slope, Range: Single;
      out HitActor: TDoomActor; out HitPlayer, HitWall: Boolean; out HX, HY, HZ: Single);
    procedure SpawnPuff(const X, Y, Z: Single);
    procedure SpawnMissileOf(const A: TDoomActor; const K: TEffectKind; const AngleOfs, Pitch, HOfs, VOfs: Single);
    procedure Mbf21FrameAction(const A: TDoomActor);
    { A projectile's flight frames from the state table (with their code
      pointers), once, on its first tic. }
    procedure StartFlyFrames(const A: TDoomActor);
    procedure RipLog(const A: TDoomActor; const What: String);
    { A monster's see / death sound: at full volume (everywhere) for the
      spider mastermind, the cyberdemon and MBF21's FULLVOLSOUNDS. }
    procedure PlayThingSound(const A: TDoomActor; const Sound: String);
    { MBF21's jumps: play the thing's chain from state S, in the AI state
      of the chain that holds it (walking, attacking, in pain), else in
      the current one; S_NULL removes the thing. }
    procedure JumpToState(const A: TDoomActor; const S: Integer; const Why: String;
      const Classify: Boolean = true);
    { The place, height and sector of the thing's target (OfTracer false;
      awake monsters always have one, the player when Target is nil) or
      tracer (the player for TracerSet without an actor); false without. }
    function OtherPosition(const A: TDoomActor; const OfTracer: Boolean; out X, Y, Z, H: Single;
      out Sec: Integer): Boolean;
    procedure Mbf21Attack(const A: TDoomActor; const Action: TStateAction; const S: Integer);
    procedure SpawnMissile(const A: TDoomActor);
    procedure SpawnPlayerMissile(const Kind: TEffectKind; const AngleOfs: Single = 0; const PitchOfs: Single = 0;
      const HOfs: Single = 0; const VOfs: Single = 0);
    procedure BfgSpray(const X, Y: Single);
    procedure ExplodeMissile(const A: TDoomActor; const X, Y, Z: Single);
    procedure KillActor(const A: TDoomActor; const Killer: TDoomActor = nil; const ByPlayer: Boolean = true);
    procedure BossDeath(const A: TDoomActor);
    procedure NightmareRespawn(const A: TDoomActor);
    procedure PerfLog;
    procedure BrainAwake(const A: TDoomActor);
    procedure TicBrainShooter(const A: TDoomActor);
    procedure BrainSpit(const A: TDoomActor);
    procedure TicSpawnCube(const A: TDoomActor);
    procedure StartBrainDeath(const A: TDoomActor);
    procedure TicBrainDeath;
    function SpawnEffectAt(const Kind: TEffectKind; const X, Y, Z: Single; const Tics: Integer): TDoomActor;
    function SpawnFog(const X, Y, Z: Single; const Sec: Integer): TDoomActor;
    function SpawnMonster(const TypeNum: Integer; const X, Y, Z: Single): TDoomActor;
    procedure StartSkullCharge(const A: TDoomActor);
    procedure StopSkullCharge(const A: TDoomActor);
    procedure TicCharge(const A: TDoomActor);
    procedure PainShootSkull(const A: TDoomActor; const AngleDeg: Single);
    function CanRaise(const Num: Integer): Boolean;
    { A_VileChase, and MBF21's A_HealChase with its heal state and sound
      (HealState -1: the Arch-vile's own frames). }
    function VileTryRaise(const A: TDoomActor; const HealState: Integer = -1; const HealSound: Integer = 0): Boolean;
    procedure VileStartAttack(const A: TDoomActor);
    procedure VileAttack(const A: TDoomActor);
    procedure FollowVileFire(const F: TDoomActor);
    function SameSpecies(const A, B: TDoomActor): Boolean;
    function ProjectileImmune(const Target, Shooter: TDoomActor): Boolean;
    function InfightImmune(const Target, Attacker: TDoomActor): Boolean;
    function TargetAlive(const A: TDoomActor): Boolean;
    procedure TargetPosition(const A: TDoomActor; out TX, TY, TZ, TRadius: Single);
    function FloorRaiseToTexture(const Sec: Integer): Single;
    { P_FindShortestTextureAround / P_FindShortestUpperAround: the height
      of the shortest lower (upper) texture on the sector's two-sided
      lines, 0 when there is none. }
    function ShortestTexture(const Sec: Integer; const Upper: Boolean): Integer;
    procedure ExplodeBarrel(const A: TDoomActor);
    procedure RadiusDamage(const X, Y, Z: Single; const Radius, Damage: Integer; const Source: TDoomActor);
    { A body bullets and autoaim can hit (MF_SHOOTABLE and alive). }
    function Shootable(const O: TDoomActor): Boolean;
    { P_AimLineAttack: from (X, Y, Z) along Angle up to Range, the first
      shootable body seen through the openings on the way, within the
      player's vertical view (slopes -100/160 .. 100/160). Returns the slope
      to the middle of its visible part; Target nil (and 0) if none. }
    function AimLineAttack(const Shooter: TDoomActor; const X, Y, Z, Angle, Range: Single;
      out Target: TDoomActor): Single;
    { The player's angle (degrees) and the camera's pitch as a slope. }
    procedure PlayerLook(out Angle, Slope: Single);
    { P_BulletSlope / P_SpawnPlayerMissile: autoaim straight ahead, then
      5.625 degrees to each side. Angle is the angle that found a target
      (the player's angle if none); without a target Slope follows the
      camera's pitch (0 without mouse look, like Doom). }
    function PlayerAim(const Range: Single; out Angle, Slope: Single): Boolean;
    { P_LineAttack for the player: trace, damage or puff, and shoot the
      gun-activated lines the shot crossed. Returns the body hit. }
    function PlayerLineAttack(const Angle, Slope, Range: Single; const Damage: Integer): TDoomActor;
    procedure UpdateWeaponAnimation;
    procedure AdvanceWeaponFrames;
    procedure UpdateWeaponFlash(const Elapsed: Integer);
    procedure WeaponAction(const Action: TStateAction; const State: Integer = -1);
    { MBF21's weapon pointers, their arguments from state S. }
    procedure Mbf21WeaponAction(const Action: TStateAction; const S: Integer);
    { Ammo a shot of the weapon takes (MBF21's "Ammo per shot", else
      vanilla's: the BFG's cells, the super shotgun's 2, 1). }
    function AmmoCost(const W: TWeapon): Integer;
    { Run the code pointer of frame I of the playing attack. }
    procedure RunWeaponFrame(const I: Integer);
    { Play the weapon's chain from state S (an MBF21 weapon jump); false
      when it ends the attack (the ready, raise or lower state). }
    function JumpWeapon(const S: Integer): Boolean;
    procedure BuildWeaponSeqs;
    function StepWeaponSwitch(const Seq: TFrameSeq; const Lowering: Boolean): Boolean;
    procedure SetReadyFrame;
    procedure RunReadyFrame(const Seq: TFrameSeq; const I, Total: Integer);
    { A ready frame's jump to state S: the ready loop again, the attack,
      or another chain played as ready frames. }
    procedure ReadyJumpTo(const S: Integer);
    { The weapon's attack frames from the first (A_WeaponReady's or
      A_ReFire's P_FireWeapon, after the ammo check). }
    procedure StartAttack;
    function Random1(const N: Integer): Integer;
    { System.Random, or the demo's own stream while a demo records or
      plays (other code draws System.Random too, at frame times). }
    function Random(const N: Integer): Integer;
    procedure AddThrust(const TX, TY, TZ: Single; const Mass, Damage, Health: Integer;
      const FX, FY, FZ: Single; var VX, VY: Single);
    { The player's actions without the demo's recording and blocking. }
    procedure DoUseInFront;
    function DoCheat(const Command: String; const Arg, Arg2: Single): Boolean;
    procedure DoFireWeapon;
    procedure DoSelectWeapon(const W: TWeapon);
    procedure DoNextWeapon(const Delta: Integer);
    { True while a demo plays: the live inputs are ignored. }
    function LiveInputBlocked: Boolean;
    { Apply the demo's events up to its next update line, whose tics it
      returns (-1 at the demo's end, which ends the replay). }
    function ReplayEvents(out E: TDemoEvent): Integer;
    procedure ReplayCheck(const E: TDemoEvent);
    procedure ReplayEnd(const E: TDemoEvent);
    procedure AfterDemoTic;
    function Dice(const Count, Faces: Integer): Integer;
    procedure NoiseAlert;
    { Specials }
    function UseSpecialLine(const Line, Side: Integer; const ByMonster: Boolean): Boolean;
    function CrossSpecialLine(const Line, Side: Integer): Boolean;
    function ShootSpecialLine(const Line: Integer): Boolean;
    { A line a shot sets off: vanilla's G1 / GR types, Boom's generalized
      and UDMF's ones with a G trigger. }
    function IsGunLine(const Line: Integer): Boolean;
    { The UdmfSpecial* types (doomworld_udmf.inc). }
    function ApplyUdmfSpecial(const Line: Integer; const Activation: TActivation; const ByMonster: Boolean): Boolean;
    { Hexen's thing actions (DoomUdmf's UdmfThing*: Thing_Spawn...) with
      their arguments; true when they did something. }
    function ThingAction(const Special: Integer; const Args: array of Integer): Boolean;
    { A UdmfPoly* action on the polyobject Args[0]. }
    function PolyAction(const Special: Integer; const Args: array of Integer): Boolean;
    procedure TicPolys;
    { Move polyobject P to (X, Y) turned Angle; false (and left where it
      was, the things in the way hurt when it crushes) when a thing is in
      the way. }
    function TryPlacePoly(const P: Integer; const X, Y, Angle, Thrust: Single): Boolean;
    function PolyMoving(const P: Integer): Integer;
    procedure PolySound(const P: Integer; const Kind: TPolyMoveKind; const Starting: Boolean);
    procedure RestorePolyobjs(const Places, Moves: TJSONArray);
  public
    { The polyobject with this number moves (ACS's PolyWait). }
    function PolyBusy(const Number: Integer): Boolean;
  private
    function ApplySpecial(const Line: Integer; const Activation: TActivation; const ByMonster: Boolean): Boolean;
    { Speed 0: the vanilla speed (Blaze: 4x); a faster one plays the
      blazing door sounds. }
    procedure DoDoor(const Sec: Integer; const Open, Close, Blaze: Boolean; const WaitTics: Integer;
      const Speed: Single = 0);
    procedure DoLift(const Sec: Integer; const Blaze: Boolean; const Perpetual: Boolean);
    { A lift from its floor down to Low, back up after WaitTics; perpetual
      ones go between Low and High for ever. }
    procedure DoLiftTo(const Sec: Integer; const Low, High, Speed: Single; const WaitTics: Integer;
      const Perpetual: Boolean);
    { The new mover, nil when none was needed (already there) or possible. }
    function DoFloor(const Sec: Integer; const Target: Single; const Speed: Single;
      const ChangeTexFrom: Integer = -1): TSectorMover;
    procedure DoCeiling(const Sec: Integer; const Target: Single; const Speed: Single; const Crusher: Boolean;
      const Silent: Boolean = false);
    { EV_DoDonut: the tagged pillar lowers to the floor of the sector around
      its ring, the ring rises to it and takes its floor texture. }
    procedure DoDonut(const Tag: Integer);
    { P_ActivateInStasis / P_ActivateInStasisCeiling: resume stopped
      perpetual lifts or crushers with this tag. }
    procedure ResumeMovers(const Tag: Integer; const Kind: TMoverKind);
    { StepSize < 0 builds down; IgnoreTexture (Boom) climbs into any
      neighbour, not only those with the first step's floor texture. }
    procedure DoStairs(const Line: Integer; const StepSize: Integer; const Speed: Single;
      const IgnoreTexture: Boolean = false; const ManualSector: Integer = -1);
    { Boom's generalized types (doomworld_generalized.inc). }
    function ApplyGeneralized(const Line: Integer; const Activation: TActivation; const ByMonster: Boolean): Boolean;
    function GenKeyOk(const G: TGenLine): Boolean;
    procedure DoLight(const Sec: Integer; const Level: Integer);
    { Silent (Boom 207-210): no fog or sound, and the view keeps its
      angle to the line, turned the way the destination faces. }
    procedure DoTeleport(const Line: Integer; const Silent: Boolean = false);
    { EV_Teleport for a monster; false when there is no free destination. }
    function TeleportActor(const A: TDoomActor; const Line: Integer; const Silent: Boolean = false): Boolean;
    { Boom's / MBF's line-to-line teleports (EV_SilentLineTeleport): to the
      matching point of the other line with the same tag, on its front
      side (or, Reverse, its back side, mirrored), the height above the
      floor kept and the view turned by the angle between the lines.
      A = nil: the player. }
    function LineTeleport(const Line: Integer; const Reverse: Boolean; const A: TDoomActor): Boolean;
    { P_CrossSpecialLine for a monster that moved from (OldX, OldY). }
    procedure MonsterCrossLines(const A: TDoomActor; const OldX, OldY: Single);
    procedure StopPlats(const Tag: Integer);
    function CheckKey(const Line: Integer; const Key: TDoomKey; const Skull: TDoomKey; const IsDoor: Boolean): Boolean;
    procedure ChangeLineButton(const Line: Integer; const Repeatable: Boolean);
    procedure AddShotTrail(const X1, Y1, Z1, X2, Y2, Z2: Single; const Hit: Boolean);
    function NewAcsHost: TAcsHost;
    procedure LoadScripts;
    procedure AcsMarkDynamic;
    function AcsLineAction(const Line: Integer; const ByMonster: Boolean): Boolean;
  private
    { For TWorldAcsHost (doomworld_acs.inc). }
    procedure AcsLogOnce(const What: String);
    function AcsThisMap(const N: Integer): Boolean;
    function AcsInventory(const Item: String; const Amount: Integer): Integer;
    function AcsTidUsed(const Tid: Integer): Boolean;
    function AcsCheckLock(const Line, Lock: Integer): Boolean;
    function AcsThingAction(const Special: Integer; const Args: array of Integer): Boolean;
    function AcsCheckSight(const Tid1, Tid2: Integer): Boolean;
    { Spawn Doom thing type DoomNum at (X, Y) on the floor,
      facing Angle (degrees), with thing id Tid; teleport fog when Fog. }
    function SpawnByScript(const DoomNum: Integer; const X, Y, Angle: Single; const Tid: Integer;
      const Fog: Boolean): TDoomActor;
    { Thing_Projectile: a projectile of kind K at (X, Y, Z) flying at
      Angle (degrees), Speed horizontally and VSpeed up, nobody's shot. }
    function SpawnProjectile(const K: TEffectKind; const X, Y, Z, Angle, Speed, VSpeed: Single;
      const Gravity: Boolean): TDoomActor;
    { Where the things with thing id Tid stand (live ones, else the map's
      things such as map spots), the angle in Z. }
    function AcsSpots(const Tid: Integer): TAcsSpots;
    function AcsRandom(const N: Integer): Integer;
    function AcsLineSpecial(const Inst: TAcsInstance; const Special: Integer; const Args: TAcsArgs): Integer;
    { Hexen's action Special on Line (borrowed for the call, 0 when -1);
      ACS_* actions too when AllowAcs. What says who for the log. }
    function RunHexenSpecial(const Special: Integer; const Args: TAcsArgs; const Line: Integer;
      const What: String; const AllowAcs: Boolean): Integer;
    { A thing's own action (UDMF special) when it dies or is picked up. }
    procedure RunThingSpecial(const A: TDoomActor);
    function AcsTagBusy(const Tag: Integer): Boolean;
    function AcsThingCount(const DoomNum, Tid: Integer): Integer;
    procedure AcsChangeFlat(const Tag: Integer; const Name: String; const Ceiling: Boolean);
    procedure AcsClearLineSpecial(const Line: Integer);
    procedure AcsSetLineTexture(const LineId, Side, Position: Integer; const Name: String);
    procedure AcsSetLineFlag(const LineId, Flag: Integer; const Value: Boolean);
    procedure AcsSetLineSpecial(const LineId, Special: Integer; const Args: TAcsArgs);
    procedure AcsPlaySound(const Name: String);
    function AcsActorValue(const Inst: TAcsInstance; const Tid, What: Integer): Integer;
    function AcsSectorValue(const Tag, What: Integer): Integer;
  public
    { A song an ACS script asked for (SetMusic), for the view to play;
      it clears it. }
    MusicRequest: String;
    { Log every player shot (aim, slope, what it hit): "Shot:" lines. }
    DebugShots: Boolean;
    { The player's last hitscans, oldest first (GameDebugDraw draws them):
      from the gun to where each stopped, and whether it hit an actor. }
    ShotTrail: array of TShotTrailItem;
    Player: TPlayerState;
    { Set when the player should be moved by the view (teleport / spawn). }
    PlayerTeleported: Boolean;
    PlayerTeleportX, PlayerTeleportY, PlayerTeleportZ, PlayerTeleportAngle: Single;
    { Set when the player just took damage (view shakes/flashes). }
    LastDamage: Integer;
    { Upward distance the player still has to be thrown (Arch-vile blast);
      the view consumes it, gravity brings the player down. }
    PlayerKnockUp: Single;
    { Degrees the view still has to turn the player (counter-clockwise):
      melee attacks turn the player to the target. The view applies and
      clears it. }
    PlayerTurn: Single;
    { Knockback of the player (Doom units a tic) and the distance it moved
      the player since the view last applied it (PlayerPushDX/DY, which the
      view moves the camera by with collisions, then clears). }
    PlayerPushVX, PlayerPushVY, PlayerPushDX, PlayerPushDY: Single;
    { The player's walking speed (Doom units a tic) the view measured;
      on Boom ice part of it turns into momentum, so the player slides. }
    PlayerWalkVX, PlayerWalkVY: Single;

    { Skill level, Doom's gameskill: 0 "I'm too young to die" .. 4 "Nightmare!".
      Set before LoadMap (things are spawned by it); saved with the game. }
    Skill: Integer;
    { The WAD's BEX strings (pickup and door messages); may be nil. Not owned. }
    Strings: TDoomStrings;

    { The walking speed's factor on the player's floor: Boom's mud is
      slower, ice slower to start (1 elsewhere). }
    function PlayerMoveFactor: Single;
    constructor Create(const AWad: TDoomWad; const AGraphics: TDoomGraphics;
      const ASounds: TDoomSounds; const AItems: TCastleRootTransform);
    destructor Destroy; override;

    procedure LoadMap(const MapName: String; const KeepInventory: Boolean);
    { The whole level state as JSON (caller owns it); see doomworld_save.inc. }
    function SaveState: TJSONObject;
    { Rebuild the saved map and restore everything from SaveState's JSON. }
    procedure LoadState(const State: TJSONObject);
    procedure UnloadMap;
    function MapLoaded: Boolean;

    { Call every frame from the view. PlayerFeet in Doom coordinates. }
    procedure Update(const SecondsPassed: Single; const PlayerFeetX, PlayerFeetY, PlayerFeetZ: Single;
      const PlayerAngleDeg: Single; const CameraPos, CameraDir: TVector3);
    { The player presses "use" (open doors, switches). }
    procedure UseInFront;
    { The player fires the current weapon. }
    procedure FireWeapon;
    { Turn the player to a Doom angle in degrees (through PlayerTurn). }
    procedure TurnPlayer(const NewAngle: Single);
    procedure SelectWeapon(const W: TWeapon);
    { Start lowering the current weapon to bring up W (P_SetPsprite S_LOWER). }
    procedure ChangeWeapon(const W: TWeapon);
    { P_GiveAmmo's switch when ammo comes for none before: from a weapon
      with MBF21's AUTOSWITCHFROM (by default the fist and pistol) to the
      one the ammo is for. }
    procedure AmmoAutoSwitch(const T: TAmmoType);
    { MBF21's weapon bit (only with MBF21 on: vanilla's chainsaw pushes
      and is switched to). }
    function WeaponHasBit(const W: TWeapon; const Bit: Integer): Boolean;
    procedure NextWeapon(const Delta: Integer);
    { The fire button was let go (A_ReFire stops repeating). }
    procedure ReleaseFire;
    { The view's walls stopped the knockback. }
    procedure StopPush;
    { A demo-script cheat that changes the world, recorded in a demo:
      K (all weapons, ammo, keys), Y (god mode), P (spawn a monster of
      type Arg Arg2 units ahead), CORPSE (the same, killed), D (kill all),
      V (infighting), INVIS, INVUL / AMP (Arg tics, 0 the default), LINE
      (activate line Arg as special Arg2). False for another command. }
    function Cheat(const Command: String; const Arg: Single = 0; const Arg2: Single = 0): Boolean;
    { Is this command one of Cheat's? }
    class function IsCheat(const Command: String): Boolean;
    { Demos: record from now on (Rec stays the caller's), or play one
      back (from its state, already loaded); FinishReplay reads the rest
      of a demo when its level ended, StopRecording writes the end. }
    procedure StartRecording(const Rec: TDemoRecorder);
    procedure StopRecording;
    procedure StartReplay(const Demo: TDemoPlayer);
    procedure FinishReplay;
    { A ghost to race on the loaded map (until it is unloaded): Track's
      positions by the world's tic. }
    procedure SetGhost(const Track: TGhostTrack);
    procedure ClearGhost;
    property Ghost: TDoomActor read FGhost;
    property GhostTrack: TGhostTrack read FGhostTrack;
    function Replaying: Boolean;
    { A checksum of the player and the actors (demo sync). }
    function SyncHash: Cardinal;
    function DemoSummary: String;
    { The camera of the replayed frame (the view shows it). }
    property ReplayCameraPos: TVector3 read FReplayCameraPos;
    property ReplayCameraDir: TVector3 read FReplayCameraDir;
    property DemoDesync: Boolean read FDemoDesync;
    procedure ShowMessage(const Msg: String);
    { BEX string Key, or Default without one. }
    function Text(const Key, Default: String): String;
    procedure DamagePlayer(const Damage: Integer; const FromActor: TDoomActor);
    { Hurt a monster or barrel. ByPlayer: the player did it (monster turns on
      the player); otherwise Attacker (a monster) becomes its new target,
      nil Attacker means environmental damage (crusher, barrel) with no retarget. }
    procedure DamageActor(const A: TDoomActor; const Damage: Integer; const HitX, HitY, HitZ: Single;
      const Attacker: TDoomActor = nil; const ByPlayer: Boolean = true;
      const Push: Boolean = false; const FromX: Single = 0; const FromY: Single = 0; const FromZ: Single = 0);
    { PIT_ChangeSector: a corpse under a closing ceiling becomes gibs. }
    procedure CrushCorpse(const A: TDoomActor);
    { Debug: every awake monster turns on the nearest other monster. }
    procedure DebugInfight;
    { Debug: activate a linedef (as Special if non-zero, keeping its tag),
      trying the cross, use and shoot activations: "Line:" log. }
    procedure DebugActivateLine(const Line, Special: Integer);
    { Debug: kill every monster (exercises boss-death triggers). }
    procedure DebugKillAll;
    { Debug: log the 2D and 3D line of sight from every monster within 2500
      units to the player. }
    procedure DebugSight;
    { Debug: god mode (no damage, Player.GodMode). }
    procedure DebugGod;
    { Debug: spawn an awake monster of this THINGS type Distance units in
      front of the player. }
    function DebugSpawn(const TypeNum: Integer; const Distance: Single): TDoomActor;
    procedure ResetPlayer;
    { Cheat for testing: all weapons, full ammo, keys. }
    procedure GiveAll;
    function AmmoFor(const W: TWeapon): TAmmoType;
    { ST_doPaletteStuff: which PLAYPAL palette the screen shows now (0 none,
      1..8 damage / berserk red, 9..12 bonus gold, 13 radiation suit). }
    function PaletteIndex: Integer;
    { The colormap of the viewer's deep water region as a screen tint
      (RGB, opacity; zero when none). }
    property ColormapTint: TVector4 read FColormapTint;
    { The Boom colormap the view is in ('' none, '3D water' a swimmable
      3D floor's tint only). }
    property ColormapName: String read FColormapName;
    { The player is in a swimmable 3D floor (the view lets it swim). }
    property Swimming: Boolean read FSwimming;
    { While swimming: the water's top above the player. }
    property SwimSurface: Single read FSwimSurface;
    { TERRAIN's footclip under the player: the view's eye sinks that much. }
    property PlayerFootClip: Single read FPlayerFootClip;
    property Terrain: TTerrainTable read FTerrain;
    { R_SetupFrame's fixedcolormap: InverseColormap during invulnerability,
      colormap 1 with the light amplification visor (both blink in their
      last 4 seconds), NoFixedColormap otherwise. }
    function FixedColormap: Integer;
    function WeaponSprite(const W: TWeapon): String;
    function FlashSprite(const W: TWeapon): String;

    property Map: TDoomMap read FMap;
    property Geometry: TDoomGeometry read FGeometry;
    property Graphics: TDoomGraphics read FGraphics;
    property Sounds: TDoomSounds read FSounds;
    property Actors: TDoomActorList read FActors;
    property SpriteBatch: TSpriteBatch read FSpriteBatch;
    property Tic: Int64 read FTic;
    property ExitRequested: Boolean read FExitRequested write FExitRequested;
    property SecretExit: Boolean read FSecretExit;
    property StartX: Single read FDoomStartX;
    property StartY: Single read FDoomStartY;
    property StartAngle: Single read FDoomStartAngle;
    property Items: TCastleRootTransform read FItems;
  end;

{ Next map after Current (Doom 1 / Doom 2 progression, with secret levels). }
function NextMapName(const Current: String; const Secret: Boolean; const IsDoom2: Boolean): String;


var
  { MBF's -dogs N: helper dogs (friends) at the other players' starts of
    each level, up to N (0..3). }
  HelperDogs: Integer;
  { MBF's monster backing (-monster-backing; off by default as in MBF):
    monsters with a missile attack back away from melee attackers. }
  MonsterBacking: Boolean;
  { MBF's smarter moves (P_SmartMove), off with --no-smart-moves. }
  SmartMoves: Boolean = true;

implementation

uses Math, CastleLog, CastleStringUtils, CastleBehaviors, CastleTimeUtils, DoomMapInfo;

const
  WaterViewNames: array [TWaterView] of String = ('normal', 'under water', 'above the ceiling');
  { P_XYMovement: MAXMOVE, STOPSPEED and FRICTION in Doom units a tic. }
  MaxMove = 30;
  StopSpeed = 1 / 16;
  Friction = $E800 / $10000;
  { Things in swimmable 3D floors sink at most this fast (corpses a
    third of it); a faster fall loses this part of its speed a tic. }
  WaterSinkSpeed = 0.5;
  WaterSinkFactor = 0.125;

const
  { Boom's sector types: bit 7 is the secret, bits 5-6 the damage, bit 8
    friction (223 lines), bit 9 pushers (224-226). }
  SectorSecretBit = 128;
  SectorFrictionBit = 256;
  SectorPushBit = 512;
  DoorSpeed = 2;
  DoorWait = 150;
  PlatSpeed = 4;
  PlatWait = 105;
  FloorSpeed = 1;
  CeilSpeed = 1;
  ManualDoorSpecials: array [0..9] of Integer = (1, 26, 27, 28, 31, 32, 33, 34, 117, 118);
  { P_CrossSpecialLine: the walk-over specials a monster can set off (door
    raise, two lifts, teleporters and the monster-only teleporters). }
  { Boom lets monsters through its silent and line teleports too, and
    MBF has monster-only ones (264-269). }
  MonsterCrossSpecials = [4, 10, 39, 88, 97, 125, 126, 207, 208, 243, 244];

var
  EffectInfos: array [TEffectKind] of TThingInfo;
  { The projectiles' flight frames from the state table (their spawn
    states, code pointers included: A_Tracer, MBF21's A_SeekTracer...). }
  EffectFlySeqs: array [TEffectKind] of TFrameSeq;

procedure InitEffectInfos;
forward;

{ The projectiles' speed, size, damage, sounds and frames from their
  mobjinfo rows (DoomStates.Mobjs, after DeHackEd), so a patch's "Thing N"
  for MT_TROOPSHOT and the like takes effect. }
procedure SyncProjectileInfos;
const
  Rows: array [ekBal1..ekBfgBall] of Integer = (31, 32, 16, 33, 6, 9, 36, 34, 35);
var
  K: TEffectKind;
  Mo: TMobjDef;
  Fly, Death: TFrameSeq;
begin
  for K := ekBal1 to ekBfgBall do
  begin
    Mo := Mobjs[Rows[K]];
    EffectInfos[K].Speed := Mo.Speed;
    EffectInfos[K].Radius := Mo.Radius;
    EffectInfos[K].Height := Mo.Height;
    EffectInfos[K].DamageDice := Mo.Damage;
    EffectInfos[K].DamageFaces := 8;
    if Rows[K] < Length(MobjMbf21Bits) then EffectInfos[K].Mbf21Bits := MobjMbf21Bits[Rows[K]];
    if SoundName(Mo.SeeSound) <> '' then EffectInfos[K].AttackSound := SoundName(Mo.SeeSound);
    if SoundName(Mo.DeathSound) <> '' then EffectInfos[K].DeathSound := SoundName(Mo.DeathSound);
    Fly := WalkStates(Mo.Spawn, [Mo.Death]);
    Death := WalkStates(Mo.Death, [Mo.Spawn]);
    EffectFlySeqs[K] := Fly;
    if Fly.Frames <> '' then
    begin
      EffectInfos[K].Sprite := Fly.Sprites[0];
      EffectInfos[K].IdleFrames := Fly.Frames;
    end;
    if Death.Frames <> '' then
    begin
      EffectInfos[K].DeathFrames := Death.Frames;
      { MoveFrames holds the explosion's sprite for effects. }
      EffectInfos[K].MoveFrames := Death.Sprites[0];
    end;
  end;
end;

procedure InitEffectInfos;

  procedure Effect(const K: TEffectKind; const Sprite, Frames: String; const Tics: Integer);
  begin
    EffectInfos[K] := Default(TThingInfo);
    EffectInfos[K].Num := -1;
    EffectInfos[K].Sprite := Sprite;
    EffectInfos[K].Kind := tkNone;
    EffectInfos[K].Radius := 1;
    EffectInfos[K].Height := 1;
    EffectInfos[K].IdleFrames := Frames;
    EffectInfos[K].IdleTics := Tics;
    EffectInfos[K].PainFrame := #0;
  end;

  procedure Missile(const K: TEffectKind; const Sprite: String; const Radius, Speed, Dice, Faces: Integer;
    const Fly, Death: String; const DeathSprite: String; const LaunchSnd, HitSnd: String);
  begin
    Effect(K, Sprite, Fly, 4);
    EffectInfos[K].Radius := Radius;
    EffectInfos[K].Height := 8;
    EffectInfos[K].Speed := Speed;
    EffectInfos[K].DamageDice := Dice;
    EffectInfos[K].DamageFaces := Faces;
    EffectInfos[K].DeathFrames := Death;
    EffectInfos[K].AttackSound := LaunchSnd;
    EffectInfos[K].DeathSound := HitSnd;
    { MoveFrames stores the explosion sprite name (may differ from flight sprite). }
    EffectInfos[K].MoveFrames := DeathSprite;
  end;

begin
  Effect(ekPuff, 'PUFF', 'ABCD', 4);
  Effect(ekBlood, 'BLUD', 'CBA', 8);
  Effect(ekTeleFog, 'TFOG', 'ABABCDEFGHIJ', 6);
  Effect(ekBarrelExplosion, 'BEXP', 'ABCDE', 6);
  Effect(ekVileFire, 'FIRE', 'ABCDEFGH', 3);
  Effect(ekSpawnShot, 'BOSF', 'ABCD', 3);
  EffectInfos[ekSpawnShot].Speed := 10;
  EffectInfos[ekSpawnShot].Radius := 6;
  EffectInfos[ekSpawnShot].Height := 32;
  Effect(ekSpawnFire, 'FIRE', 'ABCDEFGH', 4);
  Effect(ekBrainExplosion, 'MISL', 'BCD', 10);
  Missile(ekBal1, 'BAL1', 6, 10, 3, 8, 'AB', 'CDE', 'BAL1', 'DSFIRSHT', 'DSFIRXPL');
  Missile(ekBal2, 'BAL2', 6, 10, 5, 8, 'AB', 'CDE', 'BAL2', 'DSFIRSHT', 'DSFIRXPL');
  Missile(ekBal7, 'BAL7', 6, 15, 8, 8, 'AB', 'CDE', 'BAL7', 'DSFIRSHT', 'DSFIRXPL');
  Missile(ekRocket, 'MISL', 11, 20, 20, 8, 'A', 'BCD', 'MISL', 'DSRLAUNC', 'DSBAREXP');
  Missile(ekRevenantRocket, 'FATB', 11, 10, 10, 8, 'AB', 'ABC', 'FBXP', 'DSSKEATK', 'DSBAREXP');
  Missile(ekFatShot, 'MANF', 6, 20, 8, 8, 'AB', 'BCD', 'MISL', 'DSFIRSHT', 'DSFIRXPL');
  Missile(ekArachPlasma, 'APLS', 13, 25, 5, 8, 'AB', 'ABCDE', 'APBX', 'DSPLASMA', 'DSFIRXPL');
  { The player's projectiles (info.c: MT_PLASMA, MT_BFG). }
  Missile(ekPlasmaBall, 'PLSS', 13, 25, 5, 8, 'AB', 'ABCDE', 'PLSE', 'DSPLASMA', 'DSFIRXPL');
  Missile(ekBfgBall, 'BFS1', 13, 25, 100, 8, 'AB', 'ABCDEF', 'BFE1', 'DSBFG', 'DSRXPLOD');
end;

function NextMapName(const Current: String; const Secret: Boolean; const IsDoom2: Boolean): String;
var
  E, M, N: Integer;
begin
  { A PWAD's UMAPINFO "next" / "nextsecret" first. }
  if MapInfoNext(Current, Secret, Result) then Exit;
  if IsDoom2 then
  begin
    N := StrToIntDef(Copy(Current, 4, 2), 1);
    if Secret then
    begin
      if N = 31 then N := 32 else N := 31;
    end else
    begin
      if (N = 31) or (N = 32) then N := 16
      else if N >= 30 then N := 1
      else Inc(N);
    end;
    Result := Format('MAP%2.2d', [N]);
  end else
  begin
    E := StrToIntDef(Copy(Current, 2, 1), 1);
    M := StrToIntDef(Copy(Current, 4, 1), 1);
    if Secret then
      M := 9
    else if M = 9 then
    begin
      case E of
        1: M := 4;
        2: M := 6;
        3: M := 7;
        else M := 3;
      end;
    end else if M >= 8 then
    begin
      Inc(E);
      M := 1;
      if E > 4 then E := 1;
    end else
      Inc(M);
    Result := Format('E%dM%d', [E, M]);
  end;
end;

function MoveFrameTics(const Num: Integer): Integer;
begin
  case Num of
    3004: Result := 4;
    3002, 58, 64, 66, 888: Result := 2;
    67: Result := 4;
    3006: Result := 6;
    else Result := 3;
  end;
end;

{ Play one of the thing's state-table sequences (each frame with its own
  tics, sprite and brightness); the legacy uniform frames when the table
  has none for it. }
procedure PlayInfoSeq(const A: TDoomActor; const Kind: TSeqKind; const Loop: Boolean;
  const Fallback: String; const FallbackTics: Integer);
begin
  if Length(A.Info^.Seqs[Kind].Tics) > 0 then
    A.PlayStates(A.Info^.Seqs[Kind], Loop)
  else
    A.PlaySequence(Fallback, FallbackTics, Loop);
end;

{ The walking frames (A_Chase). }
procedure PlayMove(const A: TDoomActor);
begin
  PlayInfoSeq(A, skMove, true, A.Info^.MoveFrames, MoveFrameTics(A.Info^.Num));
end;

{ MBF21's A_HealChase in the thing's walking frames: the state carrying it
  (its arguments: heal state, sound). }
function HealChaseState(const Info: PThingInfo; out S: Integer): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Info^.Seqs[skMove].Actions) do
    if Info^.Seqs[skMove].Actions[I] = saHealChase then
    begin
      S := Info^.Seqs[skMove].ActionStates[I];
      Exit(true);
    end;
  S := -1;
  Result := false;
end;

function SegmentsIntersect(const AX, AY, BX, BY, CX, CY, DX, DY: Single; out T: Single): Boolean;
var
  D, U: Single;
begin
  Result := false;
  T := 0;
  D := (BX - AX) * (DY - CY) - (BY - AY) * (DX - CX);
  if Abs(D) < 1e-6 then Exit;
  T := ((CX - AX) * (DY - CY) - (CY - AY) * (DX - CX)) / D;
  U := ((CX - AX) * (BY - AY) - (CY - AY) * (BX - AX)) / D;
  Result := (T >= 0) and (T <= 1) and (U >= 0) and (U <= 1);
end;

{ A walk-over special a monster may trigger: MonsterCrossSpecials, or
  MBF's monster teleports (262-269, past a Pascal set's 255). }
function MonsterCrossSpecial(const Special: Integer): Boolean;
begin
  Result := (Special in MonsterCrossSpecials) or ((Special >= 262) and (Special <= 269));
end;

{ TSectorMover --------------------------------------------------------------- }

constructor TSectorMover.Create(const AWorld: TDoomWorld; const ASector: Integer; const AKind: TMoverKind);
var
  Sub: Integer;
  CX, CY: Single;
  N, I: Integer;
begin
  inherited Create;
  World := AWorld;
  Sector := ASector;
  Kind := AKind;
  Direction := 0;
  Phase := mpMoving;
  { A sound emitter in the middle of the sector. }
  Emitter := TCastleTransform.Create(nil);
  Emitter.Name := Format('SectorSound%d', [Sector]);
  CX := 0; CY := 0; N := 0;
  for Sub in World.Map.Sectors[Sector].Subsectors do
    for I := 0 to High(World.Map.Subsectors[Sub].Poly) do
    begin
      CX := CX + World.Map.Subsectors[Sub].Poly[I].X;
      CY := CY + World.Map.Subsectors[Sub].Poly[I].Y;
      Inc(N);
    end;
  if N > 0 then
  begin
    CX := CX / N;
    CY := CY / N;
  end;
  Emitter.Translation := DoomToCge(CX, CY,
    (World.Map.Sectors[Sector].FloorHeight + World.Map.Sectors[Sector].CeilingHeight) / 2);
  World.Items.Add(Emitter);
end;

destructor TSectorMover.Destroy;
begin
  if (World <> nil) and (World.Map <> nil) and (Sector >= 0) and (Sector <= High(World.Map.Sectors)) and
     (World.Map.Sectors[Sector].Mover = Self) then
    World.Map.Sectors[Sector].Mover := nil;
  FreeAndNil(Emitter);
  inherited;
end;

function TSectorMover.Height: Single;
begin
  if MovesCeiling then
    Result := World.Map.Sectors[Sector].CeilingHeight
  else
    Result := World.Map.Sectors[Sector].FloorHeight;
end;

procedure TSectorMover.SetHeight(const H: Single);
begin
  if MovesCeiling then
    World.Map.Sectors[Sector].CeilingHeight := H
  else
    World.Map.Sectors[Sector].FloorHeight := H;
  World.Geometry.SectorChanged(Sector);
end;

procedure TSectorMover.Start;
begin
  World.Map.Sectors[Sector].Mover := Self;
  if Target > Height then Direction := 1
  else if Target < Height then Direction := -1
  else Direction := 0;
  if StartSound <> '' then
    World.Sounds.PlayAt(StartSound, Emitter);
end;

procedure TSectorMover.Tic;
var
  H, NewH, Limit: Single;
  A: TDoomActor;
  Blocked: Boolean;
begin
  if (Kind = mkPillar) and (Phase = mpMoving) then
  begin
    { T_Pillar: both planes towards their targets, arriving together. }
    H := World.Map.Sectors[Sector].FloorHeight;
    if H < Target then NewH := Min(Target, H + Speed) else NewH := Max(Target, H - Speed);
    World.Map.Sectors[Sector].FloorHeight := NewH;
    H := World.Map.Sectors[Sector].CeilingHeight;
    if H < CeilTarget then Limit := Min(CeilTarget, H + CeilSpeed) else Limit := Max(CeilTarget, H - CeilSpeed);
    World.Map.Sectors[Sector].CeilingHeight := Limit;
    World.Geometry.SectorChanged(Sector);
    if (MoveSound <> '') and (World.Tic mod 8 = 0) then
      World.Sounds.PlayAt(MoveSound, Emitter);
    if (NewH = Target) and (Limit = CeilTarget) then
    begin
      Phase := mpDone;
      if StopSound <> '' then
        World.Sounds.PlayAt(StopSound, Emitter);
    end;
    Exit;
  end;
  if (Kind = mkElevator) and (Phase = mpMoving) then
  begin
    { T_MoveElevator: both planes by the same step, nothing blocks them. }
    H := World.Map.Sectors[Sector].FloorHeight;
    NewH := H + Direction * Speed;
    if ((Direction > 0) and (NewH >= Target)) or ((Direction < 0) and (NewH <= Target)) or (Direction = 0) then
      NewH := Target;
    World.Map.Sectors[Sector].FloorHeight := NewH;
    World.Map.Sectors[Sector].CeilingHeight := NewH + Gap;
    World.Geometry.SectorChanged(Sector);
    if (MoveSound <> '') and (World.Tic mod 8 = 0) then
      World.Sounds.PlayAt(MoveSound, Emitter);
    if NewH = Target then
    begin
      Phase := mpDone;
      if StopSound <> '' then
        World.Sounds.PlayAt(StopSound, Emitter);
    end;
    Exit;
  end;
  case Phase of
    mpMoving:
      begin
        H := Height;
        NewH := H + Direction * Speed;
        if ((Direction > 0) and (NewH >= Target)) or ((Direction < 0) and (NewH <= Target)) or (Direction = 0) then
          NewH := Target;

        { A ceiling coming down on something: doors go back up, crushers hurt. }
        if MovesCeiling and (Direction < 0) then
        begin
          Blocked := false;
          Limit := World.Map.Sectors[Sector].FloorHeight;
          { PIT_ChangeSector: crushers hurt 10 every 4 tics. }
          if (World.Player.Sector = Sector) and not World.Player.Dead then
            if NewH < World.Player.Z + PlayerHeight then
            begin
              Blocked := true;
              if (Kind = mkCrusher) and (World.Tic and 3 = 0) then
                World.DamagePlayer(10, nil);
            end;
          for A in World.Actors do
          begin
            if (A.Sector <> Sector) or A.Removed then Continue;
            if (A.Info^.Kind = tkMonster) and (A.State in [asDying, asDead]) then
            begin
              { Corpses are a quarter of their height; squeezed, they turn
                into gibs and never block. }
              if (A.SpritePrefix <> 'POL5') and (NewH < A.DoomZ + A.Info^.Height / 4) then
                World.CrushCorpse(A);
            end else
            if (A.Info^.Kind = tkPickup) and A.Dropped then
            begin
              if NewH < A.DoomZ + A.Info^.Height then
                A.Removed := true;
            end else
            if ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) and
               not (A.State in [asDying, asDead, asEffect, asMissile]) and
               (NewH < A.DoomZ + A.Info^.Height) then
            begin
              Blocked := true;
              if (Kind = mkCrusher) and (World.Tic and 3 = 0) then
                World.DamageActor(A, 10, A.DoomX, A.DoomY, A.DoomZ + 32, nil, false);
            end;
          end;
          if Blocked and (Kind = mkDoor) then
          begin
            { Reverse: reopen. }
            Direction := 1;
            if HasReturn then Target := ReturnTarget;
            HasReturn := true;
            ReturnTarget := Limit;
            Exit;
          end;
          if Blocked and (Kind <> mkCrusher) then
            Exit;
          if Blocked and SlowsWhenCrushing and (NormalSpeed > 0) then
            Speed := NormalSpeed / 8;
        end;

        SetHeight(NewH);
        if (MoveSound <> '') and (World.Tic mod 8 = 0) then
          World.Sounds.PlayAt(MoveSound, Emitter);

        if NewH = Target then
        begin
          if (Kind = mkCrusher) and (NormalSpeed > 0) then
            Speed := NormalSpeed;
          if HasReturn or Perpetual then
          begin
            Phase := mpWaiting;
            WaitLeft := WaitTics;
            if ((Kind = mkLift) or Silent) and (StopSound <> '') then
              World.Sounds.PlayAt(StopSound, Emitter);
          end else
          begin
            Phase := mpDone;
            if StopSound <> '' then
              World.Sounds.PlayAt(StopSound, Emitter);
            if NewFloorTex <> '' then
            begin
              World.Map.Sectors[Sector].FloorTex := NewFloorTex;
              World.Geometry.SectorChanged(Sector);
            end;
            if NewCeilingTex <> '' then
            begin
              World.Map.Sectors[Sector].CeilingTex := NewCeilingTex;
              World.Geometry.SectorChanged(Sector);
            end;
            if ChangeSpecial then
              World.Map.Sectors[Sector].Special := NewSpecial;
          end;
        end;
      end;
    mpWaiting:
      begin
        Dec(WaitLeft);
        if WaitLeft <= 0 then
        begin
          if Perpetual then
          begin
            H := Target;
            Target := ReturnTarget;
            ReturnTarget := H;
          end else
          begin
            Target := ReturnTarget;
            HasReturn := false;
          end;
          Phase := mpMoving;
          if Target > Height then Direction := 1 else Direction := -1;
          if StartSound <> '' then
            World.Sounds.PlayAt(StartSound, Emitter);
        end;
      end;
    mpDone, mpStasis: ;
  end;
end;

{ TDoomWorld ----------------------------------------------------------------- }

constructor TDoomWorld.Create(const AWad: TDoomWad; const AGraphics: TDoomGraphics;
  const ASounds: TDoomSounds; const AItems: TCastleRootTransform);
begin
  inherited Create;
  FWad := AWad;
  FGraphics := AGraphics;
  FSounds := ASounds;
  FItems := AItems;
  FMapGroup := TCastleTransform.Create(nil);
  FMapGroup.Name := 'Map';
  FItems.Add(FMapGroup);
  FThingsGroup := TCastleTransform.Create(nil);
  FThingsGroup.Name := 'Things';
  FItems.Add(FThingsGroup);
  FSpritesGroup := TCastleTransform.Create(nil);
  FSpritesGroup.Name := 'Sprites';
  FItems.Add(FSpritesGroup);
  FSpriteBatch := TSpriteBatch.Create(FSpritesGroup);
  FActors := TDoomActorList.Create(true);
  FMovers := TSectorMoverList.Create(true);
  FPlayerEmitter := TCastleTransform.Create(nil);
  FAcsHost := NewAcsHost;
  FAcsGlobals := TAcsGlobals.Create;
  FMonsterBacking := MonsterBacking;
  FSmartMoves := SmartMoves;
  FDropoffLimit := 24;
  Skill := 2;
  ResetPlayer;
end;

destructor TDoomWorld.Destroy;
begin
  UnloadMap;
  FreeAndNil(FAcsHost);
  FreeAndNil(FAcsGlobals);
  FreeAndNil(FAcsLogged);
  FreeAndNil(FPlayerEmitter);
  FreeAndNil(FMovers);
  FreeAndNil(FPolyEmitter);
  FreeAndNil(FSoundSeqs);
  FreeAndNil(FTerrain);
  FreeAndNil(FSplashClasses);
  FreeAndNil(FActors);
  FreeAndNil(FSpriteBatch);
  FreeAndNil(FSpritesGroup);
  FreeAndNil(FThingsGroup);
  FreeAndNil(FMapGroup);
  inherited;
end;

procedure TDoomWorld.ResetPlayer;
var
  A: TAmmoType;
begin
  Player := Default(TPlayerState);
  { Vanilla values, or a DeHackEd patch's Misc / Ammo sections. }
  Player.Health := DehMisc.InitialHealth;
  Player.Weapons := [wpFist, wpPistol];
  Player.Weapon := wpPistol;
  for A := Low(TAmmoType) to High(TAmmoType) do Player.Ammo[A] := 0;
  for A := amClip to amMisl do Player.MaxAmmo[A] := DehMaxAmmo[Ord(A)];
  Player.Ammo[amClip] := DehMisc.InitialBullets;
  Player.WeaponFrame := 'A';
  Player.FlashFrame := #0;
end;

procedure TDoomWorld.GiveAll;
var
  A: TAmmoType;
begin
  Player.Weapons := [wpFist, wpChainsaw, wpPistol, wpShotgun, wpSuperShotgun, wpChaingun, wpMissile, wpPlasma, wpBfg];
  { IDKFA, with a backpack's limits. }
  for A := amClip to amMisl do Player.MaxAmmo[A] := 2 * DehMaxAmmo[Ord(A)];
  for A := amClip to amMisl do Player.Ammo[A] := Player.MaxAmmo[A];
  Player.Keys := [keyBlue, keyYellow, keyRed, skullBlue, skullYellow, skullRed];
  Player.Health := 200;
  Player.Armor := DehMisc.IdkfaArmor;
  Player.ArmorType := DehMisc.IdkfaArmorClass;
end;

function TDoomWorld.MapLoaded: Boolean;
begin
  Result := FMap <> nil;
end;

procedure TDoomWorld.UnloadMap;
var
  A: TDoomActor;
begin
  ClearGhost;
  FreeAndNil(FAcs);
  FMovers.Clear;
  FPolyMoves := nil;
  FWaterSlab := -1;
  FSwimming := false;
  if (FPolyEmitter <> nil) and (FPolyEmitter.Parent <> nil) then
    FPolyEmitter.Parent.Remove(FPolyEmitter);
  for A in FActors do
    if A.Parent <> nil then
      A.Parent.Remove(A);
  FActors.Clear;
  if FPlayerEmitter.Parent <> nil then
    FPlayerEmitter.Parent.Remove(FPlayerEmitter);
  FreeAndNil(FGeometry);
  FreeAndNil(FMap);
  SetLength(FButtons, 0);
  SetLength(FLightSectors, 0);
end;

function TDoomWorld.SlabSideZ(const A: TDoomActor): Single;
begin
  if A.Info^.Floats then
    Result := A.DoomZ + A.Info^.Height / 2
  else
    Result := A.DoomZ + 24;
end;

procedure TDoomWorld.LineOpening(const Line: Integer; const X, Y: Single;
  out OpenBottom, OpenTop, LowFloor: Single; out FloorsDiffer, CeilingsDiffer: Boolean; const Z: Single);
var
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  DX, DY, T, PX, PY, FF, FC, BF, BC: Single;
begin
  L := FMap.Linedefs[Line];
  V1 := FMap.Vertices[L.V1];
  V2 := FMap.Vertices[L.V2];
  DX := V2.X - V1.X;
  DY := V2.Y - V1.Y;
  T := 0;
  if (DX <> 0) or (DY <> 0) then
    T := Max(0, Min(1, ((X - V1.X) * DX + (Y - V1.Y) * DY) / (Sqr(DX) + Sqr(DY))));
  PX := V1.X + DX * T;
  PY := V1.Y + DY * T;
  if Z = NoSlabZ then
  begin
    FF := FMap.FloorAt(L.FrontSector, PX, PY);
    FC := FMap.CeilingAt(L.FrontSector, PX, PY);
    BF := FMap.FloorAt(L.BackSector, PX, PY);
    BC := FMap.CeilingAt(L.BackSector, PX, PY);
  end else
  begin
    FF := FMap.FloorAtZ(L.FrontSector, PX, PY, Z);
    FC := FMap.CeilingAtZ(L.FrontSector, PX, PY, Z);
    BF := FMap.FloorAtZ(L.BackSector, PX, PY, Z);
    BC := FMap.CeilingAtZ(L.BackSector, PX, PY, Z);
  end;
  OpenBottom := Max(FF, BF);
  OpenTop := Min(FC, BC);
  LowFloor := Min(FF, BF);
  FloorsDiffer := FF <> BF;
  CeilingsDiffer := FC <> BC;
end;

procedure TDoomWorld.ComputeDynamicSectors;
var
  I, S, Sec, Back, Next, L, Guard: Integer;
  Special, Tag: Integer;
  IsManualDoor: Boolean;
  M: Integer;

  procedure MarkTag(const T: Integer);
  var
    J: Integer;
  begin
    if T = 0 then Exit;
    for J := 0 to High(FMap.Sectors) do
      if FMap.Sectors[J].Tag = T then
        FDynamic[J] := true;
  end;

  { Boom's generalized types: the sector behind a D1 / DR line or the
    tagged ones, and every sector a stair could climb into (all their
    neighbours when the stair ignores the texture). }
  procedure MarkGeneralized(const Line: Integer);
  var
    G: TGenLine;
    Start, Cur, Nxt, LL, Bk, Steps: Integer;
  begin
    G := DecodeGeneralized(FMap.Linedefs[Line].Special);
    if GenManual(G) then
    begin
      Start := FMap.Linedefs[Line].BackSector;
      if Start >= 0 then FDynamic[Start] := true;
    end else
    begin
      Start := -1;
      MarkTag(FMap.Linedefs[Line].Tag);
    end;
    if G.Kind <> gkStairs then Exit;
    Cur := -1;
    repeat
      if Start >= 0 then
      begin
        if Cur >= 0 then Break;
        Cur := Start;
      end else
      begin
        Cur := FMap.FindSectorFromTag(FMap.Linedefs[Line].Tag, Cur);
        if Cur < 0 then Break;
      end;
      Bk := Cur;
      Steps := 0;
      repeat
        Nxt := -1;
        for LL in FMap.Sectors[Bk].Lines do
          if ((FMap.Linedefs[LL].Flags and ML_TWOSIDED) <> 0) and (FMap.Linedefs[LL].FrontSector = Bk) and
             (FMap.Linedefs[LL].BackSector >= 0) and not FDynamic[FMap.Linedefs[LL].BackSector] and
             (G.IgnoreTexture or (FMap.Sectors[FMap.Linedefs[LL].BackSector].FloorTex = FMap.Sectors[Cur].FloorTex)) then
          begin
            Nxt := FMap.Linedefs[LL].BackSector;
            Break;
          end;
        if Nxt >= 0 then
        begin
          FDynamic[Nxt] := true;
          Bk := Nxt;
        end;
        Inc(Steps);
      until (Nxt < 0) or (Steps > 200);
    until false;
  end;

  procedure MarkNeighbours(const Sec: Integer);
  var
    LL, O: Integer;
  begin
    for LL in FMap.Sectors[Sec].Lines do
    begin
      O := FMap.OtherSector(LL, Sec);
      if O >= 0 then FDynamic[O] := true;
    end;
  end;

begin
  SetLength(FDynamic, Length(FMap.Sectors));
  for I := 0 to High(FDynamic) do
    FDynamic[I] := (FMap.Sectors[I].Special and 31) in [1, 2, 3, 4, 8, 12, 13, 17];
  for I := 0 to High(FMap.Linedefs) do
  begin
    Special := FMap.Linedefs[I].Special;
    Tag := FMap.Linedefs[I].Tag;
    if Special = 0 then Continue;
    if IsGeneralized(Special) then
    begin
      MarkGeneralized(I);
      Continue;
    end;
    IsManualDoor := false;
    for M := 0 to High(ManualDoorSpecials) do
      if ManualDoorSpecials[M] = Special then IsManualDoor := true;
    if IsManualDoor then
    begin
      Back := FMap.Linedefs[I].BackSector;
      if Back >= 0 then FDynamic[Back] := true;
      Continue;
    end;
    { Exits, teleporters and scrollers (the geometry scrolls those
      textures itself) move no sector. }
    if (Special in [11, 51, 52, 124, 48, 85, 39, 97, 125, 126, 250..255, 174, 195, 197, 198, 207..210,
      213, 243, 244]) or (Special = 260) or (Special = 261) or (Special = 271) or (Special = 272) or
       ((Special >= 262) and (Special <= 269)) then Continue;
    MarkTag(Tag);
    { Stairs climb through neighbours sharing the floor texture. }
    if Special in [7, 8, 100, 127] then
    begin
      S := -1;
      repeat
        S := FMap.FindSectorFromTag(Tag, S);
        if S < 0 then Break;
        Sec := S;
        Guard := 0;
        repeat
          Next := -1;
          for L in FMap.Sectors[Sec].Lines do
            if ((FMap.Linedefs[L].Flags and ML_TWOSIDED) <> 0) and (FMap.Linedefs[L].FrontSector = Sec) then
            begin
              Back := FMap.Linedefs[L].BackSector;
              if (Back >= 0) and (FMap.Sectors[Back].FloorTex = FMap.Sectors[S].FloorTex) and not FDynamic[Back] then
              begin
                Next := Back;
                Break;
              end;
            end;
          if Next >= 0 then
          begin
            FDynamic[Next] := true;
            Sec := Next;
          end;
          Inc(Guard);
        until (Next < 0) or (Guard > 200);
      until false;
    end;
    { Donut: the tagged sector, its neighbour and the neighbour's neighbours. }
    if Special in [9, 146, 155, 191] then
    begin
      S := -1;
      repeat
        S := FMap.FindSectorFromTag(Tag, S);
        if S < 0 then Break;
        MarkNeighbours(S);
        for L in FMap.Sectors[S].Lines do
        begin
          Back := FMap.OtherSector(L, S);
          if Back >= 0 then MarkNeighbours(Back);
        end;
      until false;
    end;
  end;
  { Boom's deep water: drawn differently from each side of the water
    level, so regenerated when the viewer crosses it. }
  for I := 0 to High(FDynamic) do
    if FMap.HeightSec[I] >= 0 then
      FDynamic[I] := true;
  AcsMarkDynamic;
  { Polyobjects: their walls are in their start spot's sector's chunk,
    rebuilt as they move. }
  for I := 0 to High(FMap.Polyobjs) do
    if FMap.Polyobjs[I].Sector >= 0 then
      FDynamic[FMap.Polyobjs[I].Sector] := true;
  { 3D floors follow their control sectors: a moving one makes the
    sectors holding its slab dynamic. }
  for I := 0 to High(FMap.Floors3D) do
    if FDynamic[FMap.Floors3D[I].Control] then
      FDynamic[FMap.Floors3D[I].Target] := true;
  { Boom's light transfers: a sector showing a dynamic sector's light
    changes with it, so it needs its own chunk too. }
  for I := 0 to High(FDynamic) do
    if ((FMap.FloorLightSector[I] >= 0) and FDynamic[FMap.FloorLightSector[I]]) or
       ((FMap.CeilingLightSector[I] >= 0) and FDynamic[FMap.CeilingLightSector[I]]) then
      FDynamic[I] := true;
end;

procedure TDoomWorld.BuildSectorLooks;
var
  I, N: Integer;
  S: TDoomSector;
  Color, Fade: TVector4;
begin
  SetLength(FSectorLook, Length(FMap.Sectors));
  N := 0;
  for I := 0 to High(FMap.Sectors) do
  begin
    S := FMap.Sectors[I];
    FSectorLook[I] := 0;
    if not (S.HasColor or S.HasFade) then Continue;
    if S.HasColor then Color := Vector4(S.LightColor, 1) else Color := Vector4(1, 1, 1, 1);
    if S.HasFade then Fade := Vector4(S.FadeColor, 1) else Fade := TVector4.Zero;
    FSectorLook[I] := FSpriteBatch.LookFor(Color, Fade);
    Inc(N);
  end;
  if N > 0 then
    WritelnLog('Map', '%s: %d sectors colour or fog their things', [FMap.Name, N]);
end;

procedure TDoomWorld.LightActor(const A: TDoomActor; const Sec: Integer);
begin
  if (Sec >= 0) and (Sec <= High(FSectorLook)) then
    A.Look := FSectorLook[Sec]
  else
    A.Look := 0;
  { Under a 3D floor that casts its light down: the control's light. }
  A.SetLight(FMap.LightAt(Sec, A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height / 2));
end;

procedure TDoomWorld.SpawnThings;
var
  I, N, K: Integer;
  T: TDoomThing;
  Info: PThingInfo;
  A: TDoomActor;
  Sec: Integer;
  SkillFlag: Integer;
begin
  FHaveStart := false;
  N := 0;
  { G_InitNew / P_SpawnMapThing: which THINGS flag the skill uses. }
  case Skill of
    0, 1: SkillFlag := MTF_EASY;
    2: SkillFlag := MTF_NORMAL;
    else SkillFlag := MTF_HARD;
  end;
  Player.TotalKills := 0;
  Player.TotalItems := 0;
  Player.TotalSecrets := 0;
  for I := 0 to High(FMap.Sectors) do
    if (FMap.Sectors[I].Special = 9) or ((FMap.Sectors[I].Special and SectorSecretBit) <> 0) then
      Inc(Player.TotalSecrets);
  for I := 0 to High(FMap.Things) do
  begin
    T := FMap.Things[I];
    if (T.Flags and MTF_NOTSINGLE) <> 0 then Continue;
    if (T.Flags and SkillFlag) = 0 then Continue;
    { Boom's point pusher and puller things are markers (DoomMap.Pushers). }
    if (T.TypeNum = 5001) or (T.TypeNum = 5002) then Continue;
    { ZDoom's map spots (9001, 9013) mark places for scripts and Thing_Spawn
      (by their thing id, from FMap.Things); its slope things (9500..9511)
      act at load (DoomMap.BuildSlopes). }
    if (T.TypeNum = 9001) or (T.TypeNum = 9013) or ((T.TypeNum >= 9500) and (T.TypeNum <= 9511)) then Continue;
    Info := FindThingInfo(T.TypeNum);
    if Info = nil then
    begin
      WritelnWarning('Things', 'Unknown thing type %d at (%f, %f)', [T.TypeNum, T.X, T.Y]);
      Continue;
    end;
    if Info^.Kind = tkPlayerStart then
    begin
      if (T.TypeNum = 1) and not FHaveStart then
      begin
        FDoomStartX := T.X;
        FDoomStartY := T.Y;
        FDoomStartAngle := T.Angle;
        FHaveStart := true;
      end;
      { MBF: a helper dog at each other player's start, up to -dogs N. }
      if (T.TypeNum in [2, 3, 4]) and (T.TypeNum - 1 <= HelperDogs) then
        SpawnHelperDog(T.X, T.Y, T.Angle);
      Continue;
    end;
    if Info^.Kind = tkInvisible then Continue;
    Sec := FMap.SectorAt(T.X, T.Y);
    if Sec < 0 then Continue;
    A := TDoomActor.Create(nil, FGraphics, FSpriteBatch, Info);
    A.DoomX := T.X;
    A.DoomY := T.Y;
    A.Angle := T.Angle;
    A.SpawnX := T.X;
    A.SpawnY := T.Y;
    A.SpawnAngle := T.Angle;
    A.Sector := Sec;
    A.MapFlags := T.Flags;
    A.Tid := T.Tid;
    A.ThingSpecial := T.Special;
    for K := 0 to 4 do A.ThingArgs[K] := T.Args[K];
    if Info^.Hanging then
      A.DoomZ := FMap.CeilingAt(Sec, T.X, T.Y) - Info^.Height
    else
      { UDMF's height above the floor picks the 3D floor it stands on. }
      A.DoomZ := FMap.FloorAtZ(Sec, T.X, T.Y, FMap.FloorAt(Sec, T.X, T.Y) + T.Z);
    if Info^.Kind in [tkTeleportDest, tkBossSpot] then
      A.HideSprite;
    if Info^.Num = 2035 then
      A.Health := 20; { barrel }
    { MBF's friendly monsters (THINGS flag 128, unless 256 says junk). }
    if (Info^.Kind = tkMonster) and ((T.Flags and MTF_FRIEND) <> 0) and ((T.Flags and MTF_RESERVED) = 0) then
      A.Flags := A.Flags or MobjFlagFriend;
    A.Bright := Info^.Pickup in [pkSoulsphere, pkMegasphere, pkInvulnerability, pkInvisibility, pkBerserk, pkRadSuit, pkComputerMap, pkLightAmp];
    LightActor(A, Sec);
    A.UpdateTransform;
    FActors.Add(A);
    FThingsGroup.Add(A);
    { The boss brain has no MF_COUNTKILL. }
    if (Info^.Kind = tkMonster) and (Info^.Num <> 88) and not IsFriend(A) then Inc(Player.TotalKills);
    if (Info^.Kind = tkPickup) and (Info^.Pickup in [pkStimpack, pkMedikit, pkHealthBonus, pkArmorBonus,
      pkArmorGreen, pkArmorBlue, pkSoulsphere, pkMegasphere, pkBerserk, pkInvulnerability, pkInvisibility,
      pkRadSuit, pkComputerMap, pkLightAmp]) then Inc(Player.TotalItems);
    Inc(N);
  end;
  WritelnLog('Things', '%d things spawned, %d monsters', [N, Player.TotalKills]);
end;

procedure TDoomWorld.LoadMap(const MapName: String; const KeepInventory: Boolean);
begin
  LoadMapCore(MapName, KeepInventory, nil);
end;

procedure TDoomWorld.LoadMapCore(const MapName: String; const KeepInventory: Boolean; const State: TJSONObject);
var
  I: Integer;
  Saved: TPlayerState;
  T0: TDateTime;
  ProfLoad, ProfStage: TCastleProfilerTime;

  function Ms: Integer;
  begin
    Result := Round((Now - T0) * 24 * 3600 * 1000);
  end;

begin
  { CGE's profiler (--profile): the load stages, with the engine's own
    texture and scene loading nested in them. }
  ProfLoad := Profiler.Start('Load ' + MapName + ' (DoomWorld)');
  ProfStage := Profiler.Start('Parse map');
  UnloadMap;
  Saved := Player;
  T0 := Now;
  { DeHackEd ran before this world was made: weapons and projectiles from
    the patched state table. }
  BuildWeaponSeqs;
  SyncProjectileInfos;
  FMap := TDoomMap.Create(FWad, MapName);
  if Length(FMap.Polyobjs) > 0 then
  begin
    if FSoundSeqs = nil then FSoundSeqs := TSoundSequences.Create;
    FSoundSeqs.LoadFromWad(FWad);
    if Length(FSoundSeqs.Sequences) > 0 then
      WritelnLog('Sound', 'SNDSEQ: %d sequences, SNDINFO: %d sounds', [Length(FSoundSeqs.Sequences),
        FSoundSeqs.LogicalCount]);
  end;
  LoadTerrain;
  { A new game clears ACS's world and global variables. }
  if (State = nil) and not KeepInventory then
    FAcsGlobals.Clear;
  MusicRequest := '';
  LoadScripts;
  { Dynamic sectors come from the map's original specials (a saved game may
    have cleared some, but their sectors can still be moving). }
  ComputeDynamicSectors;
  if State <> nil then
    RestoreMapState(State);
  WritelnLog('Load', '%s: map parsed in %d ms', [MapName, Ms]);
  Profiler.Stop(ProfStage);
  ProfStage := Profiler.Start('Build geometry');
  FGraphics.BeginLevel;
  { Boom's sky transfer (271, 272) when it covers most of the sky. }
  if (FMap.SkyTransferTexture <> '') and (FGraphics.Texture(FMap.SkyTransferTexture) <> nil) then
    FGeometry := TDoomGeometry.Create(FMap, FGraphics, FDynamic, FMap.SkyTransferTexture, FMap.SkyTransferFlipped,
      FGraphics.SkyTextureName(MapName), true, FMap.SkyTransferOffset.X, FMap.SkyTransferOffset.Y)
  else
    FGeometry := TDoomGeometry.Create(FMap, FGraphics, FDynamic, FGraphics.SkyTextureName(MapName), false,
      FGraphics.SkyTextureName(MapName));
  FGeometry.AddToWorld(FMapGroup);
  BuildSectorLooks;
  { The previous level's geometry is gone: its textures can go too. }
  FGraphics.ReleaseUnused;
  WritelnLog('Load', '%s: geometry built in %d ms', [MapName, Ms]);
  Profiler.Stop(ProfStage);
  ProfStage := Profiler.Start('Spawn things');
  FPlayerEmitter.Name := 'PlayerSound';
  FItems.Add(FPlayerEmitter);
  if KeepInventory and not Saved.Dead then
  begin
    ResetPlayer;
    Player.Health := Saved.Health;
    Player.Armor := Saved.Armor;
    Player.ArmorType := Saved.ArmorType;
    Player.Ammo := Saved.Ammo;
    Player.MaxAmmo := Saved.MaxAmmo;
    Player.Weapons := Saved.Weapons;
    Player.Weapon := Saved.Weapon;
  end else
    ResetPlayer;
  Player.Keys := [];
  { P_SetupPsprites: the weapon comes up from below at the start of a level. }
  Player.PendingWeapon := Player.Weapon;
  Player.WeaponSwitch := 2;
  Player.WeaponOffset := 96;
  Player.SwitchFrame := 0;
  Player.SwitchFrameTics := 0;
  Player.SwitchStart := -1;
  Player.AttackTics := 0;
  if State = nil then
    SpawnThings;
  WritelnLog('Load', '%s: things spawned in %d ms', [MapName, Ms]);
  Profiler.Stop(ProfStage);
  if not FHaveStart then
  begin
    FDoomStartX := FMap.Vertices[0].X;
    FDoomStartY := FMap.Vertices[0].Y;
    FDoomStartAngle := 0;
  end;
  Player.X := FDoomStartX;
  Player.Y := FDoomStartY;
  Player.Angle := FDoomStartAngle;
  Player.Sector := FMap.SectorAt(Player.X, Player.Y);
  if Player.Sector >= 0 then
    Player.Z := FMap.FloorAt(Player.Sector, Player.X, Player.Y);
  FOldPlayerX := Player.X;
  FOldPlayerY := Player.Y;
  FExitRequested := false;
  FSecretExit := false;
  FBfgCountdown := 0;
  FBrainTargetIndex := 0;
  FBrainEasy := false;
  FBrainDeathTics := 0;
  SetLength(FSectorSound, 0);
  SetLength(FSectorSound, Length(FMap.Sectors));
  SetLength(FMonsterCrossLines, 0);
  for I := 0 to High(FMap.Linedefs) do
    if MonsterCrossSpecial(FMap.Linedefs[I].Special) or
       GenMonsterTrigger(FMap.Linedefs[I].Special, true) then
    begin
      SetLength(FMonsterCrossLines, Length(FMonsterCrossLines) + 1);
      FMonsterCrossLines[High(FMonsterCrossLines)] := I;
    end;
  FTic := 0;
  FTicAccum := 0;
  { Light effect sectors. }
  SetLength(FLightSectors, 0);
  SetLength(FLightTimers, 0);
  SetLength(FLightPhase, 0);
  { Boom's sector types keep the vanilla light effects in the low 5 bits. }
  for I := 0 to High(FMap.Sectors) do
    if (FMap.Sectors[I].Special and 31) in [1, 2, 3, 4, 8, 12, 13, 17] then
      AddLightSector(I);
  PlayerTeleported := false;
  PlayerTurn := 0;
  PlayerPushVX := 0; PlayerPushVY := 0; PlayerPushDX := 0; PlayerPushDY := 0;
  if State <> nil then
    RestoreDynamicState(State)
  else if FAcs <> nil then
    FAcs.StartLevel;
  Profiler.Stop(ProfLoad, true);
end;

function TDoomWorld.Random1(const N: Integer): Integer;
begin
  if N <= 1 then Exit(1);
  Result := Random(N) + 1;
end;

function TDoomWorld.Dice(const Count, Faces: Integer): Integer;
begin
  Result := Count * Random1(Faces);
end;

function TDoomWorld.Text(const Key, Default: String): String;
begin
  if (Strings <> nil) and (Key <> '') then
    Result := Strings.Get(Key, Default)
  else
    Result := Default;
end;

procedure TDoomWorld.ShowMessage(const Msg: String);
begin
  Player.Message := Msg;
  Player.MessageTics := 4 * TicRate;
  WritelnLog('Message', Msg);
end;

function TDoomWorld.PaletteIndex: Integer;
var
  Cnt, Berserk: Integer;
begin
  Cnt := Player.DamageCount;
  if Player.BerserkTics > 0 then
  begin
    { The berserk red fades over the first 12 * 64 tics (powers[pw_strength]
      counts up in Doom; ours counts down from 60 s). }
    Berserk := 12 - (60 * TicRate - Player.BerserkTics) div 64;
    if Berserk > Cnt then Cnt := Berserk;
  end;
  if Cnt > 0 then
    Result := Min(8, (Cnt + 7) div 8)
  else if Player.BonusCount > 0 then
    Result := 8 + Min(4, (Player.BonusCount + 7) div 8)
  else if (Player.RadSuitTics > 4 * 32) or ((Player.RadSuitTics and 8) <> 0) then
    Result := 13
  else
    Result := 0;
end;

function TDoomWorld.AmmoFor(const W: TWeapon): TAmmoType;
begin
  { weaponinfo's ammo (DeHackEd "Weapon N" "Ammo type"): 0 clip, 1 shell,
    2 cell, 3 rocket, anything else none (5). }
  case Weapons[Ord(W)].Ammo of
    0: Result := amClip;
    1: Result := amShell;
    2: Result := amCell;
    3: Result := amMisl;
    else Result := amNoAmmo;
  end;
end;

function TDoomWorld.WeaponSprite(const W: TWeapon): String;
begin
  case W of
    wpFist: Result := 'PUNG';
    wpPistol: Result := 'PISG';
    wpShotgun: Result := 'SHTG';
    wpChaingun: Result := 'CHGG';
    wpMissile: Result := 'MISG';
    wpPlasma: Result := 'PLSG';
    wpBfg: Result := 'BFGG';
    wpChainsaw: Result := 'SAWG';
    wpSuperShotgun: Result := 'SHT2';
    else Result := 'PISG';
  end;
end;

function TDoomWorld.FlashSprite(const W: TWeapon): String;
begin
  case W of
    wpPistol: Result := 'PISF';
    wpShotgun: Result := 'SHTF';
    wpChaingun: Result := 'CHGF';
    wpMissile: Result := 'MISF';
    wpPlasma: Result := 'PLSF';
    wpBfg: Result := 'BFGF';
    wpSuperShotgun: Result := 'SHT2';
    else Result := '';
  end;
end;

procedure TDoomWorld.DoSelectWeapon(const W: TWeapon);
begin
  if not (W in Player.Weapons) then Exit;
  if (AmmoFor(W) <> amNoAmmo) and (Player.Ammo[AmmoFor(W)] <= 0) and (W <> Player.Weapon) then
  begin
    ShowMessage('No ammo for that weapon.');
    Exit;
  end;
  ChangeWeapon(W);
end;

function TDoomWorld.WeaponHasBit(const W: TWeapon; const Bit: Integer): Boolean;
begin
  Result := Mbf21Compat and ((Weapons[Ord(W)].Mbf21Bits and Bit) <> 0);
end;

procedure TDoomWorld.AmmoAutoSwitch(const T: TAmmoType);
var
  Ready, W: TWeapon;
begin
  Ready := Player.Weapon;
  if (Weapons[Ord(Ready)].Mbf21Bits and WeaponAutoSwitchFrom) = 0 then Exit;
  case T of
    amClip:
      begin
        if Ready = wpPistol then Exit;
        if wpChaingun in Player.Weapons then W := wpChaingun else W := wpPistol;
      end;
    amShell: W := wpShotgun;
    amCell: W := wpPlasma;
    amMisl:
      begin
        if Ready = wpPistol then Exit;
        W := wpMissile;
      end;
    else Exit;
  end;
  if (W = Ready) or not (W in Player.Weapons) or WeaponHasBit(W, WeaponNoAutoSwitchTo) then Exit;
  WritelnLog('Weapon', 'Ammo for an empty weapon: switching to weapon %d', [Ord(W)]);
  ChangeWeapon(W);
end;

procedure TDoomWorld.ChangeWeapon(const W: TWeapon);
begin
  if (W = Player.Weapon) and (Player.WeaponSwitch <> 1) then Exit;
  Player.PendingWeapon := W;
  if Player.WeaponSwitch <> 1 then
  begin
    Player.SwitchFrame := 0;
    Player.SwitchFrameTics := 0;
    Player.SwitchStart := -1;
  end;
  Player.WeaponSwitch := 1;
end;

procedure TDoomWorld.DoNextWeapon(const Delta: Integer);
const
  Order: array [0..8] of TWeapon = (wpFist, wpChainsaw, wpPistol, wpShotgun, wpSuperShotgun, wpChaingun, wpMissile, wpPlasma, wpBfg);
var
  I, Start, Idx: Integer;
begin
  Start := 0;
  for I := 0 to 8 do
    if Order[I] = Player.Weapon then Start := I;
  Idx := Start;
  for I := 1 to 8 do
  begin
    Idx := (Idx + Delta + 9) mod 9;
    if (Order[Idx] in Player.Weapons) and
       ((AmmoFor(Order[Idx]) = amNoAmmo) or (Player.Ammo[AmmoFor(Order[Idx])] > 0)) then
    begin
      DoSelectWeapon(Order[Idx]);
      Exit;
    end;
  end;
end;

{ Demos ------------------------------------------------------------------------ }

function TDoomWorld.Random(const N: Integer): Integer;
begin
  if not FOwnRandom then Exit(System.Random(N));
  if N <= 0 then Exit(0);
  FRandState := FRandState xor (FRandState shl 13);
  FRandState := FRandState xor (FRandState shr 17);
  FRandState := FRandState xor (FRandState shl 5);
  Result := FRandState mod Cardinal(N);
end;

function TDoomWorld.LiveInputBlocked: Boolean;
begin
  Result := FDemoPlay <> nil;
end;

procedure TDoomWorld.UseInFront;
begin
  if LiveInputBlocked then Exit;
  if FDemoRec <> nil then FDemoRec.Event(deUse);
  DoUseInFront;
end;

procedure TDoomWorld.FireWeapon;
begin
  if LiveInputBlocked then Exit;
  if FDemoRec <> nil then FDemoRec.Event(deFire);
  DoFireWeapon;
end;

procedure TDoomWorld.SelectWeapon(const W: TWeapon);
begin
  if LiveInputBlocked then Exit;
  if FDemoRec <> nil then FDemoRec.Event(deSelectWeapon, Ord(W));
  DoSelectWeapon(W);
end;

procedure TDoomWorld.NextWeapon(const Delta: Integer);
begin
  if LiveInputBlocked then Exit;
  if FDemoRec <> nil then FDemoRec.Event(deNextWeapon, Delta);
  DoNextWeapon(Delta);
end;

procedure TDoomWorld.ReleaseFire;
begin
  if LiveInputBlocked then Exit;
  { Only a change is worth a line (the view says it every frame). }
  if (FDemoRec <> nil) and (Player.Refire or Player.FireHeld) then FDemoRec.Event(deReleaseFire);
  Player.Refire := false;
  Player.FireHeld := false;
  FNoAutofire := false;
end;

procedure TDoomWorld.StopPush;
begin
  if LiveInputBlocked then Exit;
  if (FDemoRec <> nil) and ((PlayerPushVX <> 0) or (PlayerPushVY <> 0)) then FDemoRec.Event(deStopPush);
  PlayerPushVX := 0;
  PlayerPushVY := 0;
end;

const
  CheatCommands: array [0..12] of String = ('K', 'Y', 'P', 'CORPSE', 'D', 'V', 'INVIS', 'INVUL', 'AMP', 'LINE',
    'FRIEND', 'BACKING', 'SMARTMOVES');

class function TDoomWorld.IsCheat(const Command: String): Boolean;
var
  C: String;
begin
  for C in CheatCommands do
    if C = Command then Exit(true);
  Result := false;
end;

function TDoomWorld.Cheat(const Command: String; const Arg, Arg2: Single): Boolean;
begin
  Result := IsCheat(Command);
  if (not Result) or LiveInputBlocked then Exit;
  if FDemoRec <> nil then FDemoRec.Cheat(Command, Arg, Arg2);
  DoCheat(Command, Arg, Arg2);
end;

function TDoomWorld.DoCheat(const Command: String; const Arg, Arg2: Single): Boolean;
var
  A: TDoomActor;
begin
  Result := true;
  if Command = 'K' then
    GiveAll
  else if Command = 'Y' then
    DebugGod
  else if Command = 'P' then
    DebugSpawn(Round(Arg), Arg2)
  else if Command = 'CORPSE' then
  begin
    { A monster killed in the frame it appears (a corpse exactly there). }
    A := DebugSpawn(Round(Arg), Arg2);
    if A <> nil then
      DamageActor(A, 100000, A.DoomX, A.DoomY, A.DoomZ + 32);
  end
  else if Command = 'SMARTMOVES' then
  begin
    FSmartMoves := not FSmartMoves;
    WritelnLog('SmartMove', 'Smart moves %s', [BoolToStr(FSmartMoves, 'on', 'off')]);
  end
  else if Command = 'BACKING' then
  begin
    FMonsterBacking := not FMonsterBacking;
    WritelnLog('Backing', 'Monster backing %s', [BoolToStr(FMonsterBacking, 'on', 'off')]);
  end
  else if Command = 'FRIEND' then
  begin
    { A monster on the player's side (MBF's MF_FRIEND), awake. }
    A := DebugSpawn(Round(Arg), Arg2);
    if A <> nil then
    begin
      A.Flags := A.Flags or MobjFlagFriend;
      A.Angle := Player.Angle;
      WritelnLog('Friend', '%s spawned on the player''s side', [A.Info^.Sprite]);
    end;
  end
  else if Command = 'D' then
    DebugKillAll
  else if Command = 'V' then
    DebugInfight
  else if Command = 'INVIS' then
    Player.InvisibleTics := 60 * TicRate
  else if Command = 'INVUL' then
  begin
    if Arg > 0 then Player.InvulnerableTics := Round(Arg) else Player.InvulnerableTics := 30 * TicRate;
  end
  else if Command = 'AMP' then
  begin
    if Arg > 0 then Player.LightAmpTics := Round(Arg) else Player.LightAmpTics := 120 * TicRate;
  end
  else if Command = 'LINE' then
    DebugActivateLine(Round(Arg), Round(Arg2))
  else
    Result := false;
end;

procedure TDoomWorld.StartRecording(const Rec: TDemoRecorder);
begin
  FDemoRec := Rec;
  FOwnRandom := true;
  FRandState := 1;
  WritelnLog('Demo', 'Recording %s from tic %d of %s', [Rec.FileName, FTic, FMap.Name]);
end;

function TDoomWorld.DemoSummary: String;
begin
  Result := Format('kills %d/%d items %d/%d secrets %d/%d health %d armor %d at %d %d', [
    Player.Kills, Player.TotalKills, Player.Items, Player.TotalItems, Player.Secrets, Player.TotalSecrets,
    Player.Health, Player.Armor, Round(Player.X), Round(Player.Y)]);
end;

procedure TDoomWorld.StopRecording;
begin
  if FDemoRec = nil then Exit;
  { "exit": the level was finished (not quit, lost or left by a load). }
  if FExitRequested then
    FDemoRec.EndLevel(FTic, SyncHash, DemoSummary + ' exit')
  else
    FDemoRec.EndLevel(FTic, SyncHash, DemoSummary);
  WritelnLog('Demo', 'Recorded %s of %s: tic %d, %s', [FMap.Name, FDemoRec.FileName, FTic, DemoSummary]);
  FDemoRec := nil;
end;

procedure TDoomWorld.StartReplay(const Demo: TDemoPlayer);
begin
  FDemoPlay := Demo;
  FOwnRandom := true;
  FRandState := Demo.Seed;
  if FRandState = 0 then FRandState := 1;
  FDemoDesync := false;
  FCheckTic := -1;
  WritelnLog('Demo', 'Playing %s from tic %d of %s', [Demo.FileName, FTic, FMap.Name]);
end;

function TDoomWorld.Replaying: Boolean;
begin
  Result := FDemoPlay <> nil;
end;

{$push}{$Q-}{$R-}
function TDoomWorld.SyncHash: Cardinal;
var
  H: Cardinal;
  A: TDoomActor;

  procedure Mix(const V: Integer);
  begin
    H := (H xor Cardinal(V)) * 16777619;
  end;

begin
  H := 2166136261;
  Mix(FTic);
  Mix(Player.Health);
  Mix(Player.Armor);
  Mix(Player.Kills);
  Mix(Ord(Player.Weapon));
  for A in FActors do
    if not A.Removed then
    begin
      Mix(Round(A.DoomX * 8));
      Mix(Round(A.DoomY * 8));
      Mix(Round(A.DoomZ * 8));
      Mix(A.Health);
      Mix(Ord(A.State));
    end;
  Result := H;
end;
{$pop}

{ After each tic of a demo: a checksum line every DemoCheckTics (the
  replay keeps it to compare with the recorded one). }
procedure TDoomWorld.AfterDemoTic;
begin
  if FTic mod DemoCheckTics <> 0 then Exit;
  if FDemoRec <> nil then
    FDemoRec.Check(FTic, SyncHash)
  else if FDemoPlay <> nil then
  begin
    FCheckTic := FTic;
    FCheckHash := SyncHash;
  end;
end;

procedure TDoomWorld.ReplayCheck(const E: TDemoEvent);
begin
  if FDemoDesync then Exit;
  if (E.Tics <> FCheckTic) or (E.Hash <> FCheckHash) then
  begin
    FDemoDesync := true;
    WritelnWarning('Demo', 'Out of sync at tic %d: recorded %s, replayed %s at tic %d', [
      E.Tics, IntToHex(E.Hash, 8), IntToHex(FCheckHash, 8), FCheckTic]);
  end;
end;

procedure TDoomWorld.ReplayEnd(const E: TDemoEvent);
begin
  if (E.Tics = FTic) and (E.Hash = SyncHash) and not FDemoDesync then
    WritelnLog('Demo', 'Finished %s of %s at tic %d, in sync: %s', [FMap.Name, FDemoPlay.FileName, FTic, DemoSummary])
  else
    WritelnWarning('Demo', 'Finished %s of %s at tic %d (recorded tic %d), out of sync: %s (recorded %s)', [
      FMap.Name, FDemoPlay.FileName, FTic, E.Tics, DemoSummary, E.Text]);
  FDemoPlay := nil;
end;

function TDoomWorld.ReplayEvents(out E: TDemoEvent): Integer;
begin
  while FDemoPlay.Next(E) do
    case E.Kind of
      deUpdate: Exit(E.Tics);
      deUse: DoUseInFront;
      deFire: DoFireWeapon;
      deReleaseFire:
        begin
          Player.Refire := false;
          Player.FireHeld := false;
          FNoAutofire := false;
        end;
      deStopPush:
        begin
          PlayerPushVX := 0;
          PlayerPushVY := 0;
        end;
      deNextWeapon: DoNextWeapon(E.Arg);
      deSelectWeapon:
        if (E.Arg >= Ord(Low(TWeapon))) and (E.Arg <= Ord(High(TWeapon))) then
          DoSelectWeapon(TWeapon(E.Arg));
      deCheat: DoCheat(E.Text, E.Values[0], E.Values[1]);
      deCheck: ReplayCheck(E);
      deEnd:
        begin
          ReplayEnd(E);
          Exit(-1);
        end;
    end;
  WritelnWarning('Demo', '%s ended without its last line', [FDemoPlay.FileName]);
  FDemoPlay := nil;
  Result := -1;
end;

procedure TDoomWorld.FinishReplay;
var
  E: TDemoEvent;
begin
  while (FDemoPlay <> nil) and FDemoPlay.Next(E) do
    case E.Kind of
      deCheck: ReplayCheck(E);
      deEnd: ReplayEnd(E);
    end;
  FDemoPlay := nil;
end;

procedure TDoomWorld.Update(const SecondsPassed: Single; const PlayerFeetX, PlayerFeetY, PlayerFeetZ: Single;
  const PlayerAngleDeg: Single; const CameraPos, CameraDir: TVector3);
var
  Steps, I: Integer;
  T: TTimerResult;
  E: TDemoEvent;
  FX, FY, FZ, Ang: Single;
  CamPos, CamDir: TVector3;
begin
  if FMap = nil then Exit;
  FX := PlayerFeetX;
  FY := PlayerFeetY;
  FZ := PlayerFeetZ;
  Ang := PlayerAngleDeg;
  CamPos := CameraPos;
  CamDir := CameraDir;
  Steps := -1;
  { A demo plays: its inputs instead of the view's, and its tic count. }
  if FDemoPlay <> nil then
  begin
    Steps := ReplayEvents(E);
    if Steps >= 0 then
    begin
      FX := E.Values[0];
      FY := E.Values[1];
      FZ := E.Values[2];
      Ang := E.Values[3];
      CamPos := Vector3(E.Values[4], E.Values[5], E.Values[6]);
      CamDir := Vector3(E.Values[7], E.Values[8], E.Values[9]);
      PlayerWalkVX := E.Values[10];
      PlayerWalkVY := E.Values[11];
      FReplayCameraPos := CamPos;
      FReplayCameraDir := CamDir;
    end;
  end;
  Player.X := FX;
  Player.Y := FY;
  Player.Z := FZ;
  Player.Angle := Ang;
  Player.Sector := FMap.SectorAt(Player.X, Player.Y);
  FRayOrigin := CamPos;
  FRayDir := CamDir;
  FHaveRay := true;
  FPlayerEmitter.Translation := CamPos;

  if Steps < 0 then
  begin
    { How many tics this frame runs (at most 10, after a long frame). }
    FTicAccum := FTicAccum + Min(SecondsPassed, 0.25);
    Steps := 0;
    while (FTicAccum >= TicSeconds) and (Steps < 10) do
    begin
      FTicAccum := FTicAccum - TicSeconds;
      Inc(Steps);
    end;
  end;
  if FDemoRec <> nil then
    FDemoRec.Update(Steps, [FX, FY, FZ, Ang, CamPos.X, CamPos.Y, CamPos.Z,
      CamDir.X, CamDir.Y, CamDir.Z, PlayerWalkVX, PlayerWalkVY]);
  for I := 1 to Steps do
  begin
    RunTic;
    if (FDemoRec <> nil) or (FDemoPlay <> nil) then
      AfterDemoTic;
  end;
  if (FGhost <> nil) and (Steps > 0) then
    TicGhost(Steps);
  T := Timer;
  UpdateWaterView(CgeToDoom(CamPos).Z);
  FGeometry.Update(SecondsPassed, CamPos);
  FGeometry.FlushDirty;
  FSpriteBatch.Flush;
  FPerf[7] := FPerf[7] + TimerSeconds(Timer, T);
  Inc(FPerfFrames);
  FPerfClock := FPerfClock + SecondsPassed;
  if FPerfClock >= 10 then PerfLog;
end;

procedure TDoomWorld.PerfLog;
const
  Names: array [0..7] of String = ('anim', 'movers', 'lights', 'actors', 'pickups+lines', 'player', 'other', 'geometry');
var
  I: Integer;
  S: String;
begin
  S := '';
  for I := 0 to High(FPerf) do
  begin
    S := S + Format(' %s %.2f', [Names[I], FPerf[I] * 1000 / Max(1, FPerfTics)]);
    FPerf[I] := 0;
  end;
  WritelnLog('Perf', '%d tics, %d frames in %.1f s; ms per tic:%s (geometry per tic too)',
    [FPerfTics, FPerfFrames, FPerfClock, S]);
  FPerfTics := 0;
  FPerfFrames := 0;
  FPerfClock := 0;
end;

procedure TDoomWorld.RunTic;
var
  T: TTimerResult;

  procedure Lap(const Index: Integer);
  var
    Now: TTimerResult;
  begin
    Now := Timer;
    FPerf[Index] := FPerf[Index] + TimerSeconds(Now, T);
    T := Now;
  end;

begin
  T := Timer;
  Inc(FTic);
  Inc(FPerfTics);
  FGraphics.AnimationTic(FTic);
  Lap(0);
  TicMovers;
  TicPolys;
  if FAcs <> nil then
    FAcs.Tic;
  Lap(1);
  TicLights;
  TicButtons;
  Lap(2);
  TicScrollers;
  TicCarry;
  TicPushers;
  TicActors;
  TicPlayerPush;
  if FBrainDeathTics > 0 then
    TicBrainDeath;
  Lap(3);
  if not Player.Dead then
  begin
    CheckPickups;
    CheckCrossings;
  end;
  Lap(4);
  TicPlayer;
  Lap(5);
  FOldPlayerX := Player.X;
  FOldPlayerY := Player.Y;
  Lap(6);
end;

procedure TDoomWorld.TicMovers;
var
  I: Integer;
begin
  for I := FMovers.Count - 1 downto 0 do
  begin
    FMovers[I].Tic;
    if FMovers[I].Phase = mpDone then
      FMovers.Delete(I);
  end;
end;

procedure TDoomWorld.AddLightSector(const Sec: Integer);
var
  N: Integer;
begin
  N := Length(FLightSectors);
  SetLength(FLightSectors, N + 1);
  SetLength(FLightTimers, N + 1);
  SetLength(FLightPhase, N + 1);
  FLightSectors[N] := Sec;
  FLightTimers[N] := Random1(8);
  FLightPhase[N] := 0;
end;

procedure TDoomWorld.StartStrobe(const Sec: Integer);
var
  I: Integer;
begin
  { EV_StartLightStrobing: a slow strobe, unless the sector already has a
    light effect. The effect is kept as special 3 in the low bits (the
    damage and secret bits stay), so a saved game brings it back. }
  for I := 0 to High(FLightSectors) do
    if FLightSectors[I] = Sec then Exit;
  FMap.Sectors[Sec].Special := (FMap.Sectors[Sec].Special and not 31) or 3;
  AddLightSector(Sec);
end;

procedure TDoomWorld.TicLights;
var
  I, Sec, MinL, MaxL, NewL: Integer;
begin
  for I := 0 to High(FLightSectors) do
  begin
    Sec := FLightSectors[I];
    MaxL := FMap.Sectors[Sec].OrigLight;
    MinL := FMap.MinSurroundingLight(Sec, MaxL);
    NewL := FMap.Sectors[Sec].LightLevel;
    case FMap.Sectors[Sec].Special and 31 of
      1, 17: { random blink / fire flicker }
        begin
          Dec(FLightTimers[I]);
          if FLightTimers[I] <= 0 then
          begin
            if NewL = MaxL then
            begin
              if MinL = MaxL then MinL := 0;
              NewL := MinL;
              FLightTimers[I] := Random1(7);
            end else
            begin
              NewL := MaxL;
              if (FMap.Sectors[Sec].Special and 31) = 17 then
                FLightTimers[I] := Random1(4)
              else
                FLightTimers[I] := Random1(64);
            end;
          end;
        end;
      2, 3, 4, 12, 13: { strobe }
        begin
          Dec(FLightTimers[I]);
          if FLightTimers[I] <= 0 then
          begin
            if NewL = MinL then
            begin
              NewL := MaxL;
              FLightTimers[I] := 5;
            end else
            begin
              if MinL = MaxL then MinL := 0;
              NewL := MinL;
              if (FMap.Sectors[Sec].Special and 31) in [3, 12] then
                FLightTimers[I] := 35
              else
                FLightTimers[I] := 15;
            end;
          end;
        end;
      8: { glow }
        begin
          if FLightPhase[I] = 0 then
          begin
            NewL := NewL - 8;
            if NewL <= MinL then
            begin
              NewL := MinL;
              FLightPhase[I] := 1;
            end;
          end else
          begin
            NewL := NewL + 8;
            if NewL >= MaxL then
            begin
              NewL := MaxL;
              FLightPhase[I] := 0;
            end;
          end;
        end;
    end;
    if NewL <> FMap.Sectors[Sec].LightLevel then
    begin
      FMap.Sectors[Sec].LightLevel := NewL;
      FGeometry.SectorChanged(Sec);
    end;
  end;
end;

procedure TDoomWorld.TicButtons;
var
  I: Integer;
begin
  for I := High(FButtons) downto 0 do
  begin
    Dec(FButtons[I].TicsLeft);
    if FButtons[I].TicsLeft <= 0 then
    begin
      FGeometry.FlipSwitch(FButtons[I].Line);
      FButtons[I] := FButtons[High(FButtons)];
      SetLength(FButtons, Length(FButtons) - 1);
    end;
  end;
end;

procedure TDoomWorld.TicPlayer;
var
  Sec, Special: Integer;
begin
  if Player.MessageTics > 0 then Dec(Player.MessageTics);
  if Player.FaceTics > 0 then Dec(Player.FaceTics) else Player.FaceState := 0;
  if Player.BerserkTics > 0 then Dec(Player.BerserkTics);
  if Player.DamageCount > 0 then Dec(Player.DamageCount);
  if Player.BonusCount > 0 then Dec(Player.BonusCount);
  if Player.InvulnerableTics > 0 then Dec(Player.InvulnerableTics);
  if Player.InvisibleTics > 0 then Dec(Player.InvisibleTics);
  if Player.RadSuitTics > 0 then Dec(Player.RadSuitTics);
  if Player.LightAmpTics > 0 then Dec(Player.LightAmpTics);
  UpdateWeaponAnimation;
  if FBfgCountdown > 0 then
  begin
    Dec(FBfgCountdown);
    if (FBfgCountdown = 0) and not Player.Dead then
      SpawnPlayerMissile(ekBfgBall);
  end;
  if Player.Dead then Exit;

  Sec := Player.Sector;
  if Sec < 0 then Exit;
  if FTic mod 8 = 0 then RevealAutomap;
  Special := FMap.Sectors[Sec].Special;
  { Vanilla 9, or Boom's secret bit (which leaves the rest of the type). }
  if (Special = 9) or ((Special and SectorSecretBit) <> 0) then
  begin
    if Special = 9 then
      Special := 0
    else
      Special := Special and not SectorSecretBit;
    FMap.Sectors[Sec].Special := Special;
    Inc(Player.Secrets);
    ShowMessage('A secret is revealed!');
    FSounds.PlayOwn('DSITEMUP');
  end;
  { Damaging floors, only when standing on them; Boom's types (32 and
    up) say the damage in bits 5-6: 5, 10 or 20 a hit, the last one
    through a radiation suit too (2 in 256 tics). }
  if (Player.Z <= FMap.FloorAt(Sec, Player.X, Player.Y) + 1) and (FTic mod 32 = 0) and (Special >= 32) then
    case (Special shr 5) and 3 of
      1: if Player.RadSuitTics = 0 then DamagePlayer(5, nil);
      2: if Player.RadSuitTics = 0 then DamagePlayer(10, nil);
      3: if (Player.RadSuitTics = 0) or (Random1(256) < 5) then DamagePlayer(20, nil);
    end;
  if (Player.Z <= FMap.FloorAt(Sec, Player.X, Player.Y) + 1) and (FTic mod 32 = 0) and (Player.RadSuitTics = 0) and
     (Special < 32) then
    case Special of
      7: DamagePlayer(5, nil);
      5: DamagePlayer(10, nil);
      16, 4: DamagePlayer(20, nil);
      11:
        begin
          DamagePlayer(20, nil);
          if Player.Health <= 10 then
          begin
            FExitRequested := true;
            Player.Health := Max(Player.Health, 1);
          end;
        end;
    end;
  if FTerrain <> nil then TicPlayerTerrain(Sec);
end;

{ TERRAIN under the player: a splash on landing, the footclip and the
  damage of the floor's terrain. }
procedure TDoomWorld.TicPlayerTerrain(const Sec: Integer);
var
  T, Delay: Integer;
  Floor, Moved: Single;
  OnFloor, Landed: Boolean;
  Step: String;
begin
  Floor := FMap.FloorAt(Sec, Player.X, Player.Y);
  OnFloor := Player.Z <= Floor + 1;
  { Down from above (a fall or a step down; the walk takes a step in one
    tic); a floor moving down under the player is no fall. }
  Landed := OnFloor and (FPlayerLastZ > Floor + 4) and (FMap.Sectors[Sec].Mover = nil);
  { Into a swimmable 3D floor's water from above. }
  WaterSlabSplash(Sec, Player.X, Player.Y, FPlayerLastZ, Player.Z, false, nil, 'player');
  FPlayerLastZ := Player.Z;
  if FSwimming then
  begin
    FPlayerFootClip := 0;
    Exit;
  end;
  if Landed and (FMap.WaterSlabAt(Sec, Player.X, Player.Y, Floor + 1) < 0) then
    TerrainSplash(Player.X, Player.Y, Floor, Sec, false, nil, 'player');
  FPlayerFootClip := FootClipAt(Sec, Player.X, Player.Y, Player.Z);
  T := SectorTerrain(Sec);
  { Footsteps (GZDoom's MakeFootsteps): while moving on the floor, a step
    every walking or running step time (faster than 12 units a tic is
    running: Doom's walk is about 8, its run about 16), with a small
    splash that alerts nobody. The walk's height wobbles a unit or so
    around the floor, so a step counts within 4 of it. }
  Moved := Sqrt(Sqr(Player.X - FStepLastX) + Sqr(Player.Y - FStepLastY));
  FStepLastX := Player.X;
  FStepLastY := Player.Y;
  if (T >= 0) and (Player.Z <= Floor + 4) and (Moved > 0.5) and (Moved < 64) then
  begin
    if Moved > 12 then Delay := FTerrain.Terrains[T].RunStepTics else Delay := FTerrain.Terrains[T].WalkStepTics;
    if (Delay > 0) and (FTic mod Delay = 0) then
    begin
      Step := FTerrain.Terrains[T].StepSound;
      if Step = '' then
      begin
        if FStepRightFoot then Step := FTerrain.Terrains[T].RightStepSound
        else Step := FTerrain.Terrains[T].LeftStepSound;
        FStepRightFoot := not FStepRightFoot;
      end;
      if Step <> '' then
      begin
        FSounds.PlayOwn(FSoundSeqs.LumpOf(Step));
        WritelnLog('Terrain', 'Footstep on %s: %s (%s), every %d tics', [FTerrain.Terrains[T].Name, Step,
          FSoundSeqs.LumpOf(Step), Delay]);
      end;
      SplashOf(T, Player.X, Player.Y, Floor, Format('sector %d', [Sec]), true, nil, 'player''s step', false);
    end;
  end;
  if (T < 0) or not OnFloor or (FTerrain.Terrains[T].DamageAmount <= 0) then Exit;
  if FTerrain.Terrains[T].DamageOnLand and not Landed then Exit;
  if (not FTerrain.Terrains[T].DamageOnLand) and ((FTic and FTerrain.Terrains[T].DamageTimeMask) <> 0) then Exit;
  if FTerrain.Terrains[T].AllowProtection and (Player.RadSuitTics > 0) then Exit;
  if FTerrain.Terrains[T].DamageType <> '' then
    WritelnLog('Terrain', 'Player hurt by %s (damage type %s): %d', [FTerrain.Terrains[T].Name,
      FTerrain.Terrains[T].DamageType, FTerrain.Terrains[T].DamageAmount])
  else
    WritelnLog('Terrain', 'Player hurt by %s: %d', [FTerrain.Terrains[T].Name, FTerrain.Terrains[T].DamageAmount]);
  DamagePlayer(FTerrain.Terrains[T].DamageAmount, nil);
end;

{ Mark the linedefs of the player's sector and its neighbours as mapped
  (Doom marks the lines it actually rendered; this is a cheap stand-in). }
procedure TDoomWorld.RevealAutomap;
var
  Sec, L, O, L2: Integer;
begin
  Sec := Player.Sector;
  if Sec < 0 then Exit;
  for L in FMap.Sectors[Sec].Lines do
  begin
    FMap.Linedefs[L].Flags := FMap.Linedefs[L].Flags or ML_MAPPED;
    O := FMap.OtherSector(L, Sec);
    if O >= 0 then
      for L2 in FMap.Sectors[O].Lines do
        FMap.Linedefs[L2].Flags := FMap.Linedefs[L2].Flags or ML_MAPPED;
  end;
end;

{ The attack frames up to the elapsed tic: each newly reached frame's
  code pointer runs (the shots, the super shotgun's reload sounds); the
  frame letter and sprite are the current frame's, the gun flash plays
  from its start (weaponinfo's flashstate) with its A_Light1 / A_Light2. }
procedure TDoomWorld.AdvanceWeaponFrames;
var
  Elapsed, T, I, Index, S, Jumps: Integer;
  Ended: Boolean;
begin
  if Length(FCurWeaponSeq.Tics) = 0 then FCurWeaponSeq := FWeaponSeqs[Player.Weapon];
  Elapsed := Player.AttackTotal - Player.AttackTics;
  Index := High(FCurWeaponSeq.Tics);
  T := 0;
  for I := 0 to High(FCurWeaponSeq.Tics) do
  begin
    if Elapsed < T + FCurWeaponSeq.Tics[I] then
    begin
      Index := I;
      Break;
    end;
    T := T + FCurWeaponSeq.Tics[I];
  end;
  FRefirePending := false;
  FWeaponJump := -1;
  Ended := false;
  Jumps := 0;
  while Player.AttackFrame < Index do
  begin
    Inc(Player.AttackFrame);
    RunWeaponFrame(Player.AttackFrame);
    if FRefirePending then
    begin
      { Back to the first attack frame (the weapon's own), its code
        pointer at once. }
      FRefirePending := false;
      FCurWeaponSeq := FWeaponSeqs[Player.Weapon];
      Player.AttackTics := Player.AttackTotal;
      Player.AttackFrame := 0;
      Index := 0;
      RunWeaponFrame(0);
      Break;
    end;
    if FWeaponJump >= 0 then
    begin
      { An MBF21 jump: the new chain's first frame runs at once (and may
        jump again). }
      repeat
        S := FWeaponJump;
        FWeaponJump := -1;
        Inc(Jumps);
        if (Jumps > 16) or not JumpWeapon(S) then
        begin
          Ended := true;
          Break;
        end;
        RunWeaponFrame(0);
      until FWeaponJump < 0;
      Index := 0;
      Break;
    end;
  end;
  if Ended then
  begin
    Player.AttackTics := 0;
    Exit;
  end;
  if (Index >= 0) and (Index < Length(FCurWeaponSeq.Tics)) then
  begin
    Player.WeaponFrame := FCurWeaponSeq.Frames[Index + 1];
    Player.WeaponSprite := FCurWeaponSeq.Sprites[Index];
  end;
  UpdateWeaponFlash(Player.AttackTotal - Player.AttackTics);
end;

procedure TDoomWorld.RunWeaponFrame(const I: Integer);
begin
  if (I < 0) or (I >= Length(FCurWeaponSeq.Actions)) then Exit;
  if FCurWeaponSeq.Actions[I] <> saNone then
    WeaponAction(FCurWeaponSeq.Actions[I], FCurWeaponSeq.ActionStates[I]);
end;

function TDoomWorld.JumpWeapon(const S: Integer): Boolean;
var
  D: TWeaponDef;
  Total, I, OldElapsed: Integer;
begin
  Result := false;
  D := Weapons[Ord(Player.Weapon)];
  if (S <= 0) or (S >= Length(States)) or (S = D.Ready) or (S = D.Up) or (S = D.Down) then
  begin
    WritelnLog('Mbf21', 'Weapon: to state %d, the attack ends', [S]);
    Exit;
  end;
  FCurWeaponSeq := WalkStates(S, [D.Ready, D.Up, D.Down]);
  Total := 0;
  for I := 0 to High(FCurWeaponSeq.Tics) do
    Total := Total + FCurWeaponSeq.Tics[I];
  if Total <= 0 then Exit;
  WritelnLog('Mbf21', 'Weapon: to state %d (%d frames)', [S, Length(FCurWeaponSeq.Tics)]);
  { The new chain's time starts now; the flash keeps its own. }
  OldElapsed := Player.AttackTotal - Player.AttackTics;
  if Player.FlashStart >= 0 then Player.FlashStart := Player.FlashStart - OldElapsed;
  Player.AttackTotal := Total;
  Player.AttackTics := Total;
  Player.AttackFrame := 0;
  Result := true;
end;

procedure TDoomWorld.UpdateWeaponFlash(const Elapsed: Integer);
var
  Seq: TFrameSeq;
  T, I, Since: Integer;
begin
  Player.FlashFrame := #0;
  Player.FlashSprite := '';
  Player.ExtraLight := 0;
  if Player.FlashStart < 0 then Exit;
  if Length(FCurFlashSeq.Tics) = 0 then FCurFlashSeq := FFlashSeqs[Player.Weapon];
  Seq := FCurFlashSeq;
  Since := Elapsed - Player.FlashStart;
  T := 0;
  for I := 0 to High(Seq.Tics) do
  begin
    { A_Light1 / A_Light2 hold until the flash ends (A_Light0). }
    if Seq.Actions[I] = saLight1 then Player.ExtraLight := 1
    else if Seq.Actions[I] = saLight2 then Player.ExtraLight := 2
    else if Seq.Actions[I] = saLight0 then Player.ExtraLight := 0;
    if Since < T + Seq.Tics[I] then
    begin
      Player.FlashFrame := Seq.Frames[I + 1];
      Player.FlashSprite := Seq.Sprites[I];
      Exit;
    end;
    T := T + Seq.Tics[I];
  end;
  { Past the flash: S_LIGHTDONE. }
  Player.ExtraLight := 0;
  Player.FlashStart := -1;
end;

{ The weapons' attack and flash frames from the live state table (after
  DeHackEd): weaponinfo's atkstate up to the ready / raise / lower states,
  and its flashstate. }
procedure TDoomWorld.BuildWeaponSeqs;
var
  W: TWeapon;
  D: TWeaponDef;
begin
  for W := Low(TWeapon) to High(TWeapon) do
  begin
    D := Weapons[Ord(W)];
    FWeaponSeqs[W] := WalkStates(D.Attack, [D.Ready, D.Up, D.Down]);
    FFlashSeqs[W] := WalkStates(D.Flash, [D.Ready, D.Up, D.Down, D.Attack]);
    FDownSeqs[W] := WalkStates(D.Down, [D.Ready, D.Up, D.Attack]);
    FUpSeqs[W] := WalkStates(D.Up, [D.Ready, D.Down, D.Attack]);
    FReadySeqs[W] := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
  end;
end;

{ One tic of A_Lower / A_Raise through the weapon's deselect or select
  chain: entering a frame shows its sprite and, when its code pointer is
  A_Lower / A_Raise, moves the weapon 6 pixels (LOWERSPEED, RAISESPEED);
  the frame's tics pass, then the next one (a looping chain starts over,
  the end of another finishes the move). A chain without A_Lower / A_Raise
  moves 6 pixels a tic as before. True when the move is complete. }
function TDoomWorld.StepWeaponSwitch(const Seq: TFrameSeq; const Lowering: Boolean): Boolean;
var
  Act: TStateAction;
  I, N: Integer;
  HasAct: Boolean;

  function MoveOnce: Boolean;
  begin
    if Lowering then
    begin
      Player.WeaponOffset := Player.WeaponOffset + 6;
      Result := Player.WeaponOffset >= 96;
    end else
    begin
      Player.WeaponOffset := Player.WeaponOffset - 6;
      Result := Player.WeaponOffset <= 0;
    end;
  end;

begin
  if Lowering then Act := saLower else Act := saRaise;
  N := Length(Seq.Tics);
  HasAct := false;
  for I := 0 to N - 1 do
    if Seq.Actions[I] = Act then
    begin
      HasAct := true;
      Break;
    end;
  if not HasAct then
  begin
    Player.WeaponFrame := 'A';
    Player.WeaponSprite := '';
    Exit(MoveOnce);
  end;
  Result := false;
  if Player.SwitchFrame >= N then
  begin
    if not Seq.Loop then Exit(true);
    Player.SwitchFrame := 0;
  end;
  if Player.SwitchFrameTics <= 0 then
  begin
    { The frame is entered: its sprite and its code pointer. }
    Player.WeaponFrame := Seq.Frames[Player.SwitchFrame + 1];
    Player.WeaponSprite := Seq.Sprites[Player.SwitchFrame];
    Player.SwitchFrameTics := Max(1, Seq.Tics[Player.SwitchFrame]);
    if Seq.Actions[Player.SwitchFrame] = Act then
      Result := MoveOnce;
  end;
  Dec(Player.SwitchFrameTics);
  if Player.SwitchFrameTics <= 0 then
    Inc(Player.SwitchFrame);
end;

{ The ready chain's frame (A_WeaponReady's bobbing frames; the chainsaw's
  two), by the level's tic, or the frame of a chain a ready frame jumped
  to, by the tics since the jump. The frames' A_Light1 / A_Light2 hold
  until an A_Light0 (in a loop also across its end), as the attack's do:
  a DeHackEd weapon may glow at rest. }
procedure TDoomWorld.SetReadyFrame;
var
  Seq: TFrameSeq;
  D: TWeaponDef;
  Total, T, I, J, Light: Integer;
  Jumped: Boolean;

  procedure ApplyLight(const K: Integer);
  begin
    case Seq.Actions[K] of
      saLight0: Light := 0;
      saLight1: Light := 1;
      saLight2: Light := 2;
      else ;
    end;
  end;

begin
  D := Weapons[Ord(Player.Weapon)];
  Jumped := Player.ReadyState > 0;
  if Jumped then
  begin
    if FReadyJumpFor <> Player.ReadyState then
    begin
      FReadyJumpSeq := WalkStates(Player.ReadyState, [D.Ready, D.Up, D.Down, D.Attack]);
      FReadyJumpFor := Player.ReadyState;
    end;
    Seq := FReadyJumpSeq;
  end else
    Seq := FReadySeqs[Player.Weapon];
  Player.WeaponFrame := 'A';
  Player.WeaponSprite := '';
  Player.ExtraLight := 0;
  if Length(Seq.Tics) = 0 then
  begin
    if Jumped then Player.ReadyState := 0;
    Exit;
  end;
  Total := 0;
  for I := 0 to High(Seq.Tics) do
    Total := Total + Max(1, Seq.Tics[I]);
  T := Max(0, FTic - Player.ReadyStart);
  if Seq.Loop then
    T := T mod Total
  else if not Jumped then
    T := Total - 1
  else if T >= Total then
  begin
    { The jumped-to chain is over: it went on to the ready state (the
      own loop starts over), the attack state (the weapon fires) or
      ended (raise / lower states, a frame that lasts forever: it stays
      on its last frame). }
    if Seq.EndState = D.Attack then
    begin
      WritelnLog('Weapon', '%s ready frames reach the attack state %d', [WeaponSprite(Player.Weapon), D.Attack]);
      StartAttack;
      Exit;
    end;
    if Seq.EndState > 0 then
    begin
      if not FReadyJumpLogged then
        WritelnLog('Weapon', '%s back to its ready frames (state %d)', [WeaponSprite(Player.Weapon), D.Ready]);
      FReadyJumpLogged := true;
      ReadyJumpTo(D.Ready);
      Exit;
    end;
    T := Total - 1;
  end;
  for I := 0 to High(Seq.Tics) do
  begin
    if T < Max(1, Seq.Tics[I]) then
    begin
      Player.WeaponFrame := Seq.Frames[I + 1];
      Player.WeaponSprite := Seq.Sprites[I];
      Light := 0;
      if Seq.Loop then
        for J := 0 to High(Seq.Tics) do
          ApplyLight(J);
      for J := 0 to I do
        ApplyLight(J);
      Player.ExtraLight := Light;
      { A frame's code pointer runs when the frame starts (a looping
        chain or a jump's; the own chain that ends stays on its last
        frame). It may jump, which sets another frame. }
      if (Seq.Loop or Jumped) and (T = 0) then
        RunReadyFrame(Seq, I, Total);
      Exit;
    end;
    T := T - Max(1, Seq.Tics[I]);
  end;
end;

{ A ready frame's code pointer: A_WeaponReady plays the chainsaw's idle
  sound in S_SAW (vanilla checks that state and the chainsaw only, so
  SAWB is silent and the saw idles every 8 tics); a DeHackEd weapon's
  ready frame may carry other pointers (A_WeaponSound, A_GunFlash, an
  attack...), which run as the attack frames' do. A_ReFire with the
  trigger held fires (P_FireWeapon), MBF21's A_WeaponJump, A_CheckAmmo
  and A_RefireTo jump the ready frames to their state (ReadyJumpTo);
  A_GunFlashTo and A_CheckReload are skipped. The light pointers are
  SetReadyFrame's. }
procedure TDoomWorld.RunReadyFrame(const Seq: TFrameSeq; const I, Total: Integer);
const
  StateSaw = 67;
var
  Action: TStateAction;
  State, Jump: Integer;
  Ammo: TAmmoType;
begin
  if Player.Dead then Exit;
  Action := Seq.Actions[I];
  State := Seq.ActionStates[I];
  case Action of
    saNone, saLower, saRaise: ;
    saLight0, saLight1, saLight2:
      if not FReadyLogged then
        WritelnLog('Weapon', '%s ready frame %d: %s, extra light %d at rest',
          [WeaponSprite(Player.Weapon), State, ActionNames[Action], Player.ExtraLight]);
    saWeaponReady:
      if (Player.Weapon = wpChainsaw) and (State = StateSaw) then
      begin
        if not FReadyLogged then
          WritelnLog('Weapon', '%s ready: DSSAWIDL every %d tics', [WeaponSprite(Player.Weapon), Total]);
        FSounds.PlayOwn('DSSAWIDL');
      end;
    saReFire:
      begin
        if not FReadyLogged then
          WritelnLog('Weapon', '%s ready frame %d runs A_ReFire (it fires while the trigger is held)',
            [WeaponSprite(Player.Weapon), State]);
        { P_FireWeapon after P_CheckAmmo. }
        if Player.FireHeld and not FNoAutofire then
        begin
          FReadyLogged := true;
          Ammo := AmmoFor(Player.Weapon);
          WritelnLog('Weapon', '%s: A_ReFire at rest, the trigger is held', [WeaponSprite(Player.Weapon)]);
          if (Ammo <> amNoAmmo) and (Player.Ammo[Ammo] < AmmoCost(Player.Weapon)) then
            DoNextWeapon(-1)
          else
            StartAttack;
          Exit;
        end;
      end;
    saWeaponJump, saRefireTo, saCheckAmmo:
      begin
        if not FReadyLogged then
          WritelnLog('Weapon', '%s ready frame %d runs %s every %d tics',
            [WeaponSprite(Player.Weapon), State, ActionNames[Action], Total]);
        FReadyLogged := true;
        FWeaponJump := -1;
        Mbf21WeaponAction(Action, State);
        Jump := FWeaponJump;
        FWeaponJump := -1;
        if Jump >= 0 then
          ReadyJumpTo(Jump);
        Exit;
      end;
    saCheckReload, saGunFlashTo:
      if not FReadyLogged then
        WritelnLog('Weapon', '%s ready frame %d: %s skipped (only while attacking)',
          [WeaponSprite(Player.Weapon), State, ActionNames[Action]]);
    else
      begin
        if not FReadyLogged then
          WritelnLog('Weapon', '%s ready frame %d runs %s every %d tics',
            [WeaponSprite(Player.Weapon), State, ActionNames[Action], Total]);
        WeaponAction(Action, State);
      end;
  end;
  { Logged once per raise, after the first frame that does something
    (the saw may come up in SAWB, which is silent). }
  if (Action <> saNone) and ((Action <> saWeaponReady) or (State = StateSaw)) then
    FReadyLogged := true;
end;

procedure TDoomWorld.ReadyJumpTo(const S: Integer);
var
  D: TWeaponDef;
  Seq: TFrameSeq;
begin
  Inc(FReadyJumps);
  if FReadyJumps > 16 then Exit;
  D := Weapons[Ord(Player.Weapon)];
  if S = D.Attack then
  begin
    if not FReadyJumpLogged then
      WritelnLog('Weapon', '%s ready frames jump to the attack state %d', [WeaponSprite(Player.Weapon), S]);
    FReadyJumpLogged := true;
    StartAttack;
    Exit;
  end;
  if (S <= 0) or (S >= Length(States)) or (S = D.Up) or (S = D.Down) then
  begin
    WritelnLog('Weapon', '%s ready frames: a jump to state %d ignored', [WeaponSprite(Player.Weapon), S]);
    Exit;
  end;
  if S = D.Ready then
    Player.ReadyState := 0
  else
  begin
    if not FReadyJumpLogged then
    begin
      Seq := WalkStates(S, [D.Ready, D.Up, D.Down, D.Attack]);
      WritelnLog('Weapon', '%s ready frames jump to state %d (%d frames)',
        [WeaponSprite(Player.Weapon), S, Length(Seq.Tics)]);
    end;
    Player.ReadyState := S;
  end;
  { The chain starts now, its first frame's pointer at once. }
  Player.ReadyStart := FTic;
  SetReadyFrame;
end;

procedure TDoomWorld.UpdateWeaponAnimation;
begin
  if Player.AttackTics > 0 then
    Dec(Player.AttackTics);
  { A_Lower / A_Raise through the weapons' deselect and select chains
    (6 pixels each time the code pointer runs: every tic in vanilla); the
    old weapon finishes its attack first. }
  case Player.WeaponSwitch of
    1:
      if Player.AttackTics <= 0 then
      begin
        if Player.SwitchStart < 0 then Player.SwitchStart := FTic;
        if StepWeaponSwitch(FDownSeqs[Player.Weapon], true) then
        begin
          WritelnLog('Weapon', 'Lowered %s in %d tics', [WeaponSprite(Player.Weapon), FTic - Player.SwitchStart + 1]);
          Player.WeaponOffset := 96;
          Player.Weapon := Player.PendingWeapon;
          Player.WeaponFrame := 'A';
          Player.WeaponSprite := '';
          Player.FlashFrame := #0;
          Player.WeaponSwitch := 2;
          Player.SwitchFrame := 0;
          Player.SwitchFrameTics := 0;
          Player.SwitchStart := -1;
          if Player.Weapon = wpChainsaw then FSounds.PlayOwn('DSSAWUP');
        end;
      end;
    2:
      begin
        if Player.SwitchStart < 0 then Player.SwitchStart := FTic;
        if StepWeaponSwitch(FUpSeqs[Player.Weapon], false) then
        begin
          WritelnLog('Weapon', 'Raised %s in %d tics', [WeaponSprite(Player.Weapon), FTic - Player.SwitchStart + 1]);
          FReadyLogged := false;
          Player.ReadyState := 0;
          Player.ReadyStart := 0;
          FReadyJumpFor := 0;
          FReadyJumpLogged := false;
          Player.WeaponOffset := 0;
          Player.WeaponSwitch := 0;
          Player.SwitchFrame := 0;
          Player.SwitchFrameTics := 0;
          Player.SwitchStart := -1;
          { MBF21's NOAUTOFIRE: a trigger held through the switch fires
            only once let go and pressed again. }
          if Player.FireHeld and WeaponHasBit(Player.Weapon, WeaponNoAutofire) then
          begin
            FNoAutofire := true;
            WritelnLog('Weapon', 'No autofire: the trigger must be pressed again', []);
          end;
        end;
      end;
  end;
  if Player.AttackTics <= 0 then
  begin
    Player.AttackTics := 0;
    Player.FlashFrame := #0;
    Player.FlashSprite := '';
    Player.ExtraLight := 0;
    Player.FlashStart := -1;
    { Switching: the chain's frame stays; else the ready chain's (whose
      light and jumps may start an attack, which shows from now). }
    if Player.WeaponSwitch = 0 then
    begin
      FReadyJumps := 0;
      SetReadyFrame;
    end;
    Exit;
  end;
  AdvanceWeaponFrames;
end;

procedure TDoomWorld.TicActors;
var
  I, Jumps: Integer;
  A, O: TDoomActor;
  Sec: Integer;
begin
  FSpriteBatch.ViewAngle := Player.Angle;
  { Hostile monsters look for friends only when there are any. }
  FHaveFriends := false;
  for A in FActors do
    if (A.Info^.Kind = tkMonster) and IsFriend(A) and not A.Removed and
       (A.State in [asIdle, asChase, asAttack, asPain]) then
    begin
      FHaveFriends := true;
      Break;
    end;
  for I := FActors.Count - 1 downto 0 do
  begin
    A := FActors[I];
    A.AnimateTic;
    case A.State of
      asIdle, asChase:
        { A chain an MBF21 jump started ended: back to the thing's own. }
        if A.SequenceDone and (A.Info^.Kind = tkMonster) then
        begin
          if A.State = asChase then
            PlayMove(A)
          else
            PlayInfoSeq(A, skIdle, true, A.Info^.IdleFrames, A.Info^.IdleTics);
        end;
      asEffect:
        if A.Chunk then
        begin
          { A splash's chunk: thrown, falling, gone when it lands. }
          A.DoomX := A.DoomX + A.VelX;
          A.DoomY := A.DoomY + A.VelY;
          A.DoomZ := A.DoomZ + A.VelZ;
          A.VelZ := A.VelZ - 1;
          A.Sector := FMap.SectorAt(A.DoomX, A.DoomY);
          if (A.Sector < 0) or (A.DoomZ <= FMap.FloorAt(A.Sector, A.DoomX, A.DoomY)) or A.SequenceDone then
            A.Removed := true
          else
            A.UpdateTransform;
        end else
        if A.SequenceDone then A.Removed := true;
      asDying:
        if A.SequenceDone then
        begin
          if A.Info^.Num = -1 then
            A.Removed := true { exploded missile }
          else
            A.State := asDead;
        end;
      asPain:
        if A.SequenceDone then
        begin
          A.State := asChase;
          PlayMove(A);
        end;
      asAttack:
        begin
          if A.Charging then
            TicCharge(A)
          else
          begin
            { A_VileAttack happens on the attack frame carrying that code
              pointer (frame P of the Arch-vile's attack). }
            if (A.CurrentAction = saVileAttack) and not A.AttackFired then
            begin
              A.AttackFired := true;
              VileAttack(A);
            end;
            if A.SequenceDone then
            begin
              if A.Fire <> nil then
              begin
                A.Fire.Removed := true;
                A.Fire := nil;
              end;
              A.State := asChase;
              PlayMove(A);
              { A_Chase: on Nightmare monsters may attack again right away
                (MF_JUSTATTACKED does not make them walk first). }
              if Skill = 4 then A.ReactionTics := Random1(8) else A.ReactionTics := 20 + Random1(35);
            end;
          end;
        end;
      asMissile:
        if A.Info = @EffectInfos[ekSpawnShot] then
          TicSpawnCube(A)
        else
          TicMissile(A);
    end;
    { A jump enters another frame whose action runs at once (a chain of
      checks), up to a limit against jumps in a circle. }
    Jumps := 0;
    while A.FrameEntered and (Jumps < 16) do
    begin
      A.FrameEntered := false;
      Inc(Jumps);
      if not A.Removed then Mbf21FrameAction(A);
    end;
    A.FrameEntered := false;
    if A.Info^.Num = 89 then
      TicBrainShooter(A);
    if A.Info = @EffectInfos[ekVileFire] then
      FollowVileFire(A);
    if (A.Info^.Kind = tkMonster) and (A.State in [asIdle, asChase, asAttack]) then
      TicMonster(A);
    if (A.Info^.Kind = tkMonster) and (A.State = asDead) and not A.Removed then
      NightmareRespawn(A)
    else
      A.DeadTics := 0;

    { Knockback momentum. }
    if (not A.Removed) and ((A.VelX <> 0) or (A.VelY <> 0)) and not A.Charging and
       not (A.State in [asMissile, asEffect]) and
       ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) then
      TicPush(A);

    { Follow moving floors. }
    if not A.Removed then
    begin
      Sec := A.Sector;
      if (Sec >= 0) and not (A.State in [asMissile, asEffect]) then
      begin
        if A.Info^.Hanging then
          A.DoomZ := FMap.CeilingAt(Sec, A.DoomX, A.DoomY) - A.Info^.Height
        else if A.Info^.Floats and (A.Info^.Kind = tkMonster) then
          TicFloat(A)
        else
        begin
          A.DoomZ := FMap.FloorAtZ(Sec, A.DoomX, A.DoomY, SlabSideZ(A));
          { Stepped or fell down (from where it stood last tic) onto a
            terrain with a splash. }
          if (FTerrain <> nil) and (A.LastZ > A.DoomZ + 4) and (A.Info^.Kind = tkMonster) and
             (A.State <> asDead) and (FMap.Sectors[Sec].Mover = nil) then
          begin
            { Through a swimmable 3D floor's surface, else onto the floor
              (under such water no floor splash). }
            if not WaterSlabSplash(Sec, A.DoomX, A.DoomY, A.LastZ, A.DoomZ, A.Info^.Mass < 10, A,
               A.Info^.Sprite) and (FMap.WaterSlabAt(Sec, A.DoomX, A.DoomY, A.DoomZ + 1) < 0) then
              TerrainSplash(A.DoomX, A.DoomY, A.DoomZ, Sec, A.Info^.Mass < 10, A, A.Info^.Sprite);
          end;
          A.LastZ := A.DoomZ;
        end;
        if (FTerrain <> nil) and (A.Info^.Kind = tkMonster) and not A.Info^.Floats and not A.Info^.Hanging then
          A.FootClip := FootClipAt(Sec, A.DoomX, A.DoomY, A.DoomZ)
        else
          A.FootClip := 0;
        LightActor(A, Sec);
      end;
      A.UpdateRotation(Player.X, Player.Y);
      A.UpdateTransform;
    end;

    if A.Removed then
    begin
      for O in FActors do
      begin
        if O.Target = A then O.Target := nil;
        if O.Tracer = A then
        begin
          O.Tracer := nil;
          O.TracerSet := false;
        end;
        if O.Shooter = A then O.Shooter := nil;
        if O.Fire = A then O.Fire := nil;
      end;
      if A.Parent <> nil then A.Parent.Remove(A);
      FActors.Delete(I);
    end;
  end;
end;

{ Doom keeps two slopes (height difference per whole distance, seen from
  the eye at sightzstart = z + 3/4 height): initially the target's top and
  bottom. Every two-sided line crossed at fraction T of the way narrows them
  to its opening (bottom = higher floor, top = lower ceiling, only where the
  floors / ceilings differ); a one-sided line, a closed opening or slopes
  that meet block the view. Lines may come in any order: min / max do not
  care, so no BSP walk is needed. }
function TDoomWorld.CheckSight(const X1, Y1, EyeZ: Single; const S1: Integer;
  const X2, Y2, Z2, H2: Single; const S2: Integer): Boolean;
var
  I, F, B: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  T, TopSlope, BottomSlope, OpenTop, OpenBottom, LowFloor, Slope: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
  MinX, MaxX, MinY, MaxY: Single;
  K, N: Integer;
begin
  if FMap.RejectBlocks(S1, S2) then Exit(false);
  TopSlope := (Z2 + H2) - EyeZ;
  BottomSlope := Z2 - EyeZ;
  MinX := Min(X1, X2); MaxX := Max(X1, X2);
  MinY := Min(Y1, Y2); MaxY := Max(Y1, Y2);
  N := FMap.LinesNearSegment(X1, Y1, X2, Y2, 1, FLinesSight);
  for K := 0 to N - 1 do
  begin
    I := FLinesSight[K];
    L := FMap.Linedefs[I];
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if (Max(V1.X, V2.X) < MinX) or (Min(V1.X, V2.X) > MaxX) or
       (Max(V1.Y, V2.Y) < MinY) or (Min(V1.Y, V2.Y) > MaxY) then Continue;
    if not SegmentsIntersect(X1, Y1, X2, Y2, V1.X, V1.Y, V2.X, V2.Y, T) then Continue;
    F := L.FrontSector;
    B := L.BackSector;
    if (F < 0) or (B < 0) then Exit(false);
    if (L.Flags and (ML_BLOCKSIGHT or ML_BLOCKEVERYTHING)) <> 0 then Exit(false);
    LineOpening(I, X1 + (X2 - X1) * T, Y1 + (Y2 - Y1) * T, OpenBottom, OpenTop, LowFloor, FloorsDiffer,
      CeilingsDiffer);
    if OpenTop <= OpenBottom then Exit(false);
    if T < 1e-4 then Continue; { the line under the viewer's feet }
    if FloorsDiffer then
    begin
      Slope := (OpenBottom - EyeZ) / T;
      if Slope > BottomSlope then BottomSlope := Slope;
    end;
    if CeilingsDiffer then
    begin
      Slope := (OpenTop - EyeZ) / T;
      if Slope < TopSlope then TopSlope := Slope;
    end;
    if TopSlope <= BottomSlope then Exit(false);
  end;
  { Solid 3D floors between: seen when the middle or the top is clear. }
  if Length(FMap.Floors3D) > 0 then
    if FMap.SlabHit(X1, Y1, EyeZ, X2, Y2, Z2 + H2 / 2, T) and FMap.SlabHit(X1, Y1, EyeZ, X2, Y2, Z2 + H2 * 0.9, T) then
      Exit(false);
  Result := true;
end;

procedure TDoomWorld.DebugSight;
var
  A: TDoomActor;
begin
  for A in FActors do
    if (A.Info^.Kind = tkMonster) and (A.State <> asDead) and
       (Sqr(A.DoomX - Player.X) + Sqr(A.DoomY - Player.Y) < Sqr(2500)) then
      WritelnLog('Sight', '%s at (%.0f, %.0f, z %.0f) sector %d: 2D %s, 3D %s, reject %s', [A.Info^.Sprite,
        A.DoomX, A.DoomY, A.DoomZ, A.Sector,
        BoolToStr(SightClear(A.DoomX, A.DoomY, Player.X, Player.Y), true),
        BoolToStr(SightToPlayer(A), true),
        BoolToStr(FMap.RejectBlocks(A.Sector, Player.Sector), true)]);
end;

function TDoomWorld.SightToPlayer(const A: TDoomActor): Boolean;
begin
  Result := CheckSight(A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height * 0.75, A.Sector,
    Player.X, Player.Y, Player.Z, PlayerHeight, Player.Sector);
end;

function TDoomWorld.SightToTarget(const A: TDoomActor): Boolean;
begin
  if A.Target = nil then
    Result := SightToPlayer(A)
  else
    Result := CheckSight(A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height * 0.75, A.Sector,
      A.Target.DoomX, A.Target.DoomY, A.Target.DoomZ, A.Target.Info^.Height, A.Target.Sector);
end;

function TDoomWorld.SightClear(const X1, Y1, X2, Y2: Single): Boolean;
var
  I, F, B: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  T, OpenBottom, OpenTop, LowFloor: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
  MinX, MaxX, MinY, MaxY: Single;
  K, N: Integer;
begin
  MinX := Min(X1, X2); MaxX := Max(X1, X2);
  MinY := Min(Y1, Y2); MaxY := Max(Y1, Y2);
  N := FMap.LinesNearSegment(X1, Y1, X2, Y2, 1, FLinesSight);
  for K := 0 to N - 1 do
  begin
    I := FLinesSight[K];
    L := FMap.Linedefs[I];
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if (Max(V1.X, V2.X) < MinX) or (Min(V1.X, V2.X) > MaxX) or
       (Max(V1.Y, V2.Y) < MinY) or (Min(V1.Y, V2.Y) > MaxY) then Continue;
    F := L.FrontSector;
    B := L.BackSector;
    if not SegmentsIntersect(X1, Y1, X2, Y2, V1.X, V1.Y, V2.X, V2.Y, T) then Continue;
    if (F >= 0) and (B >= 0) then
    begin
      { Open two-sided line: see through unless the gap is closed. }
      LineOpening(I, X1 + (X2 - X1) * T, Y1 + (Y2 - Y1) * T, OpenBottom, OpenTop, LowFloor, FloorsDiffer,
        CeilingsDiffer);
      if OpenTop > OpenBottom then Continue;
    end;
    Exit(false);
  end;
  Result := true;
end;

function TDoomWorld.TryMove2D(const A: TDoomActor; const NX, NY: Single; out BlockedByLine: Integer): Boolean;
var
  R, Z, H: Single;
  I, F, B, Sec: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  OpenTop, OpenBottom, LowFloor, FloorZ: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
  Corners: array [0..3] of Single;
  O: TDoomActor;
  K, N: Integer;

  function BoxIntersectsLine: Boolean;
  var
    S0, S1, S2, S3: Single;
  begin
    { Quick reject by bounding boxes. }
    if (Max(V1.X, V2.X) < NX - R) or (Min(V1.X, V2.X) > NX + R) or
       (Max(V1.Y, V2.Y) < NY - R) or (Min(V1.Y, V2.Y) > NY + R) then Exit(false);
    { All four box corners on the same side of the line = no crossing. }
    S0 := (NX - R - V1.X) * (V2.Y - V1.Y) - (NY - R - V1.Y) * (V2.X - V1.X);
    S1 := (NX + R - V1.X) * (V2.Y - V1.Y) - (NY - R - V1.Y) * (V2.X - V1.X);
    S2 := (NX + R - V1.X) * (V2.Y - V1.Y) - (NY + R - V1.Y) * (V2.X - V1.X);
    S3 := (NX - R - V1.X) * (V2.Y - V1.Y) - (NY + R - V1.Y) * (V2.X - V1.X);
    Result := not (((S0 > 0) and (S1 > 0) and (S2 > 0) and (S3 > 0)) or
                   ((S0 < 0) and (S1 < 0) and (S2 < 0) and (S3 < 0)));
  end;

begin
  Result := false;
  BlockedByLine := -1;
  FFloatOk := false;
  R := A.Info^.Radius;
  Z := A.DoomZ;
  H := A.Info^.Height;
  Corners[0] := 0; { silence warnings }
  Sec := FMap.SectorAt(NX, NY);
  if Sec < 0 then Exit;
  FloorZ := FMap.FloorAtZ(Sec, NX, NY, SlabSideZ(A));

  N := FMap.LinesInBox(NX - R - 1, NY - R - 1, NX + R + 1, NY + R + 1, FLinesMove);
  for K := 0 to N - 1 do
  begin
    I := FLinesMove[K];
    L := FMap.Linedefs[I];
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if not BoxIntersectsLine then Continue;
    F := L.FrontSector;
    B := L.BackSector;
    if (F < 0) or (B < 0) then
    begin
      BlockedByLine := I;
      Exit;
    end;
    if ((L.Flags and (ML_BLOCKING or ML_BLOCKMONSTERS or ML_BLOCKEVERYTHING)) <> 0) or
       (((L.Flags and ML_BLOCKLANDMONSTERS) <> 0) and not A.Info^.Floats) then
    begin
      BlockedByLine := I;
      Exit;
    end;
    LineOpening(I, NX, NY, OpenBottom, OpenTop, LowFloor, FloorsDiffer, CeilingsDiffer, SlabSideZ(A));
    if OpenTop - OpenBottom < H then
    begin
      BlockedByLine := I;
      Exit;
    end;
    { P_TryMove's floatok: the opening fits, only the height is wrong;
      P_Move then floats a flyer towards it. }
    if (OpenBottom - Z > 24) or (A.Info^.Floats and (OpenTop - Z < H)) then
    begin
      BlockedByLine := I;
      FFloatOk := true;
      FFloatZ := Max(FloorZ, OpenBottom);
      Exit;
    end;
    { Corpses have MF_DROPOFF: knocked off a ledge, they fall. }
    if (not A.Info^.Floats) and not (A.State in [asDying, asDead]) and
       (OpenBottom - LowFloor > FDropoffLimit) and (LowFloor < Z - 24) then
    begin
      BlockedByLine := I;
      Exit;
    end;
    if OpenBottom > FloorZ then FloorZ := OpenBottom;
  end;

  { Other solid things. }
  for O in FActors do
    if (O <> A) and O.Collides and (O.State <> asDead) and not O.Removed and
       (O.Info^.Kind in [tkMonster, tkDecoration]) then
      if (Abs(O.DoomX - NX) < O.Info^.Radius + R) and (Abs(O.DoomY - NY) < O.Info^.Radius + R) then
        Exit;
  { The player. }
  if (not Player.Dead) and (Abs(Player.X - NX) < PlayerRadius + R) and (Abs(Player.Y - NY) < PlayerRadius + R) then
    Exit;

  A.DoomX := NX;
  A.DoomY := NY;
  A.Sector := Sec;
  if not A.Info^.Floats then
    A.DoomZ := FloorZ;
  Result := true;
end;

{ P_NoiseAlert / P_RecursiveSound: the shot floods from the player's sector
  through every two-sided line that is open (a closed door stops it); a line
  flagged ML_SOUNDBLOCK lets it through only if it has not crossed one yet.
  Sectors reached remember it; idle monsters there notice it in MonsterLook.
  Doom recurses; this walks a work list instead (same result, no deep
  recursion on big maps), revisiting a sector only with fewer blocks. }
procedure TDoomWorld.NoiseAlert;
var
  Traversed: array of Integer; { 0 = not reached, else sound blocks + 1 }
  StackSec, StackBlocks: array of Integer;
  Count, Sec, Blocks, L, Other, I, Reached, Fresh, Closed: Integer;
  Line: ^TDoomLinedef;
  A: TDoomActor;
  { Lines whose opening solid 3D floors fill (only with 3D floors). }
  ClosedLines: array of Boolean;

  procedure Push(const S, B: Integer);
  begin
    if Count >= Length(StackSec) then
    begin
      SetLength(StackSec, Count * 2 + 16);
      SetLength(StackBlocks, Count * 2 + 16);
    end;
    StackSec[Count] := S;
    StackBlocks[Count] := B;
    Inc(Count);
  end;

begin
  if (Player.Sector < 0) or (Length(FSectorSound) <> Length(FMap.Sectors)) then Exit;
  SetLength(Traversed, Length(FMap.Sectors));
  Count := 0;
  Reached := 0;
  Fresh := 0;
  Closed := 0;
  if Length(FMap.Floors3D) > 0 then SetLength(ClosedLines, Length(FMap.Linedefs));
  Push(Player.Sector, 0);
  while Count > 0 do
  begin
    Dec(Count);
    Sec := StackSec[Count];
    Blocks := StackBlocks[Count];
    if (Traversed[Sec] <> 0) and (Traversed[Sec] <= Blocks + 1) then Continue;
    if Traversed[Sec] = 0 then Inc(Reached);
    Traversed[Sec] := Blocks + 1;
    if not FSectorSound[Sec] then Inc(Fresh);
    FSectorSound[Sec] := true;
    for I := 0 to High(FMap.Sectors[Sec].Lines) do
    begin
      L := FMap.Sectors[Sec].Lines[I];
      Line := @FMap.Linedefs[L];
      if ((Line^.Flags and ML_TWOSIDED) = 0) or (Line^.FrontSector < 0) or (Line^.BackSector < 0) then
        Continue;
      { P_LineOpening: no gap between the two sides, no sound. }
      if Min(FMap.Sectors[Line^.FrontSector].CeilingHeight, FMap.Sectors[Line^.BackSector].CeilingHeight) -
         Max(FMap.Sectors[Line^.FrontSector].FloorHeight, FMap.Sectors[Line^.BackSector].FloorHeight) <= 0 then
        Continue;
      if (ClosedLines <> nil) and FMap.SlabsCloseLine(L) then
      begin
        if not ClosedLines[L] then Inc(Closed);
        ClosedLines[L] := true;
        Continue;
      end;
      if Line^.FrontSector = Sec then Other := Line^.BackSector else Other := Line^.FrontSector;
      if (Line^.Flags and ML_SOUNDBLOCK) <> 0 then
      begin
        if Blocks = 0 then Push(Other, 1);
      end else
        Push(Other, Blocks);
    end;
  end;
  if (Fresh > 0) and (Closed > 0) then
    WritelnLog('Noise', 'Shot heard in %d sectors (%d new); line openings closed by 3D floors: %d', [Reached, Fresh, Closed])
  else if Fresh > 0 then
    WritelnLog('Noise', 'Shot heard in %d sectors (%d new)', [Reached, Fresh]);
  { The Icon of Sin's shooter listens the same way. }
  for A in FActors do
    if (A.Info^.Num = 89) and not A.Awake and (A.Sector >= 0) and FSectorSound[A.Sector] then
      BrainAwake(A);
end;

{ A_Look: first the sector's sound (an ambush monster must also have a line
  of sight to the player), then P_LookForPlayers: the player must be in the
  front half circle (or within melee range) and in sight. }
function TDoomWorld.MonsterLook(const A: TDoomActor; out Reason: String): Boolean;
var
  DX, DY, Diff: Single;
begin
  Result := false;
  Reason := '';
  if Player.Dead then Exit;
  if (A.Sector >= 0) and (A.Sector < Length(FSectorSound)) and FSectorSound[A.Sector] then
  begin
    if (A.MapFlags and MTF_AMBUSH) = 0 then
    begin
      Reason := 'heard';
      Exit(true);
    end;
    if SightToPlayer(A) then
    begin
      Reason := 'heard and saw (ambush)';
      Exit(true);
    end;
  end;
  DX := Player.X - A.DoomX;
  DY := Player.Y - A.DoomY;
  if Sqr(DX) + Sqr(DY) > Sqr(64) then
  begin
    Diff := RadToDeg(ArcTan2(DY, DX)) - A.Angle;
    Diff := Diff - 360 * Round(Diff / 360);
    if Abs(Diff) > 90 then Exit; { behind it }
  end;
  if SightToPlayer(A) then
  begin
    Reason := 'saw';
    Result := true;
  end;
end;

function TDoomWorld.SameSpecies(const A, B: TDoomActor): Boolean;
begin
  if (A = nil) or (B = nil) then Exit(false);
  Result := (A.Info^.Num = B.Info^.Num) or
    (((A.Info^.Num = 3003) or (A.Info^.Num = 69)) and ((B.Info^.Num = 3003) or (B.Info^.Num = 69)));
end;

{ MBF21's P_ProjectileImmune: a missile passes through monsters of its
  shooter's species (vanilla) or projectile group, unless the target's
  group is -1 (hit by everything). }
function TDoomWorld.ProjectileImmune(const Target, Shooter: TDoomActor): Boolean;
begin
  if (Target = nil) or (Shooter = nil) then Exit(false);
  { A friend's missile hits a hostile monster of its own species. }
  if IsFriend(Target) <> IsFriend(Shooter) then Exit(false);
  if Target.Info^.ProjectileGroup = -1 then Exit(false);
  Result := SameSpecies(Target, Shooter) or
    ((Target.Info^.ProjectileGroup > 0) and (Target.Info^.ProjectileGroup = Shooter.Info^.ProjectileGroup));
end;

{ MBF21: monsters of one infighting group never turn on each other, and
  nothing turns on an attacker with DMGIGNORED. }
function TDoomWorld.InfightImmune(const Target, Attacker: TDoomActor): Boolean;
begin
  if (Target = nil) or (Attacker = nil) then Exit(false);
  Result := ((Attacker.Flags2 and Mbf21DamageIgnored) <> 0) or
    ((Target.Info^.InfightGroup > 0) and (Target.Info^.InfightGroup = Attacker.Info^.InfightGroup));
end;

function TDoomWorld.TargetAlive(const A: TDoomActor): Boolean;
begin
  if A.Target = nil then
    Result := not Player.Dead
  else
    Result := (not A.Target.Removed) and (A.Target.State in [asIdle, asChase, asAttack, asPain]);
end;

procedure TDoomWorld.TargetPosition(const A: TDoomActor; out TX, TY, TZ, TRadius: Single);
begin
  if A.Target = nil then
  begin
    TX := Player.X; TY := Player.Y; TZ := Player.Z; TRadius := PlayerRadius;
  end else
  begin
    TX := A.Target.DoomX; TY := A.Target.DoomY; TZ := A.Target.DoomZ; TRadius := A.Target.Info^.Radius;
  end;
end;

procedure TDoomWorld.TicMonster(const A: TDoomActor);
var
  Reason: String;
  OldX, OldY: Single;
  DX, DY, Dist, Ang, Step, TX, TY, TZ, TR, RangeDist: Single;
  Blocked: Integer;
  Tries, MaxHold, HealS: Integer;
  Moved, OnFriction, Backing, OnLift, SameSide: Boolean;
  Why, Avoid: String;
  OldZ: Single;
  OldSec, TargetSec, WasUnder, Under: Integer;
begin
  { MBF's friends pick their own enemies and follow the player. }
  if IsFriend(A) then
  begin
    if TicFriend(A) then Exit;
    if A.State <> asChase then Exit;
  end;
  { A dead target (monster corpse, or the player) sends the monster back to the player. }
  if (A.Target <> nil) and not TargetAlive(A) then A.Target := nil;
  if (A.Target = nil) and Player.Dead then Exit;
  TargetPosition(A, TX, TY, TZ, TR);
  DX := TX - A.DoomX;
  DY := TY - A.DoomY;
  Dist := Sqrt(DX * DX + DY * DY);

  if A.State = asIdle then
  begin
    if not A.Awake then
    begin
      { Look for the player a few times a second (spawn states last 10 tics). }
      if (FTic + A.MapFlags) mod 10 <> 0 then Exit;
      if MonsterLook(A, Reason) then
      begin
        WritelnLog('Wake', '%s at (%.0f, %.0f) %s', [A.Info^.Sprite, A.DoomX, A.DoomY, Reason]);
        A.Awake := true;
        { P_SpawnMobj: no reaction time on Nightmare. }
        if Skill = 4 then A.ReactionTics := 0 else A.ReactionTics := Random1(8);
      end else
      { MBF's P_LookForTargets: no player in view, so a friend in sight. }
      if FHaveFriends and LookForFriend(A) then
      begin
        A.Awake := true;
        if Skill = 4 then A.ReactionTics := 0 else A.ReactionTics := Random1(8);
      end else
        Exit;
    end;
    if A.ReactionTics > 0 then
    begin
      Dec(A.ReactionTics);
      Exit;
    end;
    A.State := asChase;
    PlayMove(A);
    PlayThingSound(A, A.Info^.SeeSound);
    A.ReactionTics := 10 + Random1(20);
    Exit;
  end;

  if A.State <> asChase then Exit;
  { A_Chase: the threshold (tics before another attacker can take the
    target over) runs down, at once when the target is gone. }
  if A.Threshold > 0 then
  begin
    if (A.Target <> nil) and not TargetAlive(A) then
      A.Threshold := 0
    else
      Dec(A.Threshold);
  end;
  if A.Info^.Speed = 0 then Exit;

  { A_VileChase: an Arch-vile touching a corpse raises it instead of moving
    (MBF21's A_HealChase in the walking frames: any monster, with its own
    heal state and sound). }
  if (A.Info^.Num = 64) and VileTryRaise(A) then Exit;
  if HealChaseState(A.Info, HealS) and
     VileTryRaise(A, StateArg(HealS, 0, 0), StateArg(HealS, 1, 0)) then Exit;

  { Face the target. }
  Ang := RadToDeg(ArcTan2(DY, DX));
  A.Angle := Ang;

  { Attack? (A friend walking back to the player does not.) }
  if A.ReactionTics > 0 then
    Dec(A.ReactionTics)
  else
  if not (IsFriend(A) and (A.Target = nil)) then
  begin
    if (A.Info^.Attack = akMelee) or (Dist < A.Info^.MeleeRange + A.Info^.Radius) then
    begin
      if Dist < A.Info^.MeleeRange + A.Info^.Radius then
      begin
        MonsterAttack(A);
        Exit;
      end;
    end else if SightToTarget(A) then
    begin
      { Doom's P_CheckMissileRange: more likely to shoot when close; lost
        souls, cyberdemons and spiders count half the distance; Arch-viles
        only attack within 14 * 64 units. }
      RangeDist := Dist;
      { The revenant (and MBF21's LONGMELEE) never fires closer than 196:
        it punches there. }
      if ((A.Info^.Num = 66) or ((A.Flags2 and Mbf21LongMelee) <> 0)) and (Dist < 196) then
        RangeDist := -1
      else
      if (A.Info^.Num = 3006) or (A.Info^.Num = 16) or (A.Info^.Num = 7) or (A.Info^.Num = 66) or
         ((A.Flags2 and Mbf21RangeHalf) <> 0) then
        RangeDist := Dist / 2;
      { MBF21: SHORTMRANGE fires only within 14 * 64 like the Arch-vile,
        HIGHERMPROB caps the chance to hold fire lower. }
      if (A.Flags2 and Mbf21HigherMissileChance) <> 0 then
        MaxHold := 160
      else
        MaxHold := 220;
      if (RangeDist >= 0) and
         (((A.Info^.Num <> 64) and ((A.Flags2 and Mbf21ShortMissileRange) = 0)) or (Dist <= 14 * 64)) and
         (Random(256) >= Min(MaxHold, 40 + Trunc(RangeDist / 6))) then
      begin
        MonsterAttack(A);
        Exit;
      end;
    end;
    A.ReactionTics := 10 + Random1(12);
  end;

  { Move towards the target, trying other directions when blocked. }
  Step := A.Info^.Speed / MoveFrameTics(A.Info^.Num);
  if A.Info^.Floats then
    Step := Step * 1.2;
  { Nightmare halves the demons' walking frame tics: twice as fast. }
  if (Skill = 4) and (A.Info^.FastSpeed > 0) then
    Step := A.Info^.FastSpeed / MoveFrameTics(A.Info^.Num)
  else if (Skill = 4) and ((A.Info^.Num = 3002) or (A.Info^.Num = 58)) then
    Step := Step * 2;
  { MBF's monster friction (P_Move with P_GetMoveFactor): on the floor of
    a Boom friction sector, sludge slows the walk to (1 + movefactor) / 2
    of it (never below 1). MBF's other half, ice turning a step into
    momentum, gives under a unit of slide there (the momentum falls below
    STOPSPEED within a few tics) and nothing with steps made every tic. }
  OnFriction := HasFriction(A.Sector) and
    (A.DoomZ <= FMap.FloorAt(A.Sector, A.DoomX, A.DoomY) + 1) and not A.Info^.Floats;
  if OnFriction and (FMap.Friction[A.Sector] < Friction) then
    Step := Max(1, Step * (1 + FMap.MoveFactor[A.Sector]) / 2);
  { MBF's monster backing: away from a melee attacker instead. }
  Backing := FMonsterBacking and BacksAway(A, Dist, Why);
  if Backing then
    Ang := Ang + 180;
  if Backing and not A.Backing then
  begin
    WritelnLog('Backing', '%s at (%.0f, %.0f) backs away from %s (%.0f away)', [A.Info^.Sprite, A.DoomX,
      A.DoomY, Why, Dist]);
    A.Backing := true;
  end;
  Moved := false;
  Tries := 0;
  OldX := A.DoomX;
  OldY := A.DoomY;
  OldZ := A.DoomZ;
  OldSec := A.Sector;
  { MBF's P_SmartMove: stay on a lift the target stands on too (same
    sector tag), keep out from under a moving crusher; and a helper dog
    may jump down ledges up to 128 high after a target of its own side
    within 144 (235 times in 256). }
  if A.Target = nil then TargetSec := Player.Sector
  else TargetSec := A.Target.Sector;
  OnLift := FSmartMoves and (A.Sector >= 0) and (TargetSec >= 0) and
    (FMap.Sectors[A.Sector].Tag <> 0) and (FMap.Sectors[TargetSec].Tag = FMap.Sectors[A.Sector].Tag) and
    SectorIsLift(A.Sector);
  WasUnder := 0;
  if FSmartMoves then WasUnder := UnderDamage(A);
  { (MBF's players are friends: the dog follows the player down.) }
  if FSmartMoves and (A.Info^.Num = 888) and (Dist < 144) then
  begin
    if A.Target = nil then SameSide := IsFriend(A) else SameSide := IsFriend(A) = IsFriend(A.Target);
    if SameSide and (Random(256) < 235) then
      FDropoffLimit := 128;
  end;
  while (not Moved) and (Tries < 4) do
  begin
    case Tries of
      0: ;
      1: Ang := Ang + 45 * (1 - 2 * Random(2));
      2: Ang := Ang - 90 * (1 - 2 * Random(2));
      3: Ang := Ang + 180;
    end;
    Moved := TryMove2D(A, A.DoomX + Cos(DegToRad(Ang)) * Step, A.DoomY + Sin(DegToRad(Ang)) * Step, Blocked);
    if Moved and FSmartMoves then
    begin
      Avoid := '';
      if OnLift and not SectorIsLift(A.Sector) and (Random(256) < 230) then
        Avoid := 'stays on the lift'
      else if WasUnder = 0 then
      begin
        Under := UnderDamage(A);
        if (Under <> 0) and ((Under < 0) or (Random(256) < 200)) then
          Avoid := 'keeps out from under a crusher';
      end;
      if Avoid <> '' then
      begin
        { Undo the step and try another way (MBF: a new direction). }
        A.DoomX := OldX;
        A.DoomY := OldY;
        A.DoomZ := OldZ;
        A.Sector := OldSec;
        Moved := false;
        if not A.SmartLogged then
        begin
          WritelnLog('SmartMove', '%s at (%.0f, %.0f) %s', [A.Info^.Sprite, A.DoomX, A.DoomY, Avoid]);
          A.SmartLogged := true;
        end;
      end;
    end;
    if Moved and (FDropoffLimit > 24) and (A.Sector >= 0) and
       (FMap.FloorAt(A.Sector, A.DoomX, A.DoomY) < OldZ - 24) then
      WritelnLog('SmartMove', '%s jumps down from %.0f to %.0f', [A.Info^.Sprite, OldZ,
        FMap.FloorAt(A.Sector, A.DoomX, A.DoomY)]);
    if (not Moved) and A.Info^.Floats and FFloatOk then
    begin
      { P_Move: a flyer rises or sinks to fit the opening ahead (MF_INFLOAT
        keeps P_ZMovement from floating it back this tic). }
      if A.DoomZ < FFloatZ then
        A.DoomZ := A.DoomZ + 4
      else
        A.DoomZ := A.DoomZ - 4;
      A.InFloat := true;
      Break;
    end;
    if (not Moved) and (Blocked >= 0) and (Tries = 0) then
    begin
      { Monsters open doors in their way. }
      if (FMap.Linedefs[Blocked].Special in [1, 117, 2, 4, 108, 90, 105, 86, 106]) or
         GenMonsterTrigger(FMap.Linedefs[Blocked].Special, false) then
        UseSpecialLine(Blocked, FMap.PointOnLineSide(A.DoomX, A.DoomY, Blocked), true);
    end;
    Inc(Tries);
  end;
  FDropoffLimit := 24;
  if Moved then
    MonsterCrossLines(A, OldX, OldY);
end;

procedure TDoomWorld.LoadTerrain;
var
  S, T, Frictions: Integer;
begin
  SetLength(FSectorTerrain, 0);
  SetLength(FSectorTerrainFlat, 0);
  SetLength(FTerrainFriction, 0);
  SetLength(FSplashInfos, 0);
  if FSplashClasses <> nil then FSplashClasses.Clear;
  FPlayerLastZ := -100000; { no landing on the first tic }
  FPlayerFootClip := 0;
  if FWad.FindLumpForward('TERRAIN', 0) < 0 then
  begin
    FreeAndNil(FTerrain);
    Exit;
  end;
  if FTerrain = nil then FTerrain := TTerrainTable.Create;
  FTerrain.LoadFromWad(FWad);
  { Splash sounds are SNDINFO's logical names. }
  if FSoundSeqs = nil then
  begin
    FSoundSeqs := TSoundSequences.Create;
    FSoundSeqs.LoadFromWad(FWad);
  end;
  SetLength(FSectorTerrain, Length(FMap.Sectors));
  SetLength(FSectorTerrainFlat, Length(FMap.Sectors));
  SetLength(FTerrainFriction, Length(FMap.Sectors));
  Frictions := 0;
  for S := 0 to High(FMap.Sectors) do
  begin
    FSectorTerrainFlat[S] := #0; { not looked up yet }
    T := SectorTerrain(S);
    FTerrainFriction[S] := false;
    { A sector's own (Boom) friction wins over its terrain's. }
    if (T >= 0) and FTerrain.Terrains[T].HasFriction and
       ((FMap.Sectors[S].Special and SectorFrictionBit) = 0) then
    begin
      FTerrainFriction[S] := true;
      FMap.Friction[S] := FTerrain.Terrains[T].Friction;
      FMap.MoveFactor[S] := FTerrain.Terrains[T].MoveFactor;
      Inc(Frictions);
    end;
  end;
  WritelnLog('Terrain', 'TERRAIN: %d terrains, %d splashes, %d floors; %d sectors have friction', [
    Length(FTerrain.Terrains), Length(FTerrain.Splashes), FTerrain.FlatCount, Frictions]);
end;

function TDoomWorld.SectorTerrain(const Sec: Integer): Integer;
begin
  if (FTerrain = nil) or (Sec < 0) or (Sec >= Length(FSectorTerrain)) then Exit(-1);
  if FSectorTerrainFlat[Sec] <> FMap.Sectors[Sec].FloorTex then
  begin
    FSectorTerrainFlat[Sec] := FMap.Sectors[Sec].FloorTex;
    FSectorTerrain[Sec] := FTerrain.TerrainOfFlat(FMap.Sectors[Sec].FloorTex);
  end;
  Result := FSectorTerrain[Sec];
end;

function TDoomWorld.FootClipAt(const Sec: Integer; const X, Y, Z: Single): Single;
var
  T: Integer;
begin
  Result := 0;
  T := SectorTerrain(Sec);
  if (T < 0) or (FTerrain.Terrains[T].FootClip <= 0) then Exit;
  if Z > FMap.FloorAt(Sec, X, Y) + 1 then Exit;
  Result := FTerrain.Terrains[T].FootClip;
end;

{ ZDoom's splash classes (zdoom.pk3's actors) by their sprites. }
function TDoomWorld.SplashInfo(const SplashClass: String): PThingInfo;
var
  I: Integer;
  Sprite, Frames: String;
  Info: TThingInfo;
begin
  Result := nil;
  if SplashClass = '' then Exit;
  if FSplashClasses = nil then
  begin
    FSplashClasses := TStringList.Create;
    FSplashClasses.CaseSensitive := false;
  end;
  I := FSplashClasses.IndexOf(SplashClass);
  if I >= 0 then
  begin
    I := Integer(PtrInt(FSplashClasses.Objects[I]));
    if I < 0 then Exit(nil);
    Exit(@FSplashInfos[I]);
  end;
  case LowerCase(SplashClass) of
    'watersplash': begin Sprite := 'SPSH'; Frames := 'ABCD'; end;
    'watersplashbase': begin Sprite := 'SPSH'; Frames := 'EFGHIJK'; end;
    'lavasplash': begin Sprite := 'LVAS'; Frames := 'ABCDEF'; end;
    'lavasmoke': begin Sprite := 'LVAS'; Frames := 'GHIJK'; end;
    'sludgechunk': begin Sprite := 'SLDG'; Frames := 'ABCD'; end;
    'sludgesplash': begin Sprite := 'SLDG'; Frames := 'EFGH'; end;
    'bloodsplash', 'bloodsplashbase': begin Sprite := 'BLUD'; Frames := 'CBA'; end;
    else
    begin
      Sprite := '';
      Frames := '';
    end;
  end;
  if Sprite = '' then
  begin
    FSplashClasses.AddObject(SplashClass, TObject(PtrInt(-1)));
    WritelnLog('Terrain', 'Splash class %s is not drawn here', [SplashClass]);
    Exit;
  end;
  { Freedoom has none of ZDoom's splash sprites: a puff stands in. }
  if not FGraphics.HasSpriteFrame(Sprite, Frames[1]) then
  begin
    WritelnLog('Terrain', 'Splash class %s: no %s sprite, drawn as a puff', [SplashClass, Sprite]);
    Sprite := 'PUFF';
    Frames := 'ABCD';
  end;
  { The array only grows within a level: pointers to it must stay valid
    while its splashes are alive, so it is sized once, generously. }
  if Length(FSplashInfos) = 0 then SetLength(FSplashInfos, 16);
  I := FSplashClasses.Count;
  if I >= Length(FSplashInfos) then
  begin
    FSplashClasses.AddObject(SplashClass, TObject(PtrInt(-1)));
    Exit;
  end;
  Info := Default(TThingInfo);
  Info.Num := -1;
  Info.Sprite := Sprite;
  Info.Kind := tkNone;
  Info.Radius := 1;
  Info.Height := 1;
  Info.IdleFrames := Frames;
  Info.IdleTics := 4;
  Info.PainFrame := #0;
  Info.Mobj := -1;
  FSplashInfos[I] := Info;
  FSplashClasses.AddObject(SplashClass, TObject(PtrInt(I)));
  Result := @FSplashInfos[I];
end;

function TDoomWorld.SpawnSplashActor(const SplashClass: String; const X, Y, Z: Single): TDoomActor;
var
  Info: PThingInfo;
begin
  Result := nil;
  Info := SplashInfo(SplashClass);
  if Info = nil then Exit;
  Result := TDoomActor.Create(nil, FGraphics, FSpriteBatch, Info);
  Result.State := asEffect;
  Result.DoomX := X;
  Result.DoomY := Y;
  Result.DoomZ := Z;
  Result.Sector := FMap.SectorAt(X, Y);
  Result.Collides := false;
  Result.Pickable := false;
  if Result.Sector >= 0 then
    Result.SetLight(FMap.Sectors[Result.Sector].LightLevel)
  else
    Result.SetLight(255);
  Result.PlaySequence(Info^.IdleFrames, Info^.IdleTics, false);
  Result.UpdateTransform;
  FActors.Add(Result);
  FThingsGroup.Add(Result);
end;

procedure TDoomWorld.TerrainSplash(const X, Y, Z: Single; const Sec: Integer; const Small: Boolean;
  const Who: TDoomActor; const What: String);
begin
  SplashOf(SectorTerrain(Sec), X, Y, Z, Format('sector %d', [Sec]), Small, Who, What);
end;

function TDoomWorld.WaterSlabSplash(const Sec: Integer; const X, Y, OldZ, NewZ: Single; const Small: Boolean;
  const Who: TDoomActor; const What: String): Boolean;
var
  K: Integer;
  Top: Single;
begin
  Result := false;
  if (FTerrain = nil) or (Length(FMap.Floors3D) = 0) then Exit;
  K := FMap.WaterSurfaceCrossed(Sec, X, Y, OldZ, NewZ, Top);
  if K < 0 then Exit;
  { The surface's terrain is its top flat's (the control's ceiling). }
  SplashOf(FTerrain.TerrainOfFlat(FMap.Sectors[FMap.Floors3D[K].Control].CeilingTex), X, Y, Top,
    Format('3D floor %d in sector %d', [K, Sec]), Small, Who, What);
  Result := true;
end;

procedure TDoomWorld.SplashOf(const T: Integer; const X, Y, Z: Single; const Where: String;
  const Small: Boolean; const Who: TDoomActor; const What: String; const Alert: Boolean);
var
  Sp: TTerrainSplash;
  Base, Chunk: TDoomActor;
  Sound: String;
begin
  if (T < 0) or (FTerrain.Terrains[T].Splash < 0) then Exit;
  Sp := FTerrain.Splashes[FTerrain.Terrains[T].Splash];
  Base := nil;
  if Small or ((Sp.BaseClass = '') and (Sp.ChunkClass = '')) then
  begin
    Base := SpawnSplashActor(Sp.SmallClass, X, Y, Z);
    Sound := Sp.SmallSound;
  end else
  begin
    Base := SpawnSplashActor(Sp.BaseClass, X, Y, Z);
    Chunk := SpawnSplashActor(Sp.ChunkClass, X, Y, Z);
    if Chunk <> nil then
    begin
      Chunk.Chunk := true;
      { (-255..255) shl shift / 65536 across, base + (0..255) shl shift
        / 65536 up (p_terrain.cpp's P_HitWater). }
      if Sp.ChunkXVelShift >= 0 then
        Chunk.VelX := (Random(256) - Random(256)) * (1 shl Sp.ChunkXVelShift) / 65536;
      if Sp.ChunkYVelShift >= 0 then
        Chunk.VelY := (Random(256) - Random(256)) * (1 shl Sp.ChunkYVelShift) / 65536;
      Chunk.VelZ := Sp.ChunkBaseZVel;
      if Sp.ChunkZVelShift >= 0 then
        Chunk.VelZ := Chunk.VelZ + Random(256) * (1 shl Sp.ChunkZVelShift) / 65536;
    end;
    Sound := Sp.Sound;
  end;
  if Sound <> '' then
  begin
    Sound := FSoundSeqs.LumpOf(Sound);
    if Base <> nil then
      FSounds.PlayAt(Sound, Base)
    else if Who <> nil then
      FSounds.PlayAt(Sound, Who)
    else
      FSounds.Play(Sound);
  end;
  WritelnLog('Terrain', '%s splashes in %s (%s, %s at %.0f %.0f)', [What, FTerrain.Terrains[T].Name, Where,
    Sp.Name, X, Y]);
  { The player's splashes are heard by monsters. }
  if (Who = nil) and not Sp.NoAlert and Alert then
    NoiseAlert;
end;

function TDoomWorld.IsFriend(const A: TDoomActor): Boolean;
begin
  Result := (A <> nil) and ((A.Flags and MobjFlagFriend) <> 0);
end;

function TDoomWorld.FriendSource(const A: TDoomActor): Boolean;
begin
  Result := (A <> nil) and (IsFriend(A) or ((A.Shooter <> nil) and IsFriend(A.Shooter)));
end;

function TDoomWorld.FindEnemyFor(const A: TDoomActor): TDoomActor;
var
  O: TDoomActor;
  D, BestD: Single;
begin
  Result := nil;
  BestD := 2048;
  for O in FActors do
  begin
    if (O = A) or O.Removed or (O.Info^.Kind <> tkMonster) or (IsFriend(O) = IsFriend(A)) or
       not (O.State in [asIdle, asChase, asAttack, asPain]) or (O.Info^.Num = 88) then Continue;
    D := Sqrt(Sqr(O.DoomX - A.DoomX) + Sqr(O.DoomY - A.DoomY));
    if D >= BestD then Continue;
    if not CheckSight(A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height * 0.75, A.Sector,
       O.DoomX, O.DoomY, O.DoomZ, O.Info^.Height, O.Sector) then Continue;
    BestD := D;
    Result := O;
  end;
end;

function TDoomWorld.SectorIsLift(const Sec: Integer): Boolean;
var
  L, Tag: Integer;
begin
  Result := false;
  if (Sec < 0) or (Sec > High(FMap.Sectors)) then Exit;
  if (FMap.Sectors[Sec].Mover <> nil) and (TSectorMover(FMap.Sectors[Sec].Mover).Kind = mkLift) then
    Exit(true);
  Tag := FMap.Sectors[Sec].Tag;
  if Tag = 0 then Exit;
  for L := 0 to High(FMap.Linedefs) do
    if (FMap.Linedefs[L].Tag = Tag) and (FMap.Linedefs[L].Special in [10, 14, 15, 20, 21, 22, 47, 53, 62, 66,
       67, 68, 87, 88, 95, 120, 121, 122, 123, 143, 162, 163, 181, 182, 144, 148, 149, 211, 227, 228, 231,
       232, 235, 236]) then
      Exit(true);
end;

function TDoomWorld.UnderDamage(const A: TDoomActor): Integer;
var
  M: TSectorMover;
begin
  Result := 0;
  if (A.Sector < 0) or (FMap.Sectors[A.Sector].Mover = nil) then Exit;
  M := TSectorMover(FMap.Sectors[A.Sector].Mover);
  if (M.Kind in [mkCeiling, mkCrusher]) and M.MovesCeiling then
    Result := Sign(M.Direction);
end;

function TDoomWorld.BacksAway(const A: TDoomActor; const Dist: Single; out Why: String): Boolean;
begin
  Result := false;
  Why := '';
  if (A.Info^.Attack = akMelee) or (A.Info^.Num = 3006) then Exit;
  if A.Target = nil then
  begin
    if Player.Dead or (Dist >= 192) or
       ((Weapons[Ord(Player.Weapon)].Mbf21Bits and WeaponFleeMelee) = 0) then Exit;
    Why := 'the player''s melee weapon';
  end else
  begin
    if (A.Target.Info^.Kind <> tkMonster) or (A.Target.Info^.Attack <> akMelee) or (Dist >= 128) or
       (IsFriend(A) and IsFriend(A.Target)) then Exit;
    Why := A.Target.Info^.Sprite;
  end;
  Result := true;
end;

function TDoomWorld.LookForFriend(const A: TDoomActor): Boolean;
var
  O: TDoomActor;
begin
  O := FindEnemyFor(A);
  Result := O <> nil;
  if not Result then Exit;
  A.Target := O;
  A.Threshold := 0;
  WritelnLog('Friend', '%s at (%.0f, %.0f) sees a friendly %s and goes for it',
    [A.Info^.Sprite, A.DoomX, A.DoomY, O.Info^.Sprite]);
end;

procedure TDoomWorld.SpawnHelperDog(const X, Y, Angle: Single);
var
  A: TDoomActor;
  Sec: Integer;
begin
  Sec := FMap.SectorAt(X, Y);
  if Sec < 0 then Exit;
  A := SpawnMonster(888, X, Y, FMap.FloorAt(Sec, X, Y));
  if A = nil then Exit;
  A.Angle := Angle;
  A.Awake := false;
  A.State := asIdle;
  PlayInfoSeq(A, skIdle, true, A.Info^.IdleFrames, A.Info^.IdleTics);
  A.Flags := A.Flags or MobjFlagFriend;
  WritelnLog('Friend', 'A helper dog at (%.0f, %.0f)', [X, Y]);
end;

function TDoomWorld.DogAtLedge(const A: TDoomActor): Boolean;
var
  D, AX, AY: Single;
  S: Integer;
begin
  Result := false;
  if (A.Info^.Num <> 888) or not FSmartMoves then Exit;
  D := Sqrt(Sqr(Player.X - A.DoomX) + Sqr(Player.Y - A.DoomY));
  if (D < 1) or (D >= 144) then Exit;
  AX := A.DoomX + (Player.X - A.DoomX) / D * 16;
  AY := A.DoomY + (Player.Y - A.DoomY) / D * 16;
  S := FMap.SectorAt(AX, AY);
  Result := (S >= 0) and (FMap.FloorAt(S, AX, AY) < A.DoomZ - 24) and
    (FMap.FloorAt(S, AX, AY) >= A.DoomZ - 128);
end;

function TDoomWorld.TicFriend(const A: TDoomActor): Boolean;
var
  Reason: String;
begin
  Result := false;
  if (A.Target <> nil) and not TargetAlive(A) then A.Target := nil;
  if (A.Target = nil) and ((FTic + A.MapFlags) mod 10 = 0) then
  begin
    A.Target := FindEnemyFor(A);
    if A.Target <> nil then
    begin
      WritelnLog('Friend', '%s at (%.0f, %.0f) goes for %s', [A.Info^.Sprite, A.DoomX, A.DoomY,
        A.Target.Info^.Sprite]);
      A.Awake := true;
      A.Threshold := 0;
    end;
  end;
  if A.Target <> nil then
  begin
    if A.State = asIdle then
    begin
      A.State := asChase;
      PlayMove(A);
    end;
    Exit;
  end;
  { No enemy: wake on seeing the player, then keep near them. }
  if not A.Awake then
  begin
    if ((FTic + A.MapFlags) mod 10 = 0) and MonsterLook(A, Reason) then
    begin
      A.Awake := true;
      WritelnLog('Friend', '%s at (%.0f, %.0f) follows the player', [A.Info^.Sprite, A.DoomX, A.DoomY]);
    end;
    Exit(true);
  end;
  if (Sqrt(Sqr(Player.X - A.DoomX) + Sqr(Player.Y - A.DoomY)) < 128) and not DogAtLedge(A) then
  begin
    { Close enough: stand. }
    if A.State = asChase then
    begin
      A.State := asIdle;
      PlayInfoSeq(A, skIdle, true, A.Info^.IdleFrames, A.Info^.IdleTics);
    end;
    Exit(true);
  end;
  if A.State = asIdle then
  begin
    A.State := asChase;
    PlayMove(A);
  end;
end;

function TDoomWorld.InWater(const A: TDoomActor): Boolean;
begin
  Result := (A.Sector >= 0) and (A.Sector <= High(FMap.SectorFloors3D)) and
    (Length(FMap.SectorFloors3D[A.Sector]) > 0) and
    (FMap.WaterSlabAt(A.Sector, A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height / 2) >= 0);
end;

{ Falling in water (after GZDoom's P_ZMovement): an eighth of the
  gravity down to the sinking speed; a faster fall (a thing dropping in)
  loses an eighth of its speed a tic until it sinks at that speed. }
procedure TDoomWorld.WaterFall(const A: TDoomActor; const SinkSpeed: Single);
begin
  if A.VelZ < -SinkSpeed then
    A.VelZ := Min(-SinkSpeed, A.VelZ * (1 - WaterSinkFactor))
  else
    A.VelZ := Max(-SinkSpeed, A.VelZ - 1 / 8);
end;

procedure TDoomWorld.TicFloat(const A: TDoomActor);
const
  FloatSpeed = 4;
  Gravity = 1;
var
  Sec: Integer;
  TX, TY, TZ, TR, DX, DY, Dist, Delta, Floor, Top: Single;
begin
  Sec := A.Sector;
  Floor := FMap.FloorAtZ(Sec, A.DoomX, A.DoomY, SlabSideZ(A));
  Top := Max(Floor, FMap.CeilingAtZ(Sec, A.DoomX, A.DoomY, SlabSideZ(A)) - A.Info^.Height);
  if A.State in [asDying, asDead] then
  begin
    { P_KillMobj clears MF_NOGRAVITY except for lost souls: the corpse
      falls (P_ZMovement: -2 on the first tic, then 1 more per tic). }
    if A.Info^.Num <> 3006 then
    begin
      if InWater(A) then
        WaterFall(A, WaterSinkSpeed / 3)
      else
      if (A.Flags2 and Mbf21LowGravity) <> 0 then
        { MBF21's LOGRAV: an eighth of the gravity. }
        A.VelZ := A.VelZ - Gravity / 8
      else
      if A.VelZ = 0 then A.VelZ := -2 * Gravity else A.VelZ := A.VelZ - Gravity;
      A.DoomZ := A.DoomZ + A.VelZ;
      if A.DoomZ <= Floor then
        A.VelZ := 0;
    end;
  end else
  if A.InFloat then
    A.InFloat := false
  else
  if (A.State in [asChase, asAttack, asPain]) and not A.Charging and
     ((A.Target <> nil) or not Player.Dead) then
  begin
    { P_ZMovement: float towards the target's height only when it is
      steeper than 1:3 away, so far flyers keep their altitude. }
    TargetPosition(A, TX, TY, TZ, TR);
    DX := Abs(TX - A.DoomX);
    DY := Abs(TY - A.DoomY);
    Dist := DX + DY - Min(DX, DY) / 2; { P_AproxDistance }
    Delta := TZ + A.Info^.Height / 2 - A.DoomZ;
    if (Delta < 0) and (Dist < -Delta * 3) then
      A.DoomZ := A.DoomZ - FloatSpeed
    else if (Delta > 0) and (Dist < Delta * 3) then
      A.DoomZ := A.DoomZ + FloatSpeed;
  end;
  A.DoomZ := Clamped(A.DoomZ, Floor, Top);
end;

{ P_DamageMobj's thrust: away from the inflictor by damage * 12.5 / mass,
  and a small hit that kills a target standing over 64 units above the
  inflictor sometimes throws it forward instead (four times as hard). }
procedure TDoomWorld.AddThrust(const TX, TY, TZ: Single; const Mass, Damage, Health: Integer;
  const FX, FY, FZ: Single; var VX, VY: Single);
var
  Ang, T: Single;
begin
  Ang := ArcTan2(TY - FY, TX - FX);
  T := Damage * 12.5 / Max(1, Mass);
  if (Damage < 40) and (Damage > Health) and (TZ - FZ > 64) and (Random(2) = 1) then
  begin
    Ang := Ang + Pi;
    T := T * 4;
  end;
  VX := VX + T * Cos(Ang);
  VY := VY + T * Sin(Ang);
end;

procedure TDoomWorld.TicPush(const A: TDoomActor);
var
  VX, VY, OldX, OldY: Single;
  Steps, I, Blocked: Integer;
begin
  VX := Clamped(A.VelX, -MaxMove, MaxMove);
  VY := Clamped(A.VelY, -MaxMove, MaxMove);
  { Big moves go in two halves so thin walls still block them. }
  if (Abs(VX) > MaxMove / 2) or (Abs(VY) > MaxMove / 2) then Steps := 2 else Steps := 1;
  for I := 1 to Steps do
  begin
    OldX := A.DoomX;
    OldY := A.DoomY;
    if not TryMove2D(A, A.DoomX + VX / Steps, A.DoomY + VY / Steps, Blocked) then
    begin
      A.VelX := 0;
      A.VelY := 0;
      Exit;
    end;
    if (A.Info^.Kind = tkMonster) and not (A.State in [asDying, asDead]) then
      MonsterCrossLines(A, OldX, OldY);
  end;
  { No friction in the air: a flyer knocked back drifts until it hits a wall. }
  if (A.Sector >= 0) and (A.DoomZ > FMap.FloorAtZ(A.Sector, A.DoomX, A.DoomY, SlabSideZ(A))) then Exit;
  if (Abs(A.VelX) < StopSpeed) and (Abs(A.VelY) < StopSpeed) then
  begin
    A.VelX := 0;
    A.VelY := 0;
  end else
  begin
    A.VelX := A.VelX * FrictionAt(A.Sector);
    A.VelY := A.VelY * FrictionAt(A.Sector);
  end;
end;

procedure TDoomWorld.UpdateWaterView(const EyeZ: Single);
var
  H, Region, Slab, K, C: Integer;
  Swim: Boolean;
  View: TWaterView;
  Name: String;
  Tint: TVector3;
  Amount: Single;
begin
  View := wvNormal;
  Name := '';
  H := -1;
  if (Player.Sector >= 0) and (Player.Sector <= High(FMap.HeightSec)) then
    H := FMap.HeightSec[Player.Sector];
  if H >= 0 then
  begin
    if EyeZ <= FMap.Sectors[H].FloorHeight then
      View := wvUnder
    else if EyeZ >= FMap.Sectors[H].CeilingHeight then
      View := wvAbove;
    case View of
      wvUnder: Region := 0;
      wvAbove: Region := 2;
      else Region := 1;
    end;
    Name := FMap.WaterColormaps[Player.Sector][Region];
  end;
  { A swimmable 3D floor: the view tinted while the eye is in it, the
    player swimming while the body is. }
  Slab := -1;
  if (H < 0) and (Player.Sector >= 0) then
    Slab := FMap.WaterSlabAt(Player.Sector, Player.X, Player.Y, EyeZ);
  { Swimming while the feet are in it; the view keeps them a little
    under the surface (SwimSurface), so the player floats there. }
  K := -1;
  { Once swimming, a frame's step above the clamped float height still
    counts as in the water. }
  if Player.Sector >= 0 then
  begin
    K := FMap.WaterSlabAt(Player.Sector, Player.X, Player.Y, Player.Z + 4);
    if (K < 0) and FSwimming then
      K := FMap.WaterSlabAt(Player.Sector, Player.X, Player.Y, Player.Z - 8);
  end;
  Swim := K >= 0;
  if Swim then FSwimSurface := FMap.SlabTop(K, Player.X, Player.Y);
  if Swim <> FSwimming then
  begin
    FSwimming := Swim;
    if Swim then
      WritelnLog('Water', 'Swimming (sector %d, z %.1f, eye %.1f)', [Player.Sector, Player.Z, EyeZ])
    else
      WritelnLog('Water', 'Out of the water (sector %d, z %.1f, eye %.1f)', [Player.Sector, Player.Z, EyeZ]);
  end;
  if (Slab >= 0) <> (FWaterSlab >= 0) then
  begin
    if Slab >= 0 then
    begin
      { The water's colour: the control sector's fog colour, else its
        light colour, else a sea blue. }
      C := FMap.Floors3D[Slab].Control;
      if FMap.Sectors[C].HasFade then
        FColormapTint := Vector4(FMap.Sectors[C].FadeColor, 0.45)
      else if FMap.Sectors[C].HasColor then
        FColormapTint := Vector4(FMap.Sectors[C].LightColor, 0.45)
      else
        FColormapTint := Vector4(0.1, 0.25, 0.55, 0.45);
      WritelnLog('Water', 'View in a swimmable 3D floor (sector %d, control %d), tint %s', [Player.Sector,
        C, FColormapTint.ToString]);
      FColormapName := '3D water';
    end else
    begin
      FColormapName := '';
      FColormapTint := Vector4(0, 0, 0, 0);
    end;
  end;
  FWaterSlab := Slab;
  if Slab >= 0 then Exit;
  if View <> FGeometry.WaterView then
    WritelnLog('Water', 'View %s (sector %d, control %d)', [WaterViewNames[View], Player.Sector, H]);
  FGeometry.WaterView := View;
  if Name <> FColormapName then
  begin
    FColormapName := Name;
    FColormapTint := Vector4(0, 0, 0, 0);
    if (Name <> '') and FWad.ColormapTint(Name, Tint, Amount) then
      FColormapTint := Vector4(Tint, Amount);
    WritelnLog('Water', 'Colormap %s: tint %s', [Name, FColormapTint.ToString]);
  end;
end;

procedure TDoomWorld.TicScrollers;
var
  I: Integer;
  H: Single;
  Amount: TVector2;
begin
  if Length(FMap.DynScrollers) = 0 then Exit;
  for I := 0 to High(FMap.CarryNow) do
    FMap.CarryNow[I] := TVector2.Zero;
  for I := 0 to High(FMap.DynScrollers) do
  begin
    Amount := FMap.DynScrollers[I].Rate;
    if FMap.DynScrollers[I].Control >= 0 then
    begin
      H := FMap.Sectors[FMap.DynScrollers[I].Control].FloorHeight +
        FMap.Sectors[FMap.DynScrollers[I].Control].CeilingHeight;
      Amount := Amount * (H - FMap.DynScrollers[I].LastHeight);
      FMap.DynScrollers[I].LastHeight := H;
    end;
    if FMap.DynScrollers[I].Accel then
    begin
      Amount := Amount + FMap.DynScrollers[I].Velocity;
      FMap.DynScrollers[I].Velocity := Amount;
    end;
    if Amount.IsPerfectlyZero then Continue;
    case FMap.DynScrollers[I].Target of
      stSide: FMap.SideOffset[FMap.DynScrollers[I].Index] := FMap.SideOffset[FMap.DynScrollers[I].Index] + Amount;
      stFloor: FMap.FloorOffset[FMap.DynScrollers[I].Index] := FMap.FloorOffset[FMap.DynScrollers[I].Index] + Amount;
      stCeiling: FMap.CeilingOffset[FMap.DynScrollers[I].Index] := FMap.CeilingOffset[FMap.DynScrollers[I].Index] + Amount;
      stCarry: FMap.CarryNow[FMap.DynScrollers[I].Index] := FMap.CarryNow[FMap.DynScrollers[I].Index] + Amount;
    end;
  end;
end;

procedure TDoomWorld.TicCarry;
var
  A: TDoomActor;
  Sec: Integer;
  C: TVector2;
begin
  if FMap.CarryingFloors = 0 then Exit;
  Sec := FMap.SectorAt(Player.X, Player.Y);
  if (Sec >= 0) and not Player.Dead and (Player.Z <= FMap.FloorAt(Sec, Player.X, Player.Y) + 1) then
  begin
    C := FMap.Carry[Sec] + FMap.CarryNow[Sec];
    PlayerPushVX := PlayerPushVX + C.X;
    PlayerPushVY := PlayerPushVY + C.Y;
  end;
  { Monsters (and their corpses) and barrels: the things that have
    momentum here (TicPush). }
  for A in FActors do
  begin
    if A.Removed or (A.Sector < 0) or (A.State in [asMissile, asEffect]) or A.Charging then Continue;
    if not ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) then Continue;
    C := FMap.Carry[A.Sector] + FMap.CarryNow[A.Sector];
    if C.IsPerfectlyZero or (A.DoomZ > FMap.Sectors[A.Sector].FloorHeight + 1) then Continue;
    A.VelX := A.VelX + C.X;
    A.VelY := A.VelY + C.Y;
  end;
end;

function TDoomWorld.HasFriction(const Sec: Integer): Boolean;
begin
  Result := (Sec >= 0) and (((FMap.Sectors[Sec].Special and SectorFrictionBit) <> 0) or
    ((Sec < Length(FTerrainFriction)) and FTerrainFriction[Sec]));
end;

function TDoomWorld.FrictionAt(const Sec: Integer): Single;
begin
  if HasFriction(Sec) then
    Result := FMap.Friction[Sec]
  else
    Result := Friction;
end;

function TDoomWorld.PlayerMoveFactor: Single;
var
  Sec: Integer;
  F: Single;
begin
  Result := 1;
  if FMap = nil then Exit;
  Sec := FMap.SectorAt(Player.X, Player.Y);
  if (Sec < 0) or not HasFriction(Sec) or
     (Player.Z > FMap.FloorAt(Sec, Player.X, Player.Y) + 1) then Exit;
  F := FMap.Friction[Sec];
  if F > Friction then
    { Ice: the thrust is smaller, the slide (TicPlayerPush) makes up the
      rest of Boom's top speed. }
    Result := FMap.MoveFactor[Sec]
  else
    { Mud: Boom's top speed (thrust over friction), with MBF's faster
      thrust once moving (up to 8x), never below a crawl. }
    Result := Max(0.15, Min(1, 8 * FMap.MoveFactor[Sec] * (1 - Friction) / Max(0.01, 1 - F)));
end;

procedure TDoomWorld.TicPushers;
var
  P: TDoomPusher;
  A: TDoomActor;
  OnFloor: Boolean;
  Sec: Integer;
  DX, DY, Dist, Speed: Single;

  { Wind and current: what they give a thing in their sector. }
  procedure SectorPush(const OnTheFloor: Boolean; var VX, VY: Single);
  begin
    if P.Kind = pkWind then
    begin
      if OnTheFloor then
      begin
        VX := VX + P.X / 2;
        VY := VY + P.Y / 2;
      end else
      begin
        VX := VX + P.X;
        VY := VY + P.Y;
      end;
    end else
    if OnTheFloor then
    begin
      VX := VX + P.X;
      VY := VY + P.Y;
    end;
  end;

  { A point pusher: (Strength - distance / 2) / 256 a tic, away from the
    source (pull: towards it), when the thing is within Radius and seen. }
  function PointSpeed(const X, Y: Single; out UX, UY: Single): Boolean;
  begin
    Result := false;
    DX := X - P.SourceX;
    DY := Y - P.SourceY;
    Dist := Sqrt(Sqr(DX) + Sqr(DY));
    if (Dist > P.Radius) or (Dist < 1) then Exit;
    Speed := (P.Strength - Dist / 2) / 256;
    if Speed <= 0 then Exit;
    if not SightClear(P.SourceX, P.SourceY, X, Y) then Exit;
    if P.Kind = pkPull then Speed := -Speed;
    UX := DX / Dist * Speed;
    UY := DY / Dist * Speed;
    Result := true;
  end;

var
  UX, UY: Single;
begin
  for P in FMap.Pushers do
  begin
    { Only while the sector type has Boom's push bit. }
    if (FMap.Sectors[P.Sector].Special and SectorPushBit) = 0 then Continue;
    if P.Kind in [pkWind, pkCurrent] then
    begin
      Sec := FMap.SectorAt(Player.X, Player.Y);
      if (Sec = P.Sector) and not Player.Dead then
        SectorPush(Player.Z <= FMap.Sectors[Sec].FloorHeight + 1, PlayerPushVX, PlayerPushVY);
      for A in FActors do
      begin
        if A.Removed or (A.Sector <> P.Sector) or (A.State in [asMissile, asEffect]) or A.Charging then Continue;
        if not ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) then Continue;
        OnFloor := A.DoomZ <= FMap.Sectors[A.Sector].FloorHeight + 1;
        SectorPush(OnFloor, A.VelX, A.VelY);
      end;
    end else
    begin
      if (not Player.Dead) and PointSpeed(Player.X, Player.Y, UX, UY) then
      begin
        PlayerPushVX := PlayerPushVX + UX;
        PlayerPushVY := PlayerPushVY + UY;
      end;
      for A in FActors do
      begin
        if A.Removed or (A.State in [asMissile, asEffect]) or A.Charging then Continue;
        if not ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) then Continue;
        if PointSpeed(A.DoomX, A.DoomY, UX, UY) then
        begin
          A.VelX := A.VelX + UX;
          A.VelY := A.VelY + UY;
        end;
      end;
    end;
  end;
end;

procedure TDoomWorld.TicPlayerPush;
var
  Sec: Integer;
  F: Single;
begin
  { Boom ice: the walk feeds the momentum (the part of Boom's top speed
    the smaller thrust does not give), which then slides on. }
  Sec := FMap.SectorAt(Player.X, Player.Y);
  F := FrictionAt(Sec);
  if (F > Friction) and (Sec >= 0) and (Player.Z <= FMap.FloorAt(Sec, Player.X, Player.Y) + 1) and not Player.Dead then
  begin
    PlayerPushVX := PlayerPushVX + PlayerWalkVX * (1 - Friction - (1 - F));
    PlayerPushVY := PlayerPushVY + PlayerWalkVY * (1 - Friction - (1 - F));
  end;
  if (PlayerPushVX = 0) and (PlayerPushVY = 0) then Exit;
  PlayerPushVX := Clamped(PlayerPushVX, -MaxMove, MaxMove);
  PlayerPushVY := Clamped(PlayerPushVY, -MaxMove, MaxMove);
  PlayerPushDX := PlayerPushDX + PlayerPushVX;
  PlayerPushDY := PlayerPushDY + PlayerPushVY;
  Sec := FMap.SectorAt(Player.X, Player.Y);
  if (Sec >= 0) and (Player.Z > FMap.FloorAt(Sec, Player.X, Player.Y) + 1) then Exit;
  if (Abs(PlayerPushVX) < StopSpeed) and (Abs(PlayerPushVY) < StopSpeed) then
  begin
    PlayerPushVX := 0;
    PlayerPushVY := 0;
  end else
  begin
    PlayerPushVX := PlayerPushVX * F;
    PlayerPushVY := PlayerPushVY * F;
  end;
end;

var
  GhostInfo: TThingInfo;

procedure TDoomWorld.SetGhost(const Track: TGhostTrack);
var
  Last: TGhostPoint;
begin
  ClearGhost;
  if (FMap = nil) or (Length(Track.Points) = 0) then Exit;
  GhostInfo := Default(TThingInfo);
  GhostInfo.Num := -1;
  GhostInfo.Sprite := 'PLAY';
  GhostInfo.Kind := tkDecoration;
  GhostInfo.Radius := 16;
  GhostInfo.Height := 56;
  GhostInfo.IdleFrames := 'A';
  GhostInfo.IdleTics := 1;
  GhostInfo.MoveFrames := 'ABCD';
  GhostInfo.Health := 100;
  GhostInfo.Translucent := true;
  GhostInfo.Mobj := -1;
  FGhostTrack := Track;
  FGhostIndex := 0;
  FGhostMoving := false;
  FGhostFinished := false;
  FGhost := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @GhostInfo);
  FGhost.Name := 'Ghost';
  FThingsGroup.Add(FGhost);
  Last := Track.Points[High(Track.Points)];
  if Track.FinishTic >= 0 then
    WritelnLog('Ghost', 'Racing a ghost on %s: %d points, it finishes at tic %d (%d:%2.2d) at %d %d', [FMap.Name,
      Length(Track.Points), Track.FinishTic, Track.FinishTic div TicRate div 60, Track.FinishTic div TicRate mod 60,
      Round(Last.X), Round(Last.Y)])
  else
    WritelnLog('Ghost', 'Racing a ghost on %s: %d points to tic %d, it does not finish', [FMap.Name,
      Length(Track.Points), Last.Tic]);
  TicGhost(0);
end;

procedure TDoomWorld.ClearGhost;
begin
  if FGhost = nil then Exit;
  if FGhost.Parent <> nil then FGhost.Parent.Remove(FGhost);
  FreeAndNil(FGhost);
  FGhostTrack := Default(TGhostTrack);
end;

procedure TDoomWorld.TicGhost(const Steps: Integer);
var
  I, Sec: Integer;
  P: TGhostPoint;
  Moving: Boolean;
begin
  { The frame the recording was in at this tic (a point holds from its
    tic until the next one's). }
  if FGhostIndex > High(FGhostTrack.Points) then FGhostIndex := 0;
  while (FGhostIndex > 0) and (FGhostTrack.Points[FGhostIndex].Tic > FTic) do
    Dec(FGhostIndex);
  while (FGhostIndex < High(FGhostTrack.Points)) and (FGhostTrack.Points[FGhostIndex + 1].Tic <= FTic) do
    Inc(FGhostIndex);
  P := FGhostTrack.Points[FGhostIndex];
  Moving := (FGhostIndex < High(FGhostTrack.Points)) and
    ((Abs(FGhostTrack.Points[FGhostIndex + 1].X - P.X) > 0.5) or (Abs(FGhostTrack.Points[FGhostIndex + 1].Y - P.Y) > 0.5));
  if Moving <> FGhostMoving then
  begin
    FGhostMoving := Moving;
    if Moving then
      FGhost.PlaySequence(GhostInfo.MoveFrames, 4, true)
    else
      FGhost.PlaySequence(GhostInfo.IdleFrames, 1, true);
  end;
  for I := 1 to Steps do
    FGhost.AnimateTic;
  FGhost.DoomX := P.X;
  FGhost.DoomY := P.Y;
  FGhost.DoomZ := P.Z;
  FGhost.Angle := P.Angle;
  Sec := FMap.SectorAt(P.X, P.Y);
  if Sec >= 0 then
  begin
    FGhost.Sector := Sec;
    LightActor(FGhost, Sec);
  end;
  FGhost.UpdateRotation(Player.X, Player.Y);
  FGhost.UpdateTransform;
  if (not FGhostFinished) and (FGhostTrack.FinishTic >= 0) and (FTic >= FGhostTrack.FinishTic) then
  begin
    FGhostFinished := true;
    WritelnLog('Ghost', 'The ghost finished %s at tic %d', [FMap.Name, FGhostTrack.FinishTic]);
    ShowMessage(Format('The ghost finished in %d:%2.2d', [FGhostTrack.FinishTic div TicRate div 60,
      FGhostTrack.FinishTic div TicRate mod 60]));
  end;
end;

function TDoomWorld.SpawnMonster(const TypeNum: Integer; const X, Y, Z: Single): TDoomActor;
var
  Info: PThingInfo;
  Sec: Integer;
begin
  Result := nil;
  Info := FindThingInfo(TypeNum);
  if Info = nil then Exit;
  Sec := FMap.SectorAt(X, Y);
  if Sec < 0 then Exit;
  Result := TDoomActor.Create(nil, FGraphics, FSpriteBatch, Info);
  Result.DoomX := X;
  Result.DoomY := Y;
  Result.DoomZ := Z;
  Result.SpawnX := X;
  Result.SpawnY := Y;
  Result.Sector := Sec;
  Result.Awake := true;
  LightActor(Result, Sec);
  Result.UpdateTransform;
  FActors.Add(Result);
  FThingsGroup.Add(Result);
end;

{ A_SkullAttack: fly at the target's middle at 20 units per tic. }
procedure TDoomWorld.StartSkullCharge(const A: TDoomActor);
const
  SkullSpeed = 20;
var
  TX, TY, TZ, TR, DX, DY, Dist: Single;
  TargetHeight: Single;
begin
  TargetPosition(A, TX, TY, TZ, TR);
  if A.Target = nil then TargetHeight := PlayerHeight else TargetHeight := A.Target.Info^.Height;
  DX := TX - A.DoomX;
  DY := TY - A.DoomY;
  Dist := Sqrt(DX * DX + DY * DY);
  if Dist < 1 then Dist := 1;
  A.Angle := RadToDeg(ArcTan2(DY, DX));
  A.VelX := DX / Dist * SkullSpeed;
  A.VelY := DY / Dist * SkullSpeed;
  A.VelZ := ((TZ + TargetHeight / 2) - A.DoomZ) / Max(1, Dist / SkullSpeed);
  A.Charging := true;
  A.ChargeTics := 3 * TicRate;
  A.State := asAttack;
  A.PlaySequence('CD', 4, true);
  if A.Info^.AttackSound <> '' then FSounds.PlayAt(A.Info^.AttackSound, A);
end;

procedure TDoomWorld.StopSkullCharge(const A: TDoomActor);
begin
  A.Charging := false;
  A.VelX := 0; A.VelY := 0; A.VelZ := 0;
  if A.State = asAttack then
  begin
    A.State := asChase;
    PlayMove(A);
  end;
  A.ReactionTics := 10 + Random1(20);
end;

procedure TDoomWorld.TicCharge(const A: TDoomActor);
var
  NX, NY, NZ, OldZ, R: Single;
  O: TDoomActor;
  Blocked, Sec: Integer;
begin
  Dec(A.ChargeTics);
  if A.ChargeTics <= 0 then
  begin
    StopSkullCharge(A);
    Exit;
  end;
  R := A.Info^.Radius;
  NX := A.DoomX + A.VelX;
  NY := A.DoomY + A.VelY;
  NZ := A.DoomZ + A.VelZ;

  { PIT_CheckThing with MF_SKULLFLY: slam into whatever is hit. }
  if (not Player.Dead) and (Abs(Player.X - NX) < PlayerRadius + R) and (Abs(Player.Y - NY) < PlayerRadius + R) and
     (NZ < Player.Z + PlayerHeight) and (NZ + A.Info^.Height > Player.Z) then
  begin
    DamagePlayer(Dice(A.Info^.DamageDice, A.Info^.DamageFaces), A);
    StopSkullCharge(A);
    Exit;
  end;
  for O in FActors do
    if (O <> A) and (not O.Removed) and O.Collides and (O.State in [asIdle, asChase, asAttack, asPain]) and
       ((O.Info^.Kind = tkMonster) or (O.Info^.Num = 2035)) and
       (Abs(O.DoomX - NX) < O.Info^.Radius + R) and (Abs(O.DoomY - NY) < O.Info^.Radius + R) and
       (NZ < O.DoomZ + O.Info^.Height) and (NZ + A.Info^.Height > O.DoomZ) then
    begin
      DamageActor(O, Dice(A.Info^.DamageDice, A.Info^.DamageFaces), NX, NY, NZ + 8, A, false,
        true, A.DoomX, A.DoomY, A.DoomZ);
      StopSkullCharge(A);
      Exit;
    end;

  { Walls stop it (P_TryMove fails: P_SlideMove is not used for skulls). }
  OldZ := A.DoomZ;
  A.DoomZ := NZ;
  if not TryMove2D(A, NX, NY, Blocked) then
  begin
    A.DoomZ := OldZ;
    StopSkullCharge(A);
    Exit;
  end;
  { Floors and ceilings: P_ZMovement bounces a flying skull. }
  Sec := A.Sector;
  if Sec >= 0 then
  begin
    if A.DoomZ < FMap.FloorAtZ(Sec, A.DoomX, A.DoomY, OldZ + A.Info^.Height / 2) then
    begin
      A.DoomZ := FMap.FloorAtZ(Sec, A.DoomX, A.DoomY, OldZ + A.Info^.Height / 2);
      A.VelZ := -A.VelZ;
    end else if A.DoomZ + A.Info^.Height > FMap.CeilingAtZ(Sec, A.DoomX, A.DoomY, OldZ + A.Info^.Height / 2) then
    begin
      A.DoomZ := FMap.CeilingAtZ(Sec, A.DoomX, A.DoomY, OldZ + A.Info^.Height / 2) - A.Info^.Height;
      A.VelZ := -A.VelZ;
    end;
  end;
end;

{ A_PainShootSkull: spawn a lost soul in front and send it at the target. }
procedure TDoomWorld.PainShootSkull(const A: TDoomActor; const AngleDeg: Single);
var
  O, S: TDoomActor;
  Count, Blocked: Integer;
  Prestep, X, Y: Single;
  SkullInfo: PThingInfo;
begin
  { Doom refuses when more than 20 lost souls are on the level. }
  Count := 0;
  for O in FActors do
    if (O.Info^.Num = 3006) and (not O.Removed) and (O.State in [asIdle, asChase, asAttack, asPain]) then
      Inc(Count);
  if Count > 20 then Exit;
  SkullInfo := FindThingInfo(3006);
  if SkullInfo = nil then Exit;
  Prestep := 4 + 3 * (A.Info^.Radius + SkullInfo^.Radius) / 2;
  X := A.DoomX + Cos(DegToRad(AngleDeg)) * Prestep;
  Y := A.DoomY + Sin(DegToRad(AngleDeg)) * Prestep;
  { Vanilla can spawn souls through walls; we refuse instead. }
  if not SightClear(A.DoomX, A.DoomY, X, Y) then Exit;
  S := SpawnMonster(3006, A.DoomX, A.DoomY, A.DoomZ + 8);
  if S = nil then Exit;
  S.Target := A.Target;
  S.Angle := AngleDeg;
  if not TryMove2D(S, X, Y, Blocked) then
  begin
    { No room: the new soul dies at once, like P_DamageMobj(newmobj, 10000). }
    WritelnLog('PainSkull', 'lost soul spawned into a blocked spot, killed');
    DamageActor(S, 10000, S.DoomX, S.DoomY, S.DoomZ + 8, nil, false);
    Exit;
  end;
  S.DoomZ := A.DoomZ + 8;
  WritelnLog('PainSkull', 'Pain Elemental spits a lost soul (%d alive)', [Count + 1]);
  StartSkullCharge(S);
end;

function TDoomWorld.SpawnEffectAt(const Kind: TEffectKind; const X, Y, Z: Single; const Tics: Integer): TDoomActor;
begin
  Result := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[Kind]);
  Result.State := asEffect;
  Result.Bright := true;
  Result.DoomX := X; Result.DoomY := Y; Result.DoomZ := Z;
  Result.Sector := FMap.SectorAt(X, Y);
  Result.Collides := false; Result.Pickable := false;
  Result.SetLight(255);
  Result.PlaySequence(EffectInfos[Kind].IdleFrames, Tics, false);
  Result.UpdateTransform;
  FActors.Add(Result);
  FThingsGroup.Add(Result);
end;

{ Icon of Sin (p_enemy.c A_BrainAwake / A_BrainSpit / A_SpawnFly /
  A_BrainScream / A_BrainDie). The shooter (89) and the spawn spots (87) are
  hidden actors. A woken shooter waits 181 tics, then every 150 tics spits a
  cube at the next spot in turn; the cube flies through walls and, when it
  arrives, becomes fire and a random monster that telefrags whatever stands
  there. Killing the brain (88) sets off explosions and ends the level. }
procedure TDoomWorld.BrainAwake(const A: TDoomActor);
var
  O: TDoomActor;
  N: Integer;
begin
  A.Awake := true;
  A.ReactionTics := 181;
  N := 0;
  for O in FActors do
    if O.Info^.Num = 87 then Inc(N);
  FSounds.Play('DSBOSSIT');
  WritelnLog('BrainAwake', 'Icon of Sin awake, %d spawn spots', [N]);
end;

procedure TDoomWorld.TicBrainShooter(const A: TDoomActor);
begin
  if not A.Awake then
  begin
    { A_Look: sight wakes it too. }
    if ((FTic + 5) mod 10 = 0) and not Player.Dead and SightToPlayer(A) then
      BrainAwake(A);
    Exit;
  end;
  if FBrainDeathTics > 0 then Exit;
  Dec(A.ReactionTics);
  if A.ReactionTics > 0 then Exit;
  A.ReactionTics := 150;
  BrainSpit(A);
end;

procedure TDoomWorld.BrainSpit(const A: TDoomActor);
var
  O, Targ, Cube: TDoomActor;
  Spots: array of TDoomActor;
  DX, DY, DZ, Dist, Speed: Single;
begin
  { On the two easy skills only every other spit happens. }
  FBrainEasy := not FBrainEasy;
  if (Skill <= 1) and not FBrainEasy then Exit;
  Spots := nil;
  for O in FActors do
    if O.Info^.Num = 87 then
    begin
      SetLength(Spots, Length(Spots) + 1);
      Spots[High(Spots)] := O;
    end;
  if Length(Spots) = 0 then Exit;
  Targ := Spots[FBrainTargetIndex mod Length(Spots)];
  FBrainTargetIndex := (FBrainTargetIndex + 1) mod Length(Spots);

  Cube := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekSpawnShot]);
  Cube.State := asMissile;
  Cube.Bright := true;
  Cube.Shooter := A;
  Cube.Target := Targ;
  Cube.DoomX := A.DoomX;
  Cube.DoomY := A.DoomY;
  Cube.DoomZ := A.DoomZ + 32;
  Cube.Sector := A.Sector;
  { P_SpawnMissile: full speed horizontally, the height difference spread
    over the flight. }
  DX := Targ.DoomX - Cube.DoomX;
  DY := Targ.DoomY - Cube.DoomY;
  DZ := Targ.DoomZ - Cube.DoomZ;
  Dist := Max(1, Sqrt(DX * DX + DY * DY));
  Speed := EffectInfos[ekSpawnShot].Speed;
  Cube.VelX := DX / Dist * Speed;
  Cube.VelY := DY / Dist * Speed;
  Cube.VelZ := DZ / Max(1, Dist / Speed);
  Cube.Angle := RadToDeg(ArcTan2(DY, DX));
  Cube.ReactionTics := Max(1, Round(Dist / Speed));
  Cube.Collides := false;
  Cube.Pickable := false;
  Cube.SetLight(255);
  Cube.PlaySequence('ABCD', 3, true);
  Cube.UpdateTransform;
  FActors.Add(Cube);
  FThingsGroup.Add(Cube);
  FSounds.Play('DSBOSPIT');
  WritelnLog('BrainSpit', 'Cube to (%f, %f), %d tics', [Targ.DoomX, Targ.DoomY, Cube.ReactionTics]);
end;

procedure TDoomWorld.TicSpawnCube(const A: TDoomActor);
var
  X, Y, Z: Single;
  R, TypeNum, Sec: Integer;
  M, O: TDoomActor;
begin
  { MF_NOCLIP: straight through walls. }
  A.DoomX := A.DoomX + A.VelX;
  A.DoomY := A.DoomY + A.VelY;
  A.DoomZ := A.DoomZ + A.VelZ;
  Sec := FMap.SectorAt(A.DoomX, A.DoomY);
  if Sec >= 0 then A.Sector := Sec;
  { A_SpawnSound every fourth frame. }
  if A.ReactionTics mod 12 = 0 then FSounds.PlayAt('DSBOSCUB', A);
  Dec(A.ReactionTics);
  if A.ReactionTics > 0 then Exit;

  if A.Target <> nil then
  begin
    X := A.Target.DoomX;
    Y := A.Target.DoomY;
  end else
  begin
    X := A.DoomX;
    Y := A.DoomY;
  end;
  A.Removed := true;
  Sec := FMap.SectorAt(X, Y);
  if Sec < 0 then Exit;
  Z := FMap.FloorAt(Sec, X, Y);
  FSounds.PlayAt('DSTELEPT', SpawnEffectAt(ekSpawnFire, X, Y, Z, 4));

  { A_SpawnFly: the monster by P_Random. }
  R := Random(256);
  if R < 50 then TypeNum := 3001        { imp }
  else if R < 90 then TypeNum := 3002   { demon }
  else if R < 120 then TypeNum := 58    { spectre }
  else if R < 130 then TypeNum := 71    { pain elemental }
  else if R < 160 then TypeNum := 3005  { cacodemon }
  else if R < 162 then TypeNum := 64    { arch-vile }
  else if R < 172 then TypeNum := 66    { revenant }
  else if R < 192 then TypeNum := 68    { arachnotron }
  else if R < 222 then TypeNum := 67    { mancubus }
  else if R < 246 then TypeNum := 69    { hell knight }
  else TypeNum := 3003;                 { baron }
  M := SpawnMonster(TypeNum, X, Y, Z);
  if M = nil then Exit;
  M.Angle := RadToDeg(ArcTan2(Player.Y - Y, Player.X - X));
  M.UpdateTransform;
  { P_TeleportMove: on MAP30 monsters telefrag anything in the spot. }
  for O in FActors do
    if (O <> M) and (not O.Removed) and (O.Info^.Kind = tkMonster) and
       (O.State in [asIdle, asChase, asAttack, asPain]) and
       (Abs(O.DoomX - X) < O.Info^.Radius + M.Info^.Radius) and
       (Abs(O.DoomY - Y) < O.Info^.Radius + M.Info^.Radius) then
      DamageActor(O, 10000, O.DoomX, O.DoomY, O.DoomZ + 32, nil, false);
  if (not Player.Dead) and (Abs(Player.X - X) < PlayerRadius + M.Info^.Radius) and
     (Abs(Player.Y - Y) < PlayerRadius + M.Info^.Radius) then
    DamagePlayer(10000, M);
  WritelnLog('BrainSpawn', '%s at (%f, %f)', [M.Info^.Sprite, X, Y]);
end;

procedure TDoomWorld.StartBrainDeath(const A: TDoomActor);
var
  I: Integer;
begin
  { A_BrainScream: a row of explosions in front of the brain, the death
    scream at full volume; A_BrainDie (G_ExitLevel) 120 tics later. }
  FBrainX := A.DoomX;
  FBrainY := A.DoomY;
  FBrainDeathTics := 120;
  for I := 0 to (196 + 320) div 8 do
    SpawnEffectAt(ekBrainExplosion, FBrainX - 196 + I * 8, FBrainY - 320, 128 + Random(256) * 2, 4 + Random(10));
  FSounds.Play('DSBOSDTH');
  WritelnLog('BrainDeath', 'Icon of Sin killed, exit in %d tics', [FBrainDeathTics]);
end;

procedure TDoomWorld.TicBrainDeath;
begin
  { A_BrainExplode keeps the explosions coming. }
  if FTic mod 2 = 0 then
    SpawnEffectAt(ekBrainExplosion, FBrainX - 196 + Random(516), FBrainY - 320, 128 + Random(256) * 2, 10);
  Dec(FBrainDeathTics);
  if FBrainDeathTics = 0 then
  begin
    WritelnLog('BrainDeath', 'Level exit');
    FExitRequested := true;
  end;
end;

function TDoomWorld.SpawnFog(const X, Y, Z: Single; const Sec: Integer): TDoomActor;
begin
  Result := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekTeleFog]);
  Result.State := asEffect;
  Result.Bright := true;
  Result.DoomX := X; Result.DoomY := Y; Result.DoomZ := Z;
  Result.Sector := Sec;
  Result.Collides := false; Result.Pickable := false;
  Result.SetLight(255);
  Result.PlaySequence('ABABCDEFGHIJ', 6, false);
  Result.UpdateTransform;
  FActors.Add(Result);
  FThingsGroup.Add(Result);
  FSounds.PlayAt('DSTELEPT', Result);
end;

{ P_MobjThinker / P_NightmareRespawn: on Nightmare a corpse that has lain for
  12 seconds may come back at its map spot (teleport fog at both places),
  checked every 32 tics with a 4/256 chance. }
procedure TDoomWorld.NightmareRespawn(const A: TDoomActor);
var
  O, M: TDoomActor;
  Sec: Integer;
  Info: PThingInfo;
begin
  if Skill <> 4 then Exit;
  Inc(A.DeadTics);
  if A.DeadTics < 12 * TicRate then Exit;
  if (FTic and 31) <> 0 then Exit;
  if Random(256) > 4 then Exit;
  { Lost souls and Pain Elementals leave no corpse, the boss brain stays dead. }
  if (A.Info^.Num = 3006) or (A.Info^.Num = 71) or (A.Info^.Num = 88) then Exit;
  Info := A.Info;
  Sec := FMap.SectorAt(A.SpawnX, A.SpawnY);
  if Sec < 0 then Exit;
  { P_CheckPosition at the spawn spot. }
  for O in FActors do
    if (O <> A) and (not O.Removed) and O.Collides and
       (O.Info^.Kind in [tkMonster, tkDecoration]) and
       (Abs(O.DoomX - A.SpawnX) < O.Info^.Radius + Info^.Radius) and
       (Abs(O.DoomY - A.SpawnY) < O.Info^.Radius + Info^.Radius) then
      Exit;
  if (not Player.Dead) and (Abs(Player.X - A.SpawnX) < PlayerRadius + Info^.Radius) and
     (Abs(Player.Y - A.SpawnY) < PlayerRadius + Info^.Radius) then
    Exit;

  SpawnFog(A.DoomX, A.DoomY, A.DoomZ, A.Sector);
  SpawnFog(A.SpawnX, A.SpawnY, FMap.FloorAt(Sec, A.SpawnX, A.SpawnY), Sec);
  M := SpawnMonster(Info^.Num, A.SpawnX, A.SpawnY, FMap.FloorAt(Sec, A.SpawnX, A.SpawnY));
  if M = nil then Exit;
  M.Angle := A.SpawnAngle;
  M.SpawnAngle := A.SpawnAngle;
  M.MapFlags := A.MapFlags;
  { Like a freshly spawned monster: asleep until it sees the player. }
  M.Awake := false;
  M.ReactionTics := 0;
  M.UpdateTransform;
  A.Removed := true;
  WritelnLog('Respawn', '%s respawned at (%f, %f)', [Info^.Sprite, A.SpawnX, A.SpawnY]);
end;

function TDoomWorld.CanRaise(const Num: Integer): Boolean;
begin
  { Monsters without a raise state in info.c. }
  case Num of
    3006, 16, 7, 64, 72, 88: Result := false;
    else Result := true;
  end;
end;

{ A_VileChase: look for a corpse within reach whose spot is free. }
function TDoomWorld.VileTryRaise(const A: TDoomActor; const HealState, HealSound: Integer): Boolean;
var
  C, O: TDoomActor;
  Fits: Boolean;
  Reach: Single;
  Frames: String;
  I: Integer;
begin
  Result := false;
  for C in FActors do
  begin
    if (C.State <> asDead) or C.Removed or (C.Info^.Kind <> tkMonster) or not CanRaise(C.Info^.Num) then
      Continue;
    { Crushed gibs stay dead (vanilla raised them as the "ghost" bug). }
    if C.SpritePrefix = 'POL5' then Continue;
    Reach := C.Info^.Radius + A.Info^.Radius + A.Info^.Speed;
    if (Abs(C.DoomX - A.DoomX) > Reach) or (Abs(C.DoomY - A.DoomY) > Reach) then Continue;
    { The corpse must fit where it lies (P_CheckPosition). }
    Fits := true;
    for O in FActors do
      if (O <> C) and (O <> A) and (not O.Removed) and O.Collides and
         (O.Info^.Kind in [tkMonster, tkDecoration]) and
         (Abs(O.DoomX - C.DoomX) < O.Info^.Radius + C.Info^.Radius) and
         (Abs(O.DoomY - C.DoomY) < O.Info^.Radius + C.Info^.Radius) then
      begin
        Fits := false;
        Break;
      end;
    if Fits and (not Player.Dead) and (Abs(Player.X - C.DoomX) < PlayerRadius + C.Info^.Radius) and
       (Abs(Player.Y - C.DoomY) < PlayerRadius + C.Info^.Radius) then
      Fits := false;
    if not Fits then Continue;

    { Heal: the vile faces the corpse and plays its healing frames. }
    A.Angle := RadToDeg(ArcTan2(C.DoomY - A.DoomY, C.DoomX - A.DoomX));
    A.State := asAttack;
    A.AttackFired := true; { no fire attack this time }
    if HealState >= 0 then
    begin
      JumpToState(A, HealState, 'A_HealChase', false);
      if SoundName(HealSound) <> '' then FSounds.PlayAt(SoundName(HealSound), C);
    end else
    begin
      A.PlaySequence('[\]', 10, false);
      FSounds.PlayAt('DSSLOP', C);
    end;
    { The corpse comes back: death frames in reverse, full health. }
    C.Health := C.Info^.Health;
    C.Collides := C.Info^.Solid;
    C.Pickable := true;
    C.Target := nil;
    C.Awake := true;
    C.State := asPain;
    if Length(C.Info^.Seqs[skRaise].Tics) > 0 then
      C.PlayStates(C.Info^.Seqs[skRaise], false)
    else
    begin
      Frames := '';
      for I := Length(C.Info^.DeathFrames) downto 1 do
        Frames := Frames + C.Info^.DeathFrames[I];
      C.PlaySequence(Frames, 5, false);
    end;
    if A.Info^.Num = 64 then
      WritelnLog('Raise', 'Arch-vile raised %s', [C.Info^.Sprite])
    else
      WritelnLog('Raise', '%s raised %s', [A.Info^.Sprite, C.Info^.Sprite]);
    Exit(true);
  end;
end;

{ A_VileTarget: start the attack and light the fire on the target. }
procedure TDoomWorld.VileStartAttack(const A: TDoomActor);
var
  F: TDoomActor;
begin
  A.State := asAttack;
  PlayInfoSeq(A, skAttack, false, A.Info^.AttackFrames, 9);
  A.AttackFired := false;
  if A.Info^.AttackSound <> '' then FSounds.PlayAt(A.Info^.AttackSound, A);
  if A.Fire <> nil then A.Fire.Removed := true;
  F := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekVileFire]);
  F.State := asEffect;
  F.Bright := true;
  F.Shooter := A;
  F.Collides := false;
  F.Pickable := false;
  F.SetLight(255);
  F.PlaySequence('ABCDEFGH', 3, true);
  A.Fire := F;
  FollowVileFire(F);
  FActors.Add(F);
  FThingsGroup.Add(F);
  FSounds.PlayAt('DSFLAMST', F);
end;

{ A_Fire: keep the fire in front of the target while the vile attacks. }
procedure TDoomWorld.FollowVileFire(const F: TDoomActor);
var
  V: TDoomActor;
  TX, TY, TZ, TR, Facing: Single;
begin
  V := F.Shooter;
  if (V = nil) or V.Removed or (V.State <> asAttack) or (V.Fire <> F) then
  begin
    F.Removed := true;
    Exit;
  end;
  TargetPosition(V, TX, TY, TZ, TR);
  if V.Target = nil then Facing := Player.Angle else Facing := V.Target.Angle;
  F.DoomX := TX + Cos(DegToRad(Facing)) * 24;
  F.DoomY := TY + Sin(DegToRad(Facing)) * 24;
  F.DoomZ := TZ;
  F.Sector := FMap.SectorAt(F.DoomX, F.DoomY);
  F.UpdateTransform;
end;

{ A_VileAttack: if the vile still sees the target, blast it. }
procedure TDoomWorld.VileAttack(const A: TDoomActor);
var
  TX, TY, TZ, TR, FX, FY: Single;
begin
  if not TargetAlive(A) then Exit;
  TargetPosition(A, TX, TY, TZ, TR);
  if not SightToTarget(A) then Exit;
  FSounds.PlayAt('DSBAREXP', A);
  if A.Target = nil then
  begin
    DamagePlayer(20, A);
    { momz = 1000 / mass: the player flies up about 50 units. }
    PlayerKnockUp := PlayerKnockUp + 50;
  end else
    DamageActor(A.Target, 20, TX, TY, TZ + 32, A, false, true, A.DoomX, A.DoomY, A.DoomZ);
  { The fire moves between the vile and the target and explodes for 70. }
  FX := TX - Cos(DegToRad(A.Angle)) * 24;
  FY := TY - Sin(DegToRad(A.Angle)) * 24;
  if A.Fire <> nil then
  begin
    A.Fire.DoomX := FX;
    A.Fire.DoomY := FY;
    RadiusDamage(FX, FY, TZ, 70, 70, A.Fire);
  end else
    RadiusDamage(FX, FY, TZ, 70, 70, A);
  if A.Target = nil then
    WritelnLog('VileAttack', 'Arch-vile blast hits the player')
  else
    WritelnLog('VileAttack', 'Arch-vile blast hits %s', [A.Target.Info^.Sprite]);
end;

procedure TDoomWorld.DebugGod;
begin
  Player.GodMode := true;
end;

function TDoomWorld.FixedColormap: Integer;
begin
  Result := NoFixedColormap;
  if Player.InvulnerableTics > 0 then
  begin
    if (Player.InvulnerableTics > 4 * 32) or ((Player.InvulnerableTics and 8) <> 0) then
      Result := InverseColormap;
  end else
  if Player.LightAmpTics > 0 then
  begin
    if (Player.LightAmpTics > 4 * 32) or ((Player.LightAmpTics and 8) <> 0) then
      Result := 1;
  end;
end;

function TDoomWorld.DebugSpawn(const TypeNum: Integer; const Distance: Single): TDoomActor;
var
  X, Y: Single;
  Sec: Integer;
begin
  X := Player.X + Cos(DegToRad(Player.Angle)) * Distance;
  Y := Player.Y + Sin(DegToRad(Player.Angle)) * Distance;
  Sec := FMap.SectorAt(X, Y);
  if Sec < 0 then Exit(nil);
  Result := SpawnMonster(TypeNum, X, Y, FMap.FloorAt(Sec, X, Y));
  if Result <> nil then
  begin
    Result.Angle := Player.Angle + 180;
    WritelnLog('Spawn', '%s at %.0f %.0f', [Result.Info^.Sprite, X, Y]);
  end;
end;

procedure TDoomWorld.MonsterAttack(const A: TDoomActor);
var
  TX, TY, TZ, TR: Single;
begin
  { The attack is what the code pointer in the thing's missile (or melee)
    frames does, so a DeHackEd patch can give a monster another's attack. }
  case A.Info^.AttackAction of
    saSkullAttack:
      begin
        StartSkullCharge(A);
        Exit;
      end;
    saPainAttack:
      begin
        { A_PainAttack: spit a lost soul. }
        A.State := asAttack;
        PlayInfoSeq(A, skAttack, false, A.Info^.AttackFrames, 5);
        PainShootSkull(A, A.Angle);
        Exit;
      end;
    saVileAttack:
      begin
        VileStartAttack(A);
        Exit;
      end;
    saMonsterProjectile, saMonsterBulletAttack, saMonsterMeleeAttack:
      begin
        A.State := asAttack;
        PlayInfoSeq(A, skAttack, false, A.Info^.AttackFrames, 6);
        Mbf21Attack(A, A.Info^.AttackAction, A.Info^.AttackState);
        Exit;
      end;
    else ;
  end;
  A.State := asAttack;
  PlayInfoSeq(A, skAttack, false, A.Info^.AttackFrames, 6);
  case A.Info^.Attack of
    akMelee:
      begin
        if A.Info^.AttackSound <> '' then FSounds.PlayAt(A.Info^.AttackSound, A);
        TargetPosition(A, TX, TY, TZ, TR);
        if (Sqrt(Sqr(TX - A.DoomX) + Sqr(TY - A.DoomY)) < 64 + A.Info^.Radius) and SightToTarget(A) then
        begin
          if A.Target = nil then
            DamagePlayer(Dice(A.Info^.DamageDice, A.Info^.DamageFaces), A)
          else
            DamageActor(A.Target, Dice(A.Info^.DamageDice, A.Info^.DamageFaces),
              TX, TY, TZ + 32, A, false, true, A.DoomX, A.DoomY, A.DoomZ);
        end;
      end;
    akHitscan: MonsterHitscan(A);
    akMissile: SpawnMissile(A);
  end;
end;

{ The missile kind of a DeHackEd thing number (MBF21's projectile
  argument): the vanilla projectiles this port draws, the imp's ball for
  anything else. }
function MissileOfThing(const Thing: Integer): TEffectKind;
begin
  case Thing of
    7: Result := ekRevenantRocket;
    10: Result := ekFatShot;
    17: Result := ekBal7;
    33: Result := ekBal2;
    34: Result := ekRocket;
    35: Result := ekPlasmaBall;
    36: Result := ekBfgBall;
    37: Result := ekArachPlasma;
    else Result := ekBal1;
  end;
end;

{ MBF21's monster attacks, their numbers from state S's arguments
  (fixed point where MBF21 says so): A_MonsterProjectile (thing,
  angle, pitch, horizontal and vertical offset), A_MonsterBulletAttack
  (horizontal and vertical spread, bullets 1, damage base 3 and dice 5:
  base * 1..dice), A_MonsterMeleeAttack (damage base 3, dice 8, sound,
  range: the thing's melee range when 0). }
procedure TDoomWorld.Mbf21Attack(const A: TDoomActor; const Action: TStateAction; const S: Integer);
const
  Fixed = 65536;
var
  TX, TY, TZ, TR, TH, Aim, Ang, Slope, Dist, ShootZ, HX, HY, HZ, HSpread, VSpread, Range: Single;
  I, N, Base, Faces, Damage, Thing, Sound: Integer;
  HitActor: TDoomActor;
  HitPlayer, HitWall: Boolean;
begin
  TargetPosition(A, TX, TY, TZ, TR);
  Aim := RadToDeg(ArcTan2(TY - A.DoomY, TX - A.DoomX));
  A.Angle := Aim;
  case Action of
    saMonsterProjectile:
      begin
        Thing := StateArg(S, 0, 0);
        WritelnLog('Mbf21', '%s: A_MonsterProjectile, thing %d', [A.Info^.Sprite, Thing]);
        if Thing <= 0 then Exit;
        SpawnMissileOf(A, MissileOfThing(Thing), StateArg(S, 1, 0) / Fixed, StateArg(S, 2, 0) / Fixed,
          StateArg(S, 3, 0) / Fixed, StateArg(S, 4, 0) / Fixed);
      end;
    saMonsterBulletAttack:
      begin
        HSpread := StateArg(S, 0, 0) / Fixed;
        VSpread := StateArg(S, 1, 0) / Fixed;
        N := Max(1, StateArg(S, 2, 1));
        Base := StateArg(S, 3, 3);
        Faces := Max(1, StateArg(S, 4, 5));
        WritelnLog('Mbf21', '%s: A_MonsterBulletAttack, %d bullets of %d x 1..%d', [A.Info^.Sprite, N, Base, Faces]);
        if A.Info^.AttackSound <> '' then FSounds.PlayAt(A.Info^.AttackSound, A);
        if A.Target = nil then TH := PlayerHeight else TH := A.Target.Info^.Height;
        ShootZ := A.DoomZ + A.Info^.Height / 2 + 8;
        Dist := Max(1, Sqrt(Sqr(TX - A.DoomX) + Sqr(TY - A.DoomY)));
        if SightToTarget(A) then Slope := (TZ + TH / 2 - ShootZ) / Dist else Slope := 0;
        for I := 1 to N do
        begin
          Ang := Aim + (Random(256) - Random(256)) * HSpread / 255;
          TraceLineAttack(A, A.DoomX, A.DoomY, ShootZ, Ang,
            Slope + Tan(DegToRad((Random(256) - Random(256)) * VSpread / 255)), 2048,
            HitActor, HitPlayer, HitWall, HX, HY, HZ);
          Damage := Base * (Random(Faces) + 1);
          if HitPlayer then
            DamagePlayer(Damage, A)
          else if HitActor <> nil then
            DamageActor(HitActor, Damage, HX, HY, HZ, A, false, true, A.DoomX, A.DoomY, A.DoomZ)
          else if HitWall then
            SpawnPuff(HX, HY, HZ);
        end;
      end;
    saMonsterMeleeAttack:
      begin
        Base := StateArg(S, 0, 3);
        Faces := Max(1, StateArg(S, 1, 8));
        Sound := StateArg(S, 2, 0);
        Range := StateArg(S, 3, 0) / Fixed;
        if Range <= 0 then Range := A.Info^.MeleeRange;
        WritelnLog('Mbf21', '%s: A_MonsterMeleeAttack, %d x 1..%d within %.0f', [A.Info^.Sprite, Base, Faces, Range]);
        if (Sqrt(Sqr(TX - A.DoomX) + Sqr(TY - A.DoomY)) < Range + A.Info^.Radius) and SightToTarget(A) then
        begin
          if SoundName(Sound) <> '' then FSounds.PlayAt(SoundName(Sound), A);
          Damage := Base * (Random(Faces) + 1);
          if A.Target = nil then
            DamagePlayer(Damage, A)
          else
            DamageActor(A.Target, Damage, TX, TY, TZ + 32, A, false, true, A.DoomX, A.DoomY, A.DoomZ);
        end;
      end;
    else ;
  end;
end;

{ MBF21's per-frame code pointers, run as an actor enters the frame:
  A_SpawnObject (thing number, angle, forward / left / up offset,
  velocity forward / left / up; fixed point but the thing), A_RadiusDamage
  (damage, radius) and A_NoiseAlert (the target hears it). }
function TDoomWorld.OtherPosition(const A: TDoomActor; const OfTracer: Boolean; out X, Y, Z, H: Single;
  out Sec: Integer): Boolean;
var
  O: TDoomActor;
begin
  X := 0; Y := 0; Z := 0; H := 0; Sec := -1;
  if OfTracer then
  begin
    if not A.TracerSet then Exit(false);
    O := A.Tracer;
  end else
  begin
    if (A.Target = nil) and not A.Awake then Exit(false);
    O := A.Target;
  end;
  if O = nil then
  begin
    if Player.Dead then Exit(false);
    X := Player.X; Y := Player.Y; Z := Player.Z; H := PlayerHeight; Sec := Player.Sector;
  end else
  begin
    if O.Removed then Exit(false);
    X := O.DoomX; Y := O.DoomY; Z := O.DoomZ; H := O.Info^.Height; Sec := O.Sector;
  end;
  Result := true;
end;

procedure TDoomWorld.JumpToState(const A: TDoomActor; const S: Integer; const Why: String;
  const Classify: Boolean);
var
  Mo: TMobjDef;
  Stops: array of Integer;
  Seq: TFrameSeq;
  HasMobj: Boolean;
begin
  if (S < 0) or (S >= Length(States)) then Exit;
  if FJumpLogs < 1000 then
  begin
    Inc(FJumpLogs);
    WritelnLog('Mbf21', '%s: %s, to state %d', [A.Info^.Sprite, Why, S]);
  end;
  if S = 0 then
  begin
    { S_NULL: the thing is gone. }
    A.Removed := true;
    Exit;
  end;
  HasMobj := (A.Info^.Mobj >= 0) and (A.Info^.Mobj < Length(Mobjs));
  Mo := Default(TMobjDef);
  SetLength(Stops, 0);
  if HasMobj then
  begin
    Mo := Mobjs[A.Info^.Mobj];
    SetLength(Stops, 8);
    Stops[0] := Mo.Spawn; Stops[1] := Mo.See; Stops[2] := Mo.Pain; Stops[3] := Mo.Melee;
    Stops[4] := Mo.Missile; Stops[5] := Mo.Death; Stops[6] := Mo.XDeath; Stops[7] := Mo.RaiseState;
  end;
  if Classify and HasMobj and (A.Info^.Kind = tkMonster) and not (A.State in [asDying, asDead]) then
  begin
    { Into the attack: the attack itself (aimed, fired), like A_Chase's. }
    if A.Awake and (S > 0) and ((S = Mo.Missile) or ((Mo.Missile = 0) and (S = Mo.Melee))) then
    begin
      MonsterAttack(A);
      Exit;
    end;
    if A.Awake and ChainReaches(Mo.See, S, Stops) then
      A.State := asChase
    else if ChainReaches(Mo.Missile, S, Stops) or ChainReaches(Mo.Melee, S, Stops) then
    begin
      A.State := asAttack;
      A.AttackFired := true;
    end else
    if ChainReaches(Mo.Pain, S, Stops) then
      A.State := asPain;
  end;
  Seq := WalkStates(S, Stops);
  if Length(Seq.Tics) = 0 then Exit;
  A.PlayStates(Seq, false);
end;

procedure TDoomWorld.RipLog(const A: TDoomActor; const What: String);
begin
  if FJumpLogs < 1000 then
  begin
    Inc(FJumpLogs);
    WritelnLog('Mbf21', '%s rips through %s', [A.Info^.Sprite, What]);
  end;
end;

procedure TDoomWorld.PlayThingSound(const A: TDoomActor; const Sound: String);
begin
  if Sound = '' then Exit;
  if (A.Info^.Num in [7, 16]) or ((A.Flags2 and Mbf21FullVolumeSounds) <> 0) then
  begin
    FSounds.Play(Sound);
    if FJumpLogs < 1000 then
    begin
      Inc(FJumpLogs);
      WritelnLog('Sound', '%s: %s at full volume', [A.Info^.Sprite, Sound]);
    end;
  end else
    FSounds.PlayAt(Sound, A);
end;

procedure TDoomWorld.StartFlyFrames(const A: TDoomActor);
var
  K: TEffectKind;
begin
  A.FlyFramesStarted := true;
  for K := ekBal1 to ekBfgBall do
    if A.Info = @EffectInfos[K] then
    begin
      if Length(EffectFlySeqs[K].Tics) > 0 then
        A.PlayStates(EffectFlySeqs[K], true);
      Exit;
    end;
end;

procedure TDoomWorld.Mbf21FrameAction(const A: TDoomActor);
const
  Fixed = 65536;
var
  S, Thing, Damage, Radius, F1, F2, OSec: Integer;
  Ang, Fwd, Side, Up, X, Y, Z, VF, VS, VU, OX, OY, OZ, OH, Fov, Diff, Turn, Speed, Dist: Single;
  O: TDoomActor;
  M: TDoomActor;
  K: TEffectKind;
  Has: Boolean;
begin
  if not (A.CurrentAction in [saSpawnObject, saRadiusDamage, saNoiseAlert, saJumpIfHealthBelow,
    saJumpIfTargetInSight, saJumpIfTargetCloser, saJumpIfTracerInSight, saJumpIfTracerCloser,
    saJumpIfFlagsSet, saAddFlags, saRemoveFlags, saFindTracer, saClearTracer, saSeekTracer, saTracer]) then Exit;
  S := A.CurrentActionState;
  case A.CurrentAction of
    saJumpIfHealthBelow:
      if A.Health < StateArg(S, 1, 0) then
        JumpToState(A, StateArg(S, 0, 0), Format('A_JumpIfHealthBelow %d (health %d)', [StateArg(S, 1, 0), A.Health]));
    saJumpIfTargetInSight, saJumpIfTracerInSight:
      begin
        Has := OtherPosition(A, A.CurrentAction = saJumpIfTracerInSight, OX, OY, OZ, OH, OSec) and
          CheckSight(A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height * 0.75, A.Sector, OX, OY, OZ, OH, OSec);
        { Within the field of view around the facing (0: all around). }
        Fov := StateArg(S, 1, 0) / Fixed;
        if Has and (Fov > 0) then
        begin
          Diff := RadToDeg(ArcTan2(OY - A.DoomY, OX - A.DoomX)) - A.Angle;
          while Diff > 180 do Diff := Diff - 360;
          while Diff < -180 do Diff := Diff + 360;
          Has := Abs(Diff) <= Fov / 2;
        end;
        if Has then
          JumpToState(A, StateArg(S, 0, 0), ActionNames[A.CurrentAction]);
      end;
    saJumpIfTargetCloser, saJumpIfTracerCloser:
      if OtherPosition(A, A.CurrentAction = saJumpIfTracerCloser, OX, OY, OZ, OH, OSec) then
      begin
        Dist := Sqrt(Sqr(OX - A.DoomX) + Sqr(OY - A.DoomY));
        if Dist < StateArg(S, 1, 0) / Fixed then
          JumpToState(A, StateArg(S, 0, 0), Format('%s %.0f (at %.0f)', [ActionNames[A.CurrentAction],
            StateArg(S, 1, 0) / Fixed, Dist]));
      end;
    saJumpIfFlagsSet:
      begin
        F1 := StateArg(S, 1, 0);
        F2 := StateArg(S, 2, 0);
        if ((A.Flags and F1) = F1) and ((A.Flags2 and F2) = F2) then
          JumpToState(A, StateArg(S, 0, 0), Format('A_JumpIfFlagsSet %d %d', [F1, F2]));
      end;
    saAddFlags, saRemoveFlags:
      begin
        F1 := StateArg(S, 0, 0);
        F2 := StateArg(S, 1, 0);
        if A.CurrentAction = saAddFlags then
        begin
          A.Flags := A.Flags or F1;
          A.Flags2 := A.Flags2 or F2;
        end else
        begin
          A.Flags := A.Flags and not F1;
          A.Flags2 := A.Flags2 and not F2;
        end;
        A.ApplyFlags;
        if FJumpLogs < 1000 then
        begin
          Inc(FJumpLogs);
          WritelnLog('Mbf21', '%s: %s %d %d, flags now %d %d', [A.Info^.Sprite, ActionNames[A.CurrentAction],
            F1, F2, A.Flags, A.Flags2]);
        end;
      end;
    saFindTracer:
      if not A.TracerSet and not Player.Dead then
      begin
        { MBF21's rough search: the player (the only enemy of monsters
          here) within the range (blocks of 128) and the field of view. }
        Fov := StateArg(S, 0, 0) / Fixed;
        Dist := Sqrt(Sqr(Player.X - A.DoomX) + Sqr(Player.Y - A.DoomY));
        Has := (Dist <= StateArg(S, 1, 10) * 128) and SightToPlayer(A);
        if Has and (Fov > 0) then
        begin
          Diff := RadToDeg(ArcTan2(Player.Y - A.DoomY, Player.X - A.DoomX)) - A.Angle;
          while Diff > 180 do Diff := Diff - 360;
          while Diff < -180 do Diff := Diff + 360;
          Has := Abs(Diff) <= Fov / 2;
        end;
        if Has then
        begin
          A.TracerSet := true;
          A.Tracer := nil;
          WritelnLog('Mbf21', '%s: A_FindTracer, the player at %.0f', [A.Info^.Sprite, Dist]);
        end;
      end;
    saClearTracer:
      begin
        A.TracerSet := false;
        A.Tracer := nil;
        WritelnLog('Mbf21', '%s: A_ClearTracer', [A.Info^.Sprite]);
      end;
    saTracer:
      { A_Tracer (the revenant's rocket): on every fourth tic a puff, and
        a turn of up to 16.875 degrees (TRACEANGLE) towards the tracer,
        the climb changed by 1/8 towards 40 above its feet. The rocket's
        2-tic frames meet those tics only when it was fired on an even
        tic: half of them home, like vanilla's. }
      if (FTic and 3) = 0 then
      begin
        SpawnPuff(A.DoomX, A.DoomY, A.DoomZ);
        if OtherPosition(A, true, OX, OY, OZ, OH, OSec) and
           ((A.Tracer = nil) or (A.Tracer.Health > 0)) then
        begin
          Diff := RadToDeg(ArcTan2(OY - A.DoomY, OX - A.DoomX)) - A.Angle;
          while Diff > 180 do Diff := Diff - 360;
          while Diff < -180 do Diff := Diff + 360;
          if Abs(Diff) <= 16.875 then
            A.Angle := A.Angle + Diff
          else
            A.Angle := A.Angle + Sign(Diff) * 16.875;
          Speed := A.Info^.Speed;
          A.VelX := Cos(DegToRad(A.Angle)) * Speed;
          A.VelY := Sin(DegToRad(A.Angle)) * Speed;
          Dist := Max(1, Sqrt(Sqr(OX - A.DoomX) + Sqr(OY - A.DoomY)) / Max(1, Speed));
          if (OZ + 40 - A.DoomZ) / Dist < A.VelZ then
            A.VelZ := A.VelZ - 1 / 8
          else
            A.VelZ := A.VelZ + 1 / 8;
          if FJumpLogs < 1000 then
          begin
            Inc(FJumpLogs);
            WritelnLog('Tracer', '%s homing, angle %.1f, %.0f away', [A.Info^.Sprite, A.Angle,
              Sqrt(Sqr(OX - A.DoomX) + Sqr(OY - A.DoomY))]);
          end;
        end;
      end;
    saSeekTracer:
      if OtherPosition(A, true, OX, OY, OZ, OH, OSec) then
      begin
        { P_SeekerMissile: turn half the angle beyond the threshold, at
          most the maximum turn; a missile's flight turns with it. }
        Diff := RadToDeg(ArcTan2(OY - A.DoomY, OX - A.DoomX)) - A.Angle;
        while Diff > 180 do Diff := Diff - 360;
        while Diff < -180 do Diff := Diff + 360;
        Turn := Diff;
        if Abs(Turn) > StateArg(S, 0, 0) / Fixed then
        begin
          Turn := Turn / 2;
          if Abs(Turn) > StateArg(S, 1, 0) / Fixed then
            Turn := Sign(Turn) * StateArg(S, 1, 0) / Fixed;
        end;
        A.Angle := A.Angle + Turn;
        if FJumpLogs < 1000 then
        begin
          Inc(FJumpLogs);
          WritelnLog('Mbf21', '%s: A_SeekTracer, turned %.1f', [A.Info^.Sprite, Turn]);
        end;
        if A.State = asMissile then
        begin
          Speed := Sqrt(Sqr(A.VelX) + Sqr(A.VelY));
          A.VelX := Cos(DegToRad(A.Angle)) * Speed;
          A.VelY := Sin(DegToRad(A.Angle)) * Speed;
          Dist := Sqrt(Sqr(OX - A.DoomX) + Sqr(OY - A.DoomY));
          if Speed > 0 then
            A.VelZ := (OZ + OH / 2 - A.DoomZ) / Max(1, Dist / Speed);
        end;
      end;
    saRadiusDamage:
      begin
        Damage := StateArg(S, 0, 0);
        Radius := StateArg(S, 1, 0);
        WritelnLog('Mbf21', '%s: A_RadiusDamage, %d within %d', [A.Info^.Sprite, Damage, Radius]);
        if (Damage > 0) and (Radius > 0) then
          RadiusDamage(A.DoomX, A.DoomY, A.DoomZ, Radius, Damage, A);
      end;
    saNoiseAlert:
      begin
        WritelnLog('Mbf21', '%s: A_NoiseAlert', [A.Info^.Sprite]);
        NoiseAlert;
      end;
    saSpawnObject:
      begin
        Thing := StateArg(S, 0, 0);
        Ang := A.Angle + StateArg(S, 1, 0) / Fixed;
        Fwd := StateArg(S, 2, 0) / Fixed;
        Side := StateArg(S, 3, 0) / Fixed;
        Up := StateArg(S, 4, 0) / Fixed;
        X := A.DoomX + Cos(DegToRad(Ang)) * Fwd + Cos(DegToRad(Ang + 90)) * Side;
        Y := A.DoomY + Sin(DegToRad(Ang)) * Fwd + Sin(DegToRad(Ang + 90)) * Side;
        Z := A.DoomZ + Up;
        if (Thing < 1) or (Thing > Length(Mobjs)) then
        begin
          WritelnLog('Mbf21', '%s: A_SpawnObject, no thing %d', [A.Info^.Sprite, Thing]);
          Exit;
        end;
        if Mobjs[Thing - 1].DoomedNum > 0 then
        begin
          { A thing of the map's kinds (monster, item...). }
          O := SpawnMonster(Mobjs[Thing - 1].DoomedNum, X, Y, Z);
          if O <> nil then
          begin
            O.Angle := Ang;
            WritelnLog('Mbf21', '%s: A_SpawnObject, thing %d (%s) at %.0f %.0f', [A.Info^.Sprite, Thing,
              O.Info^.Sprite, X, Y]);
          end;
        end else
        begin
          { A projectile, flying with the given velocity. }
          K := MissileOfThing(Thing);
          VF := StateArg(S, 5, 0) / Fixed;
          VS := StateArg(S, 6, 0) / Fixed;
          VU := StateArg(S, 7, 0) / Fixed;
          M := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[K]);
          M.State := asMissile;
          M.Bright := true;
          M.Shooter := A;
          M.DoomX := X;
          M.DoomY := Y;
          M.DoomZ := Z;
          M.Sector := FMap.SectorAt(X, Y);
          M.VelX := Cos(DegToRad(Ang)) * VF + Cos(DegToRad(Ang + 90)) * VS;
          M.VelY := Sin(DegToRad(Ang)) * VF + Sin(DegToRad(Ang + 90)) * VS;
          M.VelZ := VU;
          M.MissileDamageDice := EffectInfos[K].DamageDice;
          M.MissileDamageFaces := EffectInfos[K].DamageFaces;
          M.Angle := Ang;
          M.Collides := false;
          M.Pickable := false;
          M.SetLight(255);
          M.UpdateTransform;
          FActors.Add(M);
          FThingsGroup.Add(M);
          WritelnLog('Mbf21', '%s: A_SpawnObject, thing %d (a missile)', [A.Info^.Sprite, Thing]);
        end;
      end;
    else ;
  end;
end;

{ A_PosAttack / A_SPosAttack / A_CPosAttack: face the target (an invisible
  player makes the aim wander by up to 45 degrees), take the slope to it
  (P_AimLineAttack: to its middle when it is in sight, level otherwise),
  then every pellet is fired with Doom's +-22.4 degree spread and traced
  (P_LineAttack): the first wall or body on the way takes it, so a monster
  standing in the line of fire gets hit and fights back. }
procedure TDoomWorld.MonsterHitscan(const A: TDoomActor);
const
  Range = 2048; { MISSILERANGE }
var
  TX, TY, TZ, TR, TH, Dist, ShootZ, Slope, Aim, Ang, HX, HY, HZ: Single;
  Shots, I, Damage: Integer;
  HitActor: TDoomActor;
  HitPlayer, HitWall: Boolean;
begin
  if A.Info^.AttackSound <> '' then FSounds.PlayAt(A.Info^.AttackSound, A);
  TargetPosition(A, TX, TY, TZ, TR);
  if A.Target = nil then TH := PlayerHeight else TH := A.Target.Info^.Height;
  Aim := RadToDeg(ArcTan2(TY - A.DoomY, TX - A.DoomX));
  if (A.Target = nil) and (Player.InvisibleTics > 0) then
    Aim := Aim + (Random(256) - Random(256)) * 44.8 / 255;
  A.Angle := Aim;
  ShootZ := A.DoomZ + A.Info^.Height / 2 + 8;
  Dist := Max(1, Sqrt(Sqr(TX - A.DoomX) + Sqr(TY - A.DoomY)));
  if SightToTarget(A) then
    Slope := (TZ + TH / 2 - ShootZ) / Dist
  else
    Slope := 0;
  Shots := Max(1, A.Info^.Shots);
  for I := 1 to Shots do
  begin
    Ang := Aim + (Random(256) - Random(256)) * 22.4 / 255;
    TraceLineAttack(A, A.DoomX, A.DoomY, ShootZ, Ang, Slope, Range, HitActor, HitPlayer, HitWall, HX, HY, HZ);
    Damage := Dice(A.Info^.DamageDice, A.Info^.DamageFaces);
    if HitPlayer then
      DamagePlayer(Damage, A)
    else if HitActor <> nil then
      DamageActor(HitActor, Damage, HX, HY, HZ, A, false, true, A.DoomX, A.DoomY, A.DoomZ)
    else if HitWall then
      SpawnPuff(HX, HY, HZ);
  end;
end;

procedure TDoomWorld.TraceLineAttack(const Shooter: TDoomActor; const X, Y, Z, Angle, Slope, Range: Single;
  out HitActor: TDoomActor; out HitPlayer, HitWall: Boolean; out HX, HY, HZ: Single);
var
  DX, DY, EX, EY, T, Best, Along, Side, Zh, OpenTop, OpenBottom, LowFloor: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
  I, F, B: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  O: TDoomActor;
  MinX, MaxX, MinY, MaxY: Single;
  K, N: Integer;
begin
  HitActor := nil;
  HitPlayer := false;
  HitWall := false;
  DX := Cos(DegToRad(Angle));
  DY := Sin(DegToRad(Angle));
  EX := X + DX * Range;
  EY := Y + DY * Range;
  Best := Range; { distance to the nearest hit so far }

  { Walls: a one-sided line, or a two-sided one passed above or below its
    opening (PTR_ShootTraverse). }
  MinX := Min(X, EX); MaxX := Max(X, EX);
  MinY := Min(Y, EY); MaxY := Max(Y, EY);
  N := FMap.LinesNearSegment(X, Y, EX, EY, 1, FLinesShot);
  for K := 0 to N - 1 do
  begin
    I := FLinesShot[K];
    L := FMap.Linedefs[I];
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if (Max(V1.X, V2.X) < MinX) or (Min(V1.X, V2.X) > MaxX) or
       (Max(V1.Y, V2.Y) < MinY) or (Min(V1.Y, V2.Y) > MaxY) then Continue;
    if not SegmentsIntersect(X, Y, EX, EY, V1.X, V1.Y, V2.X, V2.Y, T) then Continue;
    Along := T * Range;
    if Along >= Best then Continue;
    Zh := Z + Slope * Along;
    F := L.FrontSector;
    B := L.BackSector;
    if (F >= 0) and (B >= 0) and ((L.Flags and (ML_BLOCKHITSCAN or ML_BLOCKEVERYTHING)) = 0) then
    begin
      LineOpening(I, X + (EX - X) * T, Y + (EY - Y) * T, OpenBottom, OpenTop, LowFloor, FloorsDiffer,
        CeilingsDiffer);
      if (Zh > OpenBottom) and (Zh < OpenTop) then Continue; { through the opening }
    end;
    Best := Along;
    HitWall := true;
  end;

  { Solid 3D floors stop the shot where it reaches one. }
  if (Length(FMap.Floors3D) > 0) and
     FMap.SlabHit(X, Y, Z, X + DX * Best, Y + DY * Best, Z + Slope * Best, T) then
  begin
    Best := T * Best;
    HitWall := true;
  end;

  { Bodies: the nearest one whose box the 2D line crosses at a height
    inside it (PTR_ShootTraverse for things). }
  for O in FActors do
  begin
    if (O = Shooter) or not Shootable(O) then Continue;
    Along := (O.DoomX - X) * DX + (O.DoomY - Y) * DY;
    if (Along <= 0) or (Along >= Best) then Continue;
    Side := Abs((O.DoomX - X) * DY - (O.DoomY - Y) * DX);
    if Side > O.Info^.Radius then Continue;
    Zh := Z + Slope * Along;
    if (Zh < O.DoomZ) or (Zh > O.DoomZ + O.Info^.Height) then Continue;
    Best := Along;
    HitActor := O;
    HitWall := false;
  end;
  if (Shooter <> nil) and not Player.Dead then
  begin
    Along := (Player.X - X) * DX + (Player.Y - Y) * DY;
    Side := Abs((Player.X - X) * DY - (Player.Y - Y) * DX);
    Zh := Z + Slope * Along;
    if (Along > 0) and (Along < Best) and (Side <= PlayerRadius) and
       (Zh >= Player.Z) and (Zh <= Player.Z + PlayerHeight) then
    begin
      Best := Along;
      HitPlayer := true;
      HitActor := nil;
      HitWall := false;
    end;
  end;

  { The hit point; a wall puff a little in front of the wall. }
  if HitWall then Best := Max(0, Best - 4);
  HX := X + DX * Best;
  HY := Y + DY * Best;
  HZ := Z + Slope * Best;
end;

procedure TDoomWorld.SpawnMissile(const A: TDoomActor);
var
  K: TEffectKind;
begin
  case A.Info^.AttackAction of
    saTroopAttack: K := ekBal1;
    saHeadAttack, saPainAttack: K := ekBal2;
    saBruisAttack: K := ekBal7;
    saCyberAttack: K := ekRocket;
    saSkelMissile: K := ekRevenantRocket;
    saFatAttack1, saFatAttack2, saFatAttack3: K := ekFatShot;
    saBspiAttack: K := ekArachPlasma;
    else K := ekBal1;
  end;
  SpawnMissileOf(A, K, 0, 0, 0, 0);
end;

{ A missile of kind K from A at its target (P_SpawnMissile), turned by
  AngleOfs and raised by Pitch degrees, its start moved HOfs to the right
  and VOfs up (MBF21's A_MonsterProjectile). }
procedure TDoomWorld.SpawnMissileOf(const A: TDoomActor; const K: TEffectKind;
  const AngleOfs, Pitch, HOfs, VOfs: Single);
var
  M: TDoomActor;
  DX, DY, DZ, Len, Speed, TX, TY, TZ, TR, HLen, Ang: Single;
begin
  TargetPosition(A, TX, TY, TZ, TR);
  M := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[K]);
  M.State := asMissile;
  M.Bright := true;
  M.Shooter := A;
  { The shooter's target is the missile's tracer (A_SkelMissile, MBF21's
    A_MonsterProjectile): what A_Tracer and A_SeekTracer home on. }
  M.Tracer := A.Target;
  M.TracerSet := true;
  M.DoomX := A.DoomX + Cos(DegToRad(A.Angle)) * (A.Info^.Radius + 8);
  M.DoomY := A.DoomY + Sin(DegToRad(A.Angle)) * (A.Info^.Radius + 8);
  M.DoomZ := A.DoomZ + A.Info^.Height * 0.6 + VOfs;
  if HOfs <> 0 then
  begin
    M.DoomX := M.DoomX + Cos(DegToRad(A.Angle - 90)) * HOfs;
    M.DoomY := M.DoomY + Sin(DegToRad(A.Angle - 90)) * HOfs;
  end;
  M.Sector := A.Sector;
  DX := TX - M.DoomX;
  DY := TY - M.DoomY;
  DZ := (TZ + 28) - M.DoomZ;
  if AngleOfs <> 0 then
  begin
    HLen := Sqrt(DX * DX + DY * DY);
    Ang := ArcTan2(DY, DX) + DegToRad(AngleOfs);
    DX := Cos(Ang) * HLen;
    DY := Sin(Ang) * HLen;
  end;
  if Pitch <> 0 then
    DZ := DZ + Sqrt(DX * DX + DY * DY) * Tan(DegToRad(Max(-80.0, Min(80.0, Pitch))));
  Len := Sqrt(DX * DX + DY * DY + DZ * DZ);
  if Len < 1 then Len := 1;
  Speed := EffectInfos[K].Speed;
  { Nightmare / -fast: imp, cacodemon and baron balls fly at 20. }
  if (Skill = 4) and (K in [ekBal1, ekBal2, ekBal7]) then Speed := 20;
  M.VelX := DX / Len * Speed;
  M.VelY := DY / Len * Speed;
  M.VelZ := DZ / Len * Speed;
  M.MissileDamageDice := EffectInfos[K].DamageDice;
  M.MissileDamageFaces := EffectInfos[K].DamageFaces;
  M.Angle := RadToDeg(ArcTan2(DY, DX));
  M.Collides := false;
  M.Pickable := false;
  M.SetLight(255);
  M.UpdateTransform;
  FActors.Add(M);
  FThingsGroup.Add(M);
  if EffectInfos[K].AttackSound <> '' then
    FSounds.PlayAt(EffectInfos[K].AttackSound, A);
end;

function TDoomWorld.LineBlocksMissile(const Line: Integer; const X, Y, Z: Single): Boolean;
var
  L: TDoomLinedef;
  F, B: Integer;
  OpenBottom, OpenTop, LowFloor: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
begin
  L := FMap.Linedefs[Line];
  F := L.FrontSector;
  B := L.BackSector;
  if (F < 0) or (B < 0) then Exit(true);
  if (L.Flags and (ML_BLOCKPROJECTILES or ML_BLOCKEVERYTHING)) <> 0 then Exit(true);
  LineOpening(Line, X, Y, OpenBottom, OpenTop, LowFloor, FloorsDiffer, CeilingsDiffer);
  Result := (Z < OpenBottom) or (Z > OpenTop);
end;

procedure TDoomWorld.TicMissile(const A: TDoomActor);
var
  NX, NY, NZ, T: Single;
  I, Sec: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  Hit: Boolean;
  O: TDoomActor;
  K, N: Integer;
begin
  if A.State <> asMissile then Exit;
  if not A.FlyFramesStarted then
    StartFlyFrames(A);
  if A.MissileGravity then
  begin
    if InWater(A) then
      WaterFall(A, WaterSinkSpeed)
    else
      A.VelZ := A.VelZ - 1;
  end;
  NX := A.DoomX + A.VelX;
  NY := A.DoomY + A.VelY;
  NZ := A.DoomZ + A.VelZ;
  Hit := false;

  if A.FromPlayer then
  begin
    { Monsters and barrels in the way. }
    for O in FActors do
      if (O <> A) and (not O.Removed) and O.Pickable and (O.State in [asIdle, asChase, asAttack, asPain]) and
         ((O.Info^.Kind = tkMonster) or (O.Info^.Num = 2035)) and
         (Abs(O.DoomX - NX) < O.Info^.Radius + A.Info^.Radius) and
         (Abs(O.DoomY - NY) < O.Info^.Radius + A.Info^.Radius) and
         (NZ > O.DoomZ - 8) and (NZ < O.DoomZ + O.Info^.Height + 8) then
      begin
        if (A.Flags2 and Mbf21Rip) <> 0 then
        begin
          { MBF21's RIP: through the body, hurting it every tic it passes. }
          DamageActor(O, (Random(4) + 2) * A.MissileDamageDice, NX, NY, NZ, nil, true, true,
            A.DoomX, A.DoomY, A.DoomZ);
          RipLog(A, O.Info^.Sprite);
          Continue;
        end;
        DamageActor(O, Dice(A.MissileDamageDice, A.MissileDamageFaces), NX, NY, NZ, nil, true,
          true, A.DoomX, A.DoomY, A.DoomZ);
        Hit := true;
        Break;
      end;
  end else
  begin
    { Other monsters in the way take the hit (and turn on the shooter);
      monsters of the shooter's own species are passed through, like Doom. }
    for O in FActors do
      if (O <> A) and (O <> A.Shooter) and (not O.Removed) and O.Pickable and
         (O.State in [asIdle, asChase, asAttack, asPain]) and
         ((O.Info^.Kind = tkMonster) or (O.Info^.Num = 2035)) and
         not ProjectileImmune(O, A.Shooter) and
         (Abs(O.DoomX - NX) < O.Info^.Radius + A.Info^.Radius) and
         (Abs(O.DoomY - NY) < O.Info^.Radius + A.Info^.Radius) and
         (NZ > O.DoomZ - 8) and (NZ < O.DoomZ + O.Info^.Height + 8) then
      begin
        if (A.Flags2 and Mbf21Rip) <> 0 then
        begin
          DamageActor(O, (Random(4) + 2) * A.MissileDamageDice, NX, NY, NZ, A.Shooter, false, true,
            A.DoomX, A.DoomY, A.DoomZ);
          RipLog(A, O.Info^.Sprite);
          Continue;
        end;
        DamageActor(O, Dice(A.MissileDamageDice, A.MissileDamageFaces), NX, NY, NZ, A.Shooter, false,
          true, A.DoomX, A.DoomY, A.DoomZ);
        Hit := true;
        Break;
      end;
    { The player? }
    if (not Hit) and (not Player.Dead) and not FriendSource(A) and
       (Abs(Player.X - NX) < PlayerRadius + A.Info^.Radius) and
       (Abs(Player.Y - NY) < PlayerRadius + A.Info^.Radius) and
       (NZ > Player.Z - 8) and (NZ < Player.Z + PlayerHeight + 8) then
    begin
      if (A.Flags2 and Mbf21Rip) <> 0 then
      begin
        DamagePlayer((Random(4) + 2) * A.MissileDamageDice, A);
        RipLog(A, 'the player');
      end else
      begin
        DamagePlayer(Dice(A.MissileDamageDice, A.MissileDamageFaces), A);
        Hit := true;
      end;
    end;
  end;

  { Walls / closed openings / floor / ceiling. }
  if not Hit then
  begin
    N := FMap.LinesInBox(Min(A.DoomX, NX) - 2, Min(A.DoomY, NY) - 2,
      Max(A.DoomX, NX) + 2, Max(A.DoomY, NY) + 2, FLinesMissile);
    for K := 0 to N - 1 do
    begin
      I := FLinesMissile[K];
      L := FMap.Linedefs[I];
      V1 := FMap.Vertices[L.V1];
      V2 := FMap.Vertices[L.V2];
      if (Max(V1.X, V2.X) < Min(A.DoomX, NX) - 1) or (Min(V1.X, V2.X) > Max(A.DoomX, NX) + 1) or
         (Max(V1.Y, V2.Y) < Min(A.DoomY, NY) - 1) or (Min(V1.Y, V2.Y) > Max(A.DoomY, NY) + 1) then Continue;
      if SegmentsIntersect(A.DoomX, A.DoomY, NX, NY, V1.X, V1.Y, V2.X, V2.Y, T) then
        if LineBlocksMissile(I, NX, NY, NZ) then
        begin
          Hit := true;
          NX := A.DoomX + A.VelX * Max(0, T - 0.1);
          NY := A.DoomY + A.VelY * Max(0, T - 0.1);
          { Shooting a gun-activated line. }
          if IsGunLine(I) then ShootSpecialLine(I);
          Break;
        end;
    end;
  end;
  { Solid 3D floors on the way. }
  if (not Hit) and (Length(FMap.Floors3D) > 0) and
     FMap.SlabHit(A.DoomX, A.DoomY, A.DoomZ + A.Info^.Height / 2, NX, NY, NZ + A.Info^.Height / 2, T) then
  begin
    Hit := true;
    NX := A.DoomX + (NX - A.DoomX) * T;
    NY := A.DoomY + (NY - A.DoomY) * T;
    NZ := A.DoomZ + (NZ - A.DoomZ) * T;
  end;
  if not Hit then
  begin
    Sec := FMap.SectorAt(NX, NY);
    { Into a swimmable 3D floor's water: a small splash, on it flies. }
    if (Sec >= 0) and (FTerrain <> nil) then
      WaterSlabSplash(Sec, NX, NY, A.DoomZ, NZ, true, A, A.Info^.Sprite);
    if Sec >= 0 then
    begin
      if NZ <= FMap.FloorAt(Sec, NX, NY) then
      begin
        Hit := true;
        NZ := FMap.FloorAt(Sec, NX, NY) + 2;
        if FTerrain <> nil then
          TerrainSplash(NX, NY, NZ - 2, Sec, true, A, A.Info^.Sprite);
      end else if NZ + A.Info^.Height >= FMap.CeilingAt(Sec, NX, NY) then
      begin
        Hit := true;
        NZ := FMap.CeilingAt(Sec, NX, NY) - A.Info^.Height - 2;
      end;
      A.Sector := Sec;
    end;
  end;

  A.DoomX := NX;
  A.DoomY := NY;
  A.DoomZ := NZ;
  if Hit then
    ExplodeMissile(A, NX, NY, NZ);
end;

procedure TDoomWorld.ExplodeMissile(const A: TDoomActor; const X, Y, Z: Single);
var
  DeathSprite: String;
begin
  A.State := asDying;
  DeathSprite := A.Info^.MoveFrames;
  if DeathSprite <> '' then A.SpritePrefix := DeathSprite;
  A.PlaySequence(A.Info^.DeathFrames, 6, false);
  if A.Info^.DeathSound <> '' then FSounds.PlayAt(A.Info^.DeathSound, A);
  if A.Info^.Sprite = 'MISL' then
    RadiusDamage(X, Y, Z, 128, 128, A);
  if A.Info = @EffectInfos[ekBfgBall] then
    BfgSpray(X, Y);
  A.VelX := 0; A.VelY := 0; A.VelZ := 0;
end;

procedure TDoomWorld.SpawnPlayerMissile(const Kind: TEffectKind; const AngleOfs, PitchOfs, HOfs, VOfs: Single);
var
  M: TDoomActor;
  Angle, Slope, CA, SA, Speed: Single;
begin
  if not FHaveRay then Exit;
  { P_SpawnPlayerMissile: autoaim (the missile turns to the angle that
    found a target), 32 units above the feet; the horizontal speed is the
    full speed and the slope adds the vertical one. Spawned 20 units ahead
    so it starts outside the player. }
  PlayerAim(1024, Angle, Slope);
  { MBF21's A_WeaponProjectile: turned, pitched and moved aside / up. }
  Angle := Angle + AngleOfs;
  if PitchOfs <> 0 then
    Slope := Tan(Max(-1.5, Min(1.5, ArcTan(Slope) + DegToRad(PitchOfs))));
  CA := Cos(DegToRad(Angle));
  SA := Sin(DegToRad(Angle));
  M := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[Kind]);
  M.State := asMissile;
  M.FromPlayer := true;
  M.Bright := true;
  M.DoomX := Player.X + CA * 20 + Cos(DegToRad(Angle - 90)) * HOfs;
  M.DoomY := Player.Y + SA * 20 + Sin(DegToRad(Angle - 90)) * HOfs;
  M.DoomZ := Player.Z + 32 + Slope * 20 + VOfs;
  M.Sector := FMap.SectorAt(M.DoomX, M.DoomY);
  Speed := EffectInfos[Kind].Speed;
  M.VelX := CA * Speed;
  M.VelY := SA * Speed;
  M.VelZ := Slope * Speed;
  M.MissileDamageDice := EffectInfos[Kind].DamageDice;
  M.MissileDamageFaces := EffectInfos[Kind].DamageFaces;
  M.Angle := Angle;
  M.Collides := false;
  M.Pickable := false;
  M.SetLight(255);
  M.UpdateTransform;
  FActors.Add(M);
  FThingsGroup.Add(M);
  if EffectInfos[Kind].AttackSound <> '' then
    FSounds.PlayOwn(EffectInfos[Kind].AttackSound);
end;

procedure TDoomWorld.BfgSpray(const X, Y: Single);
const
  Tracers = 40;
  ConeDeg = 90;
var
  I: Integer;
  BaseAngle, Ang, Best, Dist, AngTo, Half: Single;
  O, Target: TDoomActor;
  Fx: TDoomActor;
begin
  { A_BFGSpray: 40 tracers fanned over 90 degrees from the player towards the
    explosion; each hits the first monster on its ray and deals 15d7. }
  BaseAngle := RadToDeg(ArcTan2(Y - Player.Y, X - Player.X));
  for I := 0 to Tracers - 1 do
  begin
    Ang := BaseAngle - ConeDeg / 2 + ConeDeg * I / (Tracers - 1);
    Target := nil;
    Best := 1024;
    for O in FActors do
      if (not O.Removed) and O.Pickable and (O.State in [asIdle, asChase, asAttack, asPain]) and
         ((O.Info^.Kind = tkMonster) or (O.Info^.Num = 2035)) then
      begin
        Dist := Sqrt(Sqr(O.DoomX - Player.X) + Sqr(O.DoomY - Player.Y));
        if (Dist >= Best) or (Dist < 1) then Continue;
        AngTo := RadToDeg(ArcTan2(O.DoomY - Player.Y, O.DoomX - Player.X));
        Half := RadToDeg(ArcTan2(O.Info^.Radius, Dist));
        AngTo := AngTo - Ang;
        AngTo := AngTo - 360 * Round(AngTo / 360);
        if Abs(AngTo) <= Half then
        begin
          Target := O;
          Best := Dist;
        end;
      end;
    if (Target <> nil) and CheckSight(Player.X, Player.Y, Player.Z + PlayerHeight * 0.75, Player.Sector,
       Target.DoomX, Target.DoomY, Target.DoomZ, Target.Info^.Height, Target.Sector) then
    begin
      DamageActor(Target, Dice(15, 7), Target.DoomX, Target.DoomY, Target.DoomZ + Target.Info^.Height / 2,
        nil, true, true, Player.X, Player.Y, Player.Z);
      { The green BFG "hit" flash on each sprayed target. }
      Fx := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekBarrelExplosion]);
      Fx.SpritePrefix := 'BFE2';
      Fx.State := asEffect;
      Fx.Bright := true;
      Fx.DoomX := Target.DoomX; Fx.DoomY := Target.DoomY; Fx.DoomZ := Target.DoomZ + Target.Info^.Height / 4;
      Fx.Sector := Target.Sector;
      Fx.Collides := false; Fx.Pickable := false;
      Fx.SetLight(255);
      Fx.PlaySequence('ABCD', 4, false);
      Fx.UpdateTransform;
      FActors.Add(Fx);
      FThingsGroup.Add(Fx);
    end;
  end;
end;

procedure TDoomWorld.DamagePlayer(const Damage: Integer; const FromActor: TDoomActor);
var
  Dmg, Saved: Integer;
begin
  if Player.Dead or (Damage <= 0) then Exit;
  { Friends (and their missiles and explosions) never hurt the player. }
  if FriendSource(FromActor) then Exit;
  { Knockback comes before invulnerability and god mode, like in Doom. }
  if (FromActor <> nil) and (Damage < 10000) then
  begin
    AddThrust(Player.X, Player.Y, Player.Z, 100, Damage, Player.Health,
      FromActor.DoomX, FromActor.DoomY, FromActor.DoomZ, PlayerPushVX, PlayerPushVY);
    if DebugShots then
      WritelnLog('Push', 'player by %d damage, momentum (%.1f, %.1f)', [Damage, PlayerPushVX, PlayerPushVY]);
  end;
  if (Player.InvulnerableTics > 0) or Player.GodMode then Exit;
  Dmg := Damage;
  { P_DamageMobj: half damage for "I'm too young to die". }
  if Skill = 0 then Dmg := Max(1, Dmg div 2);
  if Player.Armor > 0 then
  begin
    if Player.ArmorType = 2 then Saved := Dmg div 2 else Saved := Dmg div 3;
    if Player.Armor <= Saved then
    begin
      Saved := Player.Armor;
      Player.ArmorType := 0;
    end;
    Player.Armor := Player.Armor - Saved;
    Dmg := Dmg - Saved;
  end;
  Player.Health := Player.Health - Dmg;
  { P_DamageMobj: damagecount grows by the damage after armour, up to 100. }
  Player.DamageCount := Min(100, Player.DamageCount + Dmg);
  LastDamage := Dmg;
  if Dmg >= 20 then
  begin
    Player.FaceState := 2; { ouch }
    Player.FaceTics := 35;
  end else
  begin
    Player.FaceState := 1; { pain }
    Player.FaceTics := 20;
  end;
  if Player.Health <= 0 then
  begin
    Player.Health := 0;
    Player.Dead := true;
    FSounds.PlayOwn('DSPLDETH');
    ShowMessage('You died. Press USE to try again.');
    if FAcs <> nil then
      FAcs.StartType(AcsDeath, aaPlayer);
  end else
    FSounds.PlayOwn('DSPLPAIN');
end;

procedure TDoomWorld.DamageActor(const A: TDoomActor; const Damage: Integer; const HitX, HitY, HitZ: Single;
  const Attacker: TDoomActor; const ByPlayer: Boolean;
  const Push: Boolean; const FromX, FromY, FromZ: Single);
var
  Blood: TDoomActor;
begin
  if (A.State in [asDying, asDead, asEffect, asMissile]) or (Damage <= 0) then Exit;
  if not ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) then Exit;
  if (Attacker = A) then Exit;
  if A.Charging then
  begin
    { P_DamageMobj: a hit stops a flying lost soul. }
    A.Charging := false;
    A.VelX := 0; A.VelY := 0; A.VelZ := 0;
  end;
  { Knockback (not for telefrags, which only kill; not from the player's
    MBF21 NOTHRUST weapons). }
  if Push and (Damage < 10000) and not (ByPlayer and WeaponHasBit(Player.Weapon, WeaponNoThrust)) then
  begin
    AddThrust(A.DoomX, A.DoomY, A.DoomZ, A.Info^.Mass, Damage, A.Health,
      FromX, FromY, FromZ, A.VelX, A.VelY);
    if DebugShots then
      WritelnLog('Push', '%s by %d damage, momentum (%.1f, %.1f)', [A.Info^.Sprite, Damage, A.VelX, A.VelY]);
  end;
  A.Health := A.Health - Damage;
  if A.Info^.Num <> 2035 then
  begin
    Blood := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekBlood]);
    Blood.State := asEffect;
    Blood.DoomX := HitX; Blood.DoomY := HitY; Blood.DoomZ := HitZ - 8;
    Blood.Sector := A.Sector;
    Blood.Collides := false; Blood.Pickable := false;
    LightActor(Blood, Max(0, A.Sector));
    Blood.PlaySequence('CBA', 8, false);
    Blood.UpdateTransform;
    FActors.Add(Blood);
    FThingsGroup.Add(Blood);
  end;
  if A.Health <= 0 then
  begin
    KillActor(A, Attacker, ByPlayer);
    Exit;
  end;
  { Getting shot wakes a monster up, and it turns on whoever hurt it
    (P_DamageMobj: the damage source becomes the new target). }
  if A.Info^.Kind = tkMonster then
  begin
    { P_DamageMobj: the attacker becomes the target unless the monster is
      still set on another (its threshold; the Arch-vile and MBF21's
      NOTHRESHOLD have none); nobody turns on an Arch-vile. }
    if ((A.Threshold = 0) or (A.Info^.Num = 64) or ((A.Flags2 and Mbf21NoThreshold) <> 0)) and
       { Friends never turn on the player or on each other. }
       not (IsFriend(A) and (ByPlayer or ((Attacker <> nil) and IsFriend(Attacker)))) then
    begin
      if ByPlayer then
      begin
        A.Target := nil;
        A.Threshold := 100;
      end else
      if (Attacker <> nil) and (Attacker.Info^.Kind = tkMonster) and (Attacker.Info^.Num <> 64) and
         not InfightImmune(A, Attacker) then
      begin
        if A.Target <> Attacker then
          WritelnLog('Infight', '%s turns on %s', [A.Info^.Sprite, Attacker.Info^.Sprite]);
        A.Target := Attacker;
        A.Threshold := 100;
      end;
    end;
    if not A.Awake then
    begin
      A.Awake := true;
      A.ReactionTics := 0;
    end;
    if A.State = asIdle then
    begin
      A.State := asChase;
      PlayMove(A);
    end;
    if (A.Info^.PainFrame <> #0) and (Random(256) < A.Info^.PainChance) then
    begin
      A.State := asPain;
      if A.Info^.Num = 88 then
      begin
        { A_BrainPain: BBRN B for 36 tics, the scream at full volume. }
        PlayInfoSeq(A, skPain, false, A.Info^.PainFrame, 36);
        FSounds.Play('DSBOSPN');
      end else
        PlayInfoSeq(A, skPain, false, A.Info^.PainFrame, 6);
      if A.Info^.PainSound <> '' then FSounds.PlayAt(A.Info^.PainSound, A);
    end;
  end;
end;

procedure TDoomWorld.CrushCorpse(const A: TDoomActor);
begin
  WritelnLog('Crush', '%s at (%.0f, %.0f) crushed to gibs', [A.Info^.Sprite, A.DoomX, A.DoomY]);
  A.State := asDead;
  A.SpritePrefix := 'POL5';
  A.PlaySequence('A', 1, false);
  A.VelX := 0;
  A.VelY := 0;
end;

procedure TDoomWorld.KillActor(const A: TDoomActor; const Killer: TDoomActor; const ByPlayer: Boolean);
var
  Drop: TDoomActor;
  Info: PThingInfo;
begin
  if A.Info^.Num = 2035 then
  begin
    ExplodeBarrel(A);
    Exit;
  end;
  if (not ByPlayer) and (Killer <> nil) and (Killer.Info^.Kind = tkMonster) then
    WritelnLog('Infight', '%s killed %s', [Killer.Info^.Sprite, A.Info^.Sprite]);
  A.State := asDying;
  A.Collides := false;
  A.Pickable := false;
  RunThingSpecial(A);
  { P_KillMobj: overkill below -spawnhealth gibs (XDEATH, A_XScream). }
  if (A.Info^.XDeathFrames <> '') and (A.Health < -A.Info^.Health) then
  begin
    WritelnLog('Gib', '%s at (%.0f, %.0f), health %d', [A.Info^.Sprite, A.DoomX, A.DoomY, A.Health]);
    PlayInfoSeq(A, skXDeath, false, A.Info^.XDeathFrames, 5);
    FSounds.PlayAt('DSSLOP', A);
  end else
  begin
    PlayInfoSeq(A, skDeath, false, A.Info^.DeathFrames, 5);
    PlayThingSound(A, A.Info^.DeathSound);
  end;
  if A.Info^.Num = 88 then
    StartBrainDeath(A)
  else
  if A.Info^.Kind = tkMonster then
  begin
    if not IsFriend(A) then Inc(Player.Kills);
    if ByPlayer then
    begin
      Player.FaceState := 3; { evil grin }
      Player.FaceTics := 35;
    end;
    BossDeath(A);
    { A_PainDie: three lost souls at right angles. }
    if A.Info^.Num = 71 then
    begin
      PainShootSkull(A, A.Angle + 90);
      PainShootSkull(A, A.Angle + 180);
      PainShootSkull(A, A.Angle + 270);
    end;
  end;
  if A.Info^.Drop <> 0 then
  begin
    Info := FindThingInfo(A.Info^.Drop);
    if Info <> nil then
    begin
      Drop := TDoomActor.Create(nil, FGraphics, FSpriteBatch, Info);
      Drop.DoomX := A.DoomX; Drop.DoomY := A.DoomY; Drop.DoomZ := A.DoomZ;
      Drop.Sector := A.Sector;
      Drop.Dropped := true;
      { It lands on the floor at once (vanilla's ONFLOORZ): a small splash
        on a splashing terrain, like ZDoom's tossed items landing. }
      if (FTerrain <> nil) and (A.Sector >= 0) then
      begin
        Drop.DoomZ := FMap.FloorAtZ(A.Sector, A.DoomX, A.DoomY, A.DoomZ + 24);
        if FMap.WaterSlabAt(A.Sector, A.DoomX, A.DoomY, Drop.DoomZ + 1) < 0 then
          TerrainSplash(Drop.DoomX, Drop.DoomY, Drop.DoomZ, A.Sector, true, Drop, Info^.Sprite);
      end;
      LightActor(Drop, Max(0, A.Sector));
      Drop.UpdateTransform;
      FActors.Add(Drop);
      FThingsGroup.Add(Drop);
    end;
  end;
end;

function TDoomWorld.FloorRaiseToTexture(const Sec: Integer): Single;
begin
  { EV_DoFloor raiseToTexture: raise by the shortest lower texture around. }
  Result := FMap.Sectors[Sec].FloorHeight + ShortestTexture(Sec, false);
end;

function TDoomWorld.ShortestTexture(const Sec: Integer; const Upper: Boolean): Integer;
var
  L, Side: Integer;
  Img: TDoomImage;
  Tex: String;
begin
  Result := 32000;
  for L in FMap.Sectors[Sec].Lines do
    if (FMap.Linedefs[L].Flags and ML_TWOSIDED) <> 0 then
      for Side := 0 to 1 do
        if FMap.Linedefs[L].Side[Side] >= 0 then
        begin
          if Upper then
            Tex := FMap.Sidedefs[FMap.Linedefs[L].Side[Side]].UpperTex
          else
            Tex := FMap.Sidedefs[FMap.Linedefs[L].Side[Side]].LowerTex;
          if (Tex <> '') and (Tex <> '-') then
          begin
            Img := FGraphics.Texture(Tex);
            if (Img <> nil) and (Img.Height < Result) then Result := Img.Height;
          end;
        end;
  if Result = 32000 then Result := 0;
end;

{ A_BossDeath: the last boss of a kind on special maps opens the way or ends the level. }
procedure TDoomWorld.BossDeath(const A: TDoomActor);
var
  O: TDoomActor;
  Num, S, Tag, I, Orig, OrigTag, Bits: Integer;
  MapName: String;
  Action: String;
  Info: TMapInfoEntry;
  Act: TActivation;
  Matched, Done: Boolean;
begin
  Num := A.Info^.Num;
  Bits := A.Flags2;
  MapName := FMap.Name;
  Info := MapInfoFor(MapName);
  if (Info <> nil) and Info.BossActionsSet then
  begin
    { UMAPINFO's boss actions replace the vanilla ones of this map: when
      the last monster of the type dies, the line special acts on the tag
      (run through line 0 with that special and tag, like LINE:n:special). }
    Matched := false;
    for I := 0 to High(Info.BossActions) do
      if Info.BossActions[I].ThingType = Num then
        Matched := true;
    if not Matched then Exit;
    for O in FActors do
      if (O <> A) and (not O.Removed) and (O.Info^.Num = Num) and
         (O.State in [asIdle, asChase, asAttack, asPain]) then
        Exit;
    if Length(FMap.Linedefs) = 0 then Exit;
    for I := 0 to High(Info.BossActions) do
      if Info.BossActions[I].ThingType = Num then
      begin
        WritelnLog('BossDeath', '%s: all %s dead, UMAPINFO special %d on tag %d', [MapName, A.Info^.Sprite,
          Info.BossActions[I].Special, Info.BossActions[I].Tag]);
        Orig := FMap.Linedefs[0].Special;
        OrigTag := FMap.Linedefs[0].Tag;
        FMap.Linedefs[0].Special := Info.BossActions[I].Special;
        FMap.Linedefs[0].Tag := Info.BossActions[I].Tag;
        Done := false;
        for Act := Low(TActivation) to High(TActivation) do
          if not Done then
            Done := ApplySpecial(0, Act, false);
        FMap.Linedefs[0].Special := Orig;
        FMap.Linedefs[0].Tag := OrigTag;
      end;
    Exit;
  end;
  Action := '';
  Tag := 666;
  if FWad.IsDoom2 then
  begin
    if (MapName = 'MAP07') and ((Num = 67) or ((Bits and Mbf21Map07Boss1) <> 0)) then Action := 'floorlower';
    if (MapName = 'MAP07') and ((Num = 68) or ((Bits and Mbf21Map07Boss2) <> 0)) then
    begin
      Action := 'floortexture';
      Tag := 667;
    end;
    if Num = 72 then Action := 'dooropen'; { Commander Keen, any map }
  end else
  begin
    { MBF21's E?M?BOSS bits make other things such bosses too. }
    if (MapName = 'E1M8') and ((Num = 3003) or ((Bits and Mbf21E1M8Boss) <> 0)) then Action := 'floorlower';
    if (MapName = 'E2M8') and ((Num = 16) or ((Bits and Mbf21E2M8Boss) <> 0)) then Action := 'exit';
    if (MapName = 'E3M8') and ((Num = 7) or ((Bits and Mbf21E3M8Boss) <> 0)) then Action := 'exit';
    if (MapName = 'E4M6') and ((Num = 16) or ((Bits and Mbf21E4M6Boss) <> 0)) then Action := 'doorblaze';
    if (MapName = 'E4M8') and ((Num = 7) or ((Bits and Mbf21E4M8Boss) <> 0)) then Action := 'floorlower';
  end;
  if Action = '' then Exit;
  { Only when the last one of that kind dies. }
  for O in FActors do
    if (O <> A) and (not O.Removed) and (O.Info^.Num = Num) and
       (O.State in [asIdle, asChase, asAttack, asPain]) then
      Exit;
  WritelnLog('BossDeath', '%s: all %s dead, action %s on tag %d', [MapName, A.Info^.Sprite, Action, Tag]);
  if Action = 'exit' then
  begin
    FExitRequested := true;
    Exit;
  end;
  S := -1;
  repeat
    S := FMap.FindSectorFromTag(Tag, S);
    if S < 0 then Break;
    if Action = 'floorlower' then DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed)
    else if Action = 'floortexture' then DoFloor(S, FloorRaiseToTexture(S), FloorSpeed / 2)
    else if Action = 'dooropen' then DoDoor(S, true, false, false, 0)
    else if Action = 'doorblaze' then DoDoor(S, true, false, true, 0);
  until false;
end;

procedure TDoomWorld.DebugInfight;
var
  A, O, Best: TDoomActor;
  D, BestD: Single;
begin
  for A in FActors do
    if (A.Info^.Kind = tkMonster) and (A.State in [asIdle, asChase]) then
    begin
      Best := nil;
      BestD := 1e9;
      for O in FActors do
        if (O <> A) and (O.Info^.Kind = tkMonster) and (O.State in [asIdle, asChase, asAttack, asPain]) and
           not SameSpecies(A, O) then
        begin
          D := Sqr(O.DoomX - A.DoomX) + Sqr(O.DoomY - A.DoomY);
          if D < BestD then begin BestD := D; Best := O; end;
        end;
      if Best <> nil then
      begin
        A.Target := Best;
        A.Awake := true;
        A.ReactionTics := 0;
        if A.State = asIdle then
        begin
          A.State := asChase;
          PlayMove(A);
        end;
      end;
    end;
end;

procedure TDoomWorld.DebugKillAll;
var
  I: Integer;
  A: TDoomActor;
begin
  for I := FActors.Count - 1 downto 0 do
  begin
    A := FActors[I];
    if (A.Info^.Kind = tkMonster) and (A.State in [asIdle, asChase, asAttack, asPain]) then
      DamageActor(A, 100000, A.DoomX, A.DoomY, A.DoomZ + 32);
  end;
end;

procedure TDoomWorld.ExplodeBarrel(const A: TDoomActor);
begin
  A.State := asDying;
  A.Collides := false;
  A.Pickable := false;
  A.Bright := true;
  A.SpritePrefix := 'BEXP';
  A.PlaySequence('ABCDE', 5, false);
  A.SetLight(255);
  FSounds.PlayAt('DSBAREXP', A);
  RadiusDamage(A.DoomX, A.DoomY, A.DoomZ + 20, 128, 128, A);
end;

procedure TDoomWorld.RadiusDamage(const X, Y, Z: Single; const Radius, Damage: Integer; const Source: TDoomActor);
var
  O, Attacker: TDoomActor;
  D: Single;
  I: Integer;
  ByPlayer: Boolean;
begin
  { Who gets the blame: the player's rocket, a monster's rocket (its owner),
    or nobody (barrels, crushers). }
  Attacker := nil;
  ByPlayer := false;
  if Source = nil then ByPlayer := true
  else if Source.FromPlayer then ByPlayer := true
  else if Source.Shooter <> nil then Attacker := Source.Shooter;
  for I := FActors.Count - 1 downto 0 do
  begin
    O := FActors[I];
    if (O = Source) or O.Removed then Continue;
    if not ((O.Info^.Kind = tkMonster) or (O.Info^.Num = 2035)) then Continue;
    if O.State in [asDying, asDead] then Continue;
    { Cyberdemons and Spider Masterminds ignore splash damage (P_RadiusAttack),
      and MBF21's BOSS / NORADIUSDMG things, unless the explosion has
      FORCERADIUSDMG; one splash group does not hurt itself. }
    if ((O.Info^.Num in [16, 7]) or ((O.Flags2 and (Mbf21Boss or Mbf21NoRadiusDamage)) <> 0)) and
       not ((Source <> nil) and ((Source.Flags2 and Mbf21ForceRadiusDamage) <> 0)) then Continue;
    if (Attacker <> nil) and (Attacker.Info^.SplashGroup > 0) and
       (O.Info^.SplashGroup = Attacker.Info^.SplashGroup) then Continue;
    D := Max(Abs(O.DoomX - X), Abs(O.DoomY - Y)) - O.Info^.Radius;
    if D < 0 then D := 0;
    if D >= Radius then Continue;
    DamageActor(O, Damage - Trunc(D), O.DoomX, O.DoomY, O.DoomZ + 24, Attacker, ByPlayer, true, X, Y, Z);
  end;
  D := Max(Abs(Player.X - X), Abs(Player.Y - Y)) - PlayerRadius;
  if D < 0 then D := 0;
  if D < Radius then
    DamagePlayer(Damage - Trunc(D), Source);
end;

procedure TDoomWorld.SpawnPuff(const X, Y, Z: Single);
var
  Puff: TDoomActor;
begin
  Puff := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekPuff]);
  Puff.State := asEffect;
  Puff.Bright := true;
  Puff.DoomX := X; Puff.DoomY := Y; Puff.DoomZ := Z - 4;
  Puff.Sector := FMap.SectorAt(X, Y);
  Puff.Collides := false; Puff.Pickable := false;
  Puff.SetLight(255);
  Puff.PlaySequence('ABCD', 4, false);
  Puff.UpdateTransform;
  FActors.Add(Puff);
  FThingsGroup.Add(Puff);
end;

function TDoomWorld.Shootable(const O: TDoomActor): Boolean;
begin
  Result := (not O.Removed) and O.Pickable and
    (O.State in [asIdle, asChase, asAttack, asPain]);
end;

function TDoomWorld.AimLineAttack(const Shooter: TDoomActor; const X, Y, Z, Angle, Range: Single;
  out Target: TDoomActor): Single;
type
  TIntercept = record
    Along: Single;
    Line: Integer;      { -1 for a body }
    Actor: TDoomActor;
  end;
var
  Intercepts: array of TIntercept;
  Count: Integer;

  procedure Add(const Along: Single; const Line: Integer; const Actor: TDoomActor);
  begin
    if Count = Length(Intercepts) then
      SetLength(Intercepts, Count * 2 + 16);
    Intercepts[Count].Along := Along;
    Intercepts[Count].Line := Line;
    Intercepts[Count].Actor := Actor;
    Inc(Count);
  end;

var
  DX, DY, EX, EY, T, Along, Side, TopSlope, BottomSlope, Slope,
    OpenTop, OpenBottom, ThingTop, ThingBottom, LowFloor: Single;
  FloorsDiffer, CeilingsDiffer: Boolean;
  MinX, MaxX, MinY, MaxY: Single;
  I, J, F, B: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  O: TDoomActor;
  Tmp: TIntercept;
  K, N: Integer;
begin
  Result := 0;
  Target := nil;
  DX := Cos(DegToRad(Angle));
  DY := Sin(DegToRad(Angle));
  EX := X + DX * Range;
  EY := Y + DY * Range;
  MinX := Min(X, EX); MaxX := Max(X, EX);
  MinY := Min(Y, EY); MaxY := Max(Y, EY);
  Count := 0;
  N := FMap.LinesNearSegment(X, Y, EX, EY, 1, FLinesShot);
  for K := 0 to N - 1 do
  begin
    I := FLinesShot[K];
    L := FMap.Linedefs[I];
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if (Max(V1.X, V2.X) < MinX) or (Min(V1.X, V2.X) > MaxX) or
       (Max(V1.Y, V2.Y) < MinY) or (Min(V1.Y, V2.Y) > MaxY) then Continue;
    if SegmentsIntersect(X, Y, EX, EY, V1.X, V1.Y, V2.X, V2.Y, T) then
      Add(T * Range, I, nil);
  end;
  for O in FActors do
  begin
    if (O = Shooter) or not Shootable(O) then Continue;
    { The player's autoaim passes over friends (MBF). }
    if (Shooter = nil) and IsFriend(O) then Continue;
    Along := (O.DoomX - X) * DX + (O.DoomY - Y) * DY;
    if (Along <= 0) or (Along >= Range) then Continue;
    Side := Abs((O.DoomX - X) * DY - (O.DoomY - Y) * DX);
    if Side > O.Info^.Radius then Continue;
    Add(Along, -1, O);
  end;
  { Nearest first (insertion sort: a few dozen intercepts). }
  for I := 1 to Count - 1 do
  begin
    Tmp := Intercepts[I];
    J := I - 1;
    while (J >= 0) and (Intercepts[J].Along > Tmp.Along) do
    begin
      Intercepts[J + 1] := Intercepts[J];
      Dec(J);
    end;
    Intercepts[J + 1] := Tmp;
  end;

  { PTR_AimTraverse. }
  TopSlope := 100 / 160;
  BottomSlope := -100 / 160;
  for I := 0 to Count - 1 do
  begin
    Along := Max(1, Intercepts[I].Along);
    if Intercepts[I].Line >= 0 then
    begin
      L := FMap.Linedefs[Intercepts[I].Line];
      F := L.FrontSector;
      B := L.BackSector;
      if (F < 0) or (B < 0) then Exit; { one-sided: stop }
      if (L.Flags and (ML_BLOCKHITSCAN or ML_BLOCKEVERYTHING)) <> 0 then Exit;
      LineOpening(Intercepts[I].Line, X + DX * Intercepts[I].Along, Y + DY * Intercepts[I].Along, OpenBottom,
        OpenTop, LowFloor, FloorsDiffer, CeilingsDiffer);
      if OpenBottom >= OpenTop then Exit; { closed door }
      if FloorsDiffer then
      begin
        Slope := (OpenBottom - Z) / Along;
        if Slope > BottomSlope then BottomSlope := Slope;
      end;
      if CeilingsDiffer then
      begin
        Slope := (OpenTop - Z) / Along;
        if Slope < TopSlope then TopSlope := Slope;
      end;
      if TopSlope <= BottomSlope then Exit; { no view through }
    end else
    begin
      O := Intercepts[I].Actor;
      { Behind a solid 3D floor: not aimed at. }
      if (Length(FMap.Floors3D) > 0) and
         FMap.SlabHit(X, Y, Z, O.DoomX, O.DoomY, O.DoomZ + O.Info^.Height / 2, T) then Continue;
      ThingTop := (O.DoomZ + O.Info^.Height - Z) / Along;
      if ThingTop < BottomSlope then Continue; { shot over the thing }
      ThingBottom := (O.DoomZ - Z) / Along;
      if ThingBottom > TopSlope then Continue; { shot under the thing }
      if ThingTop > TopSlope then ThingTop := TopSlope;
      if ThingBottom < BottomSlope then ThingBottom := BottomSlope;
      Target := O;
      Exit((ThingTop + ThingBottom) / 2);
    end;
  end;
end;

procedure TDoomWorld.PlayerLook(out Angle, Slope: Single);
var
  D: TVector3;
  H: Single;
begin
  D := CgeToDoom(FRayDir.Normalize);
  H := Sqrt(Sqr(D.X) + Sqr(D.Y));
  if H < 0.001 then
  begin
    Angle := Player.Angle;
    Slope := 0;
  end else
  begin
    Angle := RadToDeg(ArcTan2(D.Y, D.X));
    Slope := D.Z / H;
  end;
end;

function TDoomWorld.PlayerAim(const Range: Single; out Angle, Slope: Single): Boolean;
const
  AimStep = 5.625; { 1 << 26 of Doom's angle units }
var
  Base, CameraSlope, ShootZ: Single;
  Target: TDoomActor;
begin
  PlayerLook(Base, CameraSlope);
  ShootZ := Player.Z + PlayerHeight / 2 + 8;
  Angle := Base;
  Slope := AimLineAttack(nil, Player.X, Player.Y, ShootZ, Angle, Range, Target);
  if Target = nil then
  begin
    Angle := Base + AimStep;
    Slope := AimLineAttack(nil, Player.X, Player.Y, ShootZ, Angle, Range, Target);
  end;
  if Target = nil then
  begin
    Angle := Base - AimStep;
    Slope := AimLineAttack(nil, Player.X, Player.Y, ShootZ, Angle, Range, Target);
  end;
  Result := Target <> nil;
  if not Result then
  begin
    Angle := Base;
    Slope := CameraSlope;
  end;
end;

function TDoomWorld.PlayerLineAttack(const Angle, Slope, Range: Single; const Damage: Integer): TDoomActor;
var
  ShootZ, HX, HY, HZ, Dist, EX, EY, T: Single;
  HitPlayer, HitWall: Boolean;
  I: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  Shot: String;
  Found: TLineList;
  K, N: Integer;
begin
  ShootZ := Player.Z + PlayerHeight / 2 + 8;
  TraceLineAttack(nil, Player.X, Player.Y, ShootZ, Angle, Slope, Range, Result, HitPlayer, HitWall, HX, HY, HZ);

  { PTR_ShootTraverse calls P_ShootSpecialLine for every line the shot
    reaches, the wall that stops it included. }
  Dist := Sqrt(Sqr(HX - Player.X) + Sqr(HY - Player.Y));
  if HitWall then Dist := Dist + 5;
  EX := Player.X + Cos(DegToRad(Angle)) * Dist;
  EY := Player.Y + Sin(DegToRad(Angle)) * Dist;
  { Its own list: ShootSpecialLine may move sectors and query again. }
  Found := nil;
  N := FMap.LinesNearSegment(Player.X, Player.Y, EX, EY, 1, Found);
  for K := 0 to N - 1 do
  begin
    I := Found[K];
    L := FMap.Linedefs[I];
    if not IsGunLine(I) then Continue;
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if SegmentsIntersect(Player.X, Player.Y, EX, EY, V1.X, V1.Y, V2.X, V2.Y, T) then
      ShootSpecialLine(I);
  end;

  { The player's own chainsaw does not push (P_DamageMobj). }
  if Result <> nil then
    DamageActor(Result, Damage, HX, HY, HZ, nil, true,
      Player.Weapon <> wpChainsaw, Player.X, Player.Y, Player.Z)
  else if HitWall then
    SpawnPuff(HX, HY, HZ);

  if DebugShots then
  begin
    if Result <> nil then
      Shot := Format('hit %s (%d health left)', [Result.Info^.Sprite, Result.Health])
    else if HitWall then
      Shot := Format('wall at (%.0f, %.0f, %.0f)', [HX, HY, HZ])
    else
      Shot := 'nothing';
    WritelnLog('Shot', Format('angle %.1f slope %.3f range %.0f: %s', [Angle, Slope, Range, Shot]));
  end;
  AddShotTrail(Player.X, Player.Y, ShootZ, HX, HY, HZ, Result <> nil);
end;

procedure TDoomWorld.AddShotTrail(const X1, Y1, Z1, X2, Y2, Z2: Single; const Hit: Boolean);
var
  I: Integer;
begin
  if Length(ShotTrail) >= MaxShotTrail then
  begin
    for I := 1 to High(ShotTrail) do
      ShotTrail[I - 1] := ShotTrail[I];
    SetLength(ShotTrail, Length(ShotTrail) - 1);
  end;
  SetLength(ShotTrail, Length(ShotTrail) + 1);
  ShotTrail[High(ShotTrail)].X1 := X1;
  ShotTrail[High(ShotTrail)].Y1 := Y1;
  ShotTrail[High(ShotTrail)].Z1 := Z1;
  ShotTrail[High(ShotTrail)].X2 := X2;
  ShotTrail[High(ShotTrail)].Y2 := Y2;
  ShotTrail[High(ShotTrail)].Z2 := Z2;
  ShotTrail[High(ShotTrail)].Hit := Hit;
end;

{ Signed difference A - B in degrees, in -180..180. }
function AngleDelta(const A, B: Single): Single;
begin
  Result := A - B;
  while Result > 180 do Result := Result - 360;
  while Result < -180 do Result := Result + 360;
end;

procedure TDoomWorld.TurnPlayer(const NewAngle: Single);
var
  D: Single;
begin
  D := AngleDelta(NewAngle, Player.Angle);
  if DebugShots then
    WritelnLog('Turn', 'from %.1f to %.1f (%.1f)', [Player.Angle, Player.Angle + D, D]);
  Player.Angle := Player.Angle + D;
  PlayerTurn := PlayerTurn + D;
end;

{ A weapon frame's code pointer (A_Punch, A_FirePistol...): the shot of
  the frame that carries it, as P_FireWeapon's state machine would run
  it, so a DeHackEd patch that moves a code pointer moves the shot.
  Ammo is taken here, like the vanilla actions do (a chaingun cycle
  fires twice); without enough ammo the action does nothing. }
function TDoomWorld.AmmoCost(const W: TWeapon): Integer;
begin
  Result := Weapons[Ord(W)].AmmoPerShot;
  if Result >= 0 then Exit;
  case W of
    wpBfg: Result := DehMisc.BfgCellsPerShot;
    wpSuperShotgun: Result := 2;
    else Result := 1;
  end;
end;

{ MBF21's weapon pointers: A_WeaponProjectile (thing, angle, pitch,
  horizontal and vertical offset), A_WeaponBulletAttack (horizontal and
  vertical spread, bullets 1, damage base 5 and dice 3),
  A_WeaponMeleeAttack (damage base 2, dice 10, berserk factor, sound,
  range: 64 when 0), A_WeaponSound (sound, full volume), A_WeaponAlert,
  A_WeaponJump (state, chance in 256), A_ConsumeAmmo (amount: the shot's
  when 0), A_CheckAmmo (state, amount: jumps when the ammo is short),
  A_RefireTo (state, no ammo check: jumps while the trigger is held),
  A_GunFlashTo (state: the flash from there). Fixed point but the
  thing, sound, counts and states. }
procedure TDoomWorld.Mbf21WeaponAction(const Action: TStateAction; const S: Integer);
const
  Fixed = 65536;
var
  Ammo: TAmmoType;
  Amount, I, N, Base, Faces, Dmg, Snd: Integer;
  Angle, Slope, AimAngle, CameraSlope, HSpread, VSpread, Range, Zerk: Single;
  AimTarget: TDoomActor;
begin
  Ammo := AmmoFor(Player.Weapon);
  case Action of
    saWeaponProjectile:
      begin
        WritelnLog('Mbf21', 'Weapon: A_WeaponProjectile, thing %d', [StateArg(S, 0, 0)]);
        if StateArg(S, 0, 0) <= 0 then Exit;
        SpawnPlayerMissile(MissileOfThing(StateArg(S, 0, 0)), StateArg(S, 1, 0) / Fixed, StateArg(S, 2, 0) / Fixed,
          StateArg(S, 3, 0) / Fixed, StateArg(S, 4, 0) / Fixed);
      end;
    saWeaponBulletAttack:
      begin
        HSpread := StateArg(S, 0, 0) / Fixed;
        VSpread := StateArg(S, 1, 0) / Fixed;
        N := Max(1, StateArg(S, 2, 1));
        Base := StateArg(S, 3, 5);
        Faces := Max(1, StateArg(S, 4, 3));
        WritelnLog('Mbf21', 'Weapon: A_WeaponBulletAttack, %d bullets of %d x 1..%d', [N, Base, Faces]);
        PlayerAim(1024, AimAngle, Slope);
        PlayerLook(Angle, CameraSlope);
        for I := 1 to N do
          PlayerLineAttack(Angle + (Random(256) - Random(256)) * HSpread / 255,
            Slope + Tan(DegToRad((Random(256) - Random(256)) * VSpread / 255)), 2048, Base * (Random(Faces) + 1));
      end;
    saWeaponMeleeAttack:
      begin
        Base := StateArg(S, 0, 2);
        Faces := Max(1, StateArg(S, 1, 10));
        Zerk := StateArg(S, 2, Fixed) / Fixed;
        Snd := StateArg(S, 3, 0);
        Range := StateArg(S, 4, 0) / Fixed;
        if Range <= 0 then Range := 64;
        Dmg := Base * (Random(Faces) + 1);
        if Player.BerserkTics > 0 then Dmg := Round(Dmg * Zerk);
        WritelnLog('Mbf21', 'Weapon: A_WeaponMeleeAttack, %d damage within %.0f', [Dmg, Range]);
        PlayerLook(Angle, Slope);
        Angle := Angle + (Random(256) - Random(256)) * 5.6 / 255;
        Slope := AimLineAttack(nil, Player.X, Player.Y, Player.Z + PlayerHeight / 2 + 8, Angle, Range, AimTarget);
        if AimTarget = nil then PlayerLook(AimAngle, Slope);
        PlayerLineAttack(Angle, Slope, Range, Dmg);
        if AimTarget <> nil then
        begin
          if SoundName(Snd) <> '' then FSounds.PlayOwn(SoundName(Snd));
          TurnPlayer(RadToDeg(ArcTan2(AimTarget.DoomY - Player.Y, AimTarget.DoomX - Player.X)));
        end;
      end;
    saWeaponSound:
      begin
        WritelnLog('Mbf21', 'Weapon: A_WeaponSound, %s', [SoundName(StateArg(S, 0, 0))]);
        if SoundName(StateArg(S, 0, 0)) <> '' then FSounds.PlayOwn(SoundName(StateArg(S, 0, 0)));
      end;
    saWeaponAlert:
      begin
        WritelnLog('Mbf21', 'Weapon: A_WeaponAlert', []);
        NoiseAlert;
      end;
    saWeaponJump:
      if Random(256) < StateArg(S, 1, 0) then
      begin
        WritelnLog('Mbf21', 'Weapon: A_WeaponJump', []);
        FWeaponJump := StateArg(S, 0, 0);
      end;
    saConsumeAmmo:
      if Ammo <> amNoAmmo then
      begin
        Amount := StateArg(S, 0, 0);
        if Amount = 0 then Amount := AmmoCost(Player.Weapon);
        Player.Ammo[Ammo] := Max(0, Player.Ammo[Ammo] - Amount);
        WritelnLog('Mbf21', 'Weapon: A_ConsumeAmmo, %d, %d left', [Amount, Player.Ammo[Ammo]]);
      end;
    saCheckAmmo:
      if Ammo <> amNoAmmo then
      begin
        Amount := StateArg(S, 1, 0);
        if Amount = 0 then Amount := AmmoCost(Player.Weapon);
        if Player.Ammo[Ammo] < Amount then
        begin
          WritelnLog('Mbf21', 'Weapon: A_CheckAmmo, %d is less than %d', [Player.Ammo[Ammo], Amount]);
          FWeaponJump := StateArg(S, 0, 0);
        end;
      end;
    saRefireTo:
      if Player.FireHeld and (Player.WeaponSwitch = 0) and ((StateArg(S, 1, 0) <> 0) or (Ammo = amNoAmmo) or
         (Player.Ammo[Ammo] >= AmmoCost(Player.Weapon))) then
      begin
        WritelnLog('Mbf21', 'Weapon: A_RefireTo', []);
        FWeaponJump := StateArg(S, 0, 0);
      end;
    saGunFlashTo:
      begin
        WritelnLog('Mbf21', 'Weapon: A_GunFlashTo, state %d', [StateArg(S, 0, 0)]);
        FCurFlashSeq := WalkStates(StateArg(S, 0, 0), [Weapons[Ord(Player.Weapon)].Ready,
          Weapons[Ord(Player.Weapon)].Up, Weapons[Ord(Player.Weapon)].Down, Weapons[Ord(Player.Weapon)].Attack]);
        Player.FlashStart := Player.AttackTotal - Player.AttackTics;
      end;
    else ;
  end;
end;

procedure TDoomWorld.WeaponAction(const Action: TStateAction; const State: Integer);
var
  Ammo: TAmmoType;
  Cost, I, Dmg: Integer;
  Angle, Slope, LookAngle: Single;
  Target, AimTarget: TDoomActor;

  { A_Saw: turn towards the target 4.5 degrees (ANG90/20) at a time, or
    jump to 4.29 degrees (ANG90/21) past it when it is further away, so the
    view jitters around a target held in the saw. }
  procedure SawTurn(const T: TDoomActor);
  var
    Ang, D: Single;
  begin
    Ang := RadToDeg(ArcTan2(T.DoomY - Player.Y, T.DoomX - Player.X));
    D := AngleDelta(Ang, Player.Angle);
    if D < 0 then
    begin
      if D < -4.5 then TurnPlayer(Ang + 90 / 21) else TurnPlayer(Player.Angle - 4.5);
    end else
    begin
      if D > 4.5 then TurnPlayer(Ang - 90 / 21) else TurnPlayer(Player.Angle + 4.5);
    end;
  end;

  { P_Random() - P_Random() scaled to MaxDeg at the extremes. }
  function Spread(const MaxDeg: Single): Single;
  begin
    Result := (Random(256) - Random(256)) * MaxDeg / 255;
  end;

  { P_BulletSlope: bullets keep the player's angle, the slope comes from
    the autoaim (which may have found the target 5.625 degrees aside). }
  procedure BulletSlope;
  var
    AimAngle, CameraSlope: Single;
  begin
    PlayerAim(1024, AimAngle, Slope);
    PlayerLook(Angle, CameraSlope);
  end;

  { P_GunShot: 5, 10 or 15 damage; spread unless accurate (the first
    shot of the pistol or chaingun). }
  procedure GunShot(const Accurate: Boolean);
  var
    A: Single;
  begin
    A := Angle;
    if not Accurate then A := A + Spread(5.6);
    PlayerLineAttack(A, Slope, 2048, 5 * (Random(3) + 1));
  end;

begin
  if Player.Dead or (FMap = nil) or not FHaveRay then Exit;
  if Action in [saWeaponProjectile, saWeaponBulletAttack, saWeaponMeleeAttack, saWeaponSound, saWeaponAlert,
    saWeaponJump, saConsumeAmmo, saCheckAmmo, saRefireTo, saGunFlashTo] then
  begin
    Mbf21WeaponAction(Action, State);
    Exit;
  end;
  { A_GunFlash: the weapon's flash from now. }
  if Action = saGunFlash then
  begin
    FCurFlashSeq := FFlashSeqs[Player.Weapon];
    Player.FlashStart := Player.AttackTotal - Player.AttackTics;
    Exit;
  end;
  { A_ReFire: with the trigger still held (Refire stays set while it is,
    the view clears it on release) the attack starts over at once, so
    the frames after it (the plasma gun's 20-tic cooldown) only show
    when the trigger is let go. }
  if Action = saReFire then
  begin
    if Player.Refire and (Player.WeaponSwitch = 0) then
      FRefirePending := true;
    Exit;
  end;
  { Sounds of the super shotgun's reload and the BFG's charge. }
  case Action of
    saOpenShotgun2: begin FSounds.PlayOwn('DSDBOPN'); Exit; end;
    saLoadShotgun2: begin FSounds.PlayOwn('DSDBLOAD'); Exit; end;
    saCloseShotgun2: begin FSounds.PlayOwn('DSDBCLS'); Exit; end;
    saBFGsound: begin FSounds.PlayOwn('DSBFG'); Exit; end;
    saPunch, saSaw, saFirePistol, saFireShotgun, saFireShotgun2, saFireCGun,
    saFireMissile, saFirePlasma, saFireBFG: ;
    else Exit;
  end;
  Ammo := AmmoFor(Player.Weapon);
  Cost := AmmoCost(Player.Weapon);
  if Weapons[Ord(Player.Weapon)].AmmoPerShot < 0 then
  begin
    { Vanilla: the pointer decides (a BFG shot from another weapon's
      frame still takes the BFG's cells). }
    Cost := 1;
    if Action = saFireBFG then Cost := DehMisc.BfgCellsPerShot;
    if Action = saFireShotgun2 then Cost := 2;
  end;
  if Action in [saPunch, saSaw] then Ammo := amNoAmmo;
  if (Ammo <> amNoAmmo) and (Player.Ammo[Ammo] < Cost) then Exit;
  if Ammo <> amNoAmmo then
    Player.Ammo[Ammo] := Player.Ammo[Ammo] - Cost;
  { The gun flash starts with the shot (P_SetPsprite ps_flash). }
  if not (Action in [saPunch, saSaw]) then
  begin
    FCurFlashSeq := FFlashSeqs[Player.Weapon];
    Player.FlashStart := Player.AttackTotal - Player.AttackTics;
  end;

  case Action of
    saPunch, saSaw:
      begin
        { A_Punch / A_Saw: 2..20 damage (punch x10 with berserk), aimed over
          the melee range (64, the saw 65) with a little spread. }
        Dmg := 2 * (Random(10) + 1);
        if (Action = saPunch) and (Player.BerserkTics > 0) then Dmg := Dmg * 10;
        PlayerLook(Angle, Slope);
        Angle := Angle + Spread(5.6);
        Slope := AimLineAttack(nil, Player.X, Player.Y, Player.Z + PlayerHeight / 2 + 8,
          Angle, IfThen(Action = saPunch, 64, 65), AimTarget);
        if AimTarget = nil then PlayerLook(LookAngle, Slope);
        PlayerLineAttack(Angle, Slope, IfThen(Action = saPunch, 64, 65), Dmg);
        { The aim's linetarget decides the sound and turns the player to it. }
        if Action = saSaw then
        begin
          if AimTarget = nil then
            FSounds.PlayOwn('DSSAWFUL')
          else
          begin
            FSounds.PlayOwn('DSSAWHIT');
            SawTurn(AimTarget);
          end;
        end else
        if AimTarget <> nil then
        begin
          FSounds.PlayOwn('DSPUNCH');
          { A_Punch: face the target. }
          TurnPlayer(RadToDeg(ArcTan2(AimTarget.DoomY - Player.Y, AimTarget.DoomX - Player.X)));
        end;
      end;
    saFirePistol:
      begin
        FSounds.PlayOwn('DSPISTOL');
        BulletSlope;
        GunShot(not Player.Refire);
      end;
    saFireShotgun:
      begin
        FSounds.PlayOwn('DSSHOTGN');
        BulletSlope;
        for I := 1 to 7 do
          GunShot(false);
      end;
    saFireShotgun2:
      begin
        { A_FireShotgun2: 20 pellets, wider spread and a vertical one. }
        FSounds.PlayOwn('DSDSHTGN');
        BulletSlope;
        for I := 1 to 20 do
          PlayerLineAttack(Angle + Spread(11.2),
            Slope + (Random(256) - Random(256)) * 32 / 65536, 2048, 5 * (Random(3) + 1));
      end;
    saFireCGun:
      begin
        FSounds.PlayOwn('DSPISTOL');
        BulletSlope;
        GunShot(not Player.Refire);
      end;
    saFireMissile:
      begin
        SpawnPlayerMissile(ekRocket);
      end;
    saFirePlasma:
      begin
        SpawnPlayerMissile(ekPlasmaBall);
      end;
    saFireBFG:
      { A_FireBFG, after the charge frames (A_BFGsound at the trigger). }
      SpawnPlayerMissile(ekBfgBall);
  end;
  { A_ReFire's accuracy rule: only a cycle's first bullet is exact. }
  Player.Refire := true;
end;

{ A_WeaponReady with the trigger held: start the weapon's attack frames
  (weaponinfo's atkstate, from the state table) and run the first one's
  code pointer; UpdateWeaponAnimation runs the later ones as their frames
  come. }
procedure TDoomWorld.DoFireWeapon;
var
  Ammo: TAmmoType;
  Cost: Integer;
begin
  Player.FireHeld := true;
  if FNoAutofire then Exit;
  if Player.Dead or (FMap = nil) or not FHaveRay then Exit;
  if Player.AttackTics > 0 then Exit;
  { A_WeaponReady only: no firing while the weapon goes down or up. }
  if Player.WeaponSwitch <> 0 then Exit;
  Ammo := AmmoFor(Player.Weapon);
  Cost := AmmoCost(Player.Weapon);
  if (Ammo <> amNoAmmo) and (Player.Ammo[Ammo] < Cost) then
  begin
    DoNextWeapon(-1);
    Exit;
  end;
  StartAttack;
end;

procedure TDoomWorld.StartAttack;
var
  I, Total: Integer;
begin
  Total := 0;
  for I := 0 to High(FWeaponSeqs[Player.Weapon].Tics) do
    Total := Total + FWeaponSeqs[Player.Weapon].Tics[I];
  if Total <= 0 then Exit;
  FCurWeaponSeq := FWeaponSeqs[Player.Weapon];
  FCurFlashSeq := FFlashSeqs[Player.Weapon];
  { MBF21's SILENT weapons wake no one. }
  if (Weapons[Ord(Player.Weapon)].Mbf21Bits and WeaponSilent) = 0 then
    NoiseAlert;
  Player.AttackTotal := Total;
  Player.AttackTics := Total;
  Player.AttackFrame := -1;
  Player.FlashStart := -1;
  { The attack leaves a ready-frame jump's chain; it comes back to the
    weapon's own ready loop. }
  Player.ReadyState := 0;
  AdvanceWeaponFrames;
end;

procedure TDoomWorld.CheckPickups;
var
  I: Integer;
  A: TDoomActor;
  P: TPickupKind;
  Picked: Boolean;
  Sound: String;
  Msg: String;
  AmmoT: TAmmoType;

  function GiveAmmo(const T: TAmmoType; const Amount: Integer): Boolean;
  var
    Had: Integer;
  begin
    if Player.Ammo[T] >= Player.MaxAmmo[T] then Exit(false);
    Had := Player.Ammo[T];
    { P_GiveAmmo: double ammo on the easiest and the Nightmare skill. }
    if Skill in [0, 4] then
      Player.Ammo[T] := Min(Player.MaxAmmo[T], Player.Ammo[T] + Amount * 2)
    else
      Player.Ammo[T] := Min(Player.MaxAmmo[T], Player.Ammo[T] + Amount);
    if Had = 0 then AmmoAutoSwitch(T);
    Result := true;
  end;

  function GiveHealth(const Amount, MaxH: Integer): Boolean;
  begin
    if Player.Health >= MaxH then Exit(false);
    Player.Health := Min(MaxH, Player.Health + Amount);
    Result := true;
  end;

  function GiveWeapon(const W: TWeapon; const T: TAmmoType; const Amount: Integer): Boolean;
  var
    HadWeapon: Boolean;
  begin
    HadWeapon := W in Player.Weapons;
    Include(Player.Weapons, W);
    if T <> amNoAmmo then GiveAmmo(T, Amount);
    { MBF21's NOAUTOSWITCHTO: picked up, not taken in hand. }
    if not HadWeapon and not WeaponHasBit(W, WeaponNoAutoSwitchTo) then
      ChangeWeapon(W);
    Result := true;
  end;

begin
  for I := FActors.Count - 1 downto 0 do
  begin
    A := FActors[I];
    if (A.Info^.Kind <> tkPickup) or A.Removed then Continue;
    if (Abs(A.DoomX - Player.X) >= A.Info^.Radius + PlayerRadius) or
       (Abs(A.DoomY - Player.Y) >= A.Info^.Radius + PlayerRadius) then Continue;
    if (A.DoomZ > Player.Z + PlayerHeight) or (A.DoomZ + A.Info^.Height < Player.Z - 24) then Continue;
    P := A.Info^.Pickup;
    Picked := true;
    Sound := 'DSITEMUP';
    Msg := Text(PickupMessageKey(P, Player.Health < 25), PickupMessage(P, Player.Health < 25));
    case P of
      pkStimpack: Picked := GiveHealth(10, 100);
      pkMedikit: Picked := GiveHealth(25, 100);
      { P_TouchSpecialThing with DeHackEd's Misc values (vanilla: bonuses
        up to 200, green armor class 1 = 100 points, blue 2 = 200). }
      pkHealthBonus: begin GiveHealth(1, DehMisc.MaxHealth); Picked := true; end;
      pkArmorBonus:
        begin
          Player.Armor := Min(DehMisc.MaxArmor, Player.Armor + 1);
          if Player.ArmorType = 0 then Player.ArmorType := 1;
        end;
      pkArmorGreen:
        if Player.Armor >= DehMisc.GreenArmorClass * 100 then Picked := false
        else begin Player.Armor := DehMisc.GreenArmorClass * 100; Player.ArmorType := DehMisc.GreenArmorClass; end;
      pkArmorBlue:
        if Player.Armor >= DehMisc.BlueArmorClass * 100 then Picked := false
        else begin Player.Armor := DehMisc.BlueArmorClass * 100; Player.ArmorType := DehMisc.BlueArmorClass; end;
      pkSoulsphere:
        begin
          Player.Health := Min(DehMisc.MaxSoulsphere, Player.Health + DehMisc.SoulsphereHealth);
          Sound := 'DSGETPOW';
        end;
      pkMegasphere:
        begin
          Player.Health := DehMisc.MegasphereHealth;
          Player.Armor := 200;
          Player.ArmorType := 2;
          Sound := 'DSGETPOW';
        end;
      pkBerserk: begin Player.BerserkTics := 60 * TicRate; GiveHealth(100, 100); ChangeWeapon(wpFist); Sound := 'DSGETPOW'; end;
      pkInvulnerability: begin Player.InvulnerableTics := 30 * TicRate; Sound := 'DSGETPOW'; end;
      pkInvisibility: begin Player.InvisibleTics := 60 * TicRate; Sound := 'DSGETPOW'; end;
      pkRadSuit: begin Player.RadSuitTics := 60 * TicRate; Sound := 'DSGETPOW'; end;
      pkComputerMap: Sound := 'DSGETPOW';
      pkLightAmp: begin Player.LightAmpTics := 120 * TicRate; Sound := 'DSGETPOW'; end;
      pkKeyBlue: Include(Player.Keys, keyBlue);
      pkKeyYellow: Include(Player.Keys, keyYellow);
      pkKeyRed: Include(Player.Keys, keyRed);
      pkSkullBlue: Include(Player.Keys, skullBlue);
      pkSkullYellow: Include(Player.Keys, skullYellow);
      pkSkullRed: Include(Player.Keys, skullRed);
      { P_GiveAmmo: a clip (DeHackEd "Per ammo"), boxes 5 clips, weapons
        2 clips, a backpack 1 of each and twice the limits. }
      pkClip: Picked := GiveAmmo(amClip, DehClipAmmo[Ord(amClip)]);
      pkClipBox: Picked := GiveAmmo(amClip, 5 * DehClipAmmo[Ord(amClip)]);
      pkShells: Picked := GiveAmmo(amShell, DehClipAmmo[Ord(amShell)]);
      pkShellBox: Picked := GiveAmmo(amShell, 5 * DehClipAmmo[Ord(amShell)]);
      pkRocket: Picked := GiveAmmo(amMisl, DehClipAmmo[Ord(amMisl)]);
      pkRocketBox: Picked := GiveAmmo(amMisl, 5 * DehClipAmmo[Ord(amMisl)]);
      pkCell: Picked := GiveAmmo(amCell, DehClipAmmo[Ord(amCell)]);
      pkCellPack: Picked := GiveAmmo(amCell, 5 * DehClipAmmo[Ord(amCell)]);
      pkBackpack:
        begin
          for AmmoT := amClip to amMisl do
          begin
            Player.MaxAmmo[AmmoT] := 2 * DehMaxAmmo[Ord(AmmoT)];
            GiveAmmo(AmmoT, DehClipAmmo[Ord(AmmoT)]);
          end;
        end;
      pkShotgun: begin GiveWeapon(wpShotgun, amShell, 2 * DehClipAmmo[Ord(amShell)]); Sound := 'DSWPNUP'; end;
      pkSuperShotgun: begin GiveWeapon(wpSuperShotgun, amShell, 2 * DehClipAmmo[Ord(amShell)]); Sound := 'DSWPNUP'; end;
      pkChaingun: begin GiveWeapon(wpChaingun, amClip, 2 * DehClipAmmo[Ord(amClip)]); Sound := 'DSWPNUP'; end;
      pkRocketLauncher: begin GiveWeapon(wpMissile, amMisl, 2 * DehClipAmmo[Ord(amMisl)]); Sound := 'DSWPNUP'; end;
      pkPlasma: begin GiveWeapon(wpPlasma, amCell, 2 * DehClipAmmo[Ord(amCell)]); Sound := 'DSWPNUP'; end;
      pkBFG: begin GiveWeapon(wpBfg, amCell, 2 * DehClipAmmo[Ord(amCell)]); Sound := 'DSWPNUP'; end;
      pkChainsaw: begin GiveWeapon(wpChainsaw, amNoAmmo, 0); Sound := 'DSWPNUP'; end;
      else Picked := false;
    end;
    if Picked then
    begin
      if P in [pkStimpack, pkMedikit, pkHealthBonus, pkArmorBonus, pkArmorGreen, pkArmorBlue, pkSoulsphere,
        pkMegasphere, pkBerserk, pkInvulnerability, pkInvisibility, pkRadSuit, pkComputerMap, pkLightAmp] then
        Inc(Player.Items);
      ShowMessage(Msg);
      FSounds.PlayOwn(Sound);
      Player.BonusCount := Player.BonusCount + 6; { BONUSADD }
      A.Removed := true;
      RunThingSpecial(A);
    end;
  end;
end;

procedure TDoomWorld.CheckCrossings;
var
  I: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  T: Single;
  OldSide: Integer;
  Found: TLineList;
  K, N: Integer;
begin
  if (FOldPlayerX = Player.X) and (FOldPlayerY = Player.Y) then Exit;
  { Its own list: a crossed line may teleport the player. }
  Found := nil;
  N := FMap.LinesNearSegment(FOldPlayerX, FOldPlayerY, Player.X, Player.Y, 1, Found);
  for K := 0 to N - 1 do
  begin
    I := Found[K];
    L := FMap.Linedefs[I];
    if L.Special = 0 then Continue;
    V1 := FMap.Vertices[L.V1];
    V2 := FMap.Vertices[L.V2];
    if SegmentsIntersect(FOldPlayerX, FOldPlayerY, Player.X, Player.Y, V1.X, V1.Y, V2.X, V2.Y, T) then
    begin
      OldSide := FMap.PointOnLineSide(FOldPlayerX, FOldPlayerY, I);
      CrossSpecialLine(I, OldSide);
    end;
  end;
end;

procedure TDoomWorld.DoUseInFront;
var
  I, Best, Side, F, B: Integer;
  L: TDoomLinedef;
  V1, V2: TDoomVertex;
  EX, EY, T, BestT: Single;
  Used: Boolean;
  Found: TLineList;
  K, N: Integer;
begin
  if FMap = nil then Exit;
  if Player.Dead then
  begin
    { Restart the level. }
    Player.Dead := false;
    LoadMap(FMap.Name, false);
    PlayerTeleported := true;
    PlayerTeleportX := FDoomStartX;
    PlayerTeleportY := FDoomStartY;
    PlayerTeleportZ := Player.Z;
    PlayerTeleportAngle := FDoomStartAngle;
    Exit;
  end;
  EX := Player.X + Cos(DegToRad(Player.Angle)) * 64;
  EY := Player.Y + Sin(DegToRad(Player.Angle)) * 64;
  Used := false;
  Found := nil;
  N := FMap.LinesNearSegment(Player.X, Player.Y, EX, EY, 1, Found);
  repeat
    Best := -1;
    BestT := 2;
    for K := 0 to N - 1 do
    begin
      I := Found[K];
      L := FMap.Linedefs[I];
      if L.Used then Continue;
      V1 := FMap.Vertices[L.V1];
      V2 := FMap.Vertices[L.V2];
      if SegmentsIntersect(Player.X, Player.Y, EX, EY, V1.X, V1.Y, V2.X, V2.Y, T) then
        if T < BestT then
        begin
          BestT := T;
          Best := I;
        end;
    end;
    if Best < 0 then Break;
    L := FMap.Linedefs[Best];
    Side := FMap.PointOnLineSide(Player.X, Player.Y, Best);
    if L.Special <> 0 then
    begin
      UseSpecialLine(Best, Side, false);
      Used := true;
      Break;
    end;
    F := L.FrontSector;
    B := L.BackSector;
    if (F < 0) or (B < 0) or ((L.Flags and (ML_BLOCKUSE or ML_BLOCKEVERYTHING)) <> 0) or
       (Min(FMap.Sectors[F].CeilingHeight, FMap.Sectors[B].CeilingHeight) <=
        Max(FMap.Sectors[F].FloorHeight, FMap.Sectors[B].FloorHeight)) then
    begin
      FSounds.PlayOwn('DSNOWAY');
      Used := true;
      Break;
    end;
    { Passable line without special: look further, marking it visited. }
    FMap.Linedefs[Best].Used := true;
  until false;
  for K := 0 to N - 1 do
    FMap.Linedefs[Found[K]].Used := false;
  if not Used then
    FSounds.PlayOwn('DSNOWAY');
end;

function TDoomWorld.CheckKey(const Line: Integer; const Key: TDoomKey; const Skull: TDoomKey; const IsDoor: Boolean): Boolean;
var
  Color, What, KeyName: String;
begin
  Result := (Key in Player.Keys) or (Skull in Player.Keys);
  if Result then Exit;
  case Key of
    keyBlue: begin Color := 'blue'; KeyName := 'BLUE'; end;
    keyYellow: begin Color := 'yellow'; KeyName := 'YELLOW'; end;
    else begin Color := 'red'; KeyName := 'RED'; end;
  end;
  if IsDoor then What := 'open this door' else What := 'activate this object';
  { PD_BLUEK (doors) / PD_BLUEO (switches) like vanilla. }
  if IsDoor then KeyName := 'PD_' + KeyName + 'K' else KeyName := 'PD_' + KeyName + 'O';
  ShowMessage(Text(KeyName, Format('You need a %s key to %s', [Color, What])));
  FSounds.PlayOwn('DSOOF');
end;

procedure TDoomWorld.ChangeLineButton(const Line: Integer; const Repeatable: Boolean);
var
  N: Integer;
begin
  FGeometry.FlipSwitch(Line);
  if Repeatable then
  begin
    N := Length(FButtons);
    SetLength(FButtons, N + 1);
    FButtons[N].Line := Line;
    FButtons[N].TicsLeft := 35;
  end;
end;

function TDoomWorld.UseSpecialLine(const Line, Side: Integer; const ByMonster: Boolean): Boolean;
begin
  Result := false;
  if (Side <> 0) and not ByMonster then Exit;
  FActivationSide := Side;
  Result := ApplySpecial(Line, acUse, ByMonster);
end;

function TDoomWorld.CrossSpecialLine(const Line, Side: Integer): Boolean;
begin
  { Teleporters only work from the front side. }
  if ((FMap.Linedefs[Line].Special in [39, 97, 207, 208, 243, 244]) or (FMap.Linedefs[Line].Special = 262) or
      (FMap.Linedefs[Line].Special = 263)) and (Side <> 0) then Exit(false);
  FActivationSide := Side;
  Result := ApplySpecial(Line, acCross, false);
end;

function TDoomWorld.IsGunLine(const Line: Integer): Boolean;
var
  Special: Integer;
begin
  Special := FMap.Linedefs[Line].Special;
  if Special in [24, 46, 47, 197, 198] then Exit(true);
  if IsGeneralized(Special) then
    Exit(DecodeGeneralized(Special).Trigger in [gtG1, gtGR]);
  Result := (Special >= UdmfSpecialBase) and ((FMap.Linedefs[Line].Trigger and 7) in [4, 5]);
end;

function TDoomWorld.ShootSpecialLine(const Line: Integer): Boolean;
begin
  Result := ApplySpecial(Line, acShoot, false);
end;

procedure TDoomWorld.DoDoor(const Sec: Integer; const Open, Close, Blaze: Boolean; const WaitTics: Integer;
  const Speed: Single);
var
  M: TSectorMover;
  Existing: TSectorMover;
  Fast: Boolean;
begin
  Existing := FMap.Sectors[Sec].Mover as TSectorMover;
  if Existing <> nil then
  begin
    if (Existing.Kind = mkDoor) and Open and Close then
    begin
      { Using a moving door reverses it (vanilla behaviour). }
      if Existing.Direction < 0 then
      begin
        Existing.Direction := 1;
        Existing.Target := FMap.LowestCeilingSurrounding(Sec) - 4;
        Existing.HasReturn := true;
        Existing.ReturnTarget := FMap.Sectors[Sec].FloorHeight;
        Existing.Phase := mpMoving;
      end else if Existing.Phase = mpWaiting then
      begin
        Existing.WaitLeft := 0;
      end;
    end;
    Exit;
  end;
  M := TSectorMover.Create(Self, Sec, mkDoor);
  M.MovesCeiling := true;
  if Speed > 0 then M.Speed := Speed
  else if Blaze then M.Speed := DoorSpeed * 4
  else M.Speed := DoorSpeed;
  { Boom's generalized doors blaze from the fast speed up. }
  Fast := M.Speed >= DoorSpeed * 4;
  if Open then
  begin
    M.Target := FMap.LowestCeilingSurrounding(Sec) - 4;
    if Fast then M.StartSound := 'DSBDOPN' else M.StartSound := 'DSDOROPN';
    if Close then
    begin
      M.HasReturn := true;
      M.ReturnTarget := FMap.Sectors[Sec].FloorHeight;
      M.WaitTics := WaitTics;
    end;
  end else
  begin
    M.Target := FMap.Sectors[Sec].FloorHeight;
    if Fast then M.StartSound := 'DSBDCLS' else M.StartSound := 'DSDORCLS';
    if Close and (WaitTics > 0) then
    begin
      { Close, wait, reopen (type 16 / 76). }
      M.HasReturn := true;
      M.ReturnTarget := FMap.Sectors[Sec].CeilingHeight;
      M.WaitTics := WaitTics;
    end;
  end;
  if M.Target = FMap.Sectors[Sec].CeilingHeight then
  begin
    FreeAndNil(M);
    Exit;
  end;
  FMovers.Add(M);
  M.Start;
end;

procedure TDoomWorld.DoLift(const Sec: Integer; const Blaze: Boolean; const Perpetual: Boolean);
var
  Low, High: Single;
begin
  Low := FMap.LowestFloorSurrounding(Sec);
  if Low > FMap.Sectors[Sec].FloorHeight then Low := FMap.Sectors[Sec].FloorHeight;
  High := FMap.Sectors[Sec].FloorHeight;
  if Perpetual then
  begin
    High := FMap.HighestFloorSurrounding(Sec);
    if High > FMap.Sectors[Sec].CeilingHeight then High := FMap.Sectors[Sec].CeilingHeight;
  end;
  if Blaze then
    DoLiftTo(Sec, Low, High, PlatSpeed * 2, PlatWait, Perpetual)
  else
    DoLiftTo(Sec, Low, High, PlatSpeed, PlatWait, Perpetual);
end;

procedure TDoomWorld.DoLiftTo(const Sec: Integer; const Low, High, Speed: Single; const WaitTics: Integer;
  const Perpetual: Boolean);
var
  M: TSectorMover;
begin
  if FMap.Sectors[Sec].Mover <> nil then Exit;
  M := TSectorMover.Create(Self, Sec, mkLift);
  M.MovesCeiling := false;
  M.Speed := Speed;
  M.Target := Low;
  M.HasReturn := true;
  M.ReturnTarget := High;
  M.WaitTics := WaitTics;
  M.Perpetual := Perpetual;
  M.StartSound := 'DSPSTART';
  M.StopSound := 'DSPSTOP';
  if (M.Target = FMap.Sectors[Sec].FloorHeight) and not Perpetual then
  begin
    FreeAndNil(M);
    Exit;
  end;
  FMovers.Add(M);
  M.Start;
end;

function TDoomWorld.DoFloor(const Sec: Integer; const Target: Single; const Speed: Single;
  const ChangeTexFrom: Integer): TSectorMover;
var
  M: TSectorMover;
begin
  Result := nil;
  if FMap.Sectors[Sec].Mover <> nil then Exit;
  if Target = FMap.Sectors[Sec].FloorHeight then
  begin
    if ChangeTexFrom >= 0 then
    begin
      FMap.Sectors[Sec].FloorTex := FMap.Sectors[ChangeTexFrom].FloorTex;
      FGeometry.SectorChanged(Sec);
    end;
    Exit;
  end;
  M := TSectorMover.Create(Self, Sec, mkFloor);
  M.MovesCeiling := false;
  M.Speed := Speed;
  M.Target := Target;
  M.MoveSound := 'DSSTNMOV';
  M.StopSound := 'DSPSTOP';
  if ChangeTexFrom >= 0 then
    M.NewFloorTex := FMap.Sectors[ChangeTexFrom].FloorTex;
  FMovers.Add(M);
  M.Start;
  Result := M;
end;

procedure TDoomWorld.DoCeiling(const Sec: Integer; const Target: Single; const Speed: Single; const Crusher: Boolean;
  const Silent: Boolean);
var
  M: TSectorMover;
begin
  if FMap.Sectors[Sec].Mover <> nil then Exit;
  if (Target = FMap.Sectors[Sec].CeilingHeight) and not Crusher then Exit;
  if Crusher then
    M := TSectorMover.Create(Self, Sec, mkCrusher)
  else
    M := TSectorMover.Create(Self, Sec, mkCeiling);
  M.MovesCeiling := true;
  M.Speed := Speed;
  M.Target := Target;
  M.MoveSound := 'DSSTNMOV';
  M.StopSound := 'DSPSTOP';
  if Crusher then
  begin
    M.Perpetual := true;
    M.HasReturn := true;
    M.ReturnTarget := FMap.Sectors[Sec].CeilingHeight;
    M.WaitTics := 1;
    M.NormalSpeed := Speed;
    { Only the slow crushers slow down (not 6 / 77, the fast ones). }
    M.SlowsWhenCrushing := Speed <= CeilSpeed;
    M.Silent := Silent;
    if Silent then M.MoveSound := '';
  end;
  FMovers.Add(M);
  M.Start;
end;

procedure TDoomWorld.DoStairs(const Line: Integer; const StepSize: Integer; const Speed: Single;
  const IgnoreTexture: Boolean; const ManualSector: Integer);
var
  Tag, S, Sec, Next, L, Back, Guard: Integer;
  Height: Single;
  Tex: String;
  First: Boolean;
begin
  Tag := FMap.Linedefs[Line].Tag;
  S := -1;
  First := true;
  repeat
    { A manual (D1 / DR) Boom stair starts at the sector behind the line. }
    if ManualSector >= 0 then
    begin
      if not First then Break;
      S := ManualSector;
    end else
      S := FMap.FindSectorFromTag(Tag, S);
    First := false;
    if S < 0 then Break;
    if FMap.Sectors[S].Mover <> nil then Continue;
    Tex := FMap.Sectors[S].FloorTex;
    Height := FMap.Sectors[S].FloorHeight + StepSize;
    DoFloor(S, Height, Speed);
    Sec := S;
    Guard := 0;
    repeat
      Next := -1;
      for L in FMap.Sectors[Sec].Lines do
        if ((FMap.Linedefs[L].Flags and ML_TWOSIDED) <> 0) and (FMap.Linedefs[L].FrontSector = Sec) then
        begin
          Back := FMap.Linedefs[L].BackSector;
          if (Back >= 0) and (IgnoreTexture or (FMap.Sectors[Back].FloorTex = Tex)) and
             (FMap.Sectors[Back].Mover = nil) then
          begin
            Next := Back;
            Break;
          end;
        end;
      if Next >= 0 then
      begin
        Height := Height + StepSize;
        DoFloor(Next, Height, Speed);
        Sec := Next;
      end;
      Inc(Guard);
    until (Next < 0) or (Guard > 200);
  until false;
end;

procedure TDoomWorld.DoPillar(const Sec: Integer; const FloorTarget, CeilTarget, Speed: Single);
var
  M: TSectorMover;
  DF, DC: Single;
begin
  if FMap.Sectors[Sec].Mover <> nil then Exit;
  DF := Abs(FloorTarget - FMap.Sectors[Sec].FloorHeight);
  DC := Abs(CeilTarget - FMap.Sectors[Sec].CeilingHeight);
  if (DF = 0) and (DC = 0) then Exit;
  M := TSectorMover.Create(Self, Sec, mkPillar);
  M.MovesCeiling := false;
  M.Target := FloorTarget;
  M.CeilTarget := CeilTarget;
  { The speed is the longer move's; the other one keeps pace. }
  if DF >= DC then
  begin
    M.Speed := Speed;
    M.CeilSpeed := Speed * DC / DF;
  end else
  begin
    M.CeilSpeed := Speed;
    M.Speed := Speed * DF / DC;
  end;
  M.MoveSound := 'DSSTNMOV';
  M.StopSound := 'DSPSTOP';
  FMovers.Add(M);
  M.Start;
end;

procedure TDoomWorld.DoElevator(const Sec: Integer; const Target: Single);
var
  M: TSectorMover;
begin
  if FMap.Sectors[Sec].Mover <> nil then Exit;
  if Target = FMap.Sectors[Sec].FloorHeight then Exit;
  M := TSectorMover.Create(Self, Sec, mkElevator);
  M.MovesCeiling := false;
  M.Speed := 4; { ELEVATORSPEED }
  M.Target := Target;
  M.Gap := FMap.Sectors[Sec].CeilingHeight - FMap.Sectors[Sec].FloorHeight;
  M.MoveSound := 'DSSTNMOV';
  M.StopSound := 'DSPSTOP';
  FMovers.Add(M);
  M.Start;
end;

procedure TDoomWorld.DoToggle(const Sec: Integer);
var
  M: TSectorMover;
  A: TDoomActor;
  Up: Boolean;
begin
  M := FMap.Sectors[Sec].Mover as TSectorMover;
  if (M <> nil) and (M.Kind <> mkToggle) then Exit;
  if M = nil then
  begin
    M := TSectorMover.Create(Self, Sec, mkToggle);
    M.MovesCeiling := false;
    M.ReturnTarget := FMap.Sectors[Sec].FloorHeight;
    M.Phase := mpStasis;
    M.StopSound := 'DSPSTOP';
    FMovers.Add(M);
    FMap.Sectors[Sec].Mover := M;
  end;
  { Up to the ceiling from the bottom, else back to the original floor. }
  Up := FMap.Sectors[Sec].FloorHeight < FMap.Sectors[Sec].CeilingHeight;
  if Up then
    M.SetHeight(FMap.Sectors[Sec].CeilingHeight)
  else
    M.SetHeight(M.ReturnTarget);
  FSounds.PlayAt(M.StopSound, M.Emitter);
  if not Up then Exit;
  { The plat crushes (P_ChangeSector once): 10 damage, corpses squashed. }
  if (Player.Sector = Sec) and not Player.Dead then
    DamagePlayer(10, nil);
  for A in FActors do
    if (A.Sector = Sec) and not A.Removed then
    begin
      if (A.Info^.Kind = tkMonster) and (A.State in [asDying, asDead]) then
        CrushCorpse(A)
      else
      if ((A.Info^.Kind = tkMonster) or (A.Info^.Num = 2035)) and
         not (A.State in [asDying, asDead, asEffect, asMissile]) then
        DamageActor(A, 10, A.DoomX, A.DoomY, A.DoomZ + 32, nil, false);
    end;
end;

function TDoomWorld.FloorModel(const Sec: Integer; const Height: Single): Integer;
var
  L, O: Integer;
begin
  for L in FMap.Sectors[Sec].Lines do
  begin
    O := FMap.OtherSector(L, Sec);
    if (O >= 0) and (FMap.Sectors[O].FloorHeight = Height) then Exit(O);
  end;
  Result := -1;
end;

procedure TDoomWorld.ChangeFloorTo(const Sec, Model: Integer);
begin
  if Model < 0 then Exit;
  FMap.Sectors[Sec].FloorTex := FMap.Sectors[Model].FloorTex;
  FMap.Sectors[Sec].Special := FMap.Sectors[Model].Special;
  FGeometry.SectorChanged(Sec);
end;

procedure TDoomWorld.DoLight(const Sec: Integer; const Level: Integer);
begin
  if FMap.Sectors[Sec].LightLevel <> Level then
  begin
    FMap.Sectors[Sec].LightLevel := Level;
    FMap.Sectors[Sec].OrigLight := Level;
    FGeometry.SectorChanged(Sec);
  end;
end;

procedure TDoomWorld.DebugActivateLine(const Line, Special: Integer);
var
  Orig, Used: Integer;
  Act: TActivation;
  Ok: Boolean;
begin
  if (Line < 0) or (Line > High(FMap.Linedefs)) then Exit;
  Orig := FMap.Linedefs[Line].Special;
  if Special <> 0 then FMap.Linedefs[Line].Special := Special;
  Used := FMap.Linedefs[Line].Special;
  Ok := false;
  for Act := Low(TActivation) to High(TActivation) do
    if not Ok then
      Ok := ApplySpecial(Line, Act, false);
  WritelnLog('Line', 'line %d special %d tag %d: %s', [Line, Used,
    FMap.Linedefs[Line].Tag, BoolToStr(Ok, 'activated', 'nothing happened')]);
  FMap.Linedefs[Line].Special := Orig;
end;

procedure TDoomWorld.StopPlats(const Tag: Integer);
var
  M: TSectorMover;
begin
  for M in FMovers do
    if (M.Kind in [mkLift, mkCrusher]) and (FMap.Sectors[M.Sector].Tag = Tag) and
       (M.Phase <> mpStasis) then
    begin
      M.StasisPhase := M.Phase;
      M.Phase := mpStasis;
    end;
end;

procedure TDoomWorld.ResumeMovers(const Tag: Integer; const Kind: TMoverKind);
var
  M: TSectorMover;
begin
  for M in FMovers do
    if (M.Kind = Kind) and (M.Phase = mpStasis) and (FMap.Sectors[M.Sector].Tag = Tag) then
      M.Phase := M.StasisPhase;
end;

procedure TDoomWorld.DoDonut(const Tag: Integer);
var
  S1, S2, S3, L: Integer;
begin
  S1 := -1;
  repeat
    S1 := FMap.FindSectorFromTag(Tag, S1);
    if S1 < 0 then Break;
    if FMap.Sectors[S1].Mover <> nil then Continue;
    if Length(FMap.Sectors[S1].Lines) = 0 then Continue;
    { The ring: across the pillar's first line. }
    S2 := FMap.OtherSector(FMap.Sectors[S1].Lines[0], S1);
    if S2 < 0 then Continue;
    for L in FMap.Sectors[S2].Lines do
    begin
      S3 := FMap.OtherSector(L, S2);
      if (S3 < 0) or (S3 = S1) then Continue;
      WritelnLog('Donut', 'pillar %d and ring %d to %.0f (sector %d)', [S1, S2, FMap.Sectors[S3].FloorHeight, S3]);
      DoFloor(S2, FMap.Sectors[S3].FloorHeight, FloorSpeed / 2, S3);
      DoFloor(S1, FMap.Sectors[S3].FloorHeight, FloorSpeed / 2);
      Break;
    end;
  until false;
end;

procedure TDoomWorld.MonsterCrossLines(const A: TDoomActor; const OldX, OldY: Single);
var
  I, L, Special: Integer;
  V1, V2: TDoomVertex;
  T: Single;
begin
  for I := 0 to High(FMonsterCrossLines) do
  begin
    L := FMonsterCrossLines[I];
    Special := FMap.Linedefs[L].Special;
    { A W1 already used. }
    if not (MonsterCrossSpecial(Special) or GenMonsterTrigger(Special, true)) then Continue;
    V1 := FMap.Vertices[FMap.Linedefs[L].V1];
    V2 := FMap.Vertices[FMap.Linedefs[L].V2];
    if not SegmentsIntersect(OldX, OldY, A.DoomX, A.DoomY, V1.X, V1.Y, V2.X, V2.Y, T) then Continue;
    case Special of
      39, 97, 125, 126, 207, 208, 268, 269:
        { EV_Teleport (silent for Boom's 207 / 208 and MBF's 268 / 269):
          only from the front side. }
        if (FMap.PointOnLineSide(OldX, OldY, L) = 0) and
           TeleportActor(A, L, (Special = 207) or (Special = 208) or (Special = 268) or (Special = 269)) then
        begin
          if (Special = 39) or (Special = 125) or (Special = 207) or (Special = 268) then
            FMap.Linedefs[L].Special := 0;
          Exit; { it is somewhere else now }
        end;
      243, 244, 262, 263, 264, 265, 266, 267:
        { EV_SilentLineTeleport: reversed for 262-265. }
        if (FMap.PointOnLineSide(OldX, OldY, L) = 0) and
           LineTeleport(L, (Special >= 262) and (Special <= 265), A) then
        begin
          if (Special = 243) or (Special = 262) or (Special = 264) or (Special = 266) then
            FMap.Linedefs[L].Special := 0;
          Exit;
        end;
      else
        ApplySpecial(L, acCross, true);
    end;
  end;
end;

function TDoomWorld.LineTeleport(const Line: Integer; const Reverse: Boolean; const A: TDoomActor): Boolean;
var
  J, Fudge, Side, Sec, OldSec: Integer;
  SV1, SV2, DV1, DV2: TDoomVertex;
  SDX, SDY, DDX, DDY, Len, NX, NY, Pos, X, Y, TX, TY, TZ, Above, Turn, VX, VY: Single;
begin
  Result := false;
  if FMap.Linedefs[Line].Tag = 0 then Exit;
  SV1 := FMap.Vertices[FMap.Linedefs[Line].V1];
  SV2 := FMap.Vertices[FMap.Linedefs[Line].V2];
  SDX := SV2.X - SV1.X;
  SDY := SV2.Y - SV1.Y;
  if A = nil then
  begin
    TX := Player.X; TY := Player.Y; TZ := Player.Z; OldSec := Player.Sector;
  end else
  begin
    TX := A.DoomX; TY := A.DoomY; TZ := A.DoomZ; OldSec := A.Sector;
  end;
  Above := 0;
  if OldSec >= 0 then Above := Max(0, TZ - FMap.FloorAt(OldSec, TX, TY));
  for J := 0 to High(FMap.Linedefs) do
  begin
    if (J = Line) or (FMap.Linedefs[J].Tag <> FMap.Linedefs[Line].Tag) or
       (FMap.Linedefs[J].BackSector < 0) then Continue;
    DV1 := FMap.Vertices[FMap.Linedefs[J].V1];
    DV2 := FMap.Vertices[FMap.Linedefs[J].V2];
    DDX := DV2.X - DV1.X;
    DDY := DV2.Y - DV1.Y;
    Len := Sqrt(Sqr(DDX) + Sqr(DDY));
    if Len = 0 then Continue;
    { Where along the source line the thing crossed, 0 at its V1. }
    if Abs(SDX) > Abs(SDY) then Pos := (TX - SV1.X) / SDX else Pos := (TY - SV1.Y) / SDY;
    Turn := RadToDeg(ArcTan2(DDY, DDX) - ArcTan2(SDY, SDX));
    if Reverse then Pos := 1 - Pos else Turn := Turn + 180;
    { The same point counted from the exit line's V2. }
    X := DV2.X - Pos * DDX;
    Y := DV2.Y - Pos * DDY;
    { Out on the exit side (front, or back when reversed): step along the
      line's normal until there (Boom's fudge, 10 units). }
    if Reverse then Side := 1 else Side := 0;
    NX := DDY / Len;
    NY := -DDX / Len;
    if Side = 1 then
    begin
      NX := -NX;
      NY := -NY;
    end;
    Fudge := 10;
    while (FMap.PointOnLineSide(X, Y, J) <> Side) and (Fudge > 0) do
    begin
      X := X + NX;
      Y := Y + NY;
      Dec(Fudge);
    end;
    Sec := FMap.SectorAt(X, Y);
    if Sec < 0 then Continue;
    if A = nil then
    begin
      PlayerTeleported := true;
      PlayerTeleportX := X;
      PlayerTeleportY := Y;
      PlayerTeleportZ := FMap.FloorAt(Sec, X, Y) + Above;
      PlayerTeleportAngle := Player.Angle + Turn;
      Player.X := X;
      Player.Y := Y;
      Player.Z := PlayerTeleportZ;
      Player.Sector := Sec;
      FOldPlayerX := X;
      FOldPlayerY := Y;
      { The momentum turns with the view. }
      VX := PlayerPushVX * Cos(DegToRad(Turn)) - PlayerPushVY * Sin(DegToRad(Turn));
      VY := PlayerPushVX * Sin(DegToRad(Turn)) + PlayerPushVY * Cos(DegToRad(Turn));
      PlayerPushVX := VX;
      PlayerPushVY := VY;
      WritelnLog('Teleport', 'player through line %d to line %d at (%.0f, %.0f), angle %.0f',
        [Line, J, X, Y, PlayerTeleportAngle]);
    end else
    begin
      A.DoomX := X;
      A.DoomY := Y;
      A.DoomZ := FMap.FloorAt(Sec, X, Y) + Above;
      A.Sector := Sec;
      A.Angle := A.Angle + Turn;
      VX := A.VelX * Cos(DegToRad(Turn)) - A.VelY * Sin(DegToRad(Turn));
      VY := A.VelX * Sin(DegToRad(Turn)) + A.VelY * Cos(DegToRad(Turn));
      A.VelX := VX;
      A.VelY := VY;
      A.UpdateTransform;
      WritelnLog('Teleport', '%s through line %d to line %d at (%.0f, %.0f)', [A.Info^.Sprite, Line, J, X, Y]);
    end;
    Exit(true);
  end;
end;

function TDoomWorld.TeleportActor(const A: TDoomActor; const Line: Integer; const Silent: Boolean): Boolean;
var
  Tag, S: Integer;
  D, O: TDoomActor;
  Z: Single;
  TeleFrag: Boolean;
begin
  Result := false;
  Tag := FMap.Linedefs[Line].Tag;
  { P_TeleportMove: monsters only telefrag on MAP30. }
  TeleFrag := FMap.Name = 'MAP30';
  S := -1;
  repeat
    S := FMap.FindSectorFromTag(Tag, S);
    if S < 0 then Exit;
    for D in FActors do
      if (D.Info^.Kind = tkTeleportDest) and (D.Sector = S) then
      begin
        Z := FMap.FloorAt(S, D.DoomX, D.DoomY);
        for O in FActors do
          if (O <> A) and (not O.Removed) and O.Collides and
             (O.Info^.Kind in [tkMonster, tkDecoration, tkPickup]) and
             (O.State in [asIdle, asChase, asAttack, asPain]) and
             (Abs(O.DoomX - D.DoomX) < O.Info^.Radius + A.Info^.Radius) and
             (Abs(O.DoomY - D.DoomY) < O.Info^.Radius + A.Info^.Radius) then
          begin
            if not TeleFrag then Exit;
            DamageActor(O, 10000, O.DoomX, O.DoomY, O.DoomZ + 32, nil, false);
          end;
        if (not Player.Dead) and (Abs(Player.X - D.DoomX) < PlayerRadius + A.Info^.Radius) and
           (Abs(Player.Y - D.DoomY) < PlayerRadius + A.Info^.Radius) then
        begin
          if not TeleFrag then Exit;
          DamagePlayer(10000, A);
        end;
        if not Silent then
          SpawnFog(A.DoomX, A.DoomY, A.DoomZ, A.Sector);
        A.DoomX := D.DoomX;
        A.DoomY := D.DoomY;
        A.DoomZ := Z;
        A.Sector := S;
        A.Angle := D.Angle;
        A.VelX := 0; A.VelY := 0; A.VelZ := 0;
        A.UpdateTransform;
        if not Silent then
          SpawnFog(D.DoomX + Cos(DegToRad(D.Angle)) * 20, D.DoomY + Sin(DegToRad(D.Angle)) * 20, Z, S);
        WritelnLog('Teleport', '%s teleported to (%.0f, %.0f) by line %d', [A.Info^.Sprite, D.DoomX, D.DoomY, Line]);
        Exit(true);
      end;
  until false;
end;

procedure TDoomWorld.DoTeleport(const Line: Integer; const Silent: Boolean);
var
  Tag, S: Integer;
  A, Fog: TDoomActor;
  LineAngle, HeightAbove: Single;
begin
  if Silent then
  begin
    { EV_SilentTeleport: crossing the line straight from its front (its
      angle + 90) leaves facing the destination's angle. }
    LineAngle := RadToDeg(ArcTan2(
      FMap.Vertices[FMap.Linedefs[Line].V2].Y - FMap.Vertices[FMap.Linedefs[Line].V1].Y,
      FMap.Vertices[FMap.Linedefs[Line].V2].X - FMap.Vertices[FMap.Linedefs[Line].V1].X));
    HeightAbove := 0;
    if Player.Sector >= 0 then
      HeightAbove := Max(0, Player.Z - FMap.FloorAt(Player.Sector, Player.X, Player.Y));
  end;
  Tag := FMap.Linedefs[Line].Tag;
  S := -1;
  repeat
    S := FMap.FindSectorFromTag(Tag, S);
    if S < 0 then Break;
    for A in FActors do
      if (A.Info^.Kind = tkTeleportDest) and (A.Sector = S) then
      begin
        if Silent then
        begin
          PlayerTeleported := true;
          PlayerTeleportX := A.DoomX;
          PlayerTeleportY := A.DoomY;
          PlayerTeleportZ := FMap.FloorAt(S, A.DoomX, A.DoomY) + HeightAbove;
          PlayerTeleportAngle := Player.Angle + A.Angle - LineAngle - 90;
          Player.X := A.DoomX;
          Player.Y := A.DoomY;
          Player.Z := PlayerTeleportZ;
          Player.Sector := S;
          FOldPlayerX := Player.X;
          FOldPlayerY := Player.Y;
          WritelnLog('Teleport', 'player silently to (%.0f, %.0f), angle %.0f', [A.DoomX, A.DoomY,
            PlayerTeleportAngle]);
          Exit;
        end;
        { Fog at the departure point. }
        Fog := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekTeleFog]);
        Fog.State := asEffect;
        Fog.Bright := true;
        Fog.DoomX := Player.X; Fog.DoomY := Player.Y; Fog.DoomZ := Player.Z;
        Fog.Sector := Player.Sector;
        Fog.Collides := false; Fog.Pickable := false;
        Fog.SetLight(255);
        Fog.PlaySequence('ABABCDEFGHIJ', 6, false);
        Fog.UpdateTransform;
        FActors.Add(Fog);
        FThingsGroup.Add(Fog);
        FSounds.PlayAt('DSTELEPT', Fog);

        PlayerTeleported := true;
        PlayerTeleportX := A.DoomX;
        PlayerTeleportY := A.DoomY;
        PlayerTeleportZ := FMap.FloorAt(S, A.DoomX, A.DoomY);
        PlayerTeleportAngle := A.Angle;
        Player.X := A.DoomX;
        Player.Y := A.DoomY;
        Player.Z := PlayerTeleportZ;
        Player.Sector := S;
        FOldPlayerX := Player.X;
        FOldPlayerY := Player.Y;

        Fog := TDoomActor.Create(nil, FGraphics, FSpriteBatch, @EffectInfos[ekTeleFog]);
        Fog.State := asEffect;
        Fog.Bright := true;
        Fog.DoomX := A.DoomX + Cos(DegToRad(A.Angle)) * 20;
        Fog.DoomY := A.DoomY + Sin(DegToRad(A.Angle)) * 20;
        Fog.DoomZ := PlayerTeleportZ;
        Fog.Sector := S;
        Fog.Collides := false; Fog.Pickable := false;
        Fog.SetLight(255);
        Fog.PlaySequence('ABABCDEFGHIJ', 6, false);
        Fog.UpdateTransform;
        FActors.Add(Fog);
        FThingsGroup.Add(Fog);
        FSounds.PlayOwn('DSTELEPT');
        WritelnLog('Teleport', 'player to (%.0f, %.0f) by line %d', [Player.X, Player.Y, Line]);
        Exit;
      end;
  until false;
end;

function TDoomWorld.ApplySpecial(const Line: Integer; const Activation: TActivation; const ByMonster: Boolean): Boolean;
var
  Special, Tag, Back, Front, S: Integer;
  Repeatable, Done: Boolean;

  { Iterate tagged sectors: returns next or -1. }
  function NextTagged(var Iter: Integer): Boolean;
  begin
    Iter := FMap.FindSectorFromTag(Tag, Iter);
    Result := Iter >= 0;
  end;

  procedure TaggedDoors(const Open, Close, Blaze: Boolean; const Wait: Integer);
  var
    I: Integer;
  begin
    I := -1;
    while NextTagged(I) do DoDoor(I, Open, Close, Blaze, Wait);
  end;

  procedure TaggedLifts(const Blaze, Perpetual: Boolean);
  var
    I: Integer;
  begin
    I := -1;
    while NextTagged(I) do DoLift(I, Blaze, Perpetual);
  end;

  procedure SwitchSound;
  begin
    if (Activation = acUse) and not ByMonster then
      FSounds.PlayAt('DSSWTCHN', FPlayerEmitter);
  end;

  function ManualDoor(const Blaze, StayOpen: Boolean): Boolean;
  begin
    Result := false;
    if Back < 0 then Exit;
    DoDoor(Back, true, not StayOpen, Blaze, DoorWait);
    Result := true;
  end;

  { A floor move that takes Model's texture and special when it ends. }
  procedure FloorAndChange(const Sec: Integer; const Target, Speed: Single; const Model: Integer);
  var
    Mover: TSectorMover;
  begin
    if FMap.Sectors[Sec].Mover <> nil then Exit;
    Mover := DoFloor(Sec, Target, Speed, Model);
    if Model < 0 then Exit;
    if Mover <> nil then
    begin
      Mover.ChangeSpecial := true;
      Mover.NewSpecial := FMap.Sectors[Model].Special;
    end else
      FMap.Sectors[Sec].Special := FMap.Sectors[Model].Special;
  end;

  { Boom's extended types 142-241 (in the vanilla style, by number). }
  function BoomExtended: Boolean;
  var
    I: Integer;
  begin
    Result := true;
    I := -1;
    case Special of
      { Floors }
      142, 147, 178: while NextTagged(I) do DoFloor(I, FMap.Sectors[I].FloorHeight + 512, FloorSpeed);
      143, 148: while NextTagged(I) do DoFloor(I, FMap.Sectors[I].FloorHeight + 24, FloorSpeed / 2, Front);
      144, 149: while NextTagged(I) do DoFloor(I, FMap.Sectors[I].FloorHeight + 32, FloorSpeed / 2, Front);
      158, 176: while NextTagged(I) do DoFloor(I, FloorRaiseToTexture(I), FloorSpeed);
      159, 177:
        while NextTagged(I) do
          FloorAndChange(I, FMap.LowestFloorSurrounding(I), FloorSpeed,
            FloorModel(I, FMap.LowestFloorSurrounding(I)));
      160, 179: while NextTagged(I) do FloorAndChange(I, FMap.Sectors[I].FloorHeight + 24, FloorSpeed, Front);
      161, 180: while NextTagged(I) do DoFloor(I, FMap.Sectors[I].FloorHeight + 24, FloorSpeed);
      219, 220, 221, 222:
        while NextTagged(I) do DoFloor(I, FMap.NextLowestFloor(I, FMap.Sectors[I].FloorHeight), FloorSpeed);
      { Texture and type changes without moving: from the line's front
        sector (153, 154, 189, 190) or a neighbour at the same height. }
      153, 154, 189, 190: while NextTagged(I) do ChangeFloorTo(I, Front);
      239, 240, 241: while NextTagged(I) do ChangeFloorTo(I, FloorModel(I, FMap.Sectors[I].FloorHeight));
      146, 155, 191: DoDonut(Tag);
      { Lifts }
      162, 181: begin ResumeMovers(Tag, mkLift); TaggedLifts(false, true); end;
      163, 182, 168, 188: StopPlats(Tag);
      { Ceilings and crushers }
      145, 152: while NextTagged(I) do DoCeiling(I, FMap.Sectors[I].FloorHeight, CeilSpeed, false);
      151, 166, 186: while NextTagged(I) do DoCeiling(I, FMap.HighestCeilingSurrounding(I), CeilSpeed, false);
      167, 187: while NextTagged(I) do DoCeiling(I, FMap.Sectors[I].FloorHeight + 8, CeilSpeed, false);
      { These only lower: a higher target stops at the ceiling itself. }
      199, 201, 203, 205:
        while NextTagged(I) do
          DoCeiling(I, Min(FMap.LowestCeilingSurrounding(I), FMap.Sectors[I].CeilingHeight), CeilSpeed, false);
      200, 202, 204, 206:
        while NextTagged(I) do
          DoCeiling(I, Min(FMap.HighestFloorSurrounding(I), FMap.Sectors[I].CeilingHeight), CeilSpeed, false);
      150, 165, 185:
        begin
          ResumeMovers(Tag, mkCrusher);
          while NextTagged(I) do DoCeiling(I, FMap.Sectors[I].FloorHeight + 8, CeilSpeed, true, true);
        end;
      164, 183:
        begin
          ResumeMovers(Tag, mkCrusher);
          while NextTagged(I) do DoCeiling(I, FMap.Sectors[I].FloorHeight + 8, CeilSpeed * 2, true);
        end;
      184:
        begin
          ResumeMovers(Tag, mkCrusher);
          while NextTagged(I) do DoCeiling(I, FMap.Sectors[I].FloorHeight + 8, CeilSpeed, true);
        end;
      { Doors: close, 30 s, open }
      175, 196: TaggedDoors(false, true, false, 30 * TicRate);
      { Lights }
      156, 172, 193: while NextTagged(I) do StartStrobe(I);
      157, 173, 194: while NextTagged(I) do DoLight(I, FMap.MinSurroundingLight(I, FMap.Sectors[I].LightLevel));
      169, 192: while NextTagged(I) do DoLight(I, FMap.MaxSurroundingLight(I, 0));
      170: while NextTagged(I) do DoLight(I, 35);
      171: while NextTagged(I) do DoLight(I, 255);
      { Elevators: to the next higher / lower floor, or the line's front
        sector's floor }
      227, 228, 229, 230: while NextTagged(I) do DoElevator(I, FMap.NextHighestFloor(I, FMap.Sectors[I].FloorHeight));
      231, 232, 233, 234: while NextTagged(I) do DoElevator(I, FMap.NextLowestFloor(I, FMap.Sectors[I].FloorHeight));
      235, 236, 237, 238: if Front >= 0 then while NextTagged(I) do DoElevator(I, FMap.Sectors[Front].FloorHeight);
      211, 212: while NextTagged(I) do DoToggle(I);
      { Teleports }
      174, 195: DoTeleport(Line);
      207, 208, 209, 210: DoTeleport(Line, true);
      else Result := false;
    end;
  end;

begin
  Result := false;
  Special := FMap.Linedefs[Line].Special;
  Tag := FMap.Linedefs[Line].Tag;
  Back := FMap.Linedefs[Line].BackSector;
  Front := FMap.Linedefs[Line].FrontSector;
  if Special = 0 then Exit;
  if Special >= UdmfSpecialBase then
    Exit(ApplyUdmfSpecial(Line, Activation, ByMonster));
  if IsGeneralized(Special) then
    Exit(ApplyGeneralized(Line, Activation, ByMonster));
  Done := false;
  Repeatable := false;

  { Monsters only open plain doors. }
  if ByMonster and not (Special in [1, 117, 2, 4, 108, 90, 105, 86, 106, 10, 88, 39, 97, 125, 126]) then Exit;

  case Activation of
    acUse:
      case Special of
        1: Done := ManualDoor(false, false);
        117: Done := ManualDoor(true, false);
        31: begin Done := ManualDoor(false, true); if Done then FMap.Linedefs[Line].Special := 0; end;
        118: begin Done := ManualDoor(true, true); if Done then FMap.Linedefs[Line].Special := 0; end;
        26: if CheckKey(Line, keyBlue, skullBlue, true) then Done := ManualDoor(false, false) else Exit(true);
        27: if CheckKey(Line, keyYellow, skullYellow, true) then Done := ManualDoor(false, false) else Exit(true);
        28: if CheckKey(Line, keyRed, skullRed, true) then Done := ManualDoor(false, false) else Exit(true);
        32: if CheckKey(Line, keyBlue, skullBlue, true) then begin Done := ManualDoor(false, true); FMap.Linedefs[Line].Special := 0; end else Exit(true);
        33: if CheckKey(Line, keyRed, skullRed, true) then begin Done := ManualDoor(false, true); FMap.Linedefs[Line].Special := 0; end else Exit(true);
        34: if CheckKey(Line, keyYellow, skullYellow, true) then begin Done := ManualDoor(false, true); FMap.Linedefs[Line].Special := 0; end else Exit(true);

        { S1 }
        29: begin TaggedDoors(true, true, false, DoorWait); Done := true; end;
        50: begin TaggedDoors(false, false, false, 0); Done := true; end;
        103: begin TaggedDoors(true, false, false, 0); Done := true; end;
        111: begin TaggedDoors(true, true, true, DoorWait); Done := true; end;
        112: begin TaggedDoors(true, false, true, 0); Done := true; end;
        113: begin TaggedDoors(false, false, true, 0); Done := true; end;
        133: if CheckKey(Line, keyBlue, skullBlue, false) then begin TaggedDoors(true, false, true, 0); Done := true; end else Exit(true);
        135: if CheckKey(Line, keyRed, skullRed, false) then begin TaggedDoors(true, false, true, 0); Done := true; end else Exit(true);
        137: if CheckKey(Line, keyYellow, skullYellow, false) then begin TaggedDoors(true, false, true, 0); Done := true; end else Exit(true);
        { SR }
        63: begin TaggedDoors(true, true, false, DoorWait); Done := true; Repeatable := true; end;
        42: begin TaggedDoors(false, false, false, 0); Done := true; Repeatable := true; end;
        61: begin TaggedDoors(true, false, false, 0); Done := true; Repeatable := true; end;
        114: begin TaggedDoors(true, true, true, DoorWait); Done := true; Repeatable := true; end;
        115: begin TaggedDoors(true, false, true, 0); Done := true; Repeatable := true; end;
        116: begin TaggedDoors(false, false, true, 0); Done := true; Repeatable := true; end;
        99: if CheckKey(Line, keyBlue, skullBlue, false) then begin TaggedDoors(true, false, true, 0); Done := true; Repeatable := true; end else Exit(true);
        134: if CheckKey(Line, keyRed, skullRed, false) then begin TaggedDoors(true, false, true, 0); Done := true; Repeatable := true; end else Exit(true);
        136: if CheckKey(Line, keyYellow, skullYellow, false) then begin TaggedDoors(true, false, true, 0); Done := true; Repeatable := true; end else Exit(true);

        { Lifts }
        21: begin TaggedLifts(false, false); Done := true; end;
        62: begin TaggedLifts(false, false); Done := true; Repeatable := true; end;
        122: begin TaggedLifts(true, false); Done := true; end;
        123: begin TaggedLifts(true, false); Done := true; Repeatable := true; end;

        { Floors S1 }
        18: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed); Done := true; end;
        23: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed); Done := true; end;
        71: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S) + 8, FloorSpeed * 4); Done := true; end;
        55: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S) - 8, FloorSpeed); Done := true; end;
        101: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S), FloorSpeed); Done := true; end;
        102: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S), FloorSpeed); Done := true; end;
        131: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed * 4); Done := true; end;
        140: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 512, FloorSpeed); Done := true; end;
        14: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 32, FloorSpeed / 2, Front); Done := true; end;
        15: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed / 2, Front); Done := true; end;
        20: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed / 2, Front); Done := true; end;
        { Floors SR }
        60: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        64: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        65: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S) - 8, FloorSpeed); Done := true; Repeatable := true; end;
        69: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed); Done := true; Repeatable := true; end;
        70: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S) + 8, FloorSpeed * 4); Done := true; Repeatable := true; end;
        132: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed * 4); Done := true; Repeatable := true; end;
        45: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        66: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed / 2, Front); Done := true; Repeatable := true; end;
        67: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 32, FloorSpeed / 2, Front); Done := true; Repeatable := true; end;
        68: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed / 2, Front); Done := true; Repeatable := true; end;

        { Ceilings }
        41: begin S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight, CeilSpeed, false); Done := true; end;
        43: begin S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight, CeilSpeed, false); Done := true; Repeatable := true; end;
        49: begin ResumeMovers(Tag, mkCrusher); S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight + 8, CeilSpeed, true); Done := true; end;

        { Stairs }
        7: begin DoStairs(Line, 8, FloorSpeed / 4); Done := true; end;
        127: begin DoStairs(Line, 16, FloorSpeed * 4); Done := true; end;

        { Lights }
        138: begin S := -1; while NextTagged(S) do DoLight(S, 255); Done := true; Repeatable := true; end;
        139: begin S := -1; while NextTagged(S) do DoLight(S, 35); Done := true; Repeatable := true; end;

        { Exits }
        11: begin FSounds.PlayOwn('DSSWTCHX'); FExitRequested := true; FSecretExit := false; Exit(true); end;
        51: begin FSounds.PlayOwn('DSSWTCHX'); FExitRequested := true; FSecretExit := true; Exit(true); end;

        9: begin DoDonut(Tag); Done := true; end;

        { Boom S1 / SR }
        158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175,
        189, 203, 204, 209, 221, 241, 229, 233, 237:
          Done := BoomExtended;
        176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 190, 191, 192, 193, 194, 195, 196,
        205, 206, 210, 222, 230, 234, 238, 211:
          begin
            Done := BoomExtended;
            Repeatable := true;
          end;
      end;

    acCross:
      case Special of
        2: begin TaggedDoors(true, false, false, 0); Done := true; end;
        3: begin TaggedDoors(false, false, false, 0); Done := true; end;
        4: begin TaggedDoors(true, true, false, DoorWait); Done := true; end;
        16: begin TaggedDoors(false, true, false, 30 * TicRate); Done := true; end;
        108: begin TaggedDoors(true, true, true, DoorWait); Done := true; end;
        109: begin TaggedDoors(true, false, true, 0); Done := true; end;
        110: begin TaggedDoors(false, false, true, 0); Done := true; end;
        75: begin TaggedDoors(false, false, false, 0); Done := true; Repeatable := true; end;
        76: begin TaggedDoors(false, true, false, 30 * TicRate); Done := true; Repeatable := true; end;
        86: begin TaggedDoors(true, false, false, 0); Done := true; Repeatable := true; end;
        90: begin TaggedDoors(true, true, false, DoorWait); Done := true; Repeatable := true; end;
        105: begin TaggedDoors(true, true, true, DoorWait); Done := true; Repeatable := true; end;
        106: begin TaggedDoors(true, false, true, 0); Done := true; Repeatable := true; end;
        107: begin TaggedDoors(false, false, true, 0); Done := true; Repeatable := true; end;

        10: begin TaggedLifts(false, false); Done := true; end;
        121: begin TaggedLifts(true, false); Done := true; end;
        88: begin TaggedLifts(false, false); Done := true; Repeatable := true; end;
        120: begin TaggedLifts(true, false); Done := true; Repeatable := true; end;
        53: begin ResumeMovers(Tag, mkLift); TaggedLifts(false, true); Done := true; end;
        87: begin ResumeMovers(Tag, mkLift); TaggedLifts(false, true); Done := true; Repeatable := true; end;
        54: begin StopPlats(Tag); Done := true; end;
        89: begin StopPlats(Tag); Done := true; Repeatable := true; end;

        5: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S), FloorSpeed); Done := true; end;
        19: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S), FloorSpeed); Done := true; end;
        22: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed / 2, Front); Done := true; end;
        30, 96: begin S := -1; while NextTagged(S) do DoFloor(S, FloorRaiseToTexture(S), FloorSpeed); Done := true; Repeatable := Special = 96; end;
        36: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S) + 8, FloorSpeed * 4); Done := true; end;
        37: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed, Front); Done := true; end;
        38: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed); Done := true; end;
        56: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S) - 8, FloorSpeed); Done := true; end;
        58: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed); Done := true; end;
        59: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed, Front); Done := true; end;
        119: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed); Done := true; end;
        130: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed * 4); Done := true; end;
        82: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        83: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        84: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestFloorSurrounding(S), FloorSpeed, Front); Done := true; Repeatable := true; end;
        91: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S), FloorSpeed); Done := true; Repeatable := true; end;
        92: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed); Done := true; Repeatable := true; end;
        93: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.Sectors[S].FloorHeight + 24, FloorSpeed, Front); Done := true; Repeatable := true; end;
        94: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S) - 8, FloorSpeed); Done := true; Repeatable := true; end;
        95: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed / 2, Front); Done := true; Repeatable := true; end;
        98: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.HighestFloorSurrounding(S) + 8, FloorSpeed * 4); Done := true; Repeatable := true; end;
        128: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed); Done := true; Repeatable := true; end;
        129: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed * 4); Done := true; Repeatable := true; end;

        40: begin S := -1; while NextTagged(S) do DoCeiling(S, FMap.HighestCeilingSurrounding(S), CeilSpeed, false); Done := true; end;
        44: begin S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight + 8, CeilSpeed, false); Done := true; end;
        72: begin S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight + 8, CeilSpeed, false); Done := true; Repeatable := true; end;
        6, 25, 141: begin ResumeMovers(Tag, mkCrusher); S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight + 8, CeilSpeed * IfThen(Special = 6, 2, 1), true, Special = 141); Done := true; end;
        73, 77: begin ResumeMovers(Tag, mkCrusher); S := -1; while NextTagged(S) do DoCeiling(S, FMap.Sectors[S].FloorHeight + 8, CeilSpeed * IfThen(Special = 77, 2, 1), true); Done := true; Repeatable := true; end;
        57: begin StopPlats(Tag); Done := true; end;
        74: begin StopPlats(Tag); Done := true; Repeatable := true; end;

        8: begin DoStairs(Line, 8, FloorSpeed / 4); Done := true; end;
        100: begin DoStairs(Line, 16, FloorSpeed * 4); Done := true; end;

        12: begin S := -1; while NextTagged(S) do DoLight(S, FMap.MaxSurroundingLight(S, 0)); Done := true; end;
        13: begin S := -1; while NextTagged(S) do DoLight(S, 255); Done := true; end;
        35: begin S := -1; while NextTagged(S) do DoLight(S, 35); Done := true; end;
        104: begin S := -1; while NextTagged(S) do DoLight(S, FMap.MinSurroundingLight(S, 255)); Done := true; end;
        79: begin S := -1; while NextTagged(S) do DoLight(S, 35); Done := true; Repeatable := true; end;
        80: begin S := -1; while NextTagged(S) do DoLight(S, FMap.MaxSurroundingLight(S, 0)); Done := true; Repeatable := true; end;
        81: begin S := -1; while NextTagged(S) do DoLight(S, 255); Done := true; Repeatable := true; end;
        17: begin S := -1; while NextTagged(S) do FMap.Sectors[S].Special := 2; Done := true; end;

        39: begin if not ByMonster then DoTeleport(Line); Done := true; end;
        97: begin if not ByMonster then DoTeleport(Line); Done := true; Repeatable := true; end;
        125, 126, 264..269: Exit(false); { monsters only }
        243: begin Done := LineTeleport(Line, false, nil); end;
        244: begin Done := LineTeleport(Line, false, nil); Repeatable := true; end;
        262: begin Done := LineTeleport(Line, true, nil); end;
        263: begin Done := LineTeleport(Line, true, nil); Repeatable := true; end;

        52: begin FExitRequested := true; FSecretExit := false; Exit(true); end;
        124: begin FExitRequested := true; FSecretExit := true; Exit(true); end;

        { Boom W1 / WR }
        142, 143, 144, 145, 146, 153, 199, 200, 207, 219, 239, 227, 231, 235:
          Done := BoomExtended;
        147, 148, 149, 150, 151, 152, 154, 155, 156, 157, 201, 202, 208, 220, 240, 228, 232, 236, 212:
          begin
            Done := BoomExtended;
            Repeatable := true;
          end;
      end;

    acShoot:
      case Special of
        24: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.LowestCeilingSurrounding(S), FloorSpeed); Done := true; end;
        46: begin TaggedDoors(true, false, false, 0); Done := true; Repeatable := true; end;
        47: begin S := -1; while NextTagged(S) do DoFloor(S, FMap.NextHighestFloor(S, FMap.Sectors[S].FloorHeight), FloorSpeed / 2, Front); Done := true; end;
        { Boom G1 exits }
        197: begin ChangeLineButton(Line, false); FExitRequested := true; FSecretExit := false; Exit(true); end;
        198: begin ChangeLineButton(Line, false); FExitRequested := true; FSecretExit := true; Exit(true); end;
      end;
  end;

  if not Done then Exit(false);
  Result := true;
  if Activation = acUse then
  begin
    if not (Special in [1, 26, 27, 28, 31, 32, 33, 34, 117, 118]) then
    begin
      SwitchSound;
      ChangeLineButton(Line, Repeatable);
    end;
  end else if Activation = acShoot then
    ChangeLineButton(Line, Repeatable);
  if not Repeatable then
    FMap.Linedefs[Line].Special := 0;
end;

{$I doomworld_save.inc}
{$I doomworld_generalized.inc}
{$I doomworld_acs.inc}
{$I doomworld_udmf.inc}

initialization
  InitEffectInfos;
end.
