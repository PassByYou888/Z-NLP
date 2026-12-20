{
  _542_HotlineCore.pas - 12345 hotline dispatch desk with a closed NLP loop,
  Lazarus/FPC port of _542_LoopUnit.pas.

  One screen shows every stage of the pipeline at once: citizen sentence ->
  category + bureau + urgency + root cause -> labelled data -> keyword baseline
  -> trained model -> fixed test metrics -> low confidence review queue ->
  reviewer feedback on the dev split -> retrain -> delta.  Nothing is faked: the
  classifier is a real multinomial naive Bayes over character bigrams, trained
  in process on the 42 built-in training calls, and every percentage on screen
  is measured on the same fixed 18 call test split.

  Domain differences from the sibling desk _541 (same engine, other business):
    * six categories and six owner bureaus (城管局/住建局/交通局/市场监管局/
      人社局/应急局) instead of after-sales ticket teams;
    * five root causes (管理缺位/违规经营/设施老化/政策咨询/突发事件);
    * 72 calls HZ-2001..HZ-2072, 7 train / 2 dev / 3 test each;
    * an emergency preset (紧急) and a dispatch line in every detail card.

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
    * The source's RuleRoot_ table is stale e-commerce vocabulary (物流/瑕疵/
      优惠券/客服); the port keeps it byte for byte so the baseline number is
      comparable, notes it in the code and reports the consequence.
}
unit _542_HotlineCore;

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
  THotlineTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  THotlineKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  THotlineColumn = record
    Title: string;
    Width: Double;
  end;

  THotlineBar = record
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
  THotlineDesk = class
  private
    FTickets: array of THotlineTicket;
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
    function Kpi(const Index: Integer): THotlineKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): THotlineColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): THotlineBar;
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
  { The six hotline categories, in the order the source uses them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '市容环境', '物业小区', '交通出行', '市场监管', '民生保障', '公共安全');
  C_ROOT_COUNT = 5;
  { Root causes the curated tickets actually use.  邻里纠纷 exists in the
    source rule table but never in the data - see the note on RuleRoot_. }
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '管理缺位', '违规经营', '设施老化', '政策咨询', '突发事件');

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
  { The 24 phrases the desk highlights when it explains a call.  They are the
    strong signals of the 12345 domain, not the classifier vocabulary: a human
    reading the detail card should see which words drove the routing. }
  KEY_PHRASES: array[0..23] of string = (
    '垃圾', '占道', '油烟', '噪音', '污水', '绿化', '路灯', '广告牌',
    '物业', '电梯', '漏水', '门禁', '停车', '消防通道',
    '公交', '地铁', '网约车', '红绿灯', '违停', '道路',
    '食品', '预付卡', '虚假', '低价');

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

{ The keyword baseline: the first matching family wins, in the source order
  (public safety first, then city looks, property, traffic, market, welfare).
  It is intentionally crude and it is measured, not assumed: the fixed test
  split shows how far keyword routing alone gets on real hotline wording. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '燃气') or ContainsText_(Text_, '消防') or
    ContainsText_(Text_, '施工') or ContainsText_(Text_, '危房') or
    ContainsText_(Text_, '积水') or ContainsText_(Text_, '井盖') or
    ContainsText_(Text_, '漏电') or ContainsText_(Text_, '坍塌') then
      Result := '公共安全'
  else if ContainsText_(Text_, '垃圾') or ContainsText_(Text_, '占道') or
    ContainsText_(Text_, '广告') or ContainsText_(Text_, '油烟') or
    ContainsText_(Text_, '噪音') or ContainsText_(Text_, '污水') or
    ContainsText_(Text_, '绿化') or ContainsText_(Text_, '路灯') then
      Result := '市容环境'
  else if ContainsText_(Text_, '物业') or ContainsText_(Text_, '电梯') or
    ContainsText_(Text_, '停车') or ContainsText_(Text_, '漏水') or
    ContainsText_(Text_, '门禁') or ContainsText_(Text_, '小区') or
    ContainsText_(Text_, '楼道') or ContainsText_(Text_, '维修') then
      Result := '物业小区'
  else if ContainsText_(Text_, '公交') or ContainsText_(Text_, '地铁') or
    ContainsText_(Text_, '网约车') or ContainsText_(Text_, '红绿灯') or
    ContainsText_(Text_, '违停') or ContainsText_(Text_, '道路') or
    ContainsText_(Text_, '共享单车') or ContainsText_(Text_, '充电桩') then
      Result := '交通出行'
  else if ContainsText_(Text_, '价格') or ContainsText_(Text_, '食品') or
    ContainsText_(Text_, '预付卡') or ContainsText_(Text_, '虚假') or
    ContainsText_(Text_, '无证') or ContainsText_(Text_, '计量') or
    ContainsText_(Text_, '外卖') or ContainsText_(Text_, '退货') then
      Result := '市场监管'
  else
      Result := '民生保障';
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

{ Root-cause baseline.  Kept byte for byte from the Delphi source, including its
  stale e-commerce keywords (物流/快递/签收, 瑕疵/裂纹, 优惠券/规则, 客服/态度):
  those words essentially never appear in the 72 hotline tickets, so this
  baseline lands on the fallback 管理缺位 almost every time and scores ~0 on the
  fixed split.  That is a defect of the source, not of the port; the port keeps
  the behaviour and reports the number instead of quietly fixing the table, and
  the guard below (which does speak the hotline vocabulary) is what actually
  carries the root-cause field.  Reported as a source issue in the demo log. }
function RuleRoot_(const Text_: string): string;
begin
  if ContainsText_(Text_, '物流') or ContainsText_(Text_, '快递') or
    ContainsText_(Text_, '签收') or ContainsText_(Text_, '丢件') then
      Result := '突发事件'
  else if ContainsText_(Text_, '瑕疵') or ContainsText_(Text_, '坏') or
    ContainsText_(Text_, '裂') or ContainsText_(Text_, '故障') or
    ContainsText_(Text_, '质量') then
      Result := '设施老化'
  else if ContainsText_(Text_, '安装') or ContainsText_(Text_, '尺寸') or
    ContainsText_(Text_, '联网') then
      Result := '政策咨询'
  else if ContainsText_(Text_, '优惠券') or ContainsText_(Text_, '价格') or
    ContainsText_(Text_, '规则') then
      Result := '违规经营'
  else if ContainsText_(Text_, '客服') or ContainsText_(Text_, '态度') then
      Result := '邻里纠纷'
  else
      Result := '管理缺位';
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

{ Root-cause guard: this one speaks the hotline vocabulary (燃气/消防/电动车,
  电梯/漏水/道路, 垃圾/占道/油烟, 价格/食品/预付卡, 社保/医保/低保) and wins
  whenever a strong signal is present.  Found = False means "no strong signal",
  and only then does the trained model fill the field. }
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '危房') then
      Result := '设施老化'
  else if ContainsText_(Text_, '燃气') or ContainsText_(Text_, '消防') or
    ContainsText_(Text_, '电动车') or ContainsText_(Text_, '积水') or
    ContainsText_(Text_, '井盖') or ContainsText_(Text_, '坍塌') or
    ContainsText_(Text_, '漏电') then
      Result := '突发事件'
  else if ContainsText_(Text_, '电梯') or ContainsText_(Text_, '漏水') or
    ContainsText_(Text_, '门禁') or ContainsText_(Text_, '红绿灯') or
    ContainsText_(Text_, '道路') or ContainsText_(Text_, '路灯') or
    ContainsText_(Text_, '广告牌') then
      Result := '设施老化'
  else if ContainsText_(Text_, '垃圾') or ContainsText_(Text_, '占道') or
    ContainsText_(Text_, '油烟') or ContainsText_(Text_, '噪音') or
    ContainsText_(Text_, '污水') or ContainsText_(Text_, '绿化') or
    ContainsText_(Text_, '违停') or ContainsText_(Text_, '共享单车') then
      Result := '管理缺位'
  else if ContainsText_(Text_, '价格') or ContainsText_(Text_, '食品') or
    ContainsText_(Text_, '预付卡') or ContainsText_(Text_, '虚假') or
    ContainsText_(Text_, '无证') or ContainsText_(Text_, '计量') or
    ContainsText_(Text_, '退货') then
      Result := '违规经营'
  else if ContainsText_(Text_, '社保') or ContainsText_(Text_, '医保') or
    ContainsText_(Text_, '低保') or ContainsText_(Text_, '养老') or
    ContainsText_(Text_, '就业') or ContainsText_(Text_, '残疾') or
    ContainsText_(Text_, '救助') or ContainsText_(Text_, '公积金') then
      Result := '政策咨询'
  else
    begin
      Found := False;
      Result := '';
    end;
end;

{ Routing table: every category has exactly one owner bureau, so the desk can
  print a dispatch line instead of a category name. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '市容环境' then
      Result := '城管局'
  else if Intent = '物业小区' then
      Result := '住建局'
  else if Intent = '交通出行' then
      Result := '交通局'
  else if Intent = '市场监管' then
      Result := '市场监管局'
  else if Intent = '民生保障' then
      Result := '人社局'
  else if Intent = '公共安全' then
      Result := '应急局'
  else
      Result := '12345 座席';
end;

{ Suggested first reply.  An 紧急 call is prefixed, which is the one place where
  urgency is allowed to change the wording instead of only the sort order. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '市容环境' then
      Result := '已派城管局现场核查，先处理垃圾、占道或设施问题，并回复处置时限。'
  else if Intent = '物业小区' then
      Result := '已派住建局联系物业核查，涉及电梯、漏水、消防通道的优先处置。'
  else if Intent = '交通出行' then
      Result := '已派交通局核查站点、道路和违停，早高峰问题优先反馈。'
  else if Intent = '市场监管' then
      Result := '已派市场监管局核查价格、食品、预付卡或虚假宣传，需要取证。'
  else if Intent = '民生保障' then
      Result := '已转人社局/医保窗口核对政策口径，一次性告知所需材料。'
  else if Intent = '公共安全' then
      Result := '已派应急局和属地街道先排险，必要时拉起警戒并疏散。'
  else
      Result := '已转 12345 座席复核，稍后回复。';
  if Urgency = '紧急' then
      Result := '【优先】' + Result + ' 当前按紧急件插队处理。';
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

{ ----------------------------------------------------------------- THotlineDesk }

constructor THotlineDesk.Create;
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

destructor THotlineDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure THotlineDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure THotlineDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function THotlineDesk.Title: string;
begin
  Result := '政务热线诉求智能分派闭环台';
end;

function THotlineDesk.Headline: string;
begin
  Result := '关键词基线 → 初版模型 → 人工复核回灌 → 重训，一条 12345 工单走完整个闭环';
end;

function THotlineDesk.Footnote: string;
begin
  Result := '训练集 42 条、验证集 12 条、测试集 18 条固定不变；' +
    '界面上的每个百分点都来自同一次测试集评估。';
end;

function THotlineDesk.ShortName: string;
begin
  Result := 'HotlineLoop';
end;

function THotlineDesk.FileFilter: string;
begin
  Result := 'Hotline CSV|*.csv|All files|*.*';
end;

function THotlineDesk.InputSample: string;
begin
  Result := '小区燃气管道漏气，味道很大，今天必须处理';
end;

function THotlineDesk.InfoText_: string;
begin
  Result := '在下方输入任意一句市民诉求，点「分析这句」即可看到类别、紧急度、' +
    '根因、承办单位四个判定，以及命中的强关键词。' + sLineBreak +
    '「运行闭环」会重训模型并完成一次验证集人工复核回灌；' +
    '「只看错判」把测试集里三字段有偏差的样本单独筛出来。';
end;

function THotlineDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function THotlineDesk.Error_: string;
begin
  Result := FError_;
end;

function THotlineDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function THotlineDesk.Classify_(const T: string; out AConf: Double;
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

procedure THotlineDesk.ProcessInput(const Text_: string);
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

procedure THotlineDesk.SetDefaultInput_;
begin
  ProcessInput('小区燃气管道漏气，味道很大，今天必须处理');
end;

procedure THotlineDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled hotline calls: six categories, twelve each, seven train /
    two dev / three test per category.  The test rows are adversarial on
    purpose: a city-looks complaint that also mentions 消防通道, or a
    market complaint that also mentions 小区, so the keyword baseline has to
    fail somewhere instead of being flattered by easy cases. }

  Add_('HZ-2001', '小区门口垃圾堆积，一直没人清理', '市容环境', '中', '管理缺位', 'train');
  Add_('HZ-2002', '商铺占道经营，行人只能走机动车道', '市容环境', '高', '违规经营', 'train');
  Add_('HZ-2003', '沿街广告牌松动，担心掉下来砸人', '市容环境', '紧急', '设施老化', 'train');
  Add_('HZ-2004', '夜市油烟直排，楼上住户不敢开窗', '市容环境', '中', '违规经营', 'train');
  Add_('HZ-2005', '工地夜间施工噪音太大', '市容环境', '高', '违规经营', 'train');
  Add_('HZ-2006', '路边污水横流，味道很重', '市容环境', '中', '管理缺位', 'train');
  Add_('HZ-2007', '公园绿化带被私占种菜', '市容环境', '低', '管理缺位', 'train');
  Add_('HZ-2008', '农贸市场垃圾堆积，消防通道也被占', '市容环境', '高', '管理缺位', 'test');
  Add_('HZ-2009', '小区楼道堆满杂物，物业说管不了', '市容环境', '高', '管理缺位', 'dev');
  Add_('HZ-2010', '商业街广告牌占道，垃圾没人清', '市容环境', '中', '管理缺位', 'dev');
  Add_('HZ-2011', '夜市油烟和噪音扰民，摊主还占道经营，消防通道也被堵', '市容环境', '高', '违规经营', 'test');
  Add_('HZ-2012', '公园路灯不亮，绿化带垃圾堆积，旁边还有燃气管道', '市容环境', '中', '设施老化', 'test');
  Add_('HZ-2013', '单元电梯困人，物业电话打不通', '物业小区', '紧急', '设施老化', 'train');
  Add_('HZ-2014', '小区物业费涨价，没有公示', '物业小区', '中', '政策咨询', 'train');
  Add_('HZ-2015', '地下车库车位被占，物业不处理', '物业小区', '高', '管理缺位', 'train');
  Add_('HZ-2016', '顶楼漏水，报修三个月没人修', '物业小区', '高', '设施老化', 'train');
  Add_('HZ-2017', '门禁坏了，外来人员随便进', '物业小区', '高', '设施老化', 'train');
  Add_('HZ-2018', '小区消防通道被私家车占用', '物业小区', '紧急', '管理缺位', 'train');
  Add_('HZ-2019', '群租房扰民，物业不登记', '物业小区', '中', '管理缺位', 'train');
  Add_('HZ-2020', '群租房半夜吵闹，垃圾堆在门口，物业一直不登记', '物业小区', '中', '管理缺位', 'test');
  Add_('HZ-2021', '电梯经常故障，物业只说在修，消防通道也堵', '物业小区', '紧急', '设施老化', 'dev');
  Add_('HZ-2022', '小区垃圾没人清，物业费却照收', '物业小区', '中', '管理缺位', 'dev');
  Add_('HZ-2023', '楼道漏水，物业不修，垃圾还堆在门口', '物业小区', '高', '设施老化', 'test');
  Add_('HZ-2024', '电梯困人，物业电话打不通，消防通道也堵了，今天必须处理', '物业小区', '紧急', '设施老化', 'test');
  Add_('HZ-2025', '公交站牌线路信息错误，老人坐错车', '交通出行', '中', '管理缺位', 'train');
  Add_('HZ-2026', '地铁口共享单车堆积，行人无法通行', '交通出行', '高', '管理缺位', 'train');
  Add_('HZ-2027', '网约车司机绕路加价', '交通出行', '中', '违规经营', 'train');
  Add_('HZ-2028', '路口红绿灯坏了，早晚高峰堵死', '交通出行', '紧急', '设施老化', 'train');
  Add_('HZ-2029', '小区门口违停严重，救护车进不来', '交通出行', '紧急', '管理缺位', 'train');
  Add_('HZ-2030', '道路破损，骑车人摔倒', '交通出行', '高', '设施老化', 'train');
  Add_('HZ-2031', '共享单车占用人行道', '交通出行', '中', '管理缺位', 'train');
  Add_('HZ-2032', '共享单车堵住地铁口，行人只能走车道', '交通出行', '高', '管理缺位', 'test');
  Add_('HZ-2033', '公交站共享单车堆积，红绿灯也坏了', '交通出行', '高', '管理缺位', 'dev');
  Add_('HZ-2034', '路口违停堵住消防通道，物业不管', '交通出行', '紧急', '管理缺位', 'dev');
  Add_('HZ-2035', '共享单车占道，公交站牌也错了，垃圾没人清', '交通出行', '高', '管理缺位', 'test');
  Add_('HZ-2036', '红绿灯故障，路口违停严重，消防通道被堵，救护车进不来', '交通出行', '紧急', '设施老化', 'test');
  Add_('HZ-2037', '超市标价和结算价不一致', '市场监管', '高', '违规经营', 'train');
  Add_('HZ-2038', '外卖店食品过期还在卖', '市场监管', '紧急', '违规经营', 'train');
  Add_('HZ-2039', '健身房预付卡跑路，老板联系不上', '市场监管', '紧急', '违规经营', 'train');
  Add_('HZ-2040', '药店虚假宣传保健品能治病', '市场监管', '高', '违规经营', 'train');
  Add_('HZ-2041', '无证摊贩卖熟食，卫生很差', '市场监管', '高', '违规经营', 'train');
  Add_('HZ-2042', '菜市场电子秤缺斤少两', '市场监管', '中', '违规经营', 'train');
  Add_('HZ-2043', '网购退货被商家拒绝', '市场监管', '中', '违规经营', 'train');
  Add_('HZ-2044', '网购退货被拒，商家还虚假宣传', '市场监管', '中', '违规经营', 'test');
  Add_('HZ-2045', '小区团购食品过期，物业还帮着推销', '市场监管', '紧急', '违规经营', 'dev');
  Add_('HZ-2046', '外卖店无证经营，价格还虚标', '市场监管', '高', '违规经营', 'dev');
  Add_('HZ-2047', '团购群卖过期食品，物业说管不了，今天必须查', '市场监管', '紧急', '违规经营', 'test');
  Add_('HZ-2048', '药店虚假宣传，还标价欺诈，电梯广告也在推', '市场监管', '高', '违规经营', 'test');
  Add_('HZ-2049', '低保申请被拒，不知道补什么材料', '民生保障', '中', '政策咨询', 'train');
  Add_('HZ-2050', '医保报销比例和窗口说法不一致', '民生保障', '高', '政策咨询', 'train');
  Add_('HZ-2051', '养老补贴申请半年没到账', '民生保障', '高', '政策咨询', 'train');
  Add_('HZ-2052', '失业登记后就业推荐一直没有', '民生保障', '中', '政策咨询', 'train');
  Add_('HZ-2053', '残疾人补贴年审不会办', '民生保障', '中', '政策咨询', 'train');
  Add_('HZ-2054', '公积金提取被要求重复证明', '民生保障', '高', '政策咨询', 'train');
  Add_('HZ-2055', '临时救助申请流程不清楚', '民生保障', '中', '政策咨询', 'train');
  Add_('HZ-2056', '临时救助申请被退回，窗口没说原因', '民生保障', '中', '政策咨询', 'test');
  Add_('HZ-2057', '低保被拒，医保报销也报不了', '民生保障', '高', '政策咨询', 'dev');
  Add_('HZ-2058', '养老补贴没到账，社区说系统升级', '民生保障', '中', '政策咨询', 'dev');
  Add_('HZ-2059', '低保申请被拒，医保窗口让重复交材料，食品救助也停了', '民生保障', '紧急', '政策咨询', 'test');
  Add_('HZ-2060', '养老补贴半年没到账，物业和社区互相推', '民生保障', '高', '政策咨询', 'test');
  Add_('HZ-2061', '小区燃气管道漏气，味道很大', '公共安全', '紧急', '突发事件', 'train');
  Add_('HZ-2062', '电动车在楼道充电，电线裸露', '公共安全', '紧急', '突发事件', 'train');
  Add_('HZ-2063', '危房外墙开裂，随时可能脱落', '公共安全', '紧急', '设施老化', 'train');
  Add_('HZ-2064', '暴雨后路面积水，井盖被冲开', '公共安全', '紧急', '突发事件', 'train');
  Add_('HZ-2065', '工地围挡倒塌，砸到路人', '公共安全', '紧急', '突发事件', 'train');
  Add_('HZ-2066', '商场消防通道被锁，警报器不响', '公共安全', '紧急', '管理缺位', 'train');
  Add_('HZ-2067', '老旧小区电线私拉乱接', '公共安全', '高', '设施老化', 'train');
  Add_('HZ-2068', '老旧小区电线私拉乱接，消防通道还堆着杂物', '公共安全', '高', '设施老化', 'test');
  Add_('HZ-2069', '燃气管道漏气，物业还在旁边堆垃圾', '公共安全', '紧急', '突发事件', 'dev');
  Add_('HZ-2070', '消防通道被锁，电动车还在楼道充电', '公共安全', '紧急', '管理缺位', 'dev');
  Add_('HZ-2071', '燃气管道漏气，旁边垃圾堆积，今天必须处理', '公共安全', '紧急', '突发事件', 'test');
  Add_('HZ-2072', '电动车楼道充电，消防通道被锁，电线裸露', '公共安全', '紧急', '突发事件', 'test');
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

function THotlineDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure THotlineDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: THotlineTicket;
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
            { Hotline specific: the one thing a dispatcher looks for first is the
              emergency pile, so it gets its own preset next to the split views. }
            Hit := P.Urgency = '紧急';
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

procedure THotlineDesk.BuildSplits_;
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

function THotlineDesk.TrainIndexes_: TArray<Integer>;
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

procedure THotlineDesk.TrainCurrent_;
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

procedure THotlineDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure THotlineDesk.EvalRules_;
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

procedure THotlineDesk.EvalInitial_;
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

procedure THotlineDesk.EvalCurrent_;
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
procedure THotlineDesk.BuildErrorRows_;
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

procedure THotlineDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure THotlineDesk.Run_;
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

procedure THotlineDesk.ApplyActiveLearning;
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

procedure THotlineDesk.ResetModel;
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

procedure THotlineDesk.TrainNow;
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

function THotlineDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function THotlineDesk.LabelOfRow_(const Row: Integer): string;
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

function THotlineDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function THotlineDesk.ConfOfRow_(const Row: Integer): Double;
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

function THotlineDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function THotlineDesk.KpiCount: Integer;
begin
  Result := 5;
end;

{ Five cards, because this desk has five numbers worth watching: how much data
  there is, how the split is shaped, what keywords alone get, what the first
  model got, and where the loop has taken it.  The source form had six free
  labels and no baseline card; the port shows the baseline explicitly because a
  closed loop is meaningless without its starting point. }
function THotlineDesk.Kpi(const Index: Integer): THotlineKpi;
begin
  Result.Caption := '';
  Result.Value := '';
  Result.Detail := '';
  case Index of
    0:
      begin
        Result.Caption := '标注样本';
        Result.Value := IntToStr(SampleCount_) + ' 条';
        Result.Detail := Format('训练 %d / 验证 %d / 测试 %d',
          [Length(FTrainIdx), Length(FDevIdx), Length(FTestIdx)]);
      end;
    1:
      begin
        Result.Caption := '规则基线';
        Result.Value := Pct_(FBaseIntentPct);
        Result.Detail := '关键词首匹配 · 类别';
      end;
    2:
      begin
        Result.Caption := '初版模型';
        Result.Value := Pct_(FInitIntentPct);
        Result.Detail := Format('只有 %d 条训练样本', [Length(FTrainIdx)]);
      end;
    3:
      begin
        Result.Caption := '当前模型';
        Result.Value := Pct_(FCurIntentPct);
        Result.Detail := 'Δ' + IntToStr(Round(FCurIntentPct - FInitIntentPct)) +
          ' 点 · 三字段 ' + Pct_(FCurJointPct);
      end;
    4:
      begin
        Result.Caption := '主动回灌';
        Result.Value := IntToStr(ActiveCount_) + ' 条';
        Result.Detail := '验证样本转人工确认';
      end;
  end;
end;

function THotlineDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function THotlineDesk.Column(const Index: Integer): THotlineColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.85; end;
    1: begin Result.Title := '诉求文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '类别'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function THotlineDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THotlineDesk.Bar(const Index: Integer): THotlineBar;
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

function THotlineDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function THotlineDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function THotlineDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function THotlineDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THotlineDesk.Cell(const Row, Col: Integer): string;
var
  P: THotlineTicket;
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

function THotlineDesk.Detail(const Row: Integer): string;
var
  P: THotlineTicket;
  Idx: Integer;
  Conf: Double;
  Ti, Ui, Ri, Ti2: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Idx := FVisible[Row];
  P := FTickets[Idx];
  Ti := Classify_(P.Text_, Conf, Ui, Ri, Ti2);
  Result :=
    '【样本】' + P.Id + ' · ' + LabelOfRow_(Idx) + sLineBreak +
    '文本：' + P.Text_ + sLineBreak +
    '人工标注：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause + sLineBreak +
    '承办单位：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '类别正确', '类别错判 → ' + P.Intent) + sLineBreak +
    '紧急度：' + Ui + ' · 根因：' + Ri + sLineBreak +
    '判定依据：' + Explain_(P.Text_) + sLineBreak + sLineBreak +
    '【建议回复】' + Reply_(P.Intent, P.Urgency) + sLineBreak + sLineBreak +
    '【闭环位置】' + IfThenStr_(ActivePos_(Idx) >= 0,
      '验证集样本，已人工复核并回灌训练集',
      IfThenStr_(P.Split = 'train', '训练集样本，参与每一轮训练',
        IfThenStr_(P.Split = 'dev',
          '验证集样本，尚未回灌（点「回灌验证集」进入训练）',
          '测试集样本，固定评测集，永不参与训练')));
end;

function THotlineDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,诉求文本,类别,紧急,根因,承办单位,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条工单到 %s', [Length(FTickets), FileName]);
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

function THotlineDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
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
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function THotlineDesk.CurrentResultText_: string;
begin
  Result :=
    '【分派结果】' + sLineBreak +
    '类别：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '紧急度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '承办单位：' + FCurTeam + sLineBreak + sLineBreak +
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

function THotlineDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function THotlineDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function THotlineDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function THotlineDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function THotlineDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function THotlineDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function THotlineDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function THotlineDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function THotlineDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function THotlineDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function THotlineDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function THotlineDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function THotlineDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function THotlineDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function THotlineDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function THotlineDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function THotlineDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,工单文本,意图,紧急,根因,切分. }
procedure THotlineDesk.LoadFile(const FileName: string);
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
