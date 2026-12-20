unit _501_TextLabCore;

{
  Demo 501 - NLP text lab, the non visual half.

  Ported from S:\NLP_Demo\_501_NLP_TextLab\_501_TextLabCore.pas.  The logic is
  unchanged; only the Delphi-only spellings were replaced (dotted RTL unit
  names, Exit(value)).  Keeping it a separate unit matters for the same reason
  it did in Delphi: the window must be able to prove its numbers without a
  human clicking, and --selftest drives these very functions, so there is no
  second code path that could drift.

  The unit holds no path literal.  Z.NLP.Env resolves nlp_data from the running
  executable (the demo lives in ..\binary next to ..\binary\nlp_data), so the
  same binary works wherever the demo folder is copied to.

  Data contract, all UTF-8 byte tables loaded by the library:
    lexicon\stopwords_all.txt        stop words
    lexicon\freq_all.txt             word frequencies   (max probability mode)
    lexicon\clean_thuocl_domain.txt  domain tags        (dictionary merge)
    lexicon\idf_all.txt              external IDF
    lexicon\learned_sentiment.txt    weighted sentiment lexicon

  Corpus lines are UTF-8, one document per line, no label inside the file.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tables, Z.NLP.Corpus, Z.NLP.Keyword, Z.NLP.Pipeline, Z.NLP.Sentiment, Z.NLP.Env;

type
  { Owns one pipeline and one loaded corpus.  Every public call is safe to
    repeat: InitPipeline and LoadCorpus are idempotent for the same arguments,
    which keeps a double click from reloading the 840k word table. }
  TTextLabCore = class
  private
    FPipeline: TNLP_Pipeline;
    FCorpus: TNLP_Corpus;
    FDocs: TListPascalString;
    FLoaded: Boolean;
    FSourceFile: string;
    procedure EnsureObjects;
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the five tables.  Returns True when the pipeline is ready for
      segmentation; Report receives the resource counters in one English line. }
    function InitPipeline(out Report: string): Boolean;

    { Reads FileName into FDocs.  An empty FileName means the shipped review
      corpus, so the demo has a working default without a hard coded path.
      MaxDocs <= 0 keeps every line. }
    function LoadCorpus(const FileName: string; const MaxDocs: Integer;
      out Report: string): Integer;

    { The three corpus sources the library supports, one entry point:
        lkFile    Arg is one text file.
        lkDir     Arg is a directory; *.txt, recursive, sub directories included.
        lkBuiltIn Arg is a sub path of the data root ('' = the root itself).
      Report carries the TNLP_Load_Stat line, so the window can show files,
      lines, skipped, failed and truncation instead of a bare count. }
    function LoadSource(const Kind: TNLP_Load_Kind; const Arg_: string;
      const MaxDocs: Integer; out Report: string): Integer;

    function DocCount: Integer;
    { One line of the corpus as a display string.  Index is 0 based and an out
      of range index returns an empty string instead of raising. }
    function DocText(const Index: Integer): string;
    { The same line as the wide string the NLP API takes, so callers never have
      to repeat the byte conversion. }
    function DocAsText(const Index: Integer): TUPascalString;

    { All three stages work on the document index, never on a path. }
    function SegmentDoc(const Index: Integer; out Tokens, Detail: string): Integer;
    function KeywordsDoc(const Index: Integer; const TopN: Integer;
      out Detail: string): Integer;
    function SentimentDoc(const Index: Integer; out Detail: string): TNLP_SentimentResult;
    { Cosine similarity of two corpus lines.  Empty indices or an empty corpus
      answer 0, which is distinguishable from a real 1.0000 self match. }
    function SimilarDocs(const A, B: Integer): Double;
    { One line describing what is loaded, used by the window title bar. }
    function LoadInfo: string;

    property SourceFile: string read FSourceFile;
    property Pipeline: TNLP_Pipeline read FPipeline;
  end;

{ UTF-8 byte string -> display string.  Kept here so the form never repeats the
  conversion and a future encoding fix has exactly one place to land. }
function Display_(const S: TPascalString): string;

implementation

function Display_(const S: TPascalString): string;
begin
  { U_From_P is the byte exact path: it decodes the UTF-8 bytes instead of
    letting the compiler convert through the system code page (CP936 here). }
  Result := U_From_P(S).Text;
end;

constructor TTextLabCore.Create;
begin
  inherited Create;
  EnsureObjects;
end;

procedure TTextLabCore.EnsureObjects;
begin
  if FPipeline = nil then
      FPipeline := TNLP_Pipeline.Create;
  if FCorpus = nil then
      FCorpus := TNLP_Corpus.Create;
  if FDocs = nil then
      FDocs := TListPascalString.Create;
end;

destructor TTextLabCore.Destroy;
begin
  { Z objects derive from TCore_Object_Intermediate; DisposeObject releases them
    the way the rest of the Z system does. }
  DisposeObject([FDocs, FCorpus, FPipeline]);
  inherited Destroy;
end;

function TTextLabCore.InitPipeline(out Report: string): Boolean;
begin
  EnsureObjects;
  if FLoaded and FPipeline.Ready_ then
    begin
      Report := LoadInfo;
      Result := True;
      Exit;
    end;
  FPipeline.Init_;
  FLoaded := FPipeline.Ready_;
  Report := LoadInfo;
  Result := FLoaded;
end;

function TTextLabCore.LoadInfo: string;
var
  Count: Integer;
begin
  { Resource count is "how many of the five tables arrived", computed here
    instead of trusting the caller to remember the Init_ return contract. }
  Count := 0;
  if FPipeline.Load.StopWords > 0 then
      Inc(Count);
  if FPipeline.Load.Frequencies > 0 then
      Inc(Count);
  if FPipeline.Load.DomainTags > 0 then
      Inc(Count);
  if FPipeline.Load.IdfTerms > 0 then
      Inc(Count);
  if FPipeline.Load.SentimentWords > 0 then
      Inc(Count);
  Result := Format('resources=%d stop=%d freq=%d domain=%d idf=%d sentiment=%d ready=%s data=%s (%s)',
    [Count, FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
     FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms, FPipeline.Load.SentimentWords,
     BoolToStr(FPipeline.Ready_, True),
     NLP_DataRoot_.Text, NLP_DataRootSource_.Text]);
end;

function TTextLabCore.LoadCorpus(const FileName: string; const MaxDocs: Integer;
  out Report: string): Integer;
var
  Target: string;
  Read: Integer;
begin
  EnsureObjects;
  if FileName = '' then
      Target := NLP_DataPath_('corpus\clean_sentiment_pos.txt')
  else
      Target := FileName;

  FDocs.Clear;
  FSourceFile := Target;
  { LoadLines_ appends by contract, so the Clear above is not optional: without
    it a second press would concatenate two runs into one fake corpus. }
  Read := FCorpus.LoadLines_(Target, FDocs);
  Result := FDocs.Count;

  if (MaxDocs > 0) and (FDocs.Count > MaxDocs) then
    begin
      { Keep the head and drop the tail: trimming in place is cheaper than a
        second copy and the demo only displays the first screen anyway. }
      while FDocs.Count > MaxDocs do
          FDocs.Delete(FDocs.Count - 1);
      Result := FDocs.Count;
    end;

  Report := Format('file=%s read=%d docs=%d data=%s',
    [ExtractFileName(Target), Read, Result, NLP_DataRoot_.Text]);
end;

function TTextLabCore.LoadSource(const Kind: TNLP_Load_Kind; const Arg_: string;
  const MaxDocs: Integer; out Report: string): Integer;
var
  Opt: TNLP_Load_Options;
  Stat: TNLP_Load_Stat;
  Target: string;
begin
  EnsureObjects;
  FDocs.Clear;
  Opt := NLP_Load_Options_Default_;
  { Line per document.  The shipped corpora are whole books of short reviews,
    and one review per row is what the desk wants; a single 800 KB book as one
    document would also make the analyzer crawl. }
  Opt.Mask := '*.txt';
  Opt.Recursive := True;
  Opt.File_Per_Doc := False;
  Opt.Keep_Comments := False;
  NLP_Load_Stat_Clear_(Stat);

  case Kind of
    lkFile:
      begin
        Target := Arg_;
        if Target = '' then
            Target := NLP_DataPath_('corpus\clean_sentiment_pos.txt');
        Result := NLP_Load_Docs_(Target, FDocs, Opt, Stat);
        FSourceFile := Target;
      end;
    lkDir:
      begin
        Result := NLP_Load_Dir_(Arg_, FDocs, Opt, Stat);
        FSourceFile := Arg_;
      end;
  else
    begin
      { Built-in: the loader resolves Arg_ under the data root, which is a
        directory next to the exe or the cache an embedded pack booted into. }
      Result := NLP_Load_From_Root_(Arg_, FDocs, Opt, Stat);
      FSourceFile := Stat.Root;
    end;
  end;

  if (MaxDocs > 0) and (FDocs.Count > MaxDocs) then
    begin
      while FDocs.Count > MaxDocs do
          FDocs.Delete(FDocs.Count - 1);
      Result := FDocs.Count;
    end
  else
      Result := FDocs.Count;

  Report := Format('%s | %s | %s', [NLP_Load_Stat_Text_(Stat),
    FSourceFile, NLP_DataRoot_.Text]);
end;

function TTextLabCore.DocCount: Integer;
begin
  if FDocs = nil then
      Result := 0
  else
      Result := FDocs.Count;
end;

function TTextLabCore.DocText(const Index: Integer): string;
begin
  if (FDocs = nil) or (Index < 0) or (Index >= FDocs.Count) then
    begin
      Result := '';
      Exit;
    end;
  Result := Display_(FDocs[Index]);
end;

function TTextLabCore.DocAsText(const Index: Integer): TUPascalString;
begin
  if (FDocs = nil) or (Index < 0) or (Index >= FDocs.Count) then
    begin
      Result := U_From_P('');
      Exit;
    end;
  Result := U_From_P(FDocs[Index]);
end;

function TTextLabCore.SimilarDocs(const A, B: Integer): Double;
begin
  if (FDocs = nil) or (A < 0) or (B < 0) or (A >= FDocs.Count) or (B >= FDocs.Count) then
    begin
      Result := 0;
      Exit;
    end;
  Result := FPipeline.Similar_(DocAsText(A), DocAsText(B));
end;

function TTextLabCore.SegmentDoc(const Index: Integer; out Tokens, Detail: string): Integer;
var
  Doc: TUPascalString;
  Parts: TListPascalString;
  I: Integer;
begin
  Result := 0;
  Tokens := '';
  Detail := '';
  if (FDocs = nil) or (Index < 0) or (Index >= FDocs.Count) then
      Exit;

  Doc := U_From_P(FDocs[Index]);
  Parts := TListPascalString.Create;
  try
    Result := FPipeline.Tokenize_(Doc, Parts);
    for I := 0 to Parts.Count - 1 do
      begin
        if I > 0 then
            Tokens := Tokens + ' ';
        Tokens := Tokens + Display_(Parts[I]);
      end;
    Detail := Format('tokens=%d chars=%d', [Result, Doc.Len]);
  finally
    DisposeObject(Parts);
  end;
end;

function TTextLabCore.KeywordsDoc(const Index: Integer; const TopN: Integer;
  out Detail: string): Integer;
var
  Doc: TUPascalString;
  Names: TListPascalString;
  Weights: TNLP_WeightMap;
  I: Integer;
  S: string;
begin
  Result := 0;
  Detail := '';
  if (FDocs = nil) or (Index < 0) or (Index >= FDocs.Count) then
      Exit;

  Doc := U_From_P(FDocs[Index]);
  Names := TListPascalString.Create;
  Weights := TNLP_WeightMap.Create(NLP_HASH_DOC);
  try
    { TextRank needs no fitted model; the TF-IDF branch would need a corpus
      (FitLines_) or the external IDF table, which is loaded anyway. }
    FPipeline.Keyword.Mode := nkmTextRank;
    Result := FPipeline.Keywords_(Doc, TopN, Names, Weights);
    S := '';
    for I := 0 to Names.Count - 1 do
        S := S + Format('  %s = %s' + sLineBreak,
          [Display_(Names[I]), FormatFloat('0.0000', Weights.Get_(Names[I]))]);
    Detail := S;
  finally
    DisposeObject([Weights, Names]);
  end;
end;

function TTextLabCore.SentimentDoc(const Index: Integer; out Detail: string): TNLP_SentimentResult;
var
  Doc: TUPascalString;
  Hits: TListPascalString;
  I: Integer;
  S: string;
begin
  Detail := '';
  if (FDocs = nil) or (Index < 0) or (Index >= FDocs.Count) then
    begin
      { Default() instead of FillChar: the record owns a managed string field,
        and a raw FillChar on it would drop the reference count. }
      Result := Default(TNLP_SentimentResult);
      Exit;
    end;

  Doc := U_From_P(FDocs[Index]);
  Hits := TListPascalString.Create;
  try
    Result := FPipeline.Sentiment_(Doc, Hits);
    S := '';
    for I := 0 to Hits.Count - 1 do
      begin
        if I >= 20 then
          begin
            { A 900 byte review can hit fifty sentiment words; the window shows
              the first twenty and says how many were left out. }
            S := S + Format('  ... %d more' + sLineBreak, [Hits.Count - I]);
            Break;
          end;
        S := S + '  ' + Display_(Hits[I]) + sLineBreak;
      end;
    Detail := S;
  finally
    DisposeObject(Hits);
  end;
end;

end.
