{ ******************************************************************************
  * Z.NLP.Parse.Core - shared types and language knowledge for the parse kit
  *
  * This unit is the floor of Z.NLP.Parse.*: the types every other unit hands
  * around, the character classes that decide what a Chinese or English text is
  * made of, and the two pieces of language knowledge that cannot be expressed
  * as a pattern - Chinese numerals (一百二十三, 三点五, 两千五) and number to
  * text formatting that never depends on the machine locale.
  *
  * ===========================================================================
  * Why a separate floor
  * ===========================================================================
  *   Z.NLP.Extract answers "what entities are in this ticket".  This kit
  *   answers a different question: "give me the thing at this position, in a
  *   shape my program can use".  A unit scanner therefore returns a TNLP_Value
  *   that always carries
  *
  *     Raw    - the exact source slice, so a UI can highlight it
  *     Norm   - a canonical text form, so a CSV can hold it
  *     Number - the value as a double, so arithmetic can run on it
  *     Start  - 1 based UTF-16 character index, never a byte offset
  *     Len    - length in UTF-16 code units
  *
  *   Every scanner in Z.NLP.Parse.Atom fills those five fields.  Nothing above
  *   this unit may re-derive a position by searching for Raw again: the text
  *   can repeat itself and the second occurrence would win.
  *
  * ===========================================================================
  * Encodings
  * ===========================================================================
  *   Source literals are UTF-8 (the unit file is written with a BOM and
  *   Z.Define.inc pins the source code page to UTF-8), and every comparison
  *   below runs between USystemString values, so a literal and a scanned
  *   character are both UTF-16 code units.  Where a rule compares single
  *   characters it goes through Ord() against a constant, because that is the
  *   only comparison that cannot drift with the code page.
  ****************************************************************************** }
unit Z.NLP.Parse.Core;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings;

type
  // What a scanner found.  vkNone means "nothing"; the rest name the shape.
  TNLP_ValueKind = (vkNone, vkInt, vkNumber, vkAmount, vkQuantity, vkPercent,
    vkDate, vkTime, vkDuration, vkRange, vkPhone, vkTel, vkID, vkEmail, vkUrl,
    vkOrder, vkCode, vkHan, vkWord, vkQuoted, vkText);

  TNLP_Value = record
    Kind: TNLP_ValueKind;
    // Exactly as written in the source.
    Raw: USystemString;
    // Canonical text: 45.5 元 -> '45.5元', 11月30日 -> '2026-11-30',
    // 下午三点 -> '15:00'.  Always safe to put in a CSV cell.
    Norm: USystemString;
    // The number the value means.  For a range this is the lower bound.
    Number: Double;
    // Range upper bound, or a duration in seconds.  Zero otherwise.
    Number2: Double;
    // Unit or currency word, when the scanner recognised one.
    Unit_: USystemString;
    // 1 based character index in the scanned text; 0 when synthetic.
    Start: Integer;
    Len: Integer;

    function Ok_: Boolean;
    // 'amount 45.5元 @8+6' - the form used by tests and traces.
    function To_Text_: USystemString;
  end;

  TNLP_ValueArray = array of TNLP_Value;
  TNLP_IntArray = array of Integer;

// 'amount', 'date', ... for reports and CSV headers.
function NLP_ValueKindName_(const Kind: TNLP_ValueKind): USystemString;
// Name -> kind, the reverse, used by the pattern compiler.
function NLP_ValueKindOf_(const Name_: USystemString): TNLP_ValueKind;

{ -------------------------------------------------------------------------- }
{ Character classes.  All of them take a UTF-16 code unit.                    }
{ -------------------------------------------------------------------------- }
function NLP_Is_Han_(const C: USystemChar): Boolean;
function NLP_Is_Ascii_Digit_(const C: USystemChar): Boolean;
function NLP_Is_Full_Digit_(const C: USystemChar): Boolean;
function NLP_Is_Digit_(const C: USystemChar): Boolean;
function NLP_Is_Latin_(const C: USystemChar): Boolean;
function NLP_Is_Word_Char_(const C: USystemChar): Boolean;
function NLP_Is_Space_(const C: USystemChar): Boolean;
function NLP_Is_Newline_(const C: USystemChar): Boolean;
function NLP_Is_CJK_Punct_(const C: USystemChar): Boolean;
function NLP_Is_Punct_(const C: USystemChar): Boolean;
// Full width digit to its ASCII value, otherwise the character unchanged.
function NLP_Digit_Char_(const C: USystemChar): USystemChar;
// ASCII value 0..9, full width included; -1 when the char is not a digit.
function NLP_Digit_Value_(const C: USystemChar): Integer;

{ -------------------------------------------------------------------------- }
{ Text helpers                                                               }
{ -------------------------------------------------------------------------- }
// First position from Pos on that is not a space or tab.  1 based.
function NLP_Skip_Spaces_(const S: USystemString; Pos: Integer): Integer;
// Same, but newlines also count as skippable.
function NLP_Skip_WS_(const S: USystemString; Pos: Integer): Integer;
function NLP_Slice_(const S: USystemString; Start, Len: Integer): USystemString;
// Trim spaces, tabs and newlines from both ends.
function NLP_Trim_(const S: USystemString): USystemString;
// True when S[Pos..] begins with Lit, ASCII case folded when Ignore_Case.
function NLP_Match_Lit_(const S: USystemString; Pos: Integer;
  const Lit: USystemString; const Ignore_Case: Boolean): Boolean;
// Locale independent: a decimal point is always '.'.
function NLP_Double_To_Text_(const V: Double; const Max_Frac: Integer = 6): USystemString;
// 2026, 11, 30 -> '2026-11-30'.  Year 0 gives '--11-30' rather than a guess.
function NLP_ISO_Date_(const Year, Month, Day: Integer): USystemString;
// 15, 30, 0 -> '15:30'; seconds are added only when they are present.
function NLP_HHMM_(const Hour, Minute, Second: Integer): USystemString;
// One CSV cell: quoted only when it has to be, with inner quotes doubled.
// It lives here so that every writer in the kit quotes a cell the same way.
function NLP_CSV_Cell_(const S: USystemString): USystemString;

{ -------------------------------------------------------------------------- }
{ Chinese numerals                                                           }
{ -------------------------------------------------------------------------- }
// 零〇一二三四五六七八九两 and 十百千万亿点半.
function NLP_Is_CN_Num_Char_(const C: USystemChar): Boolean;
// Value of a Chinese numeral run that starts at Start.  Returns the length in
// Len (0 when the run is empty) and the value in Value.
//   '一百二十三' -> 123      '两千五'   -> 2500 (spoken shorthand)
//   '一百零五'   -> 105      '三点五'   -> 3.5
//   '十二'       -> 12       '半'       -> 0.5
//  Only a run of numeral characters is accepted: a caller that wants '第3'
//  handled must write the pattern, not this function.
function NLP_Parse_CN_Number_(const S: USystemString; Start: Integer;
  out Value: Double; out Len: Integer): Boolean;

// The year month-day form borrows this when the text only says 11月30日.
// 0 keeps the year unknown, which is printed as '--11-30'.  A guess is worse
// than a hole: a wrong year in a report is invisible, a hole is not.
var
  NLP_Parse_Default_Year: Integer = 0;

implementation

const
  // Code points used by the character classes.  Written as numbers for the
  // reason in the unit header: a single character comparison must not depend
  // on how the source file was decoded.
  CP_SPACE = 32;
  CP_TAB = 9;
  CP_NBSP = $00A0;
  CP_IDEO_SPACE = $3000;
  CP_LF = 10;
  CP_CR = 13;
  CP_LS = $2028;
  CP_PS = $2029;
  CP_HAN_0 = $4E00;
  CP_HAN_1 = $9FFF;
  CP_HAN_A0 = $3400;
  CP_HAN_A1 = $4DBF;
  CP_FW_0 = $FF10;
  CP_FW_9 = $FF19;
  CP_FW_DOT = $FF0E;
  CP_DOT = 46;

function NLP_ValueKindName_(const Kind: TNLP_ValueKind): USystemString;
begin
  case Kind of
    vkInt: Result := 'int';
    vkNumber: Result := 'number';
    vkAmount: Result := 'amount';
    vkQuantity: Result := 'quantity';
    vkPercent: Result := 'percent';
    vkDate: Result := 'date';
    vkTime: Result := 'time';
    vkDuration: Result := 'duration';
    vkRange: Result := 'range';
    vkPhone: Result := 'phone';
    vkTel: Result := 'tel';
    vkID: Result := 'id';
    vkEmail: Result := 'email';
    vkUrl: Result := 'url';
    vkOrder: Result := 'order';
    vkCode: Result := 'code';
    vkHan: Result := 'han';
    vkWord: Result := 'word';
    vkQuoted: Result := 'quoted';
    vkText: Result := 'text';
  else
    Result := 'none';
  end;
end;

function NLP_ValueKindOf_(const Name_: USystemString): TNLP_ValueKind;
var
  s: USystemString;
begin
  s := Name_;
  if s = 'int' then Result := vkInt
  else if s = 'number' then Result := vkNumber
  else if s = 'amount' then Result := vkAmount
  else if s = 'quantity' then Result := vkQuantity
  else if s = 'percent' then Result := vkPercent
  else if s = 'date' then Result := vkDate
  else if s = 'time' then Result := vkTime
  else if s = 'duration' then Result := vkDuration
  else if s = 'range' then Result := vkRange
  else if s = 'phone' then Result := vkPhone
  else if s = 'tel' then Result := vkTel
  else if s = 'id' then Result := vkID
  else if s = 'email' then Result := vkEmail
  else if s = 'url' then Result := vkUrl
  else if s = 'order' then Result := vkOrder
  else if s = 'code' then Result := vkCode
  else if s = 'text' then Result := vkText
  else Result := vkNone;
end;

function TNLP_Value.Ok_: Boolean;
begin
  Result := (Kind <> vkNone) and (Len > 0);
end;

function TNLP_Value.To_Text_: USystemString;
begin
  Result := NLP_ValueKindName_(Kind) + ' ' + Norm + ' @' + IntToStr(Start) + '+' + IntToStr(Len);
end;

{ -------------------------------------------------------------------------- }

function NLP_Is_Han_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := ((v >= CP_HAN_0) and (v <= CP_HAN_1)) or ((v >= CP_HAN_A0) and (v <= CP_HAN_A1));
end;

function NLP_Is_Ascii_Digit_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v >= 48) and (v <= 57);
end;

function NLP_Is_Full_Digit_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v >= CP_FW_0) and (v <= CP_FW_9);
end;

function NLP_Is_Digit_(const C: USystemChar): Boolean;
begin
  Result := NLP_Is_Ascii_Digit_(C) or NLP_Is_Full_Digit_(C);
end;

function NLP_Is_Latin_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := ((v >= 97) and (v <= 122)) or ((v >= 65) and (v <= 90));
end;

function NLP_Is_Word_Char_(const C: USystemChar): Boolean;
begin
  Result := NLP_Is_Latin_(C) or NLP_Is_Digit_(C) or (Ord(C) = 95);
end;

function NLP_Is_Space_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v = CP_SPACE) or (v = CP_TAB) or (v = CP_NBSP) or (v = CP_IDEO_SPACE);
end;

function NLP_Is_Newline_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v = CP_LF) or (v = CP_CR) or (v = CP_LS) or (v = CP_PS);
end;

function NLP_Is_CJK_Punct_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  Result := ((v >= $3000) and (v <= $303F)) or   // 、。〈〉《》「」『』【】etc.
    ((v >= $FF00) and (v <= $FF0F)) or           // ！＂＃...／
    ((v >= $FF1A) and (v <= $FF20)) or           // ：；＜＝＞？＠
    ((v >= $FF3B) and (v <= $FF40)) or           // ［＼］＾＿｀
    ((v >= $FF5B) and (v <= $FF65)) or           // ｛｜｝～...
    (v = $2026) or (v = $2014) or (v = $2018) or (v = $2019) or
    (v = $201C) or (v = $201D) or (v = $00B7);
end;

function NLP_Is_Punct_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  // ASCII printable, not a letter, digit or space.
  Result := (v > 32) and (v < 127) and (not NLP_Is_Latin_(C)) and
    (not NLP_Is_Ascii_Digit_(C));
  if not Result then
      Result := NLP_Is_CJK_Punct_(C);
end;

function NLP_Digit_Char_(const C: USystemChar): USystemChar;
var
  v: Integer;
begin
  v := Ord(C);
  if (v >= CP_FW_0) and (v <= CP_FW_9) then
      Result := USystemChar(48 + (v - CP_FW_0))
  else
      Result := C;
end;

function NLP_Digit_Value_(const C: USystemChar): Integer;
var
  v: Integer;
begin
  v := Ord(C);
  if (v >= 48) and (v <= 57) then
      Result := v - 48
  else if (v >= CP_FW_0) and (v <= CP_FW_9) then
      Result := v - CP_FW_0
  else
      Result := -1;
end;

{ -------------------------------------------------------------------------- }

function NLP_Skip_Spaces_(const S: USystemString; Pos: Integer): Integer;
var
  i, L: Integer;
begin
  i := Pos;
  L := Length(S);
  while (i <= L) and NLP_Is_Space_(S[i]) do
      Inc(i);
  Result := i;
end;

function NLP_Skip_WS_(const S: USystemString; Pos: Integer): Integer;
var
  i, L: Integer;
begin
  i := Pos;
  L := Length(S);
  while (i <= L) and (NLP_Is_Space_(S[i]) or NLP_Is_Newline_(S[i])) do
      Inc(i);
  Result := i;
end;

function NLP_Slice_(const S: USystemString; Start, Len: Integer): USystemString;
begin
  if (Start < 1) or (Len <= 0) or (Start > Length(S)) then
      Result := ''
  else
    begin
      if Start + Len - 1 > Length(S) then
          Len := Length(S) - Start + 1;
      Result := Copy(S, Start, Len);
    end;
end;

function NLP_Trim_(const S: USystemString): USystemString;
var
  a, b: Integer;
begin
  a := 1;
  b := Length(S);
  while (a <= b) and (NLP_Is_Space_(S[a]) or NLP_Is_Newline_(S[a])) do
      Inc(a);
  while (b >= a) and (NLP_Is_Space_(S[b]) or NLP_Is_Newline_(S[b])) do
      Dec(b);
  Result := NLP_Slice_(S, a, b - a + 1);
end;

function NLP_Match_Lit_(const S: USystemString; Pos: Integer;
  const Lit: USystemString; const Ignore_Case: Boolean): Boolean;
var
  i, L, LL: Integer;
  a, b: USystemChar;
begin
  LL := Length(Lit);
  L := Length(S);
  if (LL = 0) or (Pos < 1) or (Pos + LL - 1 > L) then
      Exit(False);
  if not Ignore_Case then
      Exit(Copy(S, Pos, LL) = Lit);
  for i := 1 to LL do
    begin
      a := S[Pos + i - 1];
      b := Lit[i];
      if (Ord(a) < 128) and (Ord(b) < 128) then
        begin
          if (Ord(a) >= 65) and (Ord(a) <= 90) then
              a := USystemChar(Ord(a) + 32);
          if (Ord(b) >= 65) and (Ord(b) <= 90) then
              b := USystemChar(Ord(b) + 32);
        end;
      if a <> b then
          Exit(False);
    end;
  Result := True;
end;

function NLP_Double_To_Text_(const V: Double; const Max_Frac: Integer): USystemString;
var
  a, frac, scale: Double;
  ip: Int64;
  fr: Int64;
  w, i: Integer;
  s, fs, Neg_: USystemString;
begin
  if V <> V then
      Exit('nan');
  if (V > 9.2e18) or (V < -9.2e18) then
      Exit('inf');
  if (V >= 1e15) or (V <= -1e15) then
      // Beyond a cent the fraction is noise; print the integer part only so
      // that the result never depends on the locale's exponent separator.
      Exit(IntToStr(Trunc(V)));
  Neg_ := '';
  a := V;
  if a < 0 then
    begin
      Neg_ := '-';
      a := -a;
    end;
  ip := Trunc(a);
  frac := a - ip;
  if Max_Frac <= 0 then
    begin
      if frac >= 0.5 then
          Inc(ip);
      Exit(Neg_ + IntToStr(ip));
    end;
  scale := 1;
  for i := 1 to Max_Frac do
      scale := scale * 10;
  fr := Round(frac * scale);
  if fr >= Round(scale) then
    begin
      Inc(ip);
      fr := 0;
    end;
  // Trim the trailing zeros of the fraction, keeping the digit width so that
  // 0.05 does not print as 0.5.
  w := Max_Frac;
  while (fr > 0) and (fr mod 10 = 0) do
    begin
      fr := fr div 10;
      Dec(w);
    end;
  s := Neg_ + IntToStr(ip);
  if fr > 0 then
    begin
      fs := IntToStr(fr);
      while Length(fs) < w do
          fs := '0' + fs;
      s := s + '.' + fs;
    end;
  Result := s;
end;

function NLP_ISO_Date_(const Year, Month, Day: Integer): USystemString;
var
  ys: USystemString;
begin
  if (Month < 1) or (Month > 12) or (Day < 1) or (Day > 31) then
      Exit('');
  if Year > 0 then
    begin
      ys := IntToStr(Year);
      while Length(ys) < 4 do
          ys := '0' + ys;
      ys := ys + '-';
    end
  else
      // Two dashes hold the place of the year: 11-30 without a year is a hole
      // in the data, and '--' shows it instead of guessing this year.
      ys := '--';
  Result := ys;
  if Month < 10 then
      Result := Result + '0';
  Result := Result + IntToStr(Month) + '-';
  if Day < 10 then
      Result := Result + '0';
  Result := Result + IntToStr(Day);
end;

function NLP_HHMM_(const Hour, Minute, Second: Integer): USystemString;
begin
  if (Hour < 0) or (Hour > 23) or (Minute < 0) or (Minute > 59) then
      Exit('');
  Result := '';
  if Hour < 10 then
      Result := '0';
  Result := Result + IntToStr(Hour) + ':';
  if Minute < 10 then
      Result := Result + '0';
  Result := Result + IntToStr(Minute);
  if Second > 0 then
    begin
      Result := Result + ':';
      if Second < 10 then
          Result := Result + '0';
      Result := Result + IntToStr(Second);
    end;
end;

{ -------------------------------------------------------------------------- }

function NLP_CSV_Cell_(const S: USystemString): USystemString;
var
  i: Integer;
  Need: Boolean;
begin
  Need := False;
  for i := 1 to Length(S) do
    if (S[i] = ',') or (S[i] = '"') or (S[i] = #13) or (S[i] = #10) then
      begin
        Need := True;
        Break;
      end;
  if not Need then
      Exit(S);
  Result := '"';
  for i := 1 to Length(S) do
    begin
      if S[i] = '"' then
          Result := Result + '""'
      else
          Result := Result + S[i];
    end;
  Result := Result + '"';
end;

function NLP_Is_CN_Num_Char_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  case v of
    $96F6, $3007, $4E00, $4E8C, $4E24, $4E09, $56DB, $4E94, $516D, $4E03,
    $516B, $4E5D: Result := True;                                  // 零〇一二两三四五六七八九
    $5341, $767E, $5343, $4E07, $4EBF: Result := True;             // 十百千万亿
    $70B9, $534A: Result := True;                                  // 点半
  else
    Result := False;
  end;
end;

// Digit value of a Chinese numeral character; -1 when it is not one.
function CN_Digit_(const C: USystemChar): Integer;
var
  v: Integer;
begin
  v := Ord(C);
  case v of
    $96F6, $3007: Result := 0;  // 零 〇
    $4E00: Result := 1;
    $4E8C, $4E24: Result := 2;
    $4E09: Result := 3;
    $56DB: Result := 4;
    $4E94: Result := 5;
    $516D: Result := 6;
    $4E03: Result := 7;
    $516B: Result := 8;
    $4E5D: Result := 9;
  else
    Result := -1;
  end;
end;

// Unit value of a Chinese numeral character; 0 when it is not one.
function CN_Unit_(const C: USystemChar): Int64;
var
  v: Integer;
begin
  v := Ord(C);
  case v of
    $5341: Result := 10;
    $767E: Result := 100;
    $5343: Result := 1000;
    $4E07: Result := 10000;
    $4EBF: Result := 100000000;
  else
    Result := 0;
  end;
end;

function NLP_Parse_CN_Number_(const S: USystemString; Start: Integer;
  out Value: Double; out Len: Integer): Boolean;
var
  i, L, d: Integer;
  total, section, num, last_unit: Int64;
  has_num, saw_unit, allow_short: Boolean;
  frac, frac_scale: Double;
  u: Int64;
  c: USystemChar;
begin
  Value := 0;
  Len := 0;
  L := Length(S);
  i := Start;
  if (i < 1) or (i > L) then
      Exit(False);
  if not NLP_Is_CN_Num_Char_(S[i]) then
      Exit(False);

  // 半 on its own is one half, and it never mixes with the unit grammar.
  if Ord(S[i]) = $534A then
    begin
      Value := 0.5;
      Len := 1;
      Exit(True);
    end;

  total := 0;
  section := 0;
  num := -1;
  last_unit := 0;
  saw_unit := False;
  allow_short := True;
  frac := 0;
  frac_scale := 0;

  while i <= L do
    begin
      c := S[i];
      if Ord(c) = $70B9 then
        begin
          // 点: everything after it is read digit by digit.
          if num >= 0 then
            begin
              section := section + num;
              num := -1;
            end;
          Inc(i);
          frac_scale := 1;
          while (i <= L) and (NLP_Is_CN_Num_Char_(S[i])) and (CN_Digit_(S[i]) >= 0) do
            begin
              frac := frac * 10 + CN_Digit_(S[i]);
              frac_scale := frac_scale * 10;
              Inc(i);
            end;
          Break;
        end;
      if Ord(c) = $534A then
        begin
          // 半 may follow a unit: 三天半.  It ends the run.
          if (num < 0) and (not saw_unit) then
            begin
              num := 0;
              allow_short := False;
            end;
          frac := 5;
          frac_scale := 10;
          Inc(i);
          Break;
        end;
      d := CN_Digit_(c);
      if d >= 0 then
        begin
          num := d;
          if d = 0 then
              allow_short := False;
          Inc(i);
          Continue;
        end;
      u := CN_Unit_(c);
      if u > 0 then
        begin
          if u >= 10000 then
            begin
              if num < 0 then
                  num := 0;
              if u = 10000 then
                begin
                  section := (section + num) * 10000;
                  total := total + section;
                  section := 0;
                end
              else
                begin
                  total := (total + section + num) * 100000000;
                  section := 0;
                end;
              num := -1;
              last_unit := 0;
            end
          else
            begin
              if num < 0 then
                  num := 1;   // 十二 means 12, not 102
              section := section + num * u;
              num := -1;
              last_unit := u;
            end;
          saw_unit := True;
          Inc(i);
          Continue;
        end;
      Break;
    end;

  has_num := (num >= 0);
  if has_num then
    begin
      if saw_unit and allow_short and (last_unit >= 100) then
          // 一百五 / 两千五 / 三万五: the spoken form drops the lower unit.
          section := section + num * (last_unit div 10)
      else
          section := section + num;
    end;

  Value := total + section;
  if frac_scale > 0 then
      Value := Value + frac / frac_scale;
  Len := i - Start;
  Result := Len > 0;
end;

end.
