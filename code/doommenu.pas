{ Doom's menu (m_menu.c) drawn from the WAD's own graphics over the title
  pages: main menu, episode select (Doom 1), skill select with the Nightmare
  confirmation, the load-game slots and Read This! (HELP pages). Behind it
  runs Doom's attract loop without the demos (D_PageTicker / D_DoAdvanceDemo:
  TITLEPIC, CREDIT, HELP2 or TITLEPIC again); the menu itself appears with
  the first key, like Doom's. The 320x200 screen is composed into
  one image (like the status bar and the intermission) and shown
  pixel-perfect by a TCastleImageControl. Keyboard input is passed in by the
  owning view (HandleKey); the mouse is handled here (hover and click). }
unit DoomMenu;

interface

uses Classes,
  CastleControls, CastleImages, CastleKeysMouse, CastleUIControls, CastleVectors,
  DoomGraphics, DoomSound, DoomDehacked;

type
  TDoomMenuPage = (mpMain, mpEpisode, mpSkill, mpLoad, mpReadThis1, mpReadThis2, mpSave,
    mpOptions, mpSound, mpVideo, mpCustom, mpPwads, mpStored);
  { maClose: an overlay's page was left with Esc (the game takes over).
    maEndGame: Options -> End Game, confirmed. maSettings: a slider or
    toggle changed (SfxVolume, MusicVolume, MouseSensitivity, MessagesOn,
    the Video page's VideoFieldOfView, VideoUiScale, VideoFullscreen,
    VideoRenderScale). }
  { maCustom: the custom game page wants CustomItem done (OPEN, GAME,
    OPENIWAD, PWADS, CLEAR, RECENT, RECENTFORGET (Delete), MAP, START, EDIT; CustomDelta -1 / 1
    for the arrows), or its PWADs page (PWADMOVE, PWADREMOVE of the
    PWAD CustomIndex, PWADADD, STORED: the stored files page), or that
    page (STOREDADD, STOREDFORGET of the file CustomIndex). }
  TDoomMenuAction = (maNone, maNewGame, maLoadSlot, maOptions, maQuit, maSaveSlot, maClose,
    maEndGame, maSettings, maCustom);

  TDoomMenuEvent = procedure (const Action: TDoomMenuAction) of object;

  TDoomMenuScreen = class(TCastleImageControl)
  strict private
    FGraphics: TDoomGraphics;
    FSounds: TDoomSounds;
    FPage: TDoomMenuPage;
    FItemOn: array [TDoomMenuPage] of Integer;
    FTic: Integer;
    { M_StartMessage: a question over the menu (Nightmare, quit); Y does
      FPromptAction. }
    FPrompt: Boolean;
    FPromptText: String;
    FPromptAction: TDoomMenuAction;
    FStrings: TDoomStrings;
    FEpisodes: Integer;
    { The episode page: an M_EPIn patch or 'T:NAME' text per episode, and
      the map each one starts. }
    FEpisodeItems, FEpisodeMaps: array of String;
    FSlots: array [1..6] of String;
    { The saves' own names (FSlots may show more, like the time). }
    FSlotNames: array [1..6] of String;
    { M_SaveSelect: typing the name of save slot Slot. }
    FEditing: Boolean;
    FEditText: String;
    FOnEditingChange: TNotifyEvent;
    FDirty: Boolean;
    FLastSkull: Integer;
    { Main menu items (M_RDTHIS only in Doom 1, like m_menu.c). }
    FMainItems: array of String;
    { The menu is on screen (menuactive); otherwise only the pages show. }
    FMenuActive: Boolean;
    { Attract loop: the pages, how long each stays, the one shown now. }
    FPages: array of String;
    FPageTics: array of Integer;
    FPageIndex, FPageLeft: Integer;
    { Read This! pages: HELP1 / HELP2 in Doom 1, HELP in Doom 2. }
    FHelp1, FHelp2: String;
    procedure DrawThermo(const Img: TRGBAlphaImage; const X, Y, Steps, Value: Integer);
    procedure ChangeSlider(const Delta: Integer);
    { The custom game page's rows: the view does what needs the WADs. }
    procedure CustomChange(const Item: String; const Delta: Integer);
    procedure CustomRequest(const Item: String; const Delta: Integer);
    function ItemName: String;
    function Selectable(const Item: Integer): Boolean;
    procedure Compose;
    function ItemCount(const Page: TDoomMenuPage): Integer;
    function ItemPatch(const Page: TDoomMenuPage; const Index: Integer): String;
    procedure PageOrigin(const Page: TDoomMenuPage; out X, Y: Integer);
    procedure Activate;
    procedure StartQuitPrompt;
    procedure StartPrompt(const Text: String; const Action: TDoomMenuAction);
    procedure Move(const Delta: Integer);
    procedure Back;
    procedure SetupEpisodes(const VanillaCount: Integer);
    function DoomPoint(const ScreenPos: TVector2; out DX, DY: Single): Boolean;
    function ItemAt(const DX, DY: Single): Integer;
    procedure SetEditing(const Value: Boolean);
  public
    { Results of the last action. }
    Episode: Integer; { 1.., 0 when there is no episode menu (Doom 2) }
    Skill: Integer;   { 0..4 }
    Slot: Integer;    { 1..6 }
    OnAction: TDoomMenuEvent;
    { Mouse hover and clicks (off for scripted tests: the real cursor over
      the window would move the selection). }
    MouseEnabled: Boolean;
    { Drawn over the running game (the in-game F2 / F3 save and load
      pages): no title page behind, transparent elsewhere, Esc closes. }
    Overlay: Boolean;
    { The in-game menu (set before Setup): Save Game in the main menu, and
      Options opens Doom's options page instead of maOptions. }
    InGame: Boolean;
    { In an overlay, backing out of this page closes the menu (maClose). }
    EntryPage: TDoomMenuPage;
    { What the options and sound pages show and change (maSettings). }
    SfxVolume, MusicVolume: Integer; { 0..15 }
    MouseSensitivity: Integer;       { 0..9 }
    MessagesOn: Boolean;
    { Closed captions on / off (the sound page, in the HU font). }
    CaptionsOn: Boolean;
    { Sound channels 1..32 and Doom 1.2's pitch shifts (the sound page). }
    SoundChannels: Integer;
    PitchShiftOn: Boolean;
    { Stereo 0, mono 1, reversed 2 (DoomSound.TStereoMode; the sound
      page's STEREO row). }
    StereoMode: Integer;
    { Brightness: Doom's gamma correction level 0..4 (Options page). }
    Gamma: Integer;
    { The Video page (not in Doom: drawn in the HU font): field of view
      60..120 in steps of 5, UI scale 50..200 % in steps of 10, and
      fullscreen (desktop) or the render resolution 25..100 % (web). }
    VideoFieldOfView, VideoUiScale, VideoRenderScale: Integer;
    VideoFullscreen: Boolean;
    { Desktop: v-sync and the frame rate cap (GameSettings.FrameCaps). }
    VideoVSync: Boolean;
    { Dynamic lights on / off (the Video page's last item). }
    VideoDynamicLights: Boolean;
    { The light mode: smooth or Doom's bands (the item after it). }
    VideoSmoothLight: Boolean;
    { The screen wipe, GameSettings.TWipeStyle's order: melt, crossfade,
      burn, none (the last item). }
    VideoWipe: Integer;
    VideoFrameCap: Integer;
    { The custom game page (New Game -> Custom game): what its rows show
      (the owning view fills them on maCustom), the random seed typed
      ('' = none), and the last request. }
    CustomGame, CustomPwads, CustomMap, CustomSeed: String;
    CustomItem: String;
    CustomDelta: Integer;
    { The custom game page's recent WAD sets row, and the PWADs page:
      the PWADs' names in load order (the view fills them) and the one a
      request is about. }
    CustomRecent: String;
    CustomPwadNames: TStringList;
    { The stored files page: the files the browser (the desktop's
      castle-config:/uploads/) keeps, as shown ("BOOM.WAD  1 KB"). }
    StoredNames: TStringList;
    CustomIndex: Integer;
    { The save page: the name a new save starts with, and the one typed
      (read it on maSaveSlot). }
    DefaultSaveName: String;
    SaveName: String;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Show changed Custom* values. }
    procedure Refresh;
    { Set up for a WAD: graphics, sounds, how many episodes (0 = Doom 2). }
    { The map the chosen Episode starts ('' for none: Doom 2's MAP01). }
    function EpisodeMap: String;
    procedure Setup(const AGraphics: TDoomGraphics; const ASounds: TDoomSounds; const AEpisodes: Integer;
      const AStrings: TDoomStrings);
    { Descriptions shown on the load page ('' = empty slot). }
    { SlotName is the save's own description (what the save page lets you
      edit); Description may add more for display. }
    procedure SetSlot(const Index: Integer; const Description: String; const SlotName: String = '');
    procedure OpenPage(const Page: TDoomMenuPage);
    { Show or hide the menu over the title pages. }
    procedure SetMenuActive(const Value: Boolean);
    property MenuActive: Boolean read FMenuActive;
    { The attract loop's page shown now (TITLEPIC, CREDIT...). }
    function CurrentTitlePage: String;
    { Arrow keys, Enter, Escape, Y / N. True when used. }
    function HandleKey(const Event: TInputPressRelease): Boolean;
    { Advance one Doom tic (skull blinking). }
    procedure Tic;
    function Press(const Event: TInputPressRelease): Boolean; override;
    function Motion(const Event: TInputMotion): Boolean; override;
    property Page: TDoomMenuPage read FPage;
    property Prompting: Boolean read FPrompt;
    { A save name (or the custom page's seed) is being typed (keys go to it). }
    property Editing: Boolean read FEditing;
    { The text being typed. }
    property EditText: String read FEditText;
    { Typing starts or ends (the views show a phone's on-screen keyboard). }
    property OnEditingChange: TNotifyEvent read FOnEditingChange write FOnEditingChange;
  end;

const
  { EpisodeMap of the episode page's last entry: new random maps. }
  RandomEpisodeMap = 'RANDOM';
  { ... and of the custom game page's entry (not in the in-game menu). }
  CustomEpisodeMap = 'CUSTOM';
  { Random seeds typed on the custom game page: up to 9 digits. }
  CustomSeedLength = 9;
  SkillNames: array [0..4] of String = (
    'I''m too young to die', 'Hey, not too rough', 'Hurt me plenty', 'Ultra-Violence', 'Nightmare!');

implementation

uses SysUtils, Math,
  CastleRectangles, CastleUtils,
  DoomHud, DoomFont, DoomMapInfo, CastleComponentSerialize;

const
  LineHeight = 16;
  { The Video page's ten rows are a little closer. }
  VideoRowHeight = 13;
  { The sound page's stereo modes (DoomSound.TStereoMode). }
  StereoNames: array [0..2] of String = ('STEREO', 'MONO', 'REVERSED');
  { The Video page's screen wipe values (GameSettings.TWipeStyle). }
  WipeNames: array [0..3] of String = ('MELT', 'CROSSFADE', 'BURN', 'NONE');
  { Used when the WAD has no DEHACKED strings. }
  NightmarePrompt = 'Are you sure? This skill level' + #10 + 'isn''t even remotely fair.' + #10#10 + 'Press Y or N.';
  QuitPrompt = 'Are you sure you want to quit?';
 { SAVESTRINGSIZE - 1 characters (the border holds 24 with the cursor). }
  SaveNameLength = 23;
  EndGamePrompt = 'Are you sure you want to end the game?' + #10#10 + 'Press Y or N.';
  QuitPromptKey = '(Press Y to quit.)';
  SkullXOff = -32;
  SkullYOff = -5;

constructor TDoomMenuScreen.Create(AOwner: TComponent);
begin
  inherited;
  SmoothScaling := false;
  Stretch := true;
  FItemOn[mpSkill] := 2; { Hurt me plenty, like Doom }
  MouseEnabled := true;
  Skill := 2;
  FDirty := true;
  CustomPwadNames := TStringList.Create;
  StoredNames := TStringList.Create;
end;

destructor TDoomMenuScreen.Destroy;
begin
  FreeAndNil(CustomPwadNames);
  FreeAndNil(StoredNames);
  inherited;
end;

{ Vanilla's episodes (ExM1 with M_EPIn), then UMAPINFO's: "episode =
  clear" drops the ones before it, each "episode = patch, name, key"
  adds the entry's map, shown as its patch or else its name. }
procedure TDoomMenuScreen.SetupEpisodes(const VanillaCount: Integer);
var
  I, N: Integer;
  E: TMapInfoEntry;
begin
  SetLength(FEpisodeItems, VanillaCount);
  SetLength(FEpisodeMaps, VanillaCount);
  for I := 0 to VanillaCount - 1 do
  begin
    FEpisodeItems[I] := 'M_EPI' + IntToStr(I + 1);
    FEpisodeMaps[I] := Format('E%dM1', [I + 1]);
  end;
  for I := 0 to MapInfoEntries.Count - 1 do
  begin
    E := MapInfoEntries[I];
    if not E.EpisodeSet then Continue;
    if E.EpisodeClear then
    begin
      SetLength(FEpisodeItems, 0);
      SetLength(FEpisodeMaps, 0);
      Continue;
    end;
    N := Length(FEpisodeItems);
    SetLength(FEpisodeItems, N + 1);
    SetLength(FEpisodeMaps, N + 1);
    if (E.EpisodePatch <> '') and (FGraphics <> nil) and (FGraphics.Patch(E.EpisodePatch) <> nil) then
      FEpisodeItems[N] := E.EpisodePatch
    else
      FEpisodeItems[N] := 'T:' + UpperCase(E.EpisodeName);
    FEpisodeMaps[N] := E.MapName;
  end;
  { Random maps last (DoomRandomMap; the menu view loads a new seed's
    PWAD). Doom 2 goes from New Game to the skills; with this entry it
    gets an episode page, the campaign first. }
  N := Length(FEpisodeItems);
  if N = 0 then
  begin
    SetLength(FEpisodeItems, 1);
    SetLength(FEpisodeMaps, 1);
    FEpisodeItems[0] := 'T:CAMPAIGN';
    FEpisodeMaps[0] := 'MAP01';
    N := 1;
  end;
  SetLength(FEpisodeItems, N + 1);
  SetLength(FEpisodeMaps, N + 1);
  FEpisodeItems[N] := 'T:RANDOM MAPS';
  FEpisodeMaps[N] := RandomEpisodeMap;
  if not InGame then
  begin
    SetLength(FEpisodeItems, N + 2);
    SetLength(FEpisodeMaps, N + 2);
    FEpisodeItems[N + 1] := 'T:CUSTOM GAME';
    FEpisodeMaps[N + 1] := CustomEpisodeMap;
  end;
  FEpisodes := Length(FEpisodeItems);
end;

function TDoomMenuScreen.EpisodeMap: String;
begin
  if (Episode >= 1) and (Episode <= Length(FEpisodeMaps)) then
    Result := FEpisodeMaps[Episode - 1]
  else
    Result := '';
end;

procedure TDoomMenuScreen.Setup(const AGraphics: TDoomGraphics; const ASounds: TDoomSounds; const AEpisodes: Integer;
  const AStrings: TDoomStrings);
begin
  FStrings := AStrings;
  FGraphics := AGraphics;
  FSounds := ASounds;
  SetupEpisodes(AEpisodes);
  FPage := mpMain;
  FPrompt := false;
  { m_menu.c: Doom 2 has no Read This! in the main menu (F1 still works). }
  FMainItems := nil;
  SetLength(FMainItems, 3);
  FMainItems[0] := 'M_NGAME';
  FMainItems[1] := 'M_OPTION';
  FMainItems[2] := 'M_LOADG';
  if InGame then
  begin
    SetLength(FMainItems, Length(FMainItems) + 1);
    FMainItems[High(FMainItems)] := 'M_SAVEG';
  end;
  if (AEpisodes > 0) and (FGraphics.Patch('M_RDTHIS') <> nil) then
  begin
    SetLength(FMainItems, Length(FMainItems) + 1);
    FMainItems[High(FMainItems)] := 'M_RDTHIS';
  end;
  SetLength(FMainItems, Length(FMainItems) + 1);
  FMainItems[High(FMainItems)] := 'M_QUITG';
  { D_DoAdvanceDemo without the demos: Doom 2 shows TITLEPIC for 11 s,
    Doom 1 for 170 tics and then HELP2 too. }
  if AEpisodes > 0 then
  begin
    FPages := ['TITLEPIC', 'CREDIT', 'HELP2'];
    FPageTics := [170, 200, 200];
    FHelp1 := 'HELP1';
    FHelp2 := 'HELP2';
  end else
  begin
    FPages := ['TITLEPIC', 'CREDIT'];
    FPageTics := [35 * 11, 200];
    FHelp1 := 'HELP';
    FHelp2 := '';
  end;
  FPageIndex := 0;
  FPageLeft := FPageTics[0];
  FDirty := true;
  Compose;
end;

procedure TDoomMenuScreen.CustomRequest(const Item: String; const Delta: Integer);
begin
  CustomItem := Item;
  CustomDelta := Delta;
  if Assigned(OnAction) then OnAction(maCustom);
end;

procedure TDoomMenuScreen.CustomChange(const Item: String; const Delta: Integer);
begin
  if Item = 'T:GAME' then
    CustomRequest('GAME', Delta)
  else if Item = 'T:PWADS' then
  begin
    { Right adds one (a file dialog), left takes them all off. }
    if Delta < 0 then CustomRequest('CLEAR', 0) else CustomRequest('PWADS', 0);
  end else
  if Item = 'T:RECENT' then
    CustomRequest('RECENT', Delta)
  else if Item = 'T:MAP' then
    CustomRequest('MAP', Delta)
  else if Item = 'T:SKILL' then
  begin
    Skill := (Skill + Delta + 5) mod 5;
    if FSounds <> nil then FSounds.Play('DSSTNMOV');
  end else
  if Item = 'T:RANDOM SEED' then
  begin
    { Left clears it; typing is Enter's. }
    if Delta < 0 then CustomSeed := '';
  end;
  FDirty := true;
  Compose;
end;

procedure TDoomMenuScreen.Refresh;
begin
  FDirty := true;
  Compose;
end;

function TDoomMenuScreen.ItemName: String;
begin
  Result := ItemPatch(FPage, FItemOn[FPage]);
end;

function TDoomMenuScreen.Selectable(const Item: Integer): Boolean;
begin
  Result := (Item >= 0) and (Item < ItemCount(FPage)) and
    ((FPage in [mpLoad, mpSave]) or (ItemPatch(FPage, Item) <> ''));
end;

{ The Video page's frame rate choices (GameSettings.FrameCaps: 0 = no cap). }
function NextCap(const Cap, Steps: Integer): Integer;
const
  Caps: array [0..4] of Integer = (35, 60, 120, 144, 0);
var
  I: Integer;
begin
  I := 0;
  while (I < Length(Caps)) and (Caps[I] <> Cap) do Inc(I);
  if I = Length(Caps) then I := 2;
  Result := Caps[((I + Steps) mod Length(Caps) + Length(Caps)) mod Length(Caps)];
end;

{ The sliders' routines (M_SfxVol, M_MusicVol, M_ChangeSensitivity) and
  M_ChangeMessages. }
procedure TDoomMenuScreen.ChangeSlider(const Delta: Integer);
var
  Item: String;
begin
  Item := ItemName;
  if FPage = mpCustom then
  begin
    CustomChange(Item, Delta);
    Exit;
  end;
  if FPage = mpPwads then
  begin
    { Left / right: the PWAD earlier or later in the load order. }
    if FItemOn[mpPwads] < CustomPwadNames.Count then
    begin
      CustomIndex := FItemOn[mpPwads];
      CustomRequest('PWADMOVE', Delta);
    end;
    Exit;
  end;
  if Item = 'M_SFXVOL' then
    SfxVolume := Max(0, Min(15, SfxVolume + Delta))
  else if Item = 'M_MUSVOL' then
    MusicVolume := Max(0, Min(15, MusicVolume + Delta))
  else if Item = 'M_MSENS' then
    MouseSensitivity := Max(0, Min(9, MouseSensitivity + Delta))
  else if Item = 'M_MESSG' then
    MessagesOn := not MessagesOn
  else if Item = 'T:CAPTIONS' then
    CaptionsOn := not CaptionsOn
  else if Item = 'T:CHANNELS' then
    SoundChannels := Max(1, Min(32, SoundChannels + Delta))
  else if Item = 'T:PITCH SHIFT' then
    PitchShiftOn := not PitchShiftOn
  else if Item = 'T:STEREO' then
    StereoMode := (StereoMode + Delta + 3) mod 3
  else if Item = 'T:BRIGHTNESS' then
    Gamma := Max(0, Min(4, Gamma + Delta))
  else if Item = 'T:FIELD OF VIEW' then
    VideoFieldOfView := Max(60, Min(120, VideoFieldOfView + 5 * Delta))
  else if Item = 'T:UI SCALE' then
    VideoUiScale := Max(50, Min(200, VideoUiScale + 10 * Delta))
  else if Item = 'T:RESOLUTION' then
    VideoRenderScale := Max(25, Min(100, VideoRenderScale + 25 * Delta))
  else if Item = 'T:FULLSCREEN' then
    VideoFullscreen := not VideoFullscreen
  else if Item = 'T:V-SYNC' then
    VideoVSync := not VideoVSync
  else if Item = 'T:DYNAMIC LIGHTS' then
    VideoDynamicLights := not VideoDynamicLights
  else if Item = 'T:LIGHT MODE' then
    VideoSmoothLight := not VideoSmoothLight
  else if Item = 'T:SCREEN WIPE' then
    VideoWipe := (VideoWipe + Delta + 4 * Length(WipeNames)) mod Length(WipeNames)
  else if Item = 'T:FRAME RATE' then
    VideoFrameCap := NextCap(VideoFrameCap, Delta)
  else
    Exit;
  if FSounds <> nil then FSounds.Play('DSSTNMOV');
  FDirty := true;
  Compose;
  if Assigned(OnAction) then OnAction(maSettings);
end;

{ M_DrawThermo: the left end, Steps middle pieces, the right end, and the
  knob on step Value. }
procedure TDoomMenuScreen.DrawThermo(const Img: TRGBAlphaImage; const X, Y, Steps, Value: Integer);
var
  I: Integer;

  procedure Draw(const PatchName: String; const PX: Integer);
  var
    P: TDoomImage;
  begin
    P := FGraphics.Patch(PatchName);
    if P <> nil then
      BlitDoomImage(Img, P, PX - P.LeftOffset, Y - P.TopOffset);
  end;

begin
  Draw('M_THERML', X);
  for I := 0 to Steps - 1 do
    Draw('M_THERMM', X + 8 + I * 8);
  Draw('M_THERMR', X + 8 + Steps * 8);
  Draw('M_THERMO', X + 8 + Value * 8);
end;

function TDoomMenuScreen.CurrentTitlePage: String;
begin
  if Length(FPages) = 0 then Exit('TITLEPIC');
  Result := FPages[FPageIndex];
end;

procedure TDoomMenuScreen.SetMenuActive(const Value: Boolean);
begin
  if FMenuActive = Value then Exit;
  FMenuActive := Value;
  FPrompt := false;
  if Value then FPage := mpMain;
  FDirty := true;
  Compose;
end;

procedure TDoomMenuScreen.SetSlot(const Index: Integer; const Description: String; const SlotName: String);
begin
  if (Index >= Low(FSlots)) and (Index <= High(FSlots)) then
  begin
    FSlots[Index] := Description;
    if SlotName <> '' then FSlotNames[Index] := SlotName else FSlotNames[Index] := Description;
  end;
  FDirty := true;
end;

function TDoomMenuScreen.ItemCount(const Page: TDoomMenuPage): Integer;
begin
  case Page of
    mpMain: Result := Length(FMainItems);
    mpReadThis1, mpReadThis2: Result := 1;
    mpOptions: Result := 8;
    mpSound: Result := 8;
    mpVideo: Result := {$ifdef WASI} 9 {$else} 10 {$endif};
    mpCustom: Result := 9;
    mpPwads: Result := CustomPwadNames.Count + 2;
    mpStored: Result := Max(1, StoredNames.Count);
    mpEpisode: Result := Max(1, FEpisodes);
    mpSkill: Result := 5;
    mpLoad, mpSave: Result := 6;
    else Result := 0;
  end;
end;

function TDoomMenuScreen.ItemPatch(const Page: TDoomMenuPage; const Index: Integer): String;
const
  SkillItems: array [0..4] of String = ('M_JKILL', 'M_ROUGH', 'M_HURT', 'M_ULTRA', 'M_NMARE');
  { m_menu.c's OptionsDef without detail and screen size; '' rows are the
    thermometers' (not selectable). }
  OptionItems: array [0..7] of String = ('M_ENDGAM', 'M_MESSG', 'M_MSENS', '', 'M_SVOL', 'T:VIDEO',
    'T:BRIGHTNESS', '');
  SoundItems: array [0..7] of String = ('M_SFXVOL', '', 'M_MUSVOL', '', 'T:CAPTIONS', 'T:CHANNELS',
    'T:PITCH SHIFT', 'T:STEREO');
  { Items named 'T:...' are drawn as text (no patch for them in Doom). }
  {$ifdef WASI}
  VideoItems: array [0..8] of String = ('T:FIELD OF VIEW', '', 'T:UI SCALE', '', 'T:RESOLUTION', '',
    'T:DYNAMIC LIGHTS', 'T:LIGHT MODE', 'T:SCREEN WIPE');
  {$else}
  VideoItems: array [0..9] of String = ('T:FIELD OF VIEW', '', 'T:UI SCALE', '', 'T:FULLSCREEN',
    'T:V-SYNC', 'T:FRAME RATE', 'T:DYNAMIC LIGHTS', 'T:LIGHT MODE', 'T:SCREEN WIPE');
  {$endif}
  CustomItems: array [0..8] of String = ('T:GAME', 'T:PWADS', 'T:RECENT', 'T:MAP', 'T:SKILL',
    'T:RANDOM SEED', '', 'T:START', 'T:EDIT MAP');
begin
  case Page of
    mpMain: Result := FMainItems[Index];
    mpEpisode: Result := FEpisodeItems[Index];
    mpSkill: Result := SkillItems[Index];
    mpOptions: Result := OptionItems[Index];
    mpSound: Result := SoundItems[Index];
    mpVideo: Result := VideoItems[Index];
    mpCustom: Result := CustomItems[Index];
    mpPwads:
      if Index < CustomPwadNames.Count then
        Result := 'T:' + UpperCase(Copy(CustomPwadNames[Index], 1, 24))
      else if Index = CustomPwadNames.Count then
        Result := 'T:ADD PWAD...'
      else
        Result := 'T:STORED FILES...';
    mpStored:
      if Index < StoredNames.Count then
        Result := 'T:' + UpperCase(Copy(StoredNames[Index], 1, 30))
      else
        Result := 'T:NO FILES STORED';
    else Result := '';
  end;
end;

procedure TDoomMenuScreen.PageOrigin(const Page: TDoomMenuPage; out X, Y: Integer);
begin
  { MainDef, EpiDef, NewDef, LoadDef positions from m_menu.c }
  case Page of
    mpMain: begin X := 97; Y := 64; end;
    mpEpisode, mpSkill: begin X := 48; Y := 63; end;
    mpLoad, mpSave: begin X := 80; Y := 54; end;
    mpOptions: begin X := 60; Y := 37; end;
    { Four rows more than Doom's page: 24 higher, the last one clear of
      the status bar. }
    mpSound: begin X := 80; Y := 40; end;
    { Ten rows of VideoRowHeight: the last one stays above the status
      bar. }
    mpVideo: begin X := 60; Y := 28; end;
    mpCustom: begin X := 40; Y := 40; end;
    mpPwads: begin X := 40; Y := 48; end;
    mpStored: begin X := 40; Y := 48; end;
    { m_menu.c puts the Read This! skull off the 320x200 screen. }
    mpReadThis1, mpReadThis2: begin X := 330; Y := 165; end;
  end;
end;

procedure TDoomMenuScreen.SetEditing(const Value: Boolean);
begin
  if FEditing = Value then Exit;
  FEditing := Value;
  if Assigned(FOnEditingChange) then FOnEditingChange(Self);
end;

procedure TDoomMenuScreen.OpenPage(const Page: TDoomMenuPage);
begin
  FPage := Page;
  FPrompt := false;
  SetEditing(false);
  { The skill page starts at the current skill (Hurt me plenty by default). }
  if Page = mpSkill then FItemOn[Page] := Skill;
  FItemOn[Page] := Clamped(FItemOn[Page], 0, ItemCount(Page) - 1);
  FDirty := true;
  Compose;
end;

procedure TDoomMenuScreen.Move(const Delta: Integer);
var
  N: Integer;
begin
  N := ItemCount(FPage);
  { Thermometer rows are not items (status -1 in m_menu.c). }
  repeat
    FItemOn[FPage] := (FItemOn[FPage] + Delta + N) mod N;
  until Selectable(FItemOn[FPage]);
  if FSounds <> nil then FSounds.Play('DSPSTOP');
  FDirty := true;
  Compose;
end;

procedure TDoomMenuScreen.Back;
begin
  if FSounds <> nil then FSounds.Play('DSSWTCHX');
  case FPage of
    mpLoad, mpSave, mpEpisode, mpReadThis1, mpReadThis2, mpOptions:
      if Overlay and (FPage = EntryPage) then
      begin
        if Assigned(OnAction) then OnAction(maClose);
      end else
        OpenPage(mpMain);
    mpSound, mpVideo:
      if Overlay and (FPage = EntryPage) then
      begin
        if Assigned(OnAction) then OnAction(maClose);
      end else
        OpenPage(mpOptions);
    mpSkill, mpCustom:
      if FEpisodes > 0 then OpenPage(mpEpisode) else OpenPage(mpMain);
    mpPwads:
      begin
        OpenPage(mpCustom);
        CustomRequest('OPEN', 0);
      end;
    mpStored:
      CustomRequest('PWADS', 0);
    { M_ClearMenus: Esc on the main menu shows the title pages again, or
      gives the game back. }
    mpMain:
      if Overlay then
      begin
        if Assigned(OnAction) then OnAction(maClose);
      end else
        SetMenuActive(false);
  end;
end;

procedure TDoomMenuScreen.Activate;
var
  Item: Integer;
begin
  Item := FItemOn[FPage];
  if FSounds <> nil then FSounds.Play('DSPISTOL');
  case FPage of
    mpMain:
      if FMainItems[Item] = 'M_NGAME' then
      begin
        if FEpisodes > 0 then OpenPage(mpEpisode) else
        begin
          Episode := 0;
          OpenPage(mpSkill);
        end;
      end else
      if FMainItems[Item] = 'M_OPTION' then
      begin
        if InGame then
          OpenPage(mpOptions)
        else
        if Assigned(OnAction) then OnAction(maOptions);
      end else
      if FMainItems[Item] = 'M_LOADG' then
        OpenPage(mpLoad)
      else if FMainItems[Item] = 'M_SAVEG' then
        OpenPage(mpSave)
      else if FMainItems[Item] = 'M_RDTHIS' then
        OpenPage(mpReadThis1)
      else if FMainItems[Item] = 'M_QUITG' then
        StartQuitPrompt;
    { M_ReadThis / M_ReadThis2 / M_FinishReadThis: any key turns the page. }
    mpReadThis1:
      if (FHelp2 <> '') and (FGraphics.Patch(FHelp2) <> nil) then
        OpenPage(mpReadThis2)
      else
        OpenPage(mpMain);
    mpReadThis2:
      OpenPage(mpMain);
    mpEpisode:
      begin
        Episode := Item + 1;
        if FEpisodeMaps[Item] = CustomEpisodeMap then
        begin
          OpenPage(mpCustom);
          CustomRequest('OPEN', 0);
        end else
          OpenPage(mpSkill);
      end;
    mpPwads:
      if Item < CustomPwadNames.Count then
      begin
        CustomIndex := Item;
        CustomRequest('PWADREMOVE', 0);
      end else
      if Item = CustomPwadNames.Count then
        CustomRequest('PWADADD', 0)
      else
        CustomRequest('STORED', 0);
    mpStored:
      if Item < StoredNames.Count then
      begin
        CustomIndex := Item;
        CustomRequest('STOREDADD', 0);
      end;
    mpCustom:
      if ItemName = 'T:GAME' then
        CustomRequest('OPENIWAD', 0)
      else if ItemName = 'T:PWADS' then
        CustomRequest('PWADS', 0)
      else if ItemName = 'T:RECENT' then
        CustomRequest('RECENT', 1)
      else if ItemName = 'T:START' then
        CustomRequest('START', 0)
      else if ItemName = 'T:EDIT MAP' then
        CustomRequest('EDIT', 0)
      else if ItemName = 'T:RANDOM SEED' then
      begin
        { Type the seed's digits, Enter keeps them (none: no seed). }
        FEditText := CustomSeed;
        SetEditing(true);
        FDirty := true;
        Compose;
      end else
        ChangeSlider(1);
    mpSkill:
      begin
        Skill := Item;
        if Item = 4 then
        begin
          { M_ChooseSkill: Nightmare asks first. }
          if FStrings <> nil then
            StartPrompt(FStrings.Get('NIGHTMARE', NightmarePrompt), maNewGame)
          else
            StartPrompt(NightmarePrompt, maNewGame);
        end else
        if Assigned(OnAction) then OnAction(maNewGame);
      end;
    mpLoad:
      begin
        Slot := Item + 1;
        if (FSlots[Slot] <> '') and Assigned(OnAction) then OnAction(maLoadSlot);
      end;
    mpSave:
      begin
        { M_SaveSelect: edit the slot's name (a new save starts with the
          map, kills and time), Enter saves. }
        Slot := Item + 1;
        if FSlots[Slot] <> '' then FEditText := FSlotNames[Slot] else FEditText := DefaultSaveName;
        FEditText := Copy(UpperCase(FEditText), 1, SaveNameLength);
        SetEditing(true);
        FDirty := true;
        Compose;
      end;
    mpOptions:
      if ItemName = 'M_ENDGAM' then
      begin
        { M_EndGame: ENDGAME asks first. }
        if FStrings <> nil then
          StartPrompt(FStrings.Get('ENDGAME', EndGamePrompt), maEndGame)
        else
          StartPrompt(EndGamePrompt, maEndGame);
      end else
      if ItemName = 'M_MESSG' then
        ChangeSlider(1)
      else if ItemName = 'M_SVOL' then
        OpenPage(mpSound)
      else if ItemName = 'T:VIDEO' then
        OpenPage(mpVideo);
    mpSound:
      if (ItemName = 'T:CAPTIONS') or (ItemName = 'T:CHANNELS') or (ItemName = 'T:PITCH SHIFT') or
         (ItemName = 'T:STEREO') then
        ChangeSlider(1);
    mpVideo:
      if (ItemName = 'T:FULLSCREEN') or (ItemName = 'T:V-SYNC') or (ItemName = 'T:FRAME RATE') or
         (ItemName = 'T:DYNAMIC LIGHTS') or (ItemName = 'T:LIGHT MODE') or (ItemName = 'T:SCREEN WIPE') then
        ChangeSlider(1);
  end;
end;

procedure TDoomMenuScreen.StartPrompt(const Text: String; const Action: TDoomMenuAction);
begin
  FPrompt := true;
  FPromptText := Text;
  FPromptAction := Action;
  FDirty := true;
  Compose;
end;

{ M_QuitDOOM: one of the quit messages plus DOSY, Y quits. }
procedure TDoomMenuScreen.StartQuitPrompt;
var
  Msgs: TStringList;
  I: Integer;
  Key: String;
begin
  Msgs := TStringList.Create;
  try
    if FStrings <> nil then
      for I := 0 to 30 do
      begin
        if I = 0 then Key := 'QUITMSG' else Key := 'QUITMSG' + IntToStr(I);
        if FStrings.Has(Key) then Msgs.Add(FStrings.Get(Key));
      end;
    if Msgs.Count = 0 then Msgs.Add(QuitPrompt);
    if FStrings <> nil then
      StartPrompt(Msgs[Random(Msgs.Count)] + #10#10 + FStrings.Get('DOSY', QuitPromptKey), maQuit)
    else
      StartPrompt(Msgs[Random(Msgs.Count)] + #10#10 + QuitPromptKey, maQuit);
  finally
    FreeAndNil(Msgs);
  end;
end;

function TDoomMenuScreen.HandleKey(const Event: TInputPressRelease): Boolean;
var
  C: Char;
begin
  Result := true;
  if FEditing and (FPage = mpCustom) then
  begin
    { The custom game page's random seed: digits only. }
    if Event.IsKey(keyEnter) then
    begin
      SetEditing(false);
      CustomSeed := FEditText;
    end else
    if Event.IsKey(keyEscape) then
      SetEditing(false)
    else if Event.IsKey(keyBackSpace) then
    begin
      if FEditText <> '' then SetLength(FEditText, Length(FEditText) - 1);
    end else
    if (Length(Event.KeyString) = 1) and (Event.KeyString[1] in ['0'..'9']) and
       (Length(FEditText) < CustomSeedLength) then
      FEditText := FEditText + Event.KeyString[1];
    FDirty := true;
    Compose;
    Exit;
  end;
  if FEditing then
  begin
    { M_Responder with saveStringEnter: type, Backspace, Enter, Esc. }
    if Event.IsKey(keyEnter) then
    begin
      if FEditText <> '' then
      begin
        SetEditing(false);
        SaveName := FEditText;
        FDirty := true;
        if Assigned(OnAction) then OnAction(maSaveSlot);
      end;
    end else
    if Event.IsKey(keyEscape) then
    begin
      SetEditing(false);
      FDirty := true;
      Compose;
    end else
    if Event.IsKey(keyBackSpace) then
    begin
      if FEditText <> '' then SetLength(FEditText, Length(FEditText) - 1);
      FDirty := true;
      Compose;
    end else
    if (Length(Event.KeyString) = 1) and (Event.KeyString[1] >= ' ') and (Event.KeyString[1] <= '~') then
    begin
      C := UpCase(Event.KeyString[1]);
      if Length(FEditText) < SaveNameLength then
      begin
        FEditText := FEditText + C;
        FDirty := true;
        Compose;
      end;
    end;
    Exit;
  end;
  if FPrompt then
  begin
    if Event.IsKey(keyY) or Event.IsKey(keyEnter) then
    begin
      FPrompt := false;
      FDirty := true;
      Compose;
      if Assigned(OnAction) then OnAction(FPromptAction);
    end else
    if Event.IsKey(keyN) or Event.IsKey(keyEscape) or Event.IsKey(keyBackSpace) then
    begin
      FPrompt := false;
      if FSounds <> nil then FSounds.Play('DSSWTCHX');
      FDirty := true;
      Compose;
    end;
    Exit;
  end;
  if Event.IsKey(keyF1) then
  begin
    { Doom's help key works with or without the menu. }
    if not FMenuActive then
    begin
      FMenuActive := true;
      if FSounds <> nil then FSounds.Play('DSSWTCHN');
    end;
    OpenPage(mpReadThis1);
    Exit;
  end;
  if not FMenuActive then
  begin
    { The title pages: any key brings the menu (G_Responder during demos). }
    if Event.EventType <> itKey then Exit(false);
    if FSounds <> nil then FSounds.Play('DSSWTCHN');
    SetMenuActive(true);
    Exit;
  end;
  if (FPage in [mpReadThis1, mpReadThis2]) and not (Event.IsKey(keyEscape) or Event.IsKey(keyBackSpace)) then
  begin
    Activate;
    Exit;
  end;
  if Event.IsKey(keyArrowLeft) or Event.IsKey(keyArrowRight) then
  begin
    if Event.IsKey(keyArrowLeft) then ChangeSlider(-1) else ChangeSlider(1);
    Exit;
  end;
  if Event.IsKey(keyDelete) and (FPage = mpCustom) and (ItemName = 'T:RECENT') then
  begin
    { Forget the recent WAD set shown. }
    if FSounds <> nil then FSounds.Play('DSPISTOL');
    CustomRequest('RECENTFORGET', 0);
    Exit;
  end;
  if Event.IsKey(keyDelete) and (FPage = mpStored) and (FItemOn[mpStored] < StoredNames.Count) then
  begin
    CustomIndex := FItemOn[mpStored];
    if FSounds <> nil then FSounds.Play('DSPISTOL');
    CustomRequest('STOREDFORGET', 0);
    Exit;
  end;
  if Event.IsKey(keyDelete) and (FPage = mpPwads) and (FItemOn[mpPwads] < CustomPwadNames.Count) then
  begin
    CustomIndex := FItemOn[mpPwads];
    if FSounds <> nil then FSounds.Play('DSPISTOL');
    CustomRequest('PWADREMOVE', 0);
    Exit;
  end;
  if Event.IsKey(keyArrowUp) then Move(-1)
  else if Event.IsKey(keyArrowDown) then Move(1)
  else if Event.IsKey(keyEnter) or Event.IsKey(keySpace) then Activate
  else if Event.IsKey(keyEscape) or Event.IsKey(keyBackSpace) then Back
  else Result := false;
end;

function TDoomMenuScreen.DoomPoint(const ScreenPos: TVector2; out DX, DY: Single): Boolean;
var
  R: TFloatRectangle;
begin
  R := RenderRect;
  Result := (R.Width > 0) and (R.Height > 0) and R.Contains(ScreenPos);
  if not Result then Exit;
  DX := (ScreenPos.X - R.Left) / R.Width * 320;
  DY := 200 - (ScreenPos.Y - R.Bottom) / R.Height * 200;
end;

function PageRowHeight(const Page: TDoomMenuPage): Integer;
begin
  if Page = mpVideo then
    Result := VideoRowHeight
  else
    Result := LineHeight;
end;

function TDoomMenuScreen.ItemAt(const DX, DY: Single): Integer;
var
  X, Y: Integer;
begin
  PageOrigin(FPage, X, Y);
  Result := Floor((DY - Y) / PageRowHeight(FPage));
  if (Result < 0) or (Result >= ItemCount(FPage)) or (DX < X + SkullXOff) then
    Result := -1;
end;

function TDoomMenuScreen.Motion(const Event: TInputMotion): Boolean;
var
  DX, DY: Single;
  Item: Integer;
begin
  Result := inherited;
  if Result or FPrompt or not MouseEnabled or not FMenuActive then Exit;
  if FPage in [mpReadThis1, mpReadThis2] then Exit;
  if DoomPoint(Event.Position, DX, DY) then
  begin
    Item := ItemAt(DX, DY);
    if Selectable(Item) and (Item <> FItemOn[FPage]) then
    begin
      FItemOn[FPage] := Item;
      FDirty := true;
      Compose;
    end;
  end;
end;

function TDoomMenuScreen.Press(const Event: TInputPressRelease): Boolean;
var
  DX, DY: Single;
  Item: Integer;
begin
  Result := inherited;
  if Result or not MouseEnabled then Exit;
  { Typing a save name: the mouse waits (Enter / Esc end it); a tap
    asks for the phone's keyboard again (Back may have closed it). }
  if FEditing then
  begin
    if Event.IsMouseButton(buttonLeft) and Assigned(FOnEditingChange) then
      FOnEditingChange(Self);
    Exit(true);
  end;
  if not FMenuActive then
  begin
    if Event.IsMouseButton(buttonLeft) then
    begin
      if FSounds <> nil then FSounds.Play('DSSWTCHN');
      SetMenuActive(true);
      Exit(true);
    end;
    Exit;
  end;
  if Event.IsMouseButton(buttonLeft) and (FPage in [mpReadThis1, mpReadThis2]) then
  begin
    Activate;
    Exit(true);
  end;
  if Event.IsMouseButton(buttonLeft) and DoomPoint(Event.Position, DX, DY) then
  begin
    if FPrompt then Exit(true);
    Item := ItemAt(DX, DY);
    if Selectable(Item) then
    begin
      FItemOn[FPage] := Item;
      Activate;
      Exit(true);
    end;
  end;
  { Over the game, a click beside the items of the first page closes the
    menu (the game takes the mouse back). }
  if Overlay and Event.IsMouseButton(buttonLeft) and (FPage = EntryPage) and not FPrompt then
  begin
    if Assigned(OnAction) then OnAction(maClose);
    Exit(true);
  end;
  if Event.IsMouseButton(buttonRight) then
  begin
    Back;
    Exit(true);
  end;
end;

procedure TDoomMenuScreen.Tic;
var
  Skull: Integer;
begin
  Inc(FTic);
  { D_PageTicker: the next title page when this one's time is up. }
  if Length(FPages) > 0 then
  begin
    Dec(FPageLeft);
    if FPageLeft <= 0 then
    begin
      FPageIndex := (FPageIndex + 1) mod Length(FPages);
      FPageLeft := FPageTics[FPageIndex];
      if FGraphics.Patch(FPages[FPageIndex]) = nil then FPageLeft := 1; { missing: skip }
      FDirty := true;
    end;
  end;
  { The skull blinks every 8 tics. }
  Skull := (FTic div 8) mod 2;
  if Skull <> FLastSkull then
  begin
    FLastSkull := Skull;
    FDirty := true;
  end;
  if FDirty then Compose;
end;

procedure TDoomMenuScreen.Compose;
var
  Img: TRGBAlphaImage;
  X, Y, I, K, LineY: Integer;
  Lines: TStringList;
  Text: String;
  Pix: PVector4Byte;

  { V_DrawPatch: the patch's offsets move it. }
  procedure DrawPatch(const Name: String; const PX, PY: Integer);
  var
    P: TDoomImage;
  begin
    P := FGraphics.Patch(Name);
    if P <> nil then
      BlitDoomImage(Img, P, PX - P.LeftOffset, PY - P.TopOffset);
  end;

begin
  if FGraphics = nil then Exit;
  FDirty := false;
  Img := TRGBAlphaImage.Create(320, 200);
  if Overlay then
    Img.Clear(Vector4Byte(0, 0, 0, 0))
  else
    Img.Clear(Vector4Byte(0, 0, 0, 255));
  if FMenuActive and (FPage in [mpReadThis1, mpReadThis2]) and not FPrompt then
  begin
    { M_DrawReadThis1 / 2: the help page over the whole screen. }
    if FPage = mpReadThis1 then Text := FHelp1 else Text := FHelp2;
    if FGraphics.Patch(Text) <> nil then
      BlitDoomImage(Img, FGraphics.Patch(Text), 0, 0);
    Image := Img;
    Exit;
  end;
  if not Overlay then
  begin
    if FGraphics.Patch(CurrentTitlePage) <> nil then
      BlitDoomImage(Img, FGraphics.Patch(CurrentTitlePage), 0, 0)
    else
      BlitDoomImage(Img, FGraphics.Patch('TITLEPIC'), 0, 0);
  end;
  if not FMenuActive then
  begin
    Image := Img;
    Exit;
  end;
  { Dim the page so the menu reads well over it (Freedoom's TITLEPIC has
    its own logo where M_DOOM goes). }
  if not Overlay then
  begin
    Pix := PVector4Byte(Img.RawPixels);
    for I := 0 to 320 * 200 - 1 do
    begin
      Pix^.X := Pix^.X div 2;
      Pix^.Y := Pix^.Y div 2;
      Pix^.Z := Pix^.Z div 2;
      Inc(Pix);
    end;
  end;
  PageOrigin(FPage, X, Y);

  if FPrompt then
  begin
    { M_StartMessage: only the message, centred line by line, in the HU font. }
    Lines := TStringList.Create;
    try
      Lines.Text := UpperCase(FPromptText);
      LineY := 100 - (Lines.Count * 8) div 2;
      for I := 0 to Lines.Count - 1 do
      begin
        DrawDoomText(FGraphics, Img, 160 - DoomTextWidth(FGraphics, Lines[I]) div 2, LineY, Lines[I]);
        Inc(LineY, 8);
      end;
    finally
      FreeAndNil(Lines);
    end;
    Image := Img;
    Exit;
  end;

  case FPage of
    mpMain:
      DrawPatch('M_DOOM', 94, 2);
    mpEpisode:
      DrawPatch('M_EPISOD', 54, 38);
    mpSkill:
      begin
        DrawPatch('M_NEWG', 96, 14);
        DrawPatch('M_SKILL', 54, 38);
      end;
    mpLoad:
      DrawPatch('M_LOADG', 72, 28);
    mpSave:
      DrawPatch('M_SAVEG', 72, 28);
    mpOptions:
      begin
        DrawPatch('M_OPTTTL', 108, 15);
        { M_DrawOptions: messages on / off, the sensitivity thermometer. }
        if MessagesOn then DrawPatch('M_MSGON', X + 175, Y + LineHeight * 1)
        else DrawPatch('M_MSGOFF', X + 175, Y + LineHeight * 1);
        DrawThermo(Img, X, Y + LineHeight * 3, 10, MouseSensitivity);
        DrawThermo(Img, X, Y + LineHeight * 7, 5, Gamma);
      end;
    mpSound:
      begin
        { M_DrawSound }
        DrawPatch('M_SVOL', 60, 14);
        DrawThermo(Img, X, Y + LineHeight * 1, 16, SfxVolume);
        DrawThermo(Img, X, Y + LineHeight * 3, 16, MusicVolume);
        DrawDoomText(FGraphics, Img, X + 100, Y + LineHeight * 4 + 4, Iff(CaptionsOn, 'ON', 'OFF'));
        DrawDoomText(FGraphics, Img, X + 100, Y + LineHeight * 5 + 4, IntToStr(SoundChannels));
        DrawDoomText(FGraphics, Img, X + 100, Y + LineHeight * 6 + 4, Iff(PitchShiftOn, 'ON', 'OFF'));
        DrawDoomText(FGraphics, Img, X + 100, Y + LineHeight * 7 + 4, StereoNames[Max(0, Min(2, StereoMode))]);
      end;
    mpVideo:
      begin
        { Like M_DrawSound, with the title and the values in the HU font. }
        DrawPatch('M_OPTTTL', 108, 6);
        Text := Format('%d', [VideoFieldOfView]);
        DrawDoomText(FGraphics, Img, X + 175, Y + 4, Text);
        DrawThermo(Img, X, Y + VideoRowHeight * 1, 13, (VideoFieldOfView - 60) div 5);
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 2 + 4, Format('%d%%', [VideoUiScale]));
        DrawThermo(Img, X, Y + VideoRowHeight * 3, 16, (VideoUiScale - 50) div 10);
        {$ifdef WASI}
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 4 + 4, Format('%d%%', [VideoRenderScale]));
        DrawThermo(Img, X, Y + VideoRowHeight * 5, 4, (VideoRenderScale - 25) div 25);
        if VideoDynamicLights then DrawPatch('M_MSGON', X + 175, Y + VideoRowHeight * 6)
        else DrawPatch('M_MSGOFF', X + 175, Y + VideoRowHeight * 6);
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 7 + 4, Iff(VideoSmoothLight, 'SMOOTH', 'DOOM'));
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 8 + 4, WipeNames[VideoWipe mod Length(WipeNames)]);
        {$else}
        if VideoFullscreen then DrawPatch('M_MSGON', X + 175, Y + VideoRowHeight * 4)
        else DrawPatch('M_MSGOFF', X + 175, Y + VideoRowHeight * 4);
        if VideoVSync then DrawPatch('M_MSGON', X + 175, Y + VideoRowHeight * 5)
        else DrawPatch('M_MSGOFF', X + 175, Y + VideoRowHeight * 5);
        if VideoFrameCap > 0 then Text := IntToStr(VideoFrameCap) else Text := 'NONE';
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 6 + 4, Text);
        if VideoDynamicLights then DrawPatch('M_MSGON', X + 175, Y + VideoRowHeight * 7)
        else DrawPatch('M_MSGOFF', X + 175, Y + VideoRowHeight * 7);
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 8 + 4, Iff(VideoSmoothLight, 'SMOOTH', 'DOOM'));
        DrawDoomText(FGraphics, Img, X + 175, Y + VideoRowHeight * 9 + 4, WipeNames[VideoWipe mod Length(WipeNames)]);
        {$endif}
      end;
  end;

  if FPage = mpCustom then
  begin
    { Not in Doom: New Game's title and the values in the HU font. }
    DrawPatch('M_NEWG', 96, 14);
    DrawDoomText(FGraphics, Img, X + 110, Y + 4, UpperCase(CustomGame));
    DrawDoomText(FGraphics, Img, X + 110, Y + LineHeight + 4, UpperCase(CustomPwads));
    DrawDoomText(FGraphics, Img, X + 110, Y + LineHeight * 2 + 4, UpperCase(CustomRecent));
    DrawDoomText(FGraphics, Img, X + 110, Y + LineHeight * 3 + 4, UpperCase(CustomMap));
    DrawDoomText(FGraphics, Img, X + 110, Y + LineHeight * 4 + 4,
      UpperCase(Format('%d: %s', [Skill + 1, SkillNames[Skill]])));
    if FEditing then
      Text := FEditText + '_'
    else if CustomSeed <> '' then
      Text := CustomSeed
    else
      Text := 'NONE';
    DrawDoomText(FGraphics, Img, X + 110, Y + LineHeight * 5 + 4, Text);
  end;
  if FPage = mpPwads then
  begin
    { The PWADs in load order (later ones win), a hint line. }
    DrawDoomText(FGraphics, Img, X, 16, 'PWADS, LOADED TOP TO BOTTOM');
    DrawDoomText(FGraphics, Img, X, 28, 'LEFT / RIGHT: ORDER   ENTER: REMOVE');
  end;
  if FPage = mpStored then
  begin
    { The files kept for the next visit (IndexedDB in the browser). }
    DrawDoomText(FGraphics, Img, X, 16, 'FILES KEPT FOR THE NEXT VISIT');
    DrawDoomText(FGraphics, Img, X, 28, 'ENTER: ADD AS PWAD   DELETE: FORGET');
  end;

  if FPage in [mpLoad, mpSave] then
  begin
    { M_DrawSaveLoadBorder + M_WriteText of each slot. }
    for I := 0 to 5 do
    begin
      LineY := Y + LineHeight * I;
      DrawPatch('M_LSLEFT', X - 8, LineY + 7);
      for K := 0 to 23 do
        DrawPatch('M_LSCNTR', X + K * 8, LineY + 7);
      DrawPatch('M_LSRGHT', X + 24 * 8, LineY + 7);
      if FSlots[I + 1] <> '' then Text := FSlots[I + 1] else Text := 'EMPTY SLOT';
      { The name being typed, with Doom's "_" cursor. }
      if FEditing and (FPage = mpSave) and (Slot = I + 1) then Text := FEditText + '_';
      { SAVESTRINGSIZE: the border holds 24 characters. }
      DrawDoomText(FGraphics, Img, X, LineY, UpperCase(Copy(Text, 1, 24)));
    end;
  end else
    for I := 0 to ItemCount(FPage) - 1 do
      if Copy(ItemPatch(FPage, I), 1, 2) = 'T:' then
        { A text item, the HU font's capitals in the patches' place. }
        DrawDoomText(FGraphics, Img, X, Y + PageRowHeight(FPage) * I + 4, Copy(ItemPatch(FPage, I), 3, MaxInt))
      else if ItemPatch(FPage, I) <> '' then
        DrawPatch(ItemPatch(FPage, I), X, Y + PageRowHeight(FPage) * I);

  { Skull cursor }
  if FLastSkull = 0 then Text := 'M_SKULL1' else Text := 'M_SKULL2';
  DrawPatch(Text, X + SkullXOff, Y + SkullYOff + FItemOn[FPage] * PageRowHeight(FPage));
  Image := Img;
end;

initialization
  RegisterSerializableComponent(TDoomMenuScreen, 'Doom Menu Screen');
end.
