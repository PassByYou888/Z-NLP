{
  _563_PvCore.pas - pharmacovigilance individual case report triage desk with a
  closed NLP loop, Lazarus/FPC port of _563_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw case narrative -> report class +
  seriousness tier + root cause + handling group -> labelled data -> keyword
  baseline -> trained model -> fixed test metrics -> low confidence review queue
  -> reviewer feedback on the dev split -> retrain -> delta.  The classifier is a
  real multinomial naive Bayes over character bigrams, trained in process on the 42
  built-in training rows, and every percentage is measured on the same fixed 18 row
  test split.

  Domain shape (same engine as _547.._562, other business):
    * six report classes (严重非预期/严重预期/非严重非预期/非严重预期/信息不全/重复报告)
      and five handling groups - 药物警戒医师 covers two classes, which is what the
      source routing table says (药物警戒医师/医学评估组/数据管理组/随访组);
    * four root causes only (严重性判定/预期性判定/信息缺失/重复报告): the source
      GuardRoot_ emits 预期性判定 from three different branches, so four is the real
      cardinality and the port does not pad it to six;
    * 72 case reports BB-56301..BB-56372, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases;
    * the seriousness tier is the ordinary 紧急/高/中/低 scale (12 / 12 / 24 / 24),
      unlike 562, so the guard urgency keywords do fire here;
    * the reply prefix fires on 紧急 with 【加急上报】;
    * the detail card labels the class 报告类型 and the group 处理组;
    * KpiCount = 4, exactly as the source screen.

  Baseline quality: the source rule chain is honestly weak on this corpus - the
  labelled-serious branch is tested before the benign branch, so 说明书记载的轻度腹泻
  and 标签列明的头晕 come out 严重预期 while the label says 非严重预期, and 未列 in the
  seriousness branch steals rows from the benign class.  The port keeps that order
  (it is the source behaviour and the reason the demo has a story) and pins the
  measured 72% instead of quietly improving the rules.

  Rule order: RuleIntent_ tests 严重非预期 -> 严重预期 -> 非严重非预期 -> 非严重预期
  -> 信息不全 -> 重复报告, with 重复报告 as the fallback.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 重复报告.
}
unit _563_PvCore;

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
  TPvTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TPvKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TPvColumn = record
    Title: string;
    Width: Double;
  end;

  TPvBar = record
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
  TPvDesk = class
  private
    FTickets: array of TPvTicket;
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
    function Kpi(const Index: Integer): TPvKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TPvColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TPvBar;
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
  { The six pharmacovigilance report classes, in the order the source IntentList
    audits them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '严重非预期', '严重预期', '非严重非预期', '非严重预期', '信息不全', '重复报告');
  { Six root causes in the guard branch order - the clean case is tested FIRST
    in this desk, so 无异常 heads the array. }
  { Four root causes, not six: the source GuardRoot_ only ever emits four
    distinct values (预期性判定 covers three classes), so the port declares what
    the data actually contains instead of padding the array. }
  C_ROOT_COUNT = 4;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '严重性判定', '预期性判定', '信息缺失', '重复报告');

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
  { The 12 phrases the agent highlights on a case report: the outcome words
    (休克/肝衰竭), the labelling words (未列/说明书记载/已知/标签), the benign
    events (皮疹/恶心), the intake gaps (信息不全/缺少) and the duplicate words
    (重复报告/病例编号). }
  KEY_PHRASES: array[0..11] of string = (
    '过敏性休克', '肝衰竭', '未列', '说明书记载', '已知', '标签',
    '皮疹', '恶心', '信息不全', '缺少', '重复报告', '病例编号');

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
{ Keyword baseline: the source tests seriousness first, then expectedness, then
  the benign events, then the intake gaps, and 重复报告 is the fallback.  The
  chain deliberately overlaps -- 说明书记载 appears in two branches -- so the
  earlier branch wins and the baseline loses exactly the rows where a benign,
  labelled event is caught by the labelled-serious branch first. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '休克') or ContainsText_(Text_, '肝衰竭') or ContainsText_(Text_, ' Stevens') or ContainsText_(Text_, '剥脱性皮炎') or ContainsText_(Text_, '喉头水肿') or ContainsText_(Text_, '血小板减少') or ContainsText_(Text_, 'ICU') or ContainsText_(Text_, '抢救') or ContainsText_(Text_, '未列') or ContainsText_(Text_, '非预期') then
      Result := '严重非预期'
  else if ContainsText_(Text_, '说明书记载') or ContainsText_(Text_, '已知') or ContainsText_(Text_, '标签列明') or ContainsText_(Text_, '同类药') or ContainsText_(Text_, '预期') or ContainsText_(Text_, '警告') or ContainsText_(Text_, '骨髓抑制') or ContainsText_(Text_, 'QT延长') or ContainsText_(Text_, '肝毒性') then
      Result := '严重预期'
  else if ContainsText_(Text_, '皮疹') or ContainsText_(Text_, '恶心') or ContainsText_(Text_, '头晕') or ContainsText_(Text_, '腹泻') or ContainsText_(Text_, '瘙痒') or ContainsText_(Text_, '轻度') or ContainsText_(Text_, '未住院') or ContainsText_(Text_, '非严重') or ContainsText_(Text_, '未列') then
      Result := '非严重非预期'
  else if ContainsText_(Text_, '说明书记载') or ContainsText_(Text_, '已知') or ContainsText_(Text_, '标签') or ContainsText_(Text_, '常见') or ContainsText_(Text_, '轻度') or ContainsText_(Text_, '预期') then
      Result := '非严重预期'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未填') or ContainsText_(Text_, '信息不全') or ContainsText_(Text_, '无剂量') or ContainsText_(Text_, '无时间') or ContainsText_(Text_, '无转归') or ContainsText_(Text_, '无法评估') then
      Result := '信息不全'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '同一病例') or ContainsText_(Text_, '已上报') or ContainsText_(Text_, '病例编号') or ContainsText_(Text_, '合并') or ContainsText_(Text_, '重复报告') then
      Result := '重复报告'
  else
      Result := '重复报告';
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
{ Root-cause guard: the same chain read as a cause instead of a class.
  Seriousness words -> 严重性判定, expectedness words (and the benign events that
  must be checked against the label) -> 预期性判定, intake gaps -> 信息缺失,
  duplicate words -> 重复报告.  There is no clean branch in this domain: every
  report has a cause, so Found is only False when nothing matches at all. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '休克') or ContainsText_(Text_, '肝衰竭') or ContainsText_(Text_, ' Stevens') or ContainsText_(Text_, '剥脱性皮炎') or ContainsText_(Text_, '喉头水肿') or ContainsText_(Text_, '血小板减少') or ContainsText_(Text_, 'ICU') or ContainsText_(Text_, '抢救') or ContainsText_(Text_, '未列') or ContainsText_(Text_, '非预期') then
      Result := '严重性判定'
  else if ContainsText_(Text_, '说明书记载') or ContainsText_(Text_, '已知') or ContainsText_(Text_, '标签列明') or ContainsText_(Text_, '同类药') or ContainsText_(Text_, '预期') or ContainsText_(Text_, '警告') or ContainsText_(Text_, '骨髓抑制') or ContainsText_(Text_, 'QT延长') or ContainsText_(Text_, '肝毒性') then
      Result := '预期性判定'
  else if ContainsText_(Text_, '皮疹') or ContainsText_(Text_, '恶心') or ContainsText_(Text_, '头晕') or ContainsText_(Text_, '腹泻') or ContainsText_(Text_, '瘙痒') or ContainsText_(Text_, '轻度') or ContainsText_(Text_, '未住院') or ContainsText_(Text_, '非严重') or ContainsText_(Text_, '未列') then
      Result := '预期性判定'
  else if ContainsText_(Text_, '说明书记载') or ContainsText_(Text_, '已知') or ContainsText_(Text_, '标签') or ContainsText_(Text_, '常见') or ContainsText_(Text_, '轻度') or ContainsText_(Text_, '预期') then
      Result := '预期性判定'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未填') or ContainsText_(Text_, '信息不全') or ContainsText_(Text_, '无剂量') or ContainsText_(Text_, '无时间') or ContainsText_(Text_, '无转归') or ContainsText_(Text_, '无法评估') then
      Result := '信息缺失'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '同一病例') or ContainsText_(Text_, '已上报') or ContainsText_(Text_, '病例编号') or ContainsText_(Text_, '合并') or ContainsText_(Text_, '重复报告') then
      Result := '重复报告'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 无异常, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
{ Root cause baseline: again a pass-through to the guard with a fallback, and
  the fallback is 重复报告 because the source ends its chain there. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then Result := '重复报告';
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
{ Routing table: one desk per report class, in the source wording.  Two classes
  go to the same desk (药物警戒医师 handles both serious-unexpected and
  non-serious-unexpected), which is what the source says, so the port keeps the
  duplication instead of inventing a sixth desk. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '严重非预期' then Result := '药物警戒医师'
  else if Intent = '严重预期' then Result := '医学评估组'
  else if Intent = '非严重非预期' then Result := '药物警戒医师'
  else if Intent = '非严重预期' then Result := '数据管理组'
  else if Intent = '信息不全' then Result := '数据管理组'
  else if Intent = '重复报告' then Result := '随访组'
  else Result := '随访组';
end;

{ Suggested reply per hazard type, copied from the source wording.  Only the 重大
  tier is prefixed, and this desk's prefix is 【立即停工】.  Note the tier names:
  562 uses 重大 / 较大 / 低, not the 紧急 / 高 / 中 / 低 scale of 547..561, so the
  guard urgency code (which still tests 紧急/高/中 keywords) almost never fires and
  the urgency model supplies the tier. }
{ Suggested reply per report class, copied from the source wording.  Only the
  紧急 tier is prefixed, and this desk's prefix is 【加急上报】: in
  pharmacovigilance the clock, not the sorting order, is what the prefix is for. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '严重非预期' then
      Result := '立即按严重非预期上报，医学审核确认严重性和预期性，必要时加急随访。'
  else if Intent = '严重预期' then
      Result := '按严重预期上报，核对说明书和同类药已知风险，跟踪转归。'
  else if Intent = '非严重非预期' then
      Result := '按非严重非预期上报，记录事件、转归和关联性评价。'
  else if Intent = '非严重预期' then
      Result := '按非严重预期记录，核对标签后归档，按常规随访。'
  else if Intent = '信息不全' then
      Result := '退回补录，至少补齐患者信息、用药信息、事件描述、发生时间和转归。'
  else if Intent = '重复报告' then
      Result := '按病例编号合并，保留最早报告和最新随访，不重复计入安全数据库。'
  else
      Result := '按病例编号合并，保留最早报告和最新随访，不重复计入安全数据库。';
  if Urgency = '紧急' then
      Result := '【加急上报】' + Result;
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

{ ----------------------------------------------------------------- TPvDesk }

constructor TPvDesk.Create;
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

destructor TPvDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TPvDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TPvDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TPvDesk.Title: string;
begin
  Result := '药物警戒个例报告分诊闭环台';
end;

function TPvDesk.Headline: string;
begin
  Result := '从一份个例安全报告，到自动分诊、医学审核、标注、训练、评测和主动学习回灌，严重性与预期性在同一屏里看得见。';
end;

function TPvDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TPvDesk.ShortName: string;
begin
  Result := 'pharmacovig';
end;

function TPvDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TPvDesk.InputSample: string;
begin
  Result := '患者服药后出现过敏性休克，已住院';
end;

function TPvDesk.InfoText_: string;
begin
  Result := '适用场景：药企药物警戒、CRO、医学安全评估和监管报告。左侧分诊一份个例报告，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TPvDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TPvDesk.Error_: string;
begin
  Result := FError_;
end;

function TPvDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TPvDesk.Classify_(const T: string; out AConf: Double;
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

procedure TPvDesk.ProcessInput(const Text_: string);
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

procedure TPvDesk.SetDefaultInput_;
begin
  ProcessInput('患者服药后出现过敏性休克，已住院');
end;

procedure TPvDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled case reports: six classes, twelve each, seven train /
    two dev / three test per class.  The test rows are adversarial on
    purpose: a labelled serious event that also says 说明书记载, or a
    benign event that also says 已知, so the keyword baseline has to
    fail somewhere instead of being flattered by easy cases. }

  Add_('BB-56301', '患者服药后出现过敏性休克，已住院', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56302', '使用抗生素后发生 Stevens-Johnson 综合征', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56303', '服药后出现严重肝衰竭，需抢救', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56304', '抗癫痫药导致剥脱性皮炎，住ICU', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56305', '用药后发生严重血小板减少，伴出血', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56306', '首次使用该药即出现喉头水肿', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56307', '临床试验受试者发生严重过敏反应', '严重非预期', '紧急', '严重性判定', 'train');
  Add_('BB-56308', '患者服药后休克，但说明书已列出该反应', '严重非预期', '紧急', '严重性判定', 'dev');
  Add_('BB-56309', '严重过敏反应，但同类药已知风险', '严重非预期', '紧急', '严重性判定', 'dev');
  Add_('BB-56310', '服药后过敏性休克，已住院，说明书未列', '严重非预期', '紧急', '严重性判定', 'test');
  Add_('BB-56311', '抗生素治疗后严重肝衰竭', '严重非预期', '紧急', '严重性判定', 'test');
  Add_('BB-56312', '抗癫痫药致剥脱性皮炎，需抢救', '严重非预期', '紧急', '严重性判定', 'test');
  Add_('BB-56313', '说明书记载的过敏性休克', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56314', '标签列明的严重肝毒性反应', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56315', '已知的严重皮疹反应', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56316', '说明书警告的骨髓抑制', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56317', '同类药已知的喉头水肿', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56318', '已知的 QT 间期延长', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56319', '说明书列明的严重过敏反应', '严重预期', '高', '预期性判定', 'train');
  Add_('BB-56320', '严重反应，但说明书记载', '严重预期', '高', '预期性判定', 'dev');
  Add_('BB-56321', '已知肝毒性，但患者仍出现黄疸', '严重预期', '高', '预期性判定', 'dev');
  Add_('BB-56322', '说明书记载的过敏性休克', '严重预期', '高', '预期性判定', 'test');
  Add_('BB-56323', '同类药已知的严重皮疹', '严重预期', '高', '预期性判定', 'test');
  Add_('BB-56324', '标签列明的骨髓抑制', '严重预期', '高', '预期性判定', 'test');
  Add_('BB-56325', '服药后出现轻度皮疹，未停药', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56326', '用药后恶心呕吐，可耐受', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56327', '服药后头晕，休息后缓解', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56328', '出现腹泻，未住院', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56329', '皮肤瘙痒，无全身症状', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56330', '轻度肝功能异常，未住院', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56331', '服药后出现斑丘疹，未停药', '非严重非预期', '中', '预期性判定', 'train');
  Add_('BB-56332', '轻度皮疹，但说明书未列', '非严重非预期', '中', '预期性判定', 'dev');
  Add_('BB-56333', '恶心呕吐，但可自行缓解', '非严重非预期', '中', '预期性判定', 'dev');
  Add_('BB-56334', '服药后轻度皮疹，未住院', '非严重非预期', '中', '预期性判定', 'test');
  Add_('BB-56335', '用药后头晕，未住院', '非严重非预期', '中', '预期性判定', 'test');
  Add_('BB-56336', '出现瘙痒，未停药', '非严重非预期', '中', '预期性判定', 'test');
  Add_('BB-56337', '说明书记载的轻度皮疹', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56338', '标签列明的恶心', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56339', '已知的头晕反应', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56340', '常见腹泻，说明书记载', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56341', '说明书列明的瘙痒', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56342', '已知的轻度肝酶升高', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56343', '标签列明的轻度皮疹', '非严重预期', '低', '预期性判定', 'train');
  Add_('BB-56344', '轻度恶心，说明书记载', '非严重预期', '低', '预期性判定', 'dev');
  Add_('BB-56345', '已知皮疹，症状较轻', '非严重预期', '低', '预期性判定', 'dev');
  Add_('BB-56346', '说明书记载的轻度腹泻', '非严重预期', '低', '预期性判定', 'test');
  Add_('BB-56347', '标签列明的头晕', '非严重预期', '低', '预期性判定', 'test');
  Add_('BB-56348', '常见瘙痒，已知反应', '非严重预期', '低', '预期性判定', 'test');
  Add_('BB-56349', '报告缺少患者年龄和用药剂量', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56350', '未填写事件发生时间', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56351', '缺少药品批号和转归', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56352', '患者信息缺失，无法评估', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56353', '报告未提供用药起止时间', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56354', '缺少事件描述和严重性依据', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56355', '无转归信息，无法关闭病例', '信息不全', '中', '信息缺失', 'train');
  Add_('BB-56356', '报告基本完整，但缺用药剂量', '信息不全', '中', '信息缺失', 'dev');
  Add_('BB-56357', '有事件描述，但缺患者年龄', '信息不全', '中', '信息缺失', 'dev');
  Add_('BB-56358', '报告缺少用药剂量和发生时间', '信息不全', '中', '信息缺失', 'test');
  Add_('BB-56359', '未填转归，无法评估', '信息不全', '中', '信息缺失', 'test');
  Add_('BB-56360', '缺少药品批号', '信息不全', '中', '信息缺失', 'test');
  Add_('BB-56361', '同一病例重复上报，病例编号相同', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56362', '严重反应，随访内容与初始报告一致', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56363', '随访报告与初始报告重复', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56364', '同一患者两次提交相同报告', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56365', '病例编号重复，已合并', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56366', '初始报告和随访报告内容重复', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56367', '病例编号重复，已合并处理', '重复报告', '低', '重复报告', 'train');
  Add_('BB-56368', '严重过敏性休克，但该病例已在系统建档，按重复报告处理', '重复报告', '低', '重复报告', 'dev');
  Add_('BB-56369', '同一病例再次上报，编号一致', '重复报告', '低', '重复报告', 'dev');
  Add_('BB-56370', '严重过敏性休克，但该病例已在系统建档', '重复报告', '低', '重复报告', 'test');
  Add_('BB-56371', '同一患者重复提交，已合并', '重复报告', '低', '重复报告', 'test');
  Add_('BB-56372', '随访内容与初始报告重复', '重复报告', '低', '重复报告', 'test');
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

function TPvDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TPvDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TPvTicket;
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

procedure TPvDesk.BuildSplits_;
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

function TPvDesk.TrainIndexes_: TArray<Integer>;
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

procedure TPvDesk.TrainCurrent_;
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

procedure TPvDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TPvDesk.EvalRules_;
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

procedure TPvDesk.EvalInitial_;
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

procedure TPvDesk.EvalCurrent_;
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
procedure TPvDesk.BuildErrorRows_;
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

procedure TPvDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TPvDesk.Run_;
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

procedure TPvDesk.ApplyActiveLearning;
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

procedure TPvDesk.ResetModel;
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

procedure TPvDesk.TrainNow;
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

function TPvDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TPvDesk.LabelOfRow_(const Row: Integer): string;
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

function TPvDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TPvDesk.ConfOfRow_(const Row: Integer): Double;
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

function TPvDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TPvDesk.KpiCount: Integer;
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
function TPvDesk.Kpi(const Index: Integer): TPvKpi;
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
        Result.Caption := '报告类型准确率';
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

function TPvDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TPvDesk.Column(const Index: Integer): TPvColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '个例安全报告文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '报告类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TPvDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TPvDesk.Bar(const Index: Integer): TPvBar;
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

function TPvDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TPvDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TPvDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TPvDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TPvDesk.Cell(const Row, Col: Integer): string;
var
  P: TPvTicket;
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
function TPvDesk.Detail(const Row: Integer): string;
var
  H: TPvTicket;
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
    '报告类型：' + H.Intent + sLineBreak +
    '严重性：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '处理组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TPvDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,个例安全报告文本,报告类型,严重性,根因,处理组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 份个例报告到 %s', [Length(FTickets), FileName]);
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

function TPvDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=pharmacovigilance' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  药物警戒分诊闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TPvDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动分诊结果】' + sLineBreak +
    '报告类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '严重性：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 处理组：' + FCurTeam +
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

function TPvDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TPvDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TPvDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TPvDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TPvDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TPvDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TPvDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TPvDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TPvDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TPvDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TPvDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TPvDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TPvDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TPvDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TPvDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TPvDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TPvDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,个例安全报告文本,报告类型,严重性,根因,划分. }
procedure TPvDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 份个例报告', [ExtractFileName(FileName),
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
