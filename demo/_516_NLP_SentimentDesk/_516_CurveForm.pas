unit _516_CurveForm;

{
  Demo 516 - sentence level sentiment curve, LCL edition.

  One long review goes in, a curve comes out: every sentence is scored on its
  own, drawn as a bar above or below the zero line, and the neutral band is a
  slider so the reader can see how much of the text reads as "opinion" instead of
  "statement".

  Modes: --selftest, --clicks, --shot=<file>, normal message loop.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings,
  _516_CurveCore, NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TCurveForm = class(TForm)
  published
    // Every control and event named in the .lfm has to be published.
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FBandLabel: TLabel;
    FBandSlider: TScrollBar;
    FBarRight: TLabel;

    FKpiSent: TPanel;
    FSentCap: TLabel;
    FSentVal: TLabel;
    FSentSub: TLabel;
    FKpiTotal: TPanel;
    FTotalCap: TLabel;
    FTotalVal: TLabel;
    FTotalSub: TLabel;
    FKpiPos: TPanel;
    FPosCap: TLabel;
    FPosVal: TLabel;
    FPosSub: TLabel;
    FKpiNeg: TPanel;
    FNegCap: TLabel;
    FNegVal: TLabel;
    FNegSub: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FListHead: TPaintBox;
    FGrid: TStringGrid;

    FCurveCard: TPanel;
    FCurveTitle: TLabel;
    FCurve: TPaintBox;
    FHitLabel: TLabel;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoBandChange(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoListHeadPaint(Sender: TObject);
    procedure DoCurvePaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FCore: TCurveCore;
    FReport: string;
    FLastCsv: string;
    FSelRow: Integer;

    procedure BuildUI;
    procedure PaintCurve_(cv: TCanvas; const W, H: Integer);
    procedure SetStatus(const Text_: string);
    procedure RefreshKpis;
    procedure FillGrid;
    procedure SelectRow(const Index: Integer);
    procedure UpdateSummary;
    procedure ShowSentence(const Index: Integer);
    procedure RunAnalyze(const Banner: string);
    function RunSelfTest: Integer;
    function OutputPath(const FileName: string): string;
    function SaveCurveShot(const FileName: string): Boolean;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  CurveForm: TCurveForm;

implementation

{$R *.lfm}

const
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_RED = TColor($000000A0);
  C_AMBER = TColor($00005080);
  C_ROW_SEL = TColor($00EAF3FB);

  ColNo = 0;
  ColText = 1;
  ColScore = 2;
  ColVerdict = 3;

function Plus_(const V: Double): string;
begin
  if V >= 0 then
      Result := '+' + Format('%.2f', [V])
  else
      Result := Format('%.2f', [V]);
end;

{ Truncates on a UTF-8 code point boundary; LCL has no DT_END_ELLIPSIS for
  TCanvas.TextRect and cutting bytes would leave a broken character. }
function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  cut, i: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  cut := Length(S);
  while cut > 1 do
    begin
      i := cut - 1;
      while (i > 0) and ((Ord(S[i]) and $C0) = $80) do
          Dec(i);
      cut := i;
      if cv.TextWidth(Copy(S, 1, cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TCurveForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TCurveCore.Create;
  FReport := '';
  FSelRow := -1;
  Caption := 'NLP 516 情感曲线台';
  Application.Title := Caption;
end;

function TCurveForm.OutputPath(const FileName: string): string;
begin
  Result := ExeSideFile(FileName);
end;

procedure TCurveForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
  Application.ProcessMessages;
end;

procedure TCurveForm.BuildUI;
begin
  // Data only; geometry, captions and event links live in the .lfm.
  SetCard_(FSentCap, FSentVal, FSentSub, '句子数', '—', '按句号/问叹号切分', C_ACCENT);
  SetCard_(FTotalCap, FTotalVal, FTotalSub, '均分', '—', '每句命中词的平均强度', C_INK);
  SetCard_(FPosCap, FPosVal, FPosSub, '正句', '—', '高于中性带的句子', C_GREEN);
  SetCard_(FNegCap, FNegVal, FNegSub, '负/混', '—', '偏负与褒贬同句', C_RED);

  FBandSlider.Min := 0;
  FBandSlider.Max := 100;
  FBandSlider.Position := 30;
  FBandSlider.Kind := sbHorizontal;
  FBandLabel.Caption := Format('中性带 ±%.2f', [FCore.NeutralBand_]);

  // 370 px of columns in 392 px: the vertical scrollbar needs about 17 px, and a
  // column that overflows hides the verdict behind it.
  FGrid.ColWidths[ColNo] := 32;
  FGrid.ColWidths[ColText] := 280;
  FGrid.ColWidths[ColScore] := 72;
  FGrid.ColWidths[ColVerdict] := 60;
  FGrid.RowCount := 1;
  FGrid.Cells[ColText, 0] := '（尚未分析）';

  RefreshKpis;
  UpdateSummary;
  ActiveControl := nil;
end;

{ One paint routine for the window and for the offscreen preview: a TPaintBox
  canvas is only valid while the control paints. }
procedure TCurveForm.PaintCurve_(cv: TCanvas; const W, H: Integer);
var
  I, N, BW, Gap, ZeroY, Top_, Th: Integer;
  MaxAbs, V, Scale: Double;
  R, R2: TRect;
  Col: TColor;
  function Center(const S_: string; const RC: TRect): Integer;
  begin
    Result := RC.Left + ((RC.Right - RC.Left) - cv.TextWidth(S_)) div 2;
  end;
begin
  cv.Brush.Color := clWhite;
  cv.Brush.Style := bsSolid;
  cv.FillRect(0, 0, W, H);
  ZeroY := H div 2;

  // baseline first, so the bars sit on top of it
  cv.Pen.Color := C_LINE;
  cv.Pen.Style := psSolid;
  cv.MoveTo(0, ZeroY);
  cv.LineTo(W, ZeroY);

  N := FCore.Count_;
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 11;
  cv.Font.Style := [];
  if N = 0 then
    begin
      cv.Font.Color := C_MUTED;
      cv.Brush.Style := bsClear;
      R2 := Rect(0, 0, W, H);
      cv.TextRect(R2, Center('还没有分析，点「分析」', R2),
        (H - cv.TextHeight('还')) div 2, '还没有分析，点「分析」');
      Exit;
    end;

  MaxAbs := 0.5;
  for I := 0 to N - 1 do
      if Abs(FCore.Row_(I).Score) > MaxAbs then
          MaxAbs := Abs(FCore.Row_(I).Score);

  Gap := 8;
  BW := (W - Gap * (N + 1)) div N;
  if BW < 6 then
      BW := 6;
  Scale := (H / 2 - 24) / MaxAbs;
  Th := cv.TextHeight('9');

  for I := 0 to N - 1 do
    begin
      V := FCore.Row_(I).Score;
      if FCore.Row_(I).Polarity = 2 then
          Col := C_AMBER
      else if FCore.Row_(I).Polarity > 0 then
          Col := C_GREEN
      else if FCore.Row_(I).Polarity < 0 then
          Col := C_RED
      else
          Col := C_LINE;
      Top_ := ZeroY - Round(V * Scale);
      if Top_ < 18 then
          Top_ := 18;
      if Top_ > H - 18 then
          Top_ := H - 18;
      R := Rect(Gap + I * (BW + Gap), Min(Top_, ZeroY),
        Gap + I * (BW + Gap) + BW, Max(Top_, ZeroY));
      if R.Bottom = R.Top then
          R.Bottom := R.Top + 2;
      cv.Brush.Color := Col;
      cv.Brush.Style := bsSolid;
      cv.Pen.Style := psClear;
      cv.RoundRect(R.Left, R.Top, R.Right, R.Bottom, 6, 6);
      cv.Pen.Style := psSolid;

      // Index under every bar: a curve a reader cannot map back to a sentence is
      // decoration.
      cv.Font.Color := C_MUTED;
      cv.Brush.Style := bsClear;
      R2 := Rect(R.Left - 2, H - 16, R.Right + 2, H - 2);
      if (R2.Right - R2.Left) >= cv.TextWidth(IntToStr(I + 1)) + 2 then
          cv.TextRect(R2, Center(IntToStr(I + 1), R2),
            R2.Top + ((R2.Bottom - R2.Top) - Th) div 2, IntToStr(I + 1));
    end;

  // the strongest sentence of each sign gets a label, clamped inside the canvas
  if FCore.MaxIndex_ >= 0 then
    begin
      I := FCore.MaxIndex_;
      V := FCore.Row_(I).Score;
      cv.Font.Color := C_GREEN;
      R2 := Rect(Gap + I * (BW + Gap) - 24,
        Max(0, ZeroY - Round(V * Scale) - 18),
        Gap + I * (BW + Gap) + BW + 40, Max(0, ZeroY - Round(V * Scale) - 2));
      cv.TextRect(R2, Center('最高 ' + Plus_(V), R2),
        R2.Top + ((R2.Bottom - R2.Top) - Th) div 2, '最高 ' + Plus_(V));
    end;
  if FCore.MinIndex_ >= 0 then
    begin
      I := FCore.MinIndex_;
      V := FCore.Row_(I).Score;
      cv.Font.Color := C_RED;
      R2 := Rect(Gap + I * (BW + Gap) - 24,
        Min(H - 18, ZeroY - Round(V * Scale) + 2),
        Gap + I * (BW + Gap) + BW + 40,
        Min(H - 2, ZeroY - Round(V * Scale) + 18));
      cv.TextRect(R2, Center('最低 ' + Plus_(V), R2),
        R2.Top + ((R2.Bottom - R2.Top) - Th) div 2, '最低 ' + Plus_(V));
    end;
end;

procedure TCurveForm.DoCurvePaint(Sender: TObject);
var
  PB: TPaintBox;
begin
  PB := Sender as TPaintBox;
  PaintCurve_(PB.Canvas, PB.Width, PB.Height);
end;

procedure TCurveForm.DoListHeadPaint(Sender: TObject);
const
  C_TXT: array[0..3] of string = ('#', '句子', '分值', '判断');
var
  PB: TPaintBox;
  I, L, R, Th: Integer;
begin
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 12;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_SLATE;
  Th := PB.Canvas.TextHeight('句子');
  for I := 0 to 3 do
    begin
      L := FGrid.CellRect(I, 0).Left;
      if I = 3 then
          R := PB.Width
      else
          R := FGrid.CellRect(I + 1, 0).Left;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, C_TXT[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TCurveForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Row: TSentRow;
  S: string;
  Th: Integer;
begin
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCore.Count_) then
      Exit;
  Row := FCore.Row_(ARow);

  if gdSelected in State then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);

  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 11;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('句');

  case ACol of
    ColNo:
      begin
        S := IntToStr(ARow + 1);
        G.Canvas.Font.Color := C_SLATE;
      end;
    ColText:
      begin
        // Cut by pixel width, not by bytes: a 22-byte limit breaks a character in
        // half and the label shows a replacement box.
        S := Row.Text_;
        G.Canvas.Font.Color := C_INK;
      end;
    ColScore:
      begin
        S := Plus_(Row.Score);
        if Row.Score > 0 then
            G.Canvas.Font.Color := C_GREEN
        else if Row.Score < 0 then
            G.Canvas.Font.Color := C_RED
        else
            G.Canvas.Font.Color := C_SLATE;
      end;
    ColVerdict:
      begin
        { 2 is also > 0, so the mixed case has to come first; the Delphi original
          tested > 0 first and its 混 branch was unreachable (the bar was amber
          while the column said 正). }
        if Row.Polarity = 2 then
          begin
            S := '混';
            G.Canvas.Font.Color := C_AMBER;
          end
        else if Row.Polarity > 0 then
          begin
            S := '正';
            G.Canvas.Font.Color := C_GREEN;
          end
        else if Row.Polarity < 0 then
          begin
            S := '负';
            G.Canvas.Font.Color := C_RED;
          end
        else
          begin
            S := '中';
            G.Canvas.Font.Color := C_SLATE;
          end;
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  G.Canvas.TextRect(Rect, Rect.Left + 6,
    Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
    Fit_(G.Canvas, S, Rect.Right - Rect.Left - 10));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TCurveForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (Row >= 0) and (Row < FCore.Count_) then
    begin
      FSelRow := Row;
      ShowSentence(Row);
    end;
end;

procedure TCurveForm.DoBandChange(Sender: TObject);
begin
  FCore.SetBand_(FBandSlider.Position / 100.0);
  FBandLabel.Caption := Format('中性带 ±%.2f', [FCore.NeutralBand_]);
  RefreshKpis;
  FillGrid;
  FCurve.Invalidate;
  UpdateSummary;
  SetStatus(Format('中性带 ±%.2f：正 %d / 中 %d / 负 %d / 混 %d',
    [FCore.NeutralBand_, FCore.PosCount_, FCore.NeutralCount_, FCore.NegCount_,
     FCore.MixedCount_]));
end;

procedure TCurveForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TCurveForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TCurveForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TCurveForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TCurveForm.RefreshKpis;
begin
  SetCard_(FSentCap, FSentVal, FSentSub, '句子数', IntToStr(FCore.Count_),
    Format('%d 字 · 平均 %.0f 字/句', [Length(FCore.SampleText_),
      Length(FCore.SampleText_) / Max(1, FCore.Count_)]), C_ACCENT);
  SetCard_(FTotalCap, FTotalVal, FTotalSub, '均分', Plus_(FCore.AvgScore_),
    Format('中性 %d 句', [FCore.NeutralCount_]), C_INK);
  SetCard_(FPosCap, FPosVal, FPosSub, '正句', IntToStr(FCore.PosCount_),
    Format('高于 ±%.2f', [FCore.NeutralBand_]), C_GREEN);
  SetCard_(FNegCap, FNegVal, FNegSub, '负/混',
    Format('%d / %d', [FCore.NegCount_, FCore.MixedCount_]),
    Format('低于 ±%.2f', [FCore.NeutralBand_]), C_RED);
end;

procedure TCurveForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FCore.Count_);
  if FCore.Count_ = 0 then
    begin
      FGrid.Cells[ColNo, 0] := '';
      FGrid.Cells[ColText, 0] := '（尚未分析）';
      FGrid.Cells[ColScore, 0] := '';
      FGrid.Cells[ColVerdict, 0] := '';
      FGrid.Invalidate;
      Exit;
    end;
  for I := 0 to FCore.Count_ - 1 do
    begin
      FGrid.Cells[ColNo, I] := IntToStr(I + 1);
      FGrid.Cells[ColText, I] := FCore.Row_(I).Text_;
      FGrid.Cells[ColScore, I] := Plus_(FCore.Row_(I).Score);
      FGrid.Cells[ColVerdict, I] := '';
    end;
  FGrid.Invalidate;
end;

procedure TCurveForm.ShowSentence(const Index: Integer);
var
  Row: TSentRow;
begin
  if (Index < 0) or (Index >= FCore.Count_) then
      Exit;
  Row := FCore.Row_(Index);
  FHitLabel.Caption := Format('第 %d 句：%s' + sLineBreak +
    '分值 %s · 命中 %d 词（正 %d / 负 %d）' + sLineBreak + '主要词：%s',
    [Index + 1, Row.Text_, Plus_(Row.Score), Row.Hits, Row.Pos, Row.Neg,
     Row.Words]);
  FHitLabel.Update;
end;

procedure TCurveForm.SelectRow(const Index: Integer);
begin
  if (Index < 0) or (Index >= FCore.Count_) then
      Exit;
  FSelRow := Index;
  FGrid.Row := Index;
  ShowSentence(Index);
end;

procedure TCurveForm.UpdateSummary;
begin
  if FCore.Count_ = 0 then
    begin
      FSummaryLabel.Caption := '尚未分析';
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '总句 %d · 正 %d / 中 %d / 负 %d / 混 %d · 均分 %s · 中性带 %.2f · 最正第 %d 句 %s · 最负第 %d 句 %s · 词典为语料自学习（含个别噪声词）· 用时 %d ms',
    [FCore.Count_, FCore.PosCount_, FCore.NeutralCount_, FCore.NegCount_,
     FCore.MixedCount_, Plus_(FCore.AvgScore_), FCore.NeutralBand_,
     FCore.MaxIndex_ + 1, Plus_(FCore.Row_(FCore.MaxIndex_).Score),
     FCore.MinIndex_ + 1, Plus_(FCore.Row_(FCore.MinIndex_).Score), FCore.Ms_]);
end;

procedure TCurveForm.RunAnalyze(const Banner: string);
begin
  SetStatus(Banner);
  if not FCore.Prepare_ then
    begin
      SetStatus('失败：' + FCore.ErrorText_);
      Exit;
    end;
  if FCore.Analyze_ = 0 then
    begin
      SetStatus('失败：' + FCore.ErrorText_);
      Exit;
    end;
  RefreshKpis;
  FillGrid;
  SelectRow(0);
  UpdateSummary;
  FCurve.Invalidate;
  SetStatus(Format('已分析 %d 句，用时 %d ms', [FCore.Count_, FCore.Ms_]));
end;

procedure TCurveForm.DoRunClick(Sender: TObject);
begin
  RunAnalyze('分析中…');
end;

procedure TCurveForm.DoExportClick(Sender: TObject);
begin
  if FCore.Count_ = 0 then
    begin
      SetStatus('先分析一次再导出');
      Exit;
    end;
  if FCore.ExportCsv_ then
    begin
      FLastCsv := FCore.LastCsv_;
      SetStatus('已导出：' + ExtractFileName(FLastCsv));
    end
  else
      SetStatus('导出失败');
end;

procedure TCurveForm.DoAllClick(Sender: TObject);
begin
  RunAnalyze('全流程：分析 + 导出…');
  if FCore.Count_ > 0 then
    begin
      if FCore.ExportCsv_ then
        begin
          FLastCsv := FCore.LastCsv_;
          SetStatus('全流程完成：分析 + 导出');
        end;
    end;
end;

{ The sweep below is the demo: each assertion is a property a reader can check by
  dragging the band slider or clicking a sentence. }
function TCurveForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  PosBefore, NegBefore, Rows: Integer;
  Lines: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Prepare_, 'lexicon + sample split');
    Checks.Check('sentences', FCore.Count_ >= 8,
      Format('n=%d', [FCore.Count_]));

    Checks.Check('analyze', FCore.Analyze_ >= 8,
      Format('n=%d ms=%d', [FCore.Count_, FCore.Ms_]));
    Checks.Check('total-score', Abs(FCore.TotalScore_) > 0.01,
      Format('total=%.2f', [FCore.TotalScore_]));
    Checks.Check('has-positive', FCore.PosCount_ >= 1,
      Format('pos=%d', [FCore.PosCount_]));
    Checks.Check('has-conflict', FCore.MixedCount_ >= 1,
      Format('neg=%d mixed=%d', [FCore.NegCount_, FCore.MixedCount_]));
    Checks.Check('max-index', FCore.MaxIndex_ >= 0,
      Format('max=%d score=%s', [FCore.MaxIndex_,
        Plus_(FCore.Row_(FCore.MaxIndex_).Score)]));
    Checks.Check('min-index', FCore.MinIndex_ >= 0,
      Format('min=%d score=%s', [FCore.MinIndex_,
        Plus_(FCore.Row_(FCore.MinIndex_).Score)]));
    Checks.Check('hits-text', Length(FCore.HitsText_(FCore.MaxIndex_)) > 4,
      'len=' + IntToStr(Length(FCore.HitsText_(FCore.MaxIndex_))));
    Checks.Check('lexicon-full', (FCore.WordCount_ >= 500) and
      FCore.DictionaryPresent_,
      Format('words=%d dict=%s', [FCore.WordCount_,
        BoolToStr(FCore.DictionaryPresent_, True)]));

    // A band of 1.0 must swallow more sentences than 0.30, and the four buckets
    // must still add up to the sentence count.
    PosBefore := FCore.PosCount_;
    NegBefore := FCore.NegCount_;
    FCore.SetBand_(1.0);
    Checks.Check('band-relabels',
      (FCore.PosCount_ <= PosBefore) and (FCore.NegCount_ <= NegBefore) and
      (FCore.PosCount_ + FCore.NegCount_ + FCore.NeutralCount_ +
        FCore.MixedCount_ = FCore.Count_),
      Format('pos %d->%d neg %d->%d mixed %d', [PosBefore, FCore.PosCount_,
        NegBefore, FCore.NegCount_, FCore.MixedCount_]));
    FCore.SetBand_(0.30);
    FBandSlider.Position := 30;
    FBandLabel.Caption := Format('中性带 ±%.2f', [FCore.NeutralBand_]);

    Checks.Check('export', FCore.ExportCsv_, 'csv written');
    FLastCsv := FCore.LastCsv_;
    Lines := TStringList.Create;
    try
      if FileExists(FLastCsv) then
          Lines.LoadFromFile(FLastCsv, TEncoding.UTF8);
      Checks.Check('csv-rows', Lines.Count = FCore.Count_ + 2,
        Format('lines=%d for %d sentences + header + total', [Lines.Count,
          FCore.Count_]));
    finally
      Lines.Free;
    end;

    RefreshKpis;
    FillGrid;
    SelectRow(FCore.MaxIndex_);
    Rows := FGrid.RowCount;
    Checks.Check('curve-bars', Rows = FCore.Count_,
      Format('rows=%d bars=%d', [Rows, FCore.Count_]));
    Checks.Check('rows-visible', Rows >= 8, Format('rows=%d', [Rows]));
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    UpdateSummary;
    FCurve.Invalidate;
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TCurveForm.SaveCurveShot(const FileName: string): Boolean;
var
  Bmp: TBitmap;
begin
  Result := False;
  if FileName = '' then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Width := FCurve.Width;
    Bmp.Height := FCurve.Height;
    PaintCurve_(Bmp.Canvas, Bmp.Width, Bmp.Height);
    Result := SaveBitmapPng(Bmp, FileName);
  finally
    Bmp.Free;
  end;
end;

procedure TCurveForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg: string;
  FailCount: Integer;
  Lines: TStringList;
  Band_: Integer;
  CanSel: Boolean;
begin
  if HasArg('--selftest') then
    begin
      ReportFile := OutputPath('selftest.txt');
      UiFile := OutputPath('screen.png');
      PreviewFile := OutputPath('preview.png');
      Show;
      Application.ProcessMessages;
      FailCount := RunSelfTest;
      Application.ProcessMessages;
      Sleep(150);
      if not SaveCurveShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);
      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('sentences=%d total=%.2f pos=%d neg=%d neutral=%d mixed=%d avg=%.2f band=%.2f words=%d ms=%d',
          [FCore.Count_, FCore.TotalScore_, FCore.PosCount_, FCore.NegCount_,
           FCore.NeutralCount_, FCore.MixedCount_, FCore.AvgScore_,
           FCore.NeutralBand_, FCore.WordCount_, FCore.Ms_]));
        Lines.Add(Format('ui-metrics grid=%d rows=%d curve=%dx%d',
          [FGrid.Height, FGrid.ClientHeight div FGrid.DefaultRowHeight,
           FCurve.Width, FCurve.Height]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('TOTAL_FAIL=' + IntToStr(FailCount));
        if FailCount > 0 then
            Lines.Add('result=FAIL')
        else
            Lines.Add('result=PASS');
        SaveUtf8Text(ReportFile, Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(Ord(FailCount > 0));
    end;

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      RunAnalyze('分析中…');
      Application.ProcessMessages;
      FRunButton.Click;
      FCsvButton.Click;
      FAllButton.Click;
      // beyond the three buttons: move the band slider and pick sentence 4
      for Band_ := 45 to 60 do
        begin
          FBandSlider.Position := Band_;
          DoBandChange(nil);
        end;
      if FCore.Count_ > 3 then
        begin
          SelectRow(3);
          CanSel := True;
          DoGridSelect(Self, 0, 3, CanSel);
        end;
      Application.ProcessMessages;
      Sleep(150);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=3+12');
        Lines.Add(Format('SENTENCES=%d', [FCore.Count_]));
        Lines.Add(Format('TOTAL=%.2f POS=%d NEG=%d MIXED=%d',
          [FCore.TotalScore_, FCore.PosCount_, FCore.NegCount_,
           FCore.MixedCount_]));
        Lines.Add(Format('BAND=%.2f', [FCore.NeutralBand_]));
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add(Format('selected=%d', [FSelRow]));
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunAnalyze('分析中…');
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  Show;
  Application.ProcessMessages;
  RunAnalyze('正在分析示例评论…');
  SetStatus('就绪');
  Application.Run;
end;

procedure TCurveForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
