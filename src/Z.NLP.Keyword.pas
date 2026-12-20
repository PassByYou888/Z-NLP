{ ****************************************************************************** }
{ * NLP Keyword                                                                * }
{ *                                                                            * }
{ * Keyword extraction for Chinese text.  Two complementary algorithms:         * }
{ *   nkmTFIDF    - term frequency times inverse document frequency.  Needs a   * }
{ *                 fitted TNLP_TFIDF, so it reflects the whole corpus and       * }
{ *                 therefore rewards words that are typical for this document  * }
{ *                 but rare in the corpus.                                     * }
{ *   nkmTextRank - a graph over co-occurring terms inside the document alone,  * }
{ *                 so it works without any corpus and is usable for a single   * }
{ *                 short text.                                                 * }
{ * Both reuse TNLP_Tokenizer, so segmentation and stop words follow exactly the * }
{ * same rules as the vectors and the classifier.                               * }
{ ****************************************************************************** }
unit Z.NLP.Keyword;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables,
  Z.NLP.Tokenizer, Z.NLP.Vector;

type
  TNLP_KeywordMode = (nkmTFIDF, nkmTextRank);

  TNLP_Keyword = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    FModel: TNLP_TFIDF;
    FOwnsModel: Boolean;
    FMode: TNLP_KeywordMode;
    FWindow: Integer;
    FDamping: Double;
    FIterations: Integer;
    FMinTermLen: Integer;
    function Acceptable_(const t: TPascalString): Boolean;
    // Fill Scores with one TextRank weight per unique term of the document.
    procedure TextRankScores_(const Tokens: TListPascalString; const Scores: TNLP_WeightMap);
    // Copy the Top_N strongest entries of Candidates / Weights into the outputs.
    function EmitTop_(const Candidates: TListPascalString; const Weights: TNLP_WeightMap;
      const Top_N: Integer; const Keywords: TListPascalString;
      const Scores: TNLP_WeightMap): Integer;
  public
    constructor Create; overload;
    // Share one tokenizer and one TF-IDF model with the caller, or pass nil to
    // let the extractor create private instances.
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const Model_: TNLP_TFIDF); overload;
    destructor Destroy; override;

    // Feed the TF-IDF model; harmless in TextRank mode.
    procedure AddDocument_(const Text_: TUPascalString);
    procedure Fit_;
    function Fitted_: Boolean;

    // Raw weights, no ordering, for callers that merge several sources.
    function ScoreTerms_(const Text_: TUPascalString; const Scores: TNLP_WeightMap): Integer;

    // Ranked keywords.  The list holds the terms, Scores (optional) receives the
    // matching weights keyed by term.  Returns the number of emitted keywords.
    function Extract_(const Text_: TUPascalString; const Top_N: Integer;
      const Keywords: TListPascalString; const Scores: TNLP_WeightMap): Integer;
    // Same result as one space separated UTF-8 string.
    function ExtractText_(const Text_: TUPascalString; const Top_N: Integer): TUPascalString;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    property Model: TNLP_TFIDF read FModel;
    property Mode: TNLP_KeywordMode read FMode write FMode;
    // Co-occurrence window for TextRank, in tokens (2..10 is the useful range).
    property Window: Integer read FWindow write FWindow;
    property Damping: Double read FDamping write FDamping;
    property Iterations: Integer read FIterations write FIterations;
    // Terms shorter than this many characters are never keywords.
    property MinTermLen: Integer read FMinTermLen write FMinTermLen;
  end;

implementation

uses SysUtils, Math;

constructor TNLP_Keyword.Create;
begin
  inherited Create;
  FTokenizer := TNLP_Tokenizer.Create;
  FOwnsTokenizer := True;
  FModel := TNLP_TFIDF.Create(FTokenizer, False);
  FOwnsModel := True;
  FMode := nkmTextRank;     // works without a corpus, safest default
  FWindow := 5;
  FDamping := 0.85;
  FIterations := 30;
  FMinTermLen := 2;
end;

constructor TNLP_Keyword.Create(const Tokenizer_: TNLP_Tokenizer; const Model_: TNLP_TFIDF);
begin
  inherited Create;
  if Tokenizer_ <> nil then
    begin
      FTokenizer := Tokenizer_;
      FOwnsTokenizer := False;
    end
  else
    begin
      FTokenizer := TNLP_Tokenizer.Create;
      FOwnsTokenizer := True;
    end;
  if Model_ <> nil then
    begin
      FModel := Model_;
      FOwnsModel := False;
    end
  else
    begin
      FModel := TNLP_TFIDF.Create(FTokenizer, False);
      FOwnsModel := True;
    end;
  FMode := nkmTextRank;
  FWindow := 5;
  FDamping := 0.85;
  FIterations := 30;
  FMinTermLen := 2;
end;

destructor TNLP_Keyword.Destroy;
begin
  if FOwnsModel then
      DisposeObject(FModel);
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

procedure TNLP_Keyword.AddDocument_(const Text_: TUPascalString);
begin
  if FModel <> nil then
      FModel.AddDocument_(Text_);
end;

procedure TNLP_Keyword.Fit_;
begin
  if FModel <> nil then
      FModel.Fit_;
end;

function TNLP_Keyword.Fitted_: Boolean;
begin
  Result := (FModel <> nil) and FModel.Fitted_;
end;

function TNLP_Keyword.Acceptable_(const t: TPascalString): Boolean;
begin
  // Length is measured in characters of the wide form, so a Chinese term counts
  // its characters and an ASCII term counts its letters, independent of code page.
  Result := (t.L > 0) and (U_From_P(t).L >= FMinTermLen);
end;

procedure TNLP_Keyword.TextRankScores_(const Tokens: TListPascalString; const Scores: TNLP_WeightMap);
var
  uniq, names: TListPascalString;
  seen: TNLP_WordSet;
  adj: TNLP_WeightBag;       // term -> neighbour -> weight, stored per direction
  outSum: TNLP_WeightMap;    // term -> sum of every incident edge weight
  next: TNLP_WeightMap;
  inner: TNLP_WeightMap;
  i, j, it: Integer;
  a, b, nb: TPascalString;
  s, sum, w: Double;
begin
  Scores.Clear;
  uniq := TListPascalString.Create;
  names := TListPascalString.Create;
  seen := TNLP_WordSet.Create(NLP_HASH_DOC);
  adj := TNLP_WeightBag.Create(NLP_HASH_DOC);
  outSum := TNLP_WeightMap.Create(NLP_HASH_DOC);
  next := TNLP_WeightMap.Create(NLP_HASH_DOC);
  try
    // Unique acceptable terms: a word repeated ten times must not dominate the
    // graph merely because of its repetition.
    for i := 0 to Tokens.Count - 1 do
      begin
        if not Acceptable_(Tokens[i]) then
            continue;
        a := Tokens[i];
        if seen.Has_(a) then
            continue;
        seen.Include_(a);
        uniq.Add(a);
      end;

    // Undirected co-occurrence inside a sliding window.  Each pair is stored in
    // both directions, which turns the power iteration below into a walk over
    // real neighbours instead of a scan of the whole candidate set.
    for i := 0 to Tokens.Count - 1 do
      begin
        if not Acceptable_(Tokens[i]) then
            continue;
        a := Tokens[i];
        for j := i + 1 to Min(i + FWindow, Tokens.Count - 1) do
          begin
            if not Acceptable_(Tokens[j]) then
                continue;
            b := Tokens[j];
            if a.Same(@b) then
                continue;
            adj.Inner_(a, NLP_HASH_ADJ).Add_(b, 1.0);
            adj.Inner_(b, NLP_HASH_ADJ).Add_(a, 1.0);
          end;
      end;

    // Out-degree weight of every term: the sum over all edges that touch it.
    adj.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        inner := adj.InnerIfExists_(names[i]);
        if inner <> nil then
            outSum.Put_(names[i], inner.Total_);
      end;

    // Uniform start, then plain power iteration:
    //   S(t) = (1 - d) + d * sum over neighbours n of (w(n,t) / outSum(n)) * S(n)
    for i := 0 to uniq.Count - 1 do
        Scores.Put_(uniq[i], 1.0);

    for it := 1 to FIterations do
      begin
        next.Clear;
        for i := 0 to uniq.Count - 1 do
          begin
            a := uniq[i];
            sum := 0;
            inner := adj.InnerIfExists_(a);
            if inner <> nil then
              begin
                inner.Keys_(names);
                for j := 0 to names.Count - 1 do
                  begin
                    nb := names[j];
                    w := outSum.Get_(nb);
                    if w <= 0 then
                        continue;
                    sum := sum + inner.Get_(nb) / w * Scores.Get_(nb);
                  end;
              end;
            s := (1 - FDamping) + FDamping * sum;
            next.Put_(a, s);
          end;
        // Every term of uniq was written to next, so a plain read is complete.
        for i := 0 to uniq.Count - 1 do
            Scores.Put_(uniq[i], next.Get_(uniq[i]));
      end;
  finally
    DisposeObject([uniq, names, seen, adj, outSum, next]);
  end;
end;

function TNLP_Keyword.ScoreTerms_(const Text_: TUPascalString; const Scores: TNLP_WeightMap): Integer;
var
  tokens: TListPascalString;
  cnt: TNLP_CountMap;
  names: TListPascalString;
  i: Integer;
begin
  Scores.Clear;
  Result := 0;
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    if FMode = nkmTextRank then
      begin
        TextRankScores_(tokens, Scores);
        Result := Scores.Count;
      end
    else
      begin
        if (FModel = nil) or (not FModel.Fitted_) then
            exit;
        // The model counts terms into a typed counter; the public weight map
        // still receives those counts, which is what this mode always returned.
        cnt := TNLP_CountMap.Create(NLP_HASH_DOC);
        names := TListPascalString.Create;
        try
          Result := FModel.CountTermsOfTokens_(tokens, cnt);
          cnt.Keys_(names);
          for i := 0 to names.Count - 1 do
              Scores.Put_(names[i], cnt.Get_(names[i]));
        finally
          DisposeObject([cnt, names]);
        end;
      end;
  finally
    DisposeObject(tokens);
  end;
end;

function TNLP_Keyword.EmitTop_(const Candidates: TListPascalString; const Weights: TNLP_WeightMap;
  const Top_N: Integer; const Keywords: TListPascalString;
  const Scores: TNLP_WeightMap): Integer;
var
  used: array of Boolean;
  i, k, n, bestIdx: Integer;
  bestVal, v: Double;
  t: TPascalString;
begin
  Result := 0;
  if (Candidates = nil) or (Candidates.Count = 0) then
      exit;
  n := Candidates.Count;
  if (Top_N > 0) and (Top_N < n) then
      n := Top_N;
  // A Boolean array replaces the "used index" hash table: the candidate set is a
  // dense 0..Count-1 space, so an index-keyed hash was pure overhead.
  SetLength(used, Candidates.Count);
  for i := 0 to Candidates.Count - 1 do
      used[i] := False;
  for k := 0 to n - 1 do
    begin
      bestIdx := -1;
      bestVal := -1.7E308;
      for i := 0 to Candidates.Count - 1 do
        begin
          if used[i] then
              continue;
          v := Weights.Get_(Candidates[i]);
          if (bestIdx < 0) or (v > bestVal) then
            begin
              bestVal := v;
              bestIdx := i;
            end;
        end;
      if bestIdx < 0 then
          break;
      used[bestIdx] := True;
      t := Candidates[bestIdx];
      if Keywords <> nil then
          Keywords.Add(t);
      if Scores <> nil then
          Scores.Put_(t, bestVal);
      inc(Result);
    end;
  SetLength(used, 0);
end;

function TNLP_Keyword.Extract_(const Text_: TUPascalString; const Top_N: Integer;
  const Keywords: TListPascalString; const Scores: TNLP_WeightMap): Integer;
var
  candidates: TListPascalString;
  weights: TNLP_WeightMap;
  docVec: TNLP_Vector;
  i: Integer;
  t: TPascalString;
  w: Double;
begin
  Result := 0;
  candidates := TListPascalString.Create;
  weights := TNLP_WeightMap.Create(NLP_HASH_DOC);
  try
    if FMode = nkmTFIDF then
      begin
        // Weights need something to weigh with: a fitted local corpus, or the
        // external IDF table that a deployment ships as idf_all.txt.  Demanding
        // Fitted_ alone rejected the documented single-document use case, where
        // only the external table exists, and returned an empty keyword list.
        if (FModel = nil) or
          ((not FModel.Fitted_) and (FModel.ExternalIdfCount_ = 0)) then
            exit;
        docVec := TNLP_Vector.Create;
        try
          if not FModel.Transform_(Text_, docVec) then
              exit;
          // The vector exposes its weight table directly; enumerating it keeps
          // the tf-idf and the TextRank path symmetric in what they return.
          docVec.Data.Keys_(candidates);
          for i := 0 to candidates.Count - 1 do
            begin
              w := docVec.GetTerm_(candidates[i]);
              weights.Put_(candidates[i], w);
            end;
        finally
          DisposeObject(docVec);
        end;
      end
    else
      begin
        ScoreTerms_(Text_, weights);
        weights.Keys_(candidates);
      end;

    // Drop terms that are too short to be meaningful keywords.
    i := 0;
    while i < candidates.Count do
      begin
        t := candidates[i];
        if Acceptable_(t) then
            inc(i)
        else
            candidates.Delete(i);
      end;

    Result := EmitTop_(candidates, weights, Top_N, Keywords, Scores);
  finally
    DisposeObject([candidates, weights]);
  end;
end;

function TNLP_Keyword.ExtractText_(const Text_: TUPascalString; const Top_N: Integer): TUPascalString;
var
  terms: TListPascalString;
  i: Integer;
begin
  Result := '';
  terms := TListPascalString.Create;
  try
    Extract_(Text_, Top_N, terms, nil);
    for i := 0 to terms.Count - 1 do
      begin
        Result.Append(U_From_P(terms[i]));
        if i < terms.Count - 1 then
            Result.Append(USystemChar(' '));
      end;
  finally
    DisposeObject(terms);
  end;
end;

end.
