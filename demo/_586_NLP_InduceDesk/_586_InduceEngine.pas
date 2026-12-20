{
  _586_InduceEngine.pas - the template induction engine of demo 586 (模板归纳台).

  Port of S:\NLP_Demo\_586_NLP_InduceDesk (_586_InduceDeskEngine.pas + model).

  The point of the demo, kept intact: the user gives examples ("this text yields this
  value") and counter-examples, and a machine builds a rule.  What the machine built is
  then on trial: it must cover every positive AND fire nowhere in the negatives.  A failed
  induction is reported as a failure with the numbers that caused it - the port never
  patches a pattern into looking right.

  Why this engine is written here instead of calling Z.NLP.Parse.Induce: that library is
  not FPC clean (see Q:\Porting_KB\06_known_library_defects.md #58 - a character class
  mixing ASCII ':' and full width '：', %atom classes that miss Chinese, and a %date hit
  whose reported length disagrees with its start).  A demo whose whole subject is "did the
  rule survive the test" cannot sit on a matcher that reports wrong spans, so the pattern
  language is re implemented on explicit UTF-8 code points.

  The pattern language, deliberately small:
      literal text          matched code point by code point
      %名称                 one semantic atom (金额 / 日期 / 电话 / 证件 / 时间 / 百分比 /
                            数量 / 编码 / 数字)
      [\h] plus a repetition count  n  or  lo,hi
                            a character class with a repetition range
                            (\h han, \d digit, \a ascii letter, \w han+digit+letter)
  (The braces of the repetition count are written as words in this comment on purpose: a
  closing brace inside a brace comment ends the comment and the rest of it becomes code.
  That mistake has already cost this port one non compiling unit.)
  One slot per pattern, which is exactly what an induced rule is: context, value, context.
}

unit _586_InduceEngine;

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math;

type
  TCpArray = array of Cardinal;

  TIndExample = record
    Text_: string;
    Value_: string;
  end;

  TIndExamples = array of TIndExample;

  { one match: the whole span and the value the slot captured }
  TIndHit = record
    Raw: string;
    Value_: string;
    Start_, Len_: Integer;         // 1 based code points, whole match
    Value_Start, Value_Len: Integer;
  end;

  TIndHits = array of TIndHit;

  TInduced = record
    Ok_: Boolean;
    Pattern_: string;
    Slot_: string;
    Left_Ctx, Right_Ctx: string;
    Positives, Positives_Hit: Integer;
    Negatives, Negatives_Hit: Integer;
    Level: Integer;                // 0 contexts kept, 1 contexts dropped, 2 widened class
    Error_: string;
  end;

  { One candidate slot: an atom name or a character class with a repetition range. }
  TSlot = record
    Token: string;                 // how the slot is written in the pattern
    Is_Atom: Boolean;
    Atom_Name: string;
    Class_Set: Integer;            // 0 han, 1 digit, 2 ascii letter, 3 han+digit+letter
    Min_Cp, Max_Cp: Integer;
  end;

  TSlotArray = array of TSlot;

function Decode_Str_(const S: string): TCpArray;
function Cp_Text_(const C: Cardinal): string;
function Cps_Text_(const A: TCpArray): string;
function Cp_Is_Digit(const C: Cardinal): Boolean;
function Cp_Is_Han(const C: Cardinal): Boolean;
function Cp_Is_Letter(const C: Cardinal): Boolean;
function Trim_Cps_(const A: TCpArray): TCpArray;

{ The samples live in the unit so the window, the self test and a console probe all read
  the same bytes. }
function Sample_Pos(const Index: Integer): string;
function Sample_Neg(const Index: Integer): string;
function Sample_Apply(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

type
  TInduceEngine = class
  private
    FRes_Rows, FSlot_Rows, FApply_Rows, FNotes, FLog: TStringList;
    FOk: Boolean;
    FPattern, FSlot_Text, FError, FLeft_Ctx, FRight_Ctx: string;
    FPositives, FPos_Hit, FNegatives, FNeg_Hit, FLevel: Integer;
    FApply_Hits, FText_Len, FElapsed, FExamples: Integer;
    FCtx_Chars: Integer;
    procedure Clear_;
    function Parse_Examples_(const S: string; out Items: TIndExamples): Integer;
    function Parse_Negatives_(const S: string; out Items: TIndExamples): Integer;
    function Slot_Candidates_(const Values: TIndExamples; out Slots: TSlotArray): Integer;
    function Induce_(const Pos_, Neg_: TIndExamples; const Ctx: Integer;
      out R: TInduced): Boolean;
    procedure Note_Result_(const R: TInduced; const Examples: TIndExamples);
    procedure Note_Slots_(const Examples: TIndExamples);
    procedure Apply_(const Text_: string; const Pattern_: string);
    procedure Note_Static_;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run_Induce(const Examples_Text, Negatives_Text, Apply_Text: string;
      const Context_Chars: Integer);
    function Has_Apply_Hit(const Value: string): Boolean;
    function Apply_Row_(const Index: Integer): string;
    function Apply_Full_: string;
    property Ok_: Boolean read FOk;
    property Pattern_: string read FPattern;
    property Slot_: string read FSlot_Text;
    property Left_Ctx: string read FLeft_Ctx;
    property Right_Ctx: string read FRight_Ctx;
    property Error_: string read FError;
    property Positives: Integer read FPositives;
    property Positives_Hit: Integer read FPos_Hit;
    property Negatives: Integer read FNegatives;
    property Negatives_Hit: Integer read FNeg_Hit;
    property Level: Integer read FLevel;
    property Examples: Integer read FExamples;
    property Apply_Hits: Integer read FApply_Hits;
    property Text_Len: Integer read FText_Len;
    property Elapsed: Integer read FElapsed;
    property Ctx_Chars: Integer read FCtx_Chars;
    property Res_Rows: TStringList read FRes_Rows;
    property Slot_Rows: TStringList read FSlot_Rows;
    property Apply_Rows: TStringList read FApply_Rows;
    property Notes: TStringList read FNotes;
    property Log_: TStringList read FLog;
  end;

implementation

{ Forward: Apply_ reports the line number of each hit, and the line counter sits with the
  other reporting helpers further down. }
function Line_Of_(const Text_: string; const Pos1: Integer): Integer; forward;

{ ------------------------------------------------------------- utilities --- }

function Decode_Str_(const S: string): TCpArray;
var
  P, N, L: Integer;
  B: Byte;
begin
  SetLength(Result, 0);
  if S = '' then
      Exit;
  SetLength(Result, Length(S));
  N := 0;
  P := 1;
  while P <= Length(S) do
    begin
      B := Byte(S[P]);
      if B < $80 then
          L := 1
      else if (B and $E0) = $C0 then
          L := 2
      else if (B and $F0) = $E0 then
          L := 3
      else if (B and $F8) = $F0 then
          L := 4
      else
          L := 1;
      if P + L - 1 > Length(S) then
          L := 1;
      case L of
        1: Result[N] := B;
        2: Result[N] := ((B and $1F) shl 6) or (Byte(S[P + 1]) and $3F);
        3: Result[N] := ((B and $0F) shl 12) or ((Byte(S[P + 1]) and $3F) shl 6) or
             (Byte(S[P + 2]) and $3F);
        4: Result[N] := ((B and $07) shl 18) or ((Byte(S[P + 1]) and $3F) shl 12) or
             ((Byte(S[P + 2]) and $3F) shl 6) or (Byte(S[P + 3]) and $3F);
      end;
      Inc(N);
      Inc(P, L);
    end;
  SetLength(Result, N);
end;

{ Chr() keeps only the low byte, so every place that turns a code point back into text
  goes through here (this cost demo 583 a bug: "3台" was printed as "3?"). }
function Cp_Text_(const C: Cardinal): string;
begin
  if C < $80 then
      Result := Chr(C)
  else if C < $800 then
      Result := Chr($C0 or (C shr 6)) + Chr($80 or (C and $3F))
  else if C < $10000 then
      Result := Chr($E0 or (C shr 12)) + Chr($80 or ((C shr 6) and $3F)) +
                Chr($80 or (C and $3F))
  else
      Result := Chr($F0 or (C shr 18)) + Chr($80 or ((C shr 12) and $3F)) +
                Chr($80 or ((C shr 6) and $3F)) + Chr($80 or (C and $3F));
end;

function Cps_Text_(const A: TCpArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do
      Result := Result + Cp_Text_(A[I]);
end;

function Cp_Is_Digit(const C: Cardinal): Boolean;
begin
  Result := (C >= Ord('0')) and (C <= Ord('9'));
end;

function Cp_Is_Han(const C: Cardinal): Boolean;
begin
  Result := ((C >= $4E00) and (C <= $9FFF)) or ((C >= $3400) and (C <= $4DBF)) or
            ((C >= $F900) and (C <= $FAFF));
end;

function Cp_Is_Letter(const C: Cardinal): Boolean;
begin
  Result := ((C >= Ord('a')) and (C <= Ord('z'))) or ((C >= Ord('A')) and (C <= Ord('Z')));
end;

function Trim_Cps_(const A: TCpArray): TCpArray;
var
  I, J: Integer;
begin
  SetLength(Result, 0);
  if Length(A) = 0 then
      Exit;
  I := 0;
  J := High(A);
  while (I <= J) and ((A[I] = 32) or (A[I] = 9) or (A[I] = 10) or (A[I] = 13)) do
      Inc(I);
  while (J >= I) and ((A[J] = 32) or (A[J] = 9) or (A[J] = 10) or (A[J] = 13)) do
      Dec(J);
  if J < I then
      Exit;
  SetLength(Result, J - I + 1);
  for J := 0 to High(Result) do
      Result[J] := A[I + J];
end;

function Set_Has_(const Set_: Integer; const C: Cardinal): Boolean;
begin
  case Set_ of
    0: Result := Cp_Is_Han(C);
    1: Result := Cp_Is_Digit(C);
    2: Result := Cp_Is_Letter(C);
    3: Result := Cp_Is_Han(C) or Cp_Is_Digit(C) or Cp_Is_Letter(C);
  else
    Result := False;
  end;
end;

function Set_Token_(const Set_: Integer): string;
begin
  case Set_ of
    0: Result := '\h';
    1: Result := '\d';
    2: Result := '\a';
    3: Result := '\w';
  else
    Result := '\w';
  end;
end;

{ ------------------------------------------------------- atom predicates --- }

{ Each atom answers one question: how many code points of this value does it claim,
  starting at index I?  0 means "not this kind".  The widths are the shapes the demo
  talks about, not a full ISO grammar. }
function Match_Atom_(const Name_: string; const Cps: TCpArray; const I, N: Integer): Integer;

  function Digits_(const P, Cnt: Integer): Boolean;
  var
    X: Integer;
  begin
    Result := (P + Cnt <= N);
    if not Result then
        Exit;
    for X := 0 to Cnt - 1 do
      if not Cp_Is_Digit(Cps[P + X]) then
          Exit(False);
  end;

  function Digit_Run_(const P: Integer): Integer;
  var
    X: Integer;
  begin
    X := P;
    while (X < N) and Cp_Is_Digit(Cps[X]) do
        Inc(X);
    Result := X - P;
  end;

var
  P, K: Integer;
begin
  Result := 0;
  if Name_ = '日期' then
    begin
      if Digits_(I, 4) and (I + 9 < N) and
         ((Cps[I + 4] = Ord('-')) or (Cps[I + 4] = Ord('/'))) and Digits_(I + 5, 2) and
         ((Cps[I + 7] = Ord('-')) or (Cps[I + 7] = Ord('/'))) and Digits_(I + 8, 2) then
          Result := 10;
      Exit;
    end;
  if Name_ = '时间' then
    begin
      if Digits_(I, 2) and (I + 4 < N) and (Cps[I + 2] = Ord(':')) and Digits_(I + 3, 2) then
          Result := 5;
      Exit;
    end;
  if Name_ = '电话' then
    begin
      if Digits_(I, 11) and (Cps[I] = Ord('1')) and
         (not ((I + 11 < N) and Cp_Is_Digit(Cps[I + 11]))) then
          Result := 11;
      Exit;
    end;
  if Name_ = '证件' then
    begin
      if Digits_(I, 17) and (I + 17 < N) and
         (Cp_Is_Digit(Cps[I + 17]) or (Cps[I + 17] = Ord('X')) or
          (Cps[I + 17] = Ord('x'))) then
          Result := 18;
      Exit;
    end;
  if Name_ = '百分比' then
    begin
      K := Digit_Run_(I);
      if (K >= 1) and (I + K < N) and (Cps[I + K] = Ord('%')) then
          Result := K + 1;
      Exit;
    end;
  if Name_ = '金额' then
    begin
      // digits, one optional decimal point, then an optional 元
      K := Digit_Run_(I);
      if K = 0 then
          Exit;
      P := I + K;
      if (P + 1 < N) and (Cps[P] = Ord('.')) and Cp_Is_Digit(Cps[P + 1]) then
        begin
          Inc(P);
          K := Digit_Run_(P);
          Inc(P, K);
        end;
      if (P < N) and (Cps[P] = $5143) then      // 元
          Inc(P);
      Result := P - I;
      Exit;
    end;
  if Name_ = '数量' then
    begin
      K := Digit_Run_(I);
      if (K = 0) or (I + K >= N) then
          Exit;
      case Cps[I + K] of
        $4E2A, $53F0, $4EF6, $5957, $53EA, $7BB1: Result := K + 1;   // 个 台 件 套 只 箱
      end;
      Exit;
    end;
  if Name_ = '数字' then
    begin
      K := Digit_Run_(I);
      if K = 0 then
          Exit;
      P := I + K;
      if (P + 1 < N) and (Cps[P] = Ord('.')) and Cp_Is_Digit(Cps[P + 1]) then
          Result := P + 1 + Digit_Run_(P + 1) - I
      else
          Result := K;
      Exit;
    end;
  if Name_ = '编码' then
    begin
      P := I;
      K := 0;
      while (P < N) and (Cp_Is_Digit(Cps[P]) or Cp_Is_Letter(Cps[P])) do
        begin
          Inc(P);
          Inc(K);
        end;
      if K < 4 then
          Exit;
      // a code needs both letters and digits, otherwise it is just a number or a word
      if not (Cp_Is_Letter(Cps[I]) or Cp_Is_Letter(Cps[I + 1])) then
          Exit;
      Result := K;
      Exit;
    end;
end;

const
  ATOM_NAMES: array[0..8] of string = (
    '日期', '编码', '证件', '电话', '时间', '金额', '百分比', '数量', '数字');

{ Which atom claims this whole value, if any.  Used both for the slot candidates and to
  report the width of the slot. }
function Atom_Of_Value_(const V: string): string;
var
  Cps: TCpArray;
  L, I: Integer;
begin
  Result := '';
  Cps := Decode_Str_(V);
  if Length(Cps) = 0 then
      Exit;
  for I := 0 to High(ATOM_NAMES) do
    begin
      L := Match_Atom_(ATOM_NAMES[I], Cps, 0, Length(Cps));
      if L = Length(Cps) then
          Exit(ATOM_NAMES[I]);
    end;
end;

{ The character set that exactly covers a value, or -1 when it needs a mixed class. }
function Set_Of_Value_(const V: string): Integer;
var
  Cps: TCpArray;
  I: Integer;
  Has_H, Has_D, Has_L: Boolean;
begin
  Cps := Decode_Str_(V);
  Has_H := False;
  Has_D := False;
  Has_L := False;
  for I := 0 to High(Cps) do
    begin
      if Cp_Is_Han(Cps[I]) then
          Has_H := True
      else if Cp_Is_Digit(Cps[I]) then
          Has_D := True
      else if Cp_Is_Letter(Cps[I]) then
          Has_L := True
      else
        begin
          Result := -1;      // punctuation means no class can describe it
          Exit;
        end;
    end;
  if Has_H and not Has_D and not Has_L then
      Result := 0
  else if Has_D and not Has_H and not Has_L then
      Result := 1
  else if Has_L and not Has_H and not Has_D then
      Result := 2
  else if (Has_H or Has_D or Has_L) then
      Result := 3
  else
      Result := -1;
end;

{ ------------------------------------------------------------- matching --- }

{ One compiled pattern: literal context, one slot, literal context. }
type
  TPattern = record
    Left, Right: TCpArray;
    Slot: TSlot;
  end;

function Pattern_Text_(const P: TPattern): string;
begin
  Result := Cps_Text_(P.Left) + P.Slot.Token + Cps_Text_(P.Right);
end;

{ Tries to match at 0 based index I.  False when the left literal, the right literal or
  the slot width refuses; classes backtrack over their repetition range so a greedy match
  never eats a following literal. }
function Match_At_(const P: TPattern; const Cps: TCpArray; const I, N: Integer;
  out Hit: TIndHit): Boolean;
var
  X, Value_At, Len_: Integer;
  L: Integer;
begin
  Result := False;
  Hit.Raw := '';
  Hit.Value_ := '';
  Hit.Start_ := I + 1;
  Hit.Len_ := 0;
  Hit.Value_Start := 0;
  Hit.Value_Len := 0;
  if I + Length(P.Left) > N then
      Exit;
  for X := 0 to High(P.Left) do
    if Cps[I + X] <> P.Left[X] then
        Exit;
  Value_At := I + Length(P.Left);
  if P.Slot.Is_Atom then
    begin
      Len_ := Match_Atom_(P.Slot.Atom_Name, Cps, Value_At, N);
      if Len_ <= 0 then
          Exit;
      if Value_At + Len_ + Length(P.Right) > N then
          Exit;
      for X := 0 to High(P.Right) do
        if Cps[Value_At + Len_ + X] <> P.Right[X] then
            Exit;
      Hit.Value_Start := Value_At + 1;
      Hit.Value_Len := Len_;
      Hit.Len_ := Length(P.Left) + Len_ + Length(P.Right);
      Result := True;
    end
  else
    begin
      // a class: try the longest run first, then shorter ones
      L := Value_At;
      while (L < N) and Set_Has_(P.Slot.Class_Set, Cps[L]) and
            (L - Value_At < P.Slot.Max_Cp) do
          Inc(L);
      while (L - Value_At >= P.Slot.Min_Cp) and (L >= Value_At) do
        begin
          if Value_At + (L - Value_At) + Length(P.Right) <= N then
            begin
              X := 0;
              while (X <= High(P.Right)) and
                    (Cps[L + X] = P.Right[X]) do
                  Inc(X);
              if X > High(P.Right) then
                begin
                  Hit.Value_Start := Value_At + 1;
                  Hit.Value_Len := L - Value_At;
                  Hit.Len_ := Length(P.Left) + (L - Value_At) + Length(P.Right);
                  Result := True;
                  Break;
                end;
            end;
          Dec(L);
        end;
    end;
  if Result then
    begin
      Hit.Raw := Cps_Text_(Copy(Cps, I, Hit.Len_));
      Hit.Value_ := Cps_Text_(Copy(Cps, Hit.Value_Start - 1, Hit.Value_Len));
    end;
end;

function Find_All_(const P: TPattern; const Text_: string; out Hits: TIndHits): Integer;
var
  Cps: TCpArray;
  I, N, N2: Integer;
  Hit: TIndHit;
begin
  SetLength(Hits, 0);
  Cps := Decode_Str_(Text_);
  N := Length(Cps);
  I := 0;
  N2 := 0;
  while I < N do
    begin
      if Match_At_(P, Cps, I, N, Hit) then
        begin
          SetLength(Hits, N2 + 1);
          Hits[N2] := Hit;
          Inc(N2);
          Inc(I, Max(1, Hit.Len_));      // non overlapping, as the desk reports them
        end
      else
          Inc(I);
    end;
  Result := N2;
end;

{ ------------------------------------------------------------- induction --- }

{ Left windows and right windows of every example.  The window is what the induction is
  allowed to look at: Context_Chars characters on each side of the value.  Value_At = 0
  means the value does not appear in its own example, which is a hard stop for induction. }
procedure Windows_(const Ex: TIndExample; const Ctx: Integer;
  out Text_Cps, Value_Cps: TCpArray; out Left_, Right_: TCpArray; out Value_At: Integer);
var
  I, J, P, N, At_: Integer;
  Matched: Boolean;
begin
  Text_Cps := Decode_Str_(Ex.Text_);
  Value_Cps := Decode_Str_(Ex.Value_);
  SetLength(Left_, 0);
  SetLength(Right_, 0);
  Value_At := 0;
  N := Length(Text_Cps);
  if (Length(Value_Cps) = 0) or (Length(Value_Cps) > N) then
      Exit;
  At_ := -1;
  for I := 0 to N - Length(Value_Cps) do
    begin
      Matched := True;
      for J := 0 to High(Value_Cps) do
        if Text_Cps[I + J] <> Value_Cps[J] then
          begin
            Matched := False;
            Break;
          end;
      if Matched then
        begin
          At_ := I;
          Break;
        end;
    end;
  if At_ < 0 then
      Exit;
  Value_At := At_ + 1;                 // 1 based, 0 stays "not found"
  P := At_ - Ctx;
  if P < 0 then
      P := 0;
  Left_ := Copy(Text_Cps, P, At_ - P);
  P := At_ + Length(Value_Cps);
  I := P + Ctx;
  if I > N then
      I := N;
  Right_ := Copy(Text_Cps, P, I - P);
end;

function Common_Suffix_(const A, B: TCpArray): TCpArray;
var
  I, N: Integer;
begin
  SetLength(Result, 0);
  N := 0;
  while (N < Length(A)) and (N < Length(B)) and
        (A[High(A) - N] = B[High(B) - N]) do
      Inc(N);
  if N = 0 then
      Exit;
  SetLength(Result, N);
  for I := 0 to N - 1 do
      Result[I] := A[Length(A) - N + I];
end;

function Common_Prefix_(const A, B: TCpArray): TCpArray;
var
  I, N: Integer;
begin
  SetLength(Result, 0);
  N := 0;
  while (N < Length(A)) and (N < Length(B)) and (A[N] = B[N]) do
      Inc(N);
  if N = 0 then
      Exit;
  SetLength(Result, N);
  for I := 0 to N - 1 do
      Result[I] := A[I];
end;

{ The slot candidates, narrow first: a semantic atom, then a class of exactly the observed
  width, then the same class with a range, then the widest mixed class.  Order matters:
  the induced rule is the first candidate that survives both tests. }
function TInduceEngine.Slot_Candidates_(const Values: TIndExamples; out Slots: TSlotArray): Integer;
var
  I, J, K, N, Min_W, Max_W, Set_: Integer;
  Atom: string;
  Same_Atom, Same_Set: Boolean;
  Dup: Boolean;
  Token: string;
begin
  SetLength(Slots, 0);
  N := 0;
  if Length(Values) = 0 then
      Exit(0);
  Atom := Atom_Of_Value_(Values[0].Value_);
  Same_Atom := Atom <> '';
  Min_W := Length(Decode_Str_(Values[0].Value_));
  Max_W := Min_W;
  for I := 1 to High(Values) do
    begin
      if Atom_Of_Value_(Values[I].Value_) <> Atom then
          Same_Atom := False;
      if Length(Decode_Str_(Values[I].Value_)) < Min_W then
          Min_W := Length(Decode_Str_(Values[I].Value_));
      if Length(Decode_Str_(Values[I].Value_)) > Max_W then
          Max_W := Length(Decode_Str_(Values[I].Value_));
    end;
  Set_ := Set_Of_Value_(Values[0].Value_);
  Same_Set := Set_ >= 0;
  for I := 1 to High(Values) do
      if Set_Of_Value_(Values[I].Value_) <> Set_ then
          Same_Set := False;

  if Same_Atom then
    begin
      SetLength(Slots, N + 1);
      Slots[N].Token := '%' + Atom;
      Slots[N].Is_Atom := True;
      Slots[N].Atom_Name := Atom;
      Slots[N].Class_Set := -1;
      Slots[N].Min_Cp := 0;
      Slots[N].Max_Cp := 0;
      Inc(N);
    end;
  if Same_Set then
    begin
      if Min_W = Max_W then
          Token := '[' + Set_Token_(Set_) + ']{' + IntToStr(Min_W) + '}'
      else
          Token := '[' + Set_Token_(Set_) + ']{' + IntToStr(Min_W) + ',' +
            IntToStr(Max_W) + '}';
      SetLength(Slots, N + 1);
      Slots[N].Token := Token;
      Slots[N].Is_Atom := False;
      Slots[N].Atom_Name := '';
      Slots[N].Class_Set := Set_;
      Slots[N].Min_Cp := Min_W;
      Slots[N].Max_Cp := Max_W;
      Inc(N);
      // the same class, one wider on both ends: a value may simply be longer next time
      if Max_W < 40 then
        begin
          SetLength(Slots, N + 1);
          Slots[N].Token := '[' + Set_Token_(Set_) + ']{' + IntToStr(Max(1, Min_W - 1)) +
            ',' + IntToStr(Max_W + 1) + '}';
          Slots[N].Is_Atom := False;
          Slots[N].Atom_Name := '';
          Slots[N].Class_Set := Set_;
          Slots[N].Min_Cp := Max(1, Min_W - 1);
          Slots[N].Max_Cp := Max_W + 1;
          Inc(N);
        end;
    end;
  // the widest class of all: any of han, digit, letter, at the observed widths
  SetLength(Slots, N + 1);
  if Min_W = Max_W then
      Slots[N].Token := '[\w]{' + IntToStr(Min_W) + '}'
  else
      Slots[N].Token := '[\w]{' + IntToStr(Min_W) + ',' + IntToStr(Max_W) + '}';
  Slots[N].Is_Atom := False;
  Slots[N].Atom_Name := '';
  Slots[N].Class_Set := 3;
  Slots[N].Min_Cp := Min_W;
  Slots[N].Max_Cp := Max_W;
  Inc(N);
  SetLength(Slots, N);
  { The widened class and the widest class can produce the same token (when every value
    has the same width the repetition count does not change), and two identical candidates
    would only make the trial list look longer than it is.  Keep the first of each. }
  K := 0;
  for I := 0 to N - 1 do
    begin
      Dup := False;
      for J := 0 to K - 1 do
        if Slots[J].Token = Slots[I].Token then
            Dup := True;
      if not Dup then
        begin
          Slots[K] := Slots[I];
          Inc(K);
        end;
    end;
  SetLength(Slots, K);
  Result := K;
end;

function TInduceEngine.Induce_(const Pos_, Neg_: TIndExamples; const Ctx: Integer;
  out R: TInduced): Boolean;
var
  Slots: TSlotArray;
  NSlot, I, J, Best_P, Best_N, PHit, NHit: Integer;
  Lefts, Rights: array of TCpArray;
  Left_, Right_: TCpArray;
  Pat: TPattern;
  Values: TIndExamples;
  Level_: Integer;
  Left_Txt: string;
  Ok_: Boolean;
  Tried: string;

  function Test_(const P: TPattern; out PH_, NH_: Integer): Boolean;
  var
    K, M, Q: Integer;
    Hs: TIndHits;
    Good: Boolean;
  begin
    PH_ := 0;
    NH_ := 0;
    for K := 0 to High(Pos_) do
      begin
        M := Find_All_(P, Pos_[K].Text_, Hs);
        Good := False;
        for Q := 0 to M - 1 do
          if Hs[Q].Value_ = Pos_[K].Value_ then
              Good := True;
        if Good then
            Inc(PH_);
      end;
    for K := 0 to High(Neg_) do
      if Find_All_(P, Neg_[K].Text_, Hs) > 0 then
          Inc(NH_);
    Result := (PH_ = Length(Pos_)) and (NH_ = 0);
  end;

begin
  { FillChar would be wrong here: TInduced carries strings, and blanking them by force
    leaks the old contents and leaves the reference counts lying. }
  R.Ok_ := False;
  R.Pattern_ := '';
  R.Slot_ := '';
  R.Left_Ctx := '';
  R.Right_Ctx := '';
  R.Positives := Length(Pos_);
  R.Negatives := Length(Neg_);
  R.Positives_Hit := 0;
  R.Negatives_Hit := 0;
  R.Level := 0;
  R.Error_ := '';
  Result := False;
  if Length(Pos_) = 0 then
    begin
      R.Error_ := '没有可用的正例：每一行都要写成 “文本 => 值”';
      Exit;
    end;

  { the values themselves must be describable by one slot }
  SetLength(Values, Length(Pos_));
  for I := 0 to High(Pos_) do
    begin
      Values[I].Text_ := Pos_[I].Text_;
      Values[I].Value_ := Pos_[I].Value_;
    end;
  NSlot := Slot_Candidates_(Values, Slots);
  if NSlot = 0 then
    begin
      R.Error_ := '这些值没有一个共同的形状，无法取槽';
      Exit;
    end;

  { windows: left suffix and right prefix common to every example }
  SetLength(Lefts, Length(Pos_));
  SetLength(Rights, Length(Pos_));
  for I := 0 to High(Pos_) do
    begin
      Windows_(Pos_[I], Ctx, Lefts[I], Rights[I], Left_, Right_, J);
      if J = 0 then
        begin
          R.Error_ := '第 ' + IntToStr(I + 1) + ' 条正例里找不到它的值「' + Pos_[I].Value_ + '」';
          Exit;
        end;
      Lefts[I] := Left_;
      Rights[I] := Right_;
    end;
  Left_ := Lefts[0];
  Right_ := Rights[0];
  for I := 1 to High(Pos_) do
    begin
      Left_ := Common_Suffix_(Left_, Lefts[I]);
      Right_ := Common_Prefix_(Right_, Rights[I]);
    end;

  Best_P := -1;
  Best_N := -1;
  Tried := '';
  Left_Txt := '';
  { Level 0 keeps the context, level 1 drops it, level 2 drops it and widens the class.
    Each level tries every slot candidate; the first survivor wins. }
  for Level_ := 0 to 2 do
    for I := 0 to NSlot - 1 do
      begin
        Pat.Slot := Slots[I];
        if (Level_ = 0) and not Slots[I].Is_Atom then
            Continue;     // level 0 is "the atom with its context"; classes come next
        if Level_ = 0 then
          begin
            Pat.Left := Left_;
            Pat.Right := Right_;
          end
        else
          begin
            SetLength(Pat.Left, 0);
            SetLength(Pat.Right, 0);
          end;
        if (Level_ = 2) and Slots[I].Is_Atom then
            Continue;     // level 2 is the widened class, not the atom again
        Ok_ := Test_(Pat, PHit, NHit);
        if Tried = '' then
            Tried := Format('%s 正例 %d/%d、反例命中 %d',
              [Pattern_Text_(Pat), PHit, Length(Pos_), NHit]);
        if Ok_ then
          begin
            R.Ok_ := True;
            R.Pattern_ := Pattern_Text_(Pat);
            R.Slot_ := Slots[I].Token;
            R.Left_Ctx := Cps_Text_(Pat.Left);
            R.Right_Ctx := Cps_Text_(Pat.Right);
            R.Positives_Hit := PHit;
            R.Negatives_Hit := NHit;
            R.Level := Level_;
            Result := True;
            Exit;
          end;
        if PHit > Best_P then
          begin
            Best_P := PHit;
            Best_N := NHit;
            Left_Txt := Pattern_Text_(Pat);
          end;
      end;

  R.Positives_Hit := Max(0, Best_P);
  R.Negatives_Hit := Max(0, Best_N);
  R.Level := 2;
  R.Pattern_ := '';
  R.Error_ := Format('没有任何候选同时过两关；最好的一次是 %s（正例 %d/%d、反例命中 %d）',
    [Left_Txt, Max(0, Best_P), Length(Pos_), Max(0, Best_N)]);
  if Tried <> '' then
      R.Error_ := R.Error_ + '；第一次尝试：' + Tried;
end;

{ --------------------------------------------------------------- reporting --- }

procedure TInduceEngine.Note_Result_(const R: TInduced; const Examples: TIndExamples);
var
  I: Integer;
begin
  if R.Ok_ then
      FRes_Rows.Add('结论'#9'归纳成功：规则已通过正例与反例复验')
  else
      FRes_Rows.Add('结论'#9'归纳失败：规则没能通过复验');
  FRes_Rows.Add('错误说明'#9 + R.Error_);
  FRes_Rows.Add('匹配式'#9 + R.Pattern_);
  FRes_Rows.Add('槽位'#9 + R.Slot_);
  FRes_Rows.Add('左上下文'#9 + R.Left_Ctx);
  FRes_Rows.Add('右上下文'#9 + R.Right_Ctx);
  FRes_Rows.Add('正例覆盖'#9 + Format('%d / %d', [R.Positives_Hit, R.Positives]));
  FRes_Rows.Add('反例命中'#9 + Format('%d / %d（必须为 0）', [R.Negatives_Hit, R.Negatives]));
  case R.Level of
    0: FRes_Rows.Add('级别'#9'0  字面上下文都保留了：最窄也最安全');
    1: FRes_Rows.Add('级别'#9'1  上下文被丢掉了一部分：只剩槽位');
  else
    FRes_Rows.Add('级别'#9 + IntToStr(R.Level) + '  上下文全不要，只靠加宽字符类：最泛化');
  end;
  FRes_Rows.Add('正例清单'#9'');
  for I := 0 to High(Examples) do
      FRes_Rows.Add(Format('  #%d', [I + 1]) + #9 + Examples[I].Value_ + '   ←  ' +
        Examples[I].Text_);
end;

procedure TInduceEngine.Note_Slots_(const Examples: TIndExamples);
var
  I, J, K: Integer;
  Slots: TSlotArray;
  Seen: TStringList;
  Line_: string;
  One: TIndExamples;
begin
  Seen := TStringList.Create;
  try
    for I := 0 to High(Examples) do
      begin
        if Seen.IndexOf(Examples[I].Value_) >= 0 then
            Continue;
        Seen.Add(Examples[I].Value_);
        SetLength(One, 1);
        One[0] := Examples[I];
        K := Slot_Candidates_(One, Slots);
        Line_ := '';
        for J := 0 to K - 1 do
          begin
            if Line_ <> '' then
                Line_ := Line_ + '  →  ';
            Line_ := Line_ + Slots[J].Token;
          end;
        FSlot_Rows.Add(Examples[I].Value_ + #9 + Line_);
      end;
    FSlot_Rows.Add('合计'#9 + Format('%d 条正例、%d 个不同的值参与取槽',
      [Length(Examples), Seen.Count]));
  finally
    Seen.Free;
  end;
end;

procedure TInduceEngine.Apply_(const Text_: string; const Pattern_: string);
var
  Pat: TPattern;
  Hits: TIndHits;
  I, N, P, K: Integer;
  S: string;

  function Snippet_(const Start_, Len_: Integer): string;
  var
    A, B: Integer;
    Cps: TCpArray;
  begin
    Cps := Decode_Str_(Text_);
    A := Start_ - 6;
    if A < 1 then
        A := 1;
    B := Start_ + Len_ + 5;
    if B > Length(Cps) then
        B := Length(Cps);
    Result := StringReplace(StringReplace(Cps_Text_(Copy(Cps, A - 1, B - A + 1)), #13, ' ',
      [rfReplaceAll]), #10, ' ', [rfReplaceAll]);
  end;

begin
  FApply_Hits := 0;
  if Text_ = '' then
    begin
      FApply_Rows.Add('—'#9'没有落点文本'#9''#9''#9''#9'把归纳出的规则贴到新文本上试试');
      Exit;
    end;
  if Pattern_ = '' then
    begin
      FApply_Rows.Add('—'#9'没有可用规则'#9''#9''#9''#9'归纳失败，没有 pattern 可以落');
      Exit;
    end;

  { Compile the pattern back from its own text: this is the same value the window shows,
    so a rule that looks right on screen is exactly the rule being run. }
  P := Pos('%', Pattern_);
  Pat.Slot.Is_Atom := P > 0;
  Pat.Slot.Min_Cp := 0;
  Pat.Slot.Max_Cp := 0;
  Pat.Slot.Class_Set := -1;
  Pat.Slot.Atom_Name := '';
  Pat.Slot.Token := '';
  if P > 0 then
    begin
      { The atom name is taken from the fixed list, longest prefix first.  Scanning for a
        delimiter instead would swallow the following Chinese context - "%编码已发" would
        become an atom called 编码已发, which no matcher knows. }
      S := Copy(Pattern_, P + 1, Length(Pattern_));
      Pat.Slot.Atom_Name := '';
      for K := 0 to High(ATOM_NAMES) do
        if Copy(S, 1, Length(ATOM_NAMES[K])) = ATOM_NAMES[K] then
          begin
            Pat.Slot.Atom_Name := ATOM_NAMES[K];
            Break;
          end;
      if Pat.Slot.Atom_Name = '' then
        begin
          FApply_Rows.Add('—'#9'pattern 里的原子名不认识'#9''#9''#9''#9 + S);
          FLog.Add('unknown atom in pattern: ' + S);
          Exit;
        end;
      Pat.Slot.Token := '%' + Pat.Slot.Atom_Name;
      Pat.Left := Decode_Str_(Copy(Pattern_, 1, P - 1));
      Pat.Right := Decode_Str_(Copy(Pattern_, P + Length(Pat.Slot.Token), Length(Pattern_)));
    end
  else
    begin
      P := Pos('[\', Pattern_);
      if P <= 0 then
        begin
          FApply_Rows.Add('—'#9'pattern 里找不到槽位'#9''#9''#9''#9 +
            '归纳出的规则必须带一个槽位');
          FLog.Add('pattern has no slot: ' + Pattern_);
          Exit;
        end;
      K := P + 2;
      case Pattern_[P + 2] of
        'h': Pat.Slot.Class_Set := 0;
        'd': Pat.Slot.Class_Set := 1;
        'a': Pat.Slot.Class_Set := 2;
        'w': Pat.Slot.Class_Set := 3;
      else
        Pat.Slot.Class_Set := 3;
      end;
      Inc(K);                       // past the set letter
      Inc(K);                       // past ']'
      // {n} or {lo,hi}
      Inc(K);                       // past '{'
      S := '';
      while (K <= Length(Pattern_)) and (Pattern_[K] <> '}') do
        begin
          S := S + Pattern_[K];
          Inc(K);
        end;
      if Pos(',', S) > 0 then
        begin
          Pat.Slot.Min_Cp := StrToIntDef(Copy(S, 1, Pos(',', S) - 1), 1);
          Pat.Slot.Max_Cp := StrToIntDef(Copy(S, Pos(',', S) + 1, Length(S)), 40);
        end
      else
        begin
          Pat.Slot.Min_Cp := StrToIntDef(S, 1);
          Pat.Slot.Max_Cp := Pat.Slot.Min_Cp;
        end;
      Pat.Slot.Token := Copy(Pattern_, P, K - P + 1);
      Pat.Left := Decode_Str_(Copy(Pattern_, 1, P - 1));
      Pat.Right := Decode_Str_(Copy(Pattern_, K + 1, Length(Pattern_)));
    end;

  N := Find_All_(Pat, Text_, Hits);
  FApply_Hits := N;
  FLog.Add(Format('apply: hits=%d pattern=%s', [N, Pattern_]));
  for I := 0 to N - 1 do
      FApply_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%d'#9'%d'#9'%s',
        [I + 1, Hits[I].Raw, Hits[I].Value_, Line_Of_(Text_, Hits[I].Start_),
         Hits[I].Start_, Snippet_(Hits[I].Start_, Hits[I].Len_)]));
  if N = 0 then
      FApply_Rows.Add('—'#9'一处都没命中'#9''#9''#9''#9'规则太窄，或者新文本里确实没有这种值');
end;

function Line_Of_(const Text_: string; const Pos1: Integer): Integer;
var
  Cps: TCpArray;
  I: Integer;
begin
  Result := 1;
  Cps := Decode_Str_(Text_);
  for I := 0 to Pos1 - 2 do
    if (I <= High(Cps)) and (Cps[I] = 10) then
        Inc(Result);
end;

procedure TInduceEngine.Note_Static_;
begin
  FNotes.Add('这一台是“模板归纳模式”：不写规则，只给例子。');
  FNotes.Add('');
  FNotes.Add('思路来自 spaCy 的 EntityRuler 例子与 Duckling 的语料测试：');
  FNotes.Add('人给例子最便宜，但机器归纳出来的规则必须先自己考证过才准交出去。');
  FNotes.Add('');
  FNotes.Add('归纳器做的事：');
  FNotes.Add('1. 在每个正例里找到值的位置，取它左右各不超过 N 个字做上下文；');
  FNotes.Add('2. 求左公共后缀、右公共前缀，把两侧相同的字面量留下来；');
  FNotes.Add('3. 中间那段值换成槽位，从“金额/日期/电话/…”这些语义原子开始，');
  FNotes.Add('   不行再退到字符类 [\h]{2,3}，最后才用宽类；');
  FNotes.Add('4. 每个候选都拿全部正例复跑（必须命中且捕获到同一个值），');
  FNotes.Add('   再拿全部反例复跑（必须一处都不命中），两边全过才返回。');
  FNotes.Add('');
  FNotes.Add('所以“归纳失败”是有意义的答案：说明给出的例子还没形成一个');
  FNotes.Add('能同时满足正例和反例的规则，宁可报失败，也不给一条似是而非的规则。');
  FNotes.Add('');
  FNotes.Add('试着把“上下文最多保留字数”从 12 调到 0 再运行：');
  FNotes.Add('上下文被截短后，归纳器会丢掉一部分字面量，级别上升，规则变宽。');
end;

{ ------------------------------------------------------------- lifecycle --- }

constructor TInduceEngine.Create;
begin
  inherited Create;
  FRes_Rows := TStringList.Create;
  FSlot_Rows := TStringList.Create;
  FApply_Rows := TStringList.Create;
  FNotes := TStringList.Create;
  FLog := TStringList.Create;
end;

destructor TInduceEngine.Destroy;
begin
  FRes_Rows.Free;
  FSlot_Rows.Free;
  FApply_Rows.Free;
  FNotes.Free;
  FLog.Free;
  inherited Destroy;
end;

procedure TInduceEngine.Clear_;
begin
  FRes_Rows.Clear;
  FSlot_Rows.Clear;
  FApply_Rows.Clear;
  FNotes.Clear;
  FLog.Clear;
  FOk := False;
  FPattern := '';
  FSlot_Text := '';
  FError := '';
  FLeft_Ctx := '';
  FRight_Ctx := '';
  FPositives := 0;
  FPos_Hit := 0;
  FNegatives := 0;
  FNeg_Hit := 0;
  FLevel := 0;
  FExamples := 0;
  FApply_Hits := 0;
end;

function TInduceEngine.Parse_Examples_(const S: string; out Items: TIndExamples): Integer;
var
  L: TStringList;
  I, N, P: Integer;
  T_, V_: string;
  Line_: string;
begin
  N := 0;
  SetLength(Items, 0);
  L := TStringList.Create;
  try
    L.Text := S;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if (Line_ = '') or (Line_[1] = '#') then
            Continue;
        P := Pos('=>', Line_);
        if P <= 0 then
            Continue;
        T_ := Trim(Copy(Line_, 1, P - 1));
        V_ := Trim(Copy(Line_, P + 2, Length(Line_)));
        if (T_ = '') or (V_ = '') then
            Continue;
        SetLength(Items, N + 1);
        Items[N].Text_ := T_;
        Items[N].Value_ := V_;
        Inc(N);
      end;
  finally
    L.Free;
  end;
  Result := N;
end;

function TInduceEngine.Parse_Negatives_(const S: string; out Items: TIndExamples): Integer;
var
  L: TStringList;
  I, N: Integer;
  Line_: string;
begin
  N := 0;
  SetLength(Items, 0);
  L := TStringList.Create;
  try
    L.Text := S;
    for I := 0 to L.Count - 1 do
      begin
        // A negative is one text per line: it needs no value, only the rule must not fire.
        Line_ := Trim(L[I]);
        if (Line_ = '') or (Line_[1] = '#') then
            Continue;
        SetLength(Items, N + 1);
        Items[N].Text_ := Line_;
        Items[N].Value_ := '';
        Inc(N);
      end;
  finally
    L.Free;
  end;
  Result := N;
end;

procedure TInduceEngine.Run_Induce(const Examples_Text, Negatives_Text, Apply_Text: string;
  const Context_Chars: Integer);
var
  Pos_, Neg_: TIndExamples;
  R: TInduced;
  Ctx: Integer;
  T0: QWord;
begin
  T0 := GetTickCount64;
  Clear_;
  FText_Len := Length(Examples_Text);
  FCtx_Chars := Context_Chars;
  FExamples := Parse_Examples_(Examples_Text, Pos_);
  FNegatives := Parse_Negatives_(Negatives_Text, Neg_);
  FLog.Add(Format('examples=%d negatives=%d', [FExamples, FNegatives]));

  Ctx := Context_Chars;
  if Ctx < 0 then
      Ctx := 0;
  if Ctx > 40 then
      Ctx := 40;
  FLog.Add(Format('induce: context=%d chars, slots narrow to wide, every candidate is '
    + 're-run against the positives and the negatives', [Ctx]));

  if FExamples = 0 then
    begin
      FOk := False;
      FError := '没有可用的正例：每一行都要写成 “文本 => 值”';
      FLog.Add('no usable example');
      FPositives := 0;
      Note_Static_;
      FElapsed := Integer(GetTickCount64 - T0);
      Exit;
    end;

  FPositives := FExamples;
  Induce_(Pos_, Neg_, Ctx, R);
  FOk := R.Ok_;
  FError := R.Error_;
  FPattern := R.Pattern_;
  FSlot_Text := R.Slot_;
  FLeft_Ctx := R.Left_Ctx;
  FRight_Ctx := R.Right_Ctx;
  FPos_Hit := R.Positives_Hit;
  FNeg_Hit := R.Negatives_Hit;
  FLevel := R.Level;

  if FOk then
      FLog.Add(Format('inducted: pattern=%s slot=%s level=%d',
        [FPattern, FSlot_Text, FLevel]))
  else
      FLog.Add('induction failed: ' + FError);
  if FNeg_Hit > 0 then
      FLog.Add(Format('warning: %d negatives matched, the rule is not usable', [FNeg_Hit]));

  Note_Result_(R, Pos_);
  Note_Slots_(Pos_);
  Apply_(Apply_Text, FPattern);
  Note_Static_;
  FElapsed := Integer(GetTickCount64 - T0);
end;

function TInduceEngine.Has_Apply_Hit(const Value: string): Boolean;
var
  I: Integer;
  Row: string;

  function Field_Of_(const R: string; const Idx: Integer): string;
  var
    X, Cnt, Start_: Integer;
  begin
    Result := '';
    Cnt := 0;
    Start_ := 1;
    for X := 1 to Length(R) + 1 do
      if (X > Length(R)) or (R[X] = #9) then
        begin
          if Cnt = Idx then
              Exit(Copy(R, Start_, X - Start_));
          Inc(Cnt);
          Start_ := X + 1;
        end;
  end;

begin
  Result := False;
  for I := 0 to FApply_Rows.Count - 1 do
    begin
      Row := FApply_Rows[I];
      if Field_Of_(Row, 2) = Value then
          Exit(True);
    end;
end;

function TInduceEngine.Apply_Row_(const Index: Integer): string;
begin
  if (Index >= 0) and (Index < FApply_Rows.Count) then
      Result := FApply_Rows[Index]
  else
      Result := '';
end;

function TInduceEngine.Apply_Full_: string;
begin
  Result := FApply_Rows.Text;
end;

{ --------------------------------------------------------------- samples --- }

function Sample_Pos(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '订单 SO2026118801 已发货 => SO2026118801'#13#10 +
        '订单 SO2026118802 待到货 => SO2026118802'#13#10 +
        '订单 SO2026118842 已开票 => SO2026118842';
    1:
      Result :=
        '值 42 => 42'#13#10 +
        '值 43 => 43';
    2:
      Result := '';
  else
    Result := '';
  end;
end;

function Sample_Neg(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '电话 13800138000，座机 028-86123456，邮箱 qa@factory.com。'#13#10 +
        '日期 2026-11-30，金额 42.0 元。';
    1:
      Result :=
        '值 44 也出现在这一段里，值 45 也在。';
    2:
      Result := '';
  else
    Result := '';
  end;
end;

function Sample_Apply(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '订单 SO2026120101 已签收，客户要求补发。'#13#10 +
        '同期订单 SO2026119999 因缺料延期，另行通知。'#13#10 +
        '仓库单号 WH20261201 与订单无关。';
    1:
      Result :=
        '值 46 与 值 7 都在这段里。';
    2:
      Result := '';
  else
    Result := '';
  end;
end;

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '示例一：订单号（三条正例 + 两条反例，能归纳成功）';
    1: Result := '示例二：给不出能过的规则（反例里也有“值 44”，归纳必须失败）';
    2: Result := '示例三：空例子（归纳器只能说没有可用正例）';
  else
    Result := '';
  end;
end;

end.
