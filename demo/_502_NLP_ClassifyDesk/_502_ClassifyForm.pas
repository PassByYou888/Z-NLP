unit _502_ClassifyForm;

{
  Demo 502 - classify desk, the visible half.  Lazarus/LCL edition.

  Ported from S:\NLP_Demo\_502_NLP_ClassifyDesk\_502_ClassifyForm.pas.

  The window is the same one screen: build a labeled set from the shipped
  reviews, train, measure on held out lines, then classify live text and
  compare two texts.  Every button calls TClassifyCore and --selftest calls the
  same code, so the acceptance report can only pass if the real path works.

  What changed, and why:
    * VCL controls became LCL controls one for one; the layout lives in
      _502_ClassifyForm.lfm and is never built in code.
    * Z.NLP.DemoUI / _502_Simple (empty or VCL-only on FPC) are replaced by
      NLPDemo.Kit: readable palette, label metrics, PNG capture, UTF-8 writer.
    * TDemoChecks from _502_Support became TPortChecks in the kit; the report
      format (CHECKS= / TOTAL_FAIL= / result=) is unchanged so a runner that
      reads the Delphi reports still works.
    * preview.png used to be cropped out of the form image with client
      coordinates that ignore the window border.  LCL can paint a control into a
      canvas directly, so the crop is now exact: memResult.PaintTo.
    * TEncoding.UTF8 is replaced by SaveUtf8Text (measured: an FPC string here
      already holds UTF-8 bytes, UTF8Encode would double encode them).
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types, LCLType,
  Forms, Controls, StdCtrls, ExtCtrls, Graphics, Dialogs,
  NLPDemo.Kit,
  _502_ClassifyCore,
  Z.NLP.Env, Z.NLP.Bayes, Z.NLP.Vector;

type
  TClassifyForm = class(TForm)
  published
    { The whole window is streamed from _502_ClassifyForm.lfm.  The controls sit
      in the published section so the IDE shows the real layout, and each one
      carries the anchors that keep the four panes in place on resize. }
    lblTitle: TLabel;
    lblUsage: TLabel;
    btnClose: TButton;
    btnBuild: TButton;
    btnTrain: TButton;
    btnEval: TButton;
    btnClassify: TButton;
    btnSim: TButton;
    btnRunAll: TButton;
    lblStatus: TLabel;
    lblInput: TLabel;
    memInput: TMemo;
    lblCompare: TLabel;
    memCompare: TMemo;
    lblResult: TLabel;
    memResult: TMemo;
    lblRead: TLabel;
    memRead: TMemo;
    memInfo: TMemo;

    { LCL resolves the names written in the .lfm through published method RTTI,
      exactly like the VCL streamer did. }
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoBuildClick(Sender: TObject);
    procedure DoTrainClick(Sender: TObject);
    procedure DoEvalClick(Sender: TObject);
    procedure DoClassifyClick(Sender: TObject);
    procedure DoSimClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
  private
    FCore: TClassifyCore;
    FStatusText: string;
    procedure SetStatus(const Text: string);
    procedure Append(const Text: string);
    function Configure: Boolean;
    procedure RunBuild;
    procedure RunTrain;
    procedure RunEvaluate;
    procedure RunClassify;
    procedure RunSimilarity;
    function RunSelfTest: Integer;
    function WriteCsv(const FileName: string): Boolean;
    function SaveWindowShot(const FileName: string): Boolean;
    function SaveResultShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotArg: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
    procedure Execute;
  end;

var
  ClassifyForm: TClassifyForm;

implementation

{$R *.lfm}

const
  { A review longer than the memo width is truncated for display only; the
    classifier still sees what the box holds. }
  MaxInputChars = 4000;

{ The core reports one machine readable line per step ("trained=1200 vocab=14040
  ...").  That line is what the self test checks, but a person reading the result
  pane cannot tell a term count from a document count, which is exactly how the
  demo looked opaque.  These helpers turn the same numbers into sentences; the
  numbers themselves are unchanged. }
procedure Split_Report_(const S: string; out Keys, Vals: TStringList);
var
  I, Start, Depth: Integer;
  Tok, K, V: string;

  procedure Push(const T: string);
  var
    P: Integer;
  begin
    if T = '' then
        Exit;
    P := Pos('=', T);
    if P = 0 then
      begin
        Keys.Add(T);
        Vals.Add('');
      end
    else
      begin
        Keys.Add(Copy(T, 1, P - 1));
        Vals.Add(Copy(T, P + 1, Length(T)));
      end;
  end;

begin
  Keys := TStringList.Create;
  Vals := TStringList.Create;
  Tok := '';
  Depth := 0;
  Start := 1;
  for I := 1 to Length(S) do
    begin
      if S[I] = '(' then
          Inc(Depth)
      else if S[I] = ')' then
          Dec(Depth)
      else if (S[I] = ' ') and (Depth = 0) then
        begin
          if Tok = '' then
              Tok := Copy(S, Start, I - Start);
          Push(Tok);
          Tok := '';
          Start := I + 1;
          Continue;
        end;
      if (I = Length(S)) and (Tok = '') then
          Tok := Copy(S, Start, I - Start + 1);
    end;
  Push(Trim(Tok));
end;

function Val_Of_(const Keys, Vals: TStringList; const Key: string): string;
var
  I: Integer;
begin
  { A plain '=' loop, not TStringList.IndexOf: the report keys are ASCII machine
    tokens, exact match is the correct semantics, and IndexOf goes through the
    locale aware AnsiCompareText which raised EOSError 6 ("handle is invalid")
    in this GUI process before the message loop had run.  Exact compare also
    cannot be fooled by case folding of a Chinese key. }
  Result := '';
  for I := 0 to Keys.Count - 1 do
      if Keys[I] = Key then
        begin
          Result := Vals[I];
          Exit;
        end;
end;

function Int_Text_(const T: string): string;
var
  N: Int64;
begin
  if TryStrToInt64(T, N) then
      Result := FormatFloat('#,##0', N)
  else
      Result := T;
end;

{ "accuracy=0.9250 correct=370 total=400" is already one fact per key, so the
  split / evaluate lines are read straight out of the token map. }
function Explain_(const Kind, Report: string): string;
var
  Keys, Vals: TStringList;

  function V(const K: string): string;
  begin
    Result := Val_Of_(Keys, Vals, K);
  end;

  function Share_(const Hit, Total: string): string;
  var
    H, T: Integer;
  begin
    Result := '';
    if TryStrToInt(Hit, H) and TryStrToInt(Total, T) and (T > 0) then
        Result := Format('（%.1f%%）', [100.0 * H / T]);
  end;

  function Class_Name(const S: string): string;
  begin
    if S = 'positive' then
        Result := '正类 positive'
    else if S = 'negative' then
        Result := '负类 negative'
    else
        Result := S;
  end;

begin
  Result := Report;
  if (Report = '') or (Pos('=', Report) = 0) then
    begin
      { The core speaks English on the failure paths; the window should not. }
      if Pos('not trained', Report) > 0 then
          Result := '模型还没训练，请先点「训练」'
      else if Pos('empty text', Report) > 0 then
          Result := '文本框是空的，先粘一段评论'
      else if Pos('no training lines', Report) > 0 then
          Result := '没有训练数据，请先点「构建数据集」'
      else if Pos('no held out', Report) > 0 then
          Result := '没有留出集，先构建数据集再评测';
      Exit;
    end;

  Split_Report_(Report, Keys, Vals);
  try
    if Kind = 'pipeline' then
      begin
        Result := Format('资源就位：停用词 %s · 词频 %s · 领域词 %s · IDF %s（共 %s 类）',
          [Int_Text_(V('stop')), Int_Text_(V('freq')), Int_Text_(V('domain')),
           Int_Text_(V('idf')), V('resources')]) + sLineBreak +
          '数据根 ' + V('data') + ' · 状态 ' +
          IfThenStr(V('ready') = 'True', '就绪', '未就绪');
      end
    else if Kind = 'split' then
      begin
        Result := Format('训练集 %s 篇：正 %s / 负 %s', [V('train'), V('train_pos'), V('train_neg')]) +
          sLineBreak +
          Format('测试集 %s 篇：正 %s / 负 %s（与训练不重叠）',
            [V('test'), V('test_pos'), V('test_neg')]) +
          sLineBreak + '语料 ' + V('files');
      end
    else if Kind = 'train' then
      begin
        Result := Format('已训练 %s 篇 · 模型内文档 %s · 类别 %s',
          [V('trained'), V('docs_in_model'), V('classes')]) + sLineBreak +
          Format('词表 %s 词 · IDF 文档 %s 篇 / %s 项',
            [Int_Text_(V('vocab')), V('idf_docs'), Int_Text_(V('idf_terms'))]);
      end
    else if Kind = 'evaluate' then
      begin
        Result := Format('留出集准确率 %s%%（%s / %s）',
          [FormatFloat('0.00', StrToFloatDef(V('accuracy'), 0) * 100),
           V('correct'), V('total')]) + sLineBreak +
          Format('正类 %s / %s%s · 负类 %s / %s%s',
            [V('pos_hit'), V('pos_total'), Share_(V('pos_hit'), V('pos_total')),
             V('neg_hit'), V('neg_total'), Share_(V('neg_hit'), V('neg_total'))]);
      end
    else if Kind = 'classify' then
      begin
        Result := '判定：' + Class_Name(V('label')) + sLineBreak +
          '两类对数得分 ' + Copy(Report, Pos('[', Report) + 1,
            Pos(']', Report) - Pos('[', Report) - 1) +
          sLineBreak + '（分数越大越像该类；通常为负，越接近 0 越有把握）';
      end
    else if Kind = 'similarity' then
      begin
        Result := Format('余弦相似度 %s —— 左 %s 词 / 右 %s 词',
          [FormatFloat('0.000', StrToFloatDef(V('cosine'), 0)),
           V('terms_left'), V('terms_right')]) + sLineBreak +
          '（1.000 表示用词完全一致，0 表示没有共同的有效词）';
      end;
  finally
    Keys.Free;
    Vals.Free;
  end;
end;

constructor TClassifyForm.Create(AOwner: TComponent);
begin
  { Create, not CreateNew: Application.CreateForm calls this constructor, which
    is also the one that loads the .lfm resource, so field setup has to live
    here or FCore stays nil. }
  inherited Create(AOwner);
  FCore := TClassifyCore.Create;
end;

destructor TClassifyForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TClassifyForm.SetupDemo;
begin
  Application.Title := 'NLP 502 分类工作台';
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  SetStatus('启动中 ...');
  Execute;
end;

procedure TClassifyForm.SetStatus(const Text: string);
begin
  FStatusText := Text;
  lblStatus.Caption := Text;
  lblStatus.Hint := Text;
end;

procedure TClassifyForm.Append(const Text: string);
begin
  memResult.Lines.Add(Text);
end;

function TClassifyForm.Configure: Boolean;
var
  Report: string;
begin
  SetStatus('正在加载 nlp_data ...');
  Application.ProcessMessages;
  Result := FCore.InitPipeline(Report);
  Append(Explain_('pipeline', Report));
  if not Result then
    begin
      SetStatus('流水线未就绪');
      Exit;
    end;
  RunBuild;
  RunTrain;
  Result := FCore.Trained;
end;

procedure TClassifyForm.RunBuild;
var
  Report: string;
  Count: Integer;
begin
  Count := FCore.BuildLabeledSet(Report);
  Append(Explain_('split', Report));
  { Seed both boxes with real reviews: kind 1 is a held out positive review,
    kind 2 a training negative one, so the similarity number has a meaning
    before the user types anything. }
  memInput.Text := Copy(FCore.SampleText(1), 1, MaxInputChars);
  memCompare.Text := Copy(FCore.SampleText(2), 1, MaxInputChars);
  SetStatus(Format('数据集已构建：训练 %d 条，测试 %d 条', [Count, FCore.TestCount]));
  EvidenceNote(Format('build train=%d test=%d', [Count, FCore.TestCount]));
end;

procedure TClassifyForm.RunTrain;
var
  Report: string;
  Count: Integer;
begin
  Count := FCore.Train(Report);
  Append(Explain_('train', Report));
  SetStatus(Format('已训练 %d 条样本', [Count]));
  EvidenceNote('train ' + Report);
end;

procedure TClassifyForm.RunEvaluate;
var
  Report: string;
  Acc: Double;
begin
  Acc := FCore.Evaluate(Report);
  Append(Explain_('evaluate', Report));
  SetStatus(Format('留出集准确率 = %.4f', [Acc]));
  EvidenceNote('evaluate ' + Report);
end;

procedure TClassifyForm.RunClassify;
var
  Label_, Detail: string;
  Ok: Boolean;
begin
  Ok := FCore.Classify(memInput.Text, Label_, Detail);
  if not Ok then
    begin
      Append('FAIL  classify: ' + Detail);
      SetStatus('分类失败');
      Exit;
    end;
  Append(Explain_('classify', Format('label=%s [%s]', [Label_, Detail])));
  SetStatus('判定为 ' + Label_);
end;

procedure TClassifyForm.RunSimilarity;
var
  Sim: Double;
  Detail: string;
begin
  Sim := FCore.Similarity(memInput.Text, memCompare.Text, Detail);
  Append(Explain_('similarity', Detail));
  SetStatus(Format('余弦相似度 = %.6f', [Sim]));
end;

procedure TClassifyForm.DoBuildClick(Sender: TObject);
var
  Report: string;
begin
  if not FCore.InitPipeline(Report) then
    begin
      Append('FAIL  pipeline: ' + Report);
      Exit;
    end;
  RunBuild;
end;

procedure TClassifyForm.DoTrainClick(Sender: TObject);
begin
  RunTrain;
end;

procedure TClassifyForm.DoEvalClick(Sender: TObject);
begin
  RunEvaluate;
end;

procedure TClassifyForm.DoClassifyClick(Sender: TObject);
begin
  RunClassify;
end;

procedure TClassifyForm.DoSimClick(Sender: TObject);
begin
  RunSimilarity;
end;

procedure TClassifyForm.DoRunAllClick(Sender: TObject);
begin
  { Reuse the same handlers the buttons use, in reading order: data set, model,
    honest score, then the two single-sample demos. }
  DoBuildClick(Sender);
  DoTrainClick(Sender);
  DoEvalClick(Sender);
  DoClassifyClick(Sender);
  DoSimClick(Sender);
end;

procedure TClassifyForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TClassifyForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form; freeing it here leaves the
    message loop holding a dead form.  Hide it and let the loop end. }
  Action := caHide;
  Application.Terminate;
end;

function TClassifyForm.WriteCsv(const FileName: string): Boolean;
var
  Body, Line_: string;
  Kind: Integer;
  Txt, Label_, Detail: string;

  function Csv(const V: string): string;
  begin
    Result := '"' + StringReplace(V, '"', '""', [rfReplaceAll]) + '"';
  end;

begin
  Result := False;
  if FCore = nil then
      Exit;
  Body := '"用例","期望标签","预测标签","分数明细","正文"' + sLineBreak;
  { 0 = training positive, 1 = held out line, 2 = training negative: the same
    three the window puts in the compare pane, so file and screen agree. }
  for Kind := 0 to 2 do
    begin
      Txt := FCore.SampleText(Kind);
      if Txt = '' then
          Continue;
      if not FCore.Classify(Txt, Label_, Detail) then
          Continue;
      Line_ := Format('%d,%s,%s,%s,%s',
        [Kind + 1, FCore.SampleLabel(Kind), Label_, Csv(Detail), Csv(Txt)]);
      Body := Body + Line_ + sLineBreak;
    end;
  if Trim(memInput.Text) <> '' then
    if FCore.Classify(memInput.Text, Label_, Detail) then
        Body := Body + Format('"输入框","","%s",%s,%s', [Label_, Csv(Detail),
          Csv(Trim(memInput.Text))]) + sLineBreak;
  Result := SaveUtf8Text(FileName, Body);
end;

function TClassifyForm.SaveWindowShot(const FileName: string): Boolean;
begin
  Result := SaveFormPng(Self, FileName);
end;

function TClassifyForm.SaveResultShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
  Result := False;
  if (memResult.Width <= 0) or (memResult.Height <= 0) then
      Exit;
  Crop := TBitmap.Create;
  try
    Crop.SetSize(memResult.Width, memResult.Height);
    { PaintTo paints the control itself, so the crop cannot drift by the width
      of the window border the way a form image crop would. }
    memResult.PaintTo(Crop.Canvas, 0, 0);
    Result := SaveBitmapPng(Crop, FileName);
  finally
    Crop.Free;
  end;
end;

procedure TClassifyForm.CaptureShot(const ShotArg: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveWindowShot(ShotArg) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TClassifyForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  Doc: string;
  Label_, Detail: string;
  Sim: Double;
  Acc: Double;
  LineCount: Integer;
  IdfDocs1, IdfDocs2: Integer;
  Acc2: Double;
begin
  Checks := TPortChecks.Create;
  try
    { Order matters and it is not cosmetic: the five dictionaries are loaded by
      a background thread during unit initialisation, and TNLP_Pipeline.Init_
      calls WaitFastGBKInit / WaitGBKMediaInit.  Reading the corpus before that
      wait produced a race that surfaced as EOSError "handle is invalid" from a
      completely unrelated line, so the demo always initialises first - which is
      also what the buttons do. }
    EvidenceNote('selftest.configure');
    Configure;

    Checks.Check('pipeline-ready', FCore.Pipeline.Ready_,
      'ready=' + BoolToStr(FCore.Pipeline.Ready_, True));
    Checks.Check('labeled-set-built', (FCore.TrainCount > 0) and (FCore.TestCount > 0),
      Format('train=%d test=%d', [FCore.TrainCount, FCore.TestCount]));
    if (not FCore.Pipeline.Ready_) or (FCore.TrainCount = 0) then
      begin
        memResult.Lines.Add('FAIL  preconditions: no data or no training lines');
        Result := Checks.FailCount;
        Exit;
      end;

    Checks.Check('model-trained', FCore.Trained and (FCore.Pipeline.Bayes.DocumentCount_ > 0),
      Format('fitted=%s docs=%d classes=%d',
        [BoolToStr(FCore.Trained, True), FCore.Pipeline.Bayes.DocumentCount_,
         FCore.Pipeline.Bayes.ClassCount_]));

    Acc := FCore.Evaluate(Detail);
    Append('evaluate: ' + Detail);
    { The floor is deliberately low.  This is a two class model over 1200
      training lines of long reviews; anything under 0.60 would mean the split
      or the labels are broken rather than the model being weak. }
    Checks.Check('accuracy-above-floor', (Acc >= 0.60) and (Acc <= 1.0),
      Format('accuracy=%.4f', [Acc]));

    { Refitting must not accumulate.  A second Train press has to reproduce the
      same document count and the same accuracy; this is the check that proves
      TNLP_TFIDF.Clear_ actually resets the statistics. }
    IdfDocs1 := FCore.Pipeline.IdF.DocumentCount_;
    RunTrain;
    IdfDocs2 := FCore.Pipeline.IdF.DocumentCount_;
    Acc2 := FCore.Evaluate(Detail);
    Checks.Check('refit-not-accumulating', (IdfDocs1 = IdfDocs2) and (Abs(Acc2 - Acc) < 1e-9),
      Format('idf_docs=%d->%d accuracy=%.4f->%.4f', [IdfDocs1, IdfDocs2, Acc, Acc2]));

    { A training review of each class must come back with its own label.  This is
      a sanity check, not a generalisation claim; Evaluate above is the claim. }
    Doc := FCore.SampleText(0);
    FCore.Classify(Doc, Label_, Detail);
    Checks.Check('classify-positive-sample', Label_ = CLASS_POS,
      'label=' + Label_ + ' ' + Detail);

    Doc := FCore.SampleText(2);
    FCore.Classify(Doc, Label_, Detail);
    Checks.Check('classify-negative-sample', Label_ = CLASS_NEG,
      'label=' + Label_ + ' ' + Detail);
    Checks.Check('classify-scores-both-classes',
      (Pos(CLASS_POS + '=', Detail) > 0) and (Pos(CLASS_NEG + '=', Detail) > 0),
      'log scores: ' + Detail);

    { Cosine of a text with itself is exactly 1 for any non empty vector. }
    Doc := FCore.SampleText(1);
    Sim := FCore.Similarity(Doc, Doc, Detail);
    Checks.Check('similarity-self', Abs(Sim - 1.0) < 1e-4, Detail);

    { A positive review against a negative one must not look identical, and the
      cosine must be strictly positive once the local IDF is fitted: a zero here
      would mean Transform_ produced an empty vector. }
    Sim := FCore.Similarity(FCore.SampleText(1), FCore.SampleText(2), Detail);
    Checks.Check('similarity-distinct', (Sim > 0.001) and (Sim < 0.9999), Detail);

    { The pane must actually carry the report; an empty memo would make the
      screenshots meaningless even when every number above is right. }
    memResult.Lines.Clear;
    memResult.Lines.Text := Checks.Report;
    LineCount := memResult.Lines.Count;
    Checks.Check('report-visible-in-window', LineCount >= 10, 'memo_lines=' + IntToStr(LineCount));

    memResult.Lines.Text := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TClassifyForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg, ShotFile, CsvFile: string;
  FailCount, Clicked, StartLines: Integer;
  Lines: TStringList;
begin
  EvidenceNote('execute.start');

  if HasArg('--clicks') then
    begin
      { The selftest calls the core directly; this mode presses the real buttons,
        so the wiring from click to handler to memo is covered as well. }
      EvidenceNote('execute.clicks');
      Configure;
      Show;
      Application.ProcessMessages;
      StartLines := memResult.Lines.Count;
      Clicked := 0;
      btnBuild.Click;
      Inc(Clicked);
      btnTrain.Click;
      Inc(Clicked);
      btnEval.Click;
      Inc(Clicked);
      btnClassify.Click;
      Inc(Clicked);
      btnSim.Click;
      Inc(Clicked);
      btnRunAll.Click;
      Inc(Clicked);
      Application.ProcessMessages;
      Sleep(200);
      ShotFile := ExeSideFile('clicks.png');
      SaveWindowShot(ShotFile);
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('MEMO_GROWTH=' + IntToStr(memResult.Lines.Count - StartLines));
        Lines.Add('STATUS=' + lblStatus.Caption);
        Lines.Add('shot=' + ShotFile);
        Lines.Add('--- memo ---');
        Lines.AddStrings(memResult.Lines);
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      EvidenceNote('execute.selftest');
      ReportFile := ExeSideFile('selftest.txt');
      UiFile := ExeSideFile('screen.png');
      PreviewFile := ExeSideFile('preview.png');
      CsvFile := ExeSideFile('classify.csv');
      { A GUI process has no console: if an exception reaches the RTL default
        handler, its attempt to print raises EOSError 6 and hides the original
        fault behind "handle is invalid".  Catch here and put the real class and
        message into the evidence log. }
      try
        FailCount := RunSelfTest;
      except
        on E: Exception do
          begin
            EvidenceNote('SELFTEST EXCEPTION ' + E.ClassName + ': ' + E.Message);
            FailCount := 99;
          end;
      end;
      if not WriteCsv(CsvFile) then
          Inc(FailCount);

      Show;
      Application.ProcessMessages;
      Sleep(200);
      if not SaveResultShot(PreviewFile) then
          Inc(FailCount);
      if not SaveWindowShot(UiFile) then
          Inc(FailCount);

      Lines := TStringList.Create;
      try
        Lines.Text := memResult.Lines.Text;
        Lines.Add('CHECKS_SOURCE=window');
        Lines.Add('csv=' + CsvFile);
        Lines.Add('preview=' + PreviewFile);
        Lines.Add('ui=' + UiFile);
        Lines.Add('exe=' + ParamStr(0));
        if Pos('TOTAL_FAIL=', Lines.Text) = 0 then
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
      { Configure first: a shot of an empty window would document nothing. }
      Configure;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  Show;
  Application.ProcessMessages;
  Screen.Cursor := crHourGlass;
  try
    Configure;
  finally
    Screen.Cursor := crDefault;
  end;
  Application.Run;
end;

end.
