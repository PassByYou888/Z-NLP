{
  _565_DocCore.pas - customs declaration document consistency review desk with a
  closed NLP loop, Lazarus/FPC port of _565_LoopUnit.pas (Delphi VCL).

  One screen shows every stage at once: raw declaration text -> difference class +
  risk tier + root cause + review group -> labelled data -> keyword baseline ->
  trained model -> fixed test metrics -> low confidence review queue -> reviewer
  feedback on the dev split -> retrain -> delta.  The classifier is a real
  multinomial naive Bayes over character bigrams, trained in process on the 42
  built-in training rows, and every percentage is measured on the same fixed 18 row
  test split.

  Domain shape (same engine as _547.._564, other business):
    * six difference classes (品名不符/数量不符/价格异常/原产地不符/单证缺失/单证一致)
      and six groups (审单组/查验组/价格组/原产地组/单证组/放行组);
    * six root causes (申报品名/申报数量/申报价格/原产地/单证缺失/无异常) - the clean
      case is tested LAST here, so 无异常 closes the guard chain;
    * 72 declarations BB-56501..BB-56572, 7 train / 2 dev / 3 test each;
    * 12 highlight phrases;
    * the tier is the ordinary 紧急/高/中/低 scale, but the reply prefix keys on 高
      (36 rows), not on 紧急 - the source says if Urgency = '高' then 【优先查验】;
    * the detail card labels the class 差异类型 and the group 审核组;
    * KpiCount = 4, exactly as the source screen.

  Baseline quality: 67% (12/18), the weakest so far, and honestly so.  品名与合同不一致
  matches nothing (与合同不一致 is not a phrase), 报关数量与装箱单不符 is caught by the
  品名 branch first, and 未提供装箱单 is caught by the 数量 branch because 装箱单 lives
  there.  The port keeps the chain order and pins 67%.

  Rule order: RuleIntent_ tests 品名不符 -> 数量不符 -> 价格异常 -> 原产地不符 ->
  单证缺失 -> 单证一致, with 单证一致 as the fallback.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the lower cased segment.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).
    * RuleRoot_ delegates to GuardRoot_ and falls back to 无异常.
}
unit _565_DocCore;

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
  TDocTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TDocKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TDocColumn = record
    Title: string;
    Width: Double;
  end;

  TDocBar = record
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
  TDocDesk = class
  private
    FTickets: array of TDocTicket;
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
    function Kpi(const Index: Integer): TDocKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TDocColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TDocBar;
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
  { The six device adverse event classes, in the order the source IntentList
    audits them. }
  { The six document-difference classes, in the order the source IntentList audits
    them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '品名不符', '数量不符', '价格异常', '原产地不符', '单证缺失', '单证一致');
  { Six root causes in the guard branch order - the clean case is tested FIRST
    in this desk, so 无异常 heads the array. }
  { Four root causes, not six: the source GuardRoot_ only ever emits four
    distinct values (预期性判定 covers three classes), so the port declares what
    the data actually contains instead of padding the array. }
  { Four root causes, not six: the source GuardRoot_ emits 伤害严重性 from three
    different branches (death, serious, minor), so four is the real cardinality. }
  { Six root causes - this desk keeps the full cardinality, because the guard has a
    distinct branch per difference class plus 无异常 for the consistent case. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '申报品名', '申报数量', '申报价格', '原产地', '单证缺失', '无异常');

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
  { The 12 phrases the agent highlights on a declaration: the name mismatches
    (品名不符/与发票不一致), the quantity words (数量不符/件数/重量), the price words
    (价格偏低/申报价格), the origin words (原产地证/产地), the missing-document words
    (单证缺失/未提供) and the clean phrase 单证齐全. }
  KEY_PHRASES: array[0..11] of string = (
    '品名不符', '与发票不一致', '数量不符', '件数', '重量', '价格偏低',
    '申报价格', '原产地证', '产地', '单证缺失', '未提供', '单证齐全');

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

{ Keyword baseline: name, quantity, price, origin, missing documents, then the clean
  case as both the last branch and the fallback.  The chain is deliberately crude:
  装箱单 lives in the quantity branch, so 未提供装箱单 comes out 数量不符 although the
  label says 单证缺失, and that miss is the point of the demo. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '品名不符') or ContainsText_(Text_, '品名不一致') or ContainsText_(Text_, '申报品名') or ContainsText_(Text_, '与发票不一致') or ContainsText_(Text_, '与装箱单不符') or ContainsText_(Text_, '归类不符') or ContainsText_(Text_, '品名错误') then
      Result := '品名不符'
  else if ContainsText_(Text_, '数量不符') or ContainsText_(Text_, '数量不一致') or ContainsText_(Text_, '件数') or ContainsText_(Text_, '重量') or ContainsText_(Text_, '多报') or ContainsText_(Text_, '少报') or ContainsText_(Text_, '装箱单') then
      Result := '数量不符'
  else if ContainsText_(Text_, '价格异常') or ContainsText_(Text_, '价格偏低') or ContainsText_(Text_, '价格偏高') or ContainsText_(Text_, '申报价格') or ContainsText_(Text_, '成交价格') or ContainsText_(Text_, '估价') or ContainsText_(Text_, '价格不符') then
      Result := '价格异常'
  else if ContainsText_(Text_, '原产地不符') or ContainsText_(Text_, '原产地证') or ContainsText_(Text_, '产地') or ContainsText_(Text_, '标签') or ContainsText_(Text_, '运输轨迹') or ContainsText_(Text_, '转口') or ContainsText_(Text_, '产地错误') then
      Result := '原产地不符'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '单证缺失') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '无发票') or ContainsText_(Text_, '无装箱单') or ContainsText_(Text_, '无原产地证') or ContainsText_(Text_, '补证') then
      Result := '单证缺失'
  else if ContainsText_(Text_, '单证一致') or ContainsText_(Text_, '单证齐全') or ContainsText_(Text_, '品名一致') or ContainsText_(Text_, '数量一致') or ContainsText_(Text_, '价格一致') or ContainsText_(Text_, '原产地一致') or ContainsText_(Text_, '相符') then
      Result := '单证一致'
  else
      Result := '单证一致';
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



{ Root-cause guard: the same chain read as a cause.  Name -> 申报品名, quantity ->
  申报数量, price -> 申报价格, origin -> 原产地, missing documents -> 单证缺失, and the
  consistent case -> 无异常.  This is the one desk in the family whose clean branch is
  tested LAST, so 无异常 sits at the end of ROOT_NAMES. }
function GuardRoot_(const Text_: string;
  out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '品名不符') or ContainsText_(Text_, '品名不一致') or ContainsText_(Text_, '申报品名') or ContainsText_(Text_, '与发票不一致') or ContainsText_(Text_, '与装箱单不符') or ContainsText_(Text_, '归类不符') or ContainsText_(Text_, '品名错误') then
      Result := '申报品名'
  else if ContainsText_(Text_, '数量不符') or ContainsText_(Text_, '数量不一致') or ContainsText_(Text_, '件数') or ContainsText_(Text_, '重量') or ContainsText_(Text_, '多报') or ContainsText_(Text_, '少报') or ContainsText_(Text_, '装箱单') then
      Result := '申报数量'
  else if ContainsText_(Text_, '价格异常') or ContainsText_(Text_, '价格偏低') or ContainsText_(Text_, '价格偏高') or ContainsText_(Text_, '申报价格') or ContainsText_(Text_, '成交价格') or ContainsText_(Text_, '估价') or ContainsText_(Text_, '价格不符') then
      Result := '申报价格'
  else if ContainsText_(Text_, '原产地不符') or ContainsText_(Text_, '原产地证') or ContainsText_(Text_, '产地') or ContainsText_(Text_, '标签') or ContainsText_(Text_, '运输轨迹') or ContainsText_(Text_, '转口') or ContainsText_(Text_, '产地错误') then
      Result := '原产地'
  else if ContainsText_(Text_, '缺少') or ContainsText_(Text_, '单证缺失') or ContainsText_(Text_, '未提供') or ContainsText_(Text_, '无发票') or ContainsText_(Text_, '无装箱单') or ContainsText_(Text_, '无原产地证') or ContainsText_(Text_, '补证') then
      Result := '单证缺失'
  else if ContainsText_(Text_, '单证一致') or ContainsText_(Text_, '单证齐全') or ContainsText_(Text_, '品名一致') or ContainsText_(Text_, '数量一致') or ContainsText_(Text_, '价格一致') or ContainsText_(Text_, '原产地一致') or ContainsText_(Text_, '相符') then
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


{ Routing table: one desk per difference class, in the source wording, and the
  consistent case goes straight to 放行组. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '品名不符' then Result := '审单组'
  else if Intent = '数量不符' then Result := '查验组'
  else if Intent = '价格异常' then Result := '价格组'
  else if Intent = '原产地不符' then Result := '原产地组'
  else if Intent = '单证缺失' then Result := '单证组'
  else if Intent = '单证一致' then Result := '放行组'
  else Result := '放行组';
end;

{ Suggested reply per class, copied from the source wording.  This desk is the one
  member whose prefix keys on 高 instead of 紧急: the source writes
  if Urgency = '高' then Result := '【优先查验】', so the 36 高 rows carry the tag. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '品名不符' then
      Result := '转查验并核对实物、发票和装箱单；品名申报错误按报关单修改流程处理。'
  else if Intent = '数量不符' then
      Result := '核对装箱单、提单和实际数量，差异部分补申报或改单。'
  else if Intent = '价格异常' then
      Result := '比对合同、发票和同类价格，价格明显偏离的转估价或查验。'
  else if Intent = '原产地不符' then
      Result := '核对原产地证、包装和运输轨迹，必要时启动原产地核查。'
  else if Intent = '单证缺失' then
      Result := '一次性告知补证清单，缺少必需单证的暂缓放行。'
  else if Intent = '单证一致' then
      Result := '核对品名、数量、价格和原产地一致后放行；留存单证影像。'
  else
      Result := '核对品名、数量、价格和原产地一致后放行；留存单证影像。';
  if Urgency = '高' then
      Result := '【优先查验】' + Result;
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

{ ----------------------------------------------------------------- TDocDesk }

constructor TDocDesk.Create;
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

destructor TDocDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TDocDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TDocDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TDocDesk.Title: string;
begin
  Result := '海关报关单证一致性审核闭环台';
end;

function TDocDesk.Headline: string;
begin
  Result := '从一套报关单证，到自动审核、查验、标注、训练、评测和主动学习回灌，品名/数量/价格/原产地差异在同一屏里看得见。';
end;

function TDocDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TDocDesk.ShortName: string;
begin
  Result := 'customsdoc';
end;

function TDocDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

function TDocDesk.InputSample: string;
begin
  Result := '报关单品名与发票不一致';
end;

function TDocDesk.InfoText_: string;
begin
  Result := '适用场景：报关行、货代、海关审单和进出口企业。左侧审核一套报关单证，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TDocDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TDocDesk.Error_: string;
begin
  Result := FError_;
end;

function TDocDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TDocDesk.Classify_(const T: string; out AConf: Double;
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

procedure TDocDesk.ProcessInput(const Text_: string);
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

procedure TDocDesk.SetDefaultInput_;
begin
  ProcessInput('报关单品名与发票不一致');
end;

procedure TDocDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled declarations: six classes, twelve each, seven train /
    two dev / three test per class.  The test rows are adversarial on
    purpose: a missing document that also names 装箱单, or a clean set whose
    origin certificate matches the label - the baseline has to lose on those rows
    instead of being flattered by easy cases. }

  Add_('BB-56501', '报关单品名与发票不一致', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56502', '申报品名为玩具，实物为电子产品', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56503', '品名与装箱单不符', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56504', '商品归类与品名不一致', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56505', '报关品名写错，实际为塑料制品', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56506', '申报品名与合同不符', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56507', '品名申报为配件，实物为整机', '品名不符', '高', '申报品名', 'train');
  Add_('BB-56508', '单证齐全，但品名与发票不一致', '品名不符', '高', '申报品名', 'dev');
  Add_('BB-56509', '品名不符，已转查验', '品名不符', '高', '申报品名', 'dev');
  Add_('BB-56510', '随附单证齐全，但报关单品名与发票不一致', '品名不符', '高', '申报品名', 'test');
  Add_('BB-56511', '申报品名与装箱单不符', '品名不符', '高', '申报品名', 'test');
  Add_('BB-56512', '品名与合同不一致', '品名不符', '高', '申报品名', 'test');
  Add_('BB-56513', '报关数量与装箱单不一致', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56514', '申报件数少于实际到货', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56515', '重量与提单不符', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56516', '数量多报，实际少装', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56517', '报关数量与合同不符', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56518', '装箱单数量与发票不一致', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56519', '申报数量与舱单不符', '数量不符', '中', '申报数量', 'train');
  Add_('BB-56520', '单证齐全，但数量与装箱单不一致', '数量不符', '中', '申报数量', 'dev');
  Add_('BB-56521', '数量差异，已查验', '数量不符', '中', '申报数量', 'dev');
  Add_('BB-56522', '报关数量与装箱单不符', '数量不符', '中', '申报数量', 'test');
  Add_('BB-56523', '申报件数少于实际', '数量不符', '中', '申报数量', 'test');
  Add_('BB-56524', '重量与提单不一致', '数量不符', '中', '申报数量', 'test');
  Add_('BB-56525', '申报价格明显低于同类货物', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56526', '报关价格与发票金额不符', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56527', '成交价格与合同不一致', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56528', '申报价格偏低，疑似价格申报不实', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56529', '运费未计入完税价格', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56530', '价格与付汇记录不符', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56531', '同类货物价格差异过大', '价格异常', '高', '申报价格', 'train');
  Add_('BB-56532', '单证齐全，但申报价格明显偏低', '价格异常', '高', '申报价格', 'dev');
  Add_('BB-56533', '价格与合同不一致', '价格异常', '高', '申报价格', 'dev');
  Add_('BB-56534', '申报价格低于同类货物', '价格异常', '高', '申报价格', 'test');
  Add_('BB-56535', '报关价格与发票不符', '价格异常', '高', '申报价格', 'test');
  Add_('BB-56536', '成交价格异常', '价格异常', '高', '申报价格', 'test');
  Add_('BB-56537', '原产地证与货物标签不一致', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56538', '申报产地与运输轨迹不符', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56539', '货物标签显示另一国家', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56540', '原产地证签发国与申报不符', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56541', '转口货物未如实申报原产地', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56542', '产地证与合同不一致', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56543', '包装产地标识与申报不符', '原产地不符', '高', '原产地', 'train');
  Add_('BB-56544', '单证齐全，但原产地证与标签不一致', '原产地不符', '高', '原产地', 'dev');
  Add_('BB-56545', '产地与运输轨迹不符', '原产地不符', '高', '原产地', 'dev');
  Add_('BB-56546', '原产地证与标签不一致', '原产地不符', '高', '原产地', 'test');
  Add_('BB-56547', '申报产地与轨迹不符', '原产地不符', '高', '原产地', 'test');
  Add_('BB-56548', '标签产地不符', '原产地不符', '高', '原产地', 'test');
  Add_('BB-56549', '报关缺少发票', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56550', '未提供装箱单', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56551', '缺少原产地证', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56552', '随附单证缺少提单', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56553', '未提供合同', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56554', '缺少进口许可证', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56555', '单证缺失，暂缓放行', '单证缺失', '中', '单证缺失', 'train');
  Add_('BB-56556', '单证基本齐全，但缺原产地证', '单证缺失', '中', '单证缺失', 'dev');
  Add_('BB-56557', '有发票，但缺装箱单', '单证缺失', '中', '单证缺失', 'dev');
  Add_('BB-56558', '报关缺少发票', '单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56559', '未提供装箱单', '单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56560', '缺少原产地证', '单证缺失', '中', '单证缺失', 'test');
  Add_('BB-56561', '单证齐全，品名数量价格一致', '单证一致', '低', '无异常', 'train');
  Add_('BB-56562', '报关单与发票装箱单一致', '单证一致', '低', '无异常', 'train');
  Add_('BB-56563', '原产地证与标签一致', '单证一致', '低', '无异常', 'train');
  Add_('BB-56564', '数量重量与提单相符', '单证一致', '低', '无异常', 'train');
  Add_('BB-56565', '价格与合同发票一致', '单证一致', '低', '无异常', 'train');
  Add_('BB-56566', '随附单证完整，申报一致', '单证一致', '低', '无异常', 'train');
  Add_('BB-56567', '单证核对通过，无差异', '单证一致', '低', '无异常', 'train');
  Add_('BB-56568', '单证齐全，但有一项非关键信息差异', '单证一致', '低', '无异常', 'dev');
  Add_('BB-56569', '申报一致，已放行', '单证一致', '低', '无异常', 'dev');
  Add_('BB-56570', '单证齐全，品名数量价格一致', '单证一致', '低', '无异常', 'test');
  Add_('BB-56571', '报关单与发票一致', '单证一致', '低', '无异常', 'test');
  Add_('BB-56572', '原产地证与标签一致', '单证一致', '低', '无异常', 'test');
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

function TDocDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TDocDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TDocTicket;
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

procedure TDocDesk.BuildSplits_;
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

function TDocDesk.TrainIndexes_: TArray<Integer>;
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

procedure TDocDesk.TrainCurrent_;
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

procedure TDocDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TDocDesk.EvalRules_;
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

procedure TDocDesk.EvalInitial_;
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

procedure TDocDesk.EvalCurrent_;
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
procedure TDocDesk.BuildErrorRows_;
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

procedure TDocDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TDocDesk.Run_;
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

procedure TDocDesk.ApplyActiveLearning;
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

procedure TDocDesk.ResetModel;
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

procedure TDocDesk.TrainNow;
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

function TDocDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TDocDesk.LabelOfRow_(const Row: Integer): string;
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

function TDocDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TDocDesk.ConfOfRow_(const Row: Integer): Double;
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

function TDocDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TDocDesk.KpiCount: Integer;
begin
  { Four cards, not five: the source screen reports samples, the split, the
    accuracy, and the active-learning volume; it has no separate delta card. }
  Result := 4;
end;

{ The four cards the source screen actually carries: how much data there is, how
  the split is shaped, what the class accuracy is with its first-model detail,
  and how many validation rows the active-learning pass fed back.  There is no
  separate baseline or delta card in this design. }
function TDocDesk.Kpi(const Index: Integer): TDocKpi;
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
        Result.Caption := '差异类型准确率';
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

function TDocDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TDocDesk.Column(const Index: Integer): TDocColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '报关单证文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '差异类型'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TDocDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TDocDesk.Bar(const Index: Integer): TDocBar;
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

function TDocDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TDocDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TDocDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TDocDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TDocDesk.Cell(const Row, Col: Integer): string;
var
  P: TDocTicket;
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
function TDocDesk.Detail(const Row: Integer): string;
var
  H: TDocTicket;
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
    '差异类型：' + H.Intent + sLineBreak +
    '风险等级：' + H.Urgency + sLineBreak +
    '根因：' + H.RootCause + sLineBreak +
    '审核组：' + H.Team + sLineBreak +
    '状态：' + LabelOfRow_(FVisible[Row]);
end;

function TDocDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,报关单证文本,差异类型,风险等级,根因,审核组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 套报关单证到 %s', [Length(FTickets), FileName]);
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

function TDocDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=customs_document' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  报关单证审核闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TDocDesk.CurrentResultText_: string;
begin
  { Layout note: the urgency, the root cause and the team share one line on
    purpose.  The narrow 980x620 layout only fits 14 lines in the detail memo,
    and one field per line needed 16 -- merging them keeps every number visible
    without turning the memo into a scrolling box.  The model explanation line is
    gone as well: the header already states the engine. }
  Result :=
    '【自动审核结果】' + sLineBreak +
    '差异类型：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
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

function TDocDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TDocDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TDocDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TDocDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TDocDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TDocDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TDocDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TDocDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TDocDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TDocDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TDocDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TDocDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TDocDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TDocDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TDocDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TDocDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TDocDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,报关单证文本,差异类型,风险等级,根因,划分. }
procedure TDocDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 套报关单证', [ExtractFileName(FileName),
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
