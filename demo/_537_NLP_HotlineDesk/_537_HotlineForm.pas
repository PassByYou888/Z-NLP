{
  Demo 537 - government hotline triage desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the request-filter band, the KPI strip (four cards), then the ticket table
  beside the dispatch-evidence memo.  Nothing below the .lfm's design geometry is
  hard coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with eight columns, one row per ticket.  The core
  owns every number; this unit moves pixels and forwards clicks.  Four cards, not
  five, so the strip is laid out from KpiCount and the fifth card stays hidden.

  Click path, printed in the subtitle:
    load -> filter a ticket -> read the dispatch reason and the reply draft -> export CSV.

  Command line
    --selftest   check everything, capture, exit (exit code = number of failures)
    --clicks     press every button, filter, pick a row, capture
    --resize     shrink to 980x620, capture
    --shot=<f>   check and capture to <f>
}

unit _537_HotlineForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _537_HotlineCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  THotlineForm = class(TForm)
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
    FDesk: THotlineDesk;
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
  HotlineForm: THotlineForm;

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

function THotlineForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure THotlineForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := THotlineDesk.Create;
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

  FDetail.Text := '尚未分派。点「重新分派」后选左侧任一件工单，右侧给出分派依据、时限、合并建议与回复草稿。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新分派」按关键词规则分派 32 件诉求。');
end;

procedure THotlineForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ How wide each column must be to show its own contents whole: the header plus the
  widest cell below it, measured with the grid's font, plus six pixels of breathing
  room.  Recomputed on every layout because the filter changes the visible text and
  the font can change with it. }
procedure THotlineForm.MeasureNeed_;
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

procedure THotlineForm.LayoutDesk;var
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

function THotlineForm.KpiCard_(const I: Integer): TPanel;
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

function THotlineForm.KpiVal_(const I: Integer): TLabel;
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

function THotlineForm.KpiNote_(const I: Integer): TLabel;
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

procedure THotlineForm.RefreshKpis;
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

procedure THotlineForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 件 · 紧急 %d · 重复组 %d',
    [FDesk.RowCount, FDesk.UrgentCount_, FDesk.RepeatGroupCount_]);
end;
procedure THotlineForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的工单：清空输入后点「只看相关」恢复全部。';
end;

procedure THotlineForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 件 · %s · %s · %s · %s', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 3), FDesk.Cell(Row, 4), FDesk.Cell(Row, 5)]));
end;
procedure THotlineForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure THotlineForm.AdjustDetailScroll_;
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

procedure THotlineForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'CASES=%d' + sLineBreak + 'GROUPS=%d' + sLineBreak +
    'URGENT=%d' + sLineBreak + 'TOP_DEPT=%s' + sLineBreak + 'TOP_COUNT=%d' +
    sLineBreak,
    [FDesk.SourceName_, FDesk.RowCount, FDesk.RepeatGroupCount_, FDesk.UrgentCount_,
     FDesk.TopDept_, FDesk.TopDeptCount_]));
  SetStatus(Note_ + Format('%d 件，紧急 %d 件，重复组 %d 组，承办最多 %s %d 件',
    [FDesk.RowCount, FDesk.UrgentCount_, FDesk.RepeatGroupCount_, FDesk.TopDept_,
     FDesk.TopDeptCount_]));
end;
procedure THotlineForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已恢复内置的 32 件诉求，筛选已清空。');
end;
procedure THotlineForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('分派完成：%d 件，紧急 %d 件，重复组 %d 组，承办最多 %s %d 件',
    [FDesk.RowCount, FDesk.UrgentCount_, FDesk.RepeatGroupCount_, FDesk.TopDept_,
     FDesk.TopDeptCount_]));
end;
procedure THotlineForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择诉求 CSV（工单号,来源,诉求,地点,部门,紧急,重复,时限）';
    D.Filter := FDesk.FileFilter;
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

procedure THotlineForm.DoApplyClick(Sender: TObject);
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
    FDesk.Count_]));
end;

procedure THotlineForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure THotlineForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('hotline.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure THotlineForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure THotlineForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure THotlineForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure THotlineForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure THotlineForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function THotlineForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Row2, Lines, Cols, RowH, Visible, FitLines, FitHeight, FitLinesMin,
    FitHeightMin, UrgN, DeptN, SizeN, GrpN: Integer;
  Txt, Line1, Line2: string;
  L, Depts, Cats: TStringList;
  BarsOk, PrefixOk, CellOk, CsvOk, GroupOk, DueOk, DistinctOk, LeakOk, MergeOk: Boolean;
  W0, H0: Integer;
  Bmp: TBitmap;
  WideCell: string;

  function UrgentAt_(const Id: string): Boolean;
  var
    R: Integer;
  begin
    R := FDesk.RowOfId_(Id);
    Result := (R >= 0) and (FDesk.UrgencyOfRow_(R) = 1) and (FDesk.DueOfRow_(R) = 1);
  end;

  function SameGroup_(const A, B: string): Boolean;
  var
    RA, RB: Integer;
  begin
    RA := FDesk.RowOfId_(A);
    RB := FDesk.RowOfId_(B);
    Result := (RA >= 0) and (RB >= 0) and (FDesk.GroupOfRow_(RA) <> '—') and
      (FDesk.GroupOfRow_(RA) = FDesk.GroupOfRow_(RB));
  end;

  function Ungrouped_(const A: string): Boolean;
  var
    RA: Integer;
  begin
    RA := FDesk.RowOfId_(A);
    Result := (RA >= 0) and (FDesk.GroupOfRow_(RA) = '—');
  end;

begin
  Total_ := 0;
  Fails_ := 0;
  if not FLoaded then
    begin
      Result := 'NOT LOADED';
      Exit;
    end;
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('title', FDesk.Title = '政务热线诉求分派台', FDesk.Title);
    C.Check('headline', Pos('承办部门', FDesk.Headline) > 0, FDesk.Headline);
    C.Check('cases.thirtytwo', (FDesk.Count_ = 32) and (FDesk.RowCount = 32),
      Format('%d total, %d shown', [FDesk.Count_, FDesk.RowCount]));
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));
    C.Check('kpi.open.32', FDesk.Kpi(0).Value = '32 件', FDesk.Kpi(0).Value);
    C.Check('kpi.groups.eight', FDesk.Kpi(1).Value = '8 组', FDesk.Kpi(1).Value);
    C.Check('kpi.urgent.four', FDesk.Kpi(2).Value = '4 件', FDesk.Kpi(2).Value);
    C.Check('kpi.top.dept', FDesk.Kpi(3).Value = '住建局 8', FDesk.Kpi(3).Value);
    C.Check('top.dept', (FDesk.TopDept_ = '住建局') and (FDesk.TopDeptCount_ = 8),
      Format('%s %d', [FDesk.TopDept_, FDesk.TopDeptCount_]));

    { Eight departments carry the whole set; the 属地街道 fallback must stay unused,
      otherwise some complaint lost its keyword mapping. }
    Depts := TStringList.Create;
    Cats := TStringList.Create;
    try
      Depts.Sorted := True;
      Depts.Duplicates := dupIgnore;
      Cats.Sorted := True;
      Cats.Duplicates := dupIgnore;
      DeptN := 0;
      for I := 0 to FDesk.RowCount - 1 do
        begin
          Depts.Add(FDesk.DeptOfRow_(I));
          Cats.Add(FDesk.CategoryOfRow_(I));
          if FDesk.DeptOfRow_(I) = '住建局' then
              Inc(DeptN);
        end;
      C.Check('dept.distinct.eight', Depts.Count = 8, IntToStr(Depts.Count));
      C.Check('dept.no.fallback', Depts.IndexOf('属地街道') < 0,
        Depts.CommaText);
      C.Check('category.distinct.eight', Cats.Count = 8, Cats.CommaText);
      C.Check('dept.housing.eight', DeptN = 8, IntToStr(DeptN));
    finally
      Depts.Free;
      Cats.Free;
    end;

    { Urgency drives the deadline: 1 day for life safety, 3 for service outage,
      7 for everything else.  Every row is checked, not just the four urgent ones. }
    UrgN := 0;
    DueOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        case FDesk.UrgencyOfRow_(I) of
          1: if FDesk.DueOfRow_(I) <> 1 then
                 DueOk := False;
          2: if FDesk.DueOfRow_(I) <> 3 then
                 DueOk := False;
        else
          if FDesk.DueOfRow_(I) <> 7 then
              DueOk := False;
        end;
        if FDesk.UrgencyOfRow_(I) = 1 then
            Inc(UrgN);
      end;
    C.Check('urgent.four', (UrgN = 4) and (FDesk.UrgentCount_ = 4),
      Format('%d counted, %d reported', [UrgN, FDesk.UrgentCount_]));
    C.Check('urgent.ids', UrgentAt_('HX-2605') and UrgentAt_('HX-2607') and
      UrgentAt_('HX-2613') and UrgentAt_('HX-2625'), 'sinkhole/trapped lift/hygiene/gas');
    C.Check('due.matches.urgency', DueOk, '1/3/7 working days');

    { Eight repeat groups.  Each member's stamped group number must agree with the
      group size the core reports, so a half-merged pair cannot slip through. }
    GrpN := 0;
    GroupOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if FDesk.GroupOfRow_(I) = '—' then
            Continue;
        Inc(GrpN);
        SizeN := 0;
        for J := 0 to FDesk.RowCount - 1 do
          if FDesk.GroupOfRow_(J) = FDesk.GroupOfRow_(I) then
              Inc(SizeN);
        if SizeN <> FDesk.GroupSizeOfRow_(I) then
            GroupOk := False;
      end;
    C.Check('groups.eight', (FDesk.RepeatGroupCount_ = 8) and (GrpN > 0),
      Format('%d reported, %d stamped rows', [FDesk.RepeatGroupCount_, GrpN]));
    C.Check('group.sizes.match', GroupOk, 'stamped size equals member count');
    C.Check('group.noise.triple', SameGroup_('HX-2601', 'HX-2602') and
      SameGroup_('HX-2601', 'HX-2632') and
      (FDesk.GroupSizeOfRow_(FDesk.RowOfId_('HX-2601')) = 3), 'noise x3');
    Row := FDesk.RowOfId_('HX-2601');
    Row2 := FDesk.RowOfId_('HX-2632');
    C.Check('group.same.location.category',
      (FDesk.Cell(Row, 3) = FDesk.Cell(Row2, 3)) and
      (FDesk.CategoryOfRow_(Row) = FDesk.CategoryOfRow_(Row2)), FDesk.Cell(Row, 3));
    C.Check('group.lift.merged', SameGroup_('HX-2607', 'HX-2608'), 'trapped + noise');
    C.Check('group.water.merged', SameGroup_('HX-2606', 'HX-2627'), 'standing water');
    C.Check('group.odor.merged', SameGroup_('HX-2616', 'HX-2617'), 'industrial odor');
    C.Check('group.tutoring.merged', SameGroup_('HX-2619', 'HX-2631'), 'paid tutoring');
    C.Check('group.registration.merged', SameGroup_('HX-2621', 'HX-2629'),
      'hospital appointment');
    C.Check('group.vaccine.merged', SameGroup_('HX-2622', 'HX-2630'), 'vaccine cold chain');

    { Two regressions the source could not handle: the street name 食品街 contains
      食品, so a price and a prepaid-card ticket were filed as food safety; and
      专家号挂不上 does not contain the string 挂号, so it escaped the merge. }
    LeakOk := (not Ungrouped_('HX-2613')) and Ungrouped_('HX-2614') and
      Ungrouped_('HX-2615');
    C.Check('group.food.street.not.merged', LeakOk,
      'price and prepaid stay apart from hygiene');
    MergeOk := SameGroup_('HX-2621', 'HX-2629');
    C.Check('group.no.registration.escape', MergeOk, '号挂不上 counts as 挂号');
    C.Check('group.gas.not.merged', Ungrouped_('HX-2625') and Ungrouped_('HX-2626'),
      'leak and low pressure differ');

    { The detail memo is the deliverable a dispatcher reads, so every section must
      be present and the urgent reply must promise the 1-day deadline. }
    Txt := FDesk.Detail(FDesk.RowOfId_('HX-2607'));
    C.Check('detail.sections', (Pos('【诉求】', Txt) > 0) and
      (Pos('【分派依据】', Txt) > 0) and (Pos('【紧急与时限】', Txt) > 0) and
      (Pos('【重复投诉】', Txt) > 0) and (Pos('【建议回复】', Txt) > 0) and
      (Pos('【升级建议】', Txt) > 0), 'six sections');
    C.Check('detail.urgent.reply', Pos('1 个工作日', Txt) > 0, 'promised deadline');
    C.Check('detail.urgent.dept', (Pos('住建局', Txt) > 0) and (Pos('电梯', Txt) > 0),
      'lift goes to housing');
    C.Check('detail.urgent.peer', Pos('HX-2608', Txt) > 0, 'peer listed');
    Txt := FDesk.Detail(FDesk.RowOfId_('HX-2601'));
    C.Check('detail.group.peers', (Pos('HX-2602', Txt) > 0) and
      (Pos('HX-2632', Txt) > 0), 'both peers listed');
    { A ticket with no peer must say so, and must not print the merge advice the
      grouped ones carry.  Pos returns 0 when absent, so compare against zero. }
    Row := FDesk.RowOfId_('HX-2603');
    Txt := FDesk.Detail(Row);
    C.Check('detail.single.no.peers', (Row >= 0) and
      (Pos('当前未发现', Txt) > 0) and (Pos('建议合并派单', Txt) = 0),
      Format('row=%d merge=%d', [Row, Pos('建议合并派单', Txt)]));

    FLastCsv := OutOf_('hotline.csv');
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Cols := 0;
      CsvOk := True;
      if L.Count > 0 then
        begin
          Line1 := L[0];
          Cols := CountCsvFields_(Line1);
          for I := 0 to L.Count - 1 do
            if CountCsvFields_(L[I]) <> Cols then
                CsvOk := False;
        end
      else
          Line1 := '';
      C.Check('csv.header.8', (Cols = 8) and (Pos('工单号', Line1) = 1), IntToStr(Cols));
      C.Check('csv.rows.thirtythree', L.Count = 33, IntToStr(L.Count));
      C.Check('csv.fields.8.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', (L.Count > 1) and
        (Pos(FDesk.Cell(0, 0), L[1]) > 0), L[1]);
      Line1 := L.Text;
    finally
      L.Free;
    end;

    { The same input must produce the same file twice, or the numbers are not
      reproducible and cannot be audited. }
    FDesk.Run_;
    FDesk.ExportCsv(FLastCsv, Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Line2 := L.Text;
    finally
      L.Free;
    end;
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { Filtering narrows the same desk: the metrics are recomputed inside the
      filtered scope, not left at the whole-set values. }
    FDesk.ProcessInput('电梯');
    C.Check('filter.lift', (FDesk.RowCount = 2) and (FDesk.RepeatGroupCount_ = 1) and
      (FDesk.UrgentCount_ = 1), Format('%d rows, %d groups, %d urgent',
      [FDesk.RowCount, FDesk.RepeatGroupCount_, FDesk.UrgentCount_]));
    C.Check('filter.lift.dept', (FDesk.TopDept_ = '住建局') and
      (FDesk.TopDeptCount_ = 2), Format('%s %d', [FDesk.TopDept_, FDesk.TopDeptCount_]));
    FDesk.ProcessInput('住建局');
    C.Check('filter.dept', FDesk.RowCount = 8, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('HX-2605');
    DistinctOk := (FDesk.RowCount = 1) and (FDesk.Cell(0, 0) = 'HX-2605');
    C.Check('filter.id', DistinctOk, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', (FDesk.RowCount = 32) and (FDesk.RepeatGroupCount_ = 8),
      Format('%d rows, %d groups', [FDesk.RowCount, FDesk.RepeatGroupCount_]));

    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    { Thirty-two rows never fit one screen; what matters is a readable row height and
      enough rows on screen to work with. }
    RowH := FList.DefaultRowHeight;
    Visible := (FList.ClientHeight - 30) div Max(1, RowH);
    C.Check('ui.rows.readable', (RowH >= 24) and (RowH <= 32), IntToStr(RowH));
    C.Check('ui.rows.visible', Visible >= 10, Format('%d rows at %d px', [Visible, RowH]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = '工单号', FList.Cells[0, 0]);
    C.Check('ui.kpi.cards.four', KpiCard_(3).Visible and (KpiVal_(3).Caption <> '') and
      (not KpiCard_(4).Visible), Format('%s / hidden %s',
      [KpiVal_(3).Caption, BoolToStr(not KpiCard_(4).Visible, True)]));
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

    C.Check('ui.grid.filled', FList.Cells[2, 1] <> '', FList.Cells[2, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.Cell(5, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.Cell(1, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    { Scroll contract over all thirty-two rows: the bar appears exactly when the text
      needs it, and the first screenful always reaches the dispatch reason. }
    BarsOk := True;
    PrefixOk := True;
    FitLines := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        ShowDetail(I);
        J := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
        FitHeight := J * CanvasTextHeight_(FDetail.Font);
        if (FitHeight > FDetail.ClientHeight - 4) <> (FDetail.ScrollBars = ssVertical) then
            BarsOk := False;
        J := Pos('【分派依据】', FDetail.Text);
        if J > 0 then
          begin
            J := WrappedLineCount_(FDetail.Font, Copy(FDetail.Text, 1, J),
              FDetail.ClientWidth - 8);
            if J > FitLines then
                FitLines := J;
            if J * CanvasTextHeight_(FDetail.Font) > FDetail.ClientHeight - 4 then
                PrefixOk := False;
          end
        else
            PrefixOk := False;
      end;
    C.Check('ui.detail.bars.match.need', BarsOk, 'bar on exactly when text overflows');
    C.Check('ui.detail.first.screen.basis', PrefixOk,
      Format('%d lines to 【分派依据】 in %d px', [FitLines, FDetail.ClientHeight]));
    ShowDetail(0);
    C.Check('ui.detail.at.top', (FDetail.SelStart = 0) and (FDetail.SelLength = 0),
      IntToStr(FDetail.SelStart));

    { Every cell readable in full, measured with the grid's own font, at design size
      and at the 980 px minimum. }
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

    { The 980x620 minimum: nothing may be clipped, the row height stays readable and
      the memo keeps its scroll contract. }
    W0 := Width;
    H0 := Height;
    Width := 980;
    Height := 620;
    LayoutDesk;
    Application.ProcessMessages;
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
    C.Check('ui.rows.readable.min', (FList.DefaultRowHeight >= 24) and
      (FList.DefaultRowHeight <= 32), IntToStr(FList.DefaultRowHeight));
    ShowDetail(0);
    FitLinesMin := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeightMin := FitLinesMin * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.min.reachable',
      (FitHeightMin <= FDetail.ClientHeight - 4) or (FDetail.ScrollBars = ssVertical),
      Format('%dx%d: %d lines = %d px vs %d px', [ClientWidth, ClientHeight,
       FitLinesMin, FitHeightMin, FDetail.ClientHeight]));
    Width := W0;
    Height := H0;
    LayoutDesk;
    Application.ProcessMessages;
    ShowDetail(0);
    FList.Row := 1;
  finally
    Total_ := C.PassCount + C.FailCount;
    Fails_ := C.FailCount;
    Result := C.Report;
    C.Free;
  end;
end;

procedure THotlineForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'cases=%d groups=%d urgent=%d' +
        sLineBreak + 'top_dept=%s top_count=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.RowCount, FDesk.RepeatGroupCount_, FDesk.UrgentCount_,
         FDesk.TopDept_, FDesk.TopDeptCount_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %s %s %s' + sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 2), FDesk.Cell(I, 3),
             FDesk.Cell(I, 4), FDesk.Cell(I, 5), FDesk.Cell(I, 6), FDesk.Cell(I, 7)]);
      SaveUtf8Text(OutOf_('selftest.txt'), Dump + '--- checks' + sLineBreak + Report);
      Application.Terminate;
      Halt(Ord(Fails > 0));
    end;

  if HasArg('--clicks') then
    begin
      { Show first: the status bar and the grid only get real handles once the
        window exists, and a status write before that raises OS error 6. }
      Show;
      Application.ProcessMessages;
      PrepareAndRun('点击测试；');
      Sleep(200);
      FReloadButton.Click;
      FRunAllButton.Click;
      FInput.Text := '电梯';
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
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'CASE=%s' +
        sLineBreak + 'DEPT=%s' + sLineBreak + 'URGENCY=%s' + sLineBreak +
        'STATUS=%s' + sLineBreak + 'CSV=%s' + sLineBreak + 'ROWS=%d' +
        sLineBreak + 'GROUPS=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 0), FDesk.Cell(FSelIdx, 4),
         FDesk.Cell(FSelIdx, 5), FStatus.SimpleText, ExtractFileName(FLastCsv),
         FDesk.RowCount, FDesk.RepeatGroupCount_, FHeaderStat.Caption]));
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
        Show;
        Application.ProcessMessages;
        PrepareAndRun('已载入并核对；');
        Sleep(200);
        if Arg = '' then
            Arg := OutOf_('screen.png');
        SaveFormPng(Self, Arg);
        Application.Terminate;
        Exit;
      end;

  Show;
  Application.ProcessMessages;
  PrepareAndRun('已载入并核对；');
  Application.Run;
end;

end.
