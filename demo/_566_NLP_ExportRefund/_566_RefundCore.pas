{
  _566_RefundCore.pas - export tax refund filing review desk with a closed NLP loop,
  Lazarus/FPC port of _566_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw filing text -> issue class + risk tier +
  root cause + review group -> labelled data -> keyword baseline -> trained model ->
  fixed test metrics -> low confidence review queue -> reviewer feedback on the dev
  split -> retrain -> delta.  The classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training rows, and every
  percentage is measured on the same fixed 18 row test split.

  Domain shape (same engine as _547.._565, other business):
    * six issue classes (备案单证缺失/报关单异常/发票异常/收汇异常/业务逻辑不符/备案通过)
      and six groups (备案组/退税审核/发票组/收汇组/风险组/通过组);
    * six root causes (单证缺失/报关数据/发票数据/收汇数据/业务逻辑/无异常);
    * 72 filings BB-56601..BB-56672, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases;
    * the tier uses the ordinary 紧急/高/中/低 scale, and the reply prefix 【优先核查】
      keys on 高 (36 rows), as in the source;
    * the detail card labels the class 疑点类型 and the group 审核组;
    * KpiCount = 4, exactly as the source screen.

  Baseline quality: 83% (15/18).  The business-chain branch owns the bare word 收汇,
  so 报关单发票收汇一致 and 出口退税备案通过 are pulled into 业务逻辑不符 although both
  labels say 备案通过; and 收汇金额少于报关金额 hits 报关金额 before 收汇金额.  The port
  keeps the chain order and pins 83% instead of quietly reordering the rules.

  Rule order: RuleIntent_ tests 备案单证缺失 -> 报关单异常 -> 发票异常 -> 收汇异常 ->
  业务逻辑不符 -> 备案通过, with 备案通过 as the fallback.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
}
unit _566_RefundCore;

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math;

type
  TStrArray = array of string;

{ CSV field splitter, quoted-field aware.  Declared ahead of the desk class so
  the form can verify its own export without duplicating the quoting rules. }
function SplitCsv_(const Line: string): TStrArray;

type
  TRefundTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TRefundKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TRefundColumn = record
    Title: string;
    Width: Double;
  end;

  TRefundBar = record
    Label_: string;
    Value: Integer;
    MaxValue: Integer;
  end;

  { Per class token table.  A sorted TStringList plus a parallel integer array
    keeps this dependency free; the corpus is tiny so linear/binary lookup cost
    is irrelevant and we avoid pulling Generics.Collections into the demo. }
  { Ordered string set with plain byte comparison.

    This exists because the LCL linked build of this demo cannot use
    TStringList.IndexOf / Add on a dictionary list at all: every comparison goes
    through the locale collation helper and raises EOSError "invalid handle"
    (OS code 6) inside the GUI process, while the very same code runs fine in a
    console probe.  Plain byte equality is what the algorithm needs anyway (all
    tokens are already lower cased and CJK has no case), so the collation layer
    is removed instead of being worked around per call site. }
  TStrSet = class
  private
    FItems: array of string;
    FCount: Integer;
  public
    procedure Clear_;
    function IndexOf_(const S: string): Integer;
    function Add_(const S: string): Integer;
    property Count: Integer read FCount;
    function Item_(const I: Integer): string;
  end;

  { Per class token table: a string set plus a parallel count array.  The corpus
    is tiny, so a linear lookup is faster than any hash and stays allocation
    free after warm up. }
  TClassStat = class
  private
    FKeys: TStrSet;
    FVals: array of Integer;
    FTotal: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add_(const Token: string);
    function CountOf_(const Token: string): Integer;
    property Total: Integer read FTotal;
  end;

  TNBModel = class
  private
    FLabels: TStrSet;
    FStats: array of TClassStat;
    FDocCounts: array of Integer;
    FPriors: array of Double;
    FVocab: TStrSet;
    procedure Clear_;
  public
    constructor Create;
    destructor Destroy; override;
    { Train on labelled documents.  Calling it again fully retrains, which is
      what the active learning step relies on. }
    procedure Train(const Docs, Labels: array of string);
    function Predict(const Text_: string; out Confidence: Double): string;
    function ClassCount_: Integer;
    function VocabCount_: Integer;
  end;

  { The closed-loop desk: owns the 72 complaints, the three naive Bayes models,
    the fixed splits, the review queue and the export.  Everything the form
    paints is read back through the getters below, so the screen cannot show a
    number the engine did not measure. }
  TRefundDesk = class
  private
    FTickets: array of TRefundTicket;
    FTrainIdx: array of Integer;
    FDevIdx: array of Integer;
    FTestIdx: array of Integer;
    FActiveIdx: array of Integer;
    FVisible: array of Integer;
    FIntentModel: TNBModel;
    FUrgencyModel: TNBModel;
    FRootModel: TNBModel;
    FBaseIntentPct: Double;
    FBaseJointPct: Double;
    FInitIntentPct: Double;
    FInitUrgencyPct: Double;
    FInitRootPct: Double;
    FInitJointPct: Double;
    FCurIntentPct: Double;
    FCurUrgencyPct: Double;
    FCurRootPct: Double;
    FCurJointPct: Double;
    FErrorRows: array of Integer;
    FLogText: string;
    FCurText: string;
    FCurIntent: string;
    FCurUrgency: string;
    FCurRoot: string;
    FCurTeam: string;
    FCurConfidence: Double;
    FActiveApplied: Boolean;
    FQuick: string;
    FFilterText: string;
    FReady: Boolean;
    FError_: string;
    FDataFile: string;
    procedure ClearModels_;
    procedure Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
    procedure BuildSplits_;
    procedure TrainBase_;
    procedure TrainCurrent_;
    function TrainIndexes_: TArray<Integer>;
    procedure EvalRules_;
    procedure EvalInitial_;
    procedure EvalCurrent_;
    procedure BuildErrorRows_;
    procedure SetDefaultInput_;
    procedure AppendLog_(const Line: string);
    function ActivePos_(const TicketIndex: Integer): Integer;
    function Classify_(const T: string; out AConf: Double;
      out AUrgency, ARoot, ATeam: string): string;
    function PredictOfRow_(const Row: Integer): string;
    function ConfOfRow_(const Row: Integer): Double;
    function LabelOfRow_(const Row: Integer): string;
    function RowIsWrong_(const Row: Integer): Boolean;
    procedure ApplyFilter_;
  public
    constructor Create;
    destructor Destroy; override;
    procedure LoadDefault;
    procedure LoadFile(const FileName: string);
    procedure ProcessInput(const Text_: string);
    procedure Run_;
    procedure ApplyActiveLearning;
    procedure ResetModel;
    procedure TrainNow;
    function SetQuick_(const Quick: string): Integer;
    function Title: string;
    function Headline: string;
    function Footnote: string;
    function InfoText_: string;
    function ShortName: string;
    function FileFilter: string;
    function InputSample: string;
    function KpiCount: Integer;
    function Kpi(const Index: Integer): TRefundKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TRefundColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TRefundBar;
    function ItemNameOf_(const Index: Integer): string;
    function ItemTotal_: Integer;
    function RowCount: Integer;
    function TotalCount_: Integer;
    function Cell(const Row, Col: Integer): string;
    function Detail(const Row: Integer): string;
    function ExportCsv(const FileName: string; out Message_: string): Boolean;
    function Report: string;
    function Ready_: Boolean;
    function Error_: string;
    function DataFile_: string;
    function SampleCount_: Integer;
    function TrainCount_: Integer;
    function DevCount_: Integer;
    function TestCount_: Integer;
    function ActiveCount_: Integer;
    function BaselinePct_: Double;
    function InitialPct_: Double;
    function CurrentPct_: Double;
    function CurrentJointPct_: Double;
    function DeltaPct_: Double;
    function ErrorCount_: Integer;
    function ErrorIdOf_(const Index: Integer): string;
    function MissCount_: Integer;
    function TrainingLog_: string;
    function CurrentResultText_: string;
    function RuleTextOf_(const Row: Integer): string;
    function IdOfRow_(const Row: Integer): string;
    function RowOfId_(const AId: string): Integer;
    property CurText: string read FCurText;
    property CurIntent: string read FCurIntent;
    property CurUrgency: string read FCurUrgency;
    property CurRoot: string read FCurRoot;
    property CurTeam: string read FCurTeam;
    property CurConfidence: Double read FCurConfidence;
  end;

const
  C_INTENT_COUNT = 6;
  { The six filing-issue classes, in the order the source IntentList audits them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '备案单证缺失', '报关单异常', '发票异常', '收汇异常', '业务逻辑不符', '备案通过');
  { Six root causes, one per guard branch, with 无异常 for the consistent case. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '单证缺失', '报关数据', '发票数据', '收汇数据', '业务逻辑', '无异常');

implementation

{ ---------------------------------------------------------------- utilities }

function ContainsText_(const S, Sub: string): Boolean;
begin
  { Byte level search is UTF-8 safe: a multi byte sequence can never match a
    partial sequence of another character. }
  Result := Pos(Sub, S) > 0;
end;

function IsCjkW_(const C: WideChar): Boolean;
begin
  Result := Ord(C) >= 19968;
end;

function IsAlphaNumW_(const C: WideChar): Boolean;
begin
  Result := ((C >= 'a') and (C <= 'z')) or ((C >= 'A') and (C <= 'Z')) or
    ((C >= '0') and (C <= '9')) or IsCjkW_(C);
end;

function LowerW_(const C: WideChar): WideChar;
begin
  if (C >= 'A') and (C <= 'Z') then
      Result := WideChar(Ord(C) + 32)
  else
      Result := C;
end;

{ Character bigrams over the cleaned segments, exactly as the Delphi unit does. }
function Tokenize_(const S: string): TStrArray;
var
  W, Seg, Clean: UnicodeString;
  I, K: Integer;
begin
  Result := nil;
  W := UTF8Decode(S);
  Seg := '';
  for I := 1 to Length(W) + 1 do
    begin
      if (I <= Length(W)) and IsAlphaNumW_(W[I]) then
          Seg := Seg + W[I]
      else if Seg <> '' then
        begin
          Clean := '';
          for K := 1 to Length(Seg) do
              if IsAlphaNumW_(Seg[K]) then
                  Clean := Clean + LowerW_(Seg[K]);
          if Length(Clean) > 1 then
            for K := 1 to Length(Clean) - 1 do
              begin
                SetLength(Result, Length(Result) + 1);
                Result[High(Result)] := string(UTF8Encode(Copy(Clean, K, 2)));
              end;
          Seg := '';
        end;
    end;
end;

function Pct_(const V: Double): string;
begin
  Result := FormatFloat('0', V) + '%';
end;

function YesNo_(const B: Boolean): string;
begin
  if B then
      Result := 'yes'
  else
      Result := 'no';
end;

{ -------------------------------------------------------- small text helpers }

{ Length in bytes of the UTF-8 character starting at P.  Cutting a CJK string by
  byte count yields an invalid sequence and the grid then paints debris, so every
  truncation in this demo goes through characters, not bytes. }
function U8Len_(const S: string; const P: Integer): Integer;
var
  B: Byte;
begin
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4
  else
      Result := 1;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

function ShortText_(const S: string; const MaxLen: Integer): string;
var
  I, N, Cut: Integer;
begin
  N := 0;
  Cut := 0;
  I := 1;
  while I <= Length(S) do
    begin
      Inc(N);
      if N > MaxLen then
        begin
          Cut := I;
          Break;
        end;
      I := I + U8Len_(S, I);
    end;
  if Cut > 0 then
      Result := Copy(S, 1, Cut - 1) + '…'
  else
      Result := S;
end;

function IfThenStr_(const B: Boolean; const ATrue, AFalse: string): string;
begin
  if B then
      Result := ATrue
  else
      Result := AFalse;
end;

function EscapeCsv_(const S: string): string;
begin
  if (Pos(',', S) > 0) or (Pos('"', S) > 0) or (Pos(#13, S) > 0) or
    (Pos(#10, S) > 0) then
      Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"'
  else
      Result := S;
end;

function SplitCsv_(const Line: string): TStrArray;
var
  I: Integer;
  C: Char;
  Cur: string;
  InQuote: Boolean;
begin
  Result := nil;
  Cur := '';
  InQuote := False;
  I := 1;
  while I <= Length(Line) do
    begin
      C := Line[I];
      if InQuote then
        begin
          if C = '"' then
            begin
              if (I < Length(Line)) and (Line[I + 1] = '"') then
                begin
                  Cur := Cur + '"';
                  Inc(I);
                end
              else
                  InQuote := False;
            end
          else
              Cur := Cur + C;
        end
      else if C = '"' then
          InQuote := True
      else if C = ',' then
        begin
          SetLength(Result, Length(Result) + 1);
          Result[High(Result)] := Cur;
          Cur := '';
        end
      else
          Cur := Cur + C;
      Inc(I);
    end;
  SetLength(Result, Length(Result) + 1);
  Result[High(Result)] := Cur;
end;

{ ------------------------------------------------------------- domain helpers }

const
  { The 12 phrases we highlight on a filing: missing-document words, customs words,
    invoice words, foreign-exchange words, business-chain words, and 单证齐全. }
  KEY_PHRASES: array[0..11] of string = (
    '备案单证缺失', '缺少', '报关单异常', '报关金额', '发票异常', '发票金额',
    '虚开', '收汇异常', '收汇金额', '外汇', '业务逻辑', '单证齐全');

function Explain_(const Text_: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(KEY_PHRASES) do
      if ContainsText_(Text_, KEY_PHRASES[I]) then
        begin
          if Result <> '' then
              Result := Result + '、';
          Result := Result + KEY_PHRASES[I];
        end;
  if Result = '' then
      Result := '未命中强关键词，按整体语义判断';
end;

{ Keyword baseline: name, quantity, price, origin, missing documents, then the clean
  case as both the last branch and the fallback.  The chain is deliberately crude:
  装箱单 lives in the quantity branch, so 未提供装箱单 comes out 数量不符 although the
  label says 单证缺失, and that miss is the point of the demo. }
{ Keyword baseline: missing documents, then customs data, then invoices, then foreign
  exchange, then the business chain, and 备案通过 as both the last branch and the
  fallback.  The chain is deliberately crude: 收汇 alone belongs to the business-chain
  branch, so the two clean test rows that mention it are lost. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '单证缺失') or ContainsText_(Text_, '未备案') or ContainsText_(Text_, '无报关单') or ContainsText_(Text_, '无发票') or ContainsText_(Text_, '无合同') or ContainsText_(Text_, '补正') then
      Result := '备案单证缺失'
  else if ContainsText_(Text_, '报关单异常') or ContainsText_(Text_, '报关金额') or ContainsText_(Text_, '报关单金额') or ContainsText_(Text_, '币制') or ContainsText_(Text_, '出口日期') or ContainsText_(Text_, '报关数据') or ContainsText_(Text_, '与发票不符') then
      Result := '报关单异常'
  else if ContainsText_(Text_, '发票异常') or ContainsText_(Text_, '发票金额') or ContainsText_(Text_, '虚开') or ContainsText_(Text_, '发票品名') or ContainsText_(Text_, '开票方') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '红冲') then
      Result := '发票异常'
  else if ContainsText_(Text_, '收汇异常') or ContainsText_(Text_, '收汇金额') or ContainsText_(Text_, '付款方') or ContainsText_(Text_, '外汇') or ContainsText_(Text_, '逾期') or ContainsText_(Text_, '收汇凭证') or ContainsText_(Text_, '无法说明') then
      Result := '收汇异常'
  else if ContainsText_(Text_, '业务逻辑') or ContainsText_(Text_, '采购') or ContainsText_(Text_, '出口') or ContainsText_(Text_, '收汇') or ContainsText_(Text_, '链路') or ContainsText_(Text_, '不成立') or ContainsText_(Text_, '倒挂') then
      Result := '业务逻辑不符'
  else if ContainsText_(Text_, '备案通过') or ContainsText_(Text_, '单证齐全') or ContainsText_(Text_, '数据一致') or ContainsText_(Text_, '收汇正常') or ContainsText_(Text_, '逻辑一致') or ContainsText_(Text_, '无异常') then
      Result := '备案通过'
  else
      Result := '备案通过';
end;

function RuleUrgency_(const Text_: string): string;
begin
  if ContainsText_(Text_, '今天') or ContainsText_(Text_, '立刻') or
    ContainsText_(Text_, '马上') or ContainsText_(Text_, '紧急') then
      Result := '紧急'
  else if ContainsText_(Text_, '24小时') or ContainsText_(Text_, '影响') or
    ContainsText_(Text_, '着急') then
      Result := '高'
  else if ContainsText_(Text_, '本周') or ContainsText_(Text_, '尽快') then
      Result := '中'
  else
      Result := '低';
end;



{ Root-cause guard: the same chain read as a cause.  Name -> 申报品名, quantity ->
  申报数量, price -> 申报价格, origin -> 原产地, missing documents -> 单证缺失, and the
  consistent case -> 无异常.  This is the one desk in the family whose clean branch is
  tested LAST, so 无异常 sits at the end of ROOT_NAMES. }
{ Root-cause guard: the same chain read as a cause.  Missing documents -> 单证缺失,
  customs -> 报关数据, invoice -> 发票数据, foreign exchange -> 收汇数据, business chain
  -> 业务逻辑, and the consistent case -> 无异常.  Because 收汇 sits in the business
  chain, a clean filing that mentions it carries a 业务逻辑 root cause - source
  behaviour, kept as is. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '单证缺失') or ContainsText_(Text_, '未备案') or ContainsText_(Text_, '无报关单') or ContainsText_(Text_, '无发票') or ContainsText_(Text_, '无合同') or ContainsText_(Text_, '补正') then
      Result := '单证缺失'
  else if ContainsText_(Text_, '报关单异常') or ContainsText_(Text_, '报关金额') or ContainsText_(Text_, '报关单金额') or ContainsText_(Text_, '币制') or ContainsText_(Text_, '出口日期') or ContainsText_(Text_, '报关数据') or ContainsText_(Text_, '与发票不符') then
      Result := '报关数据'
  else if ContainsText_(Text_, '发票异常') or ContainsText_(Text_, '发票金额') or ContainsText_(Text_, '虚开') or ContainsText_(Text_, '发票品名') or ContainsText_(Text_, '开票方') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '红冲') then
      Result := '发票数据'
  else if ContainsText_(Text_, '收汇异常') or ContainsText_(Text_, '收汇金额') or ContainsText_(Text_, '付款方') or ContainsText_(Text_, '外汇') or ContainsText_(Text_, '逾期') or ContainsText_(Text_, '收汇凭证') or ContainsText_(Text_, '无法说明') then
      Result := '收汇数据'
  else if ContainsText_(Text_, '业务逻辑') or ContainsText_(Text_, '采购') or ContainsText_(Text_, '出口') or ContainsText_(Text_, '收汇') or ContainsText_(Text_, '链路') or ContainsText_(Text_, '不成立') or ContainsText_(Text_, '倒挂') then
      Result := '业务逻辑'
  else if ContainsText_(Text_, '备案通过') or ContainsText_(Text_, '单证齐全') or ContainsText_(Text_, '数据一致') or ContainsText_(Text_, '收汇正常') or ContainsText_(Text_, '逻辑一致') or ContainsText_(Text_, '无异常') then
      Result := '无异常'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline: pass-through to the guard with 无异常 as the fallback. }
{ Root cause baseline: pass-through to the guard with 无异常 as the fallback. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then Result := '无异常';
end;

{ Guard variant: Found = False lets the trained model fill the gap instead. }
function GuardUrgency_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '今天') or ContainsText_(Text_, '立刻') or
    ContainsText_(Text_, '马上') or ContainsText_(Text_, '紧急') then
      Result := '紧急'
  else if ContainsText_(Text_, '24小时') or ContainsText_(Text_, '影响') or
    ContainsText_(Text_, '着急') then
      Result := '高'
  else if ContainsText_(Text_, '本周') or ContainsText_(Text_, '尽快') then
      Result := '中'
  else
    begin
      Found := False;
      Result := '';
    end;
end;


{ Routing table: one desk per difference class, in the source wording, and the
  consistent case goes straight to 放行组. }
{ Routing table: one desk per issue class, in the source wording.  Customs issues go
  to 退税审核, everything else to its own group, and the clean case to 通过组. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '备案单证缺失' then Result := '备案组'
  else if Intent = '报关单异常' then Result := '退税审核'
  else if Intent = '发票异常' then Result := '发票组'
  else if Intent = '收汇异常' then Result := '收汇组'
  else if Intent = '业务逻辑不符' then Result := '风险组'
  else if Intent = '备案通过' then Result := '通过组'
  else Result := '通过组';
end;

{ Suggested reply per class, copied from the source wording.  This desk is the one
  member whose prefix keys on 高 instead of 紧急: the source writes
  if Urgency = '高' then Result := '【优先查验】', so the 36 高 rows carry the tag. }
{ Suggested reply per class, copied from the source wording.  The prefix keys on 高
  and is 【优先核查】, the same tier the urgent preset filters on. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '备案单证缺失' then
      Result := '一次性告知补正清单，缺少报关单、发票、合同或运输单据的暂缓备案。'
  else if Intent = '报关单异常' then
      Result := '核对报关单、发票和物流数据，金额、币制或日期不符的转疑点核查。'
  else if Intent = '发票异常' then
      Result := '核验发票真伪、金额、品名和开票方，异常发票转疑点处理。'
  else if Intent = '收汇异常' then
      Result := '核对收汇金额、付款方和期限，无法说明的转外汇疑点核查。'
  else if Intent = '业务逻辑不符' then
      Result := '核对采购、出口和收汇链路，业务逻辑不成立的转风险核查。'
  else if Intent = '备案通过' then
      Result := '单证、报关、发票、收汇和业务逻辑一致后通过备案；留存影像。'
  else
      Result := '单证、报关、发票、收汇和业务逻辑一致后通过备案；留存影像。';
  if Urgency = '高' then
      Result := '【优先核查】' + Result;
end;

{ ------------------------------------------------------------------- TStrSet }

procedure TStrSet.Clear_;
begin
  FItems := nil;
  FCount := 0;
end;

function TStrSet.IndexOf_(const S: string): Integer;
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do
      if FItems[I] = S then
          Exit(I);
  Result := -1;
end;

function TStrSet.Add_(const S: string): Integer;
begin
  Result := IndexOf_(S);
  if Result >= 0 then
      Exit;
  if FCount >= Length(FItems) then
      SetLength(FItems, FCount + 32);
  FItems[FCount] := S;
  Result := FCount;
  Inc(FCount);
end;

function TStrSet.Item_(const I: Integer): string;
begin
  if (I < 0) or (I >= FCount) then
      Result := ''
  else
      Result := FItems[I];
end;

{ --------------------------------------------------------------- TClassStat }

constructor TClassStat.Create;
begin
  inherited Create;
  FKeys := TStrSet.Create;
  FTotal := 0;
end;

destructor TClassStat.Destroy;
begin
  FKeys.Free;
  inherited Destroy;
end;

procedure TClassStat.Add_(const Token: string);
var
  Idx: Integer;
begin
  Inc(FTotal);
  Idx := FKeys.Add_(Token);
  if Idx >= Length(FVals) then
    begin
      SetLength(FVals, Idx + 32);
      FVals[Idx] := 0;
    end;
  Inc(FVals[Idx]);
end;

function TClassStat.CountOf_(const Token: string): Integer;
var
  Idx: Integer;
begin
  Idx := FKeys.IndexOf_(Token);
  if (Idx < 0) or (Idx >= Length(FVals)) then
      Result := 0
  else
      Result := FVals[Idx];
end;

{ ----------------------------------------------------------------- TNBModel }

constructor TNBModel.Create;
begin
  inherited Create;
  FLabels := TStrSet.Create;
  FVocab := TStrSet.Create;
end;

destructor TNBModel.Destroy;
begin
  Clear_;
  FVocab.Free;
  FLabels.Free;
  inherited Destroy;
end;

procedure TNBModel.Clear_;
var
  I: Integer;
begin
  for I := 0 to High(FStats) do
      FStats[I].Free;
  FStats := nil;
  FDocCounts := nil;
  FPriors := nil;
  FLabels.Clear_;
  FVocab.Clear_;
end;

function TNBModel.ClassCount_: Integer;
begin
  Result := FLabels.Count;
end;

function TNBModel.VocabCount_: Integer;
begin
  Result := FVocab.Count;
end;

procedure TNBModel.Train(const Docs, Labels: array of string);
var
  I, C, Idx, K: Integer;
  Tokens: TStrArray;
begin
  Clear_;
  if Length(Docs) = 0 then
      Exit;

  for I := 0 to High(Docs) do
      FLabels.Add_(Labels[I]);
  C := FLabels.Count;
  SetLength(FStats, C);
  SetLength(FDocCounts, C);
  SetLength(FPriors, C);
  for I := 0 to C - 1 do
    begin
      FStats[I] := TClassStat.Create;
      FDocCounts[I] := 0;
      FPriors[I] := 0;
    end;

  for I := 0 to High(Docs) do
    begin
      Idx := FLabels.IndexOf_(Labels[I]);
      if Idx < 0 then
          Continue;
      Inc(FDocCounts[Idx]);
      Tokens := Tokenize_(Docs[I]);
      for K := 0 to High(Tokens) do
        begin
          FVocab.Add_(Tokens[K]); { set semantics: first sighting wins }
          FStats[Idx].Add_(Tokens[K]);
        end;
    end;

  for I := 0 to C - 1 do
    begin
      FPriors[I] := (FDocCounts[I] + 1) / (Length(Docs) + C);
      if FPriors[I] <= 0 then
          FPriors[I] := 0.0001;
    end;
end;

function TNBModel.Predict(const Text_: string; out Confidence: Double): string;
var
  I, C, K, BestIdx, N, Cnt: Integer;
  Tokens: TStrArray;
  Scores: array of Double;
  Score, Best, Sum, Denom: Double;
begin
  Result := '';
  Confidence := 0;
  C := FLabels.Count;
  if C = 0 then
      Exit;
  Tokens := Tokenize_(Text_);
  N := FVocab.Count;
  if N < 1 then
      N := 1;
  SetLength(Scores, C);
  for I := 0 to C - 1 do
    begin
      Score := Ln(FPriors[I]);
      Denom := FStats[I].Total + 0.5 * N;
      for K := 0 to High(Tokens) do
        begin
          Cnt := FStats[I].CountOf_(Tokens[K]);
          Score := Score + Ln((Cnt + 0.5) / Denom);
        end;
      Scores[I] := Score;
    end;
  BestIdx := 0;
  Best := Scores[0];
  for I := 1 to C - 1 do
      if Scores[I] > Best then
        begin
          Best := Scores[I];
          BestIdx := I;
        end;
  Sum := 0;
  for I := 0 to C - 1 do
      Sum := Sum + Exp(Scores[I] - Best);
  if Sum > 0 then
      Confidence := 1 / Sum;
  Result := FLabels.Item_(BestIdx);
  if Result = '' then
      Result := FLabels.Item_(0);
end;

{ ----------------------------------------------------------------- TRefundDesk }

constructor TRefundDesk.Create;
begin
  inherited Create;
  FIntentModel := nil;
  FUrgencyModel := nil;
  FRootModel := nil;
  FLogText := '';
  FQuick := '';
  FFilterText := '';
  FReady := False;
  LoadDefault;
end;

destructor TRefundDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TRefundDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TRefundDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
begin
  SetLength(FTickets, Length(FTickets) + 1);
  with FTickets[High(FTickets)] do
    begin
      Id := AId;
      Text_ := AText;
      Intent := AIntent;
      Urgency := AUrgency;
      RootCause := ARoot;
      Split := ASplit;
      Team := ''; { filled by TeamFor_ once the rules are in place }
    end;
end;

function TRefundDesk.Title: string;
begin
  Result := '出口退税备案单证审核闭环台';
end;

function TRefundDesk.Headline: string;
begin
  Result := '从一套出口退税备案资料，到自动审核、补正、标注、训练、评测和主动学习回灌，单证/报关/发票/收汇问题在同一屏里看得见。';
end;

function TRefundDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TRefundDesk.ShortName: string;
begin
  Result := 'exportrefund';
end;

function TRefundDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TRefundDesk.InputSample: string;
begin
  Result := '出口退税备案缺少报关单';
end;

function TRefundDesk.InfoText_: string;
begin
  Result := '适用场景：出口企业、退税代理、税务审核和风险核查。左侧审核一套备案资料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TRefundDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TRefundDesk.Error_: string;
begin
  Result := FError_;
end;

function TRefundDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TRefundDesk.Classify_(const T: string; out AConf: Double;
  out AUrgency, ARoot, ATeam: string): string;
var
  UConf, RConf: Double;
  Found: Boolean;
begin
  Result := FIntentModel.Predict(T, AConf);
  AUrgency := GuardUrgency_(T, Found);
  if not Found then
      AUrgency := FUrgencyModel.Predict(T, UConf);
  ARoot := GuardRoot_(T, Found);
  if not Found then
      ARoot := FRootModel.Predict(T, RConf);
  ATeam := TeamFor_(Result);
end;

procedure TRefundDesk.ProcessInput(const Text_: string);
begin
  if Trim(Text_) = '' then
    begin
      if Length(FTestIdx) > 0 then
          FCurText := FTickets[FTestIdx[0]].Text_
      else
          FCurText := InputSample;
    end
  else
      FCurText := Trim(Text_);
  FCurIntent := Classify_(FCurText, FCurConfidence, FCurUrgency, FCurRoot, FCurTeam);
end;

procedure TRefundDesk.SetDefaultInput_;
begin
  ProcessInput('出口退税备案缺少报关单');
end;

procedure TRefundDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled filings: six classes, twelve each, seven train /
    two dev / three test per class.  The test rows are adversarial on
    purpose: a missing document that also names 装箱单, or a clean set whose
    origin certificate matches the label - the baseline has to lose on those rows
    instead of being flattered by easy cases. }

  Add_('BB-56601', '出口退税备案缺少报关单', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56602', '备案资料缺少出口发票', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56603', '未提供出口合同', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56604', '缺少运输单据', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56605', '备案单证不完整', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56606', '无委托报关协议', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56607', '缺少收汇凭证', '备案单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56608', '备案单证基本齐全，但缺运输单据', '备案单证缺失', '中', '单证缺失', 'dev');
  Add_('BB-56609', '有报关单，但缺合同', '备案单证缺失', '中', '单证缺失', 'dev');
  Add_('BB-56610', '出口退税备案缺少报关单', '备案单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56611', '备案资料缺少出口发票', '备案单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56612', '缺少运输单据', '备案单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56613', '报关单金额与发票不一致', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56614', '报关单币制与合同不符', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56615', '出口日期早于采购日期', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56616', '报关单数量与发票不符', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56617', '报关单商品编码与发票不一致', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56618', '报关单出口方与合同不符', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56619', '报关单金额明显偏低', '报关单异常', '高', '报关数据', 'train');
  Add_('BB-56620', '备案单证齐全，但报关金额比发票少三成，按报关单异常处理', '报关单异常', '高', '报关数据', 'dev');
  Add_('BB-56621', '报关日期与发票日期矛盾', '报关单异常', '高', '报关数据', 'dev');
  Add_('BB-56622', '备案单证齐全，但报关金额比发票少了三成', '报关单异常', '高', '报关数据', 'test');
  Add_('BB-56623', '报关单币制与合同不符', '报关单异常', '高', '报关数据', 'test');
  Add_('BB-56624', '出口日期异常', '报关单异常', '高', '报关数据', 'test');
  Add_('BB-56625', '出口发票金额与报关单不符', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56626', '发票品名与报关品名不一致', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56627', '开票方与出口方不一致', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56628', '发票已作废仍用于备案', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56629', '红冲发票未说明原因', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56630', '发票税率适用错误', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56631', '发票号码重复使用', '发票异常', '高', '发票数据', 'train');
  Add_('BB-56632', '备案齐全，但发票金额与报关单不符', '发票异常', '高', '发票数据', 'dev');
  Add_('BB-56633', '发票品名与报关品名不一致', '发票异常', '高', '发票数据', 'dev');
  Add_('BB-56634', '出口发票金额与报关单不符', '发票异常', '高', '发票数据', 'test');
  Add_('BB-56635', '开票方与出口方不一致', '发票异常', '高', '发票数据', 'test');
  Add_('BB-56636', '发票已作废', '发票异常', '高', '发票数据', 'test');
  Add_('BB-56637', '收汇金额少于报关金额', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56638', '付款方与合同买方不一致', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56639', '收汇逾期未申报', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56640', '收汇凭证与银行流水不符', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56641', '收汇来自第三方，无法说明', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56642', '收汇币制与合同不符', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56643', '收汇金额明显偏低', '收汇异常', '高', '收汇数据', 'train');
  Add_('BB-56644', '备案齐全，但收汇金额少于报关金额', '收汇异常', '高', '收汇数据', 'dev');
  Add_('BB-56645', '付款方与合同买方不一致', '收汇异常', '高', '收汇数据', 'dev');
  Add_('BB-56646', '收汇金额少于报关金额', '收汇异常', '高', '收汇数据', 'test');
  Add_('BB-56647', '付款方与合同不一致', '收汇异常', '高', '收汇数据', 'test');
  Add_('BB-56648', '收汇逾期', '收汇异常', '高', '收汇数据', 'test');
  Add_('BB-56649', '采购金额高于出口金额，业务倒挂', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56650', '出口货物早于采购入库', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56651', '收汇方与出口方无关联', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56652', '出口数量大于采购数量', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56653', '运输路线与出口国不符', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56654', '委托加工业务缺少加工合同', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56655', '采购发票与出口品名不符', '业务逻辑不符', '中', '业务逻辑', 'train');
  Add_('BB-56656', '单证齐全，但采购金额高于出口金额', '业务逻辑不符', '中', '业务逻辑', 'dev');
  Add_('BB-56657', '出口早于采购', '业务逻辑不符', '中', '业务逻辑', 'dev');
  Add_('BB-56658', '采购金额高于出口金额，业务倒挂', '业务逻辑不符', '中', '业务逻辑', 'test');
  Add_('BB-56659', '出口数量大于采购数量', '业务逻辑不符', '中', '业务逻辑', 'test');
  Add_('BB-56660', '收汇方与出口方无关联', '业务逻辑不符', '中', '业务逻辑', 'test');
  Add_('BB-56661', '备案单证齐全，数据一致', '备案通过', '低', '无异常', 'train');
  Add_('BB-56662', '报关单发票收汇一致', '备案通过', '低', '无异常', 'train');
  Add_('BB-56663', '出口退税备案审核通过', '备案通过', '低', '无异常', 'train');
  Add_('BB-56664', '采购出口收汇链路完整', '备案通过', '低', '无异常', 'train');
  Add_('BB-56665', '单证齐全，业务逻辑成立', '备案通过', '低', '无异常', 'train');
  Add_('BB-56666', '备案资料完整，无异常', '备案通过', '低', '无异常', 'train');
  Add_('BB-56667', '报关发票收汇数据相符', '备案通过', '低', '无异常', 'train');
  Add_('BB-56668', '备案通过，但有一项非关键附件待补', '备案通过', '低', '无异常', 'dev');
  Add_('BB-56669', '数据一致，已通过', '备案通过', '低', '无异常', 'dev');
  Add_('BB-56670', '备案单证齐全，数据一致', '备案通过', '低', '无异常', 'test');
  Add_('BB-56671', '报关单发票收汇一致', '备案通过', '低', '无异常', 'test');
  Add_('BB-56672', '出口退税备案通过', '备案通过', '低', '无异常', 'test');
  BuildSplits_;
  TrainBase_;
  EvalRules_;
  SetDefaultInput_;
  AppendLog_('初版模型：42 条训练样本，字符二元组 + 朴素贝叶斯');
  AppendLog_('基线规则：关键词首匹配，测试集意图准确率 ' + Pct_(FBaseIntentPct));
  AppendLog_('初版模型：测试集意图准确率 ' + Pct_(FInitIntentPct));
  FReady := True;
  ApplyFilter_;
end;

function TRefundDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TRefundDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TRefundTicket;
begin
  FFilterText := Trim(FFilterText);
  Tokens := TStringList.Create;
  try
    Tokens.Delimiter := ' ';
    Tokens.StrictDelimiter := False;
    Tokens.DelimitedText := LowerCase(FFilterText);
    SetLength(FVisible, 0);
    for I := 0 to High(FTickets) do
      begin
        P := FTickets[I];
        Hit := True;
        if FQuick = 'test' then
            Hit := (P.Split <> 'train') and (P.Split <> 'dev')
        else if FQuick = 'dev' then
            Hit := P.Split = 'dev'
        else if FQuick = 'train' then
            Hit := P.Split = 'train'
        else if FQuick = 'active' then
            Hit := ActivePos_(I) >= 0
        else if FQuick = 'error' then
            Hit := (P.Split <> 'train') and (P.Split <> 'dev') and RowIsWrong_(I)
        else if FQuick = 'urgent' then
            { The preset is the 高 tier of the four (紧急/高/中/低), twelve rows.  The reply
              prefix keys off 紧急 instead, so the twelve 紧急 rows are a separate,
              narrower pile - the button shows the wider dispatch queue. }
            Hit := P.Urgency = '高';
        if not Hit then
            Continue;
        Hay := LowerCase(P.Id + ' ' + P.Text_ + ' ' + P.Intent + ' ' + P.Urgency +
          ' ' + P.RootCause + ' ' + P.Team + ' ' + LabelOfRow_(I));
        N := 0;
        for K := 0 to Tokens.Count - 1 do
          begin
            if Trim(Tokens[K]) = '' then
                Continue;
            Inc(N);
            if Pos(Tokens[K], Hay) = 0 then
              begin
                Hit := False;
                Break;
              end;
          end;
        if (N = 0) and (FQuick = '') then
            Hit := True;
        if Hit then
          begin
            SetLength(FVisible, Length(FVisible) + 1);
            FVisible[High(FVisible)] := I;
          end;
      end;
  finally
    Tokens.Free;
  end;
end;

procedure TRefundDesk.BuildSplits_;
var
  I: Integer;
begin
  FTrainIdx := nil;
  FDevIdx := nil;
  FTestIdx := nil;
  FActiveIdx := nil;
  for I := 0 to High(FTickets) do
    begin
      FTickets[I].Team := TeamFor_(FTickets[I].Intent);
      if FTickets[I].Split = 'train' then
        begin
          SetLength(FTrainIdx, Length(FTrainIdx) + 1);
          FTrainIdx[High(FTrainIdx)] := I;
        end
      else if FTickets[I].Split = 'dev' then
        begin
          SetLength(FDevIdx, Length(FDevIdx) + 1);
          FDevIdx[High(FDevIdx)] := I;
        end
      else
        begin
          SetLength(FTestIdx, Length(FTestIdx) + 1);
          FTestIdx[High(FTestIdx)] := I;
        end;
    end;
end;

function TRefundDesk.TrainIndexes_: TArray<Integer>;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(FTrainIdx));
  for I := 0 to High(FTrainIdx) do
      Result[I] := FTrainIdx[I];
  for I := 0 to High(FActiveIdx) do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FActiveIdx[I];
    end;
end;

procedure TRefundDesk.TrainCurrent_;
var
  Idx: TArray<Integer>;
  I, P: Integer;
  Docs, Labels: TStrArray;
  C: Integer;
begin
  Idx := TrainIndexes_;
  C := Length(Idx);
  SetLength(Docs, C);
  SetLength(Labels, C);
  for I := 0 to C - 1 do
    begin
      P := Idx[I];
      Docs[I] := FTickets[P].Text_;
      Labels[I] := FTickets[P].Intent;
    end;
  FIntentModel.Train(Docs, Labels);
  for I := 0 to C - 1 do
      Labels[I] := FTickets[Idx[I]].Urgency;
  FUrgencyModel.Train(Docs, Labels);
  for I := 0 to C - 1 do
      Labels[I] := FTickets[Idx[I]].RootCause;
  FRootModel.Train(Docs, Labels);
end;

procedure TRefundDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TRefundDesk.EvalRules_;
var
  I, P, Correct, Joint: Integer;
  Ti, Tu, Tr: string;
begin
  Correct := 0;
  Joint := 0;
  for I := 0 to High(FTestIdx) do
    begin
      P := FTestIdx[I];
      Ti := RuleIntent_(FTickets[P].Text_);
      Tu := RuleUrgency_(FTickets[P].Text_);
      Tr := RuleRoot_(FTickets[P].Text_);
      if Ti = FTickets[P].Intent then
          Inc(Correct);
      if (Ti = FTickets[P].Intent) and (Tu = FTickets[P].Urgency) and
        (Tr = FTickets[P].RootCause) then
          Inc(Joint);
    end;
  if Length(FTestIdx) = 0 then
      Exit;
  FBaseIntentPct := Correct / Length(FTestIdx) * 100;
  FBaseJointPct := Joint / Length(FTestIdx) * 100;
end;

procedure TRefundDesk.EvalInitial_;
var
  I, P, C, U, R, J: Integer;
  Conf: Double;
  Ui, Ri, Ti: string;
begin
  C := 0;
  U := 0;
  R := 0;
  J := 0;
  for I := 0 to High(FTestIdx) do
    begin
      P := FTestIdx[I];
      Ti := Classify_(FTickets[P].Text_, Conf, Ui, Ri, FCurTeam);
      if Ti = FTickets[P].Intent then
          Inc(C);
      if Ui = FTickets[P].Urgency then
          Inc(U);
      if Ri = FTickets[P].RootCause then
          Inc(R);
      if (Ti = FTickets[P].Intent) and (Ui = FTickets[P].Urgency) and
        (Ri = FTickets[P].RootCause) then
          Inc(J);
    end;
  if Length(FTestIdx) = 0 then
      Exit;
  FInitIntentPct := C / Length(FTestIdx) * 100;
  FInitUrgencyPct := U / Length(FTestIdx) * 100;
  FInitRootPct := R / Length(FTestIdx) * 100;
  FInitJointPct := J / Length(FTestIdx) * 100;
end;

procedure TRefundDesk.EvalCurrent_;
var
  I, P, C, U, R, J: Integer;
  Conf: Double;
  Ui, Ri, Ti: string;
begin
  C := 0;
  U := 0;
  R := 0;
  J := 0;
  for I := 0 to High(FTestIdx) do
    begin
      P := FTestIdx[I];
      Ti := Classify_(FTickets[P].Text_, Conf, Ui, Ri, FCurTeam);
      if Ti = FTickets[P].Intent then
          Inc(C);
      if Ui = FTickets[P].Urgency then
          Inc(U);
      if Ri = FTickets[P].RootCause then
          Inc(R);
      if (Ti = FTickets[P].Intent) and (Ui = FTickets[P].Urgency) and
        (Ri = FTickets[P].RootCause) then
          Inc(J);
    end;
  if Length(FTestIdx) = 0 then
      Exit;
  FCurIntentPct := C / Length(FTestIdx) * 100;
  FCurUrgencyPct := U / Length(FTestIdx) * 100;
  FCurRootPct := R / Length(FTestIdx) * 100;
  FCurJointPct := J / Length(FTestIdx) * 100;
  BuildErrorRows_;
end;

{ Review queue: wrong rows first, then by ascending confidence, capped at six. }
procedure TRefundDesk.BuildErrorRows_;
var
  I, J, Tmp: Integer;
  A, B: Double;
  WrongA, WrongB: Boolean;
begin
  SetLength(FErrorRows, Length(FTestIdx));
  for I := 0 to High(FTestIdx) do
      FErrorRows[I] := I;
  for I := 0 to High(FErrorRows) - 1 do
    for J := I + 1 to High(FErrorRows) do
      begin
        A := ConfOfRow_(FErrorRows[I]);
        B := ConfOfRow_(FErrorRows[J]);
        WrongA := PredictOfRow_(FErrorRows[I]) <> FTickets[FTestIdx[FErrorRows[I]]].Intent;
        WrongB := PredictOfRow_(FErrorRows[J]) <> FTickets[FTestIdx[FErrorRows[J]]].Intent;
        if (WrongB and not WrongA) or ((WrongA = WrongB) and (B < A)) then
          begin
            Tmp := FErrorRows[I];
            FErrorRows[I] := FErrorRows[J];
            FErrorRows[J] := Tmp;
          end;
      end;
  if Length(FErrorRows) > 6 then
      SetLength(FErrorRows, 6);
end;

procedure TRefundDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TRefundDesk.Run_;
begin
  TrainCurrent_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  { One press has to tell the whole loop story, so the review round belongs to
    the run instead of a separate hidden step. }
  ApplyActiveLearning;
  ApplyFilter_;
end;

procedure TRefundDesk.ApplyActiveLearning;
var
  I, Before: Integer;
begin
  if FActiveApplied then
      Exit;
  if Length(FDevIdx) = 0 then
      Exit;
  Before := TrainCount_;
  { Human review is simulated: every validation ticket is re-labelled by a
    reviewer and fed back into the training set.  In production this is a
    review queue, not an automatic step - the UI says so. }
  SetLength(FActiveIdx, Length(FDevIdx));
  for I := 0 to High(FDevIdx) do
      FActiveIdx[I] := FDevIdx[I];
  FActiveApplied := True;
  TrainCurrent_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  AppendLog_(Format('主动学习：%d 条验证样本完成人工复核并回灌训练集',
    [Length(FActiveIdx)]));
  AppendLog_(Format('重训完成：训练样本 %d -> %d，测试集意图准确率 %s -> %s',
    [Before, TrainCount_, Pct_(FInitIntentPct), Pct_(FCurIntentPct)]));
  AppendLog_(Format('三字段全对率 %s；当前错误样本 %d 条进入下一轮复核',
    [Pct_(FCurJointPct), ErrorCount_]));
end;

procedure TRefundDesk.ResetModel;
begin
  FActiveIdx := nil;
  FActiveApplied := False;
  FLogText := '';
  TrainBase_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  AppendLog_('已重置为初版模型：只使用 42 条训练样本');
  AppendLog_('测试集意图准确率 ' + Pct_(FInitIntentPct));
  ApplyFilter_;
end;

procedure TRefundDesk.TrainNow;
begin
  TrainCurrent_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  AppendLog_(Format('重新训练完成：训练样本 %d，测试集意图准确率 %s',
    [TrainCount_, Pct_(FCurIntentPct)]));
  ApplyFilter_;
end;

{ ------------------------------------------------------------------ accessors }

function TRefundDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TRefundDesk.LabelOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FTickets)) then
      Exit('');
  if ActivePos_(Row) >= 0 then
      Result := '已回灌'
  else if FTickets[Row].Split = 'train' then
      Result := '训练'
  else if FTickets[Row].Split = 'dev' then
      Result := '验证'
  else
      Result := '测试';
end;

function TRefundDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TRefundDesk.ConfOfRow_(const Row: Integer): Double;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := 0;
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Classify_(FTickets[Row].Text_, Conf, U, R, T);
  Result := Conf;
end;

function TRefundDesk.RowIsWrong_(const Row: Integer): Boolean;
var
  UConf, RConf: Double;
  U, R: string;
  Found: Boolean;
begin
  Result := False;
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  if PredictOfRow_(Row) <> FTickets[Row].Intent then
      Exit(True);
  Found := False;
  U := GuardUrgency_(FTickets[Row].Text_, Found);
  if not Found then
      U := FUrgencyModel.Predict(FTickets[Row].Text_, UConf);
  if U <> FTickets[Row].Urgency then
      Exit(True);
  Found := False;
  R := GuardRoot_(FTickets[Row].Text_, Found);
  if not Found then
      R := FRootModel.Predict(FTickets[Row].Text_, RConf);
  if R <> FTickets[Row].RootCause then
      Exit(True);
end;

function TRefundDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TRefundDesk.Kpi(const Index: Integer): TRefundKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '标注样本';
        Result.Value := IntToStr(SampleCount_) + ' 条';
        Result.Detail := '训练 / 验证 / 测试';
      end;
    1:
      begin
        Result.Caption := '数据切分';
        Result.Value := IntToStr(TrainCount_) + ' / ' + IntToStr(DevCount_) +
          ' / ' + IntToStr(TestCount_);
        Result.Detail := '训练 / 验证 / 测试';
      end;
    2:
      begin
        Result.Caption := '疑点类型准确率';
        Result.Value := FormatFloat('0', FCurIntentPct) + '%';
        Result.Detail := '初版 ' + FormatFloat('0', FInitIntentPct) + '%';
      end;
    3:
      begin
        Result.Caption := '主动回灌';
        Result.Value := IntToStr(ActiveCount_) + ' 条';
        Result.Detail := '验证样本转人工确认';
      end;
  end;
end;

function TRefundDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TRefundDesk.Column(const Index: Integer): TRefundColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '备案资料文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '疑点类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TRefundDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TRefundDesk.Bar(const Index: Integer): TRefundBar;
var
  I: Integer;
begin
  Result.Label_ := '';
  Result.Value := 0;
  Result.MaxValue := 12;
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Exit;
  Result.Label_ := INTENT_NAMES[Index];
  for I := 0 to High(FTickets) do
      if FTickets[I].Intent = INTENT_NAMES[Index] then
          Inc(Result.Value);
end;

function TRefundDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TRefundDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TRefundDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TRefundDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TRefundDesk.Cell(const Row, Col: Integer): string;
var
  P: TRefundTicket;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  P := FTickets[FVisible[Row]];
  case Col of
    0: Result := P.Id;
    1: Result := ShortText_(P.Text_, 22);
    2: Result := P.Intent;
    3: Result := P.Urgency;
    4: Result := P.RootCause;
    5: Result := LabelOfRow_(FVisible[Row]);
  end;
end;

  { Exactly the seven lines the Delphi source prints -- the richer block that
    552 carries (model verdict + closure slot) does not exist in this source, so
    the port does not invent it.  The source prints the raw split tag here and
    SampleLabel_ has no counterpart in this unit, so LabelOfRow_ fills the line. }
function TRefundDesk.Detail(const Row: Integer): string;
var
  H: TRefundTicket;
begin
  Result := '';
  { Row is the visible row index, as every other public accessor takes it, so
    the ticket is looked up through the filter map -- not straight into FTickets,
    which would silently show another dispute under an active filter. }
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  H := FTickets[FVisible[Row]];
  Result := '【样本】' + H.Id + ' · ' + LabelOfRow_(FVisible[Row]) + sLineBreak +
    '文本：' + H.Text_ + sLineBreak +
    '疑点类型：' + H.Intent + sLineBreak +
    '风险等级：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '审核组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TRefundDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
var
  L: TStringList;
  I, J, P: Integer;
  Line_: string;
  Conf: Double;
  Ti, Ui, Ri, Tm: string;
begin
  Result := False;
  Message_ := '';
  L := TStringList.Create;
  try
    L.Add('编号,备案资料文本,疑点类型,风险等级,根因,审核组,状态,模型判定,置信度,是否正确');
    for I := 0 to High(FTickets) do
      begin
        P := I;
        Ti := Classify_(FTickets[P].Text_, Conf, Ui, Ri, Tm);
        Line_ := EscapeCsv_(FTickets[P].Id) + ',' +
          EscapeCsv_(FTickets[P].Text_) + ',' +
          EscapeCsv_(FTickets[P].Intent) + ',' +
          EscapeCsv_(FTickets[P].Urgency) + ',' +
          EscapeCsv_(FTickets[P].RootCause) + ',' +
          EscapeCsv_(FTickets[P].Team) + ',' +
          EscapeCsv_(LabelOfRow_(P)) + ',' +
          EscapeCsv_(Ti) + ',' +
          Pct_(Conf * 100) + ',' +
          IfThenStr_(Ti = FTickets[P].Intent, 'yes', 'no');
        L.Add(Line_);
      end;
    L.SaveToFile(FileName);
    Result := True;
    Message_ := Format('已导出 %d 套备案资料到 %s', [Length(FTickets), FileName]);
  except
    on E: Exception do
      begin
        Result := False;
        Message_ := E.Message;
      end;
  end;
  L.Free;
  J := 0;
  Inc(J);
end;

function TRefundDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=export_tax_refund' + sLineBreak +
    'samples=' + IntToStr(SampleCount_) + sLineBreak +
    'split=' + IntToStr(Length(FTrainIdx)) + '/' + IntToStr(Length(FDevIdx)) + '/' +
    IntToStr(Length(FTestIdx)) + sLineBreak +
    'active=' + IntToStr(ActiveCount_) + sLineBreak +
    'baseline_intent=' + Pct_(FBaseIntentPct) + sLineBreak +
    'baseline_joint=' + Pct_(FBaseJointPct) + sLineBreak +
    'initial_intent=' + Pct_(FInitIntentPct) + sLineBreak +
    'initial_urgency=' + Pct_(FInitUrgencyPct) + sLineBreak +
    'initial_root=' + Pct_(FInitRootPct) + sLineBreak +
    'initial_joint=' + Pct_(FInitJointPct) + sLineBreak +
    'current_intent=' + Pct_(FCurIntentPct) + sLineBreak +
    'current_urgency=' + Pct_(FCurUrgencyPct) + sLineBreak +
    'current_root=' + Pct_(FCurRootPct) + sLineBreak +
    'current_joint=' + Pct_(FCurJointPct) + sLineBreak +
    'errors=' + IntToStr(ErrorCount_) + sLineBreak +
    'miss=' + IntToStr(MissCount_) + sLineBreak +
    'vocab_intent=' + IntToStr(FIntentModel.VocabCount_) + sLineBreak +
    'classes_intent=' + IntToStr(FIntentModel.ClassCount_) + sLineBreak +
    'query=' + FCurText + sLineBreak +
    'query_intent=' + FCurIntent + sLineBreak +
    'query_urgency=' + FCurUrgency + sLineBreak +
    'query_root=' + FCurRoot + sLineBreak +
    'query_team=' + FCurTeam + sLineBreak;
  Result := Result + 'log:' + sLineBreak + FLogText + sLineBreak;
  Result := Result + 'summary:' + sLineBreak + '  退税备案审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TRefundDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动审核结果】' + sLineBreak +
    '疑点类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '风险等级：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 审核组：' + FCurTeam +
    sLineBreak + sLineBreak +
    '【判定依据】' + sLineBreak +
    '命中短语：' + Explain_(FCurText) + sLineBreak + sLineBreak +
    '【建议回复】' + sLineBreak +
    Reply_(FCurIntent, FCurUrgency) + sLineBreak + sLineBreak +
    '【闭环动作】' + sLineBreak +
    '1. 低置信度样本进入人工复核队列；' + sLineBreak +
    '2. 复核标签回灌训练集，重新训练；' + sLineBreak +
    '3. 用固定测试集比较初版与当前模型，避免"感觉变好了"。';
end;

function TRefundDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TRefundDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TRefundDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TRefundDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TRefundDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TRefundDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TRefundDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TRefundDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TRefundDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TRefundDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TRefundDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TRefundDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TRefundDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TRefundDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TRefundDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TRefundDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TRefundDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,备案资料文本,疑点类型,风险等级,根因,划分. }
procedure TRefundDesk.LoadFile(const FileName: string);
var
  L: TStringList;
  I, N: Integer;
  F: TStrArray;
begin
  FError_ := '';
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(FileName);
    except
      on E: Exception do
        begin
          FError_ := E.Message;
          FReady := False;
          Exit;
        end;
    end;
    SetLength(FTickets, 0);
    N := 0;
    for I := 0 to L.Count - 1 do
      begin
        if Trim(L[I]) = '' then
            Continue;
        if (N = 0) and (Pos('编号', L[I]) > 0) then
          begin
            Inc(N);
            Continue;
          end;
        F := SplitCsv_(L[I]);
        if Length(F) < 6 then
            Continue;
        Add_(Trim(F[0]), Trim(F[1]), Trim(F[2]), Trim(F[3]), Trim(F[4]),
          LowerCase(Trim(F[5])));
        Inc(N);
      end;
    FDataFile := FileName;
    if Length(FTickets) = 0 then
      begin
        FError_ := 'no rows in ' + FileName;
        FReady := False;
        Exit;
      end;
    FLogText := '';
    FActiveApplied := False;
    FActiveIdx := nil;
    BuildSplits_;
    TrainBase_;
    EvalRules_;
    SetDefaultInput_;
    AppendLog_(Format('已载入 %s：%d 套备案资料', [ExtractFileName(FileName),
      Length(FTickets)]));
    AppendLog_('基线规则：关键词首匹配，测试集意图准确率 ' + Pct_(FBaseIntentPct));
    AppendLog_('初版模型：测试集意图准确率 ' + Pct_(FInitIntentPct));
    FReady := True;
    ApplyFilter_;
  finally
    L.Free;
  end;
end;

end.