{ ****************************************************************************** }
{ * NLP Sentiment                                                              * }
{ *                                                                            * }
{ * Dictionary driven sentiment scoring for Chinese text.  The built in        * }
{ * emotion lists of Z.GBKVec (GoodEmotion / BadEmotion) only carry a few       * }
{ * hundred entries and no weights, so this unit keeps its own scored lexicon  * }
{ * and applies the three rules a plain word lookup would miss:                * }
{ *   - negation      : 不好 / 没有问题 must flip the polarity                  * }
{ *   - degree adverb : 很好 / 非常糟糕 must scale the weight                   * }
{ *   - repetition    : the same word twice counts twice                      * }
{ *                                                                            * }
{ * Lexicon file format: UTF-8, one entry per line, "word<TAB>score".  Positive  * }
{ * means praise, negative means criticism.  Comments start with '#'.          * }
{ * The built in rule words are written as Unicode code points instead of       * }
{ * source literals, because non-ASCII literals in source are compiled with the * }
{ * system code page (CP936 here) and would never match UTF-8 tokens.          * }
{ ****************************************************************************** }
unit Z.NLP.Sentiment;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Tokenizer;

type
  // One scored text.  A record keeps the caller free of extra allocations.
  TNLP_SentimentResult = record
    Score: Double;           // sum of all weighted hits, any real number
    Hits: Integer;           // number of sentiment words found
    Positive: Integer;       // hits with a positive contribution
    Negative: Integer;       // hits with a negative contribution
    Polarity: TPascalString; // 'positive' / 'negative' / 'neutral'
  end;

  TNLP_Sentiment = class(TCore_Object_Intermediate)
  private
    FTokenizer: TNLP_Tokenizer;
    FOwnsTokenizer: Boolean;
    FLexicon: TNLP_WeightMap;        // word -> base score
    FNegation: TNLP_WordSet;          // words that flip the polarity
    FDegree: TNLP_WeightMap;          // word -> multiplier
    FWindow: Integer;                // how many preceding tokens may modify
    FThreshold: Double;              // |score| below this is neutral
    FNormalizeByHits: Boolean;       // divide the score by the number of hits
    FNegList: TListPascalString;     // negation words, longest first
    FDegList: TListPascalString;     // degree words, longest first
    // A lexicon learned from raw reviews inherits the reviews' function words:
    // 了 +0.62, 用 +1.10, 用了 +2.34, 这个 +1.22, 一次 +1.37, 回 +1.76 and
    // 让人 +0.83 were measured in learned_sentiment.txt.  They carry no opinion
    // but they add up, and a negative sentence with three of them can score
    // positive.  DropFunctionWords skips them without touching the file, and is
    // off by default so an existing caller keeps its numbers bit for bit.
    FDropFunc: Boolean;
    FFuncWords: TNLP_WordSet;
    // Chinese moves the negator behind the word as often as in front of it:
    // 一点磕碰都没有 / 这个办法并不好 / 他从来不满意.  A word followed only by
    // these link particles and then by a negator is negated just like 不磕碰.
    FPostLink: TNLP_WordSet;
    procedure InstallDefaults_;
    // Glued compounds such as 不好 / 很好 are single dictionary words, so a
    // modifier that never appears as its own token must be stripped off the
    // front of the token.  Returns True when the remainder is a lexicon word.
    function TryStrip_(const Token_: TPascalString; var Base_: Double;
      var Mult_: Double; var Neg_: Boolean): Boolean;
    // True when the token already contains a negator (不疼 / 掉色不掉 / 不缩水).
    // Such a token is its own verdict: a 也 / 都 that follows it must not flip it
    // a second time, or 也不疼 would read as "hurts".
    function Neg_Inside_(const Token_: TPascalString): Boolean;
    function LoadLexiconTable_(const FileName: SystemString; const Table: TNLP_WeightMap): Integer;
  public
    constructor Create; overload;
    constructor Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean); overload;
    destructor Destroy; override;

    procedure Clear_;
    procedure AddWord_(const Word_: TUPascalString; const Score: Double);
    // True when Word_ carries a score of its own.  Without this, a caller that
    // wonders why a sentence scored zero has no way to tell "the word is not in
    // the lexicon" from "the segmenter split it in two".
    function HasWord_(const Word_: TUPascalString): Boolean;
    // Returns the number of entries actually read from the file.
    function LoadLexicon_(const FileName: SystemString): Integer;
    // Negations and degree adverbs from a file, one entry per line:
    //   word<TAB>neg          flips the polarity
    //   word<TAB>deg<TAB>mult scales the following sentiment word
    // Merged with the built-in set, so a deployment can widen the modifier
    // vocabulary without rebuilding the unit.  Returns the number accepted.
    function LoadModifier_(const FileName: SystemString): Integer;
    function NegationCount_: Integer;
    function DegreeCount_: Integer;
    function WordCount_: Integer;

    // Detail_ (optional) receives one "token<TAB>weight" line per hit, which
    // makes it easy to see why a sentence got its score.
    function Analyze_(const Text_: TUPascalString; const Detail_: TListPascalString): TNLP_SentimentResult;
    function Score_(const Text_: TUPascalString): Double;
    function Polarity_(const Text_: TUPascalString): TPascalString;

    property Tokenizer: TNLP_Tokenizer read FTokenizer;
    property Window: Integer read FWindow write FWindow;
    property Threshold: Double read FThreshold write FThreshold;
    // A raw sum grows with document length, which biases long reviews towards
    // one class.  Setting this divides the score by the number of matched words.
    property NormalizeByHits: Boolean read FNormalizeByHits write FNormalizeByHits;
    // Skip tokens that are function words even when the lexicon scored them.
    property DropFunctionWords: Boolean read FDropFunc write FDropFunc;
  end;

// Map a numeric score to a polarity label.
function NLP_Polarity_(const Score, Threshold: Double): TPascalString;

implementation

uses SysUtils, Z.NLP.Corpus;

// Build a UTF-8 word from Unicode code points.  All default rule words are in
// the BMP, so a single UTF-16 unit per character is enough.
function U_FromCodes_(const Codes: array of Cardinal): TUPascalString;
var
  i: Integer;
begin
  Result := '';
  for i := Low(Codes) to High(Codes) do
      Result.Append(USystemChar(Word(Codes[i])));
end;

// Trim spaces and tabs of a byte string.  Byte level, so it never re-encodes.
function TrimP_(const s: TPascalString): TPascalString;
var
  b, e: Integer;
begin
  b := 1;
  e := s.L;
  while (b <= e) and (s[b] <= ' ') do
      inc(b);
  while (e >= b) and (s[e] <= ' ') do
      dec(e);
  if e < b then
      Result := ''
  else
      Result := s.GetString(b, e + 1);   // ePos is exclusive
end;

// Split "word<TAB>score" or "word=score" or "word".  Returns True when a score
// field was present; Score keeps 1.0 when the entry is a bare word.
function SplitEntry_(const Line_: TPascalString; var Word_: TPascalString; var Score: Double): Boolean;
var
  i: Integer;
  num: TPascalString;
begin
  Result := False;
  Score := 1.0;
  for i := 1 to Line_.L do
    if (Line_[i] = #9) or (Line_[i] = '=') then
      begin
        Word_ := TrimP_(Line_.GetString(1, i));
        num := TrimP_(Line_.GetString(i + 1, Line_.L + 1));
        if num.L > 0 then
            Score := StrToFloatDef(num.Text, 1.0);
        Result := True;
        exit;
      end;
  Word_ := TrimP_(Line_);
end;

// Byte prefix test, used by the modifier stripping rule.
function StartsWithP_(const s, Prefix_: TPascalString): Boolean;
var
  i: Integer;
begin
  Result := (Prefix_.L > 0) and (s.L >= Prefix_.L);
  if not Result then
      exit;
  for i := 1 to Prefix_.L do
    if s[i] <> Prefix_[i] then
      begin
        Result := False;
        exit;
      end;
end;

// Stable insertion sort by descending character length.
procedure SortByLenDesc_(const l: TListPascalString);
var
  i, j: Integer;
  t: TPascalString;
begin
  for i := 1 to l.Count - 1 do
    begin
      t := l[i];
      j := i - 1;
      while (j >= 0) and (l[j].L < t.L) do
        begin
          l[j + 1] := l[j];
          dec(j);
        end;
      l[j + 1] := t;
    end;
end;

function NLP_Polarity_(const Score, Threshold: Double): TPascalString;
begin
  if Score >= Threshold then
      Result := 'positive'
  else if Score <= -Threshold then
      Result := 'negative'
  else
      Result := 'neutral';
end;

constructor TNLP_Sentiment.Create;
begin
  inherited Create;
  FTokenizer := TNLP_Tokenizer.Create;
  FOwnsTokenizer := True;
  FLexicon := TNLP_WeightMap.Create(NLP_HASH_WORD);
  FNegation := TNLP_WordSet.Create(NLP_HASH_WORD);
  FDegree := TNLP_WeightMap.Create(NLP_HASH_DOC);
  FNegList := TListPascalString.Create;
  FDegList := TListPascalString.Create;
  FFuncWords := TNLP_WordSet.Create(NLP_HASH_WORD);
  FPostLink := TNLP_WordSet.Create(NLP_HASH_WORD);
  FDropFunc := False;
  FWindow := 2;
  FThreshold := 0.6;
  FNormalizeByHits := False;
  InstallDefaults_;
end;

constructor TNLP_Sentiment.Create(const Tokenizer_: TNLP_Tokenizer; const OwnTokenizer_: Boolean);
begin
  inherited Create;
  if Tokenizer_ <> nil then
    begin
      FTokenizer := Tokenizer_;
      FOwnsTokenizer := OwnTokenizer_;
    end
  else
    begin
      FTokenizer := TNLP_Tokenizer.Create;
      FOwnsTokenizer := True;
    end;
  FLexicon := TNLP_WeightMap.Create(NLP_HASH_WORD);
  FNegation := TNLP_WordSet.Create(NLP_HASH_WORD);
  FDegree := TNLP_WeightMap.Create(NLP_HASH_DOC);
  FNegList := TListPascalString.Create;
  FDegList := TListPascalString.Create;
  FFuncWords := TNLP_WordSet.Create(NLP_HASH_WORD);
  FPostLink := TNLP_WordSet.Create(NLP_HASH_WORD);
  FDropFunc := False;
  FWindow := 2;
  FThreshold := 0.6;
  FNormalizeByHits := False;
  InstallDefaults_;
end;

destructor TNLP_Sentiment.Destroy;
begin
  if FOwnsTokenizer then
      DisposeObject(FTokenizer);
  DisposeObject([FLexicon, FNegation, FDegree, FNegList, FDegList, FFuncWords, FPostLink]);
  inherited Destroy;
end;

// Negation words: 不, 没, 没有, 无, 無, 别, 別, 未, 非, 莫.
procedure TNLP_Sentiment.InstallDefaults_;
var
  p: TPascalString;

  procedure Neg_(const Codes: array of Cardinal);
  begin
    p := P_From_U(U_FromCodes_(Codes));
    if not FNegation.Has_(p) then
      begin
        FNegation.Include_(p);
        FNegList.Add(p);
      end;
  end;

  procedure Deg_(const Codes: array of Cardinal; const Mult: Double);
  begin
    p := P_From_U(U_FromCodes_(Codes));
    if not FDegree.Has_(p) then
        FDegList.Add(p);
    FDegree.Put_(p, Mult);
  end;

  // Function words the learned lexicon happened to score.  None of them says
  // anything about a product; they are here because the learning pass counted
  // co-occurrence, not meaning.
  procedure Func_(const Codes: array of Cardinal);
  begin
    p := P_From_U(U_FromCodes_(Codes));
    FFuncWords.Include_(p);
  end;

  // Particles that may sit between a sentiment word and the negator that
  // follows it.  都 / 也 / 并 are the common ones; the rest are the adverbs
  // that keep a "not at all" reading intact.
  procedure Post_(const Codes: array of Cardinal);
  begin
    p := P_From_U(U_FromCodes_(Codes));
    FPostLink.Include_(p);
  end;

begin
  Post_([$90FD]);                   // dou
  Post_([$4E5F]);                   // ye
  Post_([$5E76]);                   // bing
  Post_([$4E26]);                   // traditional bing
  Post_([$4E00, $70B9]);            // yi dian
  Post_([$4E00, $9EDE]);            // traditional yi dian
  Post_([$6839, $672C]);            // gen ben
  Post_([$5B8C, $5168]);            // wan quan
  Post_([$4ECE, $6765]);            // cong lai
  Post_([$5F9E, $4F86]);            // traditional cong lai
  Post_([$59CB, $7EC8]);            // shi zhong
  Post_([$4E5F, $5C31]);            // ye jiu
  Post_([$5341, $5206]);            // shi fen (as in 十分不满意)
  Neg_([$4E0D]);                    // bu
  Neg_([$6CA1]);                    // mei
  Neg_([$6CA1, $6709]);             // mei you
  Neg_([$6C92, $6709]);             // traditional mei you
  Neg_([$65E0]);                    // wu
  Neg_([$7121]);                    // traditional wu
  Neg_([$522B]);                    // bie
  Neg_([$5225]);                    // traditional bie
  Neg_([$672A]);                    // wei
  Neg_([$975E]);                    // fei
  Neg_([$83AB]);                    // mo

  Deg_([$5F88], 1.5);               // hen
  Deg_([$975E, $5E38], 2.0);        // fei chang
  Deg_([$7279, $522B], 2.0);        // te bie
  Deg_([$7279, $5225], 2.0);        // traditional te bie
  Deg_([$6781, $5176], 2.5);        // ji qi
  Deg_([$6975, $5176], 2.5);        // traditional ji qi
  Deg_([$592A], 1.8);               // tai
  Deg_([$771F], 1.6);               // zhen
  Deg_([$5341, $5206], 1.8);        // shi fen
  Deg_([$6709, $70B9], 0.6);        // you dian
  Deg_([$6709, $9EDE], 0.6);        // traditional you dian
  Deg_([$7A0D], 0.7);               // shao
  Deg_([$7565, $5FAE], 0.7);        // lve wei

  // Measured in learned_sentiment.txt: 了 0.62, 用 1.10, 用了 2.34, 这个 1.22,
  // 一次 1.37, 回 1.76, 让人 0.83, 发出 0.62, 六 0.65, 三次 1.37, 一次 1.37.
  Func_([$4E86]);                   // le
  Func_([$7684]);                   // de
  Func_([$7528]);                   // yong
  Func_([$7528, $4E86]);            // yong le
  Func_([$8FD9, $4E2A]);            // zhe ge
  Func_([$8FD9, $6B21]);            // zhe ci
  Func_([$4E00, $6B21]);            // yi ci
  Func_([$4E09, $6B21]);            // san ci
  Func_([$56DE]);                   // hui
  Func_([$8BA9, $4EBA]);            // rang ren
  Func_([$53D1, $51FA]);            // fa chu
  Func_([$516D]);                   // liu
  Func_([$4E24]);                   // liang
  Func_([$4E00, $4E0B]);            // yi xia
  Func_([$4E00, $70B9]);            // yi dian
  Func_([$5F88]);                   // hen (degree, multiplier already applies)
  Func_([$592A]);                   // tai
  Func_([$90FD]);                   // dou
  Func_([$4E5F]);                   // ye
  Func_([$5C31]);                   // jiu
  Func_([$4EC0, $4E48]);            // shen me
  Func_([$600E, $4E48]);            // zen me

  // Longest first so that 没有 wins over 没 when both could match a prefix.
  SortByLenDesc_(FNegList);
  SortByLenDesc_(FDegList);
end;

// A glued compound (不好 / 很好 / 非常好) is one token, so strip known modifiers
// off the front and score the remainder as the real sentiment word.  Only
// returns True when at least one modifier was removed and the remainder is in
// the lexicon; otherwise the token is an ordinary unknown word.
function TNLP_Sentiment.Neg_Inside_(const Token_: TPascalString): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to FNegList.Count - 1 do
    if StartsWithP_(Token_, FNegList[i]) then
        exit(True);
end;

function TNLP_Sentiment.TryStrip_(const Token_: TPascalString; var Base_: Double;
  var Mult_: Double; var Neg_: Boolean): Boolean;
const
  { Particles the tokenizer glues to an adjective: 太慢了 / 贵了 / 好了 arrive
    as a single token, and without stripping them the score of the last word is
    lost even though the word itself is in the lexicon. }
  TRAIL: array [0..9] of string = ('了', '的', '着', '过', '呢', '吧', '啊', '嘛', '啦', '哦');
var
  cur, rest: TPascalString;
  i, pass, guard: Integer;
  changed: Boolean;
begin
  Result := False;
  Base_ := 0;
  Mult_ := 1.0;
  Neg_ := False;
  cur := Token_;
  pass := 0;
  while (pass < 3) and (cur.L > 1) do
    begin
      rest := '';
      for i := 0 to FNegList.Count - 1 do
        if StartsWithP_(cur, FNegList[i]) then
          begin
            rest := cur.GetString(FNegList[i].L + 1, cur.L + 1);
            Neg_ := not Neg_;
            break;
          end;
      if rest.L = 0 then
        for i := 0 to FDegList.Count - 1 do
          if StartsWithP_(cur, FDegList[i]) then
            begin
              rest := cur.GetString(FDegList[i].L + 1, cur.L + 1);
              Mult_ := Mult_ * FDegree.Get_(FDegList[i]);
              break;
            end;
      if rest.L = 0 then
          break;
      cur := rest;
      inc(pass);
    end;
  { A trailing particle carries no sentiment; dropping it lets 贵了 match 贵.
    Bound the loop so a token of nothing but particles cannot spin. }
  guard := 0;
  changed := True;
  while changed and (guard < 2) and (cur.L > 1) do
    begin
      changed := False;
      for i := 0 to High(TRAIL) do
        if (cur.L > Length(TRAIL[i])) and
           (cur.GetString(cur.L - Length(TRAIL[i]) + 1, cur.L + 1).Text = TRAIL[i]) then
          begin
            cur := cur.GetString(1, cur.L - Length(TRAIL[i]) + 1);
            changed := True;
            Break;
          end;
      inc(guard);
    end;
  if (cur.L > 0) and (cur.Text <> Token_.Text) and FLexicon.Has_(cur) then
    begin
      Base_ := FLexicon.Get_(cur);
      Result := True;
    end;
end;

procedure TNLP_Sentiment.Clear_;
begin
  FLexicon.Clear;
end;

procedure TNLP_Sentiment.AddWord_(const Word_: TUPascalString; const Score: Double);
var
  p: TPascalString;
begin
  p := P_From_U(Word_);
  if p.L = 0 then
      exit;
  FLexicon.Put_(p, Score);
end;

function TNLP_Sentiment.WordCount_: Integer;
begin
  Result := FLexicon.Count;
end;

function TNLP_Sentiment.HasWord_(const Word_: TUPascalString): Boolean;
var
  p: TPascalString;
begin
  p := P_From_U(Word_);
  Result := FLexicon.Has_(p);
end;

function TNLP_Sentiment.LoadLexiconTable_(const FileName: SystemString; const Table: TNLP_WeightMap): Integer;
var
  lines: TListPascalString;
  i: Integer;
  line, w: TPascalString;
  v: Double;
  stat: TNLP_Load_Stat;
begin
  Result := 0;
  if not FileExists(FileName) then
      exit;
  lines := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, lines, stat) then
        exit;
    for i := 0 to lines.Count - 1 do
      begin
        line := TrimP_(lines[i]);
        if (line.L = 0) or (line[1] = '#') then
            continue;
        SplitEntry_(line, w, v);
        if w.L = 0 then
            continue;
        Table.Put_(w, v);
        inc(Result);
      end;
  finally
    DisposeObject(lines);
  end;
end;

function TNLP_Sentiment.LoadLexicon_(const FileName: SystemString): Integer;
begin
  Result := LoadLexiconTable_(FileName, FLexicon);
end;

// Split a line on tabs.  Byte level, because the words are already UTF-8 bytes
// and re-encoding them through a wide string would cost a code page conversion.
function SplitFields_(const Line_: TPascalString; const Fields: TListPascalString): Integer;
var
  i, start: Integer;
begin
  Fields.Clear;
  start := 1;
  for i := 1 to Line_.L do
    if Line_[i] = #9 then
      begin
        Fields.Add(TrimP_(Line_.GetString(start, i)));
        start := i + 1;
      end;
  Fields.Add(TrimP_(Line_.GetString(start, Line_.L + 1)));
  Result := Fields.Count;
end;

function TNLP_Sentiment.LoadModifier_(const FileName: SystemString): Integer;
var
  lines, fields: TListPascalString;
  i: Integer;
  line_, w, kind: TPascalString;
  v: Double;
  isNegKind, isDegKind: Boolean;
  stat: TNLP_Load_Stat;
begin
  Result := 0;
  if not FileExists(FileName) then
      exit;
  lines := TListPascalString.Create;
  fields := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, lines, stat) then
        exit;
    for i := 0 to lines.Count - 1 do
      begin
        line_ := TrimP_(lines[i]);
        if (line_.L = 0) or (line_[1] = '#') then
            continue;
        SplitFields_(line_, fields);
        if fields.Count < 2 then
            continue;
        w := fields[0];
        kind := fields[1];
        // A modifier longer than sixteen bytes can never fit in front of a
        // token, so it would only slow the strip loop down.
        if (w.L = 0) or (w.L > 16) then
            continue;
        isNegKind := (kind.L = 3) and (kind[1] = 'n') and (kind[2] = 'e') and (kind[3] = 'g');
        isDegKind := (kind.L = 3) and (kind[1] = 'd') and (kind[2] = 'e') and (kind[3] = 'g');
        if isNegKind then
          begin
            if not FNegation.Has_(w) then
              begin
                FNegation.Include_(w);
                FNegList.Add(w);
              end;
            inc(Result);
          end
        else if isDegKind then
          begin
            v := 1.0;
            if fields.Count >= 3 then
                v := StrToFloatDef(fields[2].Text, 1.0);
            if v <= 0 then
                continue;
            if not FDegree.Has_(w) then
                FDegList.Add(w);
            FDegree.Put_(w, v);
            inc(Result);
          end;
      end;
    // Longest first so 并没有 still wins over 没有 when both match a prefix.
    SortByLenDesc_(FNegList);
    SortByLenDesc_(FDegList);
  finally
    DisposeObject(fields);
    DisposeObject(lines);
  end;
end;

function TNLP_Sentiment.NegationCount_: Integer;
begin
  Result := FNegation.Count;
end;

function TNLP_Sentiment.DegreeCount_: Integer;
begin
  Result := FDegree.Count;
end;

function TNLP_Sentiment.Analyze_(const Text_: TUPascalString; const Detail_: TListPascalString): TNLP_SentimentResult;
var
  tokens: TListPascalString;
  i, j, k: Integer;
  tok, p, detailLine: TPascalString;
  base, mult, contrib: Double;
  isNeg: Boolean;
begin
  Result.Score := 0;
  Result.Hits := 0;
  Result.Positive := 0;
  Result.Negative := 0;
  tokens := TListPascalString.Create;
  try
    FTokenizer.Tokenize_(Text_, tokens);
    for i := 0 to tokens.Count - 1 do
      begin
        tok := tokens[i];
        // A learned lexicon scores function words; skipping them here is the
        // whole point of DropFunctionWords, and is off by default.
        if FDropFunc and FFuncWords.Has_(tok) then
            continue;
        mult := 1.0;
        isNeg := False;
        if FLexicon.Has_(tok) then
          begin
            base := FLexicon.Get_(tok);
            // Only modifiers directly in front of the sentiment word count; the
            // scan stops at the first ordinary word, so "问题不严重" does not
            // flip a word that sits further away.
            j := i - 1;
            while (j >= 0) and (i - j <= FWindow) do
              begin
                p := tokens[j];
                if FNegation.Has_(p) then
                    isNeg := not isNeg
                else if FDegree.Has_(p) then
                    mult := mult * FDegree.Get_(p)
                else
                    break;
                dec(j);
              end;
            // The negator can also sit behind the word: 磕碰都没有 / 并不好.
            // Only the link particles in FPostLink may intervene, so an
            // unrelated 不 in the next clause (写完不能重开) does not reach back
            // and flip 完.  A token that already carries its own negator
            // (不疼 / 不掉色) is skipped: 也不疼 must not become "hurts".
            if (not isNeg) and (not Neg_Inside_(tok)) then
              begin
                j := i + 1;
                k := 0;
                while (j < tokens.Count) and (k < FWindow) do
                  begin
                    p := tokens[j];
                    if FNegation.Has_(p) then
                      begin
                        isNeg := True;
                        break;
                      end;
                    if not FPostLink.Has_(p) then
                        break;
                    inc(j);
                    inc(k);
                  end;
              end;
          end
        else if not TryStrip_(tok, base, mult, isNeg) then
            continue;
        contrib := base * mult;
        if isNeg then
            contrib := -contrib;
        Result.Score := Result.Score + contrib;
        inc(Result.Hits);
        if contrib > 0 then
            inc(Result.Positive)
        else if contrib < 0 then
            inc(Result.Negative);
        if Detail_ <> nil then
          begin
            detailLine := tok;
            detailLine.Append(#9);
            detailLine := detailLine + Format('%.4f', [contrib]);
            Detail_.Add(detailLine);
          end;
      end;
  finally
    DisposeObject(tokens);
  end;
  Result.Polarity := NLP_Polarity_(Result.Score, FThreshold);
end;

function TNLP_Sentiment.Score_(const Text_: TUPascalString): Double;
var
  r: TNLP_SentimentResult;
  tokens: TListPascalString;
begin
  tokens := TListPascalString.Create;
  try
      r := Analyze_(Text_, tokens);
  finally
    DisposeObject(tokens);
  end;
  if FNormalizeByHits and (r.Hits > 0) then
      Result := r.Score / r.Hits
  else
      Result := r.Score;
end;

function TNLP_Sentiment.Polarity_(const Text_: TUPascalString): TPascalString;
var
  r: TNLP_SentimentResult;
  tokens: TListPascalString;
begin
  tokens := TListPascalString.Create;
  try
      r := Analyze_(Text_, tokens);
  finally
    DisposeObject(tokens);
  end;
  if FNormalizeByHits and (r.Hits > 0) then
      Result := NLP_Polarity_(r.Score / r.Hits, FThreshold)
  else
      Result := r.Polarity;
end;

end.
