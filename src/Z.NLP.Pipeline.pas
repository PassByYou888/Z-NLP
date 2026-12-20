{ ****************************************************************************** }
{ * NLP Pipeline Facade                                                        * }
{ *                                                                            * }
{ * One object for a project that wants Chinese segmentation, keywords,        * }
{ * classification, sentiment and similarity without wiring five units itself.  * }
{ *                                                                            * }
{ *   P := TNLP_Pipeline.Create;                                               * }
{ *   P.Init_;                          // locates nlp_data, no path needed    * }
{ *   P.Tokenize_(Text, Tokens);                                               * }
{ *   P.Keywords_(Text, 8, Names, nil);                                        * }
{ *   P.TrainFile_('corpus\train_labeled.txt');  // relative to the data root  * }
{ *   P.Classify_(Text, nil);                                                  * }
{ *   P.Polarity_(Text);                                                       * }
{ *   P.Similar_(TextA, TextB);                                                * }
{ *                                                                            * }
{ * Every text parameter is a TUPascalString (UTF-8 code units), every table is * }
{ * a typed container from Z.NLP.Tables -- no Variant is involved anywhere.    * }
{ * Root_ is the data folder that holds lexicon\ and corpus\; when it is empty  * }
{ * Z.NLP.Env locates nlp_data by walking up from the working directory, so no   * }
{ * caller has to know how deep it sits in the tree.                            * }
{ *                                                                            * }
{ * Init_ never fails hard: a missing resource is reported and only disables    * }
{ * the stage that needs it, so a project can start with stop words alone.     * }
{ ****************************************************************************** }
unit Z.NLP.Pipeline;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Corpus, Z.NLP.Tokenizer, Z.NLP.Vector,
  Z.NLP.Bayes, Z.NLP.Keyword, Z.NLP.Sentiment, Z.NLP.Env;

type
  // Resource report of the last Init_ call.  Each field is the number of items
  // the loader accepted, 0 meaning "not loaded / not available".
  TNLP_PipelineLoad = record
    StopWords: Integer;
    Frequencies: Integer;
    DomainTags: Integer;
    IdfTerms: Integer;
    SentimentWords: Integer;
    // Items accepted from the optional *_ext.txt tables that a deployment ships
    // on top of the base ones.  They are additive: the base counts above stay
    // what they were, so an existing report keeps its meaning, and the extension
    // is visible as a separate number.  See nlp_tools\build_lex_ext.ps1.
    FreqExt: Integer;
    DomainExt: Integer;
    // Words whose tag is decided by the industry layer, not by the coarse base
    // table.  Kept separate so an override never hides inside the ext count.
    DomainOverride: Integer;
    SentimentExt: Integer;
    ModifierExt: Integer;
  end;

  TNLP_Pipeline = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FDomain: TNLP_DomainMap;
    FDomainLex: TNLP_Lexicon;
    FIdf: TNLP_TFIDF;
    FKeyword: TNLP_Keyword;
    FBayes: TNLP_Bayes;
    FSentiment: TNLP_Sentiment;
    FLoad: TNLP_PipelineLoad;
    FRoot: SystemString;
    procedure Build_;
    function VectorOf_(const Text_: TUPascalString): TNLP_Vector;
  public
    constructor Create;
    destructor Destroy; override;

    // Load data\lexicon\{stopwords_all,freq_all,clean_thuocl_domain,idf_all,
    // learned_sentiment}.txt under the data root.  Returns the number of
    // resources that loaded; the detail is in Load_.
    // Loads the five tables from the data root (see Z.NLP.Env).  An empty Root_
    // means "resolve it", which is the normal case; a non empty value is the data
    // root itself (the directory that holds lexicon\) and exists for tests that
    // run against a private data set.
    function Init_(const Root_: SystemString = ''): Integer;
    // True when at least the stop words and the frequency table are in memory,
    // which is the minimum for segmentation and for every stage built on it.
    function Ready_: Boolean;
    property Load: TNLP_PipelineLoad read FLoad;

    // ---- segmentation ------------------------------------------------------
    function Tokenize_(const Text_: TUPascalString; const Tokens: TListPascalString): Integer;
    function TokenizeText_(const Text_: TUPascalString): TUPascalString;

    // ---- keywords ----------------------------------------------------------
    // With the external IDF table loaded this works on a single document; call
    // FitLines_ first when the project has its own corpus and wants local df.
    function FitLines_(const Lines: TListPascalString): Integer;
    function Keywords_(const Text_: TUPascalString; const Top_N: Integer;
      const Names: TListPascalString; const Weights: TNLP_WeightMap): Integer;

    // ---- sentiment ---------------------------------------------------------
    function Score_(const Text_: TUPascalString): Double;
    function Polarity_(const Text_: TUPascalString): TPascalString;
    function Sentiment_(const Text_: TUPascalString; const Detail_: TListPascalString): TNLP_SentimentResult;

    // ---- similarity --------------------------------------------------------
    // Cosine of the two TF-IDF vectors.  Terms outside the table weigh nothing,
    // so an unrelated pair can score exactly 0.
    function Similar_(const A, B: TUPascalString): Double;

    // ---- classification ----------------------------------------------------
    // Training lines are "label<TAB>text" (extra tab separated fields are
    // ignored), the format the news corpus already uses.
    function TrainLines_(const Lines: TListPascalString): Integer;
    function TrainFile_(const FileName: SystemString): Integer;
    function Classify_(const Text_: TUPascalString; const Scores: TNLP_WeightMap): TUPascalString;
    // Route the domain map into the classifier as a prior on the label.
    procedure AttachDomain_(const Weight: Double);

    procedure Clear_;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    property Domain: TNLP_DomainMap read FDomain;
    property DomainLexicon: TNLP_Lexicon read FDomainLex;
    property IdF: TNLP_TFIDF read FIdf;
    property Keyword: TNLP_Keyword read FKeyword;
    property Bayes: TNLP_Bayes read FBayes;
    property SentimentAnalyzer: TNLP_Sentiment read FSentiment;
  end;

// Self test: loads the tables, runs one document through every stage and prints
// PASS/FAIL.  Returns True when all stages worked, so it doubles as a smoke
// test for a new deployment.
function NLP_Pipeline_SelfTest_(const Root_: SystemString = ''): Boolean;

implementation

uses SysUtils, Z.FastGBK, Z.GBK, Z.GBKBig, Z.GBKMediaCenter;

function TNLP_Pipeline.VectorOf_(const Text_: TUPascalString): TNLP_Vector;
begin
  Result := TNLP_Vector.Create;
  FIdf.Transform_(Text_, Result);
end;

procedure TNLP_Pipeline.Build_;
begin
  FTokenizer := TNLP_Tokenizer.Create;
  FDomain := TNLP_DomainMap.Create;
  FDomainLex := TNLP_Lexicon.Create;
  // The tokenizer is shared, the TF-IDF and Bayes models only borrow it.
  FIdf := TNLP_TFIDF.Create(FTokenizer, False);
  FKeyword := TNLP_Keyword.Create(FTokenizer, FIdf);
  FBayes := TNLP_Bayes.Create(FTokenizer, False);
  // Sentiment keeps a private tokenizer: its negation words are stop words for
  // the other stages, and dropping them would disable the negation rule.
  FSentiment := TNLP_Sentiment.Create;
  FLoad.StopWords := 0;
  FLoad.Frequencies := 0;
  FLoad.DomainTags := 0;
  FLoad.IdfTerms := 0;
  FLoad.SentimentWords := 0;
  FRoot := '';
end;

constructor TNLP_Pipeline.Create;
begin
  inherited Create;
  Build_;
end;

destructor TNLP_Pipeline.Destroy;
begin
  DisposeObject([FSentiment, FBayes, FKeyword, FIdf, FDomainLex, FDomain, FTokenizer]);
  inherited Destroy;
end;

procedure TNLP_Pipeline.Clear_;
begin
  // TF-IDF, keyword and tokenizer carry no Clear_ of their own, so the whole
  // private model is rebuilt; the caller keeps the same pipeline object.
  DisposeObject([FSentiment, FBayes, FKeyword, FIdf, FDomainLex, FDomain, FTokenizer]);
  Build_;
end;

function TNLP_Pipeline.Init_(const Root_: SystemString): Integer;
var
  n: Integer;
  base: SystemString;
begin
  Result := 0;
  WaitFastGBKInit;
  WaitGBKMediaInit;
  FRoot := Root_;
  // Root_ is the data root (it contains lexicon\), not the old project root with
  // a "data" layer: that layer disappeared when the tables moved to nlp_data.
  if Root_ = '' then
      base := NLP_DataPath_('lexicon') + PathDelim
  else
      base := Root_ + PathDelim + 'lexicon' + PathDelim;

  // Every load is guarded: a table that is not there disables the stage that
  // needs it instead of raising out of Init_, so a caller always gets its
  // resource report and can say what is missing.
  if FileExists(base + 'stopwords_all.txt') then
    begin
      n := FTokenizer.StopWordCount_;
      FTokenizer.LoadStopWordFile_(base + 'stopwords_all.txt');
      FLoad.StopWords := FTokenizer.StopWordCount_ - n;
      if FLoad.StopWords > 0 then
          inc(Result);
    end;

  // freq_all.txt is the merged general table (840k words); thuocl_freq.txt is
  // only the 153k word domain list, so it is used just as a fallback for a
  // deployment that ships the small data set.
  if FileExists(base + 'freq_all.txt') or FileExists(base + 'thuocl_freq.txt') then
    begin
      n := FTokenizer.FreqCount_;
      if FileExists(base + 'freq_all.txt') then
          FTokenizer.LoadFreqFile_(base + 'freq_all.txt');
      if (FTokenizer.FreqCount_ = n) and FileExists(base + 'thuocl_freq.txt') then
          FTokenizer.LoadFreqFile_(base + 'thuocl_freq.txt');
      FLoad.Frequencies := FTokenizer.FreqCount_ - n;
      if FLoad.Frequencies > 0 then
          inc(Result);
    end;

  // A word in the domain table is added to the dictionary, so the segmenter
  // keeps names and terms that the frequency list alone would split.
  if FileExists(base + 'clean_thuocl_domain.txt') then
    begin
      FLoad.DomainTags := FDomain.LoadFile_(base + 'clean_thuocl_domain.txt');
      if FLoad.DomainTags > 0 then
        begin
          // The tag map answers TagOf_ / feeds the classifier prior; the lexicon
          // merge is what puts the same words into the segmenter dictionary.
          FDomainLex.LoadFile_(base + 'clean_thuocl_domain.txt');
          FDomainLex.MergeIntoBigWord_();
          inc(Result);
        end;
    end;

  if FileExists(base + 'idf_all.txt') then
    begin
      FIdf.LoadIdfFile_(base + 'idf_all.txt');
      FLoad.IdfTerms := FIdf.ExternalIdfCount_;
      if FLoad.IdfTerms > 0 then
          inc(Result);
    end;

  if FileExists(base + 'learned_sentiment.txt') then
    begin
      FLoad.SentimentWords := FSentiment.LoadLexicon_(base + 'learned_sentiment.txt');
      if FLoad.SentimentWords > 0 then
          inc(Result);
    end;

  // ---- extension tables -----------------------------------------------------
  // A deployment may ship *_ext.txt next to the base files.  They are merged on
  // top, never instead: the base table gives the long tail learned from real
  // corpora, the extension gives the vocabulary a corpus that size simply does
  // not contain (industry terms, reviewed weights, new colloquial forms).  The
  // merge is order dependent only for duplicate words, where the extension wins
  // on purpose - a curated weight should beat a co-occurrence guess.
  //
  // Nothing here increments Result: additions are not resources, so a caller
  // that checks "5 tables loaded" keeps working.
  FLoad.FreqExt := 0;
  FLoad.DomainExt := 0;
  FLoad.DomainOverride := 0;
  FLoad.SentimentExt := 0;
  FLoad.ModifierExt := 0;

  if FileExists(base + 'freq_ext.txt') then
    begin
      n := FTokenizer.FreqCount_;
      FTokenizer.LoadFreqFile_(base + 'freq_ext.txt');
      FLoad.FreqExt := FTokenizer.FreqCount_ - n;
      // The unigram table alone does not keep a new word whole: nkmMaxProb may
      // still prefer two known halves over a rare whole.  Merging the same words
      // into the maximal-match dictionary is what makes 态度生硬 or 不靠谱 come
      // out as one token, which is the only way the sentiment table can see it.
      FDomainLex.LoadFile_(base + 'freq_ext.txt');
      FDomainLex.MergeIntoBigWord_();
    end;

  if FileExists(base + 'domain_ext.txt') then
    begin
      // The extension is a refinement of the coarse base table: when it names a
      // word the base table already knows (海关 -> LAW, 存款 -> CAIJING), the
      // more specific tag wins.  Without this, every industry word that the
      // THUOCL table happens to cover could never reach its industry tag.
      FLoad.DomainExt := FDomain.LoadFile_(base + 'domain_ext.txt', True);
      if FLoad.DomainExt > 0 then
        begin
          FDomainLex.LoadFile_(base + 'domain_ext.txt');
          FDomainLex.MergeIntoBigWord_();
        end;
    end;

  if FileExists(base + 'domain_override.txt') then
    begin
      // The override table exists because the base table is coarse: it tags 保险
      // as CAIJING, 存款 as CAIJING and 海关 as LAW, so an insurance sentence
      // could never collect an INSURANCE vote no matter how good the industry
      // corpus was.  Loading last with Override_ on is the whole mechanism, and
      // it is a separate file so a reader can see exactly which words were
      // retagged instead of diffing a 13k line extension.
      FLoad.DomainOverride := FDomain.LoadFile_(base + 'domain_override.txt', True);
      // Same maximal-match treatment as the other tables: retagging 保险经纪人
      // is pointless when the segmenter splits it into 保险 + 经纪人.
      if FLoad.DomainOverride > 0 then
        begin
          FDomainLex.LoadFile_(base + 'domain_override.txt');
          FDomainLex.MergeIntoBigWord_();
        end;
    end;

  if FileExists(base + 'sentiment_ext.txt') then
    begin
      FLoad.SentimentExt := FSentiment.LoadLexicon_(base + 'sentiment_ext.txt');
      // A curated sentiment word is useless when the segmenter splits it, so the
      // same file also feeds the maximal-match dictionary.  Base sentiment words
      // reach the dictionary through the frequency table; these do not.
      FDomainLex.LoadFile_(base + 'sentiment_ext.txt');
      FDomainLex.MergeIntoBigWord_();
    end;

  if FileExists(base + 'modifier_ext.txt') then
      FLoad.ModifierExt := FSentiment.LoadModifier_(base + 'modifier_ext.txt');

  // The sentiment analyzer keeps a private tokenizer on purpose: the negation
  // words (不, 没有) are stop words for every other stage, and dropping them as
  // tokens would silently disable the negation rule.  That tokenizer therefore
  // owns no tables of its own, and without this copy it splits a sentence into
  // single characters, so a curated phrase such as 服务专业 or 态度生硬 is never
  // looked up as one word and the whole extension table stays invisible.
  // Only the frequency side is copied; stop words are deliberately not.
  if FileExists(base + 'freq_all.txt') then
      FSentiment.Tokenizer.LoadFreqFile_(base + 'freq_all.txt');
  if FileExists(base + 'freq_ext.txt') then
      FSentiment.Tokenizer.LoadFreqFile_(base + 'freq_ext.txt');
end;

function TNLP_Pipeline.Ready_: Boolean;
begin
  Result := (FLoad.StopWords > 0) and (FLoad.Frequencies > 0);
end;

function TNLP_Pipeline.Tokenize_(const Text_: TUPascalString; const Tokens: TListPascalString): Integer;
begin
  Result := FTokenizer.Tokenize_(Text_, Tokens);
end;

function TNLP_Pipeline.TokenizeText_(const Text_: TUPascalString): TUPascalString;
begin
  Result := FTokenizer.TokenizeText_(Text_);
end;

function TNLP_Pipeline.FitLines_(const Lines: TListPascalString): Integer;
var
  i: Integer;
begin
  if Lines = nil then
      Exit(0);
  for i := 0 to Lines.Count - 1 do
      FIdf.AddDocument_(U_From_P(Lines[i]));
  FIdf.Fit_;
  Result := FIdf.DocumentCount_;
end;

function TNLP_Pipeline.Keywords_(const Text_: TUPascalString; const Top_N: Integer;
  const Names: TListPascalString; const Weights: TNLP_WeightMap): Integer;
begin
  Result := FKeyword.Extract_(Text_, Top_N, Names, Weights);
end;

function TNLP_Pipeline.Score_(const Text_: TUPascalString): Double;
begin
  Result := FSentiment.Score_(Text_);
end;

function TNLP_Pipeline.Polarity_(const Text_: TUPascalString): TPascalString;
begin
  Result := FSentiment.Polarity_(Text_);
end;

function TNLP_Pipeline.Sentiment_(const Text_: TUPascalString;
  const Detail_: TListPascalString): TNLP_SentimentResult;
begin
  Result := FSentiment.Analyze_(Text_, Detail_);
end;

function TNLP_Pipeline.Similar_(const A, B: TUPascalString): Double;
var
  va, vb: TNLP_Vector;
begin
  Result := 0;
  va := VectorOf_(A);
  vb := VectorOf_(B);
  try
    Result := va.Cosine_(vb);
  finally
    DisposeObject([va, vb]);
  end;
end;

function TNLP_Pipeline.TrainLines_(const Lines: TListPascalString): Integer;
var
  i, p: Integer;
  line_: TPascalString;
  label_, text_: TPascalString;
begin
  Result := 0;
  if Lines = nil then
      Exit;
  for i := 0 to Lines.Count - 1 do
    begin
      line_ := Lines[i];
      p := Pos(#9, line_.Text);
      if p <= 1 then
          continue;
      label_ := line_.Copy(1, p - 1);
      text_ := line_.Copy(p + 1, line_.Len);
      if (label_.Len = 0) or (text_.Len = 0) then
          continue;
      FBayes.AddDocument_(U_From_P(text_), U_From_P(label_));
      inc(Result);
    end;
  if Result > 0 then
      FBayes.Train_;
end;

function TNLP_Pipeline.TrainFile_(const FileName: SystemString): Integer;
var
  Corpus: TNLP_Corpus;
  Lines: TListPascalString;
  Resolved: SystemString;
begin
  // A bare relative name is looked up inside the data root first, so callers can
  // write 'corpus\train_labeled.txt' instead of building a path by hand.
  Resolved := FileName;
  if not FileExists(Resolved) then
    begin
      Resolved := NLP_DataPath_(FileName);
      if not FileExists(Resolved) then
          Resolved := FileName;
    end;
  Corpus := TNLP_Corpus.Create;
  Lines := TListPascalString.Create;
  try
    Corpus.LoadLines_(Resolved, Lines);
    Result := TrainLines_(Lines);
  finally
    DisposeObject([Corpus, Lines]);
  end;
end;

function TNLP_Pipeline.Classify_(const Text_: TUPascalString; const Scores: TNLP_WeightMap): TUPascalString;
begin
  if not FBayes.Fitted_ then
      Exit('');
  Result := FBayes.Predict_(Text_, Scores);
end;

procedure TNLP_Pipeline.AttachDomain_(const Weight: Double);
begin
  if FDomain.Count_ = 0 then
      Exit;
  FBayes.AttachDomainMap_(FDomain);
  FBayes.DomainWeight := Weight;
end;

// ---------------------------------------------------------------------------
// self test
// ---------------------------------------------------------------------------
var
  SelfPassed: Integer = 0;
  SelfFailed: Integer = 0;

procedure SelfCheck_(const Name_: string; const Cond_: Boolean; const Info_: string);
begin
  if Cond_ then
    begin
      inc(SelfPassed);
      WriteLn('[PASS] ', Name_, ' ', Info_);
    end
  else
    begin
      inc(SelfFailed);
      WriteLn('[FAIL] ', Name_, ' ', Info_);
    end;
end;

// One line view of the sentiment detail list, for the diagnostics above.
function JoinDetail_(const L: TListPascalString): TPascalString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to L.Count - 1 do
    begin
      if i > 0 then
          Result.Append(TPascalString('|'));
      Result.Append(L[i]);
    end;
end;

// Append every line of Src to Dest prefixed with "Label<TAB>", the training
// format TrainLines_ expects.
procedure CopyLines_(const Src: TListPascalString; const Label_: string;
  const Dest: TListPascalString);
var
  i: Integer;
begin
  for i := 0 to Src.Count - 1 do
      Dest.Append(TPascalString(Label_) + #9 + Src[i]);
end;

function NLP_Pipeline_SelfTest_(const Root_: SystemString = ''): Boolean;
var
  P: TNLP_Pipeline;
  Corpus: TNLP_Corpus;
  techLines, sportLines, train, tokens, names, detail, sentences: TListPascalString;
  weights: TNLP_WeightMap;
  n: Integer;
  label_: TUPascalString;
  res: TNLP_SentimentResult;
  same, cross: Double;
  doc: TUPascalString;
begin
  SelfPassed := 0;
  SelfFailed := 0;
  P := TNLP_Pipeline.Create;
  Corpus := TNLP_Corpus.Create;
  techLines := TListPascalString.Create;
  sportLines := TListPascalString.Create;
  train := TListPascalString.Create;
  tokens := TListPascalString.Create;
  names := TListPascalString.Create;
  detail := TListPascalString.Create;
  sentences := TListPascalString.Create;
  weights := TNLP_WeightMap.Create(NLP_HASH_DOC);
  try
    WriteLn('--- NLP pipeline self test ---');
    n := P.Init_(Root_);
    SelfCheck_('init', P.Ready_ and (n >= 3),
      Format('resources=%d stop=%d freq=%d domain=%d idf=%d sentiment=%d',
      [n, P.Load.StopWords, P.Load.Frequencies, P.Load.DomainTags,
       P.Load.IdfTerms, P.Load.SentimentWords]));

    Corpus.LoadLines_(NLP_DataPath_('corpus\doc_tech.txt'), techLines);
    Corpus.LoadLines_(NLP_DataPath_('corpus\doc_sport.txt'), sportLines);
    SelfCheck_('corpus', (techLines.Count > 0) and (sportLines.Count > 0),
      Format('tech=%d sport=%d', [techLines.Count, sportLines.Count]));

    doc := U_From_P(techLines[0]);
    n := P.Tokenize_(doc, tokens);
    SelfCheck_('segment', n >= 3, Format('tokens=%d', [n]));

    names.Clear;
    weights.Clear;
    n := P.Keywords_(doc, 6, names, weights);
    SelfCheck_('keywords', n >= 3, Format('count=%d', [n]));

    // The probe sentences come from a file, not from a source literal: a literal
    // would depend on how the compiler reads the source encoding, and the rest
    // of the project already keeps its Chinese test data on disk.
    Corpus.LoadLines_(NLP_DataPath_('corpus\sentiment_query.txt'), sentences);
    SelfCheck_('sentiment-corpus', sentences.Count >= 2,
      Format('lines=%d', [sentences.Count]));

    if sentences.Count >= 1 then
      begin
        doc := U_From_P(sentences[0]);
        tokens.Clear;
        n := P.Tokenize_(doc, tokens);
        WriteLn(Format('  positive probe tokens count=%d : %s', [n, JoinDetail_(tokens).Text]));
        label_ := P.Polarity_(doc);
        detail.Clear;
        res := P.Sentiment_(doc, detail);
        WriteLn(Format('  positive hits=%d score=%.4f polarity=%s detail=%s',
          [res.Hits, res.Score, res.Polarity.Text, JoinDetail_(detail).Text]));
        SelfCheck_('sentiment-positive', label_.Text = 'positive', label_.Text);
      end;

    if sentences.Count >= 2 then
      begin
        doc := U_From_P(sentences[1]);
        tokens.Clear;
        n := P.Tokenize_(doc, tokens);
        WriteLn(Format('  negative probe tokens count=%d : %s', [n, JoinDetail_(tokens).Text]));
        label_ := P.Polarity_(doc);
        detail.Clear;
        res := P.Sentiment_(doc, detail);
        WriteLn(Format('  negative hits=%d score=%.4f polarity=%s detail=%s',
          [res.Hits, res.Score, res.Polarity.Text, JoinDetail_(detail).Text]));
        SelfCheck_('sentiment-negative', label_.Text = 'negative', label_.Text);
      end;

    // Train on the two labelled demo files: each file is one class.
    CopyLines_(techLines, 'tech', train);
    CopyLines_(sportLines, 'sport', train);
    n := P.TrainLines_(train);
    SelfCheck_('train', P.Bayes.Fitted_ and (n > 0),
      Format('documents=%d vocabulary=%d', [P.Bayes.DocumentCount_, P.Bayes.VocabularyCount_]));
    label_ := P.Classify_(U_From_P(techLines[0]), weights);
    SelfCheck_('classify-tech', label_.Text = 'tech', label_.Text);
    if sportLines.Count > 0 then
      label_ := P.Classify_(U_From_P(sportLines[0]), weights)
    else
        label_ := '';
    SelfCheck_('classify-sport', label_.Text = 'sport', label_.Text);

    // Similarity needs a fitted model: the external IDF table alone covers only
    // the 170k vocabulary of the shipped table, and a short demo document is
    // mostly made of words outside it.
    n := P.FitLines_(train);
    WriteLn(Format('  tfidf fitted documents=%d vocabulary=%d', [n, P.IdF.VocabularyCount_]));
    if (techLines.Count > 0) and (sportLines.Count > 0) then
      begin
        // Self similarity is the honest invariant: the vectors are normalised, so
        // a text against itself must score 1.0, while a document of the other
        // class must score lower.
        same := P.Similar_(U_From_P(techLines[0]), U_From_P(techLines[0]));
        cross := P.Similar_(U_From_P(techLines[0]), U_From_P(sportLines[0]));
        SelfCheck_('similarity', (same > 0.99) and (cross < same),
          Format('self=%.4f cross=%.4f', [same, cross]));
      end;
  finally
    WriteLn(Format('RESULT passed=%d failed=%d', [SelfPassed, SelfFailed]));
    DisposeObject([weights, detail, sentences, names, tokens, train, sportLines, techLines, Corpus, P]);
  end;
  Result := SelfFailed = 0;
end;

end.
