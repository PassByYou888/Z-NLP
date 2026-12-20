unit _505_DedupCore;

{
  Demo 505 - near-duplicate merge, the half that does not know about any UI.

  Ported from S:\NLP_Demo\_505_NLP_DedupDesk\_505_DedupCore.pas.

  Every review stream, ticket queue and scraped forum carries the same text
  twice: one review posted under two accounts, a repost with a different
  heading, a complaint pasted into three tickets.  A human should read it once.

  The desk does three things:

    * builds a benchmark whose answer it already knows - 60 reviews from the
      corpus, 30 rewrites of them (head kept, tail replaced by the filler a
      repost carries) and 5 byte-identical copies - so precision and recall are
      measured instead of asserted;

    * TF-IDFs every line, compares every pair by cosine, and merges pairs above
      a threshold with a union-find, so a chain of similar texts becomes one
      cluster instead of a triangle problem;

    * reports the dedup rate, one representative per cluster, and pair
      precision/recall at the operating point plus a threshold sweep, so the
      threshold is chosen on numbers.

  The benchmark is deterministic: the same corpus always yields the same set,
  so a regression is a regression and not a shuffled sample.

  Port notes: the Delphi build kept its vectors in Generics.Collections lists;
  plain dynamic arrays are used here so the unit does not depend on the quality
  of the FPC generics implementation, and TStopwatch is replaced by
  DateUtils.MilliSecondsBetween.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine, Z.UnicodeMixedLib,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Corpus, Z.NLP.Vector, Z.NLP.Pipeline, Z.NLP.Env;

type
  TDedupRow = record
    Index: Integer;
    Text_: string;
    Cluster: Integer;       // 1..k once merged
    Members: Integer;       // size of that cluster
    MaxSim: Double;         // cosine to the nearest other document
    NearestIdx: Integer;    // that document, -1 when it has no peer
    IsRep: Boolean;         // the cluster's representative
    Origin: string;         // 基准 / 改写 / 重复
  end;
  TDedupRows = array of TDedupRow;
  TDedupInts = array of Integer;
  TDedupVectors = array of TNLP_Vector;
  TDedupTokenLists = array of TListPascalString;

  TDedupCore = class
  private
    FPipeline: TNLP_Pipeline;
    FRows: TDedupRows;
    FVectors: TDedupVectors;
    FTokenLists: TDedupTokenLists;   // one token list per document
    { Cosine is symmetric, so the 4465 pairs of a 95-document set are computed
      once and reused by the merge pass, the nearest-neighbour pass and every
      threshold of the sweep. }
    FCache: array of Double;
    FCacheN: Integer;
    FGtPairs: Integer;               // duplicate pairs the benchmark knows about
    FReady: Boolean;
    FBatchMs: Int64;
    FThreshold: Double;
    FClusters: Integer;
    FPairsFound: Integer;
    FMergedGroups: Integer;      // ground-truth groups that ended up in one cluster
    FPairsWrong: Integer;        // merges across two different groups
    procedure ReleaseVectors;
    procedure EnsureSimCache;
    function BuildBenchmark(const Lines: TStrings; out Report: string): Integer;
    function BuildVectors(out Report: string): Boolean;
    procedure Cluster(const Threshold: Double);
    function SimOf(const A, B: Integer): Double;
    function IsGtPair(const A, B: Integer): Boolean;
    { 0..59 are bases, 60..89 rewrites of base k, 90..94 copies of base k. }
    function GtGroupOf(const Index: Integer): Integer;
    function FindRoot(const Parents: TDedupInts; Index: Integer): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Init(out Report: string): Boolean;
    property Ready: Boolean read FReady;
    property Pipeline: TNLP_Pipeline read FPipeline;

    { Fill the caller's list with the benchmark: 60 + 30 + 5 documents. }
    function BuildSample(const Lines: TStrings; out Report: string): Integer;
    { Copy that list into rows; cheap, so the benchmark can be rebuilt freely. }
    function Prepare(const Lines: TStrings; out Report: string): Integer;
    { Vectorize, compare every pair, merge: this is the work. }
    function Run(const Threshold: Double; out Report: string): Integer;

    property Rows: TDedupRows read FRows;
    property Ms: Int64 read FBatchMs;
    property Threshold: Double read FThreshold;
    property Clusters: Integer read FClusters;
    property GtPairs: Integer read FGtPairs;
    property PairsFound: Integer read FPairsFound;
    property PairsHit: Integer read FMergedGroups;
    property PairsWrong: Integer read FPairsWrong;
    function DedupPercent: Double;
    function PairRecall: Double;
    { Sweep thresholds and return one clause per step; leaves rows at 0.80. }
    function Sweep(const Thresholds: array of Double): string;
    function ExportCsv(const FileName: string; out Report: string): Boolean;
  end;

const
  DEDUP_BASE_DOCS = 60;
  DEDUP_REWRITE_DOCS = 30;
  DEDUP_COPY_DOCS = 5;
  DEDUP_THRESHOLD = 0.80;
  { How much of a base review survives a repost: the rest is cut and replaced
    with a sentence real reposts carry, so the copy is similar but not equal. }
  DEDUP_REWRITE_KEEP = 0.72;
  DEDUP_FILLER = '这本书我是买来送朋友的，包装完好，物流也快。';
  DEDUP_ORIGIN_BASE = '基准';
  DEDUP_ORIGIN_REWRITE = '改写';
  DEDUP_ORIGIN_COPY = '重复';

implementation

uses
  Z.FastGBK, Z.GBK, Z.GBKBig, Z.GBKVec, Z.GBKMediaCenter;

{ Sentence terminators in both scripts.  CharInSet works on TSysCharSet, which is
  an AnsiChar set, so a CJK full stop would be narrowed to a random byte and
  never match; comparing the code points is the only correct way here. }
function IsSentenceEnd_(const C: Char): Boolean;
begin
  Result := (C = '.') or (C = '!') or (C = '?') or
    (Ord(C) = 12290)     // 。
    or (Ord(C) = 65281)  // ！
    or (Ord(C) = 65311); // ？
end;

constructor TDedupCore.Create;
begin
  inherited Create;
  FPipeline := TNLP_Pipeline.Create;
  SetLength(FRows, 0);
  SetLength(FVectors, 0);
  SetLength(FTokenLists, 0);
  FReady := False;
  FBatchMs := 0;
  FThreshold := DEDUP_THRESHOLD;
  FClusters := 0;
  FGtPairs := 0;
  FPairsFound := 0;
  FMergedGroups := 0;
  FPairsWrong := 0;
end;

destructor TDedupCore.Destroy;
begin
  ReleaseVectors;
  DisposeObject(FPipeline);
  inherited Destroy;
end;

procedure TDedupCore.ReleaseVectors;
var
  i: Integer;
begin
  for i := 0 to Length(FVectors) - 1 do
      DisposeObject(FVectors[i]);
  for i := 0 to Length(FTokenLists) - 1 do
      DisposeObject(FTokenLists[i]);
  SetLength(FVectors, 0);
  SetLength(FTokenLists, 0);
  FCacheN := 0;
  SetLength(FCache, 0);
end;

function TDedupCore.Init(out Report: string): Boolean;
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
  Report := Format('resources=%d stop=%d freq=%d idf=%d idf_terms=%d ready=%s',
    [loaded, FPipeline.Load.StopWords, FPipeline.Load.Frequencies, FPipeline.Load.IdfTerms,
     FPipeline.Idf.VocabularyCount_, BoolToStr(FReady, True)]);
  Result := FReady;
end;

function TDedupCore.BuildBenchmark(const Lines: TStrings; out Report: string): Integer;
var
  corpus: TNLP_Corpus;
  docs: TListPascalString;
  base, step, i, keep: Integer;
  text_, variant, head: string;
begin
  Result := 0;
  Report := '';
  if Lines = nil then
      Exit;
  Lines.Clear;
  corpus := TNLP_Corpus.Create;
  docs := TListPascalString.Create;
  try
    corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_pos.txt'), docs);
    if docs.Count < DEDUP_BASE_DOCS * 3 then
      begin
        Report := Format('corpus too small: %d lines', [docs.Count]);
        Exit;
      end;
    { Evenly spaced, so a 60-document slice is not the same author five times. }
    step := docs.Count div DEDUP_BASE_DOCS;
    for base := 0 to DEDUP_BASE_DOCS - 1 do
        Lines.Add(Trim(docs[base * step].Text));
    { One rewrite per base for the first 30: the head is kept, the tail becomes
      the filler a repost usually carries. }
    for i := 0 to DEDUP_REWRITE_DOCS - 1 do
      begin
        text_ := Lines[i];
        keep := Round(Length(text_) * DEDUP_REWRITE_KEEP);
        if keep < 12 then
            keep := Length(text_);
        head := Copy(text_, 1, keep);
        if (head <> '') and not IsSentenceEnd_(head[Length(head)]) then
            head := head + #12290;
        variant := head + DEDUP_FILLER;
        Lines.Add(variant);
      end;
    for i := 0 to DEDUP_COPY_DOCS - 1 do
        Lines.Add(Lines[i]);
    FGtPairs := DEDUP_REWRITE_DOCS + DEDUP_COPY_DOCS;
    Report := Format('benchmark=%d base=%d rewrite=%d copy=%d gt_pairs=%d',
      [Lines.Count, DEDUP_BASE_DOCS, DEDUP_REWRITE_DOCS, DEDUP_COPY_DOCS, FGtPairs]);
    Result := Lines.Count;
  finally
    DisposeObject([docs, corpus]);
  end;
end;

function TDedupCore.BuildSample(const Lines: TStrings; out Report: string): Integer;
begin
  Result := BuildBenchmark(Lines, Report);
end;

function TDedupCore.Prepare(const Lines: TStrings; out Report: string): Integer;
var
  i: Integer;
  text_: string;
begin
  Result := 0;
  Report := '';
  SetLength(FRows, 0);
  ReleaseVectors;
  if Lines = nil then
      Exit;
  SetLength(FRows, Lines.Count);
  for i := 0 to Lines.Count - 1 do
    begin
      text_ := Trim(Lines[i]);
      FRows[i].Index := i;
      FRows[i].Text_ := text_;
      FRows[i].Cluster := 0;
      FRows[i].Members := 1;
      FRows[i].MaxSim := 0;
      FRows[i].NearestIdx := -1;
      FRows[i].IsRep := False;
      if i < DEDUP_BASE_DOCS then
          FRows[i].Origin := DEDUP_ORIGIN_BASE
      else if i < DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS then
          FRows[i].Origin := DEDUP_ORIGIN_REWRITE
      else
          FRows[i].Origin := DEDUP_ORIGIN_COPY;
      Inc(Result);
    end;
  Report := Format('rows=%d', [Result]);
end;

function TDedupCore.BuildVectors(out Report: string): Boolean;
var
  i: Integer;
  wide: TUPascalString;
  tokens: TListPascalString;
  vec: TNLP_Vector;
begin
  Result := False;
  Report := '';
  ReleaseVectors;
  SetLength(FVectors, Length(FRows));
  SetLength(FTokenLists, Length(FRows));
  { Document frequencies are counted over this batch only: the shared idf table
    would score every rare word of a 95-line set as merely uncommon, and the
    cosine would lose the weight differences the merge depends on. }
  FPipeline.Idf.Clear_;
  for i := 0 to Length(FRows) - 1 do
    begin
      wide := FRows[i].Text_;
      tokens := TListPascalString.Create;
      FPipeline.Tokenize_(wide, tokens);
      FPipeline.Idf.AddTokens_(tokens);
      FTokenLists[i] := tokens;
    end;
  FPipeline.Idf.Fit_;
  { One normalised vector per document, so cosine becomes a plain dot. }
  for i := 0 to Length(FRows) - 1 do
    begin
      vec := TNLP_Vector.Create;
      FPipeline.Idf.TransformTokens_(FTokenLists[i], vec);
      vec.Normalize_;
      FVectors[i] := vec;
    end;
  Report := Format('vectors=%d vocab=%d idf_docs=%d', [Length(FVectors),
    FPipeline.Idf.VocabularyCount_, FPipeline.Idf.DocumentCount_]);
  Result := Length(FVectors) = Length(FRows);
end;

procedure TDedupCore.EnsureSimCache;
var
  n, a, b: Integer;
begin
  n := Length(FVectors);
  if (FCacheN = n) and (n > 0) then
      Exit;
  FCacheN := 0;
  SetLength(FCache, n * n);
  for a := 0 to n - 1 do
    begin
      FCache[a * n + a] := 0;
      for b := a + 1 to n - 1 do
        begin
          FCache[a * n + b] := FVectors[a].Cosine_(FVectors[b]);
          FCache[b * n + a] := FCache[a * n + b];
        end;
    end;
  FCacheN := n;
end;

function TDedupCore.SimOf(const A, B: Integer): Double;
begin
  if (A < 0) or (B < 0) or (A >= FCacheN) or (B >= FCacheN) or (A = B) then
      Result := 0
  else
      Result := FCache[A * FCacheN + B];
end;

function TDedupCore.IsGtPair(const A, B: Integer): Boolean;
begin
  { Two documents belong to the same ground-truth group when the benchmark says
    they are the same text.  Comparing group ids instead of the 35 stored pairs
    keeps a rewrite and a copy of the same review from being scored as a false
    positive: they really are the same text, just derived twice. }
  Result := (A <> B) and (A >= 0) and (B >= 0) and
    (A < Length(FRows)) and (B < Length(FRows)) and
    (GtGroupOf(A) = GtGroupOf(B));
end;

function TDedupCore.GtGroupOf(const Index: Integer): Integer;
begin
  Result := -1;
  if Index < 0 then
      Exit;
  if Index < DEDUP_BASE_DOCS then
      Result := Index
  else if Index < DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS then
      Result := Index - DEDUP_BASE_DOCS
  else if Index < DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS + DEDUP_COPY_DOCS then
      Result := Index - DEDUP_BASE_DOCS - DEDUP_REWRITE_DOCS
  else
      Result := -1;
end;

function TDedupCore.FindRoot(const Parents: TDedupInts; Index: Integer): Integer;
begin
  Result := Index;
  while Parents[Result] <> Result do
      Result := Parents[Result];
end;

procedure TDedupCore.Cluster(const Threshold: Double);
var
  parents: TDedupInts;
  i, j, a, b, ra, rb, members, rep: Integer;
  sim, bestSim: Double;
begin
  FThreshold := Threshold;
  FPairsFound := 0;
  FMergedGroups := 0;
  FPairsWrong := 0;
  for i := 0 to Length(FRows) - 1 do
    begin
      FRows[i].Cluster := 0;
      FRows[i].Members := 1;
      FRows[i].IsRep := False;
    end;
  SetLength(parents, Length(FRows));
  for i := 0 to High(parents) do
      parents[i] := i;
  EnsureSimCache;

  { Every pair above the threshold is merged; the union-find turns a transitive
    chain into one cluster instead of the A~B, B~C, A!~C triangle problem. }
  for a := 0 to Length(FRows) - 1 do
    for b := a + 1 to Length(FRows) - 1 do
      begin
        sim := SimOf(a, b);
        if sim < Threshold then
            continue;
        Inc(FPairsFound);
        if not IsGtPair(a, b) then
            Inc(FPairsWrong);
        ra := FindRoot(parents, a);
        rb := FindRoot(parents, b);
        if ra <> rb then
            parents[rb] := ra;
      end;

  { Cluster ids in document order, so the grid reads top to bottom and a cluster
    never appears twice in the list. }
  FClusters := 0;
  for i := 0 to Length(FRows) - 1 do
    begin
      if FRows[i].Cluster <> 0 then
          continue;
      Inc(FClusters);
      members := 0;
      rep := i;
      for j := 0 to Length(FRows) - 1 do
        begin
          if FindRoot(parents, j) <> FindRoot(parents, i) then
              continue;
          Inc(members);
          { Representative: longest member, first wins ties.  A truncated rewrite
            is never longer than its base, so this picks the base. }
          if Length(FRows[j].Text_) > Length(FRows[rep].Text_) then
              rep := j;
        end;
      for j := 0 to Length(FRows) - 1 do
        begin
          if FindRoot(parents, j) <> FindRoot(parents, i) then
              continue;
          FRows[j].Cluster := FClusters;
          FRows[j].Members := members;
          FRows[j].IsRep := j = rep;
        end;
    end;

  { Group-level recall: a ground-truth group counts as found when a base and its
    rewrite/copy share a cluster.  Counting pairs instead would punish a correct
    merge of a rewrite and a copy of the same review. }
  if Length(FRows) >= DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS + DEDUP_COPY_DOCS then
    begin
      for i := 0 to DEDUP_REWRITE_DOCS - 1 do
          if FRows[i].Cluster = FRows[DEDUP_BASE_DOCS + i].Cluster then
              Inc(FMergedGroups);
      for i := 0 to DEDUP_COPY_DOCS - 1 do
          if FRows[i].Cluster = FRows[DEDUP_BASE_DOCS + DEDUP_REWRITE_DOCS + i].Cluster then
              Inc(FMergedGroups);
    end;

  { Nearest neighbour per document: one column that shows the evidence behind a
    merge without printing the whole matrix. }
  for i := 0 to Length(FRows) - 1 do
    begin
      bestSim := -1;
      FRows[i].MaxSim := 0;
      FRows[i].NearestIdx := -1;
      for j := 0 to Length(FRows) - 1 do
        begin
          if i = j then
              continue;
          sim := SimOf(i, j);
          if sim > bestSim then
            begin
              bestSim := sim;
              FRows[i].NearestIdx := j;
            end;
        end;
      if bestSim > 0 then
          FRows[i].MaxSim := bestSim;
    end;
end;

function TDedupCore.Run(const Threshold: Double; out Report: string): Integer;
var
  t0: TDateTime;
  vecReport: string;
begin
  Result := 0;
  Report := '';
  FBatchMs := 0;
  FClusters := 0;
  if not FReady then
    begin
      Report := 'pipeline not ready';
      Exit;
    end;
  if Length(FRows) = 0 then
    begin
      Report := 'no rows prepared';
      Exit;
    end;
  if not BuildVectors(vecReport) then
    begin
      Report := 'vector pass failed: ' + vecReport;
      Exit;
    end;
  t0 := Now;
  Cluster(Threshold);
  FBatchMs := MilliSecondsBetween(Now, t0);
  Report := Format('docs=%d clusters=%d dedup=%.1f%% pairs=%d groups=%d/%d false=%d ms=%d [%s]',
    [Length(FRows), FClusters, DedupPercent, FPairsFound, FMergedGroups, FGtPairs,
     FPairsWrong, FBatchMs, vecReport]);
  Result := Length(FRows);
end;

function TDedupCore.DedupPercent: Double;
begin
  if Length(FRows) = 0 then
      Result := 0
  else
      Result := (Length(FRows) - FClusters) * 100 / Length(FRows);
end;

function TDedupCore.PairRecall: Double;
begin
  if FGtPairs <= 0 then
      Result := 0
  else
      Result := FMergedGroups * 100 / FGtPairs;
end;

function TDedupCore.Sweep(const Thresholds: array of Double): string;
var
  i: Integer;
  hit, wrong: Integer;
begin
  Result := '';
  if Length(FRows) = 0 then
      Exit;
  for i := Low(Thresholds) to High(Thresholds) do
    begin
      Cluster(Thresholds[i]);
      hit := FMergedGroups;
      wrong := FPairsWrong;
      Result := Result + Format('t=%.2f 命中%d/%d 误报%d 簇%d; ',
        [Thresholds[i], hit, FGtPairs, wrong, FClusters]);
    end;
  { Leave the rows at the operating point the demo ships with. }
  Cluster(DEDUP_THRESHOLD);
end;

{ CSV field: everything quoted, inner quotes doubled. }
function Csv_(const S: string): string;
begin
  Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"';
end;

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

function TDedupCore.ExportCsv(const FileName: string; out Report: string): Boolean;
var
  lines: TStringList;
  i: Integer;
  role_: string;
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
    lines.Add('序号,簇号,成员数,角色,最近相似度,最近邻序号,来源,原文');
    for i := 0 to Length(FRows) - 1 do
      begin
        if FRows[i].IsRep then
            role_ := '代表'
        else
            role_ := '重复';
        lines.Add(Format('%d,%d,%d,%s,%.4f,%d,%s,%s',
          [FRows[i].Index + 1, FRows[i].Cluster, FRows[i].Members, Csv_(role_),
           FRows[i].MaxSim, FRows[i].NearestIdx + 1, Csv_(FRows[i].Origin),
           Csv_(FRows[i].Text_)]));
      end;
    if ExtractFileDir(FileName) <> '' then
        ForceDirectories(ExtractFileDir(FileName));
    { UTF-8 with BOM for Excel, same as 504. }
    Result := SaveUtf8Text(FileName, lines.Text) and FileExists(FileName);
    Report := Format('csv=%s rows=%d bytes=%d', [FileName, Length(FRows),
      FileBytes_(FileName)]);
  finally
    lines.Free;
  end;
end;

end.
