{
  Demo 536 - claim completeness desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the case-filter band, the KPI strip (five cards), then the case table beside
  the checklist/timeline memo.  Nothing below the .lfm's design geometry is hard
  coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with eight columns, one row per listing.  The core
  owns every number; this unit moves pixels and forwards clicks.

  Click path, printed in the subtitle:
    load -> pick a listing -> read the blocking items and the title draft -> export CSV.

  Command line
    --selftest   check everything, capture, exit (exit code = number of failures)
    --clicks     press every button, filter, pick a row, capture
    --resize     shrink to 980x620, capture
    --shot=<f>   check and capture to <f>
}

unit _538_ListingForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _538_ListingCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TListingForm = class(TForm)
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
    FDesk: TListingDesk;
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
  ListingForm: TListingForm;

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

function TListingForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TListingForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TListingDesk.Create;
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

  FDetail.Text := '尚未审查。点「重新审查」后选左侧任一条目，右侧给出阻断项、整改顺序与标题草稿。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新审查」按平台规则审查 20 条 Listing。');
end;

procedure TListingForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ How wide each column must be to show its own contents whole: the header plus the
  widest cell below it, measured with the grid's font, plus six pixels of breathing
  room.  Recomputed on every layout because the filter changes the visible text and
  the font can change with it. }
procedure TListingForm.MeasureNeed_;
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

procedure TListingForm.LayoutDesk;var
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

function TListingForm.KpiCard_(const I: Integer): TPanel;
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

function TListingForm.KpiVal_(const I: Integer): TLabel;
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

function TListingForm.KpiNote_(const I: Integer): TLabel;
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

procedure TListingForm.RefreshKpis;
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

procedure TListingForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 条 · 高风险 %d · 禁用语 %d',
    [FDesk.RowCount, FDesk.HighCount_, FDesk.BannedCount_]);
end;
procedure TListingForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的 Listing：清空输入后点「只看相关」。';
end;

procedure TListingForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 条 · %s · %s · 风险 %s · %s', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 2), FDesk.Cell(Row, 4), FDesk.Cell(Row, 6)]));
end;
procedure TListingForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TListingForm.AdjustDetailScroll_;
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

procedure TListingForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'LISTINGS=%d' + sLineBreak + 'HIGH=%d' + sLineBreak +
    'BANNED=%d' + sLineBreak + 'MISSING_CERT=%d' + sLineBreak + 'LOW=%d' +
    sLineBreak + 'ISSUES=%d' + sLineBreak,
    [FDesk.SourceName_, FDesk.RowCount, FDesk.HighCount_, FDesk.BannedCount_,
     FDesk.MissingCertCount_, FDesk.LowCount_, FDesk.TotalIssues_]));
  SetStatus(Note_ + Format('%d 条，高风险 %d，禁用语 %d，认证缺失 %d',
    [FDesk.RowCount, FDesk.HighCount_, FDesk.BannedCount_, FDesk.MissingCertCount_]));
end;
procedure TListingForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已恢复内置的 20 条 Listing，筛选已清空。');
end;
procedure TListingForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('审查完成：%d 条，高风险 %d，禁用语 %d，认证缺失 %d，可上架 %d',
    [FDesk.RowCount, FDesk.HighCount_, FDesk.BannedCount_, FDesk.MissingCertCount_,
     FDesk.LowCount_]));
end;
procedure TListingForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择 Listing CSV（SKU,平台,站点,类目,标题,卖点,认证）';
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
              IntToStr(FDesk.RowCount) + ' 条');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TListingForm.DoApplyClick(Sender: TObject);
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
  SetStatus(Format('筛选「%s」：命中 %d / %d 条', [Trim(FInput.Text), FDesk.RowCount,
    FDesk.Count_]));
end;

procedure TListingForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TListingForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('listing.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TListingForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TListingForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TListingForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TListingForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TListingForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TListingForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Lines, Cols, HighN, MidN, LowN, RowH, Visible, FitLines, FitHeight,
    Num, PrevNum, FitLinesMin, FitHeightMin: Integer;
  Txt, Line1, Line2, Sku: string;
  L: TStringList;
  CountOk, RiskOk, DistinctOk, CsvOk, BarsOk, PrefixOk, CellOk, NumberOk: Boolean;
  W0, H0: Integer;
  Bmp: TBitmap;
  WideCell: string;
begin
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('title', FDesk.Title = '跨境 Listing 合规审查台', FDesk.Title);
    C.Check('listings.twenty', (FDesk.Count_ = 20) and (FDesk.RowCount = 20),
      Format('%d / %d', [FDesk.Count_, FDesk.RowCount]));
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.five', FDesk.KpiCount = 5, IntToStr(FDesk.KpiCount));

    { Package totals, pinned from the synthetic set: eight listings are blocked by a
      banned word or a missing certificate, six carry a banned word, five miss a
      certificate the category forces, ten are clean, thirteen issues in total. }
    C.Check('kpi.blocked.eight', FDesk.Kpi(1).Value = '8 条', FDesk.Kpi(1).Value);
    C.Check('kpi.banned.six', FDesk.Kpi(2).Value = '6 条', FDesk.Kpi(2).Value);
    C.Check('kpi.missingcert.five', FDesk.Kpi(3).Value = '5 条', FDesk.Kpi(3).Value);
    C.Check('kpi.clean.ten', FDesk.Kpi(4).Value = '10 条', FDesk.Kpi(4).Value);
    C.Check('issues.total.13', FDesk.TotalIssues_ = 13, IntToStr(FDesk.TotalIssues_));

    HighN := 0;
    MidN := 0;
    LowN := 0;
    RiskOk := True;
    CountOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        Txt := FDesk.RiskOfRow_(I);
        if Txt = '高' then
            Inc(HighN)
        else if Txt = '中' then
            Inc(MidN)
        else if Txt = '低' then
            Inc(LowN)
        else
            RiskOk := False;
        { The 风险 cell must carry what the accessor reports, and the 问题数 cell the
          issue count, so the grid cannot drift from the rules. }
        if FDesk.Cell(I, 4) <> Txt then
            RiskOk := False;
        if FDesk.Cell(I, 5) <> IntToStr(FDesk.IssueCountOfRow_(I)) then
            CountOk := False;
      end;
    C.Check('risk.bands', RiskOk and (HighN = 8) and (MidN = 2) and (LowN = 10),
      Format('高 %d 中 %d 低 %d', [HighN, MidN, LowN]));
    C.Check('issue.count.cells', CountOk, 'cell equals rule count');

    { Banned word detection, case-insensitive, over title plus bullet. }
    Row := FDesk.RowOfSku_('L-2601');
    C.Check('banned.2601', (Row >= 0) and (FDesk.BannedOfRow_(Row) = '100%、Best'),
      IfThenStr(Row >= 0, FDesk.BannedOfRow_(Row), ''));
    C.Check('banned.2601.risk.high', (Row >= 0) and (FDesk.RiskOfRow_(Row) = '高'),
      IfThenStr(Row >= 0, FDesk.RiskOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2604');
    C.Check('banned.2604.three', (Row >= 0) and
      (Pos('Cure', FDesk.BannedOfRow_(Row)) > 0) and
      (Pos('Permanent', FDesk.BannedOfRow_(Row)) > 0) and
      (Pos('100%', FDesk.BannedOfRow_(Row)) > 0),
      IfThenStr(Row >= 0, FDesk.BannedOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2606');
    C.Check('banned.2606.no1', (Row >= 0) and (Pos('No.1', FDesk.BannedOfRow_(Row)) > 0),
      IfThenStr(Row >= 0, FDesk.BannedOfRow_(Row), ''));
    { Clean listings must stay clean: no false positive on ordinary selling copy. }
    for I := 0 to FDesk.RowCount - 1 do
      begin
        Sku := FDesk.Cell(I, 0);
        if (Sku = 'L-2602') or (Sku = 'L-2605') or (Sku = 'L-2612') or
          (Sku = 'L-2620') then
            C.Check('banned.clean.' + Sku, FDesk.BannedOfRow_(I) = '',
              FDesk.BannedOfRow_(I));
      end;

    { Certificate rules: the category forces a family, any member satisfies it. }
    Row := FDesk.RowOfSku_('L-2602');
    C.Check('cert.2602.ok', (Row >= 0) and (FDesk.RiskOfRow_(Row) = '低'),
      IfThenStr(Row >= 0, FDesk.RiskOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2607');
    C.Check('cert.2607.missing', (Row >= 0) and (FDesk.RiskOfRow_(Row) = '高') and
      (FDesk.Cell(Row, 6) = '认证缺失'), IfThenStr(Row >= 0, FDesk.Cell(Row, 6), ''));
    Row := FDesk.RowOfSku_('L-2607');
    C.Check('cert.2607.need.cpc', (Row >= 0) and (FDesk.CertNeedOfRow_(Row) = 'CPC'),
      IfThenStr(Row >= 0, FDesk.CertNeedOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2620');
    C.Check('cert.2620.usda.ok', (Row >= 0) and (FDesk.RiskOfRow_(Row) = '低'),
      IfThenStr(Row >= 0, FDesk.RiskOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2614');
    C.Check('cert.none.required', (Row >= 0) and (FDesk.CertNeedOfRow_(Row) = '无强制认证'),
      IfThenStr(Row >= 0, FDesk.CertNeedOfRow_(Row), ''));
    { Two blocking items on one listing: the count has to add them. }
    Row := FDesk.RowOfSku_('L-2611');
    C.Check('issue.2611.two', (Row >= 0) and (FDesk.IssueCountOfRow_(Row) = 2),
      IfThenStr(Row >= 0, IntToStr(FDesk.IssueCountOfRow_(Row)), ''));

    { Title rules. }
    Row := FDesk.RowOfSku_('L-2615');
    C.Check('title.stuffing', (Row >= 0) and (FDesk.Cell(Row, 6) = '关键词堆砌') and
      (FDesk.Cell(Row, 7) = '合并关键词'), IfThenStr(Row >= 0, FDesk.Cell(Row, 6), ''));
    Row := FDesk.RowOfSku_('L-2616');
    C.Check('title.localization', (Row >= 0) and (FDesk.Cell(Row, 6) = '本地化问题') and
      (FDesk.Cell(Row, 7) = '改本地化'), IfThenStr(Row >= 0, FDesk.Cell(Row, 6), ''));
    { A German title with two umlauts: 23 characters, more bytes.  The cell has to
      show it whole, which only works when the slice counts characters. }
    Row := FDesk.RowOfSku_('L-2603');
    C.Check('title.utf8.cell.whole', (Row >= 0) and
      (FDesk.Cell(Row, 3) = FDesk.TitleOfRow_(Row)), IfThenStr(Row >= 0, FDesk.Cell(Row, 3), ''));
    Row := FDesk.RowOfSku_('L-2601');
    C.Check('title.long.truncated', (Row >= 0) and
      (Pos('…', FDesk.Cell(Row, 3)) > 0), IfThenStr(Row >= 0, FDesk.Cell(Row, 3), ''));

    { The title draft has to remove every banned expression it knows how to rewrite. }
    Row := FDesk.RowOfSku_('L-2601');
    C.Check('clean.2601', (Row >= 0) and
      (FDesk.CleanTitleOfRow_(Row) = '15W Wireless Charger | Fast Charging | Durable'),
      IfThenStr(Row >= 0, FDesk.CleanTitleOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2613');
    C.Check('clean.2613', (Row >= 0) and
      (FDesk.CleanTitleOfRow_(Row) = 'Self-Cleaning Mop That Stays Clean'),
      IfThenStr(Row >= 0, FDesk.CleanTitleOfRow_(Row), ''));
    Row := FDesk.RowOfSku_('L-2604');
    C.Check('clean.2604.no.cure', (Row >= 0) and
      (Pos('Cure', FDesk.CleanTitleOfRow_(Row)) = 0) and
      (Pos('Permanently', FDesk.CleanTitleOfRow_(Row)) = 0),
      IfThenStr(Row >= 0, FDesk.CleanTitleOfRow_(Row), ''));

    { Detail memo. }
    Txt := FDesk.Detail(0);
    C.Check('detail.sections', (Pos('【标题】', Txt) > 0) and (Pos('【卖点】', Txt) > 0) and
      (Pos('【阻断项】', Txt) > 0) and (Pos('【整改顺序】', Txt) > 0) and
      (Pos('【标题改写示例】', Txt) > 0) and (Pos('【复核备注】', Txt) > 0),
      Copy(Txt, 1, 30));
    { The step numbers must run 1..n without gaps: the source printed a fixed number
      per rule, so a listing with one problem started at "2." or "4.". }
    Row := FDesk.RowOfSku_('L-2607');
    Txt := FDesk.Detail(Row);
    L := TStringList.Create;
    try
      L.Text := Txt;
      NumberOk := True;
      PrevNum := 0;
      for I := 0 to L.Count - 1 do
        begin
          Line1 := Trim(L[I]);
          if (Line1 = '') or (Line1[1] < '0') or (Line1[1] > '9') then
              Continue;
          J := Pos('. ', Line1);
          if J < 2 then
              Continue;
          Num := StrToIntDef(Copy(Line1, 1, J - 1), -1);
          if Num <> PrevNum + 1 then
              NumberOk := False;
          PrevNum := Num;
        end;
      C.Check('detail.steps.numbered', NumberOk and (PrevNum = 1),
        Format('last=%d', [PrevNum]));
    finally
      L.Free;
    end;

    DistinctOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      for J := I + 1 to FDesk.RowCount - 1 do
        if FDesk.Cell(I, 0) = FDesk.Cell(J, 0) then
            DistinctOk := False;
    C.Check('skus.distinct', DistinctOk, 'twenty SKUs, no duplicate');

    FLastCsv := OutOf_('listing.csv');
    Txt := '';
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Lines := L.Count;
      Line1 := L[0];
      Cols := CountCsvFields_(Line1);
      C.Check('csv.header.8', (Cols = 8) and (Pos('SKU', Line1) = 1), IntToStr(Cols));
      C.Check('csv.rows.twentyone', Lines = 21, IntToStr(Lines));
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
        Line1 := Line1 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 4) + ';';
    FDesk.Run_;
    Line2 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line2 := Line2 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 4) + ';';
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { Filter is a case-insensitive token match over SKU, platform, site, category and
      title. }
    FDesk.ProcessInput('电子');
    C.Check('filter.category', FDesk.RowCount = 3, IntToStr(FDesk.RowCount));
    C.Check('filter.metrics.recomputed', (FDesk.HighCount_ = 1) and
      (FDesk.BannedCount_ = 1) and (FDesk.MissingCertCount_ = 1),
      Format('%d/%d/%d', [FDesk.HighCount_, FDesk.BannedCount_, FDesk.MissingCertCount_]));
    FDesk.ProcessInput('Shopee');
    C.Check('filter.platform', FDesk.RowCount = 5, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('L-2614');
    C.Check('filter.sku', (FDesk.RowCount = 1) and (FDesk.Cell(0, 0) = 'L-2614'),
      IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', FDesk.RowCount = 20, IntToStr(FDesk.RowCount));
    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    { Twenty rows never fit one screen; what matters is a readable row height and
      enough rows on screen to work with. }
    RowH := FList.DefaultRowHeight;
    Visible := (FList.ClientHeight - 30) div Max(1, RowH);
    C.Check('ui.rows.readable', (RowH >= 24) and (RowH <= 32), IntToStr(RowH));
    C.Check('ui.rows.visible', Visible >= 10, Format('%d rows at %d px', [Visible, RowH]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = 'SKU', FList.Cells[0, 0]);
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

    C.Check('ui.grid.filled', FList.Cells[3, 1] <> '', FList.Cells[3, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.Cell(5, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.Cell(1, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    { Scroll contract over all twenty rows: the bar appears exactly when the text
      needs it, and the first screenful always reaches the blocking items. }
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
        J := Pos('【阻断项】', FDetail.Text);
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
    C.Check('ui.detail.first.screen.blockers', PrefixOk,
      Format('%d lines to 【阻断项】 in %d px', [FitLines, FDetail.ClientHeight]));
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
    FList.Row := 1;  finally
    Total_ := C.PassCount + C.FailCount;
    Fails_ := C.FailCount;
    Result := C.Report;
    C.Free;
  end;
end;

procedure TListingForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'listings=%d high=%d banned=%d' +
        sLineBreak + 'missing_cert=%d low=%d issues=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.RowCount, FDesk.HighCount_, FDesk.BannedCount_,
         FDesk.MissingCertCount_, FDesk.LowCount_, FDesk.TotalIssues_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %s %s' + sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 1), FDesk.Cell(I, 3),
             FDesk.Cell(I, 4), FDesk.Cell(I, 5), FDesk.Cell(I, 6)]);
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
      FInput.Text := '电子';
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
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'SKU=%s' +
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
