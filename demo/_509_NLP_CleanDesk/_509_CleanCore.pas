unit _509_CleanCore;

{
  Demo 509 - the text cleanup desk, the half that does not know about LCL.

  Ported from S:\NLP_Demo\_509_NLP_CleanDesk\_509_CleanCore.pas.

  What the desk is for: text arrives from a chat window, a copied cell or an OCR
  pass, and it is not the text the author typed.  Full width digits, stray
  spaces, ASCII punctuation inside a Chinese sentence, doubled commas, "块钱"
  next to "元", a mobile written 138 0013 8000.  Every downstream step pays for
  that noise twice: once when it fails, once when nobody can tell whether the
  input or the model was wrong.

  The desk measures a normaliser the only way that means anything: it starts
  from sentences whose correct form is known, corrupts them with noise it
  records, cleans them, and compares with the correct form.  Three numbers
  matter, and they are not the same number:

    - recovery: how many noisy lines come back exactly to the clean sentence.
      On noise this desk generated this is close to 100%, which proves only that
      the rules match the noise generator.  It is printed as such.
    - edit distance: how much work was left before and after, on the same line.
      This moves even when recovery is not exact.
    - false change: how many *clean* lines the normaliser rewrites.  This is the
      number that decides whether a normaliser is safe to put in front of a
      ledger, and it must be zero.

  A fourth set keeps the desk honest about what it refuses to do: 30 lines with
  one character missing, the kind of damage OCR and fast typing produce.  The
  normaliser cannot fix those and does not pretend to.

  Port notes (all measured with Q:\NLP_Demo\Temp\smoke\probe509.lpr)
    * TNLP_Normalizer works in USystemString (UTF-16).  Under FPC an implicit
      AnsiString -> UnicodeString assignment does NOT decode UTF-8 (it goes
      through the 936 code page: 订 arrived as $7481 instead of $8BA2), so every
      crossing goes through WideOf_/Utf8Of_ below, which use the library's own
      U_From_P / P_From_U pair.
    * P_From_U returns a string tagged CP_UTF8.  Comparing it with '=' against a
      plain CP 936 string returns False even when the bytes are identical, so
      Utf8Of_ copies the bytes into a fresh local and hands back a CP 936 string;
      verified equal=True with 51 identical bytes.
    * The noise generator was written against UTF-16 chars in Delphi.  Under FPC
      a Char is one byte, so IsCJKChar_/DigitVal_/ToFull_ were dead code: the
      full width digits never matched, the CJK space injection never fired and a
      "delete one character" typo removed one byte of a three byte character,
      producing invalid UTF-8.  All four are rewritten over UTF-8 boundaries
      (StepAt_ / DigitAt_ / FullWidthOf_ / DeleteChar_).
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Normalize, Z.NLP.Env;

const
  SAMPLE_COUNT = 200;
  TYPO_COUNT = 30;

type
  { Corruption order is the reverse of the cleaning order: punctuation and spaces
    are damaged first, the width conversion happens near the end and the digit
    grouping last, so every corruption is still recognisable by the rule that has
    to undo it. }
  TNoiseKind = (nkPunct, nkRepeat, nkUnit, nkSpace, nkWidth, nkGroup);
  TNoiseSet = set of TNoiseKind;

  TCleanSample = record
    Index: Integer;
    Truth: string;          // the sentence before any noise
    Noisy: string;          // what the desk was handed
    Output: string;         // what the normaliser returned
    Noise: TNoiseSet;
    NoiseText: string;      // noise names, for the grid
    Applied: string;        // rules that actually fired, for the grid
    DistBefore: Integer;    // edits needed to reach Truth, before cleaning
    DistAfter: Integer;     // edits needed after cleaning
    Recovered: Boolean;
  end;

  TCleanCore = class
  private
    FNorm: TNLP_Normalizer;
    FSeed: Int64;
    FReady: Boolean;
    function NextRand_(const Max_: Integer): Integer;
    function BuildClean_(const Index: Integer): string;
    function Corrupt_(const Clean_: string; const Noise: TNoiseSet;
      const Index: Integer): string;
    procedure Analyze_(const Index: Integer);
  public
    Samples: array of TCleanSample;
    RuleFired: array [0 .. 5] of Integer;
    CleanPassed: Integer;
    CleanChanged: Integer;
    CleanFirst: string;
    TypoRecovered: Integer;
    TypoChanged: Integer;
    TypoFirst: string;
    RealLines: Integer;
    RealChanged: Integer;
    RealFirst: string;
    Ms: Integer;
    property Ready_: Boolean read FReady;
    constructor Create;
    destructor Destroy; override;
    function Init(out Detail: string): Boolean;
    procedure GenerateSamples;
    procedure CleanAll;
    function ExportCsv(const FileName: string; out Detail: string): Boolean;
    function NoiseName_(const Noise: TNoiseSet): string;
    function RuleName_(const Index: Integer): string;
    function NoiseRate_(const Index: Integer): Integer;
    function RecoveredCount_: Integer;
    function DistBeforeTotal_: Integer;
    function DistAfterTotal_: Integer;
    { Probes used by the self test: one rule on a hand written string, so a rule
      that stopped working is pinned down by name. }
    function NormalizeText_(const Text_: string): string;
    function ApplyRuleText_(const Index: Integer; const Text_: string): string;
  end;

{ UTF-8 bytes -> UnicodeString and back, retagged so '=' stays bytewise.
  These four helpers are the only place this unit crosses the encoding line. }
function WideOf_(const S: string): USystemString;
function Utf8Of_(const W: USystemString): string;
{ Byte length of the UTF-8 character starting at I (1 based). }
function StepAt_(const S: string; const I: Integer): Integer;
{ Byte length of the whole string, counted in characters. }
function CharCount_(const S: string): Integer;

implementation

const
  NOISE_NAMES: array [TNoiseKind] of string =
    ('标点半角', '重复标点', '单位俗写', '多余空格', '全角字符', '号码分组');

  RULE_NAMES: array [0 .. 5] of string =
    ('全角→半角', '空格整理', '标点统一', '重复标点', '单位规范', '号码合并');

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

function StepAt_(const S: string; const I: Integer): Integer;
var
  lead: Integer;
begin
  if (I < 1) or (I > Length(S)) then
      Exit(0);
  lead := Ord(S[I]);
  if lead < $80 then
      Result := 1
  else if (lead and $E0) = $C0 then
      Result := 2
  else if (lead and $F0) = $E0 then
      Result := 3
  else if (lead and $F8) = $F0 then
      Result := 4
  else
      Result := 1;
  if I + Result - 1 > Length(S) then
      Result := Length(S) - I + 1;
end;

function CharCount_(const S: string): Integer;
var
  i, step: Integer;
begin
  Result := 0;
  i := 1;
  while i <= Length(S) do
    begin
      step := StepAt_(S, i);
      if step <= 0 then
          step := 1;
      Inc(i, step);
      Inc(Result);
    end;
end;

{ True when the character at I is a CJK ideograph (U+4E00..U+9FFF is E4..E9 as
  a UTF-8 lead byte).  The Delphi helper compared Ord(Char) with $4E00, which can
  never be true for a one byte Char. }
function IsCJKAt_(const S: string; const I: Integer): Boolean;
var
  lead: Integer;
begin
  Result := False;
  if (I < 1) or (I > Length(S)) then
      Exit;
  lead := Ord(S[I]);
  Result := (lead >= $E4) and (lead <= $E9) and (StepAt_(S, I) = 3);
end;

{ Digit value of the character at I: ASCII 0..9 and full width U+FF10..U+FF19.
  Returns -1 for anything else. }
function DigitAt_(const S: string; const I: Integer; out Step_: Integer): Integer;
var
  c: Byte;
begin
  Result := -1;
  Step_ := StepAt_(S, I);
  if Step_ <= 0 then
      Exit;
  if Step_ = 1 then
    begin
      c := Ord(S[I]);
      if (c >= Ord('0')) and (c <= Ord('9')) then
          Result := c - Ord('0');
    end
  else if Step_ = 3 then
    begin
      if (S[I] = #$EF) and (S[I + 1] = #$BC) then
        begin
          c := Ord(S[I + 2]);
          if (c >= $90) and (c <= $99) then
              Result := c - $90;
        end;
    end;
end;

{ ASCII digit, letter or @ as its full width form, three UTF-8 bytes.  Returning
  a Char (the Delphi signature) is impossible here: the answer is three bytes. }
function FullWidthOf_(const C: Char): string;
var
  b: Byte;
begin
  b := Ord(C);
  if (b >= Ord('0')) and (b <= Ord('9')) then
      Result := #$EF#$BC + Chr($90 + b - Ord('0'))
  else if (b >= Ord('A')) and (b <= Ord('Z')) then
      Result := #$EF#$BC + Chr($A1 + b - Ord('A'))
  else if (b >= Ord('a')) and (b <= Ord('z')) then
      Result := #$EF#$BD + Chr($81 + b - Ord('a'))
  else if C = '@' then
      Result := #$EF#$BC#$A0
  else
      Result := C;
end;

{ Remove the character that occupies byte range Start..Start+Len-1.  Slicing by
  bytes without this boundary check leaves a broken sequence behind. }
function DeleteChar_(const S: string; const CharIndex: Integer): string;
var
  i, step, seen, start: Integer;
begin
  Result := S;
  i := 1;
  seen := 0;
  start := 0;
  while i <= Length(S) do
    begin
      step := StepAt_(S, i);
      if step <= 0 then
          step := 1;
      Inc(seen);
      if seen = CharIndex then
        begin
          start := i;
          Result := Copy(S, 1, start - 1) + Copy(S, start + step, MaxInt);
          Exit;
        end;
      Inc(i, step);
    end;
end;

constructor TCleanCore.Create;
begin
  inherited Create;
  FNorm := TNLP_Normalizer.Create;
  SetLength(Samples, 0);
  FSeed := 509;
  FReady := False;
end;

destructor TCleanCore.Destroy;
begin
  FreeAndNil(FNorm);
  inherited Destroy;
end;

function TCleanCore.Init(out Detail: string): Boolean;
begin
  { A one character smoke test, so that a desk that never ran a rule cannot report
    itself ready.  The probe is fed through WideOf_ on purpose: if the encoding
    bridge breaks, this is the first number to go false. }
  FNorm.Reset_;
  FReady := (FNorm.RuleCount_ = 6) and
    (Utf8Of_(FNorm.Normalize_(WideOf_('１３８'))) = '138');
  Detail := 'rules=' + IntToStr(FNorm.RuleCount_) + ' smoke=' +
    BoolToStr(FReady, True);
  Result := FReady;
end;

function TCleanCore.NextRand_(const Max_: Integer): Integer;
begin
  FSeed := (FSeed * 1103515245 + 12345) mod 2147483648;
  if Max_ <= 0 then
      Exit(0);
  Result := (FSeed shr 8) mod Max_;
end;

function TCleanCore.BuildClean_(const Index: Integer): string;
var
  amount: Integer;
  minute: Integer;
begin
  amount := 199 + (Index mod 40) * 37;
  minute := 10 + (Index mod 50);
  case Index mod 4 of
    0:
      Result := Format('订单 W2026112700%.4d 于 2026-11-27 10:%.2d 提交，金额 %d 元，收件人张伟，电话 13800138000，地址成都市高新区天府大道 18 号。',
        [Index, minute, amount]);
    1:
      Result := Format('客户李娜来电反馈，订单 W2026112701%.4d 的包裹已到双流中转站，预计明天下午送达，电话 13700137000。',
        [Index]);
    2:
      Result := Format('工单 W2026112702%.4d 已受理，问题描述是屏幕闪烁，处理人王强，电话 13900139000，预约 2026-11-28 %.2d:00。',
        [Index, 9 + (Index mod 8)]);
    else
      Result := Format('发票 W2026112703%.4d 已开具，金额 %d 元，抬头成都某某科技有限公司，邮箱 finance%d@example.com，电话 13600136000，请查收。',
        [Index, amount, Index]);
  end;
end;

function TCleanCore.Corrupt_(const Clean_: string; const Noise: TNoiseSet;
  const Index: Integer): string;
var
  s: string;

  function PunctNoise(const T: string): string;
  begin
    Result := StringReplace(T, '，', ',', [rfReplaceAll]);
    Result := StringReplace(Result, '。', '.', [rfReplaceAll]);
  end;

  function RepeatNoise(const T: string): string;
  begin
    Result := StringReplace(T, '，', '，，', [rfReplaceAll]);
    Result := StringReplace(Result, '。', '。。', [rfReplaceAll]);
  end;

  { Typed string constants: an inline Chinese literal is typed as UnicodeString by
    FPC, and Pos() on it returns a character index while Insert/Copy still count
    bytes.  Keeping the needles in UTF-8 AnsiString keeps every offset a byte
    offset, so the marker cannot land inside a three byte character. }
  function UnitNoise(const T: string): string;
  const
    YUAN: string = '元';
    KUAI: string = '块钱';
    AMOUNT_TAG: string = '金额 ';
    YEN_SIGN: string = '¥';
  var
    p: Integer;
  begin
    Result := StringReplace(T, YUAN, KUAI, [rfReplaceAll]);
    p := Pos(AMOUNT_TAG, Result);
    if p > 0 then
        Insert(YEN_SIGN, Result, p + Length(AMOUNT_TAG));
  end;

  { Spaces injected between CJK characters, walked by character so a three byte
    character is never split. }
  function SpaceNoise(const T: string; const Seed: Integer): string;
  var
    i, step, nxt, k, hops: Integer;
  begin
    Result := ' ';               // a stray leading space is part of the noise
    hops := 3 + (Seed mod 4);
    i := 1;
    k := 0;
    while i <= Length(T) do
      begin
        step := StepAt_(T, i);
        if step <= 0 then
            step := 1;
        Result := Result + Copy(T, i, step);
        nxt := i + step;
        if IsCJKAt_(T, i) and IsCJKAt_(T, nxt) then
          begin
            Inc(k);
            if (k mod hops) = 0 then
                Result := Result + ' ';
          end;
        Inc(i, step);
      end;
    Result := Result + ' ';
  end;

  { ASCII alphanumerics and @ widened to U+FF01 style forms.  Other characters
    are copied whole, so the result stays valid UTF-8. }
  function WidthNoise(const T: string): string;
  var
    i, step: Integer;
  begin
    Result := '';
    i := 1;
    while i <= Length(T) do
      begin
        step := StepAt_(T, i);
        if step = 1 then
            Result := Result + FullWidthOf_(T[i])
        else
            Result := Result + Copy(T, i, step);
        Inc(i, step);
      end;
  end;

  { Eleven digit runs (any width) grouped 3-4-4.
    A run that is not exactly eleven digits is copied whole: the first version
    advanced one character after a longer run, so the tail of a 14 digit order
    number ("W20261127000004") became a fake 11 digit run and was grouped into
    "W202611 2700 0004", which the group rule can never rejoin - measured as 56
    of 200 samples not recovering. }
  function GroupNoise(const T: string): string;
  var
    i, step, n, nstep, run_, d, k: Integer;
  begin
    Result := '';
    i := 1;
    while i <= Length(T) do
      begin
        d := DigitAt_(T, i, step);
        if d >= 0 then
          begin
            run_ := 0;
            n := i;
            while n <= Length(T) do
              begin
                if DigitAt_(T, n, nstep) < 0 then
                    break;
                Inc(run_);
                Inc(n, nstep);
              end;
            if run_ = 11 then
              begin
                k := 0;
                n := i;
                while (n <= Length(T)) and (k < 11) do
                  begin
                    d := DigitAt_(T, n, nstep);
                    if d < 0 then
                        break;
                    if (k = 3) or (k = 7) then
                        Result := Result + ' ';
                    Result := Result + Copy(T, n, nstep);
                    Inc(k);
                    Inc(n, nstep);
                  end;
              end
            else
              begin
                Result := Result + Copy(T, i, n - i);   // whole run, untouched
              end;
            i := n;
            Continue;
          end;
        step := StepAt_(T, i);
        if step <= 0 then
            step := 1;
        Result := Result + Copy(T, i, step);
        Inc(i, step);
      end;
  end;

begin
  s := Clean_;
  if nkPunct in Noise then
      s := PunctNoise(s);
  if nkRepeat in Noise then
      s := RepeatNoise(s);
  if nkUnit in Noise then
      s := UnitNoise(s);
  if nkSpace in Noise then
      s := SpaceNoise(s, Index);
  if nkWidth in Noise then
      s := WidthNoise(s);
  if nkGroup in Noise then
      s := GroupNoise(s);
  Result := s;
end;

function TCleanCore.NoiseName_(const Noise: TNoiseSet): string;
var
  n: TNoiseKind;
  count_: Integer;
begin
  Result := '';
  count_ := 0;
  for n := Low(TNoiseKind) to High(TNoiseKind) do
    if n in Noise then
      begin
        if count_ > 0 then
            Result := Result + '+';
        Result := Result + NOISE_NAMES[n];
        Inc(count_);
      end;
end;

function TCleanCore.RuleName_(const Index: Integer): string;
begin
  if (Index >= 0) and (Index <= 5) then
      Result := RULE_NAMES[Index]
  else
      Result := '?';
end;

procedure TCleanCore.GenerateSamples;
var
  i, k: Integer;
  set_: TNoiseSet;
begin
  SetLength(Samples, SAMPLE_COUNT);
  for i := 0 to SAMPLE_COUNT - 1 do
    begin
      Samples[i].Index := i;
      Samples[i].Truth := BuildClean_(i);
      { One noise kind is always present; a second for every other sample and a
        third for every fifth, so the grid has single and triple rows alike. }
      set_ := [TNoiseKind(i mod 6)];
      if (i mod 2) = 0 then
          Include(set_, TNoiseKind((i div 2 + 3) mod 6));
      if (i mod 5) = 0 then
          Include(set_, TNoiseKind((i div 5 + 1) mod 6));
      Samples[i].Noise := set_;
      Samples[i].NoiseText := NoiseName_(set_);
      Samples[i].Noisy := Corrupt_(Samples[i].Truth, set_, i);
      Samples[i].Output := '';
      Samples[i].Applied := '';
      Samples[i].DistBefore := NLP_TextDistance_(WideOf_(Samples[i].Truth),
        WideOf_(Samples[i].Noisy));
      Samples[i].DistAfter := 0;
      Samples[i].Recovered := False;
    end;
  { A second pass is not needed: the generator is a pure function of index. }
  for k := 0 to 5 do
      RuleFired[k] := 0;
end;

procedure TCleanCore.Analyze_(const Index: Integer);
var
  r: Integer;
  cur, nxt: string;
begin
  cur := Samples[Index].Noisy;
  Samples[Index].Applied := '';
  for r := 0 to 5 do
    begin
      nxt := ApplyRuleText_(r, cur);
      if nxt <> cur then
        begin
          if Samples[Index].Applied <> '' then
              Samples[Index].Applied := Samples[Index].Applied + ' ';
          Samples[Index].Applied := Samples[Index].Applied + RULE_NAMES[r];
          Inc(RuleFired[r]);
        end;
      cur := nxt;
    end;
  Samples[Index].Output := cur;
  Samples[Index].DistAfter := NLP_TextDistance_(WideOf_(Samples[Index].Truth),
    WideOf_(cur));
  Samples[Index].Recovered := cur = Samples[Index].Truth;
end;

procedure TCleanCore.CleanAll;
var
  i, ch, chars: Integer;
  n, typo, truth: string;
  lines: TStringList;
  t0: TDateTime;
  file_: string;
begin
  t0 := Now;
  CleanPassed := 0;
  CleanChanged := 0;
  CleanFirst := '';
  TypoRecovered := 0;
  TypoChanged := 0;
  TypoFirst := '';
  RealLines := 0;
  RealChanged := 0;
  RealFirst := '';
  for i := 0 to 5 do
      RuleFired[i] := 0;

  for i := 0 to SAMPLE_COUNT - 1 do
      Analyze_(i);

  { The pass that matters: a clean line must come back unchanged. }
  for i := 0 to SAMPLE_COUNT - 1 do
    begin
      Inc(CleanPassed);
      n := NormalizeText_(Samples[i].Truth);
      if n <> Samples[i].Truth then
        begin
          Inc(CleanChanged);
          if CleanFirst = '' then
              CleanFirst := '#' + IntToStr(i) + ' ' + Samples[i].Truth +
                '  ->  ' + n;
        end;
    end;

  { What the desk refuses to do: one character deleted, a typo the rules cannot
    name.  The delete is character aligned - deleting a byte would also produce
    an invalid UTF-8 sequence and make the distance number meaningless. }
  FSeed := 50977;
  for i := 0 to TYPO_COUNT - 1 do
    begin
      truth := BuildClean_(i * 6);
      chars := CharCount_(truth);
      typo := truth;
      if chars > 3 then
        begin
          ch := 1 + NextRand_(chars - 1);
          typo := DeleteChar_(truth, ch);
        end;
      n := NormalizeText_(typo);
      if n = truth then
          Inc(TypoRecovered);
      if n <> typo then
        begin
          Inc(TypoChanged);
          if TypoFirst = '' then
              TypoFirst := typo + '  ->  ' + n;
        end;
    end;

  { The corpus lives in the shared NLP data root; Z.NLP.Env resolves that root
    from the executable position, so no absolute path is baked in here. }
  file_ := NLP_DataPath_('corpus\inquiry_lines.txt');
  if FileExists(file_) then
    begin
      lines := TStringList.Create;
      try
        lines.LoadFromFile(file_);
        for i := 0 to lines.Count - 1 do
          begin
            if Trim(lines[i]) = '' then
                Continue;
            Inc(RealLines);
            n := NormalizeText_(lines[i]);
            if n <> lines[i] then
              begin
                Inc(RealChanged);
                if RealFirst = '' then
                    RealFirst := lines[i] + '  ->  ' + n;
              end;
          end;
      finally
        lines.Free;
      end;
    end;

  Ms := MilliSecondsBetween(Now, t0);
  if Ms < 1 then
      Ms := 1;
end;

function TCleanCore.RecoveredCount_: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Samples) do
    if Samples[i].Recovered then
        Inc(Result);
end;

function TCleanCore.DistBeforeTotal_: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Samples) do
      Inc(Result, Samples[i].DistBefore);
end;

function TCleanCore.DistAfterTotal_: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Samples) do
      Inc(Result, Samples[i].DistAfter);
end;

function TCleanCore.NoiseRate_(const Index: Integer): Integer;
var
  i, hit: Integer;
begin
  hit := 0;
  for i := 0 to High(Samples) do
    if TNoiseKind(Index) in Samples[i].Noise then
        Inc(hit);
  Result := hit;
end;

function TCleanCore.NormalizeText_(const Text_: string): string;
begin
  Result := Utf8Of_(FNorm.Normalize_(WideOf_(Text_)));
end;

function TCleanCore.ApplyRuleText_(const Index: Integer; const Text_: string): string;
begin
  Result := Utf8Of_(FNorm.ApplyRule_(WideOf_(Text_), Index));
end;

function TCleanCore.ExportCsv(const FileName: string; out Detail: string): Boolean;
var
  lines: TStringList;
  i: Integer;
  row: string;
begin
  Detail := '';
  Result := False;
  lines := TStringList.Create;
  try
    lines.Add('序号,噪声类型,触发规则,错字数(前),错字数(后),是否恢复,原文,清洗后');
    for i := 0 to SAMPLE_COUNT - 1 do
      begin
        row := IntToStr(Samples[i].Index) + ',' + Samples[i].NoiseText + ',' +
          Samples[i].Applied + ',' + IntToStr(Samples[i].DistBefore) + ',' +
          IntToStr(Samples[i].DistAfter) + ',' +
          BoolToStr(Samples[i].Recovered, True) + ',"' +
          StringReplace(Samples[i].Truth, '"', '""', [rfReplaceAll]) + '","' +
          StringReplace(Samples[i].Output, '"', '""', [rfReplaceAll]) + '"';
        lines.Add(row);
      end;
    Result := SaveUtf8Text(FileName, lines.Text);
    if not Result then
        Detail := 'cannot write ' + FileName;
  finally
    lines.Free;
  end;
end;

end.
