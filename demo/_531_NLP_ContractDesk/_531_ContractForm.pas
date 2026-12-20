{
  Demo 531 - contract clause audit desk, form.

  Five bands, all derived from ClientWidth/ClientHeight by LayoutDesk: header,
  command bar, the extra-clause box, the KPI strip, then the audit grid beside the
  evidence panel.  Nothing below the .lfm's design geometry is hard coded, so the
  desk stays whole from 980x620 up.

  The grid is a plain TStringGrid with six columns, one row per contract, worst
  score first.  The core owns every number and every sentence of evidence; this
  unit only moves pixels and forwards clicks.

  Command line
    --selftest   audit, check, capture, exit (exit code = number of failures)
    --clicks     press every button, pick a row, capture
    --resize     shrink to 980x620, capture (proves no column collapses)
    --shot=<f>   audit and capture to <f>
}

unit _531_ContractForm;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Dialogs, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env,
  _531_ContractCore, NLPDemo.Kit;

const
  { A left click on the header is handed to the OS as a caption drag, so the
    borderless desk still moves.  Same pair demo 529/530 use, kept local so no
    Windows unit is needed. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TContractForm = class(TForm)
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
    FDesk: TContractDesk;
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
    { Shows the memo scrollbar only when the evidence really overflows, measured
      with the bar's own width already reserved so the decision cannot oscillate. }
    procedure AdjustDetailScroll_;
    procedure PrepareAndRun(const Note_: string);
    function OutOf_(const Leaf: string): string;
  public
    procedure SetupDemo;
    function RunChecks(out Total_, Fails_: Integer): string;
  end;

var
  ContractForm: TContractForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises
  EResNotFound at startup. }
{$R *.lfm}

{ Fields written by the exporter are all quoted, so a comma inside a risk list is
  data, not a separator.  Counting commas blindly reports 14 fields for a perfect
  row, which is a bug in the checker rather than in the CSV. }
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
function TContractForm.OutOf_(const Leaf: string): string;
begin
  Result := ExeSideFile(Leaf);
end;

procedure TContractForm.DoFormCreate(Sender: TObject);
begin
  inherited;
  FDesk := TContractDesk.Create;
  FSelIdx := 0;
  FLastCsv := '';
  FLoaded := False;
  FLaying := False;

  Color := C_SOFT;
  DoubleBuffered := True;
  KeyPreview := True;
  { Below this the sixth column stops being readable, so the desk refuses to get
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

  FDetail.Text := '尚未体检。点「运行体检」后选左侧任一份合同，右侧给出缺失条款与风险证据句。';

  { Readability first, geometry second: the palette walk can change a font, and a
    measured label width depends on it. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { After the metric pass, not before: FixLabelMetrics re-enables AutoSize, and an
    auto-sized hint ignores the band width LayoutDesk assigns it. }
  FCommandHint.AutoSize := False;
  LayoutDesk;
  ActiveControl := nil;
  SetStatus('就绪：点「运行体检」统一检查八份合同。');
end;

procedure TContractForm.DoFormResize(Sender: TObject);
begin
  LayoutDesk;
end;

{ One layout for design time, resizing and the self test.  Six band heights and
  two card widths, everything else follows, so no control can escape its band. }
procedure TContractForm.LayoutDesk;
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

    { Split: the evidence panel keeps a readable 340 px, the table takes the rest,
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

    { Row height follows the space the card actually has: eight contracts must all
      be visible without scrolling at 1240x720 and still fit at 980x620, so the
      height is solved, not fixed.  Bounded to a readable 22..34 px. }
    RowH := 28;
    if FDesk.RowCount > 0 then
      begin
        RowH := (FList.ClientHeight - 30) div FDesk.RowCount;
        if RowH > 34 then
            RowH := 34;
        if RowH < 22 then
            RowH := 22;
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

function TContractForm.KpiCard_(const I: Integer): TPanel;
begin
  case I of
    0: Result := FKpiCard0;
    1: Result := FKpiCard1;
    2: Result := FKpiCard2;
  else
    Result := FKpiCard3;
  end;
end;

function TContractForm.KpiVal_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiVal0;
    1: Result := FKpiVal1;
    2: Result := FKpiVal2;
  else
    Result := FKpiVal3;
  end;
end;

function TContractForm.KpiNote_(const I: Integer): TLabel;
begin
  case I of
    0: Result := FKpiNote0;
    1: Result := FKpiNote1;
    2: Result := FKpiNote2;
  else
    Result := FKpiNote3;
  end;
end;

procedure TContractForm.RefreshKpis;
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

procedure TContractForm.RefreshHeader;
begin
  if not FDesk.Ready_ then
    begin
      FHeaderStat.Caption := '未载入数据';
      Exit;
    end;
  FHeaderStat.Caption := Format('%d 份合同 · 必备 %d 类 · 高风险 %d · 风险点 %d',
    [FDesk.RowCount, FDesk.ReqTerms, FDesk.HighCount_, FDesk.RiskTotal_]);
end;

procedure TContractForm.RefreshGrid;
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
      FDetail.Text := '目录里没有可体检的合同。';
end;

procedure TContractForm.ShowDetail(const Row: Integer);
begin
  if (Row < 0) or (Row >= FDesk.RowCount) then
      Exit;
  FSelIdx := Row;
  FDetail.Text := FDesk.Detail(Row);
  FDetail.SelStart := 0;
  FDetail.SelLength := 0;
  AdjustDetailScroll_;
  SetStatus(Format('第 %d / %d 份 · %s · %s', [Row + 1, FDesk.RowCount,
    FDesk.Cell(Row, 0), FDesk.Cell(Row, 5)]));
end;

procedure TContractForm.SetStatus(const Text_: string);
begin
  SetStatusText(FStatus, Text_);
end;

procedure TContractForm.AdjustDetailScroll_;
var
  Lines, Need: Integer;
begin
  if (FDetail = nil) or (FDetail.Text = '') then
      Exit;
  Lines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8 - 18);
  Need := Lines * CanvasTextHeight_(FDetail.Font);
  { Fits even with a bar's width reserved -> no bar at all, which is the clean
    look; otherwise keep it, because the evidence must stay reachable. }
  if Need <= FDetail.ClientHeight - 4 then
      FDetail.ScrollBars := ssNone
  else
      FDetail.ScrollBars := ssVertical;
end;

procedure TContractForm.PrepareAndRun(const Note_: string);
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
    'SOURCE=%s' + sLineBreak + 'CONTRACTS=%d' + sLineBreak + 'REQUIRED=%d' +
    sLineBreak + 'HIGH=%d' + sLineBreak + 'MISSING=%d' + sLineBreak +
    'RISK_POINTS=%d' + sLineBreak + 'MAX=%d' + sLineBreak + 'SCAN_RETRIES=%d' +
    sLineBreak,
    [FDesk.SourceName_, FDesk.RowCount, FDesk.ReqTerms, FDesk.HighCount_,
     FDesk.MissingTotal_, FDesk.RiskTotal_, FDesk.MaxScore_, FDesk.ScanRetries_]));
  SetStatus(Note_ + Format('%d 份，高风险 %d，缺失条款 %d，风险点 %d', [FDesk.RowCount,
    FDesk.HighCount_, FDesk.MissingTotal_, FDesk.RiskTotal_]));
end;

procedure TContractForm.DoReloadClick(Sender: TObject);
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
  SetStatus('已重新载入并重新体检。');
end;

procedure TContractForm.DoRunAllClick(Sender: TObject);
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
  SetStatus(Format('体检完成：%d 份，高风险 %d，缺失 %d 项，风险点 %d', [FDesk.RowCount,
    FDesk.HighCount_, FDesk.MissingTotal_, FDesk.RiskTotal_]));
end;

procedure TContractForm.DoOpenClick(Sender: TObject);
var
  D: TOpenDialog;
begin
  D := TOpenDialog.Create(nil);
  try
    D.Title := '选择一份合同文本（合同编号 / 甲方 / 乙方 / 标题 / 正文）';
    D.Filter := 'Contract text (*.txt)|*.txt|All files (*.*)|*.*';
    D.InitialDir := FDesk.SourceDir_;
    if D.Execute then
      begin
        if FDesk.LoadContractFile(D.FileName) then
          begin
            FDesk.Run_;
            RefreshHeader;
            RefreshKpis;
            RefreshGrid;
            LayoutDesk;
            SetStatus('已载入单份合同 ' + ExtractFileName(D.FileName));
          end
        else
            SetStatus('载入失败：' + FDesk.Error_);
      end;
  finally
    D.Free;
  end;
end;

procedure TContractForm.DoApplyClick(Sender: TObject);
begin
  if Trim(FInput.Text) = '' then
    begin
      SetStatus('追加条款为空，保留八类必备条款。');
      Exit;
    end;
  if not FDesk.Ready_ then
    begin
      SetStatus('未载入数据。');
      Exit;
    end;
  { Extending the required list and rescoring is the point of this band: the same
    eight contracts against a stricter checklist. }
  FDesk.ProcessInput(FInput.Text);
  RefreshHeader;
  RefreshKpis;
  RefreshGrid;
  LayoutDesk;
  SetStatus(Format('已按自定义条款重算：必备 %d 类，高风险 %d', [FDesk.ReqTerms,
    FDesk.HighCount_]));
end;

procedure TContractForm.DoApplyInputClick(Sender: TObject);
begin
  DoApplyClick(Sender);
end;

procedure TContractForm.DoExportClick(Sender: TObject);
var
  Msg: string;
begin
  if FDesk.RowCount = 0 then
    begin
      SetStatus('没有可导出的行。');
      Exit;
    end;
  FLastCsv := OutOf_('contracts.csv');
  if FDesk.ExportCsv(FLastCsv, Msg) then
      SetStatus('已导出 ' + ExtractFileName(FLastCsv) + '（' + Msg + '）')
  else
      SetStatus('导出失败：' + Msg);
end;

procedure TContractForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TContractForm.DoGridClick(Sender: TObject);
begin
  if FList.Row >= 1 then
      ShowDetail(FList.Row - 1);
end;

procedure TContractForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  { The header is the drag handle, as in the original borderless desk. }
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TContractForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  SaveUtf8Text(OutOf_('exit.log'), Format('CLOSED selected=%d code=%s csv=%s' +
    sLineBreak, [FSelIdx, FDesk.Cell(FSelIdx, 0), ExtractFileName(FLastCsv)]));
end;

procedure TContractForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close;
end;

{ Reads the integer that follows Marker in Txt, -1 when the marker or the digits
  are missing.  Offsets in bytes are computed from Length(Marker), so a CJK marker
  such as 必备命中 needs no hand counted offset. }
function MarkerInt_(const Txt, Marker: string): Integer;
var
  P, Q: Integer;
begin
  Result := -1;
  P := Pos(Marker, Txt);
  if P = 0 then
      Exit;
  P := P + Length(Marker);
  Q := P;
  while (Q <= Length(Txt)) and (Txt[Q] >= '0') and (Txt[Q] <= '9') do
      Inc(Q);
  if Q = P then
      Exit;
  Result := StrToIntDef(Copy(Txt, P, Q - P), -1);
end;

{ Score prefix of the 风险分 column, as an integer; -1 when unparseable. }
function ScoreOfCell_(const S: string): Integer;
var
  P: Integer;
begin
  P := Pos(' ', S);
  if P > 1 then
      Result := StrToIntDef(Copy(S, 1, P - 1), -1)
  else
      Result := StrToIntDef(S, -1);
end;

function TContractForm.RunChecks(out Total_, Fails_: Integer): string;
var
  C: TPortChecks;
  I, K, Row, Prev, Cols, Lines, W0, H0, FitLines, FitHeight, FitLinesMin,
    FitHeightMin, SumMiss, SumRisk, V: Integer;
  Txt, Line1, Line2, Code: string;
  L: TStringList;
  SortOk, RangeOk, BandsOk, MissOk, HitOk, EscOk, DistOk: Boolean;
begin
  C := TPortChecks.Create;
  try
    C.Check('prepare', FDesk.Ready_ and FLoaded, FDesk.Error_);
    C.Check('title', FDesk.Title = '合同条款体检台', FDesk.Title);
    C.Check('contracts.eight', FDesk.RowCount = 8, IntToStr(FDesk.RowCount));
    C.Check('columns.six', FDesk.ColumnCount = 6, IntToStr(FDesk.ColumnCount));
    C.Check('required.eight.classes', FDesk.ReqTerms = 8, IntToStr(FDesk.ReqTerms));
    C.Check('kpi.four', FDesk.KpiCount = 4, IntToStr(FDesk.KpiCount));
    C.Check('kpi.high.two', FDesk.Kpi(1).Value = '2', FDesk.Kpi(1).Value);
    C.Check('kpi.missing.total', FDesk.Kpi(2).Value = '13', FDesk.Kpi(2).Value);
    C.Check('kpi.risk.total', FDesk.Kpi(3).Value = '15', FDesk.Kpi(3).Value);

    { The table is worst first; a tie breaks on the contract code, so this order
      is reproducible and the check can pin the neighbours. }
    SortOk := True;
    Prev := MaxInt;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        V := ScoreOfCell_(FDesk.Cell(I, 5));
        if (V < 0) or (V > Prev) then
            SortOk := False;
        Prev := V;
      end;
    C.Check('scores.sorted', SortOk, 'descending by risk score');

    RangeOk := True;
    BandsOk := True;
    MissOk := True;
    HitOk := True;
    SumMiss := 0;
    SumRisk := 0;
    for I := 0 to FDesk.RowCount - 1 do
      begin
        V := FDesk.ScoreOf_(I);
        if (V < 0) or (V > 100) then
            RangeOk := False;
        Txt := FDesk.Cell(I, 5);
        if (V >= 60) and (Pos('高', Txt) = 0) then
            BandsOk := False
        else if (V >= 30) and (V < 60) and (Pos('需复核', Txt) = 0) then
            BandsOk := False
        else if (V < 30) and (Pos('较低', Txt) = 0) then
            BandsOk := False;
        K := StrToIntDef(FDesk.Cell(I, 3), -1);
        if (K < 0) or (K > FDesk.ReqTerms) then
            MissOk := False;
        Inc(SumMiss, K);
        Inc(SumRisk, StrToIntDef(FDesk.Cell(I, 4), -1));
        { Hit + missing must add up to the required count for every row. }
        Txt := FDesk.Detail(I);
        V := MarkerInt_(Txt, '必备命中 ');
        if (V < 0) or (V + StrToIntDef(FDesk.Cell(I, 3), -1) <> FDesk.ReqTerms) then
            HitOk := False;
      end;
    C.Check('score.range', RangeOk, 'every score inside 0..100');
    C.Check('level.bands', BandsOk, 'threshold 60 / 30 respected per row');
    C.Check('missing.in.range', MissOk, 'no row misses more clauses than exist');
    C.Check('hit.plus.missing', HitOk, 'hit + missing = required on every row');
    C.Check('missing.sum', SumMiss = 13, IntToStr(SumMiss));
    C.Check('risk.sum', SumRisk = 15, IntToStr(SumRisk));
    C.Check('max.score', FDesk.MaxScore_ = 79, IntToStr(FDesk.MaxScore_));

    DistOk := True;
    for I := 0 to FDesk.RowCount - 1 do
      for K := I + 1 to FDesk.RowCount - 1 do
        if FDesk.Cell(I, 0) = FDesk.Cell(K, 0) then
            DistOk := False;
    C.Check('codes.distinct', DistOk, 'eight contract codes, no duplicate');

    C.Check('top.code', FDesk.Cell(0, 0) = 'HT-2026-002', FDesk.Cell(0, 0));
    C.Check('top.level.high', Pos('高', FDesk.Cell(0, 5)) > 0, FDesk.Cell(0, 5));
    Txt := FDesk.Detail(0);
    C.Check('top.detail.sections', (Pos('【风险分】', Txt) > 0) and
      (Pos('【条款】', Txt) > 0) and (Pos('【关键词】', Txt) > 0), '');
    { The evidence sentence is the whole reason a human trusts the score: the top
      contract hits four rules and every one must quote a clause. }
    C.Check('top.risk.count', Pos('【风险】4 项', Txt) > 0, Copy(Txt, 1, 40));
    C.Check('top.risk.evidence', (Pos('单方解除权', Txt) > 0) and
      (Pos('责任无上限', Txt) > 0) and (Pos('：第', Txt) > 0), '');

    { HT-2026-004 misses nothing and hits two rules: 2 * 15 = 30, the 需复核 edge. }
    Row := FDesk.RowOfCode('HT-2026-004');
    C.Check('row.004.found', Row >= 0, IntToStr(Row));
    C.Check('row.004.score', FDesk.ScoreOf_(Row) = 30, IntToStr(FDesk.ScoreOf_(Row)));
    C.Check('row.004.clean.missing', FDesk.Cell(Row, 3) = '0', FDesk.Cell(Row, 3));
    { HT-2026-001 is the clean control: nothing missing, no risky clause. }
    Row := FDesk.RowOfCode('HT-2026-001');
    C.Check('row.001.zero', (Row >= 0) and (FDesk.ScoreOf_(Row) = 0),
      IntToStr(FDesk.ScoreOf_(Row)));
    C.Check('row.001.low', (Row >= 0) and (Pos('较低', FDesk.Cell(Row, 5)) > 0),
      FDesk.Cell(Row, 5));

    C.Check('bars.top.six', FDesk.BarCount = 6, IntToStr(FDesk.BarCount));

    FLastCsv := OutOf_('contracts.csv');
    Txt := '';
    C.Check('csv.write', FDesk.ExportCsv(FLastCsv, Txt) and FileExists(FLastCsv), Txt);
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Lines := L.Count;
      Line1 := L[0];
      Cols := CountCsvFields_(Line1);
      C.Check('csv.header.12', (Cols = 12) and (Pos('"合同编号"', Line1) = 1),
        IntToStr(Cols));
      C.Check('csv.rows.nine', Lines = 9, IntToStr(Lines));
      EscOk := True;
      for I := 1 to L.Count - 1 do
        if CountCsvFields_(L[I]) <> 12 then
            EscOk := False;
      C.Check('csv.fields.12.every.row', EscOk, 'no stray delimiter from escaping');
      C.Check('csv.order.matches.grid', Pos('"' + FDesk.Cell(0, 0) + '"', L[1]) > 0, L[1]);
    finally
      L.Free;
    end;

    { Determinism: a second pass over the same data must reproduce the table. }
    FDesk.Run_;
    Line1 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line1 := Line1 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 5) + ';';
    FDesk.Run_;
    Line2 := '';
    for I := 0 to FDesk.RowCount - 1 do
        Line2 := Line2 + FDesk.Cell(I, 0) + '=' + FDesk.Cell(I, 5) + ';';
    C.Check('deterministic', Line1 = Line2, 'two runs agree');

    { Custom clauses: adding 保密 and 知识产权 makes ten required classes, so every
      contract that lacks them climbs by two steps and the top score follows. }
    FDesk.ProcessInput('保密, 知识产权');
    C.Check('custom.required.ten', FDesk.ReqTerms = 10, IntToStr(FDesk.ReqTerms));
    C.Check('custom.rows.stable', FDesk.RowCount = 8, IntToStr(FDesk.RowCount));
    C.Check('custom.max.rises', FDesk.MaxScore_ = 91, IntToStr(FDesk.MaxScore_));
    { HT-2026-002 has no confidentiality or IP clause, so the two extra classes
      land in its missing list and its score climbs to the capped top. }
    Txt := FDesk.Detail(FDesk.RowOfCode('HT-2026-002'));
    C.Check('custom.detail.two.missing', Pos('保密、知识产权', Txt) > 0,
      Copy(Txt, 1, 60));
    C.Check('custom.top.capped', FDesk.ScoreOf_(0) = 91, IntToStr(FDesk.ScoreOf_(0)));
    FDesk.LoadDefault;
    FDesk.Run_;
    C.Check('reload.restores.eight', FDesk.ReqTerms = 8, IntToStr(FDesk.ReqTerms));
    RefreshHeader;
    RefreshKpis;
    RefreshGrid;
    LayoutDesk;

    C.Check('ui.grid.rows', FList.RowCount = FDesk.RowCount + 1,
      Format('%d vs %d', [FList.RowCount, FDesk.RowCount]));
    { Eight contracts and no scroll: the row height is solved from the card height,
      so this must hold at the design size as well as at the minimum. }
    C.Check('ui.rows.fit.height',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
      Format('%d*%d+30 <= %d', [FDesk.RowCount, FList.DefaultRowHeight,
        FList.ClientHeight]));
    C.Check('ui.grid.header', FList.Cells[5, 0] = '风险分', FList.Cells[5, 0]);
    C.Check('ui.kpi.labels', (KpiVal_(0).Caption <> '') and (KpiNote_(0).Caption <> ''),
      KpiVal_(0).Caption);
    C.Check('ui.kpi.detail.rows', Pos(IntToStr(FDesk.RowCount), KpiVal_(0).Caption) > 0,
      KpiVal_(0).Caption);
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
    FList.Row := 5;
    DoGridClick(nil);
    C.Check('ui.select.moves.detail', (FSelIdx = 4) and
      (Pos(FDesk.Cell(4, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));
    FList.Row := 3;
    DoGridClick(nil);
    C.Check('ui.select.second', (FSelIdx = 2) and
      (Pos(FDesk.Cell(2, 0), FDetail.Text) > 0), Format('sel=%d', [FSelIdx]));

    C.Check('ui.memo.readonly', FDetail.ReadOnly and FDetail.WordWrap, 'wrapped, read only');
    C.Check('ui.detail.sections', Pos('【合同】', FDetail.Text) > 0, 'contract block present');
    { Measure the widest panel: the worst contract carries four risk sentences, and
      at the design size 1240x720 all of them plus the keyword line must be on
      screen without scrolling. }
    ShowDetail(0);
    FitLines := WrappedLineCount_(FDetail.Font, FDetail.Text, FDetail.ClientWidth - 8);
    FitHeight := FitLines * CanvasTextHeight_(FDetail.Font);
    C.Check('ui.detail.fits', (FitHeight <= FDetail.ClientHeight - 4) and (FitLines > 3),
      Format('%d lines = %d px vs %d px of memo', [FitLines, FitHeight,
        FDetail.ClientHeight]));

    { The same measurement at the smallest allowed window, on the widest possible
      evidence block (the worst contract, four risks).  At 980x620 a 12 pt memo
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
    C.Check('ui.rows.fit.min',
      (FDesk.RowCount * FList.DefaultRowHeight + 30) <= FList.ClientHeight + 2,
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

procedure TContractForm.SetupDemo;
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
      Dump := Format('source=%s' + sLineBreak + 'contracts=%d required=%d' +
        sLineBreak + 'high=%d missing=%d riskpoints=%d max=%d' + sLineBreak,
        [FDesk.SourceName_, FDesk.RowCount, FDesk.ReqTerms, FDesk.HighCount_,
         FDesk.MissingTotal_, FDesk.RiskTotal_, FDesk.MaxScore_]);
      for I := 0 to FDesk.RowCount - 1 do
          Dump := Dump + Format('r%d %s %s %s %s %s' + sLineBreak,
            [I + 1, FDesk.Cell(I, 0), FDesk.Cell(I, 2), FDesk.Cell(I, 3),
             FDesk.Cell(I, 4), FDesk.Cell(I, 5)]);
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
      FInput.Text := '保密, 知识产权';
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
        'CLICKS=7' + sLineBreak + 'SELECTED=%d' + sLineBreak + 'CODE=%s' +
        sLineBreak + 'SCORE=%s' + sLineBreak + 'STATUS=%s' + sLineBreak +
        'CSV=%s' + sLineBreak + 'REQUIRED=%d' + sLineBreak + 'HEADER=%s' + sLineBreak,
        [FSelIdx, FDesk.Cell(FSelIdx, 0), FDesk.Cell(FSelIdx, 5), FStatus.SimpleText,
         ExtractFileName(FLastCsv), FDesk.ReqTerms, FHeaderStat.Caption]));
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

  PrepareAndRun('已载入并体检；');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

end.
