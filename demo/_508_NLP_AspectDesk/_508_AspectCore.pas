unit _508_AspectCore;

{
  Demo 508 - the aspect sentiment desk, the half that does not know about VCL.

  Ported from S:\NLP_Demo\_508_NLP_AspectDesk\_508_AspectCore.pas.

  What the desk is for: "好评率 92%" hides the review it came from.  A buyer who
  writes "质量垃圾，物流还行，客服很耐心" has one problem and two reasons to stay; a
  single polarity score turns that into "mixed" and the quality problem never
  reaches anybody.  This desk cuts a review into sentences, decides which of six
  aspects each sentence is about, scores it, and prints a scorecard per aspect
  with the sentence as evidence.

  Where the reviews come from: 240 reviews assembled from phrase banks that carry
  a known aspect and a known polarity.  The second data set is real: the 111
  inquiries in corpus\inquiry_lines.txt go through the same splitter and
  classifier, and the desk reports how many sentences it could place at all.

  The lexicon honesty test: the shipped sentiment table was learned from product
  reviews, it is small and dirty (客服 -3.76, 品质 +2.94, 坏 +1.61 positive).
  The desk measures it, clears it, installs its own 34 word review vocabulary and
  measures again.  Both numbers are printed.

  Port notes
    * SplitSentences_ is rewritten.  The Delphi version compares a Char against
      '。' inside a byte loop; under FPC a string is UTF-8, a Char is one byte, so
      that comparison can never succeed and the splitter would only cut on ASCII
      marks - every review would come back as one huge sentence.  The port scans
      byte offsets for the whole terminator sequences instead and never decodes.
    * TStopwatch -> DateUtils, TStrings.SaveToFile -> Kit.SaveUtf8Text, and the
      record results are cleared explicitly (FPC reuses the hidden result slot,
      see demo 507).
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Sentiment, Z.NLP.Pipeline;

const
  REVIEW_COUNT = 240;
  ASPECT_COUNT = 6;

type
  TAspectKind = (akLogistics, akService, akQuality, akPrice, akPackaging, akAfterSales);

  { One sentence of one review: what it says, which aspect it is about, and what
    the engine made of it.  TruthAspect is -1 for an opener that names no aspect. }
  TAspectSentence = record
    Text_: string;
    TruthAspect: Integer;
    TruthPol: Integer;              // +1 praise, 0 neutral, -1 complaint
    PredAspect: Integer;            // -1 when no aspect word was found
    PredPol: Integer;               // -1 / 0 / +1 from the score
    Score: Double;
    Hits: Integer;
  end;
  TAspectSentenceArray = array of TAspectSentence;

  TReview = record
    Index: Integer;
    Text_: string;
    Sents: TAspectSentenceArray;    // truth at generation, prediction at analyse
    Worst: string;                  // aspect with the lowest true mean
  end;
  TReviewArray = array of TReview;

  { One row of the scorecard. }
  TAspectStat = record
    Sents: Integer;
    Pos, Neg, Neu: Integer;         // what the engine called them
    TruthPos, TruthNeg, TruthNeu: Integer;
    ScoreSum: Double;
    TruthSum: Double;
    Hits: Integer;
    Evidence: string;               // the sentence with the strongest score
    EvidenceScore: Double;
    EvidenceRow: Integer;           // where that sentence lives, for the check
    EvidenceIdx: Integer;
  end;

  TAspectCore = class
  private
    FPipeline: TNLP_Pipeline;
    FReviews: TReviewArray;
    FSeed: Integer;
    FReady: Boolean;
    FMs: Integer;
    FVocabWords: Integer;
    FBaseMiss, FBaseNonNeutral: Integer;
    FAfterMiss, FAfterNonNeutral: Integer;
    { Sentences with no sentiment hit, kept so the report can name them instead of
      only printing a count. }
    FBaseMissText, FAfterMissText: string;
    FStats: array [0 .. ASPECT_COUNT - 1] of TAspectStat;
    FRealLines, FRealSents, FRealPlaced: Integer;
    FRealMs: Integer;
    FNotes: string;
    function NextRandom_: Integer;
    function Pick_(const Values: array of string): string;
    procedure SplitSentences_(const Text_: string; const List: TStringList);
    procedure SentenceBank_(const Kind, Pol: Integer; var Out_: string);
    function BankCount_(const Kind, Pol: Integer): Integer;
    function BankAt_(const Kind, Pol, Index: Integer): string;
    function ReviewNegCount_(const R: TReview): Integer;
    function ReviewPosCount_(const R: TReview): Integer;
    procedure BuildReview_(var R: TReview; const Index: Integer);
    function AspectOfText_(const Sentence_: string): Integer;
    function ScoreSentence_(const Sentence_: string; out Hits: Integer): Double;
    function PolarityOf_(const Score: Double): Integer;
    procedure CoverBank_(out Miss: Integer; out NonNeutral: Integer;
      out MissText: string);
    procedure AddReviewVocabulary_;
    procedure ClearStats_;
    procedure Accumulate_(const Row: Integer);
    procedure ComputeWorst_;
    function Tokenizer_: TNLP_Tokenizer;
  public
    constructor Create;
    destructor Destroy; override;

    function Init(out Report: string): Boolean;
    function GenerateReviews(out Detail: string): Integer;
    { Splits, classifies and scores every sentence of every review. }
    function AnalyzeAll(out Detail: string): Integer;
    { Runs the same splitter over the real inquiry corpus. }
    function ScanRealInquiries(out Detail: string): Integer;
    function ExportCsv(const AspectFile, ReviewFile: string; out Detail: string): Boolean;

    property Reviews: TReviewArray read FReviews;
    property Ms: Integer read FMs;
    property Ready_: Boolean read FReady;
    property VocabWords: Integer read FVocabWords;
    property BaseMiss: Integer read FBaseMiss;
    property BaseNonNeutral: Integer read FBaseNonNeutral;
    property AfterMiss: Integer read FAfterMiss;
    property AfterNonNeutral: Integer read FAfterNonNeutral;
    { The sentences that stayed uncovered, so a report can show which phrase is
      missing from the vocabulary instead of a bare count. }
    property BaseMissText: string read FBaseMissText;
    property AfterMissText: string read FAfterMissText;
    property Notes: string read FNotes;
    property RealLines: Integer read FRealLines;
    property RealSents: Integer read FRealSents;
    property RealPlaced: Integer read FRealPlaced;
    property RealMs: Integer read FRealMs;

    function ReviewCount: Integer;
    function SentenceCount: Integer;
    function AspectStat(const Kind: TAspectKind): TAspectStat;
    function AspectName_(const Kind: Integer): string;
    function PlacedCount: Integer;
    function AspectAccuracy: Double;      // sentence aspect == truth aspect
    function PolarityAgreement: Double;   // sentence polarity == truth polarity
    function NeutralAccuracy: Double;     // truly neutral sentences called neutral
    function Coverage: Double;            // non-neutral sentences with a sentiment hit
    function BaseCoverage: Double;
    function WorstAspect_: Integer;       // lowest predicted mean
    function TruthWorstAspect_: Integer;  // lowest true mean
    function VerdictOf_(const Kind: TAspectKind): string;
    function MeanOf_(const Kind: TAspectKind): Double;
    function NegShareOf_(const Kind: TAspectKind): Double;
    function ReviewWorst_(const Row: Integer): string;
    { Names the sentences whose aspect the desk got wrong (or refused to place)
      so an accuracy below 100% is explainable instead of mysterious. }
    function AspectMismatches(out Count: Integer; const Limit: Integer): string;
    { Same for polarity: the sentence that was read with the wrong sign. }
    function PolarityMismatches(out Count: Integer; const Limit: Integer): string;
  end;

function CsvCell_(const Value_: string): string;
{ -1 / 0 / +1 as a one character sign, so a diagnostic line reads at a glance. }
function PolSign_(const Value_: Integer): string;

implementation

const
  { Six aspects, and the words a buyer uses for them.  A sentence is assigned to
    the first aspect whose key it contains; the desk never assigns two. }
  ASPECT_KEYS: array [0 .. ASPECT_COUNT - 1, 0 .. 6] of string = (
    ('物流', '快递', '发货', '配送', '签收', '送达', '派送'),
    ('客服', '服务', '态度', '回复', '咨询', '', ''),
    ('质量', '做工', '材质', '手感', '品质', '', ''),
    ('价格', '价钱', '售价', '标价', '性价比', '', ''),
    ('包装', '盒子', '纸箱', '外箱', '泡沫', '', ''),
    ('售后', '退货', '退款', '换货', '保修', '维修', ''));

  ASPECT_NAME: array [0 .. ASPECT_COUNT - 1] of string =
    ('物流', '服务', '质量', '价格', '包装', '售后');

  LOG_POS: array [0 .. 3] of string = (
    '物流很快，隔天就到了',
    '快递送得很及时，上午就到',
    '发货速度很快，没有拖',
    '物流顺利，比预计早一天');
  LOG_NEG: array [0 .. 3] of string = (
    '物流太慢了，等了六天',
    '快递拖延了一周',
    '发货拖延，催了两次才发出',
    '物流太糟糕，件在途中停了四天');
  LOG_NEU: array [0 .. 2] of string = (
    '物流单号已经出了',
    '快递已经签收',
    '物流显示到了本市');

  SRV_POS: array [0 .. 3] of string = (
    '客服很耐心，一次就解决了',
    '客服响应很及时，十分钟就回电',
    '客服态度让人满意',
    '咨询的时候服务很顺利');
  SRV_NEG: array [0 .. 3] of string = (
    '客服态度太差，问了三次才回',
    '客服敷衍，说了等于没说',
    '客服回复太慢，等了一下午',
    '服务太糟糕，问题一直没人管');
  SRV_NEU: array [0 .. 2] of string = (
    '客服接了我的工单',
    '我咨询过客服',
    '服务记录里有一条工单');

  QUA_POS: array [0 .. 3] of string = (
    '质量让人满意，用了两个月还好用',
    '做工精致，手感也好',
    '材质结实，摔了一次也没事',
    '质量耐用，天天用还跟新的一样');
  QUA_NEG: array [0 .. 3] of string = (
    '质量很差，用一周就罢工',
    '做工太粗糙，边角全是毛刺',
    '材质太差，一捏就变形',
    '质量垃圾，两天就散架');
  QUA_NEU: array [0 .. 2] of string = (
    '质量等用一段时间再说',
    '还没开始用',
    '质量暂时看不出');

  PRI_POS: array [0 .. 3] of string = (
    '价格很划算，比实体店省了一半',
    '价格实惠，买得值',
    '这个价格我很满意',
    '价格降了，买得划算');
  PRI_NEG: array [0 .. 3] of string = (
    '价格太贵了，不值这个钱',
    '价格偏高，比别家贵不少',
    '价格贵得离谱',
    '这个价格让人失望');
  PRI_NEU: array [0 .. 2] of string = (
    '价格是299元',
    '价格和标价一致',
    '价格还没变动');

  PAC_POS: array [0 .. 3] of string = (
    '包装完好，一点没压到',
    '包装很结实，摔了也没事',
    '包装精致，送人很合适',
    '包装让人满意，里外两层');
  PAC_NEG: array [0 .. 3] of string = (
    '包装太差，盒子都压扁了',
    '包装破损，里面磕碰了两处',
    '包装敷衍，就一个塑料袋',
    '包装太糟糕，到手就是坏的');
  PAC_NEU: array [0 .. 2] of string = (
    '包装是纸箱',
    '包装还没拆',
    '外包装还没拆');

  AFT_POS: array [0 .. 3] of string = (
    '售后很及时，当天就处理了',
    '售后顺利，退款两天到账',
    '售后让我满意，处理得快',
    '售后很耐心，直接换了新的');
  AFT_NEG: array [0 .. 3] of string = (
    '售后太麻烦，跑了三趟',
    '售后拖延，一周都不理人',
    '售后让我很失望，问题没解决',
    '售后太差，直接拒绝处理');
  AFT_NEU: array [0 .. 2] of string = (
    '售后登记了换货申请',
    '售后让我等电话',
    '售后流程还在走');

  { Sentences that name no aspect at all: a review opens with them, and the desk
    must leave them unplaced rather than guess. }
  OPENERS: array [0 .. 4] of string = (
    '东西收到了',
    '第二次在这家买',
    '同事推荐来的',
    '下单三天后到的',
    '这次买了两件');

  { Complaint pressure per aspect, so the six rows do not all look the same. }
  NEG_RATE: array [0 .. ASPECT_COUNT - 1] of Integer = (46, 40, 58, 52, 34, 30);

  { The review vocabulary this desk installs after clearing the learned table.
    Every entry is a word a buyer uses, with the sign a reader would give it. }
  VOCAB_WORD: array [0 .. 33] of string = (
    '快', '及时', '顺利', '满意', '耐心', '实惠', '划算', '值', '精致', '结实',
    '耐用', '完好', '好', '喜欢',
    '慢', '差', '拖延', '麻烦', '糟糕', '失望', '敷衍', '贵', '粗糙', '破损',
    '磕碰', '垃圾', '坏', '问题', '变形', '压扁', '毛刺', '拒绝', '离谱', '散架');
  VOCAB_SCORE: array [0 .. 33] of Double = (
    1.0, 1.0, 1.0, 1.0, 1.2, 1.0, 1.2, 1.0, 1.3, 1.1,
    1.1, 1.0, 1.0, 1.2,
    -1.2, -1.4, -1.2, -1.0, -1.6, -1.6, -1.2, -1.0, -1.0, -1.4,
    -1.2, -2.0, -1.4, -1.0, -1.0, -1.2, -0.8, -1.0, -0.8, -1.2);

{ Byte length of a sentence terminator starting at I, 0 when there is none.  The
  multi byte marks are matched as whole sequences: a one byte Char can never equal
  '。', which is precisely how the Delphi loop came to cut on ASCII only. }
function TermAt_(const S: string; const I: Integer): Integer;
var
  c: Char;
begin
  Result := 0;
  c := S[I];
  if (c = '!') or (c = '?') or (c = #13) or (c = #10) then
      Exit(1);
  if I + 2 <= Length(S) then
    begin
      if (S[I] = #$E3) and (S[I + 1] = #$80) and (S[I + 2] = #$82) then
          Exit(3);                                    // 。 U+3002
      if (S[I] = #$EF) and (S[I + 1] = #$BC) then
        begin
          if S[I + 2] = #$81 then
              Exit(3);                                // ！ U+FF01
          if S[I + 2] = #$9F then
              Exit(3);                                // ？ U+FF1F
        end;
    end;
end;

function PolSign_(const Value_: Integer): string;
begin
  if Value_ > 0 then
      Result := '+'
  else if Value_ < 0 then
      Result := '-'
  else
      Result := '0';
end;

function CsvCell_(const Value_: string): string;
begin
  Result := Value_;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
     (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

constructor TAspectCore.Create;
begin
  inherited Create;
  FPipeline := TNLP_Pipeline.Create;
  FSeed := 508;
  FReady := False;
  FMs := 0;
  FVocabWords := 0;
  FBaseMiss := 0;
  FBaseNonNeutral := 0;
  FAfterMiss := 0;
  FAfterNonNeutral := 0;
  FRealLines := 0;
  FRealSents := 0;
  FRealPlaced := 0;
  FRealMs := 0;
  FNotes := '';
  ClearStats_;
end;

destructor TAspectCore.Destroy;
begin
  DisposeObject([FPipeline]);
  inherited Destroy;
end;

procedure TAspectCore.ClearStats_;
begin
  FillChar(FStats, SizeOf(FStats), 0);
end;

function TAspectCore.Tokenizer_: TNLP_Tokenizer;
begin
  Result := FPipeline.Tokenizer;
end;

function TAspectCore.Init(out Report: string): Boolean;
var
  loaded, words: Integer;
begin
  loaded := FPipeline.Init_;
  FReady := FPipeline.Ready_;
  words := 0;
  if FPipeline.SentimentAnalyzer <> nil then
      words := FPipeline.SentimentAnalyzer.WordCount_;

  { Z.NLP.Sentiment looks up to two tokens behind a sentiment word for a negator
    (磕碰都没有 / 一点也不满意).  With the tokenizer default KeepPunctuation=False the
    comma never becomes a token, so "包装完好，一点没压到" is seen as
    "完好 一点 没" and 完好 is flipped to negative - measured here as 23 of 1088
    sentences.  Keeping punctuation puts a wall at every clause boundary, which is
    what the post-negation rule already promises ("an unrelated 不 in the next
    clause does not reach back").  Note that TNLP_Sentiment owns its own tokenizer
    (TNLP_Pipeline.FSentiment := TNLP_Sentiment.Create, no shared instance), so the
    switch has to be set on the analyzer's tokenizer, not on the pipeline's. }
  if FPipeline.SentimentAnalyzer <> nil then
      FPipeline.SentimentAnalyzer.Tokenizer.KeepPunctuation := True;

  { Coverage is measured on the phrase banks, not on the generated set: the
    number must not change depending on whether "generate" was pressed before or
    after the vocabulary was installed. }
  if FPipeline.SentimentAnalyzer <> nil then
    begin
      CoverBank_(FBaseMiss, FBaseNonNeutral, FBaseMissText);
      { Clear, do not patch.  The learned table scores 是 1.05, 比 1.51, 不少 2.87
        (positive), 客服 -3.76, 品质 +2.94; patching a list of them one by one is
        whack-a-mole, and a scorecard that leans on them cannot be defended
        sentence by sentence.  The desk keeps the negation and degree rules (they
        are separate tables), replaces the weights with its own review
        vocabulary, and prints both measurements. }
      FPipeline.SentimentAnalyzer.Clear_;
      AddReviewVocabulary_;
      FPipeline.SentimentAnalyzer.DropFunctionWords := True;
      CoverBank_(FAfterMiss, FAfterNonNeutral, FAfterMissText);
    end;

  Report := Format('stages=%d ready=%s lexicon_words=%d vocab=%d ' +
    'coverage_base=%d/%d coverage_after=%d/%d',
    [loaded, BoolToStr(FReady, True), words, FVocabWords,
     FBaseNonNeutral - FBaseMiss, FBaseNonNeutral,
     FAfterNonNeutral - FAfterMiss, FAfterNonNeutral]);
  if FBaseMissText <> '' then
      Report := Report + sLineBreak + 'miss_base=' + FBaseMissText;
  if FAfterMissText <> '' then
      Report := Report + sLineBreak + 'miss_after=' + FAfterMissText;
  Result := FReady and (FPipeline.SentimentAnalyzer <> nil);
end;

procedure TAspectCore.AddReviewVocabulary_;
var
  i: Integer;
begin
  for i := 0 to High(VOCAB_WORD) do
    begin
      FPipeline.SentimentAnalyzer.AddWord_(VOCAB_WORD[i], VOCAB_SCORE[i]);
      Inc(FVocabWords);
    end;
end;

procedure TAspectCore.CoverBank_(out Miss: Integer; out NonNeutral: Integer;
  out MissText: string);
var
  j, a, p, hits: Integer;
  sentence: string;
begin
  Miss := 0;
  NonNeutral := 0;
  MissText := '';
  for a := 0 to ASPECT_COUNT - 1 do
    for p := -1 to 1 do
      begin
        if p = 0 then
            continue;   // neutral phrases are not a coverage question
        { Walk the concrete arrays instead of the random picker: coverage must be
          a property of the whole bank, not of a sampled phrase. }
        for j := 0 to BankCount_(a, p) - 1 do
          begin
            sentence := BankAt_(a, p, j);
            Inc(NonNeutral);
            hits := 0;
            ScoreSentence_(sentence, hits);
            if hits = 0 then
              begin
                Inc(Miss);
                { Naming the sentence turns a bare count into something the reader
                  can act on: the missing word becomes visible. }
                if MissText <> '' then
                    MissText := MissText + ' | ';
                MissText := MissText + sentence;
              end;
          end;
      end;
end;

function TAspectCore.BankCount_(const Kind, Pol: Integer): Integer;
begin
  if Pol = 0 then
      Result := 3
  else
      Result := 4;   // every aspect has four praise and four complaint phrasings
end;

function TAspectCore.BankAt_(const Kind, Pol, Index: Integer): string;
begin
  Result := '';
  if Pol = 0 then
    begin
      case Kind of
        0: Result := LOG_NEU[Index mod 3];
        1: Result := SRV_NEU[Index mod 3];
        2: Result := QUA_NEU[Index mod 3];
        3: Result := PRI_NEU[Index mod 3];
        4: Result := PAC_NEU[Index mod 3];
      else
        Result := AFT_NEU[Index mod 3];
      end;
      Exit;
    end;
  case Kind of
    0: if Pol > 0 then Result := LOG_POS[Index] else Result := LOG_NEG[Index];
    1: if Pol > 0 then Result := SRV_POS[Index] else Result := SRV_NEG[Index];
    2: if Pol > 0 then Result := QUA_POS[Index] else Result := QUA_NEG[Index];
    3: if Pol > 0 then Result := PRI_POS[Index] else Result := PRI_NEG[Index];
    4: if Pol > 0 then Result := PAC_POS[Index] else Result := PAC_NEG[Index];
    5: if Pol > 0 then Result := AFT_POS[Index] else Result := AFT_NEG[Index];
  end;
end;

function TAspectCore.NextRandom_: Integer;
begin
  FSeed := Int64(FSeed) * 1103515245 mod 2147483647;
  if FSeed < 0 then
      FSeed := FSeed + 2147483647;
  Result := FSeed;
end;

function TAspectCore.Pick_(const Values: array of string): string;
begin
  Result := Values[NextRandom_ mod (High(Values) + 1)];
end;

{ Sentence boundaries are the four marks a Chinese review uses, plus newlines.  A
  scorecard needs every sentence, so this desk cuts the text itself and keeps
  whatever the author wrote - it does not drop short fragments the way a brief
  summariser would. }
procedure TAspectCore.SplitSentences_(const Text_: string; const List: TStringList);
var
  i, step: Integer;
  buf: string;
begin
  List.Clear;
  buf := '';
  i := 1;
  while i <= Length(Text_) do
    begin
      step := TermAt_(Text_, i);
      if step > 0 then
        begin
          if Trim(buf) <> '' then
              List.Add(Trim(buf));
          buf := '';
          Inc(i, step);
        end
      else
        begin
          buf := buf + Text_[i];
          Inc(i);
        end;
    end;
  if Trim(buf) <> '' then
      List.Add(Trim(buf));
end;

procedure TAspectCore.SentenceBank_(const Kind, Pol: Integer; var Out_: string);
begin
  if Pol > 0 then
      Out_ := BankAt_(Kind, 1, NextRandom_ mod 4)
  else if Pol < 0 then
      Out_ := BankAt_(Kind, -1, NextRandom_ mod 4)
  else
    case Kind of
      0: Out_ := LOG_NEU[NextRandom_ mod 3];
      1: Out_ := SRV_NEU[NextRandom_ mod 3];
      2: Out_ := QUA_NEU[NextRandom_ mod 3];
      3: Out_ := PRI_NEU[NextRandom_ mod 3];
      4: Out_ := PAC_NEU[NextRandom_ mod 3];
    else
      Out_ := AFT_NEU[NextRandom_ mod 3];
    end;
end;

function TAspectCore.AspectOfText_(const Sentence_: string): Integer;
var
  a, k: Integer;
begin
  Result := -1;
  for a := 0 to ASPECT_COUNT - 1 do
    for k := 0 to High(ASPECT_KEYS[a]) do
      begin
        if ASPECT_KEYS[a, k] = '' then
            continue;
        if Pos(ASPECT_KEYS[a, k], Sentence_) > 0 then
          begin
            Result := a;
            Exit;
          end;
      end;
end;

{ The learned lexicon gives the aspect nouns themselves a weight: 客服 is -3.76,
  服务 -1.10, 快递 -0.93, 品质 +2.94, because reviews that mention them tend to be
  complaints or praise.  A per-aspect scorecard cannot use that: it would mark
  every sentence that names its own aspect as negative before it reads a single
  opinion word.  The desk therefore removes the aspect keys from the sentence
  before scoring; the evidence printed is still the untouched sentence. }
function TAspectCore.ScoreSentence_(const Sentence_: string; out Hits: Integer): Double;
var
  clean, key: string;
  a, k: Integer;
  r: TNLP_SentimentResult;
  at: Integer;
begin
  clean := Sentence_;
  for a := 0 to ASPECT_COUNT - 1 do
    for k := 0 to High(ASPECT_KEYS[a]) do
      begin
        key := ASPECT_KEYS[a, k];
        if key = '' then
            continue;
        at := Pos(key, clean);
        while at > 0 do
          begin
            clean := Copy(clean, 1, at - 1) + '，' + Copy(clean, at + Length(key), MaxInt);
            at := Pos(key, clean);
          end;
      end;
  r := FPipeline.SentimentAnalyzer.Analyze_(clean, nil);
  Hits := r.Hits;
  Result := r.Score;
end;

function TAspectCore.PolarityOf_(const Score: Double): Integer;
begin
  if Score >= 0.6 then
      Result := 1
  else if Score <= -0.6 then
      Result := -1
  else
      Result := 0;
end;

procedure TAspectCore.BuildReview_(var R: TReview; const Index: Integer);
var
  sentences: TStringList;
  used: array [0 .. ASPECT_COUNT - 1] of Boolean;
  i, aspect, count, attempt, luck, pol: Integer;
  sentence: string;
begin
  { Explicit reset: FPC reuses the hidden result/storage slot, and a review table
    that keeps the previous pass's sentences would double count on regenerate. }
  R.Index := Index;
  R.Text_ := '';
  R.Worst := '';
  SetLength(R.Sents, 0);
  sentences := TStringList.Create;
  try
    if (NextRandom_ mod 3) = 0 then
      begin
        sentence := Pick_(OPENERS);
        sentences.Add(sentence);
        SetLength(R.Sents, sentences.Count);
        R.Sents[0].Text_ := sentence;
        R.Sents[0].TruthAspect := -1;
        R.Sents[0].TruthPol := 0;
      end;

    { Three to six aspect sentences, each aspect at most once per review. }
    count := 3 + (NextRandom_ mod 4);
    for i := 0 to ASPECT_COUNT - 1 do
        used[i] := False;
    attempt := 0;
    while (sentences.Count < count) and (attempt < 80) do
      begin
        Inc(attempt);
        aspect := NextRandom_ mod ASPECT_COUNT;
        if used[aspect] then
            continue;
        used[aspect] := True;
        luck := NextRandom_ mod 100;
        if luck < NEG_RATE[aspect] then
            pol := -1
        else if luck < NEG_RATE[aspect] + 18 then
            pol := 0
        else
            pol := 1;
        SentenceBank_(aspect, pol, sentence);
        sentences.Add(sentence);
        SetLength(R.Sents, sentences.Count);
        R.Sents[sentences.Count - 1].Text_ := sentence;
        R.Sents[sentences.Count - 1].TruthAspect := aspect;
        R.Sents[sentences.Count - 1].TruthPol := pol;
      end;

    for i := 0 to sentences.Count - 1 do
      begin
        if i > 0 then
            R.Text_ := R.Text_ + '。';
        R.Text_ := R.Text_ + sentences[i];
      end;
    R.Text_ := R.Text_ + '。';
  finally
    sentences.Free;
  end;
end;

function TAspectCore.GenerateReviews(out Detail: string): Integer;
var
  i, total: Integer;
begin
  FSeed := 508;
  SetLength(FReviews, REVIEW_COUNT);
  total := 0;
  for i := 0 to REVIEW_COUNT - 1 do
    begin
      BuildReview_(FReviews[i], i + 1);
      Inc(total, Length(FReviews[i].Sents));
    end;
  ClearStats_;
  Detail := Format('reviews=%d sentences=%d', [Length(FReviews), total]);
  Result := Length(FReviews);
end;

procedure TAspectCore.Accumulate_(const Row: Integer);
var
  i: Integer;
  s: TAspectSentence;
  stat: TAspectStat;
  absScore: Double;
begin
  for i := 0 to High(FReviews[Row].Sents) do
    begin
      s := FReviews[Row].Sents[i];
      if s.PredAspect < 0 then
          continue;
      stat := FStats[s.PredAspect];
      Inc(stat.Sents);
      case s.PredPol of
        1: Inc(stat.Pos);
        -1: Inc(stat.Neg);
      else
        Inc(stat.Neu);
      end;
      case s.TruthPol of
        1: Inc(stat.TruthPos);
        -1: Inc(stat.TruthNeg);
      else
        Inc(stat.TruthNeu);
      end;
      stat.ScoreSum := stat.ScoreSum + s.Score;
      stat.TruthSum := stat.TruthSum + s.TruthPol;
      Inc(stat.Hits, s.Hits);
      absScore := Abs(s.Score);
      if (s.PredPol <> 0) and (absScore >= stat.EvidenceScore) then
        begin
          stat.EvidenceScore := absScore;
          stat.Evidence := s.Text_;
          stat.EvidenceRow := Row;
          stat.EvidenceIdx := i;
        end;
      FStats[s.PredAspect] := stat;
    end;
end;

function TAspectCore.AnalyzeAll(out Detail: string): Integer;
var
  t0: TDateTime;
  i, j, mismatched, hitsHere: Integer;
  sents: TStringList;
  sentence: string;
  aspect: Integer;
  row: TReview;
begin
  if Length(FReviews) = 0 then
    begin
      Detail := 'no reviews generated';
      Result := 0;
      Exit;
    end;
  ClearStats_;
  mismatched := 0;
  sents := TStringList.Create;
  try
    t0 := Now;
    for i := 0 to High(FReviews) do
      begin
        row := FReviews[i];
        SplitSentences_(row.Text_, sents);
        if sents.Count <> Length(row.Sents) then
            Inc(mismatched);
        SetLength(row.Sents, sents.Count);
        for j := 0 to sents.Count - 1 do
          begin
            sentence := sents[j];
            { The splitter is the only judge of sentence boundaries; truth comes
              from generation when the count agrees, and is left unknown (-1) when
              it does not. }
            if j < Length(FReviews[i].Sents) then
              begin
                row.Sents[j].TruthAspect := FReviews[i].Sents[j].TruthAspect;
                row.Sents[j].TruthPol := FReviews[i].Sents[j].TruthPol;
              end
            else
              begin
                row.Sents[j].TruthAspect := -1;
                row.Sents[j].TruthPol := 0;
              end;
            row.Sents[j].Text_ := sentence;
            aspect := AspectOfText_(sentence);
            row.Sents[j].PredAspect := aspect;
            hitsHere := 0;
            row.Sents[j].Score := ScoreSentence_(sentence, hitsHere);
            row.Sents[j].Hits := hitsHere;
            row.Sents[j].PredPol := PolarityOf_(row.Sents[j].Score);
          end;
        FReviews[i] := row;
        Accumulate_(i);
      end;
    FMs := MilliSecondsBetween(Now, t0);
    ComputeWorst_;
    Detail := Format('reviews=%d sentences=%d split_mismatch=%d ms=%d',
      [Length(FReviews), SentenceCount, mismatched, FMs]);
    Result := Length(FReviews);
  finally
    sents.Free;
  end;
end;

procedure TAspectCore.ComputeWorst_;
var
  i, pa, ta: Integer;
  row: TReview;
  bestNeg, sum: Double;
  cnt: Integer;
  name: string;
begin
  for i := 0 to High(FReviews) do
    begin
      row := FReviews[i];
      bestNeg := 0;
      name := '';
      for pa := 0 to ASPECT_COUNT - 1 do
        begin
          { The truth side: the aspect with the lowest mean true polarity in this
            review is the one the buyer is actually unhappy about. }
          sum := 0;
          cnt := 0;
          for ta := 0 to High(row.Sents) do
            if row.Sents[ta].TruthAspect = pa then
              begin
                sum := sum + row.Sents[ta].TruthPol;
                Inc(cnt);
              end;
          if cnt = 0 then
              continue;
          if (name = '') or (sum / cnt < bestNeg) then
            begin
              bestNeg := sum / cnt;
              name := ASPECT_NAME[pa];
            end;
        end;
      row.Worst := name;
      FReviews[i] := row;
    end;
end;

function TAspectCore.ScanRealInquiries(out Detail: string): Integer;
var
  lines: TStringList;
  sents: TStringList;
  i, j, sentenceCount, placed: Integer;
  t0: TDateTime;
  fileName: string;
begin
  FRealLines := 0;
  FRealSents := 0;
  FRealPlaced := 0;
  FRealMs := 0;
  fileName := ExtractFilePath(ParamStr(0)) + 'nlp_data\corpus\inquiry_lines.txt';
  if not FileExists(fileName) then
    begin
      Detail := 'missing corpus: ' + ExtractFileName(fileName);
      Result := 0;
      Exit;
    end;
  lines := TStringList.Create;
  sents := TStringList.Create;
  try
    lines.LoadFromFile(fileName);
    sentenceCount := 0;
    placed := 0;
    t0 := Now;
    for i := 0 to lines.Count - 1 do
      begin
        if Trim(lines[i]) = '' then
            continue;
        Inc(FRealLines);
        SplitSentences_(lines[i], sents);
        for j := 0 to sents.Count - 1 do
          begin
            Inc(sentenceCount);
            if AspectOfText_(sents[j]) >= 0 then
                Inc(placed);
          end;
      end;
    FRealSents := sentenceCount;
    FRealPlaced := placed;
    FRealMs := MilliSecondsBetween(Now, t0);
    Detail := Format('lines=%d sentences=%d placed=%d ms=%d',
      [FRealLines, FRealSents, FRealPlaced, FRealMs]);
    Result := FRealLines;
  finally
    sents.Free;
    lines.Free;
  end;
end;

function TAspectCore.ReviewCount: Integer;
begin
  Result := Length(FReviews);
end;

function TAspectCore.SentenceCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FReviews) do
      Inc(Result, Length(FReviews[i].Sents));
end;

function TAspectCore.AspectStat(const Kind: TAspectKind): TAspectStat;
begin
  Result := FStats[Ord(Kind)];
end;

function TAspectCore.AspectName_(const Kind: Integer): string;
begin
  if (Kind < 0) or (Kind > ASPECT_COUNT - 1) then
      Result := '-'
  else
      Result := ASPECT_NAME[Kind];
end;

function TAspectCore.PlacedCount: Integer;
var
  i, j: Integer;
begin
  Result := 0;
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      if FReviews[i].Sents[j].PredAspect >= 0 then
          Inc(Result);
end;

function TAspectCore.AspectAccuracy: Double;
var
  i, j, total, right: Integer;
begin
  total := 0;
  right := 0;
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      begin
        if FReviews[i].Sents[j].TruthAspect < 0 then
            continue;
        Inc(total);
        if FReviews[i].Sents[j].PredAspect = FReviews[i].Sents[j].TruthAspect then
            Inc(right);
      end;
  if total = 0 then
      Result := 0
  else
      Result := right * 100 / total;
end;

function TAspectCore.PolarityAgreement: Double;
var
  i, j, total, right: Integer;
begin
  total := 0;
  right := 0;
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      begin
        if FReviews[i].Sents[j].PredAspect < 0 then
            continue;
        Inc(total);
        if FReviews[i].Sents[j].PredPol = FReviews[i].Sents[j].TruthPol then
            Inc(right);
      end;
  if total = 0 then
      Result := 0
  else
      Result := right * 100 / total;
end;

function TAspectCore.NeutralAccuracy: Double;
var
  i, j, total, right: Integer;
begin
  total := 0;
  right := 0;
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      begin
        if (FReviews[i].Sents[j].PredAspect < 0) or
           (FReviews[i].Sents[j].TruthPol <> 0) then
            continue;
        Inc(total);
        if FReviews[i].Sents[j].PredPol = 0 then
            Inc(right);
      end;
  if total = 0 then
      Result := 0
  else
      Result := right * 100 / total;
end;

function TAspectCore.Coverage: Double;
begin
  if FAfterNonNeutral = 0 then
      Result := 0
  else
      Result := (FAfterNonNeutral - FAfterMiss) * 100 / FAfterNonNeutral;
end;

function TAspectCore.BaseCoverage: Double;
begin
  if FBaseNonNeutral = 0 then
      Result := 0
  else
      Result := (FBaseNonNeutral - FBaseMiss) * 100 / FBaseNonNeutral;
end;

function TAspectCore.MeanOf_(const Kind: TAspectKind): Double;
var
  s: TAspectStat;
begin
  s := FStats[Ord(Kind)];
  if s.Sents = 0 then
      Result := 0
  else
      Result := s.ScoreSum / s.Sents;
end;

function TAspectCore.NegShareOf_(const Kind: TAspectKind): Double;
var
  s: TAspectStat;
begin
  s := FStats[Ord(Kind)];
  if s.Sents = 0 then
      Result := 0
  else
      Result := s.Neg * 100 / s.Sents;
end;

function TAspectCore.VerdictOf_(const Kind: TAspectKind): string;
begin
  if NegShareOf_(Kind) >= 45 then
      Result := '先处理'
  else if MeanOf_(Kind) <= -0.15 then
      Result := '关注'
  else
      Result := '平稳';
end;

function TAspectCore.WorstAspect_: Integer;
var
  a: Integer;
  m: Double;
begin
  Result := -1;
  m := 0;
  for a := 0 to ASPECT_COUNT - 1 do
    begin
      if FStats[a].Sents = 0 then
          continue;
      if (Result < 0) or (FStats[a].ScoreSum / FStats[a].Sents < m) then
        begin
          m := FStats[a].ScoreSum / FStats[a].Sents;
          Result := a;
        end;
    end;
end;

function TAspectCore.TruthWorstAspect_: Integer;
var
  a: Integer;
  m: Double;
begin
  Result := -1;
  m := 0;
  for a := 0 to ASPECT_COUNT - 1 do
    begin
      if FStats[a].Sents = 0 then
          continue;
      if (Result < 0) or (FStats[a].TruthSum / FStats[a].Sents < m) then
        begin
          m := FStats[a].TruthSum / FStats[a].Sents;
          Result := a;
        end;
    end;
end;

function TAspectCore.ReviewNegCount_(const R: TReview): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(R.Sents) do
    if R.Sents[i].PredPol < 0 then
        Inc(Result);
end;

function TAspectCore.ReviewPosCount_(const R: TReview): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(R.Sents) do
    if R.Sents[i].PredPol > 0 then
        Inc(Result);
end;

function TAspectCore.ReviewWorst_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FReviews)) then
      Result := '-'
  else
      Result := FReviews[Row].Worst;
end;

function TAspectCore.AspectMismatches(out Count: Integer;
  const Limit: Integer): string;
var
  i, j: Integer;
  s: TAspectSentence;
  line: string;
begin
  Count := 0;
  Result := '';
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      begin
        s := FReviews[i].Sents[j];
        if s.TruthAspect < 0 then
            continue;
        if s.PredAspect = s.TruthAspect then
            continue;
        Inc(Count);
        if Count > Limit then
            continue;
        line := Format('r%d.%d truth=%s pred=%s | %s',
          [FReviews[i].Index, j + 1, AspectName_(s.TruthAspect),
           AspectName_(s.PredAspect), s.Text_]);
        if Result <> '' then
            Result := Result + ' ;; ';
        Result := Result + line;
      end;
end;

function TAspectCore.ExportCsv(const AspectFile, ReviewFile: string;
  out Detail: string): Boolean;
var
  lines: TStringList;
  i, a: Integer;
begin
  Result := False;
  Detail := '';
  lines := TStringList.Create;
  try
    { Scorecard first: one row per aspect, the same numbers the grid shows. }
    lines.Add('维度,句数,正面,负面,中性,均分,负面占比,结论,证据句');
    for a := 0 to ASPECT_COUNT - 1 do
        lines.Add(Format('%s,%d,%d,%d,%d,%.2f,%.1f%%,%s,%s',
          [ASPECT_NAME[a], FStats[a].Sents, FStats[a].Pos, FStats[a].Neg,
           FStats[a].Neu, MeanOf_(TAspectKind(a)), NegShareOf_(TAspectKind(a)),
           VerdictOf_(TAspectKind(a)), CsvCell_(FStats[a].Evidence)]));
    try
      SaveUtf8Text(AspectFile, lines.Text);
    except
      on E: Exception do
        begin
          Detail := E.Message;
          Exit;
        end;
    end;

    { Then the reviews, one row each, so a manager can sort by worst aspect. }
    lines.Clear;
    lines.Add('序号,最差维度,句数,负面句,正面句,原文');
    for i := 0 to High(FReviews) do
        lines.Add(Format('%d,%s,%d,%d,%d,%s',
          [FReviews[i].Index, CsvCell_(FReviews[i].Worst), Length(FReviews[i].Sents),
           ReviewNegCount_(FReviews[i]), ReviewPosCount_(FReviews[i]),
           CsvCell_(FReviews[i].Text_)]));
    try
      SaveUtf8Text(ReviewFile, lines.Text);
      Result := FileExists(AspectFile) and FileExists(ReviewFile);
      Detail := Format('aspect_rows=%d review_rows=%d',
        [ASPECT_COUNT, Length(FReviews)]);
    except
      on E: Exception do
          Detail := E.Message;
    end;
  finally
    lines.Free;
  end;
end;

function TAspectCore.PolarityMismatches(out Count: Integer;
  const Limit: Integer): string;
var
  i, j: Integer;
  s: TAspectSentence;
  line: string;
begin
  Count := 0;
  Result := '';
  for i := 0 to High(FReviews) do
    for j := 0 to High(FReviews[i].Sents) do
      begin
        s := FReviews[i].Sents[j];
        if s.PredAspect < 0 then
            continue;
        if s.PredPol = s.TruthPol then
            continue;
        Inc(Count);
        if Count > Limit then
            continue;
        line := Format('r%d.%d score=%.2f hits=%d truth=%s pred=%s | %s',
          [FReviews[i].Index, j + 1, s.Score, s.Hits,
           PolSign_(s.TruthPol), PolSign_(s.PredPol), s.Text_]);
        if Result <> '' then
            Result := Result + ' ;; ';
        Result := Result + line;
      end;
end;

end.
