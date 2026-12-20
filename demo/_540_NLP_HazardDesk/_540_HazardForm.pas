{
  Demo 540 - safety hazard reporting and grading desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the filter band, the KPI strip (five cards), then the hazard table beside
  the evidence card.  Nothing below the .lfm's design geometry is hard coded, so
  the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with eight columns, one row per hazard report.
  The core owns every number; this unit moves pixels and forwards clicks.  The
  fifth KPI card is shown because this desk reports five metrics.

  Click path, printed in the subtitle:
    load the ledger -> filter a site, a type or a status word -> read one hazard
    card -> export the table as CSV.
}

unit _540_HazardForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _540_HazardCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  THazardForm = class(TForm)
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
    FDesk: THazardDesk;
    FSelIdx: Integer;
    FLastCsv: string;
    FLoaded: Boolean;
    FLaying: Boolean;
    { Width each column needs for its own contents, and how many columns the core
      reports (the grid trusts the core, not a constant). }
    FNeedW: array[0..15] of Integer;
    Columns_: Integer;
    function TextW_(const S: string; ABitmap: TBitmap): Integer;
    function EstimateTextW_(const S: string; const EmH: Integer): Integer;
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
    { Diagnostics: the widths the solver produced and the widths it derived from
      the content, so a clipped column can be diagnosed from resize.txt alone. }
    function ColWidthsText_: string;
    function NeedWidthsText_: string;
  public
    procedure SetupDemo;
    function RunChecks(out Total_, Fails_: Integer): string;
  end;

var
  BidForm: THazardForm;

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

function THazardForm.ColWidthsText_: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FList.ColCount - 1 do
    begin
      if I > 0 then Result := Result + '/';
      Result := Result + IntToStr(FList.ColWidths[I]);
    end;
end;

function THazardForm.NeedWidthsText_: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Columns_ - 1 do
    begin
      if I > 0 then Result := Result + '/';
      Result := Result + IntToStr(FNeedW[I]);
    end;
end;
function THazardForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure THazardForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := THazardDesk.Create;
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

  FDetail.Text := '尚未核查。点「重新分级」后选左侧任一隐患，右侧给出判定依据、责任期限与整改建议。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新分级」按上报日核类型、等级、责任与期限。');
end;

procedure THazardForm.DoFormResize(Sender: TObject);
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
{ LCL measures CJK text on a TBitmap canvas far too narrow (roughly one unit per
  UTF-8 byte, so a Chinese cell reads about a third of its real width), and no
  control on this form exposes a usable measuring canvas.  Sizing columns with the
  canvas alone therefore made them too small and clipped the cells silently, and
  the old "cell fits" check could not notice because it used the same broken
  ruler.  The estimate below is the fallback ruler: one em per full-width
  character, 0.55 em per ASCII character.  Layout and check both take the larger
  of ruler and estimate, so the check now fails when a cell really would be cut. }
function THazardForm.EstimateTextW_(const S: string; const EmH: Integer): Integer;
var
  I: Integer;
  B: Byte;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      B := Ord(S[I]);
      if (B and $C0) = $80 then
        begin
          { Continuation byte of a UTF-8 sequence: the lead byte already
            counted one full-width em for the whole character. }
          Inc(I);
          Continue;
        end;
      if B < 128 then
          Inc(Result, (EmH * 55) div 100)
      else
          Inc(Result, EmH);
      Inc(I);
    end;
end;

function THazardForm.TextW_(const S: string; ABitmap: TBitmap): Integer;
begin
  Result := EstimateTextW_(S, Abs(FList.Font.Height));
  Result := Max(Result, ABitmap.Canvas.TextWidth(S));
  if FList.HandleAllocated then
      Result := Max(Result, FList.Canvas.TextWidth(S));
end;

procedure THazardForm.MeasureNeed_;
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

procedure THazardForm.LayoutDesk;var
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

function THazardForm.KpiCard_(const I: Integer): TPanel;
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

function THazardForm.KpiVal_(const I: Integer): TLabel;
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

function THazardForm.KpiNote_(const I: Integer): TLabel;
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

procedure THazardForm.RefreshKpis;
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

procedure THazardForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 条 · 重大 %d · 已闭环 %d',
    [FDesk.TotalCount_, FDesk.MajorCount_, FDesk.ClosedCount_]);
end;
procedure THazardForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的隐患：清空输入后点「只看相关」恢复全部。';
end;

procedure THazardForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 条 · %s · %s · %s · 同位置 %d 条', [Row + 1, FDesk.RowCount,
    FDesk.IdOfRow_(Row), FDesk.TypeOfRow_(Row), FDesk.StatusOfRow_(Row),
    FDesk.RepeatOfRow_(Row)]));
end;
procedure THazardForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure THazardForm.AdjustDetailScroll_;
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

procedure THazardForm.PrepareAndRun(const Note_: string);
begin
  { Prefer the ledger shipped next to the exe: every self-test then also proves
    that the data file on disk parses, and a hand-edited copy of the pair still
    runs unchanged. }
  if FileExists(FDesk.DataFile_) then
      FDesk.LoadFile(FDesk.DataFile_)
  else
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
    'SOURCE=%s' + sLineBreak + 'HAZARDS=%d' + sLineBreak + 'MAJOR=%d' + sLineBreak +
    'OVERDUE=%d' + sLineBreak + 'CLOSED=%d' + sLineBreak + 'GROUPS=%d' + sLineBreak +
    'REPEATOPEN=%d' + sLineBreak + 'OPENING=%s' + sLineBreak,
    [FDesk.SourceName_, FDesk.TotalCount_, FDesk.MajorCount_, FDesk.OverdueCount_,
     FDesk.ClosedCount_, FDesk.GroupCount_, FDesk.RepeatOpenCount_, FDesk.OpeningText_]));
  SetStatus(Note_ + Format('%d 条隐患：重大 %d，逾期 %d，已闭环 %d，重复组 %d，重复未闭环 %d',
    [FDesk.TotalCount_, FDesk.MajorCount_, FDesk.OverdueCount_, FDesk.ClosedCount_,
     FDesk.GroupCount_, FDesk.RepeatOpenCount_]));
end;
procedure THazardForm.DoReloadClick(Sender: TObject);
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
procedure THazardForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('分级完成：%d 条，重大 %d，逾期 %d，已闭环 %d',
    [FDesk.TotalCount_, FDesk.MajorCount_, FDesk.OverdueCount_, FDesk.ClosedCount_]));
end;
procedure THazardForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择隐患台账（CSV：9 列，首行为表头）';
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
              IntToStr(FDesk.TotalCount_) + ' 条 / 已闭环 ' +
              IntToStr(FDesk.ClosedCount_) + ' 条');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure THazardForm.DoApplyClick(Sender: TObject);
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
    FDesk.TotalCount_]));
end;

procedure THazardForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure THazardForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('hazardcheck.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure THazardForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure THazardForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure THazardForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure THazardForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure THazardForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function THazardForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Cols, RowH, Visible, FitLines, FitHeight, FitLinesMin, FitHeightMin,
    OverN, MidN, ClosedN, BarSum: Integer;
  Txt, Line1, Line2: string;
  L: TStringList;
  BarsOk, PrefixOk, CellOk, CsvOk, DeterminOk: Boolean;
  W0, H0: Integer;
  Bmp: TBitmap;
  WideCell, ExtraPath, ExtraDoc, Order_: string;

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
    C.Check('title', FDesk.Title = '安全隐患上报分级台', FDesk.Title);
    C.Check('headline', Pos('整改期限', FDesk.Headline) > 0, FDesk.Headline);
    C.Check('audit.day', FDesk.OpeningText_ = '2026-04-15', FDesk.OpeningText_);
    C.Check('items.eight', FDesk.ItemTotal_ = 8, IntToStr(FDesk.ItemTotal_));

    { The package: 24 hazards, 8 columns, 5 KPI cards, 8 type bars. }
    C.Check('hazards.24', (FDesk.TotalCount_ = 24) and (FDesk.RowCount = 24),
      Format('%d hazards, %d rows', [FDesk.TotalCount_, FDesk.RowCount]));
    C.Check('columns.eight', FDesk.ColumnCount = 8, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.five', FDesk.KpiCount = 5, IntToStr(FDesk.KpiCount));
    C.Check('bars.eight', FDesk.BarCount = 8, IntToStr(FDesk.BarCount));
    C.Check('kpi.total', FDesk.Kpi(0).Value = '24 条', FDesk.Kpi(0).Value);
    C.Check('kpi.major', FDesk.Kpi(1).Value = '11 条', FDesk.Kpi(1).Value);
    C.Check('kpi.overdue', FDesk.Kpi(2).Value = '10 条', FDesk.Kpi(2).Value);
    C.Check('kpi.groups', FDesk.Kpi(3).Value = '10 组', FDesk.Kpi(3).Value);
    C.Check('kpi.rate', FDesk.Kpi(4).Value = '17%', FDesk.Kpi(4).Value);

    { Status arithmetic recomputed from the rows, not read back from the core. }
    OverN := 0;
    MidN := 0;
    ClosedN := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if FDesk.StatusOfRow_(I) = '逾期' then
            Inc(OverN)
        else if FDesk.StatusOfRow_(I) = '整改中' then
            Inc(MidN)
        else if FDesk.StatusOfRow_(I) = '已闭环' then
            Inc(ClosedN)
        else
            ClosedN := -999;
        { An overdue row must have a positive overdue age and vice versa. }
        if (FDesk.OverdueDaysOfRow_(I) > 0) <> (FDesk.StatusOfRow_(I) = '逾期') then
            ClosedN := -999;
      end;
    C.Check('status.mix', (OverN = 10) and (MidN = 10) and (ClosedN = 4),
      Format('overdue %d, active %d, closed %d', [OverN, MidN, ClosedN]));
    C.Check('counters', (FDesk.MajorCount_ = 11) and (FDesk.OverdueCount_ = 10) and
      (FDesk.ClosedCount_ = 4), Format('%d/%d/%d', [FDesk.MajorCount_,
      FDesk.OverdueCount_, FDesk.ClosedCount_]));
    C.Check('closed.rate', FDesk.ClosedRate_ = 17, IntToStr(FDesk.ClosedRate_));
    C.Check('groups.ten', FDesk.GroupCount_ = 10, IntToStr(FDesk.GroupCount_));
    C.Check('repeatopen.sixteen', FDesk.RepeatOpenCount_ = 16,
      IntToStr(FDesk.RepeatOpenCount_));

    { The keyword classifier is a suggestion the EHS team overrules; the count of
      rows where the two disagree is a fact about the data, so it is asserted
      instead of being silently averaged away. }
    C.Check('classify.drift', FDesk.ClassifyDrift_ = 12, IntToStr(FDesk.ClassifyDrift_));

    { One row per rule family, so a regression in a single classifier branch
      cannot hide behind the aggregate. }
    Row := FDesk.RowOfId_('YH-4001');
    C.Check('row.electrical', (Row >= 0) and (FDesk.TypeOfRow_(Row) = '电气') and
      (FDesk.LevelOfRow_(Row) = '重大') and (FDesk.OwnerOfRow_(Row) = '设备部'),
      Format('row=%d', [Row]));
    C.Check('row.electrical.overdue', (Row >= 0) and
      (FDesk.OverdueDaysOfRow_(Row) = 12) and (FDesk.RepeatOfRow_(Row) = 2),
      IntToStr(FDesk.OverdueDaysOfRow_(Row)));
    Row := FDesk.RowOfId_('YH-4005');
    C.Check('row.chemical', (Row >= 0) and (FDesk.TypeOfRow_(Row) = '化学品') and
      (FDesk.OwnerOfRow_(Row) = 'EHS'), FDesk.OwnerOfRow_(Row));
    Row := FDesk.RowOfId_('YH-4007');
    C.Check('row.machine', (Row >= 0) and (FDesk.TypeOfRow_(Row) = '机械') and
      (FDesk.DeadlineOfRow_(Row) = '1天/04-06'), FDesk.DeadlineOfRow_(Row));
    Row := FDesk.RowOfId_('YH-4011');
    C.Check('row.confined', (Row >= 0) and (FDesk.TypeOfRow_(Row) = '有限空间'),
      FDesk.TypeOfRow_(Row));
    Row := FDesk.RowOfId_('YH-4013');
    C.Check('row.ppe.closed', (Row >= 0) and (FDesk.TypeOfRow_(Row) = 'PPE') and
      (FDesk.StatusOfRow_(Row) = '已闭环'), FDesk.StatusOfRow_(Row));
    Row := FDesk.RowOfId_('YH-4024');
    C.Check('row.canteen', (Row >= 0) and (FDesk.LocationOfRow_(Row) = '食堂') and
      (FDesk.DeadlineOfRow_(Row) = '3天/04-16'), FDesk.DeadlineOfRow_(Row));

    { Merging: same location + same type only.  YH-4017/4018 share 成品库 but not
      the type, so they must stay apart; YH-4003/4004 share both and must merge. }
    Row := FDesk.RowOfId_('YH-4003');
    C.Check('merge.same.site', (Row >= 0) and (FDesk.RepeatOfRow_(Row) = 2) and
      (Pos('YH-4004', FDesk.RepeatTextOfRow_(Row)) > 0), FDesk.RepeatTextOfRow_(Row));
    Row := FDesk.RowOfId_('YH-4017');
    C.Check('merge.type.split', (Row >= 0) and (FDesk.RepeatOfRow_(Row) = 1),
      IntToStr(FDesk.RepeatOfRow_(Row)));

    Order_ := '';
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if I > 0 then
            Order_ := Order_ + ' ';
        Order_ := Order_ + FDesk.IdOfRow_(I);
      end;
    C.Check('row.order', (Pos('YH-4001', Order_) = 1) and
      (Pos('YH-4024', Order_) > 0) and (FDesk.IdOfRow_(23) = 'YH-4024'), Order_);

    { The card a reviewer reads: section by section, with the deadline arithmetic
      and the advice that follows from the type. }
    Txt := FDesk.Detail(FDesk.RowOfId_('YH-4009'));
    C.Check('detail.sections', (Pos('【隐患】', Txt) > 0) and
      (Pos('【判定依据】', Txt) > 0) and (Pos('【责任与时限】', Txt) > 0) and
      (Pos('【重复上报】', Txt) > 0) and (Pos('【整改建议】', Txt) > 0) and
      (Pos('【升级建议】', Txt) > 0) and (Pos('【备注】', Txt) > 0), 'seven sections');
    C.Check('detail.keywords', Pos('无护栏、未系安全带', Txt) > 0, 'keywords listed');
    C.Check('detail.deadline', Pos('截止 04-07', Txt) > 0, 'due date printed');
    C.Check('detail.overdue.days', Pos('已逾期 8 天', Txt) > 0, 'age printed');
    C.Check('detail.advice.type', Pos('临边护栏', Txt) > 0, 'advice follows type');
    Txt := FDesk.Detail(FDesk.RowOfId_('YH-4020'));
    C.Check('detail.review.line', Pos('分级复核：', Txt) > 0, 'drift is surfaced');
    C.Check('detail.review.values', Pos('较大 / 其他', Txt) > 0, 'keyword verdict quoted');

    FLastCsv := OutOf_('hazardcheck.csv');
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt), Txt);
    C.Check('csv.file', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv, TEncoding.UTF8);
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
      C.Check('csv.header.8', (Cols = 8) and (Pos('编号', Line1) > 0), IntToStr(Cols));
      C.Check('csv.rows.25', L.Count = 25, IntToStr(L.Count));
      C.Check('csv.fields.8.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', (L.Count > 1) and (Pos('YH-4001', L[1]) > 0), L[1]);
      Line1 := L.Text;
    finally
      L.Free;
    end;
    FDesk.Run_;
    FDesk.ExportCsv(FLastCsv, Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv, TEncoding.UTF8);
      Line2 := L.Text;
    finally
      L.Free;
    end;
    DeterminOk := Line1 = Line2;
    C.Check('deterministic', DeterminOk, 'two runs agree');

    { Filtering: a type, a status word, a level word, a site, two tokens (AND),
      an id, a nonsense token, then reset. }
    FDesk.ProcessInput('电气');
    C.Check('filter.type', (FDesk.RowCount = 4) and (FDesk.MajorCount_ = 2),
      Format('%d rows, major %d', [FDesk.RowCount, FDesk.MajorCount_]));
    FDesk.ProcessInput('逾期');
    C.Check('filter.overdue', (FDesk.RowCount = 10) and (FDesk.OverdueCount_ = 10),
      Format('%d rows', [FDesk.RowCount]));
    FDesk.ProcessInput('重大');
    C.Check('filter.major', (FDesk.RowCount = 11) and (FDesk.MajorCount_ = 11),
      IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('食堂');
    C.Check('filter.site', FDesk.RowCount = 2, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('EHS');
    C.Check('filter.owner', FDesk.RowCount = 5, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('电气 重大');
    C.Check('filter.and', FDesk.RowCount = 2, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('YH-4020');
    C.Check('filter.id', (FDesk.RowCount = 1) and (FDesk.IdOfRow_(0) = 'YH-4020'),
      IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('完全无关的词');
    C.Check('filter.empty.result', FDesk.RowCount = 0, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', (FDesk.RowCount = 24) and (FDesk.OverdueCount_ = 10),
      Format('%d rows', [FDesk.RowCount]));

    { Swapping the ledger must re-run every rule.  Three rows: one overdue major
      electrical, one closed fire item, one open minor fire item.  The file is
      removed again below, so the demo always falls back to the built-in set. }
    ExtraPath := OutOf_('extra_hazards.csv');
    ExtraDoc := '编号,位置,隐患描述,类型,等级,责任部门,上报日,已闭环,备注' + sLineBreak +
      'H-9001,1号厂房,配电柜门锁损坏,电气,重大,设备部,2026-04-10,0,测试逾期' + sLineBreak +
      'H-9002,仓库A,灭火器过期未更换,消防,较大,安保部,2026-04-12,1,已换新' + sLineBreak +
      'H-9003,食堂,疏散指示灯不亮,消防,一般,安保部,2026-04-14,0,' + sLineBreak;
    if FileExists(ExtraPath) then
        DeleteFile(ExtraPath);
    L := TStringList.Create;
    try
      L.Text := ExtraDoc;
      L.SaveToFile(ExtraPath, TEncoding.UTF8);
    finally
      L.Free;
    end;
    FDesk.LoadFile(ExtraPath);
    C.Check('swap.reloads', FDesk.Ready_ and (FDesk.TotalCount_ = 3) and
      (FDesk.RowCount = 3), Format('%d hazards', [FDesk.TotalCount_]));
    C.Check('swap.counters', (FDesk.MajorCount_ = 1) and (FDesk.OverdueCount_ = 1) and
      (FDesk.ClosedCount_ = 1), Format('%d/%d/%d', [FDesk.MajorCount_,
      FDesk.OverdueCount_, FDesk.ClosedCount_]));
    C.Check('swap.rate', FDesk.ClosedRate_ = 33, IntToStr(FDesk.ClosedRate_));
    Row := FDesk.RowOfId_('H-9001');
    C.Check('swap.overdue.age', (Row >= 0) and (FDesk.OverdueDaysOfRow_(Row) = 4),
      IntToStr(FDesk.OverdueDaysOfRow_(Row)));
    C.Check('swap.no.group', (FDesk.GroupCount_ = 0) and
      (FDesk.RepeatOpenCount_ = 0), Format('groups %d', [FDesk.GroupCount_]));
    DeleteFile(ExtraPath);
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reset.after.swap', (FDesk.TotalCount_ = 24) and (FDesk.OverdueCount_ = 10),
      Format('%d hazards, overdue %d', [FDesk.TotalCount_, FDesk.OverdueCount_]));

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
    C.Check('ui.grid.header', FList.Cells[0, 0] = '编号', FList.Cells[0, 0]);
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

    { Bars: one per hazard type, value = rows of that type in the current view,
      all scaled against the largest type so the eight stay comparable. }
    BarSum := 0;
    BarsOk := FDesk.BarCount = 8;
    for I := 0 to FDesk.BarCount - 1 do
      begin
        Inc(BarSum, FDesk.Bar(I).Value);
        if FDesk.Bar(I).MaxValue <> 5 then
            BarsOk := False;
        if FDesk.Bar(I).Label_ <> FDesk.ItemNameOf_(I) then
            BarsOk := False;
      end;
    C.Check('bars.sum', BarSum = 24, IntToStr(BarSum));
    C.Check('bars.shape', BarsOk, 'eight bars scaled to the largest type');
    C.Check('bars.mix', (FDesk.Bar(0).Value = 4) and (FDesk.Bar(1).Value = 5) and
      (FDesk.Bar(2).Value = 3) and (FDesk.Bar(3).Value = 4) and
      (FDesk.Bar(4).Value = 4) and (FDesk.Bar(5).Value = 2) and
      (FDesk.Bar(6).Value = 2) and (FDesk.Bar(7).Value = 0),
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
      (Pos(FDesk.StatusOfRow_(1), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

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
        J := Pos('【整改建议】', FDetail.Text);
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
    C.Check('ui.detail.first.screen.advice', PrefixOk,
      Format('%d lines to 【整改建议】 in %d px', [FitLines, FDetail.ClientHeight]));
    ShowDetail(0);
    C.Check('ui.detail.at.top', (FDetail.SelStart = 0) and (FDetail.SelLength = 0),
      IntToStr(FDetail.SelStart));

    { Every cell readable in full, measured with the grid's own font, at design
      size and at the 980 px minimum. }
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


procedure THazardForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'hazards=%d major=%d overdue=%d closed=%d' +
        sLineBreak + 'groups=%d repeat=%d audit=%s' + sLineBreak,
        [FDesk.SourceName_, FDesk.TotalCount_, FDesk.MajorCount_, FDesk.OverdueCount_,
         FDesk.ClosedCount_, FDesk.GroupCount_, FDesk.RepeatOpenCount_, FDesk.OpeningText_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s | %s | %s | over=%d review=%s | %s' + sLineBreak,
            [I + 1, FDesk.IdOfRow_(I), FDesk.LocationOfRow_(I), FDesk.TypeOfRow_(I),
             FDesk.StatusOfRow_(I), FDesk.OverdueDaysOfRow_(I), IfThenStr(FDesk.NeedsReviewOfRow_(I), 'yes', 'no'),
             FDesk.RiskOfRow_(I)]);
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
      FInput.Text := '电气';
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
        sLineBreak + 'TYPE=%s' + sLineBreak + 'STATE=%s' + sLineBreak +
        'LEVEL=%s' + sLineBreak + 'LINE=%s' + sLineBreak + 'CSV=%s' +
        sLineBreak + 'ROWS=%d' + sLineBreak + 'CLOSED=%d' + sLineBreak +
        'MAJOR=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.IdOfRow_(FSelIdx), FDesk.TypeOfRow_(FSelIdx),
         FDesk.StatusOfRow_(FSelIdx), FDesk.LevelOfRow_(FSelIdx),
         FStatus.SimpleText, ExtractFileName(FLastCsv), FDesk.RowCount,
         FDesk.ClosedCount_, FDesk.MajorCount_, FHeaderStat.Caption]));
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
        sLineBreak + 'detail.fits=%s' + sLineBreak + 'cols=%s' + sLineBreak +
        'need=%s' + sLineBreak,
        [ClientWidth, ClientHeight, FListCard.Width, FListCard.Height, FList.Width,
         FList.Height, FList.RowCount, FList.DefaultRowHeight, FDetailCard.Width,
         FDetailCard.Height, FListCard.Width, FDetailCard.Width, ClientWidth,
         FSub.Width, FSub.Canvas.TextWidth(FSub.Caption),
         IfThenStr(TextFits_(FSub), 'yes', 'NO'), FCommandHint.Width,
         FCommandHint.Canvas.TextWidth(FCommandHint.Caption),
         IfThenStr(TextFits_(FCommandHint), 'yes', 'NO'),
         IfThenStr(not MemoNeedsScroll_(FDetail), 'yes', 'NO'), ColWidthsText_,
         NeedWidthsText_]));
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
