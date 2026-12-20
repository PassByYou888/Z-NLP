unit _514_TuneForm;

{
  Demo 514 - 阈值试验台 (new word threshold bench), LCL edition.

  The window is the 513 shell with the knobs pulled out: three horizontal
  sliders on the left, the candidate table on the right, four KPI cards that
  carry the delta against the previous run, and a diff chip per row so the
  operator can see which words exist only because cohesion was loosened.

  Every control and caption comes from _514_TuneForm.lfm; this unit fills in
  data (column geometry, slider ranges, card text) and the two painted areas
  (the table header and the chip cells).

  Modes: --selftest, --clicks, --bench=F,P,E, --shot=<file>, or nothing at all
  for the normal message loop.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids, Dialogs,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.NewWord,
  _514_TuneCore, NLPDemo.Kit;

const
  // A window without a title bar still has to be movable: the header starts a
  // normal OS move, which is what Windows does when the caption is grabbed.
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TTuneForm = class(TForm)
  published
    // Every control and every event named in the .lfm has to be published, or
    // the streamer rejects the property while loading.
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FApplyButton: TButton;
    FBaseButton: TButton;
    FCsvButton: TButton;
    FRunButton: TButton;
    FHintLabel: TLabel;
    FBarRight: TLabel;

    FKpiCands: TPanel;
    FCandsCap: TLabel;
    FCandsVal: TLabel;
    FCandsSub: TLabel;
    FKpiNew: TPanel;
    FNewCap: TLabel;
    FNewVal: TLabel;
    FNewSub: TLabel;
    FKpiP: TPanel;
    FPCap: TLabel;
    FPVal: TLabel;
    FPSub: TLabel;
    FKpiR: TPanel;
    FRCap: TLabel;
    FRVal: TLabel;
    FRSub: TLabel;

    FKnobCard: TPanel;
    FKnobTitle: TLabel;
    FFreqTitle: TLabel;
    FFreqValue: TLabel;
    FFreqSlider: TScrollBar;
    FPmiTitle: TLabel;
    FPmiValue: TLabel;
    FPmiSlider: TScrollBar;
    FEntTitle: TLabel;
    FEntValue: TLabel;
    FEntSlider: TScrollBar;
    FKnobHint: TLabel;

    FHelpCard: TPanel;
    FHelpTitle: TLabel;
    FHelpText: TMemo;

    FTableCard: TPanel;
    FGridTitle: TLabel;
    FHeadBox: TPaintBox;
    FGrid: TStringGrid;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoApplyClick(Sender: TObject);
    procedure DoBaseClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoSliderChange(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FCore: TTuneCore;
    FReport: string;
    FLastCsv: string;
    FGridRow: Integer;

    procedure BuildUI;
    procedure ApplyGridLayout;
    procedure PaintHead_(cv: TCanvas; const AW, AH: Integer);
    procedure SetStatus(const Text_: string);
    function Freq_: Integer;
    function Pmi_: Double;
    function Ent_: Double;
    procedure ApplyKnobs;
    procedure SyncKnobText;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    function RunSelfTest: Integer;
    function OutputPath(const FileName: string): string;
    function SaveGridShot(const FileName: string): Boolean;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  TuneForm: TTuneForm;

implementation

{$R *.lfm}

const
  // The palette, kept in one place so the window cannot drift into grey.
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_ACCENT2 = TColor($007A4600);
  C_GREEN = TColor($00006000);
  C_GREENBG = TColor($00E8F5E8);
  C_RED = TColor($000000A0);
  C_AMBER = TColor($00005080);
  C_AMBERBG = TColor($00DCF3FF);
  C_ACCENT_ROW = TColor($00EAF3FB);   // very light blue for the selected row

  C_FREQ_MIN = 4;
  C_FREQ_MAX = 30;
  C_PMI_MIN = 20;      // 2.0 bits, stored as tenths
  C_PMI_MAX = 60;      // 6.0 bits
  C_ENT_MIN = 5;       // 0.5 bits
  C_ENT_MAX = 30;      // 3.0 bits

  ColNo = 0;
  ColWord = 1;
  ColScore = 2;
  ColFreq = 3;
  ColPmi = 4;
  ColChange = 5;
  ColVerdict = 6;

{ UTF-8 bytes -> UTF-16 and back; the window shows text, the model speaks
  WideString, and the two never mix through the ambient code page. }
function WideOf_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

function Utf8Of_(const W: USystemString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(W);
  tmp := '';
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

{ One KPI card is three labels and every card is filled the same way. }
procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TTuneForm.Create(AOwner: TComponent);
begin
  // inherited Create streams the layout out of _514_TuneForm.lfm.
  inherited Create(AOwner);
  FCore := TTuneCore.Create;
  FReport := '';
  FGridRow := 0;
  Caption := 'NLP 514 阈值试验台';
  Application.Title := Caption;
end;

function TTuneForm.OutputPath(const FileName: string): string;
begin
  Result := ExeSideFile(FileName);
  ForceDirectories(FCore.OutputDir_);
end;

procedure TTuneForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
  Application.ProcessMessages;
end;

procedure TTuneForm.BuildUI;
begin
  // Data only: geometry, captions and event links live in the .lfm.  What is
  // left here is what a .lfm cannot carry - slider ranges, column widths and
  // the text of the four cards.
  FFreqSlider.Min := C_FREQ_MIN;
  FFreqSlider.Max := C_FREQ_MAX;
  FFreqSlider.Position := 8;
  FFreqSlider.Kind := sbHorizontal;
  FPmiSlider.Min := C_PMI_MIN;
  FPmiSlider.Max := C_PMI_MAX;
  FPmiSlider.Position := 30;
  FPmiSlider.Kind := sbHorizontal;
  FEntSlider.Min := C_ENT_MIN;
  FEntSlider.Max := C_ENT_MAX;
  FEntSlider.Position := 10;
  FEntSlider.Kind := sbHorizontal;

  // The header rows is painted by FHeadBox, so the grid itself has no fixed
  // row; a leftover fixed row would print the first candidate twice.
  FGrid.FixedRows := 0;

  ApplyGridLayout;

  SetCard_(FCandsCap, FCandsVal, FCandsSub, '候选词', '—', '语料 24 万字 · 词典只当尺子', C_ACCENT);
  SetCard_(FNewCap, FNewVal, FNewSub, '新词', '—', '词典里没有，值得人工看', C_AMBER);
  SetCard_(FPCap, FPVal, FPSub, '精确率', '—', '候选里被词典认得的比例', C_GREEN);
  SetCard_(FRCap, FRVal, FRSub, '召回率', '—', '高频词典词被找回来的比例', C_RED);

  SyncKnobText;
  // Three short paragraphs at 12pt; the card is 148 px tall, so anything longer
  // turns it into a scroll box and the third point never gets read.
  FHelpText.Lines.Clear;
  FHelpText.Lines.Add('三个旋钮分别卡频次、凝固度、自由度；候选数几乎只跟频次走。');
  FHelpText.Lines.Add('精确率 = 候选里被 76 万词表认得的比例；召回率 = 高频词典词被挖回来的比例。');
  FHelpText.Lines.Add('「本次」只跟上一版比，换一次参数就清零。');

  RefreshKpis;
  FillGrid;
  UpdateSummary;
  ActiveControl := nil;
end;

procedure TTuneForm.ApplyGridLayout;
begin
  // 764 px of columns in 800 px of grid: the vertical scrollbar takes about
  // 19 px, and a column that overflows makes LCL add a horizontal bar that
  // would cover the last row.
  FGrid.ColWidths[ColNo] := 48;
  FGrid.ColWidths[ColWord] := 296;
  FGrid.ColWidths[ColScore] := 76;
  FGrid.ColWidths[ColFreq] := 76;
  FGrid.ColWidths[ColPmi] := 96;
  FGrid.ColWidths[ColChange] := 88;
  FGrid.ColWidths[ColVerdict] := 84;
  FHeadBox.Invalidate;
end;

function TTuneForm.Freq_: Integer;
begin
  Result := FFreqSlider.Position;
end;

function TTuneForm.Pmi_: Double;
begin
  Result := FPmiSlider.Position / 10.0;
end;

function TTuneForm.Ent_: Double;
begin
  Result := FEntSlider.Position / 10.0;
end;

procedure TTuneForm.SyncKnobText;
begin
  FFreqValue.Caption := Format('≥ %d 次', [Freq_]);
  FPmiValue.Caption := Format('≥ %.1f', [Pmi_]);
  FEntValue.Caption := Format('≥ %.1f', [Ent_]);
end;

procedure TTuneForm.DoSliderChange(Sender: TObject);
begin
  SyncKnobText;
end;

procedure TTuneForm.ApplyKnobs;
begin
  SetStatus('正在按新阈值挖掘…');
  if not FCore.Run_(Freq_, Pmi_, Ent_) then
    begin
      SetStatus(FCore.ErrorText_);
      Exit;
    end;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('已完成 · %d ms', [FCore.Cur_.Ms]));
end;

procedure TTuneForm.RefreshKpis;
var
  S, P: TThreshStats;
  Note: string;
begin
  S := FCore.Cur_;
  if S.Runs = 0 then
    begin
      SetCard_(FCandsCap, FCandsVal, FCandsSub, '候选词', '—', '尚未应用阈值', C_ACCENT);
      SetCard_(FNewCap, FNewVal, FNewSub, '新词', '—', '尚未应用阈值', C_AMBER);
      SetCard_(FPCap, FPVal, FPSub, '精确率', '—', '尚未应用阈值', C_GREEN);
      SetCard_(FRCap, FRVal, FRSub, '召回率', '—', '尚未应用阈值', C_RED);
      Exit;
    end;
  P := FCore.Prev_;
  Note := Format('频次 ≥ %d · %d ms', [S.Freq, S.Ms]);
  if P.Runs > 0 then
    begin
      if S.Cands >= P.Cands then
          Note := Format('较上一版 +%d', [S.Cands - P.Cands])
      else
          Note := Format('较上一版 %d', [S.Cands - P.Cands]);
    end;
  SetCard_(FCandsCap, FCandsVal, FCandsSub, '候选词', IntToStr(S.Cands), Note, C_ACCENT);
  if P.Runs > 0 then
      SetCard_(FNewCap, FNewVal, FNewSub, '新词', IntToStr(S.NewWords),
        Format('新增 %d · 消失 %d', [FCore.DeltaNew_, FCore.DeltaGone_]), C_AMBER)
  else
      SetCard_(FNewCap, FNewVal, FNewSub, '新词', IntToStr(S.NewWords),
        '词典里没有，待人工看', C_AMBER);
  SetCard_(FPCap, FPVal, FPSub, '精确率', Format('%.1f%%', [S.P]),
    Format('%d / %d 命中', [S.Known, S.Cands]), C_GREEN);
  SetCard_(FRCap, FRVal, FRSub, '召回率', Format('%.1f%%', [S.R]),
    Format('F1 %.2f', [S.F1]), C_RED);
end;

procedure TTuneForm.FillGrid;
var
  I: Integer;
  It: TNewWordItem;
  Mark: string;
begin
  if FCore.Count_ = 0 then
    begin
      FGrid.RowCount := 1;
      FGrid.Cells[ColWord, 0] := '（该阈值下没有候选）';
      FGrid.Invalidate;
      Exit;
    end;
  FGrid.RowCount := FCore.Count_;
  for I := 0 to FCore.Count_ - 1 do
    begin
      It := FCore.Item_(I);
      FGrid.Cells[ColNo, I] := IntToStr(I + 1);
      FGrid.Cells[ColWord, I] := U8_(It.Word);
      FGrid.Cells[ColScore, I] := Format('%.0f', [It.Score]);
      FGrid.Cells[ColFreq, I] := IntToStr(It.Freq);
      FGrid.Cells[ColPmi, I] := Format('%.1f', [It.Pmi]);
      if FCore.ChangeOf_(I) = ckNew then
          Mark := '新增'
      else
          Mark := '保持';
      FGrid.Cells[ColChange, I] := Mark;
      if It.Known then
          FGrid.Cells[ColVerdict, I] := '词典'
      else
          FGrid.Cells[ColVerdict, I] := '新词';
    end;
  FGrid.Row := 0;
  FGridRow := 0;
  FGrid.Invalidate;
end;

procedure TTuneForm.UpdateSummary;
var
  S: TThreshStats;
begin
  S := FCore.Cur_;
  if S.Runs = 0 then
    begin
      FSummaryLabel.Caption := '尚未计算；拖动旋钮后点「应用阈值」。';
      Exit;
    end;
  FSummaryLabel.Caption := '汇总：' + FCore.Summary_;
end;

procedure TTuneForm.DoApplyClick(Sender: TObject);
begin
  ApplyKnobs;
end;

procedure TTuneForm.DoBaseClick(Sender: TObject);
begin
  FFreqSlider.Position := 8;
  FPmiSlider.Position := 30;
  FEntSlider.Position := 10;
  SyncKnobText;
  ApplyKnobs;
end;

procedure TTuneForm.DoExportClick(Sender: TObject);
begin
  if FCore.Cur_.Runs = 0 then
    begin
      SetStatus('先应用一次阈值再导出');
      Exit;
    end;
  if not FCore.ExportCsv_ then
    begin
      SetStatus('导出失败');
      Exit;
    end;
  FLastCsv := FCore.LastCsv_;
  SetStatus('已导出：' + ExtractFileName(FLastCsv));
end;

procedure TTuneForm.DoRunAllClick(Sender: TObject);
begin
  SetStatus('装载语料与词典…');
  if not FCore.Prepare_ then
    begin
      SetStatus(FCore.ErrorText_);
      Exit;
    end;
  ApplyKnobs;
  DoExportClick(Sender);
end;

procedure TTuneForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTuneForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the
    message loop holding a dead form, so Close looked like it did nothing; hide
    it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TTuneForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  FGridRow := Row;
end;

{ The table header is a paint box, not a fixed grid row: it keeps the header
  in one font and lets the columns line up with the grid exactly.  The same
  routine paints into the window and into the offscreen preview, so the two can
  never disagree about a column.

  Column bounds come from the grid's own CellRect, not from ColWidths: the grid
  insets its first cell by a pixel or two, and a header line that stops one
  pixel away from the cell border below reads as a broken table. }
procedure TTuneForm.PaintHead_(cv: TCanvas; const AW, AH: Integer);
var
  I, L, R, Th: Integer;
  cell: TRect;
  Head: array[0..6] of string;
begin
  Head[0] := '序号';
  Head[1] := '词';
  Head[2] := '得分';
  Head[3] := '频次';
  Head[4] := '凝固度';
  Head[5] := '本次';
  Head[6] := '判定';

  cv.Brush.Color := C_SOFT;
  cv.Brush.Style := bsSolid;
  cv.FillRect(0, 0, AW, AH);
  cv.Brush.Style := bsClear;
  cv.Font.Name := 'Microsoft YaHei UI';
  // 12pt, as in the Delphi source.  A 9pt bold header rendered the thin strokes
  // of 凝 as near-white on the light band - the glyph looked cut although the
  // font was fine (Temp\smoke\probe514 proved that at 9/10/12/14pt).
  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  cv.Font.Color := C_SLATE;
  Th := cv.TextHeight('凝固度');

  for I := 0 to 6 do
    begin
      cell := FGrid.CellRect(I, 0);
      L := cell.Left;
      R := cell.Right;
      if I > 0 then
        begin
          cv.Pen.Color := C_LINE;
          cv.MoveTo(L, 4);
          cv.LineTo(L, AH - 4);
        end;
      cv.TextRect(Rect(L, 0, R, AH), L + ((R - L) - cv.TextWidth(Head[I])) div 2,
        (AH - Th) div 2 + 1, Head[I]);
    end;

  cv.Pen.Color := C_LINE;
  cv.MoveTo(0, AH - 1);
  cv.LineTo(AW, AH - 1);
end;

procedure TTuneForm.DoHeadPaint(Sender: TObject);
begin
  PaintHead_(FHeadBox.Canvas, FHeadBox.Width, FHeadBox.Height);
end;

procedure TTuneForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  g: TStringGrid;
  cv: TCanvas;
  s: string;
  bg, fg: TColor;
  r, chip: TRect;
begin
  g := Sender as TStringGrid;
  cv := g.Canvas;
  s := g.Cells[ACol, ARow];
  bg := clWhite;
  fg := C_INK;
  if gdSelected in State then
      bg := C_ACCENT_ROW;

  cv.Brush.Style := bsSolid;
  cv.Brush.Color := bg;
  cv.FillRect(Rect);
  cv.Pen.Color := C_LINE;
  cv.Pen.Style := psSolid;
  cv.MoveTo(Rect.Left, Rect.Bottom - 1);
  cv.LineTo(Rect.Right, Rect.Bottom - 1);
  cv.MoveTo(Rect.Right - 1, Rect.Top);
  cv.LineTo(Rect.Right - 1, Rect.Bottom);
  cv.Brush.Style := bsClear;
  cv.Font.Assign(g.Font);
  cv.Font.Color := fg;
  cv.Font.Style := [];

  if ACol >= ColChange then
    begin
      chip := Rect;
      InflateRect(chip, -8, -5);
      cv.Brush.Style := bsSolid;
      if (ACol = ColChange) and (s = '新增') then
        begin
          cv.Brush.Color := C_AMBERBG;
          cv.Font.Color := C_AMBER;
        end
      else if ACol = ColChange then
        begin
          cv.Brush.Color := C_SOFT;
          cv.Font.Color := C_MUTED;
        end
      else if s = '词典' then
        begin
          cv.Brush.Color := C_GREENBG;
          cv.Font.Color := C_GREEN;
        end
      else
        begin
          cv.Brush.Color := C_AMBERBG;
          cv.Font.Color := C_AMBER;
        end;
      cv.Pen.Style := psClear;
      cv.RoundRect(chip.Left, chip.Top, chip.Right, chip.Bottom, 12, 12);
      cv.Pen.Style := psSolid;
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      // TextRect clips at the rectangle, so a chip label cannot spill into the
      // neighbouring cell.
      cv.TextRect(chip, chip.Left + ((chip.Right - chip.Left) - cv.TextWidth(s)) div 2,
        chip.Top + ((chip.Bottom - chip.Top) - cv.TextHeight(s)) div 2, s);
      Exit;
    end;

  r := Rect;
  InflateRect(r, -8, 0);
  cv.TextRect(Rect, r.Left + ((r.Right - r.Left) - cv.TextWidth(s)) div 2,
    r.Top + ((r.Bottom - r.Top) - cv.TextHeight(s)) div 2, s);
end;

{ Dragging: the window has a normal title bar, but the header strip is what a
  reader grabs, so it starts the same OS move the caption would. }
procedure TTuneForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TTuneForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoApplyClick(Sender)
  else if Key = VK_F7 then
      DoRunAllClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

{ The sweep is the demo: every assertion below is a property of the miner that
  a reader can check by moving one slider by hand. }
function TTuneForm.RunSelfTest: Integer;
var
  Base, Loose, Tight: TThreshStats;
  PrevCands: TThreshStats;
  DeltaCheck: Integer;
  Ok: Boolean;
  Checks: TPortChecks;
  Cnt: Integer;
  Lines: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Prepare_, 'corpus + lexicon loaded');
    if FCore.Prepared_ then
      begin
        Checks.Check('base', FCore.Run_(8, 3.0, 1.0),
          'freq 8 / cohesion 3.0 / freedom 1.0');
        Base := FCore.Cur_;
        Checks.Check('base-range', (Base.Cands > 1000) and (Base.Cands < 4000),
          Format('cands=%d P=%.1f R=%.1f F1=%.2f ms=%d',
            [Base.Cands, Base.P, Base.R, Base.F1, Base.Ms]));

        PrevCands := FCore.Cur_;
        // Run_ first, into a variable: FPC evaluates arguments right to left, so
        // a Format(...) argument reading FCore.Cur_ would be captured *before*
        // the run and the report would print the previous run's numbers.
        Ok := FCore.Run_(4, 3.0, 1.0);
        Loose := FCore.Cur_;
        Checks.Check('looser-freq', Ok and (Loose.Cands > Base.Cands),
          Format('freq 4 -> %d > %d', [Loose.Cands, Base.Cands]));

        DeltaCheck := (Loose.Cands - PrevCands.Cands) -
          (FCore.DeltaNew_ - FCore.DeltaGone_);
        Checks.Check('diff-math', DeltaCheck = 0,
          Format('+%d / -%d matches cands %d -> %d',
            [FCore.DeltaNew_, FCore.DeltaGone_, PrevCands.Cands, Loose.Cands]));

        Ok := FCore.Run_(16, 3.0, 1.0);
        Tight := FCore.Cur_;
        Checks.Check('tighter-freq', Ok and (Tight.Cands < Base.Cands),
          Format('freq 16 -> %d < %d', [Tight.Cands, Base.Cands]));

        Ok := FCore.Run_(8, 4.5, 1.5);
        Tight := FCore.Cur_;
        Checks.Check('tighter-cohesion', Ok and (Tight.Cands < Base.Cands),
          Format('cohesion 4.5 / freedom 1.5 -> %d < %d',
            [Tight.Cands, Base.Cands]));

        FCore.Run_(8, 3.0, 1.0);
        Tight := FCore.Cur_;
        Checks.Check('precision-range', (Tight.P > 60) and (Tight.P < 95),
          Format('P=%.1f', [Tight.P]));
        Checks.Check('f1-range', (Tight.F1 > 55) and (Tight.F1 < 88),
          Format('F1=%.2f R=%.1f', [Tight.F1, Tight.R]));

        Checks.Check('export', FCore.ExportCsv_, 'csv written');
        FLastCsv := FCore.LastCsv_;
        Cnt := 0;
        Lines := TStringList.Create;
        try
          if FileExists(FLastCsv) then
            begin
              Lines.LoadFromFile(FLastCsv, TEncoding.UTF8);
              Cnt := Lines.Count;
            end;
        finally
          Lines.Free;
        end;
        Checks.Check('csv-rows', Cnt = FCore.Count_ + 1,
          Format('%d rows for %d words', [Cnt, FCore.Count_]));

        Checks.Check('summary', Pos('F1', FCore.Summary_) > 0, FCore.Summary_);
      end;

    // The header must be wired for dragging; the drag itself is the OS move, so
    // this asserts the handler exists rather than simulating a mouse capture.
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    RefreshKpis;
    BuildUI;
    UpdateSummary;
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

{ The preview is the table alone: it is what a reader compares between two
  working points.  PaintTo draws the live control offscreen, so no screen grab
  and no window focus. }
function TTuneForm.SaveGridShot(const FileName: string): Boolean;
var
  Bmp: TBitmap;
begin
  Result := False;
  if FileName = '' then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Width := FGrid.Width;
    Bmp.Height := FGrid.Height;
    Bmp.Canvas.Brush.Color := clWhite;
    Bmp.Canvas.FillRect(0, 0, Bmp.Width, Bmp.Height);
    // TPaintBox is a graphic control and has no PaintTo, so the header goes
    // through the shared routine; the grid is a windowed control and paints
    // itself into the bitmap.
    PaintHead_(Bmp.Canvas, Bmp.Width, FHeadBox.Height);
    FGrid.PaintTo(Bmp.Canvas.Handle, 0, FHeadBox.Height);    Result := SaveBitmapPng(Bmp, FileName);
  finally
    Bmp.Free;
  end;
end;

procedure TTuneForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg, BenchArg: string;
  FailCount: Integer;
  Lines: TStringList;
  Parts: TStringList;
begin
  if HasArg('--selftest') then
    begin
      ReportFile := OutputPath('selftest.txt');
      UiFile := OutputPath('screen.png');
      PreviewFile := OutputPath('preview.png');
      Show;
      Application.ProcessMessages;
      ApplyGridLayout;
      FailCount := RunSelfTest;
      Application.ProcessMessages;
      Sleep(150);
      if not SaveGridShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);
      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('cands=%d P=%.1f R=%.1f F1=%.2f ms=%d',
          [FCore.Cur_.Cands, FCore.Cur_.P, FCore.Cur_.R, FCore.Cur_.F1,
           FCore.Cur_.Ms]));
        Lines.Add('summary=' + FCore.Summary_);
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add(Format('ui-metrics row=%d head=%d grid=%d card=%d',
          [FGrid.DefaultRowHeight, FHeadBox.Height, FGrid.Height,
           FTableCard.Height]));
        Lines.Add('TOTAL_FAIL=' + IntToStr(FailCount));
        if FailCount > 0 then
            Lines.Add('result=FAIL')
        else
            Lines.Add('result=PASS');
        SaveUtf8Text(ReportFile, Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(Ord(FailCount > 0));
    end;

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      ApplyGridLayout;
      FCore.Prepare_;
      FApplyButton.Click;
      FBaseButton.Click;
      FCsvButton.Click;
      FRunButton.Click;
      // beyond the four buttons: move the knobs by hand, then apply again
      FFreqSlider.Position := 12;
      FPmiSlider.Position := 40;
      FEntSlider.Position := 12;
      SyncKnobText;
      FApplyButton.Click;
      DoExportClick(nil);
      Application.ProcessMessages;
      Sleep(150);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=6');
        Lines.Add(Format('KNOBS=%d/%.1f/%.1f',
          [FCore.Cur_.Freq, FCore.Cur_.Pmi, FCore.Cur_.Ent]));
        Lines.Add(Format('CANDS=%d', [FCore.Cur_.Cands]));
        Lines.Add(Format('P=%.1f R=%.1f F1=%.2f', [FCore.Cur_.P, FCore.Cur_.R,
          FCore.Cur_.F1]));
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add(Format('rows=%d', [FGrid.RowCount]));
        Lines.Add('selected=' + IntToStr(FGridRow));
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  { --bench=F,P,E : measure one working point and write it.  Used to produce the
    cost table without a human at the sliders. }
  BenchArg := ArgValue('--bench=');
  if BenchArg <> '' then
    begin
      Parts := TStringList.Create;
      try
        Parts.Delimiter := ',';
        Parts.DelimitedText := BenchArg;
        if Parts.Count >= 3 then
          begin
            if not FCore.Prepare_ then
              begin
                SaveUtf8Text(OutputPath('bench.txt'),
                  'prepare failed: ' + FCore.ErrorText_ + sLineBreak);
                Halt(2);
              end;
            FCore.Run_(StrToIntDef(Parts[0], 8), StrToFloatDef(Parts[1], 3.0),
              StrToFloatDef(Parts[2], 1.0));
            SaveUtf8Text(OutputPath('bench.txt'), Format(
              'freq=%d pmi=%.1f ent=%.1f cands=%d known=%d new=%d p=%.1f r=%.1f f1=%.2f ms=%d' +
              sLineBreak, [FCore.Cur_.Freq, FCore.Cur_.Pmi, FCore.Cur_.Ent,
              FCore.Cur_.Cands, FCore.Cur_.Known, FCore.Cur_.NewWords,
              FCore.Cur_.P, FCore.Cur_.R, FCore.Cur_.F1, FCore.Cur_.Ms]));
            Halt(0);
          end;
      finally
        Parts.Free;
      end;
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      FCore.Prepare_;
      ApplyKnobs;
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  { Normal run: the window appears first, then the baseline runs, so a long
    corpus never looks like a frozen blank form. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在准备语料并按基线阈值挖掘，请稍候…');
  Application.ProcessMessages;
  if FCore.Prepare_ then
      ApplyKnobs;
  Application.Run;
end;

procedure TTuneForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  if not FCore.Prepare_ then
      SetStatus('语料不可用：' + FCore.ErrorText_);
  Execute;
end;

end.
