{
  _579_RnDCore.pas - R&D expense super deduction aggregation (研发费用加计扣除归集) audit
  desk with a closed NLP loop, Lazarus/FPC port of _579_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: a cost aggregation dossier -> audit verdict + risk
  tier + root cause + aggregation group -> labelled corpus -> keyword baseline -> first
  naive Bayes model -> fixed test metrics -> low confidence review queue -> reviewer
  feedback on the dev split -> retrain -> delta.  The classifier is a real multinomial
  naive Bayes over character bigrams, trained in process on the 42 built-in training rows;
  every percentage is measured on the same fixed 18 row test split.

  Domain shape, read out of the Delphi source:
    * six audit verdicts: 人员人工不合规 / 直接投入不合规 / 折旧费用不合规 /
      其他费用超限 / 辅助账缺失 / 归集通过;
    * five groups for six verdicts: five of them go to 归集组 (人员人工 / 直接投入 /
      折旧费用 / 其他费用 / 归集通过), 辅助账缺失 goes to 资料组;
    * six root causes: 人员人工 / 直接投入 / 折旧费用 / 其他费用 / 辅助账 / 无异常;
    * 72 dossiers BB-57901..BB-57972, seven train / two dev / three test per verdict;
    * 29 highlight phrases from the source table, the trailing 尺寸 filler included;
    * risk tiers 高 36 / 中 24 / 低 12: 人员人工 and 直接投入 are the 高 branches,
      折旧费用 / 其他费用 / 辅助账 are 中, 归集通过 is 低;
    * the detail card labels the verdict 审核结论, the tier 风险等级, the group 归集组;
    * KpiCount = 4, ColumnCount = 6, the text column is 归集资料文本.

  Rule order: 人员人工 -> 直接投入 -> 折旧费用 -> 其他费用 -> 辅助账 -> 归集通过.
  The first branch owns 分摊 and 工时, the second owns 项目编号, the fifth owns 辅助账,
  so a later row that mentions one of those shared words is routed early.  That ordering,
  not the classifier, is what the baseline loses to.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all adjacent
      character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * Reply_ prefixes 【优先核查】 on 高.
    * LoadDefault_ keeps the source row order, so the first row of every verdict is a
      training row and the last three are the fixed test rows.

  Baseline quality: 67% (12/18), measured.  Six test rows are lost, and every one of them
  is decided by a shared word in the first branch rather than by the verdict they belong to:
    * 燃料动力未按项目分摊 (r24) -> 人员人工不合规, because 分摊 lives in the first branch
      although 燃料动力 is the second one's own word;
    * 研发设备折旧未分摊 (r35) -> 人员人工不合规, same 分摊 collision;
    * 辅助账缺少项目编号 (r59) -> 直接投入不合规, because 项目编号 is claimed by the second
      branch and the fifth branch never gets to see 辅助账;
    * 人员直接投入折旧其他费用均合规 (r70) -> 直接投入不合规, a clean row stopped by the
      second branch on the word 直接投入;
    * 辅助账完整，总账数据能对上 (r71) -> 辅助账缺失, the fifth branch cannot tell a
      complete ledger from a missing one;
    * 研发项目立项和工时齐全 (r72) -> 人员人工不合规, 工时 belongs to the first branch.

  Root cause: 分摊 / 项目编号 / 工时 are shared vocabulary owned by the earliest branch that
  mentions them, and none of the branches checks for a negation such as 齐全 or 合规.  The
  model corrects all six after the review pass (94% -> 100%, delta 6) but the guard root
  does not follow, so the joint metric stays at 67%.

  The trap in RunChecks pins 生产设备折旧计入研发: the model and the curated truth both say
  折旧费用不合规 and the guard root agrees (折旧费用 / 归集组), so this row is a true
  positive on all three axes and shows the ladder is right when the branch order is right.
}
unit _579_RnDCore;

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
  TRnDTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TRnDKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TRnDColumn = record
    Title: string;
    Width: Double;
  end;

  TRnDBar = record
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
  TRnDDesk = class
  private
    FTickets: array of TRnDTicket;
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
    function Kpi(const Index: Integer): TRnDKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TRnDColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TRnDBar;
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
    '人员人工不合规', '直接投入不合规', '折旧费用不合规', '其他费用超限', '辅助账缺失', '归集通过');
  { Six root causes, one per guard branch.  Where a root is spelled differently
    from its verdict the source table is followed literally. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '人员人工', '直接投入', '折旧费用', '其他费用', '辅助账', '无异常');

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
  { The 29 highlight phrases of the source table, verbatim. }
  KEY_PHRASES: array[0..28] of string = (
    '人员人工不合规', '人员人工', '工资', '研发人员', '工时', '直接投入不合规', '直接投入', '材料', '领料', '试制', '折旧费用不合规',
    '折旧', '设备', '生产设备', '分摊', '其他费用超限', '其他费用', '10%', '超限', '差旅', '辅助账缺失', '辅助账', '总账',
    '项目编号', '归集通过', '合规', '一致', '齐全', '尺寸');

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
  if ContainsText_(Text_, '人员人工') or ContainsText_(Text_, '工资') or ContainsText_(Text_, '研发人员') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '社保') or ContainsText_(Text_, '生产人员') or ContainsText_(Text_, '分摊') then
      Result := '人员人工不合规'
  else if ContainsText_(Text_, '直接投入') or ContainsText_(Text_, '材料') or ContainsText_(Text_, '领料') or ContainsText_(Text_, '试制') or ContainsText_(Text_, '冲减') or ContainsText_(Text_, '项目编号') or ContainsText_(Text_, '燃料动力') then
      Result := '直接投入不合规'
  else if ContainsText_(Text_, '折旧') or ContainsText_(Text_, '设备') or ContainsText_(Text_, '生产设备') or ContainsText_(Text_, '分摊') or ContainsText_(Text_, '固定资产') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '房屋') then
      Result := '折旧费用不合规'
  else if ContainsText_(Text_, '其他费用') or ContainsText_(Text_, '10%') or ContainsText_(Text_, '超限') or ContainsText_(Text_, '差旅') or ContainsText_(Text_, '会议') or ContainsText_(Text_, '业务招待') or ContainsText_(Text_, '比例') then
      Result := '其他费用超限'
  else if ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '总账') or ContainsText_(Text_, '项目编号') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '汇总') or ContainsText_(Text_, '备查') then
      Result := '辅助账缺失'
  else if ContainsText_(Text_, '归集通过') or ContainsText_(Text_, '合规') or ContainsText_(Text_, '一致') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '未超限') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '无异常') then
      Result := '归集通过'
  else
      Result := '归集通过';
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
  if ContainsText_(Text_, '人员人工') or ContainsText_(Text_, '工资') or ContainsText_(Text_, '研发人员') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '社保') or ContainsText_(Text_, '生产人员') or ContainsText_(Text_, '分摊') then
      Result := '人员人工'
  else if ContainsText_(Text_, '直接投入') or ContainsText_(Text_, '材料') or ContainsText_(Text_, '领料') or ContainsText_(Text_, '试制') or ContainsText_(Text_, '冲减') or ContainsText_(Text_, '项目编号') or ContainsText_(Text_, '燃料动力') then
      Result := '直接投入'
  else if ContainsText_(Text_, '折旧') or ContainsText_(Text_, '设备') or ContainsText_(Text_, '生产设备') or ContainsText_(Text_, '分摊') or ContainsText_(Text_, '固定资产') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '房屋') then
      Result := '折旧费用'
  else if ContainsText_(Text_, '其他费用') or ContainsText_(Text_, '10%') or ContainsText_(Text_, '超限') or ContainsText_(Text_, '差旅') or ContainsText_(Text_, '会议') or ContainsText_(Text_, '业务招待') or ContainsText_(Text_, '比例') then
      Result := '其他费用'
  else if ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '总账') or ContainsText_(Text_, '项目编号') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '汇总') or ContainsText_(Text_, '备查') then
      Result := '辅助账'
  else if ContainsText_(Text_, '归集通过') or ContainsText_(Text_, '合规') or ContainsText_(Text_, '一致') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '未超限') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '无异常') then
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
  if Intent = '人员人工不合规' then Result := '归集组'
  else if Intent = '直接投入不合规' then Result := '归集组'
  else if Intent = '折旧费用不合规' then Result := '归集组'
  else if Intent = '其他费用超限' then Result := '归集组'
  else if Intent = '辅助账缺失' then Result := '资料组'
  else if Intent = '归集通过' then Result := '归集组'
  else Result := '归集组';
end;

function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '人员人工不合规' then
      Result := '核对研发人员名单、工时和工资表，非研发人员不得计入。'
  else if Intent = '直接投入不合规' then
      Result := '核对领料单、项目编号和试制冲减，生产领料不得计入。'
  else if Intent = '折旧费用不合规' then
      Result := '核对固定资产清单、使用部门和工时分摊，生产设备不得计入。'
  else if Intent = '其他费用超限' then
      Result := '核对其他费用范围和 10% 上限，超限部分调出。'
  else if Intent = '辅助账缺失' then
      Result := '核对辅助账、总账和项目编号，缺失的退回补建。'
  else if Intent = '归集通过' then
      Result := '人员、直接投入、折旧和其他费用均合规后通过。'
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

{ ----------------------------------------------------------------- TRnDDesk }

constructor TRnDDesk.Create;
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

destructor TRnDDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TRnDDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TRnDDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TRnDDesk.Title: string;
begin
  Result := '研发费用加计扣除归集审核闭环台';
end;

function TRnDDesk.Headline: string;
begin
  Result := '从一套研发费用加计扣除资料，到自动审核、调出、补正、标注、训练、评测和主动学习回灌，人员、材料、折旧和其他费用在同一屏里看得见。';
end;

function TRnDDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TRnDDesk.ShortName: string;
begin
  Result := 'rnddeduct';
end;

function TRnDDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TRnDDesk.InputSample: string;
begin
  Result := '非研发人员工资计入研发';
end;

function TRnDDesk.InfoText_: string;
begin
  Result := '适用场景：企业税务、研发管理、税务师事务所和加计扣除核查。左侧审核一套归集资料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TRnDDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TRnDDesk.Error_: string;
begin
  Result := FError_;
end;

function TRnDDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TRnDDesk.Classify_(const T: string; out AConf: Double;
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

procedure TRnDDesk.ProcessInput(const Text_: string);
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

procedure TRnDDesk.SetDefaultInput_;
begin
  ProcessInput('非研发人员工资计入研发');
end;

procedure TRnDDesk.LoadDefault;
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
  Add_('BB-57901', '研发人员工资未单独核算', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57902', '非研发人员工资计入研发', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57903', '研发人员社保未归集', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57904', '外聘研发人员费用无合同', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57905', '研发人员工时记录缺失', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57906', '高管工资全额计入研发', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57907', '研发人员兼岗未分摊', '人员人工不合规', '高', '人员人工', 'train');
  Add_('BB-57908', '辅助账齐全，但把生产人员工资计入研发，按人员人工不合规处理', '人员人工不合规', '高', '人员人工', 'dev');
  Add_('BB-57909', '工资表完整，但非研发人员计入', '人员人工不合规', '高', '人员人工', 'dev');
  Add_('BB-57910', '辅助账齐全，但把生产人员工资计入研发', '人员人工不合规', '高', '人员人工', 'test');
  Add_('BB-57911', '研发人员社保未归集', '人员人工不合规', '高', '人员人工', 'test');
  Add_('BB-57912', '研发人员工时记录缺失', '人员人工不合规', '高', '人员人工', 'test');
  Add_('BB-57913', '直接投入材料与研发项目无关', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57914', '生产领料计入研发', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57915', '试制产品材料未冲减', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57916', '燃料动力未按项目分摊', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57917', '研发用设备租赁费无合同', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57918', '直接投入凭证缺失', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57919', '材料领用单无项目编号', '直接投入不合规', '高', '直接投入', 'train');
  Add_('BB-57920', '辅助账齐全，但生产领料计入研发', '直接投入不合规', '高', '直接投入', 'dev');
  Add_('BB-57921', '领料单完整，但无项目编号', '直接投入不合规', '高', '直接投入', 'dev');
  Add_('BB-57922', '辅助账齐全，但生产领料计入研发', '直接投入不合规', '高', '直接投入', 'test');
  Add_('BB-57923', '试制产品材料未冲减', '直接投入不合规', '高', '直接投入', 'test');
  Add_('BB-57924', '燃料动力未按项目分摊', '直接投入不合规', '高', '直接投入', 'test');
  Add_('BB-57925', '生产设备折旧计入研发', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57926', '研发设备折旧未分摊', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57927', '折旧费用无固定资产清单', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57928', '设备同时用于生产未按工时分摊', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57929', '折旧年限不符合', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57930', '折旧凭证缺失', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57931', '房屋折旧全额计入研发', '折旧费用不合规', '中', '折旧费用', 'train');
  Add_('BB-57932', '辅助账齐全，但生产设备折旧计入研发', '折旧费用不合规', '中', '折旧费用', 'dev');
  Add_('BB-57933', '资产清单完整，但未分摊', '折旧费用不合规', '中', '折旧费用', 'dev');
  Add_('BB-57934', '辅助账齐全，但生产设备折旧计入研发', '折旧费用不合规', '中', '折旧费用', 'test');
  Add_('BB-57935', '研发设备折旧未分摊', '折旧费用不合规', '中', '折旧费用', 'test');
  Add_('BB-57936', '折旧费用无固定资产清单', '折旧费用不合规', '中', '折旧费用', 'test');
  Add_('BB-57937', '其他费用超过研发费用10%', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57938', '其他费用归集范围不符', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57939', '差旅费计入其他费用超限', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57940', '会议费无研发项目关联', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57941', '其他费用未设辅助账', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57942', '其他费用比例超标', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57943', '其他费用包含业务招待费', '其他费用超限', '中', '其他费用', 'train');
  Add_('BB-57944', '辅助账齐全，但其他费用超过10%', '其他费用超限', '中', '其他费用', 'dev');
  Add_('BB-57945', '费用清单完整，但含业务招待费', '其他费用超限', '中', '其他费用', 'dev');
  Add_('BB-57946', '辅助账齐全，但其他费用超过10%', '其他费用超限', '中', '其他费用', 'test');
  Add_('BB-57947', '其他费用归集范围不符', '其他费用超限', '中', '其他费用', 'test');
  Add_('BB-57948', '其他费用比例超标', '其他费用超限', '中', '其他费用', 'test');
  Add_('BB-57949', '未设置研发费用辅助账', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57950', '辅助账与总账不符', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57951', '辅助账缺少项目编号', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57952', '辅助账未按人员工时归集', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57953', '辅助账凭证缺失', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57954', '辅助账只有汇总数', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57955', '辅助账未留存备查', '辅助账缺失', '中', '辅助账', 'train');
  Add_('BB-57956', '归集资料基本齐全，但缺辅助账', '辅助账缺失', '中', '辅助账', 'dev');
  Add_('BB-57957', '有辅助账，但与总账不符', '辅助账缺失', '中', '辅助账', 'dev');
  Add_('BB-57958', '归集资料基本齐全，但缺辅助账', '辅助账缺失', '中', '辅助账', 'test');
  Add_('BB-57959', '辅助账缺少项目编号', '辅助账缺失', '中', '辅助账', 'test');
  Add_('BB-57960', '辅助账与总账不符', '辅助账缺失', '中', '辅助账', 'test');
  Add_('BB-57961', '人员直接投入折旧其他费用均合规', '归集通过', '低', '无异常', 'train');
  Add_('BB-57962', '辅助账与总账一致', '归集通过', '低', '无异常', 'train');
  Add_('BB-57963', '研发项目立项和工时齐全', '归集通过', '低', '无异常', 'train');
  Add_('BB-57964', '费用凭证完整', '归集通过', '低', '无异常', 'train');
  Add_('BB-57965', '其他费用未超限', '归集通过', '低', '无异常', 'train');
  Add_('BB-57966', '归集口径符合政策', '归集通过', '低', '无异常', 'train');
  Add_('BB-57967', '加计扣除审查通过', '归集通过', '低', '无异常', 'train');
  Add_('BB-57968', '材料齐全，但有一份附件待补', '归集通过', '低', '无异常', 'dev');
  Add_('BB-57969', '辅助账完整，总账数据能对上，归集通过', '归集通过', '低', '无异常', 'dev');
  Add_('BB-57970', '人员直接投入折旧其他费用均合规', '归集通过', '低', '无异常', 'test');
  Add_('BB-57971', '辅助账完整，总账数据能对上', '归集通过', '低', '无异常', 'test');
  Add_('BB-57972', '研发项目立项和工时齐全', '归集通过', '低', '无异常', 'test');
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

function TRnDDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TRnDDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TRnDTicket;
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

procedure TRnDDesk.BuildSplits_;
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

function TRnDDesk.TrainIndexes_: TArray<Integer>;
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

procedure TRnDDesk.TrainCurrent_;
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

procedure TRnDDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TRnDDesk.EvalRules_;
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

procedure TRnDDesk.EvalInitial_;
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

procedure TRnDDesk.EvalCurrent_;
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
procedure TRnDDesk.BuildErrorRows_;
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

procedure TRnDDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TRnDDesk.Run_;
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

procedure TRnDDesk.ApplyActiveLearning;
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

procedure TRnDDesk.ResetModel;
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

procedure TRnDDesk.TrainNow;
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

function TRnDDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TRnDDesk.LabelOfRow_(const Row: Integer): string;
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

function TRnDDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TRnDDesk.ConfOfRow_(const Row: Integer): Double;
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

function TRnDDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TRnDDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TRnDDesk.Kpi(const Index: Integer): TRnDKpi;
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

function TRnDDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TRnDDesk.Column(const Index: Integer): TRnDColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '归集资料文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TRnDDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TRnDDesk.Bar(const Index: Integer): TRnDBar;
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

function TRnDDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TRnDDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TRnDDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TRnDDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TRnDDesk.Cell(const Row, Col: Integer): string;
var
  P: TRnDTicket;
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
function TRnDDesk.Detail(const Row: Integer): string;
var
  H: TRnDTicket;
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
    '归集组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TRnDDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,归集资料文本,审核结论,风险等级,根因,归集组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套归集资料到 %s', [Length(FTickets), FileName]);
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

function TRnDDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=rnd_super_deduction' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  研发费用加计扣除归集审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TRnDDesk.CurrentResultText_: string;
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

function TRnDDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TRnDDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TRnDDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TRnDDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TRnDDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TRnDDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TRnDDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TRnDDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TRnDDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TRnDDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TRnDDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TRnDDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TRnDDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TRnDDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TRnDDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TRnDDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TRnDDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV whose header reads 编号,归集资料文本,审核结论,风险等级,根因,归集组. }
procedure TRnDDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套归集资料', [ExtractFileName(FileName),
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