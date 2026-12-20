{
  _585_ArbEngine.pas - the candidate arbitration engine of demo 585 (候选仲裁台).

  Port of S:\NLP_Demo\_585_NLP_ArbDesk (_585_ArbDeskEngine.pas + _585_ArbDeskModel.pas).

  The point of the demo, kept intact: a rule is a proposal, not a verdict.  Every scanner
  runs over the text and produces candidates (span + value + kind + score + source); a
  resolver then decides, span by span, which proposal owns the characters.  A proposal
  that loses is not deleted - it is recorded with the reason it lost, because that reason
  is the only thing that lets a human trust the result.

  Two Duckling observations are honoured:
    * validation happens after the rule fires, so 2026-02-30 (a perfect looking date) can
      still be refused, and
    * the resolver sees all proposals at once, so a longer, better reading can beat a
      shorter one regardless of which rule ran first.

  The 15 atom scanners and the code point utilities are the same block that demo 583 and
  584 use (copied, not shared: each demo folder must build on its own).  What is new here
  is the shape layer, the validator and a policy driven resolver.

  The four policy switches are the demo's own lesson, not an invention of this port: the
  Delphi model hard coded all four to True and the notes next to the text explain what
  happens when each one is turned off.  The port exposes them so that claim can be seen.
}

unit _585_ArbEngine;

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math;

type
  { One decoded UTF-8 code point, where it starts in the source and how many bytes it
    occupies there. }
  TCp = record
    Code: Cardinal;
    ByteOfs: Integer;
    ByteLen: Integer;
  end;

  TCpArray = array of TCp;

  { One proposal.  Kind is the display name (金额 / 日期 / ...) so rows can be built
    without another lookup table. }
  TCand = record
    Raw: string;
    Norm: string;
    Kind: string;
    Start_: Integer;   // 1 based code point offset
    Len_: Integer;
    Score: Integer;
    From_Shape: Boolean;   // True: came from the blind shape layer, not from an atom rule
  end;

  TCandArray = array of TCand;

  TReject = record
    Raw: string;
    Kind: string;
    Reason: string;
    Start_: Integer;
    Len_: Integer;
  end;

  TRejectArray = array of TReject;

  { The four switches of the resolver, in the order they appear in the window. }
  TPolicy = record
    Align: Boolean;       // a candidate must sit on a real text boundary
    Longer: Boolean;      // the longer span decides first
    Score_Break: Boolean; // the score decides before the length does
    V_alid: Boolean;      // validate the value and refuse impossible ones
  end;

function IfThenS_(const Cond: Boolean; const Yes_, No_: string): string;
function Decode_Str_(const S: string): TCpArray;
function Cp_IsDigit(const C: Cardinal): Boolean;
function Cp_IsAsciiLetter(const C: Cardinal): Boolean;
function Cp_IsAlnum(const C: Cardinal): Boolean;
function Cp_IsHan(const C: Cardinal): Boolean;
function Cp_IsSpace(const C: Cardinal): Boolean;
function Cp_IsColon(const C: Cardinal): Boolean;
function Cp_Text_(const C: Cardinal): string;
function Contains_Digit_(const S: string): Boolean;
function Num_To_Text_(const V: Double): string;
function Scan_Number_Raw_(const Cps: TCpArray; const I, N: Integer;
  out Value: Double; out Digits: string): Integer;

function Policy_Text_(const P: TPolicy): string;

{ The demo text, the boundary case and an empty text, kept in the unit so the window, the
  self test and any console probe all read the same bytes. }
function Sample_Text(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

type
  TArbEngine = class
  private
    FLog: TStringList;
    FKept_Rows: TStringList;
    FDrop_Rows: TStringList;
    FCand_Rows: TStringList;
    FCheck_Rows: TStringList;
    FNotes: TStringList;
    FText: string;
    FCps: TCpArray;
    FText_Len: Integer;
    FKept: Integer;
    FDropped: Integer;
    FCands: Integer;
    FInvalid: Integer;
    FElapsed: Integer;
    FCheck_Pass: Integer;
    FCheck_Fail: Integer;
    FPolicy: TPolicy;
    FKept_Arr: TCandArray;   // the kept proposals of the last run, in row order
    procedure Reset_;
    procedure Decode_(const Text_: string);
    function CpAt_(const Index: Integer): Cardinal;
    function Slice_(const CpStart, CpLen: Integer): string;
    function Slice_Match_(const CpStart: Integer; const S: string): Boolean;
    function Truncate_Cp_(const S: string; const MaxCp: Integer): string;
    { --- atom scanners: length in code points at I, 0 when nothing matches --- }
    function ScanAmount_(const I: Integer; out Norm: string; out Number: Double): Integer;
    function ScanQty_(const I: Integer; out Norm: string; out Number: Double): Integer;
    function ScanPct_(const I: Integer; out Norm: string; out Number: Double): Integer;
    function ScanDate_(const I: Integer; out Norm: string): Integer;
    function ScanTime_(const I: Integer; out Norm: string): Integer;
    function ScanDuration_(const I: Integer; out Norm: string; out Number: Double): Integer;
    function ScanRange_(const I: Integer; out Norm: string): Integer;
    function ScanPhone_(const I: Integer; out Norm: string): Integer;
    function ScanTel_(const I: Integer; out Norm: string): Integer;
    function ScanId_(const I: Integer; out Norm: string): Integer;
    function ScanOrder_(const I: Integer; out Norm: string): Integer;
    function ScanEmail_(const I: Integer; out Norm: string): Integer;
    function ScanUrl_(const I: Integer; out Norm: string): Integer;
    function ScanNum_(const I: Integer; out Norm: string; out Number: Double): Integer;
    function ScanCode_(const I: Integer; out Norm: string): Integer;
    function ScanKind_(const K, I: Integer; out Norm: string; out Number: Double): Integer;
    { --- the three layers of this demo --- }
    procedure Scan_Atoms_(var Cand: TCandArray; var Count: Integer);
    procedure Add_Shape_Cands_(var Cand: TCandArray; var Count: Integer);
    function Validate_(const C: TCand; out Why: string): Boolean;
    procedure Sort_Cands_(var Cand: TCandArray; const Count: Integer);
    procedure Resolve_(var Cand: TCandArray; const Count: Integer;
      var Kept: TCandArray; var Kept_N: Integer;
      var Dropped: TRejectArray; var Drop_N: Integer);
    procedure Build_Rows_(const Cand: TCandArray; const Cand_N: Integer;
      const Kept: TCandArray; const Kept_N: Integer;
      const Dropped: TRejectArray; const Drop_N: Integer);
    function Line_Of_Cp_(const Pos1: Integer): Integer;
    function Row_Field_(const Row: string; const Index: Integer): string;
    procedure Fill_Checks_;
    procedure Fail_(const Msg: string);
  public
    constructor Create;
    destructor Destroy; override;
    { Align / Longer / Score_Break / Validate are the four switches of the resolver. }
    procedure Run_Parse(const Text_: string;
      const Align, Longer, Score_Break, Validate: Boolean);
    property Kept_Rows: TStringList read FKept_Rows;
    property Drop_Rows: TStringList read FDrop_Rows;
    property Cand_Rows: TStringList read FCand_Rows;
    property Check_Rows: TStringList read FCheck_Rows;
    property Notes: TStringList read FNotes;
    property Log_: TStringList read FLog;
    property Kept_Count: Integer read FKept;
    property Dropped_Count: Integer read FDropped;
    property Cand_Count: Integer read FCands;
    property Invalid_Count: Integer read FInvalid;
    property Text_Len: Integer read FText_Len;
    property Elapsed: Integer read FElapsed;
    property Check_Pass: Integer read FCheck_Pass;
    property Check_Fail: Integer read FCheck_Fail;
    property Policy: TPolicy read FPolicy;
    function Kept_At(const Index: Integer): TCand;
    function Has_Kept(const Raw: string): Boolean;
    function Drop_Reason(const Raw: string): string;
    function Kept_Text: string;
  end;

implementation

{ ------------------------------------------------------------- utilities --- }

function IfThenS_(const Cond: Boolean; const Yes_, No_: string): string;
begin
  if Cond then
      Result := Yes_
  else
      Result := No_;
end;

{ ------------------------------------------------------------ utilities --- }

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
      Result[N].ByteOfs := P;
      Result[N].ByteLen := L;
      case L of
        1: Result[N].Code := B;
        2: Result[N].Code := ((B and $1F) shl 6) or (Byte(S[P + 1]) and $3F);
        3: Result[N].Code := ((B and $0F) shl 12) or
             ((Byte(S[P + 1]) and $3F) shl 6) or (Byte(S[P + 2]) and $3F);
        4: Result[N].Code := ((B and $07) shl 18) or
             ((Byte(S[P + 1]) and $3F) shl 12) or
             ((Byte(S[P + 2]) and $3F) shl 6) or (Byte(S[P + 3]) and $3F);
      end;
      Inc(N);
      Inc(P, L);
    end;
  SetLength(Result, N);
end;

function Cp_IsDigit(const C: Cardinal): Boolean;
begin
  Result := (C >= Ord('0')) and (C <= Ord('9'));
end;

function Cp_IsAsciiLetter(const C: Cardinal): Boolean;
begin
  Result := ((C >= Ord('a')) and (C <= Ord('z'))) or
            ((C >= Ord('A')) and (C <= Ord('Z')));
end;

function Cp_IsAlnum(const C: Cardinal): Boolean;
begin
  Result := Cp_IsAsciiLetter(C) or Cp_IsDigit(C);
end;

{ Han ranges: CJK unified, extension A and the compatibility block.  Anything outside is
  treated as not han, which is what the label driven han captures rely on. }
function Cp_IsHan(const C: Cardinal): Boolean;
begin
  Result := ((C >= $4E00) and (C <= $9FFF)) or
            ((C >= $3400) and (C <= $4DBF)) or
            ((C >= $F900) and (C <= $FAFF));
end;

function Cp_IsSpace(const C: Cardinal): Boolean;
begin
  Result := (C = 32) or (C = 9) or (C = 13) or (C = 10) or (C = $3000);
end;

function Cp_IsColon(const C: Cardinal): Boolean;
begin
  Result := (C = Ord(':')) or (C = $FF1A);
end;

{ One code point as UTF-8.  Chr() cannot be used above 255: it keeps the low byte, which
  turns every Han character into a single invalid byte.  Every place that has to turn a
  decoded code point back into text goes through here. }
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

function Contains_Digit_(const S: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    if (S[I] >= '0') and (S[I] <= '9') then
        Exit(True);
  Result := False;
end;

function Num_To_Text_(const V: Double): string;
begin
  if V = 0 then
      Result := ''
  else
      Result := FormatFloat('0.####', V);
end;

{ --- TArbEngine: decode, slicing and the 15 atom scanners ------------------- }

procedure TArbEngine.Decode_(const Text_: string);
begin
  FText := Text_;
  FCps := Decode_Str_(Text_);
  FText_Len := Length(FCps);
end;

function TArbEngine.CpAt_(const Index: Integer): Cardinal;
begin
  if (Index >= 0) and (Index <= High(FCps)) then
      Result := FCps[Index].Code
  else
      Result := 0;
end;

{ Slice_ takes 1 based character offsets, the same convention the Delphi demo prints. }
function TArbEngine.Slice_(const CpStart, CpLen: Integer): string;
var
  I, B0, B1: Integer;
begin
  Result := '';
  if (CpLen <= 0) or (CpStart < 1) or (CpStart > Length(FCps)) then
      Exit;
  I := CpStart;
  B0 := FCps[I - 1].ByteOfs;
  B1 := B0 - 1;
  while (I <= Length(FCps)) and (I < CpStart + CpLen) do
    begin
      B1 := FCps[I - 1].ByteOfs + FCps[I - 1].ByteLen - 1;
      Inc(I);
    end;
  if B1 >= B0 then
      Result := Copy(FText, B0, B1 - B0 + 1);
end;

function TArbEngine.Slice_Match_(const CpStart: Integer; const S: string): Boolean;
var
  U: TCpArray;
  X: Integer;
begin
  Result := False;
  U := Decode_Str_(S);
  if (Length(U) = 0) or (CpStart < 1) then
      Exit;
  if CpStart + Length(U) - 1 > Length(FCps) then
      Exit;
  for X := 0 to Length(U) - 1 do
    if FCps[CpStart - 1 + X].Code <> U[X].Code then
        Exit;
  Result := True;
end;

function TArbEngine.Truncate_Cp_(const S: string; const MaxCp: Integer): string;
var
  U: TCpArray;
  X, B0, B1: Integer;
begin
  Result := '';
  U := Decode_Str_(S);
  if Length(U) = 0 then
      Exit;
  if Length(U) <= MaxCp then
      Exit(S);
  B0 := U[0].ByteOfs;
  B1 := U[MaxCp - 1].ByteOfs + U[MaxCp - 1].ByteLen - 1;
  Result := Copy(S, B0, B1 - B0 + 1);
end;


{ --- atom scanners ------------------------------------------------------------ }

{ Scan_Number_Raw_ reads digits with optional thousands separators and one decimal point.
  Returns the length in code points and the numeric value.  A bare number is NOT an
  amount: the callers decide what has to sit next to it. }
function Scan_Number_Raw_(const Cps: TCpArray; const I, N: Integer;
  out Value: Double; out Digits: string): Integer;
var
  P, Pend: Integer;
  Seen_Dot: Boolean;
  Txt: string;
begin
  Result := 0;
  Value := 0;
  Digits := '';
  if (I < 0) or (I >= N) or not Cp_IsDigit(Cps[I].Code) then
      Exit;
  P := I;
  Seen_Dot := False;
  Txt := '';
  while P < N do
    begin
      if Cp_IsDigit(Cps[P].Code) then
        begin
          Txt := Txt + Chr(Cps[P].Code);
          Inc(P);
          Continue;
        end;
      if (Cps[P].Code = Ord(',')) and (P + 1 < N) and Cp_IsDigit(Cps[P + 1].Code) then
        begin
          Inc(P);   // thousands separator: keep the digits, drop the comma
          Continue;
        end;
      if (Cps[P].Code = Ord('.')) and (not Seen_Dot) and (Txt <> '') and
         (P + 1 < N) and Cp_IsDigit(Cps[P + 1].Code) then
        begin
          Seen_Dot := True;
          Txt := Txt + '.';
          Inc(P);
          Continue;
        end;
      Break;
    end;
  Pend := P;
  if Txt = '' then
      Exit;
  Digits := Txt;
  Value := StrToFloatDef(Txt, 0);
  Result := Pend - I;
end;

function TArbEngine.ScanAmount_(const I: Integer; out Norm: string;
  out Number: Double): Integer;
var
  L, L2: Integer;
  V: Double;
  Dg, Unit_: string;
begin
  Result := 0;
  Norm := '';
  Number := 0;
  if I > High(FCps) then
      Exit;
  { yen sign prefix: FFE5 full width, A5 half width }
  if (FCps[I].Code = $A5) or (FCps[I].Code = $FFE5) then
    begin
      L := Scan_Number_Raw_(FCps, I + 1, Length(FCps), V, Dg);
      if L = 0 then
          Exit;
      Norm := Dg;
      Number := V;
      Exit(L + 1);
    end;
  L := Scan_Number_Raw_(FCps, I, Length(FCps), V, Dg);
  if L = 0 then
      Exit;
  { a unit has to follow, otherwise the number is a plain number }
  Unit_ := '';
  L2 := 0;
  if (I + L + 1 <= High(FCps)) and (FCps[I + L].Code = $4E07) and
     (FCps[I + L + 1].Code = $5143) then
    begin
      Unit_ := '万元';      // 万元
      L2 := 2;
    end
  else if (I + L <= High(FCps)) then
    case FCps[I + L].Code of
      $5143: begin Unit_ := '元'; L2 := 1; end;          // 元
      $5757: begin Unit_ := '块'; L2 := 1; end;          // 块
    end;
  if Unit_ = '' then
      Exit;
  { 元整 reads as one unit too }
  if (Unit_ = '元') and (I + L + 1 <= High(FCps)) and (FCps[I + L + 1].Code = $6574) then
      L2 := 2;   // 整
  Norm := Dg + Unit_;
  Number := V;
  Result := L + L2;
end;

function TArbEngine.ScanQty_(const I: Integer; out Norm: string;
  out Number: Double): Integer;
const
  MEASURE: array[0..10] of Cardinal = (
    $4E2A, $4EF6, $53F0, $5957, $7BB1, $53EA, $4EFD, $5F20, $6761, $7B14, $6279);
var
  L, Gap: Integer;
  V: Double;
  Dg, U: string;
  K: Integer;
begin
  Result := 0;
  Norm := '';
  Number := 0;
  L := Scan_Number_Raw_(FCps, I, Length(FCps), V, Dg);
  if L = 0 then
      Exit;
  { "3 台" and "120 件" separate the number from the measure word with one space.  The
    measure word still belongs to the same quantity, so the gap is allowed; it is folded
    out of the normalised value and counted in the span, which is what keeps the raw
    slice and the position honest.  A line break is not a gap: a quantity never spills
    to the next line. }
  Gap := 0;
  while (I + L + Gap <= High(FCps)) and Cp_IsSpace(FCps[I + L + Gap].Code) and
        (FCps[I + L + Gap].Code <> 13) and (FCps[I + L + Gap].Code <> 10) do
      Inc(Gap);
  if I + L + Gap > High(FCps) then
      Exit;
  U := '';
  for K := 0 to High(MEASURE) do
    if FCps[I + L + Gap].Code = MEASURE[K] then
      begin
        { Chr() would keep the low byte of a code point, so a Han measure word became
          one invalid UTF-8 byte (the grid then showed '3?' for '3台').  Encode it. }
        U := Cp_Text_(MEASURE[K]);
        Break;
      end;
  if U = '' then
      Exit;
  Norm := Dg + U;
  Number := V;
  Result := L + Gap + 1;
end;

function TArbEngine.ScanPct_(const I: Integer; out Norm: string;
  out Number: Double): Integer;
var
  L: Integer;
  V: Double;
  Dg: string;
begin
  Result := 0;
  Norm := '';
  Number := 0;
  L := Scan_Number_Raw_(FCps, I, Length(FCps), V, Dg);
  if (L > 0) and (I + L <= High(FCps)) and
     ((FCps[I + L].Code = Ord('%')) or (FCps[I + L].Code = $FF05)) then
    begin
      Norm := Dg + '%';
      Number := V;
      Exit(L + 1);
    end;
end;

function TArbEngine.ScanDate_(const I: Integer; out Norm: string): Integer;
var
  P, Y, M, D, YLen: Integer;
  Sep: Cardinal;
  YD: string;

  { one or two digits, no separators; a longer run is not a month or a day }
  function ReadRun(out V_: Integer): Boolean;
  var
    K, Cnt: Integer;
  begin
    Result := False;
    Cnt := 0;
    V_ := 0;
    K := P;
    while (K <= High(FCps)) and Cp_IsDigit(FCps[K].Code) do
      begin
        V_ := V_ * 10 + (Integer(FCps[K].Code) - 48);
        Inc(K);
        Inc(Cnt);
      end;
    if (Cnt < 1) or (Cnt > 2) then
        Exit;
    P := K;
    Result := True;
  end;

begin
  Result := 0;
  Norm := '';
  P := I;
  if (P > High(FCps)) or not Cp_IsDigit(FCps[P].Code) then
      Exit;
  YLen := 0;
  while (P + YLen <= High(FCps)) and Cp_IsDigit(FCps[P + YLen].Code) do
      Inc(YLen);
  if YLen <> 4 then
      Exit;
  YD := Slice_(I + 1, 4);
  Y := StrToIntDef(YD, 0);
  P := I + 4;
  if P > High(FCps) then
      Exit;
  Sep := FCps[P].Code;
  if (Sep = Ord('-')) or (Sep = Ord('/')) or (Sep = Ord('.')) then
    begin
      Inc(P);
      if not ReadRun(M) then
          Exit;
      if (P > High(FCps)) or (FCps[P].Code <> Sep) then
          Exit;
      Inc(P);
      if not ReadRun(D) then
          Exit;
      if (M < 1) or (M > 12) or (D < 1) or (D > 31) then
          Exit;
      Norm := Format('%.4d-%.2d-%.2d', [Y, M, D]);
      Exit(P - I);
    end;
  if Sep = $5E74 then     // 年
    begin
      Inc(P);
      if not ReadRun(M) then
          Exit;
      if (P > High(FCps)) or (FCps[P].Code <> $6708) then   // 月
          Exit;
      Inc(P);
      if not ReadRun(D) then
          Exit;
      if (P <= High(FCps)) and (FCps[P].Code = $65E5) then  // 日 is optional
          Inc(P);
      if (M < 1) or (M > 12) or (D < 1) or (D > 31) then
          Exit;
      Norm := Format('%.4d-%.2d-%.2d', [Y, M, D]);
      Exit(P - I);
    end;
end;

function TArbEngine.ScanTime_(const I: Integer; out Norm: string): Integer;
var
  P: Integer;
  H, M, S: Integer;

  function TwoDigits(out V_: Integer): Boolean;
  var
    K, Cnt: Integer;
  begin
    Result := False;
    Cnt := 0;
    V_ := 0;
    K := P;
    while (K <= High(FCps)) and Cp_IsDigit(FCps[K].Code) do
      begin
        V_ := V_ * 10 + (Integer(FCps[K].Code) - 48);
        Inc(K);
        Inc(Cnt);
      end;
    if (Cnt < 1) or (Cnt > 2) then
        Exit;
    P := K;
    Result := True;
  end;

begin
  Result := 0;
  Norm := '';
  P := I;
  if (P > High(FCps)) or not Cp_IsDigit(FCps[P].Code) then
      Exit;
  if not TwoDigits(H) then
      Exit;
  if (P > High(FCps)) or (FCps[P].Code <> Ord(':')) then
      Exit;
  Inc(P);
  if not TwoDigits(M) then
      Exit;
  S := 0;
  if (P <= High(FCps)) and (FCps[P].Code = Ord(':')) then
    begin
      Inc(P);
      if not TwoDigits(S) then
          Exit;
    end;
  if (H > 23) or (M > 59) or (S > 59) then
      Exit;
  if S > 0 then
      Norm := Format('%.2d:%.2d:%.2d', [H, M, S])
  else
      Norm := Format('%.2d:%.2d', [H, M]);
  Result := P - I;
end;

function TArbEngine.ScanDuration_(const I: Integer; out Norm: string;
  out Number: Double): Integer;
const
  UNITS: array[0..7] of string = ('小时', '分钟', '秒钟', '个月', '秒', '天', '周', '年');
var
  L, K, U, Gap: Integer;
  V: Double;
  Dg, Matched, Tail: string;
begin
  Result := 0;
  Norm := '';
  Number := 0;
  L := Scan_Number_Raw_(FCps, I, Length(FCps), V, Dg);
  if L = 0 then
      Exit;
  { Same gap rule as the quantity atom: "4.5 小时" is one duration, and the normalised
    form drops the space so two spellings of the same span compare equal. }
  Gap := 0;
  while (I + L + Gap <= High(FCps)) and Cp_IsSpace(FCps[I + L + Gap].Code) and
        (FCps[I + L + Gap].Code <> 13) and (FCps[I + L + Gap].Code <> 10) do
      Inc(Gap);
  Matched := '';
  U := 0;
  for K := 0 to High(UNITS) do
    begin
      if Slice_Match_(I + L + Gap + 1, UNITS[K]) then
        begin
          Matched := UNITS[K];
          U := Length(Decode_Str_(UNITS[K]));   // length in code points, not bytes
          Break;
        end;
    end;
  if Matched = '' then
      Exit;
  Norm := Dg + Matched;
  Number := V;
  Result := L + Gap + U;
end;

{ A range is two or more digit groups joined by a hyphen.  The Delphi atom found both the
  month-day inside a date and the area code inside a landline; the rank plus the contained
  hit pruning is what keeps the more specific reading on screen. }
function TArbEngine.ScanRange_(const I: Integer; out Norm: string): Integer;
var
  P, Groups: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  if (P > High(FCps)) or not Cp_IsDigit(FCps[P].Code) then
      Exit;
  Groups := 0;
  Acc := '';
  while True do
    begin
      if (P > High(FCps)) or not Cp_IsDigit(FCps[P].Code) then
          Break;
      while (P <= High(FCps)) and Cp_IsDigit(FCps[P].Code) do
        begin
          Acc := Acc + Chr(FCps[P].Code);
          Inc(P);
        end;
      Inc(Groups);
      if (P <= High(FCps)) and (FCps[P].Code = Ord('-')) and
         (P + 1 <= High(FCps)) and Cp_IsDigit(FCps[P + 1].Code) then
        begin
          Acc := Acc + '..';
          Inc(P);
          Continue;
        end
      else
          Break;
    end;
  if Groups < 2 then
      Exit;
  Norm := Acc;
  Result := P - I;
end;

function TArbEngine.ScanPhone_(const I: Integer; out Norm: string): Integer;
var
  P, N: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  if (P + 10 > High(FCps)) then
      Exit;
  if FCps[P].Code <> Ord('1') then
      Exit;
  N := Integer(FCps[P + 1].Code) - 48;
  if (N < 3) or (N > 9) then
      Exit;
  Acc := '1';
  Inc(P);
  while (P <= High(FCps)) and Cp_IsDigit(FCps[P].Code) and (Length(Acc) < 11) do
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if Length(Acc) <> 11 then
      Exit;
  Norm := Acc;
  Result := 11;
end;

function TArbEngine.ScanTel_(const I: Integer; out Norm: string): Integer;
var
  P: Integer;
  Acc, Second: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  if (P > High(FCps)) or (FCps[P].Code <> Ord('0')) then
      Exit;
  Acc := '';
  while (P <= High(FCps)) and Cp_IsDigit(FCps[P].Code) and (Length(Acc) < 5) do
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if (Length(Acc) < 3) or (Length(Acc) > 4) then
      Exit;
  if (P > High(FCps)) or (FCps[P].Code <> Ord('-')) then
      Exit;
  Inc(P);
  Second := '';
  while (P <= High(FCps)) and Cp_IsDigit(FCps[P].Code) and (Length(Second) < 9) do
    begin
      Second := Second + Chr(FCps[P].Code);
      Inc(P);
    end;
  if (Length(Second) < 7) or (Length(Second) > 8) then
      Exit;
  Norm := Acc + Second;
  Result := Length(Acc) + Length(Second) + 1;
end;

function TArbEngine.ScanId_(const I: Integer; out Norm: string): Integer;
var
  P, K: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  Acc := '';
  for K := 0 to 16 do
    begin
      if (P > High(FCps)) or not Cp_IsDigit(FCps[P].Code) then
          Exit;
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if P > High(FCps) then
      Exit;
  if Cp_IsDigit(FCps[P].Code) or (FCps[P].Code = Ord('X')) or (FCps[P].Code = Ord('x')) then
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end
  else
      Exit;
  Norm := UpperCase(Acc);
  Result := 18;
end;

function TArbEngine.ScanOrder_(const I: Integer; out Norm: string): Integer;
var
  P, Letters, Digits: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  Letters := 0;
  Acc := '';
  while (P <= High(FCps)) and Cp_IsAsciiLetter(FCps[P].Code) and (Letters < 6) do
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
      Inc(Letters);
    end;
  if Letters = 0 then
      Exit;
  Digits := 0;
  while (P <= High(FCps)) and Cp_IsDigit(FCps[P].Code) do
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
      Inc(Digits);
    end;
  if Digits < 6 then
      Exit;
  Norm := Acc;
  Result := Letters + Digits;
end;

function TArbEngine.ScanEmail_(const I: Integer; out Norm: string): Integer;
var
  P, At_, Dot_: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  Acc := '';
  At_ := 0;
  Dot_ := 0;
  while (P <= High(FCps)) and (Cp_IsAlnum(FCps[P].Code) or
        (FCps[P].Code = Ord('.')) or (FCps[P].Code = Ord('_')) or
        (FCps[P].Code = Ord('-')) or (FCps[P].Code = Ord('+')) or
        (FCps[P].Code = Ord('%'))) do
    begin
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if (P > High(FCps)) or (FCps[P].Code <> Ord('@')) then
      Exit;
  At_ := Length(Acc);
  if At_ = 0 then
      Exit;
  Acc := Acc + '@';
  Inc(P);
  while (P <= High(FCps)) and (Cp_IsAlnum(FCps[P].Code) or
        (FCps[P].Code = Ord('.')) or (FCps[P].Code = Ord('-'))) do
    begin
      if FCps[P].Code = Ord('.') then
          Dot_ := Length(Acc);
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if (Dot_ = 0) or (Dot_ < At_ + 2) or (Length(Acc) - Dot_ < 2) then
      Exit;
  Norm := Acc;
  Result := Length(Acc);
end;

function TArbEngine.ScanUrl_(const I: Integer; out Norm: string): Integer;
var
  P: Integer;
  Head: string;
begin
  Result := 0;
  Norm := '';
  Head := LowerCase(Slice_(I + 1, 7));
  if (Head <> 'http://') and (Head <> 'https:/') then
      Exit;
  P := I;
  while (P <= High(FCps)) and not Cp_IsSpace(FCps[P].Code) do
    begin
      if (FCps[P].Code = $3002) or (FCps[P].Code = $FF0C) or
         (FCps[P].Code = $3001) then   // 。 ， 、 end a URL in Chinese prose
          Break;
      Inc(P);
    end;
  if P - I < 10 then
      Exit;
  Norm := Slice_(I + 1, P - I);
  Result := P - I;
end;

function TArbEngine.ScanNum_(const I: Integer; out Norm: string;
  out Number: Double): Integer;
var
  P: Integer;
  V: Double;
  Dg: string;
begin
  Result := 0;
  Norm := '';
  Number := 0;
  P := I;
  if (P <= High(FCps)) and ((FCps[P].Code = Ord('-')) or (FCps[P].Code = Ord('+'))) then
      Inc(P);
  Result := Scan_Number_Raw_(FCps, P, Length(FCps), V, Dg);
  if Result = 0 then
      Exit;
  if P > I then
    begin
      if FCps[I].Code = Ord('-') then
        begin
          V := -V;
          Dg := '-' + Dg;
        end;
      Inc(Result);
    end;
  Norm := Dg;
  Number := V;
end;

function TArbEngine.ScanCode_(const I: Integer; out Norm: string): Integer;
var
  P, Letters, Digits: Integer;
  Acc: string;
begin
  Result := 0;
  Norm := '';
  P := I;
  Letters := 0;
  Digits := 0;
  Acc := '';
  while (P <= High(FCps)) and (Cp_IsAlnum(FCps[P].Code) or
        (FCps[P].Code = Ord('-')) or (FCps[P].Code = Ord('_'))) do
    begin
      if Cp_IsAsciiLetter(FCps[P].Code) then
          Inc(Letters)
      else if Cp_IsDigit(FCps[P].Code) then
          Inc(Digits);
      Acc := Acc + Chr(FCps[P].Code);
      Inc(P);
    end;
  if (Length(Acc) < 4) or (Letters = 0) or (Digits = 0) then
      Exit;
  Norm := Acc;
  Result := Length(Acc);
end;

function TArbEngine.ScanKind_(const K, I: Integer; out Norm: string;
  out Number: Double): Integer;
begin
  Norm := '';
  Number := 0;
  case K of
    0: Result := ScanAmount_(I, Norm, Number);
    1: Result := ScanQty_(I, Norm, Number);
    2: Result := ScanPct_(I, Norm, Number);
    3: Result := ScanDate_(I, Norm);
    4: Result := ScanTime_(I, Norm);
    5: Result := ScanDuration_(I, Norm, Number);
    6: Result := ScanRange_(I, Norm);
    7: Result := ScanPhone_(I, Norm);
    8: Result := ScanTel_(I, Norm);
    9: Result := ScanId_(I, Norm);
    10: Result := ScanOrder_(I, Norm);
    11: Result := ScanEmail_(I, Norm);
    12: Result := ScanUrl_(I, Norm);
    13: Result := ScanNum_(I, Norm, Number);
    14: Result := ScanCode_(I, Norm);
  else
    Result := 0;
  end;
end;
{ ----------------------------------------------------------------- layers --- }

const
  KIND_COUNT = 15;
  { The display name a candidate carries into the grid.  Same order as ScanKind_'s case. }
  KIND_TAGS: array[0..KIND_COUNT - 1] of string = (
    '金额', '数量', '百分比', '日期', '时间', '时长', '区间',
    '电话', '座机', '证件', '订单号', '邮箱', '网址', '数字', '编码');

  { An atom is a rule result, so it enters arbitration with a confidence of its own.
    A shape rule is a weaker voice: it only knows what a value looks like. }
  KIND_SCORE: array[0..KIND_COUNT - 1] of Integer = (
    90, 70, 80, 90, 85, 80, 60, 85, 85, 90, 85, 90, 90, 40, 50);

  SHAPE_PENALTY = 6;
  MAX_CANDS = 6000;

{ Fixed probes for the validator: these do not depend on the user's text.  The judge is
  on trial here, not the text. }
  PROBE_DAYS: array[0..5] of string = (
    '2026-02-28', '2026-02-29', '2025-02-29', '2026-02-30', '2026-13-01', '2026-11-30');
  PROBE_IDS: array[0..2] of string = (
    '11010519491231002X', '110105194912310021', '11010519491231002x');

function Policy_Text_(const P: TPolicy): string;
begin
  Result := Format('boundary=%s longer=%s score=%s validate=%s',
    [IfThenS_(P.Align, 'on', 'off'), IfThenS_(P.Longer, 'on', 'off'),
     IfThenS_(P.Score_Break, 'on', 'off'), IfThenS_(P.V_alid, 'on', 'off')]);
end;

constructor TArbEngine.Create;
begin
  inherited Create;
  FLog := TStringList.Create;
  FKept_Rows := TStringList.Create;
  FDrop_Rows := TStringList.Create;
  FCand_Rows := TStringList.Create;
  FCheck_Rows := TStringList.Create;
  FNotes := TStringList.Create;
end;

destructor TArbEngine.Destroy;
begin
  FLog.Free;
  FKept_Rows.Free;
  FDrop_Rows.Free;
  FCand_Rows.Free;
  FCheck_Rows.Free;
  FNotes.Free;
  inherited Destroy;
end;

procedure TArbEngine.Reset_;
begin
  FLog.Clear;
  FKept_Rows.Clear;
  FDrop_Rows.Clear;
  FCand_Rows.Clear;
  FCheck_Rows.Clear;
  FNotes.Clear;
  FKept := 0;
  FDropped := 0;
  FCands := 0;
  FInvalid := 0;
  FElapsed := 0;
  FCheck_Pass := 0;
  FCheck_Fail := 0;
  SetLength(FKept_Arr, 0);
end;

procedure TArbEngine.Fail_(const Msg: string);
begin
  FLog.Add('FAIL ' + Msg);
end;

{ ------------------------------------------------------------- the rules --- }

{ Every atom rule runs at every position; a rule that matches consumes its span for that
  rule only, so two rules can claim the same characters - which is the whole point. }
procedure TArbEngine.Scan_Atoms_(var Cand: TCandArray; var Count: Integer);
var
  K, I, L: Integer;
  Norm: string;
  Num: Double;
begin
  for K := 0 to KIND_COUNT - 1 do
    begin
      I := 0;
      while (I <= High(FCps)) and (Count < MAX_CANDS) do
        begin
          Norm := '';
          Num := 0;
          L := ScanKind_(K, I, Norm, Num);
          if L <= 0 then
            begin
              Inc(I);
              Continue;
            end;
          Cand[Count].Raw := Slice_(I + 1, L);
          if Norm = '' then
              Cand[Count].Norm := Cand[Count].Raw
          else
              Cand[Count].Norm := Norm;
          Cand[Count].Kind := KIND_TAGS[K];
          Cand[Count].Start_ := I + 1;
          Cand[Count].Len_ := L;
          Cand[Count].Score := KIND_SCORE[K];
          Cand[Count].From_Shape := False;
          Inc(Count);
          Inc(I, L);
        end;
    end;
end;

{ Shape-only candidates: a regexp style rule that knows what a date LOOKS like and
  nothing about whether it exists.  This is what makes the validation step visible:
  2026-02-30 is proposed here and refused later. }
procedure TArbEngine.Add_Shape_Cands_(var Cand: TCandArray; var Count: Integer);
var
  I, J, K, N: Integer;

  procedure Push_(const Start_, Len_: Integer; const Kind_: string; const Score_: Integer);
  var
    D: Integer;
  begin
    if Count >= MAX_CANDS then
        Exit;
    for D := 0 to Count - 1 do
      if (Cand[D].Start_ = Start_) and (Cand[D].Len_ = Len_) then
          Exit;                       // the same span is already proposed
    Cand[Count].Raw := Slice_(Start_, Len_);
    Cand[Count].Norm := Cand[Count].Raw;
    Cand[Count].Kind := Kind_;
    Cand[Count].Start_ := Start_;
    Cand[Count].Len_ := Len_;
    Cand[Count].Score := Score_ - SHAPE_PENALTY;
    Cand[Count].From_Shape := True;
    Inc(Count);
  end;

  function Digits_At_(const P, Cnt: Integer): Boolean;
  var
    X: Integer;
  begin
    Result := True;
    for X := 0 to Cnt - 1 do
      if not Cp_IsDigit(FCps[P + X].Code) then
          Exit(False);
  end;

begin
  N := Length(FCps);
  I := 0;
  while (I < N) and (Count < MAX_CANDS) do
    begin
      // YYYY-MM-DD : shape only, February 30 included on purpose
      if (I + 10 <= N) and Digits_At_(I, 4) and (FCps[I + 4].Code = Ord('-')) and
         Digits_At_(I + 5, 2) and (FCps[I + 7].Code = Ord('-')) and Digits_At_(I + 8, 2) then
        begin
          Push_(I + 1, 10, '日期', KIND_SCORE[3]);
          Inc(I, 10);
          Continue;
        end;
      // 17 digits plus a digit or X: shape only, the checksum is checked later
      if (I + 18 <= N) and Digits_At_(I, 17) and
         (Cp_IsDigit(FCps[I + 17].Code) or (FCps[I + 17].Code = Ord('X')) or
          (FCps[I + 17].Code = Ord('x'))) then
        begin
          Push_(I + 1, 18, '证件', KIND_SCORE[9]);
          Inc(I, 18);
          Continue;
        end;
      // 11 digits starting with 1, and not a slice of a longer number: shape only, the
      // prefix is checked by the validator
      if (I + 11 <= N) and (FCps[I].Code = Ord('1')) and Digits_At_(I, 11) and
         (not ((I + 11 < N) and Cp_IsDigit(FCps[I + 11].Code))) and
         (not ((I > 0) and Cp_IsDigit(FCps[I - 1].Code))) then
        begin
          Push_(I + 1, 11, '电话', KIND_SCORE[7]);
          Inc(I, 11);
          Continue;
        end;
      // A plain digit run: the blindest rule of all.  It knows nothing about the letters
      // it is glued to, so SKU123 and SO2026118842 both produce a number candidate that
      // the boundary rule then refuses.
      if Cp_IsDigit(FCps[I].Code) and (not ((I > 0) and Cp_IsDigit(FCps[I - 1].Code))) then
        begin
          K := I;
          while (K < N) and Cp_IsDigit(FCps[K].Code) do
              Inc(K);
          if (K - I >= 3) and (K - I <= 20) then
              Push_(I + 1, K - I, '数字', KIND_SCORE[13]);
          I := K;
          Continue;
        end;
      Inc(I);
    end;
end;

{ Does the value exist?  Nothing here is about owning characters - a candidate can be
  perfectly positioned and still describe a day that does not exist. }
function TArbEngine.Validate_(const C: TCand; out Why: string): Boolean;

  function Days_In_(const Y, M: Integer): Integer;
  begin
    case M of
      1, 3, 5, 7, 8, 10, 12: Result := 31;
      4, 6, 9, 11: Result := 30;
      2:
        if ((Y mod 4 = 0) and (Y mod 100 <> 0)) or (Y mod 400 = 0) then
            Result := 29
        else
            Result := 28;
    else
      Result := 0;
    end;
  end;

  function Id_Checksum_(const S: string): Char;
  const
    W: array[0..16] of Integer = (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2);
    MAP = '10X98765432';
  var
    X, Sum: Integer;
  begin
    Result := '?';
    if Length(S) <> 18 then
        Exit;
    Sum := 0;
    for X := 1 to 17 do
      begin
        if (S[X] < '0') or (S[X] > '9') then
            Exit;
        Sum := Sum + (Ord(S[X]) - 48) * W[X - 1];
      end;
    Result := MAP[(Sum mod 11) + 1];
  end;

var
  Y, M, D, D2: Integer;
  S: string;
  Ch: Char;
begin
  Result := True;
  Why := '';
  if C.Kind = '日期' then
    begin
      S := C.Norm;
      if Length(S) < 10 then
          Exit;
      Y := StrToIntDef(Copy(S, 1, 4), 0);
      M := StrToIntDef(Copy(S, 6, 2), 0);
      D := StrToIntDef(Copy(S, 9, 2), 0);
      if (M < 1) or (M > 12) then
        begin
          Result := False;
          Why := Format('%d 月不存在', [M]);
          Exit;
        end;
      D2 := Days_In_(Y, M);
      if (D < 1) or (D > D2) then
        begin
          Result := False;
          Why := Format('%d 年 %d 月只有 %d 天，没有 %d 号', [Y, M, D2, D]);
        end;
    end
  else if C.Kind = '证件' then
    begin
      S := C.Norm;
      Ch := Id_Checksum_(S);
      if Ch = '?' then
        begin
          Result := False;
          Why := '证件号不是 17 位数字加 1 位校验码';
        end
      else if (S[18] <> Ch) and not ((Ch = 'X') and ((S[18] = 'x') or (S[18] = 'X'))) then
        begin
          Result := False;
          Why := Format('末位校验码应为 %s，实际 %s', [Ch, S[18]]);
        end;
    end
  else if C.Kind = '电话' then
    begin
      S := C.Norm;
      if (Length(S) = 11) and ((S[1] <> '1') or (S[2] < '3') or (S[2] > '9')) then
        begin
          Result := False;
          Why := '不是有效的手机号段（1 后面必须是 3 到 9）';
        end;
    end;
end;

{ ------------------------------------------------------------- resolver --- }

procedure TArbEngine.Sort_Cands_(var Cand: TCandArray; const Count: Integer);
var
  I, J: Integer;
  Tmp: TCand;

  function Before_(const A, B: TCand): Boolean;
  begin
    if FPolicy.Longer then
      begin
        if A.Len_ <> B.Len_ then
            Exit(A.Len_ > B.Len_);
        if A.Score <> B.Score then
            Exit(A.Score > B.Score);
      end
    else if FPolicy.Score_Break then
      begin
        if A.Score <> B.Score then
            Exit(A.Score > B.Score);
        if A.Len_ <> B.Len_ then
            Exit(A.Len_ > B.Len_);
      end
    else
      begin
        // neither switch on: rule order survives, atoms before shapes
        if A.From_Shape <> B.From_Shape then
            Exit(not A.From_Shape);
        if A.Len_ <> B.Len_ then
            Exit(A.Len_ > B.Len_);
      end;
    if A.Start_ <> B.Start_ then
        Exit(A.Start_ < B.Start_);
    if A.From_Shape <> B.From_Shape then
        Exit(not A.From_Shape);
    Result := A.Kind < B.Kind;
  end;

begin
  for I := 1 to Count - 1 do
    begin
      Tmp := Cand[I];
      J := I - 1;
      while (J >= 0) and Before_(Tmp, Cand[J]) do
        begin
          Cand[J + 1] := Cand[J];
          Dec(J);
        end;
      Cand[J + 1] := Tmp;
    end;
end;

{ Walks the proposals in priority order and keeps one owner per span.  Drop_N is in/out:
  the caller may already have written the rejects that came from the validator. }
procedure TArbEngine.Resolve_(var Cand: TCandArray; const Count: Integer;
  var Kept: TCandArray; var Kept_N: Integer;
  var Dropped: TRejectArray; var Drop_N: Integer);
var
  I, J: Integer;
  Ok: Boolean;
  Reason: string;

  { The boundary rule: a value glued to a letter or a digit is part of a word, not a
    value of its own.  This is the rule that keeps 123 out of SKU123 and 2026118842 out
    of SO2026118842. }
  function Boundary_Ok_(const C: TCand; var Why: string): Boolean;
  var
    Ch: Cardinal;
  begin
    Result := True;
    Why := '';
    if C.Start_ > 1 then
      begin
        Ch := FCps[C.Start_ - 2].Code;
        if Cp_IsDigit(Ch) or Cp_IsAsciiLetter(Ch) then
          begin
            Result := False;
            Why := Format('左边紧贴 %s，不构成独立片段', [Cp_Text_(Ch)]);
            Exit;
          end;
      end;
    if C.Start_ + C.Len_ - 1 <= High(FCps) then
      begin
        Ch := FCps[C.Start_ + C.Len_ - 1].Code;
        if Cp_IsDigit(Ch) or Cp_IsAsciiLetter(Ch) then
          begin
            Result := False;
            Why := Format('右边紧贴 %s，不构成独立片段', [Cp_Text_(Ch)]);
          end;
      end;
  end;

  function Overlaps_(const A, B: TCand): Boolean;
  begin
    Result := (A.Start_ < B.Start_ + B.Len_) and (B.Start_ < A.Start_ + A.Len_);
  end;

begin
  SetLength(Kept, Count);
  Kept_N := 0;
  for I := 0 to Count - 1 do
    begin
      Ok := True;
      Reason := '';
      if FPolicy.Align and not Boundary_Ok_(Cand[I], Reason) then
          Ok := False;
      if Ok then
        for J := 0 to Kept_N - 1 do
          if Overlaps_(Cand[I], Kept[J]) then
            begin
              Ok := False;
              if Cand[I].Len_ < Kept[J].Len_ then
                  Reason := Format('与更长的 %s「%s」重叠', [Kept[J].Kind, Kept[J].Raw])
              else if Cand[I].Score < Kept[J].Score then
                  Reason := Format('分数 %d 低于已保留的 %s「%s」%d',
                    [Cand[I].Score, Kept[J].Kind, Kept[J].Raw, Kept[J].Score])
              else if not Kept[J].From_Shape then
                  Reason := Format('同一片段由更具体的原子规则保留（%s）', [Kept[J].Kind])
              else
                  Reason := Format('与已保留的 %s「%s」重叠', [Kept[J].Kind, Kept[J].Raw]);
              Break;
            end;
      if Ok then
        begin
          Kept[Kept_N] := Cand[I];
          Inc(Kept_N);
        end
      else
        begin
          Dropped[Drop_N].Raw := Cand[I].Raw;
          Dropped[Drop_N].Kind := Cand[I].Kind;
          Dropped[Drop_N].Reason := Reason;
          Dropped[Drop_N].Start_ := Cand[I].Start_;
          Dropped[Drop_N].Len_ := Cand[I].Len_;
          Inc(Drop_N);
        end;
    end;
  SetLength(Kept, Kept_N);
  SetLength(Dropped, Drop_N);
end;

procedure TArbEngine.Build_Rows_(const Cand: TCandArray; const Cand_N: Integer;
  const Kept: TCandArray; const Kept_N: Integer;
  const Dropped: TRejectArray; const Drop_N: Integer);
var
  I, J: Integer;
  Verdict, Note_: string;
  Sorted: TCandArray;
  Tmp: TCand;
begin
  FKept_Rows.Clear;
  FDrop_Rows.Clear;
  FCand_Rows.Clear;
  { index / raw / norm / kind / start / line / score / source - the kept proposals in
    text order, which is what a reader expects }
  for I := 0 to Kept_N - 1 do
      FKept_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s'#9'%d'#9'%d'#9'%d'#9'%s',
        [I + 1, Kept[I].Raw, Kept[I].Norm, Kept[I].Kind, Kept[I].Start_,
         Line_Of_Cp_(Kept[I].Start_), Kept[I].Score,
         IfThenS_(Kept[I].From_Shape, 'shape', 'atom')]));
  { index / raw / kind / reason / start / len }
  for I := 0 to Drop_N - 1 do
      FDrop_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s'#9'%d'#9'%d',
        [I + 1, Dropped[I].Raw, Dropped[I].Kind, Dropped[I].Reason,
         Dropped[I].Start_, Dropped[I].Len_]));

  { Every proposal and its fate, in text order.  A row matches a kept or dropped proposal
    only when the span AND the kind agree: the same span can be proposed twice by two
    different rules (a date and a range over 2026-02-30), and saying "kept" for the wrong
    one would be a lie. }
  Sorted := Copy(Cand, 0, Cand_N);
  for I := 1 to Cand_N - 1 do
    begin
      Tmp := Sorted[I];
      J := I - 1;
      while (J >= 0) and ((Sorted[J].Start_ > Tmp.Start_) or
        ((Sorted[J].Start_ = Tmp.Start_) and (Sorted[J].Len_ < Tmp.Len_))) do
        begin
          Sorted[J + 1] := Sorted[J];
          Dec(J);
        end;
      Sorted[J + 1] := Tmp;
    end;
  for I := 0 to Cand_N - 1 do
    begin
      Verdict := '否决';
      Note_ := '';
      for J := 0 to Kept_N - 1 do
        if (Kept[J].Start_ = Sorted[I].Start_) and (Kept[J].Len_ = Sorted[I].Len_) and
           (Kept[J].Kind = Sorted[I].Kind) then
          begin
            Verdict := '保留';
            Break;
          end;
      if Verdict = '否决' then
        for J := 0 to Drop_N - 1 do
          if (Dropped[J].Start_ = Sorted[I].Start_) and (Dropped[J].Len_ = Sorted[I].Len_) and
             (Dropped[J].Kind = Sorted[I].Kind) then
            begin
              Note_ := Dropped[J].Reason;
              Break;
            end;
      if (Verdict = '否决') and (Note_ = '') then
          Note_ := '未进入仲裁（值不成立且未开事后校验）';
      FCand_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s'#9'%d'#9'%d'#9'%s'#9'%s',
        [I + 1, Sorted[I].Raw, Sorted[I].Norm, Sorted[I].Kind,
         Line_Of_Cp_(Sorted[I].Start_), Sorted[I].Score, Verdict, Note_]));
    end;
end;

function TArbEngine.Line_Of_Cp_(const Pos1: Integer): Integer;
var
  I: Integer;
begin
  Result := 1;
  for I := 0 to Pos1 - 2 do
    if (I <= High(FCps)) and (FCps[I].Code = 10) then
        Inc(Result);
end;

procedure TArbEngine.Fill_Checks_;
var
  I: Integer;
  C: TCand;
  Ok_: Boolean;
  Why: string;
begin
  FCheck_Rows.Clear;
  FCheck_Pass := 0;
  FCheck_Fail := 0;
  for I := 0 to High(PROBE_DAYS) do
    begin
      C.Raw := PROBE_DAYS[I];
      C.Norm := PROBE_DAYS[I];
      C.Kind := '日期';
      C.Start_ := 1;
      C.Len_ := Length(PROBE_DAYS[I]);
      C.Score := KIND_SCORE[3];
      C.From_Shape := False;
      Ok_ := Validate_(C, Why);
      FCheck_Rows.Add(Format('日期'#9'%s'#9'%s'#9'%s',
        [PROBE_DAYS[I], IfThenS_(Ok_, '成立', '不成立'), Why]));
      if Ok_ then
          Inc(FCheck_Pass)
      else
          Inc(FCheck_Fail);
    end;
  for I := 0 to High(PROBE_IDS) do
    begin
      C.Raw := PROBE_IDS[I];
      C.Norm := PROBE_IDS[I];
      C.Kind := '证件';
      C.Start_ := 1;
      C.Len_ := Length(PROBE_IDS[I]);
      C.Score := KIND_SCORE[9];
      C.From_Shape := False;
      Ok_ := Validate_(C, Why);
      FCheck_Rows.Add(Format('证件'#9'%s'#9'%s'#9'%s',
        [PROBE_IDS[I], IfThenS_(Ok_, '校验码正确', '校验码错误'),
         IfThenS_(I = 2, '末位小写 x 也应算正确', Why)]));
      if Ok_ then
          Inc(FCheck_Pass)
      else
          Inc(FCheck_Fail);
    end;
end;

{ --------------------------------------------------------------- one run --- }

procedure TArbEngine.Run_Parse(const Text_: string;
  const Align, Longer, Score_Break, Validate: Boolean);
var
  All, Pool, Kept: TCandArray;
  Dropped: TRejectArray;
  All_N, Pool_N, Kept_N, Drop_N, I, J: Integer;
  Tmp_Cand: TCand;
  Why: string;
  T0: QWord;
begin
  Reset_;
  T0 := GetTickCount64;
  FPolicy.Align := Align;
  FPolicy.Longer := Longer;
  FPolicy.Score_Break := Score_Break;
  FPolicy.V_alid := Validate;
  Decode_(Text_);
  FLog.Add(Format('begin: %d code points, arbitration mode', [FText_Len]));
  FLog.Add('policy ' + Policy_Text_(FPolicy));

  // the validator runs even on an empty text: it is about the judge, not the input
  Fill_Checks_;

  if Trim(FText) = '' then
    begin
      FLog.Add('empty text, nothing to arbitrate');
      FNotes.Add('左边没有文本。贴一段带日期/金额/电话的文字，再按 F5。');
      FElapsed := Integer(GetTickCount64 - T0);
      Exit;
    end;

  SetLength(All, MAX_CANDS);
  All_N := 0;
  Scan_Atoms_(All, All_N);
  FLog.Add(Format('atom rules proposed %d', [All_N]));
  Add_Shape_Cands_(All, All_N);
  SetLength(All, All_N);
  FCands := All_N;
  FLog.Add(Format('total proposals %d (15 atom rules + 4 shape rules)', [FCands]));

  { Validation is reported for every proposal, kept or not: "does this value even exist"
    is a separate question from "does it own these characters".  With the switch on, an
    impossible value leaves the pool but keeps its reason in the drop list. }
  SetLength(Pool, All_N);
  Pool_N := 0;
  SetLength(Dropped, All_N + All_N);
  Drop_N := 0;
  for I := 0 to All_N - 1 do
    begin
      if Validate_(All[I], Why) then
        begin
          Pool[Pool_N] := All[I];
          Inc(Pool_N);
        end
      else
        begin
          Inc(FInvalid);
          FLog.Add('  value does not exist: ' + All[I].Raw + ' -- ' + Why);
          if FPolicy.V_alid then
            begin
              Dropped[Drop_N].Raw := All[I].Raw;
              Dropped[Drop_N].Kind := All[I].Kind;
              Dropped[Drop_N].Reason := '值不成立：' + Why;
              Dropped[Drop_N].Start_ := All[I].Start_;
              Dropped[Drop_N].Len_ := All[I].Len_;
              Inc(Drop_N);
            end
          else
            begin
              // the switch is off: an impossible value is a normal citizen of the pool
              // and may even win, which is exactly what the demo wants to show
              Pool[Pool_N] := All[I];
              Inc(Pool_N);
            end;
        end;
    end;
  SetLength(Pool, Pool_N);

  Sort_Cands_(Pool, Pool_N);
  Resolve_(Pool, Pool_N, Kept, Kept_N, Dropped, Drop_N);
  FKept := Kept_N;
  FDropped := Drop_N;
  FLog.Add(Format('arbitration: kept %d, dropped %d', [FKept, FDropped]));

  { The kept set is shown in text order.  Priority order is how the resolver worked, not
    how a reader reads. }
  for I := 1 to Kept_N - 1 do
    begin
      Tmp_Cand := Kept[I];
      J := I - 1;
      while (J >= 0) and (Kept[J].Start_ > Tmp_Cand.Start_) do
        begin
          Kept[J + 1] := Kept[J];
          Dec(J);
        end;
      Kept[J + 1] := Tmp_Cand;
    end;
  FKept_Arr := Copy(Kept, 0, Kept_N);

  Build_Rows_(All, All_N, Kept, Kept_N, Dropped, Drop_N);

  FNotes.Add('这一台是“候选仲裁模式”：规则只负责提出“这里可能是个日期/金额/电话”，');
  FNotes.Add('谁最终拥有这段字符，由仲裁器按策略统一裁决，落选者连同理由一起留下。');
  FNotes.Add('为什么要有这一步：规则会重叠。55 至 70 度 既是区间又像数量；');
  FNotes.Add('2026-02-30 形状完美但二月没有 30 号。仲裁器把“像”和“是”分开处理。');
  FNotes.Add('取消“事后校验”再看同一个 2026-02-30：它会立刻出现——这就是开关的作用。');
  FNotes.Add('取消“要求边界”后，SKU123 里的 123 会被当成数字单独保留。');
  FNotes.Add('取消“长的优先”后，55 至 70 度 会被“70 度”这个分数更高的数量切开。');

  FElapsed := Integer(GetTickCount64 - T0);
  FLog.Add(Format('done: %d proposals = kept %d + dropped %d, %d invalid, %d ms',
    [FCands, FKept, FDropped, FInvalid, FElapsed]));
end;

{ ----------------------------------------------------------------- access --- }

function TArbEngine.Kept_At(const Index: Integer): TCand;
begin
  Result.Raw := '';
  Result.Norm := '';
  Result.Kind := '';
  Result.Start_ := 0;
  Result.Len_ := 0;
  Result.Score := 0;
  Result.From_Shape := False;
  if (Index < 0) or (Index >= Length(FKept_Arr)) then
      Exit;
  Result := FKept_Arr[Index];
end;

{ Splits a tab separated row without TStringList.DelimitedText: the LCL build of this
  compiler has no StrictDelimiter, and a value may legitimately be empty. }
function TArbEngine.Row_Field_(const Row: string; const Index: Integer): string;
var
  I, F, P: Integer;
begin
  Result := '';
  F := 0;
  P := 1;
  for I := 1 to Length(Row) + 1 do
    if (I > Length(Row)) or (Row[I] = #9) then
      begin
        if F = Index then
            Exit(Copy(Row, P, I - P));
        Inc(F);
        P := I + 1;
      end;
end;

function TArbEngine.Has_Kept(const Raw: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FKept_Rows.Count - 1 do
    if Row_Field_(FKept_Rows[I], 1) = Raw then
        Exit(True);
end;

function TArbEngine.Drop_Reason(const Raw: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FDrop_Rows.Count - 1 do
    if Row_Field_(FDrop_Rows[I], 1) = Raw then
        Exit(Row_Field_(FDrop_Rows[I], 3));
end;

function TArbEngine.Kept_Text: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FKept_Rows.Count - 1 do
      Result := Result + IfThenS_(Result = '', '', ' | ') +
        Row_Field_(FKept_Rows[I], 1) + '/' + Row_Field_(FKept_Rows[I], 3);
end;

{ ----------------------------------------------------------------- samples --- }

function Sample_Text(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '订单 SO2026118842 金额 1234.5 元，交货 2026-02-30，复核 2026-11-30 09:12。'#13#10 +
        '客户电话 13800138000，座机 028-86123456，联系人身份证 11010519491231002X。'#13#10 +
        '物料 SKU123 螺栓 12 个，单价 3.5 元，合计 42.0 元；另 55 至 70 度 为工艺区间。'#13#10 +
        '限 2 小时内回复，邮箱 qa@factory.com，网址 https://factory.com/qa。';
    1:
      Result :=
        '图号 B12 与批次 SKU123 都别读成数字，但 123 元 是金额；'#13#10 +
        '热线 13800138000-1 是错号（多打了一位），交货 2026-02-30 也不存在。';
    2:
      Result := '';
  else
    Result := '';
  end;
end;

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '示例一：订单 + 电话 + 身份证 + 区间（默认文本）';
    1: Result := '示例二：开关实验（边界 / 长度 / 分数 / 校验 各拉一次）';
    2: Result := '示例三：空文本（看校验探针仍然运行）';
  else
    Result := '';
  end;
end;

end.
