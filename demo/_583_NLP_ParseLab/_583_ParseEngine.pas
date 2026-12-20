unit _583_ParseEngine;

{
  _583_ParseEngine.pas - the non visual engine of demo 583 (NLP 解析知识台), Lazarus/FPC
  port of _583_ParseLabUnit.pas (Delphi VCL) from S:\NLP_Demo\_583_NLP_ParseLab.

  WHAT THE DELPHI ORIGINAL DOES
  -----------------------------
  One pass over a pasted business document yields four answers, and the demo shows all of
  them at once:
    * entities   - 15 atom kinds (amount, quantity, percent, date, time, duration, range,
                   phone, tel, id, order, email, url, number, code), each with the raw
                   span, a normalised value, the source line and the 1 based character
                   offset, overlapping hits folded away so a date does not also report the
                   digits inside it;
    * fields     - a six field schema (订单号 / 客户 / 金额 / 日期 / 电话 / 备注) where a
                   missing field is reported as missing rather than as an empty string;
    * table      - markdown pipe table, CSV or TSV detection, plus a per column guess
                   (金额 / 日期 / 数字 / 文本) measured on the data cells;
    * rule       - one user supplied rule, every match, each with its capture value.

  WHY THIS UNIT DOES NOT CALL Z.NLP.Parse
  ---------------------------------------
  The Delphi original is built on the Z.NLP.Parse units in X:\Chinese: Core, Atom, Pattern,
  Schema and Table.  That library was measured directly under FPC 3.2.2 before writing a
  single line here, and it is not FPC clean.  Evidence, from the probes kept in
  Q:\NLP_Demo\Temp\probe583:

    mode DELPHI, AnsiString / UTF-8
      A schema label rule mixing ASCII colon with the full width colon inside a single
      character class makes TNLP_Pattern report "unclosed character class", so the field
      rule never compiles.  That shape is what the demo's own six field schema uses.
      NLP_Find_All_ over a labelled amount with a space before the unit returns 0 hits,
      while the same text without the space is found, so the atom itself works and the
      schema path does not.  A rule capturing an amount therefore reports 0 matches on the
      demo's own sample.

    mode DELPHIUNICODE, UnicodeString
      A han only capture class returns no match on a four character Chinese company name.
      A date atom matches, but reports Start_=16 for an 11 character value inside a 16
      character text, i.e. byte and character offsets are mixed.

  Porting on top of that would produce a demo that silently answers "0 entities" on its own
  sample, which is worse than no port at all, so the behaviour is re implemented here on
  explicit UTF-8 code points.  The public surface is the one the form needs and the one the
  Delphi unit exposed: Parse_All, Parse_Rule, entity / field / table / column / rule
  accessors.  The re implementation keeps the documented semantics of the library:

    * bare digits are never an amount (the library says so and so does this unit): an
      amount needs a currency marker, either the yen sign in front or 元 / 块 / 万元 behind;
    * two kinds may cover the same characters (a landline reads as a range, a date reads as
      a number); the more specific kind wins through KIND_RANK and the contained hit is
      folded into its parent instead of being listed twice;
    * a missing optional field is missing, not an empty string;
    * the user rule grammar is the one the UI documents: an optional literal label, an
      optional colon, optional spaces, then exactly one named atom capture.  Anything
      outside that grammar is rejected with a message instead of being guessed at.

  Limits, all of them visible in the UI:
    * entities are capped at MAX_ENTITIES and rule hits at MAX_RULE_HITS, so a pasted novel
      cannot freeze the grid (the Delphi unit has the same two ceilings);
    * the rule engine is deliberately small: no alternation, no repetition on captures.
      The Delphi DSL supports far more; this port documents what it does support and says
      so in the rule message, because a half understood DSL is a bug factory.

  Rows are TAB separated text, one grid row per line, in the fixed column order documented
  next to each list, exactly as in the original.

  Note for maintainers: this unit is deliberately free of LCL and of the desk kit, so the
  probe programs in Q:\NLP_Demo\Temp compile it with plain fpc and check the engine without
  a window.  Keep it that way: the form unit owns every pixel, this unit owns every byte.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math;

const
  KIND_COUNT = 15;
  // Hard ceiling so a pasted novel cannot freeze the grid.
  MAX_ENTITIES = 4000;
  MAX_RULE_HITS = 500;

  KIND_CAPTION: array[0..KIND_COUNT - 1] of string = (
    '金额', '数量', '百分比', '日期', '时间', '时长', '区间',
    '电话', '座机', '证件', '订单号', '邮箱', '网址', '数字', '编码');

  KIND_ATOM_NAME: array[0..KIND_COUNT - 1] of string = (
    'amount', 'qty', 'pct', 'date', 'time', 'dur', 'range',
    'phone', 'tel', 'id', 'order', 'email', 'url', 'num', 'code');

  { Two kinds can cover the very same characters - a landline looks like a range, a date
    looks like a number.  When that happens the human wants the more specific reading, so
    the smaller rank wins the span. }
  KIND_RANK: array[0..KIND_COUNT - 1] of Byte = (
    0, 2, 1, 0, 1, 0, 3,
    0, 0, 0, 0, 0, 0, 4, 2);

type
  { One decoded UTF-8 code point.  ByteOfs is 1 based and points at the first byte, so the
    raw text can be sliced back out of the original string without re encoding anything. }
  TCpRec = record
    Code: Cardinal;
    ByteOfs: Integer;
    ByteLen: Integer;
  end;
  TCpArray = array of TCpRec;

  TEntity_Item = record
    Kind_Name: string;
    Rank: Byte;
    Norm: string;
    Raw: string;
    Number: Double;
    Pos_: Integer;      // 1 based character offset
    Len_: Integer;      // length in characters
    Line: Integer;
  end;

  // One table column, judged by what its cells parse as.
  TColumn_Guess = record
    Title: string;
    Guess: string;      // amount / date / number / text
    Hit: Integer;
    Total: Integer;
    Sample: string;
  end;

  TField_Item = record
    Name_: string;
    Status: string;     // 命中 / 缺失
    Norm: string;
    Raw: string;
    Pos_: Integer;
    Len_: Integer;
    Has_: Boolean;
  end;

  TParseEngine = class
  private
    FLog: TStringList;
    FEntity_Rows: TStringList;
    FField_Rows: TStringList;
    FTable_Rows: TStringList;
    FCol_Rows: TStringList;
    FRule_Rows: TStringList;
    FEntities: array of TEntity_Item;
    FEntity_Count: Integer;
    FEntity_Truncated: Boolean;
    FMerged: Integer;
    FKind_Counts: array[0..KIND_COUNT - 1] of Integer;
    FKind_Summary: string;
    FFields: array of TField_Item;
    FField_Hit: Integer;
    FField_Missing: Integer;
    FField_Missing_List: string;
    FField_Text: string;
    FTable_Kind_Text: string;
    FTable_Row: Integer;
    FTable_Col: Integer;
    FTable_Header: Boolean;
    FTable_Grid: array of array of string;   // decoded cells
    FCols: array of TColumn_Guess;
    FRule_Ok: Boolean;
    FRule_Message: string;
    FRule_Field: string;
    FRule_Matches: Integer;
    FRule_Value: string;
    FElapsed: Integer;
    FText_Len: Integer;
    // decoded source of the last Parse_All / Parse_Rule call
    FText: string;
    FCps: TCpArray;
    procedure Decode_(const Text_: string);
    procedure Reset_;
    procedure Scan_Entities_;
    procedure Sort_Entities_;
    procedure Prune_Contained_;
    procedure Mark_Lines_;
    procedure Build_Entity_Rows_;
    procedure Parse_Fields_;
    procedure Parse_Table_;
    procedure Guess_Columns_;
    function Col_Summary_: string;
    function Col_Count_: Integer;
    function Col_(const Index: Integer): TColumn_Guess;
    function Slice_(const CpStart, CpLen: Integer): string;
    { Compares the text at a 1 based code point offset with an UTF-8 literal, code point
      by code point.  Byte comparing AnsiStrings here would split Chinese units in half. }
    function Slice_Match_(const CpStart: Integer; const S: string): Boolean;
    { Cuts a string by code points, never in the middle of a UTF-8 sequence. }
    function Truncate_Cp_(const S: string; const MaxCp: Integer): string;
    function CpAt_(const Index: Integer): Cardinal;
    // atom scanners: return the length in code points at CpStart, 0 when no hit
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
    function FindField_(const Labels: array of string; const Sep: Boolean;
      const ValueKind: Integer; const HanMin, HanMax: Integer;
      out Status, Norm, Raw: string; out Pos_, Len_: Integer): Boolean;
    function WholeCellKind_(const Cell: string): string;
  public
    constructor Create;
    destructor Destroy; override;
    { Entities + fields + table in one pass. }
    procedure Parse_All(const Text_: string);
    { One user rule, all matches, no schema involved. }
    procedure Parse_Rule(const Text_, Rule_: string);
    function Entity_At(const Index: Integer): TEntity_Item;
    function Field_At(const Index: Integer): TField_Item;
    function Field_Count: Integer;
    property Log_: TStringList read FLog;
    // kind / norm / raw / line / pos / number
    property Entity_Rows: TStringList read FEntity_Rows;
    // field / status / norm / raw / line / pos
    property Field_Rows: TStringList read FField_Rows;
    // raw cells of the detected table
    property Table_Rows: TStringList read FTable_Rows;
    // column / guess / hit / sample
    property Col_Rows: TStringList read FCol_Rows;
    // match no / capture / norm / raw / line / pos
    property Rule_Rows: TStringList read FRule_Rows;
    property Entity_Count: Integer read FEntity_Count;
    property Entity_Truncated: Boolean read FEntity_Truncated;
    property Merged_Count: Integer read FMerged;
    property Kind_Summary: string read FKind_Summary;
    property Field_Hit: Integer read FField_Hit;
    property Field_Missing: Integer read FField_Missing;
    property Field_Missing_List: string read FField_Missing_List;
    property Field_Text: string read FField_Text;
    property Table_Kind_Text: string read FTable_Kind_Text;
    property Table_Row_Count: Integer read FTable_Row;
    property Table_Col_Count: Integer read FTable_Col;
    property Table_Has_Header: Boolean read FTable_Header;
    property Col_Count: Integer read Col_Count_;
    property Cols[const Index: Integer]: TColumn_Guess read Col_;
    property Rule_Ok: Boolean read FRule_Ok;
    property Rule_Message: string read FRule_Message;
    property Rule_Matches: Integer read FRule_Matches;
    property Rule_Value: string read FRule_Value;
    property Rule_Field: string read FRule_Field;
    property Elapsed: Integer read FElapsed;
    property Text_Len: Integer read FText_Len;
  end;

{ Quotes only when needed, so the exported file opens in Excel as a table. }
function Grid_To_Csv(Rows: TStrings; const Delim: Char): string;

{ 0 work order, 1 quotation, 2 contact list, 3 markdown table. }
function Sample_Text(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

implementation

{ Standalone UTF-8 decoder.  Decode_ keeps the result inside the engine because the atom
  scanners slice the original bytes; the rule compiler needs a second, independent decode
  for the literal label of a rule, which is what this one is for. }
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

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '工单';
    1: Result := '报价单';
    2: Result := '通讯录';
    3: Result := '表格';
  else
    Result := '示例';
  end;
end;

function Sample_Text(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '工单号：SO2026118842'#13#10 +
        '客户名称：成都锦江电子有限公司'#13#10 +
        '下单时间：2026-11-28 09:12'#13#10 +
        '金额：1234.50元'#13#10 +
        '联系电话：13800138000'#13#10 +
        '座机：028-85567712'#13#10 +
        '备注：急件'#13#10 +
        ''#13#10 +
        '问题描述：'#13#10 +
        '客户的 3 台 SMT 贴片机在 11 月 26 日凌晨 2:30 左右出现批次性偏移，'#13#10 +
        '停机约 4.5 小时，产能损失 15%，要求 12 月 5 日前完成上门校准。'#13#10 +
        '订单 SO2026118840 与 SO2026118841 为同一批次，请一并核查。'#13#10 +
        '发票已发送至 service@jinjiang-elec.com.cn，'#13#10 +
        '服务单见 https://www.jinjiang-elec.com.cn/ticket/118842';
    1:
      Result :=
        '报价单编号：QT-2026-0921'#13#10 +
        '致：重庆江北机械制造有限公司'#13#10 +
        '产品：不锈钢法兰 DN50'#13#10 +
        '数量：120 件'#13#10 +
        '单价：86.50元'#13#10 +
        '合计：10380.00元'#13#10 +
        '折扣：9.5 折，优惠 5%'#13#10 +
        '交期：2026-12-15 前'#13#10 +
        '报价有效期：30 天'#13#10 +
        '联系电话：023-67891234'#13#10 +
        '邮箱：sales@cqjb-machinery.com'#13#10 +
        '备注：含税含运';
    2:
      Result :=
        '张三，13800138000，zhangsan@example.com，工号 A1024'#13#10 +
        '李四，13900139000，lisi@example.com，工号 A1025'#13#10 +
        '王五，028-85567712，wangwu@example.com，工号 A1026'#13#10 +
        '赵六，13800138000，zhaoliu@example.com，工号 A1027';
    3:
      Result :=
        '| 项目名称 | 供应商 | 金额 | 交付日期 | 状态 |'#13#10 +
        '| --- | --- | --- | --- | --- |'#13#10 +
        '| 服务器采购 | 成都联信科技 | 128000.00元 | 2026-12-10 | 已下单 |'#13#10 +
        '| 机柜扩容 | 四川宏达机电 | 45900.50元 | 2026-12-18 | 待审批 |'#13#10 +
        '| 网络改造 | 重庆江北网络 | 88000.00元 | 2027-01-05 | 已验收 |';
  else
    Result := '';
  end;
end;

{ TParseEngine }

constructor TParseEngine.Create;
begin
  inherited Create;
  FLog := TStringList.Create;
  FEntity_Rows := TStringList.Create;
  FField_Rows := TStringList.Create;
  FTable_Rows := TStringList.Create;
  FCol_Rows := TStringList.Create;
  FRule_Rows := TStringList.Create;
end;

destructor TParseEngine.Destroy;
begin
  FLog.Free;
  FEntity_Rows.Free;
  FField_Rows.Free;
  FTable_Rows.Free;
  FCol_Rows.Free;
  FRule_Rows.Free;
  inherited Destroy;
end;

procedure TParseEngine.Decode_(const Text_: string);
begin
  FText := Text_;
  FCps := Decode_Str_(Text_);
  FText_Len := Length(FCps);
end;

function TParseEngine.CpAt_(const Index: Integer): Cardinal;
begin
  if (Index >= 0) and (Index <= High(FCps)) then
      Result := FCps[Index].Code
  else
      Result := 0;
end;

{ Slice_ takes 1 based character offsets, the same convention the Delphi demo prints. }
function TParseEngine.Slice_(const CpStart, CpLen: Integer): string;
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

function TParseEngine.Slice_Match_(const CpStart: Integer; const S: string): Boolean;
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

function TParseEngine.Truncate_Cp_(const S: string; const MaxCp: Integer): string;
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

procedure TParseEngine.Reset_;
var
  I: Integer;
begin
  FLog.Clear;
  FEntity_Rows.Clear;
  FField_Rows.Clear;
  FTable_Rows.Clear;
  FCol_Rows.Clear;
  FRule_Rows.Clear;
  SetLength(FEntities, 0);
  SetLength(FCols, 0);
  SetLength(FFields, 0);
  SetLength(FTable_Grid, 0);
  FEntity_Count := 0;
  FEntity_Truncated := False;
  FMerged := 0;
  FKind_Summary := '';
  FField_Hit := 0;
  FField_Missing := 0;
  FField_Missing_List := '';
  FField_Text := '';
  FTable_Kind_Text := '无';
  FTable_Row := 0;
  FTable_Col := 0;
  FTable_Header := False;
  for I := 0 to KIND_COUNT - 1 do
      FKind_Counts[I] := 0;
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

function TParseEngine.ScanAmount_(const I: Integer; out Norm: string;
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

function TParseEngine.ScanQty_(const I: Integer; out Norm: string;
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

function TParseEngine.ScanPct_(const I: Integer; out Norm: string;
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

function TParseEngine.ScanDate_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanTime_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanDuration_(const I: Integer; out Norm: string;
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
function TParseEngine.ScanRange_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanPhone_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanTel_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanId_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanOrder_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanEmail_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanUrl_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanNum_(const I: Integer; out Norm: string;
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

function TParseEngine.ScanCode_(const I: Integer; out Norm: string): Integer;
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

function TParseEngine.ScanKind_(const K, I: Integer; out Norm: string;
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

procedure TParseEngine.Scan_Entities_;
var
  K, I, L, Room: Integer;
  Item: TEntity_Item;
  Norm: string;
  Num: Double;
begin
  SetLength(FEntities, 0);
  FEntity_Count := 0;
  FEntity_Truncated := False;
  FMerged := 0;
  for K := 0 to KIND_COUNT - 1 do
    begin
      FKind_Counts[K] := 0;
      I := 0;
      while I <= High(FCps) do
        begin
          Room := MAX_ENTITIES - FEntity_Count;
          if Room <= 0 then
            begin
              FEntity_Truncated := True;
              Break;
            end;
          L := ScanKind_(K, I, Norm, Num);
          if L <= 0 then
            begin
              Inc(I);
              Continue;
            end;
          Item.Kind_Name := KIND_CAPTION[K];
          Item.Rank := KIND_RANK[K];
          Item.Raw := Slice_(I + 1, L);
          if Norm = '' then
              Item.Norm := Item.Raw
          else
              Item.Norm := Norm;
          Item.Number := Num;
          Item.Pos_ := I + 1;
          Item.Len_ := L;
          Item.Line := 0;
          SetLength(FEntities, Length(FEntities) + 1);
          FEntities[High(FEntities)] := Item;
          Inc(FEntity_Count);
          Inc(FKind_Counts[K]);
          Inc(I, L);
        end;
    end;
end;

procedure TParseEngine.Sort_Entities_;
var
  I, J: Integer;
  T: TEntity_Item;
begin
  // Small arrays normally; insertion sort keeps this dependency free and stable for the
  // equal positions produced by overlapping kinds.
  for I := 1 to High(FEntities) do
    begin
      T := FEntities[I];
      J := I - 1;
      while (J >= 0) and
            ((FEntities[J].Pos_ > T.Pos_) or
             ((FEntities[J].Pos_ = T.Pos_) and (FEntities[J].Len_ < T.Len_)) or
             ((FEntities[J].Pos_ = T.Pos_) and (FEntities[J].Len_ = T.Len_) and
              (FEntities[J].Rank > T.Rank))) do
        begin
          FEntities[J + 1] := FEntities[J];
          Dec(J);
        end;
      FEntities[J + 1] := T;
    end;
end;

{ Overlapping kinds produce noise: the digits inside a date, the landline inside a range.
  A hit that lies entirely inside a longer hit adds nothing a human wants to read, so it is
  folded away here.  The list arrives sorted by position with the longest hit first at equal
  positions, which makes this a single backward scan over the kept prefix. }
procedure TParseEngine.Prune_Contained_;
var
  I, J, Kept, Span_End: Integer;
  Contained: Boolean;
begin
  if Length(FEntities) = 0 then
      Exit;
  Kept := 0;
  for I := 0 to High(FEntities) do
    begin
      Contained := False;
      J := Kept - 1;
      while (J >= 0) and (FEntities[J].Pos_ + FEntities[J].Len_ > FEntities[I].Pos_) do
        begin
          Span_End := FEntities[J].Pos_ + FEntities[J].Len_;
          if (FEntities[J].Pos_ <= FEntities[I].Pos_) and
             (Span_End >= FEntities[I].Pos_ + FEntities[I].Len_) and
             (FEntities[J].Len_ >= FEntities[I].Len_) then
            begin
              Contained := True;
              Break;
            end;
          Dec(J);
        end;
      if Contained then
          Continue;
      if Kept <> I then
          FEntities[Kept] := FEntities[I];
      Inc(Kept);
    end;
  FMerged := Length(FEntities) - Kept;
  SetLength(FEntities, Kept);
  FEntity_Count := Kept;

  // the summary line has to match what the grid actually shows
  for J := 0 to KIND_COUNT - 1 do
      FKind_Counts[J] := 0;
  for I := 0 to Kept - 1 do
    for J := 0 to KIND_COUNT - 1 do
      if FEntities[I].Kind_Name = KIND_CAPTION[J] then
        begin
          Inc(FKind_Counts[J]);
          Break;
        end;
  FKind_Summary := '';
  for J := 0 to KIND_COUNT - 1 do
    if FKind_Counts[J] > 0 then
      begin
        if FKind_Summary <> '' then
            FKind_Summary := FKind_Summary + ' · ';
        FKind_Summary := FKind_Summary + Format('%s %d', [KIND_CAPTION[J], FKind_Counts[J]]);
      end;
  if FKind_Summary = '' then
      FKind_Summary := '未命中任何实体';
end;

procedure TParseEngine.Mark_Lines_;
var
  I, P, Line_: Integer;
begin
  // Entities are already ordered by position, so one forward walk is enough.
  Line_ := 1;
  P := 1;
  for I := 0 to High(FEntities) do
    begin
      while P < FEntities[I].Pos_ do
        begin
          if P <= Length(FCps) then
            begin
              if FCps[P - 1].Code = 10 then
                  Inc(Line_)
              else if (FCps[P - 1].Code = 13) and
                      ((P = Length(FCps)) or (FCps[P].Code <> 10)) then
                  Inc(Line_);
            end;
          Inc(P);
        end;
      FEntities[I].Line := Line_;
    end;
end;

procedure TParseEngine.Build_Entity_Rows_;
var
  I: Integer;
  E: TEntity_Item;
begin
  for I := 0 to High(FEntities) do
    begin
      E := FEntities[I];
      FEntity_Rows.Add(E.Kind_Name + #9 + E.Norm + #9 + E.Raw + #9 +
        IntToStr(E.Line) + #9 + IntToStr(E.Pos_) + #9 + Num_To_Text_(E.Number));
    end;
end;

{ FindField_ walks the text once looking for one of the labels, then reads a value right
  after it.  The separator and the spaces are optional, as in the Delphi schema patterns. }
function TParseEngine.FindField_(const Labels: array of string; const Sep: Boolean;
  const ValueKind: Integer; const HanMin, HanMax: Integer;
  out Status, Norm, Raw: string; out Pos_, Len_: Integer): Boolean;
var
  I, K, J, L, HanRun, Lbl_Count: Integer;
  Match: Boolean;
  Norm2: string;
  Num: Double;
  LCps: array of TCpArray;
  LLen: array of Integer;
begin
  Result := False;
  Status := '缺失';
  Norm := '';
  Raw := '';
  Pos_ := 0;
  Len_ := 0;

  // Labels are UTF-8 literals while FCps holds code points, so every label is decoded
  // once up front; comparing bytes with code points would never match a Chinese label.
  Lbl_Count := Length(Labels);
  SetLength(LCps, Lbl_Count);
  SetLength(LLen, Lbl_Count);
  for K := 0 to Lbl_Count - 1 do
    begin
      LCps[K] := Decode_Str_(Labels[K]);
      LLen[K] := Length(LCps[K]);
    end;

  I := 0;
  while I <= High(FCps) do
    begin
      for K := 0 to Lbl_Count - 1 do
        begin
          if LLen[K] = 0 then
              Continue;
          if I + LLen[K] - 1 > High(FCps) then
              Continue;
          Match := True;
          for J := 0 to LLen[K] - 1 do
            if FCps[I + J].Code <> LCps[K][J].Code then
              begin
                Match := False;
                Break;
              end;
          if not Match then
              Continue;
          L := I + LLen[K];
          if (L <= High(FCps)) and Cp_IsColon(FCps[L].Code) then
              Inc(L)
          else if Sep then
              Continue;   // this field's pattern requires the separator
          while (L <= High(FCps)) and Cp_IsSpace(FCps[L].Code) do
              Inc(L);
          if ValueKind >= 0 then
            begin
              HanRun := ScanKind_(ValueKind, L, Norm2, Num);
              if HanRun = 0 then
                  Break;   // label seen, value unreadable: report missing, keep scanning
              Status := '命中';
              Norm := Norm2;
              Raw := Slice_(L + 1, HanRun);
              Pos_ := L + 1;
              Len_ := HanRun;
              Exit(True);
            end
          else
            begin
              HanRun := 0;
              while (L + HanRun <= High(FCps)) and Cp_IsHan(FCps[L + HanRun].Code) and
                    (HanRun < HanMax) do
                  Inc(HanRun);
              if HanRun < HanMin then
                  Break;
              Status := '命中';
              Norm := Slice_(L + 1, HanRun);
              Raw := Norm;
              Pos_ := L + 1;
              Len_ := HanRun;
              Exit(True);
            end;
        end;
      Inc(I);
    end;
end;

procedure TParseEngine.Parse_Fields_;
var
  F: TField_Item;
  L: TStringList;
  I: Integer;

  procedure Add_(const Name_: string; const Found: Boolean; const Status_, Norm_,
    Raw_: string; const P, N: Integer);
  begin
    F.Name_ := Name_;
    F.Status := Status_;
    F.Norm := Norm_;
    F.Raw := Raw_;
    F.Pos_ := P;
    F.Len_ := N;
    F.Has_ := Found;
    SetLength(FFields, Length(FFields) + 1);
    FFields[High(FFields)] := F;
    if Found then
        Inc(FField_Hit)
    else
      begin
        Inc(FField_Missing);
        if FField_Missing_List <> '' then
            FField_Missing_List := FField_Missing_List + ' / ';
        FField_Missing_List := FField_Missing_List + Name_;
      end;
  end;

  procedure Field_(const Name_: string; const Labels: array of string;
    const Sep: Boolean; const ValueKind, HanMin, HanMax: Integer);
  var
    St, Nm, Rw: string;
    P, N: Integer;
    Found: Boolean;
  begin
    Found := FindField_(Labels, Sep, ValueKind, HanMin, HanMax, St, Nm, Rw, P, N);
    if Found then
      begin
        Add_(Name_, True, '命中', Nm, Rw, P, N);
        FField_Rows.Add(Name_ + #9 + '命中' + #9 + Nm + #9 + Rw + #9 +
          IntToStr(P) + #9 + IntToStr(N));
      end
    else
      begin
        Add_(Name_, False, '缺失', '', '', 0, 0);
        FField_Rows.Add(Name_ + #9 + '缺失' + #9 + '-' + #9 + '-' + #9 + '-' + #9 + '-');
      end;
  end;

begin
  SetLength(FFields, 0);
  FField_Hit := 0;
  FField_Missing := 0;
  FField_Missing_List := '';
  FField_Text := '';

  // Labels first, then the atom: a labelled amount must win over a date inside the text.
  Field_('订单号', ['订单号', '工单号', '单号'], False, 10, 0, 0);
  Field_('客户', ['客户名称', '客户', '购货单位', '致'], False, -1, 2, 12);
  Field_('金额', ['金额', '合计', '总价', '小计', '应付'], False, 0, 0, 0);
  Field_('日期', ['下单时间', '日期', '交期'], False, 3, 0, 0);
  // 电话 accepts a mobile or a landline, so try both value kinds in order.
  if not FindField_(['联系电话', '联系方式', '手机', '电话'], False, 7, 0, 0,
    F.Status, F.Norm, F.Raw, F.Pos_, F.Len_) then
      Field_('电话', ['联系电话', '联系方式', '手机', '电话'], False, 8, 0, 0)
  else
    begin
      Add_('电话', True, '命中', F.Norm, F.Raw, F.Pos_, F.Len_);
      FField_Rows.Add('电话' + #9 + '命中' + #9 + F.Norm + #9 + F.Raw + #9 +
        IntToStr(F.Pos_) + #9 + IntToStr(F.Len_));
    end;
  Field_('备注', ['备注'], True, -1, 1, 20);

  L := TStringList.Create;
  try
    for I := 0 to High(FFields) do
      if FFields[I].Has_ then
          L.Add(FFields[I].Name_ + '=' + FFields[I].Norm)
      else
          L.Add(FFields[I].Name_ + '=-');
    FField_Text := StringReplace(Trim(L.Text), #13#10, ' | ', [rfReplaceAll]);
  finally
    L.Free;
  end;
end;

{ --- table detection ---------------------------------------------------------- }

function Split_Lines_(const S: string): TStringList;
var
  P, Start: Integer;
begin
  Result := TStringList.Create;
  Start := 1;
  P := 1;
  while P <= Length(S) do
    begin
      if (S[P] = #10) or (S[P] = #13) then
        begin
          Result.Add(Copy(S, Start, P - Start));
          if (S[P] = #13) and (P < Length(S)) and (S[P + 1] = #10) then
              Inc(P);
          Start := P + 1;
        end;
      Inc(P);
    end;
  if Start <= Length(S) then
      Result.Add(Copy(S, Start, Length(S) - Start + 1));
end;

function Split_Cells_(const S: string; const Delim: Char): TStringList;
var
  P: Integer;
  InQuote: Boolean;
  Buf: string;
begin
  Result := TStringList.Create;
  Buf := '';
  InQuote := False;
  P := 1;
  while P <= Length(S) do
    begin
      if S[P] = '"' then
        begin
          if InQuote and (P < Length(S)) and (S[P + 1] = '"') then
            begin
              Buf := Buf + '"';
              Inc(P);
            end
          else
              InQuote := not InQuote;
        end
      else if (S[P] = Delim) and (not InQuote) then
        begin
          Result.Add(Trim(Buf));
          Buf := '';
        end
      else
          Buf := Buf + S[P];
      Inc(P);
    end;
  Result.Add(Trim(Buf));
end;

function Is_Markdown_Sep_(const Line_: string): Boolean;
var
  S: string;
begin
  S := Trim(Line_);
  if S = '' then
      Exit(False);
  S := StringReplace(S, '|', '', [rfReplaceAll]);
  S := StringReplace(S, '-', '', [rfReplaceAll]);
  S := StringReplace(S, ':', '', [rfReplaceAll]);
  S := StringReplace(S, ' ', '', [rfReplaceAll]);
  Result := S = '';
end;

{ WholeCellKind_ answers "is this cell entirely an amount / a date / a number".
  A cell only counts when the atom consumes it end to end, which is what makes a column
  guess trustworthy: a pure amount cell is an amount column, a cell that merely contains an
  amount is a text column. }
function TParseEngine.WholeCellKind_(const Cell: string): string;
var
  Sub: TCpArray;
  Save: TCpArray;
  SaveText: string;
  SaveLen: Integer;
  L: Integer;
  Nm: string;
  Num: Double;
begin
  Result := 'text';
  if Trim(Cell) = '' then
      Exit('empty');
  // reuse this engine's decoder on the cell by swapping the buffers in and out
  Save := FCps;
  SaveText := FText;
  SaveLen := FText_Len;
  try
    Decode_(Cell);
    Sub := FCps;
    if Length(Sub) = 0 then
        Exit;
    L := ScanAmount_(0, Nm, Num);
    if L = Length(Sub) then
        Exit('amount');
    L := ScanDate_(0, Nm);
    if L = Length(Sub) then
        Exit('date');
    L := ScanNum_(0, Nm, Num);
    if L = Length(Sub) then
        Exit('number');
  finally
    FCps := Save;
    FText := SaveText;
    FText_Len := SaveLen;
  end;
end;

procedure TParseEngine.Parse_Table_;
var
  Lines: TStringList;
  Cells: TStringList;
  I, J, Cnt, Cols, R, D: Integer;
  Kind: string;
  Ln: string;
  Rows: array of TStringList;
begin
  SetLength(FTable_Grid, 0);
  FTable_Row := 0;
  FTable_Col := 0;
  FTable_Header := False;
  FTable_Kind_Text := '无';
  FTable_Rows.Clear;
  FCol_Rows.Clear;
  SetLength(FCols, 0);
  Lines := Split_Lines_(FText);
  try
    // drop trailing empty lines so a pasted text with a final newline is not a table tail
    while (Lines.Count > 0) and (Trim(Lines[Lines.Count - 1]) = '') do
        Lines.Delete(Lines.Count - 1);
    if Lines.Count < 2 then
        Exit;

    Kind := '';
    // markdown: the first two lines are pipes and line two is a separator
    if (Length(Trim(Lines[0])) > 2) and (Trim(Lines[0])[1] = '|') and
       (Trim(Lines[1])[1] = '|') and Is_Markdown_Sep_(Lines[1]) then
        Kind := 'markdown'
    else
      begin
        // CSV / TSV: the same delimiter on at least two lines, at least two fields
        for D := 1 to 2 do
          begin
            if D = 1 then
              begin
                Kind := 'csv';
                Cells := Split_Cells_(Lines[0], ',');
              end
            else
              begin
                Kind := 'tsv';
                Cells := Split_Cells_(Lines[0], #9);
              end;
            try
              Cols := Cells.Count;
            finally
              Cells.Free;
            end;
            if Cols < 2 then
              begin
                Kind := '';
                Continue;
              end;
            R := 0;
            for I := 0 to Lines.Count - 1 do
              begin
                if D = 1 then
                    Cells := Split_Cells_(Lines[I], ',')
                else
                    Cells := Split_Cells_(Lines[I], #9);
                try
                  Cnt := Cells.Count;
                finally
                  Cells.Free;
                end;
                if Cnt <> Cols then
                  begin
                    R := -1;
                    Break;
                  end;
                Inc(R);
              end;
            if R < 2 then
                Kind := '';
            if Kind <> '' then
                Break;
          end;
      end;

    if Kind = '' then
        Exit;

    SetLength(Rows, 0);
    if Kind = 'markdown' then
      begin
        FTable_Header := True;
        for I := 0 to Lines.Count - 1 do
          begin
            Ln := Trim(Lines[I]);
            if Is_Markdown_Sep_(Lines[I]) then
                Continue;
            if (Ln <> '') and (Ln[1] = '|') then
                Ln := Copy(Ln, 2, Length(Ln));
            if (Ln <> '') and (Ln[Length(Ln)] = '|') then
                Ln := Copy(Ln, 1, Length(Ln) - 1);
            Cells := Split_Cells_(Ln, '|');
            SetLength(Rows, Length(Rows) + 1);
            Rows[High(Rows)] := Cells;
          end;
      end
    else
      begin
        // A first row without any digit reads as a header, the heuristic the Delphi table
        // unit documents.
        FTable_Header := not Contains_Digit_(Lines[0]);
        for I := 0 to Lines.Count - 1 do
          begin
            if Trim(Lines[I]) = '' then
                Continue;
            if Kind = 'csv' then
                Cells := Split_Cells_(Lines[I], ',')
            else
                Cells := Split_Cells_(Lines[I], #9);
            SetLength(Rows, Length(Rows) + 1);
            Rows[High(Rows)] := Cells;
          end;
      end;

    FTable_Kind_Text := Kind;
    FTable_Row := Length(Rows);
    FTable_Col := 0;
    for I := 0 to High(Rows) do
      if Rows[I].Count > FTable_Col then
          FTable_Col := Rows[I].Count;
    SetLength(FTable_Grid, FTable_Row, FTable_Col);
    for I := 0 to High(Rows) do
      begin
        Ln := '';
        for J := 0 to FTable_Col - 1 do
          begin
            if J < Rows[I].Count then
                FTable_Grid[I, J] := Normalize_Cell(Rows[I][J])
            else
                FTable_Grid[I, J] := '';
            if J > 0 then
                Ln := Ln + #9;
            Ln := Ln + FTable_Grid[I, J];
          end;
        FTable_Rows.Add(Ln);
      end;
    for I := 0 to High(Rows) do
        Rows[I].Free;
    Guess_Columns_;
  finally
    Lines.Free;
  end;
end;

procedure TParseEngine.Guess_Columns_;
var
  C, R, First, Total, Cnt, K, Best: Integer;
  Counts: array[0..3] of Integer;
  Codes: array[0..3] of string;
  Cell, Best_Code, Sample, Sample_Any: string;
begin
  First := 0;
  if FTable_Header then
      First := 1;
  Total := FTable_Row - First;
  if Total < 0 then
      Total := 0;
  SetLength(FCols, FTable_Col);
  Codes[0] := 'amount';
  Codes[1] := 'date';
  Codes[2] := 'number';
  Codes[3] := 'text';
  for C := 0 to FTable_Col - 1 do
    begin
      for K := 0 to 3 do
          Counts[K] := 0;
      Sample := '';
      Sample_Any := '';
      for R := First to FTable_Row - 1 do
        begin
          Cell := FTable_Grid[R, C];
          if Cell = '' then
              Continue;
          if Sample_Any = '' then
              Sample_Any := Cell;
          K := 0;
          while (K <= 3) and (Codes[K] <> WholeCellKind_(Cell)) do
              Inc(K);
          if K > 3 then
              K := 3;
          Inc(Counts[K]);
          if (Sample = '') and (K < 3) then
              Sample := Cell;
        end;
      Best := 3;
      Cnt := Counts[3];
      for K := 0 to 2 do
        if Counts[K] > Cnt then
          begin
            Cnt := Counts[K];
            Best := K;
          end;
      Best_Code := Codes[Best];
      if (Total > 0) and (Cnt * 10 < Total * 6) then
          Best_Code := 'text';
      FCols[C].Guess := Best_Code;
      FCols[C].Hit := Cnt;
      FCols[C].Total := Total;
      if Sample = '' then
          Sample := Sample_Any;   // a plain text column still deserves a preview
      if Length(Decode_Str_(Sample)) > 27 then
          Sample := Truncate_Cp_(Sample, 27) + '…';
      FCols[C].Sample := Sample;
      if FTable_Header then
          FCols[C].Title := FTable_Grid[0, C]
      else
          FCols[C].Title := '';
      if FCols[C].Title = '' then
          FCols[C].Title := '第 ' + IntToStr(C + 1) + ' 列';
      FCol_Rows.Add(FCols[C].Title + #9 + FCols[C].Guess + #9 +
        Format('%d/%d', [FCols[C].Hit, FCols[C].Total]) + #9 + FCols[C].Sample);
    end;
end;

function TParseEngine.Col_Summary_: string;
var
  C: Integer;
  S: string;
begin
  S := '';
  for C := 0 to High(FCols) do
    begin
      if S <> '' then
          S := S + ' · ';
      S := S + FCols[C].Title + '=' + FCols[C].Guess;
    end;
  Result := S;
end;

function TParseEngine.Col_Count_: Integer;
begin
  Result := Length(FCols);
end;

function TParseEngine.Col_(const Index: Integer): TColumn_Guess;
begin
  if (Index >= 0) and (Index <= High(FCols)) then
      Result := FCols[Index]
  else
    begin
      Result.Title := '';
      Result.Guess := '';
      Result.Hit := 0;
      Result.Total := 0;
      Result.Sample := '';
    end;
end;

function TParseEngine.Field_Count: Integer;
begin
  Result := Length(FFields);
end;

function TParseEngine.Field_At(const Index: Integer): TField_Item;
begin
  if (Index >= 0) and (Index <= High(FFields)) then
      Result := FFields[Index]
  else
    begin
      Result.Name_ := '';
      Result.Status := '';
      Result.Norm := '';
      Result.Raw := '';
      Result.Pos_ := 0;
      Result.Len_ := 0;
      Result.Has_ := False;
    end;
end;

function TParseEngine.Entity_At(const Index: Integer): TEntity_Item;
begin
  if (Index >= 0) and (Index <= High(FEntities)) then
      Result := FEntities[Index]
  else
    begin
      Result.Kind_Name := '';
      Result.Rank := 0;
      Result.Norm := '';
      Result.Raw := '';
      Result.Number := 0;
      Result.Pos_ := 0;
      Result.Len_ := 0;
      Result.Line := 0;
    end;
end;

procedure TParseEngine.Parse_All(const Text_: string);
var
  T0, T1, T2, T3: Int64;
begin
  Reset_;
  Decode_(Text_);
  T0 := Now_Ms;
  FLog.Add(Format('开始解析：%s 个字符，%d 类实体规则，表格识别开',
    [FormatFloat('#,##0', FText_Len), KIND_COUNT]));

  Scan_Entities_;
  Sort_Entities_;
  Prune_Contained_;
  Mark_Lines_;
  Build_Entity_Rows_;
  T1 := Now_Ms;
  if FEntity_Truncated then
      FLog.Add(Format('实体：%s 条（已达 %s 条上限，剩余未列出）· %d ms',
        [FormatFloat('#,##0', FEntity_Count), FormatFloat('#,##0', MAX_ENTITIES),
         T1 - T0]))
  else
      FLog.Add(Format('实体：%s 条 · %s · %d ms', [FormatFloat('#,##0', FEntity_Count),
        FKind_Summary, T1 - T0]));

  if FMerged > 0 then
      FLog.Add(Format('去重：%d 条命中被更长实体覆盖，已隐藏（例如日期里的数字）', [FMerged]));

  Parse_Fields_;
  T2 := Now_Ms;
  FLog.Add(Format('字段：6 个字段，命中 %d，缺失 %d%s · %d ms',
    [FField_Hit, FField_Missing,
     IfThenS_(FField_Missing_List = '', '', '（' + FField_Missing_List + '）'),
     T2 - T1]));
  FLog.Add('字段记录：' + FField_Text);

  Parse_Table_;
  T3 := Now_Ms;
  if FTable_Row > 0 then
    begin
      FLog.Add(Format('表格：%s，%d 行 × %d 列，表头 %s · %d ms',
        [FTable_Kind_Text, FTable_Row, FTable_Col,
         IfThenS_(FTable_Header, '是', '否'), T3 - T2]));
      if Length(FCols) > 0 then
          FLog.Add('列语义：' + Col_Summary_);
    end
  else
      FLog.Add('表格：未识别到表格（markdown / CSV / TSV 均不匹配）');

  FElapsed := Now_Ms - T0;
  FLog.Add(Format('完成：共 %d 条结果，耗时 %d ms', [FEntity_Count, FElapsed]));
end;

{ Parse_Rule implements the documented subset of the rule grammar:

    [literal label] [ ':' | full width colon ] [ \s* ] '(?<name>%atom)'

  The label is optional, the separator is optional unless the rule asks for it with a bare
  separator class, and exactly one atom may be captured.  Anything else is rejected with a
  message that says what is supported, because a rule engine that silently matches nothing
  is worse than one that refuses to compile.  Every hit is one row:
  no / capture / norm / raw / line / pos. }
procedure TParseEngine.Parse_Rule(const Text_, Rule_: string);
var
  R, Prefix, Name_, Atom: string;
  P_, Q, K, AtomKind, L: Integer;
  SepRequired: Boolean;
  Norm: string;
  Num: Double;
  Label_Cps: TCpArray;
  Label_Len: Integer;
  Pcps: TCpArray;
  PCnt: Integer;
  Ok_: Boolean;

  function Label_At(const At_: Integer): Boolean;
  var
    X: Integer;
  begin
    Result := False;
    if Label_Len = 0 then
        Exit(True);
    if At_ + Label_Len - 1 > High(FCps) then
        Exit;
    for X := 0 to Label_Len - 1 do
      if FCps[At_ + X].Code <> Label_Cps[X].Code then
          Exit;
    Result := True;
  end;

  function Line_At(const At_: Integer): Integer;
  var
    X: Integer;
  begin
    Result := 1;
    for X := 0 to At_ - 1 do
      if (X <= High(FCps)) and (FCps[X].Code = 10) then
          Inc(Result);
  end;

begin
  Decode_(Text_);
  FRule_Rows.Clear;
  FRule_Matches := 0;
  FRule_Ok := False;
  FRule_Message := '';
  FRule_Value := '';
  FRule_Field := '取值';
  SetLength(Label_Cps, 0);
  Label_Len := 0;

  R := Trim(Rule_);
  if R = '' then
    begin
      FRule_Message := '规则为空';
      FLog.Add('自定义规则：规则为空');
      Exit;
    end;
  P_ := Pos('(?<', R);
  if P_ = 0 then
    begin
      FRule_Message := '编译失败：本移植只支持 标签[:：]?\s*(?<名>%原子)';
      FLog.Add('自定义规则：' + FRule_Message);
      Exit;
    end;
  Prefix := Copy(R, 1, P_ - 1);
  Q := Pos('>%', R);
  if (Q = 0) or (Q < P_) then
    begin
      FRule_Message := '编译失败：捕获必须写成 (?<名>%原子)';
      FLog.Add('自定义规则：' + FRule_Message);
      Exit;
    end;
  Name_ := Copy(R, P_ + 3, Q - P_ - 3);
  Atom := Copy(R, Q + 2, MaxInt);
  K := Pos(')', Atom);
  if K > 0 then
      Atom := Copy(Atom, 1, K - 1);
  if (Name_ = '') or (Atom = '') then
    begin
      FRule_Message := '编译失败：捕获名或原子为空';
      FLog.Add('自定义规则：' + FRule_Message);
      Exit;
    end;
  AtomKind := -1;
  for K := 0 to KIND_COUNT - 1 do
    if SameText(Atom, KIND_ATOM_NAME[K]) then
      begin
        AtomKind := K;
        Break;
      end;
  if AtomKind < 0 then
    begin
      FRule_Message := '编译失败：未知原子 %' + Atom;
      FLog.Add('自定义规则：' + FRule_Message);
      Exit;
    end;

  // prefix: optional \s*, optional separator class, then a plain literal label.
  // All of this is counted in code points: Length() on an AnsiString counts bytes, and the
  // full width colon alone is three bytes, so byte arithmetic would misplace every cut.
  SepRequired := False;
  Pcps := Decode_Str_(Trim(Prefix));
  PCnt := Length(Pcps);
  if (PCnt >= 3) and (Pcps[PCnt - 3].Code = Ord('\')) and
     (Pcps[PCnt - 2].Code = Ord('s')) and (Pcps[PCnt - 1].Code = Ord('*')) then
      Dec(PCnt, 3);
  if (PCnt >= 4) and (Pcps[PCnt - 4].Code = Ord('[')) and
     (Pcps[PCnt - 3].Code = Ord(':')) and
     ((Pcps[PCnt - 2].Code = $FF1A) or (Pcps[PCnt - 2].Code = Ord(':'))) and
     (Pcps[PCnt - 1].Code = Ord(']')) then
    begin
      Prefix := Trim(Truncate_Cp_(Trim(Prefix), PCnt - 4));
      SepRequired := True;
    end
  else if (PCnt >= 5) and (Pcps[PCnt - 5].Code = Ord('[')) and
          (Pcps[PCnt - 4].Code = Ord(':')) and
          ((Pcps[PCnt - 3].Code = $FF1A) or (Pcps[PCnt - 3].Code = Ord(':'))) and
          (Pcps[PCnt - 2].Code = Ord(']')) and (Pcps[PCnt - 1].Code = Ord('?')) then
      Prefix := Trim(Truncate_Cp_(Trim(Prefix), PCnt - 5))
  else
      Prefix := Trim(Prefix);
  if (Prefix <> '') and ((Pos('[', Prefix) > 0) or (Pos('(', Prefix) > 0) or
     (Pos('\', Prefix) > 0)) then
    begin
      FRule_Message := '编译失败：标签部分只能是普通文字，不支持正则符号';
      FLog.Add('自定义规则：' + FRule_Message);
      Exit;
    end;

  FRule_Field := Name_;
  FRule_Ok := True;
  Label_Cps := Decode_Str_(Prefix);
  Label_Len := Length(Label_Cps);

  P_ := 0;
  while P_ <= High(FCps) do
    begin
      if Label_At(P_) then
        begin
          Q := P_ + Label_Len;
          Ok_ := True;
          if (Q <= High(FCps)) and Cp_IsColon(FCps[Q].Code) then
              Inc(Q)
          else if SepRequired then
              Ok_ := False;
          if Ok_ then
            begin
              while (Q <= High(FCps)) and Cp_IsSpace(FCps[Q].Code) do
                  Inc(Q);
              L := ScanKind_(AtomKind, Q, Norm, Num);
              if L > 0 then
                begin
                  if Norm = '' then
                      Norm := Slice_(Q + 1, L);
                  if FRule_Matches = 0 then
                      FRule_Value := Norm;
                  Inc(FRule_Matches);
                  FRule_Rows.Add(IntToStr(FRule_Matches) + #9 + Name_ + #9 + Norm + #9 +
                    Slice_(Q + 1, L) + #9 + IntToStr(Line_At(Q)) + #9 + IntToStr(Q + 1));
                  if FRule_Matches >= MAX_RULE_HITS then
                      Break;
                  // Continue after the matched value.  Stepping one character would report
                  // the same amount again from every digit inside it (1234.50 -> 234.50).
                  P_ := Q + L;
                  Continue;
                end;
            end;
        end;
      Inc(P_);
    end;

  if FRule_Matches = 0 then
    begin
      FRule_Message := '编译通过，0 条命中';
      FLog.Add('自定义规则：' + FRule_Message + '（' + Name_ + ' / %' + Atom + '）');
    end
  else
      FLog.Add(Format('自定义规则：编译通过，捕获 %s / %%%s，命中 %d 条',
        [Name_, Atom, FRule_Matches]));
end;

end.
