{
  _560_GasCore.pas - gas meter reading exception review desk with a closed NLP
  loop, Lazarus/FPC port of _560_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw exception text -> exception type +
  risk tier + root cause + handling crew -> labelled data -> keyword baseline ->
  trained model -> fixed test metrics -> low confidence review queue -> reviewer
  feedback on the dev split -> retrain -> delta.  The classifier is a real
  multinomial naive Bayes over character bigrams, trained in process on the 42
  built-in training rows, and every percentage is measured on the same fixed 18
  row test split.

  Domain shape (same engine as _547.._559, other business):
    * six exception types (表具故障/抄表错误/燃气泄漏/私自改管/费用争议/正常抄表) and
      six crews (表具组/抄表组/抢修组/稽查组/客服组/复核组);
    * six root causes (无异常/泄漏隐患/违规改管/表具卡滞/估抄错抄/计费争议) - the clean
      case is tested first here, so 无异常 heads both the guard and the array;
    * 72 exceptions BB-56001..BB-56072, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases;
    * the reply prefix fires on 紧急 with 【立即抢修】;
    * the detail card labels the tier 风险等级 and the crew 处置班组;
    * KpiCount = 4, exactly as the source screen.

  Rule order: RuleIntent_ tests 正常抄表 -> 燃气泄漏 -> 私自改管 -> 表具故障 -> 抄表错误
  -> 费用争议.  Safety outranks money and the meter, and the clean case outranks
  everything, which is the opposite of 547..555 and the same pattern as 559.

  Engine note that every triage pin depends on: the verdict comes from the trained
  model only (Classify_ calls FIntentModel.Predict); the risk tier and the root
  cause are guard-first with a model fallback.  Expect probe texts without an
  urgency keyword to still report 高/中 - that is the urgency model talking.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
}
unit _560_GasCore;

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
  TGasTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TGasKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TGasColumn = record
    Title: string;
    Width: Double;
  end;

  TGasBar = record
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
  TGasDesk = class
  private
    FTickets: array of TGasTicket;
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
    function Kpi(const Index: Integer): TGasKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TGasColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TGasBar;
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
  { The six exception types, in the order IntentList audits them: meter fault,
    reading error, leak, illegal pipe work, fee dispute, and a clean reading. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '表具故障', '抄表错误', '燃气泄漏', '私自改管', '费用争议', '正常抄表');
  { Six root causes, in the guard branch order - the clean case is tested FIRST
    in this desk, so 无异常 heads the array. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '无异常', '泄漏隐患', '违规改管', '表具卡滞', '估抄错抄', '计费争议');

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
  { The 12 phrases the agent highlights on a gas exception: the product
    (燃气/用气/气费/账单), the meter (气表/抄表), the danger (泄漏/漏气/阀门/抢修),
    the pipe work (改管) and the inspection (安检). }
  KEY_PHRASES: array[0..11] of string = (
    '燃气', '气表', '抄表', '泄漏', '漏气', '改管',
    '气费', '账单', '抢修', '安检', '用气', '阀门');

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
  if ContainsText_(Text_, '读数正常') or ContainsText_(Text_, '账单正常') or ContainsText_(Text_, '底数已更新') or ContainsText_(Text_, '结清') or ContainsText_(Text_, '校验合格') or ContainsText_(Text_, '无泄漏') or ContainsText_(Text_, '与表具一致') or ContainsText_(Text_, '抄表无误') then
      Result := '正常抄表'
  else if ContainsText_(Text_, '燃气味') or ContainsText_(Text_, '泄漏') or ContainsText_(Text_, '漏气') or ContainsText_(Text_, '浓度超标') or ContainsText_(Text_, '报警器报警') or ContainsText_(Text_, '软管老化') or ContainsText_(Text_, '接口漏气') or ContainsText_(Text_, '阀门关闭不严') then
      Result := '燃气泄漏'
  else if ContainsText_(Text_, '私自改') or ContainsText_(Text_, '私接') or ContainsText_(Text_, '暗埋') or ContainsText_(Text_, '移位') or ContainsText_(Text_, '未报备') or ContainsText_(Text_, '自行加装') or ContainsText_(Text_, '延长') or ContainsText_(Text_, '三通') then
      Result := '私自改管'
  else if ContainsText_(Text_, '燃气表不走字') or ContainsText_(Text_, '卡滞') or ContainsText_(Text_, '电池') or ContainsText_(Text_, '错误代码') or ContainsText_(Text_, '齿轮') or ContainsText_(Text_, '死机') or ContainsText_(Text_, '表具故障') then
      Result := '表具故障'
  else if ContainsText_(Text_, '估抄') or ContainsText_(Text_, '抄表数据') or ContainsText_(Text_, '漏抄') or ContainsText_(Text_, '看错表盘') or ContainsText_(Text_, '底数未更新') or ContainsText_(Text_, '抄表周期') or ContainsText_(Text_, '抄表照片') then
      Result := '抄表错误'
  else if ContainsText_(Text_, '燃气费') or ContainsText_(Text_, '气价') or ContainsText_(Text_, '重复扣款') or ContainsText_(Text_, '分摊') or ContainsText_(Text_, '短信') or ContainsText_(Text_, '停气期间') or ContainsText_(Text_, '违约金') or ContainsText_(Text_, '账单不符') then
      Result := '费用争议'
  else
      Result := '正常抄表';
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



{ Root-cause guard: a clean reading -> 无异常, gas smell words -> 泄漏隐患, illegal
pipe words -> 违规改管, meter words -> 表具卡滞, reading words -> 估抄错抄, money
words -> 计费争议.  The clean branch is tested FIRST (读数正常/账单正常/校验合格/
无泄漏/抄表无误), and RuleIntent_ walks the same order, so 正常抄表 outranks every
other type as soon as a text carries a positive phrase. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '读数正常') or ContainsText_(Text_, '账单正常') or ContainsText_(Text_, '底数已更新') or ContainsText_(Text_, '结清') or ContainsText_(Text_, '校验合格') or ContainsText_(Text_, '无泄漏') or ContainsText_(Text_, '与表具一致') or ContainsText_(Text_, '抄表无误') then
      Result := '无异常'
  else if ContainsText_(Text_, '燃气味') or ContainsText_(Text_, '泄漏') or ContainsText_(Text_, '漏气') or ContainsText_(Text_, '浓度超标') or ContainsText_(Text_, '报警器报警') or ContainsText_(Text_, '软管老化') or ContainsText_(Text_, '接口漏气') or ContainsText_(Text_, '阀门关闭不严') then
      Result := '泄漏隐患'
  else if ContainsText_(Text_, '私自改') or ContainsText_(Text_, '私接') or ContainsText_(Text_, '暗埋') or ContainsText_(Text_, '移位') or ContainsText_(Text_, '未报备') or ContainsText_(Text_, '自行加装') or ContainsText_(Text_, '延长') or ContainsText_(Text_, '三通') then
      Result := '违规改管'
  else if ContainsText_(Text_, '燃气表不走字') or ContainsText_(Text_, '卡滞') or ContainsText_(Text_, '电池') or ContainsText_(Text_, '错误代码') or ContainsText_(Text_, '齿轮') or ContainsText_(Text_, '死机') or ContainsText_(Text_, '表具故障') then
      Result := '表具卡滞'
  else if ContainsText_(Text_, '估抄') or ContainsText_(Text_, '抄表数据') or ContainsText_(Text_, '漏抄') or ContainsText_(Text_, '看错表盘') or ContainsText_(Text_, '底数未更新') or ContainsText_(Text_, '抄表周期') or ContainsText_(Text_, '抄表照片') then
      Result := '估抄错抄'
  else if ContainsText_(Text_, '燃气费') or ContainsText_(Text_, '气价') or ContainsText_(Text_, '重复扣款') or ContainsText_(Text_, '分摊') or ContainsText_(Text_, '短信') or ContainsText_(Text_, '停气期间') or ContainsText_(Text_, '违约金') or ContainsText_(Text_, '账单不符') then
      Result := '计费争议'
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
  if Intent = '表具故障' then Result := '表具组'
  else if Intent = '抄表错误' then Result := '抄表组'
  else if Intent = '燃气泄漏' then Result := '抢修组'
  else if Intent = '私自改管' then Result := '稽查组'
  else if Intent = '费用争议' then Result := '客服组'
  else if Intent = '正常抄表' then Result := '复核组'
  else Result := '复核组';
end;

{ Suggested reply per exception type, copied from the source wording.  Only the 紧急
  tier is prefixed, and this desk's prefix is 【立即抢修】 - the fourth desk in the
  family that keys the prefix off 紧急 instead of 高 (556, 558, 559, 560). }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '表具故障' then
      Result := '表具组现场检查表具卡滞、电池和齿轮，必要时换表；换表后同步底数并复测。'
  else if Intent = '抄表错误' then
      Result := '抄表组调取抄表照片和底数，复核估抄、漏抄和录入；确认后重算气费。'
  else if Intent = '燃气泄漏' then
      Result := '抢修组立即上门检测、关阀通风，严禁动火；确认漏点后按抢修流程处置。'
  else if Intent = '私自改管' then
      Result := '稽查组现场拍照取证，核对报备和验收记录；违规改管先停气，整改验收后恢复。'
  else if Intent = '费用争议' then
      Result := '客服组核对表具、抄表和气价，重算账单；重复扣款原路退回，违约金按规则复核。'
  else if Intent = '正常抄表' then
      Result := '复核组确认表具、抄表和气费一致后结案；向客户推送用气明细。'
  else
      Result := '复核组确认表具、抄表和气费一致后结案；向客户推送用气明细。';
  if Urgency = '紧急' then
      Result := '【立即抢修】' + Result;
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

{ ----------------------------------------------------------------- TGasDesk }

constructor TGasDesk.Create;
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

destructor TGasDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TGasDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TGasDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TGasDesk.Title: string;
begin
  Result := '燃气抄表异常复核闭环台';
end;

function TGasDesk.Headline: string;
begin
  Result := '从一条燃气异常，到自动复核、抢修、标注、训练、评测和主动学习回灌，表具/抄表/泄漏问题在同一屏里看得见。';
end;

function TGasDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TGasDesk.ShortName: string;
begin
  Result := 'gasmeter';
end;

function TGasDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TGasDesk.InputSample: string;
begin
  Result := '燃气表不走字，但灶具正常用气';
end;

function TGasDesk.InfoText_: string;
begin
  Result := '适用场景：燃气公司客服、抄表复核、抢修调度和稽查。左侧复核一条燃气异常，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TGasDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TGasDesk.Error_: string;
begin
  Result := FError_;
end;

function TGasDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TGasDesk.Classify_(const T: string; out AConf: Double;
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

procedure TGasDesk.ProcessInput(const Text_: string);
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

procedure TGasDesk.SetDefaultInput_;
begin
  ProcessInput('燃气表不走字，但灶具正常用气');
end;

procedure TGasDesk.LoadDefault;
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

  Add_('BB-56001', '燃气表不走字，但灶具正常用气', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56002', '燃气表卡滞，读数不更新', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56003', '燃气表电池没电，阀门关闭', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56004', '燃气表显示错误代码', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56005', '燃气表齿轮损坏，计量不准', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56006', '燃气表漏气，接头松动', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56007', '燃气表死机，重启无效', '表具故障', '高', '表具卡滞', 'train');
  Add_('BB-56008', '燃气表不走字，但抄表读数正常', '表具故障', '高', '表具卡滞', 'dev');
  Add_('BB-56009', '燃气表电池更换后恢复', '表具故障', '高', '表具卡滞', 'dev');
  Add_('BB-56010', '燃气表不走字，但抄表读数正常，账单正常', '表具故障', '高', '表具卡滞', 'test');
  Add_('BB-56011', '燃气表显示错误代码', '表具故障', '高', '表具卡滞', 'test');
  Add_('BB-56012', '燃气表齿轮损坏，计量不准', '表具故障', '高', '表具卡滞', 'test');
  Add_('BB-56013', '抄表员估抄，燃气费偏高', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56014', '抄表数据录入错误，账单异常', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56015', '漏抄一个月，费用集中出账', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56016', '抄表员看错表盘，多计用气量', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56017', '换表后底数未更新', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56018', '抄表周期错乱，账单重复', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56019', '抄表照片与系统不一致', '抄表错误', '中', '估抄错抄', 'train');
  Add_('BB-56020', '抄表数据异常，但表具正常', '抄表错误', '中', '估抄错抄', 'dev');
  Add_('BB-56021', '抄表周期调整，账单正常', '抄表错误', '中', '估抄错抄', 'dev');
  Add_('BB-56022', '抄表员估抄，燃气费偏高', '抄表错误', '中', '估抄错抄', 'test');
  Add_('BB-56023', '抄表数据录入错误，账单异常', '抄表错误', '中', '估抄错抄', 'test');
  Add_('BB-56024', '漏抄一个月，费用集中出账', '抄表错误', '中', '估抄错抄', 'test');
  Add_('BB-56025', '厨房闻到燃气味，疑似泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56026', '燃气管道接口漏气', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56027', '燃气软管老化，存在泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56028', '表后管道漏气，气味明显', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56029', '燃气阀门关闭不严，持续漏气', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56030', '地下室燃气浓度超标', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56031', '燃气报警器报警，怀疑泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'train');
  Add_('BB-56032', '燃气味明显，但表具正常', '燃气泄漏', '紧急', '泄漏隐患', 'dev');
  Add_('BB-56033', '报警器报警，检测无泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'dev');
  Add_('BB-56034', '厨房闻到燃气味，疑似泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'test');
  Add_('BB-56035', '燃气管道接口漏气', '燃气泄漏', '紧急', '泄漏隐患', 'test');
  Add_('BB-56036', '燃气软管老化，存在泄漏', '燃气泄漏', '紧急', '泄漏隐患', 'test');
  Add_('BB-56037', '用户私自改动燃气管道', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56038', '燃气表被移位，未报备', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56039', '私接三通，存在违规用气', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56040', '燃气管道暗埋，不符合规范', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56041', '用户自行加装燃气热水器', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56042', '表后管道被私自延长', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56043', '燃气表前私接软管', '私自改管', '高', '违规改管', 'train');
  Add_('BB-56044', '管道改动，但有报备记录', '私自改管', '高', '违规改管', 'dev');
  Add_('BB-56045', '热水器加装，已通过验收', '私自改管', '高', '违规改管', 'dev');
  Add_('BB-56046', '用户私自改动燃气管道', '私自改管', '高', '违规改管', 'test');
  Add_('BB-56047', '私接三通，存在违规用气', '私自改管', '高', '违规改管', 'test');
  Add_('BB-56048', '燃气表被移位，未报备', '私自改管', '高', '违规改管', 'test');
  Add_('BB-56049', '燃气费突然翻倍，客户不认可', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56050', '阶梯气价计算错误', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56051', '燃气费重复扣款', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56052', '换表后费用分摊争议', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56053', '燃气费短信与实际账单不符', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56054', '停气期间仍产生费用', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56055', '燃气费违约金计算争议', '费用争议', '中', '计费争议', 'train');
  Add_('BB-56056', '燃气费偏高，但表具正常', '费用争议', '中', '计费争议', 'dev');
  Add_('BB-56057', '费用争议，账单已复核', '费用争议', '中', '计费争议', 'dev');
  Add_('BB-56058', '燃气费突然翻倍，客户不认可', '费用争议', '中', '计费争议', 'test');
  Add_('BB-56059', '阶梯气价计算错误', '费用争议', '中', '计费争议', 'test');
  Add_('BB-56060', '燃气费重复扣款', '费用争议', '中', '计费争议', 'test');
  Add_('BB-56061', '燃气表读数正常，抄表无误', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56062', '燃气费账单正常', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56063', '换表完成，底数已更新', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56064', '客户缴费成功，账单结清', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56065', '燃气表校验合格', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56066', '用气量正常，无泄漏', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56067', '抄表数据与表具一致', '正常抄表', '低', '无异常', 'train');
  Add_('BB-56068', '账单正常，但客户仍有疑问', '正常抄表', '低', '无异常', 'dev');
  Add_('BB-56069', '换表完成，费用待结算', '正常抄表', '低', '无异常', 'dev');
  Add_('BB-56070', '燃气表读数正常，抄表无误', '正常抄表', '低', '无异常', 'test');
  Add_('BB-56071', '燃气费账单正常', '正常抄表', '低', '无异常', 'test');
  Add_('BB-56072', '燃气表校验合格', '正常抄表', '低', '无异常', 'test');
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

function TGasDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TGasDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TGasTicket;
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

procedure TGasDesk.BuildSplits_;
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

function TGasDesk.TrainIndexes_: TArray<Integer>;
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

procedure TGasDesk.TrainCurrent_;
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

procedure TGasDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TGasDesk.EvalRules_;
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

procedure TGasDesk.EvalInitial_;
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

procedure TGasDesk.EvalCurrent_;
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
procedure TGasDesk.BuildErrorRows_;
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

procedure TGasDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TGasDesk.Run_;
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

procedure TGasDesk.ApplyActiveLearning;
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

procedure TGasDesk.ResetModel;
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

procedure TGasDesk.TrainNow;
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

function TGasDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TGasDesk.LabelOfRow_(const Row: Integer): string;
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

function TGasDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TGasDesk.ConfOfRow_(const Row: Integer): Double;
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

function TGasDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TGasDesk.KpiCount: Integer;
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
function TGasDesk.Kpi(const Index: Integer): TGasKpi;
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

function TGasDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TGasDesk.Column(const Index: Integer): TGasColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '燃气异常文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '异常类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TGasDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TGasDesk.Bar(const Index: Integer): TGasBar;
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

function TGasDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TGasDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TGasDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TGasDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TGasDesk.Cell(const Row, Col: Integer): string;
var
  P: TGasTicket;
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
function TGasDesk.Detail(const Row: Integer): string;
var
  H: TGasTicket;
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
    '处置班组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TGasDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,燃气异常文本,异常类型,严重度,根因,整改科室,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条燃气异常到 %s', [Length(FTickets), FileName]);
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

function TGasDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=gas_meter_review' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  燃气异常复核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TGasDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动分派结果】' + sLineBreak +
    '异常类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '风险等级：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 处置班组：' + FCurTeam +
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

function TGasDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TGasDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TGasDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TGasDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TGasDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TGasDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TGasDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TGasDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TGasDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TGasDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TGasDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TGasDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TGasDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TGasDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TGasDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TGasDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TGasDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,燃气异常文本,异常类型,风险等级,根因,划分. }
procedure TGasDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条燃气异常', [ExtractFileName(FileName),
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
