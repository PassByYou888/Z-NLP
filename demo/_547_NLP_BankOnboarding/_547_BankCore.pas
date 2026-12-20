{
  _547_BankCore.pas - corporate account onboarding review desk with a closed NLP
  loop, Lazarus/FPC port of _547_LoopUnit.pas (Delphi VCL).

  One screen shows every stage of the pipeline at once: raw onboarding file
  text -> conclusion + risk tier + root cause + review desk -> labelled data ->
  keyword baseline -> trained model -> fixed test metrics -> low confidence
  review queue -> reviewer feedback on the dev split -> retrain -> delta.
  Nothing is faked: the classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training files, and
  every percentage on screen is measured on the same fixed 18 file test split.

  Domain differences from the sibling desks _545/_546 (same engine, other
  business):
    * six conclusions and six review desks (开户组/客户经理/合规组/审批组/
      反洗钱组; 客户经理 covers two conclusions);
    * six root causes (关联风险/行业限制/受益所有人/证件缺失/地址异常/资料完整);
    * 72 files BK-7001..BK-7072, 7 train / 2 dev / 3 test each;
    * the reply prefix is 【高风险】 and it is applied on 高 only; the source
      never emits 紧急 for these files, so the guard urgency falls back to 低;
    * KpiCount = 4, exactly as the source screen.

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
    * Unlike 542..546, RuleRoot_ here is NOT stale: the source delegates to
      GuardRoot_ and falls back to 资料完整, so no dead keyword table is carried
      over.  This is the first sibling where the rule root baseline actually
      scores, which is why the numbers differ from its neighbours.
}
unit _547_BankCore;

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
  TBankTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TBankKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TBankColumn = record
    Title: string;
    Width: Double;
  end;

  TBankBar = record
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
  TBankDesk = class
  private
    FTickets: array of TBankTicket;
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
    function Kpi(const Index: Integer): TBankKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TBankColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TBankBar;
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
  { The six onboarding conclusions, in the source order: clean file, missing
    legal papers, missing beneficial owner, address proof mismatch, restricted
    scope, and high risk association. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '资料齐全', '法人资料缺失', '受益所有人缺失', '地址证明不符', '经营范围受限',
    '高风险关联');
  { Six root causes: one per conclusion, with 资料完整 as the fallback for a
    file the guard cannot fault. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '关联风险', '行业限制', '受益所有人', '证件缺失', '地址异常', '资料完整');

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
  { The 24 phrases the maintainer sees highlighted on a corporate account file.
    They are the incorporation words (营业执照/法人/身份证/授权书), the
    ownership words (受益所有人/穿透/股权结构), the restricted-scope words
    (经营范围/虚拟货币/博彩), the address words (地址/租赁合同/水电费) and the
    KYC words (高风险/制裁/黑名单/关联). }
  KEY_PHRASES: array[0..23] of string = (
    '营业执照', '法人', '身份证', '授权书', '受益所有人', '穿透',
    '股权结构', '经营范围', '虚拟货币', '博彩', '地址', '租赁合同',
    '水电费', '开户', '资料', '齐全', '高风险', '制裁',
    '黑名单', '关联', '合规', '审批', '补正', '风险');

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
{ Keyword baseline: the source order is sanctions first, then restricted
  business scope, then beneficial ownership, then the legal representative's
  papers, then address proof, and 资料齐全 as the fallback.  Crude on purpose:
  a file that mentions both a missing ID card and a lease lands on whichever
  word comes first, which is exactly why the baseline has to lose on the mixed
  rows. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '制裁') or ContainsText_(Text_, '涉诈') or
     ContainsText_(Text_, '黑名单') or ContainsText_(Text_, '关联交易') or
     ContainsText_(Text_, '高风险') or ContainsText_(Text_, '洗钱') then
      Result := '高风险关联'
  else if ContainsText_(Text_, '经营范围') or ContainsText_(Text_, '博彩') or
     ContainsText_(Text_, '跨境支付') or ContainsText_(Text_, '金融业务') or
     ContainsText_(Text_, '虚拟货币') or ContainsText_(Text_, '典当') then
      Result := '经营范围受限'
  else if ContainsText_(Text_, '受益所有人') or ContainsText_(Text_, '穿透') or
     ContainsText_(Text_, '25%') or ContainsText_(Text_, '股权结构') then
      Result := '受益所有人缺失'
  else if ContainsText_(Text_, '法人') or ContainsText_(Text_, '法定代表人') or
     ContainsText_(Text_, '身份证') or ContainsText_(Text_, '授权书') then
      Result := '法人资料缺失'
  else if ContainsText_(Text_, '地址') or ContainsText_(Text_, '租赁合同') or
     ContainsText_(Text_, '水电费') or ContainsText_(Text_, '产权证') or
     ContainsText_(Text_, '经营场所') then
      Result := '地址证明不符'
  else
      Result := '资料齐全';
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
{ Root-cause guard: sanctions signals -> 关联风险, restricted scope -> 行业限制,
  ownership holes -> 受益所有人, missing papers -> 证件缺失, address problems ->
  地址异常, and an explicit "everything is complete" -> 资料完整.  Found = False
  means no strong signal, and only then does the trained model fill the field. }
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '制裁') or ContainsText_(Text_, '涉诈') or
     ContainsText_(Text_, '黑名单') or ContainsText_(Text_, '关联交易') or
     ContainsText_(Text_, '高风险') or ContainsText_(Text_, '洗钱') then
      Result := '关联风险'
  else if ContainsText_(Text_, '经营范围') or ContainsText_(Text_, '博彩') or
     ContainsText_(Text_, '跨境支付') or ContainsText_(Text_, '金融业务') or
     ContainsText_(Text_, '虚拟货币') or ContainsText_(Text_, '典当') then
      Result := '行业限制'
  else if ContainsText_(Text_, '受益所有人') or ContainsText_(Text_, '穿透') or
     ContainsText_(Text_, '25%') or ContainsText_(Text_, '股权结构') then
      Result := '受益所有人'
  else if ContainsText_(Text_, '法人') or ContainsText_(Text_, '法定代表人') or
     ContainsText_(Text_, '身份证') or ContainsText_(Text_, '授权书') then
      Result := '证件缺失'
  else if ContainsText_(Text_, '地址') or ContainsText_(Text_, '租赁合同') or
     ContainsText_(Text_, '水电费') or ContainsText_(Text_, '产权证') or
     ContainsText_(Text_, '经营场所') then
      Result := '地址异常'
  else if ContainsText_(Text_, '齐全') or ContainsText_(Text_, '一致') or
     ContainsText_(Text_, '已穿透') or ContainsText_(Text_, '正常') then
      Result := '资料完整'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 资料完整, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then
      Result := '资料完整';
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


{ Routing table: one review desk per conclusion, in the source wording.  Two
  conclusions share the customer manager, because both are document-chasing and
  the same person asks the client for the missing paper. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '资料齐全' then Result := '开户组'
  else if Intent = '法人资料缺失' then Result := '客户经理'
  else if Intent = '受益所有人缺失' then Result := '合规组'
  else if Intent = '地址证明不符' then Result := '客户经理'
  else if Intent = '经营范围受限' then Result := '审批组'
  else if Intent = '高风险关联' then Result := '反洗钱组'
  else Result := '开户组';
end;

{ Suggested reply per conclusion, copied from the source wording.  Only the
  high risk tier is prefixed, and the prefix is this desk's own 【高风险】. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '资料齐全' then
      Result := '资料齐全，进入开户审核；留存受益所有人声明和地址证明。'
  else if Intent = '法人资料缺失' then
      Result := '补法人身份证、授权书和签字；核对法人姓名与营业执照。'
  else if Intent = '受益所有人缺失' then
      Result := '补受益所有人声明、股权结构图和穿透至自然人的材料。'
  else if Intent = '地址证明不符' then
      Result := '补租赁合同、产权证或水电费账单；核实注册地址和经营场所。'
  else if Intent = '经营范围受限' then
      Result := '转审批组核查前置许可；虚拟货币、博彩、跨境支付等不得直接开户。'
  else if Intent = '高风险关联' then
      Result := '转反洗钱组做制裁、涉诈和关联交易核查；未排除前不得开户。'
  else
      Result := '资料齐全，进入开户审核；留存受益所有人声明和地址证明。';
  if Urgency = '高' then
      Result := '【高风险】' + Result;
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

{ ----------------------------------------------------------------- TBankDesk }

constructor TBankDesk.Create;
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

destructor TBankDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TBankDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TBankDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TBankDesk.Title: string;
begin
  Result := '银行对公开户资料审查闭环台';
end;

function TBankDesk.Headline: string;
begin
  Result := '从一套开户资料，到自动审查、标注、训练、评测和主动学习回灌，开户退回原因在同一屏里看得见。';
end;

function TBankDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TBankDesk.ShortName: string;
begin
  Result := 'bankonboarding';
end;

function TBankDesk.FileFilter: string;
begin
  Result := 'Bank CSV|*.csv|All files|*.*';
end;

function TBankDesk.InputSample: string;
begin
  Result := '营业执照、章程、开户申请书齐全';
end;

function TBankDesk.InfoText_: string;
begin
  Result := '适用场景：银行开户组、客户经理、合规、反洗钱和审批。左侧审查一套开户资料，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TBankDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TBankDesk.Error_: string;
begin
  Result := FError_;
end;

function TBankDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TBankDesk.Classify_(const T: string; out AConf: Double;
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

procedure TBankDesk.ProcessInput(const Text_: string);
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

procedure TBankDesk.SetDefaultInput_;
begin
  ProcessInput('营业执照、章程、开户申请书齐全，受益所有人已穿透');
end;

procedure TBankDesk.LoadDefault;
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

  Add_('BK-7001', '营业执照、法人身份证、章程、受益所有人声明齐全', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7002', '开户资料齐全，受益所有人已穿透', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7003', '注册地址与租赁合同一致', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7004', '经营范围正常，无高风险关联', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7005', '法人授权书、身份证、营业执照齐全', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7006', '受益所有人声明和股权结构图齐全', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7007', '开户申请书、章程、地址证明齐全', '资料齐全', '低', '资料完整', 'train');
  Add_('BK-7008', '营业执照、法人证件、地址证明、受益所有人声明齐全', '资料齐全', '低', '资料完整', 'test');
  Add_('BK-7009', '资料齐全，受益所有人已穿透', '资料齐全', '低', '资料完整', 'dev');
  Add_('BK-7010', '地址证明和租赁合同一致', '资料齐全', '低', '资料完整', 'dev');
  Add_('BK-7011', '资料齐全，仅联系电话写错一位', '资料齐全', '低', '资料完整', 'test');
  Add_('BK-7012', '法人身份证、章程、地址证明齐全，受益所有人声明也齐全', '资料齐全', '低', '资料完整', 'test');
  Add_('BK-7013', '缺少法人身份证复印件', '法人资料缺失', '高', '证件缺失', 'train');
  Add_('BK-7014', '法定代表人授权书未签字', '法人资料缺失', '高', '证件缺失', 'train');
  Add_('BK-7015', '法人身份证过期', '法人资料缺失', '高', '证件缺失', 'train');
  Add_('BK-7016', '未提供法人授权书', '法人资料缺失', '高', '证件缺失', 'train');
  Add_('BK-7017', '法人证件姓名与营业执照不一致', '法人资料缺失', '高', '证件缺失', 'train');
  Add_('BK-7018', '经办人授权书缺失', '法人资料缺失', '中', '证件缺失', 'train');
  Add_('BK-7019', '法人身份证正反面不完整', '法人资料缺失', '中', '证件缺失', 'train');
  Add_('BK-7020', '法人身份证缺失，受益所有人未穿透', '法人资料缺失', '高', '证件缺失', 'test');
  Add_('BK-7021', '缺少法人授权书，地址证明齐全', '法人资料缺失', '高', '证件缺失', 'dev');
  Add_('BK-7022', '法人身份证姓名不一致', '法人资料缺失', '高', '证件缺失', 'dev');
  Add_('BK-7023', '法人授权书缺失，经营范围含普通贸易', '法人资料缺失', '高', '证件缺失', 'test');
  Add_('BK-7024', '法人身份证过期，但地址证明齐全', '法人资料缺失', '高', '证件缺失', 'test');
  Add_('BK-7025', '受益所有人未穿透', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7026', '受益所有人声明缺失', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7027', '股权结构图未提供，无法识别受益所有人', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7028', '受益所有人持股比例超过25%，未登记', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7029', '受益所有人信息与工商登记不一致', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7030', '未提供受益所有人声明', '受益所有人缺失', '高', '受益所有人', 'train');
  Add_('BK-7031', '受益所有人身份证缺失', '受益所有人缺失', '中', '受益所有人', 'train');
  Add_('BK-7032', '受益所有人未穿透，经营范围含金融业务', '受益所有人缺失', '高', '受益所有人', 'test');
  Add_('BK-7033', '受益所有人声明缺失，地址证明齐全', '受益所有人缺失', '高', '受益所有人', 'dev');
  Add_('BK-7034', '股权结构未穿透至自然人', '受益所有人缺失', '高', '受益所有人', 'dev');
  Add_('BK-7035', '受益所有人未登记，经营范围正常', '受益所有人缺失', '高', '受益所有人', 'test');
  Add_('BK-7036', '受益所有人持股比例未登记，法人资料齐全', '受益所有人缺失', '高', '受益所有人', 'test');
  Add_('BK-7037', '注册地址与租赁合同不一致', '地址证明不符', '中', '地址异常', 'train');
  Add_('BK-7038', '地址证明缺少产权证', '地址证明不符', '中', '地址异常', 'train');
  Add_('BK-7039', '水电费账单地址与注册地址不符', '地址证明不符', '中', '地址异常', 'train');
  Add_('BK-7040', '租赁合同到期，地址证明无效', '地址证明不符', '中', '地址异常', 'train');
  Add_('BK-7041', '注册地址为虚拟地址，无法核实', '地址证明不符', '高', '地址异常', 'train');
  Add_('BK-7042', '地址证明未盖章', '地址证明不符', '低', '地址异常', 'train');
  Add_('BK-7043', '经营场所照片与地址证明不一致', '地址证明不符', '中', '地址异常', 'train');
  Add_('BK-7044', '租赁合同地址与注册地址不一致', '地址证明不符', '中', '地址异常', 'test');
  Add_('BK-7045', '租赁合同地址与注册地址不一致', '地址证明不符', '中', '地址异常', 'dev');
  Add_('BK-7046', '水电费账单地址不符', '地址证明不符', '中', '地址异常', 'dev');
  Add_('BK-7047', '地址证明未盖章', '地址证明不符', '中', '地址异常', 'test');
  Add_('BK-7048', '注册地址无法核实，经营范围正常', '地址证明不符', '中', '地址异常', 'test');
  Add_('BK-7049', '经营范围含虚拟货币交易', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7050', '经营范围含博彩业务', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7051', '经营范围含跨境支付，未取得许可', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7052', '经营范围涉及金融业务，需前置审批', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7053', '经营范围含典当业务，资质缺失', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7054', '经营范围与实际业务不符', '经营范围受限', '中', '行业限制', 'train');
  Add_('BK-7055', '经营范围含高风险行业，需补充材料', '经营范围受限', '高', '行业限制', 'train');
  Add_('BK-7056', '经营范围含虚拟货币，存在高风险关联', '经营范围受限', '高', '行业限制', 'test');
  Add_('BK-7057', '经营范围含博彩，地址证明齐全', '经营范围受限', '高', '行业限制', 'dev');
  Add_('BK-7058', '经营范围涉及跨境支付', '经营范围受限', '高', '行业限制', 'dev');
  Add_('BK-7059', '经营范围含博彩，受益所有人未穿透', '经营范围受限', '高', '行业限制', 'test');
  Add_('BK-7060', '经营范围含金融业务，法人身份证过期', '经营范围受限', '高', '行业限制', 'test');
  Add_('BK-7061', '股东与制裁名单关联', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7062', '法定代表人涉及涉诈案件', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7063', '受益所有人为黑名单人员', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7064', '企业存在高风险关联交易', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7065', '注册地址与涉诈账户关联', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7066', '股东为境外制裁主体', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7067', '客户涉及虚拟货币洗钱风险', '高风险关联', '高', '关联风险', 'train');
  Add_('BK-7068', '股东与制裁名单关联，资料齐全', '高风险关联', '高', '关联风险', 'test');
  Add_('BK-7069', '法定代表人涉诈，地址证明齐全', '高风险关联', '高', '关联风险', 'dev');
  Add_('BK-7070', '受益所有人黑名单', '高风险关联', '高', '关联风险', 'dev');
  Add_('BK-7071', '高风险关联交易，涉诈账户', '高风险关联', '高', '关联风险', 'test');
  Add_('BK-7072', '注册地址涉诈，黑名单命中', '高风险关联', '高', '关联风险', 'test');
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

function TBankDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TBankDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TBankTicket;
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

procedure TBankDesk.BuildSplits_;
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

function TBankDesk.TrainIndexes_: TArray<Integer>;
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

procedure TBankDesk.TrainCurrent_;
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

procedure TBankDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TBankDesk.EvalRules_;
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

procedure TBankDesk.EvalInitial_;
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

procedure TBankDesk.EvalCurrent_;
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
procedure TBankDesk.BuildErrorRows_;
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

procedure TBankDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TBankDesk.Run_;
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

procedure TBankDesk.ApplyActiveLearning;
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

procedure TBankDesk.ResetModel;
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

procedure TBankDesk.TrainNow;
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

function TBankDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TBankDesk.LabelOfRow_(const Row: Integer): string;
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

function TBankDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TBankDesk.ConfOfRow_(const Row: Integer): Double;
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

function TBankDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TBankDesk.KpiCount: Integer;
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
function TBankDesk.Kpi(const Index: Integer): TBankKpi;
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
        Result.Caption := '开户结论准确率';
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

function TBankDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TBankDesk.Column(const Index: Integer): TBankColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the file; the review desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '开户资料文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '开户结论'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TBankDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TBankDesk.Bar(const Index: Integer): TBankBar;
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

function TBankDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TBankDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TBankDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TBankDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TBankDesk.Cell(const Row, Col: Integer): string;
var
  P: TBankTicket;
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

function TBankDesk.Detail(const Row: Integer): string;
var
  P: TBankTicket;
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
    '开户结论：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause +
    '　审核组：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '结论正确', '结论错判 → ' + P.Intent) + sLineBreak +
    '风险等级：' + Ui + ' · 根因：' + Ri + ' · 依据：' + Explain_(P.Text_) +
    sLineBreak + sLineBreak +
    '【建议回复】' + Reply_(P.Intent, P.Urgency) + sLineBreak + sLineBreak +
    '【闭环位置】' + IfThenStr_(ActivePos_(Idx) >= 0,
      '验证集已复核对齐',
      IfThenStr_(P.Split = 'train', '训练集，参与每轮训练',
        IfThenStr_(P.Split = 'dev', '验证集，待回灌',
          '测试集样本，固定评测集')));
end;

function TBankDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,开户资料文本,开户结论,风险等级,根因,审核组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套开户资料到 %s', [Length(FTickets), FileName]);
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

function TBankDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=bank_account_onboarding' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  对公开户资料审查闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TBankDesk.CurrentResultText_: string;
begin
  Result :=
    '【开户审查结论】' + sLineBreak +
    '开户结论：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '风险等级：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '审核组：' + FCurTeam + sLineBreak + sLineBreak +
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

function TBankDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TBankDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TBankDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TBankDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TBankDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TBankDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TBankDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TBankDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TBankDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TBankDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TBankDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TBankDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TBankDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TBankDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TBankDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TBankDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TBankDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,开户资料文本,开户结论,风险等级,根因,划分. }
procedure TBankDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套开户资料', [ExtractFileName(FileName),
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
