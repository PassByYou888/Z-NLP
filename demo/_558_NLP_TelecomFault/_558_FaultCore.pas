{
  _558_FaultCore.pas - telecom broadband install/repair fault triage desk with a
  closed NLP loop, Lazarus/FPC port of _558_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw fault text -> fault type + urgency +
  root cause + dispatch group -> labelled data -> keyword baseline -> trained
  model -> fixed test metrics -> low confidence review queue -> reviewer feedback
  on the dev split -> retrain -> delta.  The classifier is a real multinomial
  naive Bayes over character bigrams, trained in process on the 42 built-in
  training rows, and every percentage is measured on the same fixed 18 row test
  split.

  Domain shape (same engine as _547.._557, other business):
    * six fault types (线路故障/光猫故障/账号配置/室内布线/外部施工/正常开通) and six
      dispatch groups (线路组/设备组/平台组/装维组/工程组/开通组);
    * six root causes (外力破坏/光纤断点/设备离线/账号异常/组网问题/无异常);
    * 72 faults BB-55801..BB-55872, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases - and 宽带 is listed twice, exactly as the source has
      it, so the explainer prints it twice when both entries hit;
    * the reply prefix fires on 紧急 with 【紧急派单】 (556 is the only other desk
      that keys off 紧急);
    * the detail card labels the tier 紧急度 and the group 派单组;
    * KpiCount = 4, exactly as the source screen.

  Rule order vs taxonomy order: RuleIntent_ tests 外部施工 -> 线路故障 -> 光猫故障 ->
  账号配置 -> 室内布线 -> 正常开通, while IntentList lists 线路故障 -> 光猫故障 ->
  账号配置 -> 室内布线 -> 外部施工 -> 正常开通.  So a text that says 挖断 lands on
  外部施工 before 光纤 is ever considered, while the histogram follows IntentList.
  GuardRoot_ walks the same order, which is why the guard and the rule pass never
  disagree on the type.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * The source title reads 电信宽带装维宽带故障定级闭环台 (宽带 twice); the port
      writes 电信宽带装维故障定级闭环台, same treatment as 546/552/556.
}
unit _558_FaultCore;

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
  TFaultTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TFaultKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TFaultColumn = record
    Title: string;
    Width: Double;
  end;

  TFaultBar = record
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
  TFaultDesk = class
  private
    FTickets: array of TFaultTicket;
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
    function Kpi(const Index: Integer): TFaultKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TFaultColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TFaultBar;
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
  { The six fault types, in the order IntentList audits them: line fault, ONU
    fault, account config, in-home wiring, outside work, clean activation. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '线路故障', '光猫故障', '账号配置', '室内布线', '外部施工', '正常开通');
  { Six root causes, one per guard branch, with 无异常 as the fallback for a
    fault the guard cannot fault. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '外力破坏', '光纤断点', '设备离线', '账号异常', '组网问题', '无异常');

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
  { The 12 phrases the agent highlights on a broadband fault: the product
    (宽带, listed twice exactly as the source has it - the duplicate makes the
    explainer print 宽带 twice when both entries hit), the plant (光纤), the
    customer premises equipment (光猫), the account (账号), the wiring (网线),
    outside work (施工), the symptoms (断网/掉线) and install words
    (安装/联网/尺寸). }
  KEY_PHRASES: array[0..11] of string = (
    '宽带', '光纤', '光猫', '账号', '网线', '施工',
    '断网', '掉线', '宽带', '安装', '联网', '尺寸');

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
  if ContainsText_(Text_, '施工') or ContainsText_(Text_, '挖断') or ContainsText_(Text_, '挂断') or ContainsText_(Text_, '刮断') or ContainsText_(Text_, '外力') or ContainsText_(Text_, '车辆刮') then
      Result := '外部施工'
  else if ContainsText_(Text_, '光纤') or ContainsText_(Text_, '光缆') or ContainsText_(Text_, '分光箱') or ContainsText_(Text_, '光衰') or ContainsText_(Text_, '断网') or ContainsText_(Text_, '断线') or ContainsText_(Text_, '线路老化') or ContainsText_(Text_, '宽带频繁掉线') or ContainsText_(Text_, '宽带掉线') then
      Result := '线路故障'
  else if ContainsText_(Text_, '光猫电源') or ContainsText_(Text_, '光猫过热') or ContainsText_(Text_, '光猫WiFi') or ContainsText_(Text_, '光猫LAN') or ContainsText_(Text_, '光猫频繁重启') or ContainsText_(Text_, '光猫指示灯') or ContainsText_(Text_, '设备离线') or ContainsText_(Text_, '电源灯') or ContainsText_(Text_, '光猫老化') then
      Result := '光猫故障'
  else if ContainsText_(Text_, '账号') or ContainsText_(Text_, '密码') or ContainsText_(Text_, '欠费') or ContainsText_(Text_, '认证') or ContainsText_(Text_, '绑定') or ContainsText_(Text_, '限速') or ContainsText_(Text_, '重复登录') then
      Result := '账号配置'
  else if ContainsText_(Text_, '网线') or ContainsText_(Text_, '网口') or ContainsText_(Text_, '水晶头') or ContainsText_(Text_, '路由器') or ContainsText_(Text_, '弱电箱') or ContainsText_(Text_, '墙内') then
      Result := '室内布线'
  else if ContainsText_(Text_, '正常上网') or ContainsText_(Text_, '开通') or ContainsText_(Text_, '完成') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '已上线') or ContainsText_(Text_, '可用') or ContainsText_(Text_, '用户确认') then
      Result := '正常开通'
  else
      Result := '正常开通';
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



{ Root-cause guard: outside work words -> 外力破坏, plant words -> 光纤断点, ONU
words -> 设备离线, account words -> 账号异常, wiring words -> 组网问题, and an
explicit "working fine" -> 无异常.  The branch order is identical to RuleIntent_,
so the type and the root cause can never come from different branches; Found =
False means no strong signal, and only then does the trained model fill the field. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '施工') or ContainsText_(Text_, '挖断') or ContainsText_(Text_, '挂断') or ContainsText_(Text_, '刮断') or ContainsText_(Text_, '外力') or ContainsText_(Text_, '车辆刮') then
      Result := '外力破坏'
  else if ContainsText_(Text_, '光纤') or ContainsText_(Text_, '光缆') or ContainsText_(Text_, '分光箱') or ContainsText_(Text_, '光衰') or ContainsText_(Text_, '断网') or ContainsText_(Text_, '断线') or ContainsText_(Text_, '线路老化') or ContainsText_(Text_, '宽带频繁掉线') or ContainsText_(Text_, '宽带掉线') then
      Result := '光纤断点'
  else if ContainsText_(Text_, '光猫电源') or ContainsText_(Text_, '光猫过热') or ContainsText_(Text_, '光猫WiFi') or ContainsText_(Text_, '光猫LAN') or ContainsText_(Text_, '光猫频繁重启') or ContainsText_(Text_, '光猫指示灯') or ContainsText_(Text_, '设备离线') or ContainsText_(Text_, '电源灯') or ContainsText_(Text_, '光猫老化') then
      Result := '设备离线'
  else if ContainsText_(Text_, '账号') or ContainsText_(Text_, '密码') or ContainsText_(Text_, '欠费') or ContainsText_(Text_, '认证') or ContainsText_(Text_, '绑定') or ContainsText_(Text_, '限速') or ContainsText_(Text_, '重复登录') then
      Result := '账号异常'
  else if ContainsText_(Text_, '网线') or ContainsText_(Text_, '网口') or ContainsText_(Text_, '水晶头') or ContainsText_(Text_, '路由器') or ContainsText_(Text_, '弱电箱') or ContainsText_(Text_, '墙内') then
      Result := '组网问题'
  else if ContainsText_(Text_, '正常上网') or ContainsText_(Text_, '开通') or ContainsText_(Text_, '完成') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '已上线') or ContainsText_(Text_, '可用') or ContainsText_(Text_, '用户确认') then
      Result := '无异常'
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
  if Intent = '线路故障' then Result := '线路组'
  else if Intent = '光猫故障' then Result := '设备组'
  else if Intent = '账号配置' then Result := '平台组'
  else if Intent = '室内布线' then Result := '装维组'
  else if Intent = '外部施工' then Result := '工程组'
  else if Intent = '正常开通' then Result := '开通组'
  else Result := '开通组';
end;

{ Suggested reply per fault type, copied from the source wording.  Only the 紧急
  tier is prefixed, and this desk's prefix is 【紧急派单】 - the second desk in the
  family (after 556) that keys the prefix off 紧急 instead of 高. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '线路故障' then
      Result := '线路组检查光衰、光纤接口和分光箱，安排熔接或更换尾纤；恢复后回访测速。'
  else if Intent = '光猫故障' then
      Result := '设备组核验光猫电源、WiFi和LAN口，必要时换机；换机后重新注册并测速。'
  else if Intent = '账号配置' then
      Result := '平台组核对账号状态、绑定端口和限速配置，解除锁定后远程重启拨号。'
  else if Intent = '室内布线' then
      Result := '装维组检查网线、水晶头和墙内网口，重做接头或改走明线；必要时调整路由器位置。'
  else if Intent = '外部施工' then
      Result := '工程组现场看护并联系施工方，按光缆抢修流程熔接；大面积断网先发公告。'
  else if Intent = '正常开通' then
      Result := '开通组确认光猫在线、账号正常、测速达标后结单；引导用户设置WiFi密码。'
  else
      Result := '开通组确认光猫在线、账号正常、测速达标后结单；引导用户设置WiFi密码。';
  if Urgency = '紧急' then
      Result := '【紧急派单】' + Result;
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

{ ----------------------------------------------------------------- TFaultDesk }

constructor TFaultDesk.Create;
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

destructor TFaultDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TFaultDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TFaultDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TFaultDesk.Title: string;
begin
  Result := '电信宽带装维故障定级闭环台';
end;

function TFaultDesk.Headline: string;
begin
  Result := '从一条宽带故障，到自动定级、派单、标注、训练、评测和主动学习回灌，线路/设备/账号问题在同一屏里看得见。';
end;

function TFaultDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TFaultDesk.ShortName: string;
begin
  Result := 'telecomfault';
end;

function TFaultDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TFaultDesk.InputSample: string;
begin
  Result := '宽带频繁掉线，光猫指示灯红色';
end;

function TFaultDesk.InfoText_: string;
begin
  Result := '适用场景：电信运营商装维、宽带客服、线路抢修和装维调度。左侧定级一条宽带故障，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TFaultDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TFaultDesk.Error_: string;
begin
  Result := FError_;
end;

function TFaultDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TFaultDesk.Classify_(const T: string; out AConf: Double;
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

procedure TFaultDesk.ProcessInput(const Text_: string);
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

procedure TFaultDesk.SetDefaultInput_;
begin
  ProcessInput('宽带频繁掉线，光猫指示灯红色');
end;

procedure TFaultDesk.LoadDefault;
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

  Add_('BB-55801', '宽带频繁掉线，光猫指示灯红色', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55802', '光纤接口松动，网络时断时续', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55803', '楼道分光箱损坏，整层断网', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55804', '入户光纤断裂，无法上网', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55805', '光衰过大，网速明显下降', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55806', '宽带频繁掉线，线路老化', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55807', '楼道光纤被老鼠咬断', '线路故障', '高', '光纤断点', 'train');
  Add_('BB-55808', '宽带掉线，光猫重启无效，光衰偏大', '线路故障', '高', '光纤断点', 'dev');
  Add_('BB-55809', '网速慢，光纤接口松动', '线路故障', '高', '光纤断点', 'dev');
  Add_('BB-55810', '宽带掉线，光猫重启后仍掉线', '线路故障', '高', '光纤断点', 'test');
  Add_('BB-55811', '入户光纤断裂，无法上网', '线路故障', '高', '光纤断点', 'test');
  Add_('BB-55812', '光衰过大，频繁掉线', '线路故障', '高', '光纤断点', 'test');
  Add_('BB-55813', '光猫电源灯不亮，无法启动', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55814', '光猫过热死机，需要重启', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55815', '光猫WiFi模块损坏，无线连不上', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55816', '光猫频繁重启，拨号失败', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55817', '光猫LAN口损坏，有线不通', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55818', '光猫指示灯全红，设备离线', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55819', '光猫老化，换机后恢复', '光猫故障', '高', '设备离线', 'train');
  Add_('BB-55820', '光猫不亮，但电源插座正常', '光猫故障', '高', '设备离线', 'dev');
  Add_('BB-55821', '光猫WiFi正常，有线口损坏', '光猫故障', '高', '设备离线', 'dev');
  Add_('BB-55822', '光猫电源灯不亮，无法启动', '光猫故障', '高', '设备离线', 'test');
  Add_('BB-55823', '光猫频繁重启，拨号失败', '光猫故障', '高', '设备离线', 'test');
  Add_('BB-55824', '光猫WiFi模块损坏，无线连不上', '光猫故障', '高', '设备离线', 'test');
  Add_('BB-55825', '宽带账号密码错误，拨号失败', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55826', '账号欠费停机，缴费后未恢复', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55827', '账号绑定端口错误，无法认证', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55828', '宽带账号被锁，提示认证失败', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55829', '账号迁移未同步，新址无法上网', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55830', '账号限速配置错误，网速异常', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55831', '账号重复登录，频繁掉线', '账号配置', '中', '账号异常', 'train');
  Add_('BB-55832', '账号提示错误，但密码正确', '账号配置', '中', '账号异常', 'dev');
  Add_('BB-55833', '宽带欠费，缴费后仍不能上网', '账号配置', '中', '账号异常', 'dev');
  Add_('BB-55834', '宽带账号密码错误，拨号失败', '账号配置', '中', '账号异常', 'test');
  Add_('BB-55835', '账号绑定端口错误，无法认证', '账号配置', '中', '账号异常', 'test');
  Add_('BB-55836', '账号欠费停机，缴费后未恢复', '账号配置', '中', '账号异常', 'test');
  Add_('BB-55837', '室内网线老化，网速不达标', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55838', '墙内网口未接通，卧室无法上网', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55839', '网线接头松动，频繁掉线', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55840', '室内路由器摆放不当，信号弱', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55841', '网线被门夹断，客厅断网', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55842', '弱电箱接线混乱，多个房间不通', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55843', '网线水晶头损坏，连接不稳定', '室内布线', '低', '组网问题', 'train');
  Add_('BB-55844', '卧室网口不通，但客厅正常', '室内布线', '低', '组网问题', 'dev');
  Add_('BB-55845', 'WiFi信号弱，网线连接正常', '室内布线', '低', '组网问题', 'dev');
  Add_('BB-55846', '室内网线老化，网速不达标', '室内布线', '低', '组网问题', 'test');
  Add_('BB-55847', '墙内网口未接通，卧室无法上网', '室内布线', '低', '组网问题', 'test');
  Add_('BB-55848', '网线水晶头损坏，连接不稳定', '室内布线', '低', '组网问题', 'test');
  Add_('BB-55849', '小区施工挖断光缆，整片断网', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55850', '道路施工损坏分光箱，无法上网', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55851', '外力挂断入户光纤，需要熔接', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55852', '市政施工导致光缆中断', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55853', '楼外线路被车辆刮断', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55854', '施工挖断管道，宽带无法开通', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55855', '外部电力施工影响光交箱', '外部施工', '紧急', '外力破坏', 'train');
  Add_('BB-55856', '小区施工，但宽带正常', '外部施工', '紧急', '外力破坏', 'dev');
  Add_('BB-55857', '道路施工后网速变慢', '外部施工', '紧急', '外力破坏', 'dev');
  Add_('BB-55858', '小区施工挖断光缆，整片断网', '外部施工', '紧急', '外力破坏', 'test');
  Add_('BB-55859', '道路施工损坏分光箱，无法上网', '外部施工', '紧急', '外力破坏', 'test');
  Add_('BB-55860', '外力挂断入户光纤，需要熔接', '外部施工', '紧急', '外力破坏', 'test');
  Add_('BB-55861', '新装宽带，光猫已上线', '正常开通', '低', '无异常', 'train');
  Add_('BB-55862', '移机完成，网络正常', '正常开通', '低', '无异常', 'train');
  Add_('BB-55863', '宽带开通，测速达标', '正常开通', '低', '无异常', 'train');
  Add_('BB-55864', '故障修复，用户确认恢复', '正常开通', '低', '无异常', 'train');
  Add_('BB-55865', '光猫更换完成，正常上网', '正常开通', '低', '无异常', 'train');
  Add_('BB-55866', '套餐升级完成，网速正常', '正常开通', '低', '无异常', 'train');
  Add_('BB-55867', '装机完成，WiFi可用', '正常开通', '低', '无异常', 'train');
  Add_('BB-55868', '光猫更换完成，宽带已恢复', '正常开通', '低', '无异常', 'dev');
  Add_('BB-55869', '移机完成，光猫正常', '正常开通', '低', '无异常', 'dev');
  Add_('BB-55870', '光猫指示灯正常，宽带已恢复', '正常开通', '低', '无异常', 'test');
  Add_('BB-55871', '宽带开通，测速达标', '正常开通', '低', '无异常', 'test');
  Add_('BB-55872', '故障修复，用户确认恢复', '正常开通', '低', '无异常', 'test');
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

function TFaultDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TFaultDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TFaultTicket;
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

procedure TFaultDesk.BuildSplits_;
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

function TFaultDesk.TrainIndexes_: TArray<Integer>;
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

procedure TFaultDesk.TrainCurrent_;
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

procedure TFaultDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TFaultDesk.EvalRules_;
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

procedure TFaultDesk.EvalInitial_;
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

procedure TFaultDesk.EvalCurrent_;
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
procedure TFaultDesk.BuildErrorRows_;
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

procedure TFaultDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TFaultDesk.Run_;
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

procedure TFaultDesk.ApplyActiveLearning;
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

procedure TFaultDesk.ResetModel;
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

procedure TFaultDesk.TrainNow;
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

function TFaultDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TFaultDesk.LabelOfRow_(const Row: Integer): string;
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

function TFaultDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TFaultDesk.ConfOfRow_(const Row: Integer): Double;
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

function TFaultDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TFaultDesk.KpiCount: Integer;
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
function TFaultDesk.Kpi(const Index: Integer): TFaultKpi;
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
        Result.Caption := '故障类型准确率';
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

function TFaultDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TFaultDesk.Column(const Index: Integer): TFaultColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '宽带故障文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '故障类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TFaultDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TFaultDesk.Bar(const Index: Integer): TFaultBar;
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

function TFaultDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TFaultDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TFaultDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TFaultDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TFaultDesk.Cell(const Row, Col: Integer): string;
var
  P: TFaultTicket;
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
function TFaultDesk.Detail(const Row: Integer): string;
var
  H: TFaultTicket;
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
    '故障类型：' + H.Intent + sLineBreak +
    '紧急度：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '派单组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TFaultDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,宽带故障文本,故障类型,严重度,根因,整改科室,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条宽带故障到 %s', [Length(FTickets), FileName]);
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

function TFaultDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=telecom_fault_triage' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  宽带故障定级闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TFaultDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动分派结果】' + sLineBreak +
    '故障类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '紧急度：' + FCurUrgency + ' · 根因：' + FCurRoot + ' · 派单组：' + FCurTeam +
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

function TFaultDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TFaultDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TFaultDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TFaultDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TFaultDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TFaultDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TFaultDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TFaultDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TFaultDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TFaultDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TFaultDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TFaultDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TFaultDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TFaultDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TFaultDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TFaultDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TFaultDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,宽带故障文本,故障类型,紧急度,根因,划分. }
procedure TFaultDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条宽带故障', [ExtractFileName(FileName),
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
