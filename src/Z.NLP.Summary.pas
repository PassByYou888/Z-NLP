unit Z.NLP.Summary;

{
  *  Z.NLP.Summary - sentence level extractive summary               *
  *                                                                   *
  *  Keyword extraction already existed (Z.NLP.Keyword), but a        *
  *  "brief" needs whole sentences: an operator wants three lines     *
  *  they can paste into a report, not ten isolated words.  Nothing   *
  *  in the library turned a document into sentences before, so every *
  *  caller that wanted a summary had to invent its own splitter and   *
  *  its own scoring - and got a different answer each time.           *
  *                                                                   *
  *  The method here is deliberately simple and explainable:          *
  *                                                                   *
  *    1. split on 。！？；! ? ; and newlines, keep fragments of at       *
  *       least MinSentenceChars characters;                          *
  *    2. weight every token by its idf value (attached from the      *
  *       caller's TF-IDF table) and score a sentence by               *
  *       sum(weight) / sqrt(token count), so a long sentence cannot   *
  *       win on length alone;                                        *
  *    3. add a small bonus to the first sentence, because a document  *
  *       usually states its subject there;                            *
  *    4. take the strongest sentences greedily, skipping any whose    *
  *       token overlap with an already chosen sentence exceeds        *
  *       Redundancy - otherwise a summary of a repetitive text is     *
  *       three copies of the same sentence;                           *
  *    5. return the chosen sentences in their original order, so the  *
  *       brief reads like the document, not like a score table.       *
  *                                                                   *
  *  Extractive on purpose: no sentence is rewritten, so nobody can    *
  *  accuse the brief of saying something the source did not.           *
  *                                                                   *
  *  The idf table and the stop word set are borrowed, never owned:     *
  *  the caller decides their lifetime.                                *
}

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Vector;

type
  // One selected sentence.  Index is its position in the original split, so a
  // caller can highlight it in the source document.
  TNLP_SummaryItem = record
    Index: Integer;
    Text_: TUPascalString;
    Score: Double;
  end;
  TNLP_SummaryItems = array of TNLP_SummaryItem;

  TNLP_Summarizer = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    FIdf: TNLP_TFIDF;              // borrowed, may be nil
    FStop: TNLP_WordSet;           // borrowed, may be nil
    FMinSentenceChars: Integer;
    FRedundancy: Double;
    FFirstBonus: Double;
    function WeightOf_(const Term_: TPascalString): Double;
    function ScoreTokens_(const Tokens: TListPascalString; const Pos: Integer): Double;
    function OverlapRatio_(const A, B: TListPascalString): Double;
    // The one selection routine: Top_N and a character budget are both optional
    // limits, and every public entry point ends up here.
    function Select_(const Text_: TUPascalString; Top_N, MaxChars: Integer;
      out Items: TNLP_SummaryItems): Integer;
  public
    constructor Create; overload;
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean); overload;
    destructor Destroy; override;

    // Split a text into sentences; returns how many went into Output.
    function Split_(const Text_: TUPascalString; const Output: TListPascalString): Integer;

    procedure AttachIdf_(const Idf_: TNLP_TFIDF);
    procedure AttachStopWords_(const Stop_: TNLP_WordSet);

    // The Top_N strongest non-redundant sentences, returned in original order.
    function Summarize_(const Text_: TUPascalString; Top_N: Integer;
      out Items: TNLP_SummaryItems): Integer;

    // Same, with Top_N derived from a percentage of the sentence count (1..99).
    function SummarizePercent_(const Text_: TUPascalString; Percent: Integer;
      out Items: TNLP_SummaryItems): Integer;

    // Same, but the brief must fit into MaxChars characters: a sentence that
    // would overrun the budget is skipped while shorter ones are still
    // considered, and one sentence is always returned so a short text still
    // produces something.  Top_N <= 0 means "no count limit".  A percentage
    // rule alone cannot promise a size - ten short sentences and ten long ones
    // are the same 30% and wildly different characters - and a brief that keeps
    // 75% of the text is not a brief.
    function SummarizeChars_(const Text_: TUPascalString; MaxChars, Top_N: Integer;
      out Items: TNLP_SummaryItems): Integer;

    // The chosen sentences as one paragraph, joined by a space.
    function TextOf_(const Items: TNLP_SummaryItems): TUPascalString;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    property MinSentenceChars: Integer read FMinSentenceChars write FMinSentenceChars;
    // 0..1: overlap above this marks a candidate as a restatement of a chosen one.
    property Redundancy: Double read FRedundancy write FRedundancy;
    property FirstBonus: Double read FFirstBonus write FFirstBonus;
  end;

const
  NLP_SUMMARY_MIN_CHARS = 8;
  NLP_SUMMARY_REDUNDANCY = 0.60;
  NLP_SUMMARY_FIRST_BONUS = 0.10;

// True when the character ends a sentence in Chinese or English text.
function NLP_IsSentenceEnd_(const C: USystemChar): Boolean;

implementation

function NLP_IsSentenceEnd_(const C: USystemChar): Boolean;
begin
  // CharInSet works on TSysCharSet, an ANSI set: a CJK full stop would be
  // narrowed to one byte and never match, so the code points are compared.
  Result := (C = '.') or (C = '!') or (C = '?') or (C = ';') or
    (Ord(C) = 12290) or   // 。
    (Ord(C) = 65281) or   // ！
    (Ord(C) = 65311) or   // ？
    (Ord(C) = 65307);     // ；
end;

// Characters, not bytes.  The sentence list holds TPascalString, whose Len is a
// byte count in the FPC build (39 for a 13 character sentence), while every
// caller of a character budget means the number a reader counts.  Building the
// brief against a byte count made a 60 character budget keep one sentence and
// report 13 characters - correct arithmetic on the wrong unit.
function NLP_CharLen_(const S_: TPascalString): Integer;
var
  wide: TUPascalString;
begin
  wide := S_;
  Result := wide.Len;
end;

constructor TNLP_Summarizer.Create;
begin
  inherited Create;
  FTokenizer := TNLP_Tokenizer.Create;
  FOwnsTokenizer := True;
  FIdf := nil;
  FStop := nil;
  FMinSentenceChars := NLP_SUMMARY_MIN_CHARS;
  FRedundancy := NLP_SUMMARY_REDUNDANCY;
  FFirstBonus := NLP_SUMMARY_FIRST_BONUS;
end;

constructor TNLP_Summarizer.Create(const Tokenizer_: TNLP_Tokenizer;
  const OwnTokenizer_: Boolean);
begin
  inherited Create;
  if Tokenizer_ = nil then
    begin
      FTokenizer := TNLP_Tokenizer.Create;
      FOwnsTokenizer := True;
    end
  else
    begin
      FTokenizer := Tokenizer_;
      FOwnsTokenizer := OwnTokenizer_;
    end;
  FIdf := nil;
  FStop := nil;
  FMinSentenceChars := NLP_SUMMARY_MIN_CHARS;
  FRedundancy := NLP_SUMMARY_REDUNDANCY;
  FFirstBonus := NLP_SUMMARY_FIRST_BONUS;
end;

destructor TNLP_Summarizer.Destroy;
begin
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

procedure TNLP_Summarizer.AttachIdf_(const Idf_: TNLP_TFIDF);
begin
  FIdf := Idf_;
end;

procedure TNLP_Summarizer.AttachStopWords_(const Stop_: TNLP_WordSet);
begin
  FStop := Stop_;
end;

function TNLP_Summarizer.WeightOf_(const Term_: TPascalString): Double;
begin
  // Without an attached idf table every term weighs the same and the score
  // degrades to keyword density, which still orders sentences sensibly; the
  // summarizer therefore works on a bare pipeline too.
  if (FIdf <> nil) and FIdf.Fitted_ then
    begin
      Result := FIdf.IDF_(Term_);
      if Result <= 0 then
          Result := 1;
    end
  else
      Result := 1;
end;

function TNLP_Summarizer.Split_(const Text_: TUPascalString; const Output: TListPascalString): Integer;
var
  i: Integer;
  c: USystemChar;
  cur: USystemString;
  piece: TUPascalString;
begin
  Result := 0;
  if Output = nil then
      Exit;
  Output.Clear;
  cur := '';
  for i := 1 to Text_.Len do
    begin
      c := Text_[i];
      if c = #13 then
          continue;
      if (c = #10) or NLP_IsSentenceEnd_(c) then
        begin
          piece := Trim(cur);
          if piece.Len >= FMinSentenceChars then
            begin
              Output.Add(piece);
              Inc(Result);
            end;
          cur := '';
        end
      else
          cur := cur + c;
    end;
  // A tail without a terminator is still a sentence.
  piece := Trim(cur);
  if piece.Len >= FMinSentenceChars then
    begin
      Output.Add(piece);
      Inc(Result);
    end;
end;

function TNLP_Summarizer.ScoreTokens_(const Tokens: TListPascalString; const Pos: Integer): Double;
var
  i, kept: Integer;
  w: Double;
begin
  Result := 0;
  if (Tokens = nil) or (Tokens.Count = 0) then
      Exit;
  kept := 0;
  for i := 0 to Tokens.Count - 1 do
    begin
      if (FStop <> nil) and FStop.Has_(Tokens[i]) then
          continue;
      w := WeightOf_(Tokens[i]);
      Result := Result + w;
      Inc(kept);
    end;
  // sqrt of the token count: a sentence twice as long needs twice the evidence,
  // not half of it.
  if kept > 0 then
      Result := Result / Sqrt(kept);
  // A document usually announces its subject in its first sentence.
  if Pos = 0 then
      Result := Result + FFirstBonus;
end;

function TNLP_Summarizer.OverlapRatio_(const A, B: TListPascalString): Double;
var
  small, big: TListPascalString;
  i, hit: Integer;
begin
  Result := 0;
  if (A = nil) or (B = nil) or (A.Count = 0) or (B.Count = 0) then
      Exit;
  if A.Count <= B.Count then
    begin
      small := A;
      big := B;
    end
  else
    begin
      small := B;
      big := A;
    end;
  hit := 0;
  for i := 0 to small.Count - 1 do
      if big.IndexOf(small[i]) >= 0 then
          Inc(hit);
  Result := hit / small.Count;
end;

function TNLP_Summarizer.Summarize_(const Text_: TUPascalString; Top_N: Integer;
  out Items: TNLP_SummaryItems): Integer;
begin
  Result := Select_(Text_, Top_N, 0, Items);
end;

function TNLP_Summarizer.SummarizeChars_(const Text_: TUPascalString;
  MaxChars, Top_N: Integer; out Items: TNLP_SummaryItems): Integer;
begin
  Result := Select_(Text_, Top_N, MaxChars, Items);
end;

function TNLP_Summarizer.Select_(const Text_: TUPascalString; Top_N, MaxChars: Integer;
  out Items: TNLP_SummaryItems): Integer;
var
  sentences: TListPascalString;
  tokens: array of TListPascalString;
  scores: array of Double;
  taken: array of Integer;
  n, i, j, k, h, take, picked: Integer;
  bestScore, keptLen, candLen: Double;
  duplicate, found: Boolean;
  budgetBlocked: Boolean;
begin
  SetLength(Items, 0);
  Result := 0;
  tokens := nil;
  if (Top_N <= 0) and (MaxChars <= 0) then
      Exit;
  sentences := TListPascalString.Create;
  try
    n := Split_(Text_, sentences);
    if n = 0 then
        Exit;
    // Tokenize once per sentence: scoring and the redundancy check both need it.
    SetLength(tokens, n);
    SetLength(scores, n);
    for i := 0 to n - 1 do
      begin
        tokens[i] := TListPascalString.Create;
        FTokenizer.Tokenize_(sentences[i], tokens[i]);
        scores[i] := ScoreTokens_(tokens[i], i);
      end;
    take := Top_N;
    if (take <= 0) or (take > n) then
        take := n;
    keptLen := 0;
    SetLength(taken, 0);
    for k := 1 to take do
      begin
        // Strongest candidate that is not a restatement of one already taken
        // and still fits the character budget.
        h := -1;
        bestScore := 0;
        for i := 0 to n - 1 do
          begin
            if scores[i] < 0 then
                continue;                      // already taken
            duplicate := False;
            for j := 0 to High(taken) do
                if OverlapRatio_(tokens[i], tokens[taken[j]]) > FRedundancy then
                  begin
                    duplicate := True;
                    break;
                  end;
            if duplicate then
                continue;
            budgetBlocked := False;
            if MaxChars > 0 then
              begin
                candLen := NLP_CharLen_(sentences[i]);
                // The first sentence is always allowed: a budget smaller than
                // one sentence must still produce a brief.
                if (Length(taken) > 0) and (keptLen + candLen > MaxChars) then
                    budgetBlocked := True;
              end;
            if budgetBlocked then
                continue;
            if (h < 0) or (scores[i] > bestScore) then
              begin
                h := i;
                bestScore := scores[i];
              end;
          end;
        if h < 0 then
            break;
        SetLength(taken, Length(taken) + 1);
        taken[High(taken)] := h;
        keptLen := keptLen + NLP_CharLen_(sentences[h]);
        scores[h] := -1;                       // consumed
      end;
    // Document order: a brief that jumps around reads like a riddle.
    picked := 0;
    for i := 0 to n - 1 do
      begin
        found := False;
        for j := 0 to High(taken) do
            if taken[j] = i then
              begin
                found := True;
                break;
              end;
        if not found then
            continue;
        SetLength(Items, picked + 1);
        Items[picked].Index := i;
        Items[picked].Text_ := sentences[i];
        Items[picked].Score := ScoreTokens_(tokens[i], i);
        Inc(picked);
      end;
    Result := picked;
  finally
    for i := 0 to High(tokens) do
        DisposeObject(tokens[i]);
    DisposeObject(sentences);
  end;
end;

function TNLP_Summarizer.SummarizePercent_(const Text_: TUPascalString; Percent: Integer;
  out Items: TNLP_SummaryItems): Integer;
var
  sentences: TListPascalString;
  n, want: Integer;
begin
  SetLength(Items, 0);
  Result := 0;
  if Percent <= 0 then
      Exit;
  if Percent > 99 then
      Percent := 99;
  sentences := TListPascalString.Create;
  try
    n := Split_(Text_, sentences);
  finally
    DisposeObject(sentences);
  end;
  if n <= 0 then
      Exit;
  want := Round(n * Percent / 100);
  if want < 1 then
      want := 1;
  if want > n then
      want := n;
  Result := Summarize_(Text_, want, Items);
end;

function TNLP_Summarizer.TextOf_(const Items: TNLP_SummaryItems): TUPascalString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Items) do
    begin
      if i > 0 then
          Result := Result + ' ';
      Result := Result + Items[i].Text_;
    end;
end;

end.
