{ ****************************************************************************** }
{ * NLP Search                                                                  * }
{ *                                                                            * }
{ * A small, exact text search engine: a document store plus a fitted TF-IDF    * }
{ * model, queried by cosine over the query vector and every document vector.   * }
{ *                                                                            * }
{ * Why a separate unit: TNLP_TFIDF knows how to weigh a text, but it keeps no  * }
{ * documents and no vectors, so nothing in the family could answer "which      * }
{ * stored text is closest to this passage".  This unit owns exactly that:      * }
{ *   Add_      one document per call, raw UTF-8 text, one line               * }
{ *   Fit_      fit the idf once and build every document vector               * }
{ *   Search_   rank the documents against a query, best first                 * }
{ *   Save_/    the index as one UTF-8 text file: doc texts plus the idf table * }
{ *   Load_     so a built index can be reopened without the corpus            * }
{ *                                                                            * }
{ * The saved file does not carry the document vectors.  They are a pure       * }
{ * function of (text, idf), so Load_ rebuilds them: a 1.5 MB index file stays  * }
{ * readable and diffable, and a stale vector can never contradict its text.    * }
{ *                                                                            * }
{ * Scoring: Transform_ normalises both sides to unit length, so the dot        * }
{ * product of the query vector and a document vector is the cosine.  A        * }
{ * document that shares no weighted term with the query scores 0 and is not    * }
{ * listed at all, which keeps "no match" visible instead of padding the list.  * }
{ ****************************************************************************** }
unit Z.NLP.Search;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Vector;

const
  // First line of a saved index.  A version number is part of it so an older
  // file is rejected with False instead of being parsed half way.
  NLP_SEARCH_MAGIC = 'ZNLP_SEARCH 1';
  // Field separator of the saved index.
  NLP_SEARCH_TAB = #9;

type
  // One ranked document.  DocID is the index of the document as it was added.
  TNLP_SearchHit = record
    DocID: Integer;
    Score: Double;
  end;
  TNLP_SearchHits = array of TNLP_SearchHit;

  TNLP_SearchIndex = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    FModel: TNLP_TFIDF;
    FDocs: TListPascalString;
    FVectors: array of TNLP_Vector;
    FQuery: TNLP_Vector;
    FFitted: Boolean;
    FVectorErrors: Integer;
    procedure DropVectors_;
    // Reform a single-line document: a stored text must not be able to break the
    // file format, so CR and LF become spaces on the way in.
    function OneLine_(const Text_: TUPascalString): TPascalString;
    function MakeTokenizer_: TNLP_Tokenizer;
  public
    constructor Create; overload;
    // Share a tokenizer with a pipeline (OwnTokenizer_ = False) so the query is
    // segmented exactly like the corpus was.
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean); overload;
    destructor Destroy; override;

    // Forget documents, vectors and the fitted model, but keep the tokenizer.
    procedure Clear_;

    // Append one document.  Returns its id, or -1 for an empty text.
    function Add_(const Text_: TUPascalString): Integer;
    // Same for a SystemString caller; the bytes go straight to UTF-8.
    function AddLine_(const Line_: SystemString): Integer;

    // Fit the idf over the stored documents and build their vectors.  Returns
    // the document count; safe to call again after more Add_ calls.
    function Fit_: Integer;

    function Fitted_: Boolean;
    function DocCount_: Integer;
    function DocText_(const DocID: Integer): TUPascalString;
    // Number of weighted terms in the fitted model.
    function TermCount_: Integer;
    // Documents whose vector could not be built (no weighted term at all).
    function VectorErrors_: Integer;
    // Number of terms of the last query that survived the idf table.
    function QueryTermCount_: Integer;

    // Rank up to Top_N documents against Query_.  Scores are cosine in 0..1 and
    // the list is ordered by decreasing score, ties by increasing doc id.
    function Search_(const Query_: TUPascalString; const Top_N: Integer): TNLP_SearchHits;

    // The features the query was turned into: the strongest weighted terms and
    // their weights, so a caller can show why a document ranked where it did.
    // Fills Names and Weights (both cleared first) and returns the term count.
    function Features_(const Query_: TUPascalString; const Top_N: Integer;
      const Names: TListPascalString; const Weights: TNLP_WeightMap): Integer;

    // One UTF-8 text file: magic, document texts, idf table.
    function Save_(const FileName: SystemString): Boolean;
    function Load_(const FileName: SystemString): Boolean;

    property Model: TNLP_TFIDF read FModel;
    // Vector of the last Search_ / Features_ call, unit length.
    property QueryVector: TNLP_Vector read FQuery;
    property Tokenizer: TNLP_Tokenizer read FTokenizer;
  end;

// Locale independent number text: decimal point is always '.', six decimals.
function NLP_NumToStr_(const V: Double): SystemString;
function NLP_StrToNum_(const S: SystemString): Double;

implementation

uses SysUtils;

function NLP_NumToStr_(const V: Double): SystemString;
var
  head: Int64;
  frac: Int64;
  negative: Boolean;
begin
  // FloatToStr follows the locale, and a comma decimal separator would make the
  // saved index unreadable on the machine that wrote it.  idf weights are small
  // positive numbers, so integer head plus a six digit fraction is exact enough
  // and needs no locale at all.
  negative := V < 0;
  head := Trunc(Abs(V));
  frac := Round((Abs(V) - head) * 1000000);
  if frac >= 1000000 then
    begin
      inc(head);
      frac := frac - 1000000;
    end;
  Result := IntToStr(head) + '.' + Format('%.6d', [frac]);
  if negative then
      Result := '-' + Result;
end;

function NLP_StrToNum_(const S: SystemString): Double;
var
  p: Integer;
  head, frac: Int64;
  negative: Boolean;
  fracText: SystemString;
begin
  Result := 0;
  negative := False;
  fracText := '';
  if S = '' then
      exit;
  if S[1] = '-' then
    begin
      negative := True;
      fracText := Copy(S, 2, Length(S) - 1);
    end
  else
      fracText := S;
  p := Pos('.', fracText);
  if p > 0 then
    begin
      head := StrToInt64Def(Copy(fracText, 1, p - 1), 0);
      fracText := Copy(fracText, p + 1, Length(fracText) - p);
    end
  else
    begin
      head := StrToInt64Def(fracText, 0);
      fracText := '';
    end;
  while Length(fracText) < 6 do
      fracText := fracText + '0';
  frac := StrToInt64Def(Copy(fracText, 1, 6), 0);
  Result := head + frac / 1000000.0;
  if negative then
      Result := -Result;
end;

function TNLP_SearchIndex.MakeTokenizer_: TNLP_Tokenizer;
begin
  Result := TNLP_Tokenizer.Create;
end;

constructor TNLP_SearchIndex.Create;
begin
  inherited Create;
  FTokenizer := MakeTokenizer_;
  FOwnsTokenizer := True;
  FModel := TNLP_TFIDF.Create(FTokenizer, False);
  FDocs := TListPascalString.Create;
  FQuery := TNLP_Vector.Create;
  FFitted := False;
  FVectorErrors := 0;
  SetLength(FVectors, 0);
end;

constructor TNLP_SearchIndex.Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean);
begin
  Create;
  if (Tokenizer_ <> nil) and (Tokenizer_ <> FTokenizer) then
    begin
      if FOwnsTokenizer then
          DisposeObject(FTokenizer);
      FTokenizer := Tokenizer_;
      FOwnsTokenizer := OwnTokenizer_;
      // The model weighs terms through this tokenizer, so it has to follow.
      DisposeObject(FModel);
      FModel := TNLP_TFIDF.Create(FTokenizer, False);
    end;
end;

destructor TNLP_SearchIndex.Destroy;
begin
  DropVectors_;
  DisposeObject([FQuery, FDocs, FModel]);
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

procedure TNLP_SearchIndex.DropVectors_;
var
  i: Integer;
begin
  for i := 0 to Length(FVectors) - 1 do
      DisposeObject(FVectors[i]);
  SetLength(FVectors, 0);
  FVectorErrors := 0;
end;

procedure TNLP_SearchIndex.Clear_;
begin
  DropVectors_;
  FDocs.Clear;
  FModel.Clear_;
  FQuery.Clear_;
  FFitted := False;
end;

function TNLP_SearchIndex.OneLine_(const Text_: TUPascalString): TPascalString;
var
  i: Integer;
  wide: TUPascalString;
begin
  wide := Text_;
  for i := 1 to wide.L do
    if (wide[i] = #13) or (wide[i] = #10) then
        wide[i] := ' ';
  Result := P_From_U(wide);
end;

function TNLP_SearchIndex.Add_(const Text_: TUPascalString): Integer;
var
  line: TPascalString;
begin
  Result := -1;
  if Text_.L = 0 then
      exit;
  line := OneLine_(Text_);
  if line.L = 0 then
      exit;
  FDocs.Add(line);
  // The new document is not in the model yet; a search before Fit_ must not
  // pretend the index still matches what it was built from.
  FFitted := False;
  Result := FDocs.Count - 1;
end;

function TNLP_SearchIndex.AddLine_(const Line_: SystemString): Integer;
var
  wide: TUPascalString;
begin
  wide := Line_;
  Result := Add_(wide);
end;

function TNLP_SearchIndex.Fit_: Integer;
var
  i: Integer;
  wide: TUPascalString;
  vec: TNLP_Vector;
begin
  Result := 0;
  FFitted := False;
  DropVectors_;
  if FDocs.Count = 0 then
      exit;
  FModel.Clear_;
  for i := 0 to FDocs.Count - 1 do
    begin
      wide := U_From_P(FDocs[i]);
      FModel.AddDocument_(wide);
    end;
  FModel.Fit_;

  SetLength(FVectors, FDocs.Count);
  FVectorErrors := 0;
  for i := 0 to FDocs.Count - 1 do
    begin
      vec := TNLP_Vector.Create;
      wide := U_From_P(FDocs[i]);
      if not FModel.Transform_(wide, vec) then
          inc(FVectorErrors);
      FVectors[i] := vec;
    end;
  FFitted := True;
  Result := FDocs.Count;
end;

function TNLP_SearchIndex.Fitted_: Boolean;
begin
  Result := FFitted;
end;

function TNLP_SearchIndex.DocCount_: Integer;
begin
  Result := FDocs.Count;
end;

function TNLP_SearchIndex.DocText_(const DocID: Integer): TUPascalString;
begin
  if (DocID < 0) or (DocID >= FDocs.Count) then
      Result := ''
  else
      Result := U_From_P(FDocs[DocID]);
end;

function TNLP_SearchIndex.TermCount_: Integer;
begin
  Result := FModel.VocabularyCount_;
end;

function TNLP_SearchIndex.VectorErrors_: Integer;
begin
  Result := FVectorErrors;
end;

function TNLP_SearchIndex.QueryTermCount_: Integer;
begin
  Result := FQuery.TermCount_;
end;

function TNLP_SearchIndex.Features_(const Query_: TUPascalString; const Top_N: Integer;
  const Names: TListPascalString; const Weights: TNLP_WeightMap): Integer;
var
  vals: TNLP_DoubleArray;
  i: Integer;
begin
  FQuery.Clear_;
  if Names <> nil then
      Names.Clear;
  if Weights <> nil then
      Weights.Clear;
  Result := 0;
  if not FFitted then
      exit;
  if not FModel.Transform_(Query_, FQuery) then
      exit;
  if FQuery.TermCount_ = 0 then
      exit;
  Result := FQuery.Data.Top_(Top_N, Names, vals);
  if Weights <> nil then
    for i := 0 to Result - 1 do
        Weights.Put_(Names[i], vals[i]);
end;

// Insert one hit into a bounded descending list.  Kept local to the unit: the
// ranking rule (score first, doc id second) is the contract of Search_ and it
// must not drift between call sites.
procedure Insert_Hit_(var Hits: TNLP_SearchHits; const Keep: Integer;
  const DocID: Integer; const Score: Double);
var
  i, at, last: Integer;
begin
  at := Length(Hits);
  for i := 0 to Length(Hits) - 1 do
    if Score > Hits[i].Score then
      begin
        at := i;
        break;
      end;
  if at >= Keep then
      exit;
  last := Length(Hits);
  if last >= Keep then
      last := Keep - 1;
  SetLength(Hits, last + 1);
  for i := last downto at + 1 do
      Hits[i] := Hits[i - 1];
  Hits[at].DocID := DocID;
  Hits[at].Score := Score;
end;

function TNLP_SearchIndex.Search_(const Query_: TUPascalString; const Top_N: Integer): TNLP_SearchHits;
var
  keep, i: Integer;
  score: Double;
begin
  SetLength(Result, 0);
  if (not FFitted) or (Length(FVectors) = 0) then
      exit;
  FQuery.Clear_;
  if not FModel.Transform_(Query_, FQuery) then
      exit;
  if FQuery.TermCount_ < 1 then
      exit;
  keep := Top_N;
  if keep < 1 then
      keep := 1;
  if keep > Length(FVectors) then
      keep := Length(FVectors);
  for i := 0 to Length(FVectors) - 1 do
    begin
      // Both sides are unit length, so the dot product is the cosine.  A zero
      // score means "shares no weighted term": not a bad match, no match.
      score := FQuery.Dot_(FVectors[i]);
      if score <= 0 then
          continue;
      Insert_Hit_(Result, keep, i, score);
    end;
end;

// ---- index file I/O ---------------------------------------------------------
// The index file is UTF-8 text.  A TPascalString's byte form depends on the
// build (GBK under FPC, UTF-8 under Delphi), so the file is written and read
// through explicit UTF-8 calls: a file produced by one build has to be
// readable by the other, and by any plain text editor.

type
  TNLP_SearchLines = array of SystemString;

const
  NLP_SEARCH_CRLF: array [0..1] of Byte = (13, 10);

procedure NLP_PushLine_(var Lines: TNLP_SearchLines; const S: SystemString);
var
  n: Integer;
begin
  n := Length(Lines);
  SetLength(Lines, n + 1);
  Lines[n] := S;
end;

procedure NLP_WriteLines_(const Lines: TNLP_SearchLines; const FileName: SystemString);
var
  fs: TCore_FileStream;
  enc: UTF8String;
  i: Integer;
begin
  fs := TCore_FileStream.Create(FileName, fmCreate);
  try
    for i := 0 to Length(Lines) - 1 do
      begin
        enc := UTF8Encode(Lines[i]);
        if Length(enc) > 0 then
            fs.WriteBuffer(PAnsiChar(enc)^, Length(enc));
        fs.WriteBuffer(NLP_SEARCH_CRLF[0], 2);
      end;
  finally
    DisposeObject(fs);
  end;
end;

function NLP_ReadLines_(const FileName: SystemString): TNLP_SearchLines;
var
  fs: TCore_FileStream;
  data: TBytes;
  start, i, n: Integer;
  enc: UTF8String;
begin
  SetLength(Result, 0);
  if not FileExists(FileName) then
      exit;
  fs := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(data, fs.Size);
    if Length(data) > 0 then
        fs.ReadBuffer(data[0], Length(data));
  finally
    DisposeObject(fs);
  end;
  start := 0;
  i := 0;
  while i < Length(data) do
    begin
      // A line ends at LF, or at a lone CR.  CR LF counts once: the LF that
      // follows a CR belongs to the same break.
      if (data[i] = 13) or ((data[i] = 10) and ((i = 0) or (data[i - 1] <> 13))) then
        begin
          enc := '';
          n := i - start;
          if n > 0 then
            begin
              SetLength(enc, n);
              CopyPtr(@data[start], @enc[1], n);
            end;
          NLP_PushLine_(Result, UTF8Decode(enc));
          // CR LF is one break: the next line starts after the LF, not before it.
          if (data[i] = 13) and (i + 1 < Length(data)) and (data[i + 1] = 10) then
              start := i + 2
          else
              start := i + 1;
        end;
      inc(i);
    end;
  // A file that does not end with a line break still has its last line, but a
  // trailing CR LF must not turn into an extra empty one.
  if start < Length(data) then
    begin
      n := Length(data) - start;
      if (n = 1) and ((data[start] = 13) or (data[start] = 10)) then
          exit;
      enc := '';
      SetLength(enc, n);
      CopyPtr(@data[start], @enc[1], n);
      NLP_PushLine_(Result, UTF8Decode(enc));
    end;
end;
function TNLP_SearchIndex.Save_(const FileName: SystemString): Boolean;
var
  lines: TNLP_SearchLines;
  idf: TNLP_WeightMap;
  names: TListPascalString;
  docN, i: Integer;
  s: SystemString;
begin
  Result := False;
  if (not FFitted) or (FDocs.Count = 0) then
      exit;
  SetLength(lines, 0);
  idf := TNLP_WeightMap.Create(NLP_HASH_WORD);
  names := TListPascalString.Create;
  try
    NLP_PushLine_(lines, NLP_SEARCH_MAGIC);
    NLP_PushLine_(lines, 'DOCS' + NLP_SEARCH_TAB + IntToStr(FDocs.Count));
    for i := 0 to FDocs.Count - 1 do
      begin
        s := 'D' + NLP_SEARCH_TAB + IntToStr(i) + NLP_SEARCH_TAB + FDocs[i].Text;
        NLP_PushLine_(lines, s);
      end;
    FModel.ExportIdf_(idf, docN);
    NLP_PushLine_(lines, 'IDF' + NLP_SEARCH_TAB + IntToStr(idf.Count));
    idf.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        s := 'I' + NLP_SEARCH_TAB + names[i].Text + NLP_SEARCH_TAB +
          NLP_NumToStr_(idf.Get_(names[i]));
        NLP_PushLine_(lines, s);
      end;
    NLP_PushLine_(lines, 'END' + NLP_SEARCH_TAB + IntToStr(docN));
    NLP_WriteLines_(lines, FileName);
    Result := FileExists(FileName);
  finally
    DisposeObject([names, idf]);
  end;
end;

// First tab split: head is every byte before the first tab, tail everything
// after it.  An index line never has a leading tab, so an empty head is a
// malformed line.
function Split_Head_(const S: SystemString; var Head_, Tail_: SystemString): Boolean;
var
  p: Integer;
begin
  p := Pos(NLP_SEARCH_TAB, S);
  Result := p > 1;
  if not Result then
    begin
      Head_ := S;
      Tail_ := '';
      exit;
    end;
  Head_ := Copy(S, 1, p - 1);
  Tail_ := Copy(S, p + 1, Length(S) - p);
end;

{ Replace Load_ wholesale: UTF-8 lines in, SystemString parsing, no corpus
  trimming (a stored document keeps its exact text). }
function TNLP_SearchIndex.Load_(const FileName: SystemString): Boolean;
var
  raw: TNLP_SearchLines;
  idf: TNLP_WeightMap;
  docTexts: TListPascalString;
  head, tail, field, rest: SystemString;
  i, docN, idfN, docID, docAt, idfAt, endAt, totalN: Integer;
  value: Double;
  wide: TUPascalString;
  vec: TNLP_Vector;
begin
  Result := False;
  if not FileExists(FileName) then
      exit;
  raw := NLP_ReadLines_(FileName);
  if Length(raw) < 2 then
      exit;
  if raw[0] <> NLP_SEARCH_MAGIC then
      exit;
  if not Split_Head_(raw[1], head, tail) then
      exit;
  if head <> 'DOCS' then
      exit;
  docN := StrToIntDef(tail, -1);
  if docN < 0 then
      exit;
  idf := TNLP_WeightMap.Create(NLP_HASH_WORD);
  docTexts := TListPascalString.Create;
  try
    docAt := 2;
    for i := 0 to docN - 1 do
      begin
        if docAt + i >= Length(raw) then
            exit;
        // "D<TAB>id<TAB>text": the id is validated but the text is taken as is,
        // because it may itself contain tabs.
        if not Split_Head_(raw[docAt + i], head, tail) then
            exit;
        if head <> 'D' then
            exit;
        if not Split_Head_(tail, field, rest) then
            exit;
        docID := StrToIntDef(field, -1);
        if docID <> i then
            exit;
        // Through the wide form on purpose: a document read here has to be
        // stored exactly as Add_ would have stored it, otherwise the vectors
        // built below would not match the ones the live index had.
        wide := rest;
        docTexts.Add(P_From_U(wide));
      end;
    idfAt := docAt + docN;
    if idfAt >= Length(raw) then
        exit;
    if not Split_Head_(raw[idfAt], head, tail) then
        exit;
    if head <> 'IDF' then
        exit;
    idfN := StrToIntDef(tail, -1);
    if idfN < 0 then
        exit;
    for i := 0 to idfN - 1 do
      begin
        if idfAt + 1 + i >= Length(raw) then
            exit;
        if not Split_Head_(raw[idfAt + 1 + i], head, tail) then
            exit;
        if head <> 'I' then
            exit;
        if not Split_Head_(tail, field, rest) then
            exit;
        value := NLP_StrToNum_(rest);
        if value <= 0 then
            exit;
        // Same reason as the documents: the term has to enter the model in the
        // tokenizer's own representation, or no query term will ever find it.
        wide := field;
        idf.Put_(P_From_U(wide), value);
      end;
    endAt := idfAt + 1 + idfN;
    if endAt >= Length(raw) then
        exit;
    if not Split_Head_(raw[endAt], head, tail) then
        exit;
    if head <> 'END' then
        exit;
    // The trailer repeats the document count: a file whose two counts disagree
    // was truncated or edited by hand, and is rejected as a whole.
    totalN := StrToIntDef(tail, -1);
    if totalN <> docN then
        exit;

    // Everything parsed: install it.  Only now is the old index dropped, so a
    // half read file leaves the previous index usable.
    Clear_;
    for i := 0 to docTexts.Count - 1 do
        FDocs.Add(docTexts[i]);
    FModel.ImportIdf_(idf, docN);

    SetLength(FVectors, FDocs.Count);
    FVectorErrors := 0;
    for i := 0 to FDocs.Count - 1 do
      begin
        vec := TNLP_Vector.Create;
        wide := U_From_P(FDocs[i]);
        if not FModel.Transform_(wide, vec) then
            inc(FVectorErrors);
        FVectors[i] := vec;
      end;
    FFitted := True;
    Result := True;
  finally
    DisposeObject([docTexts, idf]);
  end;
end;

end.
