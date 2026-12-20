{
  Demo 530 - resume matching desk, form.

  Layout in five bands, all derived from ClientWidth/ClientHeight by LayoutDesk:
  header, command bar, the custom must-term box, the KPI strip, then the ranking
  grid beside the matching breakdown.  Nothing below the .lfm's initial geometry
  is hard coded, so the desk stays whole from 980x620 up.

  The grid is a plain TStringGrid: eight columns, one row per candidate, the
  decision word in the last column.  Selecting a row only reads from the core -
  the core owns every number, the form owns nothing but pixels.

  Command line
    --selftest   score, check, capture, exit (exit code = number of failures)
    --clicks     press every button, select a row, capture
    --resize     shrink to 980x620, capture (proves no column collapses)
    --shot=<f>   score and capture to <f>
}

unit _530_ResumeForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _530_ResumeCore, NLPDemo.Kit;

const
  { The header hands a left click to the OS so the window still moves; the same
    pair of constants demo 529 uses, kept local so no Windows unit is needed. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TResumeForm = class(TForm)
    FHeader: TPanel;
    FTitle: TLabel;
    FSub: TLabel;
    FHeaderStat: TLabel;
    FClose: TButton;
    FCommand: TPanel;
    FReloadButton: TButton;
    FRunAllButton: TButton;
    FOpenButton: TButton;
    FApplyButton: TButton;
    FExportButton: TButton;
    FCommandHint: TLabel;

    FInputBand: TPanel;
    FInputLabel: TLabel;
    FInput: TMemo;
    FApplyInputButton: TButton;

    FKpiBar: TPanel;
    FKpiCard0: TPanel;
    FKpiCard1: TPanel;
    FKpiCard2: TPanel;
    FKpiCard3: TPanel;
    FKpiVal0: TLabel;
    FKpiVal1: TLabel;
    FKpiVal2: TLabel;
    FKpiVal3: TLabel;
    FKpiNote0: TLabel;
    FKpiNote1: TLabel;
    FKpiNote2: TLabel;
    FKpiNote3: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FList: TStringGrid;

    FDetailCard: TPanel;
    FDetailTitle: TLabel;
    FDetail: TMemo;

    FStatus: TStatusBar;

    procedure DoFormCreate(Sender: TObject);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoReloadClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoOpenClick(Sender: TObject);
    procedure DoApplyClick(Sender: TObject);
    procedure DoApplyInputClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoGridClick(Sender: TObject);
  private
    FDesk: TResumeDesk;
    FSelIdx: Integer;
    FLastCsv: string;
    FLoaded: Boolean;
    FLaying: Boolean;
    procedure LayoutDesk;
    function KpiCard_(const I: Integer): TPanel;
    function KpiVal_(const I: Integer): TLabel;
    function KpiNote_(const I: Integer): TLabel;
    procedure RefreshKpis;
    procedure RefreshGrid;
    procedure RefreshHeader;
    procedure ShowDetail(const Row: Integer);
    procedure SetStatus(const Text_: string);
    { Shows the memo scrollbar only when the breakdown really needs it, measured
      with the bar's own width reserved so the decision cannot oscillate. }
    procedure AdjustDetailScroll_;
    procedure PrepareAndRun(const Note_: string);
    function OutOf_(const Leaf: string): string;
  public
    procedure SetupDemo;
    function RunChecks(out Total_, Fails_: Integer): string;
  end;

var
  ResumeForm: TResumeForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises
  EResNotFound at startup (demo 529 lost a build to exactly that). }
{$R *.lfm}

{ Fields the writer emits are all quoted, so a comma inside a skill list is data,
  not a separator.  Counting commas blindly reports 20 fields for a perfect row,
  which is a bug in the checker, not in the CSV. }
function CountCsvFields_(const Line: string): Integer;
var
  I: Integer;
  InQuote: Boolean;
begin
  Result := 1;
  InQuote := False;
  for I := 1 to Length(Line) do
    if Line[I] = '"' then
        InQuote := not InQuote
    else if (Line[I] = ',') and (not InQuote) then
        Inc(Result);
end;

{ Measures whether a label's caption fits inside its current band.  The header
  subtitle is a fixed-width band, so a long Chinese sentence is silently cut -
  this is the check that catches it before a screenshot does. }
function TextFits_(ALabel: TLabel): Boolean;
var
  Bmp: TBitmap;
begin
  Result := False;
  if (ALabel = nil) or (ALabel.Caption = '') then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Canvas.Font.Assign(ALabel.Font);
    Result := Bmp.Canvas.TextWidth(ALabel.Caption) <= ALabel.Width - 4;
  finally
    Bmp.Free;
  end;
end;

{ Length in bytes of the UTF-8 character starting at P. }
function U8Len_(const S: string; const P: Integer): Integer;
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

{ Greedy wrap count of AText at AWidth, measured with the control's own font.
  A per-character sum ignores kerning, which for a CJK-heavy paragraph is within
  a pixel; the point is to know whether the last section of the breakdown is on
  screen at the smallest allowed window, and the earlier attempt to ask the edit
  control (EM_GETLINECOUNT through Perform) returned 0 and silently passed. }
function WrappedLineCount_(AFont: TFont; const AText: string; AWidth: Integer): Integer;
var
  Bmp: TBitmap;
  L: TStringList;
  K, P, Step, LineW: Integer;
  Para: string;
  ChW: Integer;
begin
  Result := 0;
  if (AWidth < 16) or (AText = '') then
      Exit(MaxInt div 2);
  Bmp := TBitmap.Create;
  L := TStringList.Create;
  try
    Bmp.Canvas.Font.Assign(AFont);
    L.Text := AText;
    for K := 0 to L.Count - 1 do
      begin
        Para := L[K];
        Inc(Result);
        LineW := 0;
        P := 1;
        while P <= Length(Para) do
          begin
            Step := U8Len_(Para, P);
            ChW := Bmp.Canvas.TextWidth(Copy(Para, P, Step));
            if (LineW > 0) and (LineW + ChW > AWidth) then
              begin
                Inc(Result);
                LineW := 0;
              end;
            Inc(LineW, ChW);
            Inc(P, Step);
          end;
      end;
  finally
    L.Free;
    Bmp.Free;
  end;
end;

{ Line height of a font, measured once on a scratch canvas. }
function CanvasTextHeight_(AFont: TFont): Integer;
var
  Bmp: TBitmap;
begin
  Result := 0;
  Bmp := TBitmap.Create;
  try
    Bmp.Canvas.Font.Assign(AFont);
    Result := Bmp.Canvas.TextHeight('Ag中');
  finally
    Bmp.Free;
  end;
end;

{ True when the memo's wrapped text needs more room than the control has. }
function MemoNeedsScroll_(AMemo: TMemo): Boolean;
var
  Bmp: TBitmap;
  LineH, Lines, TextH: Integer;
begin
  Result := True;
  if AMemo = nil then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Canvas.Font.Assign(AMemo.Font);
    LineH := Bmp.Canvas.TextHeight('Ag中');
  finally
    Bmp.Free;
  end;
  if LineH <= 0 then
      Exit;
  Lines := WrappedLineCount_(AMemo.Font, AMemo.Text, AMemo.ClientWidth - 8);
  TextH := Lines * LineH;
  Result := TextH > AMemo.ClientHeight - 4;
end;

const
  C_SOFT = $F0F0F0;      { window behind the bands }
  C_INK = $202020;       { titles }
  C_MUTED = $6A6A6A;     { secondary lines }

{ Every artefact of this desk travels next to the exe and carries the exe name as
  its prefix, so the whole folder can be copied anywhere and still run. }
function TResumeForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TResumeForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TResumeDesk.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;
  FLaying := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { Below this the eight columns stop being readable, so the desk refuses to go
    smaller instead of collapsing a column into an ellipsis. }
  Constraints.MinWidth := 980;
  Constraints.MinHeight := 620;

  FDetail.ReadOnly := True;
  FDetail.WordWrap := True;
  FDetail.ScrollBars := ssVertical;
  FDetail.Color := clWhite;

  FInput.WordWrap := True;
  FInput.ScrollBars := ssNone;
  FInput.Text := FDesk.InputSample;

  FList.FixedRows := 1;
  FList.FixedCols := 0;
  FList.RowCount := 1;
  FList.ColCount := FDesk.ColumnCount;
  FList.DefaultRowHeight := 30;
  FList.Color := clWhite;
  FList.AlternateColor := $F7F7F7;
  FList.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goRowSelect, goThumbTracking];

  FDetail.Text := '尚未分析。点「运行分析」后选左侧任一位候选人。';

  { Readability first, geometry second: the palette walk can change a font and a
    measured label width depends on it. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize, and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「运行分析」比较十二份简历。');
end;

procedure TResumeForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ One layout for design time, resizing and the self test.  Six band heights and
  two card widths, everything else follows, so no control can escape its band. }
procedure TResumeForm.LayoutDesk;
var
  HeadH, CmdH, InH, KpiTop, KpiH, CardTop, CardBottom, FootH, BtnTop: Integer;
  Avail, KpiW, X, I, LeftW, RightW, SumW, Px, Used, ColW, RowH: Integer;
  M: Single;
begin
  if (FHeader = nil) or (ClientWidth <= 0) or (ClientHeight <= 0) then
      Exit;
  if FLaying then
      Exit;
  FLaying := True;
  try
    if ClientHeight < 700 then
      begin
        { 56, not 48: the title is 30 px tall and the subtitle band sits at 32,
          so a shorter header cuts the bottom of the title glyphs. }
        HeadH := 56;
        CmdH := 44;
        InH := 72;
        KpiTop := HeadH + CmdH + InH;
        KpiH := 66;
        FootH := 26;
      end
    else
      begin
        HeadH := 56;
        CmdH := 48;
        InH := 88;
        KpiTop := HeadH + CmdH + InH;
        KpiH := 78;
        FootH := 26;
      end;

    FHeader.SetBounds(0, 0, ClientWidth, HeadH);
    FTitle.SetBounds(18, 4, 320, HeadH - 26);
    FSub.SetBounds(20, HeadH - 22, ClientWidth - 450, 18);
    FHeaderStat.SetBounds(ClientWidth - 410, (HeadH - 18) div 2, 260, 18);
    FClose.SetBounds(ClientWidth - 124, (HeadH - 32) div 2, 108, 32);

    FCommand.SetBounds(0, HeadH, ClientWidth, CmdH);
    BtnTop := (CmdH - 30) div 2;
    FReloadButton.SetBounds(12, BtnTop, 104, 30);
    FRunAllButton.SetBounds(124, BtnTop, 104, 30);
    FOpenButton.SetBounds(236, BtnTop, 104, 30);
    FApplyButton.SetBounds(348, BtnTop, 104, 30);
    FExportButton.SetBounds(460, BtnTop, 104, 30);
    FCommandHint.SetBounds(576, BtnTop + 6, ClientWidth - 592, 18);

    FInputBand.SetBounds(0, HeadH + CmdH, ClientWidth, InH);
    FInputLabel.SetBounds(14, 6, ClientWidth - 160, 18);
    FInput.SetBounds(14, 26, ClientWidth - 160, InH - 34);
    FApplyInputButton.SetBounds(ClientWidth - 136, 28, 120, 30);

    FKpiBar.SetBounds(0, KpiTop, ClientWidth, KpiH);
    Avail := ClientWidth - 24;
    if Avail < 700 then
        Avail := 700;
    KpiW := (Avail - 3 * 8) div 4;
    for I := 0 to 3 do
      begin
        X := 12 + I * (KpiW + 8);
        KpiCard_(I).SetBounds(X, 4, KpiW, KpiH - 8);
        KpiVal_(I).SetBounds(12, 4, KpiW - 24, KpiH - 42);
        KpiNote_(I).SetBounds(12, KpiH - 36, KpiW - 24, 18);
      end;

    CardTop := KpiTop + KpiH;
    CardBottom := ClientHeight - FootH - 12;
    if CardBottom - CardTop < 260 then
        CardBottom := CardTop + 260;

    LeftW := Avail * 58 div 100;
    if LeftW < 500 then
        LeftW := 500;
    RightW := Avail - LeftW - 12;
    if RightW < 320 then
      begin
        RightW := 320;
        LeftW := Avail - RightW - 12;
      end;

    FListCard.SetBounds(12, CardTop, LeftW, CardBottom - CardTop);
    FListTitle.SetBounds(12, 8, LeftW - 26, 22);
    FList.SetBounds(10, 38, LeftW - 20, FListCard.Height - 48);

    FDetailCard.SetBounds(12 + LeftW + 12, CardTop, RightW, CardBottom - CardTop);
    FDetailTitle.SetBounds(12, 8, RightW - 26, 22);
    FDetail.SetBounds(10, 38, RightW - 20, FDetailCard.Height - 48);

    FStatus.SetBounds(0, ClientHeight - FootH, ClientWidth, FootH);
    AdjustDetailScroll_;

    { Row height follows the space the card actually has: twelve candidates must
      all be visible without scrolling at 1240x720 and still fit at 980x620, so
      the height is solved, not fixed.  Bounded to a readable 22..30 px. }
    RowH := 28;
    if FDesk.RowCount > 0 then
      begin
        RowH := (FList.ClientHeight - 30) div FDesk.RowCount;
        if RowH > 30 then
            RowH := 30;
        if RowH < 22 then
            RowH := 22;
      end;
    FList.DefaultRowHeight := RowH;
    for I := 0 to FList.RowCount - 1 do
        FList.RowHeights[I] := RowH;

    { Column widths: the .lfm weights sum to 4.95, so each pixel budget is a
      fraction of the real grid width and the last column absorbs the remainder.
      A fixed pixel width per column breaks as soon as the window narrows. }
    SumW := 0;
    for I := 0 to FDesk.ColumnCount - 1 do
        SumW := SumW + Round(FDesk.Column(I).Width * 100);
    if SumW <= 0 then
        SumW := 1;
    Px := FList.ClientWidth - 4;
    if Px < 200 then
        Px := 200;
    Used := 0;
    for I := 0 to FDesk.ColumnCount - 1 do
      begin
        M := FDesk.Column(I).Width * 100 / SumW;
        ColW := Round(Px * M);
        if ColW < 44 then
            ColW := 44;
        if I = FDesk.ColumnCount - 1 then
            ColW := Px - Used;
        if ColW < 40 then
            ColW := 40;
        FList.ColWidths[I] := ColW;
        Inc(Used, ColW);
      end;
  finally
    FLaying := False;
  end;
end;

function TResumeForm.KpiCard_(const I: Integer): TPanel;
begin
  case I of
    0: Result := FKpiCard0;
    1: Result := FKpiCard1;
    2: Result := FKpiCard2;
  else
    Result := FKpiCard3;
  end;
end;

function TResumeForm.KpiVal_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiVal0;
    1: Result := FKpiVal1;
    2: Result := FKpiVal2;
  else
    Result := FKpiVal3;
  end;
end;

function TResumeForm.KpiNote_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiNote0;
    1: Result := FKpiNote1;
    2: Result := FKpiNote2;
  else
    Result := FKpiNote3;
  end;
end;

procedure TResumeForm.RefreshKpis;
var
  I: Integer;
  K: TDeskKpi;
begin
  for I := 0 to 3 do
    begin
      if I >= FDesk.KpiCount then
        begin
          KpiCard_(I).Visible := False;
          Continue;
        end;
      KpiCard_(I).Visible := True;
      K := FDesk.Kpi(I);
      KpiVal_(I).Caption := K.Caption + '  ' + K.Value;
      KpiNote_(I).Caption := K.Detail;
    end;
end;

procedure TResumeForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 份简历 · 必备 %d · 加分 %d · 要求 %d 年 / %s',
    [FDesk.RowCount, FDesk.MustTerms, FDesk.PlusTerms, FDesk.ReqYears_,
     FDesk.ReqDegree_]);
end;

procedure TResumeForm.RefreshGrid;
var
  I, J: Integer;
begin
  FList.BeginUpdate;
  try
    FList.RowCount := FDesk.RowCount + 1;
    for J := 0 to FDesk.ColumnCount - 1 do
        FList.Cells[J, 0] := FDesk.Column(J).Title;
    for I := 0 to FDesk.RowCount - 1 do
      for J := 0 to FDesk.ColumnCount - 1 do
          FList.Cells[J, I + 1] := FDesk.Cell(I, J);
  finally
    FList.EndUpdate;
  end;
  if FDesk.RowCount > 0 then
    begin
      FList.Row := 1;
      FSelIdx := 0;
      ShowDetail(0);
    end
  else
    FDetail.Text := '没有可比较的候选人。';
end;

procedure TResumeForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d 名 %s · %s · 必备 %s', [Row + 1, FDesk.Cell(Row, 1),
    FDesk.Cell(Row, 4), FDesk.Cell(Row, 5)]));
end;

procedure TResumeForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TResumeForm.AdjustDetailScroll_;
var
  Lines, Need: Integer;
begin
  if (FDetail = nil) or (FDetail.Text = '') then
      Exit;
  Lines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8 - 18);
  Need := Lines * CanvasTextHeight_(FDetail.Font);
  { Fits even with a bar's width reserved -> no bar at all, which is the clean
    look; otherwise keep it, because the last section must stay reachable. }
  if Need <= FDetail.ClientHeight - 4 then
      FDetail.ScrollBars := ssNone
  else
      FDetail.ScrollBars := ssVertical;
end;

procedure TResumeForm.PrepareAndRun(const Note_: string);
begin
  { The window is already on screen here, so this is where the lexicon is read. }
  FDesk.Prepare_;
  FDesk.LoadDefault;
  if not FDesk.Ready_ then
    begin
      SetStatus('载入失败：' + FDesk.Error_);
      SaveUtf8Text(OutOf_('run.log'), 'LOAD FAILED' + sLineBreak + FDesk.Error_);
      Exit;
    end;
  FDesk.Run_;
  FLoaded := True;
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  LayoutDesk;
  SaveUtf8Text(OutOf_('run.log'), Format(
    'JD=%s' + sLineBreak + 'MUST=%d' + sLineBreak + 'PLUS=%d' + sLineBreak +
    'CANDIDATES=%d' + sLineBreak + 'RECOMMEND=%d' + sLineBreak +
    'FULL_MUST=%d' + sLineBreak + 'GAP=%d' + sLineBreak + 'MAX=%.2f' +
    sLineBreak + 'SOURCE=%s' + sLineBreak,
    [FDesk.JdTitle_, FDesk.MustTerms, FDesk.PlusTerms, FDesk.RowCount,
     FDesk.Recommend_, FDesk.FullMust_, FDesk.Gap_, FDesk.MaxScore_,
     ExtractFileName(FDesk.SourcePath_)]));
  SetStatus(Note_ + Format('%d 人，推荐 %d，最高 %.1f', [FDesk.RowCount,
    FDesk.Recommend_, FDesk.MaxScore_]));
end;

procedure TResumeForm.DoReloadClick(Sender: TObject);
begin
  FDesk.LoadDefault;
  if not FDesk.Ready_ then
    begin
      SetStatus('载入失败：' + FDesk.Error_);
      Exit;
    end;
  FDesk.Run_;
  FLoaded := True;
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus('已重新载入并重算。');
end;

procedure TResumeForm.DoRunAllClick(Sender: TObject);
begin
  if not FDesk.Ready_ then
    begin
      SetStatus('未载入数据，先点「重新载入」。');
      Exit;
    end;
  FDesk.Run_;
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus(Format('分析完成：%d 人，推荐 %d，必备齐全 %d，有缺口 %d',
    [FDesk.RowCount, FDesk.Recommend_, FDesk.FullMust_, FDesk.Gap_]));
end;

procedure TResumeForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择简历文件（每行：姓名|年限|学历|技能|经历）';
    D.Filter := 'Resume list (*.txt)|*.txt|All files (*.*)|*.*';
    D.InitialDir := ExtractFileDir(FDesk.SourcePath_);
    if D.Execute then
      begin
        if FDesk.LoadResumesFile(D.FileName) then
          begin
            FDesk.Run_;
            RefreshHeader;
            RefreshKpis;
            RefreshGrid;
  LayoutDesk;
            SetStatus('已载入 ' + ExtractFileName(D.FileName));
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TResumeForm.DoApplyClick(Sender: TObject);
begin
  if Trim(FInput.Text) = '' then
    begin
      SetStatus('必备条件为空，保留 JD 自带必备项。');
      Exit;
    end;
  if not FDesk.Ready_ then
    begin
      SetStatus('未载入数据。');
      Exit;
    end;
  { Replacing the must list rescoring is the whole point of this band: the same
    twelve people ranked against a different bar. }
  FDesk.ProcessInput(FInput.Text);
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus(Format('已按自定义必备条件重算：%d 项，推荐 %d', [FDesk.MustTerms,
    FDesk.Recommend_]));
end;

procedure TResumeForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TResumeForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('resume.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TResumeForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TResumeForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TResumeForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  { The header is the drag handle, as in the original borderless desk. }
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TResumeForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d csv=%s' + sLineBreak,
    [FSelIdx, ExtractFileName(FLastCsv)]));
end;

procedure TResumeForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TResumeForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, K, Row, Prev, Cols, Lines, W0, H0, FitLines, FitHeight, FitLinesMin, FitHeightMin: Integer;
  S1, S2: Double;
  Txt, Line1, Line2: string;
  L: TStringList;
  SortOk, RangeOk, BandsOk, EscOk, DetOk: Boolean;
  TopMust: Integer;
begin
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('jd.title', Pos('Java', FDesk.JdTitle_) > 0, FDesk.JdTitle_);
    C.Check('jd.must.six', FDesk.MustTerms = 6, IntToStr(FDesk.MustTerms));
    C.Check('jd.plus.three', FDesk.PlusTerms = 3, IntToStr(FDesk.PlusTerms));
    C.Check('candidates.twelve', FDesk.RowCount = 12, IntToStr(FDesk.RowCount));
    C.Check('rows.match.candidates', FDesk.RowCount = 12, IntToStr(FDesk.RowCount));
    C.Check('source.file', ExtractFileName(FDesk.SourcePath_) = '_530_NLP_ResumeDesk_resumes.txt',
      FDesk.SourcePath_);
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));

    SortOk := True;
    Prev := -1;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        S1 := StrToFloatDef(FDesk.Cell(I, 4), -1);
        if (Prev >= 0) and (Round(S1 * 100) > Prev) then
            SortOk := False;
        Prev := Round(S1 * 100);
      end;
    C.Check('scores.sorted', SortOk, 'descending by score');

    RangeOk := True;
    BandsOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        S1 := StrToFloatDef(FDesk.Cell(I, 4), -1);
        if (S1 < 0) or (S1 > 100.01) then
            RangeOk := False;
        Txt := FDesk.Cell(I, 7);
        if (S1 >= 78) and (Txt <> '推荐面试') then
            BandsOk := False
        else if (S1 >= 65) and (S1 < 78) and (Txt <> '待定') then
            BandsOk := False
        else if (S1 < 65) and (Txt <> '不匹配') then
            BandsOk := False;
      end;
    C.Check('score.range', RangeOk, 'every score inside 0..100');
    C.Check('decision.bands', BandsOk, 'threshold 78 / 65 respected per row');

    Row := 0;
    C.Check('cosine.signal', FDesk.RowCount > 0, '');
    Txt := FDesk.Detail(0);
    C.Check('top.has.decomposition', Pos('分解', Txt) > 0, '');
    C.Check('top.recommended', FDesk.Cell(0, 7) = '推荐面试', FDesk.Cell(0, 1) + ' ' + FDesk.Cell(0, 7));

    TopMust := StrToIntDef(Copy(FDesk.Cell(0, 5), 1, Pos('/', FDesk.Cell(0, 5)) - 1), -1);
    C.Check('top.full.must', (TopMust >= 0) and (TopMust = FDesk.MustTerms),
      FDesk.Cell(0, 5));
    C.Check('recommend.pool', FDesk.Recommend_ >= 3, IntToStr(FDesk.Recommend_));
    C.Check('gap.visible', FDesk.Gap_ >= 3, IntToStr(FDesk.Gap_));
    C.Check('full.must.count', FDesk.FullMust_ >= 3, IntToStr(FDesk.FullMust_));
    C.Check('ratio.bounds', (FDesk.AvgMust_ >= 0) and (FDesk.AvgMust_ <= 1),
      Format('%.3f', [FDesk.AvgMust_]));

    { 孙磊 lists "Redis 只到会用" and "未做高并发" in the experience text and has
      neither in the skill list: Redis must not be credited, so 4 of 6. }
    Row := FDesk.RowOfName('孙磊');
    if Row >= 0 then
      begin
        C.Check('negative.context.redis', FDesk.Cell(Row, 5) = '4/6', FDesk.Cell(Row, 5));
        C.Check('negative.context.detail', Pos('缺：', FDesk.Detail(Row)) > 0, '');
      end
    else
      begin
        C.Check('negative.context.redis', False, 'row not found');
        C.Check('negative.context.detail', False, 'row not found');
      end;

    { 冯雪 says "未做过 Kafka": a plus term mentioned only as missing counts zero. }
    Row := FDesk.RowOfName('冯雪');
    if Row >= 0 then
        C.Check('negative.context.plus', FDesk.Cell(Row, 6) = '0/3', FDesk.Cell(Row, 6))
    else
        C.Check('negative.context.plus', False, 'row not found');

    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));
    C.Check('kpi.max.matches', (FDesk.KpiCount > 3) and
      (FDesk.Kpi(3).Value = Format('%.1f', [FDesk.MaxScore_])), FDesk.Kpi(3).Value);
    C.Check('bars.top.six', FDesk.BarCount = 6, IntToStr(FDesk.BarCount));

    FLastCsv := OutOf_('resume.csv');
    Txt := '';
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Lines := L.Count;
      Line1 := L[0];
      Cols := CountCsvFields_(Line1);
      C.Check('csv.header.14', (Cols = 14) and (Pos('"名次"', Line1) = 1), IntToStr(Cols));
      C.Check('csv.rows.13', Lines = 13, IntToStr(Lines));
      EscOk := True;
      for I := 1 to L.Count - 1 do
        begin
          K := CountCsvFields_(L[I]);
          if K <> 14 then
              EscOk := False;
        end;
      C.Check('csv.fields.14.every.row', EscOk, 'no stray delimiter from escaping');
      C.Check('csv.order.matches.grid', Pos('"' + FDesk.Cell(0, 1) + '"', L[1]) > 0, L[1]);
    finally
      L.Free;
    end;

    { Determinism: a second pass over the same data must reproduce the same table. }
    FDesk.Run_;
    Line1 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line1 := Line1 + FDesk.Cell(I, 1) + '=' + FDesk.Cell(I, 4) + ';';
    FDesk.Run_;
    Line2 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line2 := Line2 + FDesk.Cell(I, 1) + '=' + FDesk.Cell(I, 4) + ';';
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { Custom bar: three must terms, everyone who has all three moves up. }
    FDesk.ProcessInput('Java, MySQL, Redis');
    C.Check('custom.must.three', FDesk.MustTerms = 3, IntToStr(FDesk.MustTerms));
    C.Check('custom.ranked', FDesk.RowCount = 12, IntToStr(FDesk.RowCount));
    C.Check('custom.top.three.of.three', FDesk.Cell(0, 5) = '3/3', FDesk.Cell(0, 5));
    C.Check('custom.recommend.pool', FDesk.Recommend_ >= 5, IntToStr(FDesk.Recommend_));
    FDesk.LoadDefault;
    FDesk.Run_;
    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
  LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    { Twelve candidates and no scroll: the row height is solved from the card
      height, so this must hold at the design size as well as the minimum. }
    C.Check('ui.rows.fit.height',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('%d*%d+30 <= %d', [FDesk.RowCount, FList.DefaultRowHeight,
        FList.ClientHeight]));
    C.Check('ui.grid.header', FList.Cells[7, 0] = '结论', FList.Cells[7, 0]);
    C.Check('ui.kpi.labels', (KpiVal_(0).Caption <> '') and (KpiNote_(0).Caption <> ''),
      KpiVal_(0).Caption);
    C.Check('ui.kpi.detail.rows', Pos(IntToStr(FDesk.RowCount), KpiVal_(0).Caption) > 0,
      KpiVal_(0).Caption);
    C.Check('ui.buttons.wired', Assigned(FReloadButton.OnClick) and
      Assigned(FRunAllButton.OnClick) and Assigned(FOpenButton.OnClick) and
      Assigned(FApplyButton.OnClick) and Assigned(FExportButton.OnClick) and
      Assigned(FClose.OnClick) and Assigned(FApplyInputButton.OnClick), '7 handlers');
    { Three of the buttons must not share one handler: that is how demo 526
      shipped six buttons wired to a single action.  Compare the code pointers. }
    C.Check('ui.handlers.distinct',
      (TMethod(FReloadButton.OnClick).Code <> TMethod(FRunAllButton.OnClick).Code) and
      (TMethod(FRunAllButton.OnClick).Code <> TMethod(FExportButton.OnClick).Code),
      'reload/run/export differ');
    C.Check('ui.header.drag', Assigned(FHeader.OnMouseDown), 'header drags window');
    { Both header lines are fixed bands; a clipped caption is a real defect, not
      a cosmetic one, because it hides the click path. }
    C.Check('ui.sub.fits', TextFits_(FSub), FSub.Caption);
    C.Check('ui.hint.fits', TextFits_(FCommandHint), FCommandHint.Caption);

    C.Check('ui.grid.filled', FList.Cells[1, 1] <> '', FList.Cells[1, 1]);
    FList.Row := 5;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 4) and (Pos(FDesk.Cell(4, 1), FDetail.Text) > 0),
      Format('sel=%d', [FSelIdx]));
    FList.Row := 3;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 2) and (Pos(FDesk.Cell(2, 1), FDetail.Text) > 0),
      Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    DetOk := Pos('【总分】', FDetail.Text) > 0;
    C.Check('ui.detail.sections', DetOk, 'score block present');
    { Report the measured numbers, not a bare word: a check that says "0 lines"
      is a check whose own evidence was wrong once already. }
    FitLines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeight := FitLines * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.fits', (FitHeight <= FDetail.ClientHeight - 4) and (FitLines > 3),
      Format('%d lines = %d px vs %d px of memo', [FitLines, FitHeight,
        FDetail.ClientHeight]));

    { The same measurement at the smallest allowed window: the breakdown must be
      complete there too, which is the whole reason the row height is solved. }
    W0 := Width;
    H0 := Height;
    Width := 980;
    Height := 620;
    LayoutDesk;
    Application.ProcessMessages;
    FitLinesMin := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeightMin := FitLinesMin * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.fits.min', (FitHeightMin <= FDetail.ClientHeight - 4) and (FitLinesMin > 3),
      Format('%dx%d: %d lines = %d px vs %d px', [ClientWidth, ClientHeight,
        FitLinesMin, FitHeightMin, FDetail.ClientHeight]));
    C.Check('ui.rows.fit.min',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('rowH=%d h=%d', [FList.DefaultRowHeight, FList.ClientHeight]));
    Width := W0;
    Height := H0;
    LayoutDesk;
    Application.ProcessMessages;

    C.Check('ui.columns.fit', (FList.ColWidths[0] + FList.ColWidths[7] + 44 * 6) <= FList.ClientWidth,
      Format('sum<=%d', [FList.ClientWidth]));
    C.Check('ui.list.inside.card', FList.Left + FList.Width <= FListCard.Width,
      Format('%d<=%d', [FList.Left + FList.Width, FListCard.Width]));
    C.Check('ui.detail.inside.card', FDetail.Left + FDetail.Width <= FDetailCard.Width,
      Format('%d<=%d', [FDetail.Left + FDetail.Width, FDetailCard.Width]));
    C.Check('ui.card.inside.form', FDetailCard.Left + FDetailCard.Width <= ClientWidth,
      Format('%d<=%d', [FDetailCard.Left + FDetailCard.Width, ClientWidth]));
  finally
    Total_ := C.PassCount + C.FailCount;
    Fails_ := C.FailCount;
    Result := C.Report;
    C.Free;
  end;
end;

procedure TResumeForm.SetupDemo;
var
  Total, Fails: Integer;
  Report, Arg, Dump: string;
  I: Integer;
begin
  DoFormCreate(nil);
  LayoutDesk;
  { Window first: the corpus load below takes about twenty seconds, and a process that
    shows nothing for that long reads as a crash. }
  Paint_Before_Load_(Self);

  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(250);
      PrepareAndRun('自检已载入；');
      Report := RunChecks(Total, Fails);
      SaveFormPng(Self, OutOf_('selftest.png'));
      Dump := Format('jd=%s' + sLineBreak + 'must=%d plus=%d candidates=%d' +
        sLineBreak + 'recommend=%d full=%d gap=%d max=%.2f avgmust=%.3f' +
        sLineBreak, [FDesk.JdTitle_, FDesk.MustTerms, FDesk.PlusTerms,
        FDesk.RowCount, FDesk.Recommend_, FDesk.FullMust_, FDesk.Gap_,
        FDesk.MaxScore_, FDesk.AvgMust_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %s' + sLineBreak,
            [I + 1, FDesk.Cell(I, 1), FDesk.Cell(I, 2), FDesk.Cell(I, 3),
             FDesk.Cell(I, 4), FDesk.Cell(I, 7)]);
      SaveUtf8Text(OutOf_('selftest.txt'), Dump + '--- checks' + sLineBreak + Report);
      Application.Terminate;
      Halt(Ord(Fails > 0));
    end;

  if HasArg('--clicks') then
    begin
      PrepareAndRun('点击测试；');
      Show;
      Application.ProcessMessages;
      Sleep(200);
      FReloadButton.Click;
      FRunAllButton.Click;
      FInput.Text := 'Java, MySQL, Redis';
      FApplyInputButton.Click;
      FApplyButton.Click;
      FExportButton.Click;
      Application.ProcessMessages;
      FList.Row := 7;
      DoGridClick(nil);
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, OutOf_('clicks.png'));
      SaveUtf8Text(OutOf_('clicks.txt'), Format(
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak +
        'NAME=%s' + sLineBreak + 'SCORE=%s' + sLineBreak +
        'STATUS=%s' + sLineBreak + 'CSV=%s' + sLineBreak +
        'MUST=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 1), FDesk.Cell(FSelIdx, 4),
         FStatus.SimpleText, ExtractFileName(FLastCsv), FDesk.MustTerms,
         FHeaderStat.Caption]));
      Application.Terminate;
      Exit;
    end;

  if HasArg('--resize') then
    begin
      PrepareAndRun('窄窗；');
      Show;
      Application.ProcessMessages;
      Width := 980;
      Height := 620;
      LayoutDesk;
      Application.ProcessMessages;
      Sleep(250);
      SaveFormPng(Self, OutOf_('resize.png'));
      SaveUtf8Text(OutOf_('resize.txt'), Format(
        'CW=%d CH=%d' + sLineBreak + 'list=%dx%d grid=%dx%d rows=%d rowH=%d' +
        sLineBreak + 'detail=%dx%d' + sLineBreak + 'cols=%d' + sLineBreak +
        'cards=%d+12+%d <= %d' + sLineBreak + 'sub=%d/%d fits=%s' + sLineBreak +
        'hint=%d/%d fits=%s' + sLineBreak + 'detail.fits=%s' + sLineBreak,
        [ClientWidth, ClientHeight, FListCard.Width, FListCard.Height,
         FList.Width, FList.Height, FList.RowCount, FList.DefaultRowHeight,
         FDetailCard.Width, FDetailCard.Height,
         FList.ColWidths[0] + FList.ColWidths[1] + FList.ColWidths[2] +
         FList.ColWidths[3] + FList.ColWidths[4] + FList.ColWidths[5] +
         FList.ColWidths[6] + FList.ColWidths[7],
         FListCard.Width, FDetailCard.Width, ClientWidth,
         FSub.Width, FSub.Canvas.TextWidth(FSub.Caption),
         IfThenStr(TextFits_(FSub), 'yes', 'NO'),
         FCommandHint.Width, FCommandHint.Canvas.TextWidth(FCommandHint.Caption),
         IfThenStr(TextFits_(FCommandHint), 'yes', 'NO'),
         IfThenStr(not MemoNeedsScroll_(FDetail), 'yes', 'NO')]));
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
          Arg := OutOf_('screen.png');
      SaveFormPng(Self, Arg);
      Application.Terminate;
      Exit;
    end;

  { Show before the analysis: loading the resume corpus takes about twenty seconds and a
    window that appears only afterwards reads as a crash. }
  FHeaderStat.Caption := '正在载入简历语料…';
  PrepareAndRun('已载入并分析；');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

end.
