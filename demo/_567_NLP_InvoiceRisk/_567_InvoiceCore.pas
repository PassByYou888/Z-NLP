{
  _567_InvoiceCore.pas - VAT invoice anomaly review desk with a closed NLP loop,
  Lazarus/FPC port of _567_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw invoice text -> anomaly class + risk tier
  + root cause + handling group -> labelled data -> keyword baseline -> trained model
  -> fixed test metrics -> low confidence review queue -> reviewer feedback on the dev
  split -> retrain -> delta.  The classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training rows, and every
  percentage is measured on the same fixed 18 row test split.

  Domain shape:
    * six anomaly classes (虚开嫌疑/失控发票/红冲异常/抬头税号错误/重复报销/正常发票)
      and three groups only (税务组 for 虚开嫌疑, 发票查验 for 失控发票, 费用组 for the
      other four) - fewer groups than classes is the source layout, not a typo;
    * six root causes (虚开特征/失控状态/红冲异常/抬头税号/重复报销/无异常);
    * 72 invoices BB-56701..BB-56772, 7 train / 2 dev / 3 test each;
    * 28 highlight phrases (the source table, kept verbatim including 尺寸);
    * tier scale 紧急/高/中/低 with the reply prefix 【优先核查】 keyed on 高
      (24 rows are 高, 36 are 中);
    * the detail card labels the class 异常类型 and the group 处理组;
    * KpiCount = 4.

  Baseline quality: 89% (16/18).  Two test rows are lost and both are honest losses:
  发票被列为异常凭证 matches nothing in the chain (异常凭证 is not a keyword), and
  发票查验通过，抬头税号正确 is caught by the 抬头 branch (抬头/税号) which runs
  before the clean branch.  The chain order is kept; the number is pinned at 89%.

  Rule order: RuleIntent_ tests 虚开嫌疑 -> 失控发票 -> 红冲异常 -> 抬头税号错误 ->
  重复报销 -> 正常发票, with 正常发票 as the fallback.  Note 作废 appears in both the
  失控 and the 红冲 branch, so it always reads 失控发票.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
}
unit _567_InvoiceCore;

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
  TInvTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TInvKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TInvColumn = record
    Title: string;
    Width: Double;
  end;

  TInvBar = record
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
  TInvDesk = class
  private
    FTickets: array of TInvTicket;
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
    function Kpi(const Index: Integer): TInvKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TInvColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TInvBar;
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
  { The six anomaly classes, in the order the source IntentList audits them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '虚开嫌疑', '失控发票', '红冲异常', '抬头税号错误', '重复报销', '正常发票');
  { Six root causes, one per guard branch, with 无异常 for the clean case. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '虚开特征', '失控状态', '红冲异常', '抬头税号', '重复报销', '无异常');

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
  { The 28 highlight phrases of the source table, kept verbatim: 虚开 / 失控 / 红冲 /
    抬头税号 / 重复报销 words plus the clean phrases.  The trailing 尺寸 is in the
    original list and is preserved rather than silently dropped. }
  KEY_PHRASES: array[0..27] of string = (
    '虚开嫌疑', '虚开', '无真实交易', '资金回流', '四流不一致', '失控发票',
    '失控', '作废', '走逃', '未申报', '红冲异常', '红冲',
    '红字发票', '冲销', '抬头税号错误', '抬头', '税号', '购买方',
    '名称错误', '重复报销', '重复', '已报销', '同一发票', '正常发票',
    '查验通过', '抬头正确', '税号正确', '尺寸');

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
  exchange words, and 正常发票 as both the last branch and the fallback.  Two test rows
  are lost: 异常凭证 is not a keyword anywhere, and 发票查验通过，抬头税号正确 is
  caught by the 抬头 branch before the clean branch. }
{ Keyword baseline: 虚开 -> 失控 -> 红冲 -> 抬头税号 -> 重复 -> 正常, with 正常 as
  the fallback.  作废 lives in the 失控 branch and again in the 红冲 branch, so it
  always reads 失控发票; 一致 lives in the clean branch only, after 抬头. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '虚开') or ContainsText_(Text_, '无真实交易') or ContainsText_(Text_, '资金回流') or ContainsText_(Text_, '四流不一致') or ContainsText_(Text_, '开票方异常') or ContainsText_(Text_, '空壳') or ContainsText_(Text_, '品名不符') then
      Result := '虚开嫌疑'
  else if ContainsText_(Text_, '失控') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '走逃') or ContainsText_(Text_, '未申报') or ContainsText_(Text_, '状态异常') or ContainsText_(Text_, '无法认证') or ContainsText_(Text_, '非正常户') then
      Result := '失控发票'
  else if ContainsText_(Text_, '红冲') or ContainsText_(Text_, '红字发票') or ContainsText_(Text_, '冲销') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '负数') or ContainsText_(Text_, '原蓝票') or ContainsText_(Text_, '无理由') then
      Result := '红冲异常'
  else if ContainsText_(Text_, '抬头') or ContainsText_(Text_, '税号') or ContainsText_(Text_, '购买方') or ContainsText_(Text_, '名称错误') or ContainsText_(Text_, '税号错误') or ContainsText_(Text_, '不一致') or ContainsText_(Text_, '重开') then
      Result := '抬头税号错误'
  else if ContainsText_(Text_, '重复报销') or ContainsText_(Text_, '重复') or ContainsText_(Text_, '已报销') or ContainsText_(Text_, '同一发票') or ContainsText_(Text_, '发票号码') or ContainsText_(Text_, '重复提交') or ContainsText_(Text_, '二次报销') then
      Result := '重复报销'
  else if ContainsText_(Text_, '正常发票') or ContainsText_(Text_, '查验通过') or ContainsText_(Text_, '抬头正确') or ContainsText_(Text_, '税号正确') or ContainsText_(Text_, '未报销') or ContainsText_(Text_, '真实交易') or ContainsText_(Text_, '一致') then
      Result := '正常发票'
  else
      Result := '正常发票';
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
  虚开 -> 虚开特征, 失控 -> 失控状态, 红冲 -> 红冲异常, 抬头 -> 抬头税号,
  重复 -> 重复报销, and the consistent case -> 无异常.  A filing with no hit at all
  sets Found = False, so the model supplies the root cause instead.
  }
{ Root-cause guard: the same chain read as a cause - 虚开特征 / 失控状态 / 红冲异常 /
  抬头税号 / 重复报销, and 无异常 for the clean case.  Two test rows carry no
  cause at all because 异常凭证 is not a keyword: the guard reports Found = False and
  the model supplies the root cause. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '虚开') or ContainsText_(Text_, '无真实交易') or ContainsText_(Text_, '资金回流') or ContainsText_(Text_, '四流不一致') or ContainsText_(Text_, '开票方异常') or ContainsText_(Text_, '空壳') or ContainsText_(Text_, '品名不符') then
      Result := '虚开特征'
  else if ContainsText_(Text_, '失控') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '走逃') or ContainsText_(Text_, '未申报') or ContainsText_(Text_, '状态异常') or ContainsText_(Text_, '无法认证') or ContainsText_(Text_, '非正常户') then
      Result := '失控状态'
  else if ContainsText_(Text_, '红冲') or ContainsText_(Text_, '红字发票') or ContainsText_(Text_, '冲销') or ContainsText_(Text_, '作废') or ContainsText_(Text_, '负数') or ContainsText_(Text_, '原蓝票') or ContainsText_(Text_, '无理由') then
      Result := '红冲异常'
  else if ContainsText_(Text_, '抬头') or ContainsText_(Text_, '税号') or ContainsText_(Text_, '购买方') or ContainsText_(Text_, '名称错误') or ContainsText_(Text_, '税号错误') or ContainsText_(Text_, '不一致') or ContainsText_(Text_, '重开') then
      Result := '抬头税号'
  else if ContainsText_(Text_, '重复报销') or ContainsText_(Text_, '重复') or ContainsText_(Text_, '已报销') or ContainsText_(Text_, '同一发票') or ContainsText_(Text_, '发票号码') or ContainsText_(Text_, '重复提交') or ContainsText_(Text_, '二次报销') then
      Result := '重复报销'
  else if ContainsText_(Text_, '正常发票') or ContainsText_(Text_, '查验通过') or ContainsText_(Text_, '抬头正确') or ContainsText_(Text_, '税号正确') or ContainsText_(Text_, '未报销') or ContainsText_(Text_, '真实交易') or ContainsText_(Text_, '一致') then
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
  发票查验, and everything else to 费用组 - three groups, not six. }
{ Routing table: only three groups for six classes - 虚开嫌疑 -> 税务组, 失控发票 ->
  发票查验, and the remaining four (红冲/抬头税号/重复/正常) -> 费用组.  The source
  layout is deliberately coarse; do not invent a fourth group. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '虚开嫌疑' then Result := '税务组'
  else if Intent = '失控发票' then Result := '发票查验'
  else if Intent = '红冲异常' then Result := '费用组'
  else if Intent = '抬头税号错误' then Result := '费用组'
  else if Intent = '重复报销' then Result := '费用组'
  else if Intent = '正常发票' then Result := '费用组'
  else Result := '费用组';
end;

{ Suggested reply per class, copied from the source wording.  This desk is the one
  member whose prefix keys on 高 instead of 紧急: the source writes
  if Urgency = '高' then Result := '【优先查验】', so the 36 高 rows carry the tag. }
{ Suggested reply per class, copied from the source wording.  The prefix keys on 高
  and is 【优先核查】, the same tier the urgent preset filters on. }
{ Suggested reply per class, copied from the source wording.  The prefix keys on 高
  and is 【优先核查】, the same tier the urgent preset filters on. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '虚开嫌疑' then
      Result := '转税务风控核查，核对合同、资金、货物和发票四流；不直接定性。'
  else if Intent = '失控发票' then
      Result := '核查发票状态和申报记录，失控票不得抵扣，转税务处理。'
  else if Intent = '红冲异常' then
      Result := '核对红字发票、原蓝票和业务原因，无正当理由的红冲转疑点。'
  else if Intent = '抬头税号错误' then
      Result := '退回重开，核对购买方名称、税号、地址电话和开户行。'
  else if Intent = '重复报销' then
      Result := '核对发票号码、金额和报销单，重复发票停止支付并追回。'
  else if Intent = '正常发票' then
      Result := '发票查验通过、抬头税号正确、无重复报销后正常入账。'
  else
      Result := '发票查验通过、抬头税号正确、无重复报销后正常入账。';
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

{ ----------------------------------------------------------------- TInvDesk }

constructor TInvDesk.Create;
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

destructor TInvDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TInvDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TInvDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TInvDesk.Title: string;
begin
  Result := '增值税发票异常凭证审核闭环台';
end;

function TInvDesk.Headline: string;
begin
  Result := '从一张发票，到自动审核、转风控、标注、训练、评测和主动学习回灌，虚开/失控/红冲/抬头税号问题在同一屏里看得见。';
end;

function TInvDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TInvDesk.ShortName: string;
begin
  Result := 'invoicerisk';
end;

function TInvDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TInvDesk.InputSample: string;
begin
  Result := '发票无真实交易背景，疑似虚开';
end;

function TInvDesk.InfoText_: string;
begin
  Result := '适用场景：企业财务共享、税务风控、费用报销和发票查验。左侧审核一张发票，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TInvDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TInvDesk.Error_: string;
begin
  Result := FError_;
end;

function TInvDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TInvDesk.Classify_(const T: string; out AConf: Double;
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

procedure TInvDesk.ProcessInput(const Text_: string);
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

procedure TInvDesk.SetDefaultInput_;
begin
  ProcessInput('发票无真实交易背景，疑似虚开');
end;

procedure TInvDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled invoices: six classes, twelve each, seven train /
    two dev / three test per class.  The test rows are adversarial on
    purpose: a missing document that also names 装箱单, or a clean set whose
    origin certificate matches the label - the baseline has to lose on those rows
    instead of being flattered by easy cases. }

  Add_('BB-56701', '发票无真实交易背景，疑似虚开', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56702', '资金回流至付款方', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56703', '合同货物发票资金四流不一致', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56704', '开票方为异常空壳企业', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56705', '发票品名与合同货物不符', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56706', '同一批货物重复开票', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56707', '开票金额与合同明显不符', '虚开嫌疑', '高', '虚开特征', 'train');
  Add_('BB-56708', '开票方异常，无真实交易，疑似虚开', '虚开嫌疑', '高', '虚开特征', 'dev');
  Add_('BB-56709', '资金回流，疑似虚开', '虚开嫌疑', '高', '虚开特征', 'dev');
  Add_('BB-56710', '无真实交易背景，疑似虚开', '虚开嫌疑', '高', '虚开特征', 'test');
  Add_('BB-56711', '合同货物发票四流不一致', '虚开嫌疑', '高', '虚开特征', 'test');
  Add_('BB-56712', '开票方异常', '虚开嫌疑', '高', '虚开特征', 'test');
  Add_('BB-56713', '发票状态显示失控', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56714', '开票方走逃失联', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56715', '发票作废后仍被报销', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56716', '开票方未申报，发票无法认证', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56717', '非正常户开具的发票', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56718', '发票被列为异常凭证', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56719', '开票方注销后发票仍在流转', '失控发票', '高', '失控状态', 'train');
  Add_('BB-56720', '发票要素齐全，但状态显示失控', '失控发票', '高', '失控状态', 'dev');
  Add_('BB-56721', '开票方走逃，发票失控', '失控发票', '高', '失控状态', 'dev');
  Add_('BB-56722', '发票状态显示失控', '失控发票', '高', '失控状态', 'test');
  Add_('BB-56723', '开票方走逃失联', '失控发票', '高', '失控状态', 'test');
  Add_('BB-56724', '发票被列为异常凭证', '失控发票', '高', '失控状态', 'test');
  Add_('BB-56725', '红字发票无对应原蓝票', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56726', '红冲金额超过原发票', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56727', '无业务原因的红冲', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56728', '红字发票重复冲销', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56729', '红冲后再次报销原发票', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56730', '红字发票品名与原票不符', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56731', '跨年红冲未说明原因', '红冲异常', '中', '红冲异常', 'train');
  Add_('BB-56732', '发票要素齐全，但红冲无原蓝票', '红冲异常', '中', '红冲异常', 'dev');
  Add_('BB-56733', '红冲金额超过原票', '红冲异常', '中', '红冲异常', 'dev');
  Add_('BB-56734', '红字发票无对应原蓝票', '红冲异常', '中', '红冲异常', 'test');
  Add_('BB-56735', '无业务原因的红冲', '红冲异常', '中', '红冲异常', 'test');
  Add_('BB-56736', '红冲后再次报销', '红冲异常', '中', '红冲异常', 'test');
  Add_('BB-56737', '发票抬头与税号不一致', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56738', '购买方名称写错', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56739', '税号少一位', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56740', '抬头为个人，税号为空', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56741', '发票抬头与合同主体不符', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56742', '地址电话与备案信息不一致', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56743', '开户行账号错误', '抬头税号错误', '中', '抬头税号', 'train');
  Add_('BB-56744', '发票要素齐全，但税号与抬头不一致', '抬头税号错误', '中', '抬头税号', 'dev');
  Add_('BB-56745', '抬头名称与合同不符', '抬头税号错误', '中', '抬头税号', 'dev');
  Add_('BB-56746', '发票要素齐全，但税号与抬头不一致', '抬头税号错误', '中', '抬头税号', 'test');
  Add_('BB-56747', '购买方名称写错', '抬头税号错误', '中', '抬头税号', 'test');
  Add_('BB-56748', '发票抬头与税号不一致', '抬头税号错误', '中', '抬头税号', 'test');
  Add_('BB-56749', '同一发票重复提交报销', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56750', '发票号码已在其他报销单使用', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56751', '电子发票重复打印报销', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56752', '同一金额发票重复入账', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56753', '发票已报销，再次提交', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56754', '差旅发票重复报销', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56755', '同一发票跨部门重复报销', '重复报销', '中', '重复报销', 'train');
  Add_('BB-56756', '发票要素齐全，但同一发票已报销', '重复报销', '中', '重复报销', 'dev');
  Add_('BB-56757', '发票号码重复使用', '重复报销', '中', '重复报销', 'dev');
  Add_('BB-56758', '同一发票重复提交报销', '重复报销', '中', '重复报销', 'test');
  Add_('BB-56759', '发票已报销再次提交', '重复报销', '中', '重复报销', 'test');
  Add_('BB-56760', '电子发票重复报销', '重复报销', '中', '重复报销', 'test');
  Add_('BB-56761', '发票查验通过，抬头税号正确', '正常发票', '低', '无异常', 'train');
  Add_('BB-56762', '真实交易，发票未报销', '正常发票', '低', '无异常', 'train');
  Add_('BB-56763', '发票金额与合同一致', '正常发票', '低', '无异常', 'train');
  Add_('BB-56764', '发票状态正常，可抵扣', '正常发票', '低', '无异常', 'train');
  Add_('BB-56765', '抬头税号与合同一致', '正常发票', '低', '无异常', 'train');
  Add_('BB-56766', '电子发票首次报销', '正常发票', '低', '无异常', 'train');
  Add_('BB-56767', '发票品名数量金额一致', '正常发票', '低', '无异常', 'train');
  Add_('BB-56768', '发票正常，但附件有一处非关键瑕疵', '正常发票', '低', '无异常', 'dev');
  Add_('BB-56769', '查验通过，首次报销', '正常发票', '低', '无异常', 'dev');
  Add_('BB-56770', '发票查验通过，抬头税号正确', '正常发票', '低', '无异常', 'test');
  Add_('BB-56771', '真实交易，发票未报销', '正常发票', '低', '无异常', 'test');
  Add_('BB-56772', '发票状态正常', '正常发票', '低', '无异常', 'test');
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

function TInvDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TInvDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TInvTicket;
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

procedure TInvDesk.BuildSplits_;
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

function TInvDesk.TrainIndexes_: TArray<Integer>;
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

procedure TInvDesk.TrainCurrent_;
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

procedure TInvDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TInvDesk.EvalRules_;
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

procedure TInvDesk.EvalInitial_;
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

procedure TInvDesk.EvalCurrent_;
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
procedure TInvDesk.BuildErrorRows_;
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

procedure TInvDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TInvDesk.Run_;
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

procedure TInvDesk.ApplyActiveLearning;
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

procedure TInvDesk.ResetModel;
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

procedure TInvDesk.TrainNow;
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

function TInvDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TInvDesk.LabelOfRow_(const Row: Integer): string;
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

function TInvDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TInvDesk.ConfOfRow_(const Row: Integer): Double;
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

function TInvDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TInvDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TInvDesk.Kpi(const Index: Integer): TInvKpi;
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
        Result.Caption := '异常类型准确率';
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

function TInvDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TInvDesk.Column(const Index: Integer): TInvColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '发票信息文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '异常类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TInvDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TInvDesk.Bar(const Index: Integer): TInvBar;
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

function TInvDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TInvDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TInvDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TInvDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TInvDesk.Cell(const Row, Col: Integer): string;
var
  P: TInvTicket;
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
function TInvDesk.Detail(const Row: Integer): string;
var
  H: TInvTicket;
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
    '异常类型：' + H.Intent + sLineBreak +
    '风险等级：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '处理组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TInvDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,发票信息文本,异常类型,风险等级,根因,处理组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 张发票到 %s', [Length(FTickets), FileName]);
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

function TInvDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=invoice_risk' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  发票异常审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TInvDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动审核结果】' + sLineBreak +
    '异常类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '风险等级：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 处理组：' + FCurTeam +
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

function TInvDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TInvDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TInvDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TInvDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TInvDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TInvDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TInvDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TInvDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TInvDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TInvDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TInvDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TInvDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TInvDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TInvDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TInvDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TInvDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TInvDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,发票信息文本,异常类型,风险等级,根因,划分. }
procedure TInvDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 张发票', [ExtractFileName(FileName),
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