{
  _580_FundCore.pas - housing provident fund withdrawal (住房公积金提取) audit desk with a
  closed NLP loop, Lazarus/FPC port of _580_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: a withdrawal application -> audit verdict + risk
  tier + root cause + handling group -> labelled corpus -> keyword baseline -> first naive
  Bayes model -> fixed test metrics -> low confidence review queue -> reviewer feedback on
  the dev split -> retrain -> delta.  The classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training rows; every percentage
  is measured on the same fixed 18 row test split.

  Domain shape, read out of the Delphi source:
    * six audit verdicts: 材料缺失 / 提取条件不符 / 额度超限 / 重复提取 /
      身份信息不符 / 提取通过;
    * three handling groups: 材料缺失 and 身份信息不符 go to 提取受理组 and 受理组
      respectively, the other four go to 审核组 (so six verdicts share three groups);
    * six root causes: 材料完整性 / 提取条件 / 提取额度 / 重复提取 / 身份信息 / 无异常;
    * 72 applications BB-58001..BB-58072, seven train / two dev / three test per verdict;
    * 30 highlight phrases from the source table, the trailing 尺寸 filler included;
    * risk tiers: 提取条件不符 and 额度超限 are 高, 材料缺失 / 重复提取 / 身份信息不符 are
      中, 提取通过 is 低;
    * the detail card labels the verdict 审核结论, the tier 风险等级, the group 审核组;
    * KpiCount = 4, ColumnCount = 6, the text column is 提取申请文本.

  Rule order: 材料 -> 条件 -> 额度 -> 重复 -> 身份 -> 通过.  The material branch owns 合同,
  发票 and 身份证, which are the very words the condition, amount, duplicate and identity
  branches need, so the baseline loses every test row that states a real defect after
  mentioning a document.  That ordering is the demo's central lesson.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all adjacent
      character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * Reply_ prefixes 【优先核查】 on 高.
    * LoadDefault_ keeps the source row order, so the first row of every verdict is a
      training row and the last three are the fixed test rows.

  Baseline quality: 61% (11/18), measured.  Seven test rows are lost, and every one of them
  is a real defect that starts by naming a document, so the material branch takes it:
    * 提取材料齐全，但购房合同备案人是配偶父母 (r22) -> 材料缺失 (合同);
    * 提取金额与发票不符 (r36) -> 材料缺失 (发票);
    * 同一购房合同多次提取 (r47) -> 材料缺失 (合同);
    * 同一发票重复使用 (r48) -> 材料缺失 (发票);
    * 材料齐全，但身份证与账户姓名不符 (r58) -> 材料缺失 (身份证);
    * 材料条件额度身份均符合 (r70) -> 额度超限, a clean row stopped by 额度 alone;
    * 购房合同和发票真实 (r72) -> 材料缺失, a clean row stopped by 合同 and 发票.

  Root cause: 合同 / 发票 / 身份证 are documents and also the only evidence for the
  condition, amount, duplicate and identity checks.  Once the material branch claims them
  the later branches can never fire, and nothing looks for a negation such as 齐全, 真实 or
  相符.  The review pass repairs the label for all seven (83% -> 100%, delta 17) but the
  guard root keeps the wrong branch, so the joint metric moves 44% -> 56% only.

  The trap in RunChecks pins 提取金额与发票不符: the model says 额度超限 while the guard root
  says 材料完整性 and keeps the 审核组, i.e. the verdict axis and the root axis disagree on
  the same sentence.  That single row is the whole demo in miniature.
}
unit _580_FundCore;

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
  TFundTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TFundKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TFundColumn = record
    Title: string;
    Width: Double;
  end;

  TFundBar = record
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

  { The closed-loop desk: owns the 72 supplier dossiers, the three naive Bayes models,
    the fixed splits, the review queue and the export.  Everything the form
    paints is read back through the getters below, so the screen cannot show a
    number the engine did not measure. }
  TFundDesk = class
  private
    FTickets: array of TFundTicket;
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
    function Kpi(const Index: Integer): TFundKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TFundColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TFundBar;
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
  { The six verdicts of this desk, in the order the source IntentList audits them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '材料缺失', '提取条件不符', '额度超限', '重复提取', '身份信息不符', '提取通过');
  { Six root causes, one per guard branch.  Where a root is spelled differently
    from its verdict the source table is followed literally. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '材料完整性', '提取条件', '提取额度', '重复提取', '身份信息', '无异常');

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
  { The 30 highlight phrases of the source table, verbatim. }
  KEY_PHRASES: array[0..29] of string = (
    '材料缺失', '缺少', '未提供', '合同', '发票', '提取条件不符', '条件不符', '购房人', '配偶', '房屋性质', '额度超限', '额度', '超限',
    '账户余额', '年上限', '重复提取', '重复', '已提取', '同一套房', '合同编号', '身份信息不符', '身份', '姓名', '银行卡', '户名',
    '提取通过', '符合', '余额充足', '未重复', '尺寸');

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

function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '合同') or ContainsText_(Text_, '发票') or ContainsText_(Text_, '身份证') or ContainsText_(Text_, '婚姻证明') or ContainsText_(Text_, '申请表') then
      Result := '材料缺失'
  else if ContainsText_(Text_, '条件不符') or ContainsText_(Text_, '购房人') or ContainsText_(Text_, '配偶') or ContainsText_(Text_, '房屋性质') or ContainsText_(Text_, '租赁备案') or ContainsText_(Text_, '离职') or ContainsText_(Text_, '还贷') then
      Result := '提取条件不符'
  else if ContainsText_(Text_, '额度') or ContainsText_(Text_, '超限') or ContainsText_(Text_, '账户余额') or ContainsText_(Text_, '年上限') or ContainsText_(Text_, '还款额') or ContainsText_(Text_, '首付') or ContainsText_(Text_, '累计') then
      Result := '额度超限'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '已提取') or ContainsText_(Text_, '同一套房') or ContainsText_(Text_, '合同编号') or ContainsText_(Text_, '记录') or ContainsText_(Text_, '核销') or ContainsText_(Text_, '配偶') then
      Result := '重复提取'
  else if ContainsText_(Text_, '身份') or ContainsText_(Text_, '姓名') or ContainsText_(Text_, '银行卡') or ContainsText_(Text_, '户名') or ContainsText_(Text_, '婚姻') or ContainsText_(Text_, '身份证') or ContainsText_(Text_, '账户') then
      Result := '身份信息不符'
  else if ContainsText_(Text_, '提取通过') or ContainsText_(Text_, '符合') or ContainsText_(Text_, '余额充足') or ContainsText_(Text_, '未重复') or ContainsText_(Text_, '身份一致') or ContainsText_(Text_, '无异常') or ContainsText_(Text_, '已到账') then
      Result := '提取通过'
  else
      Result := '提取通过';
end;

{ Risk guard: four explicit time words win, otherwise Found = False and the
  trained risk model decides. }
function GuardUrgency_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '今天') or ContainsText_(Text_, '立刻') or ContainsText_(Text_, '马上') or ContainsText_(Text_, '紧急') then
      Result := '紧急'
  else if ContainsText_(Text_, '24小时') or ContainsText_(Text_, '影响') or ContainsText_(Text_, '着急') then
      Result := '高'
  else if ContainsText_(Text_, '本周') or ContainsText_(Text_, '尽快') then
      Result := '中'
  else
    begin
      Found := False;
      Result := '';
    end;
end;

{ Rule risk tier: the same table, but a miss degrades to 低 instead of delegating. }
function RuleUrgency_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardUrgency_(Text_, Found);
  if not Found then Result := '低';
end;

function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '合同') or ContainsText_(Text_, '发票') or ContainsText_(Text_, '身份证') or ContainsText_(Text_, '婚姻证明') or ContainsText_(Text_, '申请表') then
      Result := '材料完整性'
  else if ContainsText_(Text_, '条件不符') or ContainsText_(Text_, '购房人') or ContainsText_(Text_, '配偶') or ContainsText_(Text_, '房屋性质') or ContainsText_(Text_, '租赁备案') or ContainsText_(Text_, '离职') or ContainsText_(Text_, '还贷') then
      Result := '提取条件'
  else if ContainsText_(Text_, '额度') or ContainsText_(Text_, '超限') or ContainsText_(Text_, '账户余额') or ContainsText_(Text_, '年上限') or ContainsText_(Text_, '还款额') or ContainsText_(Text_, '首付') or ContainsText_(Text_, '累计') then
      Result := '提取额度'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '已提取') or ContainsText_(Text_, '同一套房') or ContainsText_(Text_, '合同编号') or ContainsText_(Text_, '记录') or ContainsText_(Text_, '核销') or ContainsText_(Text_, '配偶') then
      Result := '重复提取'
  else if ContainsText_(Text_, '身份') or ContainsText_(Text_, '姓名') or ContainsText_(Text_, '银行卡') or ContainsText_(Text_, '户名') or ContainsText_(Text_, '婚姻') or ContainsText_(Text_, '身份证') or ContainsText_(Text_, '账户') then
      Result := '身份信息'
  else if ContainsText_(Text_, '提取通过') or ContainsText_(Text_, '符合') or ContainsText_(Text_, '余额充足') or ContainsText_(Text_, '未重复') or ContainsText_(Text_, '身份一致') or ContainsText_(Text_, '无异常') or ContainsText_(Text_, '已到账') then
      Result := '无异常'
  else
    begin
      Found := False;
      Result := '';
    end;
end;

{ Root cause baseline: pass-through to the guard with 无异常 as the fallback. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then Result := '无异常';
end;

function TeamFor_(const Intent: string): string;
begin
  if Intent = '材料缺失' then Result := '提取受理组'
  else if Intent = '提取条件不符' then Result := '审核组'
  else if Intent = '额度超限' then Result := '审核组'
  else if Intent = '重复提取' then Result := '审核组'
  else if Intent = '身份信息不符' then Result := '受理组'
  else if Intent = '提取通过' then Result := '审核组'
  else Result := '审核组';
end;

function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '材料缺失' then
      Result := '一次性告知补正清单，补齐合同、发票、身份和婚姻材料。'
  else if Intent = '提取条件不符' then
      Result := '核对购房人、房屋性质、提取原因和备案信息，不符合的拒绝。'
  else if Intent = '额度超限' then
      Result := '核对账户余额、合同金额和提取上限，超限部分退回。'
  else if Intent = '重复提取' then
      Result := '核对历史提取记录和合同编号，重复提取的终止办理。'
  else if Intent = '身份信息不符' then
      Result := '核对身份证、账户、银行卡和婚姻信息，不一致的更正。'
  else if Intent = '提取通过' then
      Result := '材料、条件、额度和身份均符合后办理提取。'
  else
      Result := '【优先核查】';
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

{ ----------------------------------------------------------------- TFundDesk }

constructor TFundDesk.Create;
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

destructor TFundDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TFundDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TFundDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TFundDesk.Title: string;
begin
  Result := '住房公积金提取审核闭环台';
end;

function TFundDesk.Headline: string;
begin
  Result := '从一笔公积金提取申请，到自动审核、退回、标注、训练、评测和主动学习回灌，条件、额度、重复和身份问题在同一屏里看得见。';
end;

function TFundDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TFundDesk.ShortName: string;
begin
  Result := 'housingfund';
end;

function TFundDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TFundDesk.InputSample: string;
begin
  Result := '提取缺少购房合同';
end;

function TFundDesk.InfoText_: string;
begin
  Result := '适用场景：公积金中心、银行代办网点和单位经办。左侧审核一笔提取申请，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TFundDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TFundDesk.Error_: string;
begin
  Result := FError_;
end;

function TFundDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TFundDesk.Classify_(const T: string; out AConf: Double;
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

procedure TFundDesk.ProcessInput(const Text_: string);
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

procedure TFundDesk.SetDefaultInput_;
begin
  ProcessInput('提取缺少购房合同');
end;

procedure TFundDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled dossiers, six verdicts twelve each, seven train / two dev / three
    test per class, copied from the Delphi source row for row; the test rows are
    the ones the keyword ladder is allowed to lose on. }
  Add_('BB-58001', '提取缺少购房合同', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58002', '未提供首付款发票', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58003', '缺少身份证', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58004', '未提交婚姻证明', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58005', '缺少还款流水', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58006', '提取申请表未签字', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58007', '缺少银行卡信息', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-58008', '提取材料基本齐全，但缺购房合同', '材料缺失', '中', '材料完整性', 'dev');
  Add_('BB-58009', '有发票，但缺婚姻证明', '材料缺失', '中', '材料完整性', 'dev');
  Add_('BB-58010', '提取材料基本齐全，但缺购房合同', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-58011', '缺少还款流水', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-58012', '缺少银行卡信息', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-58013', '购房人不是本人或配偶', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58014', '提取原因不符合', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58015', '房屋性质不能提取', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58016', '离职提取未封存', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58017', '租房提取无租赁备案', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58018', '还贷提取贷款未发放', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58019', '建造房屋无审批手续', '提取条件不符', '高', '提取条件', 'train');
  Add_('BB-58020', '提取材料齐全，但购房合同备案人是配偶父母，按提取条件不符处理', '提取条件不符', '高', '提取条件', 'dev');
  Add_('BB-58021', '租房材料完整，但无租赁备案', '提取条件不符', '高', '提取条件', 'dev');
  Add_('BB-58022', '提取材料齐全，但购房合同备案人是配偶父母', '提取条件不符', '高', '提取条件', 'test');
  Add_('BB-58023', '房屋性质不能提取', '提取条件不符', '高', '提取条件', 'test');
  Add_('BB-58024', '离职提取未封存', '提取条件不符', '高', '提取条件', 'test');
  Add_('BB-58025', '提取金额超过账户余额', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58026', '租房提取超过年上限', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58027', '还贷提取超过实际还款额', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58028', '首付提取超过合同首付', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58029', '提取额度未按比例', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58030', '多次提取累计超限', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58031', '提取金额与发票不符', '额度超限', '高', '提取额度', 'train');
  Add_('BB-58032', '提取材料齐全，但金额超过账户余额', '额度超限', '高', '提取额度', 'dev');
  Add_('BB-58033', '额度计算完整，但超过年上限', '额度超限', '高', '提取额度', 'dev');
  Add_('BB-58034', '提取材料齐全，但金额超过账户余额', '额度超限', '高', '提取额度', 'test');
  Add_('BB-58035', '租房提取超过年上限', '额度超限', '高', '提取额度', 'test');
  Add_('BB-58036', '提取金额与发票不符', '额度超限', '高', '提取额度', 'test');
  Add_('BB-58037', '同一套房重复提取', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58038', '同一购房合同多次提取', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58039', '租房提取与购房提取重复', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58040', '还贷提取重复申请', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58041', '提取记录未核销', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58042', '同一发票重复使用', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58043', '配偶双方重复提取', '重复提取', '中', '重复提取', 'train');
  Add_('BB-58044', '提取材料齐全，但同一套房已提取过', '重复提取', '中', '重复提取', 'dev');
  Add_('BB-58045', '记录完整，但同一合同重复', '重复提取', '中', '重复提取', 'dev');
  Add_('BB-58046', '提取材料齐全，但同一套房已提取过', '重复提取', '中', '重复提取', 'test');
  Add_('BB-58047', '同一购房合同多次提取', '重复提取', '中', '重复提取', 'test');
  Add_('BB-58048', '同一发票重复使用', '重复提取', '中', '重复提取', 'test');
  Add_('BB-58049', '身份证与公积金账户姓名不符', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58050', '银行卡户名不一致', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58051', '婚姻信息与系统不符', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58052', '手机号非本人', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58053', '身份证过期', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58054', '账户状态异常', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58055', '联名卡信息错误', '身份信息不符', '中', '身份信息', 'train');
  Add_('BB-58056', '材料齐全，但身份证与账户姓名不符', '身份信息不符', '中', '身份信息', 'dev');
  Add_('BB-58057', '银行卡完整，但户名不一致', '身份信息不符', '中', '身份信息', 'dev');
  Add_('BB-58058', '材料齐全，但身份证与账户姓名不符', '身份信息不符', '中', '身份信息', 'test');
  Add_('BB-58059', '婚姻信息与系统不符', '身份信息不符', '中', '身份信息', 'test');
  Add_('BB-58060', '银行卡户名不一致', '身份信息不符', '中', '身份信息', 'test');
  Add_('BB-58061', '材料条件额度身份均符合', '提取通过', '低', '无异常', 'train');
  Add_('BB-58062', '提取材料齐全', '提取通过', '低', '无异常', 'train');
  Add_('BB-58063', '购房合同和发票真实', '提取通过', '低', '无异常', 'train');
  Add_('BB-58064', '账户余额充足', '提取通过', '低', '无异常', 'train');
  Add_('BB-58065', '未重复提取', '提取通过', '低', '无异常', 'train');
  Add_('BB-58066', '身份信息一致', '提取通过', '低', '无异常', 'train');
  Add_('BB-58067', '提取审核通过', '提取通过', '低', '无异常', 'train');
  Add_('BB-58068', '材料齐全，但有一份附件待补', '提取通过', '低', '无异常', 'dev');
  Add_('BB-58069', '审核通过，已到账', '提取通过', '低', '无异常', 'dev');
  Add_('BB-58070', '材料条件额度身份均符合', '提取通过', '低', '无异常', 'test');
  Add_('BB-58071', '提取材料齐全', '提取通过', '低', '无异常', 'test');
  Add_('BB-58072', '购房合同和发票真实', '提取通过', '低', '无异常', 'test');
  BuildSplits_;
  TrainBase_;
  EvalRules_;
  SetDefaultInput_;
  AppendLog_('初版模型：42 条训练样本，字符二元组 + 朴素贝叶斯');
  AppendLog_('基线规则：关键词首匹配，测试集审核结论准确率 ' + Pct_(FBaseIntentPct));
  AppendLog_('初版模型：测试集审核结论准确率 ' + Pct_(FInitIntentPct));
  FReady := True;
  ApplyFilter_;
end;

function TFundDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TFundDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TFundTicket;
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

procedure TFundDesk.BuildSplits_;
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

function TFundDesk.TrainIndexes_: TArray<Integer>;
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

procedure TFundDesk.TrainCurrent_;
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

procedure TFundDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TFundDesk.EvalRules_;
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

procedure TFundDesk.EvalInitial_;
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

procedure TFundDesk.EvalCurrent_;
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
procedure TFundDesk.BuildErrorRows_;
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

procedure TFundDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TFundDesk.Run_;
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

procedure TFundDesk.ApplyActiveLearning;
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
  AppendLog_(Format('重训完成：训练样本 %d -> %d，测试集审核结论准确率 %s -> %s',
    [Before, TrainCount_, Pct_(FInitIntentPct), Pct_(FCurIntentPct)]));
  AppendLog_(Format('三字段全对率 %s；当前错误样本 %d 条进入下一轮复核',
    [Pct_(FCurJointPct), ErrorCount_]));
end;

procedure TFundDesk.ResetModel;
begin
  FActiveIdx := nil;
  FActiveApplied := False;
  FLogText := '';
  TrainBase_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  AppendLog_('已重置为初版模型：只使用 42 条训练样本');
  AppendLog_('测试集审核结论准确率 ' + Pct_(FInitIntentPct));
  ApplyFilter_;
end;

procedure TFundDesk.TrainNow;
begin
  TrainCurrent_;
  EvalRules_;
  EvalCurrent_;
  ProcessInput(FCurText);
  AppendLog_(Format('重新训练完成：训练样本 %d，测试集审核结论准确率 %s',
    [TrainCount_, Pct_(FCurIntentPct)]));
  ApplyFilter_;
end;

{ ------------------------------------------------------------------ accessors }

function TFundDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TFundDesk.LabelOfRow_(const Row: Integer): string;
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

function TFundDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TFundDesk.ConfOfRow_(const Row: Integer): Double;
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

function TFundDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TFundDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TFundDesk.Kpi(const Index: Integer): TFundKpi;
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
        Result.Caption := '审核结论准确率';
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

function TFundDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TFundDesk.Column(const Index: Integer): TFundColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '提取申请文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TFundDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TFundDesk.Bar(const Index: Integer): TFundBar;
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

function TFundDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TFundDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TFundDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TFundDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TFundDesk.Cell(const Row, Col: Integer): string;
var
  P: TFundTicket;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  P := FTickets[FVisible[Row]];
  case Col of
    0: Result := P.Id;
    1: Result := ShortText_(P.Text_, 34);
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
function TFundDesk.Detail(const Row: Integer): string;
var
  H: TFundTicket;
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
    '审核结论：' + H.Intent + sLineBreak +
    '风险等级：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '审核组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TFundDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,提取申请文本,审核结论,风险等级,根因,审核组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 笔提取申请到 %s', [Length(FTickets), FileName]);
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

function TFundDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=housing_fund_withdrawal' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  住房公积金提取审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TFundDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动审核结果】' + sLineBreak +
    '审核结论：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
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

function TFundDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TFundDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TFundDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TFundDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TFundDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TFundDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TFundDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TFundDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TFundDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TFundDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TFundDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TFundDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TFundDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TFundDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TFundDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TFundDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TFundDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV whose header reads 编号,提取申请文本,审核结论,风险等级,根因,审核组. }
procedure TFundDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 笔提取申请', [ExtractFileName(FileName),
      Length(FTickets)]));
    AppendLog_('基线规则：关键词首匹配，测试集审核结论准确率 ' + Pct_(FBaseIntentPct));
    AppendLog_('初版模型：测试集审核结论准确率 ' + Pct_(FInitIntentPct));
    FReady := True;
    ApplyFilter_;
  finally
    L.Free;
  end;
end;

end.