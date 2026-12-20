{
  _584_DictEngine.pas - the dictionary (gazetteer) engine of demo 584, Lazarus/FPC.

  Port of S:\NLP_Demo\_584_NLP_DictDesk (_584_DictDeskEngine.pas + _584_DictDeskModel.pas).
  The Delphi engine called Z.NLP.Parse.Match (NLP_Match_Dict_, NLP_Match_Atoms_,
  NLP_Sort_Cands_, NLP_Resolve_) and Z.NLP.Parse.Atom.  That family is not FPC clean:
  the same probes that broke demo 583 (a mixed ':' + '：' character class, a space
  before a suffix dropping a match, a wrong start offset) are in the shared matcher, so
  this unit re implements the three layers the demo is actually about and says so here
  instead of quietly returning empty rows.

  The three layers, in the order the window shows them:

    dictionary   the user's own word list, longest phrase first, aligned to real text
                 boundaries so a phrase never starts inside an English word or a number;
    atoms        the rule scanners (amount / date / phone / order ...) that a word list
                 cannot express - same fifteen kinds as demo 583, re checked here;
    arbitration  one span, one winner: longest first, the dictionary wins a tie, and
                 every rejected candidate is counted with a reason instead of vanishing.

  Text is decoded to explicit UTF-8 code points once per run, so every offset printed
  (line, column, span) is a code point offset and can be compared with the Delphi demo.
}

unit _584_DictEngine;

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math;

type
  { One decoded UTF-8 code point, where it starts in the source and how many bytes it
    occupies there.  The byte offset is what Slice_ and Truncate_Cp_ need. }
  TCp = record
    Code: Cardinal;
    ByteOfs: Integer;
    ByteLen: Integer;
  end;

  TCpArray = array of TCp;

  THitItem = record
    Raw: string;
    Tag: string;
    Norm: string;
    Source: string;   // 词典 or 原子
    Start_: Integer;  // 1 based code point offset
    Len_: Integer;
    Line: Integer;
    Score: Integer;
  end;

  TTagItem = record
    Tag: string;
    Count: Integer;
    Pct: Double;
    Sample: string;
  end;

  TTokenItem = record
    Kind: string;     // 汉字 / 英文 / 数字 / 混合 / 标点
    Text: string;
    Start_: Integer;
    Len_: Integer;
  end;

  TTermInfo = record
    Text: string;     // as written by the user, spaces kept for display
    Tag: string;
    Cps: TCpArray;    // matching form: case folded, spaces dropped when asked
    Han: Integer;
  end;

  { A candidate before arbitration. }
  TCand = record
    Raw: string;
    Tag: string;
    Norm: string;
    Source: string;
    Start_: Integer;
    Len_: Integer;
    Score: Integer;
    From_Dict: Boolean;
  end;

  TReject = record
    Raw: string;
    Reason: string;
  end;

  TCandArray = array of TCand;
  TRejectArray = array of TReject;

  TDictEngine = class
  private
    FLog: TStringList;
    FNotes: TStringList;
    FHit_Rows: TStringList;
    FTag_Rows: TStringList;
    FToken_Rows: TStringList;
    FReject_Rows: TStringList;
    FTerms: array of TTermInfo;
    FHits: array of THitItem;
    FTags: array of TTagItem;
    FTokens: array of TTokenItem;
    FRejects: array of TReject;
    FHit_Count: Integer;
    FDropped: Integer;
    FTerm_Count: Integer;
    FTag_Count: Integer;
    FText_Len: Integer;
    FElapsed: Integer;
    FToken_Count: Integer;
    FDict_Ok: Boolean;
    FDict_Message: string;
    FKept_Dict: Integer;
    FKept_Atoms: Integer;
    FIgnore_Case: Boolean;
    FIgnore_Space: Boolean;
    FMin_Han: Integer;
    // decoded source of the last run
    FText: string;
    FCps: TCpArray;
    procedure Reset_;
    procedure Decode_(const Text_: string);
    function Slice_(const CpStart, CpLen: Integer): string;
    function Slice_Match_(const CpStart: Integer; const S: string): Boolean;
    function Truncate_Cp_(const S: string; const MaxCp: Integer): string;
    function CpAt_(const Index: Integer): Cardinal;
    { --- atom scanners: length in code points at CpStart, 0 when nothing matches --- }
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
    { --- the three layers --- }
    procedure Build_Dict_(const Terms: string);
    procedure Scan_Atoms_(var Cand: TCandArray; var Count: Integer);
    function Dict_Match_At(const I: Integer; out Term_Index: Integer): Integer;
    procedure Scan_Dict_(var Cand: TCandArray; var Count: Integer);
    procedure Tokenize_;
    procedure Sort_Cands_(var Cand: TCandArray; const Count: Integer);
    procedure Resolve_(var Cand: TCandArray; var Count: Integer);
    procedure Build_Rows_(var Cand: TCandArray; const Count: Integer);
    function Line_Of_Cp_(const Pos1: Integer): Integer;
    procedure Fail_(const Msg: string);
  public
    constructor Create;
    destructor Destroy; override;
    { Terms: one phrase per line, 'phrase|tag', '#' starts a comment. }
    procedure Run_Parse(const Text_, Terms: string;
      const Ignore_Case, Ignore_Space, With_Atoms: Boolean; const Min_Han: Integer);
    function Hit_At(const Index: Integer): THitItem;
    function Tag_At(const Index: Integer): TTagItem;
    function Token_At(const Index: Integer): TTokenItem;
    property Hit_Rows: TStringList read FHit_Rows;
    property Tag_Rows: TStringList read FTag_Rows;
    property Token_Rows: TStringList read FToken_Rows;
    property Reject_Rows: TStringList read FReject_Rows;
    property Notes: TStringList read FNotes;
    property Log_: TStringList read FLog;
    property Hit_Count: Integer read FHit_Count;
    property Dropped_Count: Integer read FDropped;
    property Term_Count: Integer read FTerm_Count;
    property Tag_Count: Integer read FTag_Count;
    property Text_Len: Integer read FText_Len;
    property Elapsed: Integer read FElapsed;
    property Token_Count: Integer read FToken_Count;
    property Dict_Ok: Boolean read FDict_Ok;
    property Dict_Message: string read FDict_Message;
    property Kept_Dict: Integer read FKept_Dict;
    property Kept_Atoms: Integer read FKept_Atoms;
    function First_Hit_Line: string;
    function Has_Hit(const Word: string): Boolean;
  end;


{ The demo text, word list and captions, kept in the unit so the window, the self test
  and any console probe all read the same bytes. }
function Sample_Text(const Index: Integer): string;
function Sample_Terms(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

implementation{ The demo texts and word lists, identical to the Delphi model so the numbers below are
  comparable with the original desk. }

function Now_Ms: Int64;
begin
  Result := Trunc(Now * MSecsPerDay);
end;

{ Kept local so the engine stays free of the desk kit: the log builder needs a one line
  conditional string in several places. }
function IfThenS_(const Cond: Boolean; const Yes_, No_: string): string;
begin
  if Cond then
      Result := Yes_
  else
      Result := No_;
end;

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

function Normalize_Cell(const S: string): string;
begin
  Result := StringReplace(StringReplace(Trim(S), #13, ' ', [rfReplaceAll]),
    #10, ' ', [rfReplaceAll]);
end;

function Grid_To_Csv(Rows: TStrings; const Delim: Char): string;
var
  I: Integer;

  function Q(const Cell: string): string;
  begin
    if (Pos(Delim, Cell) > 0) or (Pos('"', Cell) > 0) or
       (Pos(#13, Cell) > 0) or (Pos(#10, Cell) > 0) then
        Result := '"' + StringReplace(Cell, '"', '""', [rfReplaceAll]) + '"'
    else
        Result := Cell;
  end;

  function Join_Row(const S: string): string;
  var
    Parts: TStringList;
    K: Integer;
  begin
    Parts := TStringList.Create;
    try
      Parts.Delimiter := #9;
      Parts.StrictDelimiter := True;
      Parts.DelimitedText := S;
      Result := '';
      for K := 0 to Parts.Count - 1 do
        begin
          if K > 0 then
              Result := Result + Delim;
          Result := Result + Q(Parts[K]);
        end;
    finally
      Parts.Free;
    end;
  end;

begin
  Result := '';
  for I := 0 to Rows.Count - 1 do
    begin
      if I > 0 then
          Result := Result + #13#10;
      Result := Result + Join_Row(Rows[I]);
    end;
end;



{ TParseEngine }



procedure TDictEngine.Decode_(const Text_: string);
begin
  FText := Text_;
  FCps := Decode_Str_(Text_);
  FText_Len := Length(FCps);
end;

function TDictEngine.CpAt_(const Index: Integer): Cardinal;
begin
  if (Index >= 0) and (Index <= High(FCps)) then
      Result := FCps[Index].Code
  else
      Result := 0;
end;

{ Slice_ takes 1 based character offsets, the same convention the Delphi demo prints. }
function TDictEngine.Slice_(const CpStart, CpLen: Integer): string;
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

function TDictEngine.Slice_Match_(const CpStart: Integer; const S: string): Boolean;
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

function TDictEngine.Truncate_Cp_(const S: string; const MaxCp: Integer): string;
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

function TDictEngine.ScanAmount_(const I: Integer; out Norm: string;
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

function TDictEngine.ScanQty_(const I: Integer; out Norm: string;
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

function TDictEngine.ScanPct_(const I: Integer; out Norm: string;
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

function TDictEngine.ScanDate_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanTime_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanDuration_(const I: Integer; out Norm: string;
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
function TDictEngine.ScanRange_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanPhone_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanTel_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanId_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanOrder_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanEmail_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanUrl_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanNum_(const I: Integer; out Norm: string;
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

function TDictEngine.ScanCode_(const I: Integer; out Norm: string): Integer;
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

function TDictEngine.ScanKind_(const K, I: Integer; out Norm: string;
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


{ ---------------------------------------------------------------- constants --- }

const
  KIND_COUNT = 15;
  { The tag a kept atom carries into the grid.  Same order as ScanKind_'s case. }
  KIND_TAGS: array[0..KIND_COUNT - 1] of string = (
    '金额', '数量', '百分比', '日期', '时间', '时长', '区间',
    '电话', '座机', '证件', '订单号', '邮箱', '网址', '数字', '编码');

  { An atom is a rule result, so it enters arbitration with a confidence of its own; the
    dictionary gets 40 + 10 per code point because a longer phrase is a stronger claim.
    Longest span still decides first, the score only breaks a tie. }
  KIND_SCORE: array[0..KIND_COUNT - 1] of Integer = (
    90, 70, 80, 90, 85, 80, 60, 85, 85, 90, 85, 90, 90, 40, 50);

  MAX_HITS = 3000;
  MAX_TERMS = 2000;
  MAX_CANDS = 6000;

{ The demo text and word list of the Delphi model, then two more cases this port pins:
  a text where the word list overlaps itself and where an English phrase sits inside a
  longer word, and an empty text so the "nothing to parse" path is shown, not hidden. }

function Sample_Terms(const Index: Integer): string;
begin
  case Index of
    0, 1:
      Result :=
        'SMT贴片机|设备'#13#10 + '回流焊|设备'#13#10 + '贴片|工序'#13#10 +
        '波峰焊|设备'#13#10 + '三防漆|物料'#13#10 + '点胶机|设备'#13#10 +
        'AOI检测|工序'#13#10 + 'SMT|工序'#13#10 + 'SMTX|物料'#13#10 +
        '李国强|人员'#13#10 + '王海燕|人员'#13#10 + '张伟|人员'#13#10 +
        '品质部|部门'#13#10 + '设备部|部门'#13#10 + '产线A|位置'#13#10 +
        '产线B|位置';
    2:
      Result := 'SMT贴片机|设备'#13#10 + '# 这一行是注释，不会被当成词条'#13#10 +
        '回流焊|设备';
  else
    Result := '';
  end;
end;

function Sample_Text(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '设备巡检记录'#13#10 +
        '时间：2026-11-30 09:12   巡检人：李国强   班次：白班'#13#10 +
        '产线A 的 SMT贴片机 #3 温度 62.5 度，正常范围 55 至 70 度。'#13#10 +
        '同线回流焊 2 号温区偏低，已通知设备部王海燕复核，预计 2 小时。'#13#10 +
        '产线B 的点胶机今天未开机，贴片工序改由产线A 代做。'#13#10 +
        'AOI检测 工位报错 3 次，工单 SO2026118842 暂缓，请联系品质部张伟。'#13#10 +
        '备注：三防漆库存 12 桶，够用到 2026-12-15。';
    1:
      Result :=
        '产线B 的 SMT贴片机 #7 与 SMTX 转接板同时到货，smt 线已排产。'#13#10 +
        '回流焊 与 贴片 两道工序共用一个 AOI检测 工位，李国强 负责复核。';
    else
      Result := '';
  end;
end;

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '设备巡检记录（词表 16 条）';
    1: Result := '重叠词与大小写（SMT贴片机 / SMTX / smt）';
    else Result := '空文本（演示"没有可解析内容"）';
  end;
end;

{ ------------------------------------------------------------------ plumbing --- }

constructor TDictEngine.Create;
begin
  inherited Create;
  FLog := TStringList.Create;
  FNotes := TStringList.Create;
  FHit_Rows := TStringList.Create;
  FTag_Rows := TStringList.Create;
  FToken_Rows := TStringList.Create;
  FReject_Rows := TStringList.Create;
  FIgnore_Case := True;
  FIgnore_Space := True;
  FMin_Han := 2;
end;

destructor TDictEngine.Destroy;
begin
  FLog.Free;
  FNotes.Free;
  FHit_Rows.Free;
  FTag_Rows.Free;
  FToken_Rows.Free;
  FReject_Rows.Free;
  inherited Destroy;
end;

procedure TDictEngine.Reset_;
begin
  FLog.Clear;
  FNotes.Clear;
  FHit_Rows.Clear;
  FTag_Rows.Clear;
  FToken_Rows.Clear;
  FReject_Rows.Clear;
  SetLength(FHits, 0);
  SetLength(FTags, 0);
  SetLength(FTokens, 0);
  SetLength(FRejects, 0);
  FHit_Count := 0;
  FDropped := 0;
  FTerm_Count := 0;
  FTag_Count := 0;
  FToken_Count := 0;
  FText_Len := 0;
  FElapsed := 0;
  FKept_Dict := 0;
  FKept_Atoms := 0;
  FDict_Ok := True;
  FDict_Message := '';
end;

procedure TDictEngine.Fail_(const Msg: string);
begin
  FDict_Ok := False;
  if FDict_Message = '' then
      FDict_Message := Msg
  else
      FDict_Message := FDict_Message + '；' + Msg;
end;

{ A word list is one phrase per line, 'phrase|tag', '#' starts a comment.  The matching
  form is kept apart from the display form: case folding and space removal change what
  compares equal, never what the user sees. }
procedure TDictEngine.Build_Dict_(const Terms: string);
var
  L: TStringList;
  I, J, K, Han: Integer;
  S, Phrase, Tag: string;
  P: Integer;
  Cps: TCpArray;
  Tmp: TCpArray;
  C: Cardinal;
  Added: Integer;
begin
  SetLength(FTerms, 0);
  FTerm_Count := 0;
  L := TStringList.Create;
  try
    L.Text := Terms;
    Added := 0;
    for I := 0 to L.Count - 1 do
      begin
        S := Trim(L[I]);
        if S = '' then
            Continue;
        if S[1] = '#' then
            Continue;
        P := Pos('|', S);
        if P > 0 then
          begin
            Phrase := Trim(Copy(S, 1, P - 1));
            Tag := Trim(Copy(S, P + 1, Length(S)));
          end
        else
          begin
            Phrase := S;
            Tag := '词';
          end;
        if Phrase = '' then
            Continue;
        if Tag = '' then
            Tag := '词';
        if (Added >= MAX_TERMS) then
          begin
            Fail_(Format('词典 %d 条，超过建议上限 %d，只索引前 %d 条',
              [L.Count, MAX_TERMS, MAX_TERMS]));
            Break;
          end;
        Tmp := Decode_Str_(Phrase);
        if Length(Tmp) = 0 then
            Continue;
        SetLength(Cps, 0);
        Han := 0;
        for K := 0 to High(Tmp) do
          begin
            C := Tmp[K].Code;
            if Cp_IsHan(C) then
                Inc(Han);
            if FIgnore_Space and Cp_IsSpace(C) then
                Continue;
            if FIgnore_Case then
              begin
                if (C >= Ord('A')) and (C <= Ord('Z')) then
                    C := C + 32;
              end;
            J := Length(Cps);
            SetLength(Cps, J + 1);
            Cps[J].Code := C;
            Cps[J].ByteLen := Tmp[K].ByteLen;
          end;
        if Length(Cps) = 0 then
            Continue;
        J := Length(FTerms);
        SetLength(FTerms, J + 1);
        FTerms[J].Text := Phrase;
        FTerms[J].Tag := Tag;
        FTerms[J].Cps := Cps;
        FTerms[J].Han := Han;
        Inc(Added);
      end;
    FTerm_Count := Added;
    if Added = 0 then
        Fail_('词典是空的：一行写一个词，可写 词|标签');
  finally
    L.Free;
  end;
end;

{ Longest phrase first at one position, and the match has to sit on real text
  boundaries: a phrase that starts or ends with an English letter or a digit must not be
  glued to another letter or digit, otherwise 'SMT' would fire inside 'SMTX'. }
function TDictEngine.Dict_Match_At(const I: Integer; out Term_Index: Integer): Integer;
var
  T, K, P, Best, BestIdx, LenCp: Integer;
  C1, C2: Cardinal;
  Ok: Boolean;
  Before, After: Cardinal;
begin
  Result := 0;
  Term_Index := -1;
  Best := 0;
  BestIdx := -1;
  if (I < 0) or (I > High(FCps)) then
      Exit;
  if FMin_Han > 0 then
    begin
      { The minimum Han count is a guard against one character words that would fire
        everywhere; single ASCII words are still allowed because a SKU is a word too. }
    end;
  for T := 0 to High(FTerms) do
    begin
      if (FTerms[T].Han > 0) and (FTerms[T].Han < FMin_Han) and (Length(FTerms[T].Cps) = FTerms[T].Han) then
          Continue;
      P := I;
      Ok := True;
      for K := 0 to High(FTerms[T].Cps) do
        begin
          { A gap is allowed *between* the characters of a phrase, never in front of it:
            skipping spaces before the first character made the hit start one code point
            early and the grid showed a leading blank in every phrase that followed a space. }
          if FIgnore_Space and (K > 0) then
            while (P <= High(FCps)) and Cp_IsSpace(FCps[P].Code) and
                  (FCps[P].Code <> 13) and (FCps[P].Code <> 10) do
                Inc(P);
          if P > High(FCps) then
            begin
              Ok := False;
              Break;
            end;
          C1 := FCps[P].Code;
          C2 := FTerms[T].Cps[K].Code;
          if FIgnore_Case then
            begin
              if (C1 >= Ord('A')) and (C1 <= Ord('Z')) then
                  C1 := C1 + 32;
            end;
          if C1 <> C2 then
            begin
              Ok := False;
              Break;
            end;
          Inc(P);
        end;
      if not Ok then
          Continue;
      LenCp := P - I;
      { left boundary }
      C1 := FTerms[T].Cps[0].Code;
      if Cp_IsAlnum(C1) then
        begin
          Before := 0;
          if I > 0 then
              Before := FCps[I - 1].Code;
          if Cp_IsAlnum(Before) then
              Continue;
        end;
      { right boundary }
      C1 := FTerms[T].Cps[High(FTerms[T].Cps)].Code;
      if Cp_IsAlnum(C1) then
        begin
          After := 0;
          if P <= High(FCps) then
              After := FCps[P].Code;
          if Cp_IsAlnum(After) then
              Continue;
        end;
      if LenCp > Best then
        begin
          Best := LenCp;
          BestIdx := T;
        end;
    end;
  Result := Best;
  Term_Index := BestIdx;
end;

procedure TDictEngine.Scan_Dict_(var Cand: TCandArray; var Count: Integer);
var
  I, L, T: Integer;
begin
  I := 0;
  while (I <= High(FCps)) and (Count < MAX_CANDS) do
    begin
      L := Dict_Match_At(I, T);
      if (L <= 0) or (T < 0) then
        begin
          Inc(I);
          Continue;
        end;
      Cand[Count].Raw := Slice_(I + 1, L);
      Cand[Count].Tag := FTerms[T].Tag;
      Cand[Count].Norm := FTerms[T].Text;
      Cand[Count].Source := '词典';
      Cand[Count].Start_ := I + 1;
      Cand[Count].Len_ := L;
      Cand[Count].Score := 40 + L * 10;
      Cand[Count].From_Dict := True;
      Inc(Count);
      Inc(I, L);
    end;
end;

procedure TDictEngine.Scan_Atoms_(var Cand: TCandArray; var Count: Integer);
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
          Cand[Count].Tag := KIND_TAGS[K];
          Cand[Count].Source := '原子';
          Cand[Count].Start_ := I + 1;
          Cand[Count].Len_ := L;
          Cand[Count].Score := KIND_SCORE[K];
          Cand[Count].From_Dict := False;
          Inc(Count);
          Inc(I, L);
        end;
    end;
end;

{ Insertion sort in byte order: TStringList.Sort uses the locale collation, which made
  two different runs order '李强' and '张伟' differently on this machine. }
procedure TDictEngine.Sort_Cands_(var Cand: TCandArray; const Count: Integer);
var
  I, J: Integer;
  Tmp: TCand;

  function Before_(const A, B: TCand): Boolean;
  begin
    if A.Start_ <> B.Start_ then
        Exit(A.Start_ < B.Start_);
    if A.Len_ <> B.Len_ then
        Exit(A.Len_ > B.Len_);
    if A.Score <> B.Score then
        Exit(A.Score > B.Score);
    if A.From_Dict <> B.From_Dict then
        Exit(A.From_Dict);
    Result := A.Source < B.Source;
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

{ One span, one winner.  Walking the sorted list left to right and keeping a candidate
  only when it starts at or after the end of the last kept span gives longest-first
  semantics without a second pass, and every loser is counted with a reason. }
procedure TDictEngine.Resolve_(var Cand: TCandArray; var Count: Integer);
var
  I, Last_End, N, R: Integer;
  Kept: TCandArray;
begin
  SetLength(Kept, Count);
  N := 0;
  Last_End := 0;
  R := 0;
  SetLength(FRejects, 0);
  for I := 0 to Count - 1 do
    begin
      if Cand[I].Start_ <= Last_End then
        begin
          SetLength(FRejects, R + 1);
          FRejects[R].Raw := Cand[I].Raw;
          if Cand[I].Start_ < Last_End then
              FRejects[R].Reason := '与已保留的更早/更长命中重叠'
          else
              FRejects[R].Reason := '与已保留的命中同起点，长度更短';
          Inc(R);
          Continue;
        end;
      Kept[N] := Cand[I];
      Inc(N);
      Last_End := Cand[I].Start_ + Cand[I].Len_ - 1;
    end;
  FDropped := R;
  Cand := Kept;
  SetLength(Cand, N);
  { The caller reuses its own variable as "how many survived", so the new length has to
    be published here; leaving it stale read past the end of the shrunk array. }
  Count := N;
  FHit_Count := N;
end;

function TDictEngine.Line_Of_Cp_(const Pos1: Integer): Integer;
var
  I: Integer;
begin
  Result := 1;
  for I := 0 to Pos1 - 2 do
    if (I <= High(FCps)) and (FCps[I].Code = 10) then
        Inc(Result);
end;

procedure TDictEngine.Tokenize_;
var
  I, J, N: Integer;
  C: Cardinal;
  Kind: string;
  Has_Digit, Has_Letter: Boolean;
  Start_Cp: Integer;
begin
  SetLength(FTokens, 0);
  N := 0;
  I := 0;
  while I <= High(FCps) do
    begin
      C := FCps[I].Code;
      if Cp_IsSpace(C) then
        begin
          Inc(I);
          Continue;
        end;
      Start_Cp := I;
      if Cp_IsHan(C) then
        begin
          Kind := '汉字';
          Inc(I);
        end
      else if Cp_IsAlnum(C) then
        begin
          { English and digits stay glued: the last three characters of SKU123 are not a
            separate number, which is what the Delphi tokenizer did. }
          Has_Digit := False;
          Has_Letter := False;
          J := I;
          while (J <= High(FCps)) and Cp_IsAlnum(FCps[J].Code) do
            begin
              if Cp_IsDigit(FCps[J].Code) then
                  Has_Digit := True
              else
                  Has_Letter := True;
              Inc(J);
            end;
          if Has_Digit and Has_Letter then
              Kind := '混合'
          else if Has_Digit then
              Kind := '数字'
          else
              Kind := '英文';
          I := J;
        end
      else
        begin
          Kind := '标点';
          Inc(I);
        end;
      SetLength(FTokens, N + 1);
      FTokens[N].Kind := Kind;
      FTokens[N].Text := Slice_(Start_Cp + 1, I - Start_Cp);
      FTokens[N].Start_ := Start_Cp + 1;
      FTokens[N].Len_ := I - Start_Cp;
      Inc(N);
    end;
  FToken_Count := N;
end;

procedure TDictEngine.Build_Rows_;
var
  I, J, N, Idx: Integer;
  // Plain dynamic arrays, not a TStringList: IndexOf and Sort both go through
  // AnsiCompareText on this build, which raises EOSError 6 (OS code 6) inside an LCL
  // process - measured again here on the first windowed run of 584.  '=' and '<' on
  // an AnsiString compare bytes and are stable regardless of the ambient code page.
  Tag_Arr: array of string;
  Cnt_Arr: array of Integer;
  Sam_Arr: array of string;
  Tmp: TTagItem;
begin
  FHit_Rows.Clear;
  FTag_Rows.Clear;
  FToken_Rows.Clear;
  FReject_Rows.Clear;
  SetLength(FHits, Count);
  FKept_Dict := 0;
  FKept_Atoms := 0;
  SetLength(Tag_Arr, 0);
  SetLength(Cnt_Arr, 0);
  SetLength(Sam_Arr, 0);
  for I := 0 to Count - 1 do
    begin
      FHits[I].Raw := Cand[I].Raw;
      FHits[I].Tag := Cand[I].Tag;
      FHits[I].Norm := Cand[I].Norm;
      FHits[I].Source := Cand[I].Source;
      FHits[I].Start_ := Cand[I].Start_;
      FHits[I].Len_ := Cand[I].Len_;
      FHits[I].Line := Line_Of_Cp_(Cand[I].Start_);
      FHits[I].Score := Cand[I].Score;
      if Cand[I].From_Dict then
          Inc(FKept_Dict)
      else
          Inc(FKept_Atoms);
      { index / raw / tag / norm / start / line / score / source }
      FHit_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s'#9'%d'#9'%d'#9'%d'#9'%s',
        [I + 1, FHits[I].Raw, FHits[I].Tag, FHits[I].Norm, FHits[I].Start_,
         FHits[I].Line, FHits[I].Score, FHits[I].Source]));
      Idx := -1;
      for J := 0 to Length(Tag_Arr) - 1 do
        if Tag_Arr[J] = FHits[I].Tag then
          begin
            Idx := J;
            Break;
          end;
      if Idx < 0 then
        begin
          Idx := Length(Tag_Arr);
          SetLength(Tag_Arr, Idx + 1);
          SetLength(Cnt_Arr, Idx + 1);
          SetLength(Sam_Arr, Idx + 1);
          Tag_Arr[Idx] := FHits[I].Tag;
          Cnt_Arr[Idx] := 0;
          Sam_Arr[Idx] := '';
        end;
      Inc(Cnt_Arr[Idx]);
      if Sam_Arr[Idx] = '' then
          Sam_Arr[Idx] := FHits[I].Raw;
    end;

  N := Length(Tag_Arr);
  SetLength(FTags, N);
  FTag_Count := N;
  for I := 0 to N - 1 do
    begin
      FTags[I].Tag := Tag_Arr[I];
      FTags[I].Count := Cnt_Arr[I];
      FTags[I].Sample := Sam_Arr[I];
      if Count > 0 then
          FTags[I].Pct := Cnt_Arr[I] * 100 / Count
      else
          FTags[I].Pct := 0;
    end;

  { byte order, so the tag list reads the same on any host / code page }
  for I := 1 to N - 1 do
    begin
      Tmp := FTags[I];
      J := I - 1;
      while (J >= 0) and (Tmp.Tag < FTags[J].Tag) do
        begin
          FTags[J + 1] := FTags[J];
          Dec(J);
        end;
      FTags[J + 1] := Tmp;
    end;

  for I := 0 to N - 1 do
      FTag_Rows.Add(Format('%s'#9'%d'#9'%s%%'#9'%s',
        [FTags[I].Tag, FTags[I].Count, FormatFloat('0.0', FTags[I].Pct),
         FTags[I].Sample]));
  for I := 0 to FToken_Count - 1 do
      FToken_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%d'#9'%d',
        [I + 1, FTokens[I].Kind, FTokens[I].Text, FTokens[I].Start_, FTokens[I].Len_]));
  for I := 0 to FDropped - 1 do
      FReject_Rows.Add(FRejects[I].Raw + #9 + FRejects[I].Reason);
  N := 0;
  for I := 0 to High(FTokens) do
      Inc(N);
  if N <> FToken_Count then
      FLog.Add('词元计数不自洽：' + IntToStr(N) + ' / ' + IntToStr(FToken_Count));
end;

procedure TDictEngine.Run_Parse(const Text_, Terms: string;
  const Ignore_Case, Ignore_Space, With_Atoms: Boolean; const Min_Han: Integer);
var
  Cand: TCandArray;
  Count: Integer;
  T0, T1: QWord;
begin
  Reset_;
  T0 := GetTickCount64;
  FIgnore_Case := Ignore_Case;
  FIgnore_Space := Ignore_Space;
  FMin_Han := Max(1, Min_Han);
  FText := Text_;
  Decode_(FText);
  FText_Len := Length(FCps);
  FLog.Add(Format('开始：%d 字符，词典模式（EntityRuler 思想）', [FText_Len]));

  if Trim(FText) = '' then
    begin
      FLog.Add('文本为空，没有可解析的内容');
      FNotes.Add('左边没有文本。贴一段话，或者在词典里加几个词再按 F5。');
      FElapsed := Integer(GetTickCount64 - T0);
      Exit;
    end;

  Build_Dict_(Terms);
  FLog.Add(Format('词典：%d 条，忽略大小写 %s，忽略空格 %s，最少汉字 %d',
    [FTerm_Count, BoolToStr(FIgnore_Case, True), BoolToStr(FIgnore_Space, True), FMin_Han]));

  Tokenize_;
  FLog.Add(Format('词元：%d 个（英文与数字合并成一个词元，所以 SKU123 里的 123 不会被单独切开）',
    [FToken_Count]));

  SetLength(Cand, MAX_CANDS);
  Count := 0;
  Scan_Dict_(Cand, Count);
  FLog.Add(Format('词典候选：%d 个（每个位置取最长词）', [Count]));
  if With_Atoms then
    begin
      T1 := Count;
      Scan_Atoms_(Cand, Count);
      FLog.Add(Format('原子候选：%d 个（金额/日期/电话/订单号等规则扫描）', [Count - Integer(T1)]));
    end;
  Sort_Cands_(Cand, Count);
  Resolve_(Cand, Count);
  FLog.Add(Format('仲裁：保留 %d 个，否决 %d 个（重叠、被更长命中覆盖）',
    [FHit_Count, FDropped]));

  Build_Rows_(Cand, Count);

  FNotes.Add('这一台是"词典模式"：它只相信你给的词表，看到的每个命中都能追回到某个词条。');
  FNotes.Add('词表写法：一行一个词；"词|标签"给词分类；"#"开头是注释。匹配时同一位置取最长词，');
  FNotes.Add('所以词表里同时有"贴片"和"SMT贴片机"时，文本里的 SMT贴片机 会整体命中，不会被切碎。');
  FNotes.Add('勾了"同时抽原子实体"后，规则扫描器（金额/日期/电话…）的候选也会进来，和词典候选一起仲裁。');
  FNotes.Add('词元页是底层文本切分结果：汉字、英文、数字、标点各自成段，英文与数字粘连算一个词元。');
  if not FDict_Ok then
      FNotes.Add('注意：' + FDict_Message);

  FElapsed := Integer(GetTickCount64 - T0);
  FLog.Add(Format('完成：%d 命中 / %d 标签 / %d 词元 / %d ms',
    [FHit_Count, FTag_Count, FToken_Count, FElapsed]));
end;

function TDictEngine.Hit_At(const Index: Integer): THitItem;
begin
  if (Index >= 0) and (Index <= High(FHits)) then
      Result := FHits[Index]
  else
    begin
      Result.Raw := '';
      Result.Tag := '';
      Result.Norm := '';
      Result.Source := '';
      Result.Start_ := 0;
      Result.Len_ := 0;
      Result.Line := 0;
      Result.Score := 0;
    end;
end;

function TDictEngine.Tag_At(const Index: Integer): TTagItem;
begin
  if (Index >= 0) and (Index <= High(FTags)) then
      Result := FTags[Index]
  else
    begin
      Result.Tag := '';
      Result.Count := 0;
      Result.Pct := 0;
      Result.Sample := '';
    end;
end;

function TDictEngine.Token_At(const Index: Integer): TTokenItem;
begin
  if (Index >= 0) and (Index <= High(FTokens)) then
      Result := FTokens[Index]
  else
    begin
      Result.Kind := '';
      Result.Text := '';
      Result.Start_ := 0;
      Result.Len_ := 0;
    end;
end;

function TDictEngine.First_Hit_Line: string;
begin
  if FHit_Rows.Count > 0 then
      Result := FHit_Rows[0]
  else
      Result := '';
end;

function TDictEngine.Has_Hit(const Word: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FHit_Count - 1 do
    if FHits[I].Raw = Word then
        Exit(True);
end;

end.
