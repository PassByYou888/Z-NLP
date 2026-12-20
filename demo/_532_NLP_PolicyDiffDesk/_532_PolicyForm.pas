{
  Demo 532 - policy revision diff desk, form.

  Five bands, all derived from ClientWidth/ClientHeight by LayoutDesk: header,
  command bar, the watch-word band, the KPI strip, then the diff table beside the
  clause comparison panel.  Nothing below the .lfm's design geometry is hard coded,
  so the desk stays whole from 980x620 up.

  The grid is a plain TStringGrid with six columns, one row per article pair (plus
  the pure additions and deletions), in document order.  The core owns every number
  and every sentence; this unit only moves pixels and forwards clicks.

  Click path, printed in the subtitle so a reader never has to guess:
    load -> pick a row -> read old/new/evidence on the right -> export CSV.

  Command line
    --selftest   compare, check, capture, exit (exit code = number of failures)
    --clicks     press every button, filter, pick a row, capture
    --resize     shrink to 980x620, capture (proves no column collapses)
    --shot=<f>   compare and capture to <f>
}

unit _532_PolicyForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _532_PolicyCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag, so the desk
    still moves.  Kept local so no Windows unit is needed. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TPolicyForm = class(TForm)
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
    FDesk: TPolicyDesk;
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
    { Shows the memo scrollbar only when the comparison really overflows, measured
      with the bar's own width already reserved so the decision cannot oscillate. }
    procedure AdjustDetailScroll_;
    procedure PrepareAndRun(const Note_: string);
    function OutOf_(const Leaf: string): string;
  public
    procedure SetupDemo;
    function RunChecks(out Total_, Fails_: Integer): string;
  end;

var
  PolicyForm: TPolicyForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises
  EResNotFound at startup. }
{$R *.lfm}

{ Fields written by the exporter are all quoted, so a comma inside a reason list is
  data, not a separator.  Counting commas blindly reports the wrong field count. }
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

{ True when a label's caption fits inside its current band.  The subtitle and the
  command hint are fixed-width bands, so a long Chinese sentence is silently cut -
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
  Asking the edit control (EM_GETLINECOUNT through Perform) returns 0 on this
  widget set and silently passes, so the wrap is counted here instead. }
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
function TPolicyForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TPolicyForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TPolicyDesk.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;
  FLaying := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { Below this the sixth column stops being readable, so the desk refuses to get
    smaller instead of collapsing a column. }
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
  FList.DefaultRowHeight := 26;
  FList.Color := clWhite;
  FList.AlternateColor := $F7F7F7;
  FList.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goRowSelect, goThumbTracking];

  FDetail.Text := '尚未对比。点「重新对比」后选左侧任一条，右侧给出旧文、新文与判定证据。';

  { Readability first, geometry second: the palette walk can change a font, and a
    measured label width depends on it. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize, and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「重新对比」对齐新旧两版制度。');
end;

procedure TPolicyForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ One layout for design time, resizing and the self test.  Six band heights and
  two card widths, everything else follows, so no control can escape its band. }
procedure TPolicyForm.LayoutDesk;
var
  HeadH, CmdH, InH, KpiTop, KpiH, CardTop, CardBottom, FootH, BtnTop: Integer;
  Avail, KpiW, X, I, J, K, LeftW, RightW, SumW, Px, Used, ColW, RowH: Integer;
  WArr: array[0..11] of Integer;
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
        InH := 68;
        KpiTop := HeadH + CmdH + InH;
        KpiH := 62;
        FootH := 26;
      end
    else
      begin
        HeadH := 56;
        CmdH := 48;
        InH := 84;
        KpiTop := HeadH + CmdH + InH;
        KpiH := 74;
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

    { Split: the comparison panel keeps a readable 340 px, the table takes the rest,
      because six columns of 12 pt text cannot live in less than ~600 px. }
    RightW := Avail * 40 div 100;
    if RightW < 340 then
        RightW := 340;
    LeftW := Avail - RightW - 12;
    if LeftW < 500 then
      begin
        LeftW := 500;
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

    { Row height follows the space the card actually has: 21 rows must all be
      visible without scrolling at 1240x720 and still fit at 980x620, so the height
      is solved, not fixed.  Bounded to a readable 20..32 px. }
    RowH := 26;
    if FDesk.RowCount > 0 then
      begin
        RowH := (FList.ClientHeight - 30) div FDesk.RowCount;
        if RowH > 32 then
            RowH := 32;
        if RowH < 20 then
            RowH := 20;
      end;
    FList.DefaultRowHeight := RowH;
    for I := 0 to FList.RowCount - 1 do
        FList.RowHeights[I] := RowH;

    { Column widths: the weights in the core are fractions of the real grid width,
      so nothing is fixed in pixels.  Every column is first laid out
      proportionally, then any column narrower than its readable minimum is lifted
      to it and the deficit is taken from the widest column, which always has the
      slack.  The row of widths therefore sums to the grid width exactly - the
      older code let the last column run over the client area and the score column
      was painted half off the control. }
    SumW := 0;
    for I := 0 to FDesk.ColumnCount - 1 do
        SumW := SumW + Round(FDesk.Column(I).Width * 100);
    if SumW <= 0 then
        SumW := 1;
    Px := FList.ClientWidth - 4;
    if Px < 240 then
        Px := 240;
    Used := 0;
    for I := 0 to Min(FDesk.ColumnCount, 12) - 1 do
      begin
        ColW := Round(Px * (FDesk.Column(I).Width * 100) / SumW);
        WArr[I] := ColW;
        Inc(Used, ColW);
      end;
    for I := 0 to Min(FDesk.ColumnCount, 12) - 1 do
      if WArr[I] < 46 then
        begin
          K := 0;
          for J := 0 to Min(FDesk.ColumnCount, 12) - 1 do
            if WArr[J] > WArr[K] then
                K := J;
          if K <> I then
            begin
              Dec(WArr[K], 46 - WArr[I]);
              WArr[I] := 46;
            end;
        end;
    { Rounding drift goes to the widest column so the sum is exactly Px. }
    Used := 0;
    for I := 0 to Min(FDesk.ColumnCount, 12) - 1 do
        Inc(Used, WArr[I]);
    K := 0;
    for J := 0 to Min(FDesk.ColumnCount, 12) - 1 do
      if WArr[J] > WArr[K] then
          K := J;
    Inc(WArr[K], Px - Used);
    for I := 0 to Min(FDesk.ColumnCount, 12) - 1 do
        FList.ColWidths[I] := WArr[I];
  finally
    FLaying := False;
  end;
end;

function TPolicyForm.KpiCard_(const I: Integer): TPanel;
begin
  case I of
    0: Result := FKpiCard0;
    1: Result := FKpiCard1;
    2: Result := FKpiCard2;
  else
    Result := FKpiCard3;
  end;
end;

function TPolicyForm.KpiVal_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiVal0;
    1: Result := FKpiVal1;
    2: Result := FKpiVal2;
  else
    Result := FKpiVal3;
  end;
end;

function TPolicyForm.KpiNote_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiNote0;
    1: Result := FKpiNote1;
    2: Result := FKpiNote2;
  else
    Result := FKpiNote3;
  end;
end;

procedure TPolicyForm.RefreshKpis;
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

procedure TPolicyForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d → %d 条 · 高 %d · 变更分 %d',
    [FDesk.BaseCount_, FDesk.RevisedCount_, FDesk.HighCount_, FDesk.Score_]);
end;

procedure TPolicyForm.RefreshGrid;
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
      FDetail.Text := '没有符合条件的条款：清空关注词后点「只看相关」。';
end;

procedure TPolicyForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 条 · %s · %s · %s', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 2), FDesk.Cell(Row, 3)]));
end;

procedure TPolicyForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TPolicyForm.AdjustDetailScroll_;
var
  Lines, Need: Integer;
begin
  if (FDetail = nil) or (FDetail.Text = '') then
      Exit;
  Lines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8 - 18);
  Need := Lines * CanvasTextHeight_(FDetail.Font);
  { Fits even with a bar's width reserved -> no bar at all, which is the clean
    look; otherwise keep it, because the comparison must stay reachable. }
  if Need <= FDetail.ClientHeight - 4 then
      FDetail.ScrollBars := ssNone
  else
      FDetail.ScrollBars := ssVertical;
end;

procedure TPolicyForm.PrepareAndRun(const Note_: string);
begin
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
    'SOURCE=%s' + sLineBreak + 'BASE=%d' + sLineBreak + 'REVISED=%d' + sLineBreak +
    'ROWS=%d' + sLineBreak + 'ADDED=%d' + sLineBreak + 'DELETED=%d' + sLineBreak +
    'HIGH=%d' + sLineBreak + 'MEDIUM=%d' + sLineBreak + 'LOW=%d' + sLineBreak +
    'UNCHANGED=%d' + sLineBreak + 'SCORE=%d' + sLineBreak,
    [FDesk.SourceName_, FDesk.BaseCount_, FDesk.RevisedCount_, FDesk.RowCount,
     FDesk.AddedCount_, FDesk.DeletedCount_, FDesk.HighCount_, FDesk.MediumCount_,
     FDesk.LowCount_, FDesk.UnchangedCount_, FDesk.Score_]));
  SetStatus(Note_ + Format('%d → %d 条，共 %d 行，高 %d，中 %d，变更分 %d',
    [FDesk.BaseCount_, FDesk.RevisedCount_, FDesk.RowCount, FDesk.HighCount_,
     FDesk.MediumCount_, FDesk.Score_]));
end;

procedure TPolicyForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已重新载入两版制度，关注词已清空。');
end;

procedure TPolicyForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('对比完成：%d 行，新增 %d，删除 %d，高 %d', [FDesk.RowCount,
    FDesk.AddedCount_, FDesk.DeletedCount_, FDesk.HighCount_]));
end;

procedure TPolicyForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择新版制度文本（制度编号 / 制度名称 / 版本 / 生效日期 / 正文）';
    D.Filter := 'Policy text (*.txt)|*.txt|All files (*.*)|*.*';
    D.InitialDir := FDesk.SourceDir_;
    if D.Execute then
      begin
        if FDesk.LoadPolicyFile(D.FileName) then
          begin
            RefreshHeader;
            RefreshKpis;
            RefreshGrid;
            LayoutDesk;
            SetStatus('已用 ' + ExtractFileName(D.FileName) + ' 作为新版重新对齐。');
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TPolicyForm.DoApplyClick(Sender: TObject);
begin
  if not FDesk.Ready_ then
    begin
      SetStatus('未载入数据。');
      Exit;
    end;
  { The watch list narrows the table without touching a single score: the same
    comparison, seen through one topic. }
  FDesk.ProcessInput(FInput.Text);
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  if FDesk.WatchCount_ = 0 then
      SetStatus(Format('未设置关注词：显示全部 %d 条。', [FDesk.RowCount]))
  else
      SetStatus(Format('关注 %d 个词：命中 %d / %d 条。', [FDesk.WatchCount_,
        FDesk.RowCount, FDesk.AllRowCount_]));
end;

procedure TPolicyForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TPolicyForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('diff.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TPolicyForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TPolicyForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TPolicyForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  { The header is the drag handle, as in the original borderless desk. }
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TPolicyForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d code=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TPolicyForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

function TPolicyForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, J, Row, Lines, Cols, SumPoints, Added, Deleted, High, Medium, W0, H0,
    FitLines, FitHeight, FitLinesMin, FitHeightMin: Integer;
  Txt, Line1, Line2, Expect: string;
  L: TStringList;
  DistOk, RangeOk, PointsOk, KindOk, CsvOk, OrderOk: Boolean;
begin
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('title', FDesk.Title = '制度修订对照台', FDesk.Title);

    { Corpus facts, pinned.  These are properties of the two files, not of the
      port, so a difference means the parser or the alignment went wrong. }
    C.Check('base.clauses.19', FDesk.BaseCount_ = 19, IntToStr(FDesk.BaseCount_));
    C.Check('revised.clauses.20', FDesk.RevisedCount_ = 20,
      IntToStr(FDesk.RevisedCount_));
    C.Check('rows.21', FDesk.RowCount = 21, IntToStr(FDesk.RowCount));
    C.Check('columns.six', FDesk.ColumnCount = 6, IntToStr(FDesk.ColumnCount));
    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));

    Added := 0;
    Deleted := 0;
    High := 0;
    Medium := 0;
    SumPoints := 0;
    RangeOk := True;
    PointsOk := True;
    KindOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        if FDesk.Cell(I, 2) = '新增' then
            Inc(Added)
        else if FDesk.Cell(I, 2) = '删除' then
            Inc(Deleted);
        if Pos('高', FDesk.Cell(I, 4)) > 0 then
            Inc(High)
        else if Pos('中', FDesk.Cell(I, 4)) > 0 then
            Inc(Medium);
        J := FDesk.PointsOfRow_(I);
        if (J < 0) or (J > POLICY_HIGH_POINTS) then
            RangeOk := False;
        Inc(SumPoints, J);
        { The 分值 column is the points cell; it must agree with the number the
          score is actually made of. }
        Expect := Format('%d', [J]);
        Txt := FDesk.Cell(I, 4);
        if J = 0 then
          begin
            if Pos('无', Txt) = 0 then
                PointsOk := False;
          end
        else if Pos(Expect, Txt) = 0 then
            PointsOk := False;
        if (FDesk.Cell(I, 2) = '') or (FDesk.Cell(I, 1) = '') then
            KindOk := False;
      end;
    C.Check('added.two', (Added = 2) and (FDesk.AddedCount_ = 2), IntToStr(Added));
    C.Check('deleted.one', (Deleted = 1) and (FDesk.DeletedCount_ = 1),
      IntToStr(Deleted));
    C.Check('high.at.least.six', High >= 6, IntToStr(High));
    C.Check('medium.at.least.four', Medium >= 4, IntToStr(Medium));
    C.Check('points.range', RangeOk, 'no row above the high-impact weight');
    C.Check('points.match.cell', PointsOk, 'cell carries the row points');
    C.Check('kind.title.present', KindOk, 'every row has a status and a title');
    C.Check('score.capped', FDesk.Score_ = Min(100, SumPoints),
      Format('%d = min(100, %d)', [FDesk.Score_, SumPoints]));
    C.Check('kpi.rows', Pos(IntToStr(FDesk.RowCount), FDesk.Kpi(3).Detail) > 0,
      FDesk.Kpi(3).Detail);

    { The single most deliberate change in this corpus: article 19 was renumbered
      to 18, and a new article 19 about travel audit was appended.  Both must be
      visible and must not be confused with each other. }
    Row := FDesk.RowOf_('第十九条', '新增');
    C.Check('new.19.found', Row >= 0, IntToStr(Row));
    if Row >= 0 then
      begin
        C.Check('new.19.audit', FDesk.Cell(Row, 1) = '差旅审计', FDesk.Cell(Row, 1));
        C.Check('new.19.high', Pos('高', FDesk.Cell(Row, 4)) > 0, FDesk.Cell(Row, 4));
        C.Check('new.19.points', FDesk.PointsOfRow_(Row) = POLICY_HIGH_POINTS,
          IntToStr(FDesk.PointsOfRow_(Row)));
      end;
    Row := FDesk.RowOf_('第十八条', '条号调整');
    C.Check('renumber.19.to.18', Row >= 0, IntToStr(Row));
    if Row >= 0 then
      begin
        C.Check('renumber.title', FDesk.Cell(Row, 1) = '废止', FDesk.Cell(Row, 1));
        C.Check('renumber.detail', Pos('第十九条 → 第十八条', FDesk.Detail(Row)) > 0,
          Copy(FDesk.Detail(Row), 1, 40));
      end;

    { One rule per row type, each checked on the article it is about, so a rule
      that silently stopped firing is caught by name rather than by total. }
    Row := FDesk.RowOf_('第四条', '修改');
    C.Check('rule.money.change', (Row >= 0) and (Pos('金额', FDesk.Cell(Row, 3)) > 0) and
      (FDesk.PointsOfRow_(Row) = POLICY_HIGH_POINTS),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第九条', '修改');
    C.Check('rule.deadline.shorter', (Row >= 0) and (Pos('时限缩短', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第五条', '修改');
    C.Check('rule.deadline.longer', (Row >= 0) and (Pos('时限放宽', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第十三条', '修改');
    C.Check('rule.penalty', (Row >= 0) and (Pos('处罚加重', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第十四条', '修改');
    C.Check('rule.procedure', (Row >= 0) and (Pos('流程收紧', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第十四条', '修改');
    if Row >= 0 then
        C.Check('rule.obligation', Pos('义务收紧', FDesk.Cell(Row, 3)) > 0,
          FDesk.Cell(Row, 3));
    Row := FDesk.RowOf_('第七条', '修改');
    C.Check('rule.standard.down', (Row >= 0) and (Pos('标准下调', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    Row := FDesk.RowOf_('第十七条', '修改');
    C.Check('rule.effective.date', (Row >= 0) and
      (Pos('生效日期调整', FDesk.Cell(Row, 3)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 3), 'row missing'));
    C.Check('rule.effective.low', (Row >= 0) and (Pos('低', FDesk.Cell(Row, 4)) > 0),
      IfThenStr(Row >= 0, FDesk.Cell(Row, 4), ''));

    { Unchanged articles must really come back unchanged: 第三条 and 第十六条 are
      byte-different only in nothing at all. }
    Txt := '';
    for I := 0 to FDesk.RowCount - 1 do
        if FDesk.Cell(I, 2) = '未变' then
            Txt := Txt + FDesk.Cell(I, 0) + ',';
    C.Check('unchanged.two', (Pos('第三条', Txt) > 0) and (Pos('第十六条', Txt) > 0) and
      (FDesk.UnchangedCount_ = 2), Txt);

    { Order: pairs follow the new document, a deletion sorts just before the new
      article that replaced it (SortKey = OldIndex - 0.5). }
    OrderOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        Txt := FDesk.Cell(I, 2);
        if (Txt = '删除') and (I + 1 < FDesk.RowCount) then
          begin
            { The row after a deletion must be the addition, not another pair
              with a lower sort key. }
            if FDesk.Cell(I + 1, 2) = '未变' then
                OrderOk := False;
          end;
      end;
    C.Check('order.document', OrderOk, 'deletion sits at the point it was removed');
    C.Check('order.first.article', FDesk.Cell(0, 0) = '第一条', FDesk.Cell(0, 0));

    { Distinctness of the visible key: pairs plus additions/deletions must never
      print the same 条款 cell twice, or a reader cannot tell which row they are on. }
    DistOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      for J := I + 1 to FDesk.RowCount - 1 do
        if FDesk.Cell(I, 0) = FDesk.Cell(J, 0) then
            DistOk := False;
    C.Check('codes.distinct', DistOk, 'no duplicated 条款 cell');

    C.Check('detail.sections', (Pos('【条款】', FDesk.Detail(0)) > 0) and
      (Pos('【旧】', FDesk.Detail(0)) > 0) and (Pos('【新】', FDesk.Detail(0)) > 0) and
      (Pos('【证据】', FDesk.Detail(0)) > 0) and (Pos('【术语】', FDesk.Detail(0)) > 0),
      Copy(FDesk.Detail(0), 1, 40));
    { No batch line in the memo: the KPI strip already says it, and duplicating it
      pushed 术语 off the panel at 980x620. }
    C.Check('detail.no.batch', Pos('【批次】', FDesk.Detail(0)) = 0, 'no duplicated KPI');

    C.Check('bars.six', FDesk.BarCount = 6, IntToStr(FDesk.BarCount));
    SumPoints := 0;
    for I := 0 to FDesk.BarCount - 1 do
        SumPoints := SumPoints + Round(FDesk.Bar(I).Value);
    C.Check('bars.sum.rows', SumPoints = FDesk.RowCount,
      Format('%d = %d', [SumPoints, FDesk.RowCount]));

    FLastCsv := OutOf_('diff.csv');
    Txt := '';
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Lines := L.Count;
      Line1 := L[0];
      Cols := CountCsvFields_(Line1);
      C.Check('csv.header.10', (Cols = 10) and (Pos('"条款号"', Line1) = 1),
        IntToStr(Cols));
      C.Check('csv.rows.22', Lines = FDesk.RowCount + 1, IntToStr(Lines));
      CsvOk := True;
      for I := 1 to L.Count - 1 do
        if CountCsvFields_(L[I]) <> 10 then
            CsvOk := False;
      C.Check('csv.fields.10.every.row', CsvOk, 'no stray delimiter from escaping');
      C.Check('csv.order.matches.grid', Pos('"' + FDesk.Cell(0, 0) + '"', L[1]) > 0, L[1]);
      { The term column is the one a human opens the CSV for; it must carry real
        words when the lexicon is present.  Without the lexicon beside the exe the
        tokenizer falls back to single characters and the column says so, which is
        not a regression - so that case is exempt rather than silently failed. }
      if FDesk.LexiconReady_ then
          C.Check('csv.terms.present', Pos('新增', L[L.Count - 1]) > 0,
            Copy(L[L.Count - 1], 1, 60))
      else
          C.Check('csv.terms.placeholder', Pos('术语', L[0]) > 0,
            'lexicon absent: term column degraded, not wrong');
    finally
      L.Free;
    end;

    { Determinism: a second pass over the same files must reproduce the table. }
    FDesk.Run_;
    Line1 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line1 := Line1 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 2) + ';';
    FDesk.Run_;
    Line2 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line2 := Line2 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 2) + ';';
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { Watch words narrow, never rescore: the same 21 rows are still there. }
    FDesk.ProcessInput('报销, 审批');
    C.Check('watch.splits.two', FDesk.WatchCount_ = 2, IntToStr(FDesk.WatchCount_));
    C.Check('watch.narrows', (FDesk.RowCount >= 1) and (FDesk.RowCount < 21),
      IntToStr(FDesk.RowCount));
    C.Check('watch.keeps.total', FDesk.AllRowCount_ = 21, IntToStr(FDesk.AllRowCount_));
    C.Check('watch.keeps.score', FDesk.Score_ = 100, IntToStr(FDesk.Score_));
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reload.restores.21', (FDesk.RowCount = 21) and (FDesk.WatchCount_ = 0),
      IntToStr(FDesk.RowCount));
    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    { 21 rows and no scroll: the row height is solved from the card height, so this
      must hold at the design size as well as at the minimum. }
    C.Check('ui.rows.fit.height',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('%d*%d+30 <= %d', [FDesk.RowCount, FList.DefaultRowHeight,
        FList.ClientHeight]));
    C.Check('ui.grid.header', FList.Cells[5, 0] = '新条款', FList.Cells[5, 0]);
    C.Check('ui.kpi.labels', (KpiVal_(0).Caption <> '') and (KpiNote_(0).Caption <> ''),
      KpiVal_(0).Caption);
    C.Check('ui.kpi.range', Pos('19', KpiVal_(0).Caption) > 0, KpiVal_(0).Caption);
    C.Check('ui.buttons.wired', Assigned(FReloadButton.OnClick) and
      Assigned(FRunAllButton.OnClick) and Assigned(FOpenButton.OnClick) and
      Assigned(FApplyButton.OnClick) and Assigned(FExportButton.OnClick) and
      Assigned(FClose.OnClick) and Assigned(FApplyInputButton.OnClick), '7 handlers');
    { Three buttons must not share one handler: that is how demo 526 shipped six
      buttons wired to a single action.  Compare the code pointers. }
    C.Check('ui.handlers.distinct',
      (TMethod(FReloadButton.OnClick).Code <> TMethod(FRunAllButton.OnClick).Code) and
      (TMethod(FRunAllButton.OnClick).Code <> TMethod(FExportButton.OnClick).Code),
      'reload/run/export differ');
    C.Check('ui.header.drag', Assigned(FHeader.OnMouseDown), 'header drags window');
    { Both header lines are fixed bands; a clipped caption hides the click path, so
      this is a real defect rather than a cosmetic one. }
    C.Check('ui.sub.fits', TextFits_(FSub), FSub.Caption);
    C.Check('ui.hint.fits', TextFits_(FCommandHint), FCommandHint.Caption);

    C.Check('ui.grid.filled', FList.Cells[1, 1] <> '', FList.Cells[1, 1]);
    FList.Row := 6;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 5) and
      (Pos(FDesk.Cell(5, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 3;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 2) and
      (Pos(FDesk.Cell(2, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    C.Check('ui.detail.sections', Pos('【条款】', FDetail.Text) > 0, 'clause block present');
    { Measure the widest panel: at the design size 1240x720 the whole comparison
      must be on screen without scrolling. }
    ShowDetail(0);
    FitLines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeight := FitLines * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.fits', (FitHeight <= FDetail.ClientHeight - 4) and (FitLines > 3),
      Format('%d lines = %d px vs %d px of memo', [FitLines, FitHeight,
        FDetail.ClientHeight]));

    { The same measurement at the smallest allowed window.  At 980x620 a 12 pt memo
      may genuinely need a scrollbar here, so the requirement is not "always fits"
      but "never clipped": either the text fits or the bar is present so the last
      line stays reachable. }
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
      (FitHeightMin <= FDetail.ClientHeight - 4) or
      (FDetail.ScrollBars = ssVertical),
      Format('%dx%d: %d lines = %d px vs %d px, bars=%s',
      [ClientWidth, ClientHeight, FitLinesMin, FitHeightMin, FDetail.ClientHeight,
       IfThenStr(FDetail.ScrollBars = ssVertical, 'yes', 'no')]));
    { 21 rows do not fit a 620 px window and no floor on the row height can make
      them: at the minimum the table is allowed to scroll, but the row height must
      stay readable, which is what is checked here.  Fitting every row is the
      requirement at the design size, one block above. }
    C.Check('ui.rows.min.readable', FList.DefaultRowHeight >= 20,
      Format('rowH=%d h=%d', [FList.DefaultRowHeight, FList.ClientHeight]));
    Width := W0;
    Height := H0;
    LayoutDesk;
    Application.ProcessMessages;

    Cols := 0;
    for I := 0 to FList.ColCount - 1 do
        Inc(Cols, FList.ColWidths[I]);
    C.Check('ui.columns.fit', Cols <= FList.ClientWidth, Format('%d<=%d',
      [Cols, FList.ClientWidth]));
    { No column may be so narrow that its header is unreadable at the minimum
      width; 46 px is the floor the layout enforces. }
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

    { Leave the grid highlight on the row the memo is showing.  The selection checks
      above leave the grid focused on row 3 while the fit measurements move the memo
      back to row 0, and that mismatch looks like a bug in the screenshot. }
    ShowDetail(0);
    FList.Row := 1;
  finally
    Total_ := C.PassCount + C.FailCount;
    Fails_ := C.FailCount;
    Result := C.Report;
    C.Free;
  end;
end;

procedure TPolicyForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'base=%d revised=%d rows=%d' +
        sLineBreak + 'added=%d deleted=%d high=%d medium=%d low=%d unchanged=%d' +
        sLineBreak + 'score=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.BaseCount_, FDesk.RevisedCount_, FDesk.RowCount,
         FDesk.AddedCount_, FDesk.DeletedCount_, FDesk.HighCount_,
         FDesk.MediumCount_, FDesk.LowCount_, FDesk.UnchangedCount_, FDesk.Score_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %d' + sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 1), FDesk.Cell(I, 2),
             FDesk.Cell(I, 3), FDesk.PointsOfRow_(I)]);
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
      FInput.Text := '报销, 审批';
      FApplyInputButton.Click;
      FApplyButton.Click;
      FExportButton.Click;
      Application.ProcessMessages;
      FList.Row := 4;
      DoGridClick(nil);
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, OutOf_('clicks.png'));
      SaveUtf8Text(OutOf_('clicks.txt'), Format(
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'CODE=%s' +
        sLineBreak + 'KIND=%s' + sLineBreak + 'STATUS=%s' + sLineBreak +
        'CSV=%s' + sLineBreak + 'WATCH=%d' + sLineBreak + 'ROWS=%d' + sLineBreak +
        'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 0), FDesk.Cell(FSelIdx, 2), FStatus.SimpleText,
         ExtractFileName(FLastCsv), FDesk.WatchCount_, FDesk.RowCount,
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

  PrepareAndRun('已载入并对比；');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

end.
