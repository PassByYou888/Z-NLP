{
  Demo 529 - the service quality desk (Lazarus/FPC port of the VCL demo).

  A score table tells a manager who failed; it does not tell an agent what to
  change on the next call.  This desk puts the seven rules on the right: each one
  passes or fails on its own, loses its own points, and carries the phrase that
  tripped it.  The twelve sessions sit on the left with their score chip, so a
  click swaps the whole audit sheet.

  Layout (deliberately not 528's chain + two-column hits):
    four KPI cards -> session list (score chip + risk) on the left
    -> audit sheet (seven rows, tick/cross + evidence) top right
    -> verdict (heaviest failure first) bottom right -> footer summary

  Both views are self-drawn graphic controls streamed from the .lfm: no grid, no
  scrollbar, a click selects.  Row heights are derived from the control height so
  that every session and every rule stays visible from 748 px down to 620 px
  instead of being cut off.
}

unit _529_QaForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  LCLType, LCLIntf, _529_QaCore, NLPDemo.Kit;

const
  WIN_W = 1240;
  WIN_H = 748;

  { The header hands a left click to the OS so a borderless-looking window still
    moves; the same constants demo 528 uses. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  { Palette: the neutral set the source demo uses (skin 30). }
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F2F2F2);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_RED = TColor($000000A0);
  C_AMBER = TColor($00005080);

type
  TSessionEvent = procedure(Sender: TObject; const Index: Integer) of object;

  { The twelve sessions.  A row is 30 px at the design height and shrinks with
    the card, never below 22 px (a 12 px font needs that much). }
  TSessionList = class(TGraphicControl)
  private
    FCore: TQaCore;
    FSel: Integer;
    FOnSelect: TSessionEvent;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
  public
    function RowH_: Integer;
    procedure Bind(const Core_: TQaCore);
    { Row under a client Y, or -1 when the click is on the header or past the end. }
    function RowAt_(const Y: Integer): Integer;
    property Sel: Integer read FSel write FSel;
    property OnSelect: TSessionEvent read FOnSelect write FOnSelect;
  end;

  { The seven rules of one session. }
  TRuleSheet = class(TGraphicControl)
  private
    FCore: TQaCore;
    FIdx: Integer;
  protected
    procedure Paint; override;
  public
    function RowH_: Integer;
    procedure Bind(const Core_: TQaCore; const Idx: Integer);
    function PassedCount_: Integer;
    property Idx: Integer read FIdx;
  end;

  TQaForm = class(TForm)
    FHeader: TPanel;
    FTitle: TLabel;
    FSub: TLabel;
    FHeaderStat: TLabel;
    FClose: TButton;
    FCommand: TPanel;
    FLoadButton: TButton;
    FCheckButton: TButton;
    FRunAllButton: TButton;
    FExportButton: TButton;
    FCommandHint: TLabel;
    FKpiScore: TPanel;
    FKpiScoreVal: TLabel;
    FKpiScoreNote: TLabel;
    FKpiPass: TPanel;
    FKpiPassVal: TLabel;
    FKpiPassNote: TLabel;
    FKpiRisk: TPanel;
    FKpiRiskVal: TLabel;
    FKpiRiskNote: TLabel;
    FKpiBan: TPanel;
    FKpiBanVal: TLabel;
    FKpiBanNote: TLabel;
    FListCard: TPanel;
    FListTitle: TLabel;
    FSessionList: TSessionList;
    FRuleCard: TPanel;
    FRuleTitle: TLabel;
    FRuleSheet: TRuleSheet;
    FVerdictCard: TPanel;
    FVerdictTitle: TLabel;
    FVerdict: TMemo;
    FSummary: TLabel;
    FStatus: TLabel;
    FHelp: TLabel;
    procedure DoFormCreate(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoFormResize(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoLoadClick(Sender: TObject);
    procedure DoCheckClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoSelect(Sender: TObject; const Index: Integer);
  private
    FCore: TQaCore;
    FSelIdx: Integer;
    FLastCsv: string;
    FLastRows: Integer;
    FLoaded: Boolean;
    procedure LayoutDesk;
    procedure RefreshKpis;
    procedure RefreshSummary;
    procedure ShowDetail(const Idx: Integer);
    procedure SetStatus(const Text_: string);
    procedure PrepareAndRun(const Info_: string);
    function KpiPanel_(const I: Integer): TPanel;
    function KpiVal_(const I: Integer): TLabel;
    function KpiNote_(const I: Integer): TLabel;
    function RunChecks(out Total_, Fails_: Integer): string;
  public
    procedure SetupDemo;
  end;

var
  QaForm: TQaForm;

implementation

{$R *.lfm}

{ ------------------------------------------------------------------------- }
{ paint helpers                                                               }
{ ------------------------------------------------------------------------- }

function Blend_(const A, B: TColor; const PercentB: Integer): TColor;
begin
  Result := RGB(
    GetRValue(ColorToRGB(A)) + (GetRValue(ColorToRGB(B)) - GetRValue(ColorToRGB(A))) * PercentB div 100,
    GetGValue(ColorToRGB(A)) + (GetGValue(ColorToRGB(B)) - GetGValue(ColorToRGB(A))) * PercentB div 100,
    GetBValue(ColorToRGB(A)) + (GetBValue(ColorToRGB(B)) - GetBValue(ColorToRGB(A))) * PercentB div 100);
end;

procedure SetFont_(const C: TCanvas; const Size_: Integer; const Ink: TColor;
  const Bold_: Boolean = False);
begin
  C.Font.Name := 'Microsoft YaHei';
  C.Font.Height := -Size_ * 96 div 72;   // points -> pixels at 96 dpi
  C.Font.Color := Ink;
  if Bold_ then
      C.Font.Style := [fsBold]
  else
      C.Font.Style := [];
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

{ Trims S until it fits MaxW, then marks the cut with an ellipsis.  The cut is
  made on character boundaries: a byte trim leaves half a Chinese character,
  which the font then draws as a box. }
function FitWidth_(const C: TCanvas; const S: string; const MaxW: Integer): string;
var
  P: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (S = '') then
      Exit('');
  if C.TextWidth(S) <= MaxW then
      Exit;
  P := Length(S);
  while (P > 1) and (C.TextWidth(Copy(S, 1, P) + '…') > MaxW) do
    begin
      Dec(P);
      while (P > 1) and ((Ord(S[P]) and $C0) = $80) do
          Dec(P);
    end;
  Result := Copy(S, 1, P) + '…';
end;

type
  TAlign3 = (alLeft, alCenter, alRight);

{ One line of text inside R, vertically centred, ellipsised to the box.  TextOut
  is used rather than TextRect with a word-break style, because the latter kept
  painting one line past the right edge even with Clipping set (demo 528). }
procedure DrawFit_(const C: TCanvas; const R: TRect; const S: string;
  const Al: TAlign3 = alLeft);
var
  Txt: string;
  W, X, Y: Integer;
begin
  Txt := FitWidth_(C, S, R.Right - R.Left - 2);
  W := C.TextWidth(Txt);
  X := R.Left + 1;
  if Al = alCenter then
      X := R.Left + ((R.Right - R.Left) - W) div 2
  else if Al = alRight then
      X := R.Right - 1 - W;
  Y := R.Top + ((R.Bottom - R.Top) - C.TextHeight('中')) div 2;
  C.Brush.Style := bsClear;
  C.TextOut(X, Y, Txt);
end;

function HostColor_(const C: TControl): TColor;
begin
  if (C <> nil) and (C.Parent <> nil) and (C.Parent is TPanel) then
      Result := TPanel(C.Parent).Color
  else
      Result := clWhite;
end;

function RiskInk_(const Risk: string): TColor;
begin
  if Risk = '优' then
      Result := C_GREEN
  else if Risk = '高风险' then
      Result := C_RED
  else
      Result := C_AMBER;
end;

function ScoreInk_(const Score: Integer): TColor;
begin
  if Score >= 90 then
      Result := C_GREEN
  else if Score >= PASS_GATE then
      Result := C_AMBER
  else
      Result := C_RED;
end;

{ ------------------------------------------------------------------------- }
{ TSessionList                                                                }
{ ------------------------------------------------------------------------- }

function TSessionList.RowH_: Integer;
begin
  { 22 px of header, the rest split evenly: all twelve rows always fit, and the
    caller never has to scroll.  The floor is 20 px, enough for a 12 px face. }
  Result := (Height - 22) div QA_COUNT;
  if Result < 20 then
      Result := 20;
end;

procedure TSessionList.Bind(const Core_: TQaCore);
begin
  FCore := Core_;
  Invalidate;
end;

function TSessionList.RowAt_(const Y: Integer): Integer;
var
  Rh: Integer;
begin
  Result := -1;
  Rh := RowH_;
  if Y < 22 then
      Exit;
  Result := (Y - 22) div Rh;
  if (Result < 0) or (Result >= QA_COUNT) then
      Result := -1;
end;

procedure TSessionList.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
var
  Idx: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then
      Exit;
  Idx := RowAt_(Y);
  if Idx < 0 then
      Exit;
  if FSel = Idx then
      Exit;
  FSel := Idx;
  Invalidate;
  if Assigned(FOnSelect) then
      FOnSelect(Self, FSel);
end;

procedure TSessionList.Paint;
var
  I, Y, H, W, Rh, IdL, IdR, ChL, ChR, AgL, AgR, ChipL, ChipR, Free0: Integer;
  S: TQaSession;
  R: TQaResult;
  Box: TRect;
  ShowChannel: Boolean;
begin
  Canvas.Brush.Color := HostColor_(Self);
  Canvas.FillRect(ClientRect);
  if FCore = nil then
      Exit;
  W := Width;
  Rh := RowH_;

  { Columns are proportional so the agent name never collapses into an ellipsis.
    The 渠道 column only earns its place when there is room to print 在线/电话;
    below that the space goes to the two columns that matter. }
  ChipL := W - 146;
  ChipR := W - 98;
  Free0 := ChipL - 8 - 34;
  ShowChannel := Free0 >= 220;
  IdL := 34;
  if ShowChannel then
    begin
      IdR := IdL + Free0 * 48 div 100;
      ChL := IdR;
      ChR := ChL + Free0 * 24 div 100;
    end
  else
    begin
      IdR := IdL + Free0 * 72 div 100;
      ChL := IdR;
      ChR := IdR;
    end;
  AgL := ChR;
  AgR := ChipL - 6;

  SetFont_(Canvas, 8, C_MUTED);
  DrawFit_(Canvas, Rect(10, 2, 30, 20), '#');
  DrawFit_(Canvas, Rect(IdL, 2, IdR, 20), '会话');
  if ShowChannel then
      DrawFit_(Canvas, Rect(ChL, 2, ChR, 20), '渠道');
  DrawFit_(Canvas, Rect(AgL, 2, AgR, 20), '坐席');
  DrawFit_(Canvas, Rect(ChipL, 2, ChipR, 20), '分数', alCenter);
  DrawFit_(Canvas, Rect(ChipR, 2, W - 8, 20), '判定', alCenter);
  Canvas.Pen.Color := C_LINE;
  Canvas.MoveTo(10, 21);
  Canvas.LineTo(W - 8, 21);

  for I := 0 to QA_COUNT - 1 do
    begin
      Y := 22 + I * Rh;
      if Y + Rh > Height then
          Break;
      S := FCore.Session_(I);
      R := FCore.Result_(I);
      H := Rh;
      if I = FSel then
        begin
          Canvas.Brush.Color := Blend_(C_ACCENT, clWhite, 92);
          Canvas.FillRect(Rect(6, Y + 1, W - 6, Y + H - 1));
          Canvas.Brush.Color := C_ACCENT;
          Canvas.FillRect(Rect(6, Y + 3, 9, Y + H - 3));
        end;
      SetFont_(Canvas, 8, C_MUTED);
      DrawFit_(Canvas, Rect(10, Y, 30, Y + H), IntToStr(I + 1));
      SetFont_(Canvas, 9, C_INK);
      DrawFit_(Canvas, Rect(IdL, Y, IdR - 4, Y + H), S.ID);
      if ShowChannel then
          DrawFit_(Canvas, Rect(ChL, Y, ChR - 4, Y + H), S.Channel);
      DrawFit_(Canvas, Rect(AgL, Y, AgR, Y + H), S.Agent);

      Box := Rect(ChipL, Y + (H - 20) div 2, ChipR, Y + (H - 20) div 2 + 20);
      RoundBox_(Canvas, Box, 4, ScoreInk_(R.Score), ScoreInk_(R.Score));
      SetFont_(Canvas, 9, clWhite, True);
      DrawFit_(Canvas, Box, IntToStr(R.Score), alCenter);

      SetFont_(Canvas, 9, RiskInk_(R.Risk));
      DrawFit_(Canvas, Rect(ChipR, Y, W - 8, Y + H), R.Risk, alCenter);

      Canvas.Pen.Color := Blend_(C_LINE, clWhite, 40);
      Canvas.MoveTo(10, Y + H - 1);
      Canvas.LineTo(W - 8, Y + H - 1);
    end;
end;

{ ------------------------------------------------------------------------- }
{ TRuleSheet                                                                  }
{ ------------------------------------------------------------------------- }

function TRuleSheet.RowH_: Integer;
begin
  Result := (Height - 20) div RULE_COUNT;
  if Result < 22 then
      Result := 22;
end;

procedure TRuleSheet.Bind(const Core_: TQaCore; const Idx: Integer);
begin
  FCore := Core_;
  FIdx := Idx;
  Invalidate;
end;

function TRuleSheet.PassedCount_: Integer;
var
  I, N: Integer;
  R: TQaResult;
  Failed: Boolean;
begin
  Result := 0;
  if FCore = nil then
      Exit;
  R := FCore.Result_(FIdx);
  for I := 0 to RULE_COUNT - 1 do
    begin
      Failed := False;
      for N := 0 to High(R.Fails) do
        if R.Fails[N].RuleIdx = I then
            Failed := True;
      if not Failed then
          Inc(Result);
    end;
end;

procedure TRuleSheet.Paint;
var
  I, Y, H, W, Rh: Integer;
  Rule: TQaRule;
  Box: TRect;
  Passed: Boolean;
  Ev, Txt: string;
begin
  Canvas.Brush.Color := HostColor_(Self);
  Canvas.FillRect(ClientRect);
  if FCore = nil then
      Exit;
  W := Width;
  Rh := RowH_;

  SetFont_(Canvas, 9, C_MUTED);
  DrawFit_(Canvas, Rect(34, 2, 160, 18), '规则（权重）');
  DrawFit_(Canvas, Rect(160, 2, W - 8, 18), '判定与证据');
  Canvas.Pen.Color := C_LINE;
  Canvas.MoveTo(8, 19);
  Canvas.LineTo(W - 8, 19);

  for I := 0 to RULE_COUNT - 1 do
    begin
      Y := 20 + I * Rh;
      if Y + Rh > Height then
          Break;
      H := Rh;
      Rule := FCore.Rule_(I);
      { One call answers both questions: did it pass, and what is the evidence. }
      if not FCore.RuleVerdict_(FIdx, I, Passed, Ev) then
          Passed := True;

      Box := Rect(10, Y + (H - 20) div 2, 30, Y + (H - 20) div 2 + 20);
      if Passed then
          RoundBox_(Canvas, Box, 4, Blend_(C_GREEN, clWhite, 88),
            Blend_(C_GREEN, clWhite, 60))
      else
          RoundBox_(Canvas, Box, 4, Blend_(C_RED, clWhite, 90),
            Blend_(C_RED, clWhite, 62));
      SetFont_(Canvas, 9, C_GREEN, True);
      if not Passed then
          Canvas.Font.Color := C_RED;
      DrawFit_(Canvas, Box, IfThenStr(Passed, '✓', '✗'), alCenter);

      SetFont_(Canvas, 9, C_INK);
      DrawFit_(Canvas, Rect(36, Y, 175, Y + H),
        Format('%s（%d）', [Rule.Cap, Rule.Weight]));

      if Passed then
        begin
          SetFont_(Canvas, 9, C_SLATE);
          Txt := '通过';
          if Rule.Kind = qkMustNot then
              Txt := '通过 · 禁语未出现';
          DrawFit_(Canvas, Rect(178, Y, W - 8, Y + H), Txt);
        end
      else
        begin
          SetFont_(Canvas, 9, C_RED);
          DrawFit_(Canvas, Rect(178, Y, W - 8, Y + H), Ev);
        end;

      if I < RULE_COUNT - 1 then
        begin
          Canvas.Pen.Color := Blend_(C_LINE, clWhite, 50);
          Canvas.MoveTo(10, Y + H - 1);
          Canvas.LineTo(W - 8, Y + H - 1);
        end;
    end;
end;

{ ------------------------------------------------------------------------- }
{ form                                                                        }
{ ------------------------------------------------------------------------- }

procedure TQaForm.DoFormCreate(Sender: TObject);
begin
  FCore := TQaCore.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { The layout below is only truthful down to this size; smaller would clip. }
  Constraints.MinWidth := 980;
  Constraints.MinHeight := 620;

  FSessionList.Bind(FCore);
  FSessionList.OnSelect := DoSelect;
  FRuleSheet.Bind(FCore, 0);
  FVerdict.Text := '尚未载入。';

  { Readability pass first, geometry second: the palette walk can change a font
    and a label's measured width depends on it. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  LayoutDesk;
  RefreshKpis;
  ActiveControl := nil;
  SetStatus('就绪：点「载入会话」开始质检。');
end;

procedure TQaForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ One layout function for design time, resize and the self test.  Every size is
  derived from ClientWidth/ClientHeight, so no control needs an absolute path
  from the .lfm beyond the initial geometry. }
procedure TQaForm.LayoutDesk;
var
  Avail, I, KpiW, X, CardTop, CardBottom, VerdictH, RuleH, LeftW, RightW: Integer;
  HeadH, CmdH, KpiTop, KpiH, FootH, BtnTop: Integer;
begin
  if (FListCard = nil) or (ClientWidth <= 0) or (ClientHeight <= 0) then
      Exit;

  { Two modes, not a continuum: at 748 px the desk gets its comfortable bands,
    below 700 it switches to a compact set.  Everything below is derived from
    these five numbers, so a row can never end up outside its card. }
  if ClientHeight < 700 then
    begin
      HeadH := 48;
      CmdH := 44;
      KpiTop := 96;
      KpiH := 70;
      CardTop := 178;
      FootH := 96;
    end
  else
    begin
      HeadH := 56;
      CmdH := 48;
      KpiTop := 112;
      KpiH := 78;
      CardTop := 198;
      FootH := 108;
    end;

  FHeader.SetBounds(0, 0, ClientWidth, HeadH);
  FTitle.SetBounds(18, 4, 320, HeadH - 26);
  FSub.SetBounds(20, HeadH - 20, ClientWidth - 470, 18);
  FHeaderStat.SetBounds(ClientWidth - 420, (HeadH - 18) div 2, 280, 18);
  FClose.SetBounds(ClientWidth - 124, (HeadH - 32) div 2, 108, 32);

  FCommand.SetBounds(0, HeadH, ClientWidth, CmdH);
  BtnTop := (CmdH - 30) div 2;
  FLoadButton.SetBounds(12, BtnTop, 104, 30);
  FCheckButton.SetBounds(124, BtnTop, 104, 30);
  FRunAllButton.SetBounds(236, BtnTop, 104, 30);
  FExportButton.SetBounds(348, BtnTop, 104, 30);
  FCommandHint.SetBounds(472, BtnTop + 6, ClientWidth - 490, 18);

  { Four KPI cards across, 8 px gutters. }
  Avail := ClientWidth - 24;
  if Avail < 700 then
      Avail := 700;
  KpiW := (Avail - 3 * 8) div 4;
  for I := 0 to 3 do
    begin
      X := 12 + I * (KpiW + 8);
      KpiPanel_(I).SetBounds(X, KpiTop, KpiW, KpiH);
      KpiVal_(I).SetBounds(14, 6, KpiW - 28, KpiH - 40);
      KpiNote_(I).SetBounds(14, KpiH - 32, KpiW - 28, 18);
    end;

  CardBottom := ClientHeight - FootH - 12;
  if CardBottom - CardTop < 300 then
      CardBottom := CardTop + 300;

  LeftW := Avail * 42 div 100;
  if LeftW < 400 then
      LeftW := 400;
  RightW := Avail - LeftW - 12;
  if RightW < 360 then
    begin
      RightW := 360;
      LeftW := Avail - RightW - 12;
    end;

  FListCard.SetBounds(12, CardTop, LeftW, CardBottom - CardTop);
  FListTitle.SetBounds(12, 8, LeftW - 26, 22);
  FSessionList.SetBounds(10, 42, LeftW - 20, FListCard.Height - 52);

  { The audit sheet keeps seven readable rows; the verdict card keeps room for
    the session line and the fix line, which is the reason the card exists. }
  VerdictH := 102;
  if CardBottom - CardTop < 340 then
      VerdictH := 96;
  RuleH := (CardBottom - CardTop) - VerdictH - 8;

  FRuleCard.SetBounds(12 + LeftW + 12, CardTop, RightW, RuleH);
  FRuleTitle.SetBounds(12, 8, RightW - 26, 22);
  FRuleSheet.SetBounds(10, 42, RightW - 20, RuleH - 52);

  FVerdictCard.SetBounds(12 + LeftW + 12, CardTop + RuleH + 8, RightW, VerdictH);
  FVerdictTitle.SetBounds(12, 8, RightW - 26, 22);
  { The verdict is two lines by construction (session line + fix line) and at most
    three when the fix wraps; the box is sized for that, so no scrollbar sits on
    top of the text. }
  FVerdict.SetBounds(14, 38, RightW - 28, VerdictH - 44);

  FSummary.SetBounds(12, ClientHeight - FootH + 2, ClientWidth - 24, 20);
  FStatus.SetBounds(12, ClientHeight - FootH + 24, ClientWidth - 24, 20);
  FHelp.SetBounds(12, ClientHeight - FootH + 46, ClientWidth - 24, FootH - 52);
end;

function TQaForm.KpiPanel_(const I: Integer): TPanel;
begin
  case I of
    1: Result := FKpiPass;
    2: Result := FKpiRisk;
    3: Result := FKpiBan;
  else
    Result := FKpiScore;
  end;
end;

function TQaForm.KpiVal_(const I: Integer): TLabel;
begin
  case I of
    1: Result := FKpiPassVal;
    2: Result := FKpiRiskVal;
    3: Result := FKpiBanVal;
  else
    Result := FKpiScoreVal;
  end;
end;

function TQaForm.KpiNote_(const I: Integer): TLabel;
begin
  case I of
    1: Result := FKpiPassNote;
    2: Result := FKpiRiskNote;
    3: Result := FKpiBanNote;
  else
    Result := FKpiScoreNote;
  end;
end;

procedure TQaForm.RefreshKpis;
begin
  if not FLoaded then
    begin
      KpiVal_(0).Caption := '平均分: 0';
      KpiVal_(1).Caption := Format('合格率: 0/%d', [QA_COUNT]);
      KpiVal_(2).Caption := '高风险: 0';
      KpiVal_(3).Caption := '禁语命中: 0 次';
      KpiVal_(0).Font.Color := C_SLATE;
      KpiVal_(1).Font.Color := C_SLATE;
      KpiVal_(2).Font.Color := C_SLATE;
      KpiVal_(3).Font.Color := C_SLATE;
      Exit;
    end;
  KpiVal_(0).Caption := Format('平均分: %d', [FCore.AvgScore]);
  KpiVal_(0).Font.Color := ScoreInk_(FCore.AvgScore);
  KpiVal_(1).Caption := Format('合格率: %d/%d', [FCore.PassCount, QA_COUNT]);
  KpiVal_(1).Font.Color := C_GREEN;
  KpiVal_(2).Caption := Format('高风险: %d', [FCore.HighRisk]);
  if FCore.HighRisk = 0 then
      KpiVal_(2).Font.Color := C_GREEN
  else
      KpiVal_(2).Font.Color := C_RED;
  KpiVal_(3).Caption := Format('禁语命中: %d 次', [FCore.BanHits]);
  if FCore.BanHits = 0 then
      KpiVal_(3).Font.Color := C_GREEN
  else
      KpiVal_(3).Font.Color := C_AMBER;
end;

procedure TQaForm.RefreshSummary;
begin
  if FLoaded then
      FSummary.Caption := '汇总：' + FCore.SummaryLine_
  else
      FSummary.Caption := '汇总：尚未质检。';
end;

procedure TQaForm.ShowDetail(const Idx: Integer);
var
  R: TQaResult;
  S: TQaSession;
begin
  if (Idx < 0) or (Idx >= QA_COUNT) then
      Exit;
  S := FCore.Session_(Idx);
  R := FCore.Result_(Idx);
  FRuleSheet.Bind(FCore, Idx);
  FVerdict.Text :=
    Format('%s（%s，%s）：%d 分，%s。', [S.ID, S.Channel, S.Agent, R.Score, R.Risk]) +
    sLineBreak + FCore.FixLine_(Idx);
end;

procedure TQaForm.SetStatus(const Text_: string);
begin
  if FStatus = nil then
      Exit;
  FStatus.Caption := Text_;
  FStatus.Update;
  Application.ProcessMessages;
end;

procedure TQaForm.PrepareAndRun(const Info_: string);
var
  Rpt: string;
begin
  FLoaded := FCore.Prepare_(Rpt);
  if not FLoaded then
    begin
      SetStatus('载入失败：' + Rpt);
      Exit;
    end;
  FCore.RunAll_;
  RefreshKpis;
  RefreshSummary;
  FSessionList.Invalidate;
  ShowDetail(FSelIdx);
  SetStatus(Info_ + FCore.SummaryLine_);
end;

procedure TQaForm.DoSelect(Sender: TObject; const Index: Integer);
begin
  FSelIdx := Index;
  ShowDetail(FSelIdx);
  SetStatus(Format('已选 %s：%d 分，%s｜%s',
    [FCore.Session_(Index).ID, FCore.Result_(Index).Score,
     FCore.Result_(Index).Risk, FCore.FixLine_(Index)]));
end;

procedure TQaForm.DoLoadClick(Sender: TObject);
begin
  PrepareAndRun('已载入并质检 ' + IntToStr(QA_COUNT) + ' 通会话；');
end;

procedure TQaForm.DoCheckClick(Sender: TObject);
begin
  if not FLoaded then
    begin
      DoLoadClick(Sender);
      Exit;
    end;
  FCore.RunAll_;
  RefreshKpis;
  RefreshSummary;
  FSessionList.Invalidate;
  ShowDetail(FSelIdx);
  SetStatus(Format('质检完成：高风险 %d 通，禁语 %d 次，用时 %d ms。',
    [FCore.HighRisk, FCore.BanHits, FCore.ElapsedMs]));
end;

procedure TQaForm.DoRunAllClick(Sender: TObject);
var
  Rpt: string;
begin
  if not FLoaded then
    begin
      FLoaded := FCore.Prepare_(Rpt);
      if not FLoaded then
        begin
          SetStatus('载入失败：' + Rpt);
          Exit;
        end;
    end;
  FCore.RunAll_;
  RefreshKpis;
  RefreshSummary;
  FSessionList.Invalidate;
  ShowDetail(FSelIdx);
  FLastCsv := ExeSideFile('qa.csv');
  if FCore.WriteCsv_(FLastCsv, FLastRows) then
      SetStatus(Format('全流程完成：载入 → 质检 → 导出 %d 行；%s',
        [FLastRows, FCore.SummaryLine_]))
  else
      SetStatus('全流程：质检完成，但导出失败。');
end;

procedure TQaForm.DoExportClick(Sender: TObject);
begin
  if not FLoaded then
    begin
      DoRunAllClick(Sender);
      Exit;
    end;
  FLastCsv := ExeSideFile('qa.csv');
  if FCore.WriteCsv_(FLastCsv, FLastRows) then
      SetStatus(Format('已导出 %d 行：%s', [FLastRows, ExtractFileName(FLastCsv)]))
  else
      SetStatus('导出失败：还没跑过质检。');
end;

procedure TQaForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TQaForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop on a dead pointer. }
  Action := caHide;
  Application.Terminate;
end;

procedure TQaForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

procedure TQaForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

{ ------------------------------------------------------------------------- }
{ self test                                                                   }
{ ------------------------------------------------------------------------- }

function TQaForm.RunChecks(out Total_, Fails_: Integer): string;
var
  Checks: TPortChecks;
  I, W, Rows, Cols, Passed, Sum, Perfect, RiskOk: Integer;
  R: TQaResult;
  L: TStringList;
  Head: string;
  Csv: string;
  Wired: Boolean;
  KpiOk: Boolean;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FLoaded, FCore.InitReport);
    Checks.Check('sessions', FCore.SessionCount_ = QA_COUNT,
      Format('n=%d', [FCore.SessionCount_]));

    { The weights are the whole scoring model: if they do not add to 100 the
      "100 起扣" promise is a lie. }
    W := 0;
    for I := 0 to RULE_COUNT - 1 do
        Inc(W, FCore.Rule_(I).Weight);
    Checks.Check('weights', W = RULE_TOTAL, Format('sum=%d', [W]));

    FCore.RunAll_;
    Checks.Check('avg.range', (FCore.AvgScore > 0) and (FCore.AvgScore <= 100),
      Format('avg=%d', [FCore.AvgScore]));
    Checks.Check('highrisk', FCore.HighRisk >= 2, Format('n=%d', [FCore.HighRisk]));
    Checks.Check('ban', FCore.BanHits >= 3, Format('n=%d', [FCore.BanHits]));
    Checks.Check('pass', (FCore.PassCount > 0) and (FCore.PassCount < QA_COUNT),
      Format('%d/%d', [FCore.PassCount, QA_COUNT]));

    Sum := 0;
    Perfect := 0;
    RiskOk := 0;
    for I := 0 to QA_COUNT - 1 do
      begin
        R := FCore.Result_(I);
        Inc(Sum, R.Score);
        if (R.Score < 0) or (R.Score > 100) then
            Checks.Check('score.range.' + IntToStr(I), False,
              Format('%d', [R.Score]));
        if R.Score = 100 then
          begin
            Inc(Perfect);
            Checks.Check('clean.' + IntToStr(I), Length(R.Fails) = 0,
              Format('fails=%d', [Length(R.Fails)]));
          end;
        if R.Risk = '高风险' then
            Checks.Check('risk.consistent.' + IntToStr(I), R.Score < PASS_GATE,
              Format('%d', [R.Score]));
        { The four rules of thumb the desk advertises, per session. }
        if (R.Risk = '优') = (R.Score >= 90) then
            Inc(RiskOk);
      end;
    Checks.Check('avg.exact', (Sum div QA_COUNT) = FCore.AvgScore,
      Format('%d div %d', [Sum, QA_COUNT]));
    Checks.Check('risk.bands', RiskOk = QA_COUNT, Format('%d/%d', [RiskOk, QA_COUNT]));

    { A rule engine that fails a good call is worse than no QA at all: the two
      clean sessions must stay above 90 and the two worst below the gate. }
    Checks.Check('clean.first', FCore.Result_(0).Score >= 90,
      Format('%d', [FCore.Result_(0).Score]));
    Checks.Check('clean.ninth', FCore.Result_(8).Score >= 90,
      Format('%d', [FCore.Result_(8).Score]));
    Checks.Check('ban.worst', FCore.Result_(1).Score < PASS_GATE,
      Format('%d', [FCore.Result_(1).Score]));
    Checks.Check('ban.second', FCore.Result_(7).Score < PASS_GATE,
      Format('%d', [FCore.Result_(7).Score]));

    Checks.Check('fix.line', Pos('禁语', FCore.FixLine_(1)) > 0,
      FitWidth_(Canvas, FCore.FixLine_(1), 900));
    Checks.Check('fix.none', Pos('全过', FCore.FixLine_(0)) > 0, 'clean session');

    { Evidence must be a real substring of the session, not a synthesised label:
      the whole point is that a supervisor can find the phrase. }
    R := FCore.Result_(1);
    Checks.Check('evidence.real',
      (Length(R.Fails) > 0) and (Pos('不知道', R.Fails[3].Evidence) > 0),
      IfThenStr(Length(R.Fails) > 3, R.Fails[3].Evidence, 'no fail[3]'));
    { The evidence window is 18 characters plus up to two ellipses; a byte slice
      would have produced more bytes for the same count. }
    Checks.Check('evidence.width', Length(R.Fails[3].Evidence) <= 6 + 18 * 3 + 6,
      Format('bytes=%d', [Length(R.Fails[3].Evidence)]));

    Csv := ExeSideFile('qa.csv');
    DeleteFile(Csv);
    Checks.Check('csv.write', FCore.WriteCsv_(Csv, Rows) and (Rows = QA_COUNT),
      ExtractFileName(Csv));
    if FileExists(Csv) then
      begin
        L := TStringList.Create;
        try
          L.LoadFromFile(Csv);
          Head := L[0];
          Cols := Length(Head) - Length(StringReplace(Head, ',', '',
            [rfReplaceAll])) + 1;
          Checks.Check('csv.header', Cols = 11, Format('cols=%d', [Cols]));
          Checks.Check('csv.header.clean', Pos('idx', Head) = 1, Head);
          Checks.Check('csv.rows', L.Count = QA_COUNT + 2,
            Format('lines=%d', [L.Count]));
          Checks.Check('csv.summary', Pos('平均', L[L.Count - 1]) > 0, 'tail line');
          { Row 0 must carry its own score, so the header really ended. }
          Checks.Check('csv.first', Pos(',S-5291,', L[1]) > 0, L[1]);
        finally
          L.Free;
        end;
      end
    else
        Checks.Check('csv.exists', False, Csv);

    { A second run must reproduce the same average. }
    W := FCore.AvgScore;
    FCore.RunAll_;
    Checks.Check('deterministic', W = FCore.AvgScore,
      Format('%d vs %d', [W, FCore.AvgScore]));

    { The two views are bound to the core, and the sheet agrees with the result
      record it paints. }
    Checks.Check('ui.rows', FSessionList.Sel = 0, Format('sel=%d', [FSessionList.Sel]));
    Passed := FRuleSheet.PassedCount_;
    Checks.Check('ui.sheet', Passed = RULE_COUNT - Length(FCore.Result_(0).Fails),
      Format('passed=%d fails=%d', [Passed, Length(FCore.Result_(0).Fails)]));

    { Selecting row 7 must move the sheet with it: a stale sheet is the classic
      "click does nothing" bug from 526. }
    FSessionList.Sel := 7;
    DoSelect(FSessionList, 7);
    Checks.Check('ui.select', (FRuleSheet.Idx = 7) and
      (Pos('S-5298', FVerdict.Text) = 1),
      FitWidth_(Canvas, FVerdict.Text, 900));

    KpiOk := (Pos('61', KpiVal_(0).Caption) > 0) or (FCore.AvgScore = 0);
    Checks.Check('ui.kpi', Pos(IntToStr(FCore.AvgScore), KpiVal_(0).Caption) > 0,
      KpiVal_(0).Caption);

    { 526 taught us a duplicated OnClick in a hand-written .lfm can leave a button
      inert; make the wiring prove itself by pressing it. }
    Wired := Assigned(FRunAllButton.OnClick) and Assigned(FExportButton.OnClick) and
      (TMethod(FRunAllButton.OnClick).Code <> TMethod(FExportButton.OnClick).Code);
    DeleteFile(Csv);
    if Assigned(FRunAllButton.OnClick) then
        FRunAllButton.OnClick(FRunAllButton);
    Checks.Check('buttons', Wired and FileExists(Csv),
      Format('distinct=%d csv=%s', [Ord(Wired),
        IfThenStr(FileExists(Csv), 'yes', 'no')]));
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    Total_ := Checks.PassCount + Checks.FailCount;
    Fails_ := Checks.FailCount;
    Result := Checks.Report;
  finally
    Checks.Free;
  end;
end;

procedure TQaForm.SetupDemo;
var
  Total, Fails: Integer;
  Report, Line, Head: string;
  Arg: string;
  I: Integer;
begin
  DoFormCreate(nil);
  LayoutDesk;

  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(250);
      PrepareAndRun('自检已载入；');
      Report := RunChecks(Total, Fails);
      SaveFormPng(Self, ExeSideFile('selftest.png'));
      Head := 'summary=' + FCore.SummaryLine_ + sLineBreak;
      Line := '';
      for I := 0 to QA_COUNT - 1 do
          Line := Line + Format('s%d %s score=%d risk=%s fails=%d chars=%d' +
            sLineBreak, [I + 1, FCore.Session_(I).ID, FCore.Result_(I).Score,
            FCore.Result_(I).Risk, Length(FCore.Result_(I).Fails),
            FCore.Result_(I).Chars]);
      { TPortChecks.Report already ends with the CHECKS/TOTAL_FAIL/result trailer,
        so it is not repeated here. }
      SaveUtf8Text(ExeSideFile('selftest.txt'), Head + Line +
        '--- checks' + sLineBreak + Report);
      Application.Terminate;
      Exit;
    end;

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(200);
      FLoadButton.Click;
      FCheckButton.Click;
      FExportButton.Click;
      FRunAllButton.Click;
      Application.ProcessMessages;
      FSessionList.Sel := 7;
      DoSelect(FSessionList, 7);
      FSessionList.Invalidate;
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      SaveUtf8Text(ExeSideFile('clicks.txt'), Format(
        'CLICKS=4' + sLineBreak + 'SELECTED=%d' + sLineBreak +
        'STATUS=%s' + sLineBreak + 'SUMMARY=%s' + sLineBreak +
        'VERDICT=%s' + sLineBreak + 'CSV=%s',
        [FSelIdx, FStatus.Caption, FSummary.Caption, FVerdict.Text,
         ExtractFileName(FLastCsv)]));
      Application.Terminate;
      Exit;
    end;

  if HasArg('--resize') then
    begin
      Show;
      Application.ProcessMessages;
      PrepareAndRun('窄窗；');
      Width := 980;
      Height := 620;
      LayoutDesk;
      Application.ProcessMessages;
      Sleep(250);
      SaveFormPng(Self, ExeSideFile('resize.png'));
      SaveUtf8Text(ExeSideFile('resize.txt'), Format(
        'CW=%d CH=%d' + sLineBreak +
        'list=%dx%d rowH=%d needs=%d fits=%s' + sLineBreak +
        'rule=%dx%d sheet=%dx%d rowH=%d needs=%d fits=%s' + sLineBreak +
        'verdict=%dx%d' + sLineBreak +
        'right_sum=%d (avail %d)',
        [ClientWidth, ClientHeight, FListCard.Width, FListCard.Height,
         FSessionList.RowH_, 22 + QA_COUNT * FSessionList.RowH_,
         IfThenStr(22 + QA_COUNT * FSessionList.RowH_ <= FSessionList.Height, 'yes', 'NO'),
         FRuleCard.Width, FRuleCard.Height, FRuleSheet.Width, FRuleSheet.Height,
         FRuleSheet.RowH_, 20 + RULE_COUNT * FRuleSheet.RowH_,
         IfThenStr(20 + RULE_COUNT * FRuleSheet.RowH_ <= FRuleSheet.Height, 'yes', 'NO'),
         FVerdictCard.Width, FVerdictCard.Height,
         FListCard.Width + 12 + FRuleCard.Width, ClientWidth - 24]));
      Application.Terminate;
      Exit;
    end;

  Arg := ArgValue('--shot=');
  if (Arg <> '') or HasArg('--shot') then
    begin
      PrepareAndRun('截图；');
      Show;
      Application.ProcessMessages;
      Sleep(200);
      if Arg = '' then
          Arg := ExeSideFile('screen.png');
      SaveFormPng(Self, Arg);
      Application.Terminate;
      Exit;
    end;

  PrepareAndRun('已载入并质检；');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

initialization
  { The desk lives in a .lfm, so the streamer must know these classes by name. }
  RegisterClass(TSessionList);
  RegisterClass(TRuleSheet);

end.
