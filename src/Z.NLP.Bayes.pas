{ ****************************************************************************** }
{ * NLP Bayes                                                                   * }
{ *                                                                            * }
{ * Naive Bayes text classifier over Chinese tokens.                            * }
{ *                                                                            * }
{ * Z.Learn.TextBayes splits on ASCII only, so a Chinese document collapses into * }
{ * a handful of "unknown" tokens there.  This unit keeps the Z.NLP tokenizer in * }
{ * front of the model.                                                         * }
{ *                                                                            * }
{ * Storage: typed byte-keyed tables from Z.NLP.Tables.  The earlier version used * }
{ * THashVariantList with "class<0x01>term" composite keys; that built one        * }
{ * string per (class, term) pair for every predicted token, and a misspelt key   * }
{ * silently created a second table.  Nested maps remove both problems.          * }
{ *   classDoc    : class name -> document count                                 * }
{ *   classTotal  : class name -> token count                                    * }
{ *   termCount   : class name -> (term -> count)                                * }
{ *   vocab       : term -> present           (only to size |V|)                 * }
{ *                                                                            * }
{ * Model: multinomial Naive Bayes with Laplace smoothing.                      * }
{ *   log P(c|d) = log(N_c / N) + sum_t count_t * log((n_ct + alpha) /          * }
{ *                                                (n_c + alpha * |V|))         * }
{ ****************************************************************************** }
unit Z.NLP.Bayes;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables,
  Z.NLP.Tokenizer, Z.NLP.Corpus;

type
  TNLP_Bayes = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    // All tables are typed (Z.NLP.Tables): class -> counts and class -> term ->
    // count are nested byte-keyed maps, so a (class, term) pair no longer has to
    // be flattened into a "class<0x01>term" string for every lookup.
    FClassDoc: TNLP_CountMap;      // class -> documents
    FClassTotal: TNLP_CountMap;    // class -> tokens
    FTermCount: TNLP_CountBag;     // class -> term -> count
    FVocab: TNLP_WordSet;          // global vocabulary
    FAlpha: Double;
    FDocN: Integer;
    FVocabN: Integer;
    FFitted: Boolean;
    // Optional domain prior: a 330k word table of word -> domain tag, and the tag
    // occurrences seen per class during training.  Weight 0 keeps the old model.
    FDomainMap: TNLP_DomainMap;
    FTagCount: TNLP_CountBag;      // class -> tag -> occurrences
    FTagGlobal: TNLP_CountMap;     // tag -> occurrences over all classes
    FClassTagTotal: TNLP_CountMap; // class -> tag occurrences
    FDomainWeight: Double;
    // Drop the class-frequency prior; see UniformPrior in the properties.
    FUniformPrior: Boolean;
  public
    constructor Create; overload;
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean); overload;
    destructor Destroy; override;

    procedure Clear_;

    // Train one document: "Text_ belongs to ClassName_".  Repeated calls
    // accumulate, so a class can be trained incrementally.
    procedure AddDocument_(const Text_: TUPascalString; const ClassName_: TUPascalString);

    // Finalise the model (vocabulary size, document count, alpha).
    procedure Train_;
    function Fitted_: Boolean;

    // Returns the winning class.  LogScores, when given, is cleared and filled
    // with class name -> log probability (a negative number).
    function Predict_(const Text_: TUPascalString; const LogScores: TNLP_WeightMap): TUPascalString;
    function PredictTokens_(const Tokens: TListPascalString; const LogScores: TNLP_WeightMap): TUPascalString;

    // Plain UTF-8 text format, written by this unit (see SaveToFile_ body).
    procedure SaveToFile_(const FileName: SystemString);
    procedure LoadFromFile_(const FileName: SystemString);

    function DocumentCount_: Integer;
    function VocabularyCount_: Integer;
    function ClassCount_: Integer;
    function ClassDocuments_(const ClassName_: TPascalString): Integer;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    // Laplace smoothing factor; 1.0 is the usual choice.
    property Alpha: Double read FAlpha write FAlpha;

    // The class prior is Ln(documents(c) / documents) by default, which is what
    // a corpus with balanced classes wants.  When one class has far fewer
    // labelled documents than another - a demo's 90 hand-written requests
    // against 600 reviews - that prior alone costs the small class about
    // Ln(600/90) = 1.9 nat, and it loses arguments its vocabulary would win.
    // UniformPrior drops the prior term, so the decision is made on likelihood
    // alone.  It is not persisted: it is a runtime switch, not part of the model.
    property UniformPrior: Boolean read FUniformPrior write FUniformPrior;

    // Domain prior.  Attach a word -> tag table (not owned), then set a weight;
    // prediction adds weight * log(P(tag|class) / P(tag)) for every tag a query
    // token carries.  Weight stays 0 unless the caller opts in.
    procedure AttachDomainMap_(const Map_: TNLP_DomainMap);
    property DomainWeight: Double read FDomainWeight write FDomainWeight;
    function DomainTagCount_: Integer;
  end;

implementation

uses SysUtils;

{ Separator and key packing used to live here as MakeKey_ / SplitKey_.  The nested
  class -> term table of Z.NLP.Tables replaced them: a composite "class<0x01>term"
  string had to be built for every (class, term) lookup, which is |classes| extra
  allocations per predicted token. }

// Split a TAB separated line into fields on the UTF-8 byte form, so no code page
// conversion can touch the field content.
procedure SplitTabs_(const Line_: TPascalString; const Fields: TListPascalString);
var
  b, pb: TBytes;
  i, start_: Integer;
  part: TPascalString;
begin
  Fields.Clear;
  b := Line_.Bytes;
  start_ := 0;
  for i := 0 to Length(b) do
    if (i = Length(b)) or (b[i] = 9) then
      begin
        SetLength(pb, i - start_);
        if i > start_ then
            CopyPtr(@b[start_], @pb[0], i - start_);
        part.UTF8 := pb;
        Fields.Add(part);
        start_ := i + 1;
      end;
end;

constructor TNLP_Bayes.Create;
begin
  inherited Create;
  FTokenizer := TNLP_Tokenizer.Create;
  FOwnsTokenizer := True;
  FClassDoc := TNLP_CountMap.Create(NLP_HASH_TAG);
  FClassTotal := TNLP_CountMap.Create(NLP_HASH_TAG);
  FTermCount := TNLP_CountBag.Create(NLP_HASH_TAG);
  FVocab := TNLP_WordSet.Create(NLP_HASH_WORD);
  FAlpha := 1.0;
  FDocN := 0;
  FVocabN := 0;
  FFitted := False;
  FUniformPrior := False;
  FDomainMap := nil;
  FTagCount := TNLP_CountBag.Create(NLP_HASH_TAG);
  FTagGlobal := TNLP_CountMap.Create(NLP_HASH_TAG);
  FClassTagTotal := TNLP_CountMap.Create(NLP_HASH_TAG);
  FDomainWeight := 0;
end;

constructor TNLP_Bayes.Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean);
begin
  Create;
  if (Tokenizer_ <> nil) and (Tokenizer_ <> FTokenizer) then
    begin
      if FOwnsTokenizer then
          DisposeObject(FTokenizer);
      FTokenizer := Tokenizer_;
      FOwnsTokenizer := OwnTokenizer_;
    end;
end;

destructor TNLP_Bayes.Destroy;
begin
  DisposeObject(FClassDoc);
  DisposeObject(FClassTotal);
  DisposeObject(FTermCount);
  DisposeObject(FVocab);
  DisposeObject(FTagCount);
  DisposeObject(FTagGlobal);
  DisposeObject(FClassTagTotal);
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

procedure TNLP_Bayes.Clear_;
begin
  FClassDoc.Clear;
  FClassTotal.Clear;
  FTermCount.Clear;
  FVocab.Clear;
  FTagCount.Clear;
  FTagGlobal.Clear;
  FClassTagTotal.Clear;
  FDocN := 0;
  FVocabN := 0;
  FFitted := False;
end;

procedure TNLP_Bayes.AddDocument_(const Text_: TUPascalString; const ClassName_: TUPascalString);
var
  tokens: TListPascalString;
  cls, term, tag: TPascalString;
  inner: TNLP_CountMap;
  i: Integer;
begin
  if ClassName_.L = 0 then
      raise Core_Exception.Create('NLP Bayes: empty class name');
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    cls := P_From_U(ClassName_);

    // One inner map for the whole document: Inner_ is a single hash probe, so it
    // must not be called per token.
    inner := FTermCount.Inner_(cls, NLP_HASH_WORD);
    for i := 0 to tokens.Count - 1 do
      begin
        if tokens[i].L = 0 then
            continue;
        term := tokens[i];
        inner.Inc_(term);
        // Vocabulary is global, so |V| stays the smoothing denominator.
        FVocab.Include_(term);
        // Domain prior bookkeeping: same tokens, tag side.
        if FDomainMap <> nil then
          begin
            tag := FDomainMap.TagOf_(term);
            if tag.Len > 0 then
              begin
                FTagCount.Inner_(cls, NLP_HASH_ADJ).Inc_(tag);
                FTagGlobal.Inc_(tag);
                FClassTagTotal.Inc_(cls);
              end;
          end;
      end;

    FClassDoc.Inc_(cls);
    FClassTotal.Inc_(cls, tokens.Count);

    inc(FDocN);
    FVocabN := 0;      // invalidated, Train_ recomputes it
    FFitted := False;
  finally
    DisposeObject(tokens);
  end;
end;

procedure TNLP_Bayes.Train_;
begin
  FVocabN := FVocab.Count;
  FFitted := True;
end;

function TNLP_Bayes.Fitted_: Boolean;
begin
  Result := FFitted and (FDocN > 0) and (FVocabN > 0);
end;

function TNLP_Bayes.PredictTokens_(const Tokens: TListPascalString; const LogScores: TNLP_WeightMap): TUPascalString;
var
  counts: TNLP_CountMap;
  queryNames, classNames, tagNames: TListPascalString;
  i, j: Integer;
  cls, bestClass, term, tag: TPascalString;
  tc, total, docCount, score, best, denom, cnt: Double;
  tagCounts: TNLP_CountMap;
  inner, tagInner: TNLP_CountMap;
  ct, gt, tagN, clsTagTotal, pClass, pGlobal, grandTag, tagHits: Double;
begin
  Result := '';
  if not Fitted_ then
      raise Core_Exception.Create('NLP Bayes: model is not trained');
  if LogScores <> nil then
      LogScores.Clear;

  counts := TNLP_CountMap.Create(NLP_HASH_DOC);
  queryNames := TListPascalString.Create;
  classNames := TListPascalString.Create;
  tagNames := TListPascalString.Create;
  try
    // Count the query terms once so every class is scored on the same data.
    for i := 0 to Tokens.Count - 1 do
      begin
        if Tokens[i].L = 0 then
            continue;
        counts.Inc_(Tokens[i]);
      end;
    counts.Keys_(queryNames);
    FClassDoc.Keys_(classNames);

    // Total tag occurrences over every class, the denominator of P(tag).
    grandTag := 0;
    for i := 0 to classNames.Count - 1 do
        grandTag := grandTag + FClassTagTotal.Get_(classNames[i]);

    // Domain side of the query: how often each tag is hit by the query tokens.
    tagCounts := nil;
    if (FDomainMap <> nil) and (FDomainWeight <> 0) then
      begin
        tagCounts := TNLP_CountMap.Create(NLP_HASH_TAG);
        for i := 0 to Tokens.Count - 1 do
          begin
            if Tokens[i].L = 0 then
                continue;
            tag := FDomainMap.TagOf_(Tokens[i]);
            if tag.Len > 0 then
                tagCounts.Inc_(tag);
          end;
      end;

    best := -1.7E308;
    bestClass := '';
    for i := 0 to classNames.Count - 1 do
      begin
        cls := classNames[i];
        docCount := FClassDoc.Get_(cls);
        total := FClassTotal.Get_(cls);
        if (docCount <= 0) or (total <= 0) then
            continue;
        if FUniformPrior then
            score := 0        // equal priors: ln(1/|classes|) is a constant
        else
            score := Ln(docCount / FDocN);
        denom := total + FAlpha * FVocabN;
        tagInner := FTermCount.InnerIfExists_(cls);
        for j := 0 to queryNames.Count - 1 do
          begin
            term := queryNames[j];
            cnt := counts.Get_(term);
            if tagInner <> nil then
                tc := tagInner.Get_(term)
            else
                tc := 0;
            score := score + cnt * Ln((tc + FAlpha) / denom);
          end;
        if (tagCounts <> nil) and (tagCounts.Count > 0) then
          begin
            clsTagTotal := FClassTagTotal.Get_(cls);
            tagN := FTagGlobal.Count;
            tagCounts.Keys_(tagNames);
            inner := FTagCount.InnerIfExists_(cls);
            for j := 0 to tagNames.Count - 1 do
              begin
                tag := tagNames[j];
                if inner <> nil then
                    ct := inner.Get_(tag)
                else
                    ct := 0;
                gt := FTagGlobal.Get_(tag);
                // Conditional tag probability in this class versus overall.
                pClass := (ct + 0.5) / (clsTagTotal + 0.5 * tagN);
                pGlobal := (gt + 0.5) / (grandTag + 0.5 * tagN);
                tagHits := tagCounts.Get_(tag);
                score := score + FDomainWeight * tagHits * Ln(pClass / pGlobal);
              end;
          end;
        if LogScores <> nil then
            LogScores.Put_(cls, score);
        if score > best then
          begin
            best := score;
            bestClass := cls;
          end;
      end;
    Result := bestClass;
  finally
    DisposeObject([counts, queryNames, classNames, tagNames]);
    if tagCounts <> nil then
        DisposeObject(tagCounts);
  end;
end;

function TNLP_Bayes.Predict_(const Text_: TUPascalString; const LogScores: TNLP_WeightMap): TUPascalString;
var
  tokens: TListPascalString;
begin
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    Result := PredictTokens_(tokens, LogScores);
  finally
    DisposeObject(tokens);
  end;
end;

// Model file format (UTF-8, TAB separated, one record per line):
//   nlp-bayes<TAB>1
//   N<TAB>documents
//   V<TAB>vocabulary
//   A<TAB>alpha
//   C<TAB>class<TAB>documentCount<TAB>tokenCount
//   T<TAB>class<TAB>term<TAB>count
procedure TNLP_Bayes.SaveToFile_(const FileName: SystemString);
var
  lines: TListPascalString;
  classes, terms: TListPascalString;
  inner: TNLP_CountMap;
  i, j: Integer;
  line, cls, term: TPascalString;
begin
  if not FFitted then
      Train_;
  lines := TListPascalString.Create;
  classes := TListPascalString.Create;
  terms := TListPascalString.Create;
  try
    line := 'nlp-bayes';
    line := line + #9 + '1';
    lines.Add(line);

    line := 'N';
    line := line + #9 + IntToStr(FDocN);
    lines.Add(line);

    line := 'V';
    line := line + #9 + IntToStr(FVocabN);
    lines.Add(line);

    line := 'A';
    line := line + #9 + Format('%.6f', [FAlpha]);
    lines.Add(line);

    // Classes are written in ascending byte order and terms per class likewise,
    // so two runs of the same model produce byte identical files.  The hash
    // tables themselves have no meaningful order.
    FClassDoc.Keys_(classes);
    classes.Sort;
    for i := 0 to classes.Count - 1 do
      begin
        cls := classes[i];
        line := 'C';
        line := line + #9 + cls;
        line := line + #9 + IntToStr(FClassDoc.Get_(cls));
        line := line + #9 + IntToStr(FClassTotal.Get_(cls));
        lines.Add(line);
      end;

    FTermCount.Keys_(classes);
    classes.Sort;
    for i := 0 to classes.Count - 1 do
      begin
        cls := classes[i];
        inner := FTermCount.InnerIfExists_(cls);
        if inner = nil then
            continue;
        inner.Keys_(terms);
        terms.Sort;
        for j := 0 to terms.Count - 1 do
          begin
            term := terms[j];
            line := 'T';
            line := line + #9 + cls;
            line := line + #9 + term;
            line := line + #9 + IntToStr(inner.Get_(term));
            lines.Add(line);
          end;
      end;

    lines.SaveToFile(FileName);
  finally
    DisposeObject([lines, classes, terms]);
  end;
end;

procedure TNLP_Bayes.LoadFromFile_(const FileName: SystemString);
var
  lines, fields: TListPascalString;
  i: Integer;
  kind, cls, term: TPascalString;
  cnt: Integer;
  stat: TNLP_Load_Stat;
begin
  Clear_;
  lines := TListPascalString.Create;
  fields := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, lines, stat) then
        exit;
    FAlpha := 1.0;
    for i := 0 to lines.Count - 1 do
      begin
        SplitTabs_(lines[i], fields);
        if fields.Count = 0 then
            continue;
        kind := fields[0];
        if kind.Text = 'N' then
            FDocN := StrToIntDef(fields[1].Text, 0)
        else if kind.Text = 'V' then
            FVocabN := StrToIntDef(fields[1].Text, 0)
        else if kind.Text = 'A' then
            FAlpha := StrToFloatDef(fields[1].Text, 1.0)
        else if kind.Text = 'C' then
          begin
            cls := fields[1];
            cnt := StrToIntDef(fields[2].Text, 0);
            FClassDoc.Put_(cls, cnt);
            cnt := StrToIntDef(fields[3].Text, 0);
            FClassTotal.Put_(cls, cnt);
          end
        else if kind.Text = 'T' then
          begin
            cls := fields[1];
            term := fields[2];
            cnt := StrToIntDef(fields[3].Text, 0);
            FTermCount.Inner_(cls, NLP_HASH_WORD).Put_(term, cnt);
            FVocab.Include_(term);
          end;
      end;
  finally
    DisposeObject([lines, fields]);
  end;
  // Recompute the vocabulary size from the loaded terms unless the file already
  // carried a larger value, which can only mean extra terms were pruned.
  if FVocab.Count > FVocabN then
      FVocabN := FVocab.Count;
  FFitted := (FDocN > 0) and (FVocabN > 0);
end;

function TNLP_Bayes.DocumentCount_: Integer;
begin
  Result := FDocN;
end;

function TNLP_Bayes.VocabularyCount_: Integer;
begin
  Result := FVocabN;
end;

function TNLP_Bayes.ClassCount_: Integer;
begin
  Result := FClassDoc.Count;
end;

function TNLP_Bayes.ClassDocuments_(const ClassName_: TPascalString): Integer;
begin
  Result := FClassDoc.Get_(ClassName_);
end;


procedure TNLP_Bayes.AttachDomainMap_(const Map_: TNLP_DomainMap);
begin
  FDomainMap := Map_;
end;

function TNLP_Bayes.DomainTagCount_: Integer;
begin
  Result := FTagGlobal.Count;
end;
end.
