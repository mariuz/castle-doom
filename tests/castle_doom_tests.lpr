{ Unit tests of the engine-independent Doom* units: WAD reading, map BSP
  loading (every node format), MUS / MIDI parsing and rendering (both
  synthesizers, the envelope) and DeHackEd parsing, on the Freedoom WADs
  in data/wads. Gameplay is covered by the --autotest runs
  (tools/run_autotests.py); these cover the parsers without a window.

  The node-format tests read the PWADs tools/make_znodes.py and
  tools/make_glnodes.py write into tools/testdata/nodes/ (gitignored, 1.6
  MB; CI generates them first) and are skipped with a note when they are
  missing.

  Build and run from the project root (CI does the same):
    castle-engine simple-compile tests/castle_doom_tests.lpr
    tests/castle_doom_tests --all --format=plain }
program castle_doom_tests;

{$mode objfpc}{$H+}
{$unitpath ../code}

uses FpJson, SysUtils, Classes, Math, fpcunit, testregistry, consoletestrunner,
  CastleVectors, CastleImages, CastleUriUtils, CastleGameControllers, CastleKeysMouse,
  DoomWad, DoomGraphics, DoomSound, DoomWipe, DoomMap, DoomMusic, DoomOpl3, DoomThings, DoomDehacked, DoomStates, GameGamepad, GameSettings, GameTouch, GameLogFilter, DoomMapInfo, DoomWorld, DoomIntermission, DoomFinale,
  DoomGeneralized, DoomWiScript, DoomRandomMap, DoomDemo, DoomLighting, X3DNodes, X3DFields, DoomCaptions, DoomMenu, DoomEditMap, DoomNodeBuilder, DoomExport, X3DLoad, DoomUdmf, DoomGldefs, DoomAcs, DoomSoundSeq, DoomTerrain;

function DataPath(const Name: String): String;
begin
  { The tests run from the project root or from tests/. }
  Result := 'data/wads/' + Name;
  if not FileExists(Result) then
    Result := '../data/wads/' + Name;
end;

function WadUrl(const Name: String): String;
begin
  Result := FilenameToUriSafe(ExpandFileName(DataPath(Name)));
end;

type
  TBooleanArray = array of Boolean;

  TTestWad = class(TTestCase)
  published
    procedure TestPhase1;
    procedure TestPhase2;
    procedure TestBoomLumps;
    procedure TestUploads;
    procedure TestLogFilter;
    procedure TestUMapInfo;
    procedure TestZMapInfo;
    procedure TestIntermission;
    procedure TestLanguage;
    procedure TestWiScript;
    procedure TestDemoFile;
    procedure TestDemoCompact;
  end;

  TTestMap = class(TTestCase)
  strict private
    procedure CheckNodeWad(const FileName, ExpectedFormat: String;
      const Subsectors, Area: Integer);
  published
    procedure TestE1M1Bsp;
    procedure TestMap01;
    procedure TestZDoomNodes;
    procedure TestGlBspNodes;
    procedure TestLineGrid;
    procedure TestGeneralized;
    procedure TestScrollers;
    procedure TestUdmf;
    procedure TestGldefs;
    procedure TestAcs;
    procedure TestAcsLibraries;
    procedure TestSlopes;
    procedure Test3dFloors;
    procedure Test3dWater;
    procedure Test3dWaterSplash;
    procedure TestThingSpecials;
    procedure TestHexenFormat;
    procedure TestLineBlocking;
    procedure TestPolyobjs;
    procedure TestSoundSeq;
    procedure TestTerrain;
    procedure TestDynScrollers;
    procedure TestDeepWater;
    procedure TestSectorSkies;
    procedure TestFriction;
    procedure TestTranslucency;
    procedure TestTransfers;
    procedure TestRandomMaps;
  end;

  TTestMusic = class(TTestCase)
  strict private
    procedure CheckEnvelope(const Fm: Boolean);
  published
    procedure TestParseMidi;
    procedure TestParseMus;
    procedure TestRenderMus;
    procedure TestRejectGarbage;
    procedure TestOpl3Synth;
    procedure TestEnvelopeFm;
    procedure TestEnvelopeOpl3;
    procedure TestSoundFalloff;
    procedure TestSoundChannels;
  end;

  TTestDehacked = class(TTestCase)
  published
    procedure TestFreedoomLump;
    procedure TestPatchFile;
    procedure TestTranslucentBits;
    procedure TestBexRenames;
    procedure TestWeaponChains;
    procedure TestMbf21;
  end;

  TTestGamepad = class(TTestCase)
  strict private
    FMenu: TDoomMenuScreen;
    FMenuRequests: String;
    procedure MenuAction(const Action: TDoomMenuAction);
  published
    procedure TestWebPadMapping;
    procedure TestPadBindings;
    procedure TestKeyBindings;
    procedure TestBestTimes;
    procedure TestGamma;
    procedure TestCaptions;
    procedure TestWipeStyles;
    procedure TestDynamicLights;
    procedure TestCustomGamePage;
    procedure TestTouchControls;
  end;

  TTestEditor = class(TTestCase)
  strict private
    FTriangles, FShapes: Integer;
    procedure CountTriangles(Node: TX3DNode);
    procedure CountShape(Node: TX3DNode);
    procedure CheckEditRoundTrip(const IwadName, MapName: String; const Tolerance: Double);
  published
    procedure TestEditRoundTrip;
    procedure TestEditOperations;
    procedure TestSceneExport;
    procedure TestEditWalls;
    procedure TestEditCutDelete;
    procedure TestEditFlipOutline;
    procedure TestEditUdmf;
  end;

  TTestStates = class(TTestCase)
  published
    procedure TestVanillaTable;
    procedure TestDerivedSequences;
  end;

{ TTestWad }

{ Boom's ANIMATED and SWITCHES lumps of tools/testdata/boom.wad
  (tools/make_boom_wad.py). }
{ Files the browser's picker gives (upload:/NAME): loaded from memory,
  gone ones reported by WadUrlAvailable instead of raising. }
{ A stand-in for the upload store (the browser's IndexedDB). }
var
  TestStore: TStringList;

procedure TestKeep(const Url: String; const Data: TMemoryStream);
var
  S: String;
begin
  SetLength(S, Data.Size);
  if Data.Size > 0 then Move(Data.Memory^, S[1], Data.Size);
  TestStore.Values[Url] := S;
end;

function TestRestore(const Url: String): TMemoryStream;
var
  S: String;
begin
  Result := nil;
  if TestStore.IndexOfName(Url) < 0 then Exit;
  S := TestStore.Values[Url];
  Result := TMemoryStream.Create;
  if S <> '' then Result.WriteBuffer(S[1], Length(S));
end;

procedure TestForget(const Url: String);
begin
  if TestStore.IndexOfName(Url) >= 0 then
    TestStore.Delete(TestStore.IndexOfName(Url));
end;

procedure TTestWad.TestUploads;
var
  W: TDoomWad;
  Data: TMemoryStream;
  Path, Url, Text: String;
  Maps: TStringList;
begin
  Path := 'tools/testdata/boom.wad';
  if not FileExists(Path) then Path := '../tools/testdata/boom.wad';
  AssertFalse('not yet', WadUrlAvailable('upload:/boom.wad'));
  AssertTrue('other URLs', WadUrlAvailable('castle-data:/x.wad'));
  Data := TMemoryStream.Create;
  try
    Data.LoadFromFile(Path);
    Url := RegisterUpload('/some/dir/boom.wad', Data);
  finally
    FreeAndNil(Data);
  end;
  AssertEquals('url', 'upload:/boom.wad', Url);
  AssertTrue('available', WadUrlAvailable(Url));
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(Url);
    AssertTrue('its ANIMATED lump', W.FindLump('ANIMATED') >= 0);
    AssertTrue('described', Pos('boom.wad', W.Description) > 0);
  finally
    FreeAndNil(W);
  end;
  { A PWAD's maps from its directory alone (the map editor's Ctrl+O). }
  Maps := WadFileMapNames(FilenameToUriSafe(ExpandFileName(
    StringReplace(Path, 'boom.wad', 'generalized.wad', []))));
  try
    AssertTrue('a WAD', Maps <> nil);
    AssertEquals('its map', 'E1M1', Maps.CommaText);
  finally
    FreeAndNil(Maps);
  end;
  Maps := WadFileMapNames(Url);
  try
    AssertTrue('boom.wad has no map', (Maps <> nil) and (Maps.Count = 0));
  finally
    FreeAndNil(Maps);
  end;
  AssertTrue('readable upload', WadUrlReadable(Url));
  AssertFalse('a missing file', WadUrlReadable('file:///no/such.wad'));
  AssertTrue('random maps', WadUrlReadable('random:/42'));
  { The store keeps a new upload and gives it back after the memory lost
    it (a reloaded page); forgetting drops it from both. }
  TestStore := TStringList.Create;
  try
    OnKeepUpload := @TestKeep;
    OnRestoreUpload := @TestRestore;
    OnForgetUpload := @TestForget;
    Data := TMemoryStream.Create;
    try
      Data.WriteBuffer(PChar('PWAD')^, 4);
      Url := RegisterUpload('kept.wad', Data);
    finally
      FreeAndNil(Data);
    end;
    AssertEquals('kept', 1, TestStore.Count);
    OnForgetUpload := nil;
    ForgetUpload(Url);                 { the memory only }
    OnForgetUpload := @TestForget;
    AssertEquals('still stored', 1, TestStore.Count);
    AssertTrue('restored', UploadText(Url, Text));
    AssertEquals('its bytes', 'PWAD', Text);
    ForgetUpload(Url);
    AssertEquals('forgotten', 0, TestStore.Count);
    AssertFalse('gone', WadUrlAvailable(Url));
  finally
    OnKeepUpload := nil;
    OnRestoreUpload := nil;
    OnForgetUpload := nil;
    FreeAndNil(TestStore);
  end;
end;

procedure TTestWad.TestBoomLumps;
var
  W: TDoomWad;
  Path: String;
  Anims: TAnimDefs;
  Switches: TSwitchDefs;
begin
  Path := 'tools/testdata/boom.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/boom.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    Anims := ParseAnimatedLump(W.LumpBytes(W.FindLump('ANIMATED')));
    AssertEquals('animations', 2, Length(Anims));
    AssertTrue('first is a flat', Anims[0].IsFlat);
    AssertEquals('first start', 'NUKAGE1', Anims[0].First);
    AssertEquals('first end', 'NUKAGE3', Anims[0].Last);
    AssertEquals('first speed', 4, Anims[0].Speed);
    AssertFalse('second is a texture', Anims[1].IsFlat);
    AssertEquals('second speed', 16, Anims[1].Speed);
    Switches := ParseSwitchesLump(W.LumpBytes(W.FindLump('SWITCHES')), 2);
    AssertEquals('Doom 1 switches', 2, Length(Switches));
    AssertEquals('switch off', 'SW1BRN1', Switches[0].Off);
    AssertEquals('switch on', 'STARTAN3', Switches[0].On_);
    AssertEquals('commercial switches', 3, Length(ParseSwitchesLump(W.LumpBytes(W.FindLump('SWITCHES')), 3)));
  finally
    FreeAndNil(W);
  end;
end;

{ UMAPINFO parsing (DoomMapInfo) and the lookups that use it, on
  tools/testdata/umapinfo.wad (tools/make_umapinfo_wad.py). }
procedure TTestWad.TestZMapInfo;
var
  W: TDoomWad;
  Path: String;
  List: TMapInfoList;
  Errors: TStringList;
  E: TMapInfoEntry;
  I: Integer;
begin
  List := TMapInfoList.Create(true);
  Errors := TStringList.Create;
  try
    { The old, line-based syntax with ";" comments and clusterdef. }
    AssertEquals('old maps', 2, ParseZMapInfo(
      '; old style' + LineEnding +
      'map E1M1 "Old Hangar"' + LineEnding +
      'next E1M2' + LineEnding +
      'secretnext E1M9' + LineEnding +
      'par 45 ; seconds' + LineEnding +
      'sky1 SKY2 0' + LineEnding +
      'cluster 3' + LineEnding +
      'nointermission' + LineEnding +
      'music D_E1M7' + LineEnding +
      'map E1M2 "Second"' + LineEnding +
      'cluster 4' + LineEnding +
      'clusterdef 3' + LineEnding +
      'exittext "Old text"' + LineEnding +
      'flat SLIME16' + LineEnding, List, Errors));
    E := List[0];
    AssertEquals('name', 'Old Hangar', E.LevelName);
    AssertEquals('next', 'E1M2', E.Next);
    AssertEquals('secret', 'E1M9', E.NextSecret);
    AssertEquals('par', 45, E.ParTime);
    AssertEquals('sky', 'SKY2', E.SkyTexture);
    AssertEquals('music', 'D_E1M7', E.Music);
    AssertTrue('flag without a value', E.NoIntermission);
    AssertEquals('cluster 3 -> 4: its exit text', 'Old text', E.InterText);
    AssertEquals('backdrop', 'SLIME16', E.InterBackdrop);
    AssertEquals('secret exit to no cluster: the text too', 'Old text', E.InterTextSecret);
    AssertEquals('second map', 'Second', List[1].LevelName);
    AssertFalse('second keeps no flag', List[1].NoIntermission);
    AssertEquals('no errors', 0, Errors.Count);

    { The new syntax from tools/testdata/mapinfo.wad. }
    List.Clear;
    Path := 'tools/testdata/mapinfo.wad';
    if not FileExists(Path) then
      Path := '../tools/testdata/mapinfo.wad';
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
      LoadMapInfo(W);
      E := MapInfoFor('E1M1');
      AssertTrue('E1M1', E <> nil);
      AssertEquals('title', 'MapInfo Hangar', E.LevelName);
      AssertEquals('defaultmap sky', 'SKY3', E.SkyTexture);
      AssertEquals('next', 'E1M3', E.Next);
      AssertEquals('par', 77, E.ParTime);
      AssertEquals('exit picture', 'TITLEPIC', E.ExitPic);
      AssertEquals('two-line exit text', 'You left the MAPINFO hangar.' + #10 + 'Cluster one is behind you.', E.InterText);
      AssertEquals('cluster flat', 'FLOOR7_2', E.InterBackdrop);
      AssertEquals('cluster music', 'D_VICTOR', E.InterMusic);
      E := MapInfoFor('E1M3');
      AssertEquals('looking up its own HUSTR_E1M3 leaves the vanilla name (and patch)', '', E.LevelName);
      AssertTrue('EndGame3 is the bunny', (E.EndGame = meYes) and E.EndBunny);
      AssertEquals('enter picture', 'CREDIT', E.EnterPic);
      AssertTrue('nointermission', E.NoIntermission);
      I := MapInfoEntries.Count;
      AssertTrue('clearepisodes before the episode', MapInfoEntries[I - 2].EpisodeClear);
      AssertEquals('episode name', 'MapInfo Episode', MapInfoEntries[I - 1].EpisodeName);
      AssertEquals('episode map', 'E1M3', MapInfoEntries[I - 1].MapName);
      { tools/testdata/include.wad: MAPINFO only includes MAPINF2, whose
        exitpic / enterpic name intermission scripts. }
      FreeAndNil(W);
      Path := StringReplace(Path, 'mapinfo.wad', 'include.wad', []);
      W := TDoomWad.Create(WadUrl('freedoom1.wad'));
      W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
      LoadMapInfo(W);
      E := MapInfoFor('E1M1');
      AssertTrue('included map', E <> nil);
      AssertEquals('included title', 'Included Hangar', E.LevelName);
      AssertEquals('script background as the exit picture', 'CREDIT', E.ExitPic);
      AssertEquals('enter script', 'TITLEPIC', MapInfoFor('E1M2').EnterPic);
      { A lump including itself stops after 16 includes. }
      List.Clear;
      Errors.Clear;
      AssertTrue('the loop parses', ParseZMapInfo('include "LOOPINF"', List, Errors, W) >= 1);
      AssertTrue('and says so', Pos('too many includes', Errors.Text) > 0);
      { Back to plain Freedoom (the entries are global). }
      FreeAndNil(W);
      W := TDoomWad.Create(WadUrl('freedoom1.wad'));
      LoadMapInfo(W);
      AssertTrue('cleared', MapInfoFor('E1M1') = nil);
    finally
      FreeAndNil(W);
    end;
  finally
    FreeAndNil(Errors);
    FreeAndNil(List);
  end;
end;

procedure TTestWad.TestIntermission;
var
  W: TDoomWad;
  Path: String;
  D: TIntermissionDef;
  E: TMapInfoEntry;
  List: TMapInfoList;
  Errors: TStringList;
begin
  Path := 'tools/testdata/intermission.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/intermission.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    LoadMapInfo(W);
    E := MapInfoFor('E1M1');
    AssertTrue('EndSequence ends the game', E.EndGame = meYes);
    AssertEquals('its intermission', 'TestEnd', E.EndSequence);
    AssertEquals('the cluster text still comes first', 'The hangar is clear.', E.InterText);
    AssertEquals('Doom''s own name', 'Inter_Bunny', MapInfoFor('E1M2').EndSequence);
    AssertEquals('two intermissions', 2, MapInfoIntermissions.Count);
    D := IntermissionByName('testend');
    AssertTrue('by name, any case', D <> nil);
    AssertEquals('five actions', 5, Length(D.Actions));
    AssertEquals('link', 'TestEnd2', D.Link);
    AssertTrue('image', D.Actions[0].Kind = ikImage);
    AssertEquals('background', 'TITLEPIC', D.Actions[0].Background);
    AssertEquals('music', 'D_VICTOR', D.Actions[0].Music);
    AssertEquals('Time in seconds', 70, D.Actions[0].Duration);
    AssertEquals('one draw', 1, Length(D.Actions[0].Draws));
    AssertEquals('draw patch', 'M_NGAME', D.Actions[0].Draws[0].Patch);
    AssertEquals('draw y', 150, D.Actions[0].Draws[0].Y);
    AssertTrue('text screen', D.Actions[1].Kind = ikTextScreen);
    AssertTrue('a tiled flat', D.Actions[1].BackgroundFlat);
    AssertEquals('text from the INTRTEXT lump', 'THE SCRIPTED FINALE BEGINS.', Copy(D.Actions[1].Text, 1, 27));
    AssertEquals('position', 40, D.Actions[1].TextY);
    AssertEquals('speed', 2, D.Actions[1].TextSpeed);
    AssertEquals('until a key', 0, D.Actions[1].Duration);
    AssertTrue('scroller', D.Actions[2].Kind = ikScroller);
    AssertEquals('second background', 'HELP1', D.Actions[2].Background2);
    AssertTrue('left', D.Actions[2].ScrollDirection = sdLeft);
    AssertEquals('negative values are tics', 10, D.Actions[2].InitialDelay);
    AssertEquals('scroll time', 70, D.Actions[2].ScrollTime);
    AssertEquals('scroller time', 100, D.Actions[2].Duration);
    AssertTrue('fader out', (D.Actions[3].Kind = ikFader) and not D.Actions[3].FadeIn);
    AssertTrue('wiper', D.Actions[4].Kind = ikWiper);
    AssertEquals('wipe type', 'Crossfade', D.Actions[4].WipeType);
    AssertEquals('linked one', 3, Length(IntermissionByName('TestEnd2').Actions));
    AssertEquals('its burn', 'Burn', IntermissionByName('TestEnd2').Actions[1].WipeType);
    AssertTrue('wipe names', (WipeKindOf('burn') = wkBurn) and (WipeKindOf('Fade') = wkCrossfade) and
      (WipeKindOf('melt') = wkMelt) and (WipeKindOf('Other') = wkMelt));
    { A later block replaces an earlier one; Cast blocks make one action;
      EndTitle goes to the title; an unknown action is reported. }
    List := TMapInfoList.Create(true);
    Errors := TStringList.Create;
    try
      ParseZMapInfo(
        'map E1M3 "T" { next = EndTitle }' + LineEnding +
        'intermission TestEnd { Cast { CastName = "$CC_ZOMBIE" } Cast { CastName = "$CC_IMP" } ' +
        'Bogus { } GotoTitle { } }', List, Errors, W);
      AssertEquals('EndTitle', 'Inter_Titlescreen', List[0].EndSequence);
      D := IntermissionByName('TestEnd');
      AssertEquals('replaced: cast, title', 2, Length(D.Actions));
      AssertTrue('cast', D.Actions[0].Kind = ikCast);
      AssertTrue('title', D.Actions[1].Kind = ikGotoTitle);
      AssertTrue('unknown action reported', Pos('unknown action Bogus', Errors.Text) > 0);
    finally
      FreeAndNil(Errors);
      FreeAndNil(List);
    end;
    { Back to plain Freedoom: the intermissions go too. }
    FreeAndNil(W);
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    LoadMapInfo(W);
    AssertTrue('cleared', IntermissionByName('TestEnd') = nil);
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestWad.TestLanguage;
var
  W: TDoomWad;
  Path: String;
  Values, Errors: TStringList;
  Strings: TDoomStrings;
  List: TMapInfoList;
  E: TMapInfoEntry;
begin
  Values := TStringList.Create;
  Errors := TStringList.Create;
  try
    { Sections, joined strings, escapes, comments, $ifgame. }
    AssertEquals('strings set', 4, ParseLanguage(
      'A = "no section: default";' + LineEnding +
      '[enu default]' + LineEnding +
      'greeting = "Hello,\n" // joined' + LineEnding +
      '  "world \"quoted\"";' + LineEnding +
      '$ifgame(doom2) D2 = "Doom 2 only";' + LineEnding +
      '$ifgame(hexen) HX = "skipped";' + LineEnding +
      '[de]' + LineEnding +
      'GREETING = "Hallo";' + LineEnding +
      '[default]' + LineEnding +
      'GREETING = "loses to English"; A = "default again";', Values, Errors));
    AssertEquals('joined, escaped, name in upper case', 'Hello,' + #10 + 'world "quoted"', Values.Values['GREETING']);
    AssertEquals('$ifgame(doom2)', 'Doom 2 only', Values.Values['D2']);
    AssertEquals('other game skipped', '', Values.Values['HX']);
    AssertEquals('default replaces default', 'default again', Values.Values['A']);
    AssertEquals('no errors', 0, Errors.Count);
    ParseLanguage('X "missing equals"; Y = "fine"', Values, Errors);
    AssertTrue('error reported', Errors.Count > 0);
    AssertEquals('and parsing goes on', 'fine', Values.Values['Y']);

    { tools/testdata/language.wad: the strings and MAPINFO's lookups. }
    Path := 'tools/testdata/language.wad';
    if not FileExists(Path) then
      Path := '../tools/testdata/language.wad';
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
      Strings := TDoomStrings.Create(W);
      try
        AssertEquals('replaces a BEX string', 'Picked up language shells.', Strings.Get('GOTSHELLS'));
        AssertEquals('English beats [default] and [fr]', 'E1M1: Language Hangar', Strings.Get('LNG_E1M1'));
        AssertEquals('[default] only', 'From the default section', Strings.Get('lng_default_only'));
        AssertEquals('Freedoom''s other strings stay', 'E1M2: Communications Center', Strings.Get('HUSTR_E1M2'));
        List := TMapInfoList.Create(true);
        try
          ParseZMapInfo('map E1M4 "$LNG_E1M1" {}' + LineEnding + 'map E1M5 "$HUSTR_E1M2" {}', List, Errors, nil, Strings);
          AssertEquals('"$NAME" title', 'E1M1: Language Hangar', List[0].LevelName);
          AssertEquals('another map''s BEX title', 'E1M2: Communications Center', List[1].LevelName);
        finally
          FreeAndNil(List);
        end;
      finally
        FreeAndNil(Strings);
      end;
      LoadMapInfo(W);
      E := MapInfoFor('E1M1');
      AssertEquals('lookup title', 'E1M1: Language Hangar', E.LevelName);
      AssertTrue('shown without a label', E.LabelClear);
      AssertEquals('$MUSIC_ names D_ plus the string', 'D_E1M5', E.Music);
      AssertEquals('looked-up exit text', 'The LANGUAGE lump wrote this,' + #10 + 'over two lines.', E.InterText);
      AssertEquals('"$HUSTR_E1M2" on E1M2: its own vanilla title', '', MapInfoFor('E1M2').LevelName);
      E := MapInfoEntries[MapInfoEntries.Count - 1];
      AssertEquals('episode name', 'Language Episode', E.EpisodeName);
      FreeAndNil(W);
      W := TDoomWad.Create(WadUrl('freedoom1.wad'));
      LoadMapInfo(W);
    finally
      FreeAndNil(W);
    end;
  finally
    FreeAndNil(Errors);
    FreeAndNil(Values);
  end;
end;

procedure TTestWad.TestWiScript;
var
  Script: TWiScript;
  Errors: TStringList;
begin
  Errors := TStringList.Create;
  try
    { Doom's own E1: wi_stuff.c's spots and ten looping animations. }
    Script := ParseWiScript(VanillaWiScript(1), Errors);
    try
      AssertEquals('background', 'WIMAP0', Script.Background);
      AssertEquals('spots', 9, Script.SpotNames.Count);
      AssertEquals('E1M2 x', 148, Script.SpotX[Script.SpotIndex('e1m2')]);
      AssertEquals('E1M2 y', 143, Script.SpotY[Script.SpotIndex('E1M2')]);
      AssertEquals('animations', 10, Script.Animations.Count);
      AssertEquals('frames', 'WIA00102', Script.Animations[1].Frames[2]);
      AssertEquals('period', 11, Script.Animations[0].Period);
      AssertEquals('pointer', 'WIURH1', Script.Pointers[1]);
    finally
      FreeAndNil(Script);
    end;
    { E2: level animations shown when entering a map. }
    Script := ParseWiScript(VanillaWiScript(2), Errors);
    try
      AssertEquals('E2 animations', 9, Script.Animations.Count);
      AssertTrue('conditional', Script.Animations[0].Condition = wcEntering);
      AssertEquals('entering', 'E2M2', Script.Animations[0].ConditionMap);
    finally
      FreeAndNil(Script);
    end;
    AssertEquals('no E4 map', '', VanillaWiScript(4));
    AssertEquals('vanilla scripts parse cleanly', 0, Errors.Count);
    { ZDoom's syntax: comments, a Pic, IfLeaving / IfNotVisited, unknown
      words reported. }
    Script := ParseWiScript('// test' + LineEnding + 'Background "INTERPIC"' + LineEnding +
      'Spots { E1M1 10 20 } /* c */ IfLeaving E1M1 Pic 5 6 WIBOX0' + LineEnding +
      'IfNotVisited E1M5 Animation 1 2 3 { A B }' + LineEnding + 'Bogus', Errors);
    try
      AssertEquals('quoted background', 'INTERPIC', Script.Background);
      AssertEquals('one spot', 1, Script.SpotNames.Count);
      AssertTrue('pic leaving', Script.Animations[0].Condition = wcLeaving);
      AssertEquals('pic patch', 'WIBOX0', Script.Animations[0].Frames[0]);
      AssertTrue('not visited', Script.Animations[1].Condition = wcNotVisited);
      AssertEquals('two frames', 2, Script.Animations[1].Frames.Count);
      AssertEquals('unknown word reported', 1, Errors.Count);
    finally
      FreeAndNil(Script);
    end;
  finally
    FreeAndNil(Errors);
  end;
end;

procedure TTestWad.TestUMapInfo;
var
  W: TDoomWad;
  Path: String;
  List: TMapInfoList;
  Errors: TStringList;
  Strings: TDoomStrings;
begin
  List := TMapInfoList.Create(true);
  Errors := TStringList.Create;
  try
    AssertEquals('blocks', 2, ParseUMapInfo(
      'map MAP07 { levelname = "Dead Simple" /* c */ label = clear' + LineEnding +
      '  intertext = "a", "b"  // comment' + LineEnding +
      '  endgame = false  unknownkey = 5, 6 }' + LineEnding +
      'MAP MAP07 { levelname = "Again" next = "map09" nextsecret = "MAP31" partime = 30 }', List, Errors));
    AssertEquals('later block replaces', 1, List.Count);
    AssertEquals('replaced name', 'Again', List[0].LevelName);
    AssertEquals('next upper-cased', 'MAP09', List[0].Next);
    AssertEquals('par', 30, List[0].ParTime);
    AssertEquals('no errors', 0, Errors.Count);
    List.Clear;
    ParseUMapInfo('MAP E1M2 { levelname = "X" label = clear intertext = "a", "b" endgame = false }', List, Errors);
    AssertTrue('label clear', List[0].LabelClear);
    AssertEquals('text lines', 'a' + #10 + 'b', List[0].InterText);
    AssertTrue('endgame false', List[0].EndGame = meNo);
    List.Clear;
    ParseUMapInfo('MAP E2M1 { episode = "M_EPI9", "Fifth", "f" bossaction = BaronOfHell, 23, 666' + LineEnding +
      '  bossaction = 16, 11, 0 } MAP E3M1 { episode = clear bossaction = clear }', List, Errors);
    AssertEquals('episode patch', 'M_EPI9', List[0].EpisodePatch);
    AssertEquals('episode name', 'Fifth', List[0].EpisodeName);
    AssertEquals('boss actions', 2, Length(List[0].BossActions));
    AssertEquals('baron by class name', 3003, List[0].BossActions[0].ThingType);
    AssertEquals('cyberdemon by number', 16, List[0].BossActions[1].ThingType);
    AssertEquals('special', 11, List[0].BossActions[1].Special);
    AssertTrue('episode clear', List[1].EpisodeClear);
    AssertTrue('boss actions cleared', List[1].BossActionsSet and (Length(List[1].BossActions) = 0));
  finally
    FreeAndNil(Errors);
    FreeAndNil(List);
  end;

  Path := 'tools/testdata/umapinfo.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/umapinfo.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    LoadMapInfo(W);
    AssertEquals('next from UMAPINFO', 'E1M3', NextMapName('E1M1', false, false));
    AssertEquals('secret exit falls back to next', 'E1M3', NextMapName('E1M1', true, false));
    AssertEquals('vanilla next elsewhere', 'E1M5', NextMapName('E1M4', false, false));
    AssertEquals('par', 123, ParTime('E1M1', false));
    AssertTrue('E1M1 text decides the finale', MapInfoDecidesFinale('E1M1', false));
    AssertTrue('E1M1 has a finale', HasFinale('E1M1', false, false));
    AssertTrue('E1M3 ends the game', HasFinale('E1M3', false, false));
    AssertFalse('E1M2 has none', HasFinale('E1M2', false, false));
    Strings := TDoomStrings.Create(W);
    try
      AssertEquals('label: name', 'T1: Test Hangar', Strings.LevelName('E1M1', false));
      AssertEquals('label cleared', 'Third Test', Strings.LevelName('E1M3', false));
    finally
      FreeAndNil(Strings);
    end;
  finally
    { Back to no UMAPINFO for the other tests. }
    FreeAndNil(W);
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    LoadMapInfo(W);
    FreeAndNil(W);
  end;
end;

{ GameLogFilter's line rules (CASTLE_DOOM_LOG). }
procedure TTestWad.TestLogFilter;
var
  Categories: TStringList;
begin
  Categories := TStringList.Create;
  try
    Categories.CaseSensitive := false;
    Categories.Add('Load');
    Categories.Add('Shot');
    AssertEquals('category', 'Load', LogLineCategory('Load: E1M1: map parsed in 3 ms'));
    AssertEquals('no category', '', LogLineCategory('  Version: 0.6.0.'));
    AssertEquals('not a word', '', LogLineCategory('0.12 [0.12] - Load E1M1: x'));
    AssertTrue('listed', LogLineKept('load: E1M1', Categories, false));
    AssertFalse('not listed', LogLineKept('Music: Playing D_E1M1', Categories, true));
    AssertTrue('warning', LogLineKept('Warning: Music: no device', Categories, false));
    AssertTrue('continues a kept line', LogLineKept('> 0.09 [0.09] - Build geometry', Categories, true));
    AssertFalse('continues a dropped line', LogLineKept('> 0.09 [0.09] - Build geometry', Categories, false));
  finally
    FreeAndNil(Categories);
  end;
end;

procedure TTestWad.TestPhase1;
var
  W: TDoomWad;
  C: TVector4Byte;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    AssertFalse('Phase 1 is Doom 1', W.IsDoom2);
    AssertTrue('E1M1 listed', W.MapNames.IndexOf('E1M1') >= 0);
    AssertTrue('PLAYPAL', W.HasLump('PLAYPAL'));
    AssertEquals('COLORMAP size', 34 * 256, W.LumpSize(W.FindLump('COLORMAP')));
    AssertEquals('missing lump', -1, W.FindLump('NOSUCHLU'));
    C := W.PaletteColor(0);
    AssertEquals('palette 0 is black', 0, C.X + C.Y + C.Z);
    AssertEquals('palette alpha', 255, C.W);
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestWad.TestPhase2;
var
  W: TDoomWad;
begin
  W := TDoomWad.Create(WadUrl('freedoom2.wad'));
  try
    AssertTrue('Phase 2 is Doom 2', W.IsDoom2);
    AssertTrue('MAP01 listed', W.MapNames.IndexOf('MAP01') >= 0);
    AssertEquals('32 maps', 32, W.MapNames.Count);
  finally
    FreeAndNil(W);
  end;
end;

{ TTestMap }

function PolygonArea(const M: TDoomMap): Double;
var
  I, K, N: Integer;
  S: Double;
begin
  Result := 0;
  for I := 0 to High(M.Subsectors) do
  begin
    N := Length(M.Subsectors[I].Poly);
    S := 0;
    for K := 0 to N - 1 do
      S := S + M.Subsectors[I].Poly[K].X * M.Subsectors[I].Poly[(K + 1) mod N].Y -
        M.Subsectors[I].Poly[(K + 1) mod N].X * M.Subsectors[I].Poly[K].Y;
    Result := Result + Abs(S) / 2;
  end;
end;

procedure TTestMap.TestE1M1Bsp;
var
  W: TDoomWad;
  M: TDoomMap;
  I, Sec: Integer;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('nodes format', 'VANILLA', M.NodesFormat);
      AssertEquals('subsectors', 682, Length(M.Subsectors));
      { The same total the game logs ("total area 6712683"). }
      AssertEquals('polygon area', 6712683, Round(PolygonArea(M)));
      for I := 0 to High(M.Subsectors) do
        AssertTrue('subsector sector', M.Subsectors[I].Sector >= 0);
      { The player start (-416, 256) is inside a sector, and the point
        lookup agrees with the subsector's own sector. }
      Sec := M.SectorAt(-416, 256);
      AssertTrue('start sector', (Sec >= 0) and (Sec <= High(M.Sectors)));
      AssertEquals('point in subsector', Sec, M.Subsectors[M.SubsectorAt(-416, 256)].Sector);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestMap01;
var
  W: TDoomWad;
  M: TDoomMap;
begin
  W := TDoomWad.Create(WadUrl('freedoom2.wad'));
  try
    M := TDoomMap.Create(W, 'MAP01');
    try
      AssertTrue('things', Length(M.Things) > 0);
      AssertTrue('polygons cover the map', PolygonArea(M) > 1e6);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ The line grid (TDoomMap.LinesInBox / LinesNearSegment) against a scan
  of every line: random boxes and segments over E1M1 and MAP01 must
  find every line a scan finds (bounding box overlap for a box, an
  intersection for a segment), in ascending order. }
procedure CheckLineGrid(const M: TDoomMap);
var
  Found: TLineList;
  Q, I, K, N: Integer;
  X1, Y1, X2, Y2, D, T, U, S0, S1, S2, S3: Single;
  V1, V2: TDoomVertex;
  InList: array of Boolean;
begin
  RandSeed := 7;
  SetLength(InList, Length(M.Linedefs));
  for Q := 1 to 4000 do
  begin
    X1 := M.MinX - 200 + Random * (M.MaxX - M.MinX + 400);
    Y1 := M.MinY - 200 + Random * (M.MaxY - M.MinY + 400);
    if Odd(Q) then
    begin
      X2 := X1 + Random * 100;
      Y2 := Y1 + Random * 100;
      N := M.LinesInBox(X1, Y1, X2, Y2, Found);
    end else
    begin
      X2 := X1 + (Random - 0.5) * 6000;
      Y2 := Y1 + (Random - 0.5) * 6000;
      if Q mod 10 = 0 then Y2 := Y1; { horizontal }
      N := M.LinesNearSegment(X1, Y1, X2, Y2, 1, Found);
    end;
    FillChar(InList[0], Length(InList), 0);
    for K := 0 to N - 1 do
    begin
      if K > 0 then
        TTestCase.AssertTrue('ascending', Found[K] > Found[K - 1]);
      InList[Found[K]] := true;
    end;
    for I := 0 to High(M.Linedefs) do
    begin
      V1 := M.Vertices[M.Linedefs[I].V1];
      V2 := M.Vertices[M.Linedefs[I].V2];
      if Odd(Q) then
      begin
        if (Max(V1.X, V2.X) < X1) or (Min(V1.X, V2.X) > X2) or
           (Max(V1.Y, V2.Y) < Y1) or (Min(V1.Y, V2.Y) > Y2) then Continue;
        { All four corners on one side: the line passes beside the box. }
        S0 := (X1 - V1.X) * (V2.Y - V1.Y) - (Y1 - V1.Y) * (V2.X - V1.X);
        S1 := (X2 - V1.X) * (V2.Y - V1.Y) - (Y1 - V1.Y) * (V2.X - V1.X);
        S2 := (X2 - V1.X) * (V2.Y - V1.Y) - (Y2 - V1.Y) * (V2.X - V1.X);
        S3 := (X1 - V1.X) * (V2.Y - V1.Y) - (Y2 - V1.Y) * (V2.X - V1.X);
        if ((S0 > 0) and (S1 > 0) and (S2 > 0) and (S3 > 0)) or
           ((S0 < 0) and (S1 < 0) and (S2 < 0) and (S3 < 0)) then Continue;
      end else
      begin
        D := (X2 - X1) * (V2.Y - V1.Y) - (Y2 - Y1) * (V2.X - V1.X);
        if Abs(D) < 1e-6 then Continue;
        T := ((V1.X - X1) * (V2.Y - V1.Y) - (V1.Y - Y1) * (V2.X - V1.X)) / D;
        U := ((V1.X - X1) * (Y2 - Y1) - (V1.Y - Y1) * (X2 - X1)) / D;
        if not ((T >= 0) and (T <= 1) and (U >= 0) and (U <= 1)) then Continue;
      end;
      TTestCase.AssertTrue(Format('%s query %d finds line %d', [M.Name, Q, I]), InList[I]);
    end;
  end;
end;

{ Boom's generalized line types decoded from their bit fields
  (boomref.txt's examples and the lines of tools/make_generalized_wad.py). }
procedure TTestMap.TestGeneralized;
var
  G: TGenLine;
begin
  AssertFalse('vanilla special', IsGeneralized(88));
  AssertTrue('vanilla decodes to nothing', DecodeGeneralized(1).Kind = gkNone);
  { 0x6892: S1 floor down to the lowest neighbour floor, fast, texture
    from the trigger line's front sector. }
  G := DecodeGeneralized($6892);
  AssertTrue('floor', G.Kind = gkFloor);
  AssertTrue('S1', G.Trigger = gtS1);
  AssertTrue('fast', G.Speed = gsFast);
  AssertFalse('down', G.Up);
  AssertTrue('lowest neighbour', G.Target = gtLowestNeighbour);
  AssertTrue('texture change', G.Change = gcTexture);
  AssertFalse('trigger model', G.NumericModel);
  AssertFalse('one shot', GenRepeatable(G));
  { The highest floor type: WR? no, DR turbo up by 32, texture and special,
    numeric model, crush. }
  G := DecodeGeneralized($7FFF);
  AssertTrue('top floor', (G.Kind = gkFloor) and (G.Trigger = gtDR) and (G.Speed = gsTurbo) and G.Up and
    (G.Target = gtBy32) and (G.Change = gcTextureAndSpecial) and G.NumericModel and G.Crush);
  AssertTrue('DR is manual and repeatable', GenManual(G) and GenRepeatable(G));
  { Ceiling down to the floor, crushing, fast, W1. }
  G := DecodeGeneralized($5210);
  AssertTrue('ceiling', (G.Kind = gkCeiling) and (G.Target = gtOwnOther) and G.Crush and not G.Up);
  { Doors: DR turbo open-wait-close for monsters too; W1 open-stay. }
  G := DecodeGeneralized($3C9F);
  AssertTrue('door', (G.Kind = gkDoor) and (G.DoorKind = gdOpenWaitClose) and G.Monster and
    (G.DelayTics = 35) and (G.Speed = gsTurbo));
  AssertTrue('monster bumps it', GenMonsterTrigger($3C9F, false));
  AssertFalse('not by walking', GenMonsterTrigger($3C9F, true));
  G := DecodeGeneralized($3C28 or $300);
  AssertTrue('open-stay door, 30 s delay field', (G.DoorKind = gdOpen) and (G.DelayTics = 30 * 35));
  { Locked: blue card or skull, DR. }
  G := DecodeGeneralized($3A8F);
  AssertTrue('locked door', (G.Kind = gkLockedDoor) and (G.Key = gkyBlueCard) and G.SkullIsCard);
  AssertFalse('never monsters', GenMonsterTrigger($3A8F or $20, false));
  { Lift: WR, 3 s, lowest floor; perpetual. }
  G := DecodeGeneralized($3449);
  AssertTrue('lift', (G.Kind = gkLift) and (G.Trigger = gtWR) and (G.DelayTics = 105) and
    (G.LiftTarget = glLowestFloor));
  AssertTrue('perpetual lift', DecodeGeneralized($3708).LiftTarget = glPerpetual);
  { Stairs: up by 16, any texture; crusher: silent. }
  G := DecodeGeneralized($3388);
  AssertTrue('stairs', (G.Kind = gkStairs) and G.Up and (G.StepSize = 16) and G.IgnoreTexture);
  G := DecodeGeneralized($2FC0);
  AssertTrue('crusher', (G.Kind = gkCrusher) and G.Silent and (G.Trigger = gtW1));
  AssertEquals('description', 'floor down to lowest neighbour floor, change texture (trigger model), fast, S1',
    GenDescription(DecodeGeneralized($6892)));
end;

{ Boom's scrollers on tools/testdata/scroll.wad (tools/make_scroll_wad.py):
  a 254 wall, a 255 wall, sector 141's floor, ceiling and carry. }
procedure TTestMap.TestSectorSkies;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
  I, Own: Integer;
begin
  Path := 'tools/testdata/skies.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/skies.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      { One sky sector of 19 tagged by the 271: not the main sky. }
      AssertEquals('own sky', 'SKY3', M.SectorSky[29]);
      AssertFalse('not mirrored', M.SectorSkyFlipped[29]);
      Own := 0;
      for I := 0 to High(M.SectorSky) do
        if M.SectorSky[I] <> '' then Inc(Own);
      AssertEquals('one sector', 1, Own);
      AssertEquals('no main transfer', '', M.SkyTransferTexture);
      { The line's own offsets (E1M1's west wall: 112, 0). }
      AssertEquals('wall offset x', 112, M.SectorSkyOffset[29].X, 1e-4);
      AssertEquals('wall offset y', 0, M.SectorSkyOffset[29].Y, 1e-4);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  { skies-offset.wad: Boom's sky offsets, on sector 29's sky and on the
    main transfer (line 1046 to the other 18 sky sectors). }
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(ExtractFilePath(Path) + 'skies-offset.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('sector offset x', 4096, M.SectorSkyOffset[29].X, 1e-4);
      AssertEquals('sector offset y', 60, M.SectorSkyOffset[29].Y, 1e-4);
      AssertEquals('main transfer', 'SKY1', M.SkyTransferTexture);
      AssertEquals('main offset x', 8192, M.SkyTransferOffset.X, 1e-4);
      AssertEquals('main offset y', 60, M.SkyTransferOffset.Y, 1e-4);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestDeepWater;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
  I, Count: Integer;
  Tint: TVector3;
  Amount: Single;
  G: TDoomGraphics;
  Img, Copy, Plain: TCastleImage;
  X, Y, Changed: Integer;
begin
  Path := 'tools/testdata/water.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/water.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      { Line 829 (front sector 140) is a 242 for the tagged sector 141. }
      AssertEquals('control', 140, M.HeightSec[141]);
      Count := 0;
      for I := 0 to High(M.HeightSec) do
        if M.HeightSec[I] >= 0 then Inc(Count);
      AssertEquals('one deep water sector', 1, Count);
      AssertEquals('under water colormap', 'WATERMAP', M.WaterColormaps[141][0]);
      AssertEquals('a texture is no colormap', '', M.WaterColormaps[141][1]);
      AssertEquals('real floor', -96, M.Sectors[141].FloorHeight, 1e-4);
    finally
      FreeAndNil(M);
    end;
    { WATERMAP pulls colours 65% towards a sea blue (by palette
      colours, so less: about 0.55 as a blend). }
    AssertTrue('tint', W.ColormapTint('WATERMAP', Tint, Amount));
    AssertTrue(Format('amount %g', [Amount]), (Amount > 0.45) and (Amount < 0.65));
    AssertTrue('blue-green', (Tint.Z > Tint.X) and (Tint.Y > Tint.X));
    AssertFalse('COLORMAP is no tint', W.ColormapTint('COLORMAP', Tint, Amount));
    { The palette lookup holds WATERMAP as block 1 after COLORMAP: a patch
      lit through it differs from the same row of COLORMAP. }
    G := TDoomGraphics.Create(W);
    try
      AssertEquals('WATERMAP block', 1, G.ColormapBlock('WATERMAP'));
      AssertEquals('no such colormap', 0, G.ColormapBlock('NOSUCH'));
      AssertEquals('COLORMAP is block 0', 0, G.ColormapBlock(''));
      Img := G.Patch('PISGA0').Image;
      Copy := G.ColormapCopy(Img, 8, 1);
      Plain := G.ColormapCopy(Img, 8);
      Changed := 0;
      try
        for Y := 0 to Img.Height - 1 do
          for X := 0 to Img.Width - 1 do
            if (PVector4Byte(Img.PixelPtr(X, Y))^.W > 0) and
               not CompareMem(Copy.PixelPtr(X, Y), Plain.PixelPtr(X, Y), 3) then
              Inc(Changed);
      finally
        FreeAndNil(Copy);
        FreeAndNil(Plain);
      end;
      AssertTrue(Format('pistol pixels remapped: %d', [Changed]), Changed > 50);
    finally
      FreeAndNil(G);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestDynScrollers;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
  I, Wall, Floor, Carry: Integer;
begin
  Path := 'tools/testdata/dynscroll.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/dynscroll.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      { 248 (displacement floor + carry) and 218 (accelerative wall),
        both controlled by the lift (sector 98, floor 12, ceiling 128). }
      AssertEquals('runtime scrollers', 3, Length(M.DynScrollers));
      Wall := -1;
      Floor := -1;
      Carry := -1;
      for I := 0 to High(M.DynScrollers) do
      begin
        AssertEquals('control', 98, M.DynScrollers[I].Control);
        AssertEquals('last height', 140, M.DynScrollers[I].LastHeight, 1e-4);
        case M.DynScrollers[I].Target of
          stSide: Wall := I;
          stFloor: Floor := I;
          stCarry: Carry := I;
          else ;
        end;
      end;
      AssertTrue('wall found', Wall >= 0);
      AssertTrue('floor found', Floor >= 0);
      AssertTrue('carry found', Carry >= 0);
      AssertTrue('wall accelerates', M.DynScrollers[Wall].Accel);
      AssertFalse('floor displaces', M.DynScrollers[Floor].Accel);
      AssertEquals('wall side', M.Linedefs[911].Side[0], M.DynScrollers[Wall].Index);
      AssertEquals('floor sector', 141, M.DynScrollers[Floor].Index);
      AssertTrue('wall drawn from offsets', M.SideDynamic[M.Linedefs[911].Side[0]]);
      AssertTrue('floor drawn from offsets', M.FloorDynamic[141]);
      AssertFalse('ceiling constant', M.CeilingDynamic[141]);
      AssertEquals('carry is the floor rate times CARRYFACTOR',
        M.DynScrollers[Floor].Rate.Length * 0.1875, M.DynScrollers[Carry].Rate.Length, 1e-4);
      AssertEquals('no constant floor scroll', 0, M.FloorScroll[141].Length, 1e-6);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ DoomUdmf: the TEXTMAP parser (comments, strings, hex, a broken text
  refused without an exception), Hexen actions and ZDoom sector types
  translated to Doom's / Boom's, and Freedoom's E1M1 as UDMF
  (tools/make_udmf_wad.py): in the zdoom namespace without nodes (built
  here) and in the doom namespace with ZNODES, the same map as the
  vanilla one. }
type
  TGldefsLumps = class
    function Read(Name: String): String;
  end;

function TGldefsLumps.Read(Name: String): String;
begin
  if SameText(Name, 'LIGHTS2') then
    Result := 'pulselight PULSE { color 0 0 1 size 32 secondarysize 96 interval 2.0 }'
  else
    Result := '';
end;

type
  { What the ACS test scripts do (tools/make_acs.py), as text. }
  TTestAcsHost = class(TAcsHost)
  public
    Trace: TStringList;
    BusyTics: Integer;
    constructor Create;
    destructor Destroy; override;
    function LineSpecial(const Inst: TAcsInstance; const Special: Integer; const Args: TAcsArgs): Integer; override;
    procedure Print(const Inst: TAcsInstance; const Text: String; const Kind: TAcsPrintKind); override;
    function TagBusy(const Tag: Integer): Boolean; override;
    function ThingCount(const SpawnNum, Tid: Integer): Integer; override;
    procedure ChangeFlat(const Tag: Integer; const Name: String; const Ceiling: Boolean); override;
    function SectorValue(const Tag, What: Integer): Integer; override;
    function LibraryData(const Name: String): TBytes; override;
  public
    { Where LibraryData finds libraries. }
    LibWad: TDoomWad;
  end;

constructor TTestAcsHost.Create;
begin
  inherited;
  Trace := TStringList.Create;
end;

destructor TTestAcsHost.Destroy;
begin
  FreeAndNil(Trace);
  inherited;
end;

function TTestAcsHost.LineSpecial(const Inst: TAcsInstance; const Special: Integer; const Args: TAcsArgs): Integer;
begin
  Trace.Add(Format('special %d (%d, %d, %d)', [Special, Args[0], Args[1], Args[2]]));
  BusyTics := 3;
  Result := 1;
end;

procedure TTestAcsHost.Print(const Inst: TAcsInstance; const Text: String; const Kind: TAcsPrintKind);
const
  Kinds: array [TAcsPrintKind] of String = ('print', 'bold', 'hud', 'log');
begin
  Trace.Add(Kinds[Kind] + ' ' + Text);
end;

function TTestAcsHost.TagBusy(const Tag: Integer): Boolean;
begin
  Dec(BusyTics);
  Result := BusyTics > 0;
end;

function TTestAcsHost.ThingCount(const SpawnNum, Tid: Integer): Integer;
begin
  if SpawnNum = 5 then Result := 3 else Result := 0;
end;

procedure TTestAcsHost.ChangeFlat(const Tag: Integer; const Name: String; const Ceiling: Boolean);
begin
  Trace.Add(Format('floor %d %s', [Tag, Name]));
end;

function TTestAcsHost.SectorValue(const Tag, What: Integer): Integer;
begin
  if (Tag = 10) and (What = 0) then Result := 32 shl 16 else Result := 0;
end;

function TTestAcsHost.LibraryData(const Name: String): TBytes;
begin
  Result := nil;
  if (LibWad <> nil) and (LibWad.FindLump(UpperCase(Name)) >= 0) then
    Result := LibWad.LumpBytes(LibWad.FindLump(UpperCase(Name)));
end;

{ DoomAcs: ACS libraries in tools/testdata/udmf-acslib.wad: the map's
  BEHAVIOR loads TESTLIB (LOAD), imports its variables and function,
  runs its named script; AUTOLIB as LOADACS would load it. }
procedure TTestMap.TestAcsLibraries;
var
  Dir: String;
  W: TDoomWad;
  Host: TTestAcsHost;
  Globals: TAcsGlobals;
  VM: TAcsVM;
  T, M, S: Integer;
  State: TJSONObject;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-acslib.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-acslib.wad') then
  begin
    WriteLn('TestAcsLibraries: no udmf-acslib.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-acslib.wad')));
  Host := TTestAcsHost.Create;
  Host.LibWad := W;
  Host.Trace.Delimiter := '|';
  Host.Trace.StrictDelimiter := true;
  Globals := TAcsGlobals.Create;
  try
    VM := TAcsVM.Create(TAcsModule.Create(W.LumpBytes(W.FindLump('BEHAVIOR'))), Host, Globals);
    try
      AssertEquals('modules', 2, VM.ModuleCount);
      AssertEquals('library name', 'TESTLIB', VM.Mods(1).Name);
      AssertEquals('LOADACS library', 2, VM.LoadLibrary('autolib'));
      AssertEquals('loaded once', 1, VM.LoadLibrary('TestLib'));
      AssertEquals('missing library', -1, VM.LoadLibrary('NOSUCH'));
      { The imports point into TESTLIB. }
      AssertEquals('imported variable', 1, VM.Mods(0).VarModule[0]);
      AssertEquals('imported string variable', 1, VM.Mods(0).VarIndex[1]);
      AssertEquals('imported function', 1, VM.Mods(0).FuncModule[0]);
      AssertTrue('named across modules', VM.NamedScript('libnamed', T));
      AssertEquals('named number', -1, T);
      AssertTrue('found', VM.FindScript(T, M, S));
      AssertEquals('named module', 1, M);
      AssertTrue('library script by number', VM.FindScript(20, M, S));
      AssertEquals('library of 20', 2, M);
      VM.StartLevel;
      for T := 1 to 3 do VM.Tic;
      AssertEquals('trace', 'print Sum 12|print Count 101|print Library string|print Library open|' +
        'print Autoloaded|print Named in library', Host.Trace.DelimitedText);
      AssertEquals('library variable', 101, VM.Mods(1).MapVars[0]);
      State := VM.SaveState;
    finally
      FreeAndNil(VM);
    end;
    { A new VM (the map loaded again) takes the libraries' variables back. }
    VM := TAcsVM.Create(TAcsModule.Create(W.LumpBytes(W.FindLump('BEHAVIOR'))), Host, Globals);
    try
      VM.LoadLibrary('AUTOLIB');
      AssertEquals('fresh', 1, VM.Mods(1).MapVars[0]);
      VM.LoadState(State);
      AssertEquals('restored', 101, VM.Mods(1).MapVars[0]);
      AssertEquals('restored string', 1 or (1 shl 16), VM.Mods(1).MapVars[1]);
    finally
      FreeAndNil(VM);
      FreeAndNil(State);
    end;
  finally
    FreeAndNil(Globals);
    FreeAndNil(Host);
    FreeAndNil(W);
  end;
end;

{ DoomAcs: the four BEHAVIOR layouts of tools/testdata/acs.wad run the
  same scripts (tools/make_acs.py): prints, delays, a tag wait, a switch,
  map / world variables, a function, a map array; the VM's state saved in
  the middle of a delay and resumed; the constant line specials found. }
procedure TTestMap.TestAcs;
const
  Lumps: array [0..3] of String = ('ACS_OLD', 'ACS_COMP', 'ACS_E', 'ACS_LE');
  Formats: array [0..3] of String = ('Hexen', 'ACSe', 'ACSE', 'ACSe');
var
  Dir: String;
  W: TDoomWad;
  L, T: Integer;
  M: TAcsModule;
  VM, VM2: TAcsVM;
  Host: TTestAcsHost;
  Globals: TAcsGlobals;
  Calls: TAcsConstCalls;
  State: TJSONObject;
  Expected: String;
begin
  AssertEquals('unescape', 'a' + #10 + 'b "red"', AcsUnescape('a\nb \cG"red\c[Gold]"'));
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'acs.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'acs.wad') then
  begin
    WriteLn('TestAcs: no acs.wad (python3 tools/make_acs.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'acs.wad')));
  Host := TTestAcsHost.Create;
  Globals := TAcsGlobals.Create;
  try
    for L := 0 to High(Lumps) do
    begin
      M := TAcsModule.Create(W.LumpBytes(W.FindLump(Lumps[L])));
      AssertEquals(Lumps[L] + ': read', '', M.Error);
      AssertEquals(Lumps[L] + ': format', Formats[L], M.FormatName);
      AssertEquals(Lumps[L] + ': scripts', 3, Length(M.Scripts));
      AssertEquals(Lumps[L] + ': open script', AcsOpen, M.Scripts[0].ScriptType);
      AssertEquals(Lumps[L] + ': enter script', AcsEnter, M.Scripts[2].ScriptType);
      AssertEquals(Lumps[L] + ': argument', 1, M.Scripts[1].ArgCount);
      AssertEquals(Lumps[L] + ': strings', 10, Length(M.Strings));
      AssertEquals(Lumps[L] + ': a string', 'Hello from ACS', M.Strings[0]);
      Calls := M.ConstCalls;
      AssertEquals(Lumps[L] + ': constant calls', 2, Length(Calls));
      Host.Trace.Clear;
      Globals.Clear;
      VM := TAcsVM.Create(M, Host, Globals);
      try
        VM.StartLevel;
        { Save in the middle of the counting loop (10-tic delays). }
        for T := 1 to 15 do VM.Tic;
        AssertEquals(Lumps[L] + ': counting', 2, VM.MapVar(0));
        State := VM.SaveState;
        try
          M := TAcsModule.Create(W.LumpBytes(W.FindLump(Lumps[L])));
          VM2 := TAcsVM.Create(M, Host, Globals);
          try
            VM2.LoadState(State);
            AssertEquals(Lumps[L] + ': restored', 1, VM2.InstanceCount);
            for T := 1 to 60 do VM2.Tic;
            AssertEquals(Lumps[L] + ': counted', 3, VM2.MapVar(0));
            AssertEquals(Lumps[L] + ': done', 0, VM2.InstanceCount);
            VM2.StartScript(2, [7], aaPlayer, -1, false, false);
            VM2.Tic;
          finally
            FreeAndNil(VM2);
          end;
        finally
          FreeAndNil(State);
        end;
      finally
        FreeAndNil(VM);
      end;
      Expected := 'print Hello from ACS|hud Welcome|special 23 (10, 16, 32)|print Floor at 32|print Imps: 3|' +
        'special 112 (9, 200, 0)|floor 9 FLOOR7_2|bold Seven';
      if L > 0 then
        Expected := Expected + '|print Twice 14|print Array 30|print Init 100';
      Host.Trace.Delimiter := '|';
      Host.Trace.StrictDelimiter := true;
      AssertEquals(Lumps[L] + ': trace', Expected, Host.Trace.DelimitedText);
      AssertEquals(Lumps[L] + ': world variable', 1, Globals.WorldVars[0]);
    end;
    { CALLFUNC's functions and a named script (ACS_FUNC). }
    M := TAcsModule.Create(W.LumpBytes(W.FindLump('ACS_FUNC')));
    AssertEquals('ACS_FUNC: read', '', M.Error);
    AssertEquals('ACS_FUNC: named', 'Other', M.ScriptNames[0]);
    AssertTrue('ACS_FUNC: by name', M.NamedScript('other', T));
    AssertEquals('ACS_FUNC: number', -1, T);
    Host.Trace.Clear;
    VM := TAcsVM.Create(M, Host, Globals);
    try
      VM.StartLevel;
      for T := 1 to 3 do VM.Tic;
    finally
      FreeAndNil(VM);
    end;
    AssertEquals('ACS_FUNC: trace', 'print 12|print 2|print 5|print -10|print ell|print 3|print 42|print 42|' +
      'print 2|print 14|print Other 7', Host.Trace.DelimitedText);
    { SetCVar keeps its value in the globals (saved, kept across levels). }
    T := Globals.CVarIndex('Castle_Test', false);
    AssertTrue('ACS_FUNC: CVar kept', T >= 0);
    AssertEquals('ACS_FUNC: CVar value', 42, Globals.CVarValues[T]);
    State := Globals.SaveState;
    try
      Globals.Clear;
      AssertEquals('ACS_FUNC: CVars cleared', -1, Globals.CVarIndex('castle_test', false));
      Globals.LoadState(State);
    finally
      FreeAndNil(State);
    end;
    AssertEquals('ACS_FUNC: CVar loaded', 42, Globals.CVarValues[Globals.CVarIndex('castle_test', false)]);
  finally
    FreeAndNil(Globals);
    FreeAndNil(Host);
    FreeAndNil(W);
  end;
end;

{ DoomMap's slopes on tools/testdata/udmf-slopes.wad: UDMF plane fields
  (sector 141 rising north 0 -> 64), Plane_Align on line 836 (sector 99's
  ceiling 128 at the line down to 92) and a vertex height (triangular
  sector 165's corner at 0); a mover keeps the plane's tilt. }
procedure TTestMap.TestSlopes;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  L, K, V: Integer;
  Lowest, Highest, MinCeil: Single;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-slopes.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-slopes.wad') then
  begin
    WriteLn('TestSlopes: no udmf-slopes.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-slopes.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('sloped floors', 5, M.SlopedFloors);
      { SlopeFloorPointLine (9500): sector 29 from line 1049 (x -672) at
        its floor (0) up to 32 at (-560, 240). }
      AssertEquals('9500 at the line', 0, M.FloorAt(29, -672, 200), 0.01);
      AssertEquals('9500 at the thing', 32, M.FloorAt(29, -560, 240), 0.01);
      { SetFloorSlope (9502): sector 169 rising east at 30 degrees. }
      AssertEquals('9502 rise', 16 * Tan(DegToRad(30)), M.FloorAt(169, -357, 445) - M.FloorAt(169, -373, 445), 0.01);
      AssertEquals('sloped ceilings', 2, M.SlopedCeilings);
      { Plane_Copy (line 101) and CopyCeilingPlane (a 9511 in sector 130). }
      AssertEquals('copied floor', M.FloorAt(141, 1600, 1000), M.FloorAt(173, 1600, 1000), 0.01);
      AssertTrue('copied floor sloped', M.Sectors[173].FloorSlope.Sloped);
      AssertEquals('copied ceiling', M.CeilingAt(99, 1670, 1080), M.CeilingAt(130, 1670, 1080), 0.01);
      AssertTrue('141 sloped', M.Sectors[141].FloorSlope.Sloped);
      AssertEquals('141 south end', 0, M.FloorAt(141, -224, 128), 0.01);
      AssertEquals('141 middle', 32, M.FloorAt(141, -224, 256), 0.01);
      AssertEquals('141 north end', 64, M.FloorAt(141, -200, 384), 0.01);
      AssertEquals('141 flat ceiling', 128, M.CeilingAt(141, -224, 300), 0.01);
      AssertTrue('a range', M.FloorRange(141, Lowest, Highest));
      AssertEquals('range low', 0, Lowest, 0.01);
      AssertEquals('range high', 64, Highest, 0.01);
      { Plane_Align: 99's ceiling meets 141's at the line. }
      AssertEquals('99 at the line', 128, M.CeilingAt(99, -192, 256), 0.01);
      MinCeil := 1e9;
      for L in M.Sectors[99].Lines do
        for K := 0 to 1 do
        begin
          if K = 0 then V := M.Linedefs[L].V1 else V := M.Linedefs[L].V2;
          MinCeil := Min(MinCeil, M.CeilingAt(99, M.Vertices[V].X, M.Vertices[V].Y));
        end;
      AssertEquals('99 far side', 92, MinCeil, 0.01);
      AssertEquals('99 flat floor', 0, M.FloorAt(99, -150, 256), 0.01);
      { Vertex heights. }
      AssertEquals('165 low corner', 0, M.FloorAt(165, -384, 64), 0.01);
      AssertEquals('165 corner', 16, M.FloorAt(165, -368, 64), 0.01);
      AssertEquals('165 corner 2', 16, M.FloorAt(165, -368, 72), 0.01);
      { A mover changes the height: the whole plane moves. }
      M.Sectors[141].FloorHeight := M.Sectors[141].FloorHeight + 8;
      AssertEquals('moved south end', 8, M.FloorAt(141, -224, 128), 0.01);
      AssertEquals('moved north end', 72, M.FloorAt(141, -224, 384), 0.01);
      AssertFalse('flat sector', M.Sectors[140].FloorSlope.Sloped);
      AssertEquals('flat', 0, M.FloorAt(140, -416, 256), 0.01);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ UDMF things' specials in tools/testdata/udmf-things.wad: E1M1's imp 81
  and shells 110 carry Light_ChangeToValue (112). }
procedure TTestMap.TestThingSpecials;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  I, N: Integer;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-things.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-things.wad') then
  begin
    WriteLn('TestThingSpecials: no udmf-things.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-things.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('imp', 3001, M.Things[81].TypeNum);
      AssertEquals('imp special', 112, M.Things[81].Special);
      AssertEquals('imp tag', 9, M.Things[81].Args[0]);
      AssertEquals('imp light', 64, M.Things[81].Args[1]);
      AssertEquals('shells', 2008, M.Things[110].TypeNum);
      AssertEquals('shells light', 220, M.Things[110].Args[1]);
      N := 0;
      for I := 0 to High(M.Things) do
        if M.Things[I].Special <> 0 then Inc(N);
      AssertEquals('things with specials', 2, N);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Hexen's binary map format (tools/testdata/hexen.wad, made from
  udmf-things.wad's TEXTMAP): the same lines, things and activations as
  the UDMF map but for the bytes' limits; Line_SetIdentification's id;
  the editor's UDMF text of it; E1M2 without nodes gets them built. }
procedure TTestMap.TestHexenFormat;
var
  Dir: String;
  W, WU: TDoomWad;
  M, U: TDoomMap;
  E: TDoomEditMap;
  I, J: Integer;
  Error: String;
begin
  Error := '';
  AssertEquals('use, monsters, repeat', UaPlayerUse or UaMonsterUse or UaRepeat, HexenActivation($2000 or $200 or (1 shl 10)));
  AssertEquals('impact', UaImpact, HexenActivation(3 shl 10));
  AssertEquals('missile cross', UaMissileCross, HexenActivation(5 shl 10));
  AssertEquals('set id', 300, HexenLineId(121, [44, 0, 0, 0, 1]));
  AssertEquals('no id', -1, HexenLineId(80, [1, 0, 0, 0, 0]));
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'hexen.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'hexen.wad') then
  begin
    WriteLn('TestHexenFormat: no hexen.wad (python3 tools/make_hexen_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  WU := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'hexen.wad')));
    WU.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-things.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    U := TDoomMap.Create(WU, 'E1M1');
    try
      AssertTrue('Hexen format', M.HexenFormat and M.Udmf);
      AssertFalse('UDMF is not', U.HexenFormat);
      AssertEquals('nodes', 'VANILLA', M.NodesFormat);
      AssertTrue('behavior', Length(M.Behavior) > 0);
      AssertEquals('lines', Length(U.Linedefs), Length(M.Linedefs));
      for I := 0 to High(M.Linedefs) do
      begin
        { 1045's damage and 1047's named script do not fit in bytes. }
        if (I = 1045) or (I = 1047) or (I = 1049) then Continue;
        AssertEquals('special of ' + IntToStr(I), U.Linedefs[I].Special, M.Linedefs[I].Special);
        AssertEquals('tag of ' + IntToStr(I), U.Linedefs[I].Tag, M.Linedefs[I].Tag);
        { The binary format has no "no activation": static actions
          (friction, wind) are SPAC 0, player cross. }
        if not ((U.Linedefs[I].Activation = 0) and (M.Linedefs[I].Activation = UaPlayerCross)) then
          AssertEquals('activation of ' + IntToStr(I), U.Linedefs[I].Activation, M.Linedefs[I].Activation);
        AssertEquals('flags of ' + IntToStr(I), U.Linedefs[I].Flags, M.Linedefs[I].Flags);
        for J := 0 to 4 do
          AssertEquals('arg of ' + IntToStr(I), U.Linedefs[I].Args[J], M.Linedefs[I].Args[J]);
      end;
      AssertEquals('1045 damage', 232, M.Linedefs[1045].Args[1]);
      AssertEquals('1049 id', 50, M.Linedefs[1049].Id);
      AssertEquals('1049 special', 0, M.Linedefs[1049].Special);
      AssertEquals('things', Length(U.Things), Length(M.Things));
      for I := 0 to High(M.Things) do
      begin
        AssertEquals('type of ' + IntToStr(I), U.Things[I].TypeNum, M.Things[I].TypeNum);
        AssertEquals('tid of ' + IntToStr(I), U.Things[I].Tid, M.Things[I].Tid);
        AssertEquals('z of ' + IntToStr(I), U.Things[I].Z, M.Things[I].Z, 0.001);
        AssertEquals('flags of ' + IntToStr(I), U.Things[I].Flags, M.Things[I].Flags);
        AssertEquals('special of ' + IntToStr(I), U.Things[I].Special, M.Things[I].Special);
      end;
      for I := 0 to High(M.Sectors) do
      begin
        AssertEquals('sector special ' + IntToStr(I), U.Sectors[I].Special, M.Sectors[I].Special);
        AssertEquals('sector tag ' + IntToStr(I), U.Sectors[I].Tag, M.Sectors[I].Tag);
      end;
    finally
      FreeAndNil(M);
      FreeAndNil(U);
    end;
    M := TDoomMap.Create(W, 'E1M2');
    try
      AssertEquals('built nodes', 'BUILT', M.NodesFormat);
      AssertEquals('polyobjects', 2, Length(M.Polyobjs));
    finally
      FreeAndNil(M);
    end;
    E := TDoomEditMap.Create;
    try
      AssertTrue('editor: ' + Error, E.LoadFromWad(W, 'E1M1', Error));
      AssertTrue('editor UDMF', E.Udmf and E.FromHexen);
      AssertEquals('namespace', 'zdoom', E.Namespace);
      AssertEquals('editor lines', 1175, Length(E.Lines));
      AssertEquals('editor 829 special', 135, E.Lines[829].Special);
      AssertEquals('editor 829 arg0', 20, E.Lines[829].Tag);
      AssertTrue('editor 829 use', Pos('playeruse = true;', E.Lines[829].Udmf) > 0);
      AssertTrue('editor 1049 id', Pos('id = 50;', E.Lines[1049].Udmf) > 0);
      AssertTrue('editor behavior', Length(E.Behavior) > 0);
    finally
      FreeAndNil(E);
    end;
  finally
    FreeAndNil(W);
    FreeAndNil(WU);
  end;
end;

{ ZDoom's blocking flags: UDMF booleans in tools/testdata/udmf-block.wad
  (above Doom's 16 bits) and the Hexen format's 0x4000 / 0x8000. }
procedure TTestMap.TestLineBlocking;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-block.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-block.wad') then
  begin
    WriteLn('TestLineBlocking: no udmf-block.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-block.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('834', ML_BLOCKPLAYERS or ML_BLOCKHITSCAN or ML_BLOCKSIGHT or ML_BLOCKPROJECTILES,
        M.Linedefs[834].Flags and not $FFFF);
      AssertEquals('834 keeps its own', ML_TWOSIDED, M.Linedefs[834].Flags and $FFFF);
      AssertEquals('1045', ML_BLOCKEVERYTHING or ML_BLOCKUSE, M.Linedefs[1045].Flags and not $FFFF);
      AssertEquals('others', 0, M.Linedefs[829].Flags and not $FFFF);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ DoomSoundSeq: SNDINFO names and SNDSEQ sequences (comments, a
  repeating start, a stop sound, a later sequence replacing one). }
procedure TTestMap.TestSoundSeq;
var
  Q: TSoundSequences;
  K: Integer;
begin
  Q := TSoundSequences.Create;
  try
    Q.ParseSndInfo('// sounds' + LineEnding + 'poly/start dsstnmov' + LineEnding + '$random x { a b }' +
      LineEnding + 'Poly/Stop  DSPSTOP ; stop' + LineEnding);
    AssertEquals('logical names', 2, Q.LogicalCount);
    AssertEquals('lump', 'DSSTNMOV', Q.LumpOf('POLY/START'));
    AssertEquals('a lump name', 'DSDOROPN', Q.LumpOf('dsdoropn'));
    Q.ParseSndSeq(':PolyStone' + LineEnding + '  door 1' + LineEnding + '  playrepeat poly/start' + LineEnding +
      '  stopsound poly/stop' + LineEnding + 'end' + LineEnding + ':Lift' + LineEnding + ' platform 1' + LineEnding +
      ' play plats/pt1_strt' + LineEnding + 'end' + LineEnding);
    AssertEquals('sequences', 2, Length(Q.Sequences));
    K := Q.Find(skDoor, 1);
    AssertEquals('door 1', 0, K);
    AssertEquals('start', 'poly/start', Q.Sequences[K].StartSound);
    AssertTrue('repeats', Q.Sequences[K].Repeating);
    AssertEquals('stop', 'poly/stop', Q.Sequences[K].StopSound);
    AssertEquals('platform', 1, Q.Find(skPlatform, 1));
    AssertEquals('none', -1, Q.Find(skDoor, 2));
    Q.ParseSndSeq(':Other' + LineEnding + 'door 1' + LineEnding + 'play dsdoropn' + LineEnding + 'end');
    AssertEquals('replaced', 2, Q.Find(skDoor, 1));
  finally
    FreeAndNil(Q);
  end;
end;

{ ZDoom's TERRAIN: splashes, terrains, floors (by name, before or after
  their terrain), another game's block skipped, a default terrain,
  "modify", and tools/testdata/terrain.wad's lump read from the WAD. }
procedure TTestMap.TestTerrain;
var
  T: TTerrainTable;
  W: TDoomWad;
  F, MF: Single;
  K, Path: String;
  I: Integer;
begin
  TerrainFriction(1.0, F, MF);
  AssertEquals('friction 1.0 is Doom''s', $E800 / $10000, F, 0.002);
  T := TTerrainTable.Create;
  try
    T.Parse('floor fwater1 Water // before its terrain' + LineEnding +
      'splash Water { smallclass WaterSplashBase smallclip 12 baseclass WaterSplashBase' + LineEnding +
      '  chunkclass WaterSplash chunkxvelshift 8 chunkbasezvel 2 sound world/watersplash noalert }' + LineEnding +
      'terrain Water { splash Water footclip 10 liquid damageamount 5 damagetimemask 7' + LineEnding +
      '  allowprotection leftstepsounds step/water stepvolume 0.5 walkingsteptime 0.4' + LineEnding +
      '  runningsteptime 0.2 stepdistance 16 damagetype Slime }' + LineEnding +
      '/* a comment { } */ terrain Ice { friction 1.5 }' + LineEnding +
      'ifheretic floor FLTWAWA1 Water terrain Water { footclip 99 } endif' + LineEnding +
      'ifdoom floor NUKAGE1 Ice endif defaultterrain Ice' + LineEnding);
    AssertEquals('terrains', 2, Length(T.Terrains));
    AssertEquals('splashes', 1, Length(T.Splashes));
    I := T.TerrainOfFlat('FWATER1');
    AssertEquals('FWATER1 is water', 'Water', T.Terrains[I].Name);
    AssertEquals('footclip (the Heretic block skipped)', 10, T.Terrains[I].FootClip, 0.001);
    AssertTrue('liquid', T.Terrains[I].Liquid);
    AssertEquals('damage', 5, T.Terrains[I].DamageAmount);
    AssertEquals('mask', 7, T.Terrains[I].DamageTimeMask);
    AssertTrue('protection', T.Terrains[I].AllowProtection);
    AssertEquals('its splash', 0, T.Terrains[I].Splash);
    AssertEquals('left steps', 'step/water', T.Terrains[I].LeftStepSound);
    AssertEquals('no right steps', '', T.Terrains[I].RightStepSound);
    AssertEquals('step volume', 0.5, T.Terrains[I].StepVolume, 0.001);
    AssertEquals('walking step tics (0.4 s)', 14, T.Terrains[I].WalkStepTics);
    AssertEquals('running step tics (0.2 s)', 7, T.Terrains[I].RunStepTics);
    AssertEquals('damage type', 'Slime', T.Terrains[I].DamageType);
    AssertEquals('chunks', 'WaterSplash', T.Splashes[0].ChunkClass);
    AssertEquals('x shift', 8, T.Splashes[0].ChunkXVelShift);
    AssertEquals('no y shift', -1, T.Splashes[0].ChunkYVelShift);
    AssertEquals('base z', 2, T.Splashes[0].ChunkBaseZVel, 0.001);
    AssertTrue('noalert', T.Splashes[0].NoAlert);
    AssertEquals('ifdoom read', 'Ice', T.Terrains[T.TerrainOfFlat('nukage1')].Name);
    AssertTrue('ice', T.Terrains[T.TerrainByName('Ice')].HasFriction and
      (T.Terrains[T.TerrainByName('Ice')].Friction > F));
    AssertEquals('Heretic flat skipped: the default', 'Ice', T.Terrains[T.TerrainOfFlat('FLTWAWA1')].Name);
    T.Parse('terrain Water modify { footclip 4 }');
    I := T.TerrainByName('Water');
    AssertEquals('modified', 4, T.Terrains[I].FootClip, 0.001);
    AssertTrue('modify keeps the rest', T.Terrains[I].Liquid);
    T.Parse('terrain Water { footclip 2 }');
    AssertFalse('a new definition replaces it', T.Terrains[T.TerrainByName('Water')].Liquid);
    AssertEquals('problems', 0, T.Problems);
    Path := 'tools/testdata/terrain.wad';
    if not FileExists(Path) then Path := '../' + Path;
    if FileExists(Path) then
    begin
      W := TDoomWad.Create(WadUrl('freedoom1.wad'));
      try
        W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
        T.LoadFromWad(W);
        AssertEquals('WAD terrains', 3, Length(T.Terrains));
        AssertEquals('WAD floors', 3, T.FlatCount);
        K := T.Terrains[T.TerrainOfFlat('FWATER1')].Name;
        AssertEquals('WAD water', 'Water', K);
        AssertEquals('WAD default', 'Solid', T.Terrains[T.TerrainOfFlat('FLOOR5_2')].Name);
        AssertTrue('WAD ice', T.Terrains[T.TerrainOfFlat('AQF054')].HasFriction);
        AssertEquals('WAD ice steps', 'world/stepr', T.Terrains[T.TerrainOfFlat('AQF054')].RightStepSound);
        AssertEquals('WAD water steps', 'world/drip', T.Terrains[T.TerrainOfFlat('FWATER1')].StepSound);
        AssertEquals('default step volume', 1, T.Terrains[T.TerrainByName('Solid')].StepVolume, 0.001);
      finally
        FreeAndNil(W);
      end;
    end;
  finally
    FreeAndNil(T);
  end;
end;

{ Polyobject 1 of tools/testdata/udmf-poly.wad: its four lines moved from
  the container out in the void to the start spot (-416, 384) in sector
  140, turned by PlacePolyobj, always among the line grid's answers. }
procedure TTestMap.TestPolyobjs;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  L, N, K: Integer;
  Found: TLineList;
  MinX, MaxX, MinY, MaxY: Single;
  Has: Boolean;

  procedure Bounds;
  var
    J: Integer;
  begin
    MinX := 1e9; MaxX := -1e9; MinY := 1e9; MaxY := -1e9;
    for J in M.Polyobjs[0].Verts do
    begin
      MinX := Min(MinX, M.Vertices[J].X); MaxX := Max(MaxX, M.Vertices[J].X);
      MinY := Min(MinY, M.Vertices[J].Y); MaxY := Max(MaxY, M.Vertices[J].Y);
    end;
  end;

begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-poly.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-poly.wad') then
  begin
    WriteLn('TestPolyobjs: no udmf-poly.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-poly.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('polyobjects', 2, Length(M.Polyobjs));
      AssertEquals('number', 0, M.FindPolyobj(1));
      AssertEquals('second', 1, M.FindPolyobj(2));
      AssertEquals('none', -1, M.FindPolyobj(3));
      AssertEquals('mirror', 2, M.Polyobjs[0].Mirror);
      AssertEquals('no mirror', 0, M.Polyobjs[1].Mirror);
      AssertEquals('sound sequence', 1, M.Polyobjs[0].Sound);
      AssertEquals('lines', 4, Length(M.Polyobjs[0].Lines));
      AssertEquals('vertices', 4, Length(M.Polyobjs[0].Verts));
      AssertEquals('sector', 140, M.Polyobjs[0].Sector);
      for L in M.Polyobjs[0].Lines do
      begin
        AssertEquals('wall in the spot sector', 140, M.Linedefs[L].FrontSector);
        AssertEquals('poly line', 0, M.PolyOfLine[L]);
      end;
      Bounds;
      AssertEquals('west', -448, MinX, 0.01);
      AssertEquals('east', -384, MaxX, 0.01);
      AssertEquals('south', 376, MinY, 0.01);
      AssertEquals('north', 392, MaxY, 0.01);
      { A quarter turn stands it north to south. }
      M.Polyobjs[0].Angle := 90;
      M.PlacePolyobj(0);
      Bounds;
      AssertEquals('turned west', -424, MinX, 0.01);
      AssertEquals('turned north', 416, MaxY, 0.01);
      { In the corridor east of the start room its walls take sector 141's
        heights; its chunk stays the start spot's. }
      M.Polyobjs[0].X := -224;
      M.Polyobjs[0].Y := 300;
      M.PlacePolyobj(0);
      AssertEquals('now in 141', 141, M.Polyobjs[0].CurSector);
      AssertEquals('walls in 141', 141, M.Linedefs[M.Polyobjs[0].Lines[0]].FrontSector);
      AssertEquals('chunk sector', 140, M.Polyobjs[0].Sector);
      { Moved far away, the grid still finds its lines there. }
      M.Polyobjs[0].X := 1000;
      M.Polyobjs[0].Y := -900;
      M.PlacePolyobj(0);
      Found := nil;
      N := M.LinesInBox(990, -910, 1010, -890, Found);
      Has := false;
      for K := 0 to N - 1 do
        if Found[K] = M.Polyobjs[0].Lines[0] then Has := true;
      AssertTrue('grid finds it', Has);
      for K := 1 to N - 1 do
        AssertTrue('ascending', Found[K - 1] < Found[K]);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Sector_Set3dFloor in tools/testdata/udmf-3dfloor.wad: a translucent
  slab (64..80) in the start room (140) and a solid step (0..24) in 141. }
{ udmf-3dfloor5.wad: water in the pit east of E1M1's lift (-128..-80,
  sectors 17 and 142) and a solid slab filling the corridor east of the
  start room (141, 0..128). }
procedure TTestMap.Test3dWaterSplash;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  Water, I: Integer;
  Top: Single;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor5.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor5.wad') then
  begin
    WriteLn('Test3dWaterSplash: no udmf-3dfloor5.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor5.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('3D floors', 3, Length(M.Floors3D));
      Water := -1;
      for I := 0 to High(M.Floors3D) do
        if M.Floors3D[I].Swimmable and (M.Floors3D[I].Target = 17) then Water := I;
      AssertTrue('pit water', Water >= 0);
      AssertEquals('top flat', 'FWATER1', M.Sectors[M.Floors3D[Water].Control].CeilingTex);
      { A fall from above through the surface, not one under it or up. }
      AssertEquals('fall in', Water, M.WaterSurfaceCrossed(17, 300, 256, 0, -100, Top));
      AssertEquals('surface', -80, Top, 0.01);
      AssertEquals('under the surface', -1, M.WaterSurfaceCrossed(17, 300, 256, -90, -110, Top));
      AssertEquals('going up', -1, M.WaterSurfaceCrossed(17, 300, 256, -100, 0, Top));
      AssertEquals('no water there', -1, M.WaterSurfaceCrossed(140, -416, 256, 50, -10, Top));
      { Sound: the corridor's slab closes the start room's east edge; the
        water does not close the pit's edges. }
      AssertTrue('corridor closed', M.SlabsCloseLine(834));
      AssertFalse('water lets sound through', M.SlabsCloseLine(1159));
      AssertFalse('a line without 3D floors', M.SlabsCloseLine(1045));
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  { udmf-3dfloor.wad's step (0..24) leaves the corridor open above it. }
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertFalse('a low step', M.SlabsCloseLine(834));
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.Test3dWater;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  Water, Slab, I: Integer;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor2.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor2.wad') then
  begin
    WriteLn('Test3dWater: no udmf-3dfloor2.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor2.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      Water := -1;
      Slab := -1;
      for I := 0 to High(M.Floors3D) do
        if M.Floors3D[I].Target = 140 then Water := I else Slab := I;
      AssertTrue('water', (Water >= 0) and M.Floors3D[Water].Swimmable and not M.Floors3D[Water].Solid);
      AssertEquals('in the water', Water, M.WaterSlabAt(140, -416, 256, 30));
      AssertEquals('above it', -1, M.WaterSlabAt(140, -416, 256, 70));
      { Water does not hold the player up. }
      AssertEquals('water floor', 0, M.FloorAtZ(140, -416, 256, 70), 0.01);
      { The corridor's slab: its top slopes from 72 to 96, its light (255)
        below it, the sector's own above. }
      AssertTrue('slab', (Slab >= 0) and M.Floors3D[Slab].Solid and M.Floors3D[Slab].LightBelow);
      AssertEquals('top south', 72, M.SlabTop(Slab, -224, 128), 0.01);
      AssertEquals('top north', 96, M.SlabTop(Slab, -224, 384), 0.01);
      AssertEquals('bottom', 64, M.SlabBottom(Slab, -224, 300), 0.01);
      AssertEquals('above the sloped top', 96, M.FloorAtZ(141, -224, 384, 100), 0.01);
      AssertEquals('light under', 255, M.LightAt(141, -224, 200, 10));
      AssertEquals('light over', M.Sectors[141].LightLevel, M.LightAt(141, -224, 200, 100));
      AssertEquals('light in the water', 96, M.LightAt(140, -416, 256, 10));
      AssertFalse('not drawn inside', M.Floors3D[Water].RenderInside);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  { udmf-3dfloor3.wad: type 2 + 4, drawn from inside; green fog in the
    control sector (the view's tint). }
  if not FileExists(Dir + 'udmf-3dfloor3.wad') then Exit;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor3.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('one slab', 1, Length(M.Floors3D));
      AssertTrue('swimmable, inside', M.Floors3D[0].Swimmable and M.Floors3D[0].RenderInside);
      AssertTrue('green', M.Sectors[M.Floors3D[0].Control].HasFade);
      AssertEquals('green g', $A0 / 255, M.Sectors[M.Floors3D[0].Control].FadeColor.Y, 0.001);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  { udmf-3dfloor4.wad: the slab's top through its triangular control
    sector's vertex heights (8 at y 128, 40 at y 384). }
  if not FileExists(Dir + 'udmf-3dfloor4.wad') then Exit;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor4.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('one slab', 1, Length(M.Floors3D));
      AssertEquals('top south', 8, M.SlabTop(0, -224, 128), 0.01);
      AssertEquals('top north', 40, M.SlabTop(0, -224, 384), 0.01);
      AssertEquals('bottom', 0, M.SlabBottom(0, -224, 300), 0.01);
      AssertEquals('stand on it', 24, M.FloorAtZ(141, -224, 256, 40), 0.01);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.Test3dFloors;
var
  Dir: String;
  W: TDoomWad;
  M: TDoomMap;
  I, S: Integer;
  F: Single;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-3dfloor.wad') then
  begin
    WriteLn('Test3dFloors: no udmf-3dfloor.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-3dfloor.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('3D floors', 2, Length(M.Floors3D));
      for I := 0 to High(M.Floors3D) do
      begin
        S := M.Floors3D[I].Control;
        AssertTrue('a control sector', (S >= 0) and (S < Length(M.Sectors)));
        AssertTrue('a solid slab', M.Floors3D[I].Solid);
        if M.Floors3D[I].Target = 140 then
        begin
          AssertEquals('slab bottom', 64, M.Sectors[S].FloorHeight, 0.01);
          AssertEquals('slab top', 80, M.Sectors[S].CeilingHeight, 0.01);
          AssertEquals('slab alpha', 160 / 255, M.Floors3D[I].Alpha, 0.01);
        end else
        begin
          AssertEquals('step target', 141, M.Floors3D[I].Target);
          AssertEquals('step top', 24, M.Sectors[S].CeilingHeight, 0.01);
          AssertEquals('step opaque', 1, M.Floors3D[I].Alpha, 0.01);
        end;
      end;
      { Heights around the slabs: under the start room's (64..80) the
        ceiling is its bottom, above it the floor is its top. }
      AssertEquals('under: floor', 0, M.FloorAtZ(140, -416, 256, 10), 0.01);
      AssertEquals('under: ceiling', 64, M.CeilingAtZ(140, -416, 256, 10), 0.01);
      AssertEquals('above: floor', 80, M.FloorAtZ(140, -416, 256, 75), 0.01);
      AssertTrue('above: ceiling', M.CeilingAtZ(140, -416, 256, 75) > 80);
      AssertEquals('step: floor', 24, M.FloorAtZ(141, -224, 256, 24), 0.01);
      AssertEquals('no slab', M.FloorAt(99, -150, 256), M.FloorAtZ(99, -150, 256, 50), 0.01);
      { A ray straight up from 40 under the slab enters it at 64. }
      AssertTrue('up: hit', M.SlabHit(-416, 256, 40, -416, 256, 120, F));
      AssertEquals('up: where', (64 - 40) / 80, F, 0.02);
      AssertFalse('below: clear', M.SlabHit(-460, 256, 10, -380, 256, 50, F));
      AssertTrue('through: hit', M.SlabHit(-460, 256, 70, -380, 256, 70, F));
      AssertFalse('not water', M.Floors3D[0].Swimmable);
      AssertEquals('no water', -1, M.WaterSlabAt(140, -416, 256, 10));
      AssertEquals('140 has one', 1, Length(M.SectorFloors3D[140]));
      AssertEquals('141 has one', 1, Length(M.SectorFloors3D[141]));
      AssertEquals('99 has none', 0, Length(M.SectorFloors3D[99]));
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ DoomGldefs: lights, includes, frame bindings, brightmaps, the animated
  radii, and tools/testdata/gldefs.wad through a WAD. }
procedure TTestMap.TestGldefs;
const
  Text = '// lights' + LineEnding +
    '#include "LIGHTS2"' + LineEnding +
    'pointlight LAMP { color 1.0 0.5 0.25 size 100 offset 4 48 2 subtractive 0 }' + LineEnding +
    'flickerlight FLICK { color 1 1 1 size 10 secondarysize 20 chance 0.5 }' + LineEnding +
    '/* a block */ object Column { frame COLU { light LAMP } }' + LineEnding +
    'object DoomImp { frame TROOAB { light PULSE } frame BAL1 { light NOSUCH } }' + LineEnding +
    'brightmap texture COMPSTA1 { map BMCOMPST iwad }' + LineEnding +
    'glow { flats { NUKAGE1 } }';
var
  Lumps: TGldefsLumps;
  Problems, Path: String;
  L: TGlLight;
  W: TDoomWad;
  G: TDoomGraphics;
  Img: TDoomImage;
  I, X, Y, Bright, Dark: Integer;
  Seen10, Seen20: Boolean;
begin
  ClearGldefs;
  Lumps := TGldefsLumps.Create;
  try
    Problems := ParseGldefs(Text, @Lumps.Read);
  finally
    FreeAndNil(Lumps);
  end;
  AssertEquals('lights', 3, Length(GlLights));
  AssertEquals('bindings', 2, Length(GlBindings));
  AssertEquals('brightmaps', 1, Length(GlBrightmaps));
  AssertEquals('brightmap', 'BMCOMPST', GlBrightmaps[0].Map);
  AssertTrue('problems: ' + Problems, (Pos('unknown light NOSUCH', Problems) > 0) and (Pos('glow', Problems) > 0));
  AssertTrue('lamp, any frame', GldefsLightFor('COLU', 'C', L));
  AssertEquals('its name', 'LAMP', L.Name);
  AssertTrue('colour', TVector3.Equals(L.Color, Vector3(1, 0.5, 0.25)));
  AssertTrue('offset: height', L.Offset.Y = 48);
  AssertTrue('imp frame A', GldefsLightFor('TROO', 'A', L) and (L.Kind = glPulse));
  AssertFalse('imp frame C', GldefsLightFor('TROO', 'C', L));
  AssertFalse('no binding', GldefsLightFor('BAL1', 'A', L));
  { A pulse goes from size to secondary size and back. }
  GldefsLightFor('TROO', 'B', L);
  AssertTrue('pulse start', Abs(GldefsRadius(L, 0) - 32) < 0.01);
  AssertTrue('pulse middle', Abs(GldefsRadius(L, 1) - 96) < 0.01);
  AssertTrue('pulse end', Abs(GldefsRadius(L, 2) - 32) < 0.01);
  { A flicker shows both sizes, the same at the same moment. }
  Seen10 := false;
  Seen20 := false;
  for I := 0 to 69 do
  begin
    if GldefsRadius(GlLights[2], I / 35) = 10 then Seen10 := true;
    if GldefsRadius(GlLights[2], I / 35) = 20 then Seen20 := true;
  end;
  AssertTrue('flicker sizes', Seen10 and Seen20);
  AssertTrue('flicker repeatable', GldefsRadius(GlLights[2], 0.5) = GldefsRadius(GlLights[2], 0.5));

  Path := 'tools/testdata/gldefs.wad';
  if not FileExists(Path) then Path := '../tools/testdata/gldefs.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    AssertTrue('loaded', LoadGldefs(W));
    AssertEquals('wad lights', 3, Length(GlLights));
    AssertTrue('red lamp', GldefsLightFor('COLU', 'A', L) and (L.Name = 'REDLAMP'));
    AssertEquals('wad brightmaps', 3, Length(GlBrightmaps));
    { The brightmaps coded into the texels' alpha: a patch's stripes on
      a texture, a PNG's checkerboard on a flat. }
    G := TDoomGraphics.Create(W);
    try
      Img := G.Texture('BASE2');
      AssertTrue('texture brightmap', Img.Brightmap and not Img.HasAlpha);
      Bright := 0;
      Dark := 0;
      for Y := 0 to Img.Height - 1 do
        for X := 0 to Img.Width - 1 do
          if Img.Image.PixelPtr(X, Y)^.W = BrightmapAlpha(1) then Inc(Bright)
          else if Img.Image.PixelPtr(X, Y)^.W = 255 then Inc(Dark);
      AssertTrue(Format('stripes: %d bright, %d dark', [Bright, Dark]),
        (Bright > 0) and (Dark > 0) and (Bright + Dark = Img.Width * Img.Height));
      Img := G.Flat('AQF054');
      AssertTrue('flat brightmap', Img.Brightmap);
      { CGE's rows grow upwards: the PNG's top-left (white) square is at
        the top here, so the bottom row starts black. }
      AssertEquals('checker top left', BrightmapAlpha(1), Img.Image.PixelPtr(0, 63)^.W);
      AssertEquals('checker bottom left', 255, Img.Image.PixelPtr(0, 0)^.W);
      AssertEquals('checker next square', BrightmapAlpha(1), Img.Image.PixelPtr(8, 0)^.W);
      AssertFalse('no brightmap', G.Texture('STARTAN3').Brightmap);
    finally
      FreeAndNil(G);
    end;
  finally
    FreeAndNil(W);
    ClearGldefs;
  end;
  AssertEquals('alpha, none', 255, BrightmapAlpha(0));
  AssertEquals('alpha, full', 130, BrightmapAlpha(1));
end;

function LookWithLight(const Light: Integer; const Absolute: Boolean): TPlaneLook;
begin
  Result := Default(TPlaneLook);
  Result.Light := Light;
  Result.LightAbsolute := Absolute;
end;

procedure TTestMap.TestUdmf;
const
  Text = 'namespace = "ZDoom"; // a comment' + LineEnding +
    '/* block' + LineEnding + 'comment */' + LineEnding +
    'vertex { x = 1.5; y = -0x10; }' + LineEnding +
    'linedef { v1 = 0; v2 = 1; blocking = true; comment = "say \"hi\""; }';
var
  U: TUdmfMap;
  H: THexenLine;
  G: TGenLine;
  W: TDoomWad;
  M: TDoomMap;
  Dir: String;
  I, Specials: Integer;
begin
  U := TUdmfMap.Create(Text);
  try
    AssertEquals('no error', '', U.Error);
    AssertEquals('namespace', 'zdoom', U.Namespace);
    AssertTrue('hexen specials', U.HexenSpecials);
    AssertEquals('blocks', 2, U.BlockCount);
    AssertEquals('kind', 'vertex', U.Blocks[0].Kind);
    AssertTrue('float', UdmfFloat(U.Blocks[0], 'x') = 1.5);
    AssertEquals('hex', -16, UdmfInt(U.Blocks[0], 'y'));
    AssertTrue('bool', UdmfBool(U.Blocks[1], 'blocking'));
    AssertEquals('escaped string', 'say "hi"', UdmfStr(U.Blocks[1], 'comment'));
    AssertEquals('default', 7, UdmfInt(U.Blocks[1], 'sideback', 7));
  finally
    FreeAndNil(U);
  end;
  U := TUdmfMap.Create('namespace = "doom";' + LineEnding + 'vertex { x = 1 }');
  try
    AssertTrue('error: ' + U.Error, Pos('line 2', U.Error) > 0);
    AssertFalse('doom specials', U.HexenSpecials);
  finally
    FreeAndNil(U);
  end;

  { Doors: Doom's 1 is Door_Raise(0, 16, 150), used by players and monsters. }
  H := TranslateHexenLine(12, [0, 16, 150], UaPlayerUse or UaMonsterUse or UaRepeat);
  G := DecodeGeneralized(H.Special);
  AssertTrue('door', G.Kind = gkDoor);
  AssertTrue('door DR', G.Trigger = gtDR);
  AssertTrue('door slow', G.Speed = gsSlow);
  AssertEquals('door delay', 150, G.DelayTics);
  AssertTrue('door monsters', G.Monster);
  G := DecodeGeneralized(TranslateHexenLine(13, [4, 64, 0, 2], UaPlayerUse).Special);
  AssertTrue('locked blue door, open', (G.Kind = gkLockedDoor) and (G.Key = gkyBlueCard) and
    (G.DoorKind = gdOpen) and (G.Trigger = gtS1) and (G.Speed = gsFast));
  { Lifts, floors. }
  H := TranslateHexenLine(62, [3, 32, 105], UaPlayerCross or UaMonsterCross or UaRepeat);
  G := DecodeGeneralized(H.Special);
  AssertTrue('lift', (G.Kind = gkLift) and (G.Trigger = gtWR) and (G.Speed = gsNormal) and
    (G.DelayTics = 105) and G.Monster);
  AssertEquals('lift tag', 3, H.Tag);
  G := DecodeGeneralized(TranslateHexenLine(21, [5, 8], UaPlayerUse).Special);
  AssertTrue('floor down to lowest', (G.Kind = gkFloor) and (not G.Up) and
    (G.Target = gtLowestNeighbour) and (G.Speed = gsSlow));
  G := DecodeGeneralized(TranslateHexenLine(23, [5, 8, 32], UaPlayerCross).Special);
  AssertTrue('floor up by 32', (G.Kind = gkFloor) and G.Up and (G.Target = gtBy32));
  H := TranslateHexenLine(23, [5, 8, 40], UaPlayerUse or UaRepeat);
  AssertEquals('floor up by 40', UdmfFloorByValue, H.Special);
  AssertEquals('its height', 40, H.Args[2]);
  AssertEquals('its trigger: SR', 3, H.Trigger);
  { Exits, teleports, lights, scripts. }
  AssertEquals('exit switch', 11, TranslateHexenLine(243, [0], UaPlayerUse).Special);
  H := TranslateHexenLine(136, [40, 10, 64, 40, 48], UaPlayerUse);
  AssertEquals('Thing_ProjectileGravity', UdmfThingProjectileGravity, H.Special);
  AssertEquals('Thing_ProjectileGravity vspeed', 48, H.Args[4]);
  AssertEquals('Thing_Projectile', UdmfThingProjectile, TranslateHexenLine(134, [40, 127], UaPlayerUse).Special);
  AssertEquals('secret exit walk', 124, TranslateHexenLine(244, [0], UaPlayerCross).Special);
  H := TranslateHexenLine(70, [7, 0], UaPlayerCross or UaRepeat);
  AssertEquals('teleport WR', 97, H.Special);
  AssertEquals('teleport by thing id', 7, H.TeleportTid);
  AssertEquals('monster teleport', 125, TranslateHexenLine(70, [0, 4], UaMonsterCross).Special);
  AssertEquals('light 255 switch', 171, TranslateHexenLine(112, [2, 255], UaPlayerUse).Special);
  AssertEquals('light 200', UdmfLightToValue, TranslateHexenLine(112, [2, 200], UaPlayerUse).Special);
  H := TranslateHexenLine(80, [1, 0, 7], UaPlayerUse);
  AssertEquals('ACS_Execute', UdmfAcsExecute, H.Special);
  AssertEquals('ACS: no sector tag', 0, H.Tag);
  AssertEquals('ACS: script argument', 7, H.Args[2]);
  AssertEquals('ACS: a switch', 2, H.Trigger);
  H := TranslateHexenLine(135, [20, 5, 64, 21], UaPlayerUse);
  AssertEquals('Thing_Spawn', UdmfThingSpawn, H.Special);
  AssertEquals('Thing_Spawn: no sector tag', 0, H.Tag);
  AssertEquals('Thing_Spawn: new tid', 21, H.Args[3]);
  AssertEquals('Thing_Remove', UdmfThingRemove, TranslateHexenLine(132, [22], UaPlayerCross).Special);
  AssertEquals('HealThing', UdmfHealThing, TranslateHexenLine(248, [10], UaPlayerUse).Special);
  H := TranslateHexenLine(223, [9, 64, 0, 2], 0);
  AssertEquals('Scroll_Floor (static)', UdmfScrollFloor, H.Special);
  AssertEquals('Scroll_Floor: nothing unsupported', '', H.Unsupported);
  AssertEquals('Scroll_Ceiling', UdmfScrollCeiling, TranslateHexenLine(224, [9, 0, 32], 0).Special);
  AssertEquals('Sector_SetFriction', UdmfFriction, TranslateHexenLine(219, [12, 200], 0).Special);
  AssertEquals('Sector_SetWind', UdmfWind, TranslateHexenLine(218, [12, 32, 64], 0).Special);
  H := TranslateHexenLine(29, [12, 16, 0], UaPlayerUse);
  AssertEquals('Pillar_Build', UdmfPillarBuild, H.Special);
  AssertEquals('Pillar_Build: sector tag', 12, H.Tag);
  AssertEquals('Pillar_Open', UdmfPillarOpen, TranslateHexenLine(30, [12, 16], UaPlayerUse).Special);
  { Sector types: Doom's light types, secret, damage. }
  AssertEquals('flicker', 1, TranslateZDoomSectorSpecial(65));
  AssertEquals('secret', 128, TranslateZDoomSectorSpecial(1024));
  AssertEquals('nukage, damage 2', 7 or 64, TranslateZDoomSectorSpecial(71 or 512));

  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf.wad') then
  begin
    WriteLn('TestUdmf: no udmf.wad (python3 tools/make_udmf_wad.py), the maps skipped');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf.wad')));
    AssertTrue('a map name', W.MapNames.IndexOf('E1M1') >= 0);
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertTrue('udmf', M.Udmf);
      AssertEquals('namespace', 'zdoom', M.UdmfNamespace);
      AssertEquals('built nodes', 'BUILT', M.NodesFormat);
      AssertEquals('lines', 1175, Length(M.Linedefs));
      AssertEquals('sectors', 182, Length(M.Sectors));
      AssertEquals('start room', 140, M.SectorAt(-416, 256));
      AssertEquals('sector id', 9, M.Sectors[141].Tag);
      AssertEquals('floor by value', UdmfFloorByValue, M.Linedefs[829].Special);
      AssertEquals('scrolling wall', 1, M.ScrollingSides);
      AssertTrue('translucent line', M.LineAlpha[1046] < 0.6);
      AssertEquals('ACS line', UdmfAcsExecute, M.Linedefs[1052].Special);
      AssertEquals('no BEHAVIOR', 0, Length(M.Behavior));
      { Teleport(5, 0): the destination's sector got a tag for it. }
      AssertEquals('teleport', 39, M.Linedefs[911].Special);
      AssertEquals('teleport tag', M.Sectors[M.SectorAt(1000, -900)].Tag, M.Linedefs[911].Tag);
      AssertTrue('a new tag', M.Linedefs[911].Tag > 9);
      Specials := 0;
      for I := 0 to High(M.Linedefs) do
        if M.Linedefs[I].Special <> 0 then Inc(Specials);
      AssertEquals('specials', 47, Specials);
      Specials := 0;
      for I := 0 to High(M.Sectors) do
        if (M.Sectors[I].Special and 128) <> 0 then Inc(Specials);
      AssertEquals('secrets (ZDoom 1024)', 4, Specials);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  { The look fields (rendering stage 1). }
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-look.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertTrue('light colour', M.Sectors[140].HasColor and
        TVector3.Equals(M.Sectors[140].LightColor, Vector3(1, $A0 / 255, $70 / 255)));
      AssertTrue('fog', M.Sectors[141].HasFade and not M.Sectors[140].HasFade);
      AssertTrue('floor turned', M.Sectors[140].FloorLook.Rotation = 45);
      AssertTrue('floor scale', M.Sectors[140].FloorLook.ScaleX = 2);
      AssertTrue('ceiling scale 1', ScaleOr1(M.Sectors[140].CeilingLook.ScaleX) = 1);
      AssertTrue('side scale', M.Sidedefs[M.Linedefs[829].Side[0]].PartScaleX[1] = 2);
      AssertTrue('side offset', M.Sidedefs[M.Linedefs[1046].Side[0]].PartOffsetX[1] = 32);
      AssertEquals('side light', 224, SideLightLevel(M.Sidedefs[M.Linedefs[1046].Side[0]], 160));
      AssertEquals('absolute light', 40, PlaneLightLevel(LookWithLight(40, true), 200));
      AssertEquals('light clamped', 255, PlaneLightLevel(LookWithLight(100, false), 200));
      { Light things: a green point light, a magenta pulse; the
        subtractive one is not drawn. }
      AssertEquals('light things', 2, Length(M.MapLights));
      AssertTrue('green', TVector3.Equals(M.MapLights[0].Light.Color, Vector3(0, 1, 64 / 255)));
      AssertTrue('radius', M.MapLights[0].Light.Size = 160);
      AssertTrue('above the floor', M.MapLights[0].Z = M.Sectors[140].FloorHeight + 32);
      AssertTrue('pulse', (M.MapLights[1].Light.Kind = glPulse) and (M.MapLights[1].Light.SecondarySize = 224));
      AssertTrue('pulse cycle: its angle in tics', Abs(M.MapLights[1].Light.Interval - 2) < 0.001);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'udmf-doom.wad')));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('namespace', 'doom', M.UdmfNamespace);
      AssertEquals('ZNODES', 'XGLN', M.NodesFormat);
      AssertEquals('doom specials', 1, M.Linedefs[537].Special);
      AssertEquals('start room', 140, M.SectorAt(-416, 256));
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestScrollers;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;

  procedure CheckVector(const What: String; const V: TVector2; const X, Y: Single);
  begin
    AssertTrue(Format('%s: (%g, %g), expected (%g, %g)', [What, V.X, V.Y, X, Y]),
      (Abs(V.X - X) < 1e-4) and (Abs(V.Y - Y) < 1e-4));
  end;

begin
  Path := 'tools/testdata/scroll.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/scroll.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('walls', 2, M.ScrollingSides);
      AssertEquals('floors', 1, M.ScrollingFloors);
      AssertEquals('ceilings', 1, M.ScrollingCeilings);
      AssertEquals('carrying floors', 1, M.CarryingFloors);
      { 254 from line 898 (48 east) onto line 911 (48 west). }
      CheckVector('254 wall', M.SideScroll[M.Linedefs[911].Side[0]], 1.5, 0);
      { 255 with the offsets (2, 0). }
      CheckVector('255 wall', M.SideScroll[M.Linedefs[1046].Side[0]], -2, 0);
      { 253 / 250 from lines 64 long pointing north. }
      CheckVector('floor', M.FloorScroll[141], 0, 2);
      CheckVector('ceiling', M.CeilingScroll[141], 0, 2);
      CheckVector('carry', M.Carry[141], 0, 2 * 0.1875);
      CheckVector('start room floor', M.FloorScroll[140], 0, 0);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Boom's friction and pushers on tools/testdata/friction.wad
  (tools/make_friction_wad.py). }
procedure TTestMap.TestFriction;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
  I, Points: Integer;
begin
  Path := 'tools/testdata/friction.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/friction.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      { 192 units of 223 line: ice, 0x1EB8 * 192 / 0x80 + 0xD000. }
      AssertEquals('ice friction', ($1EB8 * 192 / $80 + $D000) / $10000, M.Friction[140], 1e-5);
      AssertTrue('ice: less thrust', M.MoveFactor[140] < 0.2);
      { 64 units: mud. }
      AssertTrue('mud friction', M.Friction[141] < $E800 / $10000);
      AssertEquals('elsewhere Doom''s', $E800 / $10000, M.Friction[0], 1e-6);
      AssertEquals('pushers', 2, Length(M.Pushers));
      Points := 0;
      for I := 0 to High(M.Pushers) do
        if M.Pushers[I].Kind = pkCurrent then
        begin
          AssertEquals('current sector', 144, M.Pushers[I].Sector);
          AssertEquals('current west', -1, M.Pushers[I].X, 1e-6);
        end else
        begin
          Inc(Points);
          AssertTrue('push thing', M.Pushers[I].Kind = pkPush);
          AssertEquals('push radius', 256, M.Pushers[I].Radius, 1e-3);
        end;
      AssertEquals('one point pusher', 1, Points);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Boom's translucency (260) on tools/testdata/translucent.wad
  (tools/make_translucent_wad.py): the default 66% and a custom map made
  a quarter opaque, its opacity estimated from the map. }
procedure TTestMap.TestTranslucency;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
begin
  Path := 'tools/testdata/translucent.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/translucent.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('translucent lines', 3, M.TranslucentLines);
      AssertEquals('default map', 0.66, M.LineAlpha[1052], 1e-6);
      AssertEquals('custom map, estimated', 0.25, M.LineAlpha[837], 0.05);
      AssertEquals('tagged with the 260 line', M.LineAlpha[837], M.LineAlpha[832], 1e-6);
      AssertEquals('the map''s name is not drawn', '-', M.Sidedefs[M.Linedefs[832].Side[0]].MiddleTex);
      AssertEquals('others solid', 1, M.LineAlpha[0], 1e-6);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Boom's light and sky transfers on tools/testdata/transfer.wad
  (tools/make_transfer_wad.py). }
procedure TTestMap.TestTransfers;
var
  W: TDoomWad;
  M: TDoomMap;
  Path: String;
begin
  Path := 'tools/testdata/transfer.wad';
  if not FileExists(Path) then
    Path := '../tools/testdata/transfer.wad';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals('light transfer lines', 2, M.LightTransfers);
      AssertEquals('floor light from 133', 133, M.FloorLightSector[140]);
      AssertEquals('ceiling light from 133', 133, M.CeilingLightSector[140]);
      AssertEquals('others their own', -1, M.FloorLightSector[141]);
      AssertEquals('sky texture', 'STARTAN3', M.SkyTransferTexture);
      AssertTrue('272 mirrors', M.SkyTransferFlipped);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;


{ DoomDemo's file: the floats come back bit for bit, an update that ran
  no tics is kept only when an action follows it, the end line carries
  the summary, and a second level starts from its own state. }
procedure TTestWad.TestDemoFile;
var
  FileName: String;
  Rec: TDemoRecorder;
  State: TJSONObject;
  Demo: TDemoPlayer;
  E: TDemoEvent;
  Kinds: String;
  NextState: TJSONObject;
const
  Letters: array [TDemoEventKind] of Char = ('T', 'U', 'F', 'R', 'P', 'N', 'W', 'C', 'E', 'X');
var
  Text: String;
begin
  FileName := GetTempFileName('', 'castle-doom-demo');
  State := TJSONObject.Create(['map', 'E1M1', 'skill', 3]);
  try
    Rec := TDemoRecorder.Create(FileName, 777, State);
    try
      Rec.Update(1, [-416.25, 256, 0, 90, -1.5e-7, 41.0, 3.4e38, 0, 0, -1, 0.125, -30]);
      Rec.Update(0, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);  { dropped: no action follows }
      Rec.Update(0, [9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9]);      { kept: the use sees it }
      Rec.Event(deUse);
      Rec.Event(deSelectWeapon, 3);
      Rec.Update(2, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
      Rec.Check(35, $DEADBEEF);
      Rec.Event(deNextWeapon, -1);
      Rec.Update(0, [5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5]);    { dropped at the end }
      Rec.EndLevel(36, $12345678, 'kills 1/2 health 100');
      State.Strings['map'] := 'E1M2';
      Rec.NextLevel(State);
      Rec.Update(3, [7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7]);
      Rec.Event(deFire);
      Rec.EndLevel(40, $87654321, 'kills 2/3 health 90');
      AssertFalse('a file recording', Rec.InMemory);
    finally
      FreeAndNil(Rec);
    end;
    { In memory (the browser's): the same lines, cheats among them. }
    Rec := TDemoRecorder.CreateInMemory('castle-config:/last-demo.cdemo', 5, State);
    try
      AssertTrue('in memory', Rec.InMemory);
      Rec.Update(1, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
      Rec.Cheat('P', 3001, 250.5);
      Rec.Cheat('K', 0, 0);
      Rec.EndLevel(1, 1, 'kills 0/0');
      Text := Rec.Text;
    finally
      FreeAndNil(Rec);
    end;
  finally
    FreeAndNil(State);
  end;
  AssertTrue('a cheat line', Pos(#10'X P ', Text) > 0);
  Demo := TDemoPlayer.CreateFromText('memory', Text);
  try
    AssertTrue('valid', Demo.Valid);
    AssertEquals('seed from text', 5, Demo.Seed);
    Kinds := '';
    while Demo.Next(E) do
    begin
      Kinds := Kinds + Letters[E.Kind];
      if (E.Kind = deCheat) and (E.Text = 'P') then
        AssertTrue('cheat numbers', (E.Values[0] = 3001) and (E.Values[1] = Single(250.5)));
    end;
    AssertEquals('cheat events', 'TXXE', Kinds);
  finally
    FreeAndNil(Demo);
  end;
  { Not demos: refused without an exception (the web cannot catch one). }
  Demo := TDemoPlayer.CreateFromText('junk', 'junk');
  try
    AssertFalse('junk', Demo.Valid);
    AssertTrue('why', Pos('not a Castle DOOM demo', Demo.Error) > 0);
  finally
    FreeAndNil(Demo);
  end;
  Demo := TDemoPlayer.CreateFromText('no state', 'CASTLEDOOMDEMO 1'#10'seed 1'#10'state [1, 2'#10);
  try
    AssertFalse('no state', Demo.Valid);
  finally
    FreeAndNil(Demo);
  end;
  Demo := TDemoPlayer.Create(FileName);
  try
    AssertEquals('seed', 777, Demo.Seed);
    AssertEquals('state', 'E1M1', Demo.State.Get('map', ''));
    Kinds := '';
    while Demo.Next(E) do
    begin
      Kinds := Kinds + Letters[E.Kind];
      if (E.Kind = deUpdate) and (Length(Kinds) = 1) then
      begin
        AssertEquals('tics', 1, E.Tics);
        AssertTrue('x exact', E.Values[0] = Single(-416.25));
        AssertTrue('tiny exact', E.Values[4] = Single(-1.5e-7));
        AssertTrue('huge exact', E.Values[6] = Single(3.4e38));
        AssertTrue('walk exact', E.Values[11] = Single(-30));
      end;
      if (E.Kind = deUpdate) and (Length(Kinds) = 2) then
        AssertTrue('the kept frame', E.Values[0] = 9);
      if E.Kind = deSelectWeapon then AssertEquals('weapon', 3, E.Arg);
      if E.Kind = deNextWeapon then AssertEquals('delta', -1, E.Arg);
      if E.Kind = deCheck then
        AssertTrue('check', (E.Tics = 35) and (E.Hash = $DEADBEEF));
      if E.Kind = deEnd then
      begin
        AssertTrue('end', (E.Tics = 36) and (E.Hash = $12345678));
        AssertEquals('summary', 'kills 1/2 health 100', E.Text);
      end;
    end;
    AssertEquals('events in order', 'TTUWTCNE', Kinds);
    NextState := Demo.NextLevelState;
    try
      AssertTrue('the next level', (NextState <> nil) and (NextState.Get('map', '') = 'E1M2'));
    finally
      FreeAndNil(NextState);
    end;
    Kinds := '';
    while Demo.Next(E) do
      Kinds := Kinds + Letters[E.Kind];
    AssertEquals('the next level''s events', 'TFE', Kinds);
    AssertTrue('no third level', Demo.NextLevelState = nil);
    AssertTrue('at the end', Demo.AtEnd);
  finally
    FreeAndNil(Demo);
    DeleteFile(FileName);
  end;
end;

{ Demo format 2: "=" for the values of the update before, the unchanged
  ones at the end left out, saved states as CompactJSON (exact floats in
  few digits, arrays of objects as key tables) expanded back exactly;
  format 1 still reads; ReadGhostTracks gives each level's path and its
  finish (an "exit" end or a next level). }
procedure TTestWad.TestDemoCompact;
const
  V1Text = 'CASTLEDOOMDEMO 1'#10'seed 3'#10'state {"map":"E1M1","tic":0}'#10 +
    'T 2 3F800000 40000000 40400000 40800000 40A00000 40C00000 40E00000 41000000 41100000 41200000 41300000 41400000'#10 +
    'E 2 00000001 kills 0/0'#10;
var
  Rec: TDemoRecorder;
  State, Orig: TJSONObject;
  Expanded: TJSONData;
  Demo: TDemoPlayer;
  E: TDemoEvent;
  Text, Compact: String;
  Lines: TStringList;
  Tracks: TGhostTracks;
  Track: TGhostTrack;
  I: Integer;
begin
  { Exact floats and key tables. }
  Orig := TJSONObject(GetJSON('{"map":"E1M1","tic":7,"f":[0.1,-0.0,1e-7,123456789.0,0.5,1.0,3.4e38],' +
    '"actors":[{"type":1,"x":0.25,"v":[0.0,0.0]},{"type":2,"x":-3.0,"v":[1.5,0.0]},{"type":3,"extra":true}],' +
    '"one":[{"a":1}],"names":["A","B"],"empty":[],"o":{"k":null}}'));
  try
    Compact := CompactJSON(Orig);
    AssertTrue('shorter: ' + Compact, Length(Compact) < Length(Orig.AsJSON) div 2);
    AssertTrue('a key table', Pos('"#keys":[["type","x","v"],["type","extra"]]', Compact) > 0);
    AssertTrue('few digits: ' + Compact, Pos('[0.1,-0.0,1E-7,', Compact) > 0);
    Expanded := GetJSON(Compact);
    try
      State := TJSONObject(ExpandJSON(Expanded));
      try
        AssertEquals('expanded back', Orig.AsJSON, State.AsJSON);
        AssertTrue('a float stays a float', State.Arrays['f'].Items[5] is TJSONFloatNumber);
      finally
        FreeAndNil(State);
      end;
    finally
      FreeAndNil(Expanded);
    end;
  finally
    FreeAndNil(Orig);
  end;

  { "=" and trailing values left out; a ghost of two levels. }
  State := TJSONObject.Create(['map', 'E1M1', 'tic', 10]);
  try
    Rec := TDemoRecorder.CreateInMemory('memory', 1, State);
    try
      Rec.Update(1, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      Rec.Update(2, [1, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      Rec.Update(1, [1, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      Rec.Update(1, [1, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 11, -12]);
      Rec.EndLevel(15, 1, 'kills 0/0 exit');
      State.Strings['map'] := 'E1M2';
      State.Integers['tic'] := 0;
      Rec.NextLevel(State);
      Rec.Update(3, [1, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 11, -12]);
      Rec.Update(3, [8, 2.5, 3, 4, 5, 6, 7, 8, 9, 10, 11, -12]);
      Rec.EndLevel(6, 1, 'kills 0/0');
      Text := Rec.Text;
    finally
      FreeAndNil(Rec);
    end;
  finally
    FreeAndNil(State);
  end;
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    AssertEquals('format 2', 'CASTLEDOOMDEMO 2', Lines[0]);
    AssertEquals('only the change', 'T 2 = 40200000', Lines[4]);
    AssertEquals('nothing changed', 'T 1', Lines[5]);
    AssertEquals('the last value', 'T 1 = = = = = = = = = = = C1400000', Lines[6]);
    AssertEquals('a level starts whole', 'T 3 3F800000 40200000 40400000 40800000 40A00000 40C00000 40E00000 ' +
      '41000000 41100000 41200000 41300000 C1400000', Lines[9]);
  finally
    FreeAndNil(Lines);
  end;
  Demo := TDemoPlayer.CreateFromText('memory', Text);
  try
    AssertTrue('valid', Demo.Valid);
    I := 0;
    while Demo.Next(E) do
      if E.Kind = deUpdate then
      begin
        Inc(I);
        AssertTrue('filled in', (E.Values[0] = 1) and (E.Values[2] = 3) and (E.Values[10] = 11));
        if I >= 2 then AssertTrue('y kept', E.Values[1] = 2.5);
        if I = 3 then AssertTrue('walk kept', E.Values[11] = 12);
        if I = 4 then AssertTrue('walk changed', E.Values[11] = -12);
      end;
    AssertEquals('updates', 4, I);
  finally
    FreeAndNil(Demo);
  end;
  Demo := TDemoPlayer.CreateFromText('memory', Text);
  try
    Tracks := ReadGhostTracks(Demo);
  finally
    FreeAndNil(Demo);
  end;
  AssertEquals('two levels', 2, Length(Tracks));
  AssertTrue('E1M1', FindGhostTrack(Tracks, 'e1m1', Track));
  AssertEquals('points', 4, Length(Track.Points));
  AssertEquals('from the state''s tic', 10, Track.Points[0].Tic);
  AssertEquals('tics add up', 14, Track.Points[3].Tic);
  AssertEquals('finished', 15, Track.FinishTic);
  AssertTrue('E1M2', FindGhostTrack(Tracks, 'E1M2', Track));
  AssertEquals('not finished', -1, Track.FinishTic);
  AssertTrue('its x', (Track.Points[1].X = 8) and (Track.Points[1].Tic = 3));
  AssertFalse('no E1M3', FindGhostTrack(Tracks, 'E1M3', Track));

  { The race's result: the log and the intermission's line. }
  AssertEquals('behind', 'you finished at tic 161, the ghost at tic 136: 0.71 s behind', GhostResultLog(161, 136));
  AssertEquals('behind line', '0.71 S BEHIND THE GHOST', GhostResultLine(161, 136));
  AssertEquals('ahead line', '1.00 S AHEAD OF THE GHOST', GhostResultLine(100, 135));
  AssertEquals('tied line', 'TIED WITH THE GHOST', GhostResultLine(50, 50));
  AssertEquals('no finish', 'you finished at tic 50, the ghost did not finish', GhostResultLog(50, -1));
  AssertEquals('no finish line', 'THE GHOST DID NOT FINISH', GhostResultLine(50, -1));

  { Format 1 (every value, no "exit"). }
  Demo := TDemoPlayer.CreateFromText('v1', V1Text);
  try
    AssertTrue('format 1', Demo.Valid);
    AssertTrue('an update', Demo.Next(E) and (E.Kind = deUpdate));
    AssertTrue('its values', (E.Values[0] = 1) and (E.Values[11] = 12));
  finally
    FreeAndNil(Demo);
  end;
end;

{ DoomRandomMap: random:/SEED makes eight maps (E1M1..E1M8 over Phase 1,
  MAP01..MAP08 over Phase 2) that load with their own BSP: the subsector
  polygons cover the whole rectangle, every thing and the exit switch can
  be walked to from the player start (floor steps of 24 at most, 56 units
  of headroom, doors opened, stairs climbed, secret closets entered), the
  locked door cuts the exit off while its
  key stays reachable, the same seed gives the same bytes and UMAPINFO
  names the maps. }
procedure TTestMap.TestRandomMaps;

  procedure CheckMaps(const Iwad: String; const IsDoom2: Boolean);
  var
    W: TDoomWad;
    M: TDoomMap;
    I, J, K, Start, Exits, Starts, ExitSector, Locked, DoorLines, SecretSectors, Risers: Integer;
    Area, A: Double;
    All, Unlocked: TBooleanArray;
    Ceil: array of Single;
    IsLocked: array of Boolean;

    { Sectors reachable from Start walking (steps of 24 at most, 56 of
      headroom), through doors as opened (their lowest neighbouring
      ceiling - 4), locked ones only when WithKeys. }
    function Reach(const WithKeys: Boolean): TBooleanArray;
    var
      L, Sec, Other: Integer;
      Changed: Boolean;
      Line: TDoomLinedef;
    begin
      SetLength(Result, Length(M.Sectors));
      for L := 0 to High(Result) do Result[L] := L = Start;
      repeat
        Changed := false;
        for L := 0 to High(M.Linedefs) do
        begin
          Line := M.Linedefs[L];
          if (Line.BackSector < 0) or (Result[Line.FrontSector] = Result[Line.BackSector]) then Continue;
          if Result[Line.FrontSector] then
          begin
            Sec := Line.FrontSector;
            Other := Line.BackSector;
          end else
          begin
            Sec := Line.BackSector;
            Other := Line.FrontSector;
          end;
          if IsLocked[Other] and not WithKeys then Continue;
          if (M.Sectors[Other].FloorHeight - M.Sectors[Sec].FloorHeight <= 24) and
             (Min(Ceil[Sec], Ceil[Other]) - Max(M.Sectors[Sec].FloorHeight, M.Sectors[Other].FloorHeight) >= 56) then
          begin
            Result[Other] := true;
            Changed := true;
          end;
        end;
      until not Changed;
    end;

  begin
    Locked := 0;
    DoorLines := 0;
    SecretSectors := 0;
    Risers := 0;
    W := TDoomWad.Create(WadUrl(Iwad));
    try
      W.AddFile('random:/1234');
      AssertTrue('described', Pos('random maps 1234', W.Description) > 0);
      for I := 1 to RandomMapCount do
      begin
        AssertTrue('map listed', W.MapNames.IndexOf(RandomMapName(I, IsDoom2)) >= 0);
        M := TDoomMap.Create(W, RandomMapName(I, IsDoom2));
        try
          Area := 0;
          for J := 0 to High(M.Subsectors) do
          begin
            A := 0;
            for K := 0 to High(M.Subsectors[J].Poly) do
              A := A + M.Subsectors[J].Poly[K].X * M.Subsectors[J].Poly[(K + 1) mod Length(M.Subsectors[J].Poly)].Y -
                M.Subsectors[J].Poly[(K + 1) mod Length(M.Subsectors[J].Poly)].X * M.Subsectors[J].Poly[K].Y;
            Area := Area + A / 2;
          end;
          AssertEquals('polygons cover the map', (M.MaxX - M.MinX) * (M.MaxY - M.MinY), Area, 1);
          CheckLineGrid(M);
          { Doors: sectors behind door lines, opened like Doom does. }
          SetLength(Ceil, Length(M.Sectors));
          SetLength(IsLocked, Length(M.Sectors));
          for J := 0 to High(M.Sectors) do
          begin
            Ceil[J] := M.Sectors[J].CeilingHeight;
            IsLocked[J] := false;
          end;
          for J := 0 to High(M.Linedefs) do
            if (M.Linedefs[J].Special in [1, 26, 27, 28]) and (M.Linedefs[J].BackSector >= 0) then
            begin
              Inc(DoorLines);
              K := M.Linedefs[J].BackSector;
              Ceil[K] := M.LowestCeilingSurrounding(K) - 4;
              if M.Linedefs[J].Special <> 1 then IsLocked[K] := true;
            end;
          Start := -1;
          Starts := 0;
          for J := 0 to High(M.Things) do
            if M.Things[J].TypeNum = 1 then
            begin
              Start := M.SectorAt(M.Things[J].X, M.Things[J].Y);
              Inc(Starts);
            end;
          AssertEquals('one player start', 1, Starts);
          for J := 0 to High(M.Sectors) do
            if M.Sectors[J].Special = 9 then Inc(SecretSectors);
          for J := 0 to High(M.Sidedefs) do
            if Copy(M.Sidedefs[J].LowerTex, 1, 4) = 'STEP' then Inc(Risers);
          All := Reach(true);
          Unlocked := Reach(false);
          for J := 0 to High(M.Things) do
            AssertTrue(Format('%s: thing %d (type %d) reachable', [M.Name, J, M.Things[J].TypeNum]),
              All[M.SectorAt(M.Things[J].X, M.Things[J].Y)]);
          Exits := 0;
          ExitSector := -1;
          for J := 0 to High(M.Linedefs) do
            if M.Linedefs[J].Special = 11 then
            begin
              Inc(Exits);
              ExitSector := M.Linedefs[J].FrontSector;
            end;
          AssertEquals('one exit switch', 1, Exits);
          AssertTrue('exit reachable', All[ExitSector]);
          for J := 0 to High(IsLocked) do
            if IsLocked[J] then
            begin
              Inc(Locked);
              AssertFalse(M.Name + ': the locked door guards the exit', Unlocked[ExitSector]);
              for K := 0 to High(M.Things) do
                if M.Things[K].TypeNum in [5, 6, 13] then
                  AssertTrue(M.Name + ': the key is before the door', Unlocked[M.SectorAt(M.Things[K].X, M.Things[K].Y)]);
              Break;
            end;
        finally
          FreeAndNil(M);
        end;
      end;
      { Locked doors from map 2 on (when no loop goes around every
        opening on the way), plain doors everywhere. }
      AssertTrue('locked doors on most maps', Locked >= RandomMapCount div 2);
      AssertTrue('doors', DoorLines >= 2 * RandomMapCount);
      { A secret closet on every map, stairs on some. }
      AssertTrue('secrets', SecretSectors >= RandomMapCount);
      AssertTrue('stairs', Risers > 0);
      LoadMapInfo(W);
      AssertTrue('UMAPINFO names the maps', (MapInfoFor(RandomMapName(1, IsDoom2)) <> nil) and
        (MapInfoFor(RandomMapName(1, IsDoom2)).LevelName <> ''));
    finally
      FreeAndNil(W);
    end;
  end;

  function WadBytes(const Seed: String): TBytes;
  var
    W: TDoomWad;
    D: TMemoryStream;
  begin
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile('random:/' + Seed);
      D := W.FileData(1);
      SetLength(Result, D.Size);
      Move(D.Memory^, Result[0], D.Size);
    finally
      FreeAndNil(W);
    end;
  end;

var
  A, B, C: TBytes;
  W: TDoomWad;
begin
  CheckMaps('freedoom1.wad', false);
  CheckMaps('freedoom2.wad', true);
  A := WadBytes('77');
  B := WadBytes('77');
  C := WadBytes('78');
  AssertEquals('same size for the same seed', Length(A), Length(B));
  AssertTrue('same bytes for the same seed', CompareMem(@A[0], @B[0], Length(A)));
  AssertTrue('another seed, other maps', (Length(A) <> Length(C)) or not CompareMem(@A[0], @C[0], Length(A)));
  { The map entries are global: back to plain Freedoom. }
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    LoadMapInfo(W);
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestLineGrid;
var
  W: TDoomWad;
  M: TDoomMap;
  Found: TLineList;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertTrue('grid built', (M.GridWidth > 1) and (M.GridHeight > 1));
      CheckLineGrid(M);
      { The door at (544..560, 680..744): a small box finds a few lines,
        far fewer than the map has. }
      AssertTrue('few lines near the door', M.LinesInBox(530, 690, 570, 730, Found) < 40);
      AssertEquals('nothing far outside', 0, M.LinesInBox(M.MaxX + 5000, 0, M.MaxX + 5100, 100, Found));
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
  W := TDoomWad.Create(WadUrl('freedoom2.wad'));
  try
    M := TDoomMap.Create(W, 'MAP01');
    try
      CheckLineGrid(M);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ A generated node-format PWAD over Freedoom's E1M1: the format is
  detected and the subsector polygons cover the same area (glBSP builds
  its own BSP, so its totals differ a little from the vanilla ones). }
procedure TTestMap.CheckNodeWad(const FileName, ExpectedFormat: String;
  const Subsectors, Area: Integer);
var
  Path: String;
  W: TDoomWad;
  M: TDoomMap;
begin
  Path := 'tools/testdata/nodes/' + FileName;
  if not FileExists(Path) then
    Path := '../tools/testdata/nodes/' + FileName;
  if not FileExists(Path) then
  begin
    Writeln('Node WAD not generated, skipped: ', FileName,
      ' (python3 tools/make_znodes.py tools/testdata/nodes/ ; python3 tools/make_glnodes.py tools/testdata/nodes)');
    Exit;
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    W.AddFile(FilenameToUriSafe(ExpandFileName(Path)));
    M := TDoomMap.Create(W, 'E1M1');
    try
      AssertEquals(FileName + ' format', ExpectedFormat, M.NodesFormat);
      AssertEquals(FileName + ' subsectors', Subsectors, Length(M.Subsectors));
      AssertEquals(FileName + ' area', Area, Round(PolygonArea(M)));
      AssertEquals(FileName + ' start sector', M.SectorAt(-416, 256),
        M.Subsectors[M.SubsectorAt(-416, 256)].Sector);
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMap.TestZDoomNodes;
begin
  CheckNodeWad('e1m1_xnod.wad', 'XNOD', 682, 6712683);
  CheckNodeWad('e1m1_znod.wad', 'ZNOD', 682, 6712683);
  CheckNodeWad('e1m1_xgln.wad', 'XGLN', 682, 6712683);
  CheckNodeWad('e1m1_zgl2.wad', 'ZGL2', 682, 6712683);
  CheckNodeWad('e1m1_xgl3.wad', 'XGL3', 682, 6712683);
  CheckNodeWad('e1m1_zgl3.wad', 'ZGL3', 682, 6712683);
end;

procedure TTestMap.TestGlBspNodes;
begin
  { V1 stores its GL vertices as whole units. }
  CheckNodeWad('e1m1_gl_v1.wad', 'GL_V1', 717, 6691431);
  CheckNodeWad('e1m1_gl_v2.wad', 'GL_V2', 717, 6713389);
  CheckNodeWad('e1m1_gl_v3.wad', 'GL_V3', 717, 6713389);
  CheckNodeWad('e1m1_gl_v5.wad', 'GL_V5', 717, 6713389);
end;

{ TTestMusic }

{ A MUS score: one channel, program 1, a note held 70 ticks (0.5 s at
  140 Hz), released, another 35 ticks, then the end. }
function MakeTestMus(out Size: Integer): TBytes;
const
  Score: array [0..11] of Byte = (
    $40, $00,       { controller 0 (instrument) 1: the next byte }
    $01,
    $90, $BC, $64,  { play note 60 with volume 100 (bit 7: volume follows), last of the tick }
    $46,            { delay 70 ticks }
    $80, $3C,       { release note 60, last }
    $23,            { delay 35 ticks }
    $60, $00);      { end of score (last), delay 0 }
var
  I: Integer;
begin
  Size := 16 + 2 + Length(Score);
  SetLength(Result, Size);
  Result[0] := Ord('M'); Result[1] := Ord('U'); Result[2] := Ord('S'); Result[3] := $1A;
  Result[4] := Length(Score); Result[5] := 0;  { score length }
  Result[6] := 18; Result[7] := 0;             { score start }
  Result[8] := 1; Result[9] := 0;              { primary channels }
  Result[10] := 0; Result[11] := 0;            { secondary channels }
  Result[12] := 1; Result[13] := 0;            { instruments }
  Result[14] := 0; Result[15] := 0;
  Result[16] := 1; Result[17] := 0;            { instrument 1 }
  for I := 0 to High(Score) do
    Result[18 + I] := Score[I];
end;

procedure TTestMusic.TestParseMus;
var
  Data: TBytes;
  Size: Integer;
  Events: TMusicEventList;
begin
  Data := MakeTestMus(Size);
  Events := TMusicEventList.Create;
  try
    AssertTrue('parsed', ParseMus(@Data[0], Size, Events));
    AssertEquals('events', 3, Events.Count);
    AssertTrue('program first', Events[0].Kind = ekProgram);
    AssertEquals('program 1', 1, Events[0].Data1);
    AssertTrue('note on', Events[1].Kind = ekNoteOn);
    AssertEquals('note 60', 60, Events[1].Data1);
    AssertEquals('velocity 100', 100, Events[1].Data2);
    AssertEquals('at 0 s', 0.0, Events[1].Time, 0.001);
    AssertTrue('note off', Events[2].Kind = ekNoteOff);
    AssertEquals('note off at 70 / 140 s', 0.5, Events[2].Time, 0.002);
    Events.Clear;
    AssertFalse('a MUS is not a MIDI', ParseMidi(@Data[0], Size, Events));
  finally
    FreeAndNil(Events);
  end;
end;

{ Freedoom's songs are MIDI: a few thousand events over a few minutes on
  several channels, the tempo map applied (no event at a silly time). }
procedure TTestMusic.TestParseMidi;
var
  W: TDoomWad;
  L, I, NoteOns, Channels: Integer;
  Events: TMusicEventList;
  Seen: set of 0..15;
  LastTime: Double;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  Events := TMusicEventList.Create;
  try
    L := W.FindLump('D_E1M1');
    AssertTrue('music lump', L >= 0);
    AssertTrue('MIDI parsed', ParseMidi(W.LumpPointer(L), W.LumpSize(L), Events));
    AssertTrue('many events', Events.Count > 1000);
    NoteOns := 0;
    Seen := [];
    LastTime := 0;
    for I := 0 to Events.Count - 1 do
    begin
      AssertTrue('times sorted', Events[I].Time >= LastTime);
      LastTime := Events[I].Time;
      if Events[I].Kind = ekNoteOn then
      begin
        Inc(NoteOns);
        Include(Seen, Events[I].Channel);
        AssertTrue('note range', (Events[I].Data1 >= 0) and (Events[I].Data1 <= 127));
      end;
    end;
    AssertTrue('note ons', NoteOns > 500);
    Channels := 0;
    for I := 0 to 15 do
      if I in Seen then Inc(Channels);
    AssertTrue('several channels', Channels >= 3);
    AssertTrue('a few minutes long', (LastTime > 60) and (LastTime < 480));
    Events.Clear;
    AssertFalse('a MIDI is not a MUS', ParseMus(W.LumpPointer(L), W.LumpSize(L), Events));
  finally
    FreeAndNil(Events);
    FreeAndNil(W);
  end;
end;

{ The test MUS rendered: sound while the note is held, the release has
  died away a second after the note off (the song ends 1.5 s after the
  last event, the note off). }
procedure TTestMusic.CheckEnvelope(const Fm: Boolean);
var
  W: TDoomWad;
  Data: TBytes;
  Size, I, N: Integer;
  Wav: TMemoryStream;
  P: PSmallInt;

  function Rms(const FromSec, ToSec: Double): Double;
  var
    A, B, K: Integer;
    S: Double;
  begin
    A := Round(FromSec * 22050);
    B := Min(Round(ToSec * 22050), N) - 1;
    S := 0;
    for K := A to B do
      S := S + Sqr(P[K] / 32768);
    Result := Sqrt(S / Max(1, B - A + 1));
  end;

begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    Data := MakeTestMus(Size);
    ForceFmSynth := Fm;
    Wav := RenderDoomSong(W, @Data[0], Size);
    ForceFmSynth := false;
    AssertNotNull('rendered', Wav);
    try
      P := PSmallInt(PByte(Wav.Memory) + 44);
      N := (Wav.Size - 44) div 2;
      { 1.5 s after the last event, the note off at 0.5 s. }
      AssertTrue('about 2 s long', Abs(N / 22050 - 2.0) < 0.1);
      AssertTrue('sound while held', Rms(0.1, 0.45) > 0.01);
      AssertTrue('quiet a second after the release', Rms(1.5, 1.95) < Rms(0.1, 0.45) / 10);
    finally
      FreeAndNil(Wav);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMusic.TestEnvelopeFm;
begin
  CheckEnvelope(true);
end;

procedure TTestMusic.TestSoundFalloff;
var
  Vol, Sep: Single;
begin
  { Within 160 units: full volume; straight ahead: centred. }
  AssertTrue('close', DoomSoundParams(0, 0, 0, 100, 0, false, Vol, Sep));
  AssertEquals('close volume', 1, Vol, 1e-5);
  AssertEquals('ahead', 0, Sep, 1e-5);
  { Doom's approximate distance: 300 + 400 - 150 = 550. }
  AssertTrue('mid', DoomSoundParams(0, 0, 0, 300, 400, false, Vol, Sep));
  AssertEquals('mid volume', (1200 - 550) / 1040, Vol, 1e-5);
  { Linear to silence at 1200, nothing beyond. }
  AssertTrue('far', DoomSoundParams(0, 0, 0, -1100, 0, false, Vol, Sep));
  AssertEquals('far volume', 100 / 1040, Vol, 1e-5);
  AssertFalse('out of range', DoomSoundParams(0, 0, 0, 0, 1300, false, Vol, Sep));
  AssertEquals('silent', 0, Vol, 1e-5);
  { On the eighth map never below 15 of 127, at any distance. }
  AssertTrue('boss map', DoomSoundParams(0, 0, 0, 0, 5000, true, Vol, Sep));
  AssertEquals('boss map floor', 15 / 127, Vol, 1e-5);
  AssertTrue('boss map mid', DoomSoundParams(0, 0, 0, 680, 0, true, Vol, Sep));
  AssertEquals('boss map mid volume', 15 / 127 + (112 / 127) * 0.5, Vol, 1e-5);
  { Separation: 0.75 of the sine, negative on the left (north of an
    east-facing listener), none behind. }
  DoomSoundParams(0, 0, 0, 0, 500, false, Vol, Sep);
  AssertEquals('left', -0.75, Sep, 1e-5);
  DoomSoundParams(0, 0, 90, 500, 0, false, Vol, Sep);
  AssertEquals('right of a north-facing listener', 0.75, Sep, 1e-5);
  DoomSoundParams(0, 0, 0, -500, 0, false, Vol, Sep);
  AssertEquals('behind', 0, Sep, 1e-5);
  DoomSoundParams(0, 0, 0, 300, -300, false, Vol, Sep);
  AssertEquals('45 degrees right', 0.75 * Sqrt(0.5), Sep, 1e-5);
end;

procedure TTestMusic.TestSoundChannels;
var
  W: TDoomWad;
  Sounds: TDoomSounds;
  I: Integer;
begin
  AssertEquals('pistol', 64, SoundPriority('DSPISTOL'));
  AssertEquals('teleport', 32, SoundPriority('dstelept'));
  AssertEquals('posact', 120, SoundPriority('DSPOSACT'));
  AssertEquals('a lump of no sound', 64, SoundPriority('DSNOSUCH'));
  { Doom 1.2's pitch shifts: the saw 128 + 8 - (R and 15), the pickups
    none, the rest 128 + 16 - (R and 31). }
  AssertEquals('saw, R 0', 136, DoomPitch('DSSAWIDL', 0));
  AssertEquals('saw, R 15', 121, DoomPitch('dssawful', 15));
  AssertEquals('saw, R 16 = R 0', 136, DoomPitch('DSSAWHIT', 16));
  AssertEquals('item pickup', 128, DoomPitch('DSITEMUP', 200));
  AssertEquals('tink', 128, DoomPitch('DSTINK', 7));
  AssertEquals('pistol, R 0', 144, DoomPitch('DSPISTOL', 0));
  AssertEquals('pistol, R 31', 113, DoomPitch('DSPISTOL', 31));
  AssertEquals('pistol, R 255', 113, DoomPitch('DSPISTOL', 255));
  { Stereo modes: the separation as is, in the middle or swapped. }
  AssertTrue('mono by name', StereoModeOf('Mono') = smMono);
  AssertTrue('reversed by name', StereoModeOf('REVERSED', smMono) = smReversed);
  AssertTrue('an unknown name keeps the default', StereoModeOf('surround', smMono) = smMono);
  AssertEquals('stereo keeps it', 0.75, StereoSeparation(0.75, smStereo), 1e-6);
  AssertEquals('mono centres it', 0, StereoSeparation(-0.5, smMono), 1e-6);
  AssertEquals('reversed swaps it', -0.75, StereoSeparation(0.75, smReversed), 1e-6);
  AssertEquals('the names', 'reversed', StereoModeNames[smReversed]);
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  Sounds := TDoomSounds.Create(W);
  try
    AssertEquals('eight channels', 8, Sounds.MaxChannels);
    for I := 1 to 8 do
      Sounds.Play('DSPISTOL');
    AssertEquals('eight sounds', 8, Sounds.ChannelCount);
    { A worse sound finds no channel; a better one takes the first. }
    Sounds.Play('DSPOSACT');
    AssertEquals('still eight', 8, Sounds.ChannelCount);
    Sounds.Play('DSTELEPT');
    AssertEquals('teleport took one', 8, Sounds.ChannelCount);
    { The sounds end after their length (DSPISTOL: under a second). }
    Sounds.Advance(5);
    AssertEquals('all ended', 0, Sounds.ChannelCount);
    { The player's own sounds replace each other; others do not. }
    Sounds.PlayOwn('DSPISTOL');
    Sounds.PlayOwn('DSSHOTGN');
    AssertEquals('one own sound', 1, Sounds.ChannelCount);
    Sounds.Play('DSDOROPN');
    Sounds.Play('DSDOROPN');
    AssertEquals('and two without an origin', 3, Sounds.ChannelCount);
    { Fewer channels (the sound options): the next sound takes one. }
    Sounds.Advance(5);
    Sounds.MaxChannels := 2;
    Sounds.PitchShift := true;
    for I := 1 to 4 do
      Sounds.Play('DSDOROPN');
    AssertEquals('two channels', 2, Sounds.ChannelCount);
    Sounds.Advance(5);
    AssertEquals('pitched sounds end too', 0, Sounds.ChannelCount);
  finally
    FreeAndNil(Sounds);
    FreeAndNil(W);
  end;
end;

procedure TTestMusic.TestEnvelopeOpl3;
begin
  if Opl3Available then
    CheckEnvelope(false)
  else
    Writeln('Nuked OPL3 not available, envelope not tested: ', Opl3Status);
end;

procedure TTestMusic.TestRenderMus;
var
  W: TDoomWad;
  L, Rate, DataSize: Integer;
  Wav: TMemoryStream;
  Header: array [0..43] of Byte;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    L := W.FindLump('D_E1M8');
    AssertTrue('music lump', L >= 0);
    Wav := RenderDoomSong(W, W.LumpPointer(L), W.LumpSize(L));
    AssertNotNull('rendered', Wav);
    try
      Wav.Position := 0;
      Wav.ReadBuffer(Header, SizeOf(Header));
      AssertEquals('RIFF', 'RIFF', Chr(Header[0]) + Chr(Header[1]) + Chr(Header[2]) + Chr(Header[3]));
      AssertEquals('WAVE', 'WAVE', Chr(Header[8]) + Chr(Header[9]) + Chr(Header[10]) + Chr(Header[11]));
      Rate := Header[24] or (Header[25] shl 8) or (Header[26] shl 16) or (Header[27] shl 24);
      AssertEquals('sample rate', 22050, Rate);
      DataSize := Header[40] or (Header[41] shl 8) or (Header[42] shl 16) or (Header[43] shl 24);
      AssertEquals('data size', Wav.Size - 44, DataSize);
      { 16-bit mono: more than 10 s of music. }
      AssertTrue('length', DataSize div 2 > 10 * Rate);
    finally
      FreeAndNil(Wav);
    end;
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestMusic.TestRejectGarbage;
var
  W: TDoomWad;
  Junk: array [0..63] of Byte;
  I: Integer;
  Wav: TMemoryStream;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    for I := 0 to High(Junk) do
      Junk[I] := (I * 37) and $FF;
    Wav := RenderDoomSong(W, @Junk[0], SizeOf(Junk));
    try
      AssertNull('not a song', Wav);
    finally
      FreeAndNil(Wav);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ Both synthesizers render the same song to the same length, and differ
  (the OPL3 library is optional: without it only the FM model is tried). }
procedure TTestMusic.TestOpl3Synth;
var
  W: TDoomWad;
  L, I, Differ: Integer;
  Fm, Opl: TMemoryStream;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    L := W.FindLump('D_E1M8');
    AssertTrue('music lump', L >= 0);
    ForceFmSynth := true;
    Fm := RenderDoomSong(W, W.LumpPointer(L), W.LumpSize(L));
    ForceFmSynth := false;
    Opl := RenderDoomSong(W, W.LumpPointer(L), W.LumpSize(L));
    try
      AssertNotNull('FM rendered', Fm);
      AssertNotNull('OPL rendered', Opl);
      AssertEquals('same length', Fm.Size, Opl.Size);
      if Opl3Available then
      begin
        Differ := 0;
        for I := 44 to Fm.Size - 1 do
          if PByte(Fm.Memory)[I] <> PByte(Opl.Memory)[I] then Inc(Differ);
        AssertTrue('OPL3 output differs from the FM model', Differ > Fm.Size div 2);
        Writeln('Nuked OPL3 tested: ', Opl3Status);
      end else
        Writeln('Nuked OPL3 not tested: ', Opl3Status);
    finally
      FreeAndNil(Fm);
      FreeAndNil(Opl);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ TTestDehacked }

procedure TTestDehacked.TestFreedoomLump;
var
  W: TDoomWad;
  S: TDoomStrings;
  Par: Integer;
begin
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    ApplyDehacked(W);
    { Freedoom's [PARS]: E1M1 is 30 s, E1M2 2:00. }
    AssertTrue('par E1M1', DehackedParTime('E1M1', Par));
    AssertEquals('par E1M1 seconds', 30, Par);
    AssertTrue('par E1M2', DehackedParTime('E1M2', Par));
    AssertEquals('par E1M2 seconds', 120, Par);
    AssertEquals('vanilla health', 100, DehMisc.InitialHealth);
    AssertEquals('vanilla imp', 60, FindThingInfo(3001)^.Health);
    S := TDoomStrings.Create(W);
    try
      AssertTrue('BEX strings', S.Count > 100);
      AssertEquals('level name', 'E1M1: Outer Prison', S.LevelName('E1M1', false));
    finally
      FreeAndNil(S);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ MBF21 (tools/testdata/mbf21.deh, mbf21.wad): the patch's thing fields
  and bits, MBF21 switched on by the patch or a COMPLVL lump, and the
  binary-map bit 0x2000 read as blockplayers only then. }
procedure TTestDehacked.TestMbf21;
var
  W: TDoomWad;
  M: TDoomMap;
  Patch, Dir: String;
  Imp: PThingInfo;
begin
  Patch := 'tools/testdata/mbf21.deh';
  if not FileExists(Patch) then
    Patch := '../tools/testdata/mbf21.deh';
  Dir := ExtractFilePath(Patch);
  ClearDehackedFiles;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    ApplyDehacked(W);
    AssertFalse('MBF21 off', Mbf21Compat);
    AssertEquals('melee range', 64, FindThingInfo(3001)^.MeleeRange);
    AddDehackedFile(Patch);
    ApplyDehacked(W);
    AssertTrue('MBF21 on by the patch', Mbf21Compat);
    Imp := FindThingInfo(3001);
    AssertEquals('infighting group', 1, Imp^.InfightGroup);
    AssertEquals('projectile group', -1, Imp^.ProjectileGroup);
    AssertEquals('splash group', 2, Imp^.SplashGroup);
    AssertEquals('melee range (fixed 128.0)', 128, Imp^.MeleeRange);
    AssertEquals('fast speed', 20, Imp^.FastSpeed);
    AssertEquals('imp bits', Mbf21NoRadiusDamage or Mbf21RangeHalf, Imp^.Mbf21Bits);
    AssertEquals('zombieman bits', Mbf21E1M8Boss, FindThingInfo(3004)^.Mbf21Bits);
    { The code pointers and their frame arguments. }
    AssertTrue('frame 185 pointer', States[185].Action = saMonsterProjectile);
    AssertEquals('frame 185 Args1', 34, StateArg(185, 0, 0));
    AssertEquals('frame 185 Args2 unset: the default', -7, StateArg(185, 1, -7));
    AssertTrue('zombieman attack', FindThingInfo(3004)^.AttackAction = saMonsterProjectile);
    AssertTrue('zombieman fires missiles', FindThingInfo(3004)^.Attack = akMissile);
    AssertEquals('zombieman attack state', 185, FindThingInfo(3004)^.AttackState);
    AssertTrue('imp bullets', FindThingInfo(3001)^.Attack = akHitscan);
    AssertEquals('imp Args3', 3, StateArg(454, 2, 1));
    AssertTrue('demon melee', FindThingInfo(3002)^.AttackAction = saMonsterMeleeAttack);
    { Per-frame pointers, carried into the walked death sequences. }
    AssertTrue('frame 190 pointer', States[190].Action = saSpawnObject);
    AssertEquals('frame 190 Args1', 12, StateArg(190, 0, 0));
    AssertEquals('frame 190 Args3 (fixed 64.0)', 64 * 65536, StateArg(190, 2, 0));
    AssertTrue('imp death radius damage', States[458].Action = saRadiusDamage);
    AssertTrue('zombieman death sequence has the spawn',
      FindThingInfo(3004)^.Seqs[skDeath].Actions[1] = saSpawnObject);
    AssertEquals('its state', 190, FindThingInfo(3004)^.Seqs[skDeath].ActionStates[1]);
    { MBF21's default weapon bits, then the bits patch: a projectile's
      bits (no thing of the map), a thing's, a weapon's. }
    ClearDehackedFiles;
    ApplyDehacked(W);
    AssertEquals('pistol: switched away from', WeaponAutoSwitchFrom, Weapons[1].Mbf21Bits);
    AssertEquals('chainsaw: no thrust, not switched to', WeaponNoThrust or WeaponFleeMelee or WeaponNoAutoSwitchTo,
      Weapons[7].Mbf21Bits);
    AddDehackedFile(Dir + 'mbf21bits.deh');
    ApplyDehacked(W);
    AssertEquals('rocket rips', Mbf21Rip, MobjMbf21Bits[33]);
    AssertEquals('zombieman full volume', Mbf21FullVolumeSounds, FindThingInfo(3004)^.Mbf21Bits);
    AssertEquals('and its row', Mbf21FullVolumeSounds, MobjMbf21Bits[1]);
    AssertEquals('fist no thrust', WeaponNoThrust, Weapons[0].Mbf21Bits);
    { The missile patch: the imp's fireball frames seek; vanilla's
      revenant rocket traces. }
    ClearDehackedFiles;
    AddDehackedFile(Dir + 'mbf21missile.deh');
    ApplyDehacked(W);
    AssertTrue('fireball seeks', States[97].Action = saSeekTracer);
    AssertEquals('seek threshold (fixed 5.0)', 5 * 65536, StateArg(98, 0, 0));
    AssertTrue('the revenant rocket traces', States[316].Action = saTracer);
    AssertEquals('its flight frames', 'AB', WalkStates(316, [318]).Frames);
    { The weapon patch: ammo per shot, weapon bits, weapon pointers. }
    ClearDehackedFiles;
    AddDehackedFile(Dir + 'mbf21weapon.deh');
    ApplyDehacked(W);
    AssertEquals('pistol ammo per shot', 2, Weapons[1].AmmoPerShot);
    AssertEquals('pistol silent', WeaponSilent, Weapons[1].Mbf21Bits);
    AssertEquals('shotgun ammo per shot: vanilla', -1, Weapons[2].AmmoPerShot);
    AssertTrue('refire pointer', States[16].Action = saRefireTo);
    AssertEquals('refire state', 13, StateArg(16, 0, 0));
    AssertTrue('melee pointer', States[6].Action = saWeaponMeleeAttack);
    AssertEquals('melee range (fixed 128.0)', 128 * 65536, StateArg(6, 4, 0));
    AssertTrue('jump pointer', States[25].Action = saWeaponJump);
    AssertEquals('jump chance', 256, StateArg(25, 1, 0));
    AssertEquals('the pistol''s frames carry the states', 16, WalkStates(13, [10, 11, 12]).ActionStates[3]);
    { The jump patch: jumps, flags and tracers on Keen's free states. }
    ClearDehackedFiles;
    AddDehackedFile(Dir + 'mbf21jump.deh');
    ApplyDehacked(W);
    AssertTrue('jump pointer', States[209].Action = saJumpIfTargetCloser);
    AssertEquals('jump target', 763, StateArg(209, 0, 0));
    AssertEquals('jump distance (fixed 256.0)', 256 * 65536, StateArg(209, 1, 0));
    AssertTrue('frame 763 add flags', States[763].Action = saAddFlags);
    AssertEquals('frame 763 sprite SPOS', SpriteIndexOf('SPOS'), States[763].Sprite);
    AssertTrue('frame 768 clear tracer', States[768].Action = saClearTracer);
    AssertEquals('demon health', 90, FindThingInfo(3002)^.Health);
    AssertTrue('imp heal chase in its walk', FindThingInfo(3001)^.Seqs[skMove].Actions[0] = saHealChase);
    AssertEquals('heal state', 771, StateArg(444, 0, 0));
    { Which chain holds a state: 763 jumps out of the walk and back into
      it at 210; the walk from 209 reaches 216 but not the attack. }
    AssertTrue('walk reaches its last frame', ChainReaches(209, 216, [207, 209, 217, 220, 222, 227]));
    AssertFalse('walk does not reach the attack', ChainReaches(209, 217, [207, 209, 217, 220, 222, 227]));
    AssertFalse('the jump target is in no chain', ChainReaches(209, 763, [207, 209, 217, 220, 222, 227]));
    AssertTrue('763 goes on to 210', ChainReaches(763, 210, [207, 209]));
    AssertEquals('the walk from the jump target', 'ABABBCCDD',
      WalkStates(763, [207, 209, 217, 220, 222, 227]).Frames);
    ClearDehackedFiles;
    ApplyDehacked(W);
    AssertFalse('MBF21 off again', Mbf21Compat);
    AssertEquals('reset', 0, FindThingInfo(3001)^.InfightGroup);
    if FileExists(Dir + 'mbf21.wad') then
    begin
      M := TDoomMap.Create(W, 'E1M1');
      try
        AssertEquals('vanilla: no blockplayers', 0, M.Linedefs[834].Flags and ML_BLOCKPLAYERS);
      finally
        FreeAndNil(M);
      end;
      W.AddFile(FilenameToUriSafe(ExpandFileName(Dir + 'mbf21.wad')));
      ApplyDehacked(W);
      AssertTrue('MBF21 on by COMPLVL', Mbf21Compat);
      M := TDoomMap.Create(W, 'E1M1');
      try
        AssertEquals('blockplayers', ML_BLOCKPLAYERS, M.Linedefs[834].Flags and ML_BLOCKPLAYERS);
        AssertEquals('others', 0, M.Linedefs[829].Flags and ML_BLOCKPLAYERS);
      finally
        FreeAndNil(M);
      end;
    end;
  finally
    FreeAndNil(W);
    Mbf21Compat := false;
  end;
end;

{ MBF's TRANSLUCENT bit (31) in "Bits", by name and as an unsigned
  number (tools/testdata/translucent.deh). }
procedure TTestDehacked.TestTranslucentBits;
var
  W: TDoomWad;
  Patch: String;
begin
  Patch := 'tools/testdata/translucent.deh';
  if not FileExists(Patch) then
    Patch := '../tools/testdata/translucent.deh';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    AddDehackedFile(Patch);
    ApplyDehacked(W);
    AssertTrue('imp translucent (by name)', FindThingInfo(3001)^.Translucent);
    AssertTrue('imp still solid', FindThingInfo(3001)^.Solid);
    AssertTrue('zombieman translucent (by number)', FindThingInfo(3004)^.Translucent);
    AssertTrue('zombieman still solid', FindThingInfo(3004)^.Solid);
    AssertFalse('sergeant untouched', FindThingInfo(9)^.Translucent);
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestDehacked.TestWeaponChains;
var
  W: TDoomWad;
  Patch: String;
  D: TWeaponDef;
  Seq: TFrameSeq;
begin
  Patch := 'tools/testdata/weaponswitch.deh';
  if not FileExists(Patch) then
    Patch := '../tools/testdata/weaponswitch.deh';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    { Vanilla: one-tic A_Lower / A_Raise frames that loop. }
    ClearDehackedFiles;
    ApplyDehacked(W);
    D := Weapons[1];
    Seq := WalkStates(D.Down, [D.Ready, D.Up, D.Attack]);
    AssertEquals('vanilla deselect: one frame', 1, Length(Seq.Tics));
    AssertTrue('A_Lower', Seq.Actions[0] = saLower);
    AssertTrue('loops', Seq.Loop);
    Seq := WalkStates(Weapons[7].Ready, [Weapons[7].Up, Weapons[7].Down, Weapons[7].Attack]);
    AssertEquals('the chainsaw''s ready frames', 'CD', Seq.Frames);
    AssertEquals('4 tics each', 4, Seq.Tics[1]);
    { The patch: a slow select frame, a two-frame deselect loop. }
    AddDehackedFile(Patch);
    ApplyDehacked(W);
    D := Weapons[1];
    Seq := WalkStates(D.Up, [D.Ready, D.Down, D.Attack]);
    AssertEquals('select: 2 tics', 2, Seq.Tics[0]);
    AssertEquals('select: PISG B', 'B', Seq.Frames);
    AssertTrue('A_Raise', Seq.Actions[0] = saRaise);
    Seq := WalkStates(D.Down, [D.Ready, D.Up, D.Attack]);
    AssertEquals('deselect: two frames', 2, Length(Seq.Tics));
    AssertEquals('the shotgun''s sprite', 'SHTG', Seq.Sprites[0]);
    AssertEquals('second frame', 'SHTG', Seq.Sprites[1]);
    AssertTrue('only the first lowers', (Seq.Actions[0] = saLower) and (Seq.Actions[1] = saNone));
    AssertTrue('a loop', Seq.Loop);
    { The chainsaw's idle: A_WeaponReady in S_SAW (67) and SAWB (68). }
    Seq := WalkStates(Weapons[7].Ready, [Weapons[7].Up, Weapons[7].Down, Weapons[7].Attack]);
    AssertTrue('A_WeaponReady in SAW', Seq.Actions[0] = saWeaponReady);
    AssertEquals('S_SAW', 67, Seq.ActionStates[0]);
    AssertEquals('S_SAWB', 68, Seq.ActionStates[1]);
    { weaponready.deh: the pistol's ready loop gets a second frame with
      A_WeaponSound (DSSWTCHN), the shotgun's ready frame A_ReFire. }
    ClearDehackedFiles;
    AddDehackedFile(StringReplace(Patch, 'weaponswitch', 'weaponready', []));
    ApplyDehacked(W);
    D := Weapons[1];
    Seq := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
    AssertEquals('ready: two frames', 'AB', Seq.Frames);
    AssertEquals('6 tics', 6, Seq.Tics[1]);
    AssertTrue('A_WeaponSound', Seq.Actions[1] = saWeaponSound);
    AssertEquals('on frame 763', 763, Seq.ActionStates[1]);
    AssertEquals('DSSWTCHN', 'DSSWTCHN', SoundName(StateArg(763, 0, 0)));
    AssertTrue('a ready loop', Seq.Loop);
    D := Weapons[2];
    Seq := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
    AssertTrue('the shotgun''s A_ReFire', Seq.Actions[0] = saReFire);
    AssertEquals('a loop reaches no stop state', 0, Seq.EndState);
    { readyjump.deh: the pistol's ready loop jumps to a two-frame fidget
      chain that ends at the ready state, lit by A_Light1 / A_Light0; the
      shotgun's ready frame A_Light2, the chaingun's A_CheckAmmo to its
      attack state. }
    ClearDehackedFiles;
    AddDehackedFile(StringReplace(Patch, 'weaponswitch', 'readyjump', []));
    ApplyDehacked(W);
    D := Weapons[1];
    Seq := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
    AssertEquals('pistol ready: A then the jump frame', 'AA', Seq.Frames);
    AssertTrue('A_WeaponJump', Seq.Actions[1] = saWeaponJump);
    AssertEquals('to state 765', 765, StateArg(764, 0, 0));
    AssertEquals('always', 256, StateArg(764, 1, 0));
    Seq := WalkStates(765, [D.Ready, D.Up, D.Down, D.Attack]);
    AssertEquals('the fidget: PISG B, C', 'BC', Seq.Frames);
    AssertTrue('lit, then dark', (Seq.Actions[0] = saLight1) and (Seq.Actions[1] = saLight0));
    AssertFalse('not a loop', Seq.Loop);
    AssertEquals('back at the ready state', 10, Seq.EndState);
    D := Weapons[2];
    Seq := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
    AssertTrue('the shotgun glows', Seq.Actions[0] = saLight2);
    D := Weapons[3];
    Seq := WalkStates(D.Ready, [D.Up, D.Down, D.Attack]);
    AssertTrue('the chaingun checks its ammo', Seq.Actions[0] = saCheckAmmo);
    AssertEquals('jumping to its attack', D.Attack, StateArg(49, 0, 0));
    ClearDehackedFiles;
    ApplyDehacked(W);
  finally
    FreeAndNil(W);
  end;
end;

procedure TTestDehacked.TestBexRenames;
var
  W: TDoomWad;
  Patch, Extra: String;
  L: TStringList;
begin
  Patch := 'tools/testdata/bex-rename.deh';
  if not FileExists(Patch) then
    Patch := '../tools/testdata/bex-rename.deh';
  { Numbers, full lump names and names that are too long or unknown. }
  Extra := GetTempDir + 'castle_doom_bex_extra.deh';
  L := TStringList.Create;
  try
    L.Add('[SPRITES]');
    L.Add('12 = PLSX');
    L.Add('SHTG = TOOLONG');
    L.Add('ZZZZ = ABCD');
    L.Add('[SOUNDS]');
    L.Add('DSDOROPN = DSNEWDR');
    L.Add('POPAIN = BIGPN  # a comment');
    L.SaveToFile(Extra);
  finally
    FreeAndNil(L);
  end;
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    ClearDehackedFiles;
    AddDehackedFile(Patch);
    AddDehackedFile(Extra);
    ApplyDehacked(W);
    AssertEquals('imp drawn as zombieman', 'POSS', RenamedSprite('TROO'));
    AssertEquals('case-insensitive', 'POSS', RenamedSprite('troo'));
    AssertEquals('zombieman not renamed in turn', 'POSS', RenamedSprite('POSS'));
    AssertEquals('by number (12 = PLSG)', 'PLSX', RenamedSprite('PLSG'));
    AssertEquals('a name too long is refused', 'SHTG', RenamedSprite('SHTG'));
    AssertEquals('sprite renames', 2, SpriteRenameCount);
    AssertEquals('pistol sounds like the shotgun', 'DSSHOTGN', RenamedSound('DSPISTOL'));
    AssertEquals('shotgun (by number) like the pistol', 'DSPISTOL', RenamedSound('DSSHOTGN'));
    AssertEquals('full lump names', 'DSNEWDR', RenamedSound('DSDOROPN'));
    AssertEquals('comment stripped', 'DSBIGPN', RenamedSound('DSPOPAIN'));
    AssertEquals('others untouched', 'DSDORCLS', RenamedSound('DSDORCLS'));
    AssertEquals('sound renames', 4, SoundRenameCount);
    { Without the patches every name is its own again. }
    ClearDehackedFiles;
    ApplyDehacked(W);
    AssertEquals('reset sprites', 'TROO', RenamedSprite('TROO'));
    AssertEquals('reset sounds', 'DSPISTOL', RenamedSound('DSPISTOL'));
    AssertEquals('no renames', 0, SpriteRenameCount + SoundRenameCount);
  finally
    FreeAndNil(W);
    DeleteFile(Extra);
  end;
end;

procedure TTestDehacked.TestPatchFile;
var
  W: TDoomWad;
  S: TDoomStrings;
  Par: Integer;
  Patch: String;
begin
  Patch := 'tools/testdata/test.deh';
  if not FileExists(Patch) then
    Patch := '../tools/testdata/test.deh';
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  try
    { The patch comes after the WAD's DEHACKED lump and wins. }
    AddDehackedFile(Patch);
    ApplyDehacked(W);
    AssertEquals('Misc initial health', 50, DehMisc.InitialHealth);
    AssertEquals('Misc initial bullets', 20, DehMisc.InitialBullets);
    AssertEquals('Ammo 0 max', 100, DehMaxAmmo[0]);
    AssertEquals('Ammo 0 clip', 7, DehClipAmmo[0]);
    AssertEquals('Thing 12 (imp) hit points', 1, FindThingInfo(3001)^.Health);
    AssertEquals('Thing 12 width (fixed 20.0)', 20, FindThingInfo(3001)^.Radius);
    AssertEquals('zombieman untouched', 20, FindThingInfo(3004)^.Health);
    { "Frame 452 Duration = 1": the imp's first attack frame. }
    AssertEquals('S_TROO_ATK1 tics', 1, States[452].Tics);
    AssertEquals('imp attack frames', 'EFG', FindThingInfo(3001)^.Seqs[skAttack].Frames);
    AssertEquals('imp attack first tics', 1, FindThingInfo(3001)^.Seqs[skAttack].Tics[0]);
    AssertEquals('imp attack second tics', 8, FindThingInfo(3001)^.Seqs[skAttack].Tics[1]);
    { "Pointer 1 (Frame 454) Codep Frame = 487": the imp bites like a demon. }
    AssertTrue('imp attack code pointer', FindThingInfo(3001)^.AttackAction = saSargAttack);
    AssertTrue('imp attack kind', FindThingInfo(3001)^.Attack = akMelee);
    AssertEquals('imp bite dice', 4, FindThingInfo(3001)^.DamageDice);
    { "[CODEPTR] FRAME 185 = A_SPosAttack": the zombieman fires three pellets. }
    AssertTrue('zombie code pointer', FindThingInfo(3004)^.AttackAction = saSPosAttack);
    AssertEquals('zombie pellets', 3, FindThingInfo(3004)^.Shots);
    AssertEquals('zombie attack sound', 'DSSHOTGN', FindThingInfo(3004)^.AttackSound);
    AssertTrue('pistol shot code pointer', States[14].Action = saFireShotgun);
    AssertEquals('imp fireball speed (fixed 20.0)', 20, Mobjs[31].Speed);
    AssertEquals('imp fireball damage', 1, Mobjs[31].Damage);
    AssertEquals('pistol attack state', StateByName('PISTOL1'), Weapons[1].Attack);
    AssertTrue('patch par', DehackedParTime('E1M1', Par));
    AssertEquals('patch par seconds', 999, Par);
    S := TDoomStrings.Create(W);
    try
      { A BEX value continued with a backslash. }
      AssertEquals('GOTCLIP', 'Picked up a DEH clip.Really.', S.Get('GOTCLIP'));
    finally
      FreeAndNil(S);
    end;
  finally
    FreeAndNil(W);
  end;
end;

{ TTestStates }

procedure TTestStates.TestVanillaTable;
var
  A: TStateAction;
begin
  ResetStates;
  { Vanilla's rows, then MBF's (TNT1, the dog; tools/make_states.py). }
  AssertEquals('states', 999, Length(States));
  AssertEquals('sprites', 140, Length(Sprites));
  AssertEquals('things', 140, Length(Mobjs));
  AssertEquals('sounds', 114, Length(Sounds));
  AssertEquals('S_NULL sprite', 'TROO', Sprites[States[0].Sprite]);
  AssertEquals('S_TROO_ATK3 tics', 6, States[454].Tics);
  AssertTrue('S_TROO_ATK3 action', States[454].Action = saTroopAttack);
  AssertEquals('S_TROO_ATK3 next is S_TROO_RUN1', 444, States[454].Next);
  AssertTrue('S_SKULL_ATK2 is full bright', (States[590].Frame and $8000) <> 0);
  AssertEquals('MT_TROOP doomednum', 3001, Mobjs[11].DoomedNum);
  AssertEquals('MT_TROOP see sound', 'DSBGSIT1', SoundName(Mobjs[11].SeeSound));
  AssertEquals('imp mobj row', 11, MobjIndexOf(3001));
  AssertEquals('no row for 12345', -1, MobjIndexOf(12345));
  { MBF's helper dog: Mobjs[139] (DeHackEd's Thing 141), doomednum 888. }
  AssertEquals('dog mobj row', 139, MobjIndexOf(888));
  AssertEquals('S_DOGS_STND', 972, StateByName('DOGS_STND'));
  AssertEquals('dog spawn state', 972, Mobjs[139].Spawn);
  AssertEquals('dog see sound', 'DSDGSIT', SoundName(Mobjs[139].SeeSound));
  AssertEquals('dog sprite', 'DOGS', Sprites[States[972].Sprite]);
  AssertEquals('MT_PUSH doomednum', 5001, Mobjs[137].DoomedNum);
  AssertTrue('A_PosAttack by name', ActionByName('A_PosAttack', A) and (A = saPosAttack));
  AssertTrue('posattack without prefix', ActionByName('posattack', A) and (A = saPosAttack));
  AssertFalse('unknown action', ActionByName('A_Nothing', A));
end;

procedure TTestStates.TestDerivedSequences;
var
  Imp, Zombie, Sergeant, Spectre, Caco, Keen, Bonus: PThingInfo;
begin
  ResetStates;
  ResetThingInfos;
  Imp := FindThingInfo(3001);
  AssertEquals('imp sprite', 'TROO', Imp^.Sprite);
  AssertEquals('imp idle', 'AB', Imp^.Seqs[skIdle].Frames);
  AssertEquals('imp idle tics', 10, Imp^.Seqs[skIdle].Tics[0]);
  AssertTrue('imp idle loops', Imp^.Seqs[skIdle].Loop);
  { Each walking frame twice, 3 tics each (S_TROO_RUN1..8). }
  AssertEquals('imp walk', 'AABBCCDD', Imp^.Seqs[skMove].Frames);
  AssertEquals('imp walk tics', 3, Imp^.Seqs[skMove].Tics[0]);
  AssertEquals('imp walk legacy string', 'AABBCCDD', Imp^.MoveFrames);
  AssertEquals('imp attack', 'EFG', Imp^.Seqs[skAttack].Frames);
  AssertEquals('imp attack tics 1', 8, Imp^.Seqs[skAttack].Tics[0]);
  AssertEquals('imp attack tics 3', 6, Imp^.Seqs[skAttack].Tics[2]);
  AssertTrue('imp attack action on G', Imp^.Seqs[skAttack].Actions[2] = saTroopAttack);
  AssertEquals('imp pain', 'HH', Imp^.Seqs[skPain].Frames);
  AssertEquals('imp death', 'IJKLM', Imp^.Seqs[skDeath].Frames);
  AssertTrue('imp corpse stays', Imp^.Seqs[skDeath].Forever);
  AssertEquals('imp gibs', 'NOPQRSTU', Imp^.Seqs[skXDeath].Frames);
  AssertEquals('imp raise', 'MLKJI', Imp^.Seqs[skRaise].Frames);
  AssertEquals('imp legacy strings', 'IJKLM', Imp^.DeathFrames);
  AssertTrue('imp attack kind', Imp^.Attack = akMissile);
  AssertTrue('imp code pointer', Imp^.AttackAction = saTroopAttack);
  Zombie := FindThingInfo(3004);
  AssertTrue('zombie hitscan', (Zombie^.Attack = akHitscan) and (Zombie^.AttackAction = saPosAttack));
  AssertEquals('zombie one pellet', 1, Zombie^.Shots);
  AssertEquals('zombie pistol', 'DSPISTOL', Zombie^.AttackSound);
  { Vanilla lights only the sergeant's flash (Freedoom's DEHACKED lump
    adds the zombieman's). }
  AssertFalse('zombie flash is not bright in vanilla', Zombie^.Seqs[skAttack].Bright[1]);
  Sergeant := FindThingInfo(9);
  AssertEquals('sergeant three pellets', 3, Sergeant^.Shots);
  AssertTrue('sergeant muzzle flash is bright', Sergeant^.Seqs[skAttack].Bright[1]);
  AssertFalse('sergeant aim frame is not', Sergeant^.Seqs[skAttack].Bright[0]);
  Spectre := FindThingInfo(58);
  AssertTrue('spectre shadow', Spectre^.Shadow);
  AssertFalse('demon no shadow', FindThingInfo(3002)^.Shadow);
  AssertTrue('demon bites', FindThingInfo(3002)^.Attack = akMelee);
  Caco := FindThingInfo(3005);
  AssertTrue('cacodemon floats', Caco^.Floats);
  AssertEquals('cacodemon pain', 'EEF', Caco^.Seqs[skPain].Frames);
  Keen := FindThingInfo(72);
  AssertTrue('Keen hangs', Keen^.Hanging);
  AssertTrue('Keen has no attack', Keen^.Attack = akNone);
  AssertEquals('Keen death', 'ABCDEFGHIJKL', Keen^.Seqs[skDeath].Frames);
  Bonus := FindThingInfo(2014);
  AssertEquals('health bonus frames', 'ABCDCB', Bonus^.Seqs[skIdle].Frames);
  AssertEquals('health bonus tics', 6, Bonus^.IdleTics);
  AssertEquals('barrel', 'AB', FindThingInfo(2035)^.IdleFrames);
  AssertTrue('barrel solid', FindThingInfo(2035)^.Solid);
  AssertFalse('candle not solid', FindThingInfo(34)^.Solid);
  AssertEquals('dead player frame', 'W', FindThingInfo(10)^.IdleFrames);
  AssertEquals('brain pain tics', 36, FindThingInfo(88)^.Seqs[skPain].Tics[0]);
  AssertEquals('brain pain sound stays with DoomWorld', '', FindThingInfo(88)^.PainSound);
end;

{ GameSettings' best times: one per WADs, map and skill, replaced. }
procedure TTestGamepad.TestBestTimes;
var
  K1, K2: String;
begin
  SetLength(Settings.BestTimeKeys, 0);
  SetLength(Settings.BestTimes, 0);
  K1 := BestTimeKey('freedoom1.wad', 'e1m1', 2);
  K2 := BestTimeKey('freedoom1.wad + random maps 42', 'E1M1', 2);
  AssertEquals('key', 'freedoom1.wad E1M1 skill 3', K1);
  AssertEquals('none yet', -1, BestTime(K1));
  SetBestTime(K1, 95);
  SetBestTime(K2, 40);
  SetBestTime(K1, 61);
  AssertEquals('replaced', 61, BestTime(K1));
  AssertEquals('other WADs', 40, BestTime(K2));
  AssertEquals('two entries', 2, Length(Settings.BestTimeKeys));
  AssertEquals('the statistics key', 'L', KeyToStr(DefaultKeys[gaStats, 0]));
end;

{ Gamma correction: the exponent per level, sent to the effects made
  before and after a change, and the F11 default. }
procedure TTestGamepad.TestGamma;
var
  L: TDoomLighting;
  E1, E2: TEffectNode;
begin
  L := TDoomLighting.Create;
  try
    AssertEquals('off', 1.0, L.GammaExponent, 1e-6);
    E1 := L.GeometryEffect;
    AssertEquals('field off', 1.0, (E1.Field('doom_gamma') as TSFFloat).Value, 1e-6);
    L.Gamma := 2;
    AssertEquals('level 2', 0.625, L.GammaExponent, 1e-6);
    AssertEquals('sent', 0.625, (E1.Field('doom_gamma') as TSFFloat).Value, 1e-6);
    E2 := L.GeometryEffect;
    AssertEquals('new effect', 0.625, (E2.Field('doom_gamma') as TSFFloat).Value, 1e-6);
    L.Gamma := MaxGamma;
    AssertEquals('level 4', 1 / 2.2, L.GammaExponent, 1e-6);
    FreeAndNil(E1);
    FreeAndNil(E2);
  finally
    FreeAndNil(L);
  end;
  AssertEquals('the gamma key', 'F11', KeyToStr(DefaultKeys[gaGamma, 0]));
end;

{ The screen wipe setting: names, the default and DoomWipe's kinds. }
procedure TTestGamepad.TestWipeStyles;
begin
  AssertTrue('melt', WipeStyleOf('melt') = wsMelt);
  AssertTrue('any case', WipeStyleOf('CrossFade') = wsCrossfade);
  AssertTrue('burn', WipeStyleOf('burn') = wsBurn);
  AssertTrue('none', WipeStyleOf('none') = wsNone);
  AssertTrue('unknown keeps the default', WipeStyleOf('dissolve', wsBurn) = wsBurn);
  AssertTrue('unknown is the melt', WipeStyleOf('') = wsMelt);
  AssertEquals('saved name', 'crossfade', WipeStyleNames[wsCrossfade]);
  { The play view turns a style into a DoomWipe kind by its number. }
  AssertEquals('melt kind', Ord(wkMelt), Ord(wsMelt));
  AssertEquals('crossfade kind', Ord(wkCrossfade), Ord(wsCrossfade));
  AssertEquals('burn kind', Ord(wkBurn), Ord(wsBurn));
  AssertTrue('MAPINFO name', WipeKindOf(WipeStyleNames[wsBurn]) = wkBurn);
  { The finale's own melts are not a WipeType name. }
  AssertTrue('default request', WipeKindOf(DefaultWipeRequest) = wkMelt);
  AssertTrue('default request is no style', WipeStyleOf(DefaultWipeRequest, wsNone) = wsNone);
end;

{ Closed captions: lump and monster captions, directions and the list. }
procedure TTestGamepad.TestCaptions;
var
  L: TCaptionList;
  Key, Name: String;
begin
  AssertEquals('door', 'Door opens', CaptionForLump('dsdoropn', false));
  AssertEquals('door without a position', '', CaptionForLump('DSDOROPN', true));
  AssertEquals('boss everywhere', 'Icon of Sin roars', CaptionForLump('DSBOSSIT', true));
  AssertEquals('player pain', '', CaptionForLump('DSPLPAIN', true));
  AssertTrue('imp', MonsterNameKey(3001, Key, Name));
  AssertEquals('imp key', 'CC_IMP', Key);
  AssertFalse('no monster', MonsterNameKey(2001, Key, Name));
  AssertTrue('pain slot', CaptionSlot('DSPOPAIN', 'DSPOSIT1', 'DSPISTOL', 'DSPOPAIN', 'DSPODTH1') = csPain);
  AssertTrue('other slot', CaptionSlot('DSPOSACT', 'DSPOSIT1', 'DSPISTOL', 'DSPOPAIN', 'DSPODTH1') = csOther);
  AssertEquals('death', 'Serpentipede dies', MonsterCaption('serpentipede', csDeath));
  AssertEquals('vanilla name', 'Imp sees you', MonsterCaption('IMP', csSee));
  AssertEquals('no caption', '', MonsterCaption('Imp', csOther));
  { The player at the origin facing north (90). }
  AssertEquals('ahead', 'ahead', CaptionDirection(0, 0, 90, 10, 500));
  AssertEquals('left', 'left', CaptionDirection(0, 0, 90, -500, 0));
  AssertEquals('right', 'right', CaptionDirection(0, 0, 90, 500, 30));
  AssertEquals('behind', 'behind', CaptionDirection(0, 0, 90, 0, -500));
  AssertEquals('wrapped angle', 'left', CaptionDirection(0, 0, 350, 0, 500));
  AssertEquals('nearby', '', CaptionDirection(0, 0, 90, 20, 20));
  L := TCaptionList.Create;
  try
    L.Add('Door opens', 'ahead', 10);
    L.Add('Imp sees you', 'left', 12);
    L.Add('Door opens', 'right', 20);
    AssertEquals('moved down', 'Imp sees you, left'#10'Door opens, right', L.Text(20));
    L.Add('A', '', 21);
    L.Add('B', '', 22);
    AssertEquals('three kept', 'Door opens, right'#10'A'#10'B', L.Text(22));
    AssertEquals('expired', 'A'#10'B', L.Text(20 + CaptionTics));
    AssertEquals('all expired', '', L.Text(22 + CaptionTics));
  finally
    FreeAndNil(L);
  end;
end;

{ Dynamic lights: the sprite table and the slots sent to the effects. }
procedure TTestGamepad.TestDynamicLights;
var
  L: TDoomLighting;
  E: TEffectNode;
  Radius, Height: Single;
  Color: TVector3;
  Lights: array [0..9] of TDynamicLight;
  I: Integer;
  View: TMatrix4;
begin
  AssertTrue('rocket', SpriteDynamicLight('MISL', Radius, Color));
  AssertEquals('rocket radius', 256, Radius, 0.01);
  AssertTrue('plasma', SpriteDynamicLight('PLSS', Radius, Color));
  AssertTrue('plasma is blue', Color.Z > Color.X);
  AssertFalse('a puff has none', SpriteDynamicLight('PUFF', Radius, Color));
  AssertTrue('floor lamp', LampDynamicLight('COLU', Radius, Height, Color));
  AssertTrue('lamp height', Height > 0);
  AssertTrue('red torch is red', LampDynamicLight('TRED', Radius, Height, Color) and (Color.X > Color.Z));
  AssertFalse('a tree is no lamp', LampDynamicLight('TRE2', Radius, Height, Color));
  L := TDoomLighting.Create;
  try
    E := L.GeometryEffect;
    AssertEquals('none at first', 0, (E.Field('doom_dlight_count') as TSFFloat).Value, 1e-6);
    AssertEquals('eight slots', MaxDynamicLights, (E.Field('doom_dlights') as TMFVec4f).Items.Count);
    for I := 0 to High(Lights) do
    begin
      Lights[I].Position := Vector3(I, 0, -100 * I);
      Lights[I].Radius := 100 + I;
      Lights[I].Color := Vector3(1, 0.5, 0);
    end;
    View := TranslationMatrix(Vector3(0, 0, -5));
    { Ten given, eight kept. }
    L.SetDynamicLights(Lights, View);
    AssertEquals('eight lights', MaxDynamicLights, L.DynamicLightCount);
    AssertEquals('count sent', MaxDynamicLights, (E.Field('doom_dlight_count') as TSFFloat).Value, 1e-6);
    AssertEquals('slot 2 position', -200, (E.Field('doom_dlights') as TMFVec4f).Items[2].Z, 1e-6);
    AssertEquals('slot 7 radius', 107, (E.Field('doom_dlights') as TMFVec4f).Items[7].W, 1e-6);
    AssertEquals('slot 1 colour', 0.5, (E.Field('doom_dlight_colors') as TMFVec3f).Items[1].Y, 1e-6);
    AssertEquals('view sent', -5, (E.Field('doom_view') as TSFMatrix4f).Value.Data[3, 2], 1e-6);
    L.SetDynamicLights(Slice(Lights, 1), View);
    AssertEquals('one left', 1, L.DynamicLightCount);
    AssertEquals('slot 1 off', 0, (E.Field('doom_dlights') as TMFVec4f).Items[1].W, 1e-6);
    FreeAndNil(E);
    { A new effect starts with the lights on now. }
    E := L.GeometryEffect;
    AssertEquals('new effect', 100, (E.Field('doom_dlights') as TMFVec4f).Items[0].W, 1e-6);
    AssertEquals('new effect count', 1, (E.Field('doom_dlight_count') as TSFFloat).Value, 1e-6);
    FreeAndNil(E);
  finally
    FreeAndNil(L);
  end;
end;

procedure TTestGamepad.MenuAction(const Action: TDoomMenuAction);
begin
  if Action = maCustom then
    FMenuRequests := FMenuRequests + Format('%s %d;', [FMenu.CustomItem, FMenu.CustomDelta]);
end;

{ The custom game page without a WAD: its rows ask the view (OnAction),
  the skill and the random seed are its own. }
procedure TTestGamepad.TestCustomGamePage;

  procedure Key(const K: TKey; const S: String = '');
  begin
    FMenu.HandleKey(InputKey(TVector2.Zero, K, S, []));
  end;

begin
  FMenu := TDoomMenuScreen.Create(nil);
  try
    FMenu.OnAction := {$ifdef FPC}@{$endif} MenuAction;
    FMenuRequests := '';
    FMenu.SetMenuActive(true);
    FMenu.OpenPage(mpCustom);
    Key(keyArrowRight);                       { GAME: the next IWAD }
    Key(keyArrowDown);
    Key(keyArrowLeft);                        { PWADS: clear }
    Key(keyEnter);                            { PWADS: add one }
    Key(keyArrowDown);
    Key(keyArrowLeft);                        { RECENT: the one before }
    Key(keyArrowDown);
    Key(keyArrowLeft);                        { MAP: the previous one }
    Key(keyArrowDown);
    Key(keyArrowLeft);                        { SKILL 3 -> 2 }
    AssertEquals('skill', 1, FMenu.Skill);
    Key(keyArrowDown);
    Key(keyEnter);                            { RANDOM SEED: type }
    Key(keyNone, '4');
    Key(keyNone, 'x');                        { not a digit }
    Key(keyNone, '2');
    Key(keyEnter);
    AssertEquals('seed', '42', FMenu.CustomSeed);
    Key(keyArrowLeft);
    AssertEquals('seed cleared', '', FMenu.CustomSeed);
    Key(keyArrowDown);                        { over the blank row to START }
    Key(keyEnter);
    Key(keyArrowDown);                        { EDIT MAP: the map editor }
    Key(keyEnter);
    AssertEquals('requests', 'GAME 1;CLEAR 0;PWADS 0;RECENT -1;MAP -1;START 0;EDIT 0;', FMenuRequests);
    { The PWADs page: order, remove, add, back. }
    FMenuRequests := '';
    FMenu.CustomPwadNames.Add('a.wad');
    FMenu.CustomPwadNames.Add('b.wad');
    FMenu.OpenPage(mpPwads);
    Key(keyArrowDown);
    Key(keyArrowLeft);                        { b.wad earlier }
    AssertEquals('index', 1, FMenu.CustomIndex);
    Key(keyArrowUp);
    Key(keyEnter);                            { a.wad removed }
    AssertEquals('index removed', 0, FMenu.CustomIndex);
    Key(keyArrowDown);
    Key(keyArrowDown);
    Key(keyEnter);                            { ADD PWAD... }
    Key(keyArrowDown);
    Key(keyEnter);                            { STORED FILES... }
    { The stored files page (the view fills it): add, forget, back. }
    FMenu.StoredNames.Add('boom.wad  1 KB');
    FMenu.StoredNames.Add('x.wad  9 KB');
    FMenu.OpenPage(mpStored);
    Key(keyArrowDown);
    Key(keyEnter);                            { x.wad added as a PWAD }
    AssertEquals('stored index', 1, FMenu.CustomIndex);
    Key(keyArrowUp);
    Key(keyDelete);                           { boom.wad forgotten }
    AssertEquals('stored index forgotten', 0, FMenu.CustomIndex);
    Key(keyEscape);                           { back: the view reopens the PWADs page }
    AssertEquals('PWADs and stored pages requests',
      'PWADMOVE -1;PWADREMOVE 0;PWADADD 0;STORED 0;STOREDADD 0;STOREDFORGET 0;PWADS 0;', FMenuRequests);
    FMenuRequests := '';
    FMenu.OpenPage(mpPwads);
    Key(keyEscape);
    AssertTrue('back to the custom page', FMenu.Page = mpCustom);
    AssertEquals('PWADs page back', 'OPEN 0;', FMenuRequests);
    Key(keyArrowDown);                        { from EDIT MAP round to GAME }
    Key(keyEnter);                            { GAME: open an IWAD file }
    AssertEquals('open IWAD', 'OPENIWAD 0;', Copy(FMenuRequests, Length(FMenuRequests) - 10, MaxInt));
    Key(keyEscape);
    { Back to the episodes, or (no WAD set up) the main page. }
    AssertTrue('back', FMenu.Page = mpMain);
  finally
    FreeAndNil(FMenu);
  end;
end;

{ TTestGamepad }

procedure TTestGamepad.TestPadBindings;
var
  Event: TInputPressRelease;
begin
  ResetPad;
  AssertTrue('RT fires', PadIs(pbRightTrigger, gpaFire));
  AssertTrue('X uses', PadIs(pbX, gpaUse));
  AssertTrue('Y: photo mode', PadIs(pbY, gpaPhoto));
  AssertEquals('use text', 'A / X', PadActionText(gpaUse));
  { A button moves from the action that had it. }
  BindPad(gpaFire, 1, pbX);
  AssertTrue('X fires', PadIs(pbX, gpaFire));
  AssertFalse('X no longer uses', PadIs(pbX, gpaUse));
  AssertEquals('use text after', 'A', PadActionText(gpaUse));
  BindPad(gpaAutomap, 0, pbNone);
  AssertEquals('cleared', '-', PadActionText(gpaAutomap));
  AssertTrue('names', StrToPadButton('dpadup') = pbDPadUp);
  AssertTrue('unknown', StrToPadButton('Start') = pbNone);
  { Events: B (east) is pbB; Start (menu) has no pad button; triggers
    have no events. }
  AssertTrue('B event', PadButtonEvent(pbB, Event));
  AssertTrue('east', Event.Controller.Button = gbEast);
  AssertTrue('B back', PadButtonOfEvent(Event) = pbB);
  Event.Controller.Button := gbMenu;
  AssertTrue('Start unbindable', PadButtonOfEvent(Event) = pbNone);
  AssertFalse('trigger event', PadButtonEvent(pbLeftTrigger, Event));
  { Held buttons (demo scripts) count for their actions. }
  SimulatedPadHeld := [pbX];
  AssertTrue('fire held through X', GamepadFireHeld);
  SimulatedPadHeld := [];
  ResetPad;
end;

procedure TTestGamepad.TestKeyBindings;
var
  A: TGameAction;
begin
  ResetKeys;
  AssertTrue('1: fist', KeyIs(key1, gaWeapon1));
  AssertTrue('F: light diminishing', KeyIs(keyF, gaLightDiminish));
  AssertTrue('O: photo mode', KeyIs(keyO, gaPhoto));
  AssertTrue('F6: quick save', KeyIs(keyF6, gaQuickSave));
  AssertEquals('next weapon unbound', '-', ActionKeysText(gaNextWeapon));
  { A key moves from the action that had it. }
  AssertTrue('bound', BindKey(gaStrafeLeft, 1, keyF));
  AssertFalse('F left light diminishing', KeyIs(keyF, gaLightDiminish));
  AssertTrue('F strafes', KeyIs(keyF, gaStrafeLeft));
  AssertFalse('F2 stays the save menu''s', BindKey(gaFire, 0, keyF2));
  AssertFalse('F8 stays the inspector''s', BindKey(gaFire, 0, keyF8));
  AssertTrue('F10 binds', BindKey(gaQuickSave, 1, keyF10));
  { Settings from before the weapon and hotkey actions: their own keys
    win over the new actions' defaults. }
  ResetKeys;
  ApplyKeysJson('{"strafeLeft": ["A", "F"], "fire": ["Ctrl", "1"]}');
  AssertTrue('stored F strafes', KeyIs(keyF, gaStrafeLeft));
  AssertEquals('light diminishing lost F', '-', ActionKeysText(gaLightDiminish));
  AssertEquals('fist lost 1', '-', ActionKeysText(gaWeapon1));
  AssertTrue('2 still the pistol', KeyIs(key2, gaWeapon2));
  { Every action has a JSON name and a Controls page. }
  for A := Low(TGameAction) to High(TGameAction) do
  begin
    AssertTrue('id', ActionIds[A] <> '');
    AssertTrue('on a page', (A <= ControlsPageLast[0]) or
      ((A >= ControlsPageFirst[1]) and (A <= ControlsPageLast[1])) or
      ((A >= ControlsPageFirst[2]) and (A <= ControlsPageLast[2])));
  end;
  AssertTrue('pages cover all', ControlsPageLast[ControlsPageCount - 1] = High(TGameAction));
  ResetKeys;
  { Mouse: the left button fires, the wheel changes weapons; a button
    moves from the action that had it; events find their action. }
  ResetMouse;
  AssertTrue('left fires', MouseIs(mbLeft, gaFire));
  AssertTrue('wheel up: next weapon',
    EventIs(InputMouseWheel(TVector2.Zero, 1, true, []), gaNextWeapon));
  AssertTrue('wheel down: previous weapon',
    EventIs(InputMouseWheel(TVector2.Zero, -1, true, []), gaPrevWeapon));
  AssertEquals('fire text', 'Ctrl / Left button', ActionInputText(gaFire));
  BindMouse(gaUse, mbLeft);
  AssertFalse('left no longer fires', EventIs(InputMouseButton(TVector2.Zero, buttonLeft, 0, []), gaFire));
  AssertTrue('left uses', EventIs(InputMouseButton(TVector2.Zero, buttonLeft, 0, []), gaUse));
  AssertTrue('names', StrToMouseBind('button4') = mbButton4);
  AssertTrue('a key event is no mouse binding', MouseBindOfEvent(InputKey(TVector2.Zero, keyA, 'a', [])) = mbNone);
  ResetMouse;
end;

procedure TTestGamepad.TestTouchControls;
var
  T: TDoomTouchControls;
  Middle: TVector2;
  Radius: Single;
  V: TVector2;
begin
  TouchForced := false;
  T := TDoomTouchControls.Create(nil);
  try
    T.SetTestSize(1600, 900);
    { The stick: a finger on the left, pushed up half the stick's radius
      (0.13 of the height) walks forward at half speed. }
    T.TouchDown(1, Vector2(300, 400));
    T.TouchMove(1, Vector2(300, 400 + 0.065 * 900));
    V := T.MoveVector;
    AssertEquals('stick forward', 0.5, V.Y, 0.01);
    AssertEquals('stick sideways', 0, V.X, 0.01);
    { Pushed far beyond the edge it is full speed, and the centre follows. }
    T.TouchMove(1, Vector2(300 + 500, 400));
    AssertEquals('stick right, full', 1, T.MoveVector.X, 0.01);
    T.TouchMove(1, Vector2(300 + 500 - 0.13 * 900, 400));
    AssertEquals('centre followed', 0, T.MoveVector.Length, 0.01);
    { A drag on the right turns: a tenth of the width is 18 degrees. }
    T.TouchDown(2, Vector2(1000, 500));
    T.TouchMove(2, Vector2(1160, 520));
    V := T.TakeLook;
    AssertEquals('look right', 18, V.X, 0.01);
    AssertEquals('look up', 2.25, V.Y, 0.01);
    AssertEquals('look taken', 0, T.TakeLook.Length, 0.0001);
    { Fire is held while a finger is on it, and dragging it turns too. }
    T.ButtonCircle(tbFire, Middle, Radius);
    AssertTrue('fire button found', T.ButtonAt(Middle) = tbFire);
    T.TouchDown(3, Middle);
    AssertTrue('fire held', T.FireHeld);
    T.TouchMove(3, Middle + Vector2(-80, 0));
    AssertEquals('fire turns', -9, T.TakeLook.X, 0.01);
    T.TouchUp(3);
    AssertFalse('fire released', T.FireHeld);
    { The browser's answer: finger 2 stays, 1 lifted, 7 new on Use. }
    T.ButtonCircle(tbUse, Middle, Radius);
    ApplyTouchState(Format('1;2,1160,520;7,%d,%d', [Round(Middle.X), Round(Middle.Y)]), T);
    AssertTrue('touch mode from the page', TouchMode);
    AssertEquals('fingers', 2, T.TouchCount);
    AssertEquals('stick gone', 0, T.MoveVector.Length, 0.0001);
    ApplyTouchState('0', T);
    AssertFalse('mouse again', TouchMode);
    AssertEquals('all lifted', 0, T.TouchCount);
    { Left-handed at 125%: fire on the left, larger; "<" still left of
      ">"; MENU stays at the top right; the stick takes the right side. }
    T.LeftHanded := true;
    T.SizePercent := 125;
    T.ButtonCircle(tbFire, Middle, Radius);
    AssertEquals('fire on the left', 0.17 * 1125, Middle.X, 0.01);
    AssertEquals('fire larger', 0.12 * 1125, Radius, 0.01);
    T.ButtonCircle(tbPrevWeapon, Middle, Radius);
    V := Middle;
    T.ButtonCircle(tbNextWeapon, Middle, Radius);
    AssertTrue('< left of >', V.X < Middle.X);
    T.ButtonCircle(tbMenu, Middle, Radius);
    AssertTrue('menu at the right', Middle.X > 1400);
    V := Middle;
    T.ButtonCircle(tbPhoto, Middle, Radius);
    AssertTrue('photo at the right too, left of menu', (Middle.X > 1000) and (Middle.X < V.X));
    T.TouchDown(5, Vector2(1300, 400));
    T.TouchMove(5, Vector2(1300, 500));
    AssertTrue('stick on the right', T.MoveVector.Y > 0.5);
    T.TouchUp(5);
    T.TouchDown(6, Vector2(500, 400));
    T.TouchMove(6, Vector2(500, 500));
    AssertEquals('the left drags the view', 0, T.MoveVector.Length, 0.0001);
    T.ReleaseAll;
    { A place of one's own (fractions of the size) wins over the mirrored
      default; in editing a finger drags a button instead of pressing it. }
    T.LeftHanded := false;
    T.SizePercent := 100;
    T.SetButtonPlace(tbUse, Vector2(0.5, 0.25));
    T.ButtonCircle(tbUse, Middle, Radius);
    AssertEquals('own place x', 800, Middle.X, 0.01);
    AssertEquals('own place y', 225, Middle.Y, 0.01);
    T.Editing := true;
    T.ButtonCircle(tbFire, Middle, Radius);
    T.TouchDown(8, Middle);
    AssertFalse('no fire while editing', T.FireHeld);
    T.TouchMove(8, Vector2(400, 450));
    T.TouchUp(8);
    AssertEquals('dragged x', 0.25, T.ButtonPlace(tbFire).X, 0.001);
    AssertEquals('dragged y', 0.5, T.ButtonPlace(tbFire).Y, 0.001);
    T.Editing := false;
  finally
    FreeAndNil(T);
  end;
end;

procedure TTestGamepad.TestWebPadMapping;
var
  Pads: TWebPads;
  C: TGameController;
begin
  { A browser pad (standard mapping) as the web build reads it each frame:
    the left stick a bit right and half forward (the browser's Y points
    down), the right stick left and fully down, A, D-pad down and Start
    pressed, the right trigger most of the way in. }
  ResetPad;
  Pads := Default(TWebPads);
  Pads[0].Id := 'Test pad (STANDARD GAMEPAD Vendor: 045e Product: 02ea)';
  Pads[0].Axes[0] := 0.25;
  Pads[0].Axes[1] := -0.5;
  Pads[0].Axes[2] := -0.75;
  Pads[0].Axes[3] := 1;
  Pads[0].Pressed[0] := true;
  Pads[0].Pressed[9] := true;
  Pads[0].Pressed[13] := true;
  Pads[0].RightTrigger := 0.8;
  ApplyWebPads(Pads, 1);
  AssertEquals('one controller', 1, Controllers.Count);
  C := Controllers[0];
  AssertEquals('name', Pads[0].Id, C.Name);
  AssertEquals('left stick X', 0.25, C.AxisLeft.X, 0.001);
  AssertEquals('left stick Y (up is forward)', 0.5, C.AxisLeft.Y, 0.001);
  AssertEquals('right stick X', -0.75, C.AxisRight.X, 0.001);
  AssertEquals('right stick Y', -1, C.AxisRight.Y, 0.001);
  AssertEquals('right trigger', 0.8, C.AxisRightTrigger, 0.001);
  AssertEquals('left trigger', 0, C.AxisLeftTrigger, 0.001);
  AssertTrue('A is south', C.InternalPressedToReport[gbSouth]);
  AssertTrue('D-pad down', C.InternalPressedToReport[gbDPadDown]);
  AssertTrue('Start is menu', C.InternalPressedToReport[gbMenu]);
  AssertFalse('B released', C.InternalPressedToReport[gbEast]);
  AssertFalse('D-pad up released', C.InternalPressedToReport[gbDPadUp]);
  AssertFalse('View released', C.InternalPressedToReport[gbView]);
  AssertTrue('fire held', GamepadFireHeld);
  { Buttons let go, then the pad unplugged. }
  Pads[0].Pressed[0] := false;
  Pads[0].RightTrigger := 0;
  ApplyWebPads(Pads, 1);
  AssertEquals('still one controller', 1, Controllers.Count);
  AssertFalse('A released', Controllers[0].InternalPressedToReport[gbSouth]);
  AssertFalse('fire released', GamepadFireHeld);
  ApplyWebPads(Pads, 0);
  AssertEquals('unplugged', 0, Controllers.Count);
end;

{ TTestEditor }

procedure TTestEditor.CountTriangles(Node: TX3DNode);
begin
  Inc(FTriangles, TIndexedTriangleSetNode(Node).FdIndex.Count div 3);
end;

procedure TTestEditor.CountShape(Node: TX3DNode);
begin
  Inc(FShapes);
end;

{ A map through the editor (DoomEditMap) and back: its PWAD, with the
  BSP of DoomNodeBuilder, loads like the original (the same lines,
  sectors and things, subsector polygons covering the same area, the
  same sector at sample points). }
procedure TTestEditor.CheckEditRoundTrip(const IwadName, MapName: String; const Tolerance: Double);
var
  W, W2: TDoomWad;
  E: TDoomEditMap;
  M, M2: TDoomMap;
  Error: String;
  Data: TMemoryStream;
  I, Same, Tested, S1, S2: Integer;
  X, Y: Single;
begin
  Error := '';
  W := TDoomWad.Create(WadUrl(IwadName));
  E := TDoomEditMap.Create;
  try
    AssertTrue('imported: ' + Error, E.LoadFromWad(W, MapName, Error));
    M := TDoomMap.Create(W, MapName);
    try
      AssertEquals('lines', Length(M.Linedefs), Length(E.Lines));
      AssertEquals('sectors', Length(M.Sectors), Length(E.Sectors));
      AssertEquals('things', Length(M.Things), Length(E.Things));
      Data := E.SaveToWad;
      try
        RegisterEditedWad(MapName, Data);
      finally
        FreeAndNil(Data);
      end;
      W2 := TDoomWad.Create(WadUrl(IwadName));
      try
        W2.AddFile(EditedWadUrl(MapName));
        AssertTrue('described', Pos('edited ' + MapName, W2.Description) > 0);
        M2 := TDoomMap.Create(W2, MapName);
        try
          AssertEquals('nodes format', 'VANILLA', M2.NodesFormat);
          AssertEquals('lines back', Length(M.Linedefs), Length(M2.Linedefs));
          AssertEquals('sides back', Length(M.Sidedefs), Length(M2.Sidedefs));
          AssertEquals('things back', Length(M.Things), Length(M2.Things));
          AssertEquals('polygon area', PolygonArea(M), PolygonArea(M2), PolygonArea(M) * Tolerance);
          for I := 0 to High(M2.Subsectors) do
            AssertTrue('subsector sector', M2.Subsectors[I].Sector >= 0);
          RandSeed := 11;
          Same := 0;
          Tested := 0;
          for I := 1 to 3000 do
          begin
            X := M.MinX + Random * (M.MaxX - M.MinX);
            Y := M.MinY + Random * (M.MaxY - M.MinY);
            { Outside the map any BSP answers something else. }
            if E.SectorAt(X, Y) < 0 then Continue;
            S1 := M.SectorAt(X, Y);
            S2 := M2.SectorAt(X, Y);
            Inc(Tested);
            if S1 = S2 then Inc(Same);
          end;
          AssertTrue(Format('same sectors at %d of %d points', [Same, Tested]), Same >= Tested * 0.995);
          { The editor's own lookup agrees too (inside the map). }
          AssertEquals('editor sector at the start', M.SectorAt(M.Things[0].X + 1, M.Things[0].Y + 1),
            E.SectorAt(M.Things[0].X + 1, M.Things[0].Y + 1));
        finally
          FreeAndNil(M2);
        end;
        W2.RemoveLastFile;
        AssertEquals('removed', 1, W2.FileUrls.Count);
      finally
        FreeAndNil(W2);
      end;
    finally
      FreeAndNil(M);
    end;
  finally
    FreeAndNil(E);
    FreeAndNil(W);
  end;
end;

{ UDMF maps in the editor (tools/testdata/udmf-*.wad): read from TEXTMAP,
  sector 140 raised by 24, written back as TEXTMAP (with BEHAVIOR) and
  read by DoomMap again: the same lines, specials, things, scripts and
  the fields the editor has no place for. }
procedure TTestEditor.TestEditUdmf;
const
  Files: array [0..2] of String = ('udmf-things.wad', 'udmf-doom.wad', 'udmf-look.wad');
  Spaces: array [0..2] of String = ('zdoom', 'doom', 'zdoom');
var
  Dir, Error, F: String;
  W, W2: TDoomWad;
  E: TDoomEditMap;
  M, M2: TDoomMap;
  Data: TMemoryStream;
  I, K: Integer;
begin
  Dir := 'tools/testdata/';
  if not FileExists(Dir + 'udmf-things.wad') then Dir := '../tools/testdata/';
  if not FileExists(Dir + 'udmf-things.wad') then
  begin
    WriteLn('TestEditUdmf: no udmf-things.wad (python3 tools/make_udmf_wad.py), skipped');
    Exit;
  end;
  Error := '';
  for K := 0 to High(Files) do
  begin
    F := FilenameToUriSafe(ExpandFileName(Dir + Files[K]));
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    E := TDoomEditMap.Create;
    M := nil;
    try
      W.AddFile(F);
      AssertTrue(Files[K] + ': read: ' + Error, E.LoadFromWad(W, 'E1M1', Error));
      AssertTrue(Files[K] + ': UDMF', E.Udmf);
      AssertEquals(Files[K] + ': namespace', Spaces[K], E.Namespace);
      M := TDoomMap.Create(W, 'E1M1');
      AssertEquals(Files[K] + ': lines', Length(M.Linedefs), Length(E.Lines));
      AssertEquals(Files[K] + ': things', Length(M.Things), Length(E.Things));
      E.ChangeSector(140, 24, 0, 0);
      Data := E.SaveToWad;
      try
        RegisterEditedWad('E1M1', Data);
      finally
        FreeAndNil(Data);
      end;
      W2 := TDoomWad.Create(WadUrl('freedoom1.wad'));
      try
        W2.AddFile(F);
        W2.AddFile(EditedWadUrl('E1M1'));
        M2 := TDoomMap.Create(W2, 'E1M1');
        try
          AssertTrue(Files[K] + ': still UDMF', M2.Udmf);
          AssertEquals(Files[K] + ': lines back', Length(M.Linedefs), Length(M2.Linedefs));
          AssertEquals(Files[K] + ': sectors back', Length(M.Sectors), Length(M2.Sectors));
          AssertEquals(Files[K] + ': raised', M.Sectors[140].FloorHeight + 24, M2.Sectors[140].FloorHeight, 0.01);
          for I := 0 to High(M.Linedefs) do
          begin
            AssertEquals(Files[K] + ': special of ' + IntToStr(I), M.Linedefs[I].Special, M2.Linedefs[I].Special);
            AssertEquals(Files[K] + ': tag of ' + IntToStr(I), M.Linedefs[I].Tag, M2.Linedefs[I].Tag);
            AssertEquals(Files[K] + ': trigger of ' + IntToStr(I), M.Linedefs[I].Trigger, M2.Linedefs[I].Trigger);
            AssertEquals(Files[K] + ': flags of ' + IntToStr(I), M.Linedefs[I].Flags, M2.Linedefs[I].Flags);
          end;
          for I := 0 to High(M.Things) do
          begin
            AssertEquals(Files[K] + ': thing type', M.Things[I].TypeNum, M2.Things[I].TypeNum);
            AssertEquals(Files[K] + ': thing id', M.Things[I].Tid, M2.Things[I].Tid);
            AssertEquals(Files[K] + ': thing special', M.Things[I].Special, M2.Things[I].Special);
            AssertEquals(Files[K] + ': thing flags', M.Things[I].Flags, M2.Things[I].Flags);
            AssertEquals(Files[K] + ': thing height', M.Things[I].Z, M2.Things[I].Z, 0.01);
          end;
          AssertEquals(Files[K] + ': scripts kept', Length(M.Behavior), Length(M2.Behavior));
          AssertEquals(Files[K] + ': polygon area', PolygonArea(M), PolygonArea(M2), PolygonArea(M) * 0.001);
        finally
          FreeAndNil(M2);
        end;
      finally
        FreeAndNil(W2);
      end;
      if K = 2 then
        AssertTrue('look fields kept', Pos('lightcolor', E.Sectors[140].Udmf) > 0);
    finally
      FreeAndNil(M);
      FreeAndNil(E);
      FreeAndNil(W);
    end;
  end;
  { The kept fields' text: read, set, replace, remove. }
  F := 'arg1 = 5;' + #10 + 'playeruse = true;' + #10;
  AssertEquals('field', '5', UdmfFieldText(F, 'ARG1'));
  AssertEquals('missing', '', UdmfFieldText(F, 'arg2'));
  SetUdmfFieldText(F, 'arg1', '9');
  SetUdmfFieldText(F, 'repeatspecial', 'true');
  AssertEquals('replaced', '9', UdmfFieldText(F, 'arg1'));
  AssertEquals('added', 'true', UdmfFieldText(F, 'repeatspecial'));
  SetUdmfFieldText(F, 'playeruse', '');
  AssertEquals('removed', '', UdmfFieldText(F, 'playeruse'));
  AssertEquals('text', 'arg1 = 9;' + #10 + 'repeatspecial = true;' + #10, F);
  { A fractional vertex moved by whole units keeps its fraction. }
  E := TDoomEditMap.Create;
  try
    E.Clear('MAP01');
    AssertTrue('small map', E.LoadUdmf('namespace = "zdoom"; vertex { x = 0.5; y = -2.25; }', Error));
    AssertEquals('rounded', 0, E.Vertices[0].X);
    AssertTrue('kept as read', Pos('x = 0.5;', E.UdmfText) > 0);
    E.Vertices[0].X := E.Vertices[0].X + 16;
    E.Vertices[0].Y := E.Vertices[0].Y - 32;
    AssertTrue('x moved with its fraction: ' + E.UdmfText, Pos('x = 16.5;', E.UdmfText) > 0);
    AssertTrue('y moved with its fraction', Pos('y = -34.25;', E.UdmfText) > 0);
  finally
    FreeAndNil(E);
  end;
end;

{ E1M1's geometry as glTF and X3D (DoomExport), read back by CGE: the
  same triangles in both, a texture per material. }
procedure TTestEditor.TestSceneExport;
var
  W: TDoomWad;
  G: TDoomGraphics;
  M: TDoomMap;
  Error, Dir: String;
  Gltf, X3d: TX3DRootNode;

begin
  Error := '';
  Dir := GetTempDir + 'castle-doom-export-test';
  ForceDirectories(Dir);
  W := TDoomWad.Create(WadUrl('freedoom1.wad'));
  G := TDoomGraphics.Create(W);
  M := TDoomMap.Create(W, 'E1M1');
  try
    AssertTrue('glTF: ' + Error, ExportMapGeometry(M, G, Dir + '/e1m1.gltf', true, Error));
    AssertTrue('X3D: ' + Error, ExportMapGeometry(M, G, Dir + '/e1m1.x3d', false, Error));
    AssertTrue('bin', FileExists(Dir + '/e1m1.bin'));
    AssertTrue('a texture', FileExists(Dir + '/e1m1_textures/A-MUD.png'));
    Gltf := LoadNode(FilenameToUriSafe(Dir + '/e1m1.gltf'));
    X3d := LoadNode(FilenameToUriSafe(Dir + '/e1m1.x3d'));
    try
      FTriangles := 0;
      X3d.EnumerateNodes(TIndexedTriangleSetNode, {$ifdef FPC}@{$endif}CountTriangles, false);
      AssertTrue('X3D triangles', FTriangles > 5000);
      FShapes := 0;
      FTriangles := 0;
      Gltf.EnumerateNodes(TShapeNode, {$ifdef FPC}@{$endif}CountShape, false);
      AssertTrue('glTF shapes', FShapes > 100);
    finally
      FreeAndNil(Gltf);
      FreeAndNil(X3d);
    end;
  finally
    FreeAndNil(M);
    FreeAndNil(G);
    FreeAndNil(W);
  end;
end;

{ Rooms drawn against walls: corners on a line split it; an alcove in the
  void joins through the wall's middle piece, a room inside a sector
  along its wall takes that piece's side; a crossing room leaves the map
  as it was; BeginChange makes one undo step. }
procedure TTestEditor.TestEditWalls;

  function Pts(const C: array of Integer): TEditPoints;
  var
    I: Integer;
  begin
    SetLength(Result, Length(C) div 2);
    for I := 0 to High(Result) do
    begin
      Result[I].X := C[I * 2];
      Result[I].Y := C[I * 2 + 1];
    end;
  end;

var
  E: TDoomEditMap;
  Error: String;
  L, Lines: Integer;
  Data: TMemoryStream;
  W: TDoomWad;
  M: TDoomMap;
begin
  E := TDoomEditMap.Create;
  try
    E.Clear('E1M1');
    AssertEquals('room', 0, E.DrawSector(Pts([0, 0, 256, 0, 256, 256, 0, 256]), Error));
    { An alcove east, its corners on the east wall. }
    AssertEquals('alcove: ' + Error, 1, E.DrawSector(Pts([256, 64, 320, 64, 320, 192, 256, 192]), Error));
    AssertEquals('east wall split in three, 3 new walls', 9, Length(E.Lines));
    AssertEquals('in the alcove', 1, E.SectorAt(288, 128));
    L := E.NearestLine(256, 128, 1);
    AssertTrue('the middle piece is two-sided', E.Lines[L].Side[1] >= 0);
    L := E.NearestLine(256, 20, 1);
    AssertEquals('the lower piece stays a wall', -1, E.Lines[L].Side[1]);
    { A room inside the first one, along its west wall. }
    AssertEquals('closet: ' + Error, 2, E.DrawSector(Pts([0, 160, 64, 160, 64, 224, 0, 224]), Error));
    AssertEquals('in the closet', 2, E.SectorAt(32, 192));
    AssertEquals('outside it', 0, E.SectorAt(32, 32));
    L := E.NearestLine(0, 192, 1);
    AssertEquals('west piece one-sided', -1, E.Lines[L].Side[1]);
    AssertEquals('west piece faces the closet', 2, E.LineSector(L, 0));
    { Crossing the east wall away from its corners: refused, unchanged. }
    Lines := Length(E.Lines);
    AssertEquals('crossing', -1, E.DrawSector(Pts([200, 200, 300, 200, 300, 240, 200, 240]), Error));
    AssertEquals('unchanged', Lines, Length(E.Lines));
    { One undo step for a change of two sectors. }
    E.BeginChange;
    E.ChangeSector(0, 8, 0, 0);
    E.ChangeSector(1, 8, 0, 0);
    E.EndChange;
    AssertTrue('undo', E.Undo);
    AssertEquals('both back', 0, E.Sectors[0].Floor + E.Sectors[1].Floor);
    AssertTrue('closet still there', Length(E.Sectors) = 3);
    Data := E.SaveToWad;
    try
      RegisterEditedWad('E1M1', Data);
    finally
      FreeAndNil(Data);
    end;
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile(EditedWadUrl('E1M1'));
      M := TDoomMap.Create(W, 'E1M1');
      try
        AssertEquals('area', 256 * 256 + 64 * 128, PolygonArea(M), 0.5);
        AssertEquals('closet', 2, M.SectorAt(32, 192));
        AssertEquals('alcove', 1, M.SectorAt(288, 128));
      finally
        FreeAndNil(M);
      end;
    finally
      FreeAndNil(W);
    end;
  finally
    FreeAndNil(E);
  end;
end;

{ Cutting a sector in two along a path, deleting a sector (its shared
  walls stay with the neighbour), dissolving a vertex, deleting lines. }
{ Flipping lines (two-sided only) and a sector's outline (what copying
  sectors draws again): the outer walls, clockwise, without the hole. }
procedure TTestEditor.TestEditFlipOutline;

  function Pts(const C: array of Integer): TEditPoints;
  var
    I: Integer;
  begin
    SetLength(Result, Length(C) div 2);
    for I := 0 to High(Result) do
    begin
      Result[I].X := C[I * 2];
      Result[I].Y := C[I * 2 + 1];
    end;
  end;

  function Area(const P: TEditPoints): Integer;
  var
    I, J: Integer;
  begin
    Result := 0;
    for I := 0 to High(P) do
    begin
      J := (I + 1) mod Length(P);
      Result := Result + P[I].X * P[J].Y - P[J].X * P[I].Y;
    end;
    Result := Result div 2;
  end;

var
  E: TDoomEditMap;
  Error: String;
  All: array of Integer;
  I: Integer;
  O: TEditPoints;
  Hit: TEditRayHit;
begin
  E := TDoomEditMap.Create;
  try
    E.Clear('E1M1');
    AssertEquals('room', 0, E.DrawSector(Pts([0, 0, 256, 0, 256, 256, 0, 256]), Error));
    AssertEquals('pillar room', 1, E.DrawSector(Pts([64, 64, 128, 64, 128, 128, 64, 128]), Error));
    O := E.SectorOutline(0);
    AssertEquals('outer corners', 4, Length(O));
    AssertEquals('clockwise, no hole', -256 * 256, Area(O));
    O := E.SectorOutline(1);
    AssertEquals('inner room', -64 * 64, Area(O));
    SetLength(All, Length(E.Lines));
    for I := 0 to High(All) do All[I] := I;
    AssertEquals('only the two-sided ones flip', 4, E.FlipLines(All));
    for I := 0 to High(E.Lines) do
      if E.LineSector(I, 1) >= 0 then
        AssertEquals('the outer room in front', 0, E.LineSector(I, 0));
    { Still the same rooms: the outline does not depend on the line's way. }
    AssertEquals('inner room after the flip', -64 * 64, Area(E.SectorOutline(1)));
    AssertEquals('room 1 at its place', 1, E.SectorAt(96, 96));
    AssertTrue('undo', E.Undo);
    AssertEquals('the inner room in front again', 1, E.LineSector(4, 0));
    { Rays from the eye (the 3D preview's picking): the inner room raised
      to 24, rays east from (10, 96) at eye height 41. }
    E.Sectors[1].Floor := 24;
    AssertTrue('level ray', E.RayHit(10, 96, 41, 1, 0, 0, Hit));
    AssertTrue('level: the east wall', (Hit.Kind = ehWall) and (Hit.Part = 'M') and (Hit.Side = 0) and
      (Abs(Hit.X - 256) < 0.01));
    AssertTrue('a little down', E.RayHit(10, 96, 41, 1, 0, -0.2, Hit));
    AssertTrue('onto the raised floor', (Hit.Kind = ehFloor) and (Hit.Sector = 1) and (Abs(Hit.X - 95) < 0.01));
    AssertTrue('steeply down', E.RayHit(10, 96, 41, 1, 0, -0.5, Hit));
    AssertTrue('the step''s lower part, outer side',
      (Hit.Kind = ehWall) and (Hit.Part = 'L') and (E.LineSector(Hit.Line, Hit.Side) = 0) and (Abs(Hit.X - 64) < 0.01));
    AssertTrue('up', E.RayHit(10, 96, 41, 0, 0, 1, Hit));
    AssertTrue('the ceiling', (Hit.Kind = ehCeiling) and (Hit.Sector = 0) and (Abs(Hit.Z - 128) < 0.01));
    AssertFalse('outside the map', E.RayHit(-50, 96, 41, 1, 0, 0, Hit));
  finally
    FreeAndNil(E);
  end;
end;

procedure TTestEditor.TestEditCutDelete;

  function Pts(const C: array of Integer): TEditPoints;
  var
    I: Integer;
  begin
    SetLength(Result, Length(C) div 2);
    for I := 0 to High(Result) do
    begin
      Result[I].X := C[I * 2];
      Result[I].Y := C[I * 2 + 1];
    end;
  end;

var
  E: TDoomEditMap;
  Error: String;
  L, V: Integer;
  Data: TMemoryStream;
  W: TDoomWad;
  M: TDoomMap;
begin
  E := TDoomEditMap.Create;
  try
    E.Clear('E1M1');
    AssertEquals('room', 0, E.DrawSector(Pts([0, 0, 256, 0, 256, 256, 0, 256]), Error));
    { North through the middle: the east half (on the cut's right) is new. }
    AssertEquals('cut: ' + Error, 1, E.SplitSector(Pts([128, 0, 128, 256]), Error));
    AssertEquals('east', 1, E.SectorAt(200, 128));
    AssertEquals('west', 0, E.SectorAt(50, 128));
    AssertEquals('4 walls, 2 split, 1 cut', 7, Length(E.Lines));
    { An L-shaped cut takes the south-west corner. }
    AssertEquals('corner: ' + Error, 2, E.SplitSector(Pts([0, 64, 64, 64, 64, 0]), Error));
    AssertEquals('in the corner', 2, E.SectorAt(32, 32));
    AssertEquals('west half', 0, E.SectorAt(32, 128));
    { Refused: leaving the sector, starting inside it. }
    L := Length(E.Lines);
    AssertEquals('out of the sector', -1, E.SplitSector(Pts([200, 100, 300, 100]), Error));
    AssertEquals('inside', -1, E.SplitSector(Pts([100, 100, 100, 256]), Error));
    AssertEquals('unchanged', L, Length(E.Lines));
    { Written and read back. }
    Data := E.SaveToWad;
    try
      RegisterEditedWad('E1M1', Data);
    finally
      FreeAndNil(Data);
    end;
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile(EditedWadUrl('E1M1'));
      M := TDoomMap.Create(W, 'E1M1');
      try
        AssertEquals('area', 256 * 256, PolygonArea(M), 0.5);
        AssertEquals('corner read back', 2, M.SectorAt(32, 32));
        AssertEquals('east read back', 1, M.SectorAt(200, 200));
      finally
        FreeAndNil(M);
      end;
    finally
      FreeAndNil(W);
    end;
    { The corner deleted: void, its cut lines walls of sector 0 now. }
    E.DeleteSector(2);
    AssertEquals('sectors', 2, Length(E.Sectors));
    AssertEquals('corner gone', -1, E.SectorAt(32, 32));
    AssertEquals('west half stays', 0, E.SectorAt(32, 128));
    L := E.NearestLine(32, 64, 1);
    AssertEquals('cut line one-sided', -1, E.Lines[L].Side[1]);
    AssertEquals('facing sector 0', 0, E.LineSector(L, 0));
    AssertTrue('undo', E.Undo);
    AssertEquals('corner back', 2, E.SectorAt(32, 32));
    { A vertex in a wall's middle dissolves into one line. }
    E.Clear('E1M1');
    E.DrawSector(Pts([0, 0, 256, 0, 256, 256, 0, 256]), Error);
    V := E.SplitLine(E.NearestLine(128, 0, 1), 128, 0);
    AssertEquals('split', 5, Length(E.Lines));
    AssertTrue('dissolved', E.DissolveVertex(V));
    AssertEquals('joined', 4, Length(E.Lines));
    AssertEquals('vertices', 4, Length(E.Vertices));
    E.DeleteLines([0, 1]);
    AssertEquals('two lines left', 2, Length(E.Lines));
    AssertEquals('their vertices', 3, Length(E.Vertices));
  finally
    FreeAndNil(E);
  end;
end;

procedure TTestEditor.TestEditRoundTrip;
begin
  CheckEditRoundTrip('freedoom1.wad', 'E1M1', 0.002);
  CheckEditRoundTrip('freedoom2.wad', 'MAP01', 0.002);
end;

procedure TTestEditor.TestEditOperations;

  function Pts(const C: array of Integer): TEditPoints;
  var
    I: Integer;
  begin
    SetLength(Result, Length(C) div 2);
    for I := 0 to High(Result) do
    begin
      Result[I].X := C[I * 2];
      Result[I].Y := C[I * 2 + 1];
    end;
  end;

var
  E: TDoomEditMap;
  Error: String;
  Sec, I, V, TwoSided: Integer;
  Data: TMemoryStream;
  W: TDoomWad;
  M: TDoomMap;
  Textures, Flats: TStringList;
begin
  E := TDoomEditMap.Create;
  try
    E.Clear('E1M1');
    { A room in the void, drawn counter-clockwise (the editor turns it). }
    Sec := E.DrawSector(Pts([0, 0, 256, 0, 256, 256, 0, 256]), Error);
    AssertEquals('first room: ' + Error, 0, Sec);
    AssertEquals('4 walls', 4, Length(E.Lines));
    for I := 0 to 3 do
    begin
      AssertEquals('one-sided', -1, E.Lines[I].Side[1]);
      AssertEquals('room in front', 0, E.LineSector(I, 0));
    end;
    AssertEquals('inside', 0, E.SectorAt(128, 128));
    AssertEquals('outside', -1, E.SectorAt(300, 128));
    { A platform inside it: two-sided walls. }
    Sec := E.DrawSector(Pts([64, 64, 64, 192, 192, 192, 192, 64]), Error);
    AssertEquals('second room: ' + Error, 1, Sec);
    AssertEquals('8 walls', 8, Length(E.Lines));
    AssertEquals('platform inside', 1, E.SectorAt(128, 128));
    AssertEquals('around it', 0, E.SectorAt(32, 32));
    E.ChangeSector(1, 24, 0, 32);
    AssertEquals('raised', 24, E.Sectors[1].Floor);
    AssertEquals('lit', E.Sectors[0].Light + 32, E.Sectors[1].Light);
    { Crossing lines are refused. }
    AssertEquals('crossing refused', -1, E.DrawSector(Pts([100, 100, 300, 100, 300, 300]), Error));
    AssertTrue('crossing error', Pos('crosses', Error) > 0);
    { A room on the first one's east wall: the wall becomes two-sided. }
    Sec := E.DrawSector(Pts([256, 0, 512, 0, 512, 256, 256, 256]), Error);
    AssertEquals('joined room: ' + Error, 2, Sec);
    AssertEquals('11 walls', 11, Length(E.Lines));
    TwoSided := 0;
    for I := 0 to High(E.Lines) do
      if E.Lines[I].Side[1] >= 0 then Inc(TwoSided);
    AssertEquals('two-sided walls', 5, TwoSided);
    AssertEquals('east room', 2, E.SectorAt(400, 128));
    { Undo / redo. }
    AssertTrue('undo', E.Undo);
    AssertEquals('undone', 8, Length(E.Lines));
    AssertTrue('redo', E.Redo);
    AssertEquals('redone', 11, Length(E.Lines));
    { A door between: split the east room's north wall... simpler, the
      platform as a door. }
    AssertTrue('door', E.MakeDoor(1));
    AssertEquals('door closed', E.Sectors[1].Floor, E.Sectors[1].Ceiling);
    for I := 0 to High(E.Lines) do
      if E.Lines[I].Special = 1 then
        AssertEquals('door at the back', 1, E.LineSector(I, 1));
    { Splitting a line, merging a vertex back. }
    I := E.NearestLine(384, 256, 8);
    AssertTrue('north wall found', I >= 0);
    V := E.SplitLine(I, 384, 256);
    AssertTrue('split', V >= 0);
    AssertEquals('12 walls', 12, Length(E.Lines));
    E.MoveVertex(V, 256, 256);
    AssertEquals('merged back', 11, Length(E.Lines));
    { Things. }
    AssertEquals('thing', 0, E.AddThing(32, 32, 1, 90));
    E.AddThing(400, 128, 3001, 180);
    E.MoveThing(1, 420, 100);
    AssertEquals('moved', 420, E.Things[1].X);
    AssertEquals('nearest thing', 1, E.NearestThing(410, 110, 32));
    { Written and read back as a map. }
    Data := E.SaveToWad;
    try
      RegisterEditedWad('E1M1', Data);
    finally
      FreeAndNil(Data);
    end;
    W := TDoomWad.Create(WadUrl('freedoom1.wad'));
    try
      W.AddFile(EditedWadUrl('E1M1'));
      M := TDoomMap.Create(W, 'E1M1');
      try
        AssertEquals('sectors', 3, Length(M.Sectors));
        AssertEquals('things', 2, Length(M.Things));
        AssertEquals('area', 512 * 256, PolygonArea(M), 0.5);
        AssertEquals('platform', 1, M.SectorAt(128, 128));
        AssertEquals('west room', 0, M.SectorAt(32, 32));
        AssertEquals('east room', 2, M.SectorAt(400, 128));
      finally
        FreeAndNil(M);
      end;
      Textures := W.TextureNames;
      Flats := W.FlatNames;
      try
        AssertTrue('STARTAN3 a texture', Textures.IndexOf('STARTAN3') >= 0);
        AssertTrue('FLOOR4_8 a flat', Flats.IndexOf('FLOOR4_8') >= 0);
        AssertTrue('FLOOR4_8 no texture', Textures.IndexOf('FLOOR4_8') < 0);
      finally
        FreeAndNil(Textures);
        FreeAndNil(Flats);
      end;
    finally
      FreeAndNil(W);
    end;
  finally
    FreeAndNil(E);
  end;
end;

var
  App: TTestRunner;
begin
  RegisterTests([TTestWad, TTestMap, TTestMusic, TTestDehacked, TTestGamepad, TTestStates, TTestEditor]);
  DefaultFormat := fPlain;
  DefaultRunAllTests := true;
  App := TTestRunner.Create(nil);
  try
    App.Initialize;
    App.Title := 'Castle DOOM unit tests';
    App.Run;
  finally
    FreeAndNil(App);
  end;
end.
