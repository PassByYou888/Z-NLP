{
  _543_ListingCore.pas - cross-border Listing compliance review desk with a
  closed NLP loop, Lazarus/FPC port of _543_LoopUnit.pas (Delphi VCL).

  One screen shows every stage of the pipeline at once: raw listing text ->
  risk family + severity + root cause + handling group -> labelled data ->
  keyword baseline -> trained model -> fixed test metrics -> low confidence
  review queue -> reviewer feedback on the dev split -> retrain -> delta.
  Nothing is faked: the classifier is a real multinomial naive Bayes over
  character bigrams, trained in process on the 42 built-in training listings,
  and every percentage on screen is measured on the same fixed 18 listing test
  split.

  Domain differences from the sibling desks _541/_542 (same engine, other
  business):
    * six risk families and six handling groups (合规组/认证组/内容组/运营组/
      本地化组/知产组);
    * six root causes (文案违规/资质缺失/平台规则/运营失误/翻译错误/知识产权);
    * 72 listings LS-3001..LS-3072, 7 train / 2 dev / 3 test each;
    * severity 紧急 items are reported as blocking (【阻断】) in the reply.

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
      优惠券/客服) that never occurs in listing text, so the rule root baseline
      collapses onto its fallback 运营失误.  The port keeps it byte for byte so
      the baseline number stays comparable, documents the effect here and in the
      knowledge base, and lets GuardRoot_ (which does speak compliance) carry
      the field on real input.
}
unit _543_ListingCore;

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
  TListingTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TListingKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TListingColumn = record
    Title: string;
    Width: Double;
  end;

  TListingBar = record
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
  TListingDesk = class
  private
    FTickets: array of TListingTicket;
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
    function Kpi(const Index: Integer): TListingKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TListingColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TListingBar;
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
  { The six compliance families, in the order the source uses them. }
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '禁用语', '类目认证', '标题合规', '关键词堆砌', '本地化', '侵权风险');
  C_ROOT_COUNT = 6;
  { Root causes the curated listings actually use.  资质缺失 covers missing
    certificates, 知识产权 covers trademark and copyright hits. }
  ROOT_NAMES: array[0..C_ROOT_COUNT - 1] of string = (
    '文案违规', '资质缺失', '平台规则', '运营失误', '翻译错误', '知识产权');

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
  { The 24 phrases the reviewer sees highlighted on a flagged listing.  They mix
    absolute claims (Best / No.1 / 100% / 永久), certification names (FCC / RoHS /
    UN38.3) and structural faults (标题 / 字符 / 堆 / 重复), which is exactly the
    three families this desk separates. }
  KEY_PHRASES: array[0..23] of string = (
    'Best', 'No.1', '100%', 'cure', 'FDA approved', '永久', '顶级', '包治',
    'FCC', 'CPC', 'UN38.3', 'MSDS', 'RoHS', 'CE 认证',
    '标题', '字符', '大写', '促销', 'emoji', '表情',
    'search terms', '五点', '重复', '堆');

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
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, 'Best') or ContainsText_(Text_, 'No.1') or
    ContainsText_(Text_, '100%') or ContainsText_(Text_, 'cure') or
    ContainsText_(Text_, 'FDA approved') or ContainsText_(Text_, '包治') or
    ContainsText_(Text_, '永久') or ContainsText_(Text_, '顶级') or
    ContainsText_(Text_, 'guaranteed') then
      Result := '禁用语'
  else if ContainsText_(Text_, 'FCC') or ContainsText_(Text_, 'CPC') or
    ContainsText_(Text_, 'UN38.3') or ContainsText_(Text_, 'MSDS') or
    ContainsText_(Text_, 'RoHS') or ContainsText_(Text_, 'CE 认证') or
    ContainsText_(Text_, 'CE 标记') or ContainsText_(Text_, 'CE 文件') or
    ContainsText_(Text_, 'FDA 注册') then
      Result := '类目认证'
  else if ContainsText_(Text_, '标题') or ContainsText_(Text_, '字符') or
    ContainsText_(Text_, '大写') or ContainsText_(Text_, '促销') or
    ContainsText_(Text_, 'emoji') or ContainsText_(Text_, '表情') or
    ContainsText_(Text_, 'Buy 2') then
      Result := '标题合规'
  else if ContainsText_(Text_, 'search terms') or ContainsText_(Text_, '五点') or
    ContainsText_(Text_, 'A+') or ContainsText_(Text_, '堆') or
    ContainsText_(Text_, '重复') or ContainsText_(Text_, '关键词') then
      Result := '关键词堆砌'
  else if ContainsText_(Text_, '插头') or ContainsText_(Text_, '电压') or
    ContainsText_(Text_, '110V') or ContainsText_(Text_, '220V') or
    ContainsText_(Text_, '说明书') or ContainsText_(Text_, '机翻') or
    ContainsText_(Text_, '英寸') or ContainsText_(Text_, '厘米') or
    ContainsText_(Text_, '美国站') or ContainsText_(Text_, '德国站') or
    ContainsText_(Text_, '日本站') or ContainsText_(Text_, '法国站') or
    ContainsText_(Text_, '英国站') or ContainsText_(Text_, '墨西哥站') or
    ContainsText_(Text_, '加拿大站') then
      Result := '本地化'
  else
      Result := '侵权风险';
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
function RuleRoot_(const Text_: string): string;
begin
  if ContainsText_(Text_, '物流') or ContainsText_(Text_, '快递') or
    ContainsText_(Text_, '签收') or ContainsText_(Text_, '丢件') then
      Result := '知识产权'
  else if ContainsText_(Text_, '瑕疵') or ContainsText_(Text_, '坏') or
    ContainsText_(Text_, '裂') or ContainsText_(Text_, '故障') or
    ContainsText_(Text_, '质量') then
      Result := '资质缺失'
  else if ContainsText_(Text_, '安装') or ContainsText_(Text_, '尺寸') or
    ContainsText_(Text_, '联网') then
      Result := '文案违规'
  else if ContainsText_(Text_, '优惠券') or ContainsText_(Text_, '价格') or
    ContainsText_(Text_, '规则') then
      Result := '平台规则'
  else if ContainsText_(Text_, '客服') or ContainsText_(Text_, '态度') then
      Result := '翻译错误'
  else
      Result := '运营失误';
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
function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, 'Best') or ContainsText_(Text_, 'No.1') or
    ContainsText_(Text_, '100%') or ContainsText_(Text_, 'cure') or
    ContainsText_(Text_, 'FDA approved') or ContainsText_(Text_, '包治') or
    ContainsText_(Text_, '永久') or ContainsText_(Text_, '顶级') then
      Result := '文案违规'
  else if ContainsText_(Text_, 'FCC') or ContainsText_(Text_, 'CPC') or
    ContainsText_(Text_, 'UN38.3') or ContainsText_(Text_, 'MSDS') or
    ContainsText_(Text_, 'RoHS') or ContainsText_(Text_, 'CE 认证') or
    ContainsText_(Text_, 'CE 标记') or ContainsText_(Text_, 'CE 文件') or
    ContainsText_(Text_, 'FDA 注册') then
      Result := '资质缺失'
  else if ContainsText_(Text_, '标题') or ContainsText_(Text_, '字符') or
    ContainsText_(Text_, '大写') or ContainsText_(Text_, '促销') or
    ContainsText_(Text_, 'emoji') or ContainsText_(Text_, '表情') then
      Result := '平台规则'
  else if ContainsText_(Text_, '堆') or ContainsText_(Text_, '重复') or
    ContainsText_(Text_, 'search terms') or ContainsText_(Text_, '五点') or
    ContainsText_(Text_, 'A+') then
      Result := '运营失误'
  else if ContainsText_(Text_, '插头') or ContainsText_(Text_, '电压') or
    ContainsText_(Text_, '说明书') or ContainsText_(Text_, '机翻') or
    ContainsText_(Text_, '英寸') or ContainsText_(Text_, '厘米') then
      Result := '翻译错误'
  else if ContainsText_(Text_, '专利') or ContainsText_(Text_, '商标') or
    ContainsText_(Text_, '迪士尼') or ContainsText_(Text_, 'logo') or
    ContainsText_(Text_, '授权') or ContainsText_(Text_, '版权') or
    ContainsText_(Text_, '卡通') then
      Result := '知识产权'
  else
    begin
      Found := False;
      Result := '';
    end;
end;

{ Routing table: each compliance family belongs to one handling group. }
function TeamFor_(const Intent: string): string;
begin
  if Intent = '禁用语' then
      Result := '合规组'
  else if Intent = '类目认证' then
      Result := '认证组'
  else if Intent = '标题合规' then
      Result := '内容组'
  else if Intent = '关键词堆砌' then
      Result := '运营组'
  else if Intent = '本地化' then
      Result := '本地化组'
  else if Intent = '侵权风险' then
      Result := '知产组'
  else
      Result := '运营组';
end;

{ Suggested first action.  A blocking item is prefixed and says 阻断 rather than
  merely sorting first, because in listing compliance the fix order matters. }
function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '禁用语' then
      Result := '先下架相关文案，删除 Best/No.1/100%/cure/FDA approved 等绝对化或疗效表述，改为可验证描述。'
  else if Intent = '类目认证' then
      Result := '补齐 FCC/CE/CPC/UN38.3/MSDS 等证书，证书编号和标签同步到 listing。'
  else if Intent = '标题合规' then
      Result := '压缩标题到平台上限，去掉全大写、促销词和重复词，保留核心属性。'
  else if Intent = '关键词堆砌' then
      Result := '清理 search terms 和五点里的重复词、竞品词，按相关性重排。'
  else if Intent = '本地化' then
      Result := '按目标站重做电压、插头、单位和说明书，机翻内容必须人工校对。'
  else if Intent = '侵权风险' then
      Result := '暂停上架，核查商标/专利/版权授权，替换侵权图片和品牌词。'
  else
      Result := '转运营组复核。';
  if Urgency = '紧急' then
      Result := '【阻断】' + Result + ' 当前按阻断项处理。';
end;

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

{ ----------------------------------------------------------------- TListingDesk }

constructor TListingDesk.Create;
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

destructor TListingDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TListingDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TListingDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TListingDesk.Title: string;
begin
  Result := '跨境 Listing 合规审查闭环台';
end;

function TListingDesk.Headline: string;
begin
  Result := '从一条 Listing 的风险审查，到标注、训练、评测和主动学习回灌，阻断率在同一屏里看得见。';
end;

function TListingDesk.Footnote: string;
begin
  Result := '合成数据 · 朴素贝叶斯 + 规则护栏 + 主动学习 · 指标为演示测试集，不是生产准确率';
end;

function TListingDesk.ShortName: string;
begin
  Result := 'ListingReview';
end;

function TListingDesk.FileFilter: string;
begin
  Result := 'Listing CSV|*.csv|All files|*.*';
end;

function TListingDesk.InputSample: string;
begin
  Result := '蓝牙耳机 listing 缺 FCC ID，也缺 UN38.3 报告';
end;

function TListingDesk.InfoText_: string;
begin
  Result := '适用场景：跨境电商上架审核、平台合规、代运营质检。' + sLineBreak +
    '本台审查一条 Listing：风险类别、严重度、根因、处置组四个判定，' +
    '外加命中的强关键词和对应的阻断建议。' + sLineBreak +
    '「运行闭环」重训模型并做一次验证集人工复核回灌；' +
    '「只看错判」筛出测试集里三个字段有偏差的样本。';
end;

function TListingDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TListingDesk.Error_: string;
begin
  Result := FError_;
end;

function TListingDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TListingDesk.Classify_(const T: string; out AConf: Double;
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

procedure TListingDesk.ProcessInput(const Text_: string);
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

procedure TListingDesk.SetDefaultInput_;
begin
  ProcessInput('小区燃气管道漏气，味道很大，今天必须处理');
end;

procedure TListingDesk.LoadDefault;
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

  Add_('LS-3001', 'Best seller! 100% cure acne, FDA approved', '禁用语', '紧急', '文案违规', 'train');
  Add_('LS-3002', 'No.1 永久有效，医生推荐，包治百病', '禁用语', '高', '文案违规', 'train');
  Add_('LS-3003', '顶级材质，终身不坏，全网最低价', '禁用语', '中', '文案违规', 'train');
  Add_('LS-3004', 'Cures eczema in 3 days, guaranteed', '禁用语', '紧急', '文案违规', 'train');
  Add_('LS-3005', 'FDA cleared, 100% safe, no side effects', '禁用语', '高', '文案违规', 'train');
  Add_('LS-3006', 'Best quality, No.1 brand, 0 complaints', '禁用语', '中', '文案违规', 'train');
  Add_('LS-3007', 'Permanent hair removal, clinically proven', '禁用语', '中', '文案违规', 'train');
  Add_('LS-3008', '100% natural, cures diabetes, FDA approved', '禁用语', '紧急', '文案违规', 'test');
  Add_('LS-3009', 'Best seller, No.1, 100% cure', '禁用语', '高', '文案违规', 'dev');
  Add_('LS-3010', 'FDA approved, permanent results', '禁用语', '高', '文案违规', 'dev');
  Add_('LS-3011', 'Best seller! FDA approved, 100% cure acne, No.1', '禁用语', '紧急', '文案违规', 'test');
  Add_('LS-3012', 'No.1 永久有效，包治百病，FDA approved', '禁用语', '高', '文案违规', 'test');
  Add_('LS-3013', '蓝牙耳机 listing 缺 FCC ID，也缺 UN38.3 报告', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3014', '儿童玩具没有 CPC 证书，CE 标记也没有', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3015', 'LED 灯售欧洲，CE 和 RoHS 报告缺失', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3016', '充电宝没有 MSDS，UN38.3 报告过期', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3017', '化妆品出口美国，FDA 注册号缺失', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3018', '无线键盘没有 FCC 认证，包装也没标注', '类目认证', '中', '资质缺失', 'train');
  Add_('LS-3019', '电源适配器缺 CE 认证，插头规格也没写', '类目认证', '高', '资质缺失', 'train');
  Add_('LS-3020', '宠物玩具没有 CPC，listing 却写 CE 标记', '类目认证', '高', '资质缺失', 'test');
  Add_('LS-3021', '蓝牙音箱缺 FCC，说明书也没有 UN38.3', '类目认证', '高', '资质缺失', 'dev');
  Add_('LS-3022', '儿童水杯缺 CPC，CE 文件过期', '类目认证', '高', '资质缺失', 'dev');
  Add_('LS-3023', '儿童玩具缺 CPC，listing 却写 Best seller 和 FDA approved', '类目认证', '紧急', '资质缺失', 'test');
  Add_('LS-3024', '充电宝缺 UN38.3，标题还写 100% safe', '类目认证', '紧急', '资质缺失', 'test');
  Add_('LS-3025', '标题 280 字符，全部大写，还堆了 12 个关键词', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3026', '标题含 “Best Seller”“Free Gift” 等促销词', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3027', '标题重复品牌词 6 次，超过 200 字符', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3028', '标题全是表情符号和特殊字符', '标题合规', '低', '平台规则', 'train');
  Add_('LS-3029', '标题写 “Hot Sale”“限时折扣”，不符合类目规则', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3030', '标题超过 250 字符，核心词重复', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3031', '标题用全大写，还写 “Buy 2 Get 1”', '标题合规', '中', '平台规则', 'train');
  Add_('LS-3032', '标题 230 字符，重复关键词 “earbuds” 8 次', '标题合规', '中', '平台规则', 'test');
  Add_('LS-3033', '标题 260 字符，全大写，含促销词', '标题合规', '中', '平台规则', 'dev');
  Add_('LS-3034', '标题重复 “speaker” 10 次，还加 emoji', '标题合规', '中', '平台规则', 'dev');
  Add_('LS-3035', '标题 300 字符，全大写，含 “FDA approved” 和 “Best seller”', '标题合规', '紧急', '平台规则', 'test');
  Add_('LS-3036', '标题重复 “toy” 12 次，还写 “CE certified”', '标题合规', '高', '平台规则', 'test');
  Add_('LS-3037', '五点描述堆了 40 个不相关关键词', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3038', 'search terms 重复 “yoga mat” 20 次', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3039', '标题和五点都堆 “kitchen gadget” 无关词', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3040', 'bullet points 塞入竞品品牌词', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3041', 'A+ 页面重复 “water bottle” 30 次', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3042', 'search terms 超过 250 字符，全是同义词', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3043', '五点描述每行都重复 “best” 和 “sale”', '关键词堆砌', '中', '运营失误', 'train');
  Add_('LS-3044', 'search terms 重复 “phone case” 15 次，还塞竞品词', '关键词堆砌', '中', '运营失误', 'test');
  Add_('LS-3045', '五点描述重复 “blender” 18 次，含竞品品牌', '关键词堆砌', '中', '运营失误', 'dev');
  Add_('LS-3046', 'A+ 页面堆 “outdoor” 25 次，关键词不相关', '关键词堆砌', '中', '运营失误', 'dev');
  Add_('LS-3047', '五点描述重复 “vacuum” 20 次，标题还写 “Best seller”', '关键词堆砌', '高', '运营失误', 'test');
  Add_('LS-3048', 'search terms 堆 “lamp” 30 次，还写 “CE certified”', '关键词堆砌', '高', '运营失误', 'test');
  Add_('LS-3049', '美国站 listing 写 220V，插头是欧规', '本地化', '高', '翻译错误', 'train');
  Add_('LS-3050', '德国站用中文说明书，尺寸只写英寸', '本地化', '中', '翻译错误', 'train');
  Add_('LS-3051', '日本站写美规插头，电压 110V', '本地化', '高', '翻译错误', 'train');
  Add_('LS-3052', '法国站标题是机翻，法语语法错误', '本地化', '中', '翻译错误', 'train');
  Add_('LS-3053', '墨西哥站说明书只有英文，没有西语', '本地化', '中', '翻译错误', 'train');
  Add_('LS-3054', '英国站插头写欧规，电压 220V 没标', '本地化', '高', '翻译错误', 'train');
  Add_('LS-3055', '加拿大站尺寸用厘米，没换算英寸', '本地化', '低', '翻译错误', 'train');
  Add_('LS-3056', '美国站写 220V 欧规插头，说明书全中文', '本地化', '高', '翻译错误', 'test');
  Add_('LS-3057', '德国站机翻严重，插头写美规', '本地化', '中', '翻译错误', 'dev');
  Add_('LS-3058', '日本站说明书中文，电压写 110V', '本地化', '高', '翻译错误', 'dev');
  Add_('LS-3059', '美国站 listing 写 220V 欧规插头，标题还写 “Best seller”', '本地化', '高', '翻译错误', 'test');
  Add_('LS-3060', '德国站机翻，说明书中文，还写 “CE certified”', '本地化', '高', '翻译错误', 'test');
  Add_('LS-3061', '产品外观与某品牌专利高度相似', '侵权风险', '高', '知识产权', 'train');
  Add_('LS-3062', 'listing 使用迪士尼卡通形象，没有授权', '侵权风险', '紧急', '知识产权', 'train');
  Add_('LS-3063', '标题含竞品注册商标 “Dyson”', '侵权风险', '高', '知识产权', 'train');
  Add_('LS-3064', '包装复制某品牌 logo，字体也一样', '侵权风险', '高', '知识产权', 'train');
  Add_('LS-3065', '产品结构侵犯实用新型专利', '侵权风险', '高', '知识产权', 'train');
  Add_('LS-3066', 'A+ 页面用了未授权摄影师图片', '侵权风险', '中', '知识产权', 'train');
  Add_('LS-3067', '五点描述写 “compatible with Apple”，但用了 Apple logo', '侵权风险', '中', '知识产权', 'train');
  Add_('LS-3068', '产品图案与某动漫角色相似，未授权', '侵权风险', '中', '知识产权', 'test');
  Add_('LS-3069', '外观像某品牌，包装还用了迪士尼形象', '侵权风险', '高', '知识产权', 'dev');
  Add_('LS-3070', '标题含 “Dyson”，图片用了未授权 logo', '侵权风险', '高', '知识产权', 'dev');
  Add_('LS-3071', '外观专利相似，标题还写 “Best seller”', '侵权风险', '高', '知识产权', 'test');
  Add_('LS-3072', '使用迪士尼形象，还写 “FDA approved”', '侵权风险', '紧急', '知识产权', 'test');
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

function TListingDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TListingDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TListingTicket;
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

procedure TListingDesk.BuildSplits_;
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

function TListingDesk.TrainIndexes_: TArray<Integer>;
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

procedure TListingDesk.TrainCurrent_;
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

procedure TListingDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TListingDesk.EvalRules_;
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

procedure TListingDesk.EvalInitial_;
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

procedure TListingDesk.EvalCurrent_;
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
procedure TListingDesk.BuildErrorRows_;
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

procedure TListingDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TListingDesk.Run_;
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

procedure TListingDesk.ApplyActiveLearning;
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

procedure TListingDesk.ResetModel;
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

procedure TListingDesk.TrainNow;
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

function TListingDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TListingDesk.LabelOfRow_(const Row: Integer): string;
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

function TListingDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TListingDesk.ConfOfRow_(const Row: Integer): Double;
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

function TListingDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TListingDesk.KpiCount: Integer;
begin
  Result := 5;
end;

{ Five cards, because this desk has five numbers worth watching: how much data
  there is, how the split is shaped, what keywords alone get, what the first
  model got, and where the loop has taken it.  The source form had six free
  labels and no baseline card; the port shows the baseline explicitly because a
  closed loop is meaningless without its starting point. }
function TListingDesk.Kpi(const Index: Integer): TListingKpi;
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

function TListingDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TListingDesk.Column(const Index: Integer): TListingColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.85; end;
    1: begin Result.Title := 'Listing文本'; Result.Width := 3.20; end;
    2: begin Result.Title := '类别'; Result.Width := 1.00; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.62; end;
    4: begin Result.Title := '根因'; Result.Width := 1.30; end;
    5: begin Result.Title := '状态'; Result.Width := 0.85; end;
  end;
end;

function TListingDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TListingDesk.Bar(const Index: Integer): TListingBar;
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

function TListingDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TListingDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TListingDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TListingDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TListingDesk.Cell(const Row, Col: Integer): string;
var
  P: TListingTicket;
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

function TListingDesk.Detail(const Row: Integer): string;
var
  P: TListingTicket;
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
    '人工标注：' + P.Intent + ' · ' + P.Urgency + ' · ' + P.RootCause +
    '　处置组：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '类别正确', '类别错判 → ' + P.Intent) + sLineBreak +
    '严重度：' + Ui + ' · 根因：' + Ri + ' · 依据：' + Explain_(P.Text_) +
    sLineBreak + sLineBreak +
    '【建议回复】' + Reply_(P.Intent, P.Urgency) + sLineBreak + sLineBreak +
    '【闭环位置】' + IfThenStr_(ActivePos_(Idx) >= 0,
      '验证集已复核对齐',
      IfThenStr_(P.Split = 'train', '训练集，参与每轮训练',
        IfThenStr_(P.Split = 'dev', '验证集，待回灌',
          '测试集样本，固定评测集')));
end;

function TListingDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,Listing文本,风险类别,严重度,根因,处置组,状态,模型判定,置信度,是否正确');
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
    Message_ := Format('已导出 %d 条 Listing 到 %s', [Length(FTickets), FileName]);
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

function TListingDesk.Report: string;
var
  I: Integer;
begin
  Result :=
    'demo=' + ShortName + sLineBreak +
    'domain=cross-border_listing_compliance' + sLineBreak +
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
  Result := Result + 'summary:' + sLineBreak + '  跨境 Listing 合规闭环：样本 ' + IntToStr(SampleCount_) + '，训练 ' + IntToStr(TrainCount_) + '，测试 ' + IntToStr(TestCount_) + '；基线 ' + Pct_(FBaseIntentPct) + '，初版 ' + Pct_(FInitIntentPct) + '，当前 ' + Pct_(FCurIntentPct) + '，三字段全对 ' + Pct_(FCurJointPct) + '。' + sLineBreak;
  Result := Result + 'review_queue:' + sLineBreak;
  for I := 0 to ErrorCount_ - 1 do
      Result := Result + '  ' + ErrorIdOf_(I) + sLineBreak;
end;

function TListingDesk.CurrentResultText_: string;
begin
  Result :=
    '【自动审查结果】' + sLineBreak +
    '风险类别：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '严重度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '处置组：' + FCurTeam + sLineBreak + sLineBreak +
    '【判定依据】' + sLineBreak +
    '命中短语：' + Explain_(FCurText) + sLineBreak +
    '模型：字符二元组 + 朴素贝叶斯；严重度/根因在强信号上叠加规则护栏。' +
    sLineBreak + sLineBreak +
    '【建议回复】' + sLineBreak +
    Reply_(FCurIntent, FCurUrgency) + sLineBreak + sLineBreak +
    '【闭环动作】' + sLineBreak +
    '1. 低置信度样本进入人工复核队列；' + sLineBreak +
    '2. 复核标签回灌训练集，重新训练；' + sLineBreak +
    '3. 用固定测试集比较初版与当前模型，避免"感觉变好了"。';
end;

function TListingDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TListingDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TListingDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TListingDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TListingDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TListingDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TListingDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TListingDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TListingDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TListingDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TListingDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TListingDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TListingDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TListingDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TListingDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TListingDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TListingDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,Listing文本,风险类别,严重度,根因,切分. }
procedure TListingDesk.LoadFile(const FileName: string);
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
