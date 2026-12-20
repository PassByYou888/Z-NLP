unit _510_TagForm;

{
  NLP demo 510 - topic tag desk, window side.

  Lazarus/FPC port of _510_TagForm.pas + _510_TagForm.dfm from the Delphi VCL
  project S:\NLP_Demo\_510_NLP_TagDesk.  The window is streamed from
  _510_TagForm.lfm; nothing here builds a control in code, and every control
  that can grow carries Anchors so the layout survives a resize.

  The desk is a four step pipeline over a generated corpus:
    生成语料  build 200 documents, 100 train / 100 test, 40 of them chatter
    训练模型  collect character unigrams + bigrams, count per tag, keep 12 terms
    预测测试集 sweep threshold and margin on the training half, then score the
              test half against the hand written keyword baseline
    导出 CSV  one row per document

  Every number that the self test asserts is visible on screen: the scorecard is
  per tag, the summary is the micro average against the baseline, and the detail
  pane spells out which profile terms fired, so a surprising score can be traced
  to words instead of being taken on faith.
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, DateUtils, Forms, Controls, StdCtrls, Graphics, Grids,
  NLPDemo.Kit,
  _510_TagCore;

type
  TTagForm = class(TForm)
  published
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FGridLabel: TLabel;
    FDetailLabel: TLabel;
    FSummaryLabel: TLabel;
    FCloseButton: TButton;
    FGenButton: TButton;
    FTrainButton: TButton;
    FPredictButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FListMemo: TMemo;
    FGrid: TStringGrid;
    FDetailMemo: TMemo;
    FInfoMemo: TMemo;
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoGenClick(Sender: TObject);
    procedure DoTrainClick(Sender: TObject);
    procedure DoPredictClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoListClick(Sender: TObject);
  private
    FCore: TTagCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    { Coarse marker of the self test stage, so a crash names its own location
      instead of leaving a bare EOSError. }
    FStep: string;
    procedure BuildUI;
    procedure SetStatus(const Text_: string);
    procedure ShowList;
    procedure ShowGrid;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const TestRow: Integer);
    procedure RunGenerate;
    procedure RunTrain;
    procedure RunPredict;
    procedure RunExport;
    function SaveGridShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotFile: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Called from the .lpr: initialise, paint the frame, then dispatch the
      command line.  Must end with Execute, or the command line is ignored. }
    procedure SetupDemo;
    procedure Execute;
    function RunSelfTest: Integer;
  end;

var
  TagForm: TTagForm;

implementation

{$R *.lfm}

const
  GridColumns = 8;
  ColTag = 0;
  ColTrain = 1;
  ColTestTrue = 2;
  ColHits = 3;
  ColPred = 4;
  ColPrec = 5;
  ColRec = 6;
  ColF1 = 7;
  { The list pane is 470 px at font -14 and already carries "#000 [物流 退款] ",
    which leaves room for about twenty four characters. }
  ListChars = 24;

function Short_(const Text_: string; const Len_: Integer): string;
begin
  if CharCount_(Text_) > Len_ then
      Result := Utf8Head_(Text_, Len_) + '…'
  else
      Result := Text_;
end;

constructor TTagForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TTagCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
end;

destructor TTagForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TTagForm.SetupDemo;
var
  initReport: string;
begin
  FCore.Init(initReport);
  BuildUI;
  FixLabelMetrics(Self);
  ApplyReadablePalette(Self);
  SetStatus('就绪：' + initReport);
  Execute;
end;

procedure TTagForm.BuildUI;
begin
  FGrid.ColCount := GridColumns;
  FGrid.RowCount := 1 + TAG_COUNT;
  FGrid.FixedRows := 1;
  FGrid.DefaultRowHeight := 26;
  FGrid.ColWidths[ColTag] := 80;
  FGrid.ColWidths[ColTrain] := 70;
  FGrid.ColWidths[ColTestTrue] := 90;
  FGrid.ColWidths[ColHits] := 64;
  FGrid.ColWidths[ColPred] := 74;
  FGrid.ColWidths[ColPrec] := 104;
  FGrid.ColWidths[ColRec] := 96;
  FGrid.ColWidths[ColF1] := 96;
  FGrid.Cells[ColTag, 0] := '标签';
  FGrid.Cells[ColTrain, 0] := '训练';
  FGrid.Cells[ColTestTrue, 0] := '测试真值';
  FGrid.Cells[ColHits, 0] := '命中';
  FGrid.Cells[ColPred, 0] := '预测数';
  FGrid.Cells[ColPrec, 0] := '精确率';
  FGrid.Cells[ColRec, 0] := '召回率';
  FGrid.Cells[ColF1, 0] := 'F1';

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 510 - 主题标签：没打标签的留言要分到物流 / 退款 / 质量 / 发票 / 账号 / 安装 / 价格 / 售后。关键词表遇到「东西还在中转站，能不能催一下」就漏；这台改成从训练集学词表：每标签挑 12 个自己用得比别处频繁的单字与二元组，命中几个记几分。');
    FInfoMemo.Lines.Add('「生成语料」200 篇（每标签 10 训练 / 10 测试，另 40 篇闲聊真值为空），切分先于一切权重；「训练模型」统计词与标签共现并选词；「预测测试集」只在训练集上扫阈值与边际，再拿留出 100 篇与手写关键词基线同口径比 P/R/F1；「导出 CSV」写 <程序名>_tag.csv（201 行）。');
    FInfoMemo.Lines.Add('要看的不是准确率一个数：micro-F1 要与基线比，闲聊 40 篇必须多数弃权（宁可不答也别乱贴），而「词表漏」那一列是关键词表看不见、模型却捡回来的标签个数 —— 那才是学出来的部分。');
    FInfoMemo.Lines.Add('为什么每个标签要留十二个词：一台只会按 P(词|标签)/P(词|全体) 排名的模型，会把最独特的那一句整句吃进词表 —— 质量一开始只有「做工 粗糙 毛刺」，换成「拆开就是破的」就一个词都命不中，F1 只有 0.27。改成每篇训练文档先各出一个词、再按全局排名补满，质量回到 0.96。');
    FInfoMemo.Lines.Add('诚实边界：语料是生成的，六种说法轮着来，所以 100% 不稀奇；真实工单要重新标注才有意义。点左侧任一行看该篇的八个命中数与命中的具体词。--selftest 写 selftest.txt / screen.png / preview.png，--shot 只截图，都在 exe 同目录。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TTagForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TTagForm.ShowList;
var
  i, idx: Integer;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('测试集：%d 篇（点行看命中词）', [FCore.TestCount_]);
    for i := 0 to FCore.TestCount_ - 1 do
      begin
        idx := FCore.TestDocGrid_(i);
        if idx < 0 then
            Continue;
        FListMemo.Lines.Add(Format('#%.3d [%s] %s',
          [FCore.DocAt_(idx).Index, FCore.TruthText_(idx),
           Short_(FCore.DocAt_(idx).Text, ListChars)]));
      end;
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TTagForm.ShowGrid;
var
  i: Integer;
  stat: TTagStat;
begin
  FGrid.RowCount := 1 + TAG_COUNT;
  for i := 0 to TAG_COUNT - 1 do
    begin
      stat := FCore.Stat_(TTagKind(i));
      FGrid.Cells[ColTag, i + 1] := FCore.TagName_(TTagKind(i));
      FGrid.Cells[ColTrain, i + 1] := IntToStr(stat.TrainDocs);
      FGrid.Cells[ColTestTrue, i + 1] := IntToStr(stat.TestTruth);
      FGrid.Cells[ColHits, i + 1] := IntToStr(stat.Hits);
      FGrid.Cells[ColPred, i + 1] := IntToStr(stat.Predicted);
      FGrid.Cells[ColPrec, i + 1] := Format('%.0f%%', [stat.Precision * 100]);
      FGrid.Cells[ColRec, i + 1] := Format('%.0f%%', [stat.Recall * 100]);
      FGrid.Cells[ColF1, i + 1] := Format('%.2f', [stat.F1]);
    end;
  FGrid.Update;
end;

procedure TTagForm.ShowSummary(const Extra: string);
begin
  FSummaryLabel.Caption := Format(
    '汇总：%d 篇 %d/%d · micro P %.1f%% R %.1f%% F1 %.2f · 基线 F1 %.2f（P %.1f%% R %.1f%%）· ' +
    '阈值 %.0f 边际 %.2f · 闲聊弃权 %d/%d · 词表漏 %d 拾回 %d · %d ms',
    [FCore.DocCount_, FCore.TrainCount_, FCore.TestCount_, FCore.MicroP * 100,
     FCore.MicroR * 100, FCore.MicroF1, FCore.BaseMicroF1, FCore.BaseP * 100,
     FCore.BaseR * 100, FCore.Threshold_, FCore.Margin_, FCore.UntaggedAbstained,
     FCore.UntaggedTest, FCore.NoKeyTruth, FCore.NoKeyHits, FCore.Ms]);
  if Extra <> '' then
      FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  ' + Extra;
  FSummaryLabel.Update;
end;

procedure TTagForm.ShowDetail(const TestRow: Integer);
var
  idx, i, top: Integer;
  doc: TTagDoc;
  line: string;
begin
  idx := FCore.TestDocGrid_(TestRow);
  if idx < 0 then
      Exit;
  FShownRow := TestRow;
  doc := FCore.DocAt_(idx);
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    FDetailLabel.Caption := Format('选中测试样本 #%d（第 %d 篇 / 共 %d 篇）',
      [doc.Index, TestRow + 1, FCore.TestCount_]);
    FDetailMemo.Lines.Add('原文： ' + doc.Text);
    FDetailMemo.Lines.Add(Format('真值： %s    预测： %s    %s',
      [FCore.TruthText_(idx), FCore.PredText_(idx),
       IfThenStr(FCore.IsCorrect_(idx), '对', '错')]));
    FDetailMemo.Lines.Add(Format('八个标签的命中数（阈值 %.0f 个）：',
      [FCore.Threshold_]));
    line := '  ';
    for i := 0 to TAG_COUNT - 1 do
      begin
        line := line + Format('%s %.0f  ', [FCore.TagName_(TTagKind(i)),
          FCore.ScoreOf_(idx, TTagKind(i))]);
        if i = 3 then
          begin
            FDetailMemo.Lines.Add(line);
            line := '  ';
          end;
      end;
    FDetailMemo.Lines.Add(line);
    { Why it scored: the strongest tag first, then whatever else the model
      actually predicted, so a wrong answer names its own evidence. }
    top := 0;
    for i := 1 to TAG_COUNT - 1 do
      if FCore.ScoreOf_(idx, TTagKind(i)) > FCore.ScoreOf_(idx, TTagKind(top)) then
          top := i;
    FDetailMemo.Lines.Add(Format('最强 %s：命中 %s',
      [FCore.TagName_(TTagKind(top)),
       FCore.HitTerms_(idx, TTagKind(top), 8)]));
    { The word list itself: a score is only believable if the words are. }
    FDetailMemo.Lines.Add(Format('词表 %s：%s',
      [FCore.TagName_(TTagKind(top)), FCore.ProfileText_(TTagKind(top))]));
    for i := 0 to TAG_COUNT - 1 do
      if (i <> top) and (FCore.ScoreOf_(idx, TTagKind(i)) > 0) then
          FDetailMemo.Lines.Add(Format('次之 %s：命中 %s',
            [FCore.TagName_(TTagKind(i)),
             FCore.HitTerms_(idx, TTagKind(i), 8)]));
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
  FDetailMemo.Update;
end;

procedure TTagForm.RunGenerate;
begin
  FCore.GenerateDocs;
  ShowList;
  FGrid.RowCount := 1;
  FDetailMemo.Lines.Clear;
  FDetailLabel.Caption := '选中测试样本：原文 / 真值 / 预测 / 八个标签的命中数';
  SetStatus(Format('已生成 %d 篇（训练 %d / 测试 %d）',
    [FCore.DocCount_, FCore.TrainCount_, FCore.TestCount_]));
end;

procedure TTagForm.RunTrain;
begin
  if FCore.DocCount_ = 0 then
      FCore.GenerateDocs;
  FCore.TrainModel;
  SetStatus(Format('模型已训练：词典 %d 个特征，八个标签各 %d 个词',
    [FCore.VocabSize_, PROFILE_TERMS]));
end;

procedure TTagForm.RunPredict;
var
  t0: TDateTime;
begin
  if FCore.DocCount_ = 0 then
      FCore.GenerateDocs;
  { Prediction needs a trained model.  The Delphi build trusted the caller and
    scored everything as zero when 预测 was pressed before 训练. }
  if FCore.ProfileCount_(TTagKind(0)) = 0 then
      FStep := 'train';
    FCore.TrainModel;
  t0 := Now;
  FCore.Threshold_ := FCore.TuneThreshold;
  FCore.Measure;
  FCore.Ms := MilliSecondsBetween(Now, t0);
  if FCore.Ms < 1 then
      FCore.Ms := 1;
  ShowList;
  ShowGrid;
  ShowSummary('');
  ShowDetail(0);
  SetStatus(Format('预测完成：测试 F1 %.2f，基线 %.2f，%d ms',
    [FCore.MicroF1, FCore.BaseMicroF1, FCore.Ms]));
end;

procedure TTagForm.RunExport;
var
  detail: string;
begin
  FLastCsv := ExeSideFile('tag.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TTagForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TTagForm.DoTrainClick(Sender: TObject);
begin
  RunTrain;
end;

procedure TTagForm.DoPredictClick(Sender: TObject);
begin
  RunPredict;
end;

procedure TTagForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TTagForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  RunTrain;
  RunPredict;
  RunExport;
end;

procedure TTagForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTagForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form: freeing it here leaves the
    message loop holding a dead form, so hide it and let the loop end. }
  Action := caHide;
  Application.Terminate;
end;

procedure TTagForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if Row > 0 then
      ShowDetail(Row - 1);
end;

procedure TTagForm.DoListClick(Sender: TObject);
var
  y: Integer;
begin
  { The test list is the natural place to click, and the Delphi build only wired
    the scorecard.  CaretPos.Y follows the click, clamped because a click below
    the last line still reports the last line. }
  y := FListMemo.CaretPos.Y;
  if y < 0 then
      y := 0;
  if y > FListMemo.Lines.Count - 1 then
      y := FListMemo.Lines.Count - 1;
  if y >= 0 then
      ShowDetail(y);
end;

function TTagForm.SaveGridShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
  Result := False;
  Crop := TBitmap.Create;
  try
    Crop.Width := FGrid.Width;
    Crop.Height := FGrid.Height;
    FGrid.PaintTo(Crop.Canvas, 0, 0);
    Result := SaveBitmapPng(Crop, FileName);
  finally
    Crop.Free;
  end;
end;

procedure TTagForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TTagForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  detail, covDetail, csvLine: string;
  i, bad, t, t2, taggedTest, predictedTagged, minProfile: Integer;
  lowTrain, lowTest: Integer;
  texts, texts2: array of string;
  stat: TTagStat;
  csvLines: TStringList;
  idx: Integer;
  t0: TDateTime;
begin
  Checks := TPortChecks.Create;
  csvLines := nil;
  FStep := 'start';
  try
    Checks.Check('engine-ready', FCore.Ready_, 'tags=8 docs=' + IntToStr(DOC_COUNT));
    FStep := 'generate';

    { Determinism before measurement: two presses must give the same corpus,
      otherwise no failing number can ever be reproduced. }
    FCore.GenerateDocs;
    SetLength(texts, FCore.DocCount_);
    for i := 0 to FCore.DocCount_ - 1 do
        texts[i] := FCore.DocAt_(i).Text;
    FCore.GenerateDocs;
    SetLength(texts2, FCore.DocCount_);
    for i := 0 to FCore.DocCount_ - 1 do
        texts2[i] := FCore.DocAt_(i).Text;
    bad := 0;
    for i := 0 to High(texts) do
        if texts[i] <> texts2[i] then
            Inc(bad);
    Checks.Check('generation-deterministic', bad = 0, Format('mismatch=%d', [bad]));

    FStep := 'docs-checks';
    Checks.Check('docs-generated', FCore.DocCount_ = DOC_COUNT,
      Format('docs=%d expected=%d', [FCore.DocCount_, DOC_COUNT]));
    Checks.Check('split-100-100',
      (FCore.TrainCount_ = 100) and (FCore.TestCount_ = 100),
      Format('train=%d test=%d', [FCore.TrainCount_, FCore.TestCount_]));

    taggedTest := FCore.TaggedTestDocs_;
    Checks.Check('test-has-tagged-and-chatter',
      (taggedTest >= 70) and ((FCore.TestCount_ - taggedTest) >= 15),
      Format('tagged=%d chatter=%d',
       [taggedTest, FCore.TestCount_ - taggedTest]));

    { Every tag must exist in both halves, or its scorecard row is a lie. }
    bad := 0;
    lowTrain := 99;
    lowTest := 99;
    covDetail := '';
    for t := 0 to TAG_COUNT - 1 do
      begin
        stat := FCore.Stat_(TTagKind(t));
        covDetail := covDetail + Format('%s %d/%d ',
          [FCore.TagName_(TTagKind(t)), stat.TrainDocs, stat.TestTruth]);
        if stat.TrainDocs < lowTrain then
            lowTrain := stat.TrainDocs;
        if stat.TestTruth < lowTest then
            lowTest := stat.TestTruth;
        if stat.TrainDocs < 4 then
            Inc(bad);
        if stat.TestTruth < 4 then
            Inc(bad);
      end;
    Checks.Check('tag-coverage', bad = 0,
      Format('min train=%d test=%d | %s', [lowTrain, lowTest, covDetail]));

    FStep := 'train';
    FCore.TrainModel;

    FStep := 'profiles';
    { Twelve terms are requested per tag; fewer than six means the tag found no
      vocabulary of its own, which is what a broken counter set looks like. }
    minProfile := PROFILE_TERMS;
    for t := 0 to TAG_COUNT - 1 do
        if FCore.ProfileCount_(TTagKind(t)) < minProfile then
            minProfile := FCore.ProfileCount_(TTagKind(t));
    Checks.Check('profiles-learned', minProfile >= 6,
      Format('min_profile_terms=%d of %d', [minProfile, PROFILE_TERMS]));

    FStep := 'tune';
    FCore.Threshold_ := FCore.TuneThreshold;
    FStep := 'measure';
    t0 := Now;
    FCore.Measure;
    FCore.Ms := MilliSecondsBetween(Now, t0);
    if FCore.Ms < 1 then
        FCore.Ms := 1;
    FStep := 'paint';
    ShowList;
    ShowGrid;
    ShowSummary('');
    ShowDetail(0);

    Checks.Check('threshold-tuned',
      (FCore.Threshold_ >= 1.0) and (FCore.Threshold_ <= 6.0),
      Format('threshold=%.2f margin=%.2f', [FCore.Threshold_, FCore.Margin_]));
    Checks.Check('precision', FCore.MicroP >= 0.75,
      Format('%.1f%%', [FCore.MicroP * 100]));
    Checks.Check('recall', FCore.MicroR >= 0.75,
      Format('%.1f%%', [FCore.MicroR * 100]));
    Checks.Check('micro-f1', FCore.MicroF1 >= 0.80, Format('%.2f', [FCore.MicroF1]));
    Checks.Check('beats-baseline', FCore.MicroF1 >= FCore.BaseMicroF1,
      Format('model=%.2f baseline=%.2f', [FCore.MicroF1, FCore.BaseMicroF1]));

    Checks.Check('untagged-abstain',
      FCore.UntaggedAbstained >= FCore.UntaggedTest * 80 div 100,
      Format('%d/%d', [FCore.UntaggedAbstained, FCore.UntaggedTest]));
    Checks.Check('baseline-tags-chatter-at-least-once',
      (FCore.UntaggedBaseline > 0) or (FCore.UntaggedTest = 0),
      Format('baseline tagged %d chatter docs', [FCore.UntaggedBaseline]));

    taggedTest := FCore.TaggedTest;
    predictedTagged := FCore.PredictedTagged;
    Checks.Check('tagged-docs-answered',
      (taggedTest = 0) or (predictedTagged >= taggedTest * 85 div 100),
      Format('%d/%d tagged test docs got a tag', [predictedTagged, taggedTest]));

    bad := 0;
    for i := 0 to FCore.TestCount_ - 1 do
      begin
        idx := FCore.TestDocGrid_(i);
        if idx < 0 then
            Continue;
        t2 := 0;
        for t := 0 to TAG_COUNT - 1 do
          if TTagKind(t) in FCore.DocAt_(idx).Pred then
              Inc(t2);
        if t2 > MAX_TAGS_PER_DOC then
            Inc(bad);
      end;
    Checks.Check('max-three-tags', bad = 0, Format('over_cap=%d', [bad]));

    FStep := 'csv';
    FLastCsv := ExeSideFile('tag.csv');
    Checks.Check('csv-written', FCore.ExportCsv(FLastCsv, detail), detail);
    csvLines := TStringList.Create;
    try
      if FileExists(FLastCsv) then
          csvLines.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', csvLines.Count = FCore.DocCount_ + 1,
        Format('rows=%d', [csvLines.Count]));
      Checks.Check('csv-header',
        (csvLines.Count > 0) and (Pos('真值标签', csvLines[0]) > 0) and
        (Pos('预测标签', csvLines[0]) > 0),
        IfThenStr(csvLines.Count > 0, Utf8Head_(csvLines[0], 30), 'empty file'));
      if csvLines.Count > 1 then
          csvLine := csvLines[1]
      else
          csvLine := '';
    finally
      csvLines.Free;
    end;
    Checks.Check('csv-first-row', Pos('train', csvLine) > 0,
      Utf8Head_(csvLine, 34));

    Checks.Check('speed', FCore.Ms <= 5000, Format('%d ms', [FCore.Ms]));

    { Second line on purpose: the one line summary already fills the width, and
      an appended counter would be clipped off the right edge. }
    FSummaryLabel.Caption := FSummaryLabel.Caption + sLineBreak + '自检：通过 ' +
      IntToStr(Checks.PassCount) + ' 项，失败 ' + IntToStr(Checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [Checks.PassCount, Checks.FailCount, ExtractFileName(FLastCsv)]));
    FReport := Checks.Report;
    Result := Checks.FailCount;
  except
    on E: Exception do
      begin
        { Keep the partial report: the last recorded check plus the stage marker
          says exactly where the desk died. }
        FReport := Checks.Report + sLineBreak + 'crash-step=' + FStep + ' ' +
          E.ClassName + ': ' + E.Message;
        Result := 1;
      end;
  end;
  Checks.Free;
end;

procedure TTagForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotFile, ShotArg: string;
  FailCount, Clicked, I2: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Clicked := 0;
      FGenButton.Click;
      Inc(Clicked);
      FTrainButton.Click;
      Inc(Clicked);
      FPredictButton.Click;
      Inc(Clicked);
      FExportButton.Click;
      Inc(Clicked);
      FRunAllButton.Click;
      Inc(Clicked);
      Application.ProcessMessages;
      Sleep(200);
      ShotFile := ExeSideFile('clicks.png');
      SaveFormPng(Self, ShotFile);
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('DOCS=' + IntToStr(FCore.DocCount_) + ' train=' +
          IntToStr(FCore.TrainCount_) + ' test=' + IntToStr(FCore.TestCount_));
        Lines.Add(Format('MICRO P=%.4f R=%.4f F1=%.4f BASE_F1=%.4f',
          [FCore.MicroP, FCore.MicroR, FCore.MicroF1, FCore.BaseMicroF1]));
        Lines.Add(Format('THRESHOLD=%.0f MARGIN=%.2f', [FCore.Threshold_, FCore.Margin_]));
        Lines.Add(Format('UNTAGGED abstained=%d/%d baseline_tagged=%d',
          [FCore.UntaggedAbstained, FCore.UntaggedTest, FCore.UntaggedBaseline]));
        Lines.Add(Format('NOKEY truth=%d hits=%d MS=%d',
          [FCore.NoKeyTruth, FCore.NoKeyHits, FCore.Ms]));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('shot=' + ExtractFileName(ShotFile));
        Lines.Add('--- grid ---');
        for I2 := 1 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColTag, I2] + ' | ' + FGrid.Cells[ColTrain, I2] +
              ' | ' + FGrid.Cells[ColTestTrue, I2] + ' | ' +
              FGrid.Cells[ColHits, I2] + ' | ' + FGrid.Cells[ColPred, I2] +
              ' | ' + FGrid.Cells[ColPrec, I2] + ' | ' + FGrid.Cells[ColRec, I2] +
              ' | ' + FGrid.Cells[ColF1, I2]);
        Lines.Add('--- detail ---');
        for I2 := 0 to FDetailMemo.Lines.Count - 1 do
            Lines.Add(FDetailMemo.Lines[I2]);
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      ReportFile := ExeSideFile('selftest.txt');
      UiFile := ExeSideFile('screen.png');
      PreviewFile := ExeSideFile('preview.png');
      { A self test that dies must still leave a report behind. }
      try
        FailCount := RunSelfTest;
      except
        on E: Exception do
          begin
            FailCount := 1;
            FReport := 'selftest-crash=FAIL ' + E.ClassName + ': ' + E.Message;
          end;
      end;

      Show;
      Application.ProcessMessages;
      Sleep(200);
      if not SaveGridShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);

      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('docs=%d train=%d test=%d',
          [FCore.DocCount_, FCore.TrainCount_, FCore.TestCount_]));
        Lines.Add(Format('micro P=%.4f R=%.4f F1=%.4f base P=%.4f R=%.4f F1=%.4f',
          [FCore.MicroP, FCore.MicroR, FCore.MicroF1, FCore.BaseP, FCore.BaseR,
           FCore.BaseMicroF1]));
        Lines.Add(Format('threshold=%.2f margin=%.2f untagged=%d/%d base_tagged=%d',
          [FCore.Threshold_, FCore.Margin_, FCore.UntaggedAbstained,
           FCore.UntaggedTest, FCore.UntaggedBaseline]));
        Lines.Add(Format('nokey truth=%d hits=%d ms=%d',
          [FCore.NoKeyTruth, FCore.NoKeyHits, FCore.Ms]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('summary=' + FSummaryLabel.Caption);
        Lines.Add('ui=' + ExtractFileName(UiFile));
        Lines.Add('preview=' + ExtractFileName(PreviewFile));
        Lines.Add('exe=' + ExtractFileName(ParamStr(0)));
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

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunGenerate;
      RunTrain;
      RunPredict;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  { Show first, then work: a window that only appears after the first predict
    looks frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在生成语料并首次训练…');
  RunGenerate;
  RunTrain;
  RunPredict;
  Application.Run;
end;

end.
