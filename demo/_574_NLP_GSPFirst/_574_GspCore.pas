{
  _574_GspCore.pas - first-company (首营) supplier qualification audit desk with a
  closed NLP loop, Lazarus/FPC port of _574_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: a supplier dossier -> audit verdict + risk
  tier + root cause + audit group -> labelled corpus -> keyword baseline -> first
  naive Bayes model -> fixed test metrics -> low confidence review queue -> reviewer
  feedback on the dev split -> retrain -> delta.  The classifier is a real
  multinomial naive Bayes over character bigrams, trained in process on the 42
  built-in training rows; every percentage is measured on the same fixed 18 row
  test split.

  Domain shape:
    * six audit verdicts (证照过期/经营范围不符/首营资料缺失/质检报告异常/冷链资质缺失/
      审核通过);
    * three audit groups (首营审核组/资料组/质量组): 证照过期, 经营范围不符 and 审核通过
      all go to 首营审核组, and 质检报告异常 plus 冷链资质缺失 share 质量组, so six
      verdicts use three names.  That is the source routing table and it is asserted;
    * six root causes (证照有效期/经营范围/资料完整性/质检报告/冷链资质/无异常).  Five of
      them are deliberately not the verdict name;
    * 72 dossiers BB-57401..BB-57472, 7 train / 2 dev / 3 test per class;
    * 30 highlight phrases (the source table, trailing 尺寸 included);
    * risk tier 高/中/低 = 36/24/12, reply prefix 【优先核查】 keys on 高;
    * the detail card labels the verdict 审核结论, the tier 风险等级, the group 审核组;
    * KpiCount = 4.

  Baseline quality: 39% (7/18).  Eleven test rows are lost, all of them word ownership in
  the source ladder, kept verbatim instead of being patched: 许可证 in the licence
  branch owns 供货方许可证范围不含生物制品 and 未提供药品经营许可证; 过期 owns
  质检报告已过期; 未提供 in the material branch owns 未提供冷链运输温度记录 (material
  runs before cold chain); 报告 in the report branch owns 冷藏车验证报告缺失 (报告 runs
  before 冷链); 齐全 in the clean branch catches 首营资料基本齐全，但缺质量保证协议
  because 缺少 and 质量协议 do not match 缺 / 质量保证协议; 质量协议 owns
  首营企业证照、范围和质量协议齐全 and 批件 owns 首营品种注册批件和质检报告齐全; and
  GSP owns 供货方GSP证书在有效期内.  The chain order is the source's and 39% is pinned
  as measured.

  Rule order: RuleIntent_ tests 证照过期 -> 经营范围不符 -> 首营资料缺失 -> 质检报告异常
  -> 冷链资质缺失 -> 审核通过, with 审核通过 as the fallback.  GuardRoot_ walks the same
  ladder and returns the root of whichever branch caught the row, so a misrouted row
  keeps a foreign root cause -- the asymmetry the joint metric exposes.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
    * Reply_ prefixes 【优先核查】 on 高.
}
unit _574_GspCore;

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
  TGspTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TGspKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TGspColumn = record
    Title: string;
    Width: Double;
  end;

  TGspBar = record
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
  TGspDesk = class
  private
    FTickets: array of TGspTicket;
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
    function Kpi(const Index: Integer): TGspKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TGspColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TGspBar;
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
  { The six audit verdicts, in the order the source IntentList audits them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '证照过期', '经营范围不符', '首营资料缺失', '质检报告异常', '冷链资质缺失', '审核通过');
  { Six root causes, one per guard branch.  Five differ from the verdict name on
    purpose (证照有效期, 经营范围, 资料完整性, 质检报告, 冷链资质) and the source
    table is followed literally. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '证照有效期', '经营范围', '资料完整性', '质检报告', '冷链资质', '无异常');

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
    '证照过期', '过期', '许可证', 'GSP', '营业执照', '经营范围不符',
    '经营范围', '超范围', '生物制品', '麻醉药品', '首营资料缺失', '缺少',
    '未提供', '资料不全', '授权', '质检报告异常', '质检报告', '批次',
    '检验', '不合格', '冷链资质缺失', '冷链', '冷藏', '温度记录',
    '验证报告', '审核通过', '证照有效', '范围一致', '质检合格', '尺寸');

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

{ Keyword baseline: 证照 -> 范围 -> 资料 -> 质检 -> 冷链 -> 通过, with 审核通过 as the
  fallback.  Words and order are the source table's, which is why the baseline is 39%:
  许可证 in the licence branch owns two material and scope rows, 过期 owns 质检报告已过期,
  未提供 owns the cold-chain row that names 温度记录, 报告 owns 冷藏车验证报告缺失, and
  齐全 in the clean branch catches a row whose defect word the material branch does not
  know (缺 / 质量保证协议 instead of 缺少 / 质量协议). }
function RuleIntent_(const Text_: string): string;
begin  if ContainsText_(Text_, '过期') or ContainsText_(Text_, '许可证') or ContainsText_(Text_, 'GSP') or ContainsText_(Text_, '营业执照') or ContainsText_(Text_, '到期') or ContainsText_(Text_, '失效') or ContainsText_(Text_, '吊销') then
      Result := '证照过期'
  else if ContainsText_(Text_, '经营范围') or ContainsText_(Text_, '超范围') or ContainsText_(Text_, '生物制品') or ContainsText_(Text_, '麻醉药品') or ContainsText_(Text_, '精神药品') or ContainsText_(Text_, '经营方式') or ContainsText_(Text_, '品种') then
      Result := '经营范围不符'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '资料不全') or ContainsText_(Text_, '授权') or ContainsText_(Text_, '批件') or ContainsText_(Text_, '质量协议') or ContainsText_(Text_, '公章') then
      Result := '首营资料缺失'
  else if ContainsText_(Text_, '质检报告') or ContainsText_(Text_, '批次') or ContainsText_(Text_, '检验') or ContainsText_(Text_, '不合格') or ContainsText_(Text_, '签字') or ContainsText_(Text_, '报告') or ContainsText_(Text_, '含量') then
      Result := '质检报告异常'
  else if ContainsText_(Text_, '冷链') or ContainsText_(Text_, '冷藏') or ContainsText_(Text_, '温度记录') or ContainsText_(Text_, '验证报告') or ContainsText_(Text_, '冷库') or ContainsText_(Text_, '冷藏车') or ContainsText_(Text_, '培训') then
      Result := '冷链资质缺失'
  else if ContainsText_(Text_, '审核通过') or ContainsText_(Text_, '证照有效') or ContainsText_(Text_, '范围一致') or ContainsText_(Text_, '质检合格') or ContainsText_(Text_, '冷链完整') or ContainsText_(Text_, '无异常') or ContainsText_(Text_, '齐全') then
      Result := '审核通过'
  else
      Result := '审核通过';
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

{ Root-cause guard: the same ladder, one root per branch, and 无异常 only on the
  clean branch.  Only 经营范围 doubles as its own verdict name; the other five roots
  are spelled differently in the source table and both spellings are kept. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin  Found := True;
  if ContainsText_(Text_, '过期') or ContainsText_(Text_, '许可证') or ContainsText_(Text_, 'GSP') or ContainsText_(Text_, '营业执照') or ContainsText_(Text_, '到期') or ContainsText_(Text_, '失效') or ContainsText_(Text_, '吊销') then
      Result := '证照有效期'
  else if ContainsText_(Text_, '经营范围') or ContainsText_(Text_, '超范围') or ContainsText_(Text_, '生物制品') or ContainsText_(Text_, '麻醉药品') or ContainsText_(Text_, '精神药品') or ContainsText_(Text_, '经营方式') or ContainsText_(Text_, '品种') then
      Result := '经营范围'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '资料不全') or ContainsText_(Text_, '授权') or ContainsText_(Text_, '批件') or ContainsText_(Text_, '质量协议') or ContainsText_(Text_, '公章') then
      Result := '资料完整性'
  else if ContainsText_(Text_, '质检报告') or ContainsText_(Text_, '批次') or ContainsText_(Text_, '检验') or ContainsText_(Text_, '不合格') or ContainsText_(Text_, '签字') or ContainsText_(Text_, '报告') or ContainsText_(Text_, '含量') then
      Result := '质检报告'
  else if ContainsText_(Text_, '冷链') or ContainsText_(Text_, '冷藏') or ContainsText_(Text_, '温度记录') or ContainsText_(Text_, '验证报告') or ContainsText_(Text_, '冷库') or ContainsText_(Text_, '冷藏车') or ContainsText_(Text_, '培训') then
      Result := '冷链资质'
  else if ContainsText_(Text_, '审核通过') or ContainsText_(Text_, '证照有效') or ContainsText_(Text_, '范围一致') or ContainsText_(Text_, '质检合格') or ContainsText_(Text_, '冷链完整') or ContainsText_(Text_, '无异常') or ContainsText_(Text_, '齐全') then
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

{ Routing table: 证照过期, 经营范围不符 and 审核通过 share 首营审核组, and 质检报告异常
  plus 冷链资质缺失 share 质量组, so six verdicts use three group names.  Asserted by
  the form's routing check. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '证照过期' then Result := '首营审核组'
  else if Intent = '经营范围不符' then Result := '首营审核组'
  else if Intent = '首营资料缺失' then Result := '资料组'
  else if Intent = '质检报告异常' then Result := '质量组'
  else if Intent = '冷链资质缺失' then Result := '质量组'
  else if Intent = '审核通过' then Result := '首营审核组'
  else Result := '首营审核组';
end;

{ Suggested reply per verdict, copied from the source wording.  The prefix keys on
  高 and is 【优先核查】. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '证照过期' then
      Result := '核对许可证、GSP证书和营业执照有效期，过期证照不得首营。'
  else if Intent = '经营范围不符' then
      Result := '核对许可证经营范围和采购品种，超范围供货不得首营。'
  else if Intent = '首营资料缺失' then
      Result := '一次性告知补正清单，补齐证照、授权、批件和质量协议。'
  else if Intent = '质检报告异常' then
      Result := '核对报告批次、检验项目、结论和签字，异常报告不得收货。'
  else if Intent = '冷链资质缺失' then
      Result := '核对冷藏资质、验证报告和温度记录，缺一项不得经营冷链药品。'
  else if Intent = '审核通过' then
      Result := '证照、范围、质量协议、质检和冷链均符合后通过。'
  else
      Result := '证照、范围、质量协议、质检和冷链均符合后通过。';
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

{ ----------------------------------------------------------------- TGspDesk }

constructor TGspDesk.Create;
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

destructor TGspDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TGspDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TGspDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TGspDesk.Title: string;
begin
  Result := '药品首营资料审核闭环台';
end;

function TGspDesk.Headline: string;
begin
  Result := '从一套首营资料，到自动审核、退回补正、标注、训练、评测和主动学习回灌，证照、范围、质检和冷链在同一屏里看得见。';
end;

function TGspDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TGspDesk.ShortName: string;
begin
  Result := 'gspfirst';
end;

function TGspDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TGspDesk.InputSample: string;
begin
  Result := '供货方药品经营许可证已过期';
end;

function TGspDesk.InfoText_: string;
begin
  Result := '适用场景：医药公司质管部、连锁药房、药品批发和GSP合规。左侧审核一套首营资料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TGspDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TGspDesk.Error_: string;
begin
  Result := FError_;
end;

function TGspDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TGspDesk.Classify_(const T: string; out AConf: Double;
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

procedure TGspDesk.ProcessInput(const Text_: string);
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

procedure TGspDesk.SetDefaultInput_;
begin
  ProcessInput('供货方药品经营许可证已过期');
end;

procedure TGspDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled dossiers: six verdicts, twelve each, seven train / two dev / three
    test per class.  The test rows are adversarial on purpose: a scope defect whose
    only licence word is 许可证, a cold-chain defect that opens with 未提供, and clean
    rows that name 质量协议 or GSP - the baseline has to lose on those rows instead of
    being flattered by easy ones. }
  Add_('BB-57401', '供货方药品经营许可证已过期', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57402', 'GSP证书到期未换证', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57403', '营业执照已注销', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57404', '首营企业许可证有效期不足', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57405', '药品生产许可证失效', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57406', '供货方未通过年度GSP检查', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57407', '经营许可证被吊销', '证照过期', '高', '证照有效期', 'train');
  Add_('BB-57408', '首营资料齐全，但许可证已过期', '证照过期', '高', '证照有效期', 'dev');
  Add_('BB-57409', '证照复印件完整，但GSP证书失效', '证照过期', '高', '证照有效期', 'dev');
  Add_('BB-57410', '首营资料齐全，但药品经营许可证已过期', '证照过期', '高', '证照有效期', 'test');
  Add_('BB-57411', 'GSP证书到期未换证', '证照过期', '高', '证照有效期', 'test');
  Add_('BB-57412', '营业执照已注销', '证照过期', '高', '证照有效期', 'test');
  Add_('BB-57413', '供货方许可证范围不含冷链药品', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57414', '经营范围为中成药，却供应注射剂', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57415', '供货方无麻醉药品经营资格', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57416', '许可证范围不含第二类精神药品', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57417', '生产企业超出批准范围生产', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57418', '供货方经营范围与采购品种不符', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57419', '经营方式为零售，却按批发供货', '经营范围不符', '高', '经营范围', 'train');
  Add_('BB-57420', '首营资料齐全，但许可证范围不含生物制品，按经营范围不符处理', '经营范围不符', '高', '经营范围', 'dev');
  Add_('BB-57421', '证照完整，但经营方式与采购不符', '经营范围不符', '高', '经营范围', 'dev');
  Add_('BB-57422', '首营资料齐全，但供货方许可证范围不含生物制品', '经营范围不符', '高', '经营范围', 'test');
  Add_('BB-57423', '供货方无麻醉药品经营资格', '经营范围不符', '高', '经营范围', 'test');
  Add_('BB-57424', '许可证范围不含第二类精神药品', '经营范围不符', '高', '经营范围', 'test');
  Add_('BB-57425', '首营企业缺少营业执照', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57426', '未提供药品经营许可证', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57427', '缺少法人授权委托书', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57428', '首营品种缺少注册批件', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57429', '未提供质量保证协议', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57430', '缺少开票信息', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57431', '首营资料未加盖公章', '首营资料缺失', '中', '资料完整性', 'train');
  Add_('BB-57432', '首营资料基本齐全，但缺质量保证协议', '首营资料缺失', '中', '资料完整性', 'dev');
  Add_('BB-57433', '有许可证，但缺法人授权书', '首营资料缺失', '中', '资料完整性', 'dev');
  Add_('BB-57434', '首营资料基本齐全，但缺质量保证协议', '首营资料缺失', '中', '资料完整性', 'test');
  Add_('BB-57435', '首营品种缺少注册批件', '首营资料缺失', '中', '资料完整性', 'test');
  Add_('BB-57436', '未提供药品经营许可证', '首营资料缺失', '中', '资料完整性', 'test');
  Add_('BB-57437', '质检报告批次与到货批次不符', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57438', '检验报告缺少检验人签字', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57439', '报告结论为不合格仍采购', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57440', '质检报告已过期', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57441', '报告项目缺少含量测定', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57442', '检验报告编号重复', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57443', '报告与药品名称不符', '质检报告异常', '中', '质检报告', 'train');
  Add_('BB-57444', '首营资料齐全，但质检报告批次不符', '质检报告异常', '中', '质检报告', 'dev');
  Add_('BB-57445', '报告完整，但缺少检验人签字', '质检报告异常', '中', '质检报告', 'dev');
  Add_('BB-57446', '首营资料齐全，但质检报告批次不符', '质检报告异常', '中', '质检报告', 'test');
  Add_('BB-57447', '报告结论为不合格仍采购', '质检报告异常', '中', '质检报告', 'test');
  Add_('BB-57448', '质检报告已过期', '质检报告异常', '中', '质检报告', 'test');
  Add_('BB-57449', '冷链药品供货方无冷藏运输资质', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57450', '未提供冷链运输温度记录', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57451', '冷藏车验证报告缺失', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57452', '冷库温度监测设备未校准', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57453', '冷链交接单缺少温度记录', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57454', '供货方无冷库', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57455', '运输人员未培训', '冷链资质缺失', '高', '冷链资质', 'train');
  Add_('BB-57456', '首营资料齐全，但无冷链运输资质', '冷链资质缺失', '高', '冷链资质', 'dev');
  Add_('BB-57457', '有冷链协议，但无温度记录', '冷链资质缺失', '高', '冷链资质', 'dev');
  Add_('BB-57458', '首营资料齐全，但供货方无冷链运输资质', '冷链资质缺失', '高', '冷链资质', 'test');
  Add_('BB-57459', '未提供冷链运输温度记录', '冷链资质缺失', '高', '冷链资质', 'test');
  Add_('BB-57460', '冷藏车验证报告缺失', '冷链资质缺失', '高', '冷链资质', 'test');
  Add_('BB-57461', '首营企业证照、范围和质量协议齐全', '审核通过', '低', '无异常', 'train');
  Add_('BB-57462', '首营品种注册批件和质检报告齐全', '审核通过', '低', '无异常', 'train');
  Add_('BB-57463', '供货方GSP证书有效', '审核通过', '低', '无异常', 'train');
  Add_('BB-57464', '冷链资质和温度记录完整', '审核通过', '低', '无异常', 'train');
  Add_('BB-57465', '法人授权和开票信息齐全', '审核通过', '低', '无异常', 'train');
  Add_('BB-57466', '首营资料审核通过', '审核通过', '低', '无异常', 'train');
  Add_('BB-57467', '证照范围与采购品种一致', '审核通过', '低', '无异常', 'train');
  Add_('BB-57468', '首营资料齐全，但有一份附件待补', '审核通过', '低', '无异常', 'dev');
  Add_('BB-57469', 'GSP证书在有效期内，审核通过', '审核通过', '低', '无异常', 'dev');
  Add_('BB-57470', '首营企业证照、范围和质量协议齐全', '审核通过', '低', '无异常', 'test');
  Add_('BB-57471', '首营品种注册批件和质检报告齐全', '审核通过', '低', '无异常', 'test');
  Add_('BB-57472', '供货方GSP证书在有效期内', '审核通过', '低', '无异常', 'test');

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

function TGspDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TGspDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TGspTicket;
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

procedure TGspDesk.BuildSplits_;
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

function TGspDesk.TrainIndexes_: TArray<Integer>;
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

procedure TGspDesk.TrainCurrent_;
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

procedure TGspDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TGspDesk.EvalRules_;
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

procedure TGspDesk.EvalInitial_;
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

procedure TGspDesk.EvalCurrent_;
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
procedure TGspDesk.BuildErrorRows_;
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

procedure TGspDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TGspDesk.Run_;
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

procedure TGspDesk.ApplyActiveLearning;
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

procedure TGspDesk.ResetModel;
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

procedure TGspDesk.TrainNow;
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

function TGspDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TGspDesk.LabelOfRow_(const Row: Integer): string;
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

function TGspDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TGspDesk.ConfOfRow_(const Row: Integer): Double;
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

function TGspDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TGspDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TGspDesk.Kpi(const Index: Integer): TGspKpi;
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

function TGspDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TGspDesk.Column(const Index: Integer): TGspColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '首营资料文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '审核结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TGspDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TGspDesk.Bar(const Index: Integer): TGspBar;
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

function TGspDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TGspDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TGspDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TGspDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TGspDesk.Cell(const Row, Col: Integer): string;
var
  P: TGspTicket;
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
function TGspDesk.Detail(const Row: Integer): string;
var
  H: TGspTicket;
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

function TGspDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,首营资料文本,审核结论,风险等级,根因,审核组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套首营资料到 %s', [Length(FTickets), FileName]);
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

function TGspDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=gsp_first_company' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  药品首营资料审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TGspDesk.CurrentResultText_: string;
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

function TGspDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TGspDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TGspDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TGspDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TGspDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TGspDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TGspDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TGspDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TGspDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TGspDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TGspDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TGspDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TGspDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TGspDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TGspDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TGspDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TGspDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV whose header reads 编号,首营资料文本,审核结论,风险等级,根因,划分. }
procedure TGspDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套首营资料', [ExtractFileName(FileName),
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