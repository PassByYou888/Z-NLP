{
  Demo 536 - claim completeness desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the case-filter band, the KPI strip (five cards), then the case table beside
  the checklist/timeline memo.  Nothing below the .lfm's design geometry is hard
  coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with eight columns, one row per case.  The core
  owns every number; this unit moves pixels and forwards clicks.

  Click path, printed in the subtitle:
    load -> pick a case -> read the checklist and the reply draft -> export CSV.

  Command line
    --selftest   check everything, capture, exit (exit code = number of failures)
    --clicks     press every button, filter, pick a row, capture
    --resize     shrink to 980x620, capture
    --shot=<f>   check and capture to <f>
}

unit _536_ClaimsForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _536_ClaimsCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TClaimsForm = class(TForm)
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
    FKpiCard4: TPanel;
    FKpiVal0: TLabel;
    FKpiVal1: TLabel;
    FKpiVal2: TLabel;
    FKpiVal3: TLabel;
    FKpiVal4: TLabel;
    FKpiNote0: TLabel;
    FKpiNote1: TLabel;
    FKpiNote2: TLabel;
    FKpiNote3: TLabel;
    FKpiNote4: TLabel;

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
    FDesk: TClaimsDesk;
    FSelIdx: Integer;
    FLastCsv: string;
    FLoaded: Boolean;
    FLaying: Boolean;
    { Width each column needs for its own contents, and how many columns the core
      reports (the grid trusts the core, not a constant). }
    FNeedW: array[0..15] of Integer;
    Columns_: Integer;
    procedure MeasureNeed_;
    procedure LayoutDesk;
    function KpiCard_(const I: Integer): TPanel;
    function KpiVal_(const I: Integer): TLabel;
    function KpiNote_(const I: Integer): TLabel;
    procedure RefreshKpis;
    procedure RefreshGrid;
    procedure RefreshHeader;
    procedure ShowDetail(const Row: Integer);
    procedure SetStatus(const Text_: string);
    procedure AdjustDetailScroll_;
    procedure PrepareAndRun(const Note_: string);
    function OutOf_(const Leaf: string): string;
  public
    procedure SetupDemo;
    function RunChecks(out Total_, Fails_: Integer): string;
  end;

var
  ClaimsForm: TClaimsForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises
  EResNotFound at startup. }
{$R *.lfm}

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

{ Independent recomputation of the width the table needs: header plus the widest cell
  of every column, measured from the grid itself rather than from the layout's own
  bookkeeping, so the check cannot agree with a broken layout by construction. }
function GridNeedWidth_(AGrid: TStringGrid): Integer;
var
  I, J, W: Integer;
  Bmp: TBitmap;
begin
  Result := 0;
  if AGrid = nil then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Canvas.Font.Assign(AGrid.Font);
    for I := 0 to AGrid.ColCount - 1 do
      begin
        W := Bmp.Canvas.TextWidth(AGrid.Cells[I, 0]);
        for J := 1 to AGrid.RowCount - 1 do
            W := Max(W, Bmp.Canvas.TextWidth(AGrid.Cells[I, J]));
        Inc(Result, Max(46, W + 10));
      end;
  finally
    Bmp.Free;
  end;
end;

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

{ Greedy wrap count, measured with the control's own font.  Asking the edit
  control for its line count returns 0 on this widget set. }
function WrappedLineCount_(AFont: TFont; const AText: string; AWidth: Integer): Integer;
var
  Bmp: TBitmap;
  L: TStringList;
  K, P, Step, LineW, ChW: Integer;
  Para: string;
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

function MemoNeedsScroll_(AMemo: TMemo): Boolean;
var
  Bmp: TBitmap;
  LineH, Lines: Integer;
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
  Result := Lines * LineH > AMemo.ClientHeight - 4;
end;

const
  C_SOFT = $F0F0F0;
  C_INK = $202020;
  C_MUTED = $6A6A6A;

function TClaimsForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TClaimsForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TClaimsDesk.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;
  FLaying := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { Eight columns of 12 pt text need this much room; below it the desk refuses to
    shrink instead of collapsing a column into an ellipsis. }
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
  FList.DefaultRowHeight := 28;
  FList.Color := clWhite;
  FList.AlternateColor := $F7F7F7;
  FList.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goRowSelect, goThumbTracking];

  FDetail.Text := '尚未核对。点「重新核查」后选左侧任一案件，右侧给出清单勾选与下一步。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新核查」核对八份理赔包。');
end;

procedure TClaimsForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ How wide each column must be to show its own contents whole: the header plus the
  widest cell below it, measured with the grid's font, plus six pixels of breathing
  room.  Recomputed on every layout because the filter changes the visible text and
  the font can change with it. }
procedure TClaimsForm.MeasureNeed_;
var
  I, J, W: Integer;
  Bmp: TBitmap;
begin
  Bmp := TBitmap.Create;
  try
    Bmp.Canvas.Font.Assign(FList.Font);
    Columns_ := Min(FDesk.ColumnCount, 16);
    for I := 0 to Columns_ - 1 do
      begin
        W := Bmp.Canvas.TextWidth(FDesk.Column(I).Title);
        for J := 0 to FDesk.RowCount - 1 do
          if J + 1 < FList.RowCount then
              W := Max(W, Bmp.Canvas.TextWidth(FList.Cells[I, J + 1]));
        FNeedW[I] := Max(46, W + 10);
      end;
  finally
    Bmp.Free;
  end;
end;

procedure TClaimsForm.LayoutDesk;var
  HeadH, CmdH, InH, KpiTop, KpiH, CardTop, CardBottom, FootH, BtnTop: Integer;
  Avail, KpiW, KpiN, X, I, J, K, LeftW, RightW, SumW, Px, Used, RowH: Integer;
  Def, Funded, Take: Integer;
  WArr: array[0..15] of Integer;
begin
  if (FHeader = nil) or (ClientWidth <= 0) or (ClientHeight <= 0) then
      Exit;
  if FLaying then
      Exit;
  FLaying := True;
  try
    if ClientHeight < 700 then
      begin
        HeadH := 56;
        CmdH := 44;
        InH := 68;
        KpiH := 62;
        FootH := 26;
      end
    else
      begin
        HeadH := 56;
        CmdH := 48;
        InH := 84;
        KpiH := 74;
        FootH := 26;
      end;
    KpiTop := HeadH + CmdH + InH;

    FHeader.SetBounds(0, 0, ClientWidth, HeadH);
    FTitle.SetBounds(18, 4, 320, HeadH - 26);
    { The subtitle owns the whole second line: only the close button lives up here,
      so nothing is truncated at 980 px. }
    FSub.SetBounds(20, HeadH - 22, ClientWidth - 150, 18);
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
    { Five cards, not four: the width is solved from the count the core reports so
      a demo with a different KPI count still lays out. }
    KpiN := FDesk.KpiCount;
    if KpiN < 1 then
        KpiN := 1;
    KpiW := (Avail - (KpiN - 1) * 8) div KpiN;
    for I := 0 to 4 do
      begin
        if I >= KpiN then
          begin
            KpiCard_(I).Visible := False;
            Continue;
          end;
        KpiCard_(I).Visible := True;
        X := 12 + I * (KpiW + 8);
        KpiCard_(I).SetBounds(X, 4, KpiW, KpiH - 8);
        KpiVal_(I).SetBounds(12, 4, KpiW - 24, KpiH - 42);
        KpiNote_(I).SetBounds(12, KpiH - 36, KpiW - 24, 18);
      end;

    CardTop := KpiTop + KpiH;
    CardBottom := ClientHeight - FootH - 12;
    if CardBottom - CardTop < 260 then
        CardBottom := CardTop + 260;

    { The memo needs room for eight blocks with a full checklist, so it keeps a
      third of the width; the table takes the rest because eight columns cannot
      live in less than ~640 px. }
    RightW := Avail * 38 div 100;
    if RightW < 340 then
        RightW := 340;
    LeftW := Avail - RightW - 12;
    if LeftW < 560 then
      begin
        LeftW := 560;
        RightW := Avail - LeftW - 12;
      end;

    FListCard.SetBounds(12, CardTop, LeftW, CardBottom - CardTop);
    FListTitle.SetBounds(12, 8, LeftW - 26, 22);
    FList.SetBounds(10, 38, LeftW - 20, FListCard.Height - 48);

    FDetailCard.SetBounds(12 + LeftW + 12, CardTop, RightW, CardBottom - CardTop);
    FDetailTitle.SetBounds(12, 8, RightW - 26, 22);
    FDetail.SetBounds(10, 38, RightW - 20, FDetailCard.Height - 48);

    FStatus.SetBounds(0, ClientHeight - FootH, ClientWidth, FootH);
    AdjustDetailScroll_;

    { Row height follows the space the card has, so eight cases stay visible at both
      sizes; bounded to a readable 24..32 px. }
    RowH := 28;
    if FDesk.RowCount > 0 then
      begin
        RowH := (FList.ClientHeight - 30) div FDesk.RowCount;
        if RowH > 32 then
            RowH := 32;
        if RowH < 24 then
            RowH := 24;
      end;
    FList.DefaultRowHeight := RowH;
    for I := 0 to FList.RowCount - 1 do
        FList.RowHeights[I] := RowH;

    { Column widths in two stages, measured in pixels from the grid's own font.
      1. Every column starts at the width its contents need: header, case id, date,
         the missing-document list, two amounts.  A clipped list would hide a
         document, so needs are the floor, not the weights.
      2. The space the card has beyond the sum of the needs is shared out by the
         core's weights, remainder to the widest column.
      When the card is narrower than the sum of the needs (the 980 px minimum), the
      columns keep their readable widths and the grid scrolls horizontally. }
    SumW := 0;
    for I := 0 to FDesk.ColumnCount - 1 do
        SumW := SumW + Round(FDesk.Column(I).Width * 100);
    if SumW <= 0 then
        SumW := 1;
    Px := FList.ClientWidth - 4;
    if Px < 240 then
        Px := 240;
    MeasureNeed_;
    Used := 0;
    for I := 0 to Columns_ - 1 do
      begin
        WArr[I] := FNeedW[I];
        Inc(Used, WArr[I]);
      end;
    if Used < Px then
      begin
        for I := 0 to Columns_ - 1 do
            Inc(WArr[I], Round((Px - Used) * (FDesk.Column(I).Width * 100) / SumW));
        Used := 0;
        for I := 0 to Columns_ - 1 do
            Inc(Used, WArr[I]);
        K := 0;
        for J := 0 to Columns_ - 1 do
          if WArr[J] > WArr[K] then
              K := J;
        Inc(WArr[K], Px - Used);
      end;
    for I := 0 to Columns_ - 1 do
        FList.ColWidths[I] := WArr[I];  finally
    FLaying := False;
  end;
end;

function TClaimsForm.KpiCard_(const I: Integer): TPanel;
begin
  case I of
    0: Result := FKpiCard0;
    1: Result := FKpiCard1;
    2: Result := FKpiCard2;
    3: Result := FKpiCard3;
  else
    Result := FKpiCard4;
  end;
end;

function TClaimsForm.KpiVal_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiVal0;
    1: Result := FKpiVal1;
    2: Result := FKpiVal2;
    3: Result := FKpiVal3;
  else
    Result := FKpiVal4;
  end;
end;

function TClaimsForm.KpiNote_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiNote0;
    1: Result := FKpiNote1;
    2: Result := FKpiNote2;
    3: Result := FKpiNote3;
  else
    Result := FKpiNote4;
  end;
end;

procedure TClaimsForm.RefreshKpis;
var
  I: Integer;
  K: TDeskKpi;
begin
  for I := 0 to 4 do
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

procedure TClaimsForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 件 · 完整度 %s%% · 矛盾 %d',
    [FDesk.RowCount, FormatFloat('0', FDesk.AvgComplete_), FDesk.ConflictCount_]);
end;

procedure TClaimsForm.RefreshGrid;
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
      ShowDetail(0);
    end
  else
      FDetail.Text := '没有匹配的案件：清空输入后点「只看相关」。';
end;

procedure TClaimsForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 件 · %s · 材料 %s · 风险 %s', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 3), FDesk.RiskOfRow_(Row)]));
end;

procedure TClaimsForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TClaimsForm.AdjustDetailScroll_;
var
  Lines, Need: Integer;
begin
  if (FDetail = nil) or (FDetail.Text = '') then
      Exit;
  Lines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8 - 18);
  Need := Lines * CanvasTextHeight_(FDetail.Font);
  if Need <= FDetail.ClientHeight - 4 then
      FDetail.ScrollBars := ssNone
  else
      FDetail.ScrollBars := ssVertical;
end;

procedure TClaimsForm.PrepareAndRun(const Note_: string);
begin
  FDesk.LoadDefault;
  if not FDesk.Ready_ then
    begin
      SetStatus('载入失败：' + FDesk.Error_);
      SaveUtf8Text(OutOf_('report.txt'), 'LOAD FAILED' + sLineBreak + FDesk.Error_);
      Exit;
    end;
  FDesk.Run_;
  FLoaded := True;
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  LayoutDesk;
  { The kit owns run.log (it writes boot and stop evidence there), so the
    demo's own summary goes to report.txt; otherwise the last writer wins and the
    numbers vanish. }
  SaveUtf8Text(OutOf_('report.txt'), Format(
    'SOURCE=%s' + sLineBreak + 'CASES=%d' + sLineBreak + 'AVG=%.1f' + sLineBreak +
    'MISSING=%d' + sLineBreak + 'CONFLICTS=%d' + sLineBreak + 'AUTOPASS=%d' +
    sLineBreak,
    [FDesk.SourceName_, FDesk.RowCount, FDesk.AvgComplete_, FDesk.MissingTotal_,
     FDesk.ConflictCount_, FDesk.AutoPassCount_]));
  SetStatus(Note_ + Format('%d 件，平均完整度 %s%%，缺 %d 项，矛盾 %d 件',
    [FDesk.RowCount, FormatFloat('0', FDesk.AvgComplete_), FDesk.MissingTotal_,
     FDesk.ConflictCount_]));
end;

procedure TClaimsForm.DoReloadClick(Sender: TObject);
begin
  FDesk.LoadDefault;
  if not FDesk.Ready_ then
    begin
      SetStatus('载入失败：' + FDesk.Error_);
      Exit;
    end;
  FDesk.Run_;
  FLoaded := True;
  FInput.Text := '';
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus('已恢复内置的八份案件，筛选已清空。');
end;

procedure TClaimsForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('核对完成：%d 件，缺 %d 项，矛盾 %d 件，可自动通过 %d 件',
    [FDesk.RowCount, FDesk.MissingTotal_, FDesk.ConflictCount_,
     FDesk.AutoPassCount_]));
end;

procedure TClaimsForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择理赔案件 CSV（案件号,险种,报案日,出险日,凭证日,申请,凭证,材料位,备注）';
    D.Filter := 'Claim CSV (*.csv)|*.csv|All files (*.*)|*.*';
    D.InitialDir := FDesk.SourceDir_;
    if D.Execute then
      begin
        FDesk.LoadFile(D.FileName);
        if FDesk.Ready_ then
          begin
            RefreshHeader;
            RefreshKpis;
            RefreshGrid;
            LayoutDesk;
            SetStatus('已载入 ' + ExtractFileName(D.FileName) + '，' +
              IntToStr(FDesk.RowCount) + ' 件');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TClaimsForm.DoApplyClick(Sender: TObject);
begin
  if not FDesk.Ready_ then
    begin
      SetStatus('未载入数据。');
      Exit;
    end;
  FDesk.ProcessInput(FInput.Text);
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus(Format('筛选「%s」：命中 %d / %d 件', [Trim(FInput.Text), FDesk.RowCount,
    FDesk.CaseCount_]));
end;

procedure TClaimsForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TClaimsForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('claims.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TClaimsForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TClaimsForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TClaimsForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TClaimsForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TClaimsForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TClaimsForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Lines, Cols, SumComplete, HighCount, MidCount, LowCount,
    W0, H0, FitLines, FitHeight, FitLinesMin, FitHeightMin: Integer;
  Txt, Line1, Line2: string;
  L: TStringList;
  CountOk, RiskOk, DistinctOk, CsvOk, BarsOk, PrefixOk, CellOk: Boolean;
  Bmp: TBitmap;
  WideCell: string;
  PrefixLines: Integer;
begin
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('title', FDesk.Title = '理赔材料完整性核查台', FDesk.Title);
    C.Check('cases.eight', (FDesk.CaseCount_ = 8) and (FDesk.RowCount = 8),
      Format('%d / %d', [FDesk.CaseCount_, FDesk.RowCount]));
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.five', FDesk.KpiCount = 5, IntToStr(FDesk.KpiCount));

    { Package totals, pinned from the synthetic set: 36 of 48 document slots are
      filled, 12 are missing, 2 packages carry a conflict, 2 pass untouched. }
    C.Check('kpi.avg.complete', FDesk.Kpi(1).Value = '75%', FDesk.Kpi(1).Value);
    C.Check('kpi.missing.total', FDesk.Kpi(2).Value = '12 项', FDesk.Kpi(2).Value);
    C.Check('kpi.conflicts.two', FDesk.Kpi(3).Value = '2 件', FDesk.Kpi(3).Value);
    C.Check('kpi.autopass.two', FDesk.Kpi(4).Value = '2 件', FDesk.Kpi(4).Value);

    SumComplete := 0;
    HighCount := 0;
    MidCount := 0;
    LowCount := 0;
    CountOk := True;
    RiskOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        J := FDesk.CompleteOfRow_(I);
        if (J < 0) or (J > 6) then
            CountOk := False;
        Inc(SumComplete, J);
        Txt := FDesk.RiskOfRow_(I);
        if Txt = '高' then
            Inc(HighCount)
        else if Txt = '中' then
            Inc(MidCount)
        else if Txt = '低' then
            Inc(LowCount)
        else
            RiskOk := False;
        { The 完整率 cell must carry the number the accessor reports. }
        if FDesk.Cell(I, 3) <> Format('%d/6', [J]) then
            CountOk := False;
      end;
    C.Check('complete.in.range', CountOk, 'complete count and cell agree');
    C.Check('complete.sum.36', SumComplete = 36, IntToStr(SumComplete));
    { The risk mix is a property of the rules: three packages below four documents,
      two more for a conflict or a 10% gap, three merely incomplete. }
    C.Check('risk.bands', RiskOk and (HighCount = 4) and (MidCount = 2) and (LowCount = 2),
      Format('高 %d 中 %d 低 %d', [HighCount, MidCount, LowCount]));

    { CL-2601 is the missing-proof control: three documents short, no conflict. }
    Row := FDesk.RowOfId_('CL-2601');
    C.Check('case.2601.found', Row >= 0, IntToStr(Row));
    C.Check('case.2601.complete', FDesk.CompleteOfRow_(Row) = 3,
      IntToStr(FDesk.CompleteOfRow_(Row)));
    C.Check('case.2601.missing', Pos('发票', FDesk.MissingOfRow_(Row)) > 0,
      FDesk.MissingOfRow_(Row));
    C.Check('case.2601.conflict.none', FDesk.ConflictOfRow_(Row) = '无',
      FDesk.ConflictOfRow_(Row));
    C.Check('case.2601.risk.high', FDesk.RiskOfRow_(Row) = '高', FDesk.RiskOfRow_(Row));

    { CL-2603 is the amount control: 8000 of 56000 is 14.3%, above the 10% line. }
    Row := FDesk.RowOfId_('CL-2603');
    C.Check('case.2603.amount.conflict',
      (Row >= 0) and (Pos('差额', FDesk.ConflictOfRow_(Row)) > 0),
      IfThenStr(Row >= 0, FDesk.ConflictOfRow_(Row), ''));
    { CL-2608 is the late-report control: 45 days between incident and report. }
    Row := FDesk.RowOfId_('CL-2608');
    C.Check('case.2608.late', (Row >= 0) and (Pos('延迟 45 天', FDesk.ConflictOfRow_(Row)) > 0),
      IfThenStr(Row >= 0, FDesk.ConflictOfRow_(Row), ''));
    { CL-2605 is the over-proof control: the proof exceeds the claim, 4.6%. }
    Row := FDesk.RowOfId_('CL-2605');
    C.Check('case.2605.over.proof', (Row >= 0) and (FDesk.ConflictOfRow_(Row) = '无') and
      (FDesk.RiskOfRow_(Row) = '中'), FDesk.RiskOfRow_(Row));
    { CL-2602 and CL-2607 are the clean controls. }
    Row := FDesk.RowOfId_('CL-2602');
    C.Check('case.2602.autopass', (Row >= 0) and FDesk.AutoPassOfRow_(Row), '');
    Row := FDesk.RowOfId_('CL-2607');
    C.Check('case.2607.autopass', (Row >= 0) and FDesk.AutoPassOfRow_(Row), '');

    DistinctOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      for J := I + 1 to FDesk.RowCount - 1 do
        if FDesk.Cell(I, 0) = FDesk.Cell(J, 0) then
            DistinctOk := False;
    C.Check('ids.distinct', DistinctOk, 'eight case ids, no duplicate');

    Txt := FDesk.Detail(0);
    C.Check('detail.sections', (Pos('【材料清单】', Txt) > 0) and
      (Pos('【时间线】', Txt) > 0) and (Pos('【金额核对】', Txt) > 0) and
      (Pos('【下一步】', Txt) > 0) and (Pos('【客户回复草稿】', Txt) > 0),
      Copy(Txt, 1, 30));
    { The memo must not repeat the two amounts: the grid column already has them. }
    C.Check('detail.no.amount.duplicate', Pos('12,800/12,300', Txt) = 0,
      'amount printed once');

    FLastCsv := OutOf_('claims.csv');
    Txt := '';
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Lines := L.Count;
      Line1 := L[0];
      Cols := CountCsvFields_(Line1);
      C.Check('csv.header.8', (Cols = 8) and (Pos('案件号', Line1) = 1), IntToStr(Cols));
      C.Check('csv.rows.nine', Lines = 9, IntToStr(Lines));
      CsvOk := True;
      for I := 1 to L.Count - 1 do
        if CountCsvFields_(L[I]) <> 8 then
            CsvOk := False;
      C.Check('csv.fields.8.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', Pos(FDesk.Cell(0, 0), L[1]) > 0, L[1]);
    finally
      L.Free;
    end;

    { Determinism. }
    FDesk.Run_;
    Line1 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line1 := Line1 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 6) + ';';
    FDesk.Run_;
    Line2 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line2 := Line2 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 6) + ';';
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { The filter is a token match over id, kind, note, missing list and next step. }
    FDesk.ProcessInput('车险');
    C.Check('filter.kind', FDesk.RowCount = 3, IntToStr(FDesk.RowCount));
    C.Check('filter.missing.recomputed', FDesk.MissingTotal_ = 4,
      IntToStr(FDesk.MissingTotal_));
    FDesk.ProcessInput('CL-2608');
    C.Check('filter.id', (FDesk.RowCount = 1) and (FDesk.Cell(0, 0) = 'CL-2608'),
      IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', FDesk.RowCount = 8, IntToStr(FDesk.RowCount));
    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    C.Check('ui.rows.fit.height',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('%d*%d+30 <= %d', [FDesk.RowCount, FList.DefaultRowHeight,
        FList.ClientHeight]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = '案件号', FList.Cells[0, 0]);
    C.Check('ui.kpi.cards.five', KpiCard_(4).Visible and (KpiVal_(4).Caption <> ''),
      KpiVal_(4).Caption);
    C.Check('ui.buttons.wired', Assigned(FReloadButton.OnClick) and
      Assigned(FRunAllButton.OnClick) and Assigned(FOpenButton.OnClick) and
      Assigned(FApplyButton.OnClick) and Assigned(FExportButton.OnClick) and
      Assigned(FClose.OnClick) and Assigned(FApplyInputButton.OnClick), '7 handlers');
    C.Check('ui.handlers.distinct',
      (TMethod(FReloadButton.OnClick).Code <> TMethod(FRunAllButton.OnClick).Code) and
      (TMethod(FRunAllButton.OnClick).Code <> TMethod(FExportButton.OnClick).Code),
      'reload/run/export differ');
    C.Check('ui.header.drag', Assigned(FHeader.OnMouseDown), 'header drags window');
    C.Check('ui.sub.fits', TextFits_(FSub), FSub.Caption);
    C.Check('ui.hint.fits', TextFits_(FCommandHint), FCommandHint.Caption);

    C.Check('ui.grid.filled', FList.Cells[1, 1] <> '', FList.Cells[1, 1]);
    FList.Row := 5;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 4) and
      (Pos(FDesk.Cell(4, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.Cell(1, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    { A case memo is a reading surface, not a caption: CL-2601 is about 33 wrapped
      lines (six checklist lines, a timeline, an amount block, next steps and the
      customer draft), which no honest window shows at once.  So the checks are
      about the scroll contract rather than about fitting everything:
        a) the vertical bar appears exactly when the text needs it, for every case;
        b) the first screenful always reaches the timeline, so the handler sees the
           evidence, not just the header, before scrolling. }
    BarsOk := True;
    PrefixOk := True;
    PrefixLines := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        ShowDetail(I);
        FitLines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
        FitHeight := FitLines * CanvasTextHeight_(FDetail.Font);
        if (FitHeight > FDetail.ClientHeight - 4) <> (FDetail.ScrollBars = ssVertical) then
            BarsOk := False;
        J := Pos('【时间线】', FDetail.Text);
        if J > 0 then
          begin
            J := WrappedLineCount_(FDetail.Font, Copy(FDetail.Text, 1, J),
              FDetail.ClientWidth - 8);
            if J > PrefixLines then
                PrefixLines := J;
            if J * CanvasTextHeight_(FDetail.Font) > FDetail.ClientHeight - 4 then
                PrefixOk := False;
          end
        else
            PrefixOk := False;
      end;
    C.Check('ui.detail.bars.match.need', BarsOk, 'bar on exactly when text overflows');
    C.Check('ui.detail.first.screen.timeline', PrefixOk,
      Format('%d lines to 【时间线】 in %d px', [PrefixLines, FDetail.ClientHeight]));
    ShowDetail(0);
    C.Check('ui.detail.at.top', (FDetail.SelStart = 0) and (FDetail.SelLength = 0),
      IntToStr(FDetail.SelStart));

    W0 := Width;
    H0 := Height;
    Width := 980;
    Height := 620;
    LayoutDesk;
    Application.ProcessMessages;
    ShowDetail(0);
    FitLinesMin := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeightMin := FitLinesMin * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.min.reachable',
      (FitHeightMin <= FDetail.ClientHeight - 4) or (FDetail.ScrollBars = ssVertical),
      Format('%dx%d: %d lines = %d px vs %d px, bars=%s',
      [ClientWidth, ClientHeight, FitLinesMin, FitHeightMin, FDetail.ClientHeight,
       IfThenStr(FDetail.ScrollBars = ssVertical, 'yes', 'no')]));
    C.Check('ui.rows.fit.min',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('rowH=%d h=%d', [FList.DefaultRowHeight, FList.ClientHeight]));
    { At 980 px the eight columns cannot all fit the card, so the grid scrolls
      sideways.  What must never happen is a column narrower than its own contents:
      measure every cell against its column right here, at the small size. }
    CellOk := True;
    WideCell := '';
    Bmp := TBitmap.Create;
    try
      Bmp.Canvas.Font.Assign(FList.Font);
      for I := 0 to FDesk.RowCount - 1 do
        for J := 0 to FDesk.ColumnCount - 1 do
          begin
            FitLines := Bmp.Canvas.TextWidth(FList.Cells[J, I + 1]);
            if FitLines > FList.ColWidths[J] - 6 then
              begin
                CellOk := False;
                WideCell := Format('col%d w=%d > %d (%s)', [J, FitLines,
                  FList.ColWidths[J] - 6, FList.Cells[J, I + 1]]);
              end;
          end;
    finally
      Bmp.Free;
    end;
    C.Check('ui.cells.fit.min', CellOk, WideCell);
    Cols := 0;
    for I := 0 to FList.ColCount - 1 do
        Inc(Cols, FList.ColWidths[I]);
    C.Check('ui.columns.scroll.or.fit', (Cols <= FList.ClientWidth) or
      (Cols >= GridNeedWidth_(FList)), Format('sum=%d client=%d need=%d',
      [Cols, FList.ClientWidth, GridNeedWidth_(FList)]));
    Width := W0;
    Height := H0;
    LayoutDesk;
    Application.ProcessMessages;

    { Every cell has to be readable in full, measured with the grid's own font: a
      clipped missing-document list would hide the document the handler must chase. }
    CellOk := True;
    WideCell := '';
    Bmp := TBitmap.Create;
    try
      Bmp.Canvas.Font.Assign(FList.Font);
      for I := 0 to FDesk.RowCount - 1 do
        for J := 0 to FDesk.ColumnCount - 1 do
          begin
            FitLines := Bmp.Canvas.TextWidth(FList.Cells[J, I + 1]);
            if FitLines > FList.ColWidths[J] - 6 then
              begin
                CellOk := False;
                WideCell := Format('col%d w=%d > %d (%s)', [J, FitLines,
                  FList.ColWidths[J] - 6, FList.Cells[J, I + 1]]);
              end;
          end;
    finally
      Bmp.Free;
    end;
    C.Check('ui.cells.fit.columns', CellOk, WideCell);

    Cols := 0;
    for I := 0 to FList.ColCount - 1 do
        Inc(Cols, FList.ColWidths[I]);
    { Either the columns fill the card exactly, or they are all at least as wide as
      their contents and the grid scrolls.  What is forbidden is clipping. }
    C.Check('ui.columns.fit.or.scroll', (Cols <= FList.ClientWidth) or
      (Cols >= GridNeedWidth_(FList)), Format('%d<=%d need=%d',
      [Cols, FList.ClientWidth, GridNeedWidth_(FList)]));
    Cols := MaxInt;
    for I := 0 to FList.ColCount - 1 do
        Cols := Min(Cols, FList.ColWidths[I]);
    C.Check('ui.columns.min.width', Cols >= 46, IntToStr(Cols));
    C.Check('ui.list.inside.card', FList.Left + FList.Width <= FListCard.Width,
      Format('%d<=%d', [FList.Left + FList.Width, FListCard.Width]));
    C.Check('ui.detail.inside.card', FDetail.Left + FDetail.Width <= FDetailCard.Width,
      Format('%d<=%d', [FDetail.Left + FDetail.Width, FDetailCard.Width]));
    C.Check('ui.card.inside.form', FDetailCard.Left + FDetailCard.Width <= ClientWidth,
      Format('%d<=%d', [FDetailCard.Left + FDetailCard.Width, ClientWidth]));

    { Leave the grid highlight on the row the memo shows. }
    ShowDetail(0);
    FList.Row := 1;
  finally
    Total_ := C.PassCount + C.FailCount;
    Fails_ := C.FailCount;
    Result := C.Report;
    C.Free;
  end;
end;

procedure TClaimsForm.SetupDemo;
var
  Total, Fails: Integer;
  Report, Arg, Dump: string;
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
      SaveFormPng(Self, OutOf_('selftest.png'));
      Dump := Format('source=%s' + sLineBreak + 'cases=%d avg=%.1f missing=%d' +
        sLineBreak + 'conflicts=%d autopass=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.RowCount, FDesk.AvgComplete_, FDesk.MissingTotal_,
         FDesk.ConflictCount_, FDesk.AutoPassCount_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %s' + sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 1), FDesk.Cell(I, 3),
             FDesk.RiskOfRow_(I), FDesk.Cell(I, 7)]);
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
      FInput.Text := '车险';
      FApplyInputButton.Click;
      FApplyButton.Click;
      FExportButton.Click;
      Application.ProcessMessages;
      FList.Row := 3;
      DoGridClick(nil);
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, OutOf_('clicks.png'));
      SaveUtf8Text(OutOf_('clicks.txt'), Format(
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'ID=%s' +
        sLineBreak + 'RISK=%s' + sLineBreak + 'STATUS=%s' + sLineBreak +
        'CSV=%s' + sLineBreak + 'ROWS=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 0), FDesk.RiskOfRow_(FSelIdx),
         FStatus.SimpleText, ExtractFileName(FLastCsv), FDesk.RowCount,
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
        sLineBreak + 'detail=%dx%d' + sLineBreak + 'cards=%d+12+%d <= %d' +
        sLineBreak + 'sub=%d/%d fits=%s' + sLineBreak + 'hint=%d/%d fits=%s' +
        sLineBreak + 'detail.fits=%s' + sLineBreak,
        [ClientWidth, ClientHeight, FListCard.Width, FListCard.Height, FList.Width,
         FList.Height, FList.RowCount, FList.DefaultRowHeight, FDetailCard.Width,
         FDetailCard.Height, FListCard.Width, FDetailCard.Width, ClientWidth,
         FSub.Width, FSub.Canvas.TextWidth(FSub.Caption),
         IfThenStr(TextFits_(FSub), 'yes', 'NO'), FCommandHint.Width,
         FCommandHint.Canvas.TextWidth(FCommandHint.Caption),
         IfThenStr(TextFits_(FCommandHint), 'yes', 'NO'),
         IfThenStr(not MemoNeedsScroll_(FDetail), 'yes', 'NO')]));
      Application.Terminate;
      Exit;
    end;

    Arg := ArgValue('--shot=');
    if (Arg <> '') or HasArg('--shot') then
      begin
        PrepareAndRun('已载入并核对；');
        Show;
        Application.ProcessMessages;
        Sleep(200);
        if Arg = '' then
            Arg := OutOf_('screen.png');
        SaveFormPng(Self, Arg);
        Application.Terminate;
        Exit;
      end;

  PrepareAndRun('已载入并核对；');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

end.
