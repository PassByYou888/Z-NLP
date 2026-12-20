unit _587_OrderEngine;

{ _587 order audit engine - self contained re implementation of _587_OrderDeskEngine.

  The Delphi engine reads the head of an order as label/value lines and the body as a
  table through Z.NLP.Parse.Table.  That table scanner cannot be used under FPC 3.2.2
  (see the porting KB, defect 58), and a desk whose whole point is "the table and the head
  must agree" cannot sit on a scanner that finds no table.  So the two scanners are
  written here on plain UTF-8 strings:

    * head  : one "label:value" per line, value classified by a small atom walk
    * body  : a table in one of three shapes - markdown pipes, comma separated, tab
              separated - located by its header row (品名 / 数量 / 单价 / 金额)
    * checks: the invariants that tie the two halves together, each one reported with the
              numbers it compared, so a broken total says by how much it is broken.

  All arithmetic is Double with an explicit tolerance; money is never compared by text. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils;

const
  { money tolerance in yuan: half a cent is not a difference anybody can act on }
  ORDER_TOL = 0.011;

type
  { a split row: local name so nothing in the RTL can be shadowed by accident }
  TCellArray = array of string;

  TOrderEngine = class
  private
    FField_Rows, FTable_Rows, FCheck_Rows, FNotes, FLog: TStringList;
    FField_Count, FItem_Count, FCheck_Pass, FCheck_Fail, FElapsed: Integer;
    FTable_Kind: Integer;
    FSum_Value, FHead_Value, FTol: Double;
    FTable_Note: string;
    procedure Clear_;
    procedure Read_Header_(const Text_: string);
    procedure Read_Table_(const Text_: string);
    procedure Check_Invariants_;
    procedure Note_Static_;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Run_Parse(const Text_: string);

    function Field_Value_(const Label_: string): string;
    function Field_Kind_(const Label_: string): string;
    function Item_Amount_(const Index: Integer): Double;
    { the i-th item row, field 0..6: line, name, qty, price, amount, expected, verdict }
    function Item_Field(const Index, Field: Integer): string;
    function Check_Text_(const Name_: string): string;
    function Check_Ok_(const Name_: string): Boolean;
    function Check_Verdict_(const Name_: string): string;
    function Diff_Value: Double;

    property Field_Count: Integer read FField_Count;
    property Item_Count: Integer read FItem_Count;
    property Check_Pass: Integer read FCheck_Pass;
    property Check_Fail: Integer read FCheck_Fail;
    property Sum_Value: Double read FSum_Value;
    property Head_Value: Double read FHead_Value;
    property Table_Kind: Integer read FTable_Kind;
    property Table_Note: string read FTable_Note;
    property Tol: Double read FTol write FTol;
    property Elapsed: Integer read FElapsed;
    property Field_Rows: TStringList read FField_Rows;
    property Table_Rows: TStringList read FTable_Rows;
    property Check_Rows: TStringList read FCheck_Rows;
    property Notes: TStringList read FNotes;
    property Log_: TStringList read FLog;
  end;

{ the samples live in the unit so window, self test and a console probe read the same bytes }
function Sample_Order(const Index: Integer): string;
function Sample_Caption(const Index: Integer): string;

{ exposed for the self test: the calendar walk and the number reader are the two places
  where a silent wrong answer would poison every check above them }
function Order_Try_Num(const S: string; out V: Double): Boolean;
function Order_Date_Real(const S: string; out Verdict: string): Boolean;
function Order_Kind_Of(const S: string): string;

implementation

{ --------------------------------------------------------------- utilities --- }

function Trim_Sp(const S: string): string;
begin
  Result := Trim(S);
end;

{ Reads a money or quantity cell.  "1,234.50", "1，234.50", "1254.50 元" and "1,254.50元"
  all read the same, because the source engine stripped separators before the numeric
  conversion and the demo relies on it. }
function Order_Try_Num(const S: string; out V: Double): Boolean;
var
  T_: string;
  I, Seen: Integer;
  D: Double;
begin
  Result := False;
  V := 0;
  T_ := Trim(S);
  if T_ = '' then
      Exit;
  T_ := StringReplace(T_, ',', '', [rfReplaceAll]);
  T_ := StringReplace(T_, '，', '', [rfReplaceAll]);
  T_ := StringReplace(T_, ' ', '', [rfReplaceAll]);
  Seen := 0;
  for I := 1 to Length(T_) do
      if not (T_[I] in ['0'..'9', '.', '-', '+']) then
        begin
          T_ := Copy(T_, 1, I - 1);
          Break;
        end;
  if T_ = '' then
      Exit;
  // a lone "-" or "." is not a number
  for I := 1 to Length(T_) do
      if T_[I] in ['0'..'9'] then
          Inc(Seen);
  if Seen = 0 then
      Exit;
  if not TryStrToFloat(T_, D) then
      Exit;
  V := D;
  Result := True;
end;

function Days_In_Month(const Year_, Month_: Integer): Integer;
begin
  case Month_ of
    1, 3, 5, 7, 8, 10, 12: Result := 31;
    4, 6, 9, 11: Result := 30;
    2:
      if ((Year_ mod 4) = 0) and (((Year_ mod 100) <> 0) or ((Year_ mod 400) = 0)) then
          Result := 29
      else
          Result := 28;
  else
    Result := 0;
  end;
end;

{ Accepts 2026-12-05, 2026/12/05 and 2026年12月5日, and says out loud why a date that looks
  fine is refused.  A delivery date is a promise, so 2026-02-30 has to fail here. }
function Order_Date_Real(const S: string; out Verdict: string): Boolean;
var
  T_: string;
  Parts: array[0..2] of Integer;
  N, I, Cur, Digits: Integer;
  Sep_: Char;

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
  { The CJK separators are three bytes each, so a byte loop cannot test for them one
    character at a time: normalise them to '-' first, which is a byte sequence
    replacement and therefore exact. }
  T_ := StringReplace(T_, '年', '-', [rfReplaceAll]);
  T_ := StringReplace(T_, '月', '-', [rfReplaceAll]);
  T_ := StringReplace(T_, '日', '', [rfReplaceAll]);
  N := 0;
  Cur := 0;
  Digits := 0;
  Sep_ := #0;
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
          if Sep_ = #0 then
              Sep_ := T_[I];
        end
      else
        begin
          Verdict := '日期里有多余的字符 ' + T_[I];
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
  if (Parts[0] < 1900) or (Parts[0] > 2999) then
    begin
      Verdict := Format('年份 %d 不在 1900..2999', [Parts[0]]);
      Exit;
    end;
  if (Parts[2] < 1) or (Parts[2] > Days_In_Month(Parts[0], Parts[1])) then
    begin
      Verdict := Format('%d 年 %d 月只有 %d 天，没有 %d 号',
        [Parts[0], Parts[1], Days_In_Month(Parts[0], Parts[1]), Parts[2]]);
      Exit;
    end;
  Result := True;
  Verdict := Format('%d 年 %d 月 %d 日', [Parts[0], Parts[1], Parts[2]]);
end;

{ A small classifier: enough to say what a head value *is*, which is all the head table
  claims to know.  Order matters - a date is also a pile of digits. }
function Order_Kind_Of(const S: string): string;
var
  T_: string;
  V: Double;
  I, Letters, Digits, Dots: Integer;
  Verdict: string;
begin
  Result := '文本';
  T_ := Trim(S);
  if T_ = '' then
      Exit;
  if Order_Date_Real(T_, Verdict) then
      Exit('日期');
  Letters := 0;
  Digits := 0;
  Dots := 0;
  for I := 1 to Length(T_) do
    begin
      if T_[I] in ['0'..'9'] then
          Inc(Digits)
      else if T_[I] in ['A'..'Z', 'a'..'z'] then
          Inc(Letters)
      else if T_[I] = '.' then
          Inc(Dots);
    end;
  if (Letters >= 2) and (Digits >= 4) then
      Exit('单号');
  if Pos('%', T_) > 0 then
      Exit('百分比');
  if (Pos('元', T_) > 0) or (Pos(',', T_) > 0) or (Pos('，', T_) > 0) then
      if Order_Try_Num(T_, V) then
          Exit('金额');
  if Dots > 0 then
    begin
      if Order_Try_Num(T_, V) then
          Exit('金额');
    end;
  if Order_Try_Num(T_, V) then
      Exit('数字');
  // 09:12 style
  if (Pos(':', T_) = 3) and (Digits >= 4) and (Letters = 0) then
      Exit('时间');
  Result := '文本';
end;

{ ------------------------------------------------------------------ samples --- }

function Sample_Order(const Index: Integer): string;
begin
  case Index of
    0:
      Result :=
        '订单号：SO2026118842'#13#10 +
        '客户：成都锦江电子有限公司'#13#10 +
        '下单时间：2026-11-28'#13#10 +
        '交货日期：2026-12-05'#13#10 +
        '合计：1,254.50元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| SMT 贴片机 X1 | 2 | 400.00 | 800.00 |'#13#10 +
        '| 8mm 供料器 | 5 | 60.00 | 320.00 |'#13#10 +
        '| 上机校准服务 | 1 | 134.50 | 134.50 |';
    1:
      { the same order with one row amount edited and the head total left alone: every
        single value is still a valid number, and the document is wrong twice over }
      Result :=
        '订单号：SO2026118842'#13#10 +
        '客户：成都锦江电子有限公司'#13#10 +
        '下单时间：2026-11-28'#13#10 +
        '交货日期：2026-02-30'#13#10 +
        '合计：1,254.50元'#13#10 + #13#10 +
        '| 品名 | 数量 | 单价 | 金额 |'#13#10 +
        '| --- | --- | --- | --- |'#13#10 +
        '| SMT 贴片机 X1 | 2 | 400.00 | 800.00 |'#13#10 +
        '| 8mm 供料器 | 5 | 60.00 | 280.00 |'#13#10 +
        '| 上机校准服务 | 1 | 134.50 | 134.50 |';
    2:
      { a comma separated table and no delivery date: the table shape changes, the checks
        do not, and a missing date is a skip rather than a defect }
      Result :=
        '订单号：SO2026120001'#13#10 +
        '客户：成都高新物流'#13#10 +
        '下单时间：2026-12-01'#13#10 +
        '合计：1,099.00元'#13#10 + #13#10 +
        '品名,数量,单价,金额'#13#10 +
        '塑料托盘,10,80.00,800.00'#13#10 +
        '缠绕膜,3,99.00,297.00'#13#10 +
        '打包服务,1,2.00,2.00';
  else
    Result := Sample_Order(0);
  end;
end;

function Sample_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '示例一：合计与明细对得上';
    1: Result := '示例二：明细被改了一个金额、交货日期是 2 月 30 日';
    2: Result := '示例三：逗号分隔的明细表，抬头没有交货日期';
  else
    Result := '示例一';
  end;
end;

{ ---------------------------------------------------------------- class body --- }

constructor TOrderEngine.Create;
begin
  inherited Create;
  FField_Rows := TStringList.Create;
  FTable_Rows := TStringList.Create;
  FCheck_Rows := TStringList.Create;
  FNotes := TStringList.Create;
  FLog := TStringList.Create;
  FTol := ORDER_TOL;
end;

destructor TOrderEngine.Destroy;
begin
  FField_Rows.Free;
  FTable_Rows.Free;
  FCheck_Rows.Free;
  FNotes.Free;
  FLog.Free;
  inherited Destroy;
end;

procedure TOrderEngine.Clear_;
begin
  FField_Rows.Clear;
  FTable_Rows.Clear;
  FCheck_Rows.Clear;
  FNotes.Clear;
  FLog.Clear;
  FField_Count := 0;
  FItem_Count := 0;
  FCheck_Pass := 0;
  FCheck_Fail := 0;
  FTable_Kind := 0;
  FSum_Value := 0;
  FHead_Value := 0;
  FTable_Note := '';
end;

{ Splits a table row on one separator and trims every cell.  Kept local because the RTL
  helper (Split) is a Delphi 2010 spelling that FPC in Delphi mode does not have, and
  because trimming is a decision this engine makes on purpose: a markdown cell arrives as
  " 2 " and every comparison below wants "2". }
function Split_Cells(const S: string; const Sep_: Char): TCellArray;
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

{ Drops the leading and trailing pipe of a markdown row, then splits on the inner pipes. }
function Markdown_Cells(const S: string): TCellArray;
var
  T_: string;
begin
  T_ := Trim(S);
  if (T_ <> '') and (T_[1] = '|') then
      T_ := Copy(T_, 2, Length(T_));
  if (T_ <> '') and (T_[Length(T_)] = '|') then
      T_ := Copy(T_, 1, Length(T_) - 1);
  Result := Split_Cells(T_, '|');
end;

{ A separator row is made of dashes and colons only: | --- | :--: | }
function Is_Separator_Row(const S: string): Boolean;
var
  I: Integer;
  Seen: Integer;
begin
  Result := False;
  Seen := 0;
  for I := 1 to Length(S) do
    begin
      case S[I] of
        '-', ':', ' ', #9, '|': ;
        else
          Exit;
      end;
      if S[I] = '-' then
          Inc(Seen);
    end;
  Result := Seen >= 3;
end;

function Join_Cells(const A: TCellArray; const From_, Count_: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := From_ to From_ + Count_ - 1 do
    begin
      if I > From_ then
          Result := Result + ' ';
      if (I >= 0) and (I <= High(A)) then
          Result := Result + A[I];
    end;
end;

{ Finds the header row of the table: the first line that names at least two of the four
  columns the audit needs.  Returns the index in Lines_, or -1. }
function Find_Header_Row(const Lines_: TStringList; const Sep_: Char; out Cols: TCellArray): Integer;
var
  I, J, Hits: Integer;
  C: TCellArray;
begin
  Result := -1;
  SetLength(Cols, 0);
  for I := 0 to Lines_.Count - 1 do
    begin
      if Sep_ = '|' then
          C := Markdown_Cells(Lines_[I])
      else
          C := Split_Cells(Lines_[I], Sep_);
      if Length(C) < 3 then
          Continue;
      Hits := 0;
      for J := 0 to High(C) do
          if (C[J] = '品名') or (C[J] = '数量') or (C[J] = '单价') or (C[J] = '金额') then
              Inc(Hits);
      if Hits >= 2 then
        begin
          Cols := C;
          Exit(I);
        end;
    end;
end;

function Col_Of(const Cols: TCellArray; const Name_: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(Cols) do
      if Cols[I] = Name_ then
          Exit(I);
end;

procedure TOrderEngine.Read_Header_(const Text_: string);
var
  Lines_: TStringList;
  I, P, Sep_Len, Line_No: Integer;
  L, R, Best: string;
  Kind: string;
begin
  Lines_ := TStringList.Create;
  try
    Lines_.Text := Text_;
    for I := 0 to Lines_.Count - 1 do
      begin
        Line_No := I + 1;
        // a table row is not a head field
        if Pos('|', Lines_[I]) > 0 then
            Continue;
        { The separator is a *byte* position and '：' is three bytes long.  Slicing at
          P + 1 keeps two orphan bytes of the colon and the value then starts with
          invalid UTF-8 - which made every kind detector answer 文本 and the total
          unreadable.  The width has to travel with the position. }
        P := Pos('：', Lines_[I]);
        if P > 0 then
            Sep_Len := 3
        else
          begin
            P := Pos(':', Lines_[I]);
            Sep_Len := 1;
          end;
        if P <= 1 then
            Continue;
        L := Trim_Sp(Copy(Lines_[I], 1, P - 1));
        R := Trim_Sp(Copy(Lines_[I], P + Sep_Len, Length(Lines_[I])));
        if (L = '') or (R = '') then
            Continue;
        // the separator row of a comma table has no colon; a plain line of the table body
        // such as "塑料托盘,10,80.00,800.00" has no colon either, so nothing else to skip
        Best := R;
        Kind := Order_Kind_Of(R);
        Inc(FField_Count);
        FField_Rows.Add(Format('%s'#9'%s'#9'%s'#9'%d'#9'%s', [L, Best, Kind, Line_No, R]));
        if Pos('合计', L) > 0 then
            if Order_Try_Num(Best, FHead_Value) then
                FLog.Add(Format('抬头里读到合计 %s', [Best]));
      end;
  finally
    Lines_.Free;
  end;
  FLog.Add(Format('抬头 %d 个字段', [FField_Count]));
end;

{ Tries the three table shapes in order of how explicit they are: markdown pipes, then
  commas, then tabs.  The first shape whose header row names the columns wins, and the
  fact that the other shapes were tried is not noise - it is what makes one order with a
  CSV body work without asking the user which format they used. }
procedure TOrderEngine.Read_Table_(const Text_: string);
var
  Lines_: TStringList;
  Cols: TCellArray;
  Hdr, I, J, Name_Col, Qty_Col, Price_Col, Amt_Col: Integer;
  C: TCellArray;
  Qty, Price, Amt, Expect_: Double;
  S, Verdict: string;
  Sep_: Char;
  Kind_Used: Char;

  procedure Try_Shape(const Sep_Char: Char; const Kind_Id: Integer; const Kind_Name: string);
  var
    H: Integer;
    CS: TCellArray;
  begin
    if FTable_Kind > 0 then
        Exit;
    H := Find_Header_Row(Lines_, Sep_Char, CS);
    if H < 0 then
        Exit;
    Hdr := H;
    Sep_ := Sep_Char;
    Cols := CS;
    FTable_Kind := Kind_Id;
    FTable_Note := Kind_Name;
    Kind_Used := Sep_Char;
  end;

begin
  FTable_Kind := 0;
  FTable_Note := '';
  Lines_ := TStringList.Create;
  try
    Lines_.Text := Text_;
    Try_Shape('|', 1, 'Markdown 管道表');
    Try_Shape(',', 2, '逗号分隔表');
    Try_Shape(#9, 3, '制表符分隔表');
    if FTable_Kind = 0 then
      begin
        FLog.Add('没在文本里找到明细表：抬头字段照样能读，但不变量无从校验。');
        Exit;
      end;
    FLog.Add(Format('找到明细表：%s，表头在第 %d 行，%d 列',
      [FTable_Note, Hdr + 1, Length(Cols)]));

    Name_Col := Col_Of(Cols, '品名');
    if Name_Col < 0 then
        Name_Col := 0;
    Qty_Col := Col_Of(Cols, '数量');
    Price_Col := Col_Of(Cols, '单价');
    Amt_Col := Col_Of(Cols, '金额');
    FLog.Add(Format('列定位：品名=%d 数量=%d 单价=%d 金额=%d（-1 表示表头没这个列名）',
      [Name_Col, Qty_Col, Price_Col, Amt_Col]));

    FTable_Rows.Add('行'#9'品名'#9'数量'#9'单价'#9'金额'#9'数量×单价'#9'本行结论');
    for I := Hdr + 1 to Lines_.Count - 1 do
      begin
        if Trim(Lines_[I]) = '' then
            Continue;
        if (Kind_Used = '|') and Is_Separator_Row(Lines_[I]) then
            Continue;
        if Kind_Used = '|' then
            C := Markdown_Cells(Lines_[I])
        else
            C := Split_Cells(Lines_[I], Kind_Used);
        if Length(C) <= Name_Col then
            Continue;
        S := Trim(C[Name_Col]);
        if S = '' then
            Continue;
        { a row that is only a total is not an item: the Delphi engine counted it and then
          subtracted one for every row whose name contains 合计, which both miscounts when
          there is no such row and hides the row from the grid.  Skipping it here keeps the
          count and the grid the same shape. }
        if Pos('合计', S) > 0 then
          begin
            FLog.Add(Format('第 %d 行是合计行，不算明细', [I + 1]));
            Continue;
          end;
        Qty := 0;
        Price := 0;
        Amt := 0;
        if Qty_Col >= 0 then
            Order_Try_Num(C[Qty_Col], Qty);
        if Price_Col >= 0 then
            Order_Try_Num(C[Price_Col], Price);
        if Amt_Col >= 0 then
            Order_Try_Num(C[Amt_Col], Amt);
        Inc(FItem_Count);
        Expect_ := Qty * Price;
        FSum_Value := FSum_Value + Amt;
        if (Qty > 0) and (Price > 0) and (Abs(Amt - Expect_) <= FTol) then
            Verdict := '对得上'
        else if (Qty <= 0) or (Price <= 0) then
            Verdict := '数量或单价比出来是 0'
        else
            Verdict := Format('金额不符，差 %.2f 元', [Amt - Expect_]);
        FTable_Rows.Add(Format('%d'#9'%s'#9'%.2f'#9'%.2f'#9'%.2f'#9'%.2f'#9'%s',
          [I + 1, S, Qty, Price, Amt, Expect_, Verdict]));
      end;
    FLog.Add(Format('明细 %d 行，金额之和 %.2f（表头探针 B%d）',
      [FItem_Count, FSum_Value, Hdr + 1]));
  finally
    Lines_.Free;
  end;
end;

procedure TOrderEngine.Check_Invariants_;
var
  S, Verdict: string;
  V: Double;

  procedure Add_(const N_, Vd_, Basis_: string; const Ok_: Boolean);
  begin
    FCheck_Rows.Add(N_ + #9 + Vd_ + #9 + Basis_);
    if Ok_ then
        Inc(FCheck_Pass)
    else
        Inc(FCheck_Fail);
  end;

begin
  Add_('明细行数', IfThen(FItem_Count > 0, '通过', '不通过'),
    Format('读到 %d 行明细', [FItem_Count]), FItem_Count > 0);

  Add_('每行金额 = 数量 × 单价', '见明细页',
    Format('容差 %s 元，逐行判定', [FormatFloat('0.###', FTol)]), True);

  Add_('合计 = 明细之和',
    IfThen(Abs(FSum_Value - FHead_Value) <= FTol, '通过', '不通过'),
    Format('抬头 %.2f，明细之和 %.2f，差 %.2f 元',
      [FHead_Value, FSum_Value, Abs(FSum_Value - FHead_Value)]),
    Abs(FSum_Value - FHead_Value) <= FTol);

  S := Field_Value_('订单号');
  if S = '' then
      S := Field_Value_('订单编号');
  Add_('订单号可读', IfThen(S <> '', '通过', '不通过'),
    IfThen(S = '', '抬头里没有订单号字段', '读到 ' + S), S <> '');

  Verdict := '';
  S := Field_Value_('交货日期');
  if S = '' then
      S := Field_Value_('交货');
  if S <> '' then
    begin
      if Order_Date_Real(S, Verdict) then
          Add_('交货日期存在', '通过', Verdict, True)
      else
          Add_('交货日期存在', '不通过', S + '：' + Verdict, False);
    end
  else
      Add_('交货日期存在', '跳过', '抬头没有交货日期，不算缺陷', True);

  { one more invariant the source never wrote down: a head amount must be positive when the
    order has any item, otherwise "合计 0.00" passes the sum test on an empty document }
  V := FHead_Value;
  if FItem_Count > 0 then
      Add_('抬头合计为正', IfThen(V > 0, '通过', '不通过'),
        Format('合计 %.2f', [V]), V > 0)
  else
      Add_('抬头合计为正', '跳过', '没有明细，合计无从谈起', True);
end;

procedure TOrderEngine.Note_Static_;
begin
  FNotes.Add('这一台是"单据结构模式"：先认结构，再看值。');
  FNotes.Add('');
  FNotes.Add('一张单据由三部分组成，缺一块都不算读完：');
  FNotes.Add('1. 抬头：一行一个"标签：值"，值再交给分类器判种类；');
  FNotes.Add('2. 明细：整段交给表格识别（Markdown / 逗号 / 制表符三种形状）；');
  FNotes.Add('3. 不变量：行金额 = 数量 × 单价，合计 = 各行之和，交货日期必须真实存在。');
  FNotes.Add('');
  FNotes.Add('为什么值都对还要看结构：把某一行金额改小 20 元再运行，');
  FNotes.Add('每个数字都还是合法的数字，但整张单子已经错了——');
  FNotes.Add('这一台就是专门用来抓这种"单个值合法、整体不成立"的错误。');
  FNotes.Add('');
  FNotes.Add('不变量检查的第二列永远只回答 通过 / 不通过 / 跳过，第三列给出用来比较的数字，');
  FNotes.Add('所以任何一条红都不需要再问"差多少"。');
  FNotes.Add('');
  FNotes.Add('表头探针（B 行号）是诚实的诊断：它告诉你表头在哪一行被认出来，');
  FNotes.Add('表认错的时候，第一个该看的就是这行数字。');
end;

procedure TOrderEngine.Run_Parse(const Text_: string);
var
  T0: Cardinal;
begin
  T0 := GetTickCount64;
  Clear_;
  Read_Header_(Text_);
  Read_Table_(Text_);
  Check_Invariants_;
  Note_Static_;
  FLog.Add(Format('抬头 %d 个字段、明细 %d 行、检查 %d 条（通过 %d，不通过 %d）',
    [FField_Count, FItem_Count, FCheck_Pass + FCheck_Fail, FCheck_Pass, FCheck_Fail]));
  FElapsed := Integer(GetTickCount64 - T0);
end;

{ --------------------------------------------------------------- accessors --- }

{ The n-th tab separated field of one report row.  Every accessor below goes through
  here: slicing "everything after the first tab" was exactly the bug that made a field
  value carry the kind, the line number and the raw text glued behind it. }
function Row_Field(const Row: string; const N: Integer): string;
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

function TOrderEngine.Field_Value_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FField_Rows.Count - 1 do
      if Row_Field(FField_Rows[I], 0) = Label_ then
          Exit(Row_Field(FField_Rows[I], 1));
end;

function TOrderEngine.Field_Kind_(const Label_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FField_Rows.Count - 1 do
      if Row_Field(FField_Rows[I], 0) = Label_ then
          Exit(Row_Field(FField_Rows[I], 2));
end;

{ Table_Rows has a header row at index 0; item rows start at 1. }
function TOrderEngine.Item_Field(const Index, Field: Integer): string;
var
  Row: string;
  K, P: Integer;
  Part: string;
begin
  Result := '';
  if (Index < 0) or (Index + 1 >= FTable_Rows.Count) then
      Exit;
  Row := FTable_Rows[Index + 1];
  K := 0;
  Part := '';
  for P := 1 to Length(Row) do
    begin
      if Row[P] = #9 then
        begin
          if K = Field then
              Exit(Part);
          Inc(K);
          Part := '';
        end
      else
          Part := Part + Row[P];
    end;
  if K = Field then
      Result := Part;
end;

function TOrderEngine.Item_Amount_(const Index: Integer): Double;
begin
  Result := StrToFloatDef(Item_Field(Index, 4), 0);
end;

function TOrderEngine.Check_Text_(const Name_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FCheck_Rows.Count - 1 do
      if Row_Field(FCheck_Rows[I], 0) = Name_ then
          Exit(Row_Field(FCheck_Rows[I], 1) + ' · ' + Row_Field(FCheck_Rows[I], 2));
end;

function TOrderEngine.Check_Verdict_(const Name_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FCheck_Rows.Count - 1 do
      if Row_Field(FCheck_Rows[I], 0) = Name_ then
          Exit(Row_Field(FCheck_Rows[I], 1));
end;

function TOrderEngine.Check_Ok_(const Name_: string): Boolean;
begin
  Result := Check_Verdict_(Name_) = '通过';
end;

function TOrderEngine.Diff_Value: Double;
begin
  Result := Abs(FSum_Value - FHead_Value);
end;

end.
