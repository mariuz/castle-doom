{ Doom's screen melt (f_wipe.c wipe_initMelt / wipe_doMelt): the old screen
  is rendered into a GPU texture (TDrawableImage) and drawn on top of the new
  one in 160 columns
  that slide down, each starting after a small random delay that differs by
  at most one tic from its neighbour. Columns move 1, 2, 3... pixels per tic
  for the first 16 lines, then 8 (on Doom's 200-line grid), so the whole
  melt takes about 30 tics.

  ZDoom's other wipes (MAPINFO intermissions' Wiper): a crossfade (the old
  screen fades out over 32 tics) and a burn, here a dissolve of the old
  screen in 32 x 20 cells, each gone at its own random tic within 40. }
unit DoomWipe;

interface

uses Classes,
  CastleUIControls, CastleGLImages, CastleImages;

type
  TWipeKind = (wkMelt, wkCrossfade, wkBurn);

  TDoomWipe = class(TCastleUserInterface)
  strict private
    FImage: TDrawableImage;
    FY: array [0..159] of Integer;
    FActive: Boolean;
    FKind: TWipeKind;
    FTic: Integer;
    { Burn: the tic each cell of the old screen goes. }
    FCellTic: array [0..31, 0..19] of Integer;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Begin melting (or another kind) this picture of the old screen (the
      wipe owns it). }
    procedure Start(const OldScreen: TDrawableImage; const Kind: TWipeKind = wkMelt);
    procedure Stop;
    { Advance one Doom tic. }
    procedure Tic;
    procedure Render; override;
    property Active: Boolean read FActive;
    property Kind: TWipeKind read FKind;
  end;

{ ZDoom's WipeType names: Melt, Crossfade (also Fade), Burn; anything else
  is the melt. }
function WipeKindOf(const Name: String): TWipeKind;

implementation

uses SysUtils, Math,
  CastleRectangles, CastleLog, CastleComponentSerialize, CastleVectors;

const
  WipeHeight = 200;
  CrossfadeTics = 32;
  BurnTics = 40;
  KindNames: array [TWipeKind] of String = ('Melt', 'Crossfade', 'Burn');

function WipeKindOf(const Name: String): TWipeKind;
begin
  if SameText(Name, 'Crossfade') or SameText(Name, 'Fade') then Result := wkCrossfade
  else if SameText(Name, 'Burn') then Result := wkBurn
  else Result := wkMelt;
end;

constructor TDoomWipe.Create(AOwner: TComponent);
begin
  inherited;
  FullSize := true;
end;

destructor TDoomWipe.Destroy;
begin
  FreeAndNil(FImage);
  inherited;
end;

procedure TDoomWipe.Start(const OldScreen: TDrawableImage; const Kind: TWipeKind);
var
  I, J: Integer;
begin
  FreeAndNil(FImage);
  if OldScreen = nil then Exit;
  FImage := OldScreen;
  FKind := Kind;
  FTic := 0;
  if Kind <> wkMelt then
  begin
    if Kind = wkBurn then
      for I := 0 to High(FCellTic) do
        for J := 0 to High(FCellTic[I]) do
          FCellTic[I, J] := 1 + Random(BurnTics);
    FActive := true;
    Exists := true;
    WritelnLog('Wipe', '%s started (%d x %d)', [KindNames[Kind], OldScreen.Width, OldScreen.Height]);
    Exit;
  end;
  { wipe_initMelt }
  FY[0] := -Random(16);
  for I := 1 to High(FY) do
  begin
    FY[I] := FY[I - 1] + Random(3) - 1;
    if FY[I] > 0 then FY[I] := 0
    else if FY[I] = -16 then FY[I] := -15;
  end;
  FActive := true;
  Exists := true;
  WritelnLog('Wipe', 'Melt started (%d x %d)', [OldScreen.Width, OldScreen.Height]);
end;

procedure TDoomWipe.Stop;
begin
  FActive := false;
  Exists := false;
  FreeAndNil(FImage);
end;

procedure TDoomWipe.Tic;
var
  I, DY: Integer;
  Done: Boolean;
begin
  if not FActive then Exit;
  if FKind <> wkMelt then
  begin
    Inc(FTic);
    if ((FKind = wkCrossfade) and (FTic >= CrossfadeTics)) or ((FKind = wkBurn) and (FTic >= BurnTics)) then
    begin
      WritelnLog('Wipe', '%s done', [KindNames[FKind]]);
      Stop;
    end;
    Exit;
  end;
  Done := true;
  for I := 0 to High(FY) do
    if FY[I] < 0 then
    begin
      Inc(FY[I]);
      Done := false;
    end else
    if FY[I] < WipeHeight then
    begin
      if FY[I] < 16 then DY := FY[I] + 1 else DY := 8;
      if FY[I] + DY >= WipeHeight then DY := WipeHeight - FY[I];
      Inc(FY[I], DY);
      Done := false;
    end;
  if Done then
  begin
    WritelnLog('Wipe', 'Melt done');
    Stop;
  end;
end;

procedure TDoomWipe.Render;
var
  R: TFloatRectangle;
  I, J: Integer;
  ColW, ImgColW, Y: Single;
begin
  inherited;
  if (not FActive) or (FImage = nil) then Exit;
  R := RenderRect;
  if FKind = wkCrossfade then
  begin
    FImage.Alpha := acBlending;
    FImage.Color := Vector4(1, 1, 1, 1 - FTic / CrossfadeTics);
    FImage.Draw(R);
    Exit;
  end;
  if FKind = wkBurn then
  begin
    { The cells still standing. }
    ColW := R.Width / Length(FCellTic);
    ImgColW := FImage.Width / Length(FCellTic);
    for I := 0 to High(FCellTic) do
      for J := 0 to High(FCellTic[I]) do
        if FCellTic[I, J] > FTic then
          FImage.Draw(
            FloatRectangle(R.Left + I * ColW, R.Bottom + J * R.Height / 20, ColW + 1, R.Height / 20 + 1),
            FloatRectangle(I * ImgColW, J * FImage.Height / 20, ImgColW, FImage.Height / 20));
    Exit;
  end;
  ColW := R.Width / Length(FY);
  ImgColW := FImage.Width / Length(FY);
  for I := 0 to High(FY) do
  begin
    if FY[I] >= WipeHeight then Continue;
    Y := Max(0, FY[I]) * R.Height / WipeHeight;
    { The column of the old screen, shifted down by Y (the part below the
      window is simply not visible). }
    FImage.Draw(
      FloatRectangle(R.Left + I * ColW, R.Bottom - Y, ColW + 1, R.Height),
      FloatRectangle(I * ImgColW, 0, ImgColW, FImage.Height));
  end;
end;

initialization
  RegisterSerializableComponent(TDoomWipe, 'Doom Screen Melt');
end.
