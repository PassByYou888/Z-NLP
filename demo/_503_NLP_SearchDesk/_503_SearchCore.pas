unit _503_SearchCore;

{
  Demo 503 - search desk, the non visual half.

  Ported from S:\NLP_Demo\_503_NLP_SearchDesk\_503_SearchCore.pas.

  What this demo proves, in one window:
    build   the corpus is turned into an index file (documents + idf);
    load    the index file alone is enough to answer queries again;
    query   a passage is cut into weighted features, and those features are
            what the ranking is computed from;
    rank    the stored documents come back ordered by cosine, best first.

  The document store is the shipped review corpus (clean_sentiment_pos.txt /
  clean_sentiment_neg.txt, one review per line), so the results are real
  Chinese text a human can judge.

  Port notes:
    * TStopwatch is a Delphi RTL type and does not exist here; elapsed time is
      DateUtils.MilliSecondsBetween over two Now values, same millisecond
      granularity for a 1-3 s build and no extra dependency.
    * The Delphi unit wrote its own trace file; this one calls EvidenceNote, so
      there is a single log beside the exe instead of one log per demo stage.

  The data root is pinned to <exe folder>\nlp_data when it looks like one.
  Without that pin, a launch from another directory could resolve the library
  root instead and the index would be written into the share, not beside the
  executable.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tables, Z.NLP.Corpus, Z.NLP.Pipeline, Z.NLP.Vector, Z.NLP.Search, Z.NLP.Env;

const
  { Where the built index lives, relative to the data root. }
  SEARCH_INDEX_REL = 'index\reviews.idx';
  { Documents taken from each review file.  Large enough for a meaningful
    ranking, small enough that a build stays inside a self-test budget. }
  SEARCH_DOCS_PER_FILE = 700;
  { A natural query for the shipped reviews: short, with the topic words a
    human would type. }
  SEARCH_SAMPLE_QUERY = '杜拉拉升职记 职场 升职 这本书值得读吗';

type
  TSearchHitInfo = record
    DocID: Integer;
    Score: Double;
    Text: string;
  end;
  TSearchHitInfos = array of TSearchHitInfo;

  { Owns one pipeline, one serialisable index and the corpus loader.  Every
    public call is safe to repeat, so a double click cannot build twice. }
  TSearchCore = class
  private
    FPipeline: TNLP_Pipeline;
    FIndex: TNLP_SearchIndex;
    FCorpus: TNLP_Corpus;
    FReady: Boolean;
    FBuildMs: Integer;
    FSearchMs: Integer;
    FBuildDocs: Integer;
    procedure EnsureObjects;
    function Index_: TNLP_SearchIndex;
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the lexicon tables.  True when segmentation works. }
    function InitPipeline(out Report: string): Boolean;

    function IndexPath: string;
    function IndexExists: Boolean;
    function IndexSize: Integer;

    { Reads the corpus, fits the idf, saves the index file.  Returns doc count. }
    function BuildIndex(out Report: string): Integer;
    { Reopens the index file into this core, dropping whatever was in memory. }
    function LoadIndex(out Report: string): Integer;

    { Query features: the strongest weighted terms of the passage. }
    function Features(const Query: string; const TopN: Integer; out Detail_: string): Integer;

    { Ranked documents.  Detail_ carries hit count, query term count, elapsed ms. }
    function Search(const Query: string; const TopN: Integer;
      out Detail_: string): TSearchHitInfos;

    { Loads the file into a throwaway index and compares its answer with the
      live one: proof that the saved file is the database, not a side effect. }
    function VerifyReload(const Query: string; out Detail_: string): Boolean;

    function DocCount: Integer;
    function TermCount: Integer;
    function VectorErrors: Integer;
    function DocText(const DocID: Integer): string;
    function FindDocWith(const Needle: string): Integer;
    function DataInfo: string;
    function SampleQuery: string;
    function BuildMs: Integer;
    function SearchMs: Integer;

    property Ready: Boolean read FReady;
    property Pipeline: TNLP_Pipeline read FPipeline;
    property Index: TNLP_SearchIndex read FIndex;
  end;

{ UTF-8 byte string -> display string, byte exact. }
function Display_(const S: TPascalString): string;

implementation

{ File size in bytes, 0 when the file is absent.  A plain stream keeps this unit
  free of any platform specific helper. }
function FileBytes_(const FileName: string): Integer;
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

function Display_(const S: TPascalString): string;
begin
  Result := U_From_P(S).Text;
end;

constructor TSearchCore.Create;
begin
  inherited Create;
  FBuildMs := 0;
  FSearchMs := 0;
  FBuildDocs := 0;
  EnsureObjects;
end;

procedure TSearchCore.EnsureObjects;
begin
  if FPipeline = nil then
      FPipeline := TNLP_Pipeline.Create;
  if FCorpus = nil then
      FCorpus := TNLP_Corpus.Create;
end;

function TSearchCore.Index_: TNLP_SearchIndex;
begin
  { Built lazily with the pipeline tokenizer, so a document and a query are cut
    into terms by exactly the same dictionary. }
  if FIndex = nil then
      FIndex := TNLP_SearchIndex.Create(FPipeline.Tokenizer, False);
  Result := FIndex;
end;

destructor TSearchCore.Destroy;
begin
  if FIndex <> nil then
      DisposeObject(FIndex);
  DisposeObject([FCorpus, FPipeline]);
  inherited Destroy;
end;

function TSearchCore.InitPipeline(out Report: string): Boolean;
var
  local: string;
begin
  EnsureObjects;
  { Z.NLP.Env resolves the data root from the working directory first and only
    then from the executable.  A launch from the library root would therefore
    read the library data and write the index into the share.  Pinning the copy
    that sits next to the exe keeps every read and write inside the demo. }
  local := ExtractFilePath(ParamStr(0)) + 'nlp_data';
  if DirectoryExists(local + '\lexicon') then
      NLP_SetDataRoot_(local);
  if not (FReady and FPipeline.Ready_) then
    begin
      try
        FPipeline.Init_;
        EvidenceNote(Format('init.done stop=%d freq=%d domain=%d idf=%d sent=%d',
          [FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
           FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms,
           FPipeline.Load.SentimentWords]));
      except
        on E: Exception do
          begin
            EvidenceNote(Format('init.EX %s: %s partial stop=%d freq=%d',
              [E.ClassName, E.Message, FPipeline.Load.StopWords,
               FPipeline.Load.Frequencies]));
            raise;
          end;
      end;
      FReady := FPipeline.Ready_;
    end;
  Report := DataInfo;
  Result := FReady;
end;

function TSearchCore.DataInfo: string;
var
  Count: Integer;
begin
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
  Result := Format('resources=%d stop=%d freq=%d domain=%d idf=%d ready=%s data=%s',
    [Count, FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
     FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms,
     BoolToStr(FPipeline.Ready_, True), NLP_DataRoot_.Text]);
end;

function TSearchCore.IndexPath: string;
begin
  Result := NLP_DataPath_(SEARCH_INDEX_REL);
end;

function TSearchCore.IndexExists: Boolean;
begin
  Result := FileExists(IndexPath);
end;

function TSearchCore.IndexSize: Integer;
begin
  Result := FileBytes_(IndexPath);
end;

function TSearchCore.BuildIndex(out Report: string): Integer;
var
  posDocs, negDocs: TListPascalString;
  i, take: Integer;
  t0: TDateTime;
  path: string;
  added: Integer;
begin
  EnsureObjects;
  if not FReady then
      InitPipeline(Report);
  if not FReady then
    begin
      Report := 'pipeline not ready, cannot build an index';
      Result := 0;
      Exit;
    end;

  FIndex := Index_;
  FIndex.Clear_;
  FBuildDocs := 0;
  t0 := Now;
  EvidenceNote('index.build.start');
  posDocs := TListPascalString.Create;
  negDocs := TListPascalString.Create;
  try
    FCorpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_pos.txt'), posDocs);
    FCorpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_neg.txt'), negDocs);
    added := 0;
    take := SEARCH_DOCS_PER_FILE;
    if posDocs.Count < take then
        take := posDocs.Count;
    for i := 0 to take - 1 do
      begin
        FIndex.Add_(U_From_P(posDocs[i]));
        Inc(added);
      end;
    take := SEARCH_DOCS_PER_FILE;
    if negDocs.Count < take then
        take := negDocs.Count;
    for i := 0 to take - 1 do
      begin
        FIndex.Add_(U_From_P(negDocs[i]));
        Inc(added);
      end;
    FBuildDocs := FIndex.Fit_;
    path := IndexPath;
    ForceDirectories(ExtractFileDir(path));
    if not FIndex.Save_(path) then
      begin
        FBuildMs := MilliSecondsBetween(Now, t0);
        Report := Format('fit=%d source_lines=%d but the index file could not be written: %s',
          [FBuildDocs, added, path]);
        Result := FBuildDocs;
        Exit;
      end;
  finally
    DisposeObject([negDocs, posDocs]);
  end;
  FBuildMs := MilliSecondsBetween(Now, t0);
  Report := Format('docs=%d terms=%d source_lines=%d file=%s bytes=%d build_ms=%d',
    [FIndex.DocCount_, FIndex.TermCount_, added, ExtractFileName(path),
     IndexSize, FBuildMs]);
  Result := FIndex.DocCount_;
  EvidenceNote(Format('index.build.done docs=%d terms=%d bytes=%d ms=%d',
    [FIndex.DocCount_, FIndex.TermCount_, IndexSize, FBuildMs]));
end;

function TSearchCore.LoadIndex(out Report: string): Integer;
var
  t0: TDateTime;
  ms: Integer;
begin
  EnsureObjects;
  if not FileExists(IndexPath) then
    begin
      Report := 'index file not found: ' + IndexPath;
      Result := 0;
      Exit;
    end;
  FIndex := Index_;
  t0 := Now;
  EvidenceNote('index.load.start');
  if not FIndex.Load_(IndexPath) then
    begin
      Report := 'index file rejected: ' + IndexPath;
      Result := 0;
      Exit;
    end;
  ms := MilliSecondsBetween(Now, t0);
  EvidenceNote(Format('index.load.done docs=%d terms=%d errors=%d bytes=%d ms=%d',
    [FIndex.DocCount_, FIndex.TermCount_, FIndex.VectorErrors_, IndexSize, ms]));
  Report := Format('docs=%d terms=%d vector_errors=%d file=%s bytes=%d load_ms=%d',
    [FIndex.DocCount_, FIndex.TermCount_, FIndex.VectorErrors_,
     ExtractFileName(IndexPath), IndexSize, ms]);
  Result := FIndex.DocCount_;
end;

function TSearchCore.Features(const Query: string; const TopN: Integer;
  out Detail_: string): Integer;
var
  names: TListPascalString;
  weights: TNLP_WeightMap;
  i: Integer;
  s: string;
begin
  Detail_ := '';
  if (FIndex = nil) or (not FIndex.Fitted_) then
    begin
      Detail_ := 'index not fitted, build or load it first';
      Result := 0;
      Exit;
    end;
  names := TListPascalString.Create;
  weights := TNLP_WeightMap.Create(NLP_HASH_DOC);
  try
    Result := FIndex.Features_(Query, TopN, names, weights);
    s := '';
    for i := 0 to names.Count - 1 do
      begin
        if i > 0 then
            s := s + '  ';
        s := s + Format('%s=%.4f', [Display_(names[i]), weights.Get_(names[i])]);
      end;
    if s = '' then
        s := '(none)';
    Detail_ := s;
  finally
    DisposeObject([weights, names]);
  end;
end;

function TSearchCore.Search(const Query: string; const TopN: Integer;
  out Detail_: string): TSearchHitInfos;
var
  hits: TNLP_SearchHits;
  i: Integer;
  t0: TDateTime;
begin
  SetLength(Result, 0);
  Detail_ := '';
  if (FIndex = nil) or (not FIndex.Fitted_) then
    begin
      Detail_ := 'index not fitted, build or load it first';
      Exit;
    end;
  if Trim(Query) = '' then
    begin
      Detail_ := 'empty query';
      Exit;
    end;
  t0 := Now;
  hits := FIndex.Search_(Query, TopN);
  FSearchMs := MilliSecondsBetween(Now, t0);
  SetLength(Result, Length(hits));
  for i := 0 to Length(hits) - 1 do
    begin
      Result[i].DocID := hits[i].DocID;
      Result[i].Score := hits[i].Score;
      Result[i].Text := Display_(P_From_U(FIndex.DocText_(hits[i].DocID)));
    end;
  Detail_ := Format('hits=%d top_n=%d query_terms=%d elapsed_ms=%d',
    [Length(Result), TopN, FIndex.QueryTermCount_, FSearchMs]);
end;

function TSearchCore.VerifyReload(const Query: string; out Detail_: string): Boolean;
var
  temp: TNLP_SearchIndex;
  here: TNLP_SearchHits;
  there: TNLP_SearchHits;
begin
  Result := False;
  Detail_ := '';
  temp := TNLP_SearchIndex.Create(FPipeline.Tokenizer, False);
  try
    if not temp.Load_(IndexPath) then
      begin
        Detail_ := 'reload failed';
        Exit;
      end;
    here := FIndex.Search_(Query, 1);
    there := temp.Search_(Query, 1);
    if (Length(here) = 0) or (Length(there) = 0) then
      begin
        Detail_ := Format('reload docs=%d but no hit on either side', [temp.DocCount_]);
        Exit;
      end;
    Detail_ := Format('reload docs=%d terms=%d top_doc=%d/%d score=%.6f/%.6f',
      [temp.DocCount_, temp.TermCount_, here[0].DocID, there[0].DocID,
       here[0].Score, there[0].Score]);
    { The file stores idf with six decimals, so a reloaded vector equals the live
      one to about 1e-6 and the score needs that tolerance.  What must match
      exactly is the document that comes back: same store, same ranking. }
    Result := (temp.DocCount_ = FIndex.DocCount_) and
      (here[0].DocID = there[0].DocID) and (Abs(here[0].Score - there[0].Score) < 1e-4);
  finally
    DisposeObject(temp);
  end;
end;

function TSearchCore.DocCount: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.DocCount_;
end;

function TSearchCore.TermCount: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.TermCount_;
end;

function TSearchCore.VectorErrors: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.VectorErrors_;
end;

function TSearchCore.DocText(const DocID: Integer): string;
begin
  if FIndex = nil then
      Result := ''
  else
      Result := Display_(P_From_U(FIndex.DocText_(DocID)));
end;

function TSearchCore.FindDocWith(const Needle: string): Integer;
var
  i: Integer;
  s: string;
begin
  Result := -1;
  if FIndex = nil then
      Exit;
  for i := 0 to FIndex.DocCount_ - 1 do
    begin
      s := DocText(i);
      if Pos(Needle, s) > 0 then
        begin
          Result := i;
          Exit;
        end;
    end;
end;

function TSearchCore.SampleQuery: string;
begin
  Result := SEARCH_SAMPLE_QUERY;
end;

function TSearchCore.BuildMs: Integer;
begin
  Result := FBuildMs;
end;

function TSearchCore.SearchMs: Integer;
begin
  Result := FSearchMs;
end;

end.
