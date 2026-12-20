unit _505_DedupForm;

{
  Demo 505 - near-duplicate merge, the visible half.  Lazarus/LCL port of
  S:\NLP_Demo\_505_NLP_DedupDesk\_505_DedupForm.pas.

  The window is the workflow:
     生成基准   60 条真实评论 + 30 条改写 + 5 条完全相同 = 95 条，答案已知
     近重复归并  TF-IDF 余弦两两比较 + 阈值合并 + 代表文本
     导出 CSV    会话变成文件
     阈值扫描    0.70/0.75/0.80/0.85 四档的命中与误报，操作点按数字选

  The grid shows one row per document: cluster id, cluster size, role, the
  cosine to its nearest neighbour and the text.  Duplicates stay visible instead
  of vanishing - an operator needs to see what was folded into what.

  Port notes: TFlatButton became TButton, GetFormImage/TPngImage became Kit
  SaveFormPng / SaveBitmapPng, and the explainer memo text lives in the .lfm.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Types, Controls, Forms, StdCtrls, Graphics, Grids, Dialogs,
  NLPDemo.Kit, Z.Core, _505_DedupCore;

type
  TDedupForm = class(TForm)
  published
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FCloseButton: TButton;
    FSampleButton: TButton;
    FClusterButton: TButton;
    FExportButton: TButton;
    FSweepButton: TButton;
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
    procedure DoSampleClick(Sender: TObject);
    procedure DoClusterClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoSweepClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
  private
    FCore: TDedupCore;
    FReport: string;
    FLastCsv: string;
    procedure BuildUI_;
    procedure SetStatus(const Text: string);
    procedure ShowRows;
    procedure ShowSummary(const Extra: string);
    procedure RunSample;
    procedure RunCluster;
    procedure RunExport;
    procedure RunSweep;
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
  DedupForm: TDedupForm;

implementation

{$R *.lfm}

const
  GridColumns = 7;
  ColIndex = 0;
  ColCluster = 1;
  ColMembers = 2;
  ColRole = 3;
  ColSim = 4;
  ColOrigin = 5;
  ColText = 6;
  { The grid shows a readable head; the CSV keeps every byte. }
  GridTextChars = 28;

constructor TDedupForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TDedupCore.Create;
  FReport := '';
  FLastCsv := '';
end;

destructor TDedupForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TDedupForm.SetupDemo;
var
  initReport: string;
begin
  Application.Title := 'NLP 505 DedupDesk';
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { Window first: the init below reads a 30 MB lexicon, and a demo that shows nothing for half a minute reads as a crashed process. }
  Paint_Before_Load_(Self);
  FCore.Init(initReport);
  BuildUI_;
  SetStatus('数据就绪：' + initReport);
  Execute;
end;

procedure TDedupForm.BuildUI_;
begin
  { Header row only; the cells carry the model output later. }
  FGrid.Cells[ColIndex, 0] := '序号';
  FGrid.Cells[ColCluster, 0] := '簇号';
  FGrid.Cells[ColMembers, 0] := '成员';
  FGrid.Cells[ColRole, 0] := '角色';
  FGrid.Cells[ColSim, 0] := '最近相似度';
  FGrid.Cells[ColOrigin, 0] := '来源';
  FGrid.Cells[ColText, 0] := '原文（前 ' + IntToStr(GridTextChars) + ' 字）';
end;

procedure TDedupForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TDedupForm.ShowRows;
var
  i: Integer;
  rows: TDedupRows;
  head, role_: string;
begin
  rows := FCore.Rows;
  if Length(rows) = 0 then
    begin
      FGrid.RowCount := 2;
      FGrid.Cells[ColIndex, 1] := '';
      Exit;
    end;
  FGrid.RowCount := Length(rows) + 1;
  for i := 0 to Length(rows) - 1 do
    begin
      FGrid.Cells[ColIndex, i + 1] := IntToStr(i + 1);
      FGrid.Cells[ColCluster, i + 1] := IntToStr(rows[i].Cluster);
      FGrid.Cells[ColMembers, i + 1] := IntToStr(rows[i].Members);
      if rows[i].IsRep then
          role_ := '代表'
      else
          role_ := '重复';
      FGrid.Cells[ColRole, i + 1] := role_;
      FGrid.Cells[ColSim, i + 1] := Format('%.2f', [rows[i].MaxSim]);
      FGrid.Cells[ColOrigin, i + 1] := rows[i].Origin;
      head := StringReplace(rows[i].Text_, #13, ' ', [rfReplaceAll]);
      head := StringReplace(head, #10, ' ', [rfReplaceAll]);
      if Length(head) > GridTextChars then
          head := Copy(head, 1, GridTextChars) + '...';
      FGrid.Cells[ColText, i + 1] := head;
    end;
end;

procedure TDedupForm.ShowSummary(const Extra: string);
var
  rows: TDedupRows;
begin
  rows := FCore.Rows;
  if Length(rows) = 0 then
    begin
      FSummaryLabel.Caption := '汇总：尚未生成基准' + Extra;
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '汇总：共 %d 条 -> %d 簇，去重率 %.1f%% / 阈值 %.2f / 命中 %d/%d（召回 %.1f%%）· 误报 %d / %d ms%s',
    [Length(rows), FCore.Clusters, FCore.DedupPercent, FCore.Threshold,
     FCore.PairsHit, FCore.GtPairs, FCore.PairRecall, FCore.PairsWrong,
     FCore.Ms, Extra]);
  FSummaryLabel.Update;
end;

procedure TDedupForm.RunSample;
var
  lines: TStringList;
  detail: string;
  n: Integer;
begin
  SetStatus('正在生成基准 ...');
  Application.ProcessMessages;
  lines := TStringList.Create;
  try
    n := FCore.BuildSample(lines, detail);
    FInputMemo.Lines.Assign(lines);
    { Prepare the list just built, not the memo: a wrapped memo reports display
      lines and the batch would see more documents than it holds. }
    FCore.Prepare(lines, detail);
    ShowRows;
    ShowSummary('');
    SetStatus(Format('基准已生成：%d 条（%d 组已知重复），点「近重复归并」', [n, FCore.GtPairs]));
  finally
    lines.Free;
  end;
end;

procedure TDedupForm.RunCluster;
var
  detail: string;
  n: Integer;
  src: TStringList;
begin
  if not FCore.Ready then
    begin
      SetStatus('数据未就绪');
      Exit;
    end;
  n := 0;
  SetStatus('正在两两比较并归并 ...');
  Application.ProcessMessages;
  src := TStringList.Create;
  try
    { Text, not Lines: a wrapped memo reports display lines, so one long
      document would arrive as several rows. }
    src.Text := FInputMemo.Text;
    if src.Count = 0 then
      begin
        SetStatus('左侧为空，先按「生成基准」');
        Exit;
      end;
    FCore.Prepare(src, detail);
    n := FCore.Run(DEDUP_THRESHOLD, detail);
  finally
    src.Free;
  end;
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('归并失败：' + detail)
  else
      SetStatus(Format('归并完成：%d 条 -> %d 簇，用时 %d ms', [n, FCore.Clusters, FCore.Ms]));
end;

procedure TDedupForm.RunExport;
var
  detail: string;
begin
  if Length(FCore.Rows) = 0 then
    begin
      SetStatus('还没有结果，先「近重复归并」');
      Exit;
    end;
  FLastCsv := ExeSideFile('dedup.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TDedupForm.RunSweep;
var
  detail: string;
  n: Integer;
begin
  if Length(FCore.Rows) = 0 then
    begin
      SetStatus('还没有结果，先「近重复归并」');
      Exit;
    end;
  SetStatus('正在做阈值扫描 ...');
  Application.ProcessMessages;
  detail := FCore.Sweep([0.70, 0.75, 0.80, 0.85]);
  n := Length(FCore.Rows);
  ShowRows;
  ShowSummary('');
  SetStatus(Format('阈值扫描（%d 条）：%s', [n, detail]));
end;

procedure TDedupForm.DoSampleClick(Sender: TObject);
begin
  RunSample;
end;

procedure TDedupForm.DoClusterClick(Sender: TObject);
begin
  RunCluster;
end;

procedure TDedupForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TDedupForm.DoSweepClick(Sender: TObject);
begin
  RunSweep;
end;

procedure TDedupForm.DoRunAllClick(Sender: TObject);
begin
  RunSample;
  Application.ProcessMessages;
  RunCluster;
  Application.ProcessMessages;
  RunExport;
end;

procedure TDedupForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TDedupForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caHide;
  Application.Terminate;
end;

function TDedupForm.SaveWindowShot(const FileName: string): Boolean;
begin
  Result := SaveFormPng(Self, FileName);
end;

function TDedupForm.SaveGridShot(const FileName: string): Boolean;
var
  bmp: TBitmap;
begin
  { preview.png is the grid itself, painted by the control. }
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

procedure TDedupForm.CaptureShot(const ShotArg: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveWindowShot(ShotArg) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TDedupForm.RunSelfTest: Integer;
var
  checks: TPortChecks;
  detail, csv, sweepText: string;
  lines: TStringList;
  rows: TDedupRows;
  n, i, csvRows, badRep, badCluster, sameCluster, solos, sweepLeak: Integer;
  exact1, exact2: Integer;
begin
  checks := TPortChecks.Create;
  try
    checks.Check('pipeline-ready', FCore.Ready, Format('ready=%s stop_words=%d',
      [BoolToStr(FCore.Ready, True), FCore.Pipeline.Load.StopWords]));

    RunSample;
    rows := FCore.Rows;
    checks.Check('benchmark-built',
      Length(rows) = DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS + DEDUP_COPY_DOCS,
      Format('docs=%d base=%d rewrite=%d copy=%d gt=%d',
       [Length(rows), DEDUP_BASE_DOCS, DEDUP_REWRITE_DOCS, DEDUP_COPY_DOCS, FCore.GtPairs]));

    RunCluster;
    rows := FCore.Rows;
    checks.Check('clustered', FCore.Clusters > 0,
      Format('docs=%d clusters=%d dedup=%.1f%%', [Length(rows), FCore.Clusters,
       FCore.DedupPercent]));

    { The easy case first: the five byte-identical copies must share a cluster
      with their base, otherwise the vectorizer itself is broken. }
    sameCluster := 0;
    for i := 0 to DEDUP_COPY_DOCS - 1 do
      begin
        exact1 := i;
        exact2 := DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS + i;
        if rows[exact1].Cluster = rows[exact2].Cluster then
            Inc(sameCluster);
      end;
    checks.Check('exact-copies-merged', sameCluster = DEDUP_COPY_DOCS,
      Format('copies merged=%d/%d', [sameCluster, DEDUP_COPY_DOCS]));

    { The hard case: 30 rewrites must be found by cosine, not by equality. }
    checks.Check('rewrite-recall', FCore.PairRecall >= 80.0,
      Format('hit=%d/%d = %.1f%% (threshold %.2f)', [FCore.PairsHit, FCore.GtPairs,
       FCore.PairRecall, FCore.Threshold]));

    { Precision: a merge between documents the benchmark says are different is a
      wrong merge, and a wrong merge is worse than a missed one - two authors
      lose a review each.  A small allowance stays because real reviews share
      boilerplate phrasing. }
    checks.Check('merge-precision', FCore.PairsWrong <= 4,
      Format('false pairs=%d of %d found', [FCore.PairsWrong, FCore.PairsFound]));

    { One representative per cluster, and it must be the longest member. }
    badRep := 0;
    for i := 0 to Length(rows) - 1 do
      begin
        if rows[i].IsRep then
          begin
            sameCluster := 0;
            for n := 0 to Length(rows) - 1 do
              begin
                if (rows[n].Cluster = rows[i].Cluster) and (n <> i) and
                   (Length(rows[n].Text_) > Length(rows[i].Text_)) then
                    Inc(sameCluster);
              end;
            if sameCluster > 0 then
                Inc(badRep);
          end;
      end;
    checks.Check('representative-is-longest', badRep = 0, Format('violations=%d', [badRep]));

    badCluster := 0;
    for i := 0 to Length(rows) - 1 do
      begin
        if rows[i].Cluster <= 0 then
            Inc(badCluster);
        if (rows[i].Members < 1) or (rows[i].Members > Length(rows)) then
            Inc(badCluster);
      end;
    checks.Check('every-row-clustered', badCluster = 0, Format('violations=%d', [badCluster]));

    solos := 0;
    for i := 0 to Length(rows) - 1 do
        if rows[i].Members = 1 then
            Inc(solos);
    checks.Check('singletons-kept', solos >= DEDUP_BASE_DOCS - DEDUP_REWRITE_DOCS,
      Format('singletons=%d expected at least %d', [solos, DEDUP_BASE_DOCS - DEDUP_REWRITE_DOCS]));

    { The sweep must actually discriminate: it has to report the low and the
      high end of the range it was asked for. }
    sweepText := FCore.Sweep([0.70, 0.80, 0.90]);
    sweepLeak := 0;
    if Pos('t=0.70', sweepText) = 0 then
        Inc(sweepLeak);
    if Pos('t=0.90', sweepText) = 0 then
        Inc(sweepLeak);
    checks.Check('threshold-sweep', sweepLeak = 0, sweepText);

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

    checks.Check('merge-speed', FCore.Ms <= 2000,
      Format('docs=%d pairs_compared=%d ms=%d', [Length(rows),
       Length(rows) * (Length(rows) - 1) div 2, FCore.Ms]));

    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(checks.PassCount) + ' 项，失败 ' + IntToStr(checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [checks.PassCount, checks.FailCount, ExtractFileName(csv)]));

    FReport := checks.Report;
    Result := checks.FailCount;
  finally
    checks.Free;
  end;
end;

procedure TDedupForm.DoClicks;
var
  lines: TStringList;
  shotFile: string;
  clicked: Integer;
begin
  Show;
  Application.ProcessMessages;
  clicked := 0;
  FSampleButton.Click;
  Inc(clicked);
  FClusterButton.Click;
  Inc(clicked);
  FExportButton.Click;
  Inc(clicked);
  FSweepButton.Click;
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
        lines.Add(FGrid.Cells[ColIndex, 1] + ' | ' + FGrid.Cells[ColCluster, 1] + ' | ' +
          FGrid.Cells[ColMembers, 1] + ' | ' + FGrid.Cells[ColRole, 1] + ' | ' +
          FGrid.Cells[ColSim, 1] + ' | ' + FGrid.Cells[ColOrigin, 1]);
    SaveUtf8Text(ExeSideFile('clicks.txt'), lines.Text);
  finally
    lines.Free;
  end;
  Halt(0);
end;

procedure TDedupForm.Execute;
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
          lines.Text := FReport;
          lines.Add('docs=' + IntToStr(Length(FCore.Rows)));
          lines.Add('clusters=' + IntToStr(FCore.Clusters) + ' dedup=' +
            Format('%.2f%%', [FCore.DedupPercent]));
          lines.Add('threshold=' + Format('%.2f', [FCore.Threshold]) + ' hit=' +
            IntToStr(FCore.PairsHit) + '/' + IntToStr(FCore.GtPairs) + ' false=' +
            IntToStr(FCore.PairsWrong) + ' pairs=' + IntToStr(FCore.PairsFound));
          lines.Add('ms=' + IntToStr(FCore.Ms));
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
      RunSample;
      RunCluster;
      if shotArg = '' then
          shotArg := ExeSideFile('screen.png');
      CaptureShot(shotArg);
    end;

  { Show first, then work: a window that only appears after the first clustering
    pass looks frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在生成基准与首次归并…');
  RunSample;
  RunCluster;
  Application.Run;
end;

end.
