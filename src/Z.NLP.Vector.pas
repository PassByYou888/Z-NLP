{ ****************************************************************************** }
{ * NLP Vector                                                                  * }
{ *                                                                            * }
{ * Sparse term vectors plus an incremental TF-IDF model.  Term keys are the    * }
{ * UTF-8 byte form of the token, so a vector stays comparable with the         * }
{ * dictionaries of the Z.GBK support system.                                   * }
{ *                                                                            * }
{ * Storage is the typed container set of Z.NLP.Tables (Z.HashList.Templet):    * }
{ *   TNLP_WeightMap  term -> weight       (vector entries, idf)                * }
{ *   TNLP_CountMap   term -> document count                                    * }
{ * Keys are TPascalString byte strings and values are plain Int64 / Double, so * }
{ * no Variant is created and no key passes through the system code page.       * }
{ ****************************************************************************** }
unit Z.NLP.Vector;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Tokenizer;

type
  // One sparse vector: term -> weight.  Term keys are byte strings holding the
  // UTF-8 form of the token.
  TNLP_Vector = class(TCore_Object_Intermediate)
  private
    FData: TNLP_WeightMap;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear_;
    function TermCount_: Integer;

    // Byte domain primitives: a term key is the UTF-8 byte string of the token.
    procedure SetTerm_(const Term_: TPascalString; const Weight: Double);
    function GetTerm_(const Term_: TPascalString): Double;
    procedure AddTerm_(const Term_: TPascalString; const Weight: Double);

    // Wide domain convenience wrappers around the primitives above.
    procedure SetTermU_(const Term_: TUPascalString; const Weight: Double);
    function GetTermU_(const Term_: TUPascalString): Double;

    // Sum of squared weights; the L2 norm is its square root.
    function SquaredNorm_: Double;
    function Norm_: Double;
    // Scale every weight so the L2 norm becomes one, returning the old norm.
    function Normalize_: Double;

    function Dot_(const Other: TNLP_Vector): Double;
    // Cosine similarity; 0 when either vector is empty or has a zero norm.
    function Cosine_(const Other: TNLP_Vector): Double;

    // Append the Top_N strongest terms to Output, ordered by decreasing weight.
    function TopTerms_(const Top_N: Integer; const Output: TListPascalString): Integer;
    // The same data as "term<TAB>weight" lines, one per line.
    function ToText_(const Top_N: Integer): TUPascalString;

    property Data: TNLP_WeightMap read FData;
  end;

  // TF-IDF model over a growing document collection.  Only document frequencies
  // are kept: raw per-document counts are not needed once the model is fitted
  // and a training text can always be re-counted.
  TNLP_TFIDF = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    FDocN: Integer;
    FDocFreq: TNLP_CountMap;      // term -> number of documents containing it
    FIDF: TNLP_WeightMap;         // term -> idf weight
    FExternalIDF: TNLP_WeightMap; // term -> idf weight from a big corpus
    FMinDF: Integer;
    FMaxDFRate: Double;
    FFitted: Boolean;
  public
    constructor Create; overload;
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean); overload;
    destructor Destroy; override;

    // Add one document (or an already tokenized list) and update the frequencies.
    // Returns the number of distinct terms seen in that document.
    function AddDocument_(const Text_: TUPascalString): Integer;
    function AddTokens_(const Tokens: TListPascalString): Integer;

    // Compute idf = ln((N + 1) / (df + 1)) + 1 and drop terms that appear in
    // fewer than MinDF documents or in more than MaxDFRate of all documents.
    procedure Fit_;
    function Fitted_: Boolean;

    // Drop the fitted statistics but keep the external table.  Without it a
    // second FitLines_ pass silently appends to the same document frequencies,
    // so a caller that rebuilds its split ends up training on a mixture of the
    // old and the new corpus.  The documents belong to the caller, hence Reset.
    procedure Clear_;

    // Move the fitted model across a file: Export copies the idf table and the
    // document count out, Import installs them and marks the model fitted.  The
    // documents themselves are not part of the model, so a caller that keeps its
    // own document store can save and restore searchable state this way.
    procedure ExportIdf_(const Target: TNLP_WeightMap; var DocN_: Integer);
    procedure ImportIdf_(const Source: TNLP_WeightMap; const DocN_: Integer);

    // TF-IDF transform of a text or a token list, normalised to unit length.
    function Transform_(const Text_: TUPascalString; const Vec: TNLP_Vector): Boolean;
    function TransformTokens_(const Tokens: TListPascalString; const Vec: TNLP_Vector): Boolean;

    // Raw term counts of a text (shared with keyword extraction and Bayes).
    function CountTerms_(const Text_: TUPascalString; const Counts: TNLP_CountMap): Integer;
    function CountTermsOfTokens_(const Tokens: TListPascalString; const Counts: TNLP_CountMap): Integer;

    function IDF_(const Term_: TPascalString): Double;
    function DocumentFreq_(const Term_: TPascalString): Integer;
    function DocumentCount_: Integer;
    function VocabularyCount_: Integer;

    // External IDF table (word<TAB>weight) derived from a large corpus.  A term
    // that the fitted documents never saw falls back to this table, so a short
    // query still gets a meaningful weight instead of zero.
    procedure LoadIdfFile_(const FileName: SystemString);
    function ExternalIdfCount_: Integer;
    function ResolveIdf_(const Term_: TPascalString): Double;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    property MinDF: Integer read FMinDF write FMinDF;
    property MaxDFRate: Double read FMaxDFRate write FMaxDFRate;
  end;

implementation

uses SysUtils, Z.NLP.Corpus;

constructor TNLP_Vector.Create;
begin
  inherited Create;
  FData := TNLP_WeightMap.Create(NLP_HASH_DOC);
end;

destructor TNLP_Vector.Destroy;
begin
  DisposeObject(FData);
  inherited Destroy;
end;

procedure TNLP_Vector.Clear_;
begin
  FData.Clear;
end;

function TNLP_Vector.TermCount_: Integer;
begin
  Result := FData.Count;
end;

procedure TNLP_Vector.SetTerm_(const Term_: TPascalString; const Weight: Double);
begin
  if Term_.L > 0 then
      FData.Put_(Term_, Weight);
end;

function TNLP_Vector.GetTerm_(const Term_: TPascalString): Double;
begin
  if Term_.L = 0 then
      Result := 0
  else
      Result := FData.Get_(Term_);
end;

procedure TNLP_Vector.AddTerm_(const Term_: TPascalString; const Weight: Double);
begin
  SetTerm_(Term_, GetTerm_(Term_) + Weight);
end;

procedure TNLP_Vector.SetTermU_(const Term_: TUPascalString; const Weight: Double);
var
  p: TPascalString;
begin
  p := P_From_U(Term_);
  SetTerm_(p, Weight);
end;

function TNLP_Vector.GetTermU_(const Term_: TUPascalString): Double;
var
  p: TPascalString;
begin
  p := P_From_U(Term_);
  Result := GetTerm_(p);
end;

function TNLP_Vector.SquaredNorm_: Double;
var
  names: TListPascalString;
  i: Integer;
  w: Double;
begin
  Result := 0;
  if FData.Count = 0 then
      exit;
  names := TListPascalString.Create;
  try
    FData.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        w := FData.Get_(names[i]);
        Result := Result + w * w;
      end;
  finally
    DisposeObject(names);
  end;
end;

function TNLP_Vector.Norm_: Double;
begin
  Result := Sqrt(SquaredNorm_);
end;

function TNLP_Vector.Normalize_: Double;
var
  names: TListPascalString;
  i: Integer;
  w, k: Double;
begin
  Result := Norm_;
  if Result <= 0 then
      exit;
  k := 1 / Result;
  names := TListPascalString.Create;
  try
    FData.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        w := FData.Get_(names[i]);
        FData.Put_(names[i], w * k);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TNLP_Vector.Dot_(const Other: TNLP_Vector): Double;
var
  names: TListPascalString;
  i: Integer;
  w: Double;
begin
  Result := 0;
  if (Other = nil) or (FData.Count = 0) or (Other.FData.Count = 0) then
      exit;
  names := TListPascalString.Create;
  try
    // Walk the smaller vector and probe the larger one, so the number of hash
    // lookups follows the smaller term set.
    if FData.Count <= Other.FData.Count then
        FData.Keys_(names)
    else
        Other.FData.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        w := Other.FData.Get_(names[i]);
        if w = 0 then
            continue;
        Result := Result + FData.Get_(names[i]) * w;
      end;
  finally
    DisposeObject(names);
  end;
end;

function TNLP_Vector.Cosine_(const Other: TNLP_Vector): Double;
var
  n1, n2: Double;
begin
  Result := 0;
  if Other = nil then
      exit;
  n1 := Norm_;
  n2 := Other.Norm_;
  if (n1 <= 0) or (n2 <= 0) then
      exit;
  Result := Dot_(Other) / (n1 * n2);
end;

function TNLP_Vector.TopTerms_(const Top_N: Integer; const Output: TListPascalString): Integer;
var
  vals: TNLP_DoubleArray;
begin
  Result := 0;
  if (Output = nil) or (FData.Count = 0) or (Top_N <= 0) then
      exit;
  // The weight table owns the descending selection, so the vector does not have
  // to duplicate a sort of its own.
  Result := FData.Top_(Top_N, Output, vals);
  SetLength(vals, 0);
end;

function TNLP_Vector.ToText_(const Top_N: Integer): TUPascalString;
var
  names: TListPascalString;
  vals: TNLP_DoubleArray;
  u: TUPascalString;
  i, n: Integer;
begin
  Result := '';
  names := TListPascalString.Create;
  try
    n := FData.Top_(Top_N, names, vals);
    for i := 0 to n - 1 do
      begin
        if i > 0 then
            Result.Append(#13#10);
        // Append in three steps: a TPascalString must not be concatenated with a
        // string literal, because the literal would be re-encoded with CP936.
        u := names[i];
        Result.Append(u);
        Result.Append(#9);
        Result.Append(Format('%.6f', [vals[i]]));
      end;
  finally
    DisposeObject(names);
    SetLength(vals, 0);
  end;
end;

constructor TNLP_TFIDF.Create;
begin
  inherited Create;
  FTokenizer := TNLP_Tokenizer.Create;
  FOwnsTokenizer := True;
  FDocFreq := TNLP_CountMap.Create(NLP_HASH_WORD);
  FIDF := TNLP_WeightMap.Create(NLP_HASH_WORD);
  FExternalIDF := TNLP_WeightMap.Create(NLP_HASH_WORD);
  FDocN := 0;
  FMinDF := 1;
  FMaxDFRate := 0.95;
  FFitted := False;
end;

constructor TNLP_TFIDF.Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean);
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

destructor TNLP_TFIDF.Destroy;
begin
  DisposeObject(FDocFreq);
  DisposeObject(FIDF);
  // The external idf table was created in the constructor but never released,
  // which leaked its whole hash table on every model that loaded idf_all.txt.
  DisposeObject(FExternalIDF);
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

function TNLP_TFIDF.CountTermsOfTokens_(const Tokens: TListPascalString; const Counts: TNLP_CountMap): Integer;
var
  i: Integer;
begin
  Counts.Clear;
  if Tokens <> nil then
    for i := 0 to Tokens.Count - 1 do
        Counts.Inc_(Tokens[i]);
  Result := Counts.Count;
end;

function TNLP_TFIDF.CountTerms_(const Text_: TUPascalString; const Counts: TNLP_CountMap): Integer;
var
  tokens: TListPascalString;
begin
  Counts.Clear;
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    Result := CountTermsOfTokens_(tokens, Counts);
  finally
    DisposeObject(tokens);
  end;
end;

function TNLP_TFIDF.AddTokens_(const Tokens: TListPascalString): Integer;
var
  counts: TNLP_CountMap;
  names: TListPascalString;
  i: Integer;
begin
  counts := TNLP_CountMap.Create(NLP_HASH_DOC);
  try
    Result := CountTermsOfTokens_(Tokens, counts);
    names := TListPascalString.Create;
    try
      counts.Keys_(names);
      // Document frequency counts once per document, which the distinct key set
      // of the document guarantees.
      for i := 0 to names.Count - 1 do
          FDocFreq.Inc_(names[i]);
    finally
      DisposeObject(names);
    end;
    inc(FDocN);
    FFitted := False;
  finally
    DisposeObject(counts);
  end;
end;

function TNLP_TFIDF.AddDocument_(const Text_: TUPascalString): Integer;
var
  tokens: TListPascalString;
begin
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    Result := AddTokens_(tokens);
  finally
    DisposeObject(tokens);
  end;
end;

procedure TNLP_TFIDF.Clear_;
begin
  // FDocFreq and FIDF own the caller's statistics; FExternalIDF belongs to the
  // shipped table and must survive, otherwise a rebuild would lose the fallback
  // weights for terms the caller's corpus never saw.
  FDocFreq.Clear;
  FIDF.Clear;
  FDocN := 0;
  FFitted := False;
end;

procedure TNLP_TFIDF.Fit_;
var
  names: TListPascalString;
  i: Integer;
  df, idf: Double;
begin
  FIDF.Clear;
  FFitted := False;
  if FDocN = 0 then
      exit;
  names := TListPascalString.Create;
  try
    FDocFreq.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        df := FDocFreq.Get_(names[i]);
        if df < FMinDF then
            continue;
        // Terms that appear in almost every document carry no discriminative
        // power; with a tiny collection the rate test would remove everything,
        // so it only applies once at least MinDF+1 documents exist.
        if (FDocN > FMinDF) and (FMaxDFRate > 0) and (df / FDocN > FMaxDFRate) then
            continue;
        // FDocN is an Integer, so the 1.0 literal forces a floating division;
        // df is already Double.  (An integer division here would return 0 and
        // collapse every idf to a constant.)
        idf := Ln((FDocN + 1.0) / (df + 1)) + 1;
        FIDF.Put_(names[i], idf);
      end;
  finally
    DisposeObject(names);
  end;
  FFitted := True;
end;

function TNLP_TFIDF.Fitted_: Boolean;
begin
  Result := FFitted;
end;

procedure TNLP_TFIDF.ExportIdf_(const Target: TNLP_WeightMap; var DocN_: Integer);
var
  names: TListPascalString;
  i: Integer;
begin
  DocN_ := FDocN;
  if Target = nil then
      exit;
  Target.Clear;
  names := TListPascalString.Create;
  try
    FIDF.Keys_(names);
    for i := 0 to names.Count - 1 do
        Target.Put_(names[i], FIDF.Get_(names[i]));
  finally
    DisposeObject(names);
  end;
end;

procedure TNLP_TFIDF.ImportIdf_(const Source: TNLP_WeightMap; const DocN_: Integer);
var
  names: TListPascalString;
  i: Integer;
begin
  { The document frequencies are not restorable from an idf table alone, so the
    restored model answers Transform_ but cannot refit.  Fitted_ is set on
    purpose: a loaded model has to weigh queries immediately. }
  FDocFreq.Clear;
  FIDF.Clear;
  FDocN := DocN_;
  if Source <> nil then
    begin
      names := TListPascalString.Create;
      try
        Source.Keys_(names);
        for i := 0 to names.Count - 1 do
            FIDF.Put_(names[i], Source.Get_(names[i]));
      finally
        DisposeObject(names);
      end;
    end;
  FFitted := True;
end;

function TNLP_TFIDF.TransformTokens_(const Tokens: TListPascalString; const Vec: TNLP_Vector): Boolean;
var
  counts: TNLP_CountMap;
  names: TListPascalString;
  i: Integer;
  tf, idf: Double;
begin
  Result := False;
  if Vec = nil then
      exit;
  Vec.Clear_;
  // An external IDF table is enough to weigh a text without a local corpus: that
  // is exactly the case a caller has when it only ships idf_all.txt.  Only when
  // there is neither a fitted model nor an external table is there nothing to
  // weight with.
  if (not FFitted) and (FExternalIDF.Count = 0) then
      exit;
  counts := TNLP_CountMap.Create(NLP_HASH_DOC);
  try
    CountTermsOfTokens_(Tokens, counts);
    names := TListPascalString.Create;
    try
      counts.Keys_(names);
      for i := 0 to names.Count - 1 do
        begin
          idf := ResolveIdf_(names[i]);
          if idf <= 0 then
              continue;
          tf := counts.Get_(names[i]);
          Vec.SetTerm_(names[i], tf * idf);
        end;
    finally
      DisposeObject(names);
    end;
    Vec.Normalize_;
  finally
    DisposeObject(counts);
  end;
  Result := Vec.TermCount_ > 0;
end;

function TNLP_TFIDF.Transform_(const Text_: TUPascalString; const Vec: TNLP_Vector): Boolean;
var
  tokens: TListPascalString;
begin
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    Result := TransformTokens_(tokens, Vec);
  finally
    DisposeObject(tokens);
  end;
end;

function TNLP_TFIDF.IDF_(const Term_: TPascalString): Double;
begin
  Result := FIDF.Get_(Term_);
  if (Result <= 0) and FExternalIDF.Has_(Term_) then
      Result := FExternalIDF.Get_(Term_);
end;

function TNLP_TFIDF.DocumentFreq_(const Term_: TPascalString): Integer;
begin
  Result := FDocFreq.Get_(Term_);
end;

function TNLP_TFIDF.DocumentCount_: Integer;
begin
  Result := FDocN;
end;

function TNLP_TFIDF.VocabularyCount_: Integer;
begin
  Result := FIDF.Count;
end;

function TNLP_TFIDF.ExternalIdfCount_: Integer;
begin
  Result := FExternalIDF.Count;
end;

// Local weight first, external table second: a fitted corpus is always more
// specific than a generic one, so it wins whenever the term is known to it.
function TNLP_TFIDF.ResolveIdf_(const Term_: TPascalString): Double;
begin
  Result := FIDF.Get_(Term_);
  if (Result <= 0) and FExternalIDF.Has_(Term_) then
      Result := FExternalIDF.Get_(Term_);
end;

procedure TNLP_TFIDF.LoadIdfFile_(const FileName: SystemString);
var
  Lines: TListPascalString;
  i: Integer;
  Line_, Term_, WText_: TPascalString;
  sep, k: Integer;
  w: Double;
  stat: TNLP_Load_Stat;
begin
  Lines := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, Lines, stat) then
        exit;
    for i := 0 to Lines.Count - 1 do
      begin
        Line_ := Lines[i];
        sep := 0;
        if Line_.Len = 0 then
            continue;
        // Split at the first space or tab; the remainder is the weight.
        k := 1;
        while k <= Line_.Len do
          begin
            if (Ord(Line_[k]) = 32) or (Ord(Line_[k]) = 9) then
              begin
                sep := k;
                Break;
              end;
            inc(k);
          end;
        if sep = 0 then
            continue;
        Term_ := Line_.GetString(1, sep);
        WText_ := Line_.GetString(sep + 1, Line_.Len + 1);
        if (Term_.Len = 0) or (WText_.Len = 0) then
            continue;
        w := StrToFloatDef(WText_.Text, 0);
        if w <= 0 then
            continue;
        FExternalIDF.Put_(Term_, w);
      end;
  finally
    DisposeObject(Lines);
  end;
end;

end.
