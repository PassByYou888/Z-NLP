{ ******************************************************************************
  * Z.NLP.Parse.Induce - learn a pattern from a handful of examples
  *
  * Most people cannot write a pattern, but they can point at three lines and
  * say "this is the number I want".  This unit turns that into a pattern:
  *
  *   1. locate the wanted value in every example
  *   2. take the literal context on both sides, keep only what all examples share
  *   3. pick the narrowest slot class that still covers every example
  *   4. verify against the examples *and* against negatives, and refuse to hand
  *      back a pattern that fails
  *
  * Step 4 is the whole point: an induced pattern that quietly mismatches is
  * worse than no pattern at all, so the result always carries its coverage and
  * a failure explains itself instead of guessing.
  *
  * The idea is the one behind Duckling's corpus tests and spaCy's EntityRuler
  * examples: examples are cheap, and a generated rule is trusted only after it
  * is checked against text it was not built from.
  ****************************************************************************** }
unit Z.NLP.Parse.Induce;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Parse.Core, Z.NLP.Parse.Atom, Z.NLP.Parse.Pattern, Z.NLP.Parse.Match;

type
  TNLP_Example = record
    Text: USystemString;
    // The piece the user wants this field to hold.
    Value: USystemString;
  end;
  TNLP_ExampleArray = array of TNLP_Example;

  TNLP_Induced = record
    Ok: Boolean;
    Error: USystemString;
    // Ready for TNLP_Pattern.Create_.
    Pattern: USystemString;
    // Which slot won: '%amount', '[\h]{2,4}', ...
    Slot: USystemString;
    Left_Ctx: USystemString;
    Right_Ctx: USystemString;
    Positives: Integer;
    Positives_Hit: Integer;
    // A negative is a text where the pattern must not fire at all.
    Negatives: Integer;
    Negatives_Hit: Integer;
    // 0 = literal context kept, 1 = context dropped, 2 = narrowed further.
    // Higher is a weaker but still verified pattern.
    Level: Integer;
  end;

// Context_Chars limits how much literal text is kept on each side.
function NLP_Induce_(const Examples: TNLP_ExampleArray;
  const Negatives: TNLP_ExampleArray; const Context_Chars: Integer = 12): TNLP_Induced;

// Escape the pattern syntax so literal text can be pasted into a pattern.
function NLP_Pattern_Escape_(const S: USystemString): USystemString;

// The slot classes an induced pattern may use, narrowest first, for a value.
function NLP_Induce_Slots_(const Value: USystemString): TListPascalString;

implementation

uses Math;

const
  FIELD = 'V';

function NLP_Pattern_Escape_(const S: USystemString): USystemString;
var
  i, v: Integer;
  C: USystemChar;
begin
  Result := '';
  for i := 1 to Length(S) do
    begin
      C := S[i];
      v := Ord(C);
      // '.' '<' '>' are not syntax (see Z.NLP.Parse.Pattern), so they stay bare.
      if (v >= 32) and (v < 127) and
         ((v = 40) or (v = 41) or (v = 91) or (v = 93) or (v = 124) or
          (v = 42) or (v = 43) or (v = 63) or (v = 123) or (v = 125) or
          (v = 92) or (v = 37) or (v = 94) or (v = 36)) then
          Result := Result + '\' + C
      else
          Result := Result + C;
    end;
end;

function Is_Digits_(const S: USystemString): Boolean;
var
  i: Integer;
begin
  Result := Length(S) > 0;
  for i := 1 to Length(S) do
      if not NLP_Is_Digit_(S[i]) then
          Exit(False);
end;

function Is_Han_Only_(const S: USystemString): Boolean;
var
  i: Integer;
begin
  Result := Length(S) > 0;
  for i := 1 to Length(S) do
      if not NLP_Is_Han_(S[i]) then
          Exit(False);
end;

function Is_Word_Only_(const S: USystemString): Boolean;
var
  i: Integer;
begin
  Result := Length(S) > 0;
  for i := 1 to Length(S) do
      if not (NLP_Is_Latin_(S[i]) or NLP_Is_Digit_(S[i]) or (S[i] = '_')) then
          Exit(False);
end;

function Has_Letter_(const S: USystemString): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 1 to Length(S) do
      if NLP_Is_Latin_(S[i]) then
          Exit(True);
end;

// Letters and digits only: how much of the value is "code like".
function Word_Char_Count_(const S: USystemString): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 1 to Length(S) do
      if NLP_Is_Latin_(S[i]) or NLP_Is_Digit_(S[i]) then
          Inc(Result);
end;

procedure Add_Once_(const S: USystemString; const L: TListPascalString);
var
  P: TPascalString;
begin
  P := S;
  if L.IndexOf(P) < 0 then
      L.Add(P);
end;

// Candidate slots for one value, narrowest first.  Nothing here is trusted:
// every candidate is checked against all examples before it can win.
function NLP_Induce_Slots_(const Value: USystemString): TListPascalString;
var
  V: USystemString;
  n: Integer;
begin
  Result := TListPascalString.Create;
  V := NLP_Trim_(Value);
  if V = '' then
      Exit;
  n := Length(V);
  if (Pos(USystemString('@'), V) > 0) and (Pos(USystemString('.'), V) > 0) then
      Add_Once_('%email', Result);
  if (Pos(USystemString('://'), V) > 0) or (Pos(USystemString('www.'), V) = 1) then
      Add_Once_('%url', Result);
  if (n >= 8) and ((Pos(USystemString('-'), V) > 0) or (Pos(USystemString('/'), V) > 0)) then
      Add_Once_('%date', Result);
  if (n <= 8) and (Pos(USystemString(':'), V) > 0) then
      Add_Once_('%time', Result);
  if (Pos(USystemString('元'), V) > 0) or (Pos(USystemString('¥'), V) > 0) or
     (Pos(USystemString('￥'), V) > 0) then
      Add_Once_('%amount', Result);
  if (n = 11) and (V[1] = '1') and Is_Digits_(V) then
      Add_Once_('%phone', Result);
  if (n = 18) and Is_Digits_(Copy(V, 1, 17)) then
      Add_Once_('%id', Result);
  if (n >= 8) and (n <= 20) and Has_Letter_(V) and (Word_Char_Count_(V) >= n - 2) then
      Add_Once_('%order', Result);
  if Is_Digits_(V) then
    begin
      if n <= 9 then
          Add_Once_('%int', Result)
      else
          Add_Once_('%num', Result);
    end;
  if (Pos(USystemString('.'), V) > 0) and (Word_Char_Count_(V) = n - 1) then
      Add_Once_('%num', Result);
  if Is_Han_Only_(V) then
      Add_Once_('[\h]{' + IntToStr(Min(2, n)) + ',' + IntToStr(n) + '}', Result);
  if Is_Word_Only_(V) then
    begin
      if n = 1 then
          Add_Once_('[\w]', Result)
      else
          Add_Once_('[\w]{' + IntToStr(n) + ',' + IntToStr(n) + '}', Result);
    end;
  if Has_Letter_(V) then
      Add_Once_('[\w]{2,' + IntToStr(Max(4, n + 2)) + '}', Result);
  // Last resort: a character run of the observed width.  The verifier decides.
  Add_Once_('%any{' + IntToStr(n) + ',' + IntToStr(n + 2) + '}', Result);
end;

// The longest tail of A that also ends B, and the longest head that starts
// both: the literal context every example shares.
function Common_Suffix_(const A, B: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  i := 0;
  while (i < Length(A)) and (i < Length(B)) and
        (A[Length(A) - i] = B[Length(B) - i]) do
      Inc(i);
  if i > 0 then
      Result := Copy(A, Length(A) - i + 1, i);
end;

function Common_Prefix_(const A, B: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  i := 0;
  while (i < Length(A)) and (i < Length(B)) and (A[i + 1] = B[i + 1]) do
      Inc(i);
  Result := Copy(A, 1, i);
end;

// Cut a context at the last hard separator, so '订单号：' stays together but the
// previous sentence does not leak into the pattern.  ':' is not a separator:
// it is usually the very thing that introduces the value.
function Trim_Left_Ctx_(const S: USystemString): USystemString;
var
  i, Cut: Integer;
begin
  Cut := 0;
  for i := Length(S) downto 1 do
    if (S[i] = '。') or (S[i] = '；') or (S[i] = '，') or (S[i] = ',') or
       (Ord(S[i]) = 10) or (Ord(S[i]) = 13) or (Ord(S[i]) = 9) or (S[i] = '|') then
      begin
        Cut := i;
        Break;
      end;
  if Cut > 0 then
      Result := Copy(S, Cut + 1, Length(S))
  else
      Result := S;
end;

function Trim_Right_Ctx_(const S: USystemString): USystemString;
var
  i: Integer;
begin
  Result := S;
  for i := 1 to Length(S) do
    if (S[i] = '。') or (S[i] = '；') or (S[i] = '，') or (S[i] = ',') or
       (Ord(S[i]) = 10) or (Ord(S[i]) = 13) then
      begin
        Result := Copy(S, 1, i - 1);
        Exit;
      end;
end;

// Where the value sits in the text; -1 when it is not there at all.
function Find_Value_(const Text_, Value_: USystemString): Integer;
var
  P, i: Integer;
  Compact_: USystemString;
begin
  Result := Pos(Value_, Text_);
  if Result > 0 then
      Exit;
  // Fall back to a space insensitive search: 'SMT 贴片机' vs 'SMT贴片机'.
  Compact_ := '';
  for i := 1 to Length(Text_) do
      if not NLP_Is_Space_(Text_[i]) then
          Compact_ := Compact_ + Text_[i];
  P := Pos(Value_, Compact_);
  if P > 0 then
      Result := P;   // close enough to place the context; the pattern is verified
end;

// '88.00元' -> 88 + '元'.  Trailing zeros and spaces vanish in normalisation,
// so a string compare is not enough to tell whether a capture is the value.
function Split_Num_Unit_(const S: USystemString; out Num: Double; out Unit_: USystemString): Boolean;
var
  i, Dot: Integer;
  Head, Tail: USystemString;
begin
  Result := False;
  Num := 0;
  Unit_ := '';
  Head := '';
  Tail := '';
  Dot := 0;
  i := 1;
  while i <= Length(S) do
    begin
      if NLP_Is_Digit_(S[i]) then
          Head := Head + S[i]
      else if (S[i] = '.') and (Dot = 0) then
        begin
          Dot := i;
          Head := Head + S[i];
        end
      else
          Break;
      Inc(i);
    end;
  if Head = '' then
      Exit;
  Tail := Copy(S, i, Length(S));
  // A unit is letters or currency marks; anything else means this is not a
  // number-with-unit at all.
  for i := 1 to Length(Tail) do
      if NLP_Is_Digit_(Tail[i]) then
          Exit;
  Result := TryStrToFloat(string(Head), Num);
  if Result then
      Unit_ := Tail;
end;

// Two values are the same when they agree after spaces are folded away and
// numbers are compared by value: '1234.5 元' = '1234.5元', '88.00 元' = '88元'.
function Same_Value_(const A, B: USystemString): Boolean;
var
  i: Integer;
  CA, CB: USystemString;
  NA, NB: Double;
  UA, UB: USystemString;
begin
  if A = B then
      Exit(True);
  CA := '';
  CB := '';
  for i := 1 to Length(A) do
      if not NLP_Is_Space_(A[i]) then
          CA := CA + A[i];
  for i := 1 to Length(B) do
      if not NLP_Is_Space_(B[i]) then
          CB := CB + B[i];
  if CA = CB then
      Exit(True);
  if Split_Num_Unit_(CA, NA, UA) and Split_Num_Unit_(CB, NB, UB) then
      Result := (Abs(NA - NB) < 1e-9) and (UA = UB)
  else
      Result := False;
end;

// Count the matches of Pattern_ in Text_; -1 when the pattern itself is broken.
// Has_Want reports whether one of the matches holds the wanted value.
function Run_Pattern_(const Pattern_, Text_, Want: USystemString;
  out First_Value: USystemString; out Has_Want: Boolean): Integer;
var
  Pat: TNLP_Pattern;
  Hits: TNLP_MatchArray;
  i: Integer;
  V: USystemString;
begin
  Result := 0;
  First_Value := '';
  Has_Want := False;
  Pat := TNLP_Pattern.Create_(Pattern_);
  try
    if not Pat.Ok_ then
        Exit(-1);
    Hits := nil;
    Result := Pat.Find_All_(Text_, Hits, 0);
    for i := 0 to Result - 1 do
      begin
        V := Hits[i].Value_(USystemString(FIELD));
        if V = '' then
            V := Hits[i].Main_;
        if i = 0 then
            First_Value := V;
        if (Want <> '') and Same_Value_(V, Want) then
          begin
            Has_Want := True;
            Exit;
          end;
      end;
  finally
    Pat.Free;
  end;
end;

function NLP_Induce_(const Examples: TNLP_ExampleArray;
  const Negatives: TNLP_ExampleArray; const Context_Chars: Integer): TNLP_Induced;
var
  i, k, P, L, R, Ctx: Integer;
  Lefts, Rights: array of USystemString;
  Left_Ctx, Right_Ctx, Slot: USystemString;
  Slots, Tail: TListPascalString;
  Candidate, First_Cand: USystemString;
  Hits_, Bad_Hits, Level, Min_Len, Max_Len: Integer;
  First_Value: USystemString;
  Has_Want: Boolean;
  All_Han, All_Word: Boolean;
begin
  Result := Default(TNLP_Induced);
  Result.Ok := False;
  if Length(Examples) < 2 then
    begin
      Result.Error := 'need at least 2 examples';
      Exit;
    end;

  Ctx := Context_Chars;
  if Ctx < 0 then
      Ctx := 0;
  SetLength(Lefts, Length(Examples));
  SetLength(Rights, Length(Examples));
  Min_Len := MaxInt;
  Max_Len := 0;
  All_Han := True;
  All_Word := True;
  for i := 0 to High(Examples) do
    begin
      if NLP_Trim_(Examples[i].Value) = '' then
        begin
          Result.Error := 'example ' + IntToStr(i + 1) + ' has no value';
          Exit;
        end;
      P := Find_Value_(Examples[i].Text, Examples[i].Value);
      if P <= 0 then
        begin
          Result.Error := 'example ' + IntToStr(i + 1) + ': value not in text';
          Exit;
        end;
      Min_Len := Min(Min_Len, Length(Examples[i].Value));
      Max_Len := Max(Max_Len, Length(Examples[i].Value));
      if not Is_Han_Only_(Examples[i].Value) then
          All_Han := False;
      if not Is_Word_Only_(Examples[i].Value) then
          All_Word := False;
      L := P - 1;
      if L > Ctx then
          L := Ctx;
      if L < 0 then
          L := 0;
      R := Length(Examples[i].Text) - (P + Length(Examples[i].Value) - 1);
      if R > Ctx then
          R := Ctx;
      if R < 0 then
          R := 0;
      Lefts[i] := Trim_Left_Ctx_(Copy(Examples[i].Text, P - L, L));
      Rights[i] := Trim_Right_Ctx_(Copy(Examples[i].Text, P + Length(Examples[i].Value), R));
    end;

  Left_Ctx := Lefts[0];
  Right_Ctx := Rights[0];
  for i := 1 to High(Examples) do
    begin
      Left_Ctx := Common_Suffix_(Left_Ctx, Lefts[i]);
      Right_Ctx := Common_Prefix_(Right_Ctx, Rights[i]);
    end;

  Slots := NLP_Induce_Slots_(Examples[0].Value);
  try
    // A shape seen in one example may not cover the others: widen the classes
    // to the real length range.  They are tried before the bare character runs,
    // because '[\h]' says something about the value while '%any' says nothing.
    Tail := TListPascalString.Create;
    try
      i := Slots.Count - 1;
      while i >= 0 do
        begin
          Slot := Slots[i];
          if Pos(USystemString('%any'), Slot) = 1 then
            begin
              // TListPascalString has no Insert(0).  Tail collects the %any
              // slots in reverse order and is replayed backwards below, which
              // preserves the original ordering.
              Tail.Add(Slots[i]);
              Slots.Delete(i);
            end;
          Dec(i);
        end;
      if All_Han then
          Add_Once_('[\h]{' + IntToStr(Min(2, Min_Len)) + ',' + IntToStr(Max_Len) + '}', Slots);
      if All_Word then
          Add_Once_('[\w]{' + IntToStr(Min_Len) + ',' + IntToStr(Max_Len + 2) + '}', Slots);
      for i := Tail.Count - 1 downto 0 do
        begin
          Slot := Tail[i];
          Add_Once_(Slot, Slots);
        end;
    finally
      Tail.Free;
    end;

    Result.Left_Ctx := Left_Ctx;
    Result.Right_Ctx := Right_Ctx;
    Result.Positives := Length(Examples);
    Result.Negatives := Length(Negatives);
    First_Cand := '';

    // Three rounds of weakening: context + slot, bare slot, then nothing left
    // to lose.  The first round that verifies everywhere wins.
    for Level := 0 to 2 do
      for k := 0 to Slots.Count - 1 do
        begin
          Slot := Slots[k];
          if Level = 0 then
              Candidate := NLP_Pattern_Escape_(Left_Ctx) + '(?<' + USystemString(FIELD) + '>' +
                Slot + ')' + NLP_Pattern_Escape_(Right_Ctx)
          else
              Candidate := '(?<' + USystemString(FIELD) + '>' + Slot + ')';
          if First_Cand = '' then
              First_Cand := Candidate;
          Hits_ := 0;
          for i := 0 to High(Examples) do
            begin
              if Run_Pattern_(Candidate, Examples[i].Text, Examples[i].Value,
                First_Value, Has_Want) = -1 then
                begin
                  Hits_ := -1;
                  Break;
                end;
              if Has_Want then
                  Inc(Hits_);
            end;
          if Hits_ <> Length(Examples) then
              Continue;
          Bad_Hits := 0;
          for i := 0 to High(Negatives) do
              if Run_Pattern_(Candidate, Negatives[i].Text, '', First_Value, Has_Want) > 0 then
                  Inc(Bad_Hits);
          if Bad_Hits > 0 then
              Continue;
          // Everything agrees: this is the pattern.
          Result.Ok := True;
          Result.Pattern := Candidate;
          Result.Slot := Slot;
          Result.Positives_Hit := Hits_;
          Result.Negatives_Hit := Bad_Hits;
          Result.Level := Level;
          Exit;
        end;

    Result.Error := 'no slot covers every example without hitting a negative; first tried: ' +
      First_Cand;
    Result.Pattern := First_Cand;
    Result.Slot := '';
    Result.Positives_Hit := 0;
  finally
    Slots.Free;
  end;
end;

end.
