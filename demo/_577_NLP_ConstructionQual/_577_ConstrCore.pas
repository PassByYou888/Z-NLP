{
  _577_ConstrCore.pas - construction enterprise qualification (建筑业企业资质) application
  audit desk with a closed NLP loop, Lazarus/FPC port of _577_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: a qualification application -> audit verdict +
  risk tier + root cause + review group -> labelled corpus -> keyword baseline -> first
  naive Bayes model -> fixed test metrics -> low confidence review queue -> reviewer
  feedback on the dev split -> retrain -> delta.  The classifier is a real multinomial
  naive Bayes over character bigrams, trained in process on the 42 built-in training
  rows; every percentage is measured on the same fixed 18 row test split.

  Domain shape, all of it read out of the Delphi source rather than invented:
    * six audit verdicts: 人员不达标 / 业绩不达标 / 资产不达标 / 材料造假 / 社保不符 /
      申报通过;
    * five review groups for six verdicts: 人员不达标 and 申报通过 both go to 资质组;
      业绩不达标 -> 业绩组, 资产不达标 -> 财务组, 材料造假 -> 核查组,
      社保不符 -> 人员组.  The routing table is the source's;
    * six root causes: 人员配置 / 工程业绩 / 企业资产 / 材料真实性 / 社保缴纳 / 无异常;
    * 72 applications BB-57701..BB-57772, seven train / two dev / three test per verdict;
    * 30 highlight phrases from the source table, the trailing 尺寸 filler included;
    * risk tiers 高 36 / 中 24 / 低 12: the asset and social-insurance branches are 中;
    * the detail card labels the verdict 审核结论, the tier 风险等级, the group 审查组;
    * KpiCount = 4, ColumnCount = 6.

  Rule order: 人员 -> 业绩 -> 资产 -> 造假 -> 社保 -> 通过, with 申报通过 as the fallback.
  This desk is the harshest ladder of the batch so far, because three of the last four
  branches are pre-empted by single words owned by earlier branches (人员, 合同, 财务
  报表, 时间).  GuardRoot_ walks the same ladder with the root spelling, so a misrouted
  row keeps a foreign root cause; that asymmetry is what the joint metric counts.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all adjacent
      character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * Reply_ prefixes 【优先核查】 on 高.
    * LoadDefault_ keeps the source row order, so the first row of every verdict is a
      training row and the last three are the fixed test rows.

  Baseline quality: 67% (12/18), measured.  Six test rows are lost, and the pattern is
  the same one every ladder shows: a word owned by an earlier branch decides the row.
    * 业绩 in the performance branch owns 申报材料齐全，但业绩合同的公章编号与备案回执
      对不上 (r46), which is really a forgery case (材料造假);
    * 财务报表 in the asset branch owns 财务报表数据篡改 (r47);
    * 人员 in the staff branch owns 人员证书复印件拼接 (r48), another forgery case;
    * 人员 owns 材料齐全，但技术人员社保由关联公司代缴 (r58), a social-insurance case;
    * 时间 in the performance branch owns 社保缴纳时间不足 (r59), a social-insurance case;
    * 人员 owns the clean row 人员业绩资产社保均符合 (r70).

  The probes in RunChecks pin the same mechanism on the root axis: 财务报表数据篡改 gets
  the root 企业资产, 技术人员社保未在本单位缴纳 gets 人员配置, and the clean row
  人员业绩资产社保均符合 also gets 人员配置.  The joint metric therefore stays flat across
  the review pass (61% before, 67% after) while verdicts go 94% -> 100%: the review pass
  fixes the verdict label, not the guard's root cause.
}
unit _577_ConstrCore;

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
  TConstrTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TConstrKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TConstrColumn = record
    Title: string;
    Width: Double;
  end;

  TConstrBar = record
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
  TConstrDesk = class
  private
    FTickets: array of TConstrTicket;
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
    function Kpi(const Index: Integer): TConstrKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TConstrColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TConstrBar;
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
    '人员不达标', '业绩不达标', '资产不达标', '材料造假', '社保不符', '申报通过');
  { Six root causes, one per guard branch.  Where a root is spelled differently
    from its verdict the source table is followed literally. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '人员配置', '工程业绩', '企业资产', '材料真实性', '社保缴纳', '无异常');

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
    '人员不达标', '人员', '建造师', '职称', '技术工人', '业绩不达标', '业绩', '合同', '竣工验收', '规模', '资产不达标', '净资产',
    '注册资本', '资产', '审计报告', '材料造假', '造假', '伪造', '印章', '拼接', '社保不符', '社保', '缴纳', '单位', '人数',
    '申报通过', '达标', '齐全', '真实', '尺寸');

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
  if ContainsText_(Text_, '人员') or ContainsText_(Text_, '建造师') or ContainsText_(Text_, '职称') or ContainsText_(Text_, '技术工人') or ContainsText_(Text_, '配置') or ContainsText_(Text_, '证书') or ContainsText_(Text_, '专业') then
      Result := '人员不达标'
  else if ContainsText_(Text_, '业绩') or ContainsText_(Text_, '合同') or ContainsText_(Text_, '竣工验收') or ContainsText_(Text_, '规模') or ContainsText_(Text_, '类型') or ContainsText_(Text_, '时间') or ContainsText_(Text_, '承建') then
      Result := '业绩不达标'
  else if ContainsText_(Text_, '净资产') or ContainsText_(Text_, '注册资本') or ContainsText_(Text_, '资产') or ContainsText_(Text_, '审计报告') or ContainsText_(Text_, '验资') or ContainsText_(Text_, '财务报表') or ContainsText_(Text_, '固定资产') then
      Result := '资产不达标'
  else if ContainsText_(Text_, '造假') or ContainsText_(Text_, '伪造') or ContainsText_(Text_, '印章') or ContainsText_(Text_, '拼接') or ContainsText_(Text_, '篡改') or ContainsText_(Text_, '涂改') or ContainsText_(Text_, '原始凭证') then
      Result := '材料造假'
  else if ContainsText_(Text_, '社保') or ContainsText_(Text_, '缴纳') or ContainsText_(Text_, '单位') or ContainsText_(Text_, '人数') or ContainsText_(Text_, '断缴') or ContainsText_(Text_, '代缴') or ContainsText_(Text_, '时长') then
      Result := '社保不符'
  else if ContainsText_(Text_, '申报通过') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '真实') or ContainsText_(Text_, '社保在本单位') or ContainsText_(Text_, '审计通过') or ContainsText_(Text_, '无异常') then
      Result := '申报通过'
  else
      Result := '申报通过';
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
  if ContainsText_(Text_, '人员') or ContainsText_(Text_, '建造师') or ContainsText_(Text_, '职称') or ContainsText_(Text_, '技术工人') or ContainsText_(Text_, '配置') or ContainsText_(Text_, '证书') or ContainsText_(Text_, '专业') then
      Result := '人员配置'
  else if ContainsText_(Text_, '业绩') or ContainsText_(Text_, '合同') or ContainsText_(Text_, '竣工验收') or ContainsText_(Text_, '规模') or ContainsText_(Text_, '类型') or ContainsText_(Text_, '时间') or ContainsText_(Text_, '承建') then
      Result := '工程业绩'
  else if ContainsText_(Text_, '净资产') or ContainsText_(Text_, '注册资本') or ContainsText_(Text_, '资产') or ContainsText_(Text_, '审计报告') or ContainsText_(Text_, '验资') or ContainsText_(Text_, '财务报表') or ContainsText_(Text_, '固定资产') then
      Result := '企业资产'
  else if ContainsText_(Text_, '造假') or ContainsText_(Text_, '伪造') or ContainsText_(Text_, '印章') or ContainsText_(Text_, '拼接') or ContainsText_(Text_, '篡改') or ContainsText_(Text_, '涂改') or ContainsText_(Text_, '原始凭证') then
      Result := '材料真实性'
  else if ContainsText_(Text_, '社保') or ContainsText_(Text_, '缴纳') or ContainsText_(Text_, '单位') or ContainsText_(Text_, '人数') or ContainsText_(Text_, '断缴') or ContainsText_(Text_, '代缴') or ContainsText_(Text_, '时长') then
      Result := '社保缴纳'
  else if ContainsText_(Text_, '申报通过') or ContainsText_(Text_, '达标') or ContainsText_(Text_, '齐全') or ContainsText_(Text_, '真实') or ContainsText_(Text_, '社保在本单位') or ContainsText_(Text_, '审计通过') or ContainsText_(Text_, '无异常') then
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
  if Intent = '人员不达标' then Result := '资质组'
  else if Intent = '业绩不达标' then Result := '业绩组'
  else if Intent = '资产不达标' then Result := '财务组'
  else if Intent = '材料造假' then Result := '核查组'
  else if Intent = '社保不符' then Result := '人员组'
  else if Intent = '申报通过' then Result := '资质组'
  else Result := '资质组';
end;

function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '人员不达标' then
      Result := '核对技术负责人、注册建造师、职称人员和技术工人配置，缺项的退回补正。'
  else if Intent = '业绩不达标' then
      Result := '核对合同、验收和规模，业绩不达标的退回或降级申报。'
  else if Intent = '资产不达标' then
      Result := '核对净资产、注册资本和审计报告，资产不达标的退回。'
  else if Intent = '材料造假' then
      Result := '转资质核查，核对合同、印章、证书和原始凭证；涉嫌造假的移送处理。'
  else if Intent = '社保不符' then
      Result := '核对社保单位、人数和缴纳时长，社保不符的退回补正。'
  else if Intent = '申报通过' then
      Result := '人员、业绩、资产、社保和材料均符合后通过审查。'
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

{ ----------------------------------------------------------------- TConstrDesk }

constructor TConstrDesk.Create;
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

destructor TConstrDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TConstrDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TConstrDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TConstrDesk.Title: string;
begin
  Result := '建筑业企业资质申报审核闭环台';
end;

function TConstrDesk.Headline: string;
begin
  Result := '从一套建筑业资质申报材料，到自动审核、补正、标注、训练、评测和主动学习回灌，人员、业绩、资产和社保在同一屏里看得见。';
end;

function TConstrDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TConstrDesk.ShortName: string;
begin
  Result := 'constructionqual';
end;

function TConstrDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TConstrDesk.InputSample: string;
begin
  Result := '技术负责人职称不符合';
end;

function TConstrDesk.InfoText_: string;
begin
  Result := '适用场景：住建资质审查、建筑企业资质管理和申报代理。左侧审核一套申报材料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TConstrDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TConstrDesk.Error_: string;
begin
  Result := FError_;
end;

function TConstrDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TConstrDesk.Classify_(const T: string; out AConf: Double;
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

procedure TConstrDesk.ProcessInput(const Text_: string);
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

procedure TConstrDesk.SetDefaultInput_;
begin
  ProcessInput('技术负责人职称不符合');
end;

procedure TConstrDesk.LoadDefault;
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
  Add_('BB-57701', '技术负责人职称不符合', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57702', '注册建造师数量不足', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57703', '中级职称人员不足', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57704', '技术工人数量不够', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57705', '人员专业不配套', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57706', '技术负责人业绩不足', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57707', '注册人员证书过期', '人员不达标', '高', '人员配置', 'train');
  Add_('BB-57708', '材料齐全，但注册建造师数量不足', '人员不达标', '高', '人员配置', 'dev');
  Add_('BB-57709', '人员名单完整，但职称不符', '人员不达标', '高', '人员配置', 'dev');
  Add_('BB-57710', '材料齐全，但注册建造师数量不足', '人员不达标', '高', '人员配置', 'test');
  Add_('BB-57711', '中级职称人员不足', '人员不达标', '高', '人员配置', 'test');
  Add_('BB-57712', '技术工人数量不够', '人员不达标', '高', '人员配置', 'test');
  Add_('BB-57713', '企业业绩规模不达标', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57714', '业绩合同金额不足', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57715', '业绩项目未竣工验收', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57716', '业绩类型不符合资质要求', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57717', '业绩时间超出规定', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57718', '业绩证明材料缺失', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57719', '业绩项目非本企业承建', '业绩不达标', '高', '工程业绩', 'train');
  Add_('BB-57720', '材料齐全，但业绩合同金额不足', '业绩不达标', '高', '工程业绩', 'dev');
  Add_('BB-57721', '业绩清单完整，但项目未验收', '业绩不达标', '高', '工程业绩', 'dev');
  Add_('BB-57722', '材料齐全，但业绩合同金额不足', '业绩不达标', '高', '工程业绩', 'test');
  Add_('BB-57723', '业绩项目未竣工验收', '业绩不达标', '高', '工程业绩', 'test');
  Add_('BB-57724', '业绩类型不符合资质要求', '业绩不达标', '高', '工程业绩', 'test');
  Add_('BB-57725', '净资产低于资质标准', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57726', '注册资本不足', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57727', '财务报表净资产为负', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57728', '资产证明与审计报告不符', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57729', '固定资产不足', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57730', '验资报告过期', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57731', '资产被重复计算', '资产不达标', '中', '企业资产', 'train');
  Add_('BB-57732', '材料齐全，但净资产低于标准', '资产不达标', '中', '企业资产', 'dev');
  Add_('BB-57733', '审计报告完整，但注册资本不足', '资产不达标', '中', '企业资产', 'dev');
  Add_('BB-57734', '材料齐全，但净资产低于标准', '资产不达标', '中', '企业资产', 'test');
  Add_('BB-57735', '注册资本不足', '资产不达标', '中', '企业资产', 'test');
  Add_('BB-57736', '资产证明与审计报告不符', '资产不达标', '中', '企业资产', 'test');
  Add_('BB-57737', '业绩合同印章伪造', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57738', '人员证书复印件拼接', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57739', '财务报表数据篡改', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57740', '业绩发票与合同不符', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57741', '社保记录伪造', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57742', '资质证书涂改', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57743', '申报数据与原始凭证不符', '材料造假', '高', '材料真实性', 'train');
  Add_('BB-57744', '申报材料齐全，但业绩合同的公章编号与备案回执对不上，按材料造假处理', '材料造假', '高', '材料真实性', 'dev');
  Add_('BB-57745', '材料完整，但人员证书拼接', '材料造假', '高', '材料真实性', 'dev');
  Add_('BB-57746', '申报材料齐全，但业绩合同的公章编号与备案回执对不上', '材料造假', '高', '材料真实性', 'test');
  Add_('BB-57747', '财务报表数据篡改', '材料造假', '高', '材料真实性', 'test');
  Add_('BB-57748', '人员证书复印件拼接', '材料造假', '高', '材料真实性', 'test');
  Add_('BB-57749', '技术人员社保未在本单位缴纳', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57750', '社保由关联公司代缴', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57751', '社保记录缺失', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57752', '社保缴纳时间不足', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57753', '社保人数与申报不符', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57754', '社保单位名称不一致', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57755', '社保断缴', '社保不符', '中', '社保缴纳', 'train');
  Add_('BB-57756', '材料齐全，但技术人员社保由关联公司代缴', '社保不符', '中', '社保缴纳', 'dev');
  Add_('BB-57757', '社保清单完整，但人数不符', '社保不符', '中', '社保缴纳', 'dev');
  Add_('BB-57758', '材料齐全，但技术人员社保由关联公司代缴', '社保不符', '中', '社保缴纳', 'test');
  Add_('BB-57759', '社保缴纳时间不足', '社保不符', '中', '社保缴纳', 'test');
  Add_('BB-57760', '社保人数与申报不符', '社保不符', '中', '社保缴纳', 'test');
  Add_('BB-57761', '人员业绩资产社保均符合', '申报通过', '低', '无异常', 'train');
  Add_('BB-57762', '申报材料齐全', '申报通过', '低', '无异常', 'train');
  Add_('BB-57763', '资质标准逐项达标', '申报通过', '低', '无异常', 'train');
  Add_('BB-57764', '业绩真实可查', '申报通过', '低', '无异常', 'train');
  Add_('BB-57765', '社保在本单位缴纳', '申报通过', '低', '无异常', 'train');
  Add_('BB-57766', '财务报表审计通过', '申报通过', '低', '无异常', 'train');
  Add_('BB-57767', '资质审查通过', '申报通过', '低', '无异常', 'train');
  Add_('BB-57768', '材料齐全，但有一份附件待补', '申报通过', '低', '无异常', 'dev');
  Add_('BB-57769', '审核通过，已公示', '申报通过', '低', '无异常', 'dev');
  Add_('BB-57770', '人员业绩资产社保均符合', '申报通过', '低', '无异常', 'test');
  Add_('BB-57771', '申报材料齐全', '申报通过', '低', '无异常', 'test');
  Add_('BB-57772', '资质标准逐项达标', '申报通过', '低', '无异常', 'test');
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

function TConstrDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TConstrDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TConstrTicket;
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

procedure TConstrDesk.BuildSplits_;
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

function TConstrDesk.TrainIndexes_: TArray<Integer>;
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

procedure TConstrDesk.TrainCurrent_;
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

procedure TConstrDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TConstrDesk.EvalRules_;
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

procedure TConstrDesk.EvalInitial_;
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

procedure TConstrDesk.EvalCurrent_;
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
procedure TConstrDesk.BuildErrorRows_;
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

procedure TConstrDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TConstrDesk.Run_;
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

procedure TConstrDesk.ApplyActiveLearning;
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

procedure TConstrDesk.ResetModel;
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

procedure TConstrDesk.TrainNow;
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

function TConstrDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TConstrDesk.LabelOfRow_(const Row: Integer): string;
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

function TConstrDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TConstrDesk.ConfOfRow_(const Row: Integer): Double;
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

function TConstrDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TConstrDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TConstrDesk.Kpi(const Index: Integer): TConstrKpi;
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

function TConstrDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TConstrDesk.Column(const Index: Integer): TConstrColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '资质申报文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TConstrDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TConstrDesk.Bar(const Index: Integer): TConstrBar;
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

function TConstrDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TConstrDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TConstrDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TConstrDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TConstrDesk.Cell(const Row, Col: Integer): string;
var
  P: TConstrTicket;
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
function TConstrDesk.Detail(const Row: Integer): string;
var
  H: TConstrTicket;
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
    '审查组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TConstrDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,资质申报文本,审核结论,风险等级,根因,审查组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套申报材料到 %s', [Length(FTickets), FileName]);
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

function TConstrDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=construction_qualification' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  建筑业企业资质申报审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TConstrDesk.CurrentResultText_: string;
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

function TConstrDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TConstrDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TConstrDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TConstrDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TConstrDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TConstrDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TConstrDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TConstrDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TConstrDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TConstrDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TConstrDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TConstrDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TConstrDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TConstrDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TConstrDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TConstrDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TConstrDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV whose header reads 编号,资质申报文本,审核结论,风险等级,根因,审查组. }
procedure TConstrDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套申报材料', [ExtractFileName(FileName),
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