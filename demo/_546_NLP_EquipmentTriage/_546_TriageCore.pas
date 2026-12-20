{
  _546_TriageCore.pas - equipment fault triage desk with a closed NLP loop,
  Lazarus/FPC port of _546_LoopUnit.pas (Delphi VCL).

  One screen shows every stage of the pipeline at once: raw work order text ->
  fault family + urgency + root cause + repair group -> labelled data ->
  keyword baseline -> trained model -> fixed test metrics -> low confidence
  review queue -> reviewer feedback on the dev split -> retrain -> delta.
  Nothing is faked: the classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training orders,
  and every percentage on screen is measured on the same fixed 18 order test
  split.

  Domain differences from the sibling desks _544/_545 (same engine, other
  business):
    * six fault families and six repair groups (机修组/电气组/液压组/软件组/
      安全组/生产支持);
    * six root causes (轴承磨损/电机过热/油路堵塞/传感器故障/程序异常/保养缺失);
    * 72 orders EQ-6001..EQ-6072, 7 train / 2 dev / 3 test each;
    * all four urgency levels occur (低 3 / 中 18 / 高 45 / 紧急 6), so the
      "blocking" preset filters 紧急 here and urgent replies are prefixed
      【立即停机】.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the (lower cased) segment, skipping segments
      of length <= 1.  The Delphi original walks UnicodeString chars; here we
      decode UTF-8 to UnicodeString first so a CJK character stays one unit.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).  Confidence is
      1 / sum(exp(score_i - best)) so it is a real posterior over the classes.
    * Urgency and root cause keep the "rule guard" idea of the original: a
      strong keyword wins, the model only fills the gaps.  That asymmetry is
      deliberate in the source and is preserved, but the UI now shows it.
    * The source's RuleRoot_ table is stale after-sales vocabulary (物流/瑕疵/
      优惠券/客服) that never occurs in equipment text, so the rule root
      baseline collapses onto its fallback.  Same defect as 542/543/544/545,
      fourth sighting; kept byte for byte, documented, GuardRoot_ carries the
      field.
}
unit _546_TriageCore;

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
  TTriageTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TTriageKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TTriageColumn = record
    Title: string;
    Width: Double;
  end;

  TTriageBar = record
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

  { CSV field splitter, quoted-field aware.  Kept a plain unit function so the
    form can verify its own export without duplicating the quoting rules. }
  TTriageDesk = class
  private
    FTickets: array of TTriageTicket;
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
    function Kpi(const Index: Integer): TTriageKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TTriageColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TTriageBar;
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
  { The six fault families, in the source order: mechanical, electrical,
    hydraulic, software, safety interlock, and the catch-all other. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '机械故障', '电气故障', '液压故障', '软件故障', '安全联锁', '其他');
  { Six root causes: one per fault family, with 保养缺失 as the maintenance
    fallback for anything the guard cannot place. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '轴承磨损', '电机过热', '油路堵塞', '传感器故障', '程序异常', '保养缺失');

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
  { The 24 phrases the maintainer sees highlighted on a ticket.  They are the
    physical symptom words (主轴/轴承/异响/振动, 变频器/电机/过热/跳闸,
    液压/油压/油路/油缸), the control words (PLC/程序/通讯/报警代码) and the
    safety words (安全门/联锁/急停/光栅) plus maintenance words (保养/润滑/点检). }
  KEY_PHRASES: array[0..23] of string = (
    '主轴', '轴承', '异响', '振动', '变频器', '电机',
    '过热', '跳闸', '液压', '油压', '油路', '油缸',
    'PLC', '程序', '通讯', '报警代码', '安全门', '联锁',
    '急停', '光栅', '保养', '润滑', '点检', '故障');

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

{ Keyword baseline: the source order is safety interlock first, then mechanical,
  electrical, hydraulic, software, and 其他 as the fallback.  Crude on purpose:
  an order that mentions both a loose belt and a hot motor lands on whichever
  word comes first, which is exactly why the baseline has to lose on the mixed
  rows. }
function RuleIntent_(const Text_: string): string;
begin
  { Source order: safety interlock first (it is the only family that must stop
    the machine), then mechanical, electrical, hydraulic, software, and 其他 as
    the catch-all. }
  if ContainsText_(Text_, '安全门') or ContainsText_(Text_, '联锁') or
    ContainsText_(Text_, '急停') or ContainsText_(Text_, '光栅') or
    ContainsText_(Text_, '防护罩') or ContainsText_(Text_, '安全回路') then
      Result := '安全联锁'
  else if ContainsText_(Text_, '主轴') or ContainsText_(Text_, '轴承') or
    ContainsText_(Text_, '异响') or ContainsText_(Text_, '振动') or
    ContainsText_(Text_, '皮带') or ContainsText_(Text_, '齿轮') or
    ContainsText_(Text_, '卡死') or ContainsText_(Text_, '丝杠') then
      Result := '机械故障'
  else if ContainsText_(Text_, '变频器') or ContainsText_(Text_, '电机') or
    ContainsText_(Text_, '过热') or ContainsText_(Text_, '跳闸') or
    ContainsText_(Text_, '接触器') or ContainsText_(Text_, '电缆') or
    ContainsText_(Text_, '电压') or ContainsText_(Text_, '断路器') then
      Result := '电气故障'
  else if ContainsText_(Text_, '液压') or ContainsText_(Text_, '油压') or
    ContainsText_(Text_, '油路') or ContainsText_(Text_, '油缸') or
    ContainsText_(Text_, '漏油') or ContainsText_(Text_, '压力不足') then
      Result := '液压故障'
  else if ContainsText_(Text_, 'PLC') or ContainsText_(Text_, '程序') or
    ContainsText_(Text_, '通讯') or ContainsText_(Text_, '报警代码') or
    ContainsText_(Text_, '伺服') or ContainsText_(Text_, '参数') or
    ContainsText_(Text_, '触摸屏') then
      Result := '软件故障'
  else
      Result := '其他';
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


{ Root-cause baseline.  Kept byte for byte from the Delphi source, and the stale
  table strikes again: it still tests the 542 hotline vocabulary (物流/快递,
  瑕疵/裂纹, 优惠券/规则, 客服/态度), which never occurs in an equipment work
  order, so every row falls through to its fallback and the rule root baseline
  is ~0 by construction.  The port keeps the table, reports the number, and lets
  GuardRoot_ (which does speak equipment vocabulary) carry the field.
  See KB 06 #50. }

{ Guard variant: this one speaks equipment vocabulary.  Safety words mean the
  interlock sensor, mechanical words mean bearing wear, electrical words mean
  motor overheat, hydraulic words mean a blocked oil line, control words mean a
  program fault, and maintenance words mean missed service. }
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '安全门') or ContainsText_(Text_, '联锁') or
    ContainsText_(Text_, '急停') or ContainsText_(Text_, '光栅') or
    ContainsText_(Text_, '防护罩') or ContainsText_(Text_, '安全回路') then
      Result := '传感器故障'
  else if ContainsText_(Text_, '主轴') or ContainsText_(Text_, '轴承') or
    ContainsText_(Text_, '异响') or ContainsText_(Text_, '振动') or
    ContainsText_(Text_, '皮带') or ContainsText_(Text_, '齿轮') or
    ContainsText_(Text_, '丝杠') then
      Result := '轴承磨损'
  else if ContainsText_(Text_, '变频器') or ContainsText_(Text_, '电机') or
    ContainsText_(Text_, '过热') or ContainsText_(Text_, '跳闸') or
    ContainsText_(Text_, '接触器') or ContainsText_(Text_, '电缆') or
    ContainsText_(Text_, '电压') then
      Result := '电机过热'
  else if ContainsText_(Text_, '液压') or ContainsText_(Text_, '油压') or
    ContainsText_(Text_, '油路') or ContainsText_(Text_, '油缸') or
    ContainsText_(Text_, '漏油') or ContainsText_(Text_, '压力不足') then
      Result := '油路堵塞'
  else if ContainsText_(Text_, 'PLC') or ContainsText_(Text_, '程序') or
    ContainsText_(Text_, '通讯') or ContainsText_(Text_, '报警代码') or
    ContainsText_(Text_, '伺服') or ContainsText_(Text_, '参数') or
    ContainsText_(Text_, '触摸屏') then
      Result := '程序异常'
  else if ContainsText_(Text_, '保养') or ContainsText_(Text_, '润滑') or
    ContainsText_(Text_, '点检') or ContainsText_(Text_, '清洁') or
    ContainsText_(Text_, '老化') then
      Result := '保养缺失'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 目录维护, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
{ Root cause baseline: the source delegates to the guard and falls back to
  保养缺失, so the rule root is the guard verdict plus a maintenance default. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then
      Result := '保养缺失';
end;

{ Guard variant: Found = False lets the trained model fill the gap instead. }
function GuardUrgency_(const Text_: string; out Found: Boolean): string;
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


{ Root-cause guard, in equipment vocabulary: safety interlocks -> 传感器故障,
  mechanical symptoms -> 轴承磨损, electrical heat -> 电机过热, hydraulic
  pressure loss -> 油路堵塞, PLC/comm faults -> 程序异常, and maintenance
  neglect (保养/润滑/点检/清洁/老化) -> 保养缺失.  Found = False means no
  strong signal, and only then does the trained model fill the field. }
{ Routing table: each fault family belongs to one maintenance crew; the
  fallback 其他 goes to 生产支持. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '机械故障' then
      Result := '机修组'
  else if Intent = '电气故障' then
      Result := '电气组'
  else if Intent = '液压故障' then
      Result := '液压组'
  else if Intent = '软件故障' then
      Result := '软件组'
  else if Intent = '安全联锁' then
      Result := '安全组'
  else if Intent = '其他' then
      Result := '生产支持'
  else
      Result := '生产支持';
end;

{ Suggested action.  A high risk item is prefixed 高风险 rather than merely sorted
  first: in a fault triage the dispatcher has to see it before the checklist. }
{ The six handling replies, verbatim from the source, with the 紧急 prefix the
  source uses (【优先】 here, not the 【阻断】/【高风险】 of the sibling desks). }
{ The six handling replies, verbatim from the source.  An urgent ticket is
  prefixed 【立即停机】, which is this desk wording and not the 【优先】 or
  【高风险】 of the sibling desks. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '机械故障' then
      Result := '安排机修组检查主轴、轴承、皮带和传动机构；先降速停机，避免二次损伤。'
  else if Intent = '电气故障' then
      Result := '安排电气组检查变频器、电机、接触器和电缆；断电挂牌后再检修。'
  else if Intent = '液压故障' then
      Result := '安排液压组检查油路、油缸、泵和压力；处理漏油并补充液压油。'
  else if Intent = '软件故障' then
      Result := '安排软件组检查 PLC、程序、通讯和伺服参数；保留报警代码和日志。'
  else if Intent = '安全联锁' then
      Result := '立即停机，安全组检查安全门、急停、光栅和安全回路；未恢复前禁止开机。'
  else if Intent = '其他' then
      Result := '生产支持先复测和点检，补保养记录；若复现再升级到对应维修组。'
  else
      Result := '生产支持先复测和点检，补保养记录；若复现再升级到对应维修组。';
  if Urgency = '紧急' then
      Result := '【立即停机】' + Result;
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

{ ----------------------------------------------------------------- TTriageDesk }

constructor TTriageDesk.Create;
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

destructor TTriageDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TTriageDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TTriageDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TTriageDesk.Title: string;
begin
  Result := '设备故障工单分诊闭环台';
end;

function TTriageDesk.Headline: string;
begin
  Result := '从一条设备报警，到故障分诊、标注、训练、评测和主动学习回灌，停机时长在同一屏里看得见。';
end;

function TTriageDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TTriageDesk.ShortName: string;
begin
  Result := 'equiptriage';
end;

function TTriageDesk.FileFilter: string;
begin
  Result := 'Fault CSV|*.csv|All files|*.*';
end;

function TTriageDesk.InputSample: string;
begin
  Result := 'CNC 主轴异响，振动值超标';
end;

function TTriageDesk.InfoText_: string;
begin
  Result := '适用场景：工厂设备科、维修班组、生产支持、预测性维护。左侧分诊一条设备工单，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TTriageDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TTriageDesk.Error_: string;
begin
  Result := FError_;
end;

function TTriageDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TTriageDesk.Classify_(const T: string; out AConf: Double;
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

procedure TTriageDesk.ProcessInput(const Text_: string);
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

procedure TTriageDesk.SetDefaultInput_;
begin
  ProcessInput('CNC 主轴异响，振动值超标，今天必须停机处理');
end;

procedure TTriageDesk.LoadDefault;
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

  Add_('EQ-6001', 'CNC 主轴异响，振动值超标', '机械故障', '高', '轴承磨损', 'train');
  Add_('EQ-6002', '加工中心轴承温度升高，伴随异响', '机械故障', '高', '轴承磨损', 'train');
  Add_('EQ-6003', '传送带跑偏，皮带边缘磨损', '机械故障', '中', '轴承磨损', 'train');
  Add_('EQ-6004', '减速机齿轮啮合异常', '机械故障', '高', '轴承磨损', 'train');
  Add_('EQ-6005', '丝杠卡死，工作台无法移动', '机械故障', '高', '轴承磨损', 'train');
  Add_('EQ-6006', '主轴皮带打滑，转速不稳', '机械故障', '中', '轴承磨损', 'train');
  Add_('EQ-6007', '冲床滑块异响，重复定位偏差', '机械故障', '高', '轴承磨损', 'train');
  Add_('EQ-6008', '主轴轴承异响，振动值超标，安全门正常', '机械故障', '高', '轴承磨损', 'test');
  Add_('EQ-6009', '轴承磨损导致主轴异响', '机械故障', '高', '轴承磨损', 'dev');
  Add_('EQ-6010', '齿轮箱异响，液压油路正常', '机械故障', '中', '轴承磨损', 'dev');
  Add_('EQ-6011', '主轴异响，但安全门联锁正常', '机械故障', '高', '轴承磨损', 'test');
  Add_('EQ-6012', '齿轮箱异响，液压压力正常', '机械故障', '高', '轴承磨损', 'test');
  Add_('EQ-6013', '变频器报过热，电机温度高', '电气故障', '高', '电机过热', 'train');
  Add_('EQ-6014', '主电机启动跳闸', '电气故障', '高', '电机过热', 'train');
  Add_('EQ-6015', '接触器反复吸合，电压不稳', '电气故障', '高', '电机过热', 'train');
  Add_('EQ-6016', '电缆接头过热，绝缘老化', '电气故障', '高', '电机过热', 'train');
  Add_('EQ-6017', '断路器频繁跳闸', '电气故障', '中', '电机过热', 'train');
  Add_('EQ-6018', '伺服驱动器过流报警', '电气故障', '高', '电机过热', 'train');
  Add_('EQ-6019', '电机风扇故障，温升过高', '电气故障', '中', '电机过热', 'train');
  Add_('EQ-6020', '变频器过热报警，主轴机械正常', '电气故障', '高', '电机过热', 'test');
  Add_('EQ-6021', '电机温度高，变频器报警', '电气故障', '高', '电机过热', 'dev');
  Add_('EQ-6022', '接触器吸合异常，电压波动', '电气故障', '高', '电机过热', 'dev');
  Add_('EQ-6023', '电机过热跳闸，但液压压力正常', '电气故障', '高', '电机过热', 'test');
  Add_('EQ-6024', '电缆过热，安全门联锁正常', '电气故障', '高', '电机过热', 'test');
  Add_('EQ-6025', '液压站压力不足，油缸动作慢', '液压故障', '高', '油路堵塞', 'train');
  Add_('EQ-6026', '液压油路堵塞，压力上不去', '液压故障', '高', '油路堵塞', 'train');
  Add_('EQ-6027', '油缸漏油，压力下降', '液压故障', '高', '油路堵塞', 'train');
  Add_('EQ-6028', '液压泵异响，油温升高', '液压故障', '高', '油路堵塞', 'train');
  Add_('EQ-6029', '换向阀卡滞，油缸不动作', '液压故障', '高', '油路堵塞', 'train');
  Add_('EQ-6030', '液压油位低，系统报警', '液压故障', '中', '油路堵塞', 'train');
  Add_('EQ-6031', '油管接头漏油，压力不稳', '液压故障', '中', '油路堵塞', 'train');
  Add_('EQ-6032', '液压压力不足，油缸动作慢', '液压故障', '高', '油路堵塞', 'test');
  Add_('EQ-6033', '油路堵塞，液压站压力低', '液压故障', '高', '油路堵塞', 'dev');
  Add_('EQ-6034', '油缸漏油，压力下降', '液压故障', '高', '油路堵塞', 'dev');
  Add_('EQ-6035', '液压压力不足，但主轴和电机正常', '液压故障', '高', '油路堵塞', 'test');
  Add_('EQ-6036', '油缸漏油，变频器正常', '液压故障', '高', '油路堵塞', 'test');
  Add_('EQ-6037', 'PLC 通讯中断，触摸屏黑屏', '软件故障', '高', '程序异常', 'train');
  Add_('EQ-6038', '程序卡死，循环无法启动', '软件故障', '高', '程序异常', 'train');
  Add_('EQ-6039', '伺服参数丢失，回零失败', '软件故障', '高', '程序异常', 'train');
  Add_('EQ-6040', '报警代码 E-207，PLC 无响应', '软件故障', '高', '程序异常', 'train');
  Add_('EQ-6041', '触摸屏程序版本错误', '软件故障', '中', '程序异常', 'train');
  Add_('EQ-6042', '设备联网中断，数据不上传', '软件故障', '中', '程序异常', 'train');
  Add_('EQ-6043', 'PLC 输入点无信号，程序未动作', '软件故障', '高', '程序异常', 'train');
  Add_('EQ-6044', 'PLC 通讯中断，主轴机械正常', '软件故障', '高', '程序异常', 'test');
  Add_('EQ-6045', '报警代码 E-207，程序卡死', '软件故障', '高', '程序异常', 'dev');
  Add_('EQ-6046', '伺服参数丢失，回零失败', '软件故障', '高', '程序异常', 'dev');
  Add_('EQ-6047', 'PLC 程序卡死，但电机温度正常', '软件故障', '高', '程序异常', 'test');
  Add_('EQ-6048', '触摸屏程序错误，液压压力正常', '软件故障', '高', '程序异常', 'test');
  Add_('EQ-6049', '安全门联锁失效，设备仍可启动', '安全联锁', '紧急', '传感器故障', 'train');
  Add_('EQ-6050', '急停按钮按下无反应', '安全联锁', '紧急', '传感器故障', 'train');
  Add_('EQ-6051', '光栅被遮挡，但安全回路未报警', '安全联锁', '高', '传感器故障', 'train');
  Add_('EQ-6052', '防护罩打开，主轴未停机', '安全联锁', '紧急', '传感器故障', 'train');
  Add_('EQ-6053', '安全继电器故障，联锁信号丢失', '安全联锁', '高', '传感器故障', 'train');
  Add_('EQ-6054', '安全门开关接触不良', '安全联锁', '高', '传感器故障', 'train');
  Add_('EQ-6055', '急停回路断线，设备无法复位', '安全联锁', '高', '传感器故障', 'train');
  Add_('EQ-6056', '安全门联锁失效，主轴仍在转动', '安全联锁', '紧急', '传感器故障', 'test');
  Add_('EQ-6057', '安全门联锁失效，设备可启动', '安全联锁', '紧急', '传感器故障', 'dev');
  Add_('EQ-6058', '急停按钮无反应，安全回路断线', '安全联锁', '紧急', '传感器故障', 'dev');
  Add_('EQ-6059', '光栅遮挡，但 PLC 通讯正常', '安全联锁', '高', '传感器故障', 'test');
  Add_('EQ-6060', '安全门开关故障，液压压力正常', '安全联锁', '高', '传感器故障', 'test');
  Add_('EQ-6061', '设备运行正常，偶发报警', '其他', '低', '保养缺失', 'train');
  Add_('EQ-6062', '设备点检记录缺失，需补保养', '其他', '中', '保养缺失', 'train');
  Add_('EQ-6063', '设备清洁不到位，散热不良', '其他', '中', '保养缺失', 'train');
  Add_('EQ-6064', '操作员误按复位，无故障码', '其他', '低', '保养缺失', 'train');
  Add_('EQ-6065', '设备偶发异响，复测正常', '其他', '中', '保养缺失', 'train');
  Add_('EQ-6066', '润滑不足，需安排保养', '其他', '中', '保养缺失', 'train');
  Add_('EQ-6067', '设备老化，建议停机检修', '其他', '中', '保养缺失', 'train');
  Add_('EQ-6068', '设备偶发报警，复测正常，无故障码', '其他', '低', '保养缺失', 'test');
  Add_('EQ-6069', '设备点检记录缺失，需保养', '其他', '中', '保养缺失', 'dev');
  Add_('EQ-6070', '润滑不足，安排保养', '其他', '中', '保养缺失', 'dev');
  Add_('EQ-6071', '设备偶发异响，但主轴和电机正常', '其他', '中', '保养缺失', 'test');
  Add_('EQ-6072', '设备无故障码，仅清洁不到位', '其他', '中', '保养缺失', 'test');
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

function TTriageDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TTriageDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TTriageTicket;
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
            { Equipment specific: the one thing a dispatcher looks for first is the
              stop-the-line pile (紧急), so it gets its own preset next to the
              split views. }
            Hit := P.Urgency = '高';   { 544 uses 通过/高/中 only: the high risk pile is the pile }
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

procedure TTriageDesk.BuildSplits_;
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

function TTriageDesk.TrainIndexes_: TArray<Integer>;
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

procedure TTriageDesk.TrainCurrent_;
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

procedure TTriageDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TTriageDesk.EvalRules_;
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

procedure TTriageDesk.EvalInitial_;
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

procedure TTriageDesk.EvalCurrent_;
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
procedure TTriageDesk.BuildErrorRows_;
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

procedure TTriageDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TTriageDesk.Run_;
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

procedure TTriageDesk.ApplyActiveLearning;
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

procedure TTriageDesk.ResetModel;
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

procedure TTriageDesk.TrainNow;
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

function TTriageDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TTriageDesk.LabelOfRow_(const Row: Integer): string;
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

function TTriageDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TTriageDesk.ConfOfRow_(const Row: Integer): Double;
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

function TTriageDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TTriageDesk.KpiCount: Integer;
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
function TTriageDesk.Kpi(const Index: Integer): TTriageKpi;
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
        Result.Caption := '故障类别准确率';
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

function TTriageDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TTriageDesk.Column(const Index: Integer): TTriageColumn;
begin
  { Same six columns and widths as the source.  Column three is the urgency of
    urgency of the order; the repair crew only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '设备工单文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '故障类别'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TTriageDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TTriageDesk.Bar(const Index: Integer): TTriageBar;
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

function TTriageDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TTriageDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TTriageDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TTriageDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TTriageDesk.Cell(const Row, Col: Integer): string;
var
  P: TTriageTicket;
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

function TTriageDesk.Detail(const Row: Integer): string;
var
  P: TTriageTicket;
  Idx: Integer;
  Conf: Double;
  Ti, Ui, Ri, Ti2: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  { Detail is addressed by visible row, not by ticket index: the grid is
    filtered most of the time, and a detail card that ignored the filter would
    describe a different work order than the one under the cursor. }
  Idx := FVisible[Row];
  P := FTickets[Idx];
  Ti := Classify_(P.Text_, Conf, Ui, Ri, Ti2);
  Result :=
    '【样本】' + P.Id + ' · ' + LabelOfRow_(Idx) + sLineBreak +
    '文本：' + P.Text_ + sLineBreak +
    '故障类别：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause +
    '　维修组：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '结论正确', '结论错判 → ' + P.Intent) + sLineBreak +
    '紧急度：' + Ui + ' · 根因：' + Ri + ' · 依据：' + Explain_(P.Text_) +
    sLineBreak + sLineBreak +
    '【建议回复】' + Reply_(P.Intent, P.Urgency) + sLineBreak + sLineBreak +
    '【闭环位置】' + IfThenStr_(ActivePos_(Idx) >= 0,
      '验证集已复核对齐',
      IfThenStr_(P.Split = 'train', '训练集，参与每轮训练',
        IfThenStr_(P.Split = 'dev', '验证集，待回灌',
          '测试集样本，固定评测集')));
end;

function TTriageDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,设备工单文本,故障类别,紧急度,根因,维修组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条设备工单到 %s', [Length(FTickets), FileName]);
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

function TTriageDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=equipment_fault_triage' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  设备故障分诊闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TTriageDesk.CurrentResultText_: string;
begin
  Result :=
    '【故障分诊结论】' + sLineBreak +
    '故障类别：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '紧急度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '维修组：' + FCurTeam + sLineBreak + sLineBreak +
    '【判定依据】' + sLineBreak +
    '命中短语：' + Explain_(FCurText) + sLineBreak +
    '模型：字符二元组 + 朴素贝叶斯；紧急度/根因在强信号上叠加规则护栏。' +
    sLineBreak + sLineBreak +
    '【建议回复】' + sLineBreak +
    Reply_(FCurIntent, FCurUrgency) + sLineBreak + sLineBreak +
    '【闭环动作】' + sLineBreak +
    '1. 低置信度样本进入人工复核队列；' + sLineBreak +
    '2. 复核标签回灌训练集，重新训练；' + sLineBreak +
    '3. 用固定测试集比较初版与当前模型，避免"感觉变好了"。';
end;

function TTriageDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TTriageDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TTriageDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TTriageDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TTriageDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TTriageDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TTriageDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TTriageDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TTriageDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TTriageDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TTriageDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TTriageDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TTriageDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TTriageDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TTriageDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TTriageDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TTriageDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,设备工单文本,故障类别,紧急度,根因,划分. }
procedure TTriageDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条标注工单', [ExtractFileName(FileName),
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
