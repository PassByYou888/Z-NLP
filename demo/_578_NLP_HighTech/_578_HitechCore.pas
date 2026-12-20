{
  _578_HitechCore.pas - high-tech enterprise recognition (高新技术企业认定) audit desk with
  a closed NLP loop, Lazarus/FPC port of _578_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: a recognition dossier -> audit verdict + risk tier
  + root cause + review group -> labelled corpus -> keyword baseline -> first naive Bayes
  model -> fixed test metrics -> low confidence review queue -> reviewer feedback on the
  dev split -> retrain -> delta.  The classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training rows; every percentage
  is measured on the same fixed 18 row test split.

  Domain shape, all of it read out of the Delphi source rather than invented:
    * six audit verdicts: 知识产权不足 / 研发费用占比不足 / 高新收入占比不足 /
      科技人员不足 / 材料缺失 / 认定通过;
    * five review groups for six verdicts: 研发费用占比不足 and 高新收入占比不足 both go
      to 财务组; 知识产权不足 -> 高新认定组, 科技人员不足 -> 人员组, 材料缺失 -> 受理组,
      认定通过 -> 认定组;
    * six root causes: 知识产权 / 研发费用 / 高新收入 / 科技人员 / 材料完整性 / 无异常;
    * 72 dossiers BB-57801..BB-57872, seven train / two dev / three test per verdict;
    * 28 highlight phrases from the source table, the trailing 尺寸 filler included;
    * risk tiers 高 36 / 中 24 / 低 12: 科技人员不足 and 材料缺失 are the 中 branches;
    * the detail card labels the verdict 审核结论, the tier 风险等级, the group 认定组;
    * KpiCount = 4, ColumnCount = 6.

  Rule order: 知识产权 -> 研发费用 -> 高新收入 -> 科技人员 -> 材料 -> 通过, with 认定通过
  as the fallback.  Note that 占比 is claimed by the expense branch, so every later
  "percentage" row that does not repeat its own headline word falls there first.
  GuardRoot_ walks the same ladder with the root spelling, so a misrouted row keeps a
  foreign root cause; that asymmetry is what the joint metric counts.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all adjacent
      character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * Reply_ prefixes 【优先核查】 on 高.
    * LoadDefault_ keeps the source row order, so the first row of every verdict is a
      training row and the last three are the fixed test rows.

  Baseline quality: 61% (11/18), measured.  Seven test rows are lost, and the cause is
  visible in the ladder itself: the expense branch owns both 占比 and 归集, so every later
  percentage row lands there first unless it repeats its own headline word.
    * 材料齐全，但高新技术产品收入占比不足 (r34) -> 研发费用占比不足;
    * 高新产品收入与技术无关 (r35) -> falls through every branch to 认定通过;
    * 收入归集错误 (r36) -> 研发费用占比不足, the expense branch owns 归集;
    * 材料齐全，但科技人员占比不足 (r46) -> 研发费用占比不足;
    * 缺少科技人员名单 (r60) -> 科技人员不足, the staff branch takes 科技人员 before
      the material branch can see 缺少;
    * 知识产权研发费用收入人员均符合 (r70) -> 知识产权不足, a clean row taking the
      first branch on the shared phrase 知识产权;
    * 研发费用占比达标 (r72) -> 研发费用占比不足, because 达标 is only consulted after
      the branch already fired.

  Root cause: 占比 and 归集 are generic ratio words that belong to the 研发费用 branch but
  describe all three quantitative criteria.  The model tolerates that because the review
  pass corrects the label; the guard does not, which is why the joint metric trails.

  The trap in RunChecks pins the r35 mechanism: 高新产品收入与技术无关 gets the verdict
  高新收入占比不足 from the model but the guard root 高新收入 with 财务组, so the verdict
  axis falls through to 认定通过 while the root axis still lands on the income branch.
  Verdict accuracy therefore converges to 94% after the review pass while the joint metric
  moves 50% -> 67%.
}
unit _578_HitechCore;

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
  THitechTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  THitechKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  THitechColumn = record
    Title: string;
    Width: Double;
  end;

  THitechBar = record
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
  THitechDesk = class
  private
    FTickets: array of THitechTicket;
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
    function Kpi(const Index: Integer): THitechKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): THitechColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): THitechBar;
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
    '知识产权不足', '研发费用占比不足', '高新收入占比不足', '科技人员不足', '材料缺失', '认定通过');
  { Six root causes, one per guard branch.  Where a root is spelled differently
    from its verdict the source table is followed literally. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '知识产权', '研发费用', '高新收入', '科技人员', '材料完整性', '无异常');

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
  { The 28 highlight phrases of the source table, verbatim. }
  KEY_PHRASES: array[0..27] of string = (
    '知识产权不足', '知识产权', '专利', '权属', '核心', '研发费用占比不足', '研发费用', '占比', '归集', '辅助账', '高新收入占比不足',
    '高新收入', '高新技术产品', '收入归集', '科技人员不足', '科技人员', '社保', '学历', '材料缺失', '缺少', '未提供', '证书', '立项',
    '认定通过', '达标', '齐全', '权属清晰', '尺寸');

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
  if ContainsText_(Text_, '知识产权') or ContainsText_(Text_, '专利') or ContainsText_(Text_, '权属') or ContainsText_(Text_, '核心') or ContainsText_(Text_, '发明') or ContainsText_(Text_, '受让') or ContainsText_(Text_, '关联') then
      Result := '知识产权不足'
  else if ContainsText_(Text_, '研发费用') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '归集') or ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '生产成本') or ContainsText_(Text_, '人员工资') or ContainsText_(Text_, '比例') then
      Result := '研发费用占比不足'
  else if ContainsText_(Text_, '高新收入') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '高新技术产品') or ContainsText_(Text_, '收入归集') or ContainsText_(Text_, '技术转让') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '合同') then
      Result := '高新收入占比不足'
  else if ContainsText_(Text_, '科技人员') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '社保') or ContainsText_(Text_, '学历') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '研发人员') or ContainsText_(Text_, '岗位') then
      Result := '科技人员不足'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '证书') or ContainsText_(Text_, '立项') or ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '收入证明') or ContainsText_(Text_, '审计报告') then
      Result := '材料缺失'
  else if ContainsText_(Text_, '认定通过') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '权属清晰') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '审计') or ContainsText_(Text_, '无异常') then
      Result := '认定通过'
  else
      Result := '认定通过';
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
  if ContainsText_(Text_, '知识产权') or ContainsText_(Text_, '专利') or ContainsText_(Text_, '权属') or ContainsText_(Text_, '核心') or ContainsText_(Text_, '发明') or ContainsText_(Text_, '受让') or ContainsText_(Text_, '关联') then
      Result := '知识产权'
  else if ContainsText_(Text_, '研发费用') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '归集') or ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '生产成本') or ContainsText_(Text_, '人员工资') or ContainsText_(Text_, '比例') then
      Result := '研发费用'
  else if ContainsText_(Text_, '高新收入') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '高新技术产品') or ContainsText_(Text_, '收入归集') or ContainsText_(Text_, '技术转让') or ContainsText_(Text_, '凭证') or ContainsText_(Text_, '合同') then
      Result := '高新收入'
  else if ContainsText_(Text_, '科技人员') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '社保') or ContainsText_(Text_, '学历') or ContainsText_(Text_, '工时') or ContainsText_(Text_, '研发人员') or ContainsText_(Text_, '岗位') then
      Result := '科技人员'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '证书') or ContainsText_(Text_, '立项') or ContainsText_(Text_, '辅助账') or ContainsText_(Text_, '收入证明') or ContainsText_(Text_, '审计报告') then
      Result := '材料完整性'
  else if ContainsText_(Text_, '认定通过') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '权属清晰') or ContainsText_(Text_, '占比') or ContainsText_(Text_, '审计') or ContainsText_(Text_, '无异常') then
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
  if Intent = '知识产权不足' then Result := '高新认定组'
  else if Intent = '研发费用占比不足' then Result := '财务组'
  else if Intent = '高新收入占比不足' then Result := '财务组'
  else if Intent = '科技人员不足' then Result := '人员组'
  else if Intent = '材料缺失' then Result := '受理组'
  else if Intent = '认定通过' then Result := '认定组'
  else Result := '认定组';
end;

function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '知识产权不足' then
      Result := '核对知识产权数量、权属、关联性和有效性，不足的退回补正。'
  else if Intent = '研发费用占比不足' then
      Result := '核对研发费用归集、占比和辅助账，占比不达标的退回。'
  else if Intent = '高新收入占比不足' then
      Result := '核对高新产品收入、技术关联和收入凭证，占比不达标的退回。'
  else if Intent = '科技人员不足' then
      Result := '核对科技人员名单、社保、学历和工时，占比不足的退回。'
  else if Intent = '材料缺失' then
      Result := '一次性告知补正清单，补齐证书、立项、辅助账和收入证明。'
  else if Intent = '认定通过' then
      Result := '知识产权、研发费用、高新收入和科技人员均达标后通过。'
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

{ ----------------------------------------------------------------- THitechDesk }

constructor THitechDesk.Create;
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

destructor THitechDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure THitechDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure THitechDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function THitechDesk.Title: string;
begin
  Result := '高新技术企业认定审核闭环台';
end;

function THitechDesk.Headline: string;
begin
  Result := '从一套高新技术企业认定材料，到自动审核、补正、标注、训练、评测和主动学习回灌，知识产权、研发费用、高新收入和科技人员在同一屏里看得见。';
end;

function THitechDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function THitechDesk.ShortName: string;
begin
  Result := 'hightech';
end;

function THitechDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function THitechDesk.InputSample: string;
begin
  Result := '核心知识产权数量不足';
end;

function THitechDesk.InfoText_: string;
begin
  Result := '适用场景：科技部门高新认定、申报代理和企业科技管理。左侧审核一套认定材料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function THitechDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function THitechDesk.Error_: string;
begin
  Result := FError_;
end;

function THitechDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function THitechDesk.Classify_(const T: string; out AConf: Double;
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

procedure THitechDesk.ProcessInput(const Text_: string);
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

procedure THitechDesk.SetDefaultInput_;
begin
  ProcessInput('核心知识产权数量不足');
end;

procedure THitechDesk.LoadDefault;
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
  Add_('BB-57801', '核心知识产权数量不足', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57802', '知识产权与主营产品无关', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57803', '缺少发明专利', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57804', '知识产权权属不清', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57805', '实用新型不足以支撑', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57806', '知识产权已失效', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57807', '受让知识产权未备案', '知识产权不足', '高', '知识产权', 'train');
  Add_('BB-57808', '申报材料齐全，但核心知识产权是五年前买的，按知识产权不足处理', '知识产权不足', '高', '知识产权', 'dev');
  Add_('BB-57809', '有专利，但权属不清', '知识产权不足', '高', '知识产权', 'dev');
  Add_('BB-57810', '申报材料齐全，但核心知识产权是五年前买的', '知识产权不足', '高', '知识产权', 'test');
  Add_('BB-57811', '知识产权与主营产品无关', '知识产权不足', '高', '知识产权', 'test');
  Add_('BB-57812', '缺少发明专利', '知识产权不足', '高', '知识产权', 'test');
  Add_('BB-57813', '研发费用占比低于标准', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57814', '研发费用归集不实', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57815', '研发费用里混入生产成本', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57816', '研发人员工资未归集', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57817', '研发费用辅助账缺失', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57818', '其他费用超比例', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57819', '研发费用与研发项目不匹配', '研发费用占比不足', '高', '研发费用', 'train');
  Add_('BB-57820', '材料齐全，但研发费用占比低于标准', '研发费用占比不足', '高', '研发费用', 'dev');
  Add_('BB-57821', '辅助账完整，但归集不实', '研发费用占比不足', '高', '研发费用', 'dev');
  Add_('BB-57822', '材料齐全，但研发费用占比低于标准', '研发费用占比不足', '高', '研发费用', 'test');
  Add_('BB-57823', '研发费用归集不实', '研发费用占比不足', '高', '研发费用', 'test');
  Add_('BB-57824', '研发费用里混入生产成本', '研发费用占比不足', '高', '研发费用', 'test');
  Add_('BB-57825', '高新技术产品收入占比不足', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57826', '高新产品收入与技术无关', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57827', '收入归集错误', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57828', '高新产品收入未达60%', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57829', '技术转让收入占比过高', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57830', '收入凭证缺失', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57831', '高新产品销售合同不符', '高新收入占比不足', '高', '高新收入', 'train');
  Add_('BB-57832', '材料齐全，但高新技术产品收入占比不足', '高新收入占比不足', '高', '高新收入', 'dev');
  Add_('BB-57833', '收入清单完整，但归集错误', '高新收入占比不足', '高', '高新收入', 'dev');
  Add_('BB-57834', '材料齐全，但高新技术产品收入占比不足', '高新收入占比不足', '高', '高新收入', 'test');
  Add_('BB-57835', '高新产品收入与技术无关', '高新收入占比不足', '高', '高新收入', 'test');
  Add_('BB-57836', '收入归集错误', '高新收入占比不足', '高', '高新收入', 'test');
  Add_('BB-57837', '科技人员占比不足', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57838', '科技人员名单与社保不符', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57839', '研发人员学历不符', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57840', '科技人员兼职未证明', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57841', '科技人员工时记录缺失', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57842', '人员数量不足', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57843', '科技人员岗位不符', '科技人员不足', '中', '科技人员', 'train');
  Add_('BB-57844', '材料齐全，但科技人员占比不足', '科技人员不足', '中', '科技人员', 'dev');
  Add_('BB-57845', '人员名单完整，但社保不符', '科技人员不足', '中', '科技人员', 'dev');
  Add_('BB-57846', '材料齐全，但科技人员占比不足', '科技人员不足', '中', '科技人员', 'test');
  Add_('BB-57847', '科技人员名单与社保不符', '科技人员不足', '中', '科技人员', 'test');
  Add_('BB-57848', '科技人员工时记录缺失', '科技人员不足', '中', '科技人员', 'test');
  Add_('BB-57849', '缺少知识产权证书', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57850', '未提供研发项目立项报告', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57851', '缺少研发费用辅助账', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57852', '未提交高新产品收入证明', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57853', '缺少科技人员名单', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57854', '申请材料未盖章', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57855', '缺少审计报告', '材料缺失', '中', '材料完整性', 'train');
  Add_('BB-57856', '材料基本齐全，但缺立项报告', '材料缺失', '中', '材料完整性', 'dev');
  Add_('BB-57857', '有证书，但缺辅助账', '材料缺失', '中', '材料完整性', 'dev');
  Add_('BB-57858', '材料基本齐全，但缺立项报告', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-57859', '未提交高新产品收入证明', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-57860', '缺少科技人员名单', '材料缺失', '中', '材料完整性', 'test');
  Add_('BB-57861', '知识产权研发费用收入人员均符合', '认定通过', '低', '无异常', 'train');
  Add_('BB-57862', '申报材料齐全', '认定通过', '低', '无异常', 'train');
  Add_('BB-57863', '研发费用占比达标', '认定通过', '低', '无异常', 'train');
  Add_('BB-57864', '高新收入占比达标', '认定通过', '低', '无异常', 'train');
  Add_('BB-57865', '科技人员占比达标', '认定通过', '低', '无异常', 'train');
  Add_('BB-57866', '知识产权权属清晰', '认定通过', '低', '无异常', 'train');
  Add_('BB-57867', '认定审查通过', '认定通过', '低', '无异常', 'train');
  Add_('BB-57868', '材料齐全，但有一份附件待补', '认定通过', '低', '无异常', 'dev');
  Add_('BB-57869', '审核通过，已公示', '认定通过', '低', '无异常', 'dev');
  Add_('BB-57870', '知识产权研发费用收入人员均符合', '认定通过', '低', '无异常', 'test');
  Add_('BB-57871', '申报材料齐全', '认定通过', '低', '无异常', 'test');
  Add_('BB-57872', '研发费用占比达标', '认定通过', '低', '无异常', 'test');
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

function THitechDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure THitechDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: THitechTicket;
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

procedure THitechDesk.BuildSplits_;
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

function THitechDesk.TrainIndexes_: TArray<Integer>;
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

procedure THitechDesk.TrainCurrent_;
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

procedure THitechDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure THitechDesk.EvalRules_;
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

procedure THitechDesk.EvalInitial_;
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

procedure THitechDesk.EvalCurrent_;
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
procedure THitechDesk.BuildErrorRows_;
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

procedure THitechDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure THitechDesk.Run_;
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

procedure THitechDesk.ApplyActiveLearning;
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

procedure THitechDesk.ResetModel;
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

procedure THitechDesk.TrainNow;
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

function THitechDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function THitechDesk.LabelOfRow_(const Row: Integer): string;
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

function THitechDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function THitechDesk.ConfOfRow_(const Row: Integer): Double;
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

function THitechDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function THitechDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function THitechDesk.Kpi(const Index: Integer): THitechKpi;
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

function THitechDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function THitechDesk.Column(const Index: Integer): THitechColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '认定材料文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function THitechDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THitechDesk.Bar(const Index: Integer): THitechBar;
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

function THitechDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function THitechDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THitechDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function THitechDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THitechDesk.Cell(const Row, Col: Integer): string;
var
  P: THitechTicket;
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
function THitechDesk.Detail(const Row: Integer): string;
var
  H: THitechTicket;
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
    '认定组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function THitechDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,认定材料文本,审核结论,风险等级,根因,认定组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套认定材料到 %s', [Length(FTickets), FileName]);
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

function THitechDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=high_tech_recognition' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  高新技术企业认定审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function THitechDesk.CurrentResultText_: string;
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

function THitechDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function THitechDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function THitechDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function THitechDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THitechDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function THitechDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function THitechDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function THitechDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function THitechDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function THitechDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function THitechDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function THitechDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function THitechDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function THitechDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function THitechDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function THitechDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function THitechDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV whose header reads 编号,认定材料文本,审核结论,风险等级,根因,认定组. }
procedure THitechDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套认定材料', [ExtractFileName(FileName),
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