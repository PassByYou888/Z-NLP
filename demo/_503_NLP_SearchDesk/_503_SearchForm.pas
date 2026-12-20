unit _503_SearchForm;

{
  Demo 503 - text search desk, the visible half.  Lazarus/LCL port of the VCL
  project in S:\NLP_Demo\_503_NLP_SearchDesk.

  The window tells the story of the feature in the order a user meets it:
     build   corpus -> index file
     load    index file -> queryable store
     query   passage -> weighted features (shown, not hidden)
     rank    features -> documents, best first
  and the 全流程 button runs exactly that order, so the last answer comes from
  the file that "载入库" reopened and not from the in-memory build.

  LCL specifics:
    * The layout is streamed from _503_SearchForm.lfm.  Every control and every
      event handler is published, because LCL resolves .lfm method names through
      published RTTI; a private handler fails the stream load.
    * memResult.PaintTo paints the pane into a bitmap, which is a truer crop than
      copying a rectangle out of the window image: it needs no window-manager
      round trip for a child control.
    * TStringList.SaveToFile would write the system code page; every text output
      goes through NLPDemo.Kit.SaveUtf8Text instead.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Types, Controls, Forms, StdCtrls, Graphics, Dialogs,
  NLPDemo.Kit, Z.Core, _503_SearchCore;

type
  TSearchForm = class(TForm)
  published
    lblTitle: TLabel;
    lblUsage: TLabel;
    btnClose: TButton;
    btnBuild: TButton;
    btnLoad: TButton;
    btnSearch: TButton;
    btnRunAll: TButton;
    lblStatus: TLabel;
    lblQuery: TLabel;
    memQuery: TMemo;
    lblFeature: TLabel;
    memFeature: TMemo;
    lblResult: TLabel;
    memResult: TMemo;
    memInfo: TMemo;

    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoBuildClick(Sender: TObject);
    procedure DoLoadClick(Sender: TObject);
    procedure DoSearchClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
  private
    FCore: TSearchCore;
    procedure SetStatus(const Text: string);
    procedure Append(const Text: string);
    procedure ShowQueryFeatures;
    procedure RunBuild;
    procedure RunLoad;
    procedure RunSearch;
    function QueryText: string;
    function RunSelfTest: Integer;
    function WriteCsv(const FileName, Query: string; const TopN: Integer): Boolean;
    function SaveWindowShot(const FileName: string): Boolean;
    function SaveResultShot(const FileName: string): Boolean;
    procedure DoClicks;
    procedure CaptureShot(const ShotArg: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
    procedure Execute;
  end;

var
  SearchForm: TSearchForm;

implementation

{$R *.lfm}

const
  { How many documents one query returns, and how many features are shown. }
  TopDocs = 10;
  TopFeatures = 8;
  { Result lines stay readable; the full text sits in the corpus and would
    otherwise push the ranking off screen. }
  SnippetChars = 180;

constructor TSearchForm.Create(AOwner: TComponent);
begin
  { Application.CreateForm calls this constructor, which is also the one that
    streams the .lfm, so field setup has to live here or FCore stays nil. }
  inherited Create(AOwner);
  FCore := TSearchCore.Create;
end;

destructor TSearchForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TSearchForm.SetupDemo;
begin
  Application.Title := 'NLP 503 SearchDesk';
  { Layout only; no control is created here, the .lfm owns the window. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  SetStatus('启动中 ...');
  Execute;
end;

function TSearchForm.QueryText: string;
begin
  Result := Trim(memQuery.Text);
  if Result = '' then
      Result := FCore.SampleQuery;
end;

function Yes_No(B: Boolean): string;
begin
  if B then
      Result := '是'
  else
      Result := '否';
end;

procedure TSearchForm.SetStatus(const Text: string);
begin
  lblStatus.Caption := Text;
  lblStatus.Update;
end;

procedure TSearchForm.Append(const Text: string);
begin
  memResult.Lines.Add(Text);
end;

procedure TSearchForm.ShowQueryFeatures;
var
  detail: string;
  count: Integer;
begin
  count := FCore.Features(QueryText, TopFeatures, detail);
  memFeature.Text := detail;
  lblFeature.Caption := Format('特征：%d 个有效词（权重来自本库 IDF）', [count]);
  memFeature.Update;
  lblFeature.Update;
end;

procedure TSearchForm.RunBuild;
var
  report: string;
  n: Integer;
begin
  SetStatus('正在建库 ...');
  Application.ProcessMessages;
  if not FCore.InitPipeline(report) then
    begin
      SetStatus('流水线未就绪');
      Append('失败：NLP 资源没有载入成功（' + report + '）');
      Exit;
    end;
  Append(Format('资源载入：停用词 %d 个 · 词频表 %d 条 · 领域词表 %d 条 · IDF 词 %d 条 · 就绪 %s',
    [FCore.Pipeline.Load.StopWords, FCore.Pipeline.Load.Frequencies,
     FCore.Pipeline.Load.DomainTags, FCore.Pipeline.Load.IdfTerms,
     Yes_No(FCore.Pipeline.Ready_)]));
  Append('索引文件：' + FCore.IndexPath);

  n := FCore.BuildIndex(report);
  Append(Format('索引写出：%d 篇 · 词表 %d 个 · 文件 %s · %d 字节 · 用时 %d ms',
    [n, FCore.TermCount, ExtractFileName(FCore.IndexPath), FCore.IndexSize,
     FCore.BuildMs]));
  lblResult.Caption := Format('结果：库内 %d 篇，词表 %d 个', [n, FCore.TermCount]);
  SetStatus(Format('建库完成：%d 篇 / %d 词，用时 %d ms', [n, FCore.TermCount, FCore.BuildMs]));
end;

procedure TSearchForm.RunLoad;
var
  report: string;
  n: Integer;
begin
  SetStatus('正在载入索引文件 ...');
  Application.ProcessMessages;
  n := FCore.LoadIndex(report);
  if n <= 0 then
    begin
      SetStatus('载入失败');
      Append('失败：索引文件读不进来（' + report + '）');
      Exit;
    end;
  Append(Format('索引载入：%d 篇 · 词表 %d 个 · %d 字节',
    [n, FCore.TermCount, FCore.IndexSize]));
  lblResult.Caption := Format('结果：已载入 %d 篇，词表 %d 个', [n, FCore.TermCount]);
  SetStatus(Format('载入完成：%d 篇 / %d 词', [n, FCore.TermCount]));
end;

procedure TSearchForm.RunSearch;
var
  hits: TSearchHitInfos;
  detail: string;
  i: Integer;
  snippet: string;
begin
  SetStatus('正在搜索 ...');
  Application.ProcessMessages;
  ShowQueryFeatures;
  hits := FCore.Search(QueryText, TopDocs, detail);
  memResult.Lines.BeginUpdate;
  try
    memResult.Lines.Clear;
    if Length(hits) = 0 then
      begin
        Append('没有命中：这段话的特征词在库里都不存在，或者库还没建。');
        Append(Format('用时 %d ms', [FCore.SearchMs]));
      end
    else
      begin
        for i := 0 to Length(hits) - 1 do
          begin
            if Length(hits[i].Text) > SnippetChars then
                snippet := Copy(hits[i].Text, 1, SnippetChars) + '...'
            else
                snippet := hits[i].Text;
            Append(Format('第 %d 名 · 余弦相似度 %.4f · 文档编号 %d',
              [i + 1, hits[i].Score, hits[i].DocID]));
            Append('     ' + snippet);
          end;
        Append(Format('命中 %d 篇 · 取前 %d 篇 · 用时 %d ms',
          [Length(hits), TopDocs, FCore.SearchMs]));
      end;
  finally
    memResult.Lines.EndUpdate;
  end;
  SetStatus(Format('搜索完成：命中 %d 篇，用时 %d ms', [Length(hits), FCore.SearchMs]));
end;

procedure TSearchForm.DoBuildClick(Sender: TObject);
begin
  RunBuild;
end;

procedure TSearchForm.DoLoadClick(Sender: TObject);
begin
  RunLoad;
end;

procedure TSearchForm.DoSearchClick(Sender: TObject);
begin
  RunSearch;
end;

procedure TSearchForm.DoRunAllClick(Sender: TObject);
begin
  { The order is the point: the last search answers from the file that RunLoad
    reopened, so a broken serialiser cannot hide behind the in-memory index. }
  RunBuild;
  RunLoad;
  RunSearch;
end;

procedure TSearchForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TSearchForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop holding a dead object, so
    hide it and let the loop end. }
  Action := caHide;
  Application.Terminate;
end;

function TSearchForm.WriteCsv(const FileName, Query: string;
  const TopN: Integer): Boolean;
var
  lines: TStringList;
  hits: TSearchHitInfos;
  detail: string;
  i: Integer;
  snippet: string;
begin
  Result := False;
  if FCore = nil then
      Exit;
  hits := FCore.Search(Query, TopN, detail);
  lines := TStringList.Create;
  try
    { The query is quoted on every row so a file with several searches stays
      readable; the header says what the run was. }
    lines.Add('查询,排名,文档号,得分,摘要');
    for i := 0 to High(hits) do
      begin
        snippet := StringReplace(hits[i].Text, #13#10, ' ', [rfReplaceAll]);
        snippet := StringReplace(snippet, #10, ' ', [rfReplaceAll]);
        snippet := StringReplace(snippet, '"', '""', [rfReplaceAll]);
        if Length(snippet) > 120 then
            snippet := Copy(snippet, 1, 120) + '...';
        lines.Add(Format('"%s",%d,%d,%.6f,"%s"',
          [StringReplace(Query, '"', '""', [rfReplaceAll]),
           i + 1, hits[i].DocID, hits[i].Score, snippet]));
      end;
    Result := SaveUtf8Text(FileName, lines.Text);
  finally
    lines.Free;
  end;
end;

function TSearchForm.SaveWindowShot(const FileName: string): Boolean;
begin
  Result := SaveFormPng(Self, FileName);
end;

function TSearchForm.SaveResultShot(const FileName: string): Boolean;
var
  bmp: TBitmap;
begin
  { preview.png is the pane that matters, painted by the control itself. }
  bmp := TBitmap.Create;
  try
    bmp.SetSize(memResult.Width, memResult.Height);
    bmp.Canvas.Brush.Color := memResult.Color;
    bmp.Canvas.FillRect(0, 0, bmp.Width, bmp.Height);
    memResult.PaintTo(bmp.Canvas, 0, 0);
    Result := SaveBitmapPng(bmp, FileName);
  finally
    bmp.Free;
  end;
end;

procedure TSearchForm.CaptureShot(const ShotArg: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveWindowShot(ShotArg) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TSearchForm.RunSelfTest: Integer;
var
  checks: TPortChecks;
  detail, featuresTxt: string;
  snippet: string;
  n, i, docID, sampleMs: Integer;
  hits, selfHits, noHits: TSearchHitInfos;
  selfDoc: string;
  same: Boolean;
begin
  checks := TPortChecks.Create;
  try
    RunBuild;

    checks.Check('pipeline-ready', FCore.Pipeline.Ready_,
      'ready=' + BoolToStr(FCore.Pipeline.Ready_, True) + ' ' + FCore.DataInfo);
    n := FCore.DocCount;
    checks.Check('index-built', n > 0,
      'docs=' + IntToStr(n) + ' terms=' + IntToStr(FCore.TermCount));
    checks.Check('index-file-written', FCore.IndexExists,
      'bytes=' + IntToStr(FCore.IndexSize));
    if (n <= 0) or (not FCore.IndexExists) then
      begin
        memResult.Lines.Add('FAIL  preconditions: no index in memory or on disk');
        Result := checks.FailCount;
        Exit;
      end;

    { The weighted features are the contract of the ranking, so they are checked
      before any score is looked at. }
    i := FCore.Features(FCore.SampleQuery, TopFeatures, featuresTxt);
    checks.Check('query-features', i > 0, 'terms=' + IntToStr(i) + '  ' + featuresTxt);

    { Searching a document with its own text must return that document first
      with cosine 1: any other answer means the vectors or the ranking are off. }
    docID := FCore.FindDocWith('杜拉');
    if docID < 0 then
        docID := 0;
    selfDoc := FCore.DocText(docID);
    selfHits := FCore.Search(selfDoc, 3, detail);
    if Length(selfHits) > 0 then
      begin
        checks.Check('search-self-top1', selfHits[0].DocID = docID,
          Format('doc=%d top=%d score=%.6f', [docID, selfHits[0].DocID, selfHits[0].Score]));
        checks.Check('search-self-unit', Abs(selfHits[0].Score - 1.0) < 1e-6,
          Format('score=%.6f', [selfHits[0].Score]));
      end
    else
      begin
        checks.Check('search-self-top1', False, 'no hit for a document of this index');
        checks.Check('search-self-unit', False, 'no score');
      end;

    { A real passage: it has to reach documents, and the list has to come back
      with non-increasing scores and no more rows than asked for. }
    hits := FCore.Search(FCore.SampleQuery, TopDocs, detail);
    { Read the elapsed time of the query that matters right after it ran: a later
      call (the no-match probe) would overwrite FCore.SearchMs and the speed
      check would then be measuring the wrong search. }
    sampleMs := FCore.SearchMs;
    checks.Check('search-query-hits', Length(hits) > 0, detail);
    same := True;
    for i := 0 to Length(hits) - 2 do
      if hits[i + 1].Score > hits[i].Score + 1e-9 then
          same := False;
    checks.Check('search-scores-descending', same, 'sorted by cosine, best first');
    checks.Check('search-topn-respected', Length(hits) <= TopDocs,
      Format('hits=%d limit=%d', [Length(hits), TopDocs]));
    if Length(hits) > 0 then
        checks.Check('search-top-has-topic', Pos('杜拉', hits[0].Text) > 0,
          'top doc: ' + Copy(hits[0].Text, 1, 40))
    else
        checks.Check('search-top-has-topic', False, 'no hit');

    { A passage of tokens the corpus never saw must return nothing, not a random
      best effort. }
    noHits := FCore.Search('zzzqqq xxxvvv kkkjjj', TopDocs, detail);
    checks.Check('search-no-match', Length(noHits) = 0, detail);

    { Reload the file into a separate index and compare the top hit: the saved
      database has to reproduce the in-memory answer. }
    same := FCore.VerifyReload(FCore.SampleQuery, detail);
    checks.Check('reload-same-answer', same, detail);

    { Speed is part of "it is a database": one query over the whole store has to
      stay in interactive range. }
    checks.Check('search-fast', sampleMs < 2000,
      Format('elapsed_ms=%d', [sampleMs]));

    memResult.Lines.Clear;
    memResult.Lines.Text := checks.Report;

    { Leave the window showing the feature at work, not only the check list, so
      a screenshot of the run carries both evidence and a real answer. }
    ShowQueryFeatures;
    hits := FCore.Search(FCore.SampleQuery, 3, detail);
    memResult.Lines.Add('');
    memResult.Lines.Add('--- 检索预览：示例查询的前 ' + IntToStr(Length(hits)) + ' 名 ---');
    for i := 0 to Length(hits) - 1 do
      begin
        memResult.Lines.Add(Format('[%d] score=%.4f  doc=%d',
          [i + 1, hits[i].Score, hits[i].DocID]));
        if Length(hits[i].Text) > SnippetChars then
            snippet := Copy(hits[i].Text, 1, SnippetChars) + '...'
        else
            snippet := hits[i].Text;
        memResult.Lines.Add('     ' + snippet);
      end;
    lblResult.Caption := Format('结果：%d 项自检 + 检索预览',
      [checks.PassCount + checks.FailCount]);
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项，检索 %d ms',
      [checks.PassCount, checks.FailCount, FCore.SearchMs]));
    Result := checks.FailCount;
  finally
    checks.Free;
  end;
end;

procedure TSearchForm.DoClicks;
var
  lines: TStringList;
  shotFile: string;
  clicked, startLines: Integer;
begin
  { The self-test calls the core directly; this mode presses the real buttons so
    the wiring from click to handler to memo is covered as well. }
  RunBuild;
  Show;
  Application.ProcessMessages;
  startLines := memResult.Lines.Count;
  clicked := 0;
  btnBuild.Click;
  Inc(clicked);
  btnLoad.Click;
  Inc(clicked);
  btnSearch.Click;
  Inc(clicked);
  btnRunAll.Click;
  Inc(clicked);
  Application.ProcessMessages;
  Sleep(200);
  shotFile := ExeSideFile('clicks.png');
  SaveWindowShot(shotFile);
  lines := TStringList.Create;
  try
    lines.Add('CLICKS=' + IntToStr(clicked));
    lines.Add('MEMO_GROWTH=' + IntToStr(memResult.Lines.Count - startLines));
    lines.Add('STATUS=' + lblStatus.Caption);
    lines.Add('FEATURES=' + memFeature.Text);
    lines.Add('shot=' + shotFile);
    lines.Add('--- memo ---');
    lines.AddStrings(memResult.Lines);
    SaveUtf8Text(ExeSideFile('clicks.txt'), lines.Text);
  finally
    lines.Free;
  end;
  Halt(0);
end;

procedure TSearchForm.Execute;
var
  reportFile, uiFile, previewFile, shotArg, csvFile: string;
  failCount: Integer;
  lines: TStringList;
begin
  { A real passage, so the window opens on a query and a filled feature pane
    instead of a placeholder. }
  memQuery.Text := FCore.SampleQuery;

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
      csvFile := ExeSideFile('search.csv');
      try
        failCount := RunSelfTest;
        if not WriteCsv(csvFile, FCore.SampleQuery, 10) then
            Inc(failCount);

        Show;
        Application.ProcessMessages;
        Sleep(200);
        if not SaveResultShot(previewFile) then
            Inc(failCount);
        if not SaveWindowShot(uiFile) then
            Inc(failCount);

        lines := TStringList.Create;
        try
          { The report is the memo text, so what the window shows is exactly what
            the file records and a passing self-test cannot hide an empty pane. }
          lines.Text := memResult.Lines.Text;
          lines.Add('CHECKS_SOURCE=window');
          lines.Add('index=' + FCore.IndexPath);
          lines.Add('csv=' + csvFile);
          lines.Add('preview=' + previewFile);
          lines.Add('ui=' + uiFile);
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
      { Build and search before capturing: a shot of an empty pane documents
        nothing. }
      RunBuild;
      RunLoad;
      RunSearch;
      if shotArg = '' then
          shotArg := ExeSideFile('screen.png');
      CaptureShot(shotArg);
    end;

  Show;
  Application.ProcessMessages;
  RunBuild;
  Application.Run;
end;

end.
