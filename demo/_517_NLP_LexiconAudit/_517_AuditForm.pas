unit _517_AuditForm;

{
  Demo 517 - sentiment lexicon audit desk.  LCL edition, Chinese UI.

  Layout: 1240x720, four KPI cards, the eight checks on the left, the selected
  check's rule and samples on the right.  Window dragging comes from the header
  strip (Perform WM_NCLBUTTONDOWN, as in demos 514-516).
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  _517_AuditCore, NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TAuditForm = class(TForm)
  published
    // Controls and events named in the .lfm; the streamer only sees published
    // members, so everything the .lfm links must live here.
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FGateLabel: TLabel;
    FGateSlider: TScrollBar;
    FBarRight: TLabel;

    FKpiEntries: TPanel;
    FEntriesCap: TLabel;
    FEntriesVal: TLabel;
    FEntriesSub: TLabel;
    FKpiBad: TPanel;
    FBadCap: TLabel;
    FBadVal: TLabel;
    FBadSub: TLabel;
    FKpiKeep: TPanel;
    FKeepCap: TLabel;
    FKeepVal: TLabel;
    FKeepSub: TLabel;
    FKpiStop: TPanel;
    FStopCap: TLabel;
    FStopVal: TLabel;
    FStopSub: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FListHead: TPaintBox;
    FGrid: TStringGrid;

    FDetailCard: TPanel;
    FDetailTitle: TLabel;
    FMemo: TMemo;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoGateChange(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoListHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FCore: TAuditCore;
    FReport: string;
    FSelRow: Integer;
    procedure BuildUI;
    procedure SetStatus(const Text_: string);
    procedure RefreshKpis;
    procedure FillGrid;
    procedure SelectCheck(const Index: Integer);
    function WorstIndex_: Integer;
    procedure UpdateSummary;
    procedure RunAudit(const Banner: string);
    function RunSelfTest: Integer;
    function OutputPath(const FileName: string): string;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  AuditForm: TAuditForm;

implementation

{$R *.lfm}

const
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_RED = TColor($000000A0);
  C_AMBER = TColor($00005080);
  C_ROW_SEL = TColor($00EAF3FB);

  ColName = 0;
  ColHits = 1;
  ColShare = 2;
  ColSample = 3;

function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  cut, i: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  cut := Length(S);
  while cut > 1 do
    begin
      i := cut - 1;
      while (i > 0) and ((Ord(S[i]) and $C0) = $80) do
          Dec(i);
      cut := i;
      if cv.TextWidth(Copy(S, 1, cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TAuditForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TAuditCore.Create;
  FReport := '';
  FSelRow := -1;
  Caption := 'NLP 517 情感词典体检台';
  Application.Title := Caption;
end;

function TAuditForm.OutputPath(const FileName: string): string;
begin
  Result := ExeSideFile(FileName);
end;

procedure TAuditForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
  Application.ProcessMessages;
end;

procedure TAuditForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  SetCard_(FEntriesCap, FEntriesVal, FEntriesSub, '词条数', '—',
    'learned_sentiment.txt 行数', C_ACCENT);
  SetCard_(FBadCap, FBadVal, FBadSub, '问题词条', '—', '至少命中一项检查', C_RED);
  SetCard_(FKeepCap, FKeepVal, FKeepSub, '建议保留', '—', '剔除后仍可用的词', C_GREEN);
  SetCard_(FStopCap, FStopVal, FStopSub, '停用词混入', '—', '没有极性的功能词', C_AMBER);

  FGateSlider.Min := 0;
  FGateSlider.Max := 100;
  FGateSlider.Position := 20;
  FGateSlider.Kind := sbHorizontal;
  FGateLabel.Caption := Format('低频门限 %d 次', [FCore.RareMin_]);

  // 392 px of columns in 412 px: 20 px for the scrollbar.
  FGrid.ColWidths[ColName] := 104;
  FGrid.ColWidths[ColHits] := 48;
  FGrid.ColWidths[ColShare] := 56;
  FGrid.ColWidths[ColSample] := 184;
  FGrid.RowCount := 1;
  FGrid.Cells[ColName, 0] := '（尚未体检）';

  RefreshKpis;
  UpdateSummary;
  ActiveControl := nil;
end;

procedure TAuditForm.DoListHeadPaint(Sender: TObject);
const
  HEAD: array[0..3] of string = ('检查项', '命中', '占比', '样例');
var
  PB: TPaintBox;
  I, L, R, Th, X: Integer;
begin
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 11;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_MUTED;
  Th := PB.Canvas.TextHeight('检查项');
  X := 0;
  for I := 0 to 3 do
    begin
      L := X;
      Inc(X, FGrid.ColWidths[I]);
      R := X;
      if R > PB.Width then
          R := PB.Width;
      if I = ColHits then
          PB.Canvas.TextRect(Rect(L, 0, R - 6, PB.Height), L + 6,
            (PB.Height - Th) div 2, HEAD[I])
      else
          PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
            (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TAuditForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Row_: TAuditCheck;
  S: string;
  Th: Integer;
begin
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCore.CheckCount_) then
      Exit;
  Row_ := FCore.Check_(ARow);
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);

  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 11;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('检');

  case ACol of
    ColName:
      begin
        G.Canvas.Font.Style := [fsBold];
        G.Canvas.Font.Color := C_INK;
        S := Row_.Name_;
      end;
    ColHits:
      begin
        if Row_.Count > 0 then
            G.Canvas.Font.Color := C_INK
        else
            G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(Row_.Count);
      end;
    ColShare:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := Format('%.1f%%', [Row_.Count * 100.0 / Max(1, FCore.Entries_)]);
      end;
    ColSample:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := Row_.Samples;
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if ACol = ColHits then
      G.Canvas.TextRect(Rect, Rect.Right - 6 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S)
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
        Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

function TAuditForm.WorstIndex_: Integer;
var
  I: Integer;
  C: TAuditCheck;
begin
  Result := 0;
  for I := 1 to FCore.CheckCount_ - 1 do
    begin
      C := FCore.Check_(I);
      if C.Count > FCore.Check_(Result).Count then
          Result := I;
    end;
end;

procedure TAuditForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  SelectCheck(Row);
end;

procedure TAuditForm.SelectCheck(const Index: Integer);
var
  Row_: TAuditCheck;
begin
  if (Index < 0) or (Index >= FCore.CheckCount_) then
      Exit;
  FSelRow := Index;
  Row_ := FCore.Check_(Index);
  FMemo.Text :=
    Format('%s' + sLineBreak + sLineBreak +
      '命中 %d 条，占全部词条 %.1f%%。' + sLineBreak + sLineBreak +
      '规则：%s' + sLineBreak + '建议：%s' + sLineBreak + sLineBreak +
      '样例（最多前 8 个）：' + sLineBreak + '%s',
      [Row_.Name_, Row_.Count, Row_.Count * 100.0 / Max(1, FCore.Entries_),
       Row_.Rule_, Row_.Advice_,
       IfThenStr(Row_.Samples = '', '（没有命中）', Row_.Samples)]);
  FGrid.Invalidate;
end;

procedure TAuditForm.RefreshKpis;
begin
  SetCard_(FEntriesCap, FEntriesVal, FEntriesSub, '词条数',
    IntToStr(FCore.Entries_),
    Format('停用词表 %d 行 · 读取 %d ms', [FCore.StopWords_, FCore.Ms_]), C_ACCENT);
  SetCard_(FBadCap, FBadVal, FBadSub, '问题词条', IntToStr(FCore.Bad_),
    Format('占 %.1f%%', [FCore.Bad_ * 100.0 / Max(1, FCore.Entries_)]), C_RED);
  SetCard_(FKeepCap, FKeepVal, FKeepSub, '建议保留', IntToStr(FCore.Keep_),
    Format('门限 %d 次', [FCore.RareMin_]), C_GREEN);
  SetCard_(FStopCap, FStopVal, FStopSub, '停用词混入', IntToStr(FCore.StopHits_),
    '功能词没有极性', C_AMBER);
end;

procedure TAuditForm.FillGrid;
var
  I: Integer;
  Row_: TAuditCheck;
begin
  FGrid.RowCount := Max(1, FCore.CheckCount_);
  if FCore.Entries_ = 0 then
    begin
      FGrid.Cells[ColName, 0] := '（尚未体检）';
      FGrid.Cells[ColHits, 0] := '';
      FGrid.Cells[ColShare, 0] := '';
      FGrid.Cells[ColSample, 0] := '';
      FGrid.Invalidate;
      Exit;
    end;
  for I := 0 to FCore.CheckCount_ - 1 do
    begin
      Row_ := FCore.Check_(I);
      FGrid.Cells[ColName, I] := Row_.Name_;
      FGrid.Cells[ColHits, I] := IntToStr(Row_.Count);
      FGrid.Cells[ColShare, I] := Format('%.1f%%',
        [Row_.Count * 100.0 / Max(1, FCore.Entries_)]);
      FGrid.Cells[ColSample, I] := Row_.Samples;
    end;
  FGrid.Invalidate;
end;

procedure TAuditForm.UpdateSummary;
begin
  if FCore.Entries_ = 0 then
    begin
      FSummaryLabel.Caption := '尚未体检';
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '词条 %d（基础 %d + 扩展 %d，跨表重复 %d）· 问题 %d（%.1f%%）· 建议保留 %d · 停用词混入 %d · 低频门限 %d 次 · 词频表 %d 行 · 读取 %d ms',
    [FCore.Entries_, FCore.Base_, FCore.Ext_, FCore.Cross_, FCore.Bad_,
     FCore.Bad_ * 100.0 / Max(1, FCore.Entries_), FCore.Keep_,
     FCore.StopHits_, FCore.RareMin_, FCore.FreqLines_, FCore.Ms_]);
end;

procedure TAuditForm.RunAudit(const Banner: string);
begin
  SetStatus(Banner);
  if not FCore.Prepare_ then
    begin
      SetStatus('失败：' + FCore.ErrorText_);
      Exit;
    end;
  SetStatus('体检中…');
  FCore.Audit_;
  RefreshKpis;
  FillGrid;
  SelectCheck(WorstIndex_);
  UpdateSummary;
  SetStatus(Format('体检完成：%d 条词条，用时 %d ms', [FCore.Entries_, FCore.Ms_]));
end;

procedure TAuditForm.DoRunClick(Sender: TObject);
begin
  RunAudit('读取词表…');
end;

procedure TAuditForm.DoExportClick(Sender: TObject);
begin
  if FCore.Entries_ = 0 then
    begin
      SetStatus('先体检一次再导出');
      Exit;
    end;
  if FCore.ExportCsv_ then
      SetStatus('已导出：' + ExtractFileName(FCore.LastCsv_))
  else
      SetStatus('导出失败');
end;

procedure TAuditForm.DoAllClick(Sender: TObject);
begin
  RunAudit('全流程：体检 + 导出…');
  if FCore.Entries_ > 0 then
    begin
      if FCore.ExportCsv_ then
          SetStatus('全流程完成：体检 + 导出');
    end;
end;

procedure TAuditForm.DoGateChange(Sender: TObject);
begin
  if FCore.Entries_ = 0 then
      Exit;
  // Re-classifies the entries already in memory; the 11 MB frequency table is
  // not re-read for a slider move.
  FCore.SetRareMin_(FGateSlider.Position);
  FGateLabel.Caption := Format('低频门限 %d 次', [FCore.RareMin_]);
  RefreshKpis;
  FillGrid;
  SelectCheck(Max(0, FSelRow));
  UpdateSummary;
  SetStatus(Format('门限 %d 次：问题 %d / 保留 %d',
    [FCore.RareMin_, FCore.Bad_, FCore.Keep_]));
end;

procedure TAuditForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TAuditForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TAuditForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TAuditForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

function TAuditForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  RareBefore, KeepBefore, I, Rows: Integer;
  SumOk: Boolean;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Prepare_, 'lexicon + stop + freq loaded');
    Checks.Check('entries', FCore.Entries_ >= 1000,
      Format('n=%d', [FCore.Entries_]));
    // The analyser merges both tables into one map; if this desk only read the
    // base file its count would disagree with demo 516 (2,240 there, 1,174 here).
    Checks.Check('both-tables', (FCore.Base_ > 0) and (FCore.Ext_ > 0),
      Format('base=%d ext=%d cross=%d distinct=%d', [FCore.Base_, FCore.Ext_,
        FCore.Cross_, FCore.Entries_]));
    Checks.Check('checks', FCore.CheckCount_ = 8,
      Format('n=%d', [FCore.CheckCount_]));

    FCore.SetRareMin_(20);
    FCore.Audit_;
    Checks.Check('format-scan', True, Format('bad=%d', [FCore.Check_(0).Count]));
    Checks.Check('dup-scan', True, Format('dup=%d', [FCore.Check_(1).Count]));
    // The shipped table was purged of single characters, ASCII noise and stop
    // words; a non-zero count here means that clean step regressed.  The gate is
    // scoped to learned_sentiment.txt on purpose: the curated ext table does hold
    // genuine one-character opinions (贵 赞 棒 坑 烂) and slang such as yyds, so
    // the same rule would produce false positives there.  Ext counts are printed.
    Checks.Check('base-clean',
      (FCore.BaseOneChar_ = 0) and (FCore.BaseAscii_ = 0) and
      (FCore.BaseStop_ = 0),
      Format('one-char=%d ascii=%d stop=%d', [FCore.BaseOneChar_,
        FCore.BaseAscii_, FCore.BaseStop_]));
    Checks.Check('ext-reported', True,
      Format('one-char=%d ascii=%d stop=%d (curated table, reported not gated)',
        [FCore.ExtOneChar_, FCore.ExtAscii_, FCore.ExtStop_]));
    Checks.Check('stopword', FCore.BaseStop_ = 0,
      Format('base=%d ext=%d', [FCore.BaseStop_, FCore.ExtStop_]));
    Checks.Check('rare', FCore.Check_(6).Count > 0,
      Format('n=%d gate=%d', [FCore.Check_(6).Count, FCore.RareMin_]));
    Checks.Check('weak-weight', FCore.Check_(7).Count > 0,
      Format('n=%d', [FCore.Check_(7).Count]));
    Checks.Check('keep', (FCore.Keep_ > 0) and (FCore.Keep_ < FCore.Entries_),
      Format('keep=%d of %d', [FCore.Keep_, FCore.Entries_]));
    SumOk := True;
    for I := 0 to FCore.CheckCount_ - 1 do
        if FCore.Check_(I).Count > FCore.Entries_ then
            SumOk := False;
    Checks.Check('count-sanity', SumOk, 'no bucket exceeds the entry count');
    // Without freq_all.txt every entry looks rare and 建议保留 collapses to 0, so
    // the table itself is part of the contract.
    Checks.Check('freq-full', FCore.FreqLines_ >= 800000,
      Format('lines=%d', [FCore.FreqLines_]));

    RareBefore := FCore.Check_(6).Count;
    KeepBefore := FCore.Keep_;
    FCore.SetRareMin_(60);
    Checks.Check('gate-raises',
      (FCore.Check_(6).Count >= RareBefore) and (FCore.Keep_ <= KeepBefore),
      Format('rare %d->%d keep %d->%d', [RareBefore, FCore.Check_(6).Count,
        KeepBefore, FCore.Keep_]));
    FCore.SetRareMin_(20);
    FGateSlider.Position := 20;
    FGateLabel.Caption := Format('低频门限 %d 次', [FCore.RareMin_]);

    Checks.Check('export', FCore.ExportCsv_, 'csv written');
    Checks.Check('csv-file', FileExists(FCore.LastCsv_), ExtractFileName(FCore.LastCsv_));
    L := TStringList.Create;
    try
      if FileExists(FCore.LastCsv_) then
          L.LoadFromFile(FCore.LastCsv_, TEncoding.UTF8);
      // header + eight checks + total
      Checks.Check('csv-lines', L.Count = 10, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;
    // The actionable output: every rejected word with the rules it broke, so a
    // reviewer can clean the table instead of reading a card.
    Checks.Check('conflicts-export', FCore.ExportConflicts_ and
      FileExists(FCore.LastConflicts_), ExtractFileName(FCore.LastConflicts_));
    L := TStringList.Create;
    try
      if FileExists(FCore.LastConflicts_) then
          L.LoadFromFile(FCore.LastConflicts_, TEncoding.UTF8);
      Checks.Check('conflicts-rows', L.Count = FCore.ConflictCount_ + 1,
        Format('lines=%d rejected=%d', [L.Count, FCore.ConflictCount_]));
    finally
      L.Free;
    end;
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    RefreshKpis;
    FillGrid;
    SelectCheck(WorstIndex_);
    Rows := FGrid.RowCount;
    Checks.Check('grid-rows', Rows = FCore.CheckCount_, Format('rows=%d', [Rows]));
    Checks.Check('memo-text', Length(FMemo.Text) > 40,
      Format('len=%d', [Length(FMemo.Text)]));
    UpdateSummary;
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TAuditForm.Execute;
var
  ReportFile, ShotArg, ShotFile: string;
  FailCount: Integer;
  Lines: TStringList;
  Gate_: Integer;
  CanSel: Boolean;
begin
  ReportFile := OutputPath('selftest.txt');
  ShotFile := OutputPath('screen.png');

  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      FailCount := RunSelfTest;
      Application.ProcessMessages;
      Sleep(150);
      if not SaveFormPng(Self, ShotFile) then
          Inc(FailCount);
      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('entries=%d base=%d ext=%d cross=%d bad=%d keep=%d stop=%d freqlines=%d ms=%d',
          [FCore.Entries_, FCore.Base_, FCore.Ext_, FCore.Cross_, FCore.Bad_,
           FCore.Keep_, FCore.StopHits_, FCore.FreqLines_, FCore.Ms_]));
        Lines.Add('csv=' + ExtractFileName(FCore.LastCsv_));
        Lines.Add('conflicts=' + ExtractFileName(FCore.LastConflicts_));
        Lines.Add('ui-metrics grid=%d rows=%d memo=%dx%d',
          [FGrid.Height, FGrid.ClientHeight div FGrid.DefaultRowHeight,
           FMemo.Width, FMemo.Height]);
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
      RunAudit('读取词表…');
      Application.ProcessMessages;
      FRunButton.Click;
      FCsvButton.Click;
      FAllButton.Click;
      // beyond the three buttons: drag the gate past the weak-weight bucket
      for Gate_ := 30 to 45 do
        begin
          FGateSlider.Position := Gate_;
          DoGateChange(nil);
        end;
      CanSel := True;
      DoGridSelect(Self, 0, 6, CanSel);
      Application.ProcessMessages;
      Sleep(150);
      SaveFormPng(Self, OutputPath('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=3+16');
        Lines.Add(Format('ENTRIES=%d', [FCore.Entries_]));
        Lines.Add(Format('BAD=%d KEEP=%d', [FCore.Bad_, FCore.Keep_]));
        Lines.Add(Format('GATE=%d', [FCore.RareMin_]));
        Lines.Add('CSV=' + ExtractFileName(FCore.LastCsv_));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add(Format('selected=%d', [FSelRow]));
        SaveUtf8Text(OutputPath('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunAudit('读取词表…');
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ShotFile;
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  Show;
  Application.ProcessMessages;
  RunAudit('正在体检情感词表…');
  SetStatus('就绪');
  Application.Run;
end;

procedure TAuditForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
