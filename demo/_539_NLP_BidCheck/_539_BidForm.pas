{
  Demo 539 - bid eligibility review desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the watch-word band, the KPI strip (five cards), then the bidder table
  beside the evidence card.  Nothing below the .lfm's design geometry is hard
  coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with eight columns, one row per bidder.  The core
  owns every number; this unit moves pixels and forwards clicks.  The fifth KPI card
  is shown because this desk reports five metrics.

  Click path, printed in the subtitle:
    load the bidder list -> filter a lot, an id or a verdict -> read one checklist ->
    export the table as CSV.
}

unit _539_BidForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _539_BidCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TBidForm = class(TForm)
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
    FDesk: TBidDesk;
    FSelIdx: Integer;
    FLastCsv: string;
    FLoaded: Boolean;
    FLaying: Boolean;
    { Width each column needs for its own contents, and how many columns the core
      reports (the grid trusts the core, not a constant). }
    FNeedW: array[0..15] of Integer;
    Columns_: Integer;
    function TextW_(const S: string; ABitmap: TBitmap): Integer;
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
  BidForm: TBidForm;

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

function TBidForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TBidForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TBidDesk.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;
  FLaying := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { Six columns of 12 pt text need this much room; below it the desk refuses to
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

  FDetail.Text := '尚未核查。点「重新核查」后选左侧任一投标人，右侧给出八项资格状态、关键日期与处理建议。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新核查」按投标截止日核八项资格并给结论。');
end;

procedure TBidForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ How wide each column must be to show its own contents whole: the header plus the
  widest cell below it, measured with the grid's font, plus six pixels of breathing
  room.  Recomputed on every layout because the filter changes the visible text and
  the font can change with it. }
{ Text width as the grid painter sees it.  A detached bitmap given the same font can
  come out narrower than the control's own canvas (the two map point size to pixels
  differently), and that difference silently under-sizes a column until the cell is
  clipped on screen.  Both are measured and the wider one wins. }
function TBidForm.TextW_(const S: string; ABitmap: TBitmap): Integer;
begin
  Result := ABitmap.Canvas.TextWidth(S);
  if FList.HandleAllocated then
      Result := Max(Result, FList.Canvas.TextWidth(S));
end;

procedure TBidForm.MeasureNeed_;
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
        W := TextW_(FDesk.Column(I).Title, Bmp);
        for J := 0 to FDesk.RowCount - 1 do
          if J + 1 < FList.RowCount then
              W := Max(W, TextW_(FList.Cells[I, J + 1], Bmp));
        FNeedW[I] := Max(46, W + 10);
      end;
  finally
    Bmp.Free;
  end;
end;

procedure TBidForm.LayoutDesk;var
  HeadH, CmdH, InH, KpiTop, KpiH, CardTop, CardBottom, FootH, BtnTop: Integer;
  Avail, KpiW, KpiN, X, I, J, K, LeftW, RightW, SumW, Px, Used, RowH: Integer;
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

function TBidForm.KpiCard_(const I: Integer): TPanel;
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

function TBidForm.KpiVal_(const I: Integer): TLabel;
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

function TBidForm.KpiNote_(const I: Integer): TLabel;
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

procedure TBidForm.RefreshKpis;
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

procedure TBidForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 家 · 通过 %d · 风险 %d',
    [FDesk.BidderTotal_, FDesk.PassCount_, FDesk.FailCount_]);
end;
procedure TBidForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的投标人：清空输入后点「只看相关」恢复全部。';
end;

procedure TBidForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 家 · %s · %s · %s · 问题 %d 项', [Row + 1, FDesk.RowCount,
    FDesk.IdOfRow_(Row), FDesk.SegmentOfRow_(Row), FDesk.VerdictOfRow_(Row),
    FDesk.IssueCountOfRow_(Row)]));
end;
procedure TBidForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TBidForm.AdjustDetailScroll_;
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

procedure TBidForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'BIDDERS=%d' + sLineBreak + 'PASS=%d' + sLineBreak +
    'FIX=%d' + sLineBreak + 'FAIL=%d' + sLineBreak + 'BONDGAP=%d' + sLineBreak +
    'RELATED=%d' + sLineBreak + 'OPENING=%s' + sLineBreak,
    [FDesk.SourceName_, FDesk.BidderTotal_, FDesk.PassCount_, FDesk.FixCount_,
     FDesk.FailCount_, FDesk.BondGap_, FDesk.RelatedCount_, FDesk.OpeningText_]));
  SetStatus(Note_ + Format('%d 家投标人：通过 %d，需补正 %d，废标风险 %d，保证金缺口 %d，关联 %d',
    [FDesk.BidderTotal_, FDesk.PassCount_, FDesk.FixCount_, FDesk.FailCount_,
     FDesk.BondGap_, FDesk.RelatedCount_]));
end;
procedure TBidForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已恢复内置名单，筛选已清空。');
end;
procedure TBidForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('核查完成：%d 家，通过 %d，需补正 %d，废标风险 %d',
    [FDesk.BidderTotal_, FDesk.PassCount_, FDesk.FixCount_, FDesk.FailCount_]));
end;
procedure TBidForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择投标人名单（CSV：18 列，首行为表头）';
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
            SetStatus('已换上 ' + ExtractFileName(D.FileName) + '：' +
              IntToStr(FDesk.BidderTotal_) + ' 家 / 废标风险 ' +
              IntToStr(FDesk.FailCount_) + ' 家');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TBidForm.DoApplyClick(Sender: TObject);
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
  SetStatus(Format('筛选「%s」：命中 %d / %d 家', [Trim(FInput.Text), FDesk.RowCount,
    FDesk.BidderTotal_]));
end;

procedure TBidForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TBidForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('bidcheck.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TBidForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TBidForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TBidForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TBidForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TBidForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TBidForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Cols, RowH, Visible, FitLines, FitHeight, FitLinesMin, FitHeightMin,
    PassN, FixN, FailN, BarSum: Integer;
  Txt, Line1, Line2: string;
  L: TStringList;
  BarsOk, PrefixOk, CellOk, CsvOk, DeterminOk: Boolean;
  W0, H0: Integer;
  Bmp: TBitmap;
  WideCell, ExtraPath, ExtraDoc, Order_: string;
  F: TFileStream;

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
    C.Check('title', FDesk.Title = '投标资格性审查台', FDesk.Title);
    C.Check('headline', Pos('八项', FDesk.Headline) > 0, FDesk.Headline);
    C.Check('opening.day', FDesk.OpeningText_ = '2026-04-10', FDesk.OpeningText_);
    C.Check('items.eight', FDesk.ItemTotal_ = 8, IntToStr(FDesk.ItemTotal_));

    { The package: ten bidders, eight columns, five KPI cards, eight bars. }
    C.Check('bidders.ten', (FDesk.BidderTotal_ = 10) and (FDesk.RowCount = 10),
      Format('%d bidders, %d rows', [FDesk.BidderTotal_, FDesk.RowCount]));
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.five', FDesk.KpiCount = 5, IntToStr(FDesk.KpiCount));
    C.Check('bars.eight', FDesk.BarCount = 8, IntToStr(FDesk.BarCount));
    C.Check('kpi.bidders', FDesk.Kpi(0).Value = '10 家', FDesk.Kpi(0).Value);
    C.Check('kpi.pass', FDesk.Kpi(1).Value = '2 家', FDesk.Kpi(1).Value);
    C.Check('kpi.fix', FDesk.Kpi(2).Value = '2 家', FDesk.Kpi(2).Value);
    C.Check('kpi.fail', FDesk.Kpi(3).Value = '6 家', FDesk.Kpi(3).Value);
    C.Check('kpi.bond.related', FDesk.Kpi(4).Value = '3 / 1', FDesk.Kpi(4).Value);

    { Verdict arithmetic, recomputed from the rows rather than read back. }
    PassN := 0;
    FixN := 0;
    FailN := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if FDesk.VerdictOfRow_(I) = '通过' then
            Inc(PassN)
        else if FDesk.VerdictOfRow_(I) = '需补正' then
            Inc(FixN)
        else if FDesk.VerdictOfRow_(I) = '废标风险' then
            Inc(FailN)
        else
            FailN := -999;
        if (FDesk.HardOfRow_(I) > 0) <> (FDesk.VerdictOfRow_(I) = '废标风险') then
            FailN := -999;
      end;
    C.Check('verdict.mix', (PassN = 2) and (FixN = 2) and (FailN = 6),
      Format('pass %d, fix %d, fail %d', [PassN, FixN, FailN]));
    C.Check('verdict.from.hard', FailN = 6, 'hard fault implies 废标风险');
    C.Check('verdict.counters', (FDesk.PassCount_ = 2) and (FDesk.FixCount_ = 2) and
      (FDesk.FailCount_ = 6), Format('%d/%d/%d', [FDesk.PassCount_, FDesk.FixCount_,
      FDesk.FailCount_]));
    C.Check('bond.gap.three', FDesk.BondGap_ = 3, IntToStr(FDesk.BondGap_));
    C.Check('related.one', FDesk.RelatedCount_ = 1, IntToStr(FDesk.RelatedCount_));

    { The clean package and the two obviously broken ones, item by item, so a
      regression in one rule cannot hide behind a shifted aggregate. }
    Row := FDesk.RowOfId_('BS-001');
    C.Check('clean.row', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '通过') and
      (FDesk.IssueCountOfRow_(Row) = 0), FDesk.VerdictOfRow_(Row));
    for J := 0 to 7 do
        C.Check('clean.item' + IntToStr(J), FDesk.StateOfRow_(Row, J) = '通过',
          FDesk.StateOfRow_(Row, J));

    Row := FDesk.RowOfId_('BS-002');
    C.Check('expiry.row', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '废标风险') and
      (FDesk.HardOfRow_(Row) = 2) and (FDesk.FixOfRow_(Row) = 1),
      Format('hard %d fix %d', [FDesk.HardOfRow_(Row), FDesk.FixOfRow_(Row)]));
    C.Check('expiry.qual', FDesk.StateOfRow_(Row, 1) = '废标', FDesk.StateOfRow_(Row, 1));
    C.Check('expiry.safety', FDesk.StateOfRow_(Row, 2) = '废标', FDesk.StateOfRow_(Row, 2));
    C.Check('expiry.bond.fix', FDesk.StateOfRow_(Row, 5) = '补正',
      FDesk.StateOfRow_(Row, 5));
    C.Check('expiry.short', FDesk.IssueShortOfRow_(Row) = '资质到期',
      FDesk.IssueShortOfRow_(Row));
    C.Check('expiry.days', Pos('10 天前', FDesk.PrimaryOfRow_(Row)) > 0,
      FDesk.PrimaryOfRow_(Row));

    Row := FDesk.RowOfId_('BS-003');
    C.Check('grade.row', (Row >= 0) and (FDesk.IssueShortOfRow_(Row) = '等级不足') and
      (Pos('三级', FDesk.PrimaryOfRow_(Row)) > 0), FDesk.PrimaryOfRow_(Row));
    C.Check('grade.track.fix', FDesk.StateOfRow_(Row, 3) = '补正',
      FDesk.StateOfRow_(Row, 3));

    Row := FDesk.RowOfId_('BS-004');
    C.Check('pm.missing', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '需补正') and
      (FDesk.IssueShortOfRow_(Row) = '缺项目经理证'), FDesk.IssueShortOfRow_(Row));
    C.Check('pm.na.fix', FDesk.FixOfRow_(Row) = 1, IntToStr(FDesk.FixOfRow_(Row)));

    Row := FDesk.RowOfId_('BS-005');
    C.Check('unsigned.row', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '废标风险') and
      (FDesk.IssueShortOfRow_(Row) = '未签章'), FDesk.IssueShortOfRow_(Row));
    C.Check('unsigned.not.required', (FDesk.StateOfRow_(Row, 2) = '不适用') and
      (FDesk.StateOfRow_(Row, 4) = '不适用'), 'safety and pm not required');

    Row := FDesk.RowOfId_('BS-006');
    C.Check('bond.short', (Row >= 0) and (FDesk.IssueShortOfRow_(Row) = '保证金不足'),
      FDesk.IssueShortOfRow_(Row));
    C.Check('bond.gap.row', FDesk.BondGapOfRow_(Row), '18 of 20');

    Row := FDesk.RowOfId_('BS-007');
    C.Check('credit.row', (Row >= 0) and (FDesk.IssueShortOfRow_(Row) = '信用异常') and
      (Pos('信用', FDesk.PrimaryOfRow_(Row)) > 0), FDesk.PrimaryOfRow_(Row));

    Row := FDesk.RowOfId_('BS-008');
    C.Check('related.row', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '废标风险') and
      FDesk.RelatedOfRow_(Row) and (FDesk.IssueShortOfRow_(Row) = '关联投标'),
      FDesk.IssueShortOfRow_(Row));
    C.Check('related.note', Pos('BS-001', FDesk.PrimaryOfRow_(Row)) > 0,
      FDesk.PrimaryOfRow_(Row));
    C.Check('related.bond.fix', FDesk.BondGapOfRow_(Row) and
      (FDesk.StateOfRow_(Row, 5) = '补正'), FDesk.StateOfRow_(Row, 5));

    Row := FDesk.RowOfId_('BS-009');
    C.Check('licence.row', (Row >= 0) and (FDesk.IssueShortOfRow_(Row) = '执照无效'),
      FDesk.IssueShortOfRow_(Row));
    C.Check('licence.first', FDesk.StateOfRow_(Row, 0) = '废标', FDesk.StateOfRow_(Row, 0));

    Row := FDesk.RowOfId_('BS-010');
    C.Check('second.clean', (Row >= 0) and (FDesk.VerdictOfRow_(Row) = '通过') and
      (FDesk.IssueCountOfRow_(Row) = 0), FDesk.VerdictOfRow_(Row));

    { The whole table, in file order, so a reordering of the source shows up. }
    Order_ := '';
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if I > 0 then
            Order_ := Order_ + ' ';
        Order_ := Order_ + FDesk.IdOfRow_(I);
      end;
    C.Check('row.order', Order_ = 'BS-001 BS-002 BS-003 BS-004 BS-005 BS-006 BS-007 ' +
      'BS-008 BS-009 BS-010', Order_);

    { The card a reviewer reads: every one of the eight checks listed with its own
      state, the dates, and advice that follows from the verdict. }
    Txt := FDesk.Detail(FDesk.RowOfId_('BS-002'));
    C.Check('detail.sections', (Pos('【投标人】', Txt) > 0) and
      (Pos('【结论】', Txt) > 0) and (Pos('【备注】', Txt) > 0) and
      (Pos('【资格清单】', Txt) > 0) and (Pos('【关键日期】', Txt) > 0) and
      (Pos('【业绩与保证金】', Txt) > 0) and (Pos('【关联投标】', Txt) > 0) and
      (Pos('【处理建议】', Txt) > 0) and (Pos('【复核口径】', Txt) > 0), 'nine sections');
    C.Check('detail.checklist', Pos('安全生产许可证：废标', Txt) > 0, 'item quoted');
    C.Check('detail.deadline', Pos('投标截止：2026-04-10', Txt) > 0, 'deadline printed');
    C.Check('detail.advice', Pos('按废标风险登记', Txt) > 0, 'advice matches verdict');

    FLastCsv := OutOf_('bidcheck.csv');
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt), Txt);
    C.Check('csv.file', FileExists(FLastCsv), ExtractFileName(FLastCsv));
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
      C.Check('csv.header.8', (Cols = 8) and (Pos('投标人', Line1) > 0), IntToStr(Cols));
      C.Check('csv.rows.eleven', L.Count = 11, IntToStr(L.Count));
      C.Check('csv.fields.8.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', (L.Count > 1) and
        (Pos('BS-001', L[1]) > 0), L[1]);
      Line1 := L.Text;
    finally
      L.Free;
    end;
    FDesk.Run_;
    FDesk.ExportCsv(FLastCsv, Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Line2 := L.Text;
    finally
      L.Free;
    end;
    DeterminOk := Line1 = Line2;
    C.Check('deterministic', DeterminOk, 'two runs agree');

    { Filtering: one token each, then a nonsense token, then reset. }
    FDesk.ProcessInput('市政');
    C.Check('filter.municipal', (FDesk.RowCount = 5) and (FDesk.PassCount_ = 1),
      Format('%d rows, pass %d', [FDesk.RowCount, FDesk.PassCount_]));
    C.Check('filter.watch.count', FDesk.WatchCount_ = 1, IntToStr(FDesk.WatchCount_));
    FDesk.ProcessInput('装修');
    C.Check('filter.decorate', FDesk.RowCount = 2, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('废标');
    C.Check('filter.verdict', (FDesk.RowCount = 6) and (FDesk.FailCount_ = 6),
      Format('%d rows', [FDesk.RowCount]));
    FDesk.ProcessInput('保证金');
    C.Check('filter.bond', FDesk.RowCount = 2, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('BS-008');
    C.Check('filter.id', (FDesk.RowCount = 1) and (FDesk.IdOfRow_(0) = 'BS-008'),
      IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('完全无关的词');
    C.Check('filter.empty.result', FDesk.RowCount = 0, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', (FDesk.RowCount = 10) and (FDesk.WatchCount_ = 0),
      Format('%d rows', [FDesk.RowCount]));

    { Swapping the list must re-run every rule: two bidders, one clean, one with an
      expired safety licence only.  The file carries a suffix LoadDefault never
      scans and is removed again here. }
    ExtraPath := OutOf_('extra_bids.csv');
    ExtraDoc := '投标人,标段,执照有效,资质等级,资质到期,安全许可要求,安全许可到期,' +
      '业绩项数,业绩金额,项目经理要求,项目经理证,项目经理证到期,保证金金额,' +
      '应缴保证金,信用良好,已签章,关联投标,备注' + sLineBreak +
      '测试甲公司,市政道路,1,市政二级,2027-12-31,1,2027-06-30,3,900,1,1,2027-12-31,' +
      '50,50,1,1,0,干净样本' + sLineBreak +
      '测试乙公司,市政道路,1,市政二级,2027-12-31,1,2026-01-31,3,900,1,1,2027-12-31,' +
      '50,50,1,1,0,安全许可已过期' + sLineBreak;
    if FileExists(ExtraPath) then
        DeleteFile(ExtraPath);
    F := TFileStream.Create(ExtraPath, fmCreate);
    try
      F.WriteBuffer(ExtraDoc[1], Length(ExtraDoc));
    finally
      F.Free;
    end;
    FDesk.LoadFile(ExtraPath);
    C.Check('swap.reloads', FDesk.Ready_ and (FDesk.BidderTotal_ = 2) and
      (FDesk.RowCount = 2), Format('%d bidders', [FDesk.BidderTotal_]));
    C.Check('swap.verdicts', (FDesk.PassCount_ = 1) and (FDesk.FailCount_ = 1),
      Format('pass %d fail %d', [FDesk.PassCount_, FDesk.FailCount_]));
    Row := FDesk.RowOfId_('BS-002');
    C.Check('swap.item2', (Row >= 0) and (FDesk.StateOfRow_(Row, 2) = '废标'),
      FDesk.StateOfRow_(Row, 2));
    DeleteFile(ExtraPath);
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reset.after.swap', (FDesk.BidderTotal_ = 10) and (FDesk.FailCount_ = 6),
      Format('%d bidders, fail %d', [FDesk.BidderTotal_, FDesk.FailCount_]));

    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    C.Check('ui.grid.cols', FList.ColCount = FDesk.ColumnCount, IntToStr(FList.ColCount));
    RowH := FList.DefaultRowHeight;
    Visible := (FList.ClientHeight - 30) div Max(1, RowH);
    C.Check('ui.rows.readable', (RowH >= 24) and (RowH <= 32), IntToStr(RowH));
    C.Check('ui.rows.visible', Visible >= 10, Format('%d rows at %d px', [Visible, RowH]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = '投标人', FList.Cells[0, 0]);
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

    { Bars: one per check, value = bidders failing or needing correction on it. }
    BarSum := 0;
    BarsOk := FDesk.BarCount = 8;
    for I := 0 to FDesk.BarCount - 1 do
      begin
        Inc(BarSum, FDesk.Bar(I).Value);
        if FDesk.Bar(I).MaxValue <> 10 then
            BarsOk := False;
        if FDesk.Bar(I).Label_ <> FDesk.ItemNameOf_(I) then
            BarsOk := False;
      end;
    C.Check('bars.sum', BarSum = 12, IntToStr(BarSum));
    C.Check('bars.shape', BarsOk, 'eight bars over ten bidders');
    C.Check('bars.mix', (FDesk.Bar(0).Value = 1) and (FDesk.Bar(1).Value = 2) and
      (FDesk.Bar(2).Value = 1) and (FDesk.Bar(3).Value = 2) and
      (FDesk.Bar(4).Value = 1) and (FDesk.Bar(5).Value = 3) and
      (FDesk.Bar(6).Value = 1) and (FDesk.Bar(7).Value = 1),
      Format('%d/%d/%d/%d/%d/%d/%d/%d', [FDesk.Bar(0).Value, FDesk.Bar(1).Value,
      FDesk.Bar(2).Value, FDesk.Bar(3).Value, FDesk.Bar(4).Value, FDesk.Bar(5).Value,
      FDesk.Bar(6).Value, FDesk.Bar(7).Value]));

    C.Check('ui.grid.filled', FList.Cells[7, 1] <> '', FList.Cells[7, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.IdOfRow_(5), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.VerdictOfRow_(1), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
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
        J := Pos('【业绩与保证金】', FDetail.Text);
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
    C.Check('ui.detail.first.screen.checklist', PrefixOk,
      Format('%d lines to 【业绩与保证金】 in %d px', [FitLines, FDetail.ClientHeight]));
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
            FitLines := TextW_(FList.Cells[J, I + 1], Bmp);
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
            FitLines := TextW_(FList.Cells[J, I + 1], Bmp);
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

procedure TBidForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'bidders=%d pass=%d fix=%d fail=%d' +
        sLineBreak + 'bondgap=%d related=%d opening=%s' + sLineBreak,
        [FDesk.SourceName_, FDesk.BidderTotal_, FDesk.PassCount_, FDesk.FixCount_,
         FDesk.FailCount_, FDesk.BondGap_, FDesk.RelatedCount_, FDesk.OpeningText_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s | %s | %s | hard=%d fix=%d | %s' + sLineBreak,
            [I + 1, FDesk.IdOfRow_(I), FDesk.NameOfRow_(I), FDesk.SegmentOfRow_(I),
             FDesk.VerdictOfRow_(I), FDesk.HardOfRow_(I), FDesk.FixOfRow_(I),
             FDesk.PrimaryOfRow_(I)]);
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
      FInput.Text := '市政';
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
        sLineBreak + 'SEGMENT=%s' + sLineBreak + 'VERDICT=%s' + sLineBreak +
        'ISSUE=%s' + sLineBreak + 'STATUS=%s' + sLineBreak + 'CSV=%s' +
        sLineBreak + 'ROWS=%d' + sLineBreak + 'FAIL=%d' + sLineBreak +
        'PASS=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.IdOfRow_(FSelIdx), FDesk.SegmentOfRow_(FSelIdx),
         FDesk.VerdictOfRow_(FSelIdx), FDesk.IssueShortOfRow_(FSelIdx),
         FStatus.SimpleText, ExtractFileName(FLastCsv), FDesk.RowCount,
         FDesk.FailCount_, FDesk.PassCount_, FHeaderStat.Caption]));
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
