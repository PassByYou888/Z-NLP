unit Z.NLP.Correct;

{
  Character level typo correction for Chinese text.

  What this unit is for: 509 removes noise that has exactly one reading (full
  width digits, doubled commas, spaces inside a number).  It deliberately does
  not touch a wrong character, because "the author typed the wrong character"
  has no single reading - it needs a model and an evaluation, otherwise the
  cleaner rewrites text a human considered correct.

  This unit is the model, kept as small as it can be while still being honest:

    candidates  a fixed table of confusable character pairs (26 pairs, one
                entry per pair, both directions).  A pair only goes in when
                the two characters are nearly disjoint in real text, so a
                swap is a typo and not a style choice: 在/再, 做/作, 已/以,
                未/末, 己/已, 即/既, 查/察, 计/记, 分/份 and so on.

    model       character bigrams counted on a training text, plus their
                unigrams.  Nothing else: no dictionary, no word segmentation,
                no hand written rules about which character goes where.

    decision    for every position holding a confusable character, score
                "keep it" against "put each mate here" by the two bigrams that
                touch the position (previous-current, current-next) and the
                character prior.  Change only when the mate wins by a margin;
                the margin is a tuned number, not a constant chosen by taste.

  Why a bigram and not a word list: a word list only knows the words somebody
  wrote down, and the corpus is full of words nobody wrote down.  The bigram
  sees the two neighbours, which is exactly the evidence a human uses when
  reading "部份" and deciding it is wrong.

  What it will not do: it never moves, inserts or deletes a character, and it
  only ever considers characters that appear in the pair table.  A typo whose
  wrong and right forms are not in that table is invisible here - stated, not
  hidden.
}

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine;

type
  TNLP_FixChange = record
    Pos: Integer;        // 1 based position in the text
    OldCode: Integer;    // code point that was there
    NewCode: Integer;    // code point that replaced it
    Gain: Double;        // score of the new character minus the old one
  end;

  TNLP_FixChanges = array of TNLP_FixChange;

  // The pair table, exposed so a caller can report which pairs it covers
  // instead of claiming "handles typos" in general.
function NLP_ConfuseCount_: Integer;
function NLP_ConfuseA_(const Index: Integer): Integer;
function NLP_ConfuseB_(const Index: Integer): Integer;
function NLP_IsConfusable_(const Code_: Integer): Boolean;
// Mates of a code point as UTF-16 characters, in table order; empty when the
// character is not in the table.
function NLP_ConfuseMates_(const Code_: Integer): USystemString;

// One bigram language model plus the correction pass.  One instance per
// training text; LoadCorpus_ can be called more than once and adds up.
type
  TNLP_SpellFixer = class(TCore_Object_Intermediate)
  private
    FUni: TBig_Hash_Pair_Pool<Integer, Integer>;
    FBi: TBig_Hash_Pair_Pool<Int64, Integer>;
    FChars: Int64;
    FMargin: Double;
    FMaxPasses: Integer;
    FUseBigram: Boolean;
    FPassesUsed: Integer;
    function BiKey_(const A, B: Integer): Int64;
    function BiCountOf_(const A, B: Integer): Integer;
    function UniCountOf_(const C: Integer): Integer;
    procedure CountCodes_(const Codes: array of Word);
  public
    constructor Create;
    destructor Destroy; override;
    // Forgets the model; the table is compiled in and survives.
    procedure Reset_;
    function LoadCorpus_(const FileName_: string): Boolean;
    procedure AddText_(const Text_: USystemString);
    function CharCount_: Int64;
    function VocabSize_: Integer;
    function BigramCount_: Integer;
    procedure SetMargin_(const Value_: Double);
    function Margin_: Double;
    procedure SetMaxPasses_(const Value_: Integer);
    function PassesUsed_: Integer;
    // Turning the bigram terms off leaves the same table and the same decision
    // rule with only the character prior, which is the ablation a desk needs to
    // show what the two neighbours are worth.
    procedure SetContext_(const Value_: Boolean);
    function Context_: Boolean;
    // log P(current) + log P(current | previous) + log P(next | current).
    // A zero neighbour means "start / end of text" and that term is skipped.
    function LogProb_(const Prev_, Cur_, Next_: Integer): Double;
    function Correct_(const Text_: USystemString;
      out Changes_: TNLP_FixChanges): USystemString;
    // Same, but also writes one ASCII line per change into Detail_ ("12
    // 0x5728->0x518D +0.83") so a desk can show its work without guessing.
    function CorrectDetail_(const Text_: USystemString;
      out Changes_: TNLP_FixChanges; const Detail_: TListPascalString): USystemString;
  end;

implementation

const
  // One entry per pair; order matters only for the printed table.
  C_PAIRS: array[0..30] of array[0..1] of Integer = (
    ($5728, $518D),   // 在 / 再
    ($505A, $4F5C),   // 做 / 作
    ($5DF2, $4EE5),   // 已 / 以
    ($5373, $65E2),   // 即 / 既
    ($67E5, $5BDF),   // 查 / 察
    ($672A, $672B),   // 未 / 末
    ($5DF1, $5DF2),   // 己 / 已
    ($62D4, $62E8),   // 拔 / 拨
    ($8FA8, $8FA9),   // 辨 / 辩
    ($590D, $8986),   // 复 / 覆
    ($8BA1, $8BB0),   // 计 / 记
    ($5EFA, $5065),   // 建 / 健
    ($51B3, $7EDD),   // 决 / 绝
    ($7ACB, $529B),   // 立 / 力
    ($62A5, $62B1),   // 报 / 抱
    ($90E8, $5E03),   // 部 / 布
    ($5230, $9053),   // 到 / 道
    ($5EA6, $6E21),   // 度 / 渡
    ($6BB5, $65AD),   // 段 / 断
    ($53CD, $8FD4),   // 反 / 返
    ($4F9B, $5171),   // 供 / 共
    ($5173, $89C2),   // 关 / 观
    ($5212, $753B),   // 划 / 画
    ($73AF, $8FD8),   // 环 / 还
    ($7B80, $51CF),   // 简 / 减
    ($4EFD, $5206),   // 份 / 分
    ($8C61, $50CF),   // 象 / 像
    ($987B, $9700),   // 须 / 需
    ($5F62, $578B),   // 形 / 型
    ($5360, $7AD9),   // 占 / 站
    ($8FDE, $8054)    // 连 / 联
  );

  // Add-k smoothing.  Half a count for the prior and a fifth for the bigrams:
  // a bigram that was never seen in training is rare evidence, not proof.
  C_ALPHA_UNI = 0.5;
  C_ALPHA_BI = 0.2;
  C_DEFAULT_MARGIN = 0.0;

function NLP_ConfuseCount_: Integer;
begin
  Result := Length(C_PAIRS);
end;

function NLP_ConfuseA_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index > High(C_PAIRS)) then
      Result := 0
  else
      Result := C_PAIRS[Index][0];
end;

function NLP_ConfuseB_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index > High(C_PAIRS)) then
      Result := 0
  else
      Result := C_PAIRS[Index][1];
end;

function NLP_IsConfusable_(const Code_: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(C_PAIRS) do
    if (C_PAIRS[i][0] = Code_) or (C_PAIRS[i][1] = Code_) then
      begin
        Result := True;
        Break;
      end;
end;

function NLP_ConfuseMates_(const Code_: Integer): USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(C_PAIRS) do
    if C_PAIRS[i][0] = Code_ then
        Result := Result + WideChar(Word(C_PAIRS[i][1]))
    else if C_PAIRS[i][1] = Code_ then
        Result := Result + WideChar(Word(C_PAIRS[i][0]));
end;

// UTF-8 bytes to UTF-16 code units.  A code point above the BMP becomes its
// surrogate pair, which is what the text path everywhere else expects.
function Utf8ToCodes_(const Bytes_: TBytes; out Codes_: array of Word): Boolean;
var
  i, n, cp, need, k: Integer;
  b: Byte;
  p: Int64;
  function AddWord_(const W: Word): Boolean;
  begin
    if n > High(Codes_) then
      begin
        Result := False;
        Exit;
      end;
    Codes_[n] := W;
    Inc(n);
    Result := True;
  end;
begin
  n := 0;
  i := 0;
  Result := True;
  while (i <= High(Bytes_)) do
    begin
      b := Bytes_[i];
      if b < $80 then
        begin
          if not AddWord_(Word(b)) then
              Exit;
          Inc(i);
          Continue;
        end;
      if (b and $E0) = $C0 then
        begin
          need := 1;
          cp := b and $1F;
        end
      else if (b and $F0) = $E0 then
        begin
          need := 2;
          cp := b and $0F;
        end
      else if (b and $F8) = $F0 then
        begin
          need := 3;
          cp := b and $07;
        end
      else
        begin
          // Invalid lead byte: skip it rather than shift the whole text.
          Inc(i);
          Continue;
        end;
      if i + need > High(Bytes_) then
        begin
          Inc(i);
          Continue;
        end;
      p := cp;
      k := 1;
      while k <= need do
        begin
          p := (p shl 6) or (Bytes_[i + k] and $3F);
          Inc(k);
        end;
      Inc(i, need + 1);
      if p > $FFFF then
        begin
          p := p - $10000;
          if not AddWord_(Word($D800 or ((p shr 10) and $3FF))) then
              Exit;
          if not AddWord_(Word($DC00 or (p and $3FF))) then
              Exit;
        end
      else if not AddWord_(Word(p)) then
          Exit;
    end;
end;

function TextToCodes_(const Text_: USystemString; out Codes_: array of Word): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 1 to Length(Text_) do
    if i <= High(Codes_) + 1 then
      begin
        Codes_[i - 1] := Word(Ord(Text_[i]));
        Result := i;
      end
    else
        Break;
end;

constructor TNLP_SpellFixer.Create;
begin
  inherited Create;
  FUni := TBig_Hash_Pair_Pool<Integer, Integer>.Create(4096);
  FBi := TBig_Hash_Pair_Pool<Int64, Integer>.Create(4096);
  FChars := 0;
  FMargin := C_DEFAULT_MARGIN;
  FMaxPasses := 2;
  FUseBigram := True;
  FPassesUsed := 0;
end;

destructor TNLP_SpellFixer.Destroy;
begin
  FreeAndNil(FUni);
  FreeAndNil(FBi);
  inherited Destroy;
end;

procedure TNLP_SpellFixer.Reset_;
begin
  FUni.Clear;
  FBi.Clear;
  FChars := 0;
  FPassesUsed := 0;
end;

function TNLP_SpellFixer.BiKey_(const A, B: Integer): Int64;
begin
  Result := (Int64(A) shl 20) or Int64(B);
end;

function TNLP_SpellFixer.BiCountOf_(const A, B: Integer): Integer;
begin
  Result := FBi.Get_Default_Value(BiKey_(A, B), 0);
end;

function TNLP_SpellFixer.UniCountOf_(const C: Integer): Integer;
begin
  Result := FUni.Get_Default_Value(C, 0);
end;

// Only CJK pairs are counted: a Latin word or a digit is a boundary for this
// model, because the desk's texts are Chinese and mixing the two alphabets
// into one bigram table only adds noise to the denominator.
procedure TNLP_SpellFixer.CountCodes_(const Codes: array of Word);
var
  i, a, b: Integer;
  key: Int64;
begin
  for i := 0 to High(Codes) do
    begin
      a := Codes[i];
      if (a < $4E00) or (a > $9FFF) then
          Continue;
      Inc(FUni.Get_Or_Create_Value_Ptr(a, 0)^);
      Inc(FChars);
      if i > 0 then
        begin
          b := Codes[i - 1];
          if (b >= $4E00) and (b <= $9FFF) then
            begin
              key := BiKey_(b, a);
              Inc(FBi.Get_Or_Create_Value_Ptr(key, 0)^);
            end;
        end;
    end;
end;

procedure TNLP_SpellFixer.AddText_(const Text_: USystemString);
var
  codes: array of Word;
  n: Integer;
begin
  SetLength(codes, Length(Text_));
  n := TextToCodes_(Text_, codes);
  SetLength(codes, n);
  CountCodes_(codes);
end;

function TNLP_SpellFixer.LoadCorpus_(const FileName_: string): Boolean;
var
  fs: TCore_FileStream;
  bytes: TBytes;
  codes: array of Word;
  size, n: Integer;
begin
  Result := False;
  if not FileExists(FileName_) then
      Exit;
  fs := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyNone);
  try
    size := fs.Size;
    SetLength(bytes, size);
    if size > 0 then
        fs.ReadBuffer(bytes[0], size);
  finally
    DisposeObject(fs);
  end;
  SetLength(codes, size);
  if not Utf8ToCodes_(bytes, codes) then
      Exit;
  n := 0;
  while (n <= High(codes)) and (codes[n] <> 0) do
      Inc(n);
  // A text file ends with a newline; the decoder does not track length, so the
  // zero tail is the terminator.  A real U+0000 in the corpus would truncate
  // the model, which is a stated limit and not a silent one.
  SetLength(codes, n);
  CountCodes_(codes);
  Result := True;
end;

function TNLP_SpellFixer.CharCount_: Int64;
begin
  Result := FChars;
end;

function TNLP_SpellFixer.VocabSize_: Integer;
begin
  Result := Integer(FUni.Count);
end;

function TNLP_SpellFixer.BigramCount_: Integer;
begin
  Result := Integer(FBi.Count);
end;

procedure TNLP_SpellFixer.SetMargin_(const Value_: Double);
begin
  FMargin := Value_;
end;

function TNLP_SpellFixer.Margin_: Double;
begin
  Result := FMargin;
end;

procedure TNLP_SpellFixer.SetMaxPasses_(const Value_: Integer);
begin
  if Value_ < 1 then
      FMaxPasses := 1
  else
      FMaxPasses := Value_;
end;

function TNLP_SpellFixer.PassesUsed_: Integer;
begin
  Result := FPassesUsed;
end;

procedure TNLP_SpellFixer.SetContext_(const Value_: Boolean);
begin
  FUseBigram := Value_;
end;

function TNLP_SpellFixer.Context_: Boolean;
begin
  Result := FUseBigram;
end;

function TNLP_SpellFixer.LogProb_(const Prev_, Cur_, Next_: Integer): Double;
var
  v: Double;
  uniCur, uniPrev, biA, biB: Integer;
begin
  v := VocabSize_;
  if v < 1 then
      v := 1;
  uniCur := UniCountOf_(Cur_);
  Result := Ln((uniCur + C_ALPHA_UNI) / (FChars + C_ALPHA_UNI * v));
  if FUseBigram and (Prev_ <> 0) then
    begin
      uniPrev := UniCountOf_(Prev_);
      biA := BiCountOf_(Prev_, Cur_);
      Result := Result + Ln((biA + C_ALPHA_BI) / (uniPrev + C_ALPHA_BI * v));
    end;
  if FUseBigram and (Next_ <> 0) then
    begin
      biB := BiCountOf_(Cur_, Next_);
      Result := Result + Ln((biB + C_ALPHA_BI) / (uniCur + C_ALPHA_BI * v));
    end;
end;

function TNLP_SpellFixer.Correct_(const Text_: USystemString;
  out Changes_: TNLP_FixChanges): USystemString;
var
  codes: array of Word;
  n, i, pass, changed, bestCode, prevC, nextC, mates, m, oldC: Integer;
  bestScore, curScore, gain: Double;
  mateCodes: array of Integer;
  tmp: USystemString;
begin
  SetLength(Changes_, 0);
  FPassesUsed := 0;
  Result := Text_;
  SetLength(codes, Length(Text_));
  n := TextToCodes_(Text_, codes);
  if n = 0 then
      Exit;
  SetLength(codes, n);
  SetLength(mateCodes, 8);
  for pass := 1 to FMaxPasses do
    begin
      Inc(FPassesUsed);
      changed := 0;
      for i := 0 to n - 1 do
        begin
          oldC := codes[i];
          if not NLP_IsConfusable_(oldC) then
              Continue;
          if i > 0 then
              prevC := codes[i - 1]
          else
              prevC := 0;
          if i < n - 1 then
              nextC := codes[i + 1]
          else
              nextC := 0;
          // A character whose neighbour is itself a mate is not evidence: "再再"
          // is either a stutter or a typo of a typo, and this pass has no
          // opinion about it.
          if (prevC = oldC) or (nextC = oldC) then
              Continue;
          tmp := NLP_ConfuseMates_(oldC);
          mates := 0;
          for m := 1 to Length(tmp) do
            begin
              mateCodes[mates] := Ord(tmp[m]);
              Inc(mates);
            end;
          curScore := LogProb_(prevC, oldC, nextC);
          bestCode := oldC;
          bestScore := curScore;
          for m := 0 to mates - 1 do
            if mateCodes[m] <> prevC then
              begin
                gain := LogProb_(prevC, mateCodes[m], nextC);
                if gain > bestScore + FMargin then
                  begin
                    bestCode := mateCodes[m];
                    bestScore := gain;
                  end;
              end;
          if bestCode <> oldC then
            begin
              SetLength(Changes_, Length(Changes_) + 1);
              Changes_[High(Changes_)].Pos := i + 1;
              Changes_[High(Changes_)].OldCode := oldC;
              Changes_[High(Changes_)].NewCode := bestCode;
              Changes_[High(Changes_)].Gain := bestScore - curScore;
              codes[i] := Word(bestCode);
              Inc(changed);
            end;
        end;
      if changed = 0 then
          Break;
    end;
  Result := '';
  for i := 0 to n - 1 do
      Result := Result + WideChar(codes[i]);
end;

function TNLP_SpellFixer.CorrectDetail_(const Text_: USystemString;
  out Changes_: TNLP_FixChanges; const Detail_: TListPascalString): USystemString;
var
  i: Integer;
begin
  Result := Correct_(Text_, Changes_);
  if Detail_ = nil then
      Exit;
  Detail_.Clear;
  for i := 0 to High(Changes_) do
      Detail_.Add(Format('%d 0x%x->0x%x %.2f',
        [Changes_[i].Pos, Changes_[i].OldCode, Changes_[i].NewCode,
         Changes_[i].Gain]));
end;

end.
