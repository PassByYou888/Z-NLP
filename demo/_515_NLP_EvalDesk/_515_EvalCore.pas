unit _515_EvalCore;

{
  Demo 515 - does the search index actually find what it should?

  Demo 503 showed a search desk; this unit takes the same index and grades it.
  The query set is built without a human: walk the frequency table from the top,
  keep words that occur in 3..30 of the indexed reviews, and use each of those as
  a query.  Ground truth is literal containment of that word in the stored text,
  so precision@5, recall@10 and MRR are measured against something reproducible
  instead of a hand-picked list of "good results".
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, DateUtils, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Corpus, Z.NLP.Search, NLPDemo.Kit;

const
  // Relative to the data root (nlp_data beside the executable).
  C_POS_FILE = 'corpus\clean_sentiment_pos.txt';
  C_NEG_FILE = 'corpus\clean_sentiment_neg.txt';
  C_LEX_FILE = 'lexicon\freq_all.txt';
  C_STOP_FILE = 'lexicon\stopwords_all.txt';

  C_DOC_LIMIT = 1250;      // per file, so 2,500 documents in the index
  C_QUERY_MAX = 30;        // queries in the graded set
  C_DOCS_MIN = 3;          // a query needs at least this many true documents
  C_DOCS_MAX = 30;         // and no more than this, or P@5 says nothing

type
  TQueryRow = record
    Word: string;
    Docs: Integer;          // documents that literally contain the word
    Hits: Integer;          // documents the ranker returned (top 10)
    P5: Double;             // precision at 5
    R10: Double;            // recall at 10
    MRR: Double;            // reciprocal rank of the first relevant hit
    FirstRank: Integer;     // 1..10, or 0 when nothing relevant came back
    Ms: Integer;
  end;

  TEvalCore = class
  private
    FPipeline: TNLP_Pipeline;
    FCorpus: TNLP_Corpus;
    FIndex: TNLP_SearchIndex;
    FDocs: TStringList;
    FQueries: array of TQueryRow;
    FReady: Boolean;
    FError: string;
    FBuildMs: Integer;
    FSearchMs: Integer;
    FAggP5: Double;
    FAggR10: Double;
    FAggMRR: Double;
    FCoverage: Double;
    FDocLimit: Integer;
    FOutputDir: string;
    FLastCsv: string;
    procedure EnsureObjects;
    function InitPipeline_: Boolean;
    function CountDocsWith_(const Word_: string): Integer;
    function BuildQueries_: Integer;
  public
    constructor Create;
    destructor Destroy; override;

    function Prepare_: Boolean;
    function Evaluate_: Boolean;

    function QueryCount_: Integer;
    function Query_(const Index: Integer): TQueryRow;
    function HitsText_(const Index: Integer): string;

    function DocCount_: Integer;
    function TermCount_: Integer;
    function BuildMs_: Integer;
    function SearchMs_: Integer;
    function AggP5_: Double;
    function AggR10_: Double;
    function AggMRR_: Double;
    function Coverage_: Double;
    function DictionaryPresent_: Boolean;

    function ExportCsv_: Boolean;
    function LastCsv_: string;
    function OutputDir_: string;
    function ErrorText_: string;
    function Prepared_: Boolean;
  end;

implementation

{ UTF-16 -> UTF-8 bytes, independent of the ambient code page. }
function U8_(const W: WideString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(USystemString(W));
  tmp := '';
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

constructor TEvalCore.Create;
begin
  inherited Create;
  FDocs := TStringList.Create;
  FDocs.CaseSensitive := False;
  FOutputDir := ExtractFilePath(ParamStr(0));
  ForceDirectories(FOutputDir);
  FDocLimit := C_DOC_LIMIT;
end;

destructor TEvalCore.Destroy;
begin
  FDocs.Free;
  if FIndex <> nil then
      DisposeObject(FIndex);
  DisposeObject([FCorpus, FPipeline]);
  inherited Destroy;
end;

procedure TEvalCore.EnsureObjects;
begin
  if FPipeline = nil then
      FPipeline := TNLP_Pipeline.Create;
  if FCorpus = nil then
      FCorpus := TNLP_Corpus.Create;
end;

{ The data root is nlp_data beside the exe when it exists, otherwise whatever
  the library defaults to.  Every read below goes through DataFile_, so a copy
  of exe + nlp_data works in any folder. }
function TEvalCore.InitPipeline_: Boolean;
var
  Local: string;
begin
  EnsureObjects;
  Local := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'nlp_data';
  if DirectoryExists(Local + '\lexicon') then
      NLP_SetDataRoot_(Local);
  if not (FReady and FPipeline.Ready_) then
    begin
      FPipeline.Init_;
      FReady := FPipeline.Ready_;
    end;
  Result := FReady;
end;

function TEvalCore.CountDocsWith_(const Word_: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FDocs.Count - 1 do
      if Pos(Word_, FDocs[I]) > 0 then
          Inc(Result);
end;

{ Query generation is deterministic: frequency table order, first 30 words that
  survive every filter.  A different run on the same data buys the same set. }
function TEvalCore.BuildQueries_: Integer;
var
  L, Stops: TStringList;
  I, N, Docs, Tab: Integer;
  Line_, W: string;
  WU: USystemString;
  Row: TQueryRow;
  Tok: TListPascalString;
begin
  Result := 0;
  Tok := TListPascalString.Create;
  Stops := TStringList.Create;
  // Byte comparison: CaseSensitive=True routes IndexOf through CompareStr, not
  // the locale comparison that raises EOSError 6 on this platform.
  Stops.CaseSensitive := True;
  L := TStringList.Create;
  try
    L.LoadFromFile(NLP_DataPath_(C_LEX_FILE), TEncoding.UTF8);
    { Function words sit in nearly every review, so grading them against literal
      containment would measure nothing.  The shipped stop list keeps the query
      set on content words. }
    if FileExists(NLP_DataPath_(C_STOP_FILE)) then
        Stops.LoadFromFile(NLP_DataPath_(C_STOP_FILE), TEncoding.UTF8);
    N := 0;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := L[I];
        Tab := Pos(#9, Line_);
        if Tab <= 1 then
            Continue;
        W := Copy(Line_, 1, Tab - 1);
        { Length() on a UTF-8 string counts bytes: one Chinese character is
          three of them, so the 2..3 test has to run on the wide form or every
          Chinese word is rejected and the query set comes out empty. }
        WU := U_From_P(TPascalString(W));
        if (Length(WU) < 2) or (Length(WU) > 3) then
            Continue;
        if WU = StringOfChar(WU[1], Length(WU)) then
            Continue;
        if Stops.IndexOf(W) >= 0 then
            Continue;
        Tok.Clear;
        if FPipeline.Tokenizer.Tokenize_(WU, Tok) <> 1 then
            Continue;
        if Tok[0].Text <> W then
            Continue;
        Docs := CountDocsWith_(W);
        if (Docs < C_DOCS_MIN) or (Docs > C_DOCS_MAX) then
            Continue;
        { A word can occur inside longer tokens and still be invisible to the
          ranker.  Asking the index for one hit tells the two apart: a query the
          index cannot answer would grade as a hard zero and drag the averages
          down for no reason. }
        if Length(FIndex.Search_(W, 1)) = 0 then
            Continue;
        Row.Word := W;
        Row.Docs := Docs;
        Row.Hits := 0;
        Row.P5 := 0;
        Row.R10 := 0;
        Row.MRR := 0;
        Row.FirstRank := 0;
        Row.Ms := 0;
        SetLength(FQueries, N + 1);
        FQueries[N] := Row;
        Inc(N);
        if N >= C_QUERY_MAX then
            Break;
      end;
  finally
    DisposeObject(Tok);
    L.Free;
    Stops.Free;
  end;
  Result := N;
end;

{ The tokenizer reads the compiled dictionaries from GBK\ beside the exe.  When
  they are absent it does not fail - it segments differently and the index simply
  ends up smaller (measured: 21,606 terms with the dictionaries, 19,460 without),
  which silently changes every number on this desk.  So presence is checked and
  reported instead of assumed. }
function TEvalCore.DictionaryPresent_: Boolean;
var
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'GBK';
  Result := FileExists(Dir + '\CharDict.BuildIn');
  if not Result then
    begin
      Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
        'nlp_data\GBK';
      Result := FileExists(Dir + '\CharDict.BuildIn');
    end;
end;

function TEvalCore.Prepare_: Boolean;
var
  PosDocs, NegDocs: TListPascalString;
  I, Take: Integer;
  T0: TDateTime;
begin
  Result := False;
  FError := '';
  if not InitPipeline_ then
    begin
      FError := 'lexicon not ready, cannot tokenize';
      Exit;
    end;
  if not DictionaryPresent_ then
      EvidenceNote('WARN GBK\CharDict.BuildIn not found beside the exe: ' +
        'the tokenizer falls back and the term count will be lower');

  if FIndex = nil then
      FIndex := TNLP_SearchIndex.Create(FPipeline.Tokenizer, False);
  FIndex.Clear_;
  FDocs.Clear;
  SetLength(FQueries, 0);

  PosDocs := TListPascalString.Create;
  NegDocs := TListPascalString.Create;
  try
    FCorpus.LoadLines_(NLP_DataPath_(C_POS_FILE), PosDocs);
    FCorpus.LoadLines_(NLP_DataPath_(C_NEG_FILE), NegDocs);
    Take := FDocLimit;
    if PosDocs.Count < Take then
        Take := PosDocs.Count;
    for I := 0 to Take - 1 do
      begin
        FDocs.Add(U8_(U_From_P(PosDocs[I]).Text));
        FIndex.Add_(U_From_P(PosDocs[I]));
      end;
    Take := FDocLimit;
    if NegDocs.Count < Take then
        Take := NegDocs.Count;
    for I := 0 to Take - 1 do
      begin
        FDocs.Add(U8_(U_From_P(NegDocs[I]).Text));
        FIndex.Add_(U_From_P(NegDocs[I]));
      end;
  finally
    DisposeObject([NegDocs, PosDocs]);
  end;

  T0 := Now;
  FIndex.Fit_;
  FBuildMs := MilliSecondsBetween(Now, T0);
  EvidenceNote(Format('index fitted docs=%d terms=%d ms=%d',
    [FIndex.DocCount_, FIndex.TermCount_, FBuildMs]));
  if FIndex.DocCount_ = 0 then
    begin
      FError := 'index is empty';
      Exit;
    end;
  Result := True;
end;

{ One pass over the query set.  Relevance is literal containment: the same
  predicate the query generator used, applied to whatever the ranker returned. }
function TEvalCore.Evaluate_: Boolean;
var
  I, K, Rel, FirstRel, Returned: Integer;
  Hits: TNLP_SearchHits;
  T0: TDateTime;
  SumP5, SumR10, SumMRR, SumMs, Score: Double;
  Covered: Integer;
begin
  Result := False;
  FError := '';
  if (FIndex = nil) or (FIndex.DocCount_ = 0) then
    begin
      FError := 'index not built yet';
      Exit;
    end;

  if Length(FQueries) = 0 then
      BuildQueries_;
  EvidenceNote(Format('queries=%d', [Length(FQueries)]));
  if Length(FQueries) = 0 then
    begin
      FError := 'no query term appears in 3..30 documents';
      Exit;
    end;

  SumP5 := 0;
  SumR10 := 0;
  SumMRR := 0;
  SumMs := 0;
  Covered := 0;

  for I := 0 to High(FQueries) do
    begin
      Rel := FQueries[I].Docs;
      T0 := Now;
      Hits := FIndex.Search_(FQueries[I].Word, 10);
      FQueries[I].Ms := MilliSecondsBetween(Now, T0);
      Returned := Length(Hits);
      FQueries[I].Hits := Returned;

      FirstRel := 0;
      for K := 0 to Returned - 1 do
        if Pos(FQueries[I].Word, FDocs[Hits[K].DocID]) > 0 then
          begin
            if FirstRel = 0 then
                FirstRel := K + 1;
          end;
      FQueries[I].FirstRank := FirstRel;
      if FirstRel > 0 then
        begin
          FQueries[I].MRR := 1.0 / FirstRel;
          Inc(Covered);
        end
      else
          FQueries[I].MRR := 0;

      { P@5 divides by 5 even when fewer documents came back: a ranker that
        returns two documents has not earned five correct ones. }
      if Returned > 0 then
        begin
          Score := 0;
          for K := 0 to Min(4, Returned - 1) do
            if Pos(FQueries[I].Word, FDocs[Hits[K].DocID]) > 0 then
                Score := Score + 1;
          FQueries[I].P5 := Score / 5.0;
        end
      else
          FQueries[I].P5 := 0;

      if Rel > 0 then
        begin
          Score := 0;
          for K := 0 to Min(9, Returned - 1) do
            if Pos(FQueries[I].Word, FDocs[Hits[K].DocID]) > 0 then
                Score := Score + 1;
          FQueries[I].R10 := Score / Rel;
          if FQueries[I].R10 > 1 then
              FQueries[I].R10 := 1;
        end
      else
          FQueries[I].R10 := 0;

      SumP5 := SumP5 + FQueries[I].P5;
      SumR10 := SumR10 + FQueries[I].R10;
      SumMRR := SumMRR + FQueries[I].MRR;
      SumMs := SumMs + FQueries[I].Ms;
    end;

  FAggP5 := SumP5 * 100 / Length(FQueries);
  FAggR10 := SumR10 * 100 / Length(FQueries);
  FAggMRR := SumMRR / Length(FQueries);
  FCoverage := Covered * 100 / Length(FQueries);
  FSearchMs := Round(SumMs);
  Result := True;
end;

function TEvalCore.QueryCount_: Integer;
begin
  Result := Length(FQueries);
end;

function TEvalCore.Query_(const Index: Integer): TQueryRow;
begin
  Result := FQueries[Index];
end;

{ The right pane's raw material: one line per hit, "|verdict|score|text".  The
  form splits it, so the core owns the encoding and the form owns the pixels. }
function TEvalCore.HitsText_(const Index: Integer): string;
var
  Hits: TNLP_SearchHits;
  I: Integer;
  Line_, Mark: string;
begin
  Result := '';
  // An out-of-range index means "no query selected", not a crash: the form asks
  // for row 0 before any run.
  if (Index < 0) or (Index > High(FQueries)) then
      Exit('（尚未评测）');
  Hits := FIndex.Search_(FQueries[Index].Word, 5);
  for I := 0 to High(Hits) do
    begin
      if (Hits[I].DocID < 0) or (Hits[I].DocID >= FDocs.Count) then
          Continue;
      Line_ := FDocs[Hits[I].DocID];
      if Pos(FQueries[Index].Word, Line_) > 0 then
          Mark := '命中'
      else
          Mark := '无关';
      if Length(Line_) > 64 then
          Line_ := Copy(Line_, 1, 64) + '…';
      Result := Result + Format('|%s|%.2f|%s', [Mark, Hits[I].Score, Line_]) +
        sLineBreak;
    end;
  if Result = '' then
      Result := '（没有检索到任何文档）';
end;

function TEvalCore.DocCount_: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.DocCount_;
end;

function TEvalCore.TermCount_: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.TermCount_;
end;

function TEvalCore.BuildMs_: Integer;
begin
  Result := FBuildMs;
end;

function TEvalCore.SearchMs_: Integer;
begin
  Result := FSearchMs;
end;

function TEvalCore.AggP5_: Double;
begin
  Result := FAggP5;
end;

function TEvalCore.AggR10_: Double;
begin
  Result := FAggR10;
end;

function TEvalCore.AggMRR_: Double;
begin
  Result := FAggMRR;
end;

function TEvalCore.Coverage_: Double;
begin
  Result := FCoverage;
end;

function TEvalCore.ExportCsv_: Boolean;
var
  L: TStringList;
  I: Integer;
  R: TQueryRow;
begin
  Result := False;
  FLastCsv := IncludeTrailingPathDelimiter(FOutputDir) +
    ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_eval.csv';
  L := TStringList.Create;
  try
    L.Add('查询词,真实文档数,返回文档数,P@5%,R@10%,首个命中位次,MRR,耗时ms');
    for I := 0 to High(FQueries) do
      begin
        R := FQueries[I];
        L.Add(Format('"%s",%d,%d,%.1f,%.1f,%d,%.4f,%d',
          [R.Word, R.Docs, R.Hits, R.P5 * 100, R.R10 * 100, R.FirstRank, R.MRR,
           R.Ms]));
      end;
    L.Add(Format('"%s",%d,%d,%.1f,%.1f,0,%.4f,%d',
      ['平均', 0, 0, FAggP5, FAggR10, FAggMRR, FSearchMs]));
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

function TEvalCore.LastCsv_: string;
begin
  Result := FLastCsv;
end;

function TEvalCore.OutputDir_: string;
begin
  Result := FOutputDir;
end;

function TEvalCore.ErrorText_: string;
begin
  Result := FError;
end;

function TEvalCore.Prepared_: Boolean;
begin
  Result := (FIndex <> nil) and (FIndex.DocCount_ > 0);
end;

end.
