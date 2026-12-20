unit _504_TriageForm;

{
  Demo 504 - comment sentiment triage, the visible half.  Lazarus/LCL port of
  S:\NLP_Demo\_504_NLP_TriageDesk\_504_TriageForm.pas.

  The window is the workflow in the order an operator meets it:
     训练模型   labelled reviews -> Bayes model, held-out accuracy printed
     载入示例   a reproducible batch from the *held-out* part of the corpus
     批量分诊   every line -> lexicon score, classifier label, queue
     导出 CSV   the session becomes a file
     全流程     all four in order, so what a screenshot shows is what a session
                produces

  The two engines sit side by side on purpose: the lexicon is the explanation
  (which words), the classifier is the verdict (which queue), and the agreement
  rate in the summary says how often they concur.

  Port notes:
    * The Delphi build used TFlatButton from its own skin unit; standard TButton
      is used here so the demo needs no private control library and the LCL
      theme stays consistent.
    * The header row of the grid cannot be streamed from the .lfm (cells are
      data, not properties), so BuildUI_ fills the header and leaves every
      layout decision to the .lfm.
    * The explainer memo text lives in the .lfm; the Delphi version built it in
      code, which made the window's own documentation invisible to the designer.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Types, Controls, Forms, StdCtrls, Graphics, Grids, Dialogs,
  NLPDemo.Kit, Z.Core, _504_TriageCore;

type
  TTriageForm = class(TForm)
  published
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FCloseButton: TButton;
    FTrainButton: TButton;
    FSampleButton: TButton;
    FBatchButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FStatusLabel: TLabel;
    FInputLabel: TLabel;
    FInputMemo: TMemo;
    FGridLabel: TLabel;
    FGrid: TStringGrid;
    FSummaryLabel: TLabel;
    FInfoMemo: TMemo;

    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoTrainClick(Sender: TObject);
    procedure DoSampleClick(Sender: TObject);
    procedure DoBatchClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
  private
    FCore: TTriageCore;
    FReport: string;
    FLastCsv: string;
    procedure BuildUI_;
    procedure SetStatus(const Text: string);
    procedure ShowRows;
    procedure ShowSummary(const Extra: string);
    procedure RunTrain;
    procedure RunSample;
    procedure RunBatch;
    procedure RunExport;
    function RunSelfTest: Integer;
    function SaveWindowShot(const FileName: string): Boolean;
    function SaveGridShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotArg: string);
    procedure DoClicks;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
    procedure Execute;
  end;

var
  TriageForm: TTriageForm;

implementation

{$R *.lfm}

const
  GridColumns = 9;
  ColIndex = 0;
  ColLexPol = 1;
  ColLexScore = 2;
  ColLexHits = 3;
  ColLabel = 4;
  ColConf = 5;
  ColBucket = 6;
  ColKeywords = 7;
  ColText = 8;
  { The grid shows a readable head of the message; the CSV keeps it whole. }
  GridTextChars = 54;

constructor TTriageForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TTriageCore.Create;
  FReport := '';
  FLastCsv := '';
end;

destructor TTriageForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TTriageForm.SetupDemo;
var
  initReport: string;
begin
  Application.Title := 'NLP 504 TriageDesk';
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { Window first: the init below reads a 30 MB lexicon, and a demo that shows nothing for half a minute reads as a crashed process. }
  Paint_Before_Load_(Self);
  FCore.Init(initReport);
  BuildUI_;
  SetStatus('数据就绪：' + initReport);
  Execute;
end;

procedure TTriageForm.BuildUI_;
begin
  { Header row only: the nine column captions say what a number means, and the
    cell values arrive later from the model. }
  FGrid.Cells[ColIndex, 0] := '序号';
  FGrid.Cells[ColLexPol, 0] := '词表情绪';
  FGrid.Cells[ColLexScore, 0] := '强度';
  FGrid.Cells[ColLexHits, 0] := '命中';
  FGrid.Cells[ColLabel, 0] := '判断';
  FGrid.Cells[ColConf, 0] := '置信';
  FGrid.Cells[ColBucket, 0] := '队列';
  FGrid.Cells[ColKeywords, 0] := '关键词';
  FGrid.Cells[ColText, 0] := '原文（前 ' + IntToStr(GridTextChars) + ' 字）';
end;

procedure TTriageForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TTriageForm.ShowRows;
var
  i: Integer;
  rows: TTriageRows;
  head: string;
begin
  rows := FCore.Rows;
  if Length(rows) = 0 then
    begin
      FGrid.RowCount := 1;
      Exit;
    end;
  FGrid.RowCount := Length(rows) + 1;
  for i := 0 to Length(rows) - 1 do
    begin
      FGrid.Cells[ColIndex, i + 1] := IntToStr(i + 1);
      FGrid.Cells[ColLexPol, i + 1] := rows[i].LexPolarity;
      FGrid.Cells[ColLexScore, i + 1] := Format('%.3f', [rows[i].LexScore]);
      FGrid.Cells[ColLexHits, i + 1] := IntToStr(rows[i].LexHits);
      FGrid.Cells[ColLabel, i + 1] := rows[i].Verdict;
      FGrid.Cells[ColConf, i + 1] := Format('%.2f', [rows[i].Confidence]);
      FGrid.Cells[ColBucket, i + 1] := rows[i].Bucket;
      FGrid.Cells[ColKeywords, i + 1] := rows[i].Keywords;
      head := StringReplace(rows[i].Text_, #13, ' ', [rfReplaceAll]);
      head := StringReplace(head, #10, ' ', [rfReplaceAll]);
      if Length(head) > GridTextChars then
          head := Copy(head, 1, GridTextChars) + '...';
      FGrid.Cells[ColText, i + 1] := head;
    end;
end;

procedure TTriageForm.ShowSummary(const Extra: string);
var
  rows: TTriageRows;
begin
  rows := FCore.Rows;
  if Length(rows) = 0 then
    begin
      FSummaryLabel.Caption := Format('汇总：训练 %d 篇（留出 %d/%d = %.1f%%），尚未分诊%s',
        [FCore.TrainingDocs, FCore.HoldoutCorrect, FCore.HoldoutN,
         FCore.HoldoutPercent, Extra]);
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '汇总：共 %d 条 / 高危 %d · 关注 %d · 咨询 %d · 中性 %d · 好评 %d / 一致率 %.1f%% / %d ms（约 %d 字/秒）/ 训练 %d 篇，留出 %d/%d = %.1f%%%s',
    [Length(rows), FCore.CountBucket(TRIAGE_BUCKET_HIGH), FCore.CountBucket(TRIAGE_BUCKET_WATCH),
     FCore.CountBucket(TRIAGE_BUCKET_ASK), FCore.CountBucket(TRIAGE_BUCKET_NEUTRAL),
     FCore.CountBucket(TRIAGE_BUCKET_GOOD),
     FCore.AgreementPercent, FCore.BatchMs, FCore.CharsPerSecond,
     FCore.TrainingDocs, FCore.HoldoutCorrect, FCore.HoldoutN, FCore.HoldoutPercent, Extra]);
  FSummaryLabel.Update;
end;

procedure TTriageForm.RunTrain;
var
  detail: string;
  n: Integer;
begin
  SetStatus('正在训练模型 ...');
  Application.ProcessMessages;
  n := FCore.Train(detail);
  ShowSummary('');
  if n <= 0 then
      SetStatus('训练失败：' + detail)
  else
      SetStatus('训练完成：' + detail);
end;

procedure TTriageForm.RunSample;
var
  lines: TStringList;
begin
  lines := TStringList.Create;
  try
    FInputMemo.Lines.Clear;
    FCore.SampleLines(lines);
    FInputMemo.Lines.Assign(lines);
    SetStatus(Format('已载入示例 %d 条（全部来自训练集之外），点「批量分诊」', [lines.Count]));
  finally
    lines.Free;
  end;
end;

procedure TTriageForm.RunBatch;
var
  lines: TStringList;
  detail: string;
  n: Integer;
begin
  if not FCore.Ready then
    begin
      SetStatus('数据未就绪，无法分诊');
      Exit;
    end;
  if not FCore.Trained then
    begin
      SetStatus('还没有分类器，先按「训练模型」（或直接「全流程」）');
      Exit;
    end;
  SetStatus('正在批量分诊 ...');
  Application.ProcessMessages;
  lines := TStringList.Create;
  try
    { Text, not Lines: a wrapped memo reports display lines, so a long document
      would arrive as several rows.  Text gives one entry per hard line break. }
    lines.Text := FInputMemo.Text;
    n := FCore.RunStrings(lines, detail);
  finally
    lines.Free;
  end;
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('没有可分的文本（左侧为空？）')
  else
      SetStatus(Format('分诊完成：%d 条，用时 %d ms', [n, FCore.BatchMs]));
end;

procedure TTriageForm.RunExport;
var
  detail: string;
begin
  if Length(FCore.Rows) = 0 then
    begin
      SetStatus('还没有结果可导出，请先「批量分诊」');
      Exit;
    end;
  FLastCsv := ExeSideFile('triage.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TTriageForm.DoTrainClick(Sender: TObject);
begin
  RunTrain;
end;

procedure TTriageForm.DoSampleClick(Sender: TObject);
begin
  RunSample;
end;

procedure TTriageForm.DoBatchClick(Sender: TObject);
begin
  RunBatch;
end;

procedure TTriageForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TTriageForm.DoRunAllClick(Sender: TObject);
begin
  { The order is the point: the CSV is written from rows the batch just made. }
  RunTrain;
  Application.ProcessMessages;
  RunSample;
  Application.ProcessMessages;
  RunBatch;
  Application.ProcessMessages;
  RunExport;
end;

procedure TTriageForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTriageForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: hide it and let the message loop end. }
  Action := caHide;
  Application.Terminate;
end;

function TTriageForm.SaveWindowShot(const FileName: string): Boolean;
begin
  Result := SaveFormPng(Self, FileName);
end;

function TTriageForm.SaveGridShot(const FileName: string): Boolean;
var
  bmp: TBitmap;
begin
  { preview.png is the pane that matters, painted by the grid itself. }
  bmp := TBitmap.Create;
  try
    bmp.SetSize(FGrid.Width, FGrid.Height);
    bmp.Canvas.Brush.Color := FGrid.Color;
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);
    FGrid.PaintTo(bmp.Canvas, 0, 0);
    Result := SaveBitmapPng(bmp, FileName);
  finally
    bmp.Free;
  end;
end;

procedure TTriageForm.CaptureShot(const ShotArg: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveWindowShot(ShotArg) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TTriageForm.RunSelfTest: Integer;
var
  checks: TPortChecks;
  trainDetail, batchDetail, csv: string;
  lines: TStringList;
  row: TTriageRow;
  rows: TTriageRows;
  trained: Integer;
  i, csvRows, badBucket, quiet, keywordRows, sumError, badCount: Integer;
  sampleN: Integer;
begin
  checks := TPortChecks.Create;
  try
    checks.Check('pipeline-ready', FCore.Ready, Format('ready=%s stop_words=%d',
      [BoolToStr(FCore.Ready, True), FCore.Pipeline.Load.StopWords]));

    trained := FCore.Train(trainDetail);
    checks.Check('model-trained',
      FCore.Trained and (trained = TRIAGE_TRAIN_PER_CLASS * 2 + TRIAGE_INQUIRY_TRAIN),
      trainDetail);

    { A held-out number, not training praise: 600+600 reviews plus 90 requests
      trained, then 100+100+20 never-seen documents scored.  The review corpus is
      noisy (long mixed reviews), so the desk asserts a floor of 70 and prints
      the measured value instead of pretending the model is perfect. }
    checks.Check('holdout-accuracy', FCore.HoldoutPercent >= 70.0,
      Format('%d/%d = %.2f%%', [FCore.HoldoutCorrect, FCore.HoldoutN, FCore.HoldoutPercent]));

    lines := TStringList.Create;
    try
      sampleN := FCore.SampleLines(lines);
    finally
      lines.Free;
    end;
    checks.Check('sample-lines',
      sampleN = TRIAGE_SAMPLE_POS + TRIAGE_SAMPLE_NEG + TRIAGE_NEUTRAL_COUNT,
      Format('lines=%d (pos %d + neg %d + neutral %d)',
       [sampleN, TRIAGE_SAMPLE_POS, TRIAGE_SAMPLE_NEG, TRIAGE_NEUTRAL_COUNT]));

    RunSample;
    RunBatch;
    rows := FCore.Rows;
    checks.Check('batch-rows', Length(rows) = sampleN,
      Format('rows=%d lines=%d', [Length(rows), sampleN]));

    { The three obvious single texts: each has to land in its own class. }
    row := FCore.AnalyzeOne('这本书非常好看，内容精彩，我很喜欢，强烈推荐。');
    checks.Check('probe-positive', row.Verdict = TRIAGE_LABEL_GOOD,
      Format('label=%s conf=%.2f lexicon=%s', [row.Verdict, row.Confidence, row.LexPolarity]));
    row := FCore.AnalyzeOne('太差了，质量很糟糕，非常失望，再也不会买了。');
    checks.Check('probe-negative', row.Verdict = TRIAGE_LABEL_BAD,
      Format('label=%s conf=%.2f lexicon=%s', [row.Verdict, row.Confidence, row.LexPolarity]));
    row := FCore.AnalyzeOne('请问我的订单发票抬头能改成公司名称吗，需要提交什么材料？');
    checks.Check('probe-inquiry', row.Verdict = TRIAGE_LABEL_ASK,
      Format('label=%s conf=%.2f lexicon=%s', [row.Verdict, row.Confidence, row.LexPolarity]));

    { Quality on the real held-out batch: most complaints must be recognised. }
    badCount := FCore.CountLabel(TRIAGE_LABEL_BAD);
    checks.Check('neg-recall', badCount >= TRIAGE_SAMPLE_NEG div 2,
      Format('差评 identified=%d of %d', [badCount, TRIAGE_SAMPLE_NEG]));

    { Policy invariants: a queue may only be filled by the verdict it belongs to. }
    badBucket := 0;
    for i := 0 to Length(rows) - 1 do
      begin
        if (rows[i].Bucket = TRIAGE_BUCKET_HIGH) and (rows[i].Verdict <> TRIAGE_LABEL_BAD) then
            Inc(badBucket);
        if (rows[i].Bucket = TRIAGE_BUCKET_GOOD) and (rows[i].Verdict <> TRIAGE_LABEL_GOOD) then
            Inc(badBucket);
        if (rows[i].Bucket = TRIAGE_BUCKET_ASK) and (rows[i].Verdict <> TRIAGE_LABEL_ASK) then
            Inc(badBucket);
      end;
    checks.Check('bucket-invariant', badBucket = 0, Format('violations=%d', [badBucket]));

    { The five hand-written service requests must not page anyone: landing in
      咨询 is a pass, landing in 中性 is tolerated, waking the complaint queue
      is not. }
    quiet := 0;
    for i := TRIAGE_SAMPLE_POS + TRIAGE_SAMPLE_NEG to Length(rows) - 1 do
        if (rows[i].Bucket = TRIAGE_BUCKET_HIGH) or (rows[i].Bucket = TRIAGE_BUCKET_WATCH) then
            Inc(quiet);
    checks.Check('neutral-stays-quiet', quiet = 0,
      Format('service requests in complaint queues=%d of %d (咨询=%d)',
       [quiet, TRIAGE_NEUTRAL_COUNT, FCore.CountBucket(TRIAGE_BUCKET_ASK)]));

    keywordRows := 0;
    for i := 0 to Length(rows) - 1 do
        if rows[i].Keywords <> '' then
            Inc(keywordRows);
    checks.Check('keywords-covered', keywordRows >= (Length(rows) * 4) div 5,
      Format('rows with keywords=%d/%d', [keywordRows, Length(rows)]));

    sumError := Length(rows) - (FCore.CountLabel(TRIAGE_LABEL_GOOD) + FCore.CountLabel(TRIAGE_LABEL_BAD) +
      FCore.CountLabel(TRIAGE_LABEL_ASK) + FCore.CountLabel(TRIAGE_LABEL_NEUTRAL));
    sumError := sumError + (Length(rows) - (FCore.CountBucket(TRIAGE_BUCKET_HIGH) +
      FCore.CountBucket(TRIAGE_BUCKET_WATCH) + FCore.CountBucket(TRIAGE_BUCKET_ASK) +
      FCore.CountBucket(TRIAGE_BUCKET_NEUTRAL) + FCore.CountBucket(TRIAGE_BUCKET_GOOD)));
    checks.Check('counts-add-up', sumError = 0, Format('mismatch rows=%d', [sumError]));

    RunExport;
    csv := FLastCsv;
    if FileExists(csv) then
      begin
        lines := TStringList.Create;
        try
          lines.LoadFromFile(csv);
          csvRows := lines.Count;
        finally
          lines.Free;
        end;
        checks.Check('csv-written', csvRows = Length(rows) + 1,
          Format('file=%s lines=%d expected=%d', [ExtractFileName(csv), csvRows,
           Length(rows) + 1]));
      end
    else
        checks.Check('csv-written', False, 'file missing: ' + csv);

    checks.Check('batch-speed', FCore.BatchMs <= 3000,
      Format('rows=%d ms=%d chars_per_sec=%d', [Length(rows), FCore.BatchMs,
       FCore.CharsPerSecond]));

    { Leave the window showing the feature working: the grid is filled by
      RunBatch above and the summary carries the distribution, the agreement
      rate and the held-out accuracy the screenshot should show. }
    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(checks.PassCount) + ' 项，失败 ' + IntToStr(checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [checks.PassCount, checks.FailCount, ExtractFileName(csv)]));

    batchDetail := Format('agreement=%.2f%%', [FCore.AgreementPercent]);
    FReport := checks.Report + sLineBreak + batchDetail;
    Result := checks.FailCount;
  finally
    checks.Free;
  end;
end;

procedure TTriageForm.DoClicks;
var
  lines: TStringList;
  shotFile: string;
  clicked: Integer;
begin
  { The self-test calls the core directly; this mode presses the real buttons so
    the wiring from click to handler to grid is covered too. }
  Show;
  Application.ProcessMessages;
  clicked := 0;
  FTrainButton.Click;
  Inc(clicked);
  FSampleButton.Click;
  Inc(clicked);
  FBatchButton.Click;
  Inc(clicked);
  FExportButton.Click;
  Inc(clicked);
  FRunAllButton.Click;
  Inc(clicked);
  Application.ProcessMessages;
  Sleep(200);
  shotFile := ExeSideFile('clicks.png');
  SaveWindowShot(shotFile);
  lines := TStringList.Create;
  try
    lines.Add('CLICKS=' + IntToStr(clicked));
    lines.Add('GRID_ROWS=' + IntToStr(FGrid.RowCount - 1));
    lines.Add('SUMMARY=' + FSummaryLabel.Caption);
    lines.Add('STATUS=' + FStatusLabel.Caption);
    lines.Add('CSV=' + FLastCsv);
    lines.Add('shot=' + shotFile);
    lines.Add('--- grid row 1 ---');
    if FGrid.RowCount > 1 then
        lines.Add(FGrid.Cells[ColIndex, 1] + ' | ' + FGrid.Cells[ColLexPol, 1] + ' | ' +
          FGrid.Cells[ColLabel, 1] + ' | ' + FGrid.Cells[ColConf, 1] + ' | ' +
          FGrid.Cells[ColBucket, 1] + ' | ' + FGrid.Cells[ColKeywords, 1]);
    SaveUtf8Text(ExeSideFile('clicks.txt'), lines.Text);
  finally
    lines.Free;
  end;
  Halt(0);
end;

procedure TTriageForm.Execute;
var
  reportFile, uiFile, previewFile, shotArg: string;
  failCount: Integer;
  lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      DoClicks;
      Exit;
    end;

  if HasArg('--selftest') then
    begin
      reportFile := ExeSideFile('selftest.txt');
      uiFile := ExeSideFile('screen.png');
      previewFile := ExeSideFile('preview.png');
      try
        failCount := RunSelfTest;

        Show;
        Application.ProcessMessages;
        Sleep(200);
        if not SaveGridShot(previewFile) then
            Inc(failCount);
        if not SaveWindowShot(uiFile) then
            Inc(failCount);

        lines := TStringList.Create;
        try
          { The report is the check list the window produced plus the counts it
            printed, so a passing run cannot hide an empty grid. }
          lines.Text := FReport;
          lines.Add('pipeline-ready=' + BoolToStr(FCore.Ready, True));
          lines.Add('trained=' + IntToStr(FCore.TrainingDocs) + ' holdout=' +
            IntToStr(FCore.HoldoutCorrect) + '/' + IntToStr(FCore.HoldoutN) +
            ' = ' + Format('%.2f%%', [FCore.HoldoutPercent]));
          lines.Add('rows=' + IntToStr(Length(FCore.Rows)));
          lines.Add('label_good=' + IntToStr(FCore.CountLabel(TRIAGE_LABEL_GOOD)) +
            ' label_bad=' + IntToStr(FCore.CountLabel(TRIAGE_LABEL_BAD)) +
            ' label_ask=' + IntToStr(FCore.CountLabel(TRIAGE_LABEL_ASK)) +
            ' label_neutral=' + IntToStr(FCore.CountLabel(TRIAGE_LABEL_NEUTRAL)));
          lines.Add('high=' + IntToStr(FCore.CountBucket(TRIAGE_BUCKET_HIGH)) +
            ' watch=' + IntToStr(FCore.CountBucket(TRIAGE_BUCKET_WATCH)) +
            ' ask=' + IntToStr(FCore.CountBucket(TRIAGE_BUCKET_ASK)) +
            ' neutral=' + IntToStr(FCore.CountBucket(TRIAGE_BUCKET_NEUTRAL)) +
            ' good=' + IntToStr(FCore.CountBucket(TRIAGE_BUCKET_GOOD)));
          lines.Add('agreement=' + Format('%.2f%%', [FCore.AgreementPercent]));
          lines.Add('batch_ms=' + IntToStr(FCore.BatchMs) +
            ' chars_per_sec=' + IntToStr(FCore.CharsPerSecond));
          lines.Add('csv=' + FLastCsv);
          lines.Add('summary=' + FSummaryLabel.Caption);
          lines.Add('ui=' + uiFile);
          lines.Add('preview=' + previewFile);
          lines.Add('exe=' + ParamStr(0));
          if Pos('TOTAL_FAIL=', lines.Text) = 0 then
              lines.Add('TOTAL_FAIL=' + IntToStr(failCount));
          if failCount > 0 then
              lines.Add('result=FAIL')
          else
              lines.Add('result=PASS');
          SaveUtf8Text(reportFile, lines.Text);
        finally
          lines.Free;
        end;
      except
        on E: Exception do
          begin
            { A -WG process has no console: an escaping exception would be
              reported by the RTL as a failure to print, hiding the real one. }
            EvidenceNote('SELFTEST EXCEPTION ' + E.ClassName + ': ' + E.Message);
            SaveUtf8Text(ExeSideFile('selftest_error.txt'),
              'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
            Halt(2);
          end;
      end;
      Halt(Ord(failCount > 0));
    end;

  shotArg := ArgValue('--shot=');
  if (shotArg <> '') or HasArg('--shot') then
    begin
      { Analyse before capturing: a shot of an empty grid would document nothing. }
      RunTrain;
      RunSample;
      RunBatch;
      if shotArg = '' then
          shotArg := ExeSideFile('screen.png');
      CaptureShot(shotArg);
    end;

  { Show first, then work: a window that appears only after a 1300-document
    training pass looks frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在载入示例与训练模型…');
  RunSample;
  RunTrain;
  Application.Run;
end;

end.
