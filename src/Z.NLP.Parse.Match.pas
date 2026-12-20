{ ******************************************************************************
  * Z.NLP.Parse.Match - token aware candidates, gazetteer, validation, overlap
  *
  * The atom scanners answer "is there a date starting here".  This unit answers
  * the harder question a production parser has to answer: "of everything that
  * fired on this text, which one should survive, and why".
  *
  * The design is borrowed from two parsers that got this right:
  *
  *   Facebook Duckling - every rule only *proposes* a candidate with a span and
  *   a value; a separate resolver decides.  Validity is checked after the rule
  *   fires, so a syntactically perfect 2026-02-30 is still refused.
  *
  *   spaCy EntityRuler - matches are aligned to the token layer, so the digits
  *   inside SKU123 are not a number, and a phrase never ends in the middle of
  *   a word.
  *
  * What a caller gets:
  *
  *   NLP_Tokenize_      - the token layer (han / latin / digit / punct / space)
  *   NLP_Match_Atoms_   - the existing scanners, as candidates
  *   TNLPDict           - a gazetteer: phrase -> tag, longest match, boundaries
  *   NLP_Validate_      - date / time / id / phone / amount sanity
  *   NLP_Resolve_       - keeps one reading per character range, explains the
  *                        ones it dropped
  ****************************************************************************** }
unit Z.NLP.Parse.Match;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Parse.Core, Z.NLP.Parse.Atom;

type
  TNLP_TokenKind = (tkHan, tkLatin, tkDigit, tkPunct, tkSpace, tkOther);

  TNLP_Token = record
    Kind: TNLP_TokenKind;
    Start_: Integer;   // 1 based, UTF-16 code units
    Len_: Integer;
  end;
  TNLP_TokenArray = array of TNLP_Token;

  // Where a candidate came from.  The resolver prefers a gazetteer hit over a
  // bare number, and a validated value over both.
  TNLPCandSource = (csAtom, csDict, csPattern);

  TNLP_Candidate = record
    Start_: Integer;
    Len_: Integer;
    Kind: TNLP_ValueKind;
    // Dictionary tag, or the atom name, so a UI can label the row.
    Tag: USystemString;
    Raw: USystemString;
    Norm: USystemString;
    Number: Double;
    Number2: Double;
    // 0..100.  Base score by kind, plus length and dictionary priority.
    Score: Integer;
    Source: TNLPCandSource;
  end;
  TNLP_CandArray = array of TNLP_Candidate;

  // Why a candidate did not make it.  A tool must be able to show this.
  TNLP_Reject = record
    Start_: Integer;
    Len_: Integer;
    Tag: USystemString;
    Raw: USystemString;
    Reason: USystemString;
  end;
  TNLP_RejectArray = array of TNLP_Reject;

{ -------------------------------------------------------------------------- }
{ Token layer                                                                 }
{ -------------------------------------------------------------------------- }
// Runs of the same class.  Newlines stay inside tkSpace.
function NLP_Tokenize_(const S: USystemString): TNLP_TokenArray;
function NLP_Token_Kind_Name_(const K: TNLP_TokenKind): USystemString;
// Index of the token that contains Pos, or -1.
function NLP_Token_Index_(const Tokens: TNLP_TokenArray; const Pos: Integer): Integer;
// A span is aligned when it starts on a token edge and ends on a token edge:
// SKU123 gives '123' a start inside tkLatin, so that span is not aligned.
function NLP_Span_Aligned_(const Tokens: TNLP_TokenArray;
  const Start_, Len_: Integer): Boolean;
// The rule a Chinese aware parser actually needs.  A term may sit inside a run
// of Han text - Chinese has no spaces, so '回流焊' inside '同线回流焊' is a real
// hit, not a cut word.  A span may never start or end inside a Latin run or a
// number: '123' inside 'SKU123' is the classic false positive.
function NLP_Span_Boundary_Ok_(const S: USystemString;
  const Start_, Len_: Integer): Boolean;

{ -------------------------------------------------------------------------- }
{ Gazetteer                                                                   }
{ -------------------------------------------------------------------------- }
// Phrases are matched longest first at every position.  Space folding means
// 'SMT 贴片机' also hits 'SMT贴片机'.
type
  TNLPDict = class
  private
    FPhrases: array of USystemString;   // as given
    FKeys: array of USystemString;      // folded
    FTags: array of USystemString;
    FPrio: array of Integer;
    FIgnore_Case: Boolean;
    FIgnore_Space: Boolean;
    FMin_Han: Integer;
    FBuckets: array of array of Integer;
    function Fold_(const S: USystemString): USystemString;
    function Bucket_(const C: USystemChar): Integer;
    procedure Rebuild_;
  public
    constructor Create;
    procedure Add_(const Phrase_, Tag_: USystemString; const Priority: Integer = 0);
    // One phrase per line; '#' starts a comment, '|' splits phrase from tag.
    function Add_From_Text_(const Text_: USystemString;
      const Tag_: USystemString = ''): Integer;
    procedure Clear_;
    function Count_: Integer;
    function Phrase_(const Index: Integer): USystemString;
    function Tag_(const Index: Integer): USystemString;
    function Priority_(const Index: Integer): Integer;
    // Matching options; changing them rebuilds the folded index at Add time.
    property Ignore_Case: Boolean read FIgnore_Case write FIgnore_Case;
    property Ignore_Space: Boolean read FIgnore_Space write FIgnore_Space;
    // Shortest Han phrase that may match; 1 disables the guard.
    property Min_Han: Integer read FMin_Han write FMin_Han;
  end;

{ -------------------------------------------------------------------------- }
{ Candidates                                                                  }
{ -------------------------------------------------------------------------- }
function NLP_Cand_Score_(const Kind: TNLP_ValueKind): Integer;
function NLP_Cand_Source_Name_(const S: TNLPCandSource): USystemString;
// The atom scanners, walked over the text, as candidates.
function NLP_Match_Atoms_(const S: USystemString; const Kinds: TNLP_AtomKindSet;
  const Max_Items: Integer = 0): TNLP_CandArray;
// Every gazetteer hit, longest match per position, as candidates.
function NLP_Match_Dict_(const S: USystemString; const D: TNLPDict;
  const Max_Items: Integer = 0): TNLP_CandArray;
// Position order, longer first on a tie.  Idempotent.
procedure NLP_Sort_Cands_(var Items: TNLP_CandArray);
// 1 based line number of a position, counting CR, LF and CRLF as one break.
function NLP_Line_Of_(const S: USystemString; const Pos: Integer): Integer;

{ -------------------------------------------------------------------------- }
{ Validation - a rule fires first, sanity runs after                          }
{ -------------------------------------------------------------------------- }
// 2026-02-30 is the classic false positive: the shape is perfect, the day is
// not.  Norm may be 'YYYY-MM-DD', 'YYYY-MM' or '--MM-DD'.
function NLP_Date_Real_(const Norm: USystemString; out Reason: string): Boolean;
// 18 character Chinese id, weighted checksum, last char may be X.
function NLP_ID_Checksum_(const Norm: USystemString): Boolean;
// False means "this candidate must not be shown"; Reason explains why.
function NLP_Validate_(var C: TNLP_Candidate; out Reason: string): Boolean;

{ -------------------------------------------------------------------------- }
{ Resolver                                                                    }
{ -------------------------------------------------------------------------- }
type
  TNLP_ResolvePolicy = record
  Require_Alignment: Boolean;   // span must sit on token edges
  Prefer_Longer: Boolean;       // longer span wins an overlap
  Prefer_Higher_Score: Boolean; // score breaks a length tie
  Validate: Boolean;            // run NLP_Validate_ before accepting
end;

function NLP_Policy_(const Require_Alignment, Prefer_Longer,
  Prefer_Higher_Score, Validate: Boolean): TNLP_ResolvePolicy;
// Defaults: alignment on, longer wins, score breaks ties, validation on.
function NLP_Default_Policy_: TNLP_ResolvePolicy;

// One reading per character range.  Returns the number kept; Dropped carries
// the reason for every candidate that lost.
function NLP_Resolve_(const S: USystemString; const Tokens: TNLP_TokenArray;
  const Input: TNLP_CandArray; const Policy: TNLP_ResolvePolicy;
  out Kept: TNLP_CandArray; out Dropped: TNLP_RejectArray): Integer;

{ -------------------------------------------------------------------------- }
{ One call for the common case                                                }
{ -------------------------------------------------------------------------- }
// Atoms + dictionary -> validate -> resolve.  This is the pipeline the demos
// call; everything above stays public for callers that want to drive it.
function NLP_Parse_Robust_(const S: USystemString; const Kinds: TNLP_AtomKindSet;
  const D: TNLPDict; const Policy: TNLP_ResolvePolicy;
  out Kept: TNLP_CandArray; out Dropped: TNLP_RejectArray): Integer;

implementation

uses Math;

// ASCII lowercase without a locale dependent call: the dictionary only folds
// latin letters, and Delphi and FPC disagree about the Char/USystemChar cast.
function Low_Latin_(const C: USystemChar): USystemChar;
var
  v: Integer;
begin
  v := Ord(C);
  if (v >= Ord('A')) and (v <= Ord('Z')) then
      Result := USystemChar(v + 32)
  else
      Result := C;
end;

const
  SCORE_BY_KIND: array[0..20] of Integer = (
    0,    // vkNone
    40,   // vkInt
    42,   // vkNumber
    88,   // vkAmount
    70,   // vkQuantity
    86,   // vkPercent
    92,   // vkDate
    88,   // vkTime
    80,   // vkDuration
    60,   // vkRange
    94,   // vkPhone
    86,   // vkTel
    94,   // vkID
    93,   // vkEmail
    90,   // vkUrl
    76,   // vkOrder
    52,   // vkCode
    46,   // vkHan
    44,   // vkWord
    58,   // vkQuoted
    40);  // vkText

function NLP_Cand_Score_(const Kind: TNLP_ValueKind): Integer;
begin
  Result := SCORE_BY_KIND[Ord(Kind)];
end;

function NLP_Cand_Source_Name_(const S: TNLPCandSource): USystemString;
begin
  case S of
    csAtom: Result := 'atom';
    csDict: Result := 'dict';
  else
    Result := 'pattern';
  end;
end;

function NLP_Token_Kind_Name_(const K: TNLP_TokenKind): USystemString;
begin
  case K of
    tkHan: Result := 'han';
    tkLatin: Result := 'latin';
    tkDigit: Result := 'digit';
    tkPunct: Result := 'punct';
    tkSpace: Result := 'space';
  else
    Result := 'other';
  end;
end;

function Class_Of_(const C: USystemChar): TNLP_TokenKind;
begin
  if NLP_Is_Han_(C) then
      Result := tkHan
  else if NLP_Is_Digit_(C) then
      Result := tkDigit
  else if NLP_Is_Latin_(C) then
      Result := tkLatin
  else if NLP_Is_Punct_(C) then
      Result := tkPunct
  else if NLP_Is_Space_(C) or (Ord(C) = 10) or (Ord(C) = 13) or (Ord(C) = 9) then
      Result := tkSpace
  else
      Result := tkOther;
end;

// Letters and digits form one run: SKU123 is a single token, which is exactly
// the reason its '123' tail can never be read as a number.
function Same_Run_(const A, B: TNLP_TokenKind): Boolean;
begin
  Result := A = B;
  if (not Result) and (A in [tkLatin, tkDigit]) and (B in [tkLatin, tkDigit]) then
      Result := True;
end;

function NLP_Tokenize_(const S: USystemString): TNLP_TokenArray;
var
  i, n, Cap: Integer;
  K, Run: TNLP_TokenKind;
  Has_Latin: Boolean;
begin
  SetLength(Result, 0);
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      K := Class_Of_(S[i]);
      Run := K;
      Has_Latin := K = tkLatin;
      SetLength(Result, Length(Result) + 1);
      Cap := High(Result);
      Result[Cap].Kind := K;
      Result[Cap].Start_ := i;
      Inc(i);
      while (i <= n) and Same_Run_(Run, Class_Of_(S[i])) do
        begin
          if Class_Of_(S[i]) = tkLatin then
              Has_Latin := True;
          Inc(i);
        end;
      if Has_Latin and (Run = tkDigit) then
          Result[Cap].Kind := tkLatin;
      Result[Cap].Len_ := i - Result[Cap].Start_;
    end;
end;

function NLP_Token_Index_(const Tokens: TNLP_TokenArray; const Pos: Integer): Integer;
var
  Lo, Hi, Mid: Integer;
begin
  Result := -1;
  if Length(Tokens) = 0 then
      Exit;
  Lo := 0;
  Hi := High(Tokens);
  while Lo <= Hi do
    begin
      Mid := (Lo + Hi) div 2;
      if Pos < Tokens[Mid].Start_ then
          Hi := Mid - 1
      else if Pos >= Tokens[Mid].Start_ + Tokens[Mid].Len_ then
          Lo := Mid + 1
      else
          Exit(Mid);
    end;
end;

function NLP_Span_Aligned_(const Tokens: TNLP_TokenArray;
  const Start_, Len_: Integer): Boolean;
var
  i, Last, First: Integer;
begin
  Result := False;
  if Len_ <= 0 then
      Exit;
  First := NLP_Token_Index_(Tokens, Start_);
  Last := NLP_Token_Index_(Tokens, Start_ + Len_ - 1);
  if (First < 0) or (Last < 0) then
      Exit;
  if Tokens[First].Start_ <> Start_ then
      Exit;
  if Tokens[Last].Start_ + Tokens[Last].Len_ <> Start_ + Len_ then
      Exit;
  for i := First to Last do
    if (Tokens[i].Start_ < Start_) or (Tokens[i].Start_ + Tokens[i].Len_ > Start_ + Len_) then
        Exit;
  Result := True;
end;

function Is_Word_Char_(const C: USystemChar): Boolean;
begin
  Result := NLP_Is_Latin_(C) or NLP_Is_Digit_(C);
end;

function NLP_Span_Boundary_Ok_(const S: USystemString;
  const Start_, Len_: Integer): Boolean;
begin
  Result := False;
  if (Len_ <= 0) or (Start_ < 1) or (Start_ + Len_ - 1 > Length(S)) then
      Exit;
  // left edge: an opening inside a word or a number
  if (Start_ > 1) and Is_Word_Char_(S[Start_ - 1]) and Is_Word_Char_(S[Start_]) then
      Exit;
  // right edge: a closing inside a word or a number
  if (Start_ + Len_ <= Length(S)) and Is_Word_Char_(S[Start_ + Len_ - 1]) and
     Is_Word_Char_(S[Start_ + Len_]) then
      Exit;
  Result := True;
end;

{ -------------------------------------------------------------------------- }
{ TNLPDict                                                                    }
{ -------------------------------------------------------------------------- }

constructor TNLPDict.Create;
begin
  inherited Create;
  FIgnore_Case := False;
  FIgnore_Space := True;
  FMin_Han := 2;
  SetLength(FBuckets, 521);
end;

function TNLPDict.Fold_(const S: USystemString): USystemString;
var
  i: Integer;
  C: USystemChar;
begin
  Result := '';
  for i := 1 to Length(S) do
    begin
      C := S[i];
      if FIgnore_Space and (NLP_Is_Space_(C) or (Ord(C) = 9)) then
          Continue;
      if FIgnore_Case and NLP_Is_Latin_(C) then
          C := Low_Latin_(C);
      Result := Result + C;
    end;
end;

function TNLPDict.Bucket_(const C: USystemChar): Integer;
var
  F: USystemChar;
begin
  F := C;
  if FIgnore_Case and NLP_Is_Latin_(F) then
      F := Low_Latin_(F);
  Result := Ord(F) mod 521;
end;

procedure TNLPDict.Rebuild_;
var
  i, B: Integer;
begin
  for B := 0 to High(FBuckets) do
      SetLength(FBuckets[B], 0);
  for i := 0 to High(FKeys) do
    begin
      if FKeys[i] = '' then
          Continue;
      B := Bucket_(FKeys[i][1]);
      SetLength(FBuckets[B], Length(FBuckets[B]) + 1);
      FBuckets[B][High(FBuckets[B])] := i;
    end;
end;

procedure TNLPDict.Add_(const Phrase_, Tag_: USystemString; const Priority: Integer);
var
  P: USystemString;
begin
  P := NLP_Trim_(Phrase_);
  if P = '' then
      Exit;
  SetLength(FPhrases, Length(FPhrases) + 1);
  SetLength(FKeys, Length(FKeys) + 1);
  SetLength(FTags, Length(FTags) + 1);
  SetLength(FPrio, Length(FPrio) + 1);
  FPhrases[High(FPhrases)] := P;
  FKeys[High(FKeys)] := Fold_(P);
  if Tag_ = '' then
      FTags[High(FTags)] := P
  else
      FTags[High(FTags)] := NLP_Trim_(Tag_);
  FPrio[High(FPrio)] := Priority;
  Rebuild_;
end;

function TNLPDict.Add_From_Text_(const Text_: USystemString;
  const Tag_: USystemString): Integer;
var
  Lines: TListPascalString;
  i, p: Integer;
  Line_, Phrase_, Tag__: USystemString;
begin
  Result := 0;
  Lines := TListPascalString.Create;
  try
    Lines.Text := string(Text_);
    for i := 0 to Lines.Count - 1 do
      begin
        Line_ := Lines[i];
        p := Pos('#', string(Line_));
        if p > 0 then
            Line_ := USystemString(Copy(string(Line_), 1, p - 1));
        Line_ := NLP_Trim_(Line_);
        if Line_ = '' then
            Continue;
        Phrase_ := Line_;
        Tag__ := Tag_;
        p := Pos('|', string(Line_));
        if p > 0 then
          begin
            Phrase_ := NLP_Trim_(USystemString(Copy(string(Line_), 1, p - 1)));
            Tag__ := NLP_Trim_(USystemString(Copy(string(Line_), p + 1, Length(Line_))));
          end;
        if Phrase_ = '' then
            Continue;
        Add_(Phrase_, Tag__, 0);
        Inc(Result);
      end;
  finally
    Lines.Free;
  end;
end;

procedure TNLPDict.Clear_;
begin
  SetLength(FPhrases, 0);
  SetLength(FKeys, 0);
  SetLength(FTags, 0);
  SetLength(FPrio, 0);
  Rebuild_;
end;

function TNLPDict.Count_: Integer;
begin
  Result := Length(FPhrases);
end;

function TNLPDict.Phrase_(const Index: Integer): USystemString;
begin
  if (Index < 0) or (Index > High(FPhrases)) then
      Result := ''
  else
      Result := FPhrases[Index];
end;

function TNLPDict.Tag_(const Index: Integer): USystemString;
begin
  if (Index < 0) or (Index > High(FTags)) then
      Result := ''
  else
      Result := FTags[Index];
end;

function TNLPDict.Priority_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index > High(FPrio)) then
      Result := 0
  else
      Result := FPrio[Index];
end;

{ -------------------------------------------------------------------------- }
{ Matching                                                                    }
{ -------------------------------------------------------------------------- }

function NLP_Match_Atoms_(const S: USystemString; const Kinds: TNLP_AtomKindSet;
  const Max_Items: Integer): TNLP_CandArray;
var
  K: TNLP_AtomKind;
  Items: TNLP_ValueArray;
  n, i, Cap: Integer;
begin
  SetLength(Result, 0);
  for K := Low(TNLP_AtomKind) to High(TNLP_AtomKind) do
    begin
      if not (K in Kinds) then
          Continue;
      Items := nil;
      n := NLP_Find_All_(S, K, Items, 0);
      for i := 0 to n - 1 do
        begin
          SetLength(Result, Length(Result) + 1);
          Cap := High(Result);
          Result[Cap].Start_ := Items[i].Start;
          Result[Cap].Len_ := Items[i].Len;
          Result[Cap].Kind := Items[i].Kind;
          Result[Cap].Tag := NLP_Atom_Name_(K);
          Result[Cap].Raw := Items[i].Raw;
          Result[Cap].Norm := Items[i].Norm;
          if Result[Cap].Norm = '' then
              Result[Cap].Norm := Items[i].Raw;
          Result[Cap].Number := Items[i].Number;
          Result[Cap].Number2 := Items[i].Number2;
          Result[Cap].Source := csAtom;
          Result[Cap].Score := SCORE_BY_KIND[Ord(Items[i].Kind)] + Min(Items[i].Len, 8);
        end;
    end;
  NLP_Sort_Cands_(Result);
  if (Max_Items > 0) and (Length(Result) > Max_Items) then
      SetLength(Result, Max_Items);
end;

// A phrase may not begin or end in the middle of a run of the same class: a
// latin word or a number.  Chinese has no spaces, so the guard there is the
// minimum length, not a boundary.
function Dict_Boundary_Ok_(const S: USystemString; const Start_, Len_: Integer;
  const First, Last: USystemChar): Boolean;
var
  K: TNLP_TokenKind;
begin
  Result := True;
  K := Class_Of_(First);
  if (K in [tkLatin, tkDigit]) and (Start_ > 1) and (Class_Of_(S[Start_ - 1]) = K) then
      Exit(False);
  K := Class_Of_(Last);
  if (K in [tkLatin, tkDigit]) and (Start_ + Len_ <= Length(S)) and
     (Class_Of_(S[Start_ + Len_]) = K) then
      Exit(False);
end;

function NLP_Match_Dict_(const S: USystemString; const D: TNLPDict;
  const Max_Items: Integer): TNLP_CandArray;
var
  View: USystemString;          // folded view of the text
  Map: array of Integer;        // view index -> source index
  View_Len, i, j, k, p, B, Best_Len, Best_Idx: Integer;
  C: USystemChar;
  Hit: Boolean;
  Cand: TNLP_Candidate;
begin
  SetLength(Result, 0);
  if (D = nil) or (D.Count_ = 0) or (S = '') then
      Exit;

  SetLength(View, Length(S) + 1);
  SetLength(Map, Length(S) + 1);
  View_Len := 0;
  for i := 1 to Length(S) do
    begin
      C := S[i];
      if D.Ignore_Space and (NLP_Is_Space_(C) or (Ord(C) = 9)) then
          Continue;
      if D.Ignore_Case and NLP_Is_Latin_(C) then
          C := Low_Latin_(C);
      Inc(View_Len);
      View[View_Len] := C;
      Map[View_Len] := i;
    end;

  p := 1;
  while p <= View_Len do
    begin
      B := Ord(View[p]) mod 521;
      Best_Len := 0;
      Best_Idx := -1;
      for j := 0 to High(D.FBuckets[B]) do
        begin
          i := D.FBuckets[B][j];
          if (Length(D.FKeys[i]) <= Best_Len) or (p + Length(D.FKeys[i]) - 1 > View_Len) then
              Continue;
          Hit := True;
          for k := 1 to Length(D.FKeys[i]) do
            if View[p + k - 1] <> D.FKeys[i][k] then
              begin
                Hit := False;
                Break;
              end;
          if Hit then
            begin
              Best_Len := Length(D.FKeys[i]);
              Best_Idx := i;
            end;
        end;
      if Best_Idx < 0 then
        begin
          Inc(p);
          Continue;
        end;
      Cand.Start_ := Map[p];
      Cand.Len_ := Map[p + Best_Len - 1] - Map[p] + 1;
      if (Class_Of_(D.Phrase_(Best_Idx)[1]) = tkHan) and
         (Cand.Len_ < D.Min_Han) then
        begin
          Inc(p);
          Continue;
        end;
      if not Dict_Boundary_Ok_(S, Cand.Start_, Cand.Len_,
        D.Phrase_(Best_Idx)[1], D.Phrase_(Best_Idx)[Length(D.Phrase_(Best_Idx))]) then
        begin
          Inc(p);
          Continue;
        end;
      Cand.Kind := vkText;
      Cand.Tag := D.Tag_(Best_Idx);
      Cand.Raw := NLP_Slice_(S, Cand.Start_, Cand.Len_);
      Cand.Norm := Cand.Raw;
      Cand.Number := 0;
      Cand.Score := 60 + Min(Cand.Len_, 12) + D.Priority_(Best_Idx);
      Cand.Source := csDict;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Cand;
      Inc(p, Best_Len);
    end;
  if (Max_Items > 0) and (Length(Result) > Max_Items) then
      SetLength(Result, Max_Items);
end;

procedure NLP_Sort_Cands_(var Items: TNLP_CandArray);
var
  i, j: Integer;
  T: TNLP_Candidate;
begin
  for i := 1 to High(Items) do
    begin
      T := Items[i];
      j := i - 1;
      while (j >= 0) and
            ((Items[j].Start_ > T.Start_) or
             ((Items[j].Start_ = T.Start_) and (Items[j].Len_ < T.Len_))) do
        begin
          Items[j + 1] := Items[j];
          Dec(j);
        end;
      Items[j + 1] := T;
    end;
end;

function NLP_Line_Of_(const S: USystemString; const Pos: Integer): Integer;
var
  i, Top: Integer;
begin
  Result := 1;
  Top := Min(Pos - 1, Length(S));
  for i := 1 to Top do
    begin
      if Ord(S[i]) = 10 then
          Inc(Result)
      else if (Ord(S[i]) = 13) and ((i = Length(S)) or (Ord(S[i + 1]) <> 10)) then
          Inc(Result);
    end;
end;

{ -------------------------------------------------------------------------- }
{ Validation                                                                  }
{ -------------------------------------------------------------------------- }

function Digits_To_Int_(const S: USystemString; const From, Count: Integer): Integer;
var
  i, v: Integer;
begin
  v := 0;
  for i := From to From + Count - 1 do
    begin
      if (i < 1) or (i > Length(S)) or (not NLP_Is_Digit_(S[i])) then
          Exit(-1);
      v := v * 10 + NLP_Digit_Value_(S[i]);
    end;
  Result := v;
end;

// Split on '-'.  Returns False on anything that is not digits and separators.
function Date_Parts_(const S: USystemString; out Y, M, D, Count: Integer): Boolean;
var
  i, v, n: Integer;
  Ok: Boolean;
  C: USystemChar;
begin
  Result := False;
  Y := 0; M := 0; D := 0; n := 0;
  v := 0; Ok := False;
  for i := 1 to Length(S) + 1 do
    begin
      if i <= Length(S) then
          C := S[i]
      else
          C := '-';
      if (C = '-') or (C = '/') then
        begin
          if not Ok then
            begin
              // Only a leading empty group is legal: '--11-30'.
              if n > 0 then
                  Exit(False);
            end
          else
            begin
              case n of
                0: Y := v;
                1: M := v;
                2: D := v;
              else
                Exit(False);
              end;
              Inc(n);
              v := 0;
              Ok := False;
            end;
        end
      else if NLP_Is_Digit_(C) then
        begin
          v := v * 10 + NLP_Digit_Value_(C);
          Ok := True;
        end
      else
          Exit(False);
    end;
  Count := n;
  Result := n > 0;
end;

function Days_In_Month_(const Year, Month: Integer): Integer;
begin
  case Month of
    1, 3, 5, 7, 8, 10, 12: Result := 31;
    4, 6, 9, 11: Result := 30;
    2:
      begin
        if Year = 0 then
            Result := 29   // unknown year: 02-29 stays legal
        else if (Year mod 4 = 0) and ((Year mod 100 <> 0) or (Year mod 400 = 0)) then
            Result := 29
        else
            Result := 28;
      end;
  else
    Result := 0;
  end;
end;

function NLP_Date_Real_(const Norm: USystemString; out Reason: string): Boolean;
var
  Y, M, D, n, Mon, Day_: Integer;
  Y_Missing: Boolean;
  Date_: USystemString;
  i: Integer;
begin
  Reason := '';
  Result := False;
  // A date that carries its time - '2026-11-30 09:12' - is still a date: only
  // the day part is checked here.
  Date_ := Norm;
  for i := 1 to Length(Date_) do
    if (Date_[i] = ' ') or (Date_[i] = 'T') or (Ord(Date_[i]) = 9) then
      begin
        Date_ := Copy(Date_, 1, i - 1);
        Break;
      end;
  if Length(Date_) < 4 then
    begin
      Reason := 'too short';
      Exit;
    end;
  Y_Missing := (Length(Date_) >= 2) and (Date_[1] = '-') and (Date_[2] = '-');
  if Y_Missing then
    begin
      if not Date_Parts_(Copy(Date_, 3, MaxInt), Y, M, D, n) then
        begin
          Reason := 'not a date';
          Exit;
        end;
      // With no year, the first group is the month, not the year.
      if n <> 2 then
        begin
          Reason := 'not a month-day';
          Exit;
        end;
      Mon := Y;
      Day_ := M;
      if (Mon < 1) or (Mon > 12) then
        begin
          Reason := 'month ' + IntToStr(Mon) + ' out of range';
          Exit;
        end;
      if (Day_ < 1) or (Day_ > Days_In_Month_(0, Mon)) then
        begin
          Reason := '日期不存在：' + IntToStr(Mon) + ' 月没有 ' + IntToStr(Day_) + ' 日';
          Exit;
        end;
      Result := True;
      Exit;
    end;
  if not Date_Parts_(Date_, Y, M, D, n) then
    begin
      Reason := 'not a date';
      Exit;
    end;
  if n = 1 then
    begin
      Reason := 'only a number';
      Exit;
    end;
  // Two groups is the 'YYYY-MM' shape: no day to check.
  if (M < 1) or (M > 12) then
    begin
      Reason := 'month ' + IntToStr(M) + ' out of range';
      Exit;
    end;
  if n = 2 then
    begin
      Result := True;
      Exit;
    end;
  if (Y < 1000) or (Y > 2999) then
    begin
      Reason := 'year ' + IntToStr(Y) + ' out of range';
      Exit;
    end;
  if (D < 1) or (D > Days_In_Month_(Y, M)) then
    begin
      Reason := '日期不存在：' + IntToStr(M) + ' 月没有 ' + IntToStr(D) + ' 日';
      Exit;
    end;
  Result := True;
end;

function NLP_ID_Checksum_(const Norm: USystemString): Boolean;
const
  W: array[0..16] of Integer = (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2);
  M: array[0..10] of USystemChar = ('1', '0', 'X', '9', '8', '7', '6', '5', '4', '3', '2');
var
  i, sum, d, Want: Integer;
begin
  Result := False;
  if Length(Norm) <> 18 then
      Exit;
  sum := 0;
  for i := 1 to 17 do
    begin
      d := NLP_Digit_Value_(Norm[i]);
      if d < 0 then
          Exit;
      sum := sum + d * W[i - 1];
    end;
  Want := sum mod 11;           // index into M
  if NLP_Is_Digit_(Norm[18]) then
      d := NLP_Digit_Value_(Norm[18])
  else if (Norm[18] = 'X') or (Norm[18] = 'x') then
      d := 10
  else
      Exit;
  Result := (M[Want] = 'X') and (d = 10) or (M[Want] <> 'X') and (d = Ord(M[Want]) - Ord('0'));
end;

function NLP_Validate_(var C: TNLP_Candidate; out Reason: string): Boolean;
var
  i, v: Integer;
  P: Integer;
begin
  Reason := '';
  Result := True;
  case C.Kind of
    vkDate:
      if not NLP_Date_Real_(C.Norm, Reason) then
        begin
          Reason := '日期不可信：' + Reason;
          Result := False;
        end;
    vkTime:
      begin
        P := Pos(':', string(C.Norm));
        if P > 1 then
          begin
            v := Digits_To_Int_(C.Norm, 1, P - 1);
            if (v < 0) or (v > 23) then
              begin
                Reason := 'hour out of range';
                Result := False;
              end
            else
              begin
                v := Digits_To_Int_(C.Norm, P + 1, 2);
                if (v < 0) or (v > 59) then
                  begin
                    Reason := 'minute out of range';
                    Result := False;
                  end;
              end;
          end;
      end;
    vkPhone:
      if (Length(C.Norm) <> 11) or (C.Norm[1] <> '1') or
         (NLP_Digit_Value_(C.Norm[2]) < 3) or (NLP_Digit_Value_(C.Norm[2]) > 9) then
        begin
          Reason := '手机号须为 11 位、以 1[3-9] 开头';
          Result := False;
        end;
    vkID:
      if not NLP_ID_Checksum_(C.Norm) then
        begin
          Reason := 'id checksum failed';
          Result := False;
        end;
    vkAmount, vkPercent, vkQuantity:
      if Abs(C.Number) > 1.0E13 then
        begin
          Reason := 'number out of sane range';
          Result := False;
        end;
    vkRange:
      if C.Number2 <> 0 then
        begin
          if C.Number > C.Number2 then
            begin
              Reason := '区间下界大于上界';
              Result := False;
            end;
        end;
    vkDuration:
      if (C.Number <= 0) and (C.Number2 <= 0) then
        begin
          Reason := 'duration must be positive';
          Result := False;
        end;
  end;
  // A code that is nothing but digits is a number that lost its label.
  if Result and (C.Kind = vkCode) then
    begin
      v := 0;
      for i := 1 to Length(C.Norm) do
        if NLP_Is_Digit_(C.Norm[i]) then
            Inc(v);
      if (v = Length(C.Norm)) and (Length(C.Norm) > 0) then
        begin
          Reason := 'all digits: a number, not a code';
          Result := False;
        end;
    end;
end;

{ -------------------------------------------------------------------------- }
{ Resolver                                                                    }
{ -------------------------------------------------------------------------- }

function NLP_Policy_(const Require_Alignment, Prefer_Longer,
  Prefer_Higher_Score, Validate: Boolean): TNLP_ResolvePolicy;
begin
  Result.Require_Alignment := Require_Alignment;
  Result.Prefer_Longer := Prefer_Longer;
  Result.Prefer_Higher_Score := Prefer_Higher_Score;
  Result.Validate := Validate;
end;

function NLP_Default_Policy_: TNLP_ResolvePolicy;
begin
  Result := NLP_Policy_(True, True, True, True);
end;

// Insertion sort by the policy's priority, so the best reading is offered
// first and everything it covers is the thing that loses.
procedure Rank_Cands_(var Items: TNLP_CandArray; const Policy: TNLP_ResolvePolicy);
var
  i, j: Integer;
  T: TNLP_Candidate;
  Better: Boolean;
begin
  for i := 1 to High(Items) do
    begin
      T := Items[i];
      j := i - 1;
      while j >= 0 do
        begin
          Better := False;
          if Policy.Prefer_Longer then
            begin
              if Items[j].Len_ < T.Len_ then
                  Better := True
              else if (Items[j].Len_ = T.Len_) and Policy.Prefer_Higher_Score and
                      (Items[j].Score < T.Score) then
                  Better := True;
            end
          else if Policy.Prefer_Higher_Score and (Items[j].Score < T.Score) then
              Better := True;
          if not Better then
              Break;
          Items[j + 1] := Items[j];
          Dec(j);
        end;
      Items[j + 1] := T;
    end;
end;

function Overlaps_Kept_(const Kept: TNLP_CandArray; const Start_, Len_: Integer;
  out Foe: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  Foe := '';
  for i := 0 to High(Kept) do
    if (Start_ < Kept[i].Start_ + Kept[i].Len_) and
       (Kept[i].Start_ < Start_ + Len_) then
      begin
        Foe := string(Kept[i].Tag) + ' @' + IntToStr(Kept[i].Start_) + '+' + IntToStr(Kept[i].Len_);
        Exit(True);
      end;
end;

function NLP_Resolve_(const S: USystemString; const Tokens: TNLP_TokenArray;
  const Input: TNLP_CandArray; const Policy: TNLP_ResolvePolicy;
  out Kept: TNLP_CandArray; out Dropped: TNLP_RejectArray): Integer;
var
  i: Integer;
  Order: TNLP_CandArray;
  C: TNLP_Candidate;
  Why, Foe: string;
  Ok_: Boolean;
begin
  SetLength(Kept, 0);
  SetLength(Dropped, 0);
  Order := Copy(Input, 0, Length(Input));
  Rank_Cands_(Order, Policy);
  for i := 0 to High(Order) do
    begin
      C := Order[i];
      Ok_ := True;
      Why := '';
      if Policy.Validate and (not NLP_Validate_(C, Why)) then
          Ok_ := False
      else if Policy.Require_Alignment and
              (not NLP_Span_Boundary_Ok_(S, C.Start_, C.Len_)) then
        begin
          Ok_ := False;
          Why := '跨词或数字边界，前半句被切开';
        end
      else if Overlaps_Kept_(Kept, C.Start_, C.Len_, Foe) then
        begin
          Ok_ := False;
          Why := '与前一个命中重叠，被「' + Foe + '」覆盖';
        end;
      if Ok_ then
        begin
          SetLength(Kept, Length(Kept) + 1);
          Kept[High(Kept)] := C;
        end
      else
        begin
          SetLength(Dropped, Length(Dropped) + 1);
          Dropped[High(Dropped)].Start_ := C.Start_;
          Dropped[High(Dropped)].Len_ := C.Len_;
          Dropped[High(Dropped)].Tag := C.Tag;
          Dropped[High(Dropped)].Raw := C.Raw;
          Dropped[High(Dropped)].Reason := Why;
        end;
    end;
  NLP_Sort_Cands_(Kept);
  Result := Length(Kept);
end;

function NLP_Parse_Robust_(const S: USystemString; const Kinds: TNLP_AtomKindSet;
  const D: TNLPDict; const Policy: TNLP_ResolvePolicy;
  out Kept: TNLP_CandArray; out Dropped: TNLP_RejectArray): Integer;
var
  Tokens: TNLP_TokenArray;
  All: TNLP_CandArray;
  B: TNLP_CandArray;
  i: Integer;
begin
  Tokens := NLP_Tokenize_(S);
  All := NLP_Match_Atoms_(S, Kinds, 0);
  if D <> nil then
    begin
      B := NLP_Match_Dict_(S, D, 0);
      for i := 0 to High(B) do
        begin
          SetLength(All, Length(All) + 1);
          All[High(All)] := B[i];
        end;
    end;
  Result := NLP_Resolve_(S, Tokens, All, Policy, Kept, Dropped);
end;

end.
