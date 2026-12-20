{
  _541_LoopCore.pas - after-sales ticket NLP closed loop, Lazarus/FPC port.

  The whole point of this demo is one screen that shows every stage of a text
  pipeline at once: business input -> auto routing -> labelled data -> keyword
  baseline -> trained model -> test metrics -> low confidence review queue ->
  active learning -> retrain -> delta.  Nothing is faked: the classifier is a
  real multinomial naive Bayes over character bigrams, trained in process on
  the 42 built-in training tickets, and every percentage shown on screen is
  measured on the same fixed 18 ticket test split.

  Fidelity notes against the Delphi source (_541_ClosedLoopUnit.pas):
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
}
unit _541_LoopCore;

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
  TLoopTicket = record
    Id: string;
    Text_: string;
    Intent: string;
    Urgency: string;
    RootCause: string;
    Split: string;
    Team: string;
  end;

  TLoopKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TLoopColumn = record
    Title: string;
    Width: Double;
  end;

  TLoopBar = record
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
  TLoopDesk = class
  private
    FTickets: array of TLoopTicket;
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
    function Kpi(const Index: Integer): TLoopKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TLoopColumn;
    function BarCount: Integer;
    function Bar(const Index: Integer): TLoopBar;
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
  INTENT_NAMES: array[0..C_INTENT_COUNT - 1] of string = (
    '退款退货', '物流异常', '商品质量', '价格优惠', '账号支付', '安装使用');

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
  KEY_PHRASES: array[0..19] of string = (
    '退款', '退货', '物流', '快递', '签收', '丢件', '屏幕', '裂', '质量',
    '故障', '价格', '差价', '优惠券', '支付', '扣款', '账号', '验证码',
    '安装', '联网', '尺寸');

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

{ The keyword baseline: first hit wins.  It is intentionally crude - the point of
  the demo is that "退款" appears in logistics, quality and price tickets too. }
function RuleIntent_(const Text_: string): string;
begin
  if ContainsText_(Text_, '退款') or ContainsText_(Text_, '退货') then
      Result := '退款退货'
  else if ContainsText_(Text_, '物流') or ContainsText_(Text_, '快递') or
    ContainsText_(Text_, '签收') or ContainsText_(Text_, '包裹') then
      Result := '物流异常'
  else if ContainsText_(Text_, '质量') or ContainsText_(Text_, '坏') or
    ContainsText_(Text_, '裂') or ContainsText_(Text_, '故障') then
      Result := '商品质量'
  else if ContainsText_(Text_, '价格') or ContainsText_(Text_, '差价') or
    ContainsText_(Text_, '优惠券') then
      Result := '价格优惠'
  else if ContainsText_(Text_, '支付') or ContainsText_(Text_, '扣款') or
    ContainsText_(Text_, '账号') or ContainsText_(Text_, '验证码') then
      Result := '账号支付'
  else if ContainsText_(Text_, '安装') or ContainsText_(Text_, '联网') or
    ContainsText_(Text_, '说明书') then
      Result := '安装使用'
  else
      Result := '退款退货';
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

function RuleRoot_(const Text_: string): string;
begin
  if ContainsText_(Text_, '物流') or ContainsText_(Text_, '快递') or
    ContainsText_(Text_, '签收') or ContainsText_(Text_, '丢件') then
      Result := '物流延误'
  else if ContainsText_(Text_, '瑕疵') or ContainsText_(Text_, '坏') or
    ContainsText_(Text_, '裂') or ContainsText_(Text_, '故障') or
    ContainsText_(Text_, '质量') then
      Result := '商品瑕疵'
  else if ContainsText_(Text_, '安装') or ContainsText_(Text_, '尺寸') or
    ContainsText_(Text_, '联网') then
      Result := '安装环境'
  else if ContainsText_(Text_, '优惠券') or ContainsText_(Text_, '价格') or
    ContainsText_(Text_, '规则') then
      Result := '系统规则'
  else if ContainsText_(Text_, '客服') or ContainsText_(Text_, '态度') then
      Result := '服务态度'
  else
      Result := '客户误操作';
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

function GuardRoot_(const Text_: string; out Found: Boolean): string;
begin
  Found := True;
  if ContainsText_(Text_, '物流') or ContainsText_(Text_, '快递') or
    ContainsText_(Text_, '签收') or ContainsText_(Text_, '丢件') or
    ContainsText_(Text_, '包裹') then
      Result := '物流延误'
  else if ContainsText_(Text_, '瑕疵') or ContainsText_(Text_, '裂') or
    ContainsText_(Text_, '故障') or ContainsText_(Text_, '质量') or
    ContainsText_(Text_, '坏') then
      Result := '商品瑕疵'
  else if ContainsText_(Text_, '安装') or ContainsText_(Text_, '尺寸') or
    ContainsText_(Text_, '联网') then
      Result := '安装环境'
  else if ContainsText_(Text_, '优惠券') or ContainsText_(Text_, '价格') or
    ContainsText_(Text_, '规则') then
      Result := '系统规则'
  else if ContainsText_(Text_, '客服') or ContainsText_(Text_, '态度') then
      Result := '服务态度'
  else
    begin
      Found := False;
      Result := '';
    end;
end;

function TeamFor_(const Intent: string): string;
begin
  if Intent = '退款退货' then
      Result := '退款组'
  else if Intent = '物流异常' then
      Result := '物流组'
  else if Intent = '商品质量' then
      Result := '质量组'
  else if Intent = '价格优惠' then
      Result := '营销组'
  else if Intent = '账号支付' then
      Result := '账号安全组'
  else if Intent = '安装使用' then
      Result := '安装支持组'
  else
      Result := '一线客服';
end;

function Reply_(const Intent, Urgency: string): string;
begin
  if Intent = '退款退货' then
      Result := '已受理退货退款，先核对订单、凭证和金额，24 小时内给处理方案。'
  else if Intent = '物流异常' then
      Result := '已转物流组核查轨迹和网点，2 小时内反馈包裹位置。'
  else if Intent = '商品质量' then
      Result := '已转质量组，请保留包装并上传瑕疵照片，必要时安排检测。'
  else if Intent = '价格优惠' then
      Result := '已转营销/价格组核对活动规则和差价，今天内答复。'
  else if Intent = '账号支付' then
      Result := '已转账号安全组，先冻结风险交易并核对扣款流水。'
  else if Intent = '安装使用' then
      Result := '已转安装支持，先远程指导；环境不匹配则安排上门复核。'
  else
      Result := '已转一线客服复核，稍后回复。';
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

{ ----------------------------------------------------------------- TLoopDesk }

constructor TLoopDesk.Create;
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

destructor TLoopDesk.Destroy;
begin
  ClearModels_;
  inherited Destroy;
end;

procedure TLoopDesk.ClearModels_;
begin
  FreeAndNil(FIntentModel);
  FreeAndNil(FUrgencyModel);
  FreeAndNil(FRootModel);
end;

procedure TLoopDesk.Add_(const AId, AText, AIntent, AUrgency, ARoot, ASplit: string);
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

function TLoopDesk.Title: string;
begin
  Result := '售后工单 NLP 自动化闭环台';
end;

function TLoopDesk.Headline: string;
begin
  Result := '规则基线 → 初版模型 → 主动回灌 → 重训，一条工单走完整个闭环';
end;

function TLoopDesk.Footnote: string;
begin
  Result := '训练集 42 条、验证集 12 条、测试集 18 条固定不变；' +
    '界面上的每个百分点都来自同一次测试集评估。';
end;

function TLoopDesk.ShortName: string;
begin
  Result := 'ClosedLoop';
end;

function TLoopDesk.FileFilter: string;
begin
  Result := 'Ticket CSV|*.csv|All files|*.*';
end;

function TLoopDesk.InputSample: string;
begin
  Result := '包裹没收到，商家让我点退款，今天必须处理';
end;

function TLoopDesk.InfoText_: string;
begin
  Result := '在下方输入任意一句客户诉求，点「分析这句」即可看到意图、紧急度、' +
    '根因、责任组四个判定，以及命中的强关键词。' + sLineBreak +
    '「运行闭环」会重训模型并完成一次验证集人工复核回灌；' +
    '「只看错判」把测试集里三字段有偏差的样本单独筛出来。';
end;

function TLoopDesk.Ready_: Boolean;
begin
  Result := FReady;
end;

function TLoopDesk.Error_: string;
begin
  Result := FError_;
end;

function TLoopDesk.DataFile_: string;
begin
  Result := FDataFile;
end;

{ ---- rules: kept 1:1 with the Delphi source so the baseline number matches ---- }

function TLoopDesk.Classify_(const T: string; out AConf: Double;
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

procedure TLoopDesk.ProcessInput(const Text_: string);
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

procedure TLoopDesk.SetDefaultInput_;
begin
  ProcessInput('包裹没收到，商家让我点退款，今天必须处理');
end;

procedure TLoopDesk.LoadDefault;
begin
  SetLength(FTickets, 0);
  FDataFile := '';
  FError_ := '';
  FQuick := '';
  FFilterText := '';
  FLogText := '';
  FActiveApplied := False;
  FActiveIdx := nil;

  { 72 labelled tickets: six intents, twelve each, seven train / two dev /
    three test per intent.  The test rows are deliberately adversarial - most
    of them mention 退款 even when the real intent is logistics, quality or
    price - which is why the keyword baseline collapses on this split. }

  Add_('CS-1001', '订单 A1001 商品不合适，想申请退货退款', '退款退货', '中', '客户误操作', 'train');
  Add_('CS-1002', '收到货和描述不一样，要求退款', '退款退货', '高', '商品瑕疵', 'train');
  Add_('CS-1003', '退货寄回三天了，退款还没到账', '退款退货', '高', '系统规则', 'train');
  Add_('CS-1004', '买重复了，想取消订单并退款', '退款退货', '低', '客户误操作', 'train');
  Add_('CS-1005', '商品有瑕疵，申请退货退款', '退款退货', '高', '商品瑕疵', 'train');
  Add_('CS-1006', '尺码不对，想退货换货', '退款退货', '中', '客户误操作', 'train');
  Add_('CS-1007', '退款金额少了，实际付了运费', '退款退货', '高', '系统规则', 'train');
  Add_('CS-1008', '申请退款后一直待审核', '退款退货', '中', '系统规则', 'test');
  Add_('CS-1009', '物流显示签收但没收到，我要求退款', '退款退货', '高', '物流延误', 'dev');
  Add_('CS-1010', '客服说物流丢件，让我直接申请退款', '退款退货', '中', '物流延误', 'dev');
  Add_('CS-1011', '包裹没收到，商家让我点退款，今天必须处理', '退款退货', '紧急', '物流延误', 'test');
  Add_('CS-1012', '物流一直不动，我直接申请退款', '退款退货', '高', '物流延误', 'test');
  Add_('CS-1013', '快递 A2001 三天没有物流更新', '物流异常', '中', '物流延误', 'train');
  Add_('CS-1014', '物流显示派送中，但一直没送到', '物流异常', '高', '物流延误', 'train');
  Add_('CS-1015', '包裹被退回到站点，没人通知我', '物流异常', '中', '物流延误', 'train');
  Add_('CS-1016', '快递员把件放错驿站', '物流异常', '低', '物流延误', 'train');
  Add_('CS-1017', '签收人不是本人，包裹丢了', '物流异常', '紧急', '物流延误', 'train');
  Add_('CS-1018', '物流中转滞留，客服说还要等', '物流异常', '高', '物流延误', 'train');
  Add_('CS-1019', '同城快递走了五天', '物流异常', '中', '物流延误', 'train');
  Add_('CS-1020', '快递电话打不通，包裹卡在网点', '物流异常', '高', '服务态度', 'test');
  Add_('CS-1021', '商家已经退款，但快递还是没送到', '物流异常', '中', '物流延误', 'dev');
  Add_('CS-1022', '我申请退款是因为物流太慢，主要是快递丢件', '物流异常', '高', '物流延误', 'dev');
  Add_('CS-1023', '退款到账了，包裹还是没收到，物流一直没更新', '物流异常', '高', '物流延误', 'test');
  Add_('CS-1024', '快递丢件后商家退款，但物流状态仍未处理', '物流异常', '紧急', '物流延误', 'test');
  Add_('CS-1025', '手机屏幕有划痕，刚拆封就这样', '商品质量', '高', '商品瑕疵', 'train');
  Add_('CS-1026', '衣服洗一次就掉色', '商品质量', '中', '商品瑕疵', 'train');
  Add_('CS-1027', '电器用了两天就故障', '商品质量', '高', '商品瑕疵', 'train');
  Add_('CS-1028', '外壳开裂，怀疑运输损坏', '商品质量', '高', '商品瑕疵', 'train');
  Add_('CS-1029', '食品包装漏气，已经不能吃了', '商品质量', '紧急', '商品瑕疵', 'train');
  Add_('CS-1030', '鞋子开胶，质量太差', '商品质量', '中', '商品瑕疵', 'train');
  Add_('CS-1031', '收到的是翻新机，序列号对不上', '商品质量', '高', '商品瑕疵', 'train');
  Add_('CS-1032', '商品有异味，不敢使用', '商品质量', '中', '商品瑕疵', 'test');
  Add_('CS-1033', '退款已经到账，但屏幕裂纹是质量问题', '商品质量', '中', '商品瑕疵', 'dev');
  Add_('CS-1034', '客服让我退款，可外壳开裂明显是质量', '商品质量', '高', '商品瑕疵', 'dev');
  Add_('CS-1035', '退款收到了，但手机屏幕裂了，我要质量检测', '商品质量', '高', '商品瑕疵', 'test');
  Add_('CS-1036', '虽然退款了，商品故障还是质量问题，需要换新', '商品质量', '紧急', '商品瑕疵', 'test');
  Add_('CS-1037', '下单时优惠券没用上，多付了20元', '价格优惠', '中', '系统规则', 'train');
  Add_('CS-1038', '页面价和结算价不一致', '价格优惠', '高', '系统规则', 'train');
  Add_('CS-1039', '活动价刚买完就恢复原价，想退差价', '价格优惠', '中', '系统规则', 'train');
  Add_('CS-1040', '满减门槛显示错误', '价格优惠', '低', '系统规则', 'train');
  Add_('CS-1041', '会员价没有生效', '价格优惠', '中', '系统规则', 'train');
  Add_('CS-1042', '直播间承诺的赠品没发', '价格优惠', '中', '服务态度', 'train');
  Add_('CS-1043', '优惠券过期前无法使用', '价格优惠', '高', '系统规则', 'train');
  Add_('CS-1044', '价格标签和实际扣款差很多', '价格优惠', '紧急', '系统规则', 'test');
  Add_('CS-1045', '下单后价格降了，我想退差价，不是退货', '价格优惠', '中', '系统规则', 'dev');
  Add_('CS-1046', '退款到账了，但优惠券还是没用上', '价格优惠', '高', '系统规则', 'dev');
  Add_('CS-1047', '商品退款了，可价格保护差价还没退', '价格优惠', '高', '系统规则', 'test');
  Add_('CS-1048', '我要退的是降价差价，不是商品退款', '价格优惠', '中', '系统规则', 'test');
  Add_('CS-1049', '账号登录不上，验证码收不到', '账号支付', '高', '系统规则', 'train');
  Add_('CS-1050', '支付失败但是银行卡已经扣款', '账号支付', '紧急', '系统规则', 'train');
  Add_('CS-1051', '账号被异地登录，担心被盗', '账号支付', '紧急', '系统规则', 'train');
  Add_('CS-1052', '支付页面一直转圈，重复扣款两次', '账号支付', '紧急', '系统规则', 'train');
  Add_('CS-1053', '手机号换了，账号解绑不了', '账号支付', '中', '客户误操作', 'train');
  Add_('CS-1054', '实名认证一直失败', '账号支付', '中', '系统规则', 'train');
  Add_('CS-1055', '优惠券绑定账号失败', '账号支付', '低', '系统规则', 'train');
  Add_('CS-1056', '支付时提示风险拦截', '账号支付', '高', '系统规则', 'test');
  Add_('CS-1057', '支付失败被扣款，我申请退款', '账号支付', '紧急', '系统规则', 'dev');
  Add_('CS-1058', '账号登录异常，退款也查不到', '账号支付', '高', '系统规则', 'dev');
  Add_('CS-1059', '扣款成功但订单支付失败，退款也没到', '账号支付', '紧急', '系统规则', 'test');
  Add_('CS-1060', '账号被盗刷，申请退款并冻结账号', '账号支付', '紧急', '系统规则', 'test');
  Add_('CS-1061', '洗衣机不会安装，说明书看不懂', '安装使用', '中', '安装环境', 'train');
  Add_('CS-1062', '空调安装后不制冷', '安装使用', '高', '安装环境', 'train');
  Add_('CS-1063', '路由器连不上网，设置步骤太复杂', '安装使用', '中', '安装环境', 'train');
  Add_('CS-1064', '家具尺寸进不了电梯', '安装使用', '高', '安装环境', 'train');
  Add_('CS-1065', '安装师傅迟到，还没装完', '安装使用', '中', '服务态度', 'train');
  Add_('CS-1066', '净水器接口不匹配', '安装使用', '高', '安装环境', 'train');
  Add_('CS-1067', '智能门锁配网失败', '安装使用', '中', '安装环境', 'train');
  Add_('CS-1068', '洗碗机没有预留插座', '安装使用', '低', '安装环境', 'test');
  Add_('CS-1069', '安装后无法联网，我申请退货', '安装使用', '高', '安装环境', 'dev');
  Add_('CS-1070', '退货原因是安装环境不匹配，不是质量问题', '安装使用', '中', '安装环境', 'dev');
  Add_('CS-1071', '退款申请了，但路由器安装后还是连不上', '安装使用', '高', '安装环境', 'test');
  Add_('CS-1072', '商品退货了，安装尺寸不匹配，需要重新选型', '安装使用', '中', '安装环境', 'test');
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

function TLoopDesk.SetQuick_(const Quick: string): Integer;
begin
  FQuick := Quick;
  ApplyFilter_;
  Result := RowCount;
end;

procedure TLoopDesk.ApplyFilter_;
var
  I, N: Integer;
  Tokens: TStringList;
  Hay: string;
  Hit: Boolean;
  K: Integer;
  P: TLoopTicket;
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
            Hit := (P.Split <> 'train') and (P.Split <> 'dev') and RowIsWrong_(I);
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

procedure TLoopDesk.BuildSplits_;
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

function TLoopDesk.TrainIndexes_: TArray<Integer>;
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

procedure TLoopDesk.TrainCurrent_;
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

procedure TLoopDesk.TrainBase_;
begin
  ClearModels_;
  FIntentModel := TNBModel.Create;
  FUrgencyModel := TNBModel.Create;
  FRootModel := TNBModel.Create;
  TrainCurrent_;
  EvalInitial_;
  EvalCurrent_;
end;

procedure TLoopDesk.EvalRules_;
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

procedure TLoopDesk.EvalInitial_;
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

procedure TLoopDesk.EvalCurrent_;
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
procedure TLoopDesk.BuildErrorRows_;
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

procedure TLoopDesk.AppendLog_(const Line: string);
begin
  if FLogText <> '' then
      FLogText := FLogText + sLineBreak;
  FLogText := FLogText + '· ' + Line;
end;

procedure TLoopDesk.Run_;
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

procedure TLoopDesk.ApplyActiveLearning;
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

procedure TLoopDesk.ResetModel;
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

procedure TLoopDesk.TrainNow;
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

function TLoopDesk.ActivePos_(const TicketIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FActiveIdx) do
      if FActiveIdx[I] = TicketIndex then
          Exit(I);
end;

function TLoopDesk.LabelOfRow_(const Row: Integer): string;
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

function TLoopDesk.PredictOfRow_(const Row: Integer): string;
var
  Conf: Double;
  U, R, T: string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  Result := Classify_(FTickets[Row].Text_, Conf, U, R, T);
end;

function TLoopDesk.ConfOfRow_(const Row: Integer): Double;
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

function TLoopDesk.RowIsWrong_(const Row: Integer): Boolean;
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

function TLoopDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TLoopDesk.Kpi(const Index: Integer): TLoopKpi;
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
        Result.Detail := '关键词首匹配';
      end;
    2:
      begin
        Result.Caption := '初版模型';
        Result.Value := Pct_(FInitIntentPct);
        Result.Detail := '只有 42 条训练样本';
      end;
    3:
      begin
        Result.Caption := '当前模型';
        Result.Value := Pct_(FCurIntentPct);
        Result.Detail := 'Δ' + IntToStr(Round(FCurIntentPct - FInitIntentPct)) +
          ' 点 · 三字段 ' + Pct_(FCurJointPct);
      end;
  end;
end;

function TLoopDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TLoopDesk.Column(const Index: Integer): TLoopColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.75; end;
    1: begin Result.Title := '工单文本'; Result.Width := 3.40; end;
    2: begin Result.Title := '意图'; Result.Width := 0.95; end;
    3: begin Result.Title := '紧急'; Result.Width := 0.55; end;
    4: begin Result.Title := '根因'; Result.Width := 1.05; end;
    5: begin Result.Title := '切分'; Result.Width := 0.80; end;
  end;
end;

function TLoopDesk.BarCount: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TLoopDesk.Bar(const Index: Integer): TLoopBar;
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

function TLoopDesk.ItemNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= C_INTENT_COUNT) then
      Result := ''
  else
      Result := INTENT_NAMES[Index];
end;

function TLoopDesk.ItemTotal_: Integer;
begin
  Result := C_INTENT_COUNT;
end;

function TLoopDesk.RowCount: Integer;
begin
  Result := Length(FVisible);
end;

function TLoopDesk.TotalCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TLoopDesk.Cell(const Row, Col: Integer): string;
var
  P: TLoopTicket;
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

function TLoopDesk.Detail(const Row: Integer): string;
var
  P: TLoopTicket;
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
    '责任组：' + P.Team + sLineBreak + sLineBreak +
    '【模型判定】' + Ti + '（置信度 ' + Pct_(Conf * 100) + '）· ' +
    IfThenStr_(Ti = P.Intent, '意图正确', '意图错判 → ' + P.Intent) + sLineBreak +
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

function TLoopDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    L.Add('编号,工单文本,意图,紧急,根因,责任组,切分,模型判定,置信度,是否正确');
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

function TLoopDesk.Report: string;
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

function TLoopDesk.CurrentResultText_: string;
begin
  Result :=
    '【自动分诊结果】' + sLineBreak +
    '意图：' + FCurIntent + '    置信度：' + Pct_(FCurConfidence * 100) + sLineBreak +
    '紧急度：' + FCurUrgency + sLineBreak +
    '根因：' + FCurRoot + sLineBreak +
    '责任组：' + FCurTeam + sLineBreak + sLineBreak +
    '【判定依据】' + sLineBreak +
    '命中短语：' + Explain_(FCurText) + sLineBreak +
    '模型：字符二元组 + 朴素贝叶斯；紧急度/根因在强信号上叠加规则护栏。' +
    sLineBreak + sLineBreak +
    '【闭环动作】' + sLineBreak +
    '1. 低置信度样本进入人工复核队列；' + sLineBreak +
    '2. 复核标签回灌训练集并重新训练；' + sLineBreak +
    '3. 用固定测试集比较初版与当前模型，避免“感觉变好了”。';
end;

function TLoopDesk.RuleTextOf_(const Row: Integer): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FVisible)) then
      Exit;
  Result := RuleIntent_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleUrgency_(FTickets[FVisible[Row]].Text_) + ' / ' +
    RuleRoot_(FTickets[FVisible[Row]].Text_);
end;

function TLoopDesk.IdOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row > High(FVisible)) then
      Result := ''
  else
      Result := FTickets[FVisible[Row]].Id;
end;

function TLoopDesk.RowOfId_(const AId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FVisible) do
      if FTickets[FVisible[I]].Id = AId then
          Exit(I);
end;

function TLoopDesk.SampleCount_: Integer;
begin
  Result := Length(FTickets);
end;

function TLoopDesk.TrainCount_: Integer;
begin
  Result := Length(FTrainIdx) + Length(FActiveIdx);
end;

function TLoopDesk.DevCount_: Integer;
begin
  Result := Length(FDevIdx);
end;

function TLoopDesk.TestCount_: Integer;
begin
  Result := Length(FTestIdx);
end;

function TLoopDesk.ActiveCount_: Integer;
begin
  Result := Length(FActiveIdx);
end;

function TLoopDesk.BaselinePct_: Double;
begin
  Result := FBaseIntentPct;
end;

function TLoopDesk.InitialPct_: Double;
begin
  Result := FInitIntentPct;
end;

function TLoopDesk.CurrentPct_: Double;
begin
  Result := FCurIntentPct;
end;

function TLoopDesk.CurrentJointPct_: Double;
begin
  Result := FCurJointPct;
end;

function TLoopDesk.DeltaPct_: Double;
begin
  Result := FCurIntentPct - FInitIntentPct;
end;

function TLoopDesk.ErrorCount_: Integer;
begin
  Result := Length(FErrorRows);
end;

function TLoopDesk.ErrorIdOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FErrorRows)) then
      Result := ''
  else
      Result := FTickets[FTestIdx[FErrorRows[Index]]].Id + ' ' +
        PredictOfRow_(FTestIdx[FErrorRows[Index]]) + '→' +
        FTickets[FTestIdx[FErrorRows[Index]]].Intent;
end;

function TLoopDesk.MissCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FTestIdx) do
      if PredictOfRow_(FTestIdx[I]) <> FTickets[FTestIdx[I]].Intent then
          Inc(Result);
end;

function TLoopDesk.TrainingLog_: string;
begin
  Result := FLogText;
end;

{ Load a CSV with the header 编号,工单文本,意图,紧急,根因,切分. }
procedure TLoopDesk.LoadFile(const FileName: string);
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
