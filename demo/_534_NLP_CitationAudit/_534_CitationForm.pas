{
  Demo 534 - reference citation audit desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the watch-word band, the KPI strip (four cards), then the finding table
  beside the evidence card.  Nothing below the .lfm's design geometry is hard
  coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with six columns, one row per finding.  The core
  owns every number; this unit moves pixels and forwards clicks.  The fifth KPI card
  stays hidden because this desk reports four metrics.

  Click path, printed in the subtitle:
    load the manuscript -> filter a kind or a number -> read one finding in full ->
}

unit _534_CitationForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _534_CitationCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TCitationForm = class(TForm)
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
    FDesk: TCitationDesk;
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
  CitationForm: TCitationForm;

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

function TCitationForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TCitationForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TCitationDesk.Create;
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

  FDetail.Text := '尚未核查。点「重新核查」后选左侧任一问题，右侧给出引用句、文献原文、诊断与修改建议。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新核查」解析正文引用与参考文献表，逐条比对。');
end;

procedure TCitationForm.DoFormResize(Sender: TObject);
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
function TCitationForm.TextW_(const S: string; ABitmap: TBitmap): Integer;
begin
  Result := ABitmap.Canvas.TextWidth(S);
  if FList.HandleAllocated then
      Result := Max(Result, FList.Canvas.TextWidth(S));
end;

procedure TCitationForm.MeasureNeed_;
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

procedure TCitationForm.LayoutDesk;var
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

function TCitationForm.KpiCard_(const I: Integer): TPanel;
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

function TCitationForm.KpiVal_(const I: Integer): TLabel;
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

function TCitationForm.KpiNote_(const I: Integer): TLabel;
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

procedure TCitationForm.RefreshKpis;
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

procedure TCitationForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 处 · %d 条 · 问题 %d',
    [FDesk.CitationTotal_, FDesk.RefTotal_, FDesk.Count_]);
end;
procedure TCitationForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的问题：清空输入后点「只看相关」恢复全部。';
end;

procedure TCitationForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 项 · %s · %s · %s · 扣 %d', [Row + 1, FDesk.RowCount,
    FDesk.KindOfRow_(Row), FDesk.ObjectOfRow_(Row), FDesk.SeverityOfRow_(Row),
    FDesk.PointsOfRow_(Row)]));
end;
procedure TCitationForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TCitationForm.AdjustDetailScroll_;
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

procedure TCitationForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'CITATIONS=%d' + sLineBreak + 'REFS=%d' + sLineBreak +
    'FINDINGS=%d' + sLineBreak + 'HIGH=%d' + sLineBreak + 'MEDIUM=%d' + sLineBreak +
    'LOW=%d' + sLineBreak + 'SCORE=%d' + sLineBreak,
    [FDesk.SourceName_, FDesk.CitationTotal_, FDesk.RefTotal_, FDesk.Count_,
     FDesk.HighCount_, FDesk.MediumCount_, FDesk.LowCount_, FDesk.Score_]));
  SetStatus(Note_ + Format('%d 处引用，%d 条文献，%d 个问题，健康分 %d / 100',
    [FDesk.CitationTotal_, FDesk.RefTotal_, FDesk.Count_, FDesk.Score_]));
end;
procedure TCitationForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已恢复内置的稿子，筛选已清空。');
end;
procedure TCitationForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('核查完成：%d 处引用，%d 条文献，%d 个问题，健康分 %d / 100',
    [FDesk.CitationTotal_, FDesk.RefTotal_, FDesk.Count_, FDesk.Score_]));
end;
procedure TCitationForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择稿子（标题: / 正文: / 参考文献: 后接编号条目）';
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
              IntToStr(FDesk.CitationTotal_) + ' 处引用 / ' +
              IntToStr(FDesk.Count_) + ' 个问题');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TCitationForm.DoApplyClick(Sender: TObject);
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
  SetStatus(Format('筛选「%s」：命中 %d / %d 项', [Trim(FInput.Text), FDesk.RowCount,
    FDesk.Count_]));
end;

procedure TCitationForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TCitationForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('citation.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TCitationForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TCitationForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TCitationForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TCitationForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TCitationForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TCitationForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Cols, RowH, Visible, FitLines, FitHeight, FitLinesMin, FitHeightMin,
    HighN, MidN, LowN, Sum, BarSum: Integer;
  Txt, Line1, Line2, Order_, Expect: string;
  L: TStringList;
  BarsOk, PrefixOk, CellOk, CsvOk, OrderOk, DeterminOk, SeverityOk,
    EvidenceOk: Boolean;
  W0, H0: Integer;
  Bmp: TBitmap;
  WideCell, ExtraPath, ExtraDoc: string;
  F: TFileStream;

  { Row of a finding addressed by kind and object, or -1. }
  function RowOf_(const Kind_, Object_: string): Integer;
  begin
    Result := FDesk.RowOfObject_(Kind_, Object_);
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
    C.Check('title', FDesk.Title = '参考文献核对台', FDesk.Title);
    C.Check('headline', Pos('文献', FDesk.Headline) > 0, FDesk.Headline);
    C.Check('article.title', FDesk.ArticleTitle_ = '智慧园区数据底座建设路径研究',
      FDesk.ArticleTitle_);

    { Reference parsing: twenty entries, first and last read back field by field. }
    C.Check('refs.twenty', FDesk.RefTotal_ = 20, IntToStr(FDesk.RefTotal_));
    C.Check('ref.first', (FDesk.RefNumOf_(0) = 1) and
      (FDesk.RefAuthorOf_(0) = '张三, 李四') and
      (FDesk.RefTitleOf_(0) = '智慧园区数据底座研究') and
      (FDesk.RefVenueOf_(0) = '计算机学报') and (FDesk.RefYearOf_(0) = 2020),
      FDesk.RefAuthorOf_(0) + ' / ' + FDesk.RefTitleOf_(0));
    C.Check('ref.last', (FDesk.RefNumOf_(19) = 20) and
      (FDesk.RefYearOf_(19) = 2021) and
      (FDesk.RefDOIOF_(19) = '10.1234/j.2021.10.'), FDesk.RefDOIOF_(19));
    C.Check('ref.missing.author', FDesk.RefMissingOf_(16) = '作者',
      FDesk.RefMissingOf_(16));
    C.Check('ref.missing.year.venue', FDesk.RefMissingOf_(13) = '年份、期刊/出版信息',
      FDesk.RefMissingOf_(13));

    { Citation parsing: 20 numeric occurrences (the range [22-24] expands to three)
      plus 3 author-year annotations, one of which hangs off its own number [7]. }
    C.Check('citations.twentythree', FDesk.CitationTotal_ = 23,
      IntToStr(FDesk.CitationTotal_));
    C.Check('citation.order.mixed', (FDesk.CitationKindOf_(15) = 'author') and
      (FDesk.CitationKindOf_(16) = 'num') and (FDesk.CitationNumOf_(16) = 7) and
      (FDesk.CitationKindOf_(17) = 'author'), FDesk.CitationKindOf_(16));
    C.Check('citation.range.expanded', (FDesk.CitationNumOf_(20) = 22) and
      (FDesk.CitationNumOf_(21) = 23) and (FDesk.CitationNumOf_(22) = 24),
      IntToStr(FDesk.CitationNumOf_(22)));

    C.Check('findings.fifteen', (FDesk.Count_ = 15) and (FDesk.RowCount = 15),
      Format('%d findings, %d rows', [FDesk.Count_, FDesk.RowCount]));
    C.Check('columns.six', FDesk.ColumnCount = 6, IntToStr(FDesk.ColumnCount));
    C.Check('bars.six', FDesk.BarCount = 6, IntToStr(FDesk.BarCount));
    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));
    C.Check('kpi.citations', FDesk.Kpi(0).Value = '23 处', FDesk.Kpi(0).Value);
    C.Check('kpi.refs', FDesk.Kpi(1).Value = '20 条', FDesk.Kpi(1).Value);
    C.Check('kpi.findings', FDesk.Kpi(2).Value = '15 个', FDesk.Kpi(2).Value);
    C.Check('kpi.score', FDesk.Kpi(3).Value = '46 / 100', FDesk.Kpi(3).Value);

    { Severity mix and the arithmetic: 5 high x 6 + 7 medium x 3 + 3 low x 1 = 54,
      score 100-54 = 46.  Recomputed from the rows, not read back from the cache. }
    HighN := 0;
    MidN := 0;
    LowN := 0;
    Sum := 0;
    EvidenceOk := True;
    SeverityOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if FDesk.SeverityOfRow_(I) = '高' then
            Inc(HighN)
        else if FDesk.SeverityOfRow_(I) = '中' then
            Inc(MidN)
        else if FDesk.SeverityOfRow_(I) = '低' then
            Inc(LowN)
        else
            SeverityOk := False;
        Inc(Sum, FDesk.PointsOfRow_(I));
        if Trim(FDesk.EvidenceOfRow_(I)) = '' then
            EvidenceOk := False;
        if (I > 0) and
           ((FDesk.SeverityOfRow_(I - 1) = '中') and (FDesk.SeverityOfRow_(I) = '高')) then
            SeverityOk := False;
        if (I > 0) and
           ((FDesk.SeverityOfRow_(I - 1) = '低') and
            ((FDesk.SeverityOfRow_(I) = '高') or (FDesk.SeverityOfRow_(I) = '中'))) then
            SeverityOk := False;
      end;
    C.Check('severity.mix', (HighN = 5) and (MidN = 7) and (LowN = 3),
      Format('high %d, medium %d, low %d', [HighN, MidN, LowN]));
    C.Check('severity.sorted', SeverityOk, 'high first');
    C.Check('points.total', Sum = 54, IntToStr(Sum));
    C.Check('score.math', FDesk.Score_ = Max(0, 100 - Sum), IntToStr(FDesk.Score_));
    C.Check('score.value', (FDesk.Score_ = 46) and (FDesk.HighCount_ = 5) and
      (FDesk.MediumCount_ = 7) and (FDesk.LowCount_ = 3),
      Format('score %d', [FDesk.Score_]));
    C.Check('evidence.all', EvidenceOk, 'every finding quotes a sentence or an entry');

    { The whole table, kind and object, in the order the sort rule must produce:
      high (author mismatch, then the four missing numbers), medium by kind name in
      byte order (年份不一致, 未被引用, 重复文献), then the three metadata gaps. }
    Order_ := '';
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if I > 0 then
            Order_ := Order_ + '|';
        Order_ := Order_ + FDesk.KindOfRow_(I) + ' ' + FDesk.ObjectOfRow_(I);
      end;
    Expect := '作者不一致 [7]|正文引用缺失 [21]|正文引用缺失 [22]|正文引用缺失 [23]|' +
      '正文引用缺失 [24]|年份不一致 [3]|未被引用 [5]|未被引用 [12]|未被引用 [15]|' +
      '未被引用 [20]|重复文献 [9]/[15]|重复文献 [10]/[20]|字段缺失 [14]|' +
      '字段缺失 [16]|字段缺失 [17]';
    OrderOk := Order_ = Expect;
    C.Check('rows.order', OrderOk, Order_);

    { Each class of finding, addressed directly, so a silent loss of one audit shows
      up as its own failing row rather than as a shifted count. }
    Row := RowOf_('正文引用缺失', '[21]');
    C.Check('missing.number', (Row >= 0) and (FDesk.SeverityOfRow_(Row) = '高') and
      (Pos('[21]', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));
    Row := RowOf_('年份不一致', '[3]');
    C.Check('year.mismatch', (Row >= 0) and
      (Pos('2019', FDesk.DetailOfRow_(Row)) > 0) and
      (Pos('2020', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));
    Row := RowOf_('作者不一致', '[7]');
    C.Check('author.mismatch', (Row >= 0) and
      (Pos('陈静', FDesk.DetailOfRow_(Row)) > 0) and
      (Pos('刘洋', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));
    Row := RowOf_('未被引用', '[5]');
    C.Check('uncited.ref', (Row >= 0) and (FDesk.SeverityOfRow_(Row) = '中') and
      (Pos('边缘计算', FDesk.EvidenceOfRow_(Row)) > 0), FDesk.EvidenceOfRow_(Row));
    Row := RowOf_('重复文献', '[9]/[15]');
    C.Check('duplicate.title', (Row >= 0) and
      (Pos('标题相同', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));
    Row := RowOf_('重复文献', '[10]/[20]');
    C.Check('duplicate.doi', (Row >= 0) and
      (Pos('DOI 相同', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));
    Row := RowOf_('字段缺失', '[17]');
    C.Check('metadata.author.gap', (Row >= 0) and
      (Pos('作者', FDesk.DetailOfRow_(Row)) > 0), FDesk.DetailOfRow_(Row));

    { The card a reader gets: diagnosis, the sentence AND the entry, then advice. }
    Txt := FDesk.Detail(RowOf_('作者不一致', '[7]'));
    C.Check('detail.sections', (Pos('【问题】', Txt) > 0) and
      (Pos('【对象】', Txt) > 0) and (Pos('【诊断】', Txt) > 0) and
      (Pos('【证据】', Txt) > 0) and (Pos('【建议】', Txt) > 0) and
      (Pos('【批次】', Txt) > 0), 'six sections');
    C.Check('detail.both.sides', (Pos('陈静', Txt) > 0) and (Pos('刘洋', Txt) > 0) and
      (Pos('计算机研究与发展', Txt) > 0), 'annotation and entry quoted');
    C.Check('detail.batch', Pos('23 处引用', Txt) > 0, 'batch line printed');
    { The table cell carries a four-character action tag, the card carries the whole
      sentence: that split is what keeps six columns readable without a scrollbar. }
    Row := RowOf_('正文引用缺失', '[21]');
    C.Check('cell.tag.short', (Row >= 0) and (U8Len_(FDesk.Cell(Row, 4), 0) <= 4),
      FDesk.Cell(Row, 4));
    C.Check('cell.tag.detail.full',
      (Row >= 0) and (Pos('补充对应文献条目', FDesk.Detail(Row)) > 0),
      'detail keeps the long advice');

    FLastCsv := OutOf_('citation.csv');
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
      C.Check('csv.header.6', (Cols = 6) and (Pos('问题', Line1) > 0), IntToStr(Cols));
      C.Check('csv.rows.sixteen', L.Count = 16, IntToStr(L.Count));
      C.Check('csv.fields.6.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', (L.Count > 1) and
        (Pos(FDesk.ObjectOfRow_(0), L[1]) > 0), L[1]);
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

    { Watch words: 缺失 keeps the four missing citations and the three metadata gaps,
      年份 adds the one year mismatch, so eight of fifteen rows survive. }
    FDesk.ProcessInput('缺失, 年份');
    C.Check('filter.watch.count', FDesk.WatchCount_ = 2, IntToStr(FDesk.WatchCount_));
    C.Check('filter.missing.year', (FDesk.RowCount = 8) and
      (FDesk.RowCount < FDesk.Count_), Format('%d of %d rows', [FDesk.RowCount,
      FDesk.Count_]));
    FDesk.ProcessInput('未被引用');
    C.Check('filter.uncited', FDesk.RowCount = 4, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('[7]');
    C.Check('filter.object.number', (FDesk.RowCount >= 1) and
      (FDesk.RowCount < 8), IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('完全无关的词');
    C.Check('filter.empty.result', FDesk.RowCount = 0, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', (FDesk.RowCount = 15) and (FDesk.WatchCount_ = 0),
      Format('%d rows', [FDesk.RowCount]));

    { Swapping the manuscript must re-run the whole audit: this replacement cites
      [2] and [30], lists a single entry for [2], so exactly one missing citation and
      one uncited reference remain and nothing else fires.  The file carries a suffix
      LoadDefault never scans, and it is removed here. }
    ExtraPath := OutOf_('extra_manuscript.txt');
    ExtraDoc := '标题: 替换测试稿' + sLineBreak + '正文:' + sLineBreak +
      '数据底座需要统一标准[2]。' + sLineBreak + '补充材料见 [30]。' + sLineBreak +
      '参考文献:' + sLineBreak +
      '[2] 王五, 赵六. 多源异构数据融合方法. 软件学报, 2021.' + sLineBreak;
    if FileExists(ExtraPath) then
        DeleteFile(ExtraPath);
    F := TFileStream.Create(ExtraPath, fmCreate);
    try
      F.WriteBuffer(ExtraDoc[1], Length(ExtraDoc));
    finally
      F.Free;
    end;
    FDesk.LoadFile(ExtraPath);
    FDesk.Run_;
    C.Check('swap.reloads', FDesk.Ready_ and (FDesk.ArticleTitle_ = '替换测试稿') and
      (FDesk.RefTotal_ = 1) and (FDesk.CitationTotal_ = 2),
      Format('%s / %d refs / %d citations', [FDesk.ArticleTitle_, FDesk.RefTotal_,
      FDesk.CitationTotal_]));
    C.Check('swap.findings', (FDesk.Count_ = 1) and
      (RowOf_('正文引用缺失', '[30]') = 0),
      Format('%d findings', [FDesk.Count_]));
    DeleteFile(ExtraPath);
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reset.after.swap', (FDesk.RefTotal_ = 20) and (FDesk.Count_ = 15) and
      (FDesk.Score_ = 46), Format('%d refs, %d findings, score %d',
      [FDesk.RefTotal_, FDesk.Count_, FDesk.Score_]));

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
    C.Check('ui.rows.visible', Visible >= 12, Format('%d rows at %d px', [Visible, RowH]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = '问题', FList.Cells[0, 0]);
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

    { Bars: 4 missing citations, 4 uncited, 2 year/author, 2 duplicates, 3 metadata
      gaps, nothing else - and the six values must add up to the finding count. }
    BarSum := 0;
    BarsOk := FDesk.BarCount = 6;
    for I := 0 to FDesk.BarCount - 1 do
      begin
        Inc(BarSum, FDesk.Bar(I).Value);
        if FDesk.Bar(I).MaxValue < 1 then
            BarsOk := False;
      end;
    C.Check('bars.sum.findings', (BarSum = FDesk.Count_) and BarsOk,
      Format('%d bars over %d findings', [BarSum, FDesk.Count_]));
    C.Check('bars.mix', (FDesk.Bar(0).Value = 4) and (FDesk.Bar(1).Value = 4) and
      (FDesk.Bar(2).Value = 2) and (FDesk.Bar(3).Value = 2) and
      (FDesk.Bar(4).Value = 3) and (FDesk.Bar(5).Value = 0),
      Format('%d/%d/%d/%d/%d/%d', [FDesk.Bar(0).Value, FDesk.Bar(1).Value,
      FDesk.Bar(2).Value, FDesk.Bar(3).Value, FDesk.Bar(4).Value, FDesk.Bar(5).Value]));

    C.Check('ui.grid.filled', FList.Cells[3, 1] <> '', FList.Cells[3, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.KindOfRow_(5), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.ObjectOfRow_(1), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    { Scroll contract over all findings: the bar appears exactly when the text needs
      it, and the first screenful always reaches the evidence section. }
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
        J := Pos('【证据】', FDetail.Text);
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
    C.Check('ui.detail.first.screen.evidence', PrefixOk,
      Format('%d lines to 【证据】 in %d px', [FitLines, FDetail.ClientHeight]));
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

procedure TCitationForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'citations=%d refs=%d findings=%d' +
        sLineBreak + 'high=%d medium=%d low=%d score=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.CitationTotal_, FDesk.RefTotal_, FDesk.Count_,
         FDesk.HighCount_, FDesk.MediumCount_, FDesk.LowCount_, FDesk.Score_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s | %s | %s | -%d | %s' + sLineBreak,
            [I + 1, FDesk.KindOfRow_(I), FDesk.ObjectOfRow_(I),
             FDesk.SeverityOfRow_(I), FDesk.PointsOfRow_(I),
             FDesk.DetailOfRow_(I)]);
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
      FInput.Text := '缺失';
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
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'KIND=%s' +
        sLineBreak + 'OBJECT=%s' + sLineBreak + 'SEVERITY=%s' + sLineBreak +
        'EVIDENCE=%s' + sLineBreak + 'STATUS=%s' + sLineBreak + 'CSV=%s' +
        sLineBreak + 'ROWS=%d' + sLineBreak + 'FINDINGS=%d' + sLineBreak +
        'SCORE=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.KindOfRow_(FSelIdx), FDesk.ObjectOfRow_(FSelIdx),
         FDesk.SeverityOfRow_(FSelIdx), FDesk.EvidenceOfRow_(FSelIdx),
         FStatus.SimpleText, ExtractFileName(FLastCsv), FDesk.RowCount,
         FDesk.Count_, FDesk.Score_, FHeaderStat.Caption]));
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
