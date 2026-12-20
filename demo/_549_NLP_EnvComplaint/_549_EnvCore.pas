{
  _549_EnvCore.pas - environmental complaint dispatch desk with a closed NLP loop,
  Lazarus/FPC port of _549_LoopUnit.pas (Delphi VCL).

  One screen shows every stage of the pipeline at once: raw complaint text ->
  category + urgency + root cause + handling desk -> labelled data -> keyword
  baseline -> trained model -> fixed test metrics -> low confidence review
  queue -> reviewer feedback on the dev split -> retrain -> delta.  Nothing is
  faked: the classifier is a real multinomial naive Bayes over character
  bigrams, trained in process on the 42 built-in training complaints, and every
  percentage on screen is measured on the same fixed 18 complaint test split.

  Domain differences from the sibling desks _547/_548 (same engine, other
  business):
    * six categories and six handling desks (大气科/水科/噪声科/固废科/土壤科/
      执法大队);
    * six root causes (企业偷排/施工扬尘/餐饮油烟/夜间施工/非法倾倒/举报不实),
      so the root is not one-per-category here: two categories share 企业偷排,
      which is exactly why the joint metric is worth watching;
    * 72 complaints HB-9001..HB-9072, 7 train / 2 dev / 3 test each;
    * all four urgency levels occur (低 12 / 中 8 / 高 45 / 紧急 7), and this is
      the first desk whose prefix fires on 紧急: 【立即核查】;
    * KpiCount = 4, exactly as the source screen.

  Fidelity notes against the Delphi source:
    * Tokenizer: split on anything that is not a-z/A-Z/0-9/CJK, then emit all
      adjacent character pairs of the (lower cased) segment, skipping segments
      of length <= 1.  The Delphi original walks UnicodeString chars; here we
      decode UTF-8 to UnicodeString first so a CJK character stays one unit.
    * Bayes: prior = (docCount + 1) / (docs + classes); per token
      P = (count + 0.5) / (classTotal + 0.5 * vocab).  Confidence is
      1 / sum(exp(score_i - best)) so it is a real posterior over the classes.
    * Urgency, root cause and the reply keep the rule-guard idea of the source.
    * RuleRoot_ is NOT stale: it delegates to GuardRoot_ and falls back to
      举报不实, so the rule root baseline really scores.
}
unit _549_EnvCore;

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
  TEnvTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TEnvKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TEnvColumn = record
    Title: string;
    Width: Double;
  end;

  TEnvBar = record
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
  TEnvDesk = class
  private
    FTickets: array of TEnvTicket;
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
    function Kpi(const Index: Integer): TEnvKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TEnvColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TEnvBar;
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
  { The six complaint categories, in the source order: air, water, noise, solid
    and hazardous waste, soil, and the catch-all false report. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '大气污染', '水污染', '噪声污染', '固废危废', '土壤污染', '其他/不实举报');
  { Six root causes, one per guard branch, with 举报不实 as the fallback for a
    complaint the guard cannot place. }
  C_ROOT_COUNT = 6;
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '企业偷排', '施工扬尘', '餐饮油烟', '夜间施工', '非法倾倒', '举报不实');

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
  { The 24 phrases the maintainer sees highlighted on a complaint: the air words
    (烟囱/黑烟/异味/废气/扬尘), the water words (污水/排水口/河道/氨氮), the
    noise words (噪音/夜间施工/扰民), the waste words (危废/废液/倾倒/固废), the
    soil words (土壤/重金属/农田) and the workflow words (投诉/举报/核查/执法). }
  KEY_PHRASES: array[0..23] of string = (
    '烟囱', '黑烟', '异味', '废气', '扬尘', '污水',
    '排水口', '河道', '氨氮', '噪音', '夜间施工', '扰民',
    '危废', '废液', '倾倒', '固废', '土壤', '重金属',
    '农田', '投诉', '举报', '核查', '执法', '污染');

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

{ Keyword baseline: the source order is hazardous waste first, then water, then
  air, then noise, then soil, and 其他/不实举报 as the fallback.  Crude on
  purpose: one complaint often names a chimney and a smell and a river, and the
  baseline must pick one, which is why it has to lose on the mixed rows. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '危废') or ContainsText_(Text_, '废液') or
     ContainsText_(Text_, '倾倒') or ContainsText_(Text_, '固废') or
     ContainsText_(Text_, '废渣') or ContainsText_(Text_, '非法填埋') or
     ContainsText_(Text_, '废机油') then
      Result := '固废危废'
  else if ContainsText_(Text_, '污水') or ContainsText_(Text_, '排水口') or
     ContainsText_(Text_, '河道') or ContainsText_(Text_, 'COD') or
     ContainsText_(Text_, '氨氮') or ContainsText_(Text_, '废水') then
      Result := '水污染'
  else if ContainsText_(Text_, '烟囱') or ContainsText_(Text_, '黑烟') or
     ContainsText_(Text_, '异味') or ContainsText_(Text_, '废气') or
     ContainsText_(Text_, 'VOCs') or ContainsText_(Text_, '扬尘') or
     ContainsText_(Text_, '油烟') then
      Result := '大气污染'
  else if ContainsText_(Text_, '噪音') or ContainsText_(Text_, '夜间施工') or
     ContainsText_(Text_, '音响') or ContainsText_(Text_, '扰民') or
     ContainsText_(Text_, '噪声') then
      Result := '噪声污染'
  else if ContainsText_(Text_, '土壤') or ContainsText_(Text_, '重金属') or
     ContainsText_(Text_, '农药') or ContainsText_(Text_, '农田') or
     ContainsText_(Text_, '苯并芘') then
      Result := '土壤污染'
  else
      Result := '其他/不实举报';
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

{ Root-cause guard: stack discharge -> 企业偷排, construction dust -> 施工扬尘,
  restaurant fumes -> 餐饮油烟, night work -> 夜间施工, dumped waste ->
  非法倾倒, and an explicit "nothing found" -> 举报不实.  Found = False means no
  strong signal, and only then does the trained model fill the field. }
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '烟囱') or ContainsText_(Text_, '黑烟') or
     ContainsText_(Text_, '废气') or ContainsText_(Text_, '污水') or
     ContainsText_(Text_, '废水') or ContainsText_(Text_, '偷排') or
     ContainsText_(Text_, '异味') then
      Result := '企业偷排'
  else if ContainsText_(Text_, '扬尘') or ContainsText_(Text_, '工地') or
     ContainsText_(Text_, '砂石') then
      Result := '施工扬尘'
  else if ContainsText_(Text_, '油烟') or ContainsText_(Text_, '餐馆') or
     ContainsText_(Text_, '饭店') then
      Result := '餐饮油烟'
  else if ContainsText_(Text_, '夜间施工') or ContainsText_(Text_, '噪音') or
     ContainsText_(Text_, '音响') or ContainsText_(Text_, '噪声') or
     ContainsText_(Text_, '扰民') then
      Result := '夜间施工'
  else if ContainsText_(Text_, '倾倒') or ContainsText_(Text_, '废液') or
     ContainsText_(Text_, '危废') or ContainsText_(Text_, '固废') or
     ContainsText_(Text_, '废渣') or ContainsText_(Text_, '填埋') or
     ContainsText_(Text_, '废机油') then
      Result := '非法倾倒'
  else if ContainsText_(Text_, '未发现') or ContainsText_(Text_, '核查') or
     ContainsText_(Text_, '无具体') or ContainsText_(Text_, '无企业') or
     ContainsText_(Text_, '已办结') or ContainsText_(Text_, '正常') then
      Result := '举报不实'
  else
    begin
      Found := False;
      Result := '';
    end;
end;
{ Root cause baseline.  Unlike the sibling desks this one is not stale: the
  source simply delegates to the guard and falls back to 举报不实, so the rule
  root is exactly the guard verdict and the fallback carries everything else. }
function RuleRoot_(const Text_: string): string;
var
  Found: Boolean;
begin
  Result := GuardRoot_(Text_, Found);
  if not Found then
      Result := '举报不实';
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


{ Routing table: one review desk per conclusion, in the source wording.  The
  two investigation-heavy conclusions share 调查组 and the two medical ones
  share 医疗审核, exactly as the source routes them. }
{ Routing table: one desk per category, in the source wording.  The catch-all
  goes to 执法大队, which also takes anything the rules cannot classify. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '大气污染' then Result := '大气科'
  else if Intent = '水污染' then Result := '水科'
  else if Intent = '噪声污染' then Result := '噪声科'
  else if Intent = '固废危废' then Result := '固废科'
  else if Intent = '土壤污染' then Result := '土壤科'
  else if Intent = '其他/不实举报' then Result := '执法大队'
  else Result := '执法大队';
end;

{ Suggested reply per conclusion, copied from the source wording.  Only the
  high risk tier is prefixed, and the prefix is this desk's own 【高风险】. }
{ Suggested reply per conclusion, copied from the source wording.  Only the
  high risk tier is prefixed, and the prefix is 【高风险】. }
{ Suggested reply per category, copied from the source wording.  This desk is
  the only one so far that prefixes on 紧急 rather than on 高, and its prefix is
  【立即核查】. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '大气污染' then
      Result := '派大气科核查废气、烟囱、扬尘或油烟；携带便携式检测设备现场取证。'
  else if Intent = '水污染' then
      Result := '派水科核查排水口、河道和企业废水；采样 COD、氨氮并溯源。'
  else if Intent = '噪声污染' then
      Result := '派噪声科核查夜间施工、音响和设备噪声；安排分时段监测。'
  else if Intent = '固废危废' then
      Result := '派固废科核查危废、废液和倾倒现场；先控制现场并取样，涉嫌违法转执法。'
  else if Intent = '土壤污染' then
      Result := '派土壤科核查农田、重金属和油污；布点采样并追溯来源。'
  else if Intent = '其他/不实举报' then
      Result := '执法大队先电话核实地址和时段；现场未发现则做好回访和办结记录。'
  else
      Result := '执法大队先电话核实地址和时段；现场未发现则做好回访和办结记录。';
  if Urgency = '紧急' then
      Result := '【立即核查】' + Result;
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

{ ----------------------------------------------------------------- TEnvDesk }

constructor TEnvDesk.Create;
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

destructor TEnvDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TEnvDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TEnvDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TEnvDesk.Title: string;
begin
  Result := '环保投诉线索分派闭环台';
end;

function TEnvDesk.Headline: string;
begin
  Result := '从一条环保投诉，到自动分派、标注、训练、评测和主动学习回灌，执法响应在同一屏里看得见。';
end;

function TEnvDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TEnvDesk.ShortName: string;
begin
  Result := 'envcomplaint';
end;

function TEnvDesk.FileFilter: string;
begin
  Result := 'Env CSV|*.csv|All files|*.*';
end;

function TEnvDesk.InputSample: string;
begin
  Result := '工厂烟囱冒黑烟，异味刺鼻';
end;

function TEnvDesk.InfoText_: string;
begin
  Result := '适用场景：生态环境局、执法大队、12369 热线、园区环保。左侧分派一条投诉线索，中间看标注数据，右侧看基线/初版/当前模型和错误样本。';
end;

function TEnvDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TEnvDesk.Error_: string;
begin
  Result := FError_;
end;

function TEnvDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TEnvDesk.Classify_(const T: string; out AConf: Double;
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

procedure TEnvDesk.ProcessInput(const Text_: string);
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

procedure TEnvDesk.SetDefaultInput_;
begin
  ProcessInput('工厂烟囱冒黑烟，异味刺鼻');
end;

procedure TEnvDesk.LoadDefault;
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

  Add_('HB-9001', '工厂烟囱冒黑烟，异味刺鼻', '大气污染', '高', '企业偷排', 'train');
  Add_('HB-9002', '工地扬尘严重，车辆未覆盖', '大气污染', '中', '施工扬尘', 'train');
  Add_('HB-9003', '餐馆油烟直排，居民投诉', '大气污染', '中', '餐饮油烟', 'train');
  Add_('HB-9004', '企业废气排放，VOCs 超标', '大气污染', '高', '企业偷排', 'train');
  Add_('HB-9005', '焚烧垃圾产生大量黑烟', '大气污染', '高', '企业偷排', 'train');
  Add_('HB-9006', '夜间闻到刺鼻化工味', '大气污染', '高', '企业偷排', 'train');
  Add_('HB-9007', '砂石厂扬尘，能见度低', '大气污染', '中', '施工扬尘', 'train');
  Add_('HB-9008', '工厂烟囱冒黑烟，但排水口正常', '大气污染', '高', '企业偷排', 'test');
  Add_('HB-9009', '企业废气刺鼻，烟囱冒黑烟', '大气污染', '高', '企业偷排', 'dev');
  Add_('HB-9010', '餐馆油烟直排，厂界噪声达标', '大气污染', '中', '餐饮油烟', 'dev');
  Add_('HB-9011', '餐馆油烟扰民，但厂界噪声达标', '大气污染', '中', '餐饮油烟', 'test');
  Add_('HB-9012', '工厂烟囱冒黑烟，厂界噪声达标', '大气污染', '高', '企业偷排', 'test');
  Add_('HB-9013', '河道排水口排黑色污水', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9014', '企业将废水排入河道', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9015', '河道氨氮超标，水面发黑', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9016', '生活污水直排，COD 偏高', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9017', '养殖场污水流入农田沟渠', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9018', '排水口有白色泡沫，气味刺鼻', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9019', '雨后河道水质异常，鱼虾死亡', '水污染', '高', '企业偷排', 'train');
  Add_('HB-9020', '排水口排黑色污水，烟囱正常', '水污染', '高', '企业偷排', 'test');
  Add_('HB-9021', '企业废水排入河道', '水污染', '高', '企业偷排', 'dev');
  Add_('HB-9022', '河道氨氮超标', '水污染', '高', '企业偷排', 'dev');
  Add_('HB-9023', '污水直排，但空地有废液倾倒', '水污染', '高', '企业偷排', 'test');
  Add_('HB-9024', '河道氨氮超标，土壤正常', '水污染', '高', '企业偷排', 'test');
  Add_('HB-9025', '空地倾倒不明废液', '固废危废', '紧急', '非法倾倒', 'train');
  Add_('HB-9026', '工厂非法填埋废渣', '固废危废', '紧急', '非法倾倒', 'train');
  Add_('HB-9027', '危废仓库标识缺失', '固废危废', '高', '非法倾倒', 'train');
  Add_('HB-9028', '废机油倾倒进下水道', '固废危废', '紧急', '非法倾倒', 'train');
  Add_('HB-9029', '建筑垃圾非法倾倒', '固废危废', '高', '非法倾倒', 'train');
  Add_('HB-9030', '电镀废液偷排', '固废危废', '紧急', '非法倾倒', 'train');
  Add_('HB-9031', '固废堆场未覆盖，渗滤液外流', '固废危废', '高', '非法倾倒', 'train');
  Add_('HB-9032', '空地倾倒不明废液，河道正常', '固废危废', '紧急', '非法倾倒', 'test');
  Add_('HB-9033', '非法填埋废渣', '固废危废', '紧急', '非法倾倒', 'dev');
  Add_('HB-9034', '危废标识缺失', '固废危废', '高', '非法倾倒', 'dev');
  Add_('HB-9035', '废液倾倒，但烟囱正常', '固废危废', '紧急', '非法倾倒', 'test');
  Add_('HB-9036', '固废堆场渗漏，排水口正常', '固废危废', '高', '非法倾倒', 'test');
  Add_('HB-9037', '工地夜间施工噪音扰民', '噪声污染', '高', '夜间施工', 'train');
  Add_('HB-9038', '酒吧音响噪声超标', '噪声污染', '高', '夜间施工', 'train');
  Add_('HB-9039', '工厂夜间设备噪声', '噪声污染', '高', '夜间施工', 'train');
  Add_('HB-9040', '广场舞音响扰民', '噪声污染', '中', '夜间施工', 'train');
  Add_('HB-9041', '夜间施工，混凝土搅拌', '噪声污染', '高', '夜间施工', 'train');
  Add_('HB-9042', '风机噪声持续，居民投诉', '噪声污染', '高', '夜间施工', 'train');
  Add_('HB-9043', 'KTV 低音炮扰民', '噪声污染', '中', '夜间施工', 'train');
  Add_('HB-9044', '工地夜间施工，扬尘已控制', '噪声污染', '高', '夜间施工', 'test');
  Add_('HB-9045', '酒吧音响噪声超标', '噪声污染', '高', '夜间施工', 'dev');
  Add_('HB-9046', '工厂夜间噪声', '噪声污染', '高', '夜间施工', 'dev');
  Add_('HB-9047', '夜间施工噪音，但河道正常', '噪声污染', '高', '夜间施工', 'test');
  Add_('HB-9048', '音响扰民，空地无废液', '噪声污染', '中', '夜间施工', 'test');
  Add_('HB-9049', '农田土壤重金属超标', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9050', '农药残留污染土壤', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9051', '废液渗入土壤，检测异常', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9052', '工地土壤被油污污染', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9053', '农田出现不明油污', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9054', '土壤采样苯并芘超标', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9055', '历史遗留地块土壤污染', '土壤污染', '高', '非法倾倒', 'train');
  Add_('HB-9056', '农田土壤重金属超标，河道正常', '土壤污染', '高', '非法倾倒', 'test');
  Add_('HB-9057', '农药残留污染土壤', '土壤污染', '高', '非法倾倒', 'dev');
  Add_('HB-9058', '废液渗入土壤', '土壤污染', '高', '非法倾倒', 'dev');
  Add_('HB-9059', '土壤油污，但烟囱正常', '土壤污染', '高', '非法倾倒', 'test');
  Add_('HB-9060', '土壤重金属，排水口正常', '土壤污染', '高', '非法倾倒', 'test');
  Add_('HB-9061', '举报人闻到味道，但无具体地址', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9062', '投诉噪音，现场未发现声源', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9063', '举报企业排污，核查未生产', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9064', '重复举报同一问题，已办结', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9065', '反映河道发黑，现场水质正常', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9066', '举报倾倒垃圾，实际为普通装修垃圾', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9067', '投诉异味，周边无企业', '其他/不实举报', '低', '举报不实', 'train');
  Add_('HB-9068', '举报异味，现场核查无企业', '其他/不实举报', '低', '举报不实', 'test');
  Add_('HB-9069', '举报噪音，现场未发现声源', '其他/不实举报', '低', '举报不实', 'dev');
  Add_('HB-9070', '举报排污，核查未生产', '其他/不实举报', '低', '举报不实', 'dev');
  Add_('HB-9071', '举报河道发黑，现场水质正常', '其他/不实举报', '低', '举报不实', 'test');
  Add_('HB-9072', '举报倾倒垃圾，实际为普通垃圾', '其他/不实举报', '低', '举报不实', 'test');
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

function TEnvDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TEnvDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TEnvTicket;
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

procedure TEnvDesk.BuildSplits_;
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

function TEnvDesk.TrainIndexes_: TArray<Integer>;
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

procedure TEnvDesk.TrainCurrent_;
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

procedure TEnvDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TEnvDesk.EvalRules_;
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

procedure TEnvDesk.EvalInitial_;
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

procedure TEnvDesk.EvalCurrent_;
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
procedure TEnvDesk.BuildErrorRows_;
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

procedure TEnvDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TEnvDesk.Run_;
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

procedure TEnvDesk.ApplyActiveLearning;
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

procedure TEnvDesk.ResetModel;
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

procedure TEnvDesk.TrainNow;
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

function TEnvDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TEnvDesk.LabelOfRow_(const Row: Integer): string;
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

function TEnvDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TEnvDesk.ConfOfRow_(const Row: Integer): Double;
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

function TEnvDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TEnvDesk.KpiCount: Integer;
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
function TEnvDesk.Kpi(const Index: Integer): TEnvKpi;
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
        Result.Caption := '投诉类别准确率';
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

function TEnvDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TEnvDesk.Column(const Index: Integer): TEnvColumn;
begin
  { Same six columns and widths as the source.  Column three is the risk tier of
    the complaint; the handling desk only appears in the detail card. }
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '投诉线索文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '投诉类别'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TEnvDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TEnvDesk.Bar(const Index: Integer): TEnvBar;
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

function TEnvDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TEnvDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TEnvDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TEnvDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TEnvDesk.Cell(const Row, Col: Integer): string;
var
  P: TEnvTicket;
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

function TEnvDesk.Detail(const Row: Integer): string;
var
  P: TEnvTicket;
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
    '投诉类别：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause +
    '　承办科室：' + P.Team + sLineBreak + sLineBreak +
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

function TEnvDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,投诉线索文本,投诉类别,紧急度,根因,承办科室,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条投诉线索到 %s', [Length(FTickets), FileName]);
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

function TEnvDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=env_complaint_dispatch' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  环保投诉分派闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TEnvDesk.CurrentResultText_: string;
begin
  Result :=
    '【自动分派结果】' + sLineBreak +
    '投诉类别：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '紧急度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '承办科室：' + FCurTeam + sLineBreak + sLineBreak +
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

function TEnvDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TEnvDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TEnvDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TEnvDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TEnvDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TEnvDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TEnvDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TEnvDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TEnvDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TEnvDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TEnvDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TEnvDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TEnvDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TEnvDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TEnvDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TEnvDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TEnvDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,投诉线索文本,投诉类别,紧急度,根因,划分. }
procedure TEnvDesk.LoadFile(const FileName: string);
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
    AppendLog_(Format('已载入 %s：%d 条投诉线索', [ExtractFileName(FileName),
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
