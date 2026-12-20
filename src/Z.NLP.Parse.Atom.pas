{ ******************************************************************************
  * Z.NLP.Parse.Atom - position anchored scanners for Chinese and English text
  *
  * Every function here answers one question: "does one of these start exactly
  * at character Pos of this text, and what is it?"  Nothing searches, nothing
  * guesses a nearby position, nothing looks at the characters before Pos - that
  * is the caller's job (NLP_Find_All_ walks a text and calls these, the pattern
  * engine calls them from inside a rule).  The separation is what makes a rule
  * composable: a probe and a scan see the same thing.
  *
  * ===========================================================================
  * What an atom knows
  * ===========================================================================
  *   number    45 / 45.5 / 1,234.50 / -3 / 三点五 / 一百二十三 / 3万
  *   amount    45.5元 / ¥45.5 / 3万元 / 1.5亿元 / 45.5 RMB / 45.5美元
  *   quantity  3件 / 2.5kg / 10 台 / 500毫升
  *   percent   45% / 45.5％ / 百分之四十五
  *   date      2026-11-30 / 2026/11/30 / 2026.11.30 / 2026年11月30日 /
  *             11月30日 (borrows NLP_Parse_Default_Year) / 2026年11月
  *   time      14:30 / 14:30:15 / 下午三点 / 上午9点30分 / 15时
  *   duration  3天 / 两周 / 1.5小时 / 30分钟 / 半年 / 一个季度
  *   range     3-5天 / 10~20个 / 100至200元 / 2026-11-01 至 2026-11-30
  *   ids       手机 / 座机 / 身份证 / 邮箱 / 网址 / 订单号 / 编码
  *   text      %han (Chinese run), %word (latin run), %quoted (quoted span)
  *
  * ===========================================================================
  * Normalisation rules (the contract with the rest of the kit)
  * ===========================================================================
  *   - Money folds the multiplier into Number: 3万元 is 30000, and Unit_ says
  *     元.  Raw keeps 3万元, so a report can show both.
  *   - A date never invents a year: 11月30日 with Default_Year = 0 becomes
  *     '--11-30', and a caller that wants a year sets it once.
  *   - Time Number is seconds since midnight, so 14:30 sorts and subtracts.
  *   - Duration Number2 is seconds, so 1.5小时 is 5400.
  *   - Range Number is the lower bound and Number2 the upper bound.
  *   - Every Norm is plain: '45.5元', '2026-11-30', '15:00', '3..5天'.  It is
  *     built for CSV cells, not for human prose.
  ****************************************************************************** }
unit Z.NLP.Parse.Atom;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Parse.Core;

type
  // The atom vocabulary a pattern can name with %name.
  TNLP_AtomKind = (atInt, atNum, atAmount, atQuantity, atPercent, atDate,
    atTime, atDuration, atRange, atPhone, atTel, atID, atEmail, atUrl,
    atOrder, atCode, atHan, atWord, atSpace, atNewline, atAny, atPunct,
    atQuoted);

  TNLP_AtomKindSet = set of TNLP_AtomKind;

{ -------------------------------------------------------------------------- }
{ The scanners.  Pos is 1 based; Pos > Length(S) is never an error, it just    }
{ fails.  On success V carries Raw / Norm / Number / Start / Len.             }
{ -------------------------------------------------------------------------- }
function NLP_Scan_Number_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Int_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Amount_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Quantity_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Percent_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Date_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Time_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Duration_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Range_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Phone_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Tel_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_ID_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Email_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Url_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Order_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Code_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Han_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Word_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
function NLP_Scan_Quoted_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;

{ -------------------------------------------------------------------------- }
{ Names and dispatch - what the pattern compiler talks to                     }
{ -------------------------------------------------------------------------- }
// 'num' -> atNum.  Long spellings are accepted too: number, qty, pct, dur,
// ws, nl, any, quoted, tel, id, url, email, order, code, han, word.
function NLP_Atom_Kind_Of_(const Name_: USystemString; out Kind: TNLP_AtomKind): Boolean;
function NLP_Atom_Name_(const Kind: TNLP_AtomKind): USystemString;
// The value kind an atom produces, used to label a capture's value.
function NLP_Atom_Value_Kind_(const Kind: TNLP_AtomKind): TNLP_ValueKind;
// One entry point for all of the above.
function NLP_Atom_Scan_(const Kind: TNLP_AtomKind; const S: USystemString;
  Pos: Integer; out V: TNLP_Value): Boolean;
// True for the atoms that need a word boundary when a text is walked left to
// right: the digits inside SKU123 are not a number.
function NLP_Atom_Needs_Boundary_(const Kind: TNLP_AtomKind): Boolean;

{ -------------------------------------------------------------------------- }
{ Walking a text                                                             }
{ -------------------------------------------------------------------------- }
// Every place Kind occurs in S, left to right, non overlapping.
// Max_Items = 0 means no limit.  Returns the number of items written.
function NLP_Find_All_(const S: USystemString; const Kind: TNLP_AtomKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer = 0): Integer;
// The same for a value kind, mapping it to the atom that produces it.
function NLP_Find_All_Values_(const S: USystemString; const Kind: TNLP_ValueKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer = 0): Integer;

// A date glued to a time is normally one value: a schedule line says
// 2026-11-30 14:30 and splitting it needs a second column.  Set this to False
// when the date field really must hold only the day - then '2026-11-30 14:30'
// scans as a date and leaves ' 14:30' for the next atom.
var
  NLP_Parse_Date_Keep_Time: Boolean = True;

// Unit tables, exposed because a caller often needs to ask the same question
// outside a scan.
function NLP_Is_Time_Word_(const W: USystemString; out Seconds: Double): Boolean;
function NLP_Is_Quantity_Word_(const W: USystemString): Boolean;
function NLP_Is_Currency_Word_(const W: USystemString; out Canonical: USystemString): Boolean;

implementation

var
  // Built once in the initialization section from source literals.  A typed
  // constant array of USystemString is not portable across the two compilers,
  // and a dynamic table keeps the setup in one place.
  Currency_Words: array of USystemString;      // as written in a text
  Currency_Canon: array of USystemString;      // folded form, same index
  Time_Words: array of USystemString;
  Time_Secs: array of Double;
  Unit_Words: array of USystemString;          // counters that are not time

procedure Add_Pair_(const Word_, Canon_: USystemString);
var
  n: Integer;
begin
  n := Length(Currency_Words);
  SetLength(Currency_Words, n + 1);
  SetLength(Currency_Canon, n + 1);
  Currency_Words[n] := Word_;
  Currency_Canon[n] := Canon_;
end;

procedure Add_Time_(const Word_: USystemString; const Secs: Double);
var
  n: Integer;
begin
  n := Length(Time_Words);
  SetLength(Time_Words, n + 1);
  SetLength(Time_Secs, n + 1);
  Time_Words[n] := Word_;
  Time_Secs[n] := Secs;
end;

procedure Add_Unit_(const Word_: USystemString);
var
  n: Integer;
begin
  n := Length(Unit_Words);
  SetLength(Unit_Words, n + 1);
  Unit_Words[n] := Word_;
end;

// Longest match of S[Pos..] against Tbl.  Returns the character count (0 for a
// miss) and the index of the winning entry.  Longest wins, so 公斤 never comes
// back as 斤 and 万美元 never as 美元.
function Table_Longest_(const S: USystemString; Pos: Integer;
  const Tbl: array of USystemString; out Idx: Integer): Integer;
var
  i, bl, best: Integer;
begin
  Result := 0;
  Idx := -1;
  bl := 0;
  for i := 0 to High(Tbl) do
    begin
      best := Length(Tbl[i]);
      if (best > bl) and (Pos + best - 1 <= Length(S)) and
        (Copy(S, Pos, best) = Tbl[i]) then
        begin
          bl := best;
          Idx := i;
        end;
    end;
  Result := bl;
end;

function Is_Digit_Run_(const S: USystemString; Pos, Count: Integer): Boolean;
var
  i: Integer;
begin
  if (Pos < 1) or (Pos + Count - 1 > Length(S)) then
      Exit(False);
  for i := 0 to Count - 1 do
      if not NLP_Is_Digit_(S[Pos + i]) then
          Exit(False);
  Result := True;
end;

function Digits_To_Int_(const S: USystemString; Pos, Count: Integer): Integer;
var
  i, d: Integer;
begin
  Result := 0;
  for i := 0 to Count - 1 do
    begin
      d := NLP_Digit_Value_(S[Pos + i]);
      if d < 0 then
          Exit(-1);
      Result := Result * 10 + d;
    end;
end;

function Days_In_Month_(const Year, Month: Integer): Integer;
begin
  case Month of
    1, 3, 5, 7, 8, 10, 12: Result := 31;
    4, 6, 9, 11: Result := 30;
    2:
      if ((Year mod 4 = 0) and (Year mod 100 <> 0)) or (Year mod 400 = 0) then
          Result := 29
      else
          Result := 28;
  else
    Result := 0;
  end;
end;

{ -------------------------------------------------------------------------- }
{ numbers                                                                    }
{ -------------------------------------------------------------------------- }

// Reads an ASCII or full width number at Pos without a sign.  Thousands
// separators are accepted only in proper groups of three.
function Scan_Digits_(const S: USystemString; Pos: Integer; out Value: Double;
  out Len, Int_Digits: Integer; out Has_Dot: Boolean): Boolean;
var
  i, L, nd, fd, d: Integer;
  ip, frac, scale: Double;
  Sep_: USystemChar;
begin
  Value := 0;
  Len := 0;
  Int_Digits := 0;
  Has_Dot := False;
  i := Pos;
  L := Length(S);
  ip := 0;
  nd := 0;
  while i <= L do
    begin
      d := NLP_Digit_Value_(S[i]);
      if d >= 0 then
        begin
          ip := ip * 10 + d;
          Inc(nd);
          Inc(i);
          Continue;
        end;
      // A grouping separator counts only when exactly three digits follow it.
      Sep_ := S[i];
      if (nd > 0) and ((Ord(Sep_) = 44) or (Ord(Sep_) = $FF0C)) and
        Is_Digit_Run_(S, i + 1, 3) and not Is_Digit_Run_(S, i + 4, 1) then
        begin
          Inc(i);
          Continue;
        end;
      Break;
    end;
  if nd = 0 then
      Exit(False);
  Int_Digits := nd;
  frac := 0;
  scale := 1;
  fd := 0;
  if (i <= L) and ((Ord(S[i]) = 46) or (Ord(S[i]) = $FF0E)) and
    Is_Digit_Run_(S, i + 1, 1) then
    begin
      Has_Dot := True;
      Inc(i);
      while (i <= L) and (NLP_Digit_Value_(S[i]) >= 0) do
        begin
          frac := frac * 10 + NLP_Digit_Value_(S[i]);
          scale := scale * 10;
          Inc(fd);
          Inc(i);
        end;
    end;
  Value := ip + frac / scale;
  Len := i - Pos;
  Result := True;
end;

function Scan_Number_(const S: USystemString; Pos: Integer; out V: TNLP_Value;
  const Int_Only: Boolean): Boolean;
var
  i, L, len_, idig: Integer;
  val, mag, cn: Double;
  neg, has_dot: Boolean;
  cnlen: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  if (Pos < 1) or (Pos > L) then
      Exit(False);

  // Chinese numerals first: the digit scanner never starts a run on 一.
  if NLP_Is_CN_Num_Char_(S[Pos]) then
    begin
      if not NLP_Parse_CN_Number_(S, Pos, cn, cnlen) then
          Exit(False);
      V.Kind := vkNumber;
      V.Number := cn;
      V.Start := Pos;
      V.Len := cnlen;
      V.Raw := NLP_Slice_(S, Pos, cnlen);
      V.Norm := NLP_Double_To_Text_(cn);
      Exit(True);
    end;

  i := Pos;
  neg := False;
  if (Ord(S[i]) = 45) or (Ord(S[i]) = $2212) then
    begin
      neg := True;
      Inc(i);
    end
  else if Ord(S[i]) = 43 then
      Inc(i);
  if not Scan_Digits_(S, i, val, len_, idig, has_dot) then
      Exit(False);
  if Int_Only and has_dot then
      Exit(False);
  Inc(i, len_);

  // A magnitude suffix folds into the number: 3万 is 30000.  Only 万 and 亿,
  // because 3千 is not how a Chinese text writes three thousand.
  mag := 1;
  if i <= L then
    begin
      if Ord(S[i]) = $4E07 then
        begin
          mag := 10000;
          Inc(i);
        end
      else if Ord(S[i]) = $4EBF then
        begin
          mag := 100000000;
          Inc(i);
        end;
    end;

  if neg then
      val := -val;
  V.Kind := vkNumber;
  V.Number := val * mag;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := NLP_Double_To_Text_(V.Number);
  Result := True;
end;

function NLP_Scan_Number_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
begin
  Result := Scan_Number_(S, Pos, V, False);
end;

function NLP_Scan_Int_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
begin
  Result := Scan_Number_(S, Pos, V, True);
  if Result then
      V.Kind := vkInt;
end;

{ -------------------------------------------------------------------------- }
{ money, quantity, percent                                                   }
{ -------------------------------------------------------------------------- }

function NLP_Scan_Amount_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, n, idx, idig: Integer;
  num: TNLP_Value;
  canon: USystemString;
  val: Double;
  len_: Integer;
  has_dot: Boolean;
begin
  V := Default(TNLP_Value);
  if (Pos < 1) or (Pos > Length(S)) then
      Exit(False);

  // Prefix sign: ¥45.5 / $45.5 / ￥45.5.  Only a single character prefix is
  // tried, so 美元45 never reads backwards.
  n := Table_Longest_(S, Pos, Currency_Words, idx);
  if n = 1 then
    begin
      i := NLP_Skip_Spaces_(S, Pos + 1);
      if Scan_Digits_(S, i, val, len_, idig, has_dot) then
        begin
          canon := Currency_Canon[idx];
          V.Kind := vkAmount;
          V.Number := val;
          V.Unit_ := canon;
          V.Start := Pos;
          V.Len := i + len_ - Pos;
          V.Raw := NLP_Slice_(S, Pos, V.Len);
          V.Norm := NLP_Double_To_Text_(V.Number) + canon;
          Exit(True);
        end;
    end;

  if not Scan_Number_(S, Pos, num, False) then
      Exit(False);
  i := NLP_Skip_Spaces_(S, Pos + num.Len);
  n := Table_Longest_(S, i, Currency_Words, idx);
  if n = 0 then
      Exit(False);
  canon := Currency_Canon[idx];
  V.Kind := vkAmount;
  V.Number := num.Number;
  V.Unit_ := canon;
  V.Start := Pos;
  V.Len := i + n - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := NLP_Double_To_Text_(V.Number) + canon;
  Result := True;
end;

function NLP_Scan_Quantity_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, n, idx, ti: Integer;
  num: TNLP_Value;
begin
  V := Default(TNLP_Value);
  if not Scan_Number_(S, Pos, num, False) then
      Exit(False);
  i := NLP_Skip_Spaces_(S, Pos + num.Len);
  n := Table_Longest_(S, i, Unit_Words, idx);
  if n = 0 then
    begin
      n := Table_Longest_(S, i, Time_Words, ti);
      if n = 0 then
          Exit(False);
      V.Unit_ := Time_Words[ti];
      V.Number2 := num.Number * Time_Secs[ti];
    end
  else
    begin
      V.Unit_ := Unit_Words[idx];
      V.Number2 := 0;
    end;
  V.Kind := vkQuantity;
  V.Number := num.Number;
  V.Start := Pos;
  V.Len := i + n - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := NLP_Double_To_Text_(V.Number) + V.Unit_;
  Result := True;
end;

function NLP_Scan_Percent_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i: Integer;
  num: TNLP_Value;
  cn: Double;
  cnlen: Integer;
begin
  V := Default(TNLP_Value);
  // 百分之四十五
  if NLP_Match_Lit_(S, Pos, '百分之', True) then
    begin
      i := Pos + 3;
      if NLP_Parse_CN_Number_(S, i, cn, cnlen) then
        begin
          V.Kind := vkPercent;
          V.Number := cn;
          V.Start := Pos;
          V.Len := 3 + cnlen;
          V.Raw := NLP_Slice_(S, Pos, V.Len);
          V.Norm := NLP_Double_To_Text_(cn) + '%';
          Exit(True);
        end;
    end;
  if not Scan_Number_(S, Pos, num, False) then
      Exit(False);
  i := Pos + num.Len;
  if (i <= Length(S)) and ((Ord(S[i]) = 37) or (Ord(S[i]) = $FF05)) then
    begin
      V.Kind := vkPercent;
      V.Number := num.Number;
      V.Start := Pos;
      V.Len := num.Len + 1;
      V.Raw := NLP_Slice_(S, Pos, V.Len);
      V.Norm := NLP_Double_To_Text_(num.Number) + '%';
      Exit(True);
    end;
  // 百分点 is a different unit, not a percent sign; leave it to the caller.
  Result := False;
end;

{ -------------------------------------------------------------------------- }
{ date and time                                                              }
{ -------------------------------------------------------------------------- }

// Reads 2026-11-30 / 2026/11/30 / 2026.11.30 / 2026年11月30日 / 11月30日.
// D = 0 means the text only named a month.
function Read_Date_(const S: USystemString; Pos: Integer;
  out oY, oM, oD, oLen: Integer): Boolean;
var
  i, L, y, m, d, n: Integer;
  sep1: USystemChar;
begin
  Result := False;
  oY := 0; oM := 0; oD := 0; oLen := 0;
  L := Length(S);
  i := Pos;

  // 2026-11-30, 2026/11/30, 2026.11.30
  if Is_Digit_Run_(S, i, 4) and (i + 4 <= L) then
    begin
      sep1 := S[i + 4];
      if (Ord(sep1) = 45) or (Ord(sep1) = 47) or (Ord(sep1) = 46) then
        begin
          y := Digits_To_Int_(S, i, 4);
          n := i + 5;
          if Is_Digit_Run_(S, n, 1) then
            begin
              if Is_Digit_Run_(S, n, 2) then
                  m := Digits_To_Int_(S, n, 2)
              else
                  m := Digits_To_Int_(S, n, 1);
              if Is_Digit_Run_(S, n, 2) then
                  Inc(n, 2)
              else
                  Inc(n, 1);
              if (n <= L) and (S[n] = sep1) then
                begin
                  Inc(n);
                  if Is_Digit_Run_(S, n, 1) then
                    begin
                      if Is_Digit_Run_(S, n, 2) then
                          d := Digits_To_Int_(S, n, 2)
                      else
                          d := Digits_To_Int_(S, n, 1);
                      if Is_Digit_Run_(S, n, 2) then
                          Inc(n, 2)
                      else
                          Inc(n, 1);
                      if (y > 0) and (m >= 1) and (m <= 12) and
                        (d >= 1) and (d <= Days_In_Month_(y, m)) then
                        begin
                          oY := y; oM := m; oD := d; oLen := n - Pos;
                          Exit(True);
                        end;
                      Exit(False);
                    end;
                end;
              // Month precision: 2026-11
              if (y > 0) and (m >= 1) and (m <= 12) then
                begin
                  oY := y; oM := m; oD := 0; oLen := n - Pos;
                  Exit(True);
                end;
            end;
          Exit(False);
        end;
    end;

  // 2026年11月30日 / 2026年11月
  if Is_Digit_Run_(S, i, 4) and (i + 4 <= L) and (Ord(S[i + 4]) = $5E74) then
    begin
      y := Digits_To_Int_(S, i, 4);
      n := i + 5;
      if Is_Digit_Run_(S, n, 1) then
        begin
          if Is_Digit_Run_(S, n, 2) then
              m := Digits_To_Int_(S, n, 2)
          else
              m := Digits_To_Int_(S, n, 1);
          if Is_Digit_Run_(S, n, 2) then
              Inc(n, 2)
          else
              Inc(n, 1);
          if (n <= L) and (Ord(S[n]) = $6708) then
            begin
              Inc(n);
              if (m < 1) or (m > 12) then
                  Exit(False);
              if Is_Digit_Run_(S, n, 1) then
                begin
                  if Is_Digit_Run_(S, n, 2) then
                      d := Digits_To_Int_(S, n, 2)
                  else
                      d := Digits_To_Int_(S, n, 1);
                  if Is_Digit_Run_(S, n, 2) then
                      Inc(n, 2)
                  else
                      Inc(n, 1);
                  if (n <= L) and (Ord(S[n]) = $65E5) then
                      Inc(n);
                  if (d < 1) or (d > Days_In_Month_(y, m)) then
                      Exit(False);
                  oY := y; oM := m; oD := d; oLen := n - Pos;
                  Exit(True);
                end;
              oY := y; oM := m; oD := 0; oLen := n - Pos;
              Exit(True);
            end;
        end;
      // 2026年 on its own is a year, not a date.
    end;

  // 11月30日 - the month-day form, which borrows the default year.
  if Is_Digit_Run_(S, i, 1) then
    begin
      n := i;
      if Is_Digit_Run_(S, n, 2) then
          m := Digits_To_Int_(S, n, 2)
      else
          m := Digits_To_Int_(S, n, 1);
      if Is_Digit_Run_(S, n, 2) then
          Inc(n, 2)
      else
          Inc(n, 1);
      if (n <= L) and (Ord(S[n]) = $6708) and Is_Digit_Run_(S, n + 1, 1) then
        begin
          Inc(n);
          if Is_Digit_Run_(S, n, 2) then
              d := Digits_To_Int_(S, n, 2)
          else
              d := Digits_To_Int_(S, n, 1);
          if Is_Digit_Run_(S, n, 2) then
              Inc(n, 2)
          else
              Inc(n, 1);
          if (n <= L) and (Ord(S[n]) = $65E5) then
              Inc(n);
          if (m >= 1) and (m <= 12) and (d >= 1) and
            (d <= Days_In_Month_(NLP_Parse_Default_Year or 2000, m)) then
            begin
              oY := NLP_Parse_Default_Year; oM := m; oD := d; oLen := n - Pos;
              Exit(True);
            end;
        end;
      // 11月 alone is a month name, not a date.
    end;
end;

// Length of the Chinese numeral head at Pos.  It stops at 点 and 半, because
// those belong to the clock rather than to the number: 三点 means three
// o'clock, while the numeral parser alone would read it as 3.5.
function CN_Head_Len_(const S: USystemString; Pos: Integer): Integer;
var
  i: Integer;
begin
  i := Pos;
  while (i <= Length(S)) and NLP_Is_CN_Num_Char_(S[i]) and
    (Ord(S[i]) <> $70B9) and (Ord(S[i]) <> $534A) do
      Inc(i);
  Result := i - Pos;
end;
// Reads 14:30 / 14:30:15 / 下午三点 / 上午9点30分 / 3点半 / 15时.
function Read_Time_(const S: USystemString; Pos: Integer;
  out oH, oMi, oSe, oLen: Integer): Boolean;
var
  i, L, n, h, m, sec, modi, cnlen: Integer;
  hv: Double;
  has_colon: Boolean;
begin
  Result := False;
  oH := 0; oMi := 0; oSe := 0; oLen := 0;
  L := Length(S);
  i := Pos;
  modi := 0;   // 0 none, 1 am, 2 pm, 3 noon

  if NLP_Match_Lit_(S, i, '上午', True) or NLP_Match_Lit_(S, i, '早上', True) or
    NLP_Match_Lit_(S, i, '早晨', True) or NLP_Match_Lit_(S, i, '凌晨', True) then
    begin
      modi := 1;
      Inc(i, 2);
    end
  else if NLP_Match_Lit_(S, i, '下午', True) or NLP_Match_Lit_(S, i, '晚上', True) or
    NLP_Match_Lit_(S, i, '傍晚', True) or NLP_Match_Lit_(S, i, '夜间', True) then
    begin
      modi := 2;
      Inc(i, 2);
    end
  else if NLP_Match_Lit_(S, i, '中午', True) then
    begin
      modi := 3;
      Inc(i, 2);
    end;

  // The hour is either digits or a Chinese numeral: 14:30, 下午三点.
  if Is_Digit_Run_(S, i, 1) then
    begin
      n := i;
      if Is_Digit_Run_(S, n, 2) then
          h := Digits_To_Int_(S, n, 2)
      else
          h := Digits_To_Int_(S, n, 1);
      if Is_Digit_Run_(S, n, 2) then
          Inc(n, 2)
      else
          Inc(n, 1);
    end
  else if CN_Head_Len_(S, i) > 0 then
    begin
      cnlen := CN_Head_Len_(S, i);
      if not NLP_Parse_CN_Number_(Copy(S, i, cnlen), 1, hv, n) then
          Exit(False);
      h := Round(hv);
      if Abs(hv - h) > 1e-6 then
          Exit(False);
      n := i + cnlen;
    end
  else
      Exit(False);

  m := 0;
  sec := 0;
  has_colon := False;

  if (n <= L) and ((Ord(S[n]) = 58) or (Ord(S[n]) = $FF1A)) and
    Is_Digit_Run_(S, n + 1, 1) then
    begin
      has_colon := True;
      Inc(n);
      m := Digits_To_Int_(S, n, 2);
      Inc(n, 2);
      if (n <= L) and ((Ord(S[n]) = 58) or (Ord(S[n]) = $FF1A)) and
        Is_Digit_Run_(S, n + 1, 1) then
        begin
          Inc(n);
          sec := Digits_To_Int_(S, n, 2);
          Inc(n, 2);
        end;
    end
  else if (n <= L) and ((Ord(S[n]) = $70B9) or (Ord(S[n]) = $65F6)) then
    begin
      // 三点 / 3点30分 / 3点半 / 三点零五分 / 15时
      Inc(n);
      if (n <= L) and (Ord(S[n]) = $534A) then
        begin
          m := 30;
          Inc(n);
        end
      else if Is_Digit_Run_(S, n, 1) then
        begin
          if Is_Digit_Run_(S, n, 2) then
              m := Digits_To_Int_(S, n, 2)
          else
              m := Digits_To_Int_(S, n, 1) * 10;
          if Is_Digit_Run_(S, n, 2) then
              Inc(n, 2)
          else
              Inc(n, 1);
          if (n <= L) and (Ord(S[n]) = $5206) then
              Inc(n);
        end
      else if CN_Head_Len_(S, n) > 0 then
        begin
          cnlen := CN_Head_Len_(S, n);
          if NLP_Parse_CN_Number_(Copy(S, n, cnlen), 1, hv, cnlen) then
            begin
              m := Round(hv);
              Inc(n, CN_Head_Len_(S, n));
              if (n <= L) and (Ord(S[n]) = $5206) then
                  Inc(n);
            end;
        end;
    end
  else if not has_colon then
      Exit(False);   // a bare number is not a time

  if (modi = 2) and (h < 12) then
      Inc(h, 12)
  else if (modi = 3) and (h < 12) then
      Inc(h, 12);
  if (h > 23) or (m > 59) or (sec > 59) then
      Exit(False);
  oH := h; oMi := m; oSe := sec; oLen := n - Pos;
  Result := True;
end;

function NLP_Scan_Date_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  y, m, d, len_, p, h, mi, se, tlen, skip: Integer;
begin
  V := Default(TNLP_Value);
  if not Read_Date_(S, Pos, y, m, d, len_) then
      Exit(False);
  V.Kind := vkDate;
  V.Start := Pos;
  if d = 0 then
      V.Norm := Copy(NLP_ISO_Date_(y, m, 1), 1, 7)   // month precision: 2026-11
  else
      V.Norm := NLP_ISO_Date_(y, m, d);

  // A date followed by a time keeps the time in the same value: a schedule
  // line says 2026-11-30 14:30, and splitting it would need a second column.
  p := Pos + len_;
  if NLP_Parse_Date_Keep_Time and (p <= Length(S)) and
    ((S[p] = ' ') or (S[p] = 'T') or (S[p] = '　')) then
    begin
      skip := NLP_Skip_Spaces_(S, p);
      if Read_Time_(S, skip, h, mi, se, tlen) then
        begin
          Inc(len_, skip - p + tlen);
          V.Norm := V.Norm + ' ' + NLP_HHMM_(h, mi, se);
          V.Number := h * 3600 + mi * 60 + se;
        end;
    end;

  V.Len := len_;
  V.Raw := NLP_Slice_(S, Pos, len_);
  Result := True;
end;

function NLP_Scan_Time_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  h, mi, se, len_: Integer;
begin
  V := Default(TNLP_Value);
  if not Read_Time_(S, Pos, h, mi, se, len_) then
      Exit(False);
  V.Kind := vkTime;
  V.Start := Pos;
  V.Len := len_;
  V.Raw := NLP_Slice_(S, Pos, len_);
  V.Norm := NLP_HHMM_(h, mi, se);
  V.Number := h * 3600 + mi * 60 + se;
  Result := True;
end;

{ -------------------------------------------------------------------------- }
{ duration and range                                                         }
{ -------------------------------------------------------------------------- }

function NLP_Scan_Duration_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, n, ti: Integer;
  num: TNLP_Value;
  half: Boolean;
  amount, secs: Double;
  unit_: USystemString;
begin
  V := Default(TNLP_Value);
  num := Default(TNLP_Value);
  half := False;
  i := Pos;
  // 半小时 / 半天 / 半年
  if NLP_Match_Lit_(S, i, '半', True) then
    begin
      half := True;
      Inc(i);
      num.Number := 0.5;
      num.Len := 1;
      num.Start := Pos;
    end
  else if not Scan_Number_(S, i, num, False) then
      Exit(False);

  i := NLP_Skip_Spaces_(S, num.Start + num.Len);
  if half then
      amount := 0.5
  else
      amount := num.Number;

  unit_ := '';
  secs := 0;
  // 一个月 / 一个星期: the counter sits between the number and the unit.
  if NLP_Match_Lit_(S, i, '个', True) then
    begin
      Inc(i);
      if NLP_Match_Lit_(S, i, '星期', True) then
        begin
          unit_ := '星期';
          secs := 604800;
          Inc(i, 2);
        end
      else if NLP_Match_Lit_(S, i, '月', True) then
        begin
          unit_ := '个月';
          secs := 2592000;
          Inc(i);
        end
      else
          Exit(False);
    end
  else
    begin
      n := Table_Longest_(S, i, Time_Words, ti);
      if n = 0 then
          Exit(False);
      unit_ := Time_Words[ti];
      secs := Time_Secs[ti];
      Inc(i, n);
    end;

  V.Kind := vkDuration;
  V.Number := amount;
  V.Unit_ := unit_;
  V.Number2 := amount * secs;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := NLP_Double_To_Text_(amount) + unit_;
  Result := True;
end;

function NLP_Scan_Range_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  lo, hi: TNLP_Value;
  p, sep_len: Integer;
  sep_ok: Boolean;

  // A local dispatcher so the same code runs for both bounds.
  function Bound_(const At: Integer; out R: TNLP_Value): Boolean;
  begin
    R := Default(TNLP_Value);
    Result := NLP_Scan_Date_(S, At, R);
    if not Result then
        Result := NLP_Scan_Amount_(S, At, R);
    if not Result then
        Result := NLP_Scan_Duration_(S, At, R);
    if not Result then
        Result := NLP_Scan_Quantity_(S, At, R);
    if not Result then
        Result := NLP_Scan_Number_(S, At, R);
  end;

begin
  V := Default(TNLP_Value);
  if not Bound_(Pos, lo) then
      Exit(False);
  p := NLP_Skip_Spaces_(S, lo.Start + lo.Len);
  sep_len := 0;
  sep_ok := False;
  if p <= Length(S) then
    begin
      case Ord(S[p]) of
        126, $FF5E, $2014, $2013, $2012, 45, $FF0D:   // ~ ～ — – ‒ - －
          begin
            sep_len := 1;
            sep_ok := True;
          end;
        $81F3, $5230:                                  // 至 到
          begin
            sep_len := 1;
            sep_ok := True;
          end;
      end;
    end;
  if not sep_ok then
      Exit(False);
  p := NLP_Skip_Spaces_(S, p + sep_len);
  if not Bound_(p, hi) then
      Exit(False);
  // Both ends must agree on type, with one exception: 3-5天 writes the unit
  // once, at the end, and both bounds inherit it.
  if hi.Kind <> lo.Kind then
    begin
      if (lo.Kind = vkNumber) and ((hi.Kind = vkQuantity) or
        (hi.Kind = vkDuration) or (hi.Kind = vkAmount)) then
        begin
          lo.Kind := hi.Kind;
          lo.Unit_ := hi.Unit_;
        end
      else if (hi.Kind = vkNumber) and ((lo.Kind = vkQuantity) or
        (lo.Kind = vkDuration)) then
          hi.Kind := lo.Kind
      else
          Exit(False);
    end;

  V.Kind := vkRange;
  V.Number := lo.Number;
  V.Number2 := hi.Number;
  V.Unit_ := lo.Unit_;
  V.Start := Pos;
  V.Len := hi.Start + hi.Len - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  if lo.Kind = vkDate then
      V.Norm := lo.Norm + '..' + hi.Norm
  else if lo.Unit_ <> '' then
      V.Norm := NLP_Double_To_Text_(lo.Number) + '..' +
        NLP_Double_To_Text_(hi.Number) + lo.Unit_
  else
      V.Norm := NLP_Double_To_Text_(lo.Number) + '..' + NLP_Double_To_Text_(hi.Number);
  Result := True;
end;

{ -------------------------------------------------------------------------- }
{ identifiers                                                                }
{ -------------------------------------------------------------------------- }

// Digits of a phone, tolerating -, space, and +86.  Stops at the first
// character that cannot belong to a phone number.
function Scan_Phone_Digits_(const S: USystemString; Pos: Integer;
  out Digits_: string; out Len: Integer): Boolean;
var
  i, L, k, d: Integer;
begin
  Digits_ := '';
  Len := 0;
  i := Pos;
  L := Length(S);
  if (i + 2 <= L) and (S[i] = '+') and (S[i + 1] = '8') and (S[i + 2] = '6') then
      Inc(i, 3);
  k := 0;
  while (i <= L) and (k < 11) do
    begin
      d := NLP_Digit_Value_(S[i]);
      if d >= 0 then
        begin
          Digits_ := Digits_ + Char(48 + d);
          Inc(k);
          Inc(i);
          Continue;
        end;
      if ((Ord(S[i]) = 45) or NLP_Is_Space_(S[i])) and (i + 1 <= L) and
        (NLP_Digit_Value_(S[i + 1]) >= 0) then
        begin
          Inc(i);
          Continue;
        end;
      Break;
    end;
  Len := i - Pos;
  Result := k = 11;
end;

function NLP_Scan_Phone_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  dig: string;
  len_, i: Integer;
begin
  V := Default(TNLP_Value);
  if not Scan_Phone_Digits_(S, Pos, dig, len_) then
      Exit(False);
  if dig[1] <> '1' then
      Exit(False);
  // A 12th digit means this is a longer number, not a phone.
  i := Pos + len_;
  if (i <= Length(S)) and (NLP_Digit_Value_(S[i]) >= 0) then
      Exit(False);
  V.Kind := vkPhone;
  V.Norm := dig;
  V.Start := Pos;
  V.Len := len_;
  V.Raw := NLP_Slice_(S, Pos, len_);
  Result := True;
end;

function NLP_Scan_Tel_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L, k, seps: Integer;
  dig: string;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  if (i > L) or (S[i] <> '0') then
      Exit(False);
  dig := '';
  // 0 + 3 or 4 area digits
  k := 0;
  while (i <= L) and (NLP_Digit_Value_(S[i]) >= 0) and (k < 4) do
    begin
      dig := dig + Char(48 + NLP_Digit_Value_(S[i]));
      Inc(k);
      Inc(i);
    end;
  if (k < 3) or (k > 4) then
      Exit(False);
  if (i > L) or ((Ord(S[i]) <> 45) and (not NLP_Is_Space_(S[i]))) then
      Exit(False);
  Inc(i);
  // The subscriber number may be grouped: 028-8666 1234 and 028 8666 1234 are
  // the same line, and a clerk who types one of them is not making a mistake.
  // Separators are folded away, digits are counted.
  k := 0;
  seps := 0;
  while i <= L do
    begin
      if NLP_Digit_Value_(S[i]) >= 0 then
        begin
          if k >= 8 then
              Exit(False);
          dig := dig + Char(48 + NLP_Digit_Value_(S[i]));
          Inc(k);
          Inc(i);
        end
      else if (Ord(S[i]) = 45) or NLP_Is_Space_(S[i]) then
        begin
          // a separator only counts when a digit follows it, so a trailing
          // space stays out of the value
          if (i < L) and (NLP_Digit_Value_(S[i + 1]) >= 0) and (k > 0) and (seps < 2) then
            begin
              Inc(seps);
              Inc(i);
            end
          else
              Break;
        end
      else
          Break;
    end;
  if (k < 7) or (k > 8) then
      Exit(False);
  V.Kind := vkTel;
  V.Norm := dig;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  Result := True;
end;

function NLP_Scan_ID_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i: Integer;
  ch: USystemChar;
begin
  V := Default(TNLP_Value);
  if not Is_Digit_Run_(S, Pos, 17) then
      Exit(False);
  i := Pos + 17;
  if i > Length(S) then
      Exit(False);
  ch := S[i];
  if (NLP_Digit_Value_(ch) < 0) and (Ord(ch) <> 88) and (Ord(ch) <> 120) then
      Exit(False);
  if (i + 1 <= Length(S)) and (NLP_Digit_Value_(S[i + 1]) >= 0) then
      Exit(False);
  V.Kind := vkID;
  V.Start := Pos;
  V.Len := 18;
  V.Raw := NLP_Slice_(S, Pos, 18);
  V.Norm := V.Raw;
  if Ord(ch) = 120 then
      V.Norm := Copy(V.Raw, 1, 17) + 'X';
  Result := True;
end;

function NLP_Scan_Email_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L, at_pos, dot_pos, k: Integer;
  ch: USystemChar;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  at_pos := 0;
  while i <= L do
    begin
      ch := S[i];
      if Ord(ch) = 64 then
        begin          // @
          if at_pos <> 0 then
              Exit(False);
          at_pos := i;
          Inc(i);
          Continue;
        end;
      if NLP_Is_Word_Char_(ch) or (Ord(ch) = 46) or (Ord(ch) = 45) or
        (Ord(ch) = 43) or (Ord(ch) = 37) then
        begin
          Inc(i);
          Continue;
        end;
      Break;
    end;
  if (at_pos = 0) or (at_pos = Pos) or (at_pos = i - 1) then
      Exit(False);
  // The last dot after the @ separates the domain from the TLD.
  dot_pos := 0;
  for k := at_pos + 1 to i - 1 do
      if Ord(S[k]) = 46 then
          dot_pos := k;
  if (dot_pos = 0) or (dot_pos >= i - 1) then
      Exit(False);
  if (i - 1) - dot_pos < 2 then
      Exit(False);
  for k := dot_pos + 1 to i - 1 do
      if not NLP_Is_Latin_(S[k]) then
          Exit(False);
  V.Kind := vkEmail;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Url_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L, prefix: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  prefix := 0;
  if NLP_Match_Lit_(S, Pos, 'https://', True) then
      prefix := 8
  else if NLP_Match_Lit_(S, Pos, 'http://', True) then
      prefix := 7
  else if NLP_Match_Lit_(S, Pos, 'ftp://', True) then
      prefix := 6
  else if NLP_Match_Lit_(S, Pos, 'www.', True) then
      prefix := 4;
  if prefix = 0 then
      Exit(False);
  i := Pos + prefix;
  while i <= L do
    begin
      if NLP_Is_Space_(S[i]) or NLP_Is_Newline_(S[i]) or NLP_Is_Han_(S[i]) or
        NLP_Is_CJK_Punct_(S[i]) then
          Break;
      Inc(i);
    end;
  if i - Pos <= prefix + 2 then
      Exit(False);
  V.Kind := vkUrl;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Order_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L, letters, digits, k: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  letters := 0;
  while (i <= L) and NLP_Is_Latin_(S[i]) and (letters < 4) do
    begin
      Inc(letters);
      Inc(i);
    end;
  if (letters < 2) or (letters > 4) then
      Exit(False);
  if (i <= L) and ((Ord(S[i]) = 45) or (Ord(S[i]) = 95)) then
      Inc(i);
  digits := 0;
  k := i;
  while (k <= L) and (NLP_Digit_Value_(S[k]) >= 0) and (digits < 14) do
    begin
      Inc(digits);
      Inc(k);
    end;
  if (digits < 6) or (digits > 14) then
      Exit(False);
  if (k <= L) and (NLP_Is_Word_Char_(S[k])) then
      Exit(False);
  V.Kind := vkOrder;
  V.Start := Pos;
  V.Len := k - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Code_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L, letters, digits: Integer;
  ch: USystemChar;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  letters := 0;
  digits := 0;
  while i <= L do
    begin
      ch := S[i];
      if NLP_Is_Latin_(ch) then
          Inc(letters)
      else if NLP_Digit_Value_(ch) >= 0 then
          Inc(digits)
      else if (Ord(ch) = 45) or (Ord(ch) = 95) then
          begin
            // A separator belongs to the code but counts as neither, so a run
            // of dashes alone is not a code.
          end
      else
          Break;
      Inc(i);
    end;
  if (i - Pos < 4) or (letters = 0) or (digits = 0) then
      Exit(False);
  V.Kind := vkCode;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Han_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  while (i <= L) and NLP_Is_Han_(S[i]) do
      Inc(i);
  if i = Pos then
      Exit(False);
  V.Kind := vkHan;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Word_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  while (i <= L) and NLP_Is_Word_Char_(S[i]) do
      Inc(i);
  if i = Pos then
      Exit(False);
  V.Kind := vkWord;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Scan_Quoted_(const S: USystemString; Pos: Integer; out V: TNLP_Value): Boolean;
var
  open_c, close_c: USystemChar;
  i, L: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  if (Pos < 1) or (Pos > L) then
      Exit(False);
  open_c := S[Pos];
  close_c := open_c;
  case Ord(open_c) of
    $201C: close_c := USystemChar($201D);   // left and right double quote
    $300C: close_c := USystemChar($300D);   // corner brackets
    $300E: close_c := USystemChar($300F);
    $300A: close_c := USystemChar($300B);   // book title marks
    $3010: close_c := USystemChar($3011);
    $FF08: close_c := USystemChar($FF09);   // full width parenthesis
    40, 91, 123, 60: close_c := USystemChar(Ord(open_c) + 1);  // ( [ { <
  else
    if (Ord(open_c) <> 34) and (Ord(open_c) <> 39) then   // " and '
        Exit(False);
  end;
  i := Pos + 1;
  while (i <= L) and (S[i] <> close_c) do
      Inc(i);
  if i > L then
      Exit(False);
  V.Kind := vkQuoted;
  V.Start := Pos;
  V.Len := i - Pos + 1;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := NLP_Slice_(S, Pos + 1, i - Pos - 1);
  Result := True;
end;

{ -------------------------------------------------------------------------- }
{ names, dispatch, walking                                                   }
{ -------------------------------------------------------------------------- }

function NLP_Atom_Kind_Of_(const Name_: USystemString; out Kind: TNLP_AtomKind): Boolean;
var
  s: USystemString;
begin
  s := Name_;
  Result := True;
  if s = 'int' then Kind := atInt
  else if (s = 'num') or (s = 'number') then Kind := atNum
  else if s = 'amount' then Kind := atAmount
  else if (s = 'qty') or (s = 'quantity') then Kind := atQuantity
  else if (s = 'pct') or (s = 'percent') then Kind := atPercent
  else if s = 'date' then Kind := atDate
  else if s = 'time' then Kind := atTime
  else if (s = 'dur') or (s = 'duration') then Kind := atDuration
  else if s = 'range' then Kind := atRange
  else if s = 'phone' then Kind := atPhone
  else if s = 'tel' then Kind := atTel
  else if s = 'id' then Kind := atID
  else if s = 'email' then Kind := atEmail
  else if s = 'url' then Kind := atUrl
  else if s = 'order' then Kind := atOrder
  else if s = 'code' then Kind := atCode
  else if s = 'han' then Kind := atHan
  else if s = 'word' then Kind := atWord
  else if (s = 'ws') or (s = 'space') then Kind := atSpace
  else if (s = 'nl') or (s = 'newline') then Kind := atNewline
  else if s = 'any' then Kind := atAny
  else if s = 'punct' then Kind := atPunct
  else if s = 'quoted' then Kind := atQuoted
  else
      Result := False;
end;

function NLP_Atom_Name_(const Kind: TNLP_AtomKind): USystemString;
begin
  case Kind of
    atInt: Result := 'int';
    atNum: Result := 'num';
    atAmount: Result := 'amount';
    atQuantity: Result := 'qty';
    atPercent: Result := 'pct';
    atDate: Result := 'date';
    atTime: Result := 'time';
    atDuration: Result := 'dur';
    atRange: Result := 'range';
    atPhone: Result := 'phone';
    atTel: Result := 'tel';
    atID: Result := 'id';
    atEmail: Result := 'email';
    atUrl: Result := 'url';
    atOrder: Result := 'order';
    atCode: Result := 'code';
    atHan: Result := 'han';
    atWord: Result := 'word';
    atSpace: Result := 'ws';
    atNewline: Result := 'nl';
    atAny: Result := 'any';
    atPunct: Result := 'punct';
    atQuoted: Result := 'quoted';
  else
    Result := '';
  end;
end;

function NLP_Atom_Value_Kind_(const Kind: TNLP_AtomKind): TNLP_ValueKind;
begin
  case Kind of
    atInt: Result := vkInt;
    atNum: Result := vkNumber;
    atAmount: Result := vkAmount;
    atQuantity: Result := vkQuantity;
    atPercent: Result := vkPercent;
    atDate: Result := vkDate;
    atTime: Result := vkTime;
    atDuration: Result := vkDuration;
    atRange: Result := vkRange;
    atPhone: Result := vkPhone;
    atTel: Result := vkTel;
    atID: Result := vkID;
    atEmail: Result := vkEmail;
    atUrl: Result := vkUrl;
    atOrder: Result := vkOrder;
    atCode: Result := vkCode;
    atHan: Result := vkHan;
    atWord: Result := vkWord;
    atQuoted: Result := vkQuoted;
  else
    Result := vkNone;
  end;
end;

// Whitespace, newline, any and punct are character classes rather than values,
// but they still report a span so a pattern can capture them.
function Scan_Simple_(const Kind: TNLP_AtomKind; const S: USystemString;
  Pos: Integer; out V: TNLP_Value): Boolean;
var
  i, L: Integer;
begin
  V := Default(TNLP_Value);
  L := Length(S);
  i := Pos;
  case Kind of
    atSpace:
      while (i <= L) and (NLP_Is_Space_(S[i]) or NLP_Is_Newline_(S[i])) do
          Inc(i);
    atNewline:
      while (i <= L) and NLP_Is_Newline_(S[i]) do
          Inc(i);
    atPunct:
      while (i <= L) and NLP_Is_Punct_(S[i]) do
          Inc(i);
    atAny:
      if i <= L then
          Inc(i);
  else
    Exit(False);
  end;
  if i = Pos then
      Exit(False);
  V.Kind := vkText;
  V.Start := Pos;
  V.Len := i - Pos;
  V.Raw := NLP_Slice_(S, Pos, V.Len);
  V.Norm := V.Raw;
  Result := True;
end;

function NLP_Atom_Scan_(const Kind: TNLP_AtomKind; const S: USystemString;
  Pos: Integer; out V: TNLP_Value): Boolean;
begin
  case Kind of
    atInt: Result := NLP_Scan_Int_(S, Pos, V);
    atNum: Result := NLP_Scan_Number_(S, Pos, V);
    atAmount: Result := NLP_Scan_Amount_(S, Pos, V);
    atQuantity: Result := NLP_Scan_Quantity_(S, Pos, V);
    atPercent: Result := NLP_Scan_Percent_(S, Pos, V);
    atDate: Result := NLP_Scan_Date_(S, Pos, V);
    atTime: Result := NLP_Scan_Time_(S, Pos, V);
    atDuration: Result := NLP_Scan_Duration_(S, Pos, V);
    atRange: Result := NLP_Scan_Range_(S, Pos, V);
    atPhone: Result := NLP_Scan_Phone_(S, Pos, V);
    atTel: Result := NLP_Scan_Tel_(S, Pos, V);
    atID: Result := NLP_Scan_ID_(S, Pos, V);
    atEmail: Result := NLP_Scan_Email_(S, Pos, V);
    atUrl: Result := NLP_Scan_Url_(S, Pos, V);
    atOrder: Result := NLP_Scan_Order_(S, Pos, V);
    atCode: Result := NLP_Scan_Code_(S, Pos, V);
    atHan: Result := NLP_Scan_Han_(S, Pos, V);
    atWord: Result := NLP_Scan_Word_(S, Pos, V);
    atQuoted: Result := NLP_Scan_Quoted_(S, Pos, V);
  else
    Result := Scan_Simple_(Kind, S, Pos, V);
  end;
end;

function NLP_Atom_Needs_Boundary_(const Kind: TNLP_AtomKind): Boolean;
begin
  case Kind of
    atHan, atWord, atSpace, atNewline, atAny, atPunct: Result := False;
  else
    Result := True;
  end;
end;

function NLP_Find_All_(const S: USystemString; const Kind: TNLP_AtomKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer): Integer;
var
  i, L, n: Integer;
  v: TNLP_Value;
  boundary: Boolean;
begin
  SetLength(Items, 0);
  n := 0;
  L := Length(S);
  i := 1;
  boundary := NLP_Atom_Needs_Boundary_(Kind);
  while i <= L do
    begin
      if boundary and (i > 1) and NLP_Is_Word_Char_(S[i - 1]) then
        begin
          Inc(i);
          Continue;
        end;
      if NLP_Atom_Scan_(Kind, S, i, v) then
        begin
          Inc(n);
          SetLength(Items, n);
          Items[n - 1] := v;
          if (Max_Items > 0) and (n >= Max_Items) then
              Exit(n);
          Inc(i, v.Len);
        end
      else
          Inc(i);
    end;
  Result := n;
end;

function NLP_Find_All_Values_(const S: USystemString; const Kind: TNLP_ValueKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer): Integer;
var
  k: TNLP_AtomKind;
  list: TNLP_ValueArray;
  i: Integer;
begin
  SetLength(Items, 0);
  case Kind of
    vkInt: k := atInt;
    vkNumber: k := atNum;
    vkAmount: k := atAmount;
    vkQuantity: k := atQuantity;
    vkPercent: k := atPercent;
    vkDate: k := atDate;
    vkTime: k := atTime;
    vkDuration: k := atDuration;
    vkRange: k := atRange;
    vkPhone: k := atPhone;
    vkTel: k := atTel;
    vkID: k := atID;
    vkEmail: k := atEmail;
    vkUrl: k := atUrl;
    vkOrder: k := atOrder;
    vkCode: k := atCode;
  else
    Exit(0);
  end;
  Result := NLP_Find_All_(S, k, list, Max_Items);
  SetLength(Items, Result);
  for i := 0 to Result - 1 do
      Items[i] := list[i];
end;

function NLP_Is_Time_Word_(const W: USystemString; out Seconds: Double): Boolean;
var
  i: Integer;
begin
  Seconds := 0;
  Result := False;
  for i := 0 to High(Time_Words) do
      if Time_Words[i] = W then
        begin
          Seconds := Time_Secs[i];
          Exit(True);
        end;
end;

function NLP_Is_Quantity_Word_(const W: USystemString): Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to High(Unit_Words) do
      if Unit_Words[i] = W then
          Exit;
  Result := False;
end;

function NLP_Is_Currency_Word_(const W: USystemString; out Canonical: USystemString): Boolean;
var
  i: Integer;
begin
  Canonical := '';
  Result := False;
  for i := 0 to High(Currency_Words) do
      if Currency_Words[i] = W then
        begin
          Canonical := Currency_Canon[i];
          Exit(True);
        end;
end;

initialization

  // Money.  Every spelling of one currency folds to a single canonical word,
  // because 块 / 圆 / ¥ / RMB all mean the same thing in a report.
  Add_Pair_('元', '元');
  Add_Pair_('块', '元');
  Add_Pair_('圆', '元');
  Add_Pair_('¥', '元');
  Add_Pair_('￥', '元');
  Add_Pair_('RMB', '元');
  Add_Pair_('CNY', '元');
  Add_Pair_('人民币', '元');
  Add_Pair_('美元', '美元');
  Add_Pair_('美金', '美元');
  Add_Pair_('$', '美元');
  Add_Pair_('＄', '美元');
  Add_Pair_('USD', '美元');
  Add_Pair_('欧元', '欧元');
  Add_Pair_('€', '欧元');
  Add_Pair_('EUR', '欧元');
  Add_Pair_('英镑', '英镑');
  Add_Pair_('£', '英镑');
  Add_Pair_('GBP', '英镑');
  Add_Pair_('日元', '日元');
  Add_Pair_('JPY', '日元');
  Add_Pair_('港币', '港币');
  Add_Pair_('港元', '港币');
  Add_Pair_('HKD', '港币');
  Add_Pair_('韩元', '韩元');
  Add_Pair_('KRW', '韩元');

  // Time.  The seconds column is what a duration's Number2 carries.
  Add_Time_('秒', 1);
  Add_Time_('秒钟', 1);
  Add_Time_('分钟', 60);
  Add_Time_('小时', 3600);
  Add_Time_('钟头', 3600);
  Add_Time_('天', 86400);
  Add_Time_('日', 86400);
  Add_Time_('周', 604800);
  Add_Time_('星期', 604800);
  Add_Time_('个月', 2592000);
  Add_Time_('年', 31536000);
  Add_Time_('季度', 7776000);

  // Counters and measures.  Order does not matter: the table match takes the
  // longest entry that fits.
  Add_Unit_('个'); Add_Unit_('件'); Add_Unit_('台'); Add_Unit_('套');
  Add_Unit_('箱'); Add_Unit_('包'); Add_Unit_('瓶'); Add_Unit_('罐');
  Add_Unit_('盒'); Add_Unit_('袋'); Add_Unit_('桶'); Add_Unit_('卷');
  Add_Unit_('张'); Add_Unit_('份'); Add_Unit_('条'); Add_Unit_('根');
  Add_Unit_('支'); Add_Unit_('只'); Add_Unit_('头'); Add_Unit_('匹');
  Add_Unit_('辆'); Add_Unit_('架'); Add_Unit_('艘'); Add_Unit_('门');
  Add_Unit_('间'); Add_Unit_('层'); Add_Unit_('栋'); Add_Unit_('座');
  Add_Unit_('处'); Add_Unit_('家'); Add_Unit_('户'); Add_Unit_('人');
  Add_Unit_('人次'); Add_Unit_('名'); Add_Unit_('位'); Add_Unit_('笔');
  Add_Unit_('项'); Add_Unit_('款'); Add_Unit_('种'); Add_Unit_('类');
  Add_Unit_('批'); Add_Unit_('单'); Add_Unit_('次'); Add_Unit_('回');
  Add_Unit_('遍'); Add_Unit_('步'); Add_Unit_('折'); Add_Unit_('倍');
  Add_Unit_('成'); Add_Unit_('岁'); Add_Unit_('度'); Add_Unit_('亩');
  Add_Unit_('克'); Add_Unit_('毫克'); Add_Unit_('千克'); Add_Unit_('公斤');
  Add_Unit_('斤'); Add_Unit_('两'); Add_Unit_('吨'); Add_Unit_('磅');
  Add_Unit_('盎司'); Add_Unit_('毫米'); Add_Unit_('厘米'); Add_Unit_('分米');
  Add_Unit_('米'); Add_Unit_('千米'); Add_Unit_('公里'); Add_Unit_('里');
  Add_Unit_('寸'); Add_Unit_('尺'); Add_Unit_('丈'); Add_Unit_('码');
  Add_Unit_('英里'); Add_Unit_('海里'); Add_Unit_('平方米'); Add_Unit_('平米');
  Add_Unit_('平方厘米'); Add_Unit_('平方公里'); Add_Unit_('平方英尺');
  Add_Unit_('公顷'); Add_Unit_('立方米'); Add_Unit_('立方厘米');
  Add_Unit_('升'); Add_Unit_('毫升'); Add_Unit_('加仑'); Add_Unit_('瓦');
  Add_Unit_('千瓦'); Add_Unit_('千瓦时'); Add_Unit_('伏'); Add_Unit_('安');
  Add_Unit_('人月'); Add_Unit_('机时');
  // Latin suffixes are listed in the spellings a ticket actually uses.
  Add_Unit_('kg'); Add_Unit_('KG'); Add_Unit_('Kg'); Add_Unit_('g');
  Add_Unit_('mg'); Add_Unit_('t'); Add_Unit_('km'); Add_Unit_('KM');
  Add_Unit_('Km'); Add_Unit_('m'); Add_Unit_('cm'); Add_Unit_('mm');
  Add_Unit_('B'); Add_Unit_('KB'); Add_Unit_('MB'); Add_Unit_('GB');
  Add_Unit_('TB'); Add_Unit_('PB'); Add_Unit_('ml'); Add_Unit_('L');
  Add_Unit_('kWh'); Add_Unit_('MHz'); Add_Unit_('GHz'); Add_Unit_('Hz');
  Add_Unit_('dpi'); Add_Unit_('PPM'); Add_Unit_('ppm');

end.
