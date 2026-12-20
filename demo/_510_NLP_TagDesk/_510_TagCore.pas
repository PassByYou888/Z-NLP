unit _510_TagCore;

{
  NLP demo 510 - topic tag desk, model side.

  Lazarus/FPC port of _510_TagCore.pas from the Delphi VCL project
  S:\NLP_Demo\_510_NLP_TagDesk.

  What the desk does
  ------------------
  Two hundred support messages are generated from six phrasings per tag, so the
  corpus is known good and every number below is reproducible.  Sixteen of the
  forty eight phrasings deliberately avoid the tag's own keyword, which is the
  only place a learned word list can beat the hand written keyword baseline.

  The model is deliberately small and explainable: single CJK characters plus
  their character bigrams, one counter set per tag, and a per term log ratio
  P(term|tag) / P(term|background).  Each tag keeps its twelve strongest terms as
  a profile; a document scores a tag by how many profile terms it contains.  The
  threshold and the margin (how far a second tag may trail the first) are swept
  on the training half only.

  FPC porting notes (measured on this machine, see Q:\Porting_KB\13_nlp_port.md)
  ------------------------------------------------------------------------------
  * FPC's string is UTF-8 bytes, so Delphi's "for C in Text do" over UTF-16
    Char silently produces one feature per byte here.  Every character walk in
    this unit goes through StepAt_ / AddFeat_, which respect UTF-8 lead bytes.
  * No TStringList is used for lookup.  LCL installs a UTF-8 widestring manager
    and the RTL comparison helpers (AnsiCompareStr / AnsiCompareText) fail
    inside Win32 on this machine, raising EOSError 6 (ERROR_INVALID_HANDLE) the
    moment two different CJK strings are compared - measured with probe510c.
    TNameSet below is a plain byte-compare set instead.
  * The feature list of a document depends only on its text, so it is cached
    once per generated document instead of being rebuilt inside every Hits_
    call.  Same arithmetic, roughly forty times less work during the threshold
    sweep, which is what keeps the whole self test under the 5 s budget.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes,
  { SaveUtf8Text: the CSV must be UTF-8 with the same line endings the rest of
    the suite writes, and the kit already owns that decision. }
  NLPDemo.Kit;

const
  TAG_COUNT = 8;
  DOC_COUNT = 200;
  MAX_TAGS_PER_DOC = 3;
  PROFILE_TERMS = 12;

type
  TTagKind = (tkLogistics, tkRefund, tkQuality, tkInvoice,
    tkAccount, tkInstall, tkPrice, tkAfterSales);

  TTagSet = set of TTagKind;

  TTagDoc = record
    Index: Integer;
    Text: string;
    Truth: TTagSet;
    Pred: TTagSet;
    IsTrain: Boolean;
    { Raw profile hit counts, one per tag: what the detail pane prints. }
    Scores: array [0 .. TAG_COUNT - 1] of Double;
  end;

  TTagStat = record
    Tag: TTagKind;
    TrainDocs: Integer;
    TestTruth: Integer;
    Hits: Integer;
    Predicted: Integer;
    Precision: Double;
    Recall: Double;
    F1: Double;
  end;

  { Sorted, duplicate free set of UTF-8 strings compared byte for byte.

    Not a TStringList with Sorted := True, and the reason is measured, not
    stylistic: LCL installs a UTF-8 widestring manager, and on FPC 3.2.2/Windows
    the RTL comparison helpers it provides (AnsiCompareStr / AnsiCompareText)
    fail inside Win32 and raise EOSError 6 (ERROR_INVALID_HANDLE) as soon as two
    different CJK strings are compared.  CaseSensitive does not help - both
    branches end in the same manager.  CompareStr is a plain byte compare with
    no manager involved, so it is safe, and for UTF-8 feature strings a byte
    compare is exactly the ordering we want.

    Storage stays an unsorted TStringList (Insert never compares), and the order
    is maintained by our own binary search. }
  TNameSet = class
  private
    FItems: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    function Count: Integer;
    function Item(const Index: Integer): string;
    { True when S is present; Index is then its position. }
    function Find(const S: string; out Index: Integer): Boolean;
    { True when S was inserted (False when it was already there). }
    function Add(const S: string): Boolean;
  end;

  TTagCore = class
  private
    FReady: Boolean;
    { Sorted unique feature strings of the training half. }
    FTerms: TNameSet;
    { term x tag counts, and the background counts over the whole train half. }
    FCounts: array [TTagKind] of array of Integer;
    FTotal: array [TTagKind] of Integer;
    FTrainTagCount: array [TTagKind] of Integer;
    FBg: array of Integer;
    FBgTotal: Integer;
    FDocs: array of TTagDoc;
    { Cached feature list per document, see the porting note above. }
    FFeat: array of TNameSet;
    { Twelve learned terms per tag, sorted so Find can be used. }
    FProfiles: array [TTagKind] of TNameSet;
    FThr: Double;
    FMargin: Double;
    procedure ClearDocs;
    procedure AddFeat_(const Text_: string; const List_: TNameSet);
    function TermId_(const Term_: string): Integer;
    function Hits_(const Index: Integer; const Tag_: TTagKind): Double;
    procedure CollectDictionary;
    procedure BuildProfiles;
    { P(term|tag) / P(term|background), smoothed: the only number the profile
      ranking is based on. }
    function Ratio_(const Tag_: TTagKind; const Id: Integer): Double;
    { Best unused term of one document, or -1 when the document adds nothing. }
    function BestTermInDoc_(const Tag_: TTagKind; const Profile: TNameSet;
      const DocIndex: Integer; out TermId: Integer): Double;
    { Best unused term over the whole dictionary. }
    function BestTermOverall_(const Tag_: TTagKind; const Profile: TNameSet;
      out TermId: Integer): Double;
    procedure PredictWith_(const Threshold_, Margin_: Double);
    function BaselineOf_(const Index: Integer): TTagSet;
    function HasKeyword_(const Text_: string; const Tag_: TTagKind): Boolean;
    function NoKeySent_(const Tag_: TTagKind; const Nth_: Integer): Integer;
  public
    DocCount_: Integer;
    TrainCount_: Integer;
    TestCount_: Integer;
    Threshold_: Double;
    Margin_: Double;
    MicroP: Double;
    MicroR: Double;
    MicroF1: Double;
    BaseMicroF1: Double;
    BaseP: Double;
    BaseR: Double;
    { Test documents whose truth is the empty set (chatter). }
    UntaggedTest: Integer;
    UntaggedAbstained: Integer;
    UntaggedBaseline: Integer;
    { Test documents that carry at least one tag, and how many of them the model
      answered at all.  TaggedTestDocs_ is known right after GenerateDocs, the
      two below only after Measure. }
    TaggedTestDocs_: Integer;
    TaggedTest: Integer;
    PredictedTagged: Integer;
    { Truth tags whose own keyword never appears: the baseline cannot see them,
      so this is the only place a learned model can win outright. }
    NoKeyTruth: Integer;
    NoKeyHits: Integer;
    Ms: Integer;
    constructor Create;
    destructor Destroy; override;
    property Ready_: Boolean read FReady;
    function Init(out Detail: string): Boolean;
    procedure GenerateDocs;
    procedure TrainModel;
    function TuneThreshold: Double;
    procedure Measure;
    procedure RunAll;
    function TagName_(const Tag_: TTagKind): string;
    function TagSetText_(const Set_: TTagSet): string;
    function TruthText_(const Index: Integer): string;
    function PredText_(const Index: Integer): string;
    function IsCorrect_(const Index: Integer): Boolean;
    function Stat_(const Tag_: TTagKind): TTagStat;
    function ScoreOf_(const Index: Integer; const Tag_: TTagKind): Double;
    function TestDocGrid_(const TestRow: Integer): Integer;
    function DocAt_(const Index: Integer): TTagDoc;
    function ProfileCount_(const Tag_: TTagKind): Integer;
    { Size of the learned feature dictionary (training half only). }
    function VocabSize_: Integer;
    { The profile terms this document actually contains, for the detail pane:
      the reason a tag scored what it scored, spelled out. }
    function HitTerms_(const Index: Integer; const Tag_: TTagKind;
      const Limit_: Integer): string;
    { The whole learned word list of one tag, space separated. }
    function ProfileText_(const Tag_: TTagKind): string;
    function ExportCsv(const FileName: string; out Detail: string): Boolean;
  end;

{ Byte length of the UTF-8 character starting at I (1 based); 1 when I is past
  the end or the byte is a stray continuation byte. }
function StepAt_(const S: string; const I: Integer): Integer;
{ Characters, not bytes: FPC Length counts bytes, three per CJK character. }
function CharCount_(const S: string): Integer;
{ First MaxChars characters of S, cut at a UTF-8 lead byte boundary. }
function Utf8Head_(const S: string; const MaxChars: Integer): string;

implementation

const
  TAG_NAMES: array [TTagKind] of string =
    ('物流', '退款', '质量', '发票', '账号', '安装', '价格', '售后');

  { The baseline every tagger has to beat: the naive list a support team would
    write first.  Space separated on purpose, one list per tag. }
  TAG_KEYS: array [TTagKind] of string =
    ('物流 快递 包裹 发货 送到',
     '退款 退货 退钱 原路 退回',
     '质量 做工 材质 坏了 破损',
     '发票 开票 抬头 税号 报销',
     '账号 登录 密码 验证码 绑定',
     '安装 装配 说明书 螺丝 装好',
     '价格 多少钱 优惠 折扣 贵',
     '售后 保修 维修 换货 客服');

  { Six phrasings per tag.  At least two never contain a baseline keyword,
    because those two are the point of the desk. }
  TAG_SENTS: array [TTagKind, 0 .. 5] of string =
    (('包裹已经在路上了，预计明天送到。',
      '快递三天没有更新，麻烦查一下。',
      '发货之后一直没有物流信息。',
      '东西还在中转站，能不能催一下。',
      '送货的小哥说放门口了。',
      '单号发我一下，我自己查。'),
     ('我要申请退款，原路退回就行。',
      '退货的地址在哪里。',
      '钱什么时候退回来。',
      '不想要了，帮我取消订单。',
      '已经寄回去了，麻烦处理退款。',
      '这笔钱能原路返回吗。'),
     ('质量太差，一捏就变形。',
      '做工粗糙，边角有毛刺。',
      '材质不行，用了两天就坏了。',
      '拆开就是破的，没法用。',
      '和图片不一样，感觉很廉价。',
      '用了一周就散架了。'),
     ('发票什么时候能开。',
      '开票信息我发你，抬头和税号都有。',
      '需要报销，麻烦补一张发票。',
      '电子发票发我邮箱。',
      '这个订单能开票吗。',
      '财务说凭证不合格，要重新开。'),
     ('账号登录不上，一直提示错误。',
      '密码忘了，怎么找回。',
      '验证码收不到。',
      '换手机之后绑定失败了。',
      '能不能帮我改一下手机号。',
      '同一个号在别的设备上被踢下线。'),
     ('安装说明书看不懂。',
      '螺丝少了两颗，装不上。',
      '装好之后一直晃。',
      '这个需要几个人一起抬。',
      '按视频装的，还是不对。',
      '配件对不上，装不起来。'),
     ('价格比别家贵。',
      '多少钱，有优惠吗。',
      '能不能给个折扣。',
      '刚买就降价了。',
      '这个价位不值。',
      '活动价和页面不一样。'),
     ('售后电话打不通。',
      '保修期内坏了，怎么维修。',
      '想换货，售后让我等通知。',
      '客服一直不回复。',
      '修了两次还是老问题。',
      '过了保修还能修吗。'));

  { The documents nobody should tag: niceties with no topic at all. }
  CHATTER: array [0 .. 7] of string =
    ('你好，在吗。',
     '收到，谢谢。',
     '稍等我看一下。',
     '好的，没问题。',
     '请问你们几点下班。',
     '我在外面，晚上回你。',
     '嗯嗯，明白了。',
     '辛苦了。');

function StepAt_(const S: string; const I: Integer): Integer;
var
  lead: Integer;
begin
  if (I < 1) or (I > Length(S)) then
      Exit(1);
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
      Result := 1;      // continuation byte: never advance into a character
  if (I + Result - 1) > Length(S) then
      Result := 1;
end;

function CharCount_(const S: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  i := 1;
  while i <= Length(S) do
    begin
      Inc(i, StepAt_(S, i));
      Inc(Result);
    end;
end;

function Utf8Head_(const S: string; const MaxChars: Integer): string;
var
  i, n: Integer;
begin
  i := 1;
  n := 0;
  while (i <= Length(S)) and (n < MaxChars) do
    begin
      Inc(i, StepAt_(S, i));
      Inc(n);
    end;
  if i > Length(S) + 1 then
      i := Length(S) + 1;
  Result := Copy(S, 1, i - 1);
end;

{ Three byte slice starting with a CJK lead byte wide enough to cover
  U+4E00..U+9FFF, which is every character in this corpus. }
function IsCJKSlice_(const S: string; const Step: Integer): Boolean;
var
  lead: Integer;
begin
  Result := False;
  if (Step <> 3) or (Length(S) < 3) then
      Exit;
  lead := Ord(S[1]);
  Result := (lead >= $E4) and (lead <= $E9);
end;

{ How many of the space separated keywords appear in Text_.  One place, so the
  baseline, HasKeyword_ and the no-keyword sample search cannot drift apart. }
function KeywordHitCount_(const Keys, Text_: string): Integer;
var
  p: Integer;
  rest, word: string;
begin
  Result := 0;
  rest := Keys;
  while Length(rest) > 0 do
    begin
      p := Pos(' ', rest);
      if p = 0 then
        begin
          word := rest;
          rest := '';
        end
      else
        begin
          word := Copy(rest, 1, p - 1);
          rest := Copy(rest, p + 1, MaxInt);
        end;
      if (word <> '') and (Pos(word, Text_) > 0) then
          Inc(Result);
    end;
end;


function SameTagSet_(const A, B: TTagSet): Boolean;
begin
  Result := A = B;
end;

constructor TNameSet.Create;
begin
  inherited Create;
  { Sorted stays False on purpose: an unsorted TStringList never compares two
    of its strings, which is what keeps the RTL comparison defect out of the
    picture.  Order is maintained by Find/Add below. }
  FItems := TStringList.Create;
end;

destructor TNameSet.Destroy;
begin
  FItems.Free;
  inherited Destroy;
end;

procedure TNameSet.Clear;
begin
  FItems.Clear;
end;

function TNameSet.Count: Integer;
begin
  Result := FItems.Count;
end;

function TNameSet.Item(const Index: Integer): string;
begin
  Result := FItems[Index];
end;

function TNameSet.Find(const S: string; out Index: Integer): Boolean;
var
  lo, hi, mid, c: Integer;
begin
  lo := 0;
  hi := FItems.Count - 1;
  while lo <= hi do
    begin
      mid := (lo + hi) shr 1;
      c := CompareStr(FItems[mid], S);   // byte compare, no widestring manager
      if c = 0 then
        begin
          Index := mid;
          Exit(True);
        end;
      if c < 0 then
          lo := mid + 1
      else
          hi := mid - 1;
    end;
  Index := lo;
  Result := False;
end;

function TNameSet.Add(const S: string): Boolean;
var
  at: Integer;
begin
  if Find(S, at) then
      Exit(False);
  FItems.Insert(at, S);
  Result := True;
end;

constructor TTagCore.Create;
var
  t: Integer;
begin
  inherited Create;
  FTerms := TNameSet.Create;
  for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
      FProfiles[TTagKind(t)] := TNameSet.Create;
  FReady := False;
  FThr := 2;
  FMargin := 1.0;
end;

destructor TTagCore.Destroy;
var
  t: Integer;
begin
  ClearDocs;
  for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
      FreeAndNil(FProfiles[TTagKind(t)]);
  FreeAndNil(FTerms);
  inherited Destroy;
end;

procedure TTagCore.ClearDocs;
var
  i: Integer;
begin
  for i := 0 to High(FFeat) do
      FreeAndNil(FFeat[i]);
  SetLength(FFeat, 0);
  SetLength(FDocs, 0);
  DocCount_ := 0;
  TrainCount_ := 0;
  TestCount_ := 0;
end;

function TTagCore.Init(out Detail: string): Boolean;
begin
  FReady := (TAG_COUNT = 8) and (Length(TAG_SENTS[tkLogistics, 0]) > 0) and
    (CharCount_('物流') = 2);
  Detail := 'tags=8 docs=' + IntToStr(DOC_COUNT);
  Result := FReady;
end;

function TTagCore.TagName_(const Tag_: TTagKind): string;
begin
  Result := TAG_NAMES[Tag_];
end;

function TTagCore.TagSetText_(const Set_: TTagSet): string;
var
  t: TTagKind;
  first: Boolean;
begin
  Result := '';
  first := True;
  for t := Low(TTagKind) to High(TTagKind) do
    if t in Set_ then
      begin
        if not first then
            Result := Result + ' ';
        Result := Result + TAG_NAMES[t];
        first := False;
      end;
  if Result = '' then
      Result := '(无)';
end;

function TTagCore.TruthText_(const Index: Integer): string;
begin
  Result := TagSetText_(FDocs[Index].Truth);
end;

function TTagCore.PredText_(const Index: Integer): string;
begin
  Result := TagSetText_(FDocs[Index].Pred);
end;

function TTagCore.IsCorrect_(const Index: Integer): Boolean;
begin
  Result := SameTagSet_(FDocs[Index].Truth, FDocs[Index].Pred);
end;

function TTagCore.ScoreOf_(const Index: Integer; const Tag_: TTagKind): Double;
begin
  Result := FDocs[Index].Scores[Ord(Tag_)];
end;

function TTagCore.DocAt_(const Index: Integer): TTagDoc;
begin
  { Whole record assignment: no field is left holding a stale value from the
    caller's previous look (507 lesson about hidden return slots). }
  Result := FDocs[Index];
end;

function TTagCore.ProfileCount_(const Tag_: TTagKind): Integer;
begin
  Result := FProfiles[Tag_].Count;
end;

function TTagCore.VocabSize_: Integer;
begin
  Result := FTerms.Count;
end;

function TTagCore.HitTerms_(const Index: Integer; const Tag_: TTagKind;
  const Limit_: Integer): string;
var
  j, found, n: Integer;
begin
  Result := '';
  n := 0;
  for j := 0 to FFeat[Index].Count - 1 do
    begin
      if n >= Limit_ then
          Break;
      if FProfiles[Tag_].Find(FFeat[Index].Item(j), found) then
        begin
          if Result <> '' then
              Result := Result + ' ';
          Result := Result + FFeat[Index].Item(j);
          Inc(n);
        end;
    end;
  if Result = '' then
      Result := '(无)';
end;

function TTagCore.ProfileText_(const Tag_: TTagKind): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to FProfiles[Tag_].Count - 1 do
    begin
      if Result <> '' then
          Result := Result + ' ';
      Result := Result + FProfiles[Tag_].Item(i);
    end;
  if Result = '' then
      Result := '(空)';
end;

function TTagCore.TestDocGrid_(const TestRow: Integer): Integer;
var
  i, seen: Integer;
begin
  Result := -1;
  seen := 0;
  for i := 0 to High(FDocs) do
    if not FDocs[i].IsTrain then
      begin
        if seen = TestRow then
            Exit(i);
        Inc(seen);
      end;
end;

procedure TTagCore.GenerateDocs;
var
  i, t1, t2, rep, idx, chatIdx: Integer;
  s: string;
  set_: TTagSet;
begin
  ClearDocs;
  TaggedTestDocs_ := 0;
  { Layout: twenty documents per tag, interleaved so the list reads tag by tag,
    then forty chatter documents.  Train and test are ten and ten inside each
    tag: an "even index / odd index" split lines up with the tag cycle and would
    leave half of the tags with no training text at all. }
  SetLength(FDocs, DOC_COUNT);
  SetLength(FFeat, DOC_COUNT);
  DocCount_ := DOC_COUNT;
  TrainCount_ := 0;
  TestCount_ := 0;
  for rep := 0 to 19 do
    for t1 := 0 to TAG_COUNT - 1 do
      begin
        idx := rep * TAG_COUNT + t1;
        FDocs[idx].Index := idx;
        FDocs[idx].IsTrain := rep < 10;
        FDocs[idx].Truth := [];
        FDocs[idx].Pred := [];
        for t2 := 0 to TAG_COUNT - 1 do
            FDocs[idx].Scores[t2] := 0;
        set_ := [TTagKind(t1)];
        { One document in three uses only the phrasings that never mention the
          tag's own keyword: the baseline cannot see these, and they are the
          reason a learned profile is worth having. }
        if (rep mod 3) = 1 then
          begin
            s := TAG_SENTS[TTagKind(t1), NoKeySent_(TTagKind(t1), 0)] +
              TAG_SENTS[TTagKind(t1), NoKeySent_(TTagKind(t1), 1)];
          end
        else
          begin
            s := TAG_SENTS[TTagKind(t1), rep mod 6] +
              TAG_SENTS[TTagKind(t1), (rep + 3) mod 6];
            { A third of the documents carry a second tag, so the desk has to
              cope with two labels and not only one. }
            if (rep mod 3) = 0 then
              begin
                t2 := (t1 + 1 + rep mod 7) mod 8;
                if t2 = t1 then
                    t2 := (t2 + 1) mod 8;
                Include(set_, TTagKind(t2));
                s := s + TAG_SENTS[TTagKind(t2), (rep + 1) mod 6];
              end;
          end;
        FDocs[idx].Truth := set_;
        FDocs[idx].Text := s;
        if FDocs[idx].IsTrain then
            Inc(TrainCount_)
        else
          begin
            Inc(TestCount_);
            if set_ <> [] then
                Inc(TaggedTestDocs_);
          end;
      end;
  for chatIdx := 0 to 39 do
    begin
      idx := 160 + chatIdx;
      FDocs[idx].Index := idx;
      FDocs[idx].IsTrain := (chatIdx mod 2) = 0;
      FDocs[idx].Truth := [];
      FDocs[idx].Pred := [];
      for t1 := 0 to TAG_COUNT - 1 do
          FDocs[idx].Scores[t1] := 0;
      FDocs[idx].Text := CHATTER[(chatIdx div 8) mod 8] +
        CHATTER[(chatIdx div 2) mod 8];
      if FDocs[idx].IsTrain then
          Inc(TrainCount_)
      else
          Inc(TestCount_);
    end;
  { Feature lists are a pure function of the text, so build them once here. }
  for i := 0 to High(FDocs) do
    begin
      FFeat[i] := TNameSet.Create;
      AddFeat_(FDocs[i].Text, FFeat[i]);
    end;
end;

procedure TTagCore.AddFeat_(const Text_: string; const List_: TNameSet);
var
  i, step, nextStep: Integer;
  cur, nxt: string;
begin
  i := 1;
  while i <= Length(Text_) do
    begin
      step := StepAt_(Text_, i);
      cur := Copy(Text_, i, step);
      if IsCJKSlice_(cur, step) then
        begin
          List_.Add(cur);
          { Bigrams, but only across two CJK characters: a bigram that spans a
            comma would just memorise the punctuation. }
          nextStep := StepAt_(Text_, i + step);
          if (i + step) <= Length(Text_) then
            begin
              nxt := Copy(Text_, i + step, nextStep);
              if IsCJKSlice_(nxt, nextStep) then
                  List_.Add(cur + nxt);
            end;
        end;
      Inc(i, step);
    end;
end;

procedure TTagCore.CollectDictionary;
var
  i, j: Integer;
begin
  FTerms.Clear;
  { Every feature of the training half gets an id, and the byte exact set keeps
    the ids sorted.  The Delphi build also filled a document frequency array
    here and never read it, so the port drops it rather than carry dead code -
    it was in fact mis-indexed (TNameSet.Add inserts at the sorted position, so
    "Count - 1" was not the new term's slot). }
  for i := 0 to High(FDocs) do
    begin
      if not FDocs[i].IsTrain then
          Continue;
      for j := 0 to FFeat[i].Count - 1 do
          FTerms.Add(FFeat[i].Item(j));
    end;
end;

function TTagCore.TermId_(const Term_: string): Integer;
begin
  if not FTerms.Find(Term_, Result) then
      Result := -1;
end;

procedure TTagCore.TrainModel;
var
  i, j, k, id, t: Integer;
begin
  CollectDictionary;
  for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
    begin
      SetLength(FCounts[TTagKind(t)], FTerms.Count);
      for k := 0 to High(FCounts[TTagKind(t)]) do
          FCounts[TTagKind(t)][k] := 0;
      FTotal[TTagKind(t)] := 0;
      FTrainTagCount[TTagKind(t)] := 0;
    end;
  SetLength(FBg, FTerms.Count);
  for k := 0 to High(FBg) do
      FBg[k] := 0;
  FBgTotal := 0;

  { Count term in tag, and term in the whole training half (the background). }
  for i := 0 to High(FDocs) do
    begin
      if not FDocs[i].IsTrain then
          Continue;
      for j := 0 to FFeat[i].Count - 1 do
        begin
          id := TermId_(FFeat[i].Item(j));
          if id < 0 then
              Continue;
          Inc(FBg[id]);
          Inc(FBgTotal);
          for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
            if TTagKind(t) in FDocs[i].Truth then
              begin
                Inc(FCounts[TTagKind(t)][id]);
                Inc(FTotal[TTagKind(t)]);
              end;
        end;
      for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
        if TTagKind(t) in FDocs[i].Truth then
            Inc(FTrainTagCount[TTagKind(t)]);
    end;

  BuildProfiles;
end;

function TTagCore.Hits_(const Index: Integer; const Tag_: TTagKind): Double;
var
  j, found: Integer;
begin
  Result := 0;
  for j := 0 to FFeat[Index].Count - 1 do
    if FProfiles[Tag_].Find(FFeat[Index].Item(j), found) then
        Result := Result + 1;
end;

function TTagCore.Ratio_(const Tag_: TTagKind; const Id: Integer): Double;
begin
  { Rates, not raw counts: a tag is a tenth of the corpus, so raw counts would
    make every ratio look below one.  The 0.5 smoothing keeps unseen terms from
    dividing by zero. }
  Result := ((FCounts[Tag_][Id] + 0.5) / (FTotal[Tag_] + 0.5)) /
    ((FBg[Id] + 0.5) / (FBgTotal + 0.5));
end;

function TTagCore.BestTermInDoc_(const Tag_: TTagKind; const Profile: TNameSet;
  const DocIndex: Integer; out TermId: Integer): Double;
var
  j, id, found: Integer;
  score: Double;
begin
  Result := 0;
  TermId := -1;
  for j := 0 to FFeat[DocIndex].Count - 1 do
    begin
      id := TermId_(FFeat[DocIndex].Item(j));
      if id < 0 then
          Continue;
      if Profile.Find(FTerms.Item(id), found) then
          Continue;
      score := Ratio_(Tag_, id);
      if score > Result then
        begin
          Result := score;
          TermId := id;
        end;
    end;
end;

function TTagCore.BestTermOverall_(const Tag_: TTagKind; const Profile: TNameSet;
  out TermId: Integer): Double;
var
  i, found: Integer;
  score: Double;
begin
  Result := 0;
  TermId := -1;
  for i := 0 to FTerms.Count - 1 do
    begin
      if Profile.Find(FTerms.Item(i), found) then
          Continue;
      score := Ratio_(Tag_, i);
      if score > Result then
        begin
          Result := score;
          TermId := i;
        end;
    end;
end;

procedure TTagCore.BuildProfiles;
var
  t, i, id: Integer;
  score: Double;
  profile: TNameSet;
begin
  for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
    begin
      profile := FProfiles[TTagKind(t)];
      profile.Clear;
      { Pass 1, breadth.  The Delphi build ranked all terms by ratio and took
        the top twelve, which on this corpus means the single most distinctive
        phrasing eats the whole list: 质量 ended up with 做工 / 粗糙 / 毛刺 only,
        and a document written as 拆开就是破的 could never hit its own tag
        (F1 0.27 while every other tag was 0.87-0.96).  One term per training
        document of the tag first, so every phrasing gets a slot. }
      for i := 0 to High(FDocs) do
        begin
          if profile.Count >= PROFILE_TERMS then
              Break;
          if not FDocs[i].IsTrain then
              Continue;
          if not (TTagKind(t) in FDocs[i].Truth) then
              Continue;
          { A ratio of one means this document's words are no more likely in the
            tag than anywhere else: nothing learned here, move on. }
          score := BestTermInDoc_(TTagKind(t), profile, i, id);
          if (id >= 0) and (score > 1.0) then
              profile.Add(FTerms.Item(id));
        end;
      { Pass 2, depth: if the tag has fewer training documents than slots, fill
        the rest from the global ranking, exactly as the Delphi build did. }
      while profile.Count < PROFILE_TERMS do
        begin
          score := BestTermOverall_(TTagKind(t), profile, id);
          if (id < 0) or (score <= 1.0) then
              Break;
          profile.Add(FTerms.Item(id));
        end;
    end;
end;

procedure TTagCore.PredictWith_(const Threshold_, Margin_: Double);
var
  i, t, k, bestTag: Integer;
  score, top1: Double;
  chosen: TTagSet;
begin
  FThr := Threshold_;
  FMargin := Margin_;
  for i := 0 to High(FDocs) do
    begin
      for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
          FDocs[i].Scores[t] := Hits_(i, TTagKind(t));
      chosen := [];
      top1 := 0;
      for k := 0 to MAX_TAGS_PER_DOC - 1 do
        begin
          bestTag := -1;
          score := -1e9;
          for t := Ord(Low(TTagKind)) to Ord(High(TTagKind)) do
            begin
              if TTagKind(t) in chosen then
                  Continue;
              if FDocs[i].Scores[t] > score then
                begin
                  score := FDocs[i].Scores[t];
                  bestTag := t;
                end;
            end;
          if bestTag < 0 then
              Break;
          if score < Threshold_ then
              Break;
          { A second tag has to stay within reach of the first one: two tags
            sharing a "客户说" scaffold both score above zero, and only the
            stronger one is really on topic. }
          if (k > 0) and (score < Margin_ * top1) then
              Break;
          if k = 0 then
              top1 := score;
          Include(chosen, TTagKind(bestTag));
        end;
      FDocs[i].Pred := chosen;
    end;
end;

function TTagCore.NoKeySent_(const Tag_: TTagKind; const Nth_: Integer): Integer;
var
  i, seen: Integer;
begin
  Result := 0;
  seen := 0;
  for i := 0 to 5 do
    if KeywordHitCount_(TAG_KEYS[Tag_], TAG_SENTS[Tag_, i]) = 0 then
      begin
        if seen = Nth_ then
            Exit(i);
        Inc(seen);
      end;
end;

function TTagCore.HasKeyword_(const Text_: string; const Tag_: TTagKind): Boolean;
begin
  Result := KeywordHitCount_(TAG_KEYS[Tag_], Text_) > 0;
end;

function TTagCore.BaselineOf_(const Index: Integer): TTagSet;
var
  t, best, k: Integer;
  base: TTagSet;
  hitArr: array [0 .. TAG_COUNT - 1] of Integer;
begin
  base := [];
  for t := 0 to TAG_COUNT - 1 do
      hitArr[t] := KeywordHitCount_(TAG_KEYS[TTagKind(t)], FDocs[Index].Text);
  { Up to three tags, strongest first: exactly how a support team would use the
    keyword sheet, so the comparison is fair on tag count as well as on words. }
  for k := 0 to MAX_TAGS_PER_DOC - 1 do
    begin
      best := -1;
      for t := 0 to TAG_COUNT - 1 do
        if not (TTagKind(t) in base) and (hitArr[t] > 0) then
          if (best < 0) or (hitArr[t] > hitArr[best]) then
              best := t;
      if best < 0 then
          Break;
      Include(base, TTagKind(best));
    end;
  Result := base;
end;

function TTagCore.TuneThreshold: Double;
var
  cand, m: Integer;
  thr, marg, f1, bestF1, bestThr, bestMarg: Double;
  i, t, tp, fp, fn_: Integer;
begin
  bestF1 := -1;
  bestThr := 2.0;
  bestMarg := 1.0;
  { Two dials, both swept on the training half only: the absolute bar for a
    profile hit count, and how far a second tag may trail the first. }
  for cand := 1 to 6 do
    begin
      thr := cand;
      for m := 0 to 5 do
        begin
          case m of
            0: marg := 1.0;
            1: marg := 0.90;
            2: marg := 0.80;
            3: marg := 0.70;
            4: marg := 0.60;
          else
            marg := 0.50;
          end;
          PredictWith_(thr, marg);
          tp := 0;
          fp := 0;
          fn_ := 0;
          for i := 0 to High(FDocs) do
            begin
              if not FDocs[i].IsTrain then
                  Continue;
              for t := 0 to TAG_COUNT - 1 do
                begin
                  if TTagKind(t) in FDocs[i].Truth then
                    begin
                      if TTagKind(t) in FDocs[i].Pred then
                          Inc(tp)
                      else
                          Inc(fn_);
                    end
                  else if TTagKind(t) in FDocs[i].Pred then
                      Inc(fp);
                end;
            end;
          if (2 * tp + fp + fn_) = 0 then
              f1 := 0
          else
              f1 := 2 * tp / (2 * tp + fp + fn_);
          if f1 > bestF1 then
            begin
              bestF1 := f1;
              bestThr := thr;
              bestMarg := marg;
            end;
        end;
    end;
  { Predict once more with the winner: the sweep left the last candidate in
    place, and that is not necessarily the one that won. }
  Margin_ := bestMarg;
  PredictWith_(bestThr, bestMarg);
  Result := bestThr;
end;

procedure TTagCore.RunAll;
begin
  GenerateDocs;
  TrainModel;
  Threshold_ := TuneThreshold;
  Measure;
end;

procedure TTagCore.Measure;
var
  i, t, tp, fp, fn_: Integer;
  tpB, fpB, fnB, n: Integer;
  base: TTagSet;
begin
  tp := 0; fp := 0; fn_ := 0;
  tpB := 0; fpB := 0; fnB := 0;
  UntaggedTest := 0;
  UntaggedAbstained := 0;
  UntaggedBaseline := 0;
  NoKeyTruth := 0;
  NoKeyHits := 0;
  TaggedTest := 0;
  PredictedTagged := 0;
  for i := 0 to High(FDocs) do
    begin
      if FDocs[i].IsTrain then
          Continue;
      base := BaselineOf_(i);
      for t := 0 to TAG_COUNT - 1 do
        begin
          if TTagKind(t) in FDocs[i].Truth then
            begin
              if TTagKind(t) in FDocs[i].Pred then
                  Inc(tp)
              else
                  Inc(fn_);
              if TTagKind(t) in base then
                  Inc(tpB)
              else
                  Inc(fnB);
            end
          else
            begin
              if TTagKind(t) in FDocs[i].Pred then
                  Inc(fp);
              if TTagKind(t) in base then
                  Inc(fpB);
            end;
        end;
      if FDocs[i].Truth = [] then
        begin
          Inc(UntaggedTest);
          if FDocs[i].Pred = [] then
              Inc(UntaggedAbstained);
          if base = [] then
              Inc(UntaggedBaseline);
        end
      else
        begin
          Inc(TaggedTest);
          if FDocs[i].Pred <> [] then
              Inc(PredictedTagged);
          { Truth tags whose keyword list never fires: the baseline misses them
            by construction, so whether the model found them is the only
            comparison that separates the two. }
          for t := 0 to TAG_COUNT - 1 do
            if TTagKind(t) in FDocs[i].Truth then
              if not HasKeyword_(FDocs[i].Text, TTagKind(t)) then
                begin
                  Inc(NoKeyTruth);
                  if TTagKind(t) in FDocs[i].Pred then
                      Inc(NoKeyHits);
                end;
        end;
    end;
  n := tp + fp + fn_;
  if n = 0 then
    begin
      MicroP := 0; MicroR := 0; MicroF1 := 0;
    end
  else
    begin
      MicroP := tp / (tp + fp + 0.0);
      MicroR := tp / (tp + fn_ + 0.0);
      MicroF1 := 2 * tp / (2 * tp + fp + fn_);
    end;
  n := tpB + fpB + fnB;
  if n = 0 then
      BaseMicroF1 := 0
  else
      BaseMicroF1 := 2 * tpB / (2 * tpB + fpB + fnB);
  if (tpB + fpB) = 0 then
      BaseP := 0
  else
      BaseP := tpB / (tpB + fpB + 0.0);
  if (tpB + fnB) = 0 then
      BaseR := 0
  else
      BaseR := tpB / (tpB + fnB + 0.0);
end;

function TTagCore.Stat_(const Tag_: TTagKind): TTagStat;
var
  i: Integer;
begin
  { Every field is written here: FPC reuses one hidden return slot per record
    returning function, so a skipped field would leak the previous row. }
  Result.Tag := Tag_;
  Result.TrainDocs := 0;
  Result.TestTruth := 0;
  Result.Hits := 0;
  Result.Predicted := 0;
  Result.Precision := 0;
  Result.Recall := 0;
  Result.F1 := 0;
  for i := 0 to High(FDocs) do
    if FDocs[i].IsTrain then
      begin
        if Tag_ in FDocs[i].Truth then
            Inc(Result.TrainDocs);
      end
    else
      begin
        if Tag_ in FDocs[i].Truth then
          begin
            Inc(Result.TestTruth);
            if Tag_ in FDocs[i].Pred then
                Inc(Result.Hits);
          end;
        if Tag_ in FDocs[i].Pred then
            Inc(Result.Predicted);
      end;
  if Result.Predicted > 0 then
      Result.Precision := Result.Hits / Result.Predicted;
  if Result.TestTruth > 0 then
      Result.Recall := Result.Hits / Result.TestTruth;
  if (Result.Precision + Result.Recall) > 0 then
      Result.F1 := 2 * Result.Precision * Result.Recall /
        (Result.Precision + Result.Recall);
end;

function TTagCore.ExportCsv(const FileName: string; out Detail: string): Boolean;
var
  lines: TStringList;
  i: Integer;
  split: string;
begin
  Detail := '';
  lines := TStringList.Create;
  try
    lines.Add('序号,数据集,真值标签,预测标签,是否正确,文本');
    for i := 0 to High(FDocs) do
      begin
        if FDocs[i].IsTrain then
            split := 'train'
        else
            split := 'test';
        lines.Add(Format('%d,%s,%s,%s,%s,"%s"',
          [FDocs[i].Index, split, TruthText_(i), PredText_(i),
           BoolToStr(IsCorrect_(i), True),
           StringReplace(FDocs[i].Text, '"', '""', [rfReplaceAll])]));
      end;
    Result := SaveUtf8Text(FileName, lines.Text);
    if not Result then
        Detail := 'cannot write ' + FileName;
  finally
    lines.Free;
  end;
end;

end.
