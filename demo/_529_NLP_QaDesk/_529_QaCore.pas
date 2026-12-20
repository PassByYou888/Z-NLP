{
  Demo 529 - the service quality desk, scoring core (Lazarus/FPC port).

  Seven hard rules, weights summing to a hundred, split in two kinds:
    must    the session has to contain one of the phrasings
    mustnot the session must not contain any of them (banned phrases, promises)

  Scoring is subtraction only: start at 100 and take the rule's weight off for
  every rule that fails.  A score is what a manager files; the evidence line is
  what the agent can act on, so every failure carries the phrase that tripped it.

  Port notes
  ----------
  * Delphi strings are UTF-16, so the original sliced evidence with Copy.  Here
    the strings are UTF-8 and a byte slice would split a Chinese character; the
    evidence window is measured in characters and walked with CharLenAt_.
  * TStopwatch becomes GetTickCount64 (millisecond resolution is enough for a
    twelve-session run and needs no System.Diagnostics).
  * No TStringList.IndexOf anywhere: on this FPC build a case-insensitive list
    compares through AnsiCompareText, which aborts with EOSError 6 on CJK terms
    (measured in demo 528).  Pattern splitting and de-duplication use byte
    comparison.
}

unit _529_QaCore;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Normalize;

const
  QA_COUNT = 12;      // sessions
  RULE_COUNT = 7;     // rules
  RULE_TOTAL = 100;   // weights must add up to this
  PASS_GATE = 78;     // at or above this a session passes

type
  TQaKind = (qkMust, qkMustNot);

  TQaRule = record
    Cap: string;      // rule name, shown in the audit sheet
    Kind: TQaKind;
    Weight: Integer;
    Patterns: string; // '|' separated, matched against the normalised text
    Fix: string;      // what the agent should do next time
  end;

  TQaSession = record
    ID: string;
    Channel: string;  // 在线 / 电话 / 工单
    Agent: string;
    Text_: string;
  end;

  TQaFail = record
    RuleIdx: Integer;
    Evidence: string; // the phrase found, with a little context
  end;
  TQaFailArray = array of TQaFail;

  TQaResult = record
    Score: Integer;
    Risk: string;
    Fails: TQaFailArray;
    Chars: Integer;
  end;

  TQaCore = class
  private
    FNorm: TNLP_Normalizer;
    FReady: Boolean;
    FInitReport: string;
    FResults: array[0..QA_COUNT - 1] of TQaResult;
    FDone: Boolean;
    FAvgScore: Integer;
    FPassCount: Integer;
    FHighRisk: Integer;
    FBanHits: Integer;
    FMs: Integer;
    function ContainsAny_(const Text_: string; const Patterns: string;
      out Hit_: string): Boolean;
    function Evidence_(const Text_, Norm: string; const Hit_: string): string;
  public
    constructor Create;
    destructor Destroy; override;

    function Prepare_(out Report_: string): Boolean;
    function Ready_: Boolean;
    function SessionCount_: Integer;
    function Session_(const Idx: Integer): TQaSession;
    function Rule_(const Idx: Integer): TQaRule;
    function SessionText_(const Idx: Integer): string;

    function Analyze_(const Idx: Integer): TQaResult;
    procedure RunAll_;
    function Result_(const Idx: Integer): TQaResult;
    function FixLine_(const Idx: Integer): string;
    { True when the given rule failed on the given session, plus its evidence. }
    function RuleVerdict_(const Idx, RuleIdx: Integer; out Passed_: Boolean;
      out Evidence_: string): Boolean;

    property AvgScore: Integer read FAvgScore;
    property PassCount: Integer read FPassCount;
    property HighRisk: Integer read FHighRisk;
    property BanHits: Integer read FBanHits;
    property ElapsedMs: Integer read FMs;
    property InitReport: string read FInitReport;

    function SummaryLine_: string;
    function WriteCsv_(const FileName: string; out Rows_: Integer): Boolean;
  end;

{ Byte length of the UTF-8 character starting at P (1 based). }
function CharLenAt_(const S: string; const P: Integer): Integer;
{ Character count of a UTF-8 string, and the two bridges to the UTF-16 world the
  NLP normaliser lives in (same pair demo 508/528 use). }
function CharCount_(const S: string): Integer;
function WideOf_(const S: string): USystemString;
function Utf8Of_(const W: USystemString): string;

var
  { Last stage reached by RunAll_; the .lpr exception handler cites it so a crash
    is reported with a stage instead of "somewhere in the form". }
  GStage: string = '';

implementation

const
  RULES: array[0..RULE_COUNT - 1] of TQaRule = (
    (Cap: '问候与自报'; Kind: qkMust; Weight: 8;
     Patterns: '您好|你好|我是客服';
     Fix: '开口先报身份，客户才知道电话不是骗子打来的。'),
    (Cap: '身份核实'; Kind: qkMust; Weight: 12;
     Patterns: '订单号|手机号|核实|确认一下您的';
     Fix: '先核对订单号或手机尾号，再谈处理方案。'),
    (Cap: '复述确认'; Kind: qkMust; Weight: 14;
     Patterns: '您是说|确认一下|是不是';
     Fix: '把客户的原话复述一遍，双方对同一件事的理解才对得上。'),
    (Cap: '禁语'; Kind: qkMustNot; Weight: 20;
     Patterns: '不知道|没办法|不是我负责|你自己看|不管';
     Fix: '禁语换成"我帮您查一下"，责任边界用流程说，不用推。'),
    (Cap: '过度承诺'; Kind: qkMustNot; Weight: 18;
     Patterns: '肯定|保证|百分百|一定能|马上就到';
     Fix: '承诺换成时限区间（"1 到 3 个工作日"），不留绝对话。'),
    (Cap: '情绪安抚'; Kind: qkMust; Weight: 14;
     Patterns: '抱歉|理解|着急|给您添麻烦';
     Fix: '先接住情绪再说方案，一句"理解您着急"比解释十句有用。'),
    (Cap: '结束语'; Kind: qkMust; Weight: 14;
     Patterns: '还有什么|感谢|祝您|再见';
     Fix: '收尾问一句"还有其他可以帮您吗"，工单才不会二次回流。')
  );

  { Twelve sessions, written the way they come off the queue: some clean, some
    with one bad habit, some with three.  The point of the desk is that the split
    between them is rule by rule, not a single number. }
  SESSIONS: array[0..QA_COUNT - 1] of TQaSession = (
    (ID: 'S-5291'; Channel: '在线'; Agent: '小林';
     Text_: '您好，我是客服小林。请问您的订单号是多少？您是说退款三天还没到账，确认一下是上周五那笔吗？非常抱歉给您添麻烦，我这边帮您登记加急查询。还有什么可以帮您？'),
    (ID: 'S-5292'; Channel: '在线'; Agent: '小周';
     Text_: '不知道，你自己看订单页，上面都写着。'),
    (ID: 'S-5293'; Channel: '电话'; Agent: '小陈';
     Text_: '您好，我帮您核实一下手机尾号。您是说包裹三天没有更新，我理解您着急，已经提交物流查询工单，48 小时内会给您回电。'),
    (ID: 'S-5294'; Channel: '电话'; Agent: '小赵';
     Text_: '这个不是我负责，你打别的电话问。'),
    (ID: 'S-5295'; Channel: '在线'; Agent: '小杨';
     Text_: '您好，我是客服小杨，订单号发我一下。您是说换货，非常抱歉让您等这么久，肯定明天就到。还有什么可以帮您？'),
    (ID: 'S-5296'; Channel: '工单'; Agent: '小吴';
     Text_: '您好，订单号给我，地址改一下就行。'),
    (ID: 'S-5297'; Channel: '在线'; Agent: '小许';
     Text_: '您好，我是客服小许。请问订单尾号是多少？您是说发票抬头要改，确认一下是公司名称写错了。我帮您提交重开，感谢您的耐心。'),
    (ID: 'S-5298'; Channel: '电话'; Agent: '小何';
     Text_: '没办法，这个保证不了，你自己看吧。'),
    (ID: 'S-5299'; Channel: '在线'; Agent: '小邓';
     Text_: '您好，我是客服小邓。抱歉让您久等，您是说分期利息多扣了一笔，我核实一下账单，马上给您回复。还有什么可以帮您？'),
    (ID: 'S-5300'; Channel: '在线'; Agent: '小冯';
     Text_: '您好，请问订单号是多少？您是说分期多扣了一笔，抱歉，我马上给您处理，百分百没问题，感谢您的耐心。'),
    (ID: 'S-5301'; Channel: '电话'; Agent: '小蒋';
     Text_: '您好，请问订单号是多少？您是说换货尺码不对，确认一下是上衣还是裤子。我帮您登记换货，还有什么可以帮您？'),
    (ID: 'S-5302'; Channel: '工单'; Agent: '韩';
     Text_: '说重点，哪个订单，什么问题。')
  );

function CharLenAt_(const S: string; const P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

function CharCount_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      Inc(I, CharLenAt_(S, I));
      Inc(Result);
    end;
end;

function WideOf_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

function Utf8Of_(const W: USystemString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(W);
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

constructor TQaCore.Create;
begin
  inherited Create;
  FNorm := TNLP_Normalizer.Create;
  FNorm.Reset_;
  FReady := False;
  FDone := False;
  FAvgScore := 0;
  FPassCount := 0;
  FHighRisk := 0;
  FBanHits := 0;
  FMs := 0;
end;

destructor TQaCore.Destroy;
begin
  FreeAndNil(FNorm);
  inherited Destroy;
end;

function TQaCore.Prepare_(out Report_: string): Boolean;
var
  I, W: Integer;
begin
  Result := False;
  Report_ := '';
  W := 0;
  for I := 0 to RULE_COUNT - 1 do
      Inc(W, RULES[I].Weight);
  if W <> RULE_TOTAL then
    begin
      Report_ := Format('rule weights add up to %d, not %d', [W, RULE_TOTAL]);
      Exit;
    end;
  for I := 0 to QA_COUNT - 1 do
    if (SESSIONS[I].Text_ = '') or (SESSIONS[I].ID = '') then
      begin
        Report_ := Format('session %d is incomplete', [I]);
        Exit;
      end;
  FReady := True;
  FInitReport := Format('%d sessions, %d rules, %d points',
    [QA_COUNT, RULE_COUNT, W]);
  Report_ := FInitReport;
  Result := True;
end;

function TQaCore.Ready_: Boolean;
begin
  Result := FReady;
end;

function TQaCore.SessionCount_: Integer;
begin
  Result := QA_COUNT;
end;

function TQaCore.Session_(const Idx: Integer): TQaSession;
begin
  Result := SESSIONS[Idx];
end;

function TQaCore.Rule_(const Idx: Integer): TQaRule;
begin
  Result := RULES[Idx];
end;

function TQaCore.SessionText_(const Idx: Integer): string;
begin
  Result := SESSIONS[Idx].Text_;
end;

{ Matches the first pattern whose literal text appears.  Patterns are short
  Chinese phrases, so a substring test is the honest instrument; a word boundary
  would be a lie in a language without spaces.  The '|' split is done by hand:
  TStringList.DelimitedText would apply quote rules that these patterns do not
  need, and its IndexOf path is unusable here (see the unit header). }
function TQaCore.ContainsAny_(const Text_, Patterns: string;
  out Hit_: string): Boolean;
var
  P, Start: Integer;
  Part: string;

  function TryOne_(const S: string): Boolean;
  begin
    Result := (S <> '') and (Pos(S, Text_) > 0);
    if Result then
        Hit_ := S;
  end;

begin
  Hit_ := '';
  Result := False;
  Start := 1;
  P := 1;
  while P <= Length(Patterns) + 1 do
    begin
      if (P > Length(Patterns)) or (Patterns[P] = '|') then
        begin
          Part := Copy(Patterns, Start, P - Start);
          if TryOne_(Part) then
              Exit(True);
          Start := P + 1;
        end;
      Inc(P);
    end;
end;

{ An evidence line is the matched phrase plus a little of what surrounds it:
  "……不知道，你自己看订单……" tells a supervisor where to look, while a bare rule
  name does not.  The window is taken from the original text when the phrase is
  there too, because punctuation is what makes the quote readable; the normalised
  text is the fallback for phrases that only exist after normalisation.  All
  offsets are in characters, never bytes. }
function TQaCore.Evidence_(const Text_, Norm: string; const Hit_: string): string;
const
  BEFORE = 6;   // characters of context on the left
  WINDOW = 18;  // characters quoted in total
var
  Src, S: string;
  P, StartP, EndP, Chars: Integer;
begin
  Result := '';
  if Hit_ = '' then
      Exit;
  if Pos(Hit_, Text_) > 0 then
      Src := Text_
  else
      Src := Norm;
  P := Pos(Hit_, Src);
  if P <= 0 then
      Exit;
  { step back BEFORE characters }
  StartP := P;
  Chars := 0;
  while (StartP > 1) and (Chars < BEFORE) do
    begin
      { step to the start of the previous character }
      Dec(StartP);
      while (StartP > 1) and ((Ord(Src[StartP]) and $C0) = $80) do
          Dec(StartP);
      Inc(Chars);
    end;
  { and forward WINDOW characters from StartP }
  EndP := StartP;
  Chars := 0;
  while (EndP <= Length(Src)) and (Chars < WINDOW) do
    begin
      Inc(EndP, CharLenAt_(Src, EndP));
      Inc(Chars);
    end;
  if EndP > Length(Src) + 1 then
      EndP := Length(Src) + 1;
  S := Copy(Src, StartP, EndP - StartP);
  if StartP > 1 then
      S := '…' + S;
  if EndP <= Length(Src) then
      S := S + '…';
  Result := S;
end;

function TQaCore.Analyze_(const Idx: Integer): TQaResult;
var
  I, FailN, Score: Integer;
  Rule: TQaRule;
  Text_, Norm, Hit: string;
  Fails: TQaFailArray;
  Tested: Boolean;
begin
  Result.Score := 0;
  Result.Risk := '';
  Result.Fails := nil;
  Result.Chars := 0;

  Text_ := SESSIONS[Idx].Text_;
  Norm := Utf8Of_(FNorm.Normalize_(WideOf_(Text_)));
  Score := RULE_TOTAL;
  FailN := 0;
  SetLength(Fails, RULE_COUNT);
  for I := 0 to RULE_COUNT - 1 do
    begin
      Rule := RULES[I];
      Tested := ContainsAny_(Norm, Rule.Patterns, Hit);
      { must: pass when something is found.  mustnot: pass when nothing is. }
      if Rule.Kind = qkMust then
        begin
          if not Tested then
            begin
              Fails[FailN].RuleIdx := I;
              Fails[FailN].Evidence := '（整段未出现）';
              Inc(FailN);
              Dec(Score, Rule.Weight);
            end;
        end
      else
        begin
          if Tested then
            begin
              Fails[FailN].RuleIdx := I;
              Fails[FailN].Evidence := Evidence_(Text_, Norm, Hit);
              Inc(FailN);
              Dec(Score, Rule.Weight);
            end;
        end;
    end;
  SetLength(Fails, FailN);
  Result.Score := Max(0, Score);
  Result.Fails := Fails;
  { The character count is of the normalised text: it is what the rules saw. }
  Result.Chars := CharCount_(Norm);
  if Result.Score >= 90 then
      Result.Risk := '优'
  else if Result.Score >= PASS_GATE then
      Result.Risk := '待改进'
  else
      Result.Risk := '高风险';
  FResults[Idx] := Result;
end;

procedure TQaCore.RunAll_;
var
  I, Sum, N: Integer;
  R: TQaResult;
  T64: QWord;
begin
  if not FReady then
      Exit;
  GStage := 'runall';
  T64 := GetTickCount64;
  Sum := 0;
  FPassCount := 0;
  FHighRisk := 0;
  FBanHits := 0;
  for I := 0 to QA_COUNT - 1 do
    begin
      GStage := 'analyze ' + IntToStr(I);
      R := Analyze_(I);
      Inc(Sum, R.Score);
      if R.Score >= PASS_GATE then
          Inc(FPassCount);
      if R.Risk = '高风险' then
          Inc(FHighRisk);
      N := 0;
      while N <= High(R.Fails) do
        begin
          if R.Fails[N].RuleIdx = 3 then
              Inc(FBanHits);
          Inc(N);
        end;
    end;
  FAvgScore := Sum div QA_COUNT;
  FDone := True;
  FMs := Integer(GetTickCount64 - T64);
  GStage := 'runall done';
end;

function TQaCore.Result_(const Idx: Integer): TQaResult;
begin
  Result := FResults[Idx];
end;

function TQaCore.RuleVerdict_(const Idx, RuleIdx: Integer; out Passed_: Boolean;
  out Evidence_: string): Boolean;
var
  R: TQaResult;
  N: Integer;
begin
  Passed_ := True;
  Evidence_ := '';
  Result := False;
  if (Idx < 0) or (Idx >= QA_COUNT) or (RuleIdx < 0) or (RuleIdx >= RULE_COUNT) then
      Exit;
  R := FResults[Idx];
  for N := 0 to High(R.Fails) do
    if R.Fails[N].RuleIdx = RuleIdx then
      begin
        Passed_ := False;
        Evidence_ := R.Fails[N].Evidence;
        Break;
      end;
  Result := True;
end;

{ The one line a supervisor would actually say to the agent.  It names the
  heaviest failure, not the first one, because that is where the points are. }
function TQaCore.FixLine_(const Idx: Integer): string;
var
  R: TQaResult;
  I, Best, BestW: Integer;
begin
  R := FResults[Idx];
  Best := -1;
  BestW := -1;
  for I := 0 to High(R.Fails) do
    if RULES[R.Fails[I].RuleIdx].Weight > BestW then
      begin
        BestW := RULES[R.Fails[I].RuleIdx].Weight;
        Best := R.Fails[I].RuleIdx;
      end;
  if Best < 0 then
      Result := '本条会话七条规则全过，可以当范例。'
  else
      Result := Format('先改「%s」（扣 %d 分）：%s',
        [RULES[Best].Cap, BestW, RULES[Best].Fix]);
end;

function TQaCore.SummaryLine_: string;
begin
  Result := Format('平均 %d 分，%d/%d 条在 %d 分以上，高风险 %d 条，禁语命中 %d 次，用时 %d ms',
    [FAvgScore, FPassCount, QA_COUNT, PASS_GATE, FHighRisk, FBanHits, FMs]);
end;

function TQaCore.WriteCsv_(const FileName: string; out Rows_: Integer): Boolean;
var
  L: TStringList;
  I, J: Integer;
  R: TQaResult;
  Caps, Ev: string;
  S: TQaSession;

  function Cell_(const S_: string): string;
  begin
    Result := StringReplace(S_, '"', '""', [rfReplaceAll]);
    if (Pos(',', Result) > 0) or (Pos('"', S_) > 0) or (Pos(#10, Result) > 0) then
        Result := '"' + Result + '"';
  end;

begin
  Result := False;
  Rows_ := 0;
  if not FDone then
      Exit;
  L := TStringList.Create;
  try
    { One Add per line: a header concatenated onto the rows without a separator is
      how demo 528 lost its first data row into the header line. }
    L.Add('idx,id,channel,agent,score,risk,failed_count,failed_rules,chars,fix,evidence');
    for I := 0 to QA_COUNT - 1 do
      begin
        S := SESSIONS[I];
        R := FResults[I];
        Caps := '';
        for J := 0 to High(R.Fails) do
          begin
            if Caps <> '' then
                Caps := Caps + ' / ';
            Caps := Caps + RULES[R.Fails[J].RuleIdx].Cap;
          end;
        Ev := '';
        if Length(R.Fails) > 0 then
            Ev := R.Fails[0].Evidence;
        L.Add(Format('%d,%s,%s,%s,%d,%s,%d,%s,%d,%s,%s', [
          I, Cell_(S.ID), Cell_(S.Channel), Cell_(S.Agent), R.Score, R.Risk,
          Length(R.Fails), Cell_(Caps), R.Chars, Cell_(FixLine_(I)), Cell_(Ev)]));
        Inc(Rows_);
      end;
    L.Add('# ' + SummaryLine_);
    { The strings are already UTF-8; SaveToFile writes the bytes unchanged, which
      is the same file the Delphi build produced with TEncoding.UTF8 minus the BOM. }
    L.SaveToFile(FileName);
    Result := True;
  except
    Result := False;
  end;
  L.Free;
end;

end.
