unit _512_CorrectCore;

{
  Demo 512 - the typo desk, engine half.  Lazarus/FPC port of
  S:\NLP_Demo\_512_NLP_SpellDesk\_512_CorrectCore.pas.

  What it is for: 509 removes noise that has exactly one reading.  A wrong
  character has two readings, so the only honest way to remove it is a model
  plus an evaluation.  This desk is that evaluation.

  Corpus: 200 sentences taken from the review corpus that ships with the
  library, never from the part the model was trained on.  Every sentence
  contains at least one word from a curated list of words that pin a
  character, for example 已经 pins 已 and 以后 pins 以.  150 sentences get one
  or two of those characters replaced by their confusable mate and the
  position is written down as truth; 50 are left correct, but still contain
  the pinning words, so "left it alone" has a denominator too.

  Three numbers, deliberately different:
    recall     planted typos that came back as the right character
    over       characters changed where nothing was planted
    clean      correct sentences that lost a character to the corrector

  Porting notes (this one is not mechanical):
  * The library counts positions in UTF-16 code units, so the whole engine
    keeps text in USystemString.  The window converts to UTF-8 only when it
    paints.  Mixing a UTF-16 offset with a UTF-8 index would compare positions
    of different grids and silently report perfect recall.
  * The sentence pool is a plain dynamic array rather than a TStringList: the
    strings are USystemString, and an LCL process must not let a TStringList
    compare strings (EOSError 6, see the 510 section of the porting KB).
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, DateUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.NLP.Correct;

const
  DOC_COUNT = 200;
  DIRTY_DOCS = 150;
  CLEAN_DOCS = 50;
  TUNE_DIRTY = 50;          // dirty documents used to pick the margin
  TUNE_CLEAN = 25;          // clean documents used to pick the margin
  MIN_CHARS = 12;
  MAX_CHARS = 140;
  TRAIN_LINES = 1000;       // per corpus file, model half
  TEST_LINES = 1600;        // read up to here, sentences come from after TRAIN

type
  TPlantRec = record
    Pos: Integer;           // 1 based position of the character
    RightCode: Integer;
    WrongCode: Integer;
    Word: USystemString;    // the pinning word, for the detail pane
  end;

  TCorrectDoc = record
    Index: Integer;
    Dirty: Boolean;
    Original: USystemString;
    Fixed: USystemString;
    Plants: array of TPlantRec;
    Restored: Integer;
    Over: Integer;
    Detail: string;         // one line per change, ASCII
    EvalSlice: Boolean;     // part of the reported half
  end;

  TCorrectCore = class
  private
    FFixer: TNLP_SpellFixer;
    FPins: array of TPlantRec;      // reused as the pin table (Pos unused)
    FPools: array of USystemString;
    FPoolCount: Integer;
    FSeed: Int64;
    FTrainMs: Integer;
    FGenMs: Integer;
    FMargin: Double;
    FTuneBest: Double;
    procedure AddPin_(const Word_, Right_, Wrong_: string);
    function NextRand_(const Max_: Integer): Integer;
    procedure LoadCorpus_(const PosFile_, NegFile_: string);
    function StrictClean_(const Line_: USystemString): Boolean;
    function PinOccurrences_(const Line_: USystemString;
      out Codes_: array of TPlantRec; out Count_: Integer): Boolean;
    procedure MeasureSet_(const EvalHalf_, UseContext_: Boolean;
      const Margin_: Double; out Plants_, Restored_, Over_, CleanBad_: Integer);
    procedure ApplyMargin_(const Value_: Double);
  public
    Ready_: Boolean;
    ErrorText: string;
    Docs: array of TCorrectDoc;
    DocCount_: Integer;
    TotalChars: Int64;
    DirtyCount_: Integer;
    CleanCount_: Integer;
    // model
    LmChars: Int64;
    LmBigrams: Integer;
    LmVocab: Integer;
    LmMs: Integer;
    PairCount: Integer;
    PinCount: Integer;
    // tuning
    Margin: Double;
    TuneMs: Integer;
    // evaluated half (dirty 75..149 plus clean 150..199)
    PlantsEval: Integer;
    RestoredEval: Integer;
    OverEval: Integer;
    CleanBadEval: Integer;
    CleanBadAll: Integer;
    // ablation: same table and rule, bigram terms off, same margin
    BaseRestored: Integer;
    BaseOver: Integer;
    BaseCleanBad: Integer;
    Ms: Integer;
    TuneLog: TStringList;
    constructor Create;
    destructor Destroy; override;
    function GenerateDocs_: Boolean;
    procedure Tune_;
    procedure RunAll_;
    // Re-runs the current model on an arbitrary text; the desk uses it to check
    // that a corrected text is a fixed point of the same corrector.
    procedure CorrectAgain_(const Text_: USystemString; out Changes_: TNLP_FixChanges);
    function PrecisionPct_: Double;
    function RecallPct_: Double;
    function F1_: Double;
    function BasePrecisionPct_: Double;
    function BaseRecallPct_: Double;
    function BaseF1_: Double;
    function SummaryLine: string;
    function ExportCsv(const FileName_: string; out Detail_: string): Boolean;
  end;

{ UTF-8 bytes -> UnicodeString and back, retagged so '=' stays bytewise.  The
  window uses the same pair; these are the only two places the encoding
  changes. }
function WideOf_(const S: string): USystemString;
function Utf8Of_(const W: USystemString): string;
{ Character accurate head of an UTF-16 string, for the one line previews. }
function UHead_(const W: USystemString; const Chars: Integer): USystemString;

implementation

const
  C_POS_FILE = 'nlp_data\corpus\clean_sentiment_pos.txt';
  C_NEG_FILE = 'nlp_data\corpus\clean_sentiment_neg.txt';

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

function UHead_(const W: USystemString; const Chars: Integer): USystemString;
begin
  if (Chars > 0) and (Length(W) > Chars) then
      Result := Copy(W, 1, Chars)
  else
      Result := W;
end;

function DataPath_(const Name_: string): string;
begin
  // Beside the executable, never an absolute path: the demo has to run from
  // wherever the reader copies it.
  Result := ExtractFilePath(ParamStr(0)) + Name_;
end;

function Trim_(const S: USystemString): USystemString;
var
  a, b: Integer;
begin
  a := 1;
  b := Length(S);
  while (a <= b) and (Ord(S[a]) <= 32) do
      Inc(a);
  while (b >= a) and (Ord(S[b]) <= 32) do
      Dec(b);
  Result := Copy(S, a, b - a + 1);
end;

constructor TCorrectCore.Create;
begin
  inherited Create;
  FFixer := TNLP_SpellFixer.Create;
  FTuneBest := 0;
  TuneLog := TStringList.Create;
  FPoolCount := 0;
end;

destructor TCorrectCore.Destroy;
begin
  FreeAndNil(FFixer);
  FreeAndNil(TuneLog);
  SetLength(FPools, 0);
  inherited Destroy;
end;

// Note: no Chinese literals for the pin table beyond the words themselves,
// which is why they are listed once here and never re-typed in the code.
procedure TCorrectCore.AddPin_(const Word_, Right_, Wrong_: string);
var
  n: Integer;
  w, r, x: USystemString;
begin
  n := Length(FPins);
  SetLength(FPins, n + 1);
  w := WideOf_(Word_);
  r := WideOf_(Right_);
  x := WideOf_(Wrong_);
  FPins[n].Pos := 0;
  FPins[n].Word := w;
  // RightCode/WrongCode hold the code points; Pos is unused in the table.
  FPins[n].RightCode := Ord(r[1]);
  FPins[n].WrongCode := Ord(x[1]);
end;

function TCorrectCore.NextRand_(const Max_: Integer): Integer;
begin
  FSeed := (FSeed * 1103515245 + 12345) and $7FFFFFFF;
  if Max_ <= 0 then
      Result := 0
  else
      Result := Integer((FSeed shr 8) mod Max_);
end;

function CodeChar_(const Code_: Integer): WideChar;
begin
  Result := WideChar(Word(Code_));
end;

// True when the strictest setting leaves the line untouched: the reference
// side of the evaluation must not carry a typo of its own.
function TCorrectCore.StrictClean_(const Line_: USystemString): Boolean;
var
  changes: TNLP_FixChanges;
begin
  FFixer.SetMargin_(8.0);
  FFixer.Correct_(Line_, changes);
  Result := Length(changes) = 0;
end;

function TCorrectCore.PinOccurrences_(const Line_: USystemString;
  out Codes_: array of TPlantRec; out Count_: Integer): Boolean;
var
  i, p, base, codePos: Integer;
begin
  Count_ := 0;
  for i := 0 to High(FPins) do
    begin
      base := 1;
      while base <= Length(Line_) do
        begin
          p := Pos(FPins[i].Word, Copy(Line_, base, MaxInt));
          if p = 0 then
              Break;
          p := base + p - 1;
          // where inside the word is the pinned character?
          codePos := Pos(CodeChar_(FPins[i].RightCode), FPins[i].Word);
          if (codePos > 0) and (Count_ <= High(Codes_)) then
            begin
              Codes_[Count_].Pos := p + codePos - 1;
              Codes_[Count_].Word := FPins[i].Word;
              Codes_[Count_].RightCode := FPins[i].RightCode;
              Codes_[Count_].WrongCode := FPins[i].WrongCode;
              Inc(Count_);
            end;
          Inc(base, p + Length(FPins[i].Word) - 1);
        end;
    end;
  Result := Count_ > 0;
end;

procedure TCorrectCore.LoadCorpus_(const PosFile_, NegFile_: string);
var
  sl: TStringList;
  i, k, n: Integer;
  line, cand: USystemString;
  occ: array [0 .. 63] of TPlantRec;
  occCount: Integer;
  start: TDateTime;

  procedure ScanFile_(const FileName_: string);
  var
    j: Integer;
    raw: string;
    w: USystemString;
  begin
    sl.LoadFromFile(FileName_, TEncoding.UTF8);
    for j := 0 to sl.Count - 1 do
      begin
        raw := sl[j];
        w := Trim_(WideOf_(raw));
        if j < TRAIN_LINES then
          begin
            if Length(w) > 0 then
                FFixer.AddText_(w);
          end
        else if (j < TEST_LINES) and (Length(w) >= MIN_CHARS) and
          (Length(w) <= MAX_CHARS) then
          begin
            if PinOccurrences_(w, occ, occCount) then
              begin
                if FPoolCount >= Length(FPools) then
                    SetLength(FPools, FPoolCount + 256);
                FPools[FPoolCount] := w;
                Inc(FPoolCount);
              end;
          end;
      end;
  end;

begin
  sl := TStringList.Create;
  FPoolCount := 0;
  SetLength(FPools, 512);
  try
    start := Now;
    ScanFile_(PosFile_);
    ScanFile_(NegFile_);
  finally
    FreeAndNil(sl);
  end;
  LmChars := FFixer.CharCount_;
  LmBigrams := FFixer.BigramCount_;
  LmVocab := FFixer.VocabSize_;
  LmMs := MilliSecondsBetween(Now, start);
end;

function TCorrectCore.GenerateDocs_: Boolean;
var
  poolIdx, i, k, n, tries, occCount, plantCount, chosen1, chosen2, chosen3: Integer;
  genTick: TDateTime;
  line, cand, original: USystemString;
  occ: array [0 .. 63] of TPlantRec;
  plants: array [0 .. 2] of TPlantRec;
  ok: Boolean;
begin
  Ready_ := False;
  ErrorText := '';
  genTick := Now;
  if not FileExists(DataPath_(C_POS_FILE)) or
     not FileExists(DataPath_(C_NEG_FILE)) then
    begin
      ErrorText := '语料文件缺失：' + C_POS_FILE;
      Exit(False);
    end;
  FSeed := 512;
  SetLength(Docs, 0);
  SetLength(Docs, DOC_COUNT);
  DocCount_ := 0;
  TotalChars := 0;
  DirtyCount_ := 0;
  CleanCount_ := 0;
  SetLength(FPins, 0);
  // ---- pin table: one curated word per character, several per pair
  AddPin_('现在', '在', '再');
  AddPin_('正在', '在', '再');
  AddPin_('存在', '在', '再');
  AddPin_('再次', '再', '在');
  AddPin_('再见', '再', '在');
  AddPin_('不再', '再', '在');
  AddPin_('做法', '做', '作');
  AddPin_('做饭', '做', '作');
  AddPin_('作业', '作', '做');
  AddPin_('作用', '作', '做');
  AddPin_('工作', '作', '做');
  AddPin_('已经', '已', '以');
  AddPin_('早已', '已', '以');
  AddPin_('以后', '以', '已');
  AddPin_('以前', '以', '已');
  AddPin_('可以', '以', '已');
  AddPin_('所以', '以', '已');
  AddPin_('立即', '即', '既');
  AddPin_('即使', '即', '既');
  AddPin_('既然', '既', '即');
  AddPin_('既定', '既', '即');
  AddPin_('检查', '查', '察');
  AddPin_('调查', '查', '察');
  AddPin_('查询', '查', '察');
  AddPin_('观察', '察', '查');
  AddPin_('警察', '察', '查');
  AddPin_('未来', '未', '末');
  AddPin_('从未', '未', '末');
  AddPin_('周末', '末', '未');
  AddPin_('期末', '末', '未');
  AddPin_('自己', '己', '已');
  AddPin_('知己', '己', '已');
  AddPin_('海拔', '拔', '拨');
  AddPin_('拨号', '拨', '拔');
  AddPin_('拨打', '拨', '拔');
  AddPin_('辨别', '辨', '辩');
  AddPin_('分辨', '辨', '辩');
  AddPin_('辩论', '辩', '辨');
  AddPin_('辩护', '辩', '辨');
  AddPin_('恢复', '复', '覆');
  AddPin_('复习', '复', '覆');
  AddPin_('重复', '复', '覆');
  AddPin_('覆盖', '覆', '复');
  AddPin_('颠覆', '覆', '复');
  AddPin_('计划', '计', '记');
  AddPin_('计算', '计', '记');
  AddPin_('统计', '计', '记');
  AddPin_('记录', '记', '计');
  AddPin_('记得', '记', '计');
  AddPin_('记忆', '记', '计');
  AddPin_('建立', '建', '健');
  AddPin_('建议', '建', '健');
  AddPin_('健康', '健', '建');
  AddPin_('健身', '健', '建');
  AddPin_('决定', '决', '绝');
  AddPin_('解决', '决', '绝');
  AddPin_('绝对', '绝', '决');
  AddPin_('拒绝', '绝', '决');
  AddPin_('成立', '立', '力');
  AddPin_('独立', '立', '力');
  AddPin_('力量', '力', '立');
  AddPin_('努力', '力', '立');
  AddPin_('能力', '力', '立');
  AddPin_('报告', '报', '抱');
  AddPin_('报纸', '报', '抱');
  AddPin_('抱歉', '抱', '报');
  AddPin_('抱怨', '抱', '报');
  AddPin_('部分', '部', '布');
  AddPin_('部门', '部', '布');
  AddPin_('内部', '部', '布');
  AddPin_('发布', '布', '部');
  AddPin_('公布', '布', '部');
  AddPin_('布置', '布', '部');
  AddPin_('得到', '到', '道');
  AddPin_('达到', '到', '道');
  AddPin_('收到', '到', '道');
  AddPin_('知道', '道', '到');
  AddPin_('道路', '道', '到');
  AddPin_('道理', '道', '到');
  AddPin_('温度', '度', '渡');
  AddPin_('程度', '度', '渡');
  AddPin_('态度', '度', '渡');
  AddPin_('过渡', '渡', '度');
  AddPin_('渡口', '渡', '度');
  AddPin_('阶段', '段', '断');
  AddPin_('手段', '段', '断');
  AddPin_('片段', '段', '断');
  AddPin_('判断', '断', '段');
  AddPin_('中断', '断', '段');
  AddPin_('诊断', '断', '段');
  AddPin_('反对', '反', '返');
  AddPin_('反应', '反', '返');
  AddPin_('相反', '反', '返');
  AddPin_('返回', '返', '反');
  AddPin_('往返', '返', '反');
  AddPin_('提供', '供', '共');
  AddPin_('供应', '供', '共');
  AddPin_('共同', '共', '供');
  AddPin_('公共', '共', '供');
  AddPin_('一共', '共', '供');
  AddPin_('关系', '关', '观');
  AddPin_('关注', '关', '观');
  AddPin_('关于', '关', '观');
  AddPin_('观点', '观', '关');
  AddPin_('参观', '观', '关');
  AddPin_('乐观', '观', '关');
  AddPin_('规划', '划', '画');
  AddPin_('划分', '划', '画');
  AddPin_('画面', '画', '划');
  AddPin_('画家', '画', '划');
  AddPin_('动画', '画', '划');
  AddPin_('环境', '环', '还');
  AddPin_('环节', '环', '还');
  AddPin_('循环', '环', '还');
  AddPin_('还是', '还', '环');
  AddPin_('还有', '还', '环');
  AddPin_('归还', '还', '环');
  AddPin_('简单', '简', '减');
  AddPin_('简历', '简', '减');
  AddPin_('减少', '减', '简');
  AddPin_('减轻', '减', '简');
  AddPin_('及时', '及', '急');
  AddPin_('涉及', '及', '急');
  AddPin_('以及', '及', '急');
  AddPin_('着急', '急', '及');
  AddPin_('紧急', '急', '及');
  AddPin_('一份', '份', '分');
  AddPin_('身份', '份', '分');
  AddPin_('月份', '份', '分');
  AddPin_('十分', '分', '份');
  AddPin_('分钟', '分', '份');
  AddPin_('分析', '分', '份');
  // 31 pairs: the five added ones need pins that really occur in the corpus,
  // otherwise the sentence pool shrinks and the plants stop being typo by
  // definition.  Every word here was counted in the shipped texts first.
  AddPin_('想象', '象', '像');
  AddPin_('好像', '像', '象');
  AddPin_('现象', '象', '像');
  AddPin_('图像', '像', '象');
  AddPin_('对象', '象', '像');
  AddPin_('必须', '须', '需');
  AddPin_('需要', '需', '须');
  AddPin_('需求', '需', '须');
  AddPin_('形式', '形', '型');
  AddPin_('形象', '形', '型');
  AddPin_('类型', '型', '形');
  AddPin_('模型', '型', '形');
  AddPin_('网站', '站', '占');
  AddPin_('车站', '站', '占');
  AddPin_('占据', '占', '站');
  AddPin_('连续', '连', '联');
  AddPin_('联系', '联', '连');
  AddPin_('连接', '连', '联');
  PinCount := Length(FPins);
  PairCount := NLP_ConfuseCount_;

  FFixer.Reset_;
  FFixer.SetContext_(True);
  LoadCorpus_(DataPath_(C_POS_FILE), DataPath_(C_NEG_FILE));
  if LmChars < 1000 then
    begin
      ErrorText := Format('语言模型太小：%d 字（需要至少 1000）', [LmChars]);
      Exit(False);
    end;

  // ---- pick sentences: 150 dirty, 50 clean, all from the held out pool
  poolIdx := 0;
  for i := 0 to DOC_COUNT - 1 do
    begin
      Docs[i].Index := i;
      Docs[i].Dirty := i < DIRTY_DOCS;
      Docs[i].EvalSlice := ((i >= TUNE_DIRTY) and (i < DIRTY_DOCS)) or
        ((i >= DIRTY_DOCS + TUNE_CLEAN) and (i < DOC_COUNT));
      SetLength(Docs[i].Plants, 0);
      Docs[i].Restored := 0;
      Docs[i].Over := 0;
      Docs[i].Detail := '';
      ok := False;
      tries := 0;
      while (not ok) and (tries < FPoolCount * 2) and (FPoolCount > 0) do
        begin
          // Two review sentences make one text, the way a real ticket reads.
          // Longer texts also carry two or three plants, which a single 30
          // character sentence cannot.
          line := '';
          while Length(line) < 44 do
            begin
              if poolIdx >= FPoolCount then
                  poolIdx := 0;
              cand := FPools[poolIdx];
              Inc(poolIdx);
              Inc(tries);
              if (Length(line) + Length(cand) > MAX_CHARS) then
                begin
                  if line = '' then
                      line := cand;
                  Break;
                end;
              line := line + cand;
              if tries > FPoolCount * 2 then
                  Break;
            end;
          PinOccurrences_(line, occ, occCount);
          if occCount < 1 then
              Continue;
          // A reference line must not already contain a wrong character.  The
          // strictest setting is the filter: if it still changes something, the
          // corpus itself misspells that line and it cannot serve as a clean
          // example (three such lines were found the first time: 部份 / 不象 /
          // 想像).
          if not StrictClean_(line) then
              Continue;
          if not Docs[i].Dirty then
            begin
              // clean document: keep it exactly as it is, plants are empty
              Docs[i].Original := line;
              ok := True;
              Break;
            end;
          // dirty: one to three plants that do not overlap, each a different
          // pair, so a document can carry a harder case without ambiguity
          chosen1 := NextRand_(occCount);
          plants[0] := occ[chosen1];
          plantCount := 1;
          chosen2 := NextRand_(occCount);
          if (chosen2 >= 0) and (occCount > 1) and
             (Abs(occ[chosen2].Pos - plants[0].Pos) >= 2) then
            begin
              plants[1] := occ[chosen2];
              plantCount := 2;
              chosen3 := NextRand_(occCount);
              if (chosen3 >= 0) and (occCount > 2) and
                 (Abs(occ[chosen3].Pos - plants[0].Pos) >= 2) and
                 (Abs(occ[chosen3].Pos - plants[1].Pos) >= 2) then
                begin
                  plants[2] := occ[chosen3];
                  plantCount := 3;
                end;
            end;
          original := line;
          for k := 0 to plantCount - 1 do
            begin
              if (plants[k].Pos <= Length(original)) and
                 (Ord(original[plants[k].Pos]) = plants[k].RightCode) then
                begin
                  original := Copy(original, 1, plants[k].Pos - 1) +
                    CodeChar_(plants[k].WrongCode) +
                    Copy(original, plants[k].Pos + 1, MaxInt);
                end
              else
                begin
                  plantCount := k;
                  Break;
                end;
            end;
          if plantCount = 0 then
              Continue;
          SetLength(Docs[i].Plants, plantCount);
          for k := 0 to plantCount - 1 do
              Docs[i].Plants[k] := plants[k];
          Docs[i].Original := original;
          ok := True;
        end;
      if not ok then
        begin
          ErrorText := '语料池不够：第 ' + IntToStr(i) + ' 篇找不到可植入的句子';
          Exit(False);
        end;
      Inc(TotalChars, Length(Docs[i].Original));
      if Docs[i].Dirty then
          Inc(DirtyCount_)
      else
          Inc(CleanCount_);
    end;
  DocCount_ := DOC_COUNT;
  FGenMs := MilliSecondsBetween(Now, genTick);
  Ready_ := True;
  Result := True;
end;

procedure TCorrectCore.MeasureSet_(const EvalHalf_, UseContext_: Boolean;
  const Margin_: Double; out Plants_, Restored_, Over_, CleanBad_: Integer);
var
  i, k, j, pos: Integer;
  changes: TNLP_FixChanges;
  fixedText: USystemString;
  hit: Boolean;
begin
  Plants_ := 0;
  Restored_ := 0;
  Over_ := 0;
  CleanBad_ := 0;
  FFixer.SetMargin_(Margin_);
  FFixer.SetContext_(UseContext_);
  for i := 0 to DOC_COUNT - 1 do
    begin
      if Docs[i].EvalSlice <> EvalHalf_ then
          Continue;
      if not Docs[i].Dirty then
        begin
          fixedText := FFixer.Correct_(Docs[i].Original, changes);
          Inc(CleanBad_, Length(changes));
          Continue;
        end;
      Inc(Plants_, Length(Docs[i].Plants));
      fixedText := FFixer.Correct_(Docs[i].Original, changes);
      for k := 0 to High(changes) do
        begin
          pos := changes[k].Pos;
          hit := False;
          for j := 0 to High(Docs[i].Plants) do
            if (Docs[i].Plants[j].Pos = pos) and
               (changes[k].NewCode = Docs[i].Plants[j].RightCode) then
              begin
                hit := True;
                Break;
              end;
          if hit then
              Inc(Restored_)
          else
              Inc(Over_);
        end;
    end;
end;

procedure TCorrectCore.ApplyMargin_(const Value_: Double);
var
  plants, restored, over, cleanBad, i, k, pos, j: Integer;
  changes: TNLP_FixChanges;
  fixedText: USystemString;
  hit: Boolean;
begin
  FFixer.SetMargin_(Value_);
  FFixer.SetContext_(True);
  PlantsEval := 0;
  RestoredEval := 0;
  OverEval := 0;
  CleanBadEval := 0;
  CleanBadAll := 0;
  for i := 0 to DOC_COUNT - 1 do
    begin
      // every document is corrected once so the detail pane has its text
      fixedText := FFixer.Correct_(Docs[i].Original, changes);
      Docs[i].Fixed := fixedText;
      Docs[i].Restored := 0;
      Docs[i].Over := 0;
      Docs[i].Detail := '';
      for k := 0 to High(changes) do
        Docs[i].Detail := Docs[i].Detail + Format('%d:%d->%d %.2f;',
          [changes[k].Pos, changes[k].OldCode, changes[k].NewCode,
           changes[k].Gain]);
      if Docs[i].Dirty then
        begin
          for k := 0 to High(changes) do
            begin
              pos := changes[k].Pos;
              hit := False;
              for j := 0 to High(Docs[i].Plants) do
                if (Docs[i].Plants[j].Pos = pos) and
                   (changes[k].NewCode = Docs[i].Plants[j].RightCode) then
                  begin
                    hit := True;
                    Break;
                  end;
              if hit then
                  Inc(Docs[i].Restored)
              else
                  Inc(Docs[i].Over);
            end;
        end
      else
        begin
          Inc(Docs[i].Over, Length(changes));
          Inc(CleanBadAll, Length(changes));
        end;
      if not Docs[i].EvalSlice then
          Continue;
      if Docs[i].Dirty then
        begin
          Inc(PlantsEval, Length(Docs[i].Plants));
          Inc(RestoredEval, Docs[i].Restored);
          Inc(OverEval, Docs[i].Over);
        end
      else
          Inc(CleanBadEval, Length(changes));
    end;
end;

procedure TCorrectCore.Tune_;
var
  m, bestF1, f1, p, r: Double;
  plants, restored, over, cleanBad, den: Integer;
  bestMargin: Double;
  start: TDateTime;
begin
  start := Now;
  TuneLog.Clear;
  bestMargin := 0.5;
  bestF1 := -1;
  m := 0.5;
  while m <= 8.001 do
    begin
      MeasureSet_(False, True, m, plants, restored, over, cleanBad);
      TuneLog.Add(Format('m=%.2f plants=%d rest=%d over=%d clean=%d',
        [m, plants, restored, over, cleanBad]));
      den := restored + over + cleanBad;
      if den = 0 then
          p := 0
      else
          p := restored * 100.0 / den;
      if plants = 0 then
          r := 0
      else
          r := restored * 100.0 / plants;
      if p + r = 0 then
          f1 := 0
      else
          f1 := 2 * p * r / (p + r);
      // A tie is settled towards the larger margin: fewer characters touched
      // for the same F1 is the better corrector.
      if (f1 > bestF1 + 1E-9) or
         ((Abs(f1 - bestF1) <= 1E-9) and (m > bestMargin)) then
        begin
          bestF1 := f1;
          bestMargin := m;
        end;
      m := m + 0.5;
    end;
  Margin := bestMargin;
  FTuneBest := bestF1;
  ApplyMargin_(Margin);
  // The ablation: same table, same rule, same margin, bigram terms switched off.
  FFixer.SetContext_(False);
  MeasureSet_(True, False, Margin, plants, restored, over, cleanBad);
  BaseRestored := restored;
  BaseOver := over;
  BaseCleanBad := cleanBad;
  FFixer.SetContext_(True);
  TuneMs := MilliSecondsBetween(Now, start);
end;

procedure TCorrectCore.RunAll_;
var
  start: TDateTime;
begin
  start := Now;
  Tune_;
  Ms := FGenMs + MilliSecondsBetween(Now, start);
end;

procedure TCorrectCore.CorrectAgain_(const Text_: USystemString;
  out Changes_: TNLP_FixChanges);
begin
  FFixer.SetContext_(True);
  FFixer.Correct_(Text_, Changes_);
end;

function TCorrectCore.PrecisionPct_: Double;
var
  den: Integer;
begin
  den := RestoredEval + OverEval + CleanBadEval;
  if den = 0 then
      Result := 0.0
  else
      Result := RestoredEval * 100.0 / den;
end;

function TCorrectCore.RecallPct_: Double;
begin
  if PlantsEval = 0 then
      Result := 0.0
  else
      Result := RestoredEval * 100.0 / PlantsEval;
end;

function TCorrectCore.F1_: Double;
var
  p, r: Double;
begin
  p := PrecisionPct_;
  r := RecallPct_;
  if p + r = 0 then
      Result := 0.0
  else
      Result := 2 * p * r / (p + r);
end;

function TCorrectCore.BasePrecisionPct_: Double;
var
  den: Integer;
begin
  den := BaseRestored + BaseOver + BaseCleanBad;
  if den = 0 then
      Result := 0.0
  else
      Result := BaseRestored * 100.0 / den;
end;

function TCorrectCore.BaseRecallPct_: Double;
var
  den: Integer;
begin
  den := PlantsEval;
  if den = 0 then
      Result := 0.0
  else
      Result := BaseRestored * 100.0 / den;
end;

function TCorrectCore.BaseF1_: Double;
var
  p, r: Double;
begin
  p := BasePrecisionPct_;
  r := BaseRecallPct_;
  if p + r = 0 then
      Result := 0.0
  else
      Result := 2 * p * r / (p + r);
end;

function TCorrectCore.SummaryLine: string;
begin
  Result := Format
    ('%d 篇（脏 %d / 干净 %d）· 评估段 %d 篇 · 植入 %d 处，还原 %d · 多改 %d · 干净句被改 评估 %d / 全量 %d · P %.1f%% / R %.1f%% / F1 %.2f · 不用上下文 F1 %.2f · 阈值 %.2f · %d ms',
    [DocCount_, DirtyCount_, CleanCount_, DirtyCount_, PlantsEval,
      RestoredEval, OverEval, CleanBadEval, CleanBadAll,
      PrecisionPct_, RecallPct_, F1_, BaseF1_, Margin, Ms]);
end;

function TCorrectCore.ExportCsv(const FileName_: string; out Detail_: string): Boolean;
var
  sl: TStringList;
  i: Integer;
begin
  Result := False;
  Detail_ := '';
  sl := TStringList.Create;
  try
    sl.Add('序号,是否脏,植入,还原,多改,原文,纠正后,变更');
    for i := 0 to DOC_COUNT - 1 do
      begin
        sl.Add(Format('%d,%s,%d,%d,%d,"%s","%s","%s"',
          [Docs[i].Index, BoolToStr(Docs[i].Dirty, True),
           Length(Docs[i].Plants), Docs[i].Restored, Docs[i].Over,
           StringReplace(Utf8Of_(Docs[i].Original), '"', '''', [rfReplaceAll]),
           StringReplace(Utf8Of_(Docs[i].Fixed), '"', '''', [rfReplaceAll]),
           StringReplace(Docs[i].Detail, '"', '''', [rfReplaceAll])]));
      end;
    try
      sl.SaveToFile(FileName_, TEncoding.UTF8);
      Result := FileExists(FileName_);
    except
      on E: Exception do
          Detail_ := E.Message;
    end;
  finally
    FreeAndNil(sl);
  end;
end;

end.
