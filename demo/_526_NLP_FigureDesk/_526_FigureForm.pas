unit _526_FigureForm;

{
  Demo 526 - a quarterly note full of numbers, and a desk that redoes the arithmetic
  the note does for itself.

  Delphi original: S:\NLP_Demo\_526_NLP_FigureDesk\_526_FigureForm.pas.

  Every figure is pulled out with the unit it was written in (万元, 亿, %, 个百分点,
  天, 倍, and the Chinese 三成), converted to one base (元 / 人 / percent / 天), then
  used in four checks: do the four quarters add up to the stated total, does the fee
  share match, does the paid ratio match, and does price x buyers come anywhere near
  revenue.

  A note can read perfectly and still not add up; that only shows once the units are
  normalised first.

  UTF-8 notes: the Delphi code indexed strings by byte and compared one byte with
  three byte Chinese literals.  Here every character access goes through CharAt_ /
  CharLenAt_, and every needle is a typed string constant.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  LINE_MAX = 16;
  FIG_MAX = 48;

  KIND_NONE = 0;
  KIND_MONEY = 1;
  KIND_PEOPLE = 2;
  KIND_RATIO = 3;
  KIND_DAY = 4;
  KIND_TIMES = 5;

  ST_PASS = 0;
  ST_MISS = 1;
  ST_ODD = 2;

  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_AMBER = TColor($00005080);
  C_RED = TColor($000000B0);
  C_ROW_SEL = TColor($00FBF3EA);

type
  TFig = record
    Line: Integer;
    Metric: string;
    Token: string;
    Unit_: string;
    Value: Extended;
    Base: Extended;
    Kind: Integer;
    Norm: string;
  end;

  TCheck = record
    Name_: string;
    Text_: string;
    Status: Integer;
  end;

  TFigureForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FFilterButton: TButton;
    FHintLabel: TLabel;

    FKpiFigs: TPanel;
    FFigsCap: TLabel;
    FFigsVal: TLabel;
    FFigsSub: TLabel;
    FKpiMoney: TPanel;
    FMoneyCap: TLabel;
    FMoneyVal: TLabel;
    FMoneySub: TLabel;
    FKpiRatio: TPanel;
    FRatioCap: TLabel;
    FRatioVal: TLabel;
    FRatioSub: TLabel;
    FKpiBad: TPanel;
    FBadCap: TLabel;
    FBadVal: TLabel;
    FBadSub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;

    FCheckCard: TPanel;
    FCheckTitle: TLabel;
    FMemo: TMemo;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoFilterClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
      State: TGridDrawState);
    procedure DoHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FReady: Boolean;
    FLines: array[0..LINE_MAX - 1] of string;
    FLineCount: Integer;
    FFigs: array[0..FIG_MAX - 1] of TFig;
    FCount: Integer;
    FChecks: array[0..3] of TCheck;
    FCheckCount: Integer;
    FOnlyMoney: Boolean;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FSubFull: string;
    FStatusFull: string;

    function Prepare_: Boolean;
    procedure LoadLines;
    function ScanFig_(const S: string; FromPos, LineIdx: Integer;
      out F: TFig; out NextPos: Integer): Boolean;
    function Extract_: Integer;
    function MetricOf_(const S: string; FigStart: Integer): string;
    function FindByKeyword_(const Keyword: string; out F: TFig): Boolean;
    function FindPercent_(LineIdx: Integer; out F: TFig): Boolean;
    procedure RunChecks;
    function KindName_(Kind: Integer): string;
    function MoneyCount_: Integer;
    function RatioCount_: Integer;
    function BadCount_: Integer;
    function VisibleCount: Integer;
    function FigAt_(Row: Integer): Integer;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    procedure FillMemo;
    function Measure_: Integer;
    function RunSelfTest: Integer;
    function RunClicks: Integer;
    function RunResize: Integer;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  FigureForm: TFigureForm;

implementation

{$R *.lfm}

{ Typed string constants: an inline Chinese literal is a UnicodeString under FPC, so
  Copy/Pos on it counts characters while the caller counts bytes. }
const
  U_PERCENT_POINT: string = '个百分点';
  U_WAN_YUAN: string = '万元';
  U_YI_YUAN: string = '亿元';
  U_YI: string = '亿';
  U_WAN: string = '万';
  U_YUAN: string = '元';
  U_PERCENT: string = '%';
  U_PERCENT_FULL: string = '％';
  U_DAY: string = '天';
  U_TIMES: string = '倍';
  U_CHENG: string = '成';

  W_USER: string = '用户';
  W_Q1: string = '一季度';
  W_Q2: string = '二季度';
  W_Q3: string = '三季度';
  W_Q4: string = '四季度';
  W_TOTAL: string = '合计';
  W_FEE: string = '营销费用';
  W_PAID: string = '付费用户';
  W_ACTIVE: string = '活跃用户';
  W_PRICE: string = '客单价';

  K_MONEY: string = '金额';
  K_PEOPLE: string = '人数';
  K_RATIO: string = '比例';
  K_DAY: string = '天数';
  K_TIMES: string = '倍数';
  K_NONE: string = '无量纲';
  SAME_CLAUSE: string = '同句';

const
  LINES: array[0..11] of string = (
    '一季度销售额 1,234.5 万元，同比增长 12.3%',
    '二季度销售额 1,402.8 万元，同比增长 13.6%',
    '三季度销售额 1,536.2 万元，环比增长 9.5%',
    '四季度销售额 1,687.2 万元，环比增长 9.9%',
    '全年销售额合计 5,862.0 万元，完成年度目标 97.8%',
    '活跃用户 3.2 亿，环比增加 2.1%',
    '付费用户 4,120 万，付费转化率 12.9%',
    '客单价 45.6 元，比去年涨了三成',
    '毛利率 38.5%，比去年下降 0.8 个百分点',
    '营销费用 1,050 万元，占收入 17.9%',
    '研发投入 2,300 万元，同比增长 8%',
    '库存周转 45 天，目标区间 40~50 天');

function CharLenAt_(const S: string; P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if (B and $80) = 0 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := 1;
end;

{ The character that starts at byte P, still as UTF-8 bytes. }
function CharAt_(const S: string; P: Integer): string;
begin
  Result := '';
  if (P < 1) or (P > Length(S)) then
      Exit;
  Result := Copy(S, P, CharLenAt_(S, P));
end;

{ Byte offset of the last character, so a trailing separator can be cut whole. }
function LastCharStart_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Result := P;
      Inc(P, CharLenAt_(S, P));
    end;
end;

{ Unicode code point of one UTF-8 character, so the digit table can be compared as
  numbers exactly like the Delphi case labels did. }
function CodePoint_(const C: string): Integer;
var
  U: UnicodeString;
begin
  Result := 0;
  if C = '' then
      Exit;
  U := UTF8Decode(C);
  if Length(U) > 0 then
      Result := Ord(U[1]);
end;

function CnDigit_(const C: string): Integer;
var
  Cp: Integer;
begin
  Result := -1;
  if C = '' then
      Exit;
  Cp := CodePoint_(C);
  case Cp of
    $96F6: Result := 0;    { 零 }
    $4E00: Result := 1;    { 一 }
    $4E8C: Result := 2;    { 二 }
    $4E09: Result := 3;    { 三 }
    $56DB: Result := 4;    { 四 }
    $4E94: Result := 5;    { 五 }
    $516D: Result := 6;    { 六 }
    $4E03: Result := 7;    { 七 }
    $5167: Result := 8;    { 八 }
    $4E5D: Result := 9;    { 九 }
    $5341: Result := 10;   { 十 }
  end;
end;

{ Byte length of the constant, used to step over a unit once it matched. }
function IsNumByte_(B: AnsiChar): Boolean;
begin
  Result := (B >= '0') and (B <= '9') or (B = ',') or (B = '.');
end;

function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  Cut: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  Cut := Length(S);
  while Cut > 1 do
    begin
      Dec(Cut);
      while (Cut > 0) and ((Ord(S[Cut]) and $C0) = $80) do
          Dec(Cut);
      if cv.TextWidth(Copy(S, 1, Cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, Cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  if Cap = nil then
      Exit;
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TFigureForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FLineCount := 0;
  FCount := 0;
  FCheckCount := 0;
  FOnlyMoney := False;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  FMs := 0;
  Caption := 'NLP 526 数字口径核对台';
  Application.Title := Caption;
end;

function TFigureForm.Prepare_: Boolean;
begin
  { Nothing to load: the desk only reads its own twelve lines.  The hook is kept so
    the shape of the self-test matches the other desks. }
  Result := True;
  FReady := True;
end;

procedure TFigureForm.LoadLines;
var
  I: Integer;
begin
  FLineCount := Length(LINES);
  if FLineCount > LINE_MAX then
      FLineCount := LINE_MAX;
  for I := 0 to FLineCount - 1 do
      FLines[I] := LINES[I];
end;

function TFigureForm.KindName_(Kind: Integer): string;
begin
  case Kind of
    KIND_MONEY: Result := K_MONEY;
    KIND_PEOPLE: Result := K_PEOPLE;
    KIND_RATIO: Result := K_RATIO;
    KIND_DAY: Result := K_DAY;
    KIND_TIMES: Result := K_TIMES;
  else
    Result := K_NONE;
  end;
end;

{ One figure plus the unit it was written in.  The scan walks to the first digit,
  takes digits, commas and the decimal point, skips the space people leave before a
  unit, then tries the units longest first: 个百分点 before 个, 万元 before 万, 亿元
  before 亿.  Chinese 成 is read too, because 涨了三成 is a ratio with no digit. }
function TFigureForm.ScanFig_(const S: string; FromPos, LineIdx: Integer;
  out F: TFig; out NextPos: Integer): Boolean;
var
  I, J, N, D, Step, Len: Integer;
  Num, U, C, Tok: string;
  V: Extended;
begin
  Result := False;
  NextPos := FromPos;
  N := Length(S);
  I := FromPos;
  if I < 1 then
      I := 1;
  while I <= N do
    begin
      C := CharAt_(S, I);
      Step := Length(C);

      { 三成 / 五成: a Chinese digit directly followed by 成. }
      D := CnDigit_(C);
      if (D >= 0) and (D <> 10) and (I + Step <= N) and
         (CharAt_(S, I + Step) = U_CHENG) then
        begin
          F.Line := LineIdx;
          F.Token := C + U_CHENG;
          F.Unit_ := U_CHENG;
          F.Value := D;
          F.Base := D * 10;
          F.Kind := KIND_RATIO;
          F.Norm := Format('%.2f%%', [F.Base]);
          NextPos := I + Step + Length(U_CHENG);
          Exit(True);
        end;

      if (Length(C) = 1) and (S[I] >= '0') and (S[I] <= '9') then
        begin
          J := I;
          Num := '';
          while (J <= N) and IsNumByte_(S[J]) do
            begin
              if S[J] <> ',' then
                  Num := Num + S[J];
              Inc(J);
            end;
          if Num = '' then
            begin
              Inc(I, Step);
              Continue;
            end;
          { The space people leave between the digits and the unit. }
          while (J <= N) and (S[J] = ' ') do
              Inc(J);

          U := '';
          if Copy(S, J, Length(U_PERCENT_POINT)) = U_PERCENT_POINT then
            begin
              U := U_PERCENT_POINT;
              Inc(J, Length(U_PERCENT_POINT));
            end
          else if Copy(S, J, Length(U_WAN_YUAN)) = U_WAN_YUAN then
            begin
              U := U_WAN_YUAN;
              Inc(J, Length(U_WAN_YUAN));
            end
          else if Copy(S, J, Length(U_YI_YUAN)) = U_YI_YUAN then
            begin
              U := U_YI_YUAN;
              Inc(J, Length(U_YI_YUAN));
            end
          else if Copy(S, J, Length(U_YI)) = U_YI then
            begin
              U := U_YI;
              Inc(J, Length(U_YI));
            end
          else if Copy(S, J, Length(U_WAN)) = U_WAN then
            begin
              U := U_WAN;
              Inc(J, Length(U_WAN));
            end
          else if Copy(S, J, Length(U_YUAN)) = U_YUAN then
            begin
              U := U_YUAN;
              Inc(J, Length(U_YUAN));
            end
          else if Copy(S, J, Length(U_PERCENT)) = U_PERCENT then
            begin
              U := U_PERCENT;
              Inc(J, Length(U_PERCENT));
            end
          else if Copy(S, J, Length(U_PERCENT_FULL)) = U_PERCENT_FULL then
            begin
              U := U_PERCENT;
              Inc(J, Length(U_PERCENT_FULL));
            end
          else if Copy(S, J, Length(U_DAY)) = U_DAY then
            begin
              U := U_DAY;
              Inc(J, Length(U_DAY));
            end
          else if Copy(S, J, Length(U_TIMES)) = U_TIMES then
            begin
              U := U_TIMES;
              Inc(J, Length(U_TIMES));
            end;

          V := StrToFloatDef(Num, -1);
          if V < 0 then
            begin
              Inc(I, Step);
              Continue;
            end;

          Tok := Trim(Copy(S, I, J - I));
          F.Line := LineIdx;
          F.Token := Tok;
          F.Unit_ := U;
          F.Value := V;
          F.Kind := KIND_NONE;
          F.Base := V;

          if U = U_WAN_YUAN then
            begin
              F.Kind := KIND_MONEY;
              F.Base := V * 10000;
            end
          else if U = U_YI_YUAN then
            begin
              F.Kind := KIND_MONEY;
              F.Base := V * 100000000;
            end
          else if U = U_YUAN then
              F.Kind := KIND_MONEY
          else if U = U_YI then
            begin
              F.Kind := KIND_PEOPLE;
              F.Base := V * 100000000;
            end
          else if U = U_WAN then
            begin
              if Pos(W_USER, S) > 0 then
                  F.Kind := KIND_PEOPLE
              else
                  F.Kind := KIND_MONEY;
              F.Base := V * 10000;
            end
          else if (U = U_PERCENT) or (U = U_PERCENT_POINT) then
              F.Kind := KIND_RATIO
          else if U = U_DAY then
              F.Kind := KIND_DAY
          else if U = U_TIMES then
              F.Kind := KIND_TIMES;

          case F.Kind of
            KIND_MONEY: F.Norm := FormatFloat('#,##0.00 元', F.Base);
            KIND_PEOPLE: F.Norm := FormatFloat('#,##0 人', F.Base);
            KIND_RATIO: F.Norm := Format('%.2f%%', [F.Base]);
            KIND_DAY: F.Norm := FormatFloat('#,##0 天', F.Base);
            KIND_TIMES: F.Norm := FormatFloat('#,##0.00 倍', F.Base);
          else
            F.Norm := FormatFloat('#,##0.###', F.Base);
          end;

          F.Metric := Trim(Copy(S, 1, I - 1));
          NextPos := J;
          Exit(True);
        end;
      Inc(I, Step);
    end;
end;

{ The words in front of the figure, without the punctuation that separates it:
   一季度销售额 -> 一季度销售额. }
function TFigureForm.MetricOf_(const S: string; FigStart: Integer): string;
var
  T, Last: string;
begin
  T := Trim(Copy(S, 1, FigStart - 1));
  while T <> '' do
    begin
      Last := CharAt_(T, LastCharStart_(T));
      if (Last = ' ') or (Last = '，') or (Last = ',') or (Last = '：') or
         (Last = ':') then
          Delete(T, LastCharStart_(T), Length(Last))
      else
          Break;
      T := Trim(T);
    end;
  if T = '' then
      T := SAME_CLAUSE;
  Result := T;
end;

function TFigureForm.Extract_: Integer;
var
  Pos_, LineIdx, Start: Integer;
  F: TFig;
begin
  FCount := 0;
  for LineIdx := 0 to FLineCount - 1 do
    begin
      Pos_ := 1;
      while (FCount < FIG_MAX) and ScanFig_(FLines[LineIdx], Pos_, LineIdx, F, Pos_) do
        begin
          Start := Pos(F.Token, FLines[LineIdx]);
          if Start <= 0 then
              Start := 1;
          F.Metric := MetricOf_(FLines[LineIdx], Start);
          FFigs[FCount] := F;
          Inc(FCount);
        end;
    end;
  Result := FCount;
end;

function TFigureForm.FindByKeyword_(const Keyword: string; out F: TFig): Boolean;
var
  I, Pos_: Integer;
  G: TFig;
  Found: Boolean;
begin
  Result := False;
  Found := False;
  for I := 0 to FLineCount - 1 do
      if (not Found) and (Pos(Keyword, FLines[I]) > 0) then
        begin
          Pos_ := Pos(Keyword, FLines[I]);
          if ScanFig_(FLines[I], Pos_, I, G, Pos_) then
            begin
              F := G;
              Found := True;
            end;
        end;
  Result := Found;
end;

function TFigureForm.FindPercent_(LineIdx: Integer; out F: TFig): Boolean;
var
  J, Pos_: Integer;
  G: TFig;
begin
  Result := False;
  if (LineIdx < 0) or (LineIdx >= FLineCount) then
      Exit;
  Pos_ := 1;
  J := 0;
  while ScanFig_(FLines[LineIdx], Pos_, LineIdx, G, Pos_) do
    begin
      if G.Kind = KIND_RATIO then
        begin
          F := G;
          Exit(True);
        end;
      Inc(J);
      if J > 8 then
          Break;
    end;
end;

{ Four checks, each recomputed from the figures on the same page:
    total = sum of quarters; fee share = fee / total; paid ratio = paid / active;
    and price x paid against revenue, which is the one that shows a category error
    rather than an arithmetic one. }
procedure TFigureForm.RunChecks;
var
  Q1, Q2, Q3, Q4, Total, Fee, Paid, Active, Price, Pct: TFig;
  Sum, Ratio, Comma: Extended;
  I: Integer;

  function Wan_(const V: Extended): string;
  begin
    Result := FormatFloat('#,##0.00', V / 10000);
  end;

begin
  FCheckCount := 0;
  Sum := 0;
  if FindByKeyword_(W_Q1, Q1) then
      Sum := Sum + Q1.Base;
  if FindByKeyword_(W_Q2, Q2) then
      Sum := Sum + Q2.Base;
  if FindByKeyword_(W_Q3, Q3) then
      Sum := Sum + Q3.Base;
  if FindByKeyword_(W_Q4, Q4) then
      Sum := Sum + Q4.Base;
  if FindByKeyword_(W_TOTAL, Total) then
    begin
      FChecks[0].Name_ := '季度合计';
      FChecks[0].Status := ST_PASS;
      FChecks[0].Text_ := Format('四季度 %s + %s + %s + %s = %s 万元；报表写 %s 万元，差 %s 万元（容差 0.50）',
        [Wan_(Q1.Base), Wan_(Q2.Base), Wan_(Q3.Base), Wan_(Q4.Base),
         Wan_(Sum), Wan_(Total.Base), Wan_(Abs(Total.Base - Sum))]);
      if Abs(Total.Base - Sum) > 5000 then
          FChecks[0].Status := ST_MISS;
      Inc(FCheckCount);

      if FindByKeyword_(W_FEE, Fee) and FindPercent_(Fee.Line, Pct) then
        begin
          Comma := Fee.Base / Total.Base * 100;
          FChecks[1].Name_ := '费用占比';
          FChecks[1].Status := ST_PASS;
          FChecks[1].Text_ := Format('营销费用 %s 万元 / 全年 %s 万元 = %.2f%%；页面写 %.2f%%，差 %.2f pt',
            [Wan_(Fee.Base), Wan_(Total.Base), Comma, Pct.Base, Abs(Comma - Pct.Base)]);
          if Abs(Comma - Pct.Base) > 0.05 then
              FChecks[1].Status := ST_MISS;
          Inc(FCheckCount);
        end;

      if FindByKeyword_(W_PAID, Paid) and FindByKeyword_(W_ACTIVE, Active) and
         FindPercent_(Paid.Line, Pct) then
        begin
          Comma := Paid.Base / Active.Base * 100;
          FChecks[2].Name_ := '付费转化率';
          FChecks[2].Status := ST_PASS;
          FChecks[2].Text_ := Format('付费 %s 万 / 活跃 %s 亿 = %.2f%%；页面写 %.2f%%，差 %.2f pt',
            [FormatFloat('#,##0', Paid.Base / 10000),
             FormatFloat('0.##', Active.Base / 100000000),
             Comma, Pct.Base, Abs(Comma - Pct.Base)]);
          if Abs(Comma - Pct.Base) > 0.10 then
              FChecks[2].Status := ST_MISS;
          Inc(FCheckCount);
        end;

      if FindByKeyword_(W_PRICE, Price) then
        begin
          Comma := Price.Base * Paid.Base;
          Ratio := Comma / Total.Base;
          FChecks[3].Name_ := '客单价口径';
          FChecks[3].Status := ST_PASS;
          FChecks[3].Text_ := Format('客单价 %s 元 × 付费 %s 万 = %.2f 亿元，全年销售额 %s 万元，相差 %.1f 倍',
            [FormatFloat('#,##0.00', Price.Base), FormatFloat('#,##0', Paid.Base / 10000),
             Comma / 100000000, Wan_(Total.Base), Ratio]);
          { Not an arithmetic slip: a per-order price times a per-person buyer count
            is a unit error, so it is reported as 可疑 rather than 差. }
          if Ratio > 3 then
              FChecks[3].Status := ST_ODD;
          Inc(FCheckCount);
        end;
    end;
  for I := FCheckCount to 3 do
    begin
      FChecks[I].Name_ := '';
      FChecks[I].Text_ := '';
      FChecks[I].Status := ST_PASS;
    end;
end;


function TFigureForm.MoneyCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FFigs[I].Kind = KIND_MONEY then
          Inc(Result);
end;

function TFigureForm.RatioCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FFigs[I].Kind = KIND_RATIO then
          Inc(Result);
end;

function TFigureForm.BadCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCheckCount - 1 do
      if FChecks[I].Status <> ST_PASS then
          Inc(Result);
end;

function TFigureForm.VisibleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if (not FOnlyMoney) or (FFigs[I].Kind = KIND_MONEY) then
          Inc(Result);
end;

function TFigureForm.FigAt_(Row: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  Seen := 0;
  for I := 0 to FCount - 1 do
    begin
      if (not FOnlyMoney) or (FFigs[I].Kind = KIND_MONEY) then
        begin
          if Seen = Row then
              Exit(I);
          Inc(Seen);
        end;
    end;
end;

procedure TFigureForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;

  SetCard_(FFigsCap, FFigsVal, FFigsSub, '数字', '—', '句子里抠出的带单位数字', C_ACCENT);
  SetCard_(FMoneyCap, FMoneyVal, FMoneySub, '金额', '—', '万元 / 亿元 / 元', C_GREEN);
  SetCard_(FRatioCap, FRatioVal, FRatioSub, '比例', '—', '% / 个百分点 / 成', C_AMBER);
  SetCard_(FBadCap, FBadVal, FBadSub, '对不上', '—', '算术或口径有问题', C_RED);

  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 38;
  FGrid.ColWidths[1] := 228;
  FGrid.ColWidths[2] := 96;
  FGrid.ColWidths[3] := 70;
  FGrid.ColWidths[4] := 216;
  FGrid.ColWidths[5] := 86;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未抽取）';
  FFilterButton.Caption := '只看金额';

  FMemo.Lines.Clear;
  FMemo.Lines.Add('尚未核对。');
  SetStatus('就绪：右下角是四项核对结论');
  RefreshKpis;
  UpdateSummary;
end;

procedure TFigureForm.SetStatus(const Text_: string);
begin
  if FStatusLabel = nil then
      Exit;
  FStatusFull := Text_;
  if FStatusLabel.Width > 60 then
      FStatusLabel.Caption := Fit_(FStatusLabel.Canvas, Text_, FStatusLabel.Width - 4)
  else
      FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TFigureForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..5] of string = ('#', '指标', '数字', '单位', '归一', '维度');
var
  PB: TPaintBox;
  I, L, R, Th: Integer;
begin
  if not (Sender is TPaintBox) then
      Exit;
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 10;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_MUTED;
  Th := PB.Canvas.TextHeight('归');
  for I := 0 to 5 do
    begin
      if FGrid <> nil then
        begin
          L := FGrid.CellRect(I, 0).Left;
          if I = 5 then
              R := PB.Width
          else
              R := FGrid.CellRect(I + 1, 0).Left;
        end
      else
        begin
          L := 0;
          R := PB.Width;
        end;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TFigureForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Idx: Integer;
  P: TFig;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  Idx := FigAt_(ARow);
  if Idx < 0 then
      Exit;
  P := FFigs[Idx];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('归');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := P.Metric;
      end;
    2:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := P.Token;
      end;
    3:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := P.Unit_;
      end;
    4:
      begin
        G.Canvas.Font.Color := C_ACCENT;
        S := P.Norm;
      end;
    5:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := KindName_(P.Kind);
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  G.Canvas.TextRect(Rect, Rect.Left + 6,
    Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
    Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TFigureForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  Idx: Integer;
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any pass. }
  if not FReady then
      Exit;
  Idx := FigAt_(Row);
  if Idx < 0 then
      Exit;
  FSelRow := Row;
  SetStatus('原句：' + FLines[FFigs[Idx].Line]);
  FGrid.Invalidate;
end;

procedure TFigureForm.RefreshKpis;
begin
  SetCard_(FFigsCap, FFigsVal, FFigsSub, '数字', IntToStr(FCount),
    '句子里抠出的带单位数字', C_ACCENT);
  SetCard_(FMoneyCap, FMoneyVal, FMoneySub, '金额', IntToStr(MoneyCount_),
    '万元 / 亿元 / 元', C_GREEN);
  SetCard_(FRatioCap, FRatioVal, FRatioSub, '比例', IntToStr(RatioCount_),
    '% / 个百分点 / 成', C_AMBER);
  SetCard_(FBadCap, FBadVal, FBadSub, '对不上', IntToStr(BadCount_),
    '算术或口径有问题', C_RED);
end;

procedure TFigureForm.FillGrid;
var
  I, Row: Integer;
begin
  Row := 0;
  FGrid.RowCount := Max(1, VisibleCount);
  for I := 0 to FCount - 1 do
    begin
      if FOnlyMoney and (FFigs[I].Kind <> KIND_MONEY) then
          Continue;
      if Row >= FGrid.RowCount then
          Break;
      FGrid.Cells[0, Row] := IntToStr(Row + 1);
      FGrid.Cells[1, Row] := FFigs[I].Metric;
      FGrid.Cells[2, Row] := FFigs[I].Token;
      FGrid.Cells[3, Row] := FFigs[I].Unit_;
      FGrid.Cells[4, Row] := FFigs[I].Norm;
      FGrid.Cells[5, Row] := KindName_(FFigs[I].Kind);
      Inc(Row);
    end;
  FSelRow := 0;
  FGrid.Invalidate;
end;

procedure TFigureForm.FillMemo;
var
  I: Integer;
  Mark: string;
begin
  if FMemo = nil then
      Exit;
  FMemo.Lines.BeginUpdate;
  try
    FMemo.Lines.Clear;
    for I := 0 to FCheckCount - 1 do
      begin
        case FChecks[I].Status of
          ST_PASS: Mark := '[通过] ';
          ST_MISS: Mark := '[对不上] ';
        else
          Mark := '[可疑] ';
        end;
        FMemo.Lines.Add(Format('%d. %s%s', [I + 1, Mark, FChecks[I].Name_]));
        FMemo.Lines.Add(FChecks[I].Text_);
        FMemo.Lines.Add('');
      end;
    if FCheckCount = 0 then
        FMemo.Lines.Add('尚未核对。');
  finally
    FMemo.Lines.EndUpdate;
  end;
end;

procedure TFigureForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  FSummaryLabel.Caption := Format(
    '数字 %d · 金额 %d · 比例 %d · 有问题的核对 %d/4 · %s · 用时 %d ms',
    [FCount, MoneyCount_, RatioCount_, BadCount_,
     IfThenStr(FOnlyMoney, '只看金额', '全部'), FMs]);
end;

{ One place where the clock runs, so the button and the self-test report the same
  number. }
function TFigureForm.Measure_: Integer;
var
  T64: QWord;
begin
  T64 := GetTickCount64;
  LoadLines;
  Result := Extract_;
  RunChecks;
  FMs := Integer(GetTickCount64 - T64);
end;

procedure TFigureForm.DoRunClick(Sender: TObject);
begin
  SetStatus('扫描数字、认单位、归一…');
  Measure_;
  RefreshKpis;
  FillGrid;
  FillMemo;
  UpdateSummary;
  SetStatus(Format('抽取 %d 个数字，四项核对完成，用时 %d ms', [FCount, FMs]));
end;

procedure TFigureForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先抽取再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,指标,数字原文,单位,归一值,维度,原句');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s","%s","%s","%s","%s","%s"',
          [I + 1, FFigs[I].Metric, FFigs[I].Token, FFigs[I].Unit_,
           FFigs[I].Norm, KindName_(FFigs[I].Kind), FLines[FFigs[I].Line]]));
    L.Add(Format('合计,"%d 个数字","%d 项对不上","","","",""',
      [FCount, BadCount_]));
    FLastCsv := ExeSideFile('figures.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TFigureForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：抽取 + 核对 + 导出');
end;

procedure TFigureForm.DoFilterClick(Sender: TObject);
begin
  FOnlyMoney := not FOnlyMoney;
  FFilterButton.Caption := IfThenStr(FOnlyMoney, '看全部', '只看金额');
  if FCount = 0 then
      Exit;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('%s：%d 行', [IfThenStr(FOnlyMoney, '只看金额', '全部'), VisibleCount]));
end;

procedure TFigureForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TFigureForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender)
  else if (Key = Ord('F')) and (ssCtrl in Shift) then
      DoFilterClick(Sender);
end;

procedure TFigureForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TFigureForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TFigureForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest, Avail, TableW: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiFigs = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiFigs;
  Cards[1] := FKpiMoney;
  Cards[2] := FKpiRatio;
  Cards[3] := FKpiBad;
  Gap := 14;
  CardW := (ClientWidth - 40 - Gap * 3) div 4;
  if CardW < 180 then
      CardW := 180;
  for I := 0 to 3 do
    begin
      if Cards[I] = nil then
          Continue;
      Cards[I].Left := 20 + I * (CardW + Gap);
      Cards[I].Width := CardW;
    end;

  { The original split the 1200 wide band 762 : 424 with a 14 gap. }
  Avail := ClientWidth - 40;
  if Avail < 700 then
      Avail := 700;
  TableW := (Avail - Gap) * 762 div 1186;
  if TableW < 420 then
      TableW := 420;
  if FCard <> nil then
    begin
      FCard.Left := 20;
      FCard.Width := TableW;
      FCard.Height := ClientHeight - 200 - 56;
      if FCard.Height < 220 then
          FCard.Height := 220;
    end;
  if FCheckCard <> nil then
    begin
      FCheckCard.Left := 20 + TableW + Gap;
      FCheckCard.Width := Avail - TableW - Gap;
      if FCheckCard.Width < 260 then
          FCheckCard.Width := 260;
      FCheckCard.Height := ClientHeight - 200 - 56;
      if FCheckCard.Height < 220 then
          FCheckCard.Height := 220;
    end;

  if (FCard <> nil) and (FGrid <> nil) then
    begin
      FGrid.Left := 14;
      FGrid.Top := 54;
      FGrid.Width := FCard.ClientWidth - 28;
      if FGrid.Width < 320 then
          FGrid.Width := 320;
      FGrid.Height := FCard.ClientHeight - 66;
      if FGrid.Height < 120 then
          FGrid.Height := 120;
      FGrid.ColWidths[0] := 38;
      FGrid.ColWidths[2] := 96;
      FGrid.ColWidths[3] := 70;
      FGrid.ColWidths[5] := 86;
      Rest := FGrid.ClientWidth - 6 - 38 - 96 - 70 - 86;
      if Rest < 260 then
          Rest := 260;
      { 指标 240 : 归一 216 }
      FGrid.ColWidths[1] := Rest * 240 div 456;
      FGrid.ColWidths[4] := Rest - FGrid.ColWidths[1];
      if FHead <> nil then
        begin
          FHead.Left := 14;
          FHead.Width := FGrid.Width;
          FHead.Invalidate;
        end;
    end;

  if (FCheckCard <> nil) and (FMemo <> nil) then
    begin
      FMemo.Left := 14;
      FMemo.Top := 42;
      FMemo.Width := FCheckCard.ClientWidth - 28;
      if FMemo.Width < 200 then
          FMemo.Width := 200;
      FMemo.Height := FCheckCard.ClientHeight - 56;
      if FMemo.Height < 100 then
          FMemo.Height := 100;
    end;

  if (FHeader <> nil) and (FCloseButton <> nil) then
      FCloseButton.Left := ClientWidth - 20 - FCloseButton.Width;
  if (FSubTitle <> nil) and (FCloseButton <> nil) then
    begin
      FSubTitle.Width := FCloseButton.Left - FSubTitle.Left - 12;
      if FSubTitle.Width < 240 then
          FSubTitle.Width := 240;
      if FSubTitle.Canvas.TextWidth(FSubFull) > FSubTitle.Width then
          FSubTitle.Caption := Fit_(FSubTitle.Canvas, FSubFull, FSubTitle.Width)
      else
          FSubTitle.Caption := FSubFull;
    end;
  if FSummaryLabel <> nil then
    begin
      FSummaryLabel.Top := ClientHeight - 50;
      FSummaryLabel.Width := ClientWidth - 40;
    end;
  if FStatusLabel <> nil then
    begin
      FStatusLabel.Left := 20;
      FStatusLabel.Width := ClientWidth - 40;
      FStatusLabel.Top := ClientHeight - 28;
    end;
  { The hint hides itself when the filter button already reaches it. }
  if (FHintLabel <> nil) and (FFilterButton <> nil) then
      FHintLabel.Visible := FHintLabel.Left > FFilterButton.Left + FFilterButton.Width + 12;
end;

function TFigureForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, Visible: Integer;
  HasWan, HasCheng, Wired: Boolean;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'no external data');
    Measure_;
    Checks.Check('lines', FLineCount = 12, Format('n=%d', [FLineCount]));
    Checks.Check('figures', FCount >= 18, Format('n=%d', [FCount]));
    Checks.Check('money', MoneyCount_ >= 7, Format('n=%d', [MoneyCount_]));
    Checks.Check('ratio', RatioCount_ >= 6, Format('n=%d', [RatioCount_]));

    { 1,234.5 万元 must land on exactly 12,345,000 元. }
    HasWan := False;
    for I := 0 to FCount - 1 do
        if (FFigs[I].Unit_ = U_WAN_YUAN) and (Abs(FFigs[I].Value - 1234.5) < 0.001) then
            HasWan := Abs(FFigs[I].Base - 12345000) < 1;
    Checks.Check('wan-normalise', HasWan, '1,234.5 万元 = 12,345,000 元');

    { 三成 is a ratio with no Arabic digit at all. }
    HasCheng := False;
    for I := 0 to FCount - 1 do
        if (FFigs[I].Unit_ = U_CHENG) and (Abs(FFigs[I].Base - 30) < 0.01) then
            HasCheng := True;
    Checks.Check('cheng', HasCheng, '三成 = 30.00%');

    Checks.Check('checks', FCheckCount = 4, Format('n=%d', [FCheckCount]));
    Checks.Check('sum-miss', FChecks[0].Status = ST_MISS, FChecks[0].Text_);
    Checks.Check('fee-share', FChecks[1].Status = ST_PASS, FChecks[1].Text_);
    Checks.Check('paid-ratio', FChecks[2].Status = ST_PASS, FChecks[2].Text_);
    Checks.Check('price-odd', FChecks[3].Status = ST_ODD, FChecks[3].Text_);
    Checks.Check('bad-count', BadCount_ = 2, Format('n=%d', [BadCount_]));

    Measure_;
    Checks.Check('stable', FCount >= 18, Format('n=%d', [FCount]));

    FOnlyMoney := True;
    Visible := VisibleCount;
    FillGrid;
    Checks.Check('filter', (Visible > 0) and (Visible < FCount),
      Format('visible=%d of %d', [Visible, FCount]));
    FOnlyMoney := False;
    FillGrid;

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FCount + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    FillMemo;
    Checks.Check('grid-rows', FGrid.RowCount = FCount,
      Format('rows=%d', [FGrid.RowCount]));
    Checks.Check('memo', FMemo.Lines.Count >= 8,
      Format('lines=%d', [FMemo.Lines.Count]));
    UpdateSummary;
    Checks.Check('summary', Pos('有问题的核对', FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    { A duplicated OnClick line in the .lfm once left 全流程 with no handler and
      只看金额 running 全流程 instead.  Check both the code pointers and the
      behaviour: clear the CSV, fire 全流程, expect a fresh file. }
    Wired := Assigned(FAllButton.OnClick) and Assigned(FFilterButton.OnClick) and
      (TMethod(FAllButton.OnClick).Code <> TMethod(FFilterButton.OnClick).Code);
    DeleteFile(FLastCsv);
    if Assigned(FAllButton.OnClick) then
        FAllButton.OnClick(FAllButton);
    Checks.Check('buttons', Wired and FileExists(FLastCsv),
      Format('distinct=%d csv=%s', [Ord(Wired), IfThenStr(FileExists(FLastCsv),
        'yes', 'no')]));
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TFigureForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 1;
  FGrid.Invalidate;
  DoFilterClick(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('FIGURES=%d VISIBLE=%d MONEY=%d RATIO=%d BAD=%d',
      [FCount, VisibleCount, MoneyCount_, RatioCount_, BadCount_]));
    L.Add(Format('FILTER=%d CAPTION=%s', [Ord(FOnlyMoney), FFilterButton.Caption]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    L.Add(Format('GRID w=%d clientw=%d colsum=%d', [FGrid.Width, FGrid.ClientWidth,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4] + FGrid.ColWidths[5]]));
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TFigureForm.RunResize: Integer;
var
  L: TStringList;
begin
  DoRunClick(nil);
  Show;
  Application.ProcessMessages;
  ClientWidth := 980;
  ClientHeight := 620;
  Application.ProcessMessages;
  DoFormResize(Self);
  Application.ProcessMessages;
  L := TStringList.Create;
  try
    L.Add(Format('CW=%d CH=%d', [ClientWidth, ClientHeight]));
    L.Add(Format('grid=%dx%d colsum=%d', [FGrid.Width, FGrid.Height,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4] + FGrid.ColWidths[5]]));
    L.Add(Format('card=%d check=%d sum=%d (client %d)', [FCard.Width,
      FCheckCard.Width, FCard.Width + 14 + FCheckCard.Width, ClientWidth - 40]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TFigureForm.Execute;
var
  Fails: Integer;
  L: TStringList;
  ShotArg: string;
begin
  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      Fails := RunSelfTest;
      Application.ProcessMessages;
      if not SaveFormPng(Self, ExeSideFile('screen.png')) then
          Inc(Fails);
      L := TStringList.Create;
      try
        L.Text := FReport;
        L.Add(Format('figures=%d money=%d ratio=%d bad=%d ms=%d',
          [FCount, MoneyCount_, RatioCount_, BadCount_, FMs]));
        L.Add(Format('TOTAL_FAIL=%d', [Fails]));
        L.Add(IfThenStr(Fails = 0, 'result=PASS', 'result=FAIL'));
        SaveUtf8Text(ExeSideFile('selftest.txt'), L.Text);
      finally
        L.Free;
      end;
      Halt(0);
    end;

  if HasArg('--clicks') then
    begin
      RunClicks;
      Halt(0);
    end;

  if HasArg('--resize') then
    begin
      RunResize;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      DoRunClick(nil);
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('shot.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  DoRunClick(nil);
  SetStatus('就绪：右边四项里，两项过、一项差、一项口径可疑');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TFigureForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
