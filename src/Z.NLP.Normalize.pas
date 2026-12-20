unit Z.NLP.Normalize;

{
  Text normalisation for chat and OCR input.

  What this unit is for: text that arrives from a chat window, a copied cell or
  an OCR pass is not the text the author typed.  It carries full width digits
  and letters, stray spaces, ASCII punctuation in the middle of a Chinese
  sentence, doubled commas, "块钱" next to "元", phone numbers written as
  138 0013 8000, and thousands separators inside order ids.  Every downstream
  step - extraction, tagging, matching, dedup - pays for that noise twice: once
  when it fails to match, and once when nobody can tell whether the input or
  the model was wrong.

  The unit is deliberately rule based and deliberately boring: six named
  rules, applied in a fixed order, each a pure function of the text.  A rule
  that cannot be defended is worse than no rule, because it silently rewrites
  text a human considered correct, so every rule here only touches a shape it
  can name:

    width   full width ASCII (U+FF01..U+FF5E) and U+3000 -> ASCII / space
    space   collapse runs, trim, drop spaces between two CJK characters
    punct   ASCII , . ! ? : ; ( ) between CJK -> full width; "..." -> "..."
    repeat  doubled punctuation -> one; a run of "..." -> "..." (two chars)
    unit    "块钱" / "人民币" -> "元"; drop currency signs; 1,234 -> 1234
    group   an 11 digit mobile written 3-4-4 -> one run of digits

  What it will not do: it never guesses a word.  No typo dictionary, no
  reordering, no sentence rewriting.  A corrector that changes words needs a
  model and an evaluation; this unit only removes shapes that have exactly one
  correct reading.

  Normalize_ is idempotent by construction: the output of every rule is a fixed
  point of that rule, and the rules do not undo each other (unit runs after
  punct, group runs last).
}

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine;

type
  // Rule order is the order Normalize_ applies them in; RuleName_ returns the
  // lower case tag the desks print.
  TNLP_NormRule = (nrWidth, nrSpace, nrPunct, nrRepeat, nrUnit, nrGroup);

  TNLP_Normalizer = class(TCore_Object_Intermediate)
  private
    FActive: set of TNLP_NormRule;
    function ApplyOne_(const Text_: USystemString; const Rule_: TNLP_NormRule): USystemString;
  public
    constructor Create;
    destructor Destroy; override;
    // All six rules on; that is what every caller wants unless it is measuring
    // a single rule.
    procedure Reset_;
    procedure Clear_;
    procedure Enable_(const Rule_: TNLP_NormRule; const Value_: Boolean = True);
    function Enabled_(const Rule_: TNLP_NormRule): Boolean;
    function RuleCount_: Integer;
    function RuleName_(const Index: Integer): USystemString;
    // Index follows TNLP_NormRule; used by the desk to attribute a change to a
    // rule instead of printing a diff nobody can read.
    function ApplyRule_(const Text_: USystemString; const Index: Integer): USystemString;
    function Normalize_(const Text_: USystemString): USystemString;
  end;

// One shot helper: all rules, no object.
function NLP_Normalize_(const Text_: USystemString): USystemString;
function NLP_IsCJK_(const Code_: Integer): Boolean;
function NLP_IsCJKPunct_(const Code_: Integer): Boolean;
// Levenshtein distance on UTF-16 code units; used to report how much noise a
// line carried before and after cleaning.
function NLP_TextDistance_(const A, B: USystemString): Integer;

implementation

const
  C_FULL_BASE = $FF01;   // '!'
  C_FULL_END = $FF5E;    // '~'
  C_FULL_SHIFT = $FEE0;  // '!' full width minus ASCII '!'
  C_IDEO_SPACE = $3000;
  C_NBSP = $00A0;
  C_ELLIPSIS = $2026;

function NLP_IsCJK_(const Code_: Integer): Boolean;
begin
  Result := ((Code_ >= $4E00) and (Code_ <= $9FFF)) or
    ((Code_ >= $3400) and (Code_ <= $4DBF)) or
    ((Code_ >= $F900) and (Code_ <= $FAFF));
end;

function NLP_IsCJKPunct_(const Code_: Integer): Boolean;
begin
  case Code_ of
    $3001, $3002, $FF0C, $FF0E, $FF01, $FF1F, $FF1A, $FF1B,
    $FF08, $FF09, $2018, $2019, $201C, $201D, $300A, $300B,
    $3010, $3011, $2026, $2014, $FF5E, $FF0D, $3000:
      Result := True;
    else
      Result := False;
  end;
end;

function IsASCIIDigit_(const Code_: Integer): Boolean;
begin
  Result := (Code_ >= Ord('0')) and (Code_ <= Ord('9'));
end;

function IsASCIILetter_(const Code_: Integer): Boolean;
begin
  Result := ((Code_ >= Ord('a')) and (Code_ <= Ord('z'))) or
    ((Code_ >= Ord('A')) and (Code_ <= Ord('Z')));
end;

function Repeatable_(const Code_: Integer): Boolean;
begin
  case Code_ of
    Ord('.'), Ord(','), Ord('!'), Ord('?'), Ord(';'), Ord(':'),
    $FF0C, $3002, $FF01, $FF1F, $FF1B, $FF1A, $3001, $2026:
      Result := True;
    else
      Result := False;
  end;
end;

// One class per punctuation mark, so that a run of "？" followed by "?"
// collapses as one mark instead of surviving as two.  Zero means "not a mark
// that repeats".
function PunctClass_(const Code_: Integer): Integer;
begin
  case Code_ of
    Ord('.'), $3002: Result := 1;
    Ord('?'), $FF1F: Result := 2;
    Ord('!'), $FF01: Result := 3;
    Ord(','), $FF0C: Result := 4;
    Ord(';'), $FF1B: Result := 5;
    Ord(':'), $FF1A: Result := 6;
    $3001: Result := 7;
    $2026: Result := 8;
    else
      Result := 0;
  end;
end;

function ReplaceAll_(const Text_, Old_, New_: USystemString): USystemString;
var
  p: Integer;
begin
  Result := Text_;
  if (Old_ = '') or (Length(Old_) > Length(Result)) then
      Exit;
  p := 1;
  while p <= Length(Result) - Length(Old_) + 1 do
    if Copy(Result, p, Length(Old_)) = Old_ then
      begin
        Result := Copy(Result, 1, p - 1) + New_ + Copy(Result, p + Length(Old_),
          Length(Result) - (p + Length(Old_) - 1));
        Inc(p, Length(New_));
      end
    else
      Inc(p);
end;

// Which full width characters fold to ASCII.  Not the whole FF01..FF5E block:
// the full width forms of , . ! ? : ; ( ) are Chinese punctuation, not a
// display variant, and folding them to ASCII loses the sentence structure the
// punct rule is supposed to restore.  Measured on the 509 desk: folding FF0C
// turned "，，" into ",," and the run then collapsed to a comma that no longer
// matched the Chinese one.
function FoldableWidth_(const Code_: Integer): Boolean;
begin
  Result := ((Code_ >= $FF10) and (Code_ <= $FF19)) or   // digits
    ((Code_ >= $FF21) and (Code_ <= $FF3A)) or          // A-Z
    ((Code_ >= $FF41) and (Code_ <= $FF5A)) or          // a-z
    (Code_ = $FF20) or (Code_ = $FF03) or (Code_ = $FF04) or
    (Code_ = $FF05) or (Code_ = $FF06) or (Code_ = $FF0A) or
    (Code_ = $FF0B) or (Code_ = $FF0D) or (Code_ = $FF0F) or
    (Code_ = $FF1D) or (Code_ = $FF3F) or (Code_ = $FF5C);
end;

function Width_(const Text_: USystemString): USystemString;
var
  i, cp: Integer;
  c: WideChar;
begin
  Result := '';
  for i := 1 to Length(Text_) do
    begin
      c := Text_[i];
      cp := Ord(c);
      if FoldableWidth_(cp) then
          Result := Result + WideChar(Word(cp - C_FULL_SHIFT))
      else if (cp = C_IDEO_SPACE) or (cp = C_NBSP) then
          Result := Result + ' '
      else
          Result := Result + c;
    end;
end;

function Space_(const Text_: USystemString): USystemString;
var
  i, left, right: Integer;
  tmp, out_: USystemString;
  c: WideChar;
begin
  // Pass 1: one space for any run, tabs count as spaces.
  tmp := '';
  for i := 1 to Length(Text_) do
    begin
      c := Text_[i];
      if (Ord(c) = 32) or (Ord(c) = 9) then
        begin
          if (Length(tmp) = 0) or (tmp[Length(tmp)] <> ' ') then
              tmp := tmp + ' ';
        end
      else
          tmp := tmp + c;
    end;
  // Trim both ends.
  while (Length(tmp) > 0) and (tmp[1] = ' ') do
      tmp := Copy(tmp, 2, Length(tmp) - 1);
  while (Length(tmp) > 0) and (tmp[Length(tmp)] = ' ') do
      tmp := Copy(tmp, 1, Length(tmp) - 1);

  // Pass 2: a space between two CJK characters or CJK punctuation is not a
  // word boundary, it is a copy artefact.  Digit next to a Chinese word keeps
  // its space, because "电话 13800138000" is how a ticket writes it.
  out_ := '';
  for i := 1 to Length(tmp) do
    begin
      if tmp[i] = ' ' then
        begin
          left := 0;
          right := 0;
          if i > 1 then
              left := Ord(tmp[i - 1]);
          if i < Length(tmp) then
              right := Ord(tmp[i + 1]);
          if (NLP_IsCJK_(left) or NLP_IsCJKPunct_(left)) and
             (NLP_IsCJK_(right) or NLP_IsCJKPunct_(right)) then
              Continue;
        end;
      out_ := out_ + tmp[i];
    end;
  Result := out_;
end;

function Punct_(const Text_: USystemString): USystemString;
var
  i, prev, nxt, cp: Integer;
  mapped: WideChar;
begin
  Result := '';
  i := 1;
  while i <= Length(Text_) do
    begin
      // Three ASCII dots read as one Chinese ellipsis, anywhere.
      if (Text_[i] = '.') and (i + 2 <= Length(Text_)) and
         (Text_[i + 1] = '.') and (Text_[i + 2] = '.') then
        begin
          Result := Result + WideChar(Word(C_ELLIPSIS));
          Inc(i, 3);
          Continue;
        end;
      cp := Ord(Text_[i]);
      prev := 0;
      nxt := 0;
      if i > 1 then
          prev := Ord(Text_[i - 1]);
      if i < Length(Text_) then
          nxt := Ord(Text_[i + 1]);
      mapped := #0;
      // A stop at the very end of the text after a digit is a sentence stop:
      // "15:00." from a chat copy is "15:00。", not a decimal point.
      if (cp = Ord('.')) and (i = Length(Text_)) and
         (IsASCIIDigit_(prev) or NLP_IsCJK_(prev)) then
          mapped := WideChar(Word($3002))
      else if (NLP_IsCJK_(prev) or NLP_IsCJKPunct_(prev) or NLP_IsCJK_(nxt) or
        NLP_IsCJKPunct_(nxt)) then
        case cp of
          Ord(','): mapped := WideChar(Word($FF0C));
          Ord('.'): mapped := WideChar(Word($3002));
          Ord('!'): mapped := WideChar(Word($FF01));
          Ord('?'): mapped := WideChar(Word($FF1F));
          Ord(':'): mapped := WideChar(Word($FF1A));
          Ord(';'): mapped := WideChar(Word($FF1B));
          Ord('('): mapped := WideChar(Word($FF08));
          Ord(')'): mapped := WideChar(Word($FF09));
        end;
      if mapped <> #0 then
          Result := Result + mapped
      else
          Result := Result + Text_[i];
      Inc(i);
    end;
end;

function Repeat_(const Text_: USystemString): USystemString;
var
  i, run, cls, nextCls: Integer;
begin
  Result := '';
  i := 1;
  while i <= Length(Text_) do
    begin
      cls := PunctClass_(Ord(Text_[i]));
      run := 1;
      if cls <> 0 then
        begin
          while (i + run <= Length(Text_)) do
            begin
              nextCls := PunctClass_(Ord(Text_[i + run]));
              if nextCls <> cls then
                  Break;
              Inc(run);
            end;
        end;
      if (cls <> 0) and (run >= 2) then
        begin
          if cls = 8 then
              Result := Result + WideChar(Word(C_ELLIPSIS)) + WideChar(Word(C_ELLIPSIS))
          else
              Result := Result + Text_[i];
        end
      else if cls = 0 then
        begin
          // Keep a run of characters that are not punctuation: "AAAA" in an
          // order id is data, not noise.
          while (i + run <= Length(Text_)) and (Ord(Text_[i + run]) = Ord(Text_[i])) do
              Inc(run);
          Result := Result + Copy(Text_, i, run);
        end
      else
          Result := Result + Text_[i];
      Inc(i, run);
    end;
end;

function UC_(const Codes: array of Integer): USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Codes) do
      Result := Result + WideChar(Word(Codes[i]));
end;

function Unit_(const Text_: USystemString): USystemString;
var
  i, cp: Integer;
  s: USystemString;
  c: WideChar;
  yuan, kuaiqian, rmb, zheng: USystemString;
begin
  // Chinese literals are written as code points: this unit is compiled by FPC
  // as well, and a UTF-8 literal would be read in the system code page.
  yuan := UC_([$5143]);                    // yuan (U+5143, not U+5145 which is chong)
  kuaiqian := UC_([$5757, $94B1]);         // "kuai qian"
  rmb := UC_([$4E38, $6C11, $5E63]);       // "ren min bi"
  zheng := UC_([$6574]);                   // "zheng"
  s := ReplaceAll_(Text_, kuaiqian, yuan);
  s := ReplaceAll_(s, rmb, yuan);
  s := ReplaceAll_(s, yuan + zheng, yuan);
  Result := '';
  i := 1;
  while i <= Length(s) do
    begin
      c := s[i];
      cp := Ord(c);
      // Currency signs carry no information once the amount is in 元.
      if (cp = $00A5) or (cp = $FFE5) then
        begin
          Inc(i);
          Continue;
        end;
      // 1,234 -> 1234 only between digits, so a list "a,b" is left alone.
      if (cp = Ord(',')) and (i > 1) and (i < Length(s)) and
         IsASCIIDigit_(Ord(s[i - 1])) and IsASCIIDigit_(Ord(s[i + 1])) then
        begin
          Inc(i);
          Continue;
        end;
      Result := Result + c;
      Inc(i);
    end;
end;

function Group_(const Text_: USystemString): USystemString;
var
  i, n: Integer;
  sep: WideChar;
  allDigits: Boolean;
begin
  Result := '';
  i := 1;
  while i <= Length(Text_) do
    begin
      // An 11 digit mobile written as 3 4 4 with a single separator.
      if (Text_[i] = '1') and (i + 12 <= Length(Text_)) then
        begin
          allDigits := True;
          for n := 0 to 2 do
              if not IsASCIIDigit_(Ord(Text_[i + n])) then
                  allDigits := False;
          sep := Text_[i + 3];
          if allDigits and ((sep = ' ') or (sep = '-')) then
            begin
              for n := 4 to 7 do
                  if not IsASCIIDigit_(Ord(Text_[i + n])) then
                      allDigits := False;
              if allDigits and (Text_[i + 8] = sep) then
                begin
                  for n := 9 to 12 do
                      if not IsASCIIDigit_(Ord(Text_[i + n])) then
                          allDigits := False;
                  if allDigits then
                    begin
                      for n := 0 to 12 do
                          if IsASCIIDigit_(Ord(Text_[i + n])) then
                              Result := Result + Text_[i + n];
                      Inc(i, 13);
                      Continue;
                    end;
                end;
            end;
        end;
      Result := Result + Text_[i];
      Inc(i);
    end;
end;

function NLP_TextDistance_(const A, B: USystemString): Integer;
var
  i, j, n, m: Integer;
  prevRow, curRow: array of Integer;
  cost, v: Integer;
  c1, c2: WideChar;
begin
  n := Length(A);
  m := Length(B);
  if n = 0 then
      Exit(m);
  if m = 0 then
      Exit(n);
  SetLength(prevRow, m + 1);
  SetLength(curRow, m + 1);
  for j := 0 to m do
      prevRow[j] := j;
  for i := 1 to n do
    begin
      curRow[0] := i;
      c1 := A[i];
      for j := 1 to m do
        begin
          c2 := B[j];
          if c1 = c2 then
              cost := 0
          else
              cost := 1;
          v := prevRow[j - 1] + cost;
          if prevRow[j] + 1 < v then
              v := prevRow[j] + 1;
          if curRow[j - 1] + 1 < v then
              v := curRow[j - 1] + 1;
          curRow[j] := v;
        end;
      for j := 0 to m do
          prevRow[j] := curRow[j];
    end;
  Result := prevRow[m];
end;

constructor TNLP_Normalizer.Create;
begin
  inherited Create;
  Reset_;
end;

destructor TNLP_Normalizer.Destroy;
begin
  inherited Destroy;
end;

procedure TNLP_Normalizer.Reset_;
begin
  FActive := [nrWidth, nrSpace, nrPunct, nrRepeat, nrUnit, nrGroup];
end;

procedure TNLP_Normalizer.Clear_;
begin
  FActive := [];
end;

procedure TNLP_Normalizer.Enable_(const Rule_: TNLP_NormRule; const Value_: Boolean);
begin
  if Value_ then
      Include(FActive, Rule_)
  else
      Exclude(FActive, Rule_);
end;

function TNLP_Normalizer.Enabled_(const Rule_: TNLP_NormRule): Boolean;
begin
  Result := Rule_ in FActive;
end;

function TNLP_Normalizer.RuleCount_: Integer;
begin
  Result := Ord(High(TNLP_NormRule)) + 1;
end;

function TNLP_Normalizer.RuleName_(const Index: Integer): USystemString;
begin
  case TNLP_NormRule(Index) of
    nrWidth: Result := 'width';
    nrSpace: Result := 'space';
    nrPunct: Result := 'punct';
    nrRepeat: Result := 'repeat';
    nrUnit: Result := 'unit';
    nrGroup: Result := 'group';
    else
      Result := 'unknown';
  end;
end;

function TNLP_Normalizer.ApplyOne_(const Text_: USystemString;
  const Rule_: TNLP_NormRule): USystemString;
begin
  case Rule_ of
    nrWidth: Result := Width_(Text_);
    nrSpace: Result := Space_(Text_);
    nrPunct: Result := Punct_(Text_);
    nrRepeat: Result := Repeat_(Text_);
    nrUnit: Result := Unit_(Text_);
    nrGroup: Result := Group_(Text_);
    else
      Result := Text_;
  end;
end;

function TNLP_Normalizer.ApplyRule_(const Text_: USystemString;
  const Index: Integer): USystemString;
begin
  if (Index < 0) or (Index > Ord(High(TNLP_NormRule))) then
      Exit(Text_);
  Result := ApplyOne_(Text_, TNLP_NormRule(Index));
end;

function TNLP_Normalizer.Normalize_(const Text_: USystemString): USystemString;
var
  r: TNLP_NormRule;
begin
  Result := Text_;
  for r := Low(TNLP_NormRule) to High(TNLP_NormRule) do
    if r in FActive then
        Result := ApplyOne_(Result, r);
end;

function NLP_Normalize_(const Text_: USystemString): USystemString;
var
  n: TNLP_Normalizer;
begin
  n := TNLP_Normalizer.Create;
  try
    Result := n.Normalize_(Text_);
  finally
    FreeAndNil(n);
  end;
end;

end.
