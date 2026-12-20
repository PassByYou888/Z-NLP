{
  _562_HazardCore.pas - construction site safety hazard grading desk with a closed
  NLP loop, Lazarus/FPC port of _562_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw hazard text -> hazard type + risk tier
  + root cause + handling group -> labelled data -> keyword baseline -> trained
  model -> fixed test metrics -> low confidence review queue -> reviewer feedback
  on the dev split -> retrain -> delta.  The classifier is a real multinomial naive
  Bayes over character bigrams, trained in process on the 42 built-in training rows,
  and every percentage is measured on the same fixed 18 row test split.

  Domain shape (same engine as _547.._561, other business):
    * six hazard types (高处坠落/坍塌风险/触电风险/机械伤害/消防隐患/无隐患) and six
      groups (安全组/土建组/机电组/设备组/消防组/巡检组);
    * six root causes (无异常/支护不足/防护缺失/临时用电/设备防护/消防缺失) - the clean
      case is tested first, so 无异常 heads both guard and array;
    * 72 hazards BB-56201..BB-56272, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases;
    * the risk tier uses 重大 / 较大 / 低 (NOT 紧急/高/中/低): 36 rows are 重大, 24 are
      较大, 12 are 低;
    * the reply prefix fires on 重大 with 【立即停工】;
    * the detail card labels the tier 风险等级 and the group 处置组;
    * KpiCount = 4, exactly as the source screen.

  Asymmetry that must be kept: GuardUrgency_ in the source still tests the
  紧急/高/中 keywords, which no row in this dataset carries, so Found is almost
  always False and the urgency model supplies 重大/较大/低.  Both the source and this
  port behave that way; it is not a port bug and must not be "fixed" silently.

  Rule order: RuleIntent_ tests 无隐患 -> 坍塌风险 -> 高处坠落 -> 触电风险 -> 机械伤害 ->
  消防隐患, i.e. clean first, then collapse before fall (the constructor's ordering).

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
}
unit _562_HazardCore;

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
  THazardTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  THazardKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  THazardColumn = record
    Title: string;
    Width: Double;
  end;

  THazardBar = record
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
  THazardDesk = class
  private
    FTickets: array of THazardTicket;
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
    function Kpi(const Index: Integer): THazardKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): THazardColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): THazardBar;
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
  { The six hazard types, in the order IntentList audits them: fall from height,
    collapse, electric shock, machinery, fire, and no hazard. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '高处坠落', '坍塌风险', '触电风险', '机械伤害', '消防隐患', '无隐患');
  { Six root causes in the guard branch order - the clean case is tested FIRST
    in this desk, so 无异常 heads the array. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '无异常', '支护不足', '防护缺失', '临时用电', '设备防护', '消防缺失');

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
  { The 12 phrases the agent highlights on a site hazard: the site words
    (安全/隐患/工地/巡检), the two big killers (临边/基坑), the plant (塔吊/用电),
    fire (消防), controls (防护/停工/整改). }
  KEY_PHRASES: array[0..11] of string = (
    '安全', '隐患', '临边', '基坑', '用电', '塔吊',
    '消防', '防护', '停工', '整改', '巡检', '工地');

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

{ Keyword baseline: the source order is licence first, then spoilage, then
  foreign body, then shelf life, then labelling, and 合规通过 as the fallback.
  Crude on purpose: one line often names both a smell and a label, and the
  baseline must pick one, which is why it has to lose on the mixed rows. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '无隐患') or ContainsText_(Text_, '防护齐全') or ContainsText_(Text_, '到位') or ContainsText_(Text_, '佩戴规范') or ContainsText_(Text_, '漏保有效') or ContainsText_(Text_, '线路规范') or ContainsText_(Text_, '维保记录齐全') or ContainsText_(Text_, '通道畅通') or ContainsText_(Text_, '灭火器有效') or ContainsText_(Text_, '支护稳定') or ContainsText_(Text_, '监测正常') or ContainsText_(Text_, '巡检完成') or ContainsText_(Text_, '验收合格') then
      Result := '无隐患'
  else if ContainsText_(Text_, '基坑') or ContainsText_(Text_, '支护') or ContainsText_(Text_, '模板支撑') or ContainsText_(Text_, '放坡') or ContainsText_(Text_, '堆土') or ContainsText_(Text_, '坍塌') or ContainsText_(Text_, '拆除顺序') then
      Result := '坍塌风险'
  else if ContainsText_(Text_, '临边') or ContainsText_(Text_, '安全带') or ContainsText_(Text_, '安全网') or ContainsText_(Text_, '电梯井口') or ContainsText_(Text_, '洞口') or ContainsText_(Text_, '屋面') or ContainsText_(Text_, '踢脚板') or ContainsText_(Text_, '高处') then
      Result := '高处坠落'
  else if ContainsText_(Text_, '临时用电') or ContainsText_(Text_, '配电箱') or ContainsText_(Text_, '漏电') or ContainsText_(Text_, '电缆') or ContainsText_(Text_, '触电') or ContainsText_(Text_, '电焊机') or ContainsText_(Text_, '私拉乱接') or ContainsText_(Text_, '绝缘') then
      Result := '触电风险'
  else if ContainsText_(Text_, '塔吊') or ContainsText_(Text_, '施工电梯') or ContainsText_(Text_, '钢筋加工') or ContainsText_(Text_, '切割机') or ContainsText_(Text_, '起重机') or ContainsText_(Text_, '搅拌机') or ContainsText_(Text_, '机械伤害') or ContainsText_(Text_, '钢丝绳') or ContainsText_(Text_, '限位器') then
      Result := '机械伤害'
  else if ContainsText_(Text_, '消防') or ContainsText_(Text_, '灭火器') or ContainsText_(Text_, '动火') or ContainsText_(Text_, '易燃') or ContainsText_(Text_, '消防栓') or ContainsText_(Text_, '大功率电器') then
      Result := '消防隐患'
  else
      Result := '无隐患';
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



{ Root-cause guard: hazard-free -> 无异常, excavation words -> 支护不足, edge/opening
words -> 防护缺失, temporary power words -> 临时用电, plant words -> 设备防护, fire
words -> 消防缺失.  The clean case is tested FIRST, matching RuleIntent_, so a text
that says 防护齐全 resolves to 无隐患 before any hazard branch is reached. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '无隐患') or ContainsText_(Text_, '防护齐全') or ContainsText_(Text_, '到位') or ContainsText_(Text_, '佩戴规范') or ContainsText_(Text_, '漏保有效') or ContainsText_(Text_, '线路规范') or ContainsText_(Text_, '维保记录齐全') or ContainsText_(Text_, '通道畅通') or ContainsText_(Text_, '灭火器有效') or ContainsText_(Text_, '支护稳定') or ContainsText_(Text_, '监测正常') or ContainsText_(Text_, '巡检完成') or ContainsText_(Text_, '验收合格') then
      Result := '无异常'
  else if ContainsText_(Text_, '基坑') or ContainsText_(Text_, '支护') or ContainsText_(Text_, '模板支撑') or ContainsText_(Text_, '放坡') or ContainsText_(Text_, '堆土') or ContainsText_(Text_, '坍塌') or ContainsText_(Text_, '拆除顺序') then
      Result := '支护不足'
  else if ContainsText_(Text_, '临边') or ContainsText_(Text_, '安全带') or ContainsText_(Text_, '安全网') or ContainsText_(Text_, '电梯井口') or ContainsText_(Text_, '洞口') or ContainsText_(Text_, '屋面') or ContainsText_(Text_, '踢脚板') or ContainsText_(Text_, '高处') then
      Result := '防护缺失'
  else if ContainsText_(Text_, '临时用电') or ContainsText_(Text_, '配电箱') or ContainsText_(Text_, '漏电') or ContainsText_(Text_, '电缆') or ContainsText_(Text_, '触电') or ContainsText_(Text_, '电焊机') or ContainsText_(Text_, '私拉乱接') or ContainsText_(Text_, '绝缘') then
      Result := '临时用电'
  else if ContainsText_(Text_, '塔吊') or ContainsText_(Text_, '施工电梯') or ContainsText_(Text_, '钢筋加工') or ContainsText_(Text_, '切割机') or ContainsText_(Text_, '起重机') or ContainsText_(Text_, '搅拌机') or ContainsText_(Text_, '机械伤害') or ContainsText_(Text_, '钢丝绳') or ContainsText_(Text_, '限位器') then
      Result := '设备防护'
  else if ContainsText_(Text_, '消防') or ContainsText_(Text_, '灭火器') or ContainsText_(Text_, '动火') or ContainsText_(Text_, '易燃') or ContainsText_(Text_, '消防栓') or ContainsText_(Text_, '大功率电器') then
      Result := '消防缺失'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 无异常, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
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


{ Routing table: one desk per category, in the source wording.  The catch-all
  goes to 合规组, which also takes anything the rules cannot classify. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '高处坠落' then Result := '安全组'
  else if Intent = '坍塌风险' then Result := '土建组'
  else if Intent = '触电风险' then Result := '机电组'
  else if Intent = '机械伤害' then Result := '设备组'
  else if Intent = '消防隐患' then Result := '消防组'
  else if Intent = '无隐患' then Result := '巡检组'
  else Result := '巡检组';
end;

{ Suggested reply per hazard type, copied from the source wording.  Only the 重大
  tier is prefixed, and this desk's prefix is 【立即停工】.  Note the tier names:
  562 uses 重大 / 较大 / 低, not the 紧急 / 高 / 中 / 低 scale of 547..561, so the
  guard urgency code (which still tests 紧急/高/中 keywords) almost never fires and
  the urgency model supplies the tier. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '高处坠落' then
      Result := '安全组立即停止高处作业，补齐临边、洞口和电梯井口防护；未系安全带的人员清退出场。'
  else if Intent = '坍塌风险' then
      Result := '土建组立即停工，复核基坑支护和模板支撑方案；监测数据稳定、专家复核后复工。'
  else if Intent = '触电风险' then
      Result := '机电组立即断电，整改线路、配电箱和漏保；验收合格后恢复用电。'
  else if Intent = '机械伤害' then
      Result := '设备组停机挂牌，检查限位、门锁和防护罩；维保和试运行合格后复工。'
  else if Intent = '消防隐患' then
      Result := '消防组清理通道、更换过期器材，动火作业补审批并配看火人；隐患消除后复查。'
  else if Intent = '无隐患' then
      Result := '巡检组确认防护、用电、机械和消防均合规，记录巡检结果后归档。'
  else
      Result := '巡检组确认防护、用电、机械和消防均合规，记录巡检结果后归档。';
  if Urgency = '重大' then
      Result := '【立即停工】' + Result;
end;

{ Suggested first action.  A blocking item is prefixed and says 阻断 rather than
  merely sorting first, because on the shop floor the repair order matters. }

{ Suggested first reply.  An 紧急 call is prefixed, which is the one place where
  urgency is allowed to change the wording instead of only the sort order. }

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

{ ----------------------------------------------------------------- THazardDesk }

constructor THazardDesk.Create;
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

destructor THazardDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure THazardDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure THazardDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function THazardDesk.Title: string;
begin
  Result := '建筑工地安全隐患定级闭环台';
end;

function THazardDesk.Headline: string;
begin
  Result := '从一条现场隐患，到自动定级、停工整改、标注、训练、评测和主动学习回灌，高处/坍塌/用电风险在同一屏里看得见。';
end;

function THazardDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function THazardDesk.ShortName: string;
begin
  Result := 'safetyrisk';
end;

function THazardDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function THazardDesk.InputSample: string;
begin
  Result := '楼层临边无防护栏杆，工人未系安全带';
end;

function THazardDesk.InfoText_: string;
begin
  Result := '适用场景：建筑施工总包、监理、安全巡检和业主工程部。左侧定级一条现场隐患，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function THazardDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function THazardDesk.Error_: string;
begin
  Result := FError_;
end;

function THazardDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function THazardDesk.Classify_(const T: string; out AConf: Double;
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

procedure THazardDesk.ProcessInput(const Text_: string);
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

procedure THazardDesk.SetDefaultInput_;
begin
  ProcessInput('楼层临边无防护栏杆，工人未系安全带');
end;

procedure THazardDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled work orders: six fault families, twelve each, seven train /
    two dev / three test per category.  The test rows are adversarial on
    purpose: a city-looks complaint that also mentions 消防通道, or a
    market complaint that also mentions 小区, so the keyword baseline has to
    fail somewhere instead of being flattered by easy cases. }

  Add_('BB-56201', '楼层临边无防护栏杆，工人未系安全带', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56202', '脚手架搭设不规范，缺少踢脚板', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56203', '屋面作业无安全网', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56204', '电梯井口防护门缺失', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56205', '高处作业平台未固定', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56206', '工人未佩戴安全带，临边作业', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56207', '洞口盖板缺失，存在坠落风险', '高处坠落', '重大', '防护缺失', 'train');
  Add_('BB-56208', '临边防护缺失，但巡检记录齐全', '高处坠落', '重大', '防护缺失', 'dev');
  Add_('BB-56209', '安全带佩戴，但脚手架缺踢脚板', '高处坠落', '重大', '防护缺失', 'dev');
  Add_('BB-56210', '楼层临边无防护栏杆，但巡检记录齐全', '高处坠落', '重大', '防护缺失', 'test');
  Add_('BB-56211', '电梯井口防护门缺失', '高处坠落', '重大', '防护缺失', 'test');
  Add_('BB-56212', '洞口盖板缺失，存在坠落风险', '高处坠落', '重大', '防护缺失', 'test');
  Add_('BB-56213', '基坑支护变形，存在坍塌风险', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56214', '土方堆放过高，靠近基坑边', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56215', '模板支撑体系不稳定', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56216', '脚手架基础下沉', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56217', '基坑未按方案放坡', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56218', '地下管线开挖未支护', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56219', '土方堆放过高，靠近基坑边', '坍塌风险', '重大', '支护不足', 'train');
  Add_('BB-56220', '土方堆放过高，靠近基坑边，巡检记录齐全', '坍塌风险', '重大', '支护不足', 'dev');
  Add_('BB-56221', '模板支撑整改后验收合格', '坍塌风险', '重大', '支护不足', 'dev');
  Add_('BB-56222', '挖出来的土堆在坑边，像小山一样，巡检记录齐全', '坍塌风险', '重大', '支护不足', 'test');
  Add_('BB-56223', '模板支撑体系不稳定', '坍塌风险', '重大', '支护不足', 'test');
  Add_('BB-56224', '基坑未按方案放坡', '坍塌风险', '重大', '支护不足', 'test');
  Add_('BB-56225', '临时用电线路裸露，存在触电风险', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56226', '配电箱未装漏电保护器', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56227', '电缆拖地泡水，绝缘破损', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56228', '电焊机未接地，外壳带电', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56229', '私拉乱接电线，违规用电', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56230', '配电箱门未锁，带电部位外露', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56231', '潮湿作业区使用非防水灯具', '触电风险', '较大', '临时用电', 'train');
  Add_('BB-56232', '配电箱有漏保，但线路拖地', '触电风险', '较大', '临时用电', 'dev');
  Add_('BB-56233', '临时用电整改，验收合格', '触电风险', '较大', '临时用电', 'dev');
  Add_('BB-56234', '临时用电线路裸露', '触电风险', '较大', '临时用电', 'test');
  Add_('BB-56235', '配电箱未装漏电保护器', '触电风险', '较大', '临时用电', 'test');
  Add_('BB-56236', '电缆拖地泡水，绝缘破损', '触电风险', '较大', '临时用电', 'test');
  Add_('BB-56237', '塔吊限位器失效，存在机械伤害', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56238', '施工电梯门锁损坏', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56239', '钢筋加工机缺少防护罩', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56240', '切割机无防护挡板', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56241', '起重机钢丝绳断股', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56242', '搅拌机传动部位无防护', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56243', '施工电梯超载运行', '机械伤害', '较大', '设备防护', 'train');
  Add_('BB-56244', '塔吊限位正常，但钢丝绳磨损', '机械伤害', '较大', '设备防护', 'dev');
  Add_('BB-56245', '机械防护缺失，已停机整改', '机械伤害', '较大', '设备防护', 'dev');
  Add_('BB-56246', '塔吊限位器失效', '机械伤害', '较大', '设备防护', 'test');
  Add_('BB-56247', '施工电梯门锁损坏', '机械伤害', '较大', '设备防护', 'test');
  Add_('BB-56248', '钢筋加工机缺少防护罩', '机械伤害', '较大', '设备防护', 'test');
  Add_('BB-56249', '施工现场消防通道被占用', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56250', '灭火器过期，压力不足', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56251', '动火作业无审批，无看火人', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56252', '易燃材料堆放靠近动火区', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56253', '临时消防水源缺失', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56254', '宿舍违规使用大功率电器', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56255', '消防栓被材料遮挡', '消防隐患', '重大', '消防缺失', 'train');
  Add_('BB-56256', '灭火器过期，但已更换', '消防隐患', '重大', '消防缺失', 'dev');
  Add_('BB-56257', '动火作业有审批，看火人脱岗', '消防隐患', '重大', '消防缺失', 'dev');
  Add_('BB-56258', '灭火器过期，压力不足', '消防隐患', '重大', '消防缺失', 'test');
  Add_('BB-56259', '动火作业无审批，无看火人', '消防隐患', '重大', '消防缺失', 'test');
  Add_('BB-56260', '消防栓被材料遮挡', '消防隐患', '重大', '消防缺失', 'test');
  Add_('BB-56261', '现场防护齐全，未发现隐患', '无隐患', '低', '无异常', 'train');
  Add_('BB-56262', '临边防护到位，安全带佩戴规范', '无隐患', '低', '无异常', 'train');
  Add_('BB-56263', '配电箱漏保有效，线路规范', '无隐患', '低', '无异常', 'train');
  Add_('BB-56264', '塔吊限位器正常，维保记录齐全', '无隐患', '低', '无异常', 'train');
  Add_('BB-56265', '消防通道畅通，灭火器有效', '无隐患', '低', '无异常', 'train');
  Add_('BB-56266', '基坑支护稳定，监测正常', '无隐患', '低', '无异常', 'train');
  Add_('BB-56267', '巡检完成，现场无隐患', '无隐患', '低', '无异常', 'train');
  Add_('BB-56268', '现场基本规范，有一处材料堆放', '无隐患', '低', '无异常', 'dev');
  Add_('BB-56269', '防护齐全，但巡查记录待补', '无隐患', '低', '无异常', 'dev');
  Add_('BB-56270', '现场防护齐全，未发现隐患', '无隐患', '低', '无异常', 'test');
  Add_('BB-56271', '消防通道畅通，灭火器有效', '无隐患', '低', '无异常', 'test');
  Add_('BB-56272', '基坑支护稳定，监测正常', '无隐患', '低', '无异常', 'test');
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

function THazardDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure THazardDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: THazardTicket;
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
            { The preset is the 高 tier of the four (紧急/高/中/低).  Note the reply
              prefix keys off 紧急 instead, so 紧急 rows are a strict subset of this
              preset - the button shows the wider dispatch pile. }
            Hit := P.Urgency = '重大';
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

procedure THazardDesk.BuildSplits_;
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

function THazardDesk.TrainIndexes_: TArray<Integer>;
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

procedure THazardDesk.TrainCurrent_;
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

procedure THazardDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure THazardDesk.EvalRules_;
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

procedure THazardDesk.EvalInitial_;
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

procedure THazardDesk.EvalCurrent_;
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
procedure THazardDesk.BuildErrorRows_;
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

procedure THazardDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure THazardDesk.Run_;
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

procedure THazardDesk.ApplyActiveLearning;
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

procedure THazardDesk.ResetModel;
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

procedure THazardDesk.TrainNow;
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

function THazardDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function THazardDesk.LabelOfRow_(const Row: Integer): string;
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

function THazardDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function THazardDesk.ConfOfRow_(const Row: Integer): Double;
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

function THazardDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function THazardDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ Five cards, because this desk has five numbers worth watching: how much data
  there is, how the split is shaped, what keywords alone get, what the first
  model got, and where the loop has taken it.  The source form had six free
  labels and no baseline card; the port shows the baseline explicitly because a
  closed loop is meaningless without its starting point. }
function THazardDesk.Kpi(const Index: Integer): THazardKpi;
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
        Result.Caption := '隐患类型准确率';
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

function THazardDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function THazardDesk.Column(const Index: Integer): THazardColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '安全隐患文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '隐患类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function THazardDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THazardDesk.Bar(const Index: Integer): THazardBar;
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

function THazardDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function THazardDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THazardDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function THazardDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THazardDesk.Cell(const Row, Col: Integer): string;
var
  P: THazardTicket;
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
function THazardDesk.Detail(const Row: Integer): string;
var
  H: THazardTicket;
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
    '隐患类型：' + H.Intent + sLineBreak +
    '风险等级：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '处置组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function THazardDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,安全隐患文本,隐患类型,严重度,根因,整改科室,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条现场隐患到 %s', [Length(FTickets), FileName]);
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

function THazardDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=site_safety_hazard' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  安全隐患定级闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function THazardDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动分派结果】' + sLineBreak +
    '隐患类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '风险等级：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 处置组：' + FCurTeam +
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

function THazardDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function THazardDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function THazardDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function THazardDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THazardDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function THazardDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function THazardDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function THazardDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function THazardDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function THazardDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function THazardDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function THazardDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function THazardDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function THazardDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function THazardDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function THazardDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function THazardDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,安全隐患文本,隐患类型,风险等级,根因,划分. }
procedure THazardDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条现场隐患', [ExtractFileName(FileName),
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
