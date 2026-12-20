{
  Demo 528 - the query rewrite desk (Lazarus/FPC, Chinese UI).

  503 searches a built index with a sentence the way the reader wrote it.  This
  desk asks the next question: what happens before search runs?  A customer says
  "我刚退的钱啥时候能回到卡里"; the knowledge base says "退款到账时间".  Four
  stages stand between the two:
    original  the sentence as typed (wide punctuation, spaces and all)
    norm      Z.NLP.Normalize: width, spaces, punctuation, units
    phrase    a spoken-to-canonical table, "退的钱 -> 退款"
    expand    the synonyms the article actually uses, "退款 -> 退货"
  Each query is searched twice, once with the original and once with the expanded
  text; the desk prints where the expected article landed each time.

  The window is deliberately a comparison, not a list: left column is the twelve
  questions with two rank badges, right column is the rewrite chain and the top
  three hits before and after, aligned so a reader can compare without moving the
  eyes.  Everything is painted by three graphic controls (no grid, no window
  handles), so the desk has no scroll state to break.

  Lazarus/FPC port notes
  ----------------------
  The three views are TGraphicControl descendants and are streamed by name from
  the .lfm, so they must be registered in the initialization section.  Text is
  drawn with TTextStyle (EndEllipsis / WordBreak) instead of Win32 DrawText, which
  keeps the UTF-8 strings intact and works on any widget set.
}

unit _528_RewriteForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  LCLType, LCLIntf, _528_RewriteCore, NLPDemo.Kit;

const
  WIN_W = 1240;
  WIN_H = 720;

  { A borderless-looking window still wants OS moves: the header hands the click
    to the caption bar.  LCL keeps these out of scope, so name them here. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  { Left card geometry.  RowH is the height of one query row; the two badges are
    22 px so a rank of 3 needs no smaller font than a rank of 10 would. }
  ROW_H = 36;
  HEAD_H = 24;

  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_ACCENT = TColor($009E5A00);
  C_ACCENT2 = TColor($00C07000);
  C_GREEN = TColor($00006000);
  C_AMBER = TColor($00005080);
  C_SOFT = TColor($00F7F7F7);

type
  TQuerySelectEvent = procedure(Sender: TObject; const Index: Integer) of object;

  { The twelve questions.  A graphic control, not a grid: a grid would give the
    rows a window handle each and a scroll position to keep in sync with the
    selection; this control has neither. }
  TQueryRows = class(TGraphicControl)
  private
    FTexts: TStringList;
    FRankL: array of Integer;
    FRankR: array of Integer;
    FSel: Integer;
    FOnSelect: TQuerySelectEvent;
    function GetRowCount: Integer;
    { Row height follows the control so all twelve questions stay visible when the
      window is short.  Paint and hit testing share it, otherwise a click would
      select the neighbour of the row under the pointer. }
    function RowHeight_: Integer;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetRows(const ATexts: TStrings; const AL, AR: array of Integer);
    property Sel: Integer read FSel write FSel;
    property OnSelect: TQuerySelectEvent read FOnSelect write FOnSelect;
    property RowCount: Integer read GetRowCount;
  end;

  { The four stages of one query, side by side with arrows. }
  TChainView = class(TGraphicControl)
  private
    FStage: TRewriteStage;
    FHasData: Boolean;
  protected
    procedure Paint; override;
  public
    procedure SetStage(const S: TRewriteStage);
  end;

  { Top three before and top three after, in two columns. }
  THitInfo = record
    Title: string;
    Score: Double;
    IsExpected: Boolean;
  end;
  THitInfoArray = array of THitInfo;

  THitsView = class(TGraphicControl)
  private
    FBefore: THitInfoArray;
    FAfter: THitInfoArray;
    procedure PaintColumn(const X, W: Integer; const Infos: THitInfoArray;
      const Caption: string; const AfterSide: Boolean;
      const HeadH, RowH: Integer);
  protected
    procedure Paint; override;
  public
    procedure SetHits(const ABefore, AAfter: THitInfoArray);
  end;

  TRewriteForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSub: TLabel;
    FHeaderStat: TLabel;
    FClose: TButton;

    FCommand: TPanel;
    FLoadButton: TButton;
    FRewriteButton: TButton;
    FCompareButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FCommandHint: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FQueryRows: TQueryRows;

    FChainCard: TPanel;
    FChainTitle: TLabel;
    FChain: TChainView;

    FHitCard: TPanel;
    FHitTitle: TLabel;
    FHits: THitsView;

    FVerdictCard: TPanel;
    FVerdictTitle: TLabel;
    FVerdict: TLabel;

    FSummary: TLabel;
    FStatus: TLabel;
    FHelp: TLabel;

    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoFormResize(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoLoadClick(Sender: TObject);
    procedure DoRewriteClick(Sender: TObject);
    procedure DoCompareClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoRowSelect(Sender: TObject; const Index: Integer);
  private
    FCore: TRewriteCore;
    FLastCsv: string;
    FLastCsvRows: Integer;
    FSelIdx: Integer;
    FCheckLines: string;
    { True when the shared lexicon was found; the checks report it so a reader of
      _selftest.txt knows which regime the numbers came from. }
    FLexicon: Boolean;
    FReady: Boolean;

    function PrepareCore_: Boolean;
    procedure RefreshRows;
    procedure ShowDetail(const Idx: Integer);
    procedure RefreshSummary;
    procedure SetStatus(const Text_: string);
    function RunChecks(out Total, Fails: Integer): Boolean;
    procedure DoLocaleInfo_;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
  end;

var
  RewriteForm: TRewriteForm;

implementation

{ Pairs taken from the desk's own vocabulary, chosen to include the pair that
  aborted the first builds ('退款' vs '银行卡').  Used by the locale probes. }
const
  CJK_PAIRS: array[0..5, 0..1] of string = (
    ('退款', '到账'),
    ('退款', '银行卡'),
    ('物流', '查询'),
    ('发票', '抬头'),
    ('换货', '退货'),
    ('保修', '维修'));

{ The .lfm is compiled into the executable as a resource named after the form
  class; without this directive Application.CreateForm cannot find it. }
{$R *.lfm}

{ ------------------------------------------------------------------------- }
{ helpers                                                                     }
{ ------------------------------------------------------------------------- }

function Blend_(const A, B: TColor; const PercentA: Integer): TColor;var
  P, RA, GA, BA, RB, GB, BB: Integer;
begin
  { PercentA is how much of A survives: 100 = A, 0 = B.  Integer maths keeps it
    identical across widget sets, unlike a gamma blend. }
  P := PercentA;
  if P < 0 then P := 0;
  if P > 100 then P := 100;
  RA := (A and $FF);
  GA := (A shr 8) and $FF;
  BA := (A shr 16) and $FF;
  RB := (B and $FF);
  GB := (B shr 8) and $FF;
  BB := (B shr 16) and $FF;
  Result := TColor(((RA * P + RB * (100 - P)) div 100) or
    (((GA * P + GB * (100 - P)) div 100) shl 8) or
    (((BA * P + BB * (100 - P)) div 100) shl 16));
end;

{ Byte length of the UTF-8 character starting at P (1 based). }
function CharLenAt_(const S: string; const P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

{ Slice of N characters starting at character StartChar (1 based).  More is set
  when characters remain after the slice.  Deliberately not a byte slice: half a
  Chinese character prints as a replacement glyph. }
function CharSlice_(const S: string; const StartChar, Count: Integer;
  out More: Boolean): string;
var
  P, Chars, Stop: Integer;
begin
  P := 1;
  Chars := 1;
  while (P <= Length(S)) and (Chars < StartChar) do
    begin
      Inc(P, CharLenAt_(S, P));
      Inc(Chars);
    end;
  Stop := P;
  Chars := 0;
  while (Stop <= Length(S)) and (Chars < Count) do
    begin
      Inc(Stop, CharLenAt_(S, Stop));
      Inc(Chars);
    end;
  Result := Copy(S, P, Stop - P);
  More := Stop <= Length(S);
end;

{ First N characters plus an ellipsis when the text is longer.  Byte slicing
  would cut a Chinese character in half and print a replacement glyph. }
function Short_(const S: string; const N: Integer): string;
var
  P, Steps: Integer;
begin
  Result := S;
  P := 1;
  Steps := 0;
  while (P <= Length(S)) and (Steps < N) do
    begin
      Inc(P, CharLenAt_(S, P));
      Inc(Steps);
    end;
  if P <= Length(S) then
      Result := Copy(S, 1, P - 1) + '…';
end;

procedure RoundBox_(const C: TCanvas; const R: TRect; const Radius: Integer;
  const Fill, Line: TColor);
begin
  C.Brush.Color := Fill;
  C.Brush.Style := bsSolid;
  C.Pen.Color := Line;
  C.Pen.Style := psSolid;
  C.Pen.Width := 1;
  C.RoundRect(R.Left, R.Top, R.Right, R.Bottom, Radius * 2, Radius * 2);
end;

{ One line, clipped, with an ellipsis when the text does not fit. }
procedure DrawFit_(const C: TCanvas; const R: TRect; const S: string;
  const Align_: TAlignment);
var
  St: TTextStyle;
begin
  St := C.TextStyle;
  St.SingleLine := True;
  St.Clipping := True;
  St.EndEllipsis := True;
  St.Alignment := Align_;
  St.Layout := tlCenter;
  C.Brush.Style := bsClear;
  C.TextRect(R, R.Left, R.Top, S, St);
end;

{ A graphic control sitting on a card must fill with the card's paper, not with
  the form's, or the row strip would show the wrong colour behind it. }
function HostColor_(const C: TControl): TColor;
begin
  if (C <> nil) and (C.Parent <> nil) and (C.Parent is TPanel) then
      Result := TPanel(C.Parent).Color
  else
      Result := clWhite;
end;

procedure SetFont_(const C: TCanvas; const Size_: Integer;
  const Bold: Boolean; const Ink: TColor);
begin
  C.Font.Name := 'Microsoft YaHei UI';
  C.Font.Size := Size_;
  C.Font.Color := Ink;
  if Bold then
      C.Font.Style := [fsBold]
  else
      C.Font.Style := [];
end;

{ ------------------------------------------------------------------------- }
{ TQueryRows                                                                  }
{ ------------------------------------------------------------------------- }

constructor TQueryRows.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTexts := TStringList.Create;
  FSel := 0;
  FOnSelect := nil;
  SetLength(FRankL, 0);
  SetLength(FRankR, 0);
end;

destructor TQueryRows.Destroy;
begin
  FTexts.Free;
  inherited Destroy;
end;

function TQueryRows.GetRowCount: Integer;
begin
  Result := FTexts.Count;
end;

function TQueryRows.RowHeight_: Integer;
begin
  Result := (Height - HEAD_H) div Max(1, FTexts.Count);
  if Result > ROW_H then
      Result := ROW_H;
  if Result < 22 then
      Result := 22;
end;

procedure TQueryRows.SetRows(const ATexts: TStrings; const AL, AR: array of Integer);
var
  I: Integer;
begin
  FTexts.Clear;
  for I := 0 to ATexts.Count - 1 do
      FTexts.Add(ATexts[I]);
  SetLength(FRankL, Length(AL));
  SetLength(FRankR, Length(AR));
  for I := 0 to High(AL) do
      FRankL[I] := AL[I];
  for I := 0 to High(AR) do
      FRankR[I] := AR[I];
  if FSel >= FTexts.Count then
      FSel := 0;
  Invalidate;
end;

procedure TQueryRows.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
var
  Idx, RowH: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then
      Exit;
  if Y < HEAD_H then
      Exit;
  RowH := RowHeight_;
  if RowH < 1 then
      Exit;
  Idx := (Y - HEAD_H) div RowH;
  if (Idx < 0) or (Idx >= FTexts.Count) then
      Exit;
  if FSel = Idx then
      Exit;
  FSel := Idx;
  Invalidate;
  if Assigned(FOnSelect) then
      FOnSelect(Self, FSel);
end;

procedure TQueryRows.Paint;
var
  I, Y, W, RowH: Integer;
  R, B: TRect;
  Fill, Ink, Line: TColor;
  Caption: string;

  procedure Badge(const Left: Integer; const ARank: Integer;
    const AfterSide: Boolean);
  var
    Top_: Integer;
  begin
    { 20 px square, vertically centred in whatever row height the control has. }
    Top_ := Y + (RowH - 20) div 2;
    B := Rect(Left, Top_, Left + 20, Top_ + 20);
    if ARank > 0 then
      begin
        if ARank <= 3 then
          begin
            if AfterSide then
                Fill := C_GREEN
            else
                Fill := C_SLATE;
            Ink := clWhite;
            Line := Fill;
          end
        else
          begin
            Fill := Blend_(C_AMBER, clWhite, 82);
            Ink := C_AMBER;
            Line := Blend_(C_AMBER, clWhite, 55);
          end;
        Caption := IntToStr(ARank);
      end
    else
      begin
        { "Not in the top three" must read as a chip like its neighbours, not as
          an empty circle: a mid grey chip with a white dash. }
        Fill := Blend_(C_MUTED, clWhite, 62);
        Ink := clWhite;
        Line := Fill;
        Caption := '—';
      end;
    RoundBox_(Canvas, B, 5, Fill, Line);
    SetFont_(Canvas, 9, True, Ink);
    DrawFit_(Canvas, B, Caption, taCenter);
  end;

begin
  Canvas.Brush.Color := HostColor_(Self);
  Canvas.Brush.Style := bsSolid;
  Canvas.FillRect(ClientRect);
  W := Width;
  RowH := RowHeight_;

  { header line }
  SetFont_(Canvas, 10, False, C_MUTED);
  DrawFit_(Canvas, Rect(12, 4, 40, HEAD_H), '#', taLeftJustify);
  DrawFit_(Canvas, Rect(40, 4, W - 110, HEAD_H), '客户怎么问', taLeftJustify);
  SetFont_(Canvas, 9, False, C_SLATE);
  DrawFit_(Canvas, Rect(W - 118, 4, W - 76, HEAD_H), '改前', taCenter);
  DrawFit_(Canvas, Rect(W - 62, 4, W - 20, HEAD_H), '改后', taCenter);

  Canvas.Pen.Color := C_LINE;
  Canvas.MoveTo(12, HEAD_H - 1);
  Canvas.LineTo(W - 12, HEAD_H - 1);

  for I := 0 to FTexts.Count - 1 do
    begin
      Y := HEAD_H + I * RowH;
      if Y + RowH > Height then
          Break;
      if I = FSel then
        begin
          Canvas.Brush.Color := Blend_(C_ACCENT, clWhite, 92);
          Canvas.Brush.Style := bsSolid;
          Canvas.FillRect(Rect(6, Y + 1, W - 6, Y + RowH - 1));
          Canvas.Brush.Color := C_ACCENT;
          Canvas.FillRect(Rect(6, Y + 3, 9, Y + RowH - 3));
        end;
      SetFont_(Canvas, 10, False, C_MUTED);
      DrawFit_(Canvas, Rect(12, Y, 40, Y + RowH), Format('%.2d', [I + 1]),
        taLeftJustify);
      SetFont_(Canvas, 10, False, C_INK);
      DrawFit_(Canvas, Rect(40, Y, W - 110, Y + RowH), Short_(FTexts[I], 14),
        taLeftJustify);
      if I <= High(FRankL) then
          Badge(W - 106, FRankL[I], False);
      SetFont_(Canvas, 10, False, C_MUTED);
      DrawFit_(Canvas, Rect(W - 80, Y, W - 54, Y + RowH), '→', taCenter);
      if I <= High(FRankR) then
          Badge(W - 50, FRankR[I], True);
      if I < FTexts.Count - 1 then
        begin
          Canvas.Pen.Color := Blend_(C_LINE, clWhite, 40);
          Canvas.MoveTo(12, Y + RowH - 1);
          Canvas.LineTo(W - 12, Y + RowH - 1);
        end;
    end;
end;

{ ------------------------------------------------------------------------- }
{ TChainView                                                                  }
{ ------------------------------------------------------------------------- }

procedure TChainView.SetStage(const S: TRewriteStage);
begin
  FStage := S;
  FHasData := True;
  Invalidate;
end;

procedure TChainView.Paint;
var
  I, X, W, BoxW, Gap, N, BodyTop: Integer;
  R: TRect;
  Texts: array[0..3] of string;
  Caps: array[0..3] of string;
  L1, L2: string;
  More1, More2: Boolean;
begin
  Canvas.Brush.Color := HostColor_(Self);
  Canvas.Brush.Style := bsSolid;
  Canvas.FillRect(ClientRect);
  if not FHasData then
    begin
      SetFont_(Canvas, 10, False, C_MUTED);
      DrawFit_(Canvas, Rect(8, 8, Width - 8, Height - 8), '先在左侧选一条问句。',
        taLeftJustify);
      Exit;
    end;

  Texts[0] := FStage.Original;
  Texts[1] := FStage.Norm;
  Texts[2] := FStage.Phrase;
  Texts[3] := FStage.Expanded;
  Caps[0] := '原句';
  Caps[1] := '归一';
  Caps[2] := '换词';
  Caps[3] := '扩词';

  Gap := 16;
  BoxW := (Width - 12 - Gap * 3) div 4;
  if BoxW < 56 then
      BoxW := 56;
  BodyTop := 22;

  for I := 0 to 3 do
    begin
      X := 6 + I * (BoxW + Gap);
      R := Rect(X, 3, X + BoxW, Height - 4);
      if I = 3 then
          RoundBox_(Canvas, R, 5, Blend_(C_GREEN, clWhite, 8), Blend_(C_GREEN, clWhite, 34))
      else
          RoundBox_(Canvas, R, 5, Blend_(C_SOFT, clWhite, 45), Blend_(C_LINE, clWhite, 72));
      Canvas.Brush.Color := C_ACCENT;
      if I = 3 then
          Canvas.Brush.Color := C_GREEN;
      Canvas.FillRect(Rect(X, 3, X + 3, Height - 4));

      SetFont_(Canvas, 8, True, C_ACCENT);
      if I = 3 then
          Canvas.Font.Color := C_GREEN;
      DrawFit_(Canvas, Rect(X + 8, 3, X + BoxW - 4, BodyTop), Caps[I], taLeftJustify);

      { Two lines, sliced by character count rather than wrapped by the widget:
        the box height is fixed, and a wrapped draw that overflows its rectangle
        paints over the box border - which is what the first build did. }
      N := (BoxW - 16) div 14;
      if N < 3 then
          N := 3;
      L1 := CharSlice_(Texts[I], 1, N, More1);
      if More1 then
          L1 := L1 + '…';
      L2 := CharSlice_(Texts[I], N + 1, N, More2);
      if More2 then
          L2 := L2 + '…';
      SetFont_(Canvas, 10, False, C_INK);
      DrawFit_(Canvas, Rect(X + 8, BodyTop, X + BoxW - 4, BodyTop + 20), L1,
        taLeftJustify);
      SetFont_(Canvas, 10, False, C_MUTED);
      DrawFit_(Canvas, Rect(X + 8, BodyTop + 20, X + BoxW - 4, BodyTop + 40), L2,
        taLeftJustify);

      if I < 3 then
        begin
          SetFont_(Canvas, 9, True, Blend_(C_MUTED, clWhite, 45));
          DrawFit_(Canvas, Rect(X + BoxW, 3, X + BoxW + Gap, Height - 4), '›',
            taCenter);
        end;
    end;
end;

{ ------------------------------------------------------------------------- }
{ THitsView                                                                   }
{ ------------------------------------------------------------------------- }

procedure THitsView.SetHits(const ABefore, AAfter: THitInfoArray);
begin
  FBefore := ABefore;
  FAfter := AAfter;
  Invalidate;
end;

procedure THitsView.PaintColumn(const X, W: Integer; const Infos: THitInfoArray;
  const Caption: string; const AfterSide: Boolean; const HeadH, RowH: Integer);
var
  I, Y, BarW, MaxX: Integer;
  Info: THitInfo;
  RankFill: TColor;
  Bar: Integer;
begin
  SetFont_(Canvas, 10, True, C_SLATE);
  DrawFit_(Canvas, Rect(X, 0, X + W, HeadH), Caption, taLeftJustify);

  for I := 0 to 2 do
    begin
      Y := HeadH + I * RowH;
      if I < Length(Infos) then
          Info := Infos[I]
      else
        begin
          Info.Title := '';
          Info.Score := 0;
          Info.IsExpected := False;
        end;
      if Info.Title <> '' then
        begin
          if AfterSide and Info.IsExpected then
              RankFill := C_GREEN
          else
              RankFill := C_SLATE;
          RoundBox_(Canvas, Rect(X, Y + 2, X + 20, Y + 22), 4, RankFill, RankFill);
          SetFont_(Canvas, 9, True, clWhite);
          DrawFit_(Canvas, Rect(X, Y + 2, X + 20, Y + 22), IntToStr(I + 1),
            taCenter);

          SetFont_(Canvas, 10, False, C_INK);
          DrawFit_(Canvas, Rect(X + 26, Y + 1, X + W - 60, Y + RowH - 8),
            Short_(Info.Title, 9), taLeftJustify);

          SetFont_(Canvas, 10, False, C_MUTED);
          DrawFit_(Canvas, Rect(X + W - 58, Y + 1, X + W, Y + RowH - 8),
            Format('%.3f', [Info.Score]), taRightJustify);

          { The bar is the score, so its length must be the score.  It sits in the
            bottom 4 px of the row and is clamped to the column: with a row height
            that follows the control, a fixed offset would draw over the next row. }
          BarW := W - 26;
          Canvas.Brush.Style := bsSolid;
          Canvas.Brush.Color := Blend_(C_LINE, clWhite, 30);
          Canvas.FillRect(Rect(X + 26, Y + RowH - 7, X + W, Y + RowH - 3));
          Canvas.Brush.Color := C_ACCENT2;
          if AfterSide and Info.IsExpected then
              Canvas.Brush.Color := C_GREEN;
          Bar := Round(BarW * Max(0, Min(1, Info.Score)));
          MaxX := X + 26 + Bar;
          if MaxX > X + W then
              MaxX := X + W;
          Canvas.FillRect(Rect(X + 26, Y + RowH - 7, MaxX, Y + RowH - 3));
        end
      else
        begin
          SetFont_(Canvas, 10, False, C_MUTED);
          DrawFit_(Canvas, Rect(X + 26, Y + 1, X + W, Y + RowH - 8), '（无命中）',
            taLeftJustify);
        end;
    end;
end;

procedure THitsView.Paint;
var
  W2, HeadH, RowH: Integer;
begin
  Canvas.Brush.Color := HostColor_(Self);
  Canvas.Brush.Style := bsSolid;
  Canvas.FillRect(ClientRect);
  { Three rows always, whatever the card height: the row height follows the
    control instead of the control clipping the third hit away. }
  HeadH := 20;
  RowH := (Height - HeadH) div 3;
  if RowH < 30 then
      RowH := 30;
  if RowH > 48 then
      RowH := 48;
  W2 := (Width - 12) div 2;
  PaintColumn(0, W2, FBefore, '改写前 · Top3', False, HeadH, RowH);
  Canvas.Pen.Color := C_LINE;
  Canvas.MoveTo(W2 + 6, 2);
  Canvas.LineTo(W2 + 6, Height - 2);
  PaintColumn(W2 + 12, W2, FAfter, '改写后 · Top3', True, HeadH, RowH);
end;

{ ------------------------------------------------------------------------- }
{ form                                                                        }
{ ------------------------------------------------------------------------- }

constructor TRewriteForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TRewriteCore.Create;
  FSelIdx := 0;
  FCheckLines := '';
  FLastCsv := '';
  FLastCsvRows := 0;
  FReady := False;
  Caption := 'NLP 528 问句改写与召回对比台';
  Application.Title := Caption;
  FQueryRows.OnSelect := DoRowSelect;
end;

destructor TRewriteForm.Destroy;
begin
  FreeAndNil(FCore);
  inherited Destroy;
end;

procedure TRewriteForm.SetStatus(const Text_: string);
begin
  { Called before the footer exists during start-up, so the label is optional. }
  if FStatus = nil then
      Exit;
  FStatus.Caption := Text_;
  FStatus.Update;
  Application.ProcessMessages;
end;

function TRewriteForm.PrepareCore_: Boolean;
var
  Info: string;
begin
  Result := FCore.Prepare_(Info);
  if Result then
    begin
      FHeaderStat.Caption := Format('知识库 %d 条 · 问句 %d 条',
        [FCore.DocCount_, FCore.QueryCount_]);
      FLexicon := FCore.TermCount_ >= 500;
      if FLexicon then
          SetStatus(Format('知识库就绪：%d 篇文章 · %d 个加权词 · %d 个向量错误（使用共享词表）',
            [FCore.DocCount_, FCore.TermCount_, FCore.VectorErrors_]))
      else
          SetStatus(Format('知识库就绪：%d 篇文章 · %d 个加权词（未找到共享词表 nlp_data，权重按语料自算，名次会与完整环境不同）',
            [FCore.DocCount_, FCore.TermCount_]));
    end
  else
      SetStatus('知识库载入失败：' + Info);
  FReady := FCore.Ready_;
end;

procedure TRewriteForm.RefreshSummary;
var
  Text_: string;
begin
  if FSummary = nil then
      Exit;
  if not FCore.Ready_ then
    begin
      FSummary.Caption := '汇总：知识库未就绪。';
      Exit;
    end;
  { Built here rather than reusing the CSV summary line: the file can afford the
    long parenthetical, a single window row cannot. }
  Text_ := Format('召回@3 %d/%d → %d/%d ｜ MRR %.3f → %.3f ｜ 改进 %d · 持平 %d · 变差 %d ｜ 扩写 %d 条 ｜ %d ms',
    [FCore.BeforeRecall, FCore.QueryCount_, FCore.AfterRecall, FCore.QueryCount_,
     FCore.MrrBefore, FCore.MrrAfter, FCore.Improved, FCore.Unchanged,
     FCore.Worsened, FCore.ExpandCount, FCore.EvalMs]);
  FSummary.Caption := '汇总：' + Text_;
  FSummary.Update;
end;

procedure TRewriteForm.RefreshRows;
var
  Texts: TStringList;
  RL, RR: array of Integer;
  I: Integer;
  R: TQueryResult;
begin
  if FQueryRows = nil then
      Exit;
  Texts := TStringList.Create;
  try
    SetLength(RL, FCore.QueryCount_);
    SetLength(RR, FCore.QueryCount_);
    for I := 0 to FCore.QueryCount_ - 1 do
      begin
        Texts.Add(FCore.QueryText_(I));
        R := FCore.Result_(I);
        RL[I] := R.RankBefore;
        RR[I] := R.RankAfter;
      end;
    FQueryRows.SetRows(Texts, RL, RR);
  finally
    Texts.Free;
  end;
end;

procedure TRewriteForm.ShowDetail(const Idx: Integer);
var
  R: TQueryResult;
  Before3, After3: THitInfoArray;
  I, Expected: Integer;
  RankB, RankA, Text_: string;
begin
  if (Idx < 0) or (Idx >= FCore.QueryCount_) then
      Exit;
  R := FCore.Result_(Idx);
  Expected := FCore.ExpectedDoc_(Idx);
  FChain.SetStage(R.Stage);

  SetLength(Before3, Length(R.Before));
  for I := 0 to High(R.Before) do
    begin
      Before3[I].Title := FCore.DocTitle_(R.Before[I].DocID);
      Before3[I].Score := R.Before[I].Score;
      Before3[I].IsExpected := R.Before[I].DocID = Expected;
    end;
  SetLength(After3, Length(R.After));
  for I := 0 to High(R.After) do
    begin
      After3[I].Title := FCore.DocTitle_(R.After[I].DocID);
      After3[I].Score := R.After[I].Score;
      After3[I].IsExpected := R.After[I].DocID = Expected;
    end;
  FHits.SetHits(Before3, After3);

  if R.RankBefore > 0 then
      RankB := Format('第 %d 位，得分 %.3f', [R.RankBefore, R.ScoreBefore])
  else
      RankB := '没进前 3';
  if R.RankAfter > 0 then
      RankA := Format('第 %d 位，得分 %.3f', [R.RankAfter, R.ScoreAfter])
  else
      RankA := '没进前 3';

  Text_ := '期望文章：' + Short_(FCore.ExpectedTitle_(Idx), 24) + sLineBreak +
    '改写前：' + RankB + '　→　改写后：' + RankA + sLineBreak +
    Format('标准词 %d 个，扩写 %d 个：%s',
      [R.Stage.TermCount, R.Stage.TermsAdded, Short_(R.Stage.Expanded, 40)]);
  FVerdict.Caption := Text_;
  FVerdict.Update;
end;

{ Diagnostic used while the desk was being built: print, per pair, what each
  comparison primitive does on this machine.  It is kept behind --localeinfo
  because the answer is a property of the FPC build, not of the demo, and a
  future port will want to re-check it in one command. }
procedure TRewriteForm.DoLocaleInfo_;
var
  I, Live, LiveStr: Integer;
  Report: string;
  Ok, OkStr: Boolean;
begin
  Report := 'unit=localeinfo' + sLineBreak;
  Live := 0;
  LiveStr := 0;
  for I := 0 to High(CJK_PAIRS) do
    begin
      Ok := True;
      OkStr := True;
      try
        AnsiCompareText(CJK_PAIRS[I][0], CJK_PAIRS[I][1]);
      except
        Ok := False;
      end;
      try
        AnsiCompareStr(CJK_PAIRS[I][0], CJK_PAIRS[I][1]);
      except
        OkStr := False;
      end;
      if Ok then
          Inc(Live);
      if OkStr then
          Inc(LiveStr);
      Report := Report + Format('pair %d a=%s(%d) b=%s(%d) ansitext=%d ansistr=%d',
        [I, CJK_PAIRS[I][0], Length(CJK_PAIRS[I][0]), CJK_PAIRS[I][1],
         Length(CJK_PAIRS[I][1]), Ord(Ok), Ord(OkStr)]) + sLineBreak;
    end;
  Report := Report + Format('live ansitext=%d/%d ansistr=%d/%d',
    [Live, Length(CJK_PAIRS), LiveStr, Length(CJK_PAIRS)]) + sLineBreak;
  SaveUtf8Text(ExeSideFile('localeinfo.txt'), Report);
  Application.Terminate;
end;

procedure TRewriteForm.DoRowSelect(Sender: TObject; const Index: Integer);
begin
  FSelIdx := Index;
  ShowDetail(FSelIdx);
  FQueryRows.Invalidate;
end;

procedure TRewriteForm.DoLoadClick(Sender: TObject);
begin
  if PrepareCore_ then
      RefreshRows;
end;

procedure TRewriteForm.DoRewriteClick(Sender: TObject);
var
  I, N: Integer;
begin
  if not FCore.Ready_ then
    begin
      SetStatus('先载入知识库。');
      Exit;
    end;
  N := 0;
  for I := 0 to FCore.QueryCount_ - 1 do
    if FCore.Rewrite_(I).TermsAdded > 0 then
        Inc(N);
  SetStatus(Format('改写完成：12 条问句里 %d 条发生了换词或扩词，点开左侧任一条可看四步链。', [N]));
  ShowDetail(FSelIdx);
end;

procedure TRewriteForm.DoCompareClick(Sender: TObject);
begin
  if not FCore.Ready_ then
      PrepareCore_;
  FCore.Evaluate_;
  RefreshRows;
  RefreshSummary;
  ShowDetail(FSelIdx);
  SetStatus(Format('对比完成：每次检索都跑两遍，共 %d 次查询，用时 %d ms。',
    [FCore.QueryCount_ * 2, FCore.EvalMs]));
end;

procedure TRewriteForm.DoExportClick(Sender: TObject);
var
  Rows: Integer;
begin
  if not FCore.Ready_ then
      PrepareCore_;
  FCore.Evaluate_;
  FLastCsv := ExeSideFile('rewrite.csv');
  if FCore.WriteCsv_(FLastCsv, Rows) then
    begin
      FLastCsvRows := Rows;
      SetStatus(Format('已导出 %d 行：%s', [Rows, ExtractFileName(FLastCsv)]));
    end
  else
      SetStatus('导出失败：还没做过对比。');
  RefreshRows;
  RefreshSummary;
  ShowDetail(FSelIdx);
end;

procedure TRewriteForm.DoRunAllClick(Sender: TObject);
begin
  PrepareCore_;
  FCore.Evaluate_;
  RefreshRows;
  RefreshSummary;
  FLastCsv := ExeSideFile('rewrite.csv');
  FCore.WriteCsv_(FLastCsv, FLastCsvRows);
  ShowDetail(FSelIdx);
  SetStatus(Format('全流程完成：载入 %d 条 → 改写 → 对比 %d 次查询 → 导出（%d ms）',
    [FCore.DocCount_, FCore.QueryCount_ * 2, FCore.EvalMs]));
end;

procedure TRewriteForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunAllClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender)
  else if (Key = Ord('C')) and (ssCtrl in Shift) then
      DoCompareClick(Sender);
end;

procedure TRewriteForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TRewriteForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TRewriteForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop with a dead form, so Close looked like it did nothing; hide it and let the
    loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

{ Left card keeps 43% of the width, the right column the rest; heights share the
  vertical space between the command bar and the three footer lines. }
procedure TRewriteForm.DoFormResize(Sender: TObject);
var
  Avail, LeftW, RightW, CardTop, CardBottom, ChainH, HitH, VerdictH: Integer;
begin
  if (FListCard = nil) or (ClientWidth <= 0) then
      Exit;
  Avail := ClientWidth - 24;
  if Avail < 700 then
      Avail := 700;
  LeftW := Avail * 43 div 100;
  if LeftW < 380 then
      LeftW := 380;
  RightW := Avail - LeftW - 12;
  if RightW < 320 then
      RightW := 320;

  CardTop := 112;
  CardBottom := ClientHeight - 96;
  if CardBottom - CardTop < 260 then
      CardBottom := CardTop + 260;

  FListCard.Left := 12;
  FListCard.Top := CardTop;
  FListCard.Width := LeftW;
  FListCard.Height := CardBottom - CardTop;
  FListTitle.Width := FListCard.Width - 26;
  FQueryRows.Left := 10;
  FQueryRows.Top := 42;
  FQueryRows.Width := FListCard.Width - 20;
  FQueryRows.Height := FListCard.Height - 52;

  { Three stacked cards on the right.  Their heights are budgeted, not equal: the
    hit card must keep room for three rows (the whole point of the comparison),
    the chain needs a caption plus two text lines, the verdict needs a title plus
    three lines.  At 720 they get their comfortable sizes; below that the chain
    and the verdict give way first, in that order. }
  VerdictH := 110;
  ChainH := 118;
  if CardBottom - CardTop >= 460 then
    begin
      VerdictH := 134;
      ChainH := 148;
    end;
  HitH := (CardBottom - CardTop) - ChainH - VerdictH - 16;
  if HitH < 168 then
    begin
      ChainH := 108;
      VerdictH := 104;
      HitH := (CardBottom - CardTop) - ChainH - VerdictH - 16;
      if HitH < 140 then
          HitH := 140;
    end;

  FChainCard.Left := 12 + LeftW + 12;
  FChainCard.Top := CardTop;
  FChainCard.Width := RightW;
  FChainCard.Height := ChainH;
  FChainTitle.Width := FChainCard.Width - 26;
  FChain.Left := 10;
  FChain.Top := 42;
  FChain.Width := FChainCard.Width - 20;
  FChain.Height := FChainCard.Height - 52;

  FHitCard.Left := FChainCard.Left;
  FHitCard.Top := CardTop + ChainH + 8;
  FHitCard.Width := RightW;
  FHitCard.Height := HitH;
  FHitTitle.Width := FHitCard.Width - 26;
  FHits.Left := 10;
  FHits.Top := 42;
  FHits.Width := FHitCard.Width - 20;
  FHits.Height := FHitCard.Height - 52;

  FVerdictCard.Left := FChainCard.Left;
  FVerdictCard.Top := FHitCard.Top + HitH + 8;
  FVerdictCard.Width := RightW;
  FVerdictCard.Height := VerdictH;
  FVerdictTitle.Width := FVerdictCard.Width - 28;
  FVerdict.Left := 14;
  FVerdict.Top := 42;
  FVerdict.Width := FVerdictCard.Width - 28;
  FVerdict.Height := VerdictH - 50;

  FHeaderStat.Left := ClientWidth - 420;
  FHeaderStat.Width := 280;
  FClose.Left := ClientWidth - 124;
  FClose.Top := 11;

  { Three footer lines, each sized to one line of 9 pt text so they can never
    overlap: summary, status, then the artefact hint which may wrap to two. }
  FSummary.Left := 12;
  FSummary.Top := ClientHeight - 88;
  FSummary.Width := ClientWidth - 24;
  FSummary.Height := 22;
  FStatus.Left := 12;
  FStatus.Top := ClientHeight - 64;
  FStatus.Width := ClientWidth - 24;
  FStatus.Height := 20;
  FHelp.Left := 12;
  FHelp.Top := ClientHeight - 40;
  FHelp.Width := ClientWidth - 24;
  FHelp.Height := 34;

  FCommandHint.Visible := ClientWidth >= 1120;
  { The hint wraps to two lines on a narrow window and would hang off the bottom
    edge; a shorter sentence keeps the footer inside the client area. }
  if ClientWidth < 1120 then
      FHelp.Caption := '自检产物：_selftest.txt / _selftest.png；点按演示：_clicks.png / _clicks.txt。'
  else
      FHelp.Caption := '自检产物：_selftest.txt 与 _selftest.png；点按演示：五个按钮依次走完全流程，产物 _clicks.png 与 _clicks.txt；单帧截图由 --shot 生成。';
  { The list card is never wide enough for the full sentence, and a title clipped
    mid-phrase reads as a layout bug; the dash is explained in the header instead. }
  FListTitle.Caption := '问句清单 · 前/后名次（— = 未进前 3）';
  FQueryRows.Invalidate;
  FChain.Invalidate;
  FHits.Invalidate;
end;

function TRewriteForm.RunChecks(out Total, Fails: Integer): Boolean;
var
  Checks: TPortChecks;
  I, Rows, Differ, Expanded, Cols: Integer;
  R: TQueryResult;
  NormProbe, CsvHead: string;
  KeepW, KeepR: Integer;
  L: TStringList;
  Wired, CmpOk, AnsiOk, StrOk, CjkOk, InsOk, SensOk, CmpCjkOk, StrCjkOk: Boolean;
  InsVal, SensVal: Integer;
const
  IDEO_SPACE: string = '　';
begin
  Total := 0;
  Fails := 0;
  Result := False;
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Ready_, FCore.InitReport);

    { Both probes below describe a broken primitive rather than assert it, because
      the primitive is flaky: --localeinfo measured AnsiCompareText aborting on
      most runs and succeeding on others for the same pair.  What is asserted is
      the shape the desk depends on - byte comparison, and the case sensitive
      TStringList that compares through AnsiCompareStr is reported next to it. }
    CmpOk := True;
    AnsiOk := True;
    StrOk := True;
    CjkOk := True;
    try
      CompareText('a', 'A');
    except
      CmpOk := False;
    end;
    try
      AnsiCompareText('a', 'A');
    except
      AnsiOk := False;
    end;
    try
      AnsiCompareStr('a', 'A');
    except
      StrOk := False;
    end;
    try
      AnsiCompareText('退款', '到账');
    except
      CjkOk := False;
    end;

    InsOk := True;
    SensOk := True;
    InsVal := -9;
    SensVal := -9;
    try
      L := TStringList.Create;
      try
        L.Add('退款');
        L.Add('到账');
        InsVal := L.IndexOf('到账');
      finally
        L.Free;
      end;
    except
      InsOk := False;
    end;
    try
      L := TStringList.Create;
      try
        L.CaseSensitive := True;
        L.Add('退款');
        L.Add('到账');
        SensVal := L.IndexOf('到账');
      finally
        L.Free;
      end;
    except
      SensOk := False;
    end;

    { The two comparisons the core does use, on the same pair: they must both work
      every time, which is the whole reason TermIndex_ exists. }
    CmpCjkOk := CompareText('退款', '银行卡') <> 0;
    StrCjkOk := CompareStr('退款', '银行卡') <> 0;
    Checks.Check('locale.compare', CmpOk and CmpCjkOk and StrCjkOk,
      Format('ascii Text=%d AnsiText=%d AnsiStr=%d | cjk AnsiText=%d' +
        ' | CompareText/Str=%d/%d', [Ord(CmpOk), Ord(AnsiOk), Ord(StrOk),
        Ord(CjkOk), Ord(CmpCjkOk), Ord(StrCjkOk)]));
    Checks.Check('list.indexof', SensOk,
      Format('sens=%d/%d (insensitive probe reports insens=%d/%d, flaky)',
        [Ord(SensOk), SensVal, Ord(InsOk), InsVal]));
    Checks.Check('docs', FCore.DocCount_ = 40, Format('n=%d', [FCore.DocCount_]));
    Checks.Check('queries', FCore.QueryCount_ = 12, Format('n=%d', [FCore.QueryCount_]));

    Expanded := 0;
    Differ := 0;
    for I := 0 to FCore.QueryCount_ - 1 do
      begin
        R := FCore.Result_(I);
        if R.Stage.TermsAdded > 0 then
            Inc(Expanded);
        if (R.Stage.Expanded <> '') and (R.Stage.Expanded <> R.Stage.Original) then
            Inc(Differ);
      end;
    Checks.Check('rewrite.differs', Differ = 12, Format('%d/12', [Differ]));
    Checks.Check('expansion', Expanded >= 6, Format('%d/12', [Expanded]));

    { The second query carries a full width space; after normalisation it must be
      gone.  This is the one check that proves the normaliser is in the chain and
      not just imported. }
    NormProbe := FCore.Rewrite_(1).Norm;
    Checks.Check('normalize.width', Pos(IDEO_SPACE, NormProbe) = 0,
      Short_(NormProbe, 16));

    { Recall is asserted only where it cannot depend on the environment: after the
      rewrite every one of the twelve questions must reach its article in the top
      three, and the rewrite must never cost a query its hit.  The before/after
      numbers themselves are printed, not asserted: they move when the shared
      lexicon (nlp_data) is present or absent, because a different idf/stopword set
      re-weights the same corpus (see the lexicon line of the report). }
    Checks.Check('recall.after', FCore.AfterRecall = FCore.QueryCount_,
      Format('%d/%d', [FCore.AfterRecall, FCore.QueryCount_]));
    Checks.Check('recall.keep', FCore.AfterRecall >= FCore.BeforeRecall,
      Format('%d -> %d; MRR %.3f -> %.3f', [FCore.BeforeRecall, FCore.AfterRecall,
        FCore.MrrBefore, FCore.MrrAfter]));
    Checks.Check('accounting',
      FCore.Improved + FCore.Unchanged + FCore.Worsened = 12,
      Format('%d+%d+%d', [FCore.Improved, FCore.Unchanged, FCore.Worsened]));

    for I := 0 to FCore.QueryCount_ - 1 do
      begin
        R := FCore.Result_(I);
        if (R.RankAfter > 0) and ((R.ScoreAfter < 0) or (R.ScoreAfter > 1.0001)) then
            Checks.Check('score.range.' + IntToStr(I), False,
              Format('%.4f', [R.ScoreAfter]));
        if Length(R.After) > 3 then
            Checks.Check('hits.cap.' + IntToStr(I), False,
              Format('n=%d', [Length(R.After)]));
      end;

    FLastCsv := ExeSideFile('rewrite.csv');
    Checks.Check('csv.write', FCore.WriteCsv_(FLastCsv, Rows) and (Rows = 12),
      ExtractFileName(FLastCsv));
    if FileExists(FLastCsv) then
      begin
        L := TStringList.Create;
        try
          L.LoadFromFile(FLastCsv);
          CsvHead := L[0];
          Cols := Length(CsvHead) - Length(StringReplace(CsvHead, ',', '',
            [rfReplaceAll])) + 1;
          Checks.Check('csv.header', Cols = 11, Format('cols=%d', [Cols]));
          Checks.Check('csv.rows', L.Count >= 14, Format('lines=%d', [L.Count]));
          Checks.Check('csv.summary', Pos('召回@3', L[L.Count - 1]) > 0, 'tail line');
        finally
          L.Free;
        end;
      end
    else
        Checks.Check('csv.exists', False, FLastCsv);

    { A second evaluation must produce the same numbers; a rewrite desk that drifts
      between runs would make every figure above untrustworthy. }
    KeepW := FCore.Worsened;
    KeepR := FCore.AfterRecall;
    FCore.Evaluate_;
    Checks.Check('deterministic',
      (FCore.Worsened = KeepW) and (FCore.AfterRecall = KeepR),
      Format('w=%d r=%d', [FCore.Worsened, FCore.AfterRecall]));

    Checks.Check('ui.rows', FQueryRows.RowCount = 12,
      Format('n=%d', [FQueryRows.RowCount]));
    Checks.Check('ui.select', FQueryRows.Sel = 0, Format('sel=%d', [FQueryRows.Sel]));
    Checks.Check('ui.verdict', FVerdict.Caption <> '', Short_(FVerdict.Caption, 20));

    { 526 taught us that a duplicated OnClick in a hand-written .lfm can leave a
      button inert; make the wiring prove itself. }
    Wired := Assigned(FRunAllButton.OnClick) and Assigned(FExportButton.OnClick) and
      (TMethod(FRunAllButton.OnClick).Code <> TMethod(FExportButton.OnClick).Code);
    DeleteFile(FLastCsv);
    if Assigned(FRunAllButton.OnClick) then
        FRunAllButton.OnClick(FRunAllButton);
    Checks.Check('buttons', Wired and FileExists(FLastCsv),
      Format('distinct=%d csv=%s', [Ord(Wired),
        IfThenStr(FileExists(FLastCsv), 'yes', 'no')]));
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    Total := Checks.PassCount + Checks.FailCount;
    Fails := Checks.FailCount;
    FCheckLines := Checks.Report;
    Result := Fails = 0;
  finally
    Checks.Free;
  end;
end;

procedure TRewriteForm.SetupDemo;
var
  Total, Fails, I: Integer;
  ShotArg, Report: string;
begin
  if HasArg('--localeinfo') then
    begin
      DoLocaleInfo_;
      Exit;
    end;

  PrepareCore_;
  EvidenceNote('core prepared ready=' + IfThenStr(FCore.Ready_, '1', '0'));  FCore.Evaluate_;
  EvidenceNote('evaluated');
  RefreshRows;
  EvidenceNote('rows refreshed');
  RefreshSummary;
  ShowDetail(0);
  EvidenceNote('detail shown');
  DoFormResize(nil);
  EvidenceNote('resized');

  if HasArg('--selftest') then
    begin
      EvidenceNote('selftest begin');
      Show;
      Application.ProcessMessages;
      EvidenceNote('shown');
      Sleep(250);
      RunChecks(Total, Fails);
      SaveFormPng(Self, ExeSideFile('selftest.png'));
      Report := Report + 'summary=' + FCore.SummaryLine_ + sLineBreak;
      Report := Report + Format('lexicon=%s terms=%d', [IfThenStr(FLexicon,
        'shared', 'corpus-only'), FCore.TermCount_]) + sLineBreak;
      for I := 0 to FCore.QueryCount_ - 1 do
        begin
          FSelIdx := I;
          ShowDetail(I);
          Report := Report + Format('q%d rank %d->%d terms %d+%d | %s',
            [I + 1, FCore.Result_(I).RankBefore, FCore.Result_(I).RankAfter,
             FCore.Result_(I).Stage.TermCount, FCore.Result_(I).Stage.TermsAdded,
             FCore.Result_(I).Stage.Expanded]) + sLineBreak;
        end;
      ShowDetail(0);
      Report := Report + Format('CHECKS=%d PASS=%d FAIL=%d',
        [Total, Total - Fails, Fails]) + sLineBreak;
      Report := Report + Format('TOTAL_FAIL=%d', [Fails]) + sLineBreak;
      Report := Report + 'result=' + IfThenStr(Fails = 0, 'PASS', 'FAIL') + sLineBreak;
      Report := Report + '--- checks' + sLineBreak + FCheckLines + sLineBreak;
      SaveUtf8Text(ExeSideFile('selftest.txt'), Report);
      EvidenceNote('selftest done');
      Application.Terminate;
      Exit;
    end;

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(200);
      FLoadButton.Click;
      FRewriteButton.Click;
      FCompareButton.Click;
      FExportButton.Click;
      FRunAllButton.Click;
      Application.ProcessMessages;
      FQueryRows.Sel := 5;
      FSelIdx := 5;
      ShowDetail(5);
      FQueryRows.Invalidate;
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Report := Format('CLICKS=5' + sLineBreak + 'SELECTED=%d' + sLineBreak +
        'STATUS=%s' + sLineBreak + 'SUMMARY=%s' + sLineBreak + 'CSV=%s',
        [FSelIdx, FStatus.Caption, FSummary.Caption, ExtractFileName(FLastCsv)]);
      SaveUtf8Text(ExeSideFile('clicks.txt'), Report);
      Application.Terminate;
      Exit;
    end;

  if HasArg('--resize') then
    begin
      Show;
      Application.ProcessMessages;
      Width := 980;
      Height := 620;
      DoFormResize(nil);
      Application.ProcessMessages;
      Sleep(250);
      SaveFormPng(Self, ExeSideFile('resize.png'));
      Report := Format('CW=%d CH=%d' + sLineBreak +
        'list=%dx%d rows=%dx%d' + sLineBreak +
        'chain=%dx%d hits=%dx%d verdict=%dx%d' + sLineBreak +
        'right_sum=%d (avail %d)',
        [ClientWidth, ClientHeight, FListCard.Width, FListCard.Height,
         FQueryRows.Width, FQueryRows.Height, FChainCard.Width, FChainCard.Height,
         FHitCard.Width, FHitCard.Height, FVerdictCard.Width, FVerdictCard.Height,
         FListCard.Width + 12 + FChainCard.Width, ClientWidth - 24]);
      SaveUtf8Text(ExeSideFile('resize.txt'), Report);
      Application.Terminate;
      Exit;
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(200);
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotArg);
      Application.Terminate;
      Exit;
    end;

  SetStatus('就绪：点左侧任一条问句，右侧显示改写链与 Top3 对比。');
  FReady := True;
  Anchor_Desk_Layout_(Self);
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

initialization
  { The desk lives in a .lfm, so the streamer must know the view classes by name. }
  RegisterClass(TQueryRows);
  RegisterClass(TChainView);
  RegisterClass(THitsView);

end.
