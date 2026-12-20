unit _504_TriageCore;

{
  Demo 504 - comment sentiment triage, the half that does not know about any UI.

  Ported from S:\NLP_Demo\_504_NLP_TriageDesk\_504_TriageCore.pas.

  A support inbox is a stream of free text and the first question about every
  message is "how bad is this".  One engine alone answers it badly:

    the lexicon sums weighted words and is transparent, but it reads a long
    complaint as positive because complaints also say 不错 / 还行 / 谢谢;

    the Bayes model is trained on labelled reviews and is far more accurate,
    but its verdict alone does not tell an operator which words carried it.

  So the desk runs both: the lexicon words are the explanation, the Bayes label
  decides the queue, and the agreement rate between the two is printed instead
  of hidden.  Training uses the first 600 reviews of each class and every sample
  comes from the remaining tail, so the accuracy is measured on text the model
  never saw.

  Port notes: TStopwatch does not exist here (DateUtils.MilliSecondsBetween over
  two Now values is the replacement), and the CSV goes through Kit.SaveUtf8Text
  so the BOM is guaranteed regardless of TStrings encoding support.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine, Z.UnicodeMixedLib,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Corpus, Z.NLP.Sentiment, Z.NLP.Bayes,
  Z.NLP.Pipeline, Z.NLP.Env;

type
  { One triaged message.  A record, because the grid only needs these fields. }
  TTriageRow = record
    Index: Integer;
    Text_: string;          // original text, as it was submitted
    Tokens: Integer;        // segmented token count
    LexScore: Double;       // lexicon sentiment score, any real number
    LexPolarity: string;    // 正向 / 负向 / 中性
    LexHits: Integer;       // sentiment words the lexicon matched
    Verdict: string;        // Bayes verdict: 好评 / 差评 / 咨询 / 中性
    Confidence: Double;     // 0..1, margin over the runner-up class
    Keywords: string;       // top three weighted keywords, joined
    Bucket: string;         // 高危 / 关注 / 咨询 / 中性 / 好评
    Agree: Boolean;         // the two engines told the same story
  end;
  TTriageRows = array of TTriageRow;

  TTriageCore = class
  private
    FPipeline: TNLP_Pipeline;
    FRows: TTriageRows;
    FReady: Boolean;
    FTrained: Boolean;
    FTrainingDocs: Integer;
    FHoldoutN: Integer;
    FHoldoutCorrect: Integer;
    FBatchMs: Int64;
    FInputChars: Int64;
    function AnalyzeText(const Text_: string; const Index: Integer): TTriageRow;
    function BucketOf(const Verdict_: string; const Confidence: Double): string;
    { Softmax over the top two log probabilities: how sure the winner is. }
    function Classify_(const Text_: string; out Label_: string;
      out Confidence_: Double): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    { Pin the data root next to the executable, then load the tables.  Without
      that pin Z.NLP.Env climbs from the working directory and can land in the
      shared library tree instead of this demo's own nlp_data. }
    function Init(out Report: string): Boolean;
    property Ready: Boolean read FReady;
    property Pipeline: TNLP_Pipeline read FPipeline;

    { Train on the head of each labelled corpus, measure on the held-out tail. }
    function Train(out Report: string): Integer;
    property Trained: Boolean read FTrained;
    property TrainingDocs: Integer read FTrainingDocs;
    property HoldoutN: Integer read FHoldoutN;
    property HoldoutCorrect: Integer read FHoldoutCorrect;
    function HoldoutPercent: Double;

    { Evenly spaced reviews from the held-out tail plus the neutral requests. }
    function SampleLines(const Lines: TStrings): Integer;

    function AnalyzeOne(const Text_: string): TTriageRow;

    { Analyze every non-empty line of Lines, replacing the previous rows. }
    function RunStrings(const Lines: TStrings; out Report: string): Integer;

    property Rows: TTriageRows read FRows;
    property BatchMs: Int64 read FBatchMs;
    function CharsPerSecond: Integer;
    function AgreementPercent: Double;

    function CountBucket(const Bucket: string): Integer;
    function CountLabel(const Verdict_: string): Integer;

    { UTF-8 CSV so the session leaves a file an operator can open in Excel. }
    function ExportCsv(const FileName: string; out Report: string): Boolean;
  end;

const
  { Head of each corpus becomes the training set, the tail is the test set. }
  TRIAGE_TRAIN_PER_CLASS = 600;
  TRIAGE_HOLDOUT_PER_CLASS = 100;
  TRIAGE_SAMPLE_POS = 20;
  TRIAGE_SAMPLE_NEG = 20;
  { The inquiry class ships with the demo: procedural requests (invoices,
    parcels, addresses, refunds) that carry no praise and no blame.  With only
    two classes every "where is my parcel" reads as a complaint, because the
    model has nowhere else to put it, so a third class is not a luxury here. }
  TRIAGE_INQUIRY_FILE = 'corpus\inquiry_lines.txt';
  TRIAGE_INQUIRY_TRAIN = 90;
  TRIAGE_INQUIRY_HOLDOUT = 20;
  { Neutral lines are service requests: no complaint, no praise. }
  TRIAGE_NEUTRAL_COUNT = 5;
  TRIAGE_NEUTRAL_LINES: array [0..TRIAGE_NEUTRAL_COUNT - 1] of string = (
    '请问发票抬头写错了能不能重开，需要什么材料？',
    '订单显示已发货，但物流信息三天没有更新，麻烦帮我查一下单号。',
    '这本书的目录和页数能发我一份吗，我在决定要不要买。',
    '我想改收货地址，订单还没出库的话可以直接改吗？',
    '客服电话一直占线，请问还有其他联系方式和办公时间？');
  { Queue policy. }
  TRIAGE_BUCKET_HIGH = '高危';
  TRIAGE_BUCKET_WATCH = '关注';
  TRIAGE_BUCKET_NEUTRAL = '中性';
  TRIAGE_BUCKET_GOOD = '好评';
  TRIAGE_BUCKET_ASK = '咨询';
  TRIAGE_LABEL_GOOD = '好评';
  TRIAGE_LABEL_BAD = '差评';
  TRIAGE_LABEL_ASK = '咨询';
  TRIAGE_LABEL_NEUTRAL = '中性';
  { A verdict above this confidence may leave the ordinary queue. }
  TRIAGE_STRONG_CONF = 0.70;

implementation

uses
  Z.FastGBK, Z.GBK, Z.GBKBig, Z.GBKVec, Z.GBKMediaCenter;

function TTriageCore.BucketOf(const Verdict_: string; const Confidence: Double): string;
begin
  { Policy: only a confident complaint wakes somebody up; a weak complaint stays
    on a watch list; confident praise is worth showing; everything else is
    ordinary.  The rule reads the classifier, not the lexicon, because the
    lexicon is length biased and cannot separate a polite complaint from a fan. }
  if Verdict_ = TRIAGE_LABEL_BAD then
    begin
      if Confidence >= TRIAGE_STRONG_CONF then
          Result := TRIAGE_BUCKET_HIGH
      else
          Result := TRIAGE_BUCKET_WATCH;
    end
  else if Verdict_ = TRIAGE_LABEL_GOOD then
    begin
      if Confidence >= TRIAGE_STRONG_CONF then
          Result := TRIAGE_BUCKET_GOOD
      else
          Result := TRIAGE_BUCKET_NEUTRAL;
    end
  else if Verdict_ = TRIAGE_LABEL_ASK then
      { A procedural request has its own desk; it must not page anyone. }
      Result := TRIAGE_BUCKET_ASK
  else
      Result := TRIAGE_BUCKET_NEUTRAL;
end;

constructor TTriageCore.Create;
begin
  inherited Create;
  FPipeline := TNLP_Pipeline.Create;
  SetLength(FRows, 0);
  FReady := False;
  FTrained := False;
  FTrainingDocs := 0;
  FHoldoutN := 0;
  FHoldoutCorrect := 0;
  FBatchMs := 0;
  FInputChars := 0;
end;

destructor TTriageCore.Destroy;
begin
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TTriageCore.Init(out Report: string): Boolean;
var
  here: string;
  loaded: Integer;
begin
  FReady := False;
  here := ExtractFilePath(ParamStr(0)) + 'nlp_data';
  if DirectoryExists(here + '\lexicon') then
      NLP_SetDataRoot_(here);
  loaded := FPipeline.Init_;
  FReady := FPipeline.Ready_;
  { A raw sum grows with document length, so a long mixed review would outrank a
    short angry one.  The desk compares texts of different length, therefore it
    asks the library for the per-hit mean. }
  FPipeline.SentimentAnalyzer.NormalizeByHits := True;
  Report := Format('resources=%d stop=%d freq=%d domain=%d idf=%d sentiment=%d ready=%s',
    [loaded, FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
     FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms, FPipeline.Load.SentimentWords,
     BoolToStr(FReady, True)]);
  Result := FReady;
end;

function TTriageCore.Classify_(const Text_: string; out Label_: string;
  out Confidence_: Double): Boolean;
var
  scores: TNLP_WeightMap;
  names: TListPascalString;
  vals: TNLP_DoubleArray;
  wide, verdict: TUPascalString;
  gap: Double;
begin
  Result := False;
  Label_ := TRIAGE_LABEL_NEUTRAL;
  Confidence_ := 0;
  if Text_ = '' then
      Exit;
  wide := Text_;
  scores := TNLP_WeightMap.Create(NLP_HASH_WORD);
  names := TListPascalString.Create;
  try
    verdict := FPipeline.Classify_(wide, scores);
    Label_ := verdict.Text;
    { Softmax over the top two: with two classes this is exactly
      1 / (1 + exp(runner_up - winner)), the usual binary margin.  Top_ sorts
      descending, so vals[0] is the winner and vals[1] the runner-up. }
    scores.Top_(2, names, vals);
    if Length(vals) >= 2 then
        gap := vals[0] - vals[1]
    else if Length(vals) = 1 then
        gap := 40          // one class only: nothing to compare against
    else
      begin
        gap := 0;
        Label_ := TRIAGE_LABEL_NEUTRAL;
      end;
    Confidence_ := 1 / (1 + Exp(-gap));
    Result := True;
  finally
    DisposeObject([names, scores]);
  end;
end;

function TTriageCore.AnalyzeText(const Text_: string; const Index: Integer): TTriageRow;
var
  tokens: TListPascalString;
  names: TListPascalString;
  weights: TNLP_WeightMap;
  detail: TListPascalString;
  res: TNLP_SentimentResult;
  wide: TUPascalString;
  i: Integer;
  keyText, polarityRaw: string;
begin
  Result.Index := Index;
  Result.Text_ := Text_;
  Result.Tokens := 0;
  Result.LexScore := 0;
  Result.LexPolarity := '中性';
  Result.LexHits := 0;
  Result.Verdict := TRIAGE_LABEL_NEUTRAL;
  Result.Confidence := 0;
  Result.Keywords := '';
  Result.Bucket := TRIAGE_BUCKET_NEUTRAL;
  Result.Agree := False;
  if Trim(Text_) = '' then
      Exit;

  wide := Text_;
  tokens := TListPascalString.Create;
  names := TListPascalString.Create;
  weights := TNLP_WeightMap.Create(NLP_HASH_DOC);
  detail := TListPascalString.Create;
  try
    Result.Tokens := FPipeline.Tokenize_(wide, tokens);
    res := FPipeline.Sentiment_(wide, detail);
    Result.LexScore := res.Score;
    Result.LexHits := res.Hits;
    polarityRaw := res.Polarity.Text;
    if polarityRaw = 'positive' then
        Result.LexPolarity := '正向'
    else if polarityRaw = 'negative' then
        Result.LexPolarity := '负向'
    else
        Result.LexPolarity := '中性';

    if FTrained then
        Classify_(Text_, Result.Verdict, Result.Confidence);
    Result.Bucket := BucketOf(Result.Verdict, Result.Confidence);

    { Two engines agree when the lexicon sign and the classifier label point the
      same way; a neutral side of either engine is not consent. }
    Result.Agree := ((Result.LexPolarity = '正向') and (Result.Verdict = TRIAGE_LABEL_GOOD)) or
      ((Result.LexPolarity = '负向') and (Result.Verdict = TRIAGE_LABEL_BAD));

    { Keywords are the operator's explanation: three weighted terms in
      decreasing order, so a verdict can be argued with. }
    FPipeline.Keywords_(wide, 3, names, weights);
    keyText := '';
    for i := 0 to names.Count - 1 do
      begin
        if i > 0 then
            keyText := keyText + ' / ';
        keyText := keyText + names[i].Text;
      end;
    Result.Keywords := keyText;
  finally
    DisposeObject([detail, weights, names, tokens]);
  end;
end;

function TTriageCore.AnalyzeOne(const Text_: string): TTriageRow;
begin
  Result := AnalyzeText(Text_, 0);
end;

function TTriageCore.Train(out Report: string): Integer;
var
  corpus: TNLP_Corpus;
  posDocs, negDocs, askDocs: TListPascalString;
  posN, negN, askN, correct, n, clsOk, clsN: Integer;

  { Feed the head of a labelled list into the model and return how many lines
    actually went in (a short list stops early instead of trusting a constant). }
  function AddHead_(docs: TListPascalString; const ClassLabel: string; Take: Integer): Integer;
  var
    k: Integer;
    doc: TUPascalString;
  begin
    Result := 0;
    for k := 0 to docs.Count - 1 do
      begin
        if Result >= Take then
            break;
        doc := docs[k];
        FPipeline.Bayes.AddDocument_(doc, ClassLabel);
        Inc(Result);
      end;
  end;

  { Score the tail slice that never entered the model: correct count and size. }
  function ScoreTail_(docs: TListPascalString; const ClassLabel: string; StartAt: Integer;
    Take: Integer; out Scored: Integer): Integer;
  var
    k, st: Integer;
    doc: TUPascalString;
    verdict: string;
    c: Double;
  begin
    Result := 0;
    Scored := 0;
    if docs.Count <= StartAt then
        Exit;
    st := (docs.Count - StartAt) div Take;
    if st < 1 then
        st := 1;
    for k := 0 to Take - 1 do
      begin
        doc := docs[StartAt + k * st];
        if Classify_(doc.Text, verdict, c) and (SameText(verdict, ClassLabel)) then
            Inc(Result);
        Inc(Scored);
      end;
  end;

begin
  Result := 0;
  Report := '';
  FTrained := False;
  FTrainingDocs := 0;
  FHoldoutN := 0;
  FHoldoutCorrect := 0;
  if not FReady then
    begin
      Report := 'pipeline not ready';
      Exit;
    end;
  corpus := TNLP_Corpus.Create;
  posDocs := TListPascalString.Create;
  negDocs := TListPascalString.Create;
  askDocs := TListPascalString.Create;
  try
    corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_pos.txt'), posDocs);
    corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_neg.txt'), negDocs);
    corpus.LoadLines_(NLP_DataPath_(TRIAGE_INQUIRY_FILE), askDocs);

    FPipeline.Bayes.Clear_;
    { The inquiry class has 90 documents against 600 reviews per class, so the
      default class-frequency prior would hand it a Ln(600/90) = 1.9 nat
      handicap and it would lose texts its own vocabulary wins.  UniformPrior
      makes the decision depend on likelihood only; the library exposes the
      switch precisely for class-imbalanced corpora like this one. }
    FPipeline.Bayes.UniformPrior := True;
    posN := AddHead_(posDocs, TRIAGE_LABEL_GOOD, TRIAGE_TRAIN_PER_CLASS);
    negN := AddHead_(negDocs, TRIAGE_LABEL_BAD, TRIAGE_TRAIN_PER_CLASS);
    askN := AddHead_(askDocs, TRIAGE_LABEL_ASK, TRIAGE_INQUIRY_TRAIN);
    FPipeline.Bayes.Train_;
    FTrainingDocs := posN + negN + askN;
    FTrained := FPipeline.Bayes.Fitted_;

    { Held-out accuracy: the slices after each training head were never added to
      the model, so this number is not training-set praise. }
    correct := 0;
    n := 0;
    clsOk := ScoreTail_(posDocs, TRIAGE_LABEL_GOOD, TRIAGE_TRAIN_PER_CLASS,
      TRIAGE_HOLDOUT_PER_CLASS, clsN);
    Inc(correct, clsOk);
    Inc(n, clsN);
    clsOk := ScoreTail_(negDocs, TRIAGE_LABEL_BAD, TRIAGE_TRAIN_PER_CLASS,
      TRIAGE_HOLDOUT_PER_CLASS, clsN);
    Inc(correct, clsOk);
    Inc(n, clsN);
    clsOk := ScoreTail_(askDocs, TRIAGE_LABEL_ASK, TRIAGE_INQUIRY_TRAIN,
      TRIAGE_INQUIRY_HOLDOUT, clsN);
    Inc(correct, clsOk);
    Inc(n, clsN);

    FHoldoutN := n;
    FHoldoutCorrect := correct;
    Result := FTrainingDocs;
    Report := Format('trained=%d labels=%d vocab=%d holdout=%d/%d (%.2f%%)',
      [FTrainingDocs, FPipeline.Bayes.ClassCount_, FPipeline.Bayes.VocabularyCount_,
       FHoldoutCorrect, FHoldoutN, HoldoutPercent]);
  finally
    DisposeObject([askDocs, negDocs, posDocs, corpus]);
  end;
end;

function TTriageCore.HoldoutPercent: Double;
begin
  if FHoldoutN <= 0 then
      Result := 0
  else
      Result := FHoldoutCorrect * 100 / FHoldoutN;
end;

function TTriageCore.SampleLines(const Lines: TStrings): Integer;
var
  corpus: TNLP_Corpus;
  posDocs, negDocs: TListPascalString;
  posTake, negTake, i, step: Integer;
  { A document is one memo line: an embedded line break would be split by the
    edit control and the batch would see more rows than documents. }
  function Flat_(const S: string): string;
  begin
    Result := StringReplace(S, #13#10, ' ', [rfReplaceAll]);
    Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
    Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
    Result := StringReplace(Result, #9, ' ', [rfReplaceAll]);
  end;
begin
  Result := 0;
  if Lines = nil then
      Exit;
  corpus := TNLP_Corpus.Create;
  posDocs := TListPascalString.Create;
  negDocs := TListPascalString.Create;
  try
    corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_pos.txt'), posDocs);
    corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_neg.txt'), negDocs);
    { Every sample comes from beyond the training head, evenly spaced, so the
      window never shows a document the classifier has memorised. }
    posTake := TRIAGE_SAMPLE_POS;
    if posDocs.Count - TRIAGE_TRAIN_PER_CLASS < posTake then
        posTake := posDocs.Count - TRIAGE_TRAIN_PER_CLASS;
    if posTake > 0 then
      begin
        step := (posDocs.Count - TRIAGE_TRAIN_PER_CLASS) div posTake;
        for i := 0 to posTake - 1 do
          begin
            Lines.Add(Flat_(posDocs[TRIAGE_TRAIN_PER_CLASS + i * step].Text));
            Inc(Result);
          end;
      end;
    negTake := TRIAGE_SAMPLE_NEG;
    if negDocs.Count - TRIAGE_TRAIN_PER_CLASS < negTake then
        negTake := negDocs.Count - TRIAGE_TRAIN_PER_CLASS;
    if negTake > 0 then
      begin
        step := (negDocs.Count - TRIAGE_TRAIN_PER_CLASS) div negTake;
        for i := 0 to negTake - 1 do
          begin
            Lines.Add(Flat_(negDocs[TRIAGE_TRAIN_PER_CLASS + i * step].Text));
            Inc(Result);
          end;
      end;
    for i := Low(TRIAGE_NEUTRAL_LINES) to High(TRIAGE_NEUTRAL_LINES) do
      begin
        Lines.Add(TRIAGE_NEUTRAL_LINES[i]);
        Inc(Result);
      end;
  finally
    DisposeObject([negDocs, posDocs, corpus]);
  end;
end;

function TTriageCore.RunStrings(const Lines: TStrings; out Report: string): Integer;
var
  t0: TDateTime;
  i, n, agree: Integer;
  local: TTriageRows;
  text_: string;
  chars: Int64;
begin
  Result := 0;
  Report := '';
  SetLength(FRows, 0);
  FBatchMs := 0;
  FInputChars := 0;
  if (not FReady) or (Lines = nil) then
    begin
      Report := 'not ready or no input';
      Exit;
    end;
  SetLength(local, Lines.Count);
  n := 0;
  chars := 0;
  t0 := Now;
  for i := 0 to Lines.Count - 1 do
    begin
      text_ := Trim(Lines[i]);
      if text_ = '' then
          continue;
      local[n] := AnalyzeText(text_, n);
      Inc(chars, Length(text_));
      Inc(n);
    end;
  FBatchMs := MilliSecondsBetween(Now, t0);
  SetLength(local, n);
  FInputChars := chars;
  SetLength(FRows, n);
  agree := 0;
  for i := 0 to n - 1 do
    begin
      FRows[i] := local[i];
      if FRows[i].Agree then
          Inc(agree);
    end;
  Result := n;
  Report := Format('rows=%d 好评=%d 差评=%d 咨询=%d high=%d watch=%d ask=%d neutral=%d good=%d agree=%d ms=%d',
    [Result, CountLabel(TRIAGE_LABEL_GOOD), CountLabel(TRIAGE_LABEL_BAD),
     CountLabel(TRIAGE_LABEL_ASK), CountBucket(TRIAGE_BUCKET_HIGH),
     CountBucket(TRIAGE_BUCKET_WATCH), CountBucket(TRIAGE_BUCKET_ASK),
     CountBucket(TRIAGE_BUCKET_NEUTRAL), CountBucket(TRIAGE_BUCKET_GOOD), agree, FBatchMs]);
end;

function TTriageCore.CharsPerSecond: Integer;
begin
  if FBatchMs <= 0 then
      Result := 0
  else
      Result := Round(FInputChars * 1000 / FBatchMs);
end;

function TTriageCore.AgreementPercent: Double;
var
  i, agree: Integer;
begin
  Result := 0;
  if Length(FRows) = 0 then
      Exit;
  agree := 0;
  for i := 0 to Length(FRows) - 1 do
      if FRows[i].Agree then
          Inc(agree);
  Result := agree * 100 / Length(FRows);
end;

function TTriageCore.CountBucket(const Bucket: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Length(FRows) - 1 do
      if FRows[i].Bucket = Bucket then
          Inc(Result);
end;

function TTriageCore.CountLabel(const Verdict_: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Length(FRows) - 1 do
      if FRows[i].Verdict = Verdict_ then
          Inc(Result);
end;

{ CSV field: quote everything and double the quotes, so a message that carries a
  comma, a quote or a tab stays one cell in every spreadsheet. }
function Csv_(const S: string): string;
begin
  Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"';
end;

{ Byte size of a file, 0 when it is not there. }
function FileBytes_(const FileName: string): Int64;
var
  fs: TFileStream;
begin
  Result := 0;
  if not FileExists(FileName) then
      Exit;
  fs := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    Result := fs.Size;
  finally
    fs.Free;
  end;
end;

function TTriageCore.ExportCsv(const FileName: string; out Report: string): Boolean;
var
  lines: TStringList;
  i: Integer;
begin
  Result := False;
  Report := '';
  if Length(FRows) = 0 then
    begin
      Report := 'nothing to export';
      Exit;
    end;
  lines := TStringList.Create;
  try
    lines.Add('序号,词表情绪,词表强度,词表命中,分类判断,置信度,分诊队列,两法一致,关键词,原文');
    for i := 0 to Length(FRows) - 1 do
        lines.Add(Format('%d,%s,%.4f,%d,%s,%.3f,%s,%s,%s,%s',
          [FRows[i].Index + 1, Csv_(FRows[i].LexPolarity), FRows[i].LexScore,
           FRows[i].LexHits, Csv_(FRows[i].Verdict), FRows[i].Confidence,
           Csv_(FRows[i].Bucket), Csv_(BoolToStr(FRows[i].Agree, True)),
           Csv_(FRows[i].Keywords), Csv_(FRows[i].Text_)]));
    if ExtractFileDir(FileName) <> '' then
        ForceDirectories(ExtractFileDir(FileName));
    { UTF-8 with BOM: Excel on a Chinese Windows reads a BOM-less UTF-8 CSV as
      GBK and shows mojibake. }
    Result := SaveUtf8Text(FileName, lines.Text) and FileExists(FileName);
    Report := Format('csv=%s rows=%d bytes=%d', [FileName, Length(FRows),
      FileBytes_(FileName)]);
  finally
    lines.Free;
  end;
end;

end.
