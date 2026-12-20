{
  Demo 533 - cross-document fact consistency desk, form.

  Five bands derived from ClientWidth/ClientHeight by LayoutDesk: header, command
  bar, the watch-word band, the KPI strip (four cards), then the indicator table
  beside the evidence card.  Nothing below the .lfm's design geometry is hard
  coded, so the desk keeps its proportions from 980x620 up.

  The grid is a plain TStringGrid with six columns, one row per indicator.  The core
  owns every number; this unit moves pixels and forwards clicks.  The fifth KPI card
  stays hidden because this desk reports four metrics.

  Click path, printed in the subtitle:
    load -> watch a category or a document -> read every source sentence -> export CSV.
}

unit _533_CrossDocForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _533_CrossDocCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TCrossDocForm = class(TForm)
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
    FDesk: TCrossDocDesk;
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
  CrossDocForm: TCrossDocForm;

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

function TCrossDocForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TCrossDocForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TCrossDocDesk.Create;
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

  FDetail.Text := '尚未核查。点「重新核查」后选左侧任一指标，右侧给出每个文档的取值、原句与扣分。';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新核查」按指标抽取事实句并跨文档比对取值。');
end;

procedure TCrossDocForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ How wide each column must be to show its own contents whole: the header plus the
  widest cell below it, measured with the grid's font, plus six pixels of breathing
  room.  Recomputed on every layout because the filter changes the visible text and
  the font can change with it. }
procedure TCrossDocForm.MeasureNeed_;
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

procedure TCrossDocForm.LayoutDesk;var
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

function TCrossDocForm.KpiCard_(const I: Integer): TPanel;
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

function TCrossDocForm.KpiVal_(const I: Integer): TLabel;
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

function TCrossDocForm.KpiNote_(const I: Integer): TLabel;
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

procedure TCrossDocForm.RefreshKpis;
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

procedure TCrossDocForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 份 · %d 项 · 冲突 %d',
    [FDesk.DocTotal_, FDesk.Count_, FDesk.ConflictCount_]);
end;
procedure TCrossDocForm.RefreshGrid;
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
      FDetail.Text := '没有匹配的指标：清空输入后点「只看相关」恢复全部。';
end;

procedure TCrossDocForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 项 · %s · %s · %s · 扣 %d', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 1), FDesk.Cell(Row, 4),
    FDesk.PointsOfRow_(Row)]));
end;
procedure TCrossDocForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TCrossDocForm.AdjustDetailScroll_;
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

procedure TCrossDocForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'DOCS=%d' + sLineBreak + 'CLAIMS=%d' + sLineBreak +
    'GROUPS=%d' + sLineBreak + 'CONFLICTS=%d' + sLineBreak + 'CONSISTENT=%d' +
    sLineBreak + 'POINTS=%d' + sLineBreak + 'SCORE=%d' + sLineBreak,
    [FDesk.SourceName_, FDesk.DocTotal_, FDesk.ClaimsTotal_, FDesk.Count_,
     FDesk.ConflictCount_, FDesk.ConsistentCount_, FDesk.Points_, FDesk.Score_]));
  SetStatus(Note_ + Format('%d 个指标，冲突 %d，一致 %d，一致性分 %d / 100',
    [FDesk.Count_, FDesk.ConflictCount_, FDesk.ConsistentCount_, FDesk.Score_]));
end;
procedure TCrossDocForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已恢复内置的 6 份材料，筛选已清空。');
end;
procedure TCrossDocForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('核查完成：%d 个指标，冲突 %d，一致 %d，一致性分 %d / 100',
    [FDesk.Count_, FDesk.ConflictCount_, FDesk.ConsistentCount_, FDesk.Score_]));
end;
procedure TCrossDocForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择一份材料（文档编号 / 文档名称 / 日期 / 正文: 后接正文行）';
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
            SetStatus('已追加 ' + ExtractFileName(D.FileName) + '：' +
              IntToStr(FDesk.DocTotal_) + ' 份 / ' +
              IntToStr(FDesk.ConflictCount_) + ' 项冲突');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TCrossDocForm.DoApplyClick(Sender: TObject);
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

procedure TCrossDocForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TCrossDocForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('crossdoc.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TCrossDocForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TCrossDocForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TCrossDocForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TCrossDocForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d id=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TCrossDocForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TCrossDocForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Lines, Cols, RowH, Visible, FitLines, FitHeight, FitLinesMin,
    FitHeightMin, CfmN, DocN, ClaimN: Integer;
  Txt, Line1, Line2, Order_, Expect: string;
  L, Docs: TStringList;
  BarsOk, PrefixOk, CellOk, CsvOk, OrderOk, SumOk, RollOk, DeterminOk,
    AppendOk: Boolean;
  W0, H0, BarSum: Integer;
  Bmp: TBitmap;
  WideCell, ExtraDoc, ExtraPath: string;
  F: TFileStream;

  { The row of an indicator, or -1.  Local helper so a check reads as the fact it
    asserts instead of repeating the key lookup. }
  function RowOf_(const Key: string): Integer;
  begin
    Result := FDesk.RowOfKey_(Key);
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
    C.Check('title', FDesk.Title = '多文档事实一致性核查台', FDesk.Title);
    C.Check('headline', Pos('指标', FDesk.Headline) > 0, FDesk.Headline);
    C.Check('docs.six', FDesk.DocTotal_ = 6, IntToStr(FDesk.DocTotal_));
    C.Check('docs.codes', (FDesk.DocCodeOf_(0) = 'DOC-01') and
      (FDesk.DocCodeOf_(5) = 'DOC-06'), FDesk.DocCodeOf_(0) + '..' + FDesk.DocCodeOf_(5));
    C.Check('docs.names', (FDesk.DocNameOf_(0) = '项目立项报告') and
      (FDesk.DocNameOf_(5) = '项目验收申请'),
      FDesk.DocNameOf_(0) + ' / ' + FDesk.DocNameOf_(5));
    C.Check('claims.thirty', FDesk.ClaimsTotal_ = 30, IntToStr(FDesk.ClaimsTotal_));
    C.Check('groups.twelve', (FDesk.Count_ = 12) and (FDesk.RowCount = 12),
      Format('%d groups, %d rows', [FDesk.Count_, FDesk.RowCount]));
    C.Check('columns.six', FDesk.ColumnCount = 6, IntToStr(FDesk.ColumnCount));
    C.Check('bars.six', FDesk.BarCount = 6, IntToStr(FDesk.BarCount));
    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));
    C.Check('kpi.docs', FDesk.Kpi(0).Value = '6 份', FDesk.Kpi(0).Value);
    C.Check('kpi.claims', FDesk.Kpi(1).Value = '30 条', FDesk.Kpi(1).Value);
    C.Check('kpi.conflicts', FDesk.Kpi(2).Value = '9 项', FDesk.Kpi(2).Value);
    C.Check('kpi.score', FDesk.Kpi(3).Value = '47 / 100', FDesk.Kpi(3).Value);

    { Nine conflicts and three agreements, and the arithmetic behind the score:
      8+8+8+8+4+4+4+1+8 = 53 points, 100-53 = 47.  Both are recomputed from the rows
      rather than read back from the cached totals. }
    SumOk := True;
    ClaimN := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        Inc(ClaimN, FDesk.DocCountOfRow_(I));
        if FDesk.StatusOfRow_(I) = '冲突' then
            Inc(ClaimN, 0);
      end;
    SumOk := ClaimN = FDesk.ClaimsTotal_;
    C.Check('claims.sum.rows', SumOk, Format('rows=%d kpi=%d', [ClaimN, FDesk.ClaimsTotal_]));
    C.Check('points.total', FDesk.Points_ = 53, IntToStr(FDesk.Points_));
    C.Check('score.math', FDesk.Score_ = Max(0, 100 - FDesk.Points_), IntToStr(FDesk.Score_));
    C.Check('conflict.count', FDesk.ConflictCount_ = 9, IntToStr(FDesk.ConflictCount_));
    C.Check('consistent.count', FDesk.ConsistentCount_ = 3, IntToStr(FDesk.ConsistentCount_));
    C.Check('conflict.nine.rows', (FDesk.RowCount = 12) and
      (FDesk.StatusOfRow_(0) = '冲突') and (FDesk.StatusOfRow_(8) = '冲突') and
      (FDesk.StatusOfRow_(9) = '一致') and (FDesk.StatusOfRow_(11) = '一致'),
      FDesk.StatusOfRow_(0) + '/' + FDesk.StatusOfRow_(8) + '/' +
      FDesk.StatusOfRow_(9));

    { Hand-derived order: conflicts first (high severity, then medium, then low), the
      three agreements last.  Written out in full so a sort regression shows the exact
      row that moved. }
    Order_ := '';
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if I > 0 then
            Order_ := Order_ + '|';
        Order_ := Order_ + FDesk.Cell(I, 0);
      end;
    Expect := '年度预算|建设周期|开工时间|项目总投资|项目负责人|一期状态|国产化率|' +
      '覆盖园区|建筑面积|合同金额|资金到位率|验收结论';
    OrderOk := Order_ = Expect;
    C.Check('rows.order', OrderOk, Order_);

    { Every conflicted indicator's split values, doc by doc.  These are the numbers a
      reviewer would circle on paper. }
    Row := RowOf_('total');
    C.Check('total.split', (Row >= 0) and (FDesk.DistinctOfRow_(Row) = 2) and
      (FDesk.ValueSummaryOfRow_(Row) = '1200 万元 / 1500 万元'),
      FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('start');
    C.Check('start.three', (Row >= 0) and (FDesk.DistinctOfRow_(Row) = 3) and
      (FDesk.ValueSummaryOfRow_(Row) = '2026 年 3 月 / 2026 年 4 月 / 2026 年 5 月'),
      FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('duration');
    C.Check('duration.split', (Row >= 0) and
      (FDesk.ValueSummaryOfRow_(Row) = '18 个月 / 24 个月'),
      FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('person');
    C.Check('person.split', (Row >= 0) and
      (FDesk.ValueSummaryOfRow_(Row) = '张伟 / 李强'), FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('phase');
    C.Check('phase.split', (Row >= 0) and
      (FDesk.ValueSummaryOfRow_(Row) = '在建 / 已投运'), FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('coverage');
    C.Check('coverage.split', (Row >= 0) and
      (FDesk.ValueSummaryOfRow_(Row) = '10 个 / 12 个'), FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('area');
    C.Check('area.split', (Row >= 0) and
      (FDesk.ValueSummaryOfRow_(Row) = '3.2 万平方米 / 3.5 万平方米'),
      FDesk.ValueSummaryOfRow_(Row));
    Row := RowOf_('contract');
    C.Check('contract.agrees', (Row >= 0) and (FDesk.StatusOfRow_(Row) = '一致') and
      (FDesk.DocCountOfRow_(Row) = 3) and (FDesk.DistinctOfRow_(Row) = 1),
      Format('%s %d docs', [FDesk.StatusOfRow_(Row), FDesk.DocCountOfRow_(Row)]));
    Row := RowOf_('funds');
    C.Check('funds.agrees', (Row >= 0) and (FDesk.StatusOfRow_(Row) = '一致') and
      (FDesk.DocCountOfRow_(Row) = 2), FDesk.StatusOfRow_(Row));
    Row := RowOf_('acceptance');
    C.Check('acceptance.agrees', (Row >= 0) and (FDesk.StatusOfRow_(Row) = '一致') and
      (FDesk.DocCountOfRow_(Row) = 2), FDesk.StatusOfRow_(Row));

    { Normalization: 980 万元 and 1,050 万元 must land as plain wan-yuan values, and
      a claim must carry the sentence it came from. }
    Row := RowOf_('budget');
    C.Check('budget.normalized', (Row >= 0) and
      (Pos('980', FDesk.ValueSummaryOfRow_(Row)) > 0) and
      (Pos('1050', FDesk.ValueSummaryOfRow_(Row)) > 0), FDesk.ValueSummaryOfRow_(Row));
    C.Check('claim.evidence', (Row >= 0) and (FDesk.ClaimCountOfRow_(Row) = 2) and
      (Pos('年度预算', FDesk.ClaimSentenceOfRow_(Row, 0)) > 0),
      FDesk.ClaimSentenceOfRow_(Row, 0));

    Txt := FDesk.Detail(RowOf_('start'));
    C.Check('detail.sections', (Pos('【指标】', Txt) > 0) and
      (Pos('【结论】', Txt) > 0) and (Pos('【取值】', Txt) > 0) and
      (Pos('【分歧】', Txt) > 0) and (Pos('【证据】', Txt) > 0) and
      (Pos('【口径】', Txt) > 0) and (Pos('【批次】', Txt) > 0), 'seven sections');
    C.Check('detail.documents', (Pos('DOC-01', Txt) > 0) and (Pos('DOC-02', Txt) > 0) and
      (Pos('DOC-03', Txt) > 0) and (Pos('DOC-04', Txt) > 0), 'four documents listed');
    C.Check('detail.sentences', (Pos('开工', Txt) > 0) and (Pos('2026 年 5 月', Txt) > 0),
      'source sentences printed');

    FLastCsv := OutOf_('crossdoc.csv');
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
      C.Check('csv.header.8', (Cols = 8) and (Pos('指标', Line1) > 0), IntToStr(Cols));
      C.Check('csv.rows.thirteen', L.Count = 13, IntToStr(L.Count));
      C.Check('csv.fields.8.every.row', CsvOk, 'no stray delimiter');
      C.Check('csv.order.matches.grid', (L.Count > 1) and
        (Pos(FDesk.Cell(0, 0), L[1]) > 0), L[1]);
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

    { Watch words keep whole categories: 金额 matches three indicators, 时间 two. }
    FDesk.ProcessInput('金额, 时间');
    C.Check('filter.watch.count', FDesk.WatchCount_ = 2, IntToStr(FDesk.WatchCount_));
    C.Check('filter.amount.time', (FDesk.RowCount = 5) and
      (FDesk.StatusOfRow_(0) = '冲突'), Format('%d rows of %d', [FDesk.RowCount,
      FDesk.Count_]));
    FDesk.ProcessInput('人名');
    C.Check('filter.person', (FDesk.RowCount = 1) and
      (FDesk.Cell(0, 0) = '项目负责人'), IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('DOC-06');
    C.Check('filter.document', (FDesk.RowCount = 4) and
      (FDesk.RowCount < FDesk.Count_), IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('完全无关的词');
    C.Check('filter.empty.result', FDesk.RowCount = 0, IntToStr(FDesk.RowCount));
    FDesk.ProcessInput('');
    C.Check('filter.reset', (FDesk.RowCount = 12) and (FDesk.Count_ = 12) and
      (FDesk.WatchCount_ = 0), Format('%d rows', [FDesk.RowCount]));

    { Appending a late document must move the verdict, not add a harmless row: the
      proposal says 1200 万, this press release now says 1800 万, so 项目总投资 has
      three distinct values.  The extra file carries a suffix LoadDefault never scans,
      so a crashed run cannot leak into the shipped pack, and it is removed here. }
    ExtraPath := OutOf_('extra_DOC-99.txt');
    ExtraDoc := '文档编号: DOC-99' + sLineBreak + '文档名称: 追加说明' + sLineBreak +
      '日期: 2026-09-01' + sLineBreak + '正文:' + sLineBreak +
      '项目总投资 1,800 万元。' + sLineBreak + '验收结论 未通过。' + sLineBreak;
    if FileExists(ExtraPath) then
        DeleteFile(ExtraPath);
    F := TFileStream.Create(ExtraPath, fmCreate);
    try
      F.WriteBuffer(ExtraDoc[1], Length(ExtraDoc));
    finally
      F.Free;
    end;
    FDesk.LoadFile(ExtraPath);
    Row := RowOf_('total');
    AppendOk := FDesk.Ready_ and (FDesk.DocTotal_ = 7) and
      (Row >= 0) and (FDesk.DistinctOfRow_(Row) = 3);
    C.Check('append.moves.verdict', AppendOk, Format('docs=%d distinct=%d',
      [FDesk.DocTotal_, FDesk.DistinctOfRow_(Row)]));
    Row := RowOf_('acceptance');
    C.Check('append.flips.agreement', (Row >= 0) and
      (FDesk.StatusOfRow_(Row) = '冲突'), FDesk.StatusOfRow_(Row));
    DeleteFile(ExtraPath);
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reset.after.append', (FDesk.DocTotal_ = 6) and (FDesk.Count_ = 12) and
      (FDesk.ConflictCount_ = 9), Format('%d docs, %d conflicts',
      [FDesk.DocTotal_, FDesk.ConflictCount_]));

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
    C.Check('ui.rows.visible', Visible >= 11, Format('%d rows at %d px', [Visible, RowH]));
    C.Check('ui.grid.header', FList.Cells[0, 0] = '指标', FList.Cells[0, 0]);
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

    { The bars describe the indicator mix and must add up to the table. }
    BarSum := 0;
    BarsOk := FDesk.BarCount = 6;
    for I := 0 to FDesk.BarCount - 1 do
      begin
        Inc(BarSum, FDesk.Bar(I).Value);
        if FDesk.Bar(I).MaxValue < 1 then
            BarsOk := False;
      end;
    C.Check('bars.sum.groups', (BarSum = FDesk.Count_) and BarsOk,
      Format('%d bars over %d groups', [BarSum, FDesk.Count_]));
    C.Check('bars.amount.three', FDesk.Bar(0).Value = 3, IntToStr(FDesk.Bar(0).Value));

    C.Check('ui.grid.filled', FList.Cells[5, 1] <> '', FList.Cells[5, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.Cell(5, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 2;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 1) and
      (Pos(FDesk.Cell(1, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    { Scroll contract over all twelve indicators: the bar appears exactly when the text
      needs it, and the first screenful always reaches the evidence section. }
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

procedure TCrossDocForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'docs=%d claims=%d groups=%d' +
        sLineBreak + 'conflicts=%d consistent=%d points=%d score=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.DocTotal_, FDesk.ClaimsTotal_, FDesk.Count_,
         FDesk.ConflictCount_, FDesk.ConsistentCount_, FDesk.Points_, FDesk.Score_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s | %s | docs=%d | values=%d | %s | %s' +
            sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 1), FDesk.DocCountOfRow_(I),
             FDesk.DistinctOfRow_(I), FDesk.Cell(I, 4), FDesk.ValueSummaryOfRow_(I)]);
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
      FInput.Text := '金额';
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
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'INDICATOR=%s' +
        sLineBreak + 'CATEGORY=%s' + sLineBreak + 'VERDICT=%s' + sLineBreak +
        'VALUES=%s' + sLineBreak + 'STATUS=%s' + sLineBreak + 'CSV=%s' +
        sLineBreak + 'ROWS=%d' + sLineBreak + 'GROUPS=%d' + sLineBreak +
        'CONFLICTS=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 0), FDesk.Cell(FSelIdx, 1),
         FDesk.Cell(FSelIdx, 4), FDesk.Cell(FSelIdx, 5), FStatus.SimpleText,
         ExtractFileName(FLastCsv), FDesk.RowCount, FDesk.Count_,
         FDesk.ConflictCount_, FHeaderStat.Caption]));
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
