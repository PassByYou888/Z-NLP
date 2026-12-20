{
  _545_ClaimCore.pas - bid qualification review desk with a closed NLP loop,
  Lazarus/FPC port of _544_LoopUnit.pas (Delphi VCL).

  One screen shows every stage of the pipeline at once: raw listing text ->
  risk family + severity + root cause + handling group -> labelled data ->
  keyword baseline -> trained model -> fixed test metrics -> low confidence
  review queue -> reviewer feedback on the dev split -> retrain -> delta.
  Nothing is faked: the classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training listings,
  and every percentage on screen is measured on the same fixed 18 listing test
  split.

  Domain differences from the sibling desks _541.._543 (same engine, other
  business):
    * six conclusions and six review groups (资格审查组/材料组/资质组/财务组/
      信用组/监督组);
    * six root causes (资格符合/材料缺失/资质过期/保证金不足/信用记录/关联关系);
    * 72 bidders BD-4001..BD-4072, 7 train / 2 dev / 3 test each;
    * severity vocabulary is 通过 / 高 / 中 (no 紧急 and no 低 in the data, which
      is why the "blocking" preset filters 高 here), and 高 items are prefixed
      【高风险】 in the reply.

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
      优惠券/客服) that never occurs in bid text, so the rule root baseline
      collapses onto its fallback 材料缺失.  Same defect as 542/543, third
      sighting; kept byte for byte, documented, GuardRoot_ carries the field.
}
unit _545_ClaimCore;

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
  TClaimTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TClaimKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TClaimColumn = record
    Title: string;
    Width: Double;
  end;

  TClaimBar = record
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
  TClaimDesk = class
  private
    FTickets: array of TClaimTicket;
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
    function Kpi(const Index: Integer): TClaimKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TClaimColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TClaimBar;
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
  { The six review conclusions, in the source order: a clean claim, then the
    five defect families the medical insurance office screens for. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '项目匹配', '限用条件', '重复收费', '目录不符', '材料缺失', '合规通过');
  { Five causes, not six: 目录维护 covers both the code mismatch and the
    catalogue mismatch, which the source files as one cause. }
  C_ROOT_COUNT = 5;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '目录维护', '政策限制', '收费操作', '材料缺失', '无异常');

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
  { The 24 phrases the reviewer sees highlighted on a flagged claim.  They mix
    code and catalogue words (项目编码 / 编码不一致 / 目录外 / 不在目录), usage
    limits (限用 / 适应症), duplicate charging (重复 / 两次), missing paperwork
    (缺失 / 缺少 / 盖章 / 病历) and the clean-claim phrases (通过 / 无异常). }
  KEY_PHRASES: array[0..23] of string = (
    '项目编码', '编码不一致', '限用', '适应症', '重复', '两次',
    '目录外', '不在目录', '缺失', '缺少', '盖章', '病历',
    '药品', '耗材', '手术', '护理', '收费', '清单',
    '发票', '编码', '自费', '审核', '通过', '无异常');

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

{ The keyword baseline: first matching family wins, in the source order (banned
  claims, then category certification, title rules, keyword stuffing,
  localisation, and trademarks as the fallback).  Deliberately crude, and
  measured: a listing that says "FDA approved" is also a certification issue, so
  the baseline has to lose on the mixed rows. }
{ Keyword baseline: the source order is association first, then credit, bond,
  qualification, document defects, and 资格通过 as the fallback.  Crude on
  purpose: a bidder with two problems lands on whichever word comes first. }
function RuleIntent_(const Text_: string): string;
begin
  { Source order: code and catalogue matching first, then usage limits, then
    duplicate charging, then out-of-catalogue items, then missing paperwork, and
    合规通过 as the fallback. }
  if ContainsText_(Text_, '项目编码') or ContainsText_(Text_, '编码不一致') or
    ContainsText_(Text_, '手术项目') or ContainsText_(Text_, '诊疗项目') or
    ContainsText_(Text_, '耗材编码') or ContainsText_(Text_, '项目名称') then
      Result := '项目匹配'
  else if ContainsText_(Text_, '限用') or ContainsText_(Text_, '适应症') or
    ContainsText_(Text_, '特级护理') or ContainsText_(Text_, '抗菌药物') or
    ContainsText_(Text_, '超限制') then
      Result := '限用条件'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '两次') or
    ContainsText_(Text_, '多收') then
      Result := '重复收费'
  else if ContainsText_(Text_, '目录外') or ContainsText_(Text_, '不在目录') or
    ContainsText_(Text_, '自费项目') or ContainsText_(Text_, '目录范围') then
      Result := '目录不符'
  else if ContainsText_(Text_, '缺失') or ContainsText_(Text_, '缺少') or
    ContainsText_(Text_, '未上传') or ContainsText_(Text_, '无盖章') then
      Result := '材料缺失'
  else
      Result := '合规通过';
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


{ Root-cause baseline.  Kept byte for byte from the Delphi source, and the same
  caveat as the sibling hotline desk applies: the table still carries the stale
  after-sales vocabulary (物流/快递, 瑕疵/裂纹, 优惠券/规则, 客服/态度) that does
  not occur in listing text, so this baseline falls through to 运营失误 almost
  every time and scores ~0 on the fixed split.  The field is really carried by
  GuardRoot_ below, which does speak the compliance vocabulary.  The port keeps
  the table and reports the consequence instead of silently repairing it. }
{ Root-cause baseline.  Kept byte for byte from the Delphi source, and the stale
  table strikes again: it still tests the 542 hotline vocabulary (物流/快递,
  瑕疵/裂, 优惠券/规则, 客服/态度), which never occurs in a bid review, so every
  row falls through to its fallback 材料缺失 and the rule root baseline is ~0 by
  construction.  The port keeps it, reports the number, and lets GuardRoot_
  (which does speak bid vocabulary) carry the field.  See KB 06 #50. }

{ Guard variant: Found = False lets the trained model fill the gap instead. }
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '全部符合') or ContainsText_(Text_, '全部匹配') or
    ContainsText_(Text_, '均符合') or ContainsText_(Text_, '无异常') then
      Result := '无异常'
  else if ContainsText_(Text_, '限用') or ContainsText_(Text_, '适应症') or
    ContainsText_(Text_, '特级护理') or ContainsText_(Text_, '抗菌药物') then
      Result := '政策限制'
  else if ContainsText_(Text_, '重复') or ContainsText_(Text_, '两次') or
    ContainsText_(Text_, '多收') then
      Result := '收费操作'
  else if ContainsText_(Text_, '缺失') or ContainsText_(Text_, '缺少') or
    ContainsText_(Text_, '未上传') or ContainsText_(Text_, '无盖章') then
      Result := '材料缺失'
  else if ContainsText_(Text_, '编码') or ContainsText_(Text_, '目录') or
    ContainsText_(Text_, '自费') or ContainsText_(Text_, '匹配') then
      Result := '目录维护'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 目录维护, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then
      Result := '目录维护';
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


{ Root-cause guard: this one speaks compliance.  Absolute claims -> 文案违规,
  certificates -> 资质缺失, title rules -> 平台规则, stuffing -> 运营失误,
  localisation -> 翻译错误, trademarks -> 知识产权.  Found = False means no
  strong signal, and only then does the trained model fill the field. }
{ Root-cause guard, in bid vocabulary: associations -> 关联关系, credit records ->
  信用记录, bond problems -> 保证金不足, qualification problems -> 资质过期,
  document defects -> 材料缺失.  Found = False means no strong signal and only

{ Routing table: each compliance family belongs to one handling group. }
{ Routing table: one review group per conclusion. }
{ Six conclusions map to six desks; the fallback is the audit desk. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '项目匹配' then
      Result := '医保办'
  else if Intent = '限用条件' then
      Result := '临床科室'
  else if Intent = '重复收费' then
      Result := '收费处'
  else if Intent = '目录不符' then
      Result := '信息科'
  else if Intent = '材料缺失' then
      Result := '病案室'
  else if Intent = '合规通过' then
      Result := '审计组'
  else
      Result := '审计组';
end;

{ Suggested action.  A high risk item is prefixed 高风险 rather than merely sorted
  first: in a bid opening the reviewer has to see it before the checklist. }
{ The six handling replies, verbatim from the source, with the 紧急 prefix the
  source uses (【优先】 here, not the 【阻断】/【高风险】 of the sibling desks). }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '项目匹配' then
      Result := '核对诊疗项目、手术和耗材编码与医保目录的对应关系，修正后重新上传。'
  else if Intent = '限用条件' then
      Result := '补齐适应症、手术记录或限用条件证明；不满足条件的项目按自费或拒付处理。'
  else if Intent = '重复收费' then
      Result := '冲正重复计费项目，核对同一天收费次数和退费记录后再结算。'
  else if Intent = '目录不符' then
      Result := '把目录外药品/耗材改为自费结算，补知情同意，目录内项目重新匹配。'
  else if Intent = '材料缺失' then
      Result := '一次性告知补正清单：病历首页、出院记录、费用清单、发票或盖章材料。'
  else if Intent = '合规通过' then
      Result := '审核通过，进入结算；保留审核记录和抽检样本。'
  else
      Result := '审核通过，进入结算；保留审核记录和抽检样本。';
  if Urgency = '紧急' then
      Result := '【优先】' + Result;
end;

{ Suggested first action.  A blocking item is prefixed and says 阻断 rather than
  merely sorting first, because in listing compliance the fix order matters. }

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

{ ----------------------------------------------------------------- TClaimDesk }

constructor TClaimDesk.Create;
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

destructor TClaimDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TClaimDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TClaimDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TClaimDesk.Title: string;
begin
  Result := '医保结算清单合规审核闭环台';
end;

function TClaimDesk.Headline: string;
begin
  Result := '从一条结算清单，到自动审核、标注、训练、评测和主动学习回灌，拒付风险在同一屏里看得见。';
end;

function TClaimDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TClaimDesk.ShortName: string;
begin
  Result := 'medicalclaim';
end;

function TClaimDesk.FileFilter: string;
begin
  Result := 'Bid CSV|*.csv|All files|*.*';
end;

function TClaimDesk.InputSample: string;
begin
  Result := '住院清单中的诊疗项目与医保目录编码不一致';
end;

function TClaimDesk.InfoText_: string;
begin
  Result := '适用场景：医院医保办、病案室、收费处、医保经办机构。左侧审核一条结算清单，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TClaimDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TClaimDesk.Error_: string;
begin
  Result := FError_;
end;

function TClaimDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TClaimDesk.Classify_(const T: string; out AConf: Double;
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

procedure TClaimDesk.ProcessInput(const Text_: string);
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

procedure TClaimDesk.SetDefaultInput_;
begin
  ProcessInput('投标人资质证书过期，安全生产许可证未提供，今天必须处理');
end;

procedure TClaimDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled listings: six risk families, twelve each, seven train /
    two dev / three test per category.  The test rows are adversarial on
    purpose: a city-looks complaint that also mentions 消防通道, or a
    market complaint that also mentions 小区, so the keyword baseline has to
    fail somewhere instead of being flattered by easy cases. }

  Add_('YB-5001', '住院清单中的诊疗项目与医保目录编码不一致', '项目匹配', '高', '目录维护', 'train');
  Add_('YB-5002', '手术项目编码对应错误，导致无法结算', '项目匹配', '高', '目录维护', 'train');
  Add_('YB-5003', '检查项目名称与目录名称不一致', '项目匹配', '中', '目录维护', 'train');
  Add_('YB-5004', '耗材编码匹配到了同类不同规格', '项目匹配', '高', '目录维护', 'train');
  Add_('YB-5005', '护理项目按特级护理计费，目录无此编码', '项目匹配', '高', '目录维护', 'train');
  Add_('YB-5006', '药品通用名与目录名不一致', '项目匹配', '中', '目录维护', 'train');
  Add_('YB-5007', '诊疗项目匹配错误，医院自建编码未对照', '项目匹配', '高', '目录维护', 'train');
  Add_('YB-5008', '结算清单项目编码与目录不一致，需重新匹配', '项目匹配', '高', '目录维护', 'test');
  Add_('YB-5009', '手术编码错误，项目匹配不上', '项目匹配', '高', '目录维护', 'dev');
  Add_('YB-5010', '耗材规格与目录不匹配', '项目匹配', '中', '目录维护', 'dev');
  Add_('YB-5011', '项目编码与目录不一致，收费次数正确', '项目匹配', '高', '目录维护', 'test');
  Add_('YB-5012', '药品名称与目录不符，收费次数正确', '项目匹配', '中', '目录维护', 'test');
  Add_('YB-5013', '限用药品缺少适应症记录', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5014', '特级护理不符合限用条件', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5015', '高值耗材使用无手术记录支持', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5016', '抗菌药物使用超出限制天数', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5017', '检查项目限门诊使用，住院清单出现', '限用条件', '中', '政策限制', 'train');
  Add_('YB-5018', '限用耗材无对应手术编码', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5019', '药品限儿童使用，患者为成人', '限用条件', '高', '政策限制', 'train');
  Add_('YB-5020', '限用药品缺适应症，且病历无记录', '限用条件', '高', '政策限制', 'test');
  Add_('YB-5021', '特级护理不符合条件，护理记录缺失', '限用条件', '高', '政策限制', 'dev');
  Add_('YB-5022', '限用药品缺适应症，收费次数正确', '限用条件', '高', '政策限制', 'dev');
  Add_('YB-5023', '限用药品缺适应症，但项目编码匹配正确', '限用条件', '高', '政策限制', 'test');
  Add_('YB-5024', '限用耗材无手术记录，收费项目存在重复', '限用条件', '高', '政策限制', 'test');
  Add_('YB-5025', '同一日两次收取一级护理费', '重复收费', '高', '收费操作', 'train');
  Add_('YB-5026', '手术费和材料费重复计费', '重复收费', '高', '收费操作', 'train');
  Add_('YB-5027', '同项目在两张清单重复出现', '重复收费', '高', '收费操作', 'train');
  Add_('YB-5028', '麻醉项目按两次收费', '重复收费', '高', '收费操作', 'train');
  Add_('YB-5029', '检查项目重复收取', '重复收费', '中', '收费操作', 'train');
  Add_('YB-5030', '床位费重复计算一天', '重复收费', '中', '收费操作', 'train');
  Add_('YB-5031', '同一天两次收取会诊费', '重复收费', '高', '收费操作', 'train');
  Add_('YB-5032', '护理费同一天重复收取两次', '重复收费', '高', '收费操作', 'test');
  Add_('YB-5033', '手术材料费重复计费', '重复收费', '高', '收费操作', 'dev');
  Add_('YB-5034', '床位费重复计算', '重复收费', '中', '收费操作', 'dev');
  Add_('YB-5035', '护理费重复收取，但项目编码和目录都正确', '重复收费', '高', '收费操作', 'test');
  Add_('YB-5036', '检查项目重复收费，病历材料齐全', '重复收费', '高', '收费操作', 'test');
  Add_('YB-5037', '药品不在医保目录，按自费结算', '目录不符', '高', '目录维护', 'train');
  Add_('YB-5038', '耗材不在目录范围，仍按医保上传', '目录不符', '高', '目录维护', 'train');
  Add_('YB-5039', '诊疗项目属于自费项目，清单标成医保', '目录不符', '高', '目录维护', 'train');
  Add_('YB-5040', '目录外药品未做自费知情同意', '目录不符', '中', '目录维护', 'train');
  Add_('YB-5041', '限制类耗材未在目录内', '目录不符', '高', '目录维护', 'train');
  Add_('YB-5042', '中药饮片不在目录，仍计入医保', '目录不符', '高', '目录维护', 'train');
  Add_('YB-5043', '康复项目不在目录范围', '目录不符', '中', '目录维护', 'train');
  Add_('YB-5044', '目录外药品按医保上传，且无自费同意书', '目录不符', '高', '目录维护', 'test');
  Add_('YB-5045', '耗材不在目录，仍按医保结算', '目录不符', '高', '目录维护', 'dev');
  Add_('YB-5046', '诊疗项目属自费，清单标记错误', '目录不符', '高', '目录维护', 'dev');
  Add_('YB-5047', '目录外药品按医保上传，但项目编码匹配正确', '目录不符', '高', '目录维护', 'test');
  Add_('YB-5048', '耗材不在目录，收费次数正确', '目录不符', '高', '目录维护', 'test');
  Add_('YB-5049', '结算清单缺少病历首页', '材料缺失', '中', '材料缺失', 'train');
  Add_('YB-5050', '费用清单缺少医院盖章', '材料缺失', '中', '材料缺失', 'train');
  Add_('YB-5051', '出院记录未上传', '材料缺失', '中', '材料缺失', 'train');
  Add_('YB-5052', '手术记录缺失，无法核对耗材', '材料缺失', '高', '材料缺失', 'train');
  Add_('YB-5053', '发票号码与清单不一致', '材料缺失', '中', '材料缺失', 'train');
  Add_('YB-5054', '病历缺少医嘱单', '材料缺失', '中', '材料缺失', 'train');
  Add_('YB-5055', '清单缺少患者签字', '材料缺失', '低', '材料缺失', 'train');
  Add_('YB-5056', '病历首页和出院记录都缺失', '材料缺失', '中', '材料缺失', 'test');
  Add_('YB-5057', '手术记录缺失，费用清单无盖章', '材料缺失', '中', '材料缺失', 'dev');
  Add_('YB-5058', '医嘱单缺失，发票号不一致', '材料缺失', '中', '材料缺失', 'dev');
  Add_('YB-5059', '病历首页缺失，但项目匹配和目录都正确', '材料缺失', '中', '材料缺失', 'test');
  Add_('YB-5060', '费用清单缺盖章，收费次数正确', '材料缺失', '中', '材料缺失', 'test');
  Add_('YB-5061', '项目编码、目录、病历、收费次数全部匹配', '合规通过', '低', '无异常', 'train');
  Add_('YB-5062', '药品和耗材均在目录，限用条件满足', '合规通过', '低', '无异常', 'train');
  Add_('YB-5063', '病历、发票、费用清单齐全，无重复收费', '合规通过', '低', '无异常', 'train');
  Add_('YB-5064', '手术记录与耗材编码一致', '合规通过', '低', '无异常', 'train');
  Add_('YB-5065', '护理项目与目录匹配，收费一次', '合规通过', '低', '无异常', 'train');
  Add_('YB-5066', '限用药品有适应症记录', '合规通过', '低', '无异常', 'train');
  Add_('YB-5067', '自费项目已做知情同意', '合规通过', '低', '无异常', 'train');
  Add_('YB-5068', '项目、目录、病历、收费次数全部符合', '合规通过', '低', '无异常', 'test');
  Add_('YB-5069', '药品目录内，限用条件满足', '合规通过', '低', '无异常', 'dev');
  Add_('YB-5070', '病历票据齐全，无重复收费', '合规通过', '低', '无异常', 'dev');
  Add_('YB-5071', '所有项目匹配、目录内、病历齐全，仅页码错', '合规通过', '低', '无异常', 'test');
  Add_('YB-5072', '目录、限用、收费次数都符合，发票号写错一位', '合规通过', '低', '无异常', 'test');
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

function TClaimDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TClaimDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TClaimTicket;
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
            { Listing specific: the one thing a reviewer looks for first is the
              emergency pile, so it gets its own preset next to the split views. }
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

procedure TClaimDesk.BuildSplits_;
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

function TClaimDesk.TrainIndexes_: TArray<Integer>;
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

procedure TClaimDesk.TrainCurrent_;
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

procedure TClaimDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TClaimDesk.EvalRules_;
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

procedure TClaimDesk.EvalInitial_;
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

procedure TClaimDesk.EvalCurrent_;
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
procedure TClaimDesk.BuildErrorRows_;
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

procedure TClaimDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TClaimDesk.Run_;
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

procedure TClaimDesk.ApplyActiveLearning;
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

procedure TClaimDesk.ResetModel;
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

procedure TClaimDesk.TrainNow;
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

function TClaimDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TClaimDesk.LabelOfRow_(const Row: Integer): string;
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

function TClaimDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TClaimDesk.ConfOfRow_(const Row: Integer): Double;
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

function TClaimDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TClaimDesk.KpiCount: Integer;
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
function TClaimDesk.Kpi(const Index: Integer): TClaimKpi;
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

function TClaimDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TClaimDesk.Column(const Index: Integer): TClaimColumn;
begin
  { Same six columns and widths as the source.  Column three is the urgency of
    the claim; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '结算清单文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TClaimDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TClaimDesk.Bar(const Index: Integer): TClaimBar;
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

function TClaimDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TClaimDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TClaimDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TClaimDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TClaimDesk.Cell(const Row, Col: Integer): string;
var
  P: TClaimTicket;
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

function TClaimDesk.Detail(const Row: Integer): string;
var
  P: TClaimTicket;
  Idx: Integer;
  Conf: Double;
  Ti, Ui, Ri, Ti2: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  { Detail is addressed by visible row, not by ticket index: the grid is
    filtered most of the time, and a detail card that ignored the filter would
    describe a different claim than the one under the cursor. }
  Idx := FVisible[Row];
  P := FTickets[Idx];
  Ti := Classify_(P.Text_, Conf, Ui, Ri, Ti2);
  Result :=
    '【样本】' + P.Id + ' · ' + LabelOfRow_(Idx) + sLineBreak +
    '文本：' + P.Text_ + sLineBreak +
    '审核结论：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause +
    '　处置组：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '结论正确', '结论错判 → ' + P.Intent) + sLineBreak +
    '严重度：' + Ui + ' · 根因：' + Ri + ' · 依据：' + Explain_(P.Text_) +
    sLineBreak + sLineBreak +
    '【建议回复】' + Reply_(P.Intent, P.Urgency) + sLineBreak + sLineBreak +
    '【闭环位置】' + IfThenStr_(ActivePos_(Idx) >= 0,
      '验证集已复核对齐',
      IfThenStr_(P.Split = 'train', '训练集，参与每轮训练',
        IfThenStr_(P.Split = 'dev', '验证集，待回灌',
          '测试集样本，固定评测集')));
end;

function TClaimDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,投标人文本,审查结论,风险等级,根因,复核组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 家投标人到 %s', [Length(FTickets), FileName]);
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

function TClaimDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=bid_qualification_review' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  投标资格性审查闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TClaimDesk.CurrentResultText_: string;
begin
  Result :=
    '【资格性审查结论】' + sLineBreak +
    '审查结论：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '严重度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '处置组：' + FCurTeam + sLineBreak + sLineBreak +
    '【判定依据】' + sLineBreak +
    '命中短语：' + Explain_(FCurText) + sLineBreak +
    '模型：字符二元组 + 朴素贝叶斯；风险等级/根因在强信号上叠加规则护栏。' +
    sLineBreak + sLineBreak +
    '【建议回复】' + sLineBreak +
    Reply_(FCurIntent, FCurUrgency) + sLineBreak + sLineBreak +
    '【闭环动作】' + sLineBreak +
    '1. 低置信度样本进入人工复核队列；' + sLineBreak +
    '2. 复核标签回灌训练集，重新训练；' + sLineBreak +
    '3. 用固定测试集比较初版与当前模型，避免"感觉变好了"。';
end;

function TClaimDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TClaimDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TClaimDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TClaimDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TClaimDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TClaimDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TClaimDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TClaimDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TClaimDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TClaimDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TClaimDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TClaimDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TClaimDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TClaimDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TClaimDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TClaimDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TClaimDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,Listing文本,风险类别,严重度,根因,切分. }
procedure TClaimDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条标注 Listing', [ExtractFileName(FileName),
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
