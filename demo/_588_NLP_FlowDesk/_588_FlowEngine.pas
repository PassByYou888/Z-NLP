unit _588_FlowEngine;

{ _588 hybrid pipeline engine - self contained re implementation of _588_FlowDeskEngine.

  Real text never arrives with one calling convention, so this desk pushes one document
  through five stages and lets each stage do only what it is good at:

    1 segment - blank lines split the document into blocks; the table block is located
    2 label   - "tag:value" lines become named fields (both colon widths accepted)
    3 dict    - the customer's own short names fold to one canonical name
    4 atoms   - value shapes are classified and then sanity checked (calendar, ID checksum,
                phone shape)
    5 merge   - every reading of a field is scored, one wins, and the losers keep the
                reason they lost

  No stage is a black box: each reports how many things it saw and how many it produced,
  and a stage with nothing to work on says so instead of inventing work.

  The Delphi engine depends on the Z.NLP.Parse.* family, which does not work under
  FPC 3.2.2 (porting KB, defect 58), so the five stages are written here on UTF-8 bytes
  with explicit widths. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils;

const
  FLOW_TOL = 0.011;

type
  TArray_Str = array of string;

  TCandArray = array of string;   // "text|source|score|verdict", one per reading

  TFlowEngine = class
  private
    FStage_Rows, FField_Rows, FComp_Rows, FUncov_Rows, FNotes, FLog: TStringList;
    FField_Count, FSeg_Blocks, FGrid_Block, FGrid_Rows, FGrid_Cols, FGrid_Kind: Integer;
    FDict_Hits, FAtom_Cands, FValid_Fails, FUncov_Lines, FCover_Pct, FElapsed: Integer;
    FGrid_Sum: Double;
    FDict_On, FStrict: Boolean;
    FBlock_Kind: array of Integer;
    FBlock_First: array of Integer;
    procedure Clear_;
    procedure Segment_(const Lines_: TStringList);
    procedure Labels_(const Lines_: TStringList);
    procedure Readings_(const Label_, Raw_: string; const Line_No: Integer);
    procedure Merge_(const Label_: string);
    procedure Fallback_(Lines_: TStringList);
    procedure Merge_All_;
    procedure Note_All_;
    procedure Stage_(const N_, Saw_, Made_, State_, Note_: string);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run_Parse(const Text_: string);

    function Field_Value_(const Label_: string): string;
    function Field_Source_(const Label_: string): string;
    function Field_Check_(const Label_: string): string;
    function Comp_Text_(const Label_: string): string;
    function Comp_Count(const Label_: string): Integer;

    property Stage_Rows: TStringList read FStage_Rows;
    property Field_Rows: TStringList read FField_Rows;
    property Comp_Rows: TStringList read FComp_Rows;
    property Uncov_Rows: TStringList read FUncov_Rows;
    property Notes: TStringList read FNotes;
    property Log_: TStringList read FLog;

    property Field_Count: Integer read FField_Count;
    property Seg_Blocks: Integer read FSeg_Blocks;
    property Grid_Block: Integer read FGrid_Block;
    property Grid_Rows: Integer read FGrid_Rows;
    property Grid_Cols: Integer read FGrid_Cols;
    property Grid_Kind: Integer read FGrid_Kind;
    property Grid_Sum: Double read FGrid_Sum;
    property Dict_Hits: Integer read FDict_Hits;
    property Atom_Cands: Integer read FAtom_Cands;
    property Valid_Fails: Integer read FValid_Fails;
    property Uncov_Lines: Integer read FUncov_Lines;
    property Cover_Pct: Integer read FCover_Pct;
    property Elapsed: Integer read FElapsed;
    property Dict_On: Boolean read FDict_On write FDict_On;
    property Strict: Boolean read FStrict write FStrict;
  end;

function Sample_Flow(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

{ The desk formats every row the same way the engine stores it, so one shared tab splitter
  is exported instead of each caller writing its own. }
function Row_Field(const Row: string; const N: Integer): string;

{ exposed for the self test }
function Flow_Date_Real(const S: string; out Verdict: string): Boolean;
function Flow_Id_Real(const S: string; out Verdict: string): Boolean;
function Flow_Phone_Ok(const S: string; out Verdict: string): Boolean;
function Flow_Kind_Of(const S: string): string;

implementation

{ Formats money for the stage table: two decimals, no thousands separator, because it
  is read next to the raw value and must stay comparable at a glance. }
function Num_Text(const V: Double): string;
begin
  Result := Format('%.2f', [V]);
end;

{ Forward: the merge pass runs after every reading exists, and it is written above the
  helper it uses. }
function Extract_Field(const Row: string; const N: Integer): string; forward;
function If_(const C: Boolean; const A, B: string): string;
begin
  if C then
      Result := A
  else
      Result := B;
end;

{ Splits one row on one separator and trims every cell: a markdown cell arrives as " 4 "
  and every comparison below wants "4". }
function Split_Cells(const S: string; const Sep_: Char): TArray_Str;
var
  I, N: Integer;
  Cur: string;
begin
  SetLength(Result, 0);
  N := 0;
  Cur := '';
  for I := 1 to Length(S) do
    begin
      if S[I] = Sep_ then
        begin
          SetLength(Result, N + 1);
          Result[N] := Trim(Cur);
          Inc(N);
          Cur := '';
        end
      else
          Cur := Cur + S[I];
    end;
  SetLength(Result, N + 1);
  Result[N] := Trim(Cur);
end;

{ --------------------------------------------------------------- utilities --- }

{ Reads a number out of a cell that may carry thousands of separators or a unit suffix. }
function Num_Of(const S: string; out V: Double): Boolean;
var
  T_: string;
  I, Seen: Integer;
begin
  Result := False;
  V := 0;
  T_ := Trim(S);
  if T_ = '' then
      Exit;
  T_ := StringReplace(T_, ',', '', [rfReplaceAll]);
  T_ := StringReplace(T_, '，', '', [rfReplaceAll]);
  T_ := StringReplace(T_, ' ', '', [rfReplaceAll]);
  for I := 1 to Length(T_) do
      if not (T_[I] in ['0'..'9', '.', '-', '+']) then
        begin
          T_ := Copy(T_, 1, I - 1);
          Break;
        end;
  if T_ = '' then
      Exit;
  Seen := 0;
  for I := 1 to Length(T_) do
      if T_[I] in ['0'..'9'] then
          Inc(Seen);
  if Seen = 0 then
      Exit;
  if TryStrToFloat(T_, V) then
      Result := True;
end;

function Days_In_Month(const Y, M: Integer): Integer;
begin
  case M of
    1, 3, 5, 7, 8, 10, 12: Result := 31;
    4, 6, 9, 11: Result := 30;
    2:
      if ((Y mod 4) = 0) and (((Y mod 100) <> 0) or ((Y mod 400) = 0)) then
          Result := 29
      else
          Result := 28;
  else
    Result := 0;
  end;
end;

function Flow_Date_Real(const S: string; out Verdict: string): Boolean;
var
  T_: string;
  Parts: array[0..2] of Integer;
  N, I, Cur, Digits: Integer;

  procedure Push;
  begin
    if N <= 2 then
        Parts[N] := Cur;
    Inc(N);
    Cur := 0;
    Digits := 0;
  end;

begin
  Result := False;
  Verdict := '';
  T_ := Trim(S);
  if T_ = '' then
    begin
      Verdict := '空日期';
      Exit;
    end;
  { the CJK separators are three bytes each; normalise them first so the byte loop below
    only ever meets digits and ASCII separators }
  T_ := StringReplace(T_, '年', '-', [rfReplaceAll]);
  T_ := StringReplace(T_, '月', '-', [rfReplaceAll]);
  T_ := StringReplace(T_, '日', '', [rfReplaceAll]);
  N := 0;
  Cur := 0;
  Digits := 0;
  for I := 1 to Length(T_) do
    begin
      if T_[I] in ['0'..'9'] then
        begin
          Cur := Cur * 10 + (Ord(T_[I]) - Ord('0'));
          Inc(Digits);
          if Digits > 4 then
            begin
              Verdict := '数字太长，不像日期';
              Exit;
            end;
        end
      else if (T_[I] = '-') or (T_[I] = '/') or (T_[I] = '.') then
        begin
          if Digits = 0 then
            begin
              Verdict := '日期里有空的段';
              Exit;
            end;
          Push;
        end
      else
        begin
          Verdict := '日期里有多余的字符';
          Exit;
        end;
    end;
  if Digits > 0 then
      Push;
  if N <> 3 then
    begin
      Verdict := '日期要写成 年-月-日';
      Exit;
    end;
  if (Parts[1] < 1) or (Parts[1] > 12) then
    begin
      Verdict := Format('月份 %d 不在 1..12', [Parts[1]]);
      Exit;
    end;
  if (Parts[2] < 1) or (Parts[2] > Days_In_Month(Parts[0], Parts[1])) then
    begin
      Verdict := Format('%d 年 %d 月只有 %d 天，没有 %d 号',
        [Parts[0], Parts[1], Days_In_Month(Parts[0], Parts[1]), Parts[2]]);
      Exit;
    end;
  Result := True;
  Verdict := '历法成立';
end;

const
  ID_WEIGHT: array[1..17] of Integer =
    (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2);
  ID_CHECK: array[0..10] of Char = ('1', '0', 'X', '9', '8', '7', '6', '5', '4', '3', '2');

{ GB 11643: 18 digits, the 18th is a weighted mod-11 check character.  A lowercase x is
  accepted as X because clerks type it that way; anything else is a real defect. }
function Flow_Id_Real(const S: string; out Verdict: string): Boolean;
var
  T_: string;
  I, Sum: Integer;
  Last: Char;
begin
  Result := False;
  Verdict := '';
  T_ := StringReplace(Trim(S), ' ', '', [rfReplaceAll]);
  if Length(T_) <> 18 then
    begin
      Verdict := Format('长度是 %d 位，不是 18 位', [Length(T_)]);
      Exit;
    end;
  Sum := 0;
  for I := 1 to 17 do
    begin
      if not (T_[I] in ['0'..'9']) then
        begin
          Verdict := Format('第 %d 位不是数字', [I]);
          Exit;
        end;
      Sum := Sum + (Ord(T_[I]) - Ord('0')) * ID_WEIGHT[I];
    end;
  Last := T_[18];
  if Last = 'x' then
      Last := 'X';
  if not (Last in ['0'..'9', 'X']) then
    begin
      Verdict := '末位不是数字或 X';
      Exit;
    end;
  if Last <> ID_CHECK[Sum mod 11] then
    begin
      Verdict := Format('校验位应为 %s，实际是 %s', [ID_CHECK[Sum mod 11], Last]);
      Exit;
    end;
  Result := True;
  Verdict := '校验位成立';
end;

function Flow_Phone_Ok(const S: string; out Verdict: string): Boolean;
var
  T_: string;
  I, Digits: Integer;
begin
  Result := False;
  Verdict := '';
  T_ := Trim(S);
  if T_ = '' then
    begin
      Verdict := '空号码';
      Exit;
    end;
  Digits := 0;
  for I := 1 to Length(T_) do
      if T_[I] in ['0'..'9'] then
          Inc(Digits)
      else if not (T_[I] in ['-', ' ', '(', ')']) then
        begin
          Verdict := '号码里有不认识的字符';
          Exit;
        end;
  if (Digits = 11) and (T_[1] = '1') then
    begin
      Result := True;
      Verdict := '手机号 11 位';
      Exit;
    end;
  if (Digits >= 10) and (Digits <= 12) and (Pos('-', T_) > 0) then
    begin
      Result := True;
      Verdict := Format('座机 %d 位（带区号）', [Digits]);
      Exit;
    end;
  Verdict := Format('位数 %d 对不上手机或座机', [Digits]);
end;

function Flow_Kind_Of(const S: string): string;
var
  T_: string;
  V: Double;
  I, Letters, Digits: Integer;
  Verdict: string;
begin
  Result := '文本';
  T_ := Trim(S);
  if T_ = '' then
      Exit;
  if Length(T_) = 18 then
      if Flow_Id_Real(T_, Verdict) then
          Exit('证件');
  if Flow_Date_Real(T_, Verdict) then
      Exit('日期');
  if Flow_Phone_Ok(T_, Verdict) then
    { a land line carries a dash or a space; a mobile is eleven bare digits, and calling
      that an integer would hide it from the phone shape check }
    if (Pos('-', T_) > 0) or (Pos(' ', T_) > 0) or (Length(T_) = 11) then
        Exit('电话');
  Letters := 0;
  Digits := 0;
  for I := 1 to Length(T_) do
    begin
      if T_[I] in ['0'..'9'] then
          Inc(Digits)
      else if T_[I] in ['A'..'Z', 'a'..'z'] then
          Inc(Letters);
    end;
  if (Letters >= 2) and (Digits >= 4) then
      Exit('单号');
  if (Pos('元', T_) > 0) and Num_Of(T_, V) then
      Exit('金额');
  if Pos('%', T_) > 0 then
      Exit('百分比');
  if Num_Of(T_, V) then
    begin
      if Pos('.', T_) > 0 then
          Exit('数字')
      else
          Exit('整数');
    end;
  Result := '文本';
end;

{ ------------------------------------------------------------------ samples --- }

function Sample_Flow(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '订单编号:SO2026118901'#13#10 +
        '客户:两江厂'#13#10 +
        '联系人：李国强'#13#10 +
        '交货日期:2026-02-29'#13#10 +
        '身份证：110101199003074519'#13#10 +
        '联系电话：028-8666 1234'#13#10 +
        '合计:960.00元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| 伺服电机 | 4 | 180.00 | 720.00 |'#13#10 +
        '| 驱动器 | 2 | 120.00 | 240.00 |';
    1:
      { no labels at all: stage 2 reports that it has nothing to work on, stage 4 falls
        back to scanning the whole text, and the coverage number drops instead of lying }
      Result :=
        'SO2026118902 两江厂 2026-12-05 13800138000 合计 1254.50元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| 伺服电机 | 4 | 180.00 | 720.00 |'#13#10 +
        '| 驱动器 | 2 | 120.00 | 240.00 |';
    2:
      { the short name is a known customer, so the dictionary reading wins over the raw
        label reading - and the losing reading is still on the page }
      Result :=
        '订单编号：SO2026118903'#13#10 +
        '客户：锦江厂'#13#10 +
        '交货日期：2026-12-08'#13#10 +
        '联系电话：13800138000'#13#10 +
        '合计：1,254.50元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| SMT 贴片机 X1 | 2 | 400.00 | 800.00 |'#13#10 +
        '| 8mm 供料器 | 5 | 60.00 | 300.00 |'#13#10 +
        '| 上机校准服务 | 1 | 154.50 | 154.50 |';
    3:
      { the same document as sample 1, but the header total was keyed as 1000.00 while
        the details still add up to 960.00 - the cross check has to say so }
      Result :=
        '订单编号:SO2026118901'#13#10 +
        '客户:两江厂'#13#10 +
        '联系人：李国强'#13#10 +
        '交货日期:2026-12-01'#13#10 +
        '身份证：11010119900307451X'#13#10 +
        '联系电话：028-8666 1234'#13#10 +
        '合计:1000.00元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| 伺服电机 | 4 | 180.00 | 720.00 |'#13#10 +
        '| 驱动器 | 2 | 120.00 | 240.00 |';
  else
    Result := Sample_Flow(0);
  end;
end;

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '示例一：标签 + 短名 + 假日期 + 错校验位的身份证';
    1: Result := '示例二：整段没有标签，只能靠原子扫描兜底';
    2: Result := '示例三：短名进词典、电话是手机、表尾一行金额对得上';
    3: Result := '错账：抬头合计与明细之和差 40.00，仲裁要把它标出来';
  else
    Result := '示例一';
  end;
end;

{ --------------------------------------------------------------- class body --- }

constructor TFlowEngine.Create;
begin
  inherited Create;
  FStage_Rows := TStringList.Create;
  FField_Rows := TStringList.Create;
  FComp_Rows := TStringList.Create;
  FUncov_Rows := TStringList.Create;
  FNotes := TStringList.Create;
  FLog := TStringList.Create;
  FDict_On := True;
  FStrict := True;
end;

destructor TFlowEngine.Destroy;
begin
  FStage_Rows.Free;
  FField_Rows.Free;
  FComp_Rows.Free;
  FUncov_Rows.Free;
  FNotes.Free;
  FLog.Free;
  inherited Destroy;
end;

procedure TFlowEngine.Clear_;
begin
  FStage_Rows.Clear;
  FField_Rows.Clear;
  FComp_Rows.Clear;
  FUncov_Rows.Clear;
  FNotes.Clear;
  FLog.Clear;
  FField_Count := 0;
  FSeg_Blocks := 0;
  FGrid_Block := -1;
  FGrid_Rows := 0;
  FGrid_Cols := 0;
  FGrid_Kind := 0;
  FGrid_Sum := 0;
  FDict_Hits := 0;
  FAtom_Cands := 0;
  FValid_Fails := 0;
  FUncov_Lines := 0;
  FCover_Pct := 0;
  SetLength(FBlock_Kind, 0);
  SetLength(FBlock_First, 0);
end;

procedure TFlowEngine.Stage_(const N_, Saw_, Made_, State_, Note_: string);
begin
  FStage_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%s'#9'%s', [N_, Saw_, Made_, State_, Note_]));
end;

{ Stage 1.  A blank line ends a block.  A block whose lines start with '|' is a table
  block, a block whose lines carry a colon is a label block, anything else is prose. }
procedure TFlowEngine.Segment_(const Lines_: TStringList);
var
  I, K, Pipes, Colons: Integer;
  S: string;
begin
  SetLength(FBlock_Kind, 0);
  SetLength(FBlock_First, 0);
  FSeg_Blocks := 0;
  K := -1;
  for I := 0 to Lines_.Count - 1 do
    begin
      S := Trim(Lines_[I]);
      if S = '' then
        begin
          K := -1;
          Continue;
        end;
      if K < 0 then
        begin
          SetLength(FBlock_Kind, FSeg_Blocks + 1);
          SetLength(FBlock_First, FSeg_Blocks + 1);
          K := FSeg_Blocks;
          FBlock_Kind[K] := 0;
          FBlock_First[K] := I;
          Inc(FSeg_Blocks);
        end;
      Pipes := 0;
      Colons := 0;
      if S[1] = '|' then
          Pipes := 1;
      if (Pos('：', S) > 0) or (Pos(':', S) > 0) then
          Colons := 1;
      if Pipes = 1 then
          FBlock_Kind[K] := 2
      else if (Colons = 1) and (FBlock_Kind[K] = 0) then
          FBlock_Kind[K] := 1;
    end;
  for I := 0 to FSeg_Blocks - 1 do
    begin
      if FBlock_Kind[I] = 2 then
        begin
          if FGrid_Block < 0 then
              FGrid_Block := I;
        end;
    end;
  Stage_('1 分段', Format('%d 行', [Lines_.Count]), Format('%d 段', [FSeg_Blocks]),
    If_(FSeg_Blocks > 0, '有活干', '空文本'),
    If_(FGrid_Block >= 0, Format('表格段 #%d', [FGrid_Block + 1]),
      '没有表格段：只读标签'));
  FLog.Add(Format('分段：%d 段，表格段 %d', [FSeg_Blocks, FGrid_Block + 1]));
end;

{ Splits a "tag:value" line on whichever colon it uses, carrying the separator width
  (full width '：' is three bytes) so the value never starts with orphan bytes. }
function Split_Label(const S: string; out Tag_: string; out Value_: string): Boolean;
var
  P, W: Integer;
begin
  Result := False;
  Tag_ := '';
  Value_ := '';
  P := Pos('：', S);
  if P > 0 then
      W := 3
  else
    begin
      P := Pos(':', S);
      W := 1;
    end;
  if P <= 1 then
      Exit;
  Tag_ := Trim(Copy(S, 1, P - 1));
  Value_ := Trim(Copy(S, P + W, Length(S)));
  Result := (Tag_ <> '') and (Value_ <> '') and (Pos('|', S) = 0);
end;

{ The customer's own short names.  Kept as a literal list because the port has no
  dictionary file to load and a demo that reads its own dictionary is a different demo. }
function Dict_Canonical(const S: string; out Canon: string): Boolean;
const
  KEYS: array[0..3] of string = ('两江厂', '锦江厂', '高新厂', '天府厂');
  FULL: array[0..3] of string = ('重庆两江机械厂', '成都锦江电子有限公司',
    '成都高新物流有限公司', '成都天府重工');
var
  I: Integer;
begin
  Result := False;
  Canon := '';
  for I := 0 to 3 do
      if S = KEYS[I] then
        begin
          Canon := FULL[I];
          Result := True;
          Exit;
        end;
end;

{ Stage 4 per value: classify, then check.  A value that classifies but fails its own
  check is worse than a value that never classifies, because it looks right. }
function Check_Value(const Label_, Value_: string; out Kind_, Verdict: string): Boolean;
var
  V: Double;
begin
  Kind_ := Flow_Kind_Of(Value_);
  Verdict := '';
  Result := True;
  if Kind_ = '日期' then
      Result := Flow_Date_Real(Value_, Verdict)
  else if Kind_ = '证件' then
      Result := Flow_Id_Real(Value_, Verdict)
  else if Kind_ = '电话' then
      Result := Flow_Phone_Ok(Value_, Verdict)
  else if Kind_ = '金额' then
    begin
      Result := Num_Of(Value_, V) and (V >= 0);
      if Result then
          Verdict := '金额可读'
      else
          Verdict := '金额读不出来';
    end
  else
      Verdict := '不需要校验';
  { a value whose own check failed no longer classifies as what it claims to be: a
    18-digit number with a wrong check digit is just a number, and 2026-02-29 is just
    text.  The label is the only remaining evidence, so it decides which check to run. }
  if (Pos('日期', Label_) > 0) and (Kind_ <> '日期') then
    begin
      Kind_ := '日期';
      Result := Flow_Date_Real(Value_, Verdict);
    end
  else if ((Pos('身份证', Label_) > 0) or (Pos('证件', Label_) > 0)) and (Kind_ <> '证件') then
    begin
      Kind_ := '证件';
      Result := Flow_Id_Real(Value_, Verdict);
    end;
end;

{ Stage 2+3+4+5 for one label: produce every reading, then keep the best valid one. }
procedure TFlowEngine.Readings_(const Label_, Raw_: string; const Line_No: Integer);
var
  Kind_, Verdict, Canon: string;
  Ok: Boolean;
begin
  Inc(FField_Count);
  Ok := Check_Value(Label_, Raw_, Kind_, Verdict);
  Inc(FAtom_Cands);
  { the label reading }
  FComp_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s', [Label_, Raw_, '标签', 90,
    If_(Ok, '可用', '校验未过 · ' + Verdict)]));
  if not Ok then
      Inc(FValid_Fails);
  { the dictionary reading, only when the value is a known short name }
  if FDict_On and Dict_Canonical(Raw_, Canon) then
    begin
      Inc(FDict_Hits);
      Inc(FAtom_Cands);
      FComp_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s',
        [Label_, Canon, '词典', 95, '可用 · 短名规范化']));
    end;
  FLog.Add(Format('第 %d 行 %s：种类=%s，校验=%s', [Line_No, Label_, Kind_,
    If_(Ok, '通过', Verdict)]));
  if (Kind_ = '文本') and (Pos('日期', Label_) = 0) then
      FUncov_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s', [Line_No, Label_, Raw_,
        '没有可判的形状，按原文保留']));
end;

procedure TFlowEngine.Merge_(const Label_: string);
var
  I, Best: Integer;
  Best_Score: Integer;
  Row, Text_, Src_, Score_: string;
begin
  Best := -1;
  Best_Score := -1;
  for I := 0 to FComp_Rows.Count - 1 do
    begin
      Row := FComp_Rows[I];
      if Extract_Field(Row, 0) <> Label_ then
          Continue;
      if Pos('可用', Extract_Field(Row, 4)) <> 1 then
          Continue;
      Score_ := Extract_Field(Row, 3);
      if StrToIntDef(Score_, 0) > Best_Score then
        begin
          Best_Score := StrToIntDef(Score_, 0);
          Best := I;
        end;
    end;
  if Best >= 0 then
    begin
      Text_ := Extract_Field(FComp_Rows[Best], 1);
      Src_ := Extract_Field(FComp_Rows[Best], 2);
      FField_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s', [Label_, Text_, Src_,
        Best_Score, '通过']));
      Exit;
    end;
  { nothing valid: keep the label reading and say it is not verified }
  for I := 0 to FComp_Rows.Count - 1 do
    begin
      Row := FComp_Rows[I];
      if Extract_Field(Row, 0) <> Label_ then
          Continue;
      FField_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%s'#9'%s', [Label_,
        Extract_Field(Row, 1), Extract_Field(Row, 2), Extract_Field(Row, 3),
        If_(FStrict, '未过', '放行')]));
      Exit;
    end;
end;

function Row_Field(const Row: string; const N: Integer): string;
begin
  Result := Extract_Field(Row, N);
end;

function Extract_Field(const Row: string; const N: Integer): string;
var
  K, P: Integer;
  Part: string;
begin
  Result := '';
  K := 0;
  Part := '';
  for P := 1 to Length(Row) do
    begin
      if Row[P] = #9 then
        begin
          if K = N then
              Exit(Part);
          Inc(K);
          Part := '';
        end
      else
          Part := Part + Row[P];
    end;
  if K = N then
      Result := Part;
end;

procedure TFlowEngine.Labels_(const Lines_: TStringList);
var
  I, K: Integer;
  Tag_, Value_: string;
begin
  for K := 0 to FSeg_Blocks - 1 do
    begin
      { only label blocks feed stage 2; a table block is stage 1's business }
      if FBlock_Kind[K] <> 1 then
          Continue;
      for I := FBlock_First[K] to Lines_.Count - 1 do
        begin
          if Trim(Lines_[I]) = '' then
              Break;
          if FBlock_Kind[K] = 2 then
              Break;
          if not Split_Label(Lines_[I], Tag_, Value_) then
              Continue;
          Readings_(Tag_, Value_, I + 1);
        end;
    end;
end;

{ Stage 5 is per label, and it runs after every reading exists, because a merge that runs
  while readings are still arriving can only keep the first one it saw. }
{ Stage 4's fallback: when there is not one single "label:value" line, the pipeline
  still owes the user the values it can see.  Every token outside the table is offered
  to the same shape checks, and a known short customer name is offered to the
  dictionary.  These readings score 60/95, so a real label reading (90) always beats a
  fallback, and the page says where each value came from. }
procedure TFlowEngine.Fallback_(Lines_: TStringList);
var
  I, K, Start_, Fb_: Integer;
  Line_, Token_, Kind_, Verdict, Off_: string;
  Sep_, Ok_: Boolean;
begin
  Fb_ := 0;
  for I := 0 to Lines_.Count - 1 do
    begin
      Line_ := Trim(Lines_[I]);
      if Line_ = '' then
          Continue;
      { the table block has its own stage; its numbers must not become 兜底 fields }
      if Line_[1] = '|' then
          Continue;
      Start_ := 1;
      for K := 1 to Length(Line_) + 1 do
        begin
          Sep_ := (K > Length(Line_));
          if not Sep_ then
              Sep_ := (Line_[K] = ' ') or (Line_[K] = #9) or (Line_[K] = '，') or
                      (Line_[K] = ',') or (Line_[K] = '：') or (Line_[K] = ':') or
                      (Line_[K] = '、') or (Line_[K] = ';') or (Line_[K] = '；');
          if not Sep_ then
              Continue;
          Token_ := Trim(Copy(Line_, Start_, K - Start_));
          Start_ := K + 1;
          if Length(Token_) < 3 then
              Continue;
          if FDict_On then
            begin
              if Dict_Canonical(Token_, Off_) then
                begin
                  Inc(FDict_Hits);
                  Inc(FField_Count);
                  FComp_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s',
                    ['客户', Off_, '词典', 95, '可用 · 短名规范化']));
                  Continue;
                end;
            end;
          Kind_ := Flow_Kind_Of(Token_);
          if (Kind_ = '单号') or (Kind_ = '日期') or (Kind_ = '电话') or
             (Kind_ = '证件') or (Kind_ = '金额') then
            begin
              Inc(Fb_);
              Inc(FAtom_Cands);
              Inc(FField_Count);
              Ok_ := Check_Value('', Token_, Kind_, Verdict);
              if not Ok_ then
                  Inc(FValid_Fails);
              FComp_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s',
                [Format('兜底%d', [Fb_]), Token_, '兜底', 60,
                 If_(Ok_, '可用', '校验未过 · ' + Verdict)]));
              FUncov_Rows.Add(Format('%d'#9'%s'#9'%s'#9'%s',
                [I + 1, Format('兜底%d', [Fb_]), Token_, '没有标签，按形状抽出']));
            end;
        end;
    end;
end;

procedure TFlowEngine.Merge_All_;var
  I, K, NSeen: Integer;
  Seen: TArray_Str;
  Tag_: string;
  Dup: Boolean;
begin
  { a plain dynamic array and an exact comparison: TStringList.IndexOf goes through
    AnsiCompareText, which raises EOSError 6 inside an LCL process (porting KB, 584) }
  SetLength(Seen, 0);
  NSeen := 0;
  for I := 0 to FComp_Rows.Count - 1 do
    begin
      Tag_ := Extract_Field(FComp_Rows[I], 0);
      Dup := False;
      for K := 0 to NSeen - 1 do
          if Seen[K] = Tag_ then
              Dup := True;
      if Dup then
          Continue;
      SetLength(Seen, NSeen + 1);
      Seen[NSeen] := Tag_;
      Inc(NSeen);
      Merge_(Tag_);
    end;
end;

procedure TFlowEngine.Note_All_;
begin
  FNotes.Add('这一台是"混合流水线"：五段各做一件小事，没有哪一段是黑箱。');
  FNotes.Add('');
  FNotes.Add('1 分段：空行切块，找出表格段；表格段的序号会打印出来；');
  FNotes.Add('2 标签：一行一个"标签:值"，全角半角冒号都收；');
  FNotes.Add('3 词典：客户自己的短名折叠成一个正式名字；');
  FNotes.Add('4 原子：值先判形状，再过各自的校验（历法、身份证校验位、电话号码形状）；');
  FNotes.Add('5 仲裁：每个字段的每一种读法都打分，最高的可用读法胜出，输的那些留着理由。');
  FNotes.Add('');
  FNotes.Add('为什么"看起来对"比"读不出来"更危险：2026-02-29 的形状完全是日期，');
  FNotes.Add('只有历法这一关能把它挡下来；身份证末位错一位，形状也完全正常。');
  FNotes.Add('');
  FNotes.Add('覆盖率按"能判出形状且通过校验的抬头字段 / 抬头字段总数"算，');
  FNotes.Add('一段没有标签的文本会让它掉下来，而不是让流水线假装读到了东西。');
end;

procedure TFlowEngine.Run_Parse(const Text_: string);
var
  Lines_: TStringList;
  I, Known, Total: Integer;
  T0: Cardinal;
  Cells: TArray_Str;
  V: Double;
  Cross_Saw, Cross_Made, Cross_State: string;
begin
  T0 := GetTickCount64;
  Clear_;
  Lines_ := TStringList.Create;
  try
    Lines_.Text := Text_;
    Segment_(Lines_);
    if FGrid_Block >= 0 then
      begin
        { the table block: count pipes per line and amount per row }
        FGrid_Kind := 1;
        FGrid_Rows := 0;
        FGrid_Sum := 0;
        for I := FBlock_First[FGrid_Block] to Lines_.Count - 1 do
          begin
            if Trim(Lines_[I]) = '' then
                Break;
            if Trim(Lines_[I])[1] <> '|' then
                Break;
            if FGrid_Rows = 0 then
                FGrid_Cols := Length(Split_Cells(Trim(Lines_[I]), '|')) - 2;
            Inc(FGrid_Rows);
          end;
        FGrid_Rows := Max(0, FGrid_Rows - 2);     // header and separator are not items
        { the amount column is the last one; summing it here is what lets the desk print
          "detail sum" next to the header total later, instead of only claiming it }
        for I := FBlock_First[FGrid_Block] + 2 to FBlock_First[FGrid_Block] + 1 + FGrid_Rows do
          begin
            Cells := Split_Cells(Trim(Lines_[I]), '|');
            if Length(Cells) >= FGrid_Cols + 2 then
                if Num_Of(Cells[Length(Cells) - 2], V) then
                    FGrid_Sum := FGrid_Sum + V;
          end;
        Stage_('1b 表格', Format('%d 行', [FGrid_Rows + 2]),
          Format('%d×%d · 和 %s', [FGrid_Rows, FGrid_Cols, Num_Text(FGrid_Sum)]),
          If_(FGrid_Rows > 0, '有活干', '只有表头'), 'Markdown 管道表');
      end;
    Labels_(Lines_);
    Stage_('2 标签', Format('%d 段', [FSeg_Blocks]), Format('%d 字段', [FField_Count]),
      If_(FField_Count > 0, '有活干', '没有标签：交给兜底'),
      If_(FField_Count > 0, '逐行标签解析', '整段交给原子扫描'));
    if FField_Count = 0 then
        Fallback_(Lines_);
    Stage_('3 词典', Format('%d 个字段', [FField_Count]), Format('%d 命中', [FDict_Hits]),
      If_(FDict_On, '开', '关'), '短名折叠成正式名');
    Stage_('4 原子', Format('%d 个候选', [FAtom_Cands]),
      Format('%d 处校验未过', [FValid_Fails]),
      If_(FValid_Fails = 0, '全部通过', '有值不过'),
      '形状判定 + 历法 / 校验位 / 号码形状');
    Merge_All_;
    Stage_('5 仲裁', Format('%d 条读法', [FComp_Rows.Count]),
      Format('%d 个字段定稿', [FField_Rows.Count]), '完成', '最高分可用读法胜出');
    { A cross check, not a field check: the header total has to equal the details.  It
      runs on the winning 合计 reading, and it reports itself as its own stage so the
      atom count above is never silently inflated by it. }
    Cross_Saw := '没有抬头合计，跳过';
    Cross_Made := '-';
    Cross_State := '跳过';
    if (FGrid_Block >= 0) and (FGrid_Rows > 0) then
      for I := 0 to FField_Rows.Count - 1 do
        if Extract_Field(FField_Rows[I], 0) = '合计' then
            if Num_Of(Extract_Field(FField_Rows[I], 1), V) then
              begin
                Cross_Saw := Format('明细 %s / 抬头 %s', [Num_Text(FGrid_Sum), Num_Text(V)]);
                Cross_Made := Format('差额 %s', [Num_Text(V - FGrid_Sum)]);
                if Abs(V - FGrid_Sum) > 0.005 then
                  begin
                    Cross_State := '不平';
                    Inc(FValid_Fails);
                    FField_Rows[I] := Format('%s'#9'%s'#9'%s'#9'%s'#9'%s',
                      [Extract_Field(FField_Rows[I], 0), Extract_Field(FField_Rows[I], 1),
                       Extract_Field(FField_Rows[I], 2), Extract_Field(FField_Rows[I], 3),
                       Format('校验未过 · 明细之和 %s ≠ 抬头 %s',
                         [Num_Text(FGrid_Sum), Num_Text(V)])]);
                    FLog.Add(Format('合计交叉核对：明细 %s，抬头 %s，差额 %s',
                      [Num_Text(FGrid_Sum), Num_Text(V), Num_Text(V - FGrid_Sum)]));
                  end
                else
                    Cross_State := '平';
              end;
    Stage_('5b 合计核对', Cross_Saw, Cross_Made, Cross_State, '抬头合计对明细之和');

    Known := 0;
    Total := 0;
    for I := 0 to FField_Rows.Count - 1 do
      begin
        Inc(Total);
        if Extract_Field(FField_Rows[I], 4) = '通过' then
            Inc(Known);
      end;
    FCover_Pct := 0;
    if Total > 0 then
        FCover_Pct := Known * 100 div Total;
    FUncov_Lines := FUncov_Rows.Count;
    Note_All_;
    FLog.Add(Format('抬头 %d 个字段、%d 段、表格 %d×%d、字典命中 %d、校验未过 %d、覆盖率 %d%%',
      [FField_Count, FSeg_Blocks, FGrid_Rows, FGrid_Cols, FDict_Hits, FValid_Fails,
       FCover_Pct]));
    FElapsed := Integer(GetTickCount64 - T0);
  finally
    Lines_.Free;
  end;
end;

{ --------------------------------------------------------------- accessors --- }

function TFlowEngine.Field_Value_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FField_Rows.Count - 1 do
      if Extract_Field(FField_Rows[I], 0) = Label_ then
          Exit(Extract_Field(FField_Rows[I], 1));
end;

function TFlowEngine.Field_Source_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FField_Rows.Count - 1 do
      if Extract_Field(FField_Rows[I], 0) = Label_ then
          Exit(Extract_Field(FField_Rows[I], 2));
end;

function TFlowEngine.Field_Check_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FField_Rows.Count - 1 do
      if Extract_Field(FField_Rows[I], 0) = Label_ then
          Exit(Extract_Field(FField_Rows[I], 4));
end;

function TFlowEngine.Comp_Text_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FComp_Rows.Count - 1 do
      if Extract_Field(FComp_Rows[I], 0) = Label_ then
        begin
          if Result <> '' then
              Result := Result + ' / ';
          Result := Result + Extract_Field(FComp_Rows[I], 4);
        end;
end;

function TFlowEngine.Comp_Count(const Label_: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FComp_Rows.Count - 1 do
      if Extract_Field(FComp_Rows[I], 0) = Label_ then
          Inc(Result);
end;

end.
