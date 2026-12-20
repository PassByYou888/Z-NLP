unit _506_BriefCore;

{
  Demo 506 - long text briefing, the framework-free half.

  Ported from S:\NLP_Demo\_506_NLP_BriefDesk\_506_BriefCore.pas.

  What this desk is for: an operator has a hundred long reviews (or tickets, or
  meeting notes) and cannot read them all.  They need, per document, the three or
  four sentences that carry the content plus the handful of terms that say what
  it is about - and they need the number that tells them how much was thrown
  away, because a "brief" that keeps 90% of the text is not a brief.

  Language model free on purpose: extraction, not generation.  Every sentence
  printed here is a sentence the author wrote, so nobody can accuse the tool of
  inventing a complaint.  Sentences come from Z.NLP.Summary; terms come from the
  existing keyword stage of the pipeline.

  The document set is real, not written for the demo: every line of the raw
  sentiment corpora longer than BRIEF_MIN_CHARS with at least four sentence
  terminators is a candidate, and 85 of them are taken at an even stride
  (60 positive, 25 negative).  Reviews were written by strangers, so the briefs
  have to survive messy punctuation and paragraphs without a full stop.

  Port notes: TStopwatch -> DateUtils.MilliSecondsBetween, TStrings.SaveToFile ->
  Kit.SaveUtf8Text, and the character scan is an index loop because a for-in over
  a string is the kind of construct whose FPC support differs by version.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine, Z.UnicodeMixedLib,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Vector, Z.NLP.Env,
  Z.NLP.Pipeline, Z.NLP.Summary;

const
  BRIEF_POS_DOCS = 60;            // positive long documents taken
  BRIEF_NEG_DOCS = 25;            // negative long documents taken
  BRIEF_DOCS = BRIEF_POS_DOCS + BRIEF_NEG_DOCS;
  { A "long document" here means at least 280 characters and four sentence
    terminators.  The cleaned corpus tops out at 313 characters - every one of
    its reviews was trimmed - so the desk reads the raw files (sentiment_pos /
    sentiment_neg), where reviews run to 2876 characters and a brief actually has
    something to throw away. }
  BRIEF_MIN_CHARS = 280;
  BRIEF_MIN_SENTENCES = 4;        // a three sentence note needs no compression
  BRIEF_KEYWORDS = 6;
  BRIEF_PERCENT = 30;             // keep about a third of the characters
  BRIEF_MIN_BUDGET = 60;          // a brief never smaller than this
  BRIEF_MAX_PICK = 5;
  { Sentence separator that cannot occur in Chinese or English text: the
    summarizer drops the terminator, so a sentence may itself contain a space and
    neither a space nor a full stop can be used to store the parts. }
  BRIEF_PART_SEP = #2;

type
  TBriefDoc = record
    Index: Integer;               // 1 based, the row number
    Origin: string;               // 好评 / 差评
    Text_: string;
    Chars: Integer;
    Sentences: Integer;
    Picked: Integer;
    Summary: string;              // the chosen sentences, full stops restored
    Parts: string;                // the chosen sentences, BRIEF_PART_SEP separated
    Keywords: string;             // space separated, ranked, for display
    KeyList: string;              // BRIEF_PART_SEP separated, for counting
    TopWeight: Double;            // weight of the first keyword
    Compress: Double;             // summary chars / document chars, percent
  end;
  TBriefDocs = array of TBriefDoc;

  TBriefCore = class
  private
    FPipeline: TNLP_Pipeline;
    FSummarizer: TNLP_Summarizer;
    FDocs: TBriefDocs;
    FReady: Boolean;
    FMs: Integer;
    FKeyTerms: TNLP_WeightMap;    // term -> summed keyword weight over all docs
    FKeyFreq: TNLP_CountMap;      // term -> how many documents it was a keyword of
    function LoadLongDocs_(const FileName: string; const Origin_: string;
      const Want: Integer; var OutDocs: TBriefDocs; var Count: Integer): Boolean;
    function BuildOne_(const Row: Integer; out Detail: string): Boolean;
    procedure Aggregate_;
  public
    constructor Create;
    destructor Destroy; override;

    { Locate nlp_data next to the exe, load the five tables, and attach the idf
      table to the summarizer.  Report is a one line census. }
    function Init(out Report: string): Boolean;

    { Read the corpus and keep BRIEF_DOCS long documents.  Replaces the old set. }
    function LoadDocs(out Detail: string): Integer;

    { Keywords + summary for every loaded document.  This is the whole desk. }
    function BuildAll(out Detail: string): Integer;

    { Global keyword table over the built documents: term, document frequency,
      summed weight.  Top_N rows into Lines as "term<TAB>df<TAB>weight". }
    function TopKeywords(const Top_N: Integer; const Lines: TStringList): Integer;

    { One row per document plus a header.  UTF-8 with BOM, comma separated. }
    function ExportCsv(const FileName: string; out Detail: string): Boolean;

    property Ready: Boolean read FReady;
    property Pipeline: TNLP_Pipeline read FPipeline;
    property Summarizer: TNLP_Summarizer read FSummarizer;
    property Docs: TBriefDocs read FDocs;
    property Ms: Integer read FMs;
    function TotalChars: Integer;
    function TotalSummaryChars: Integer;
    function AvgCompress: Double;
    function KeywordCount: Integer;
  end;

{ Comma separated cell: quote when the text holds a comma, a quote or a break. }
function CsvCell_(const Value_: string): string;

implementation

function CsvCell_(const Value_: string): string;
begin
  Result := Value_;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
     (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

constructor TBriefCore.Create;
begin
  inherited Create;
  FPipeline := TNLP_Pipeline.Create;
  FSummarizer := TNLP_Summarizer.Create(FPipeline.Tokenizer, False);
  FKeyTerms := TNLP_WeightMap.Create(NLP_HASH_WORD);
  FKeyFreq := TNLP_CountMap.Create(NLP_HASH_WORD);
  FReady := False;
  FMs := 0;
end;

destructor TBriefCore.Destroy;
begin
  DisposeObject([FKeyFreq, FKeyTerms, FSummarizer, FPipeline]);
  inherited Destroy;
end;

function TBriefCore.Init(out Report: string): Boolean;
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
  { The summary stage borrows the idf table: without it a rare word and a filler
    word weigh the same and every sentence scores alike. }
  if FReady then
    begin
      FSummarizer.AttachIdf_(FPipeline.Idf);
      FSummarizer.MinSentenceChars := 8;
    end;
  Report := Format('resources=%d stop=%d freq=%d domain=%d idf=%d sentiment=%d ready=%s',
    [loaded, FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
     FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms, FPipeline.Load.SentimentWords,
     BoolToStr(FReady, True)]);
  Result := FReady;
end;

{ Counts the sentence terminators.  Done with Pos over the whole byte string
  rather than a per-Char comparison: under FPC a string is UTF-8, so comparing a
  single byte to '。' (three bytes) is never equal and the scan silently counted
  ASCII periods only.  A multi byte terminator can never appear inside another
  UTF-8 character, so a byte search is exact here and needs no decoding. }
function CountTerminators_(const S: string): Integer;
const
  TERMS: array [0 .. 7] of string =
    ('。', '！', '？', '；', '.', '!', '?', ';');
var
  t, i, at: Integer;
begin
  Result := 0;
  for t := 0 to High(TERMS) do
    begin
      i := 1;
      at := Pos(TERMS[t], S, i);
      while at > 0 do
        begin
          Inc(Result);
          i := at + Length(TERMS[t]);
          at := Pos(TERMS[t], S, i);
        end;
    end;
end;

function TBriefCore.LoadLongDocs_(const FileName: string; const Origin_: string;
  const Want: Integer; var OutDocs: TBriefDocs; var Count: Integer): Boolean;
var
  all, kept: TStringList;
  i, stride, pos: Integer;
  line: string;
  wide: TUPascalString;
  terminators: Integer;
begin
  Result := False;
  Count := 0;
  if not FileExists(FileName) then
      Exit;
  all := TStringList.Create;
  kept := TStringList.Create;
  try
    all.LoadFromFile(FileName);
    { A document qualifies by length and by actually containing sentences: a 120
      character wall with one full stop has nothing to summarise.

      Length() is counted on the wide copy on purpose.  In the Delphi original
      Length(string) already meant characters; here a string holds UTF-8 bytes,
      so Length would report three times the real count and a "280 character"
      floor would admit 93 character scraps. }
    for i := 0 to all.Count - 1 do
      begin
        line := Trim(all[i]);
        wide := line;
        if wide.Len < BRIEF_MIN_CHARS then
            continue;
        terminators := CountTerminators_(line);
        if terminators < BRIEF_MIN_SENTENCES then
            continue;
        kept.Add(line);
      end;
    if kept.Count = 0 then
        Exit;
    if Want > kept.Count then
        stride := 1
    else
        stride := kept.Count div Want;
    if stride < 1 then
        stride := 1;
    pos := 0;
    while (pos < kept.Count) and (Count < Want) do
      begin
        SetLength(OutDocs, Count + 1);
        OutDocs[Count].Index := 0;                 // filled in by the caller
        OutDocs[Count].Origin := Origin_;
        OutDocs[Count].Text_ := kept[pos];
        wide := kept[pos];
        OutDocs[Count].Chars := wide.Len;          // wide Len counts characters, Length() counts bytes
        OutDocs[Count].Sentences := 0;
        OutDocs[Count].Picked := 0;
        OutDocs[Count].Summary := '';
        OutDocs[Count].Parts := '';
        OutDocs[Count].Keywords := '';
        OutDocs[Count].KeyList := '';
        OutDocs[Count].TopWeight := 0;
        OutDocs[Count].Compress := 0;
        Inc(Count);
        Inc(pos, stride);
      end;
    Result := Count > 0;
  finally
    kept.Free;
    all.Free;
  end;
end;

function TBriefCore.LoadDocs(out Detail: string): Integer;
var
  posDocs, negDocs: TBriefDocs;
  posCount, negCount, i, k: Integer;
  dataDir: string;
  okPos, okNeg: Boolean;
begin
  FDocs := nil;
  posDocs := nil;
  negDocs := nil;
  posCount := 0;
  negCount := 0;
  dataDir := ExtractFilePath(ParamStr(0)) + 'nlp_data\corpus';
  okPos := LoadLongDocs_(dataDir + '\sentiment_pos.txt', '好评',
    BRIEF_POS_DOCS, posDocs, posCount);
  okNeg := LoadLongDocs_(dataDir + '\sentiment_neg.txt', '差评',
    BRIEF_NEG_DOCS, negDocs, negCount);
  if okPos and okNeg then
    begin
      { Interleave so the grid does not read as one block of praise followed by
        one block of complaints: an operator scrolling the list wants both kinds
        in view. }
      SetLength(FDocs, posCount + negCount);
      k := 0;
      i := 0;
      while (i < posCount) or (i < negCount) do
        begin
          if i < posCount then
            begin
              FDocs[k] := posDocs[i];
              FDocs[k].Index := k + 1;
              Inc(k);
            end;
          if i < negCount then
            begin
              FDocs[k] := negDocs[i];
              FDocs[k].Index := k + 1;
              Inc(k);
            end;
          Inc(i);
        end;
    end
  else if okPos then
    begin
      SetLength(FDocs, posCount);
      for i := 0 to posCount - 1 do
        begin
          FDocs[i] := posDocs[i];
          FDocs[i].Index := i + 1;
        end;
    end
  else if okNeg then
    begin
      SetLength(FDocs, negCount);
      for i := 0 to negCount - 1 do
        begin
          FDocs[i] := negDocs[i];
          FDocs[i].Index := i + 1;
        end;
    end;
  Detail := Format('docs=%d pos=%d neg=%d min_chars=%d', [Length(FDocs), posCount,
    negCount, BRIEF_MIN_CHARS]);
  Result := Length(FDocs);
end;

function TBriefCore.BuildOne_(const Row: Integer; out Detail: string): Boolean;
var
  wide: TUPascalString;
  names: TListPascalString;
  weights: TNLP_WeightMap;
  items: TNLP_SummaryItems;
  sents: TListPascalString;
  n, i, sumChars, budget: Integer;
begin
  Result := False;
  Detail := '';
  if (Row < 0) or (Row > High(FDocs)) then
      Exit;
  wide := FDocs[Row].Text_;

  { Sentence count first: the budget rule needs it before anything is picked. }
  sents := TListPascalString.Create;
  names := TListPascalString.Create;
  weights := TNLP_WeightMap.Create(NLP_HASH_WORD);
  try
    n := FSummarizer.Split_(wide, sents);
    FDocs[Row].Sentences := n;
    { A character budget, not a sentence percentage: "keep 30%" of the sentences
      in a document of four long ones still keeps three quarters of the text,
      which is not a brief.  The budget is what the reader can rely on. }
    budget := Round(FDocs[Row].Chars * BRIEF_PERCENT / 100);
    if budget < BRIEF_MIN_BUDGET then
        budget := BRIEF_MIN_BUDGET;
    if n > 0 then
        FSummarizer.SummarizeChars_(wide, budget, BRIEF_MAX_PICK, items)
    else
        SetLength(items, 0);
    FDocs[Row].Picked := Length(items);
    { Split_ drops the terminator, so the display joins with a full stop again;
      the Parts copy keeps the exact pieces for verification. }
    FDocs[Row].Summary := '';
    FDocs[Row].Parts := '';
    sumChars := 0;
    for i := 0 to High(items) do
      begin
        if i > 0 then
          begin
            FDocs[Row].Summary := FDocs[Row].Summary + '。';
            FDocs[Row].Parts := FDocs[Row].Parts + BRIEF_PART_SEP;
          end;
        FDocs[Row].Summary := FDocs[Row].Summary + string(items[i].Text_);
        FDocs[Row].Parts := FDocs[Row].Parts + string(items[i].Text_);
        { Wide length again: the budget handed to SummarizeChars_ is a character
          budget, so the remembered cost must be characters too. }
        sumChars := sumChars + items[i].Text_.Len;
      end;
    if Length(items) > 0 then
        FDocs[Row].Summary := FDocs[Row].Summary + '。';
    if FDocs[Row].Chars > 0 then
        FDocs[Row].Compress := sumChars * 100 / FDocs[Row].Chars
    else
        FDocs[Row].Compress := 0;

    { Keywords ride the pipeline's keyword stage, which already knows the idf
      table and refuses one character filler terms. }
    FDocs[Row].Keywords := '';
    FDocs[Row].KeyList := '';
    FDocs[Row].TopWeight := 0;
    if FPipeline.Keywords_(wide, BRIEF_KEYWORDS, names, weights) > 0 then
      begin
        for i := 0 to names.Count - 1 do
          begin
            if i > 0 then
              begin
                FDocs[Row].Keywords := FDocs[Row].Keywords + ' ';
                FDocs[Row].KeyList := FDocs[Row].KeyList + BRIEF_PART_SEP;
              end;
            FDocs[Row].Keywords := FDocs[Row].Keywords + string(names[i]);
            FDocs[Row].KeyList := FDocs[Row].KeyList + string(names[i]);
          end;
        FDocs[Row].TopWeight := weights.Get_(names[0]);
      end;
    Result := True;
    Detail := Format('row=%d chars=%d sentences=%d picked=%d budget=%d compress=%.1f%% keywords=%d',
      [Row + 1, FDocs[Row].Chars, n, FDocs[Row].Picked, budget, FDocs[Row].Compress,
       names.Count]);
  finally
    DisposeObject([weights, names, sents]);
  end;
end;

procedure TBriefCore.Aggregate_;
var
  i, j: Integer;
  terms: TStringList;
begin
  { The pool tables have no Clear_: replacing them is the only way to reset, and
    it also drops the old bucket array, which is what a reload should do. }
  DisposeObject([FKeyFreq, FKeyTerms]);
  FKeyFreq := TNLP_CountMap.Create(NLP_HASH_WORD);
  FKeyTerms := TNLP_WeightMap.Create(NLP_HASH_WORD);
  terms := TStringList.Create;
  try
    terms.Delimiter := #9;
    terms.StrictDelimiter := True;
    for i := 0 to High(FDocs) do
      begin
        terms.DelimitedText := StringReplace(FDocs[i].KeyList, BRIEF_PART_SEP,
          #9, [rfReplaceAll]);
        for j := 0 to terms.Count - 1 do
          begin
            if Trim(terms[j]) = '' then
                continue;
            FKeyTerms.Add_(terms[j], 1);
            FKeyFreq.Inc_(terms[j]);
          end;
      end;
  finally
    terms.Free;
  end;
end;

function TBriefCore.BuildAll(out Detail: string): Integer;
var
  t0: TDateTime;
  i, ok: Integer;
  one, lastError: string;
begin
  FMs := 0;
  if Length(FDocs) = 0 then
    begin
      Detail := 'no documents loaded';
      Result := 0;
      Exit;
    end;
  t0 := Now;
  ok := 0;
  lastError := '';
  for i := 0 to High(FDocs) do
    begin
      try
        if BuildOne_(i, one) then
            Inc(ok);
      except
        on E: Exception do
            lastError := Format('row %d: %s', [i + 1, E.Message]);
      end;
    end;
  FMs := MilliSecondsBetween(Now, t0);
  Aggregate_;
  Detail := Format('briefed=%d/%d ms=%d total_chars=%d summary_chars=%d',
    [ok, Length(FDocs), FMs, TotalChars, TotalSummaryChars]);
  if lastError <> '' then
      Detail := Detail + ' last_error=' + lastError;
  Result := ok;
end;

function TBriefCore.TotalChars: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FDocs) do
      Result := Result + FDocs[i].Chars;
end;

function TBriefCore.TotalSummaryChars: Integer;
var
  i: Integer;
  wide: TUPascalString;
begin
  Result := 0;
  for i := 0 to High(FDocs) do
    begin
      wide := FDocs[i].Summary;
      Result := Result + wide.Len;
    end;
end;

function TBriefCore.AvgCompress: Double;
begin
  Result := 0;
  if Length(FDocs) = 0 then
      Exit;
  if TotalChars = 0 then
      Exit;
  Result := TotalSummaryChars * 100 / TotalChars;
end;

function TBriefCore.KeywordCount: Integer;
var
  keys: TListPascalString;
begin
  keys := TListPascalString.Create;
  try
    FKeyTerms.Keys_(keys);
    Result := keys.Count;
  finally
    DisposeObject(keys);
  end;
end;

function TBriefCore.TopKeywords(const Top_N: Integer; const Lines: TStringList): Integer;
var
  names: TListPascalString;
  vals: TNLP_DoubleArray;
  i: Integer;
begin
  Result := 0;
  if Lines = nil then
      Exit;
  names := TListPascalString.Create;
  try
    FKeyTerms.Top_(Top_N, names, vals);
    for i := 0 to names.Count - 1 do
      begin
        Lines.Add(Format('%s'#9'%d'#9'%.2f', [string(names[i]),
          FKeyFreq.Get_(names[i]), vals[i]]));
        Inc(Result);
      end;
  finally
    DisposeObject(names);
  end;
end;

function TBriefCore.ExportCsv(const FileName: string; out Detail: string): Boolean;
var
  lines: TStringList;
  i: Integer;
begin
  Result := False;
  Detail := '';
  lines := TStringList.Create;
  try
    lines.Add('序号,来源,字数,句数,摘要句数,压缩比%,关键词,摘要');
    for i := 0 to High(FDocs) do
        lines.Add(Format('%d,%s,%d,%d,%d,%.1f,%s,%s',
          [FDocs[i].Index, FDocs[i].Origin, FDocs[i].Chars, FDocs[i].Sentences,
           FDocs[i].Picked, FDocs[i].Compress, CsvCell_(FDocs[i].Keywords),
           CsvCell_(FDocs[i].Summary)]));
    try
      Result := SaveUtf8Text(FileName, lines.Text) and FileExists(FileName);
      Detail := Format('rows=%d file=%s', [Length(FDocs), FileName]);
    except
      on E: Exception do
        begin
          Detail := E.Message;
          Result := False;
        end;
    end;
  finally
    lines.Free;
  end;
end;

end.
