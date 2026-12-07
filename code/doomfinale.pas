{ Doom's finale (f_finale.c): the story text typed over a flat after an
  episode (Doom 1) or after MAP06 / 11 / 20 / 30 and the secret exits
  (Doom 2), then the end picture (CREDIT, VICTORY2, ENDPIC), the bunny
  scroller with "THE END" after E3M8, or Doom 2's cast call after MAP30.
  Texts, flats and cast names come from the WAD's DEHACKED strings
  (TDoomStrings); a text that is missing is skipped. Like the intermission,
  the 320x200 screen is composed into one image each tic.

  A MAPINFO map whose next is "EndSequence, Name" plays the intermission
  Name (DoomMapInfo's TIntermissionDef) after its story text: images,
  text screens, scrollers and fades one after the other, each for its
  Time or until a key, with its music and sound, then its Link; Doom's
  own names (Inter_Pic1..3, Inter_Bunny, Inter_Cast, Inter_Titlescreen)
  play the vanilla endings when no PWAD defines them. The game ends
  after it. }
unit DoomFinale;

interface

uses Classes,
  CastleControls, CastleImages,
  DoomGraphics, DoomSound, DoomMusic, DoomDehacked, DoomMapInfo;

const
  { The WipeRequest of Doom's own melts (story texts, a Wiper without a
    WipeType): the view uses the player's wipe style for it. }
  DefaultWipeRequest = 'Default';

type
  TFinaleStage = (fsText, fsPicture, fsBunny, fsCast, fsSequence, fsDone);
  TCastPhase = (cpWalk, cpAttack, cpDeath);

  TDoomFinale = class(TCastleImageControl)
  strict private
    FGraphics: TDoomGraphics;
    FSounds: TDoomSounds;
    FMusic: TDoomMusic;
    FIsDoom2: Boolean;
    FStage: TFinaleStage;
    FTic: Integer;
    FText, FFlat, FPicture: String;
    FAfterText: TFinaleStage;
    FContinues: Boolean;
    FEndStage: Integer;
    { Cast call }
    FCastIndex: Integer;
    FCastPhase: TCastPhase;
    FCastFrame, FCastFrameTics, FCastWalked: Integer;
    FCastNames: array of String;
    { Intermission sequence }
    FSeqName: String;
    FSeq: TIntermissionDef;
    FSeqIndex, FSeqLinks: Integer;
    { A wipe asked of the view ('' none) and what follows once the view
      has captured the old screen: the next action, or the stage. }
    FWipeRequest: String;
    FAfterWipeStage: TFinaleStage;
    FAfterWipeAction: Boolean;
    procedure RequestWipe(const Kind: String; const Stage: TFinaleStage; const Action: Boolean);
    procedure StartSequence(const SeqName: String);
    procedure NextAction;
    function SeqAction: TIntermissionAction;
    procedure ComposeAction(const Img: TRGBAlphaImage);
    procedure Compose;
    procedure SetStage(const S: TFinaleStage);
    procedure StartCastMember;
    procedure TicCast;
    function CastFrames: String;
    function TextComplete: Boolean;
  public
    constructor Create(AOwner: TComponent); override;
    { Begin the finale after MapName (Secret: left by the secret exit).
      Returns false when this map has no finale. }
    function Start(const AGraphics: TDoomGraphics; const ASounds: TDoomSounds;
      const AMusic: TDoomMusic; const AStrings: TDoomStrings;
      const AIsDoom2: Boolean; const AMapName: String; const Secret: Boolean): Boolean;
    procedure Tic;
    { A key was pressed: finish the typing, go on, or kill the cast member. }
    procedure Accelerate;
    function Done: Boolean;
    property Stage: TFinaleStage read FStage;
    { True when the game goes on to the next map after this finale (Doom 2
      texts before MAP30); false when it ends (back to the title). }
    property Continues: Boolean read FContinues;
    { The intermission playing (fsSequence) and its action. }
    property Sequence: TIntermissionDef read FSeq;
    property SequenceIndex: Integer read FSeqIndex;
    { A wipe the view should start ('' none: Melt, Crossfade, Burn): Doom
      melts from the story text to the picture, the bunny or the cast, and
      an intermission's Wiper names its kind. The finale waits on the old
      screen until WipeStarted. }
    property WipeRequest: String read FWipeRequest;
    { The view captured the old screen: go on. }
    procedure WipeStarted;
  end;

{ Does leaving this map show a finale? Doom 1: E?M8. Doom 2: MAP06, 11, 20,
  30, and MAP15 / MAP31 by their secret exits. }
function HasFinale(const MapName: String; const IsDoom2, Secret: Boolean): Boolean;

{ A PWAD's UMAPINFO decides this map's finale (a story text, or the end
  of the game): it then comes after the intermission in Doom 1 too. }
function MapInfoDecidesFinale(const MapName: String; const Secret: Boolean): Boolean;

implementation

uses SysUtils, Math,
  CastleVectors, CastleUtils, CastleLog,
  DoomHud, DoomFont, DoomThings, CastleComponentSerialize;

const
  TextSpeed = 3;   { tics per character }
  TextWait = 250;  { tics after the text before Doom 1 moves on }

type
  TCastMember = record
    Num: Integer;      { THINGS type, 0 = the player }
    NameKey: String;   { BEX string }
    DefaultName: String;
  end;

const
  Cast: array [0..16] of TCastMember = (
    (Num: 3004; NameKey: 'CC_ZOMBIE'; DefaultName: 'ZOMBIEMAN'),
    (Num: 9; NameKey: 'CC_SHOTGUN'; DefaultName: 'SHOTGUN GUY'),
    (Num: 65; NameKey: 'CC_HEAVY'; DefaultName: 'HEAVY WEAPON DUDE'),
    (Num: 3001; NameKey: 'CC_IMP'; DefaultName: 'IMP'),
    (Num: 3002; NameKey: 'CC_DEMON'; DefaultName: 'DEMON'),
    (Num: 3006; NameKey: 'CC_LOST'; DefaultName: 'LOST SOUL'),
    (Num: 3005; NameKey: 'CC_CACO'; DefaultName: 'CACODEMON'),
    (Num: 69; NameKey: 'CC_HELL'; DefaultName: 'HELL KNIGHT'),
    (Num: 3003; NameKey: 'CC_BARON'; DefaultName: 'BARON OF HELL'),
    (Num: 68; NameKey: 'CC_ARACH'; DefaultName: 'ARACHNOTRON'),
    (Num: 71; NameKey: 'CC_PAIN'; DefaultName: 'PAIN ELEMENTAL'),
    (Num: 66; NameKey: 'CC_REVEN'; DefaultName: 'REVENANT'),
    (Num: 67; NameKey: 'CC_MANCU'; DefaultName: 'MANCUBUS'),
    (Num: 64; NameKey: 'CC_ARCH'; DefaultName: 'ARCH-VILE'),
    (Num: 7; NameKey: 'CC_SPIDER'; DefaultName: 'THE SPIDER MASTERMIND'),
    (Num: 16; NameKey: 'CC_CYBER'; DefaultName: 'THE CYBERDEMON'),
    (Num: 0; NameKey: 'CC_HERO'; DefaultName: 'OUR HERO')
  );

function MapNumbers(const MapName: String; out E, M: Integer): Boolean;
begin
  E := 0;
  M := 0;
  if Copy(MapName, 1, 3) = 'MAP' then
    M := StrToIntDef(Copy(MapName, 4, 2), 0)
  else if (Length(MapName) = 4) and (MapName[1] = 'E') and (MapName[3] = 'M') then
  begin
    E := StrToIntDef(MapName[2], 0);
    M := StrToIntDef(MapName[4], 0);
  end;
  Result := M > 0;
end;

{ UMAPINFO's story text for leaving MapName ("intertextsecret" for the
  secret exit, else "intertext"); False when the entry sets none. }
function MapInfoText(const Info: TMapInfoEntry; const Secret: Boolean; out Text: String): Boolean;
begin
  Text := '';
  Result := false;
  if Info = nil then Exit;
  if Secret and Info.InterTextSecretSet then
  begin
    Text := Info.InterTextSecret;
    Result := true;
  end else
  if Info.InterTextSet then
  begin
    Text := Info.InterText;
    Result := true;
  end;
end;

function MapInfoDecidesFinale(const MapName: String; const Secret: Boolean): Boolean;
var
  Info: TMapInfoEntry;
  Text: String;
begin
  Info := MapInfoFor(MapName);
  Result := (Info <> nil) and (MapInfoText(Info, Secret, Text) or (Info.EndGame = meYes));
end;

function HasFinale(const MapName: String; const IsDoom2, Secret: Boolean): Boolean;
var
  E, M: Integer;
  Info: TMapInfoEntry;
  Text: String;
begin
  Info := MapInfoFor(MapName);
  if MapInfoDecidesFinale(MapName, Secret) then
  begin
    MapInfoText(Info, Secret, Text);
    Exit((Text <> '') or (Info.EndGame = meYes));
  end;
  if (Info <> nil) and (Info.EndGame = meNo) and not IsDoom2 then
    Exit(false); { ExM8 continues to the next map without its text }
  Result := false;
  if not MapNumbers(MapName, E, M) then Exit;
  if IsDoom2 then
    Result := (M in [6, 11, 20, 30]) or ((M in [15, 31]) and Secret)
  else
    Result := (E > 0) and (M = 8);
end;

constructor TDoomFinale.Create(AOwner: TComponent);
begin
  inherited;
  SmoothScaling := false;
  Stretch := true;
  FStage := fsDone;
end;

function TDoomFinale.Start(const AGraphics: TDoomGraphics; const ASounds: TDoomSounds;
  const AMusic: TDoomMusic; const AStrings: TDoomStrings;
  const AIsDoom2: Boolean; const AMapName: String; const Secret: Boolean): Boolean;
const
  Doom1Flats: array [1..4] of String = ('FLOOR4_8', 'SFLR6_1', 'MFLR8_4', 'MFLR8_3');
var
  E, M, I, Key: Integer;
  Info: TMapInfoEntry;
begin
  FWipeRequest := '';
  Result := HasFinale(AMapName, AIsDoom2, Secret);
  if not Result then Exit;
  FGraphics := AGraphics;
  FSounds := ASounds;
  FMusic := AMusic;
  FIsDoom2 := AIsDoom2;
  MapNumbers(AMapName, E, M);
  FText := '';
  FPicture := '';
  SetLength(FCastNames, Length(Cast));
  for I := 0 to High(Cast) do
    FCastNames[I] := UpperCase(AStrings.Get(Cast[I].NameKey, Cast[I].DefaultName));

  Info := MapInfoFor(AMapName);
  if MapInfoDecidesFinale(AMapName, Secret) then
  begin
    { UMAPINFO: its text on its backdrop (a flat) with its music, then
      the end of the game it names (a picture, the bunny, the cast call)
      or the next map. }
    MapInfoText(Info, Secret, FText);
    { A flat, else a patch (UMAPINFO allows both). }
    FFlat := Info.InterBackdrop;
    if (FFlat = '') or ((FGraphics.Flat(FFlat) = nil) and (FGraphics.Patch(FFlat) = nil)) then
    begin
      if AIsDoom2 then FFlat := 'SLIME16' else FFlat := 'FLOOR4_8';
    end;
    if Info.EndGame = meYes then
    begin
      FContinues := false;
      FSeqName := Info.EndSequence;
      if FSeqName <> '' then
        FAfterText := fsSequence
      else if Info.EndCast then
        FAfterText := fsCast
      else if Info.EndBunny then
        FAfterText := fsBunny
      else
      begin
        FAfterText := fsPicture;
        FPicture := Info.EndPic;
        if (FPicture = '') or (FGraphics.Patch(FPicture) = nil) then
        begin
          if FGraphics.Patch('CREDIT') <> nil then FPicture := 'CREDIT' else FPicture := 'HELP2';
        end;
      end;
    end else
    begin
      FContinues := true;
      FAfterText := fsDone;
    end;
    if FMusic <> nil then
    begin
      if (Info.InterMusic <> '') and FMusic.HasLump(Info.InterMusic) then
        FMusic.Play(Info.InterMusic)
      else if AIsDoom2 then
        FMusic.Play('D_READ_M')
      else
        FMusic.Play('D_VICTOR');
    end;
    if FText <> '' then SetStage(fsText) else SetStage(FAfterText);
    Exit;
  end;

  if AIsDoom2 then
  begin
    { F_StartFinale: C1TEXT after MAP06 ... C6TEXT after MAP31's secret exit. }
    case M of
      6: Key := 1;
      11: Key := 2;
      20: Key := 3;
      30: Key := 4;
      15: Key := 5;
      else Key := 6;
    end;
    FText := AStrings.Get(Format('C%dTEXT', [Key]));
    case Key of
      1: FFlat := AStrings.Get('BGFLAT06', 'SLIME16');
      2: FFlat := AStrings.Get('BGFLAT11', 'RROCK14');
      3: FFlat := AStrings.Get('BGFLAT20', 'RROCK07');
      4: FFlat := AStrings.Get('BGFLAT30', 'RROCK17');
      5: FFlat := AStrings.Get('BGFLAT15', 'RROCK13');
      else FFlat := AStrings.Get('BGFLAT31', 'RROCK19');
    end;
    if M = 30 then FAfterText := fsCast else FAfterText := fsDone;
    FContinues := M <> 30;
    if FMusic <> nil then FMusic.Play('D_READ_M');
  end else
  begin
    E := Clamped(E, 1, 4);
    FText := AStrings.Get(Format('E%dTEXT', [E]));
    FFlat := AStrings.Get(Format('BGFLATE%d', [E]), Doom1Flats[E]);
    case E of
      1: if FGraphics.Patch('CREDIT') <> nil then FPicture := 'CREDIT' else FPicture := 'HELP2';
      2: FPicture := 'VICTORY2';
      4: FPicture := 'ENDPIC';
    end;
    if E = 3 then FAfterText := fsBunny else FAfterText := fsPicture;
    FContinues := false;
    if FMusic <> nil then FMusic.Play('D_VICTOR');
  end;
  if FText <> '' then
    SetStage(fsText)
  else
    SetStage(FAfterText);
end;

procedure TDoomFinale.SetStage(const S: TFinaleStage);
begin
  FStage := S;
  FTic := 0;
  FEndStage := -1;
  case S of
    fsBunny:
      if FMusic <> nil then FMusic.Play('D_BUNNY');
    fsCast:
      begin
        if FMusic <> nil then FMusic.Play('D_EVIL');
        FCastIndex := 0;
        StartCastMember;
      end;
    fsSequence:
      begin
        FSeqLinks := 0;
        StartSequence(FSeqName);
        Exit;
      end;
  end;
  if S <> fsDone then Compose;
end;

procedure TDoomFinale.RequestWipe(const Kind: String; const Stage: TFinaleStage; const Action: Boolean);
begin
  { Doom 2's texts before the next map go straight on (G_WorldDone
    melts into the map). }
  if (Stage = fsDone) and not Action then
  begin
    SetStage(fsDone);
    Exit;
  end;
  FWipeRequest := Kind;
  FAfterWipeStage := Stage;
  FAfterWipeAction := Action;
end;

procedure TDoomFinale.WipeStarted;
begin
  if FWipeRequest = '' then Exit;
  FWipeRequest := '';
  if FAfterWipeAction then
    NextAction
  else
    SetStage(FAfterWipeStage);
end;

procedure TDoomFinale.StartSequence(const SeqName: String);
var
  N: String;
begin
  FSeq := IntermissionByName(SeqName);
  Inc(FSeqLinks);
  if (FSeq = nil) or (FSeqLinks > 32) then
  begin
    FSeq := nil;
    { Doom's own intermissions (zdoom.pk3's doomcommon), when no PWAD
      defines them. }
    N := UpperCase(SeqName);
    WritelnLog('Finale', 'Intermission %s: the vanilla ending', [SeqName]);
    if N = 'INTER_TITLESCREEN' then SetStage(fsDone)
    else if N = 'INTER_BUNNY' then SetStage(fsBunny)
    else if N = 'INTER_CAST' then SetStage(fsCast)
    else
    begin
      if N = 'INTER_PIC2' then FPicture := 'VICTORY2'
      else if N = 'INTER_PIC3' then FPicture := 'ENDPIC'
      else if FGraphics.Patch('CREDIT') <> nil then FPicture := 'CREDIT'
      else FPicture := 'HELP2';
      if (N <> 'INTER_PIC1') and (N <> 'INTER_PIC2') and (N <> 'INTER_PIC3') then
        WritelnWarning('Finale', 'No intermission %s, showing %s', [SeqName, FPicture]);
      SetStage(fsPicture);
    end;
    Exit;
  end;
  FStage := fsSequence;
  FSeqIndex := -1;
  NextAction;
end;

function TDoomFinale.SeqAction: TIntermissionAction;
begin
  Result := FSeq.Actions[FSeqIndex];
end;

{ The next action of the intermission, else its link, else the end. }
procedure TDoomFinale.NextAction;
const
  KindNames: array [TIntermissionKind] of String = ('image', 'scroller', 'text screen', 'fader',
    'wiper', 'title', 'cast');
var
  A: TIntermissionAction;
begin
  while true do
  begin
    Inc(FSeqIndex);
    FTic := 0;
    if FSeqIndex > High(FSeq.Actions) then
    begin
      if FSeq.Link <> '' then
      begin
        WritelnLog('Finale', 'Intermission %s links to %s', [FSeq.Name, FSeq.Link]);
        StartSequence(FSeq.Link);
      end else
        SetStage(fsDone);
      Exit;
    end;
    A := SeqAction;
    if A.Kind = ikWiper then
      WritelnLog('Finale', 'Intermission %s, action %d: wiper %s', [FSeq.Name, FSeqIndex + 1, A.WipeType])
    else
      WritelnLog('Finale', 'Intermission %s, action %d: %s %s, %d tics', [FSeq.Name, FSeqIndex + 1,
        KindNames[A.Kind], A.Background, A.Duration]);
    if (A.Music <> '') and (FMusic <> nil) and FMusic.HasLump(A.Music) then FMusic.Play(A.Music);
    if (A.Sound <> '') and (FSounds <> nil) then FSounds.Play(A.Sound);
    case A.Kind of
      ikGotoTitle:
        begin
          SetStage(fsDone);
          Exit;
        end;
      ikCast:
        begin
          { Doom's cast call, which loops until the player leaves. }
          SetStage(fsCast);
          Exit;
        end;
      ikWiper:
        begin
          { The view captures this screen, then the next action comes. }
          if A.WipeType <> '' then RequestWipe(A.WipeType, fsSequence, true)
          else RequestWipe(DefaultWipeRequest, fsSequence, true);
          Exit;
        end;
    end;
    Compose;
    Exit;
  end;
end;

function TDoomFinale.TextComplete: Boolean;
begin
  Result := (FTic - 10) div TextSpeed >= Length(FText);
end;

function TDoomFinale.CastFrames: String;
var
  Info: PThingInfo;
begin
  Result := '';
  if Cast[FCastIndex].Num = 0 then
  begin
    { The player: walking, firing, dying (S_PLAY_RUN, S_PLAY_ATK, S_PLAY_DIE). }
    case FCastPhase of
      cpWalk: Result := 'ABCD';
      cpAttack: Result := 'EF';
      cpDeath: Result := 'HIJKLMN';
    end;
    Exit;
  end;
  Info := FindThingInfo(Cast[FCastIndex].Num);
  if Info = nil then Exit;
  case FCastPhase of
    cpWalk: Result := Info^.MoveFrames;
    cpAttack: Result := Info^.AttackFrames;
    cpDeath: Result := Info^.DeathFrames;
  end;
  if Result = '' then Result := Info^.IdleFrames;
end;

procedure TDoomFinale.StartCastMember;
var
  Info: PThingInfo;
begin
  FCastPhase := cpWalk;
  FCastFrame := 1;
  FCastFrameTics := 6;
  FCastWalked := 0;
  Info := FindThingInfo(Cast[FCastIndex].Num);
  if (Info <> nil) and (Cast[FCastIndex].Num <> 0) and (Info^.SeeSound <> '') and (FSounds <> nil) then
    FSounds.Play(Info^.SeeSound);
end;

{ F_CastTicker: walk, now and then attack, and after a key the death frames,
  then the next member (the list loops). }
procedure TDoomFinale.TicCast;
var
  Frames: String;
  Info: PThingInfo;
begin
  Dec(FCastFrameTics);
  if FCastFrameTics > 0 then Exit;
  Frames := CastFrames;
  Inc(FCastFrame);
  case FCastPhase of
    cpWalk:
      begin
        FCastFrameTics := 6;
        if FCastFrame > Length(Frames) then FCastFrame := 1;
        Inc(FCastWalked);
        if FCastWalked >= 12 then
        begin
          { castattacking: show the attack once. }
          FCastPhase := cpAttack;
          FCastFrame := 1;
          FCastFrameTics := 8;
          Info := FindThingInfo(Cast[FCastIndex].Num);
          if FSounds <> nil then
          begin
            if Cast[FCastIndex].Num = 0 then
              FSounds.Play('DSDSHTGN')
            else if (Info <> nil) and (Info^.AttackSound <> '') then
              FSounds.Play(Info^.AttackSound);
          end;
        end;
      end;
    cpAttack:
      begin
        FCastFrameTics := 8;
        if FCastFrame > Length(Frames) then
        begin
          FCastPhase := cpWalk;
          FCastFrame := 1;
          FCastFrameTics := 6;
          FCastWalked := 0;
        end;
      end;
    cpDeath:
      begin
        FCastFrameTics := 6;
        if FCastFrame > Length(Frames) then
        begin
          { Hold the last frame a moment, then the next member. }
          if FCastFrame > Length(Frames) + 3 then
          begin
            FCastIndex := (FCastIndex + 1) mod Length(Cast);
            StartCastMember;
          end;
        end;
      end;
  end;
end;

procedure TDoomFinale.Tic;
begin
  if (FStage = fsDone) or (FWipeRequest <> '') then Exit;
  Inc(FTic);
  case FStage of
    fsText:
      { Doom 1 moves on by itself; Doom 2 waits for a key. }
      if (not FIsDoom2) and TextComplete and (FTic - 10 > Length(FText) * TextSpeed + TextWait) then
      begin
        RequestWipe(DefaultWipeRequest, FAfterText, false);
        Exit;
      end;
    fsCast:
      TicCast;
    fsSequence:
      if (SeqAction.Duration > 0) and (FTic >= SeqAction.Duration) then
      begin
        NextAction;
        Exit;
      end;
  end;
  Compose;
end;

procedure TDoomFinale.Accelerate;
var
  Info: PThingInfo;
begin
  { Waiting for the view to capture the screen for a wipe. }
  if FWipeRequest <> '' then Exit;
  case FStage of
    fsText:
      if not TextComplete then
        FTic := 10 + Length(FText) * TextSpeed
      else if FWipeRequest = '' then
        RequestWipe(DefaultWipeRequest, FAfterText, false);
    fsPicture, fsBunny:
      SetStage(fsDone);
    fsSequence:
      begin
        { A typing text completes first. }
        if (SeqAction.Kind = ikTextScreen) and (SeqAction.TextSpeed > 0) and
           (FTic div SeqAction.TextSpeed < Length(SeqAction.Text)) then
          FTic := Length(SeqAction.Text) * SeqAction.TextSpeed
        else
        begin
          NextAction;
          Exit;
        end;
      end;
    fsCast:
      if FCastPhase <> cpDeath then
      begin
        { F_CastResponder: the member dies. }
        FCastPhase := cpDeath;
        FCastFrame := 1;
        FCastFrameTics := 6;
        if FSounds <> nil then
        begin
          Info := FindThingInfo(Cast[FCastIndex].Num);
          if Cast[FCastIndex].Num = 0 then
            FSounds.Play('DSPLDETH')
          else if (Info <> nil) and (Info^.DeathSound <> '') then
            FSounds.Play(Info^.DeathSound);
        end;
      end;
  end;
  if FStage <> fsDone then Compose;
end;

function TDoomFinale.Done: Boolean;
begin
  Result := FStage = fsDone;
end;

procedure TDoomFinale.ComposeAction(const Img: TRGBAlphaImage);
var
  A: TIntermissionAction;
  F: TDoomImage;
  X, Y, I, Count, DX, DY: Integer;
  P: Single;
  Lines: TStringList;
  Ptr: PVector4Byte;

  { A background: a patch at the top left (its offsets kept), or a flat
    tiled over the screen. }
  procedure DrawBackground(const Name: String; const Flat: Boolean; const OX, OY: Integer);
  var
    BX, BY: Integer;
    B: TDoomImage;
  begin
    if Name = '' then Exit;
    B := nil;
    if Flat then B := FGraphics.Flat(Name);
    if B <> nil then
    begin
      for BY := 0 to 200 div 64 do
        for BX := 0 to 320 div 64 do
          BlitDoomImage(Img, B, OX + BX * 64, OY + BY * 64);
      Exit;
    end;
    B := FGraphics.Patch(Name);
    if B = nil then B := FGraphics.Flat(Name);
    if B <> nil then
      BlitDoomImage(Img, B, OX - B.LeftOffset, OY - B.TopOffset);
  end;

begin
  A := SeqAction;
  if A.Kind = ikScroller then
  begin
    { Background leaves in the scroll direction, Background2 follows. }
    if A.ScrollTime > 0 then
      P := Clamped((FTic - A.InitialDelay) / A.ScrollTime, 0, 1)
    else if FTic >= A.InitialDelay then
      P := 1
    else
      P := 0;
    DX := 0;
    DY := 0;
    case A.ScrollDirection of
      sdLeft: DX := -Round(320 * P);
      sdRight: DX := Round(320 * P);
      sdUp: DY := -Round(200 * P);
      sdDown: DY := Round(200 * P);
    end;
    DrawBackground(A.Background, A.BackgroundFlat, DX, DY);
    case A.ScrollDirection of
      sdLeft: DrawBackground(A.Background2, A.BackgroundFlat, DX + 320, 0);
      sdRight: DrawBackground(A.Background2, A.BackgroundFlat, DX - 320, 0);
      sdUp: DrawBackground(A.Background2, A.BackgroundFlat, 0, DY + 200);
      sdDown: DrawBackground(A.Background2, A.BackgroundFlat, 0, DY - 200);
    end;
  end else
    DrawBackground(A.Background, A.BackgroundFlat, 0, 0);
  for I := 0 to High(A.Draws) do
  begin
    F := FGraphics.Patch(A.Draws[I].Patch);
    if F <> nil then
      BlitDoomImage(Img, F, A.Draws[I].X - F.LeftOffset, A.Draws[I].Y - F.TopOffset);
  end;
  if A.Kind = ikTextScreen then
  begin
    if A.TextSpeed > 0 then Count := FTic div A.TextSpeed else Count := Length(A.Text);
    Lines := TStringList.Create;
    try
      Lines.Text := Copy(A.Text, 1, Count);
      Y := A.TextY;
      for I := 0 to Lines.Count - 1 do
      begin
        DrawDoomText(FGraphics, Img, A.TextX, Y, Lines[I]);
        Inc(Y, 11);
      end;
    finally
      FreeAndNil(Lines);
    end;
  end;
  if A.Kind = ikFader then
  begin
    { From black (FadeIn) or to black over the action's time. }
    if A.Duration > 0 then P := Clamped(FTic / A.Duration, 0, 1) else P := 1;
    if not A.FadeIn then P := 1 - P;
    Ptr := Img.Pixels;
    for X := 0 to Img.Width * Img.Height - 1 do
    begin
      Ptr^.X := Round(Ptr^.X * P);
      Ptr^.Y := Round(Ptr^.Y * P);
      Ptr^.Z := Round(Ptr^.Z * P);
      Inc(Ptr);
    end;
  end;
end;

procedure TDoomFinale.Compose;
var
  Img: TRGBAlphaImage;
  F, P: TDoomImage;
  X, Y, I, Count, Scrolled, S: Integer;
  Lines: TStringList;
  Line, CastName, Frames: String;
  Mirror: Boolean;

  procedure DrawPatch(const Patch: TDoomImage; const PX, PY: Integer);
  begin
    if Patch <> nil then
      BlitDoomImage(Img, Patch, PX - Patch.LeftOffset, PY - Patch.TopOffset);
  end;

begin
  if FGraphics = nil then Exit;
  Img := TRGBAlphaImage.Create(320, 200);
  Img.Clear(Vector4Byte(0, 0, 0, 255));
  case FStage of
    fsText:
      begin
        { F_TextWrite: the flat tiled, the text typed from (10, 10). }
        F := FGraphics.Flat(FFlat);
        if F <> nil then
        begin
          for Y := 0 to 200 div 64 do
            for X := 0 to 320 div 64 do
              BlitDoomImage(Img, F, X * 64, Y * 64);
        end else
          DrawPatch(FGraphics.Patch(FFlat), 0, 0);
        Count := Max(0, (FTic - 10) div TextSpeed);
        Lines := TStringList.Create;
        try
          Lines.Text := Copy(FText, 1, Count);
          Y := 10;
          for I := 0 to Lines.Count - 1 do
          begin
            Line := Lines[I];
            DrawDoomText(FGraphics, Img, 10, Y, Line);
            Inc(Y, 11);
          end;
        finally
          FreeAndNil(Lines);
        end;
      end;
    fsPicture:
      DrawPatch(FGraphics.Patch(FPicture), 0, 0);
    fsSequence:
      ComposeAction(Img);
    fsBunny:
      begin
        { F_BunnyScroll: PFUB2 slides left to reveal PFUB1, then THE END. }
        Scrolled := Clamped(320 - (FTic - 230) div 2, 0, 320);
        BlitDoomImage(Img, FGraphics.Patch('PFUB2'), -Scrolled, 0);
        BlitDoomImage(Img, FGraphics.Patch('PFUB1'), 320 - Scrolled, 0);
        if FTic >= 1130 then
        begin
          if FTic < 1180 then S := 0 else S := Min(6, (FTic - 1180) div 5);
          if S <> FEndStage then
          begin
            FEndStage := S;
            if FSounds <> nil then FSounds.Play('DSPISTOL');
          end;
          DrawPatch(FGraphics.Patch(Format('END%d', [S])), (320 - 13 * 8) div 2, (200 - 8 * 8) div 2);
        end;
      end;
    fsCast:
      begin
        DrawPatch(FGraphics.Patch('BOSSBACK'), 0, 0);
        Frames := CastFrames;
        if Frames <> '' then
        begin
          I := Min(FCastFrame, Length(Frames));
          if Cast[FCastIndex].Num = 0 then Line := 'PLAY'
          else Line := FindThingInfo(Cast[FCastIndex].Num)^.Sprite;
          P := FGraphics.Sprite(Line, Frames[I], 1, Mirror);
          DrawPatch(P, 160, 170);
        end;
        CastName := FCastNames[FCastIndex];
        DrawDoomText(FGraphics, Img, 160 - DoomTextWidth(FGraphics, CastName) div 2, 180, CastName);
      end;
  end;
  Image := Img;
end;

initialization
  RegisterSerializableComponent(TDoomFinale, 'Doom Finale');
end.
