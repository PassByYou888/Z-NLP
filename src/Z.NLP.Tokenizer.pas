{ ****************************************************************************** }
{ * NLP Tokenizer                                                              * }
{ *                                                                            * }
{ * Chinese word segmentation built on top of the Z.GBK support system.         * }
{ *                                                                            * }
{ * Z.GBKBig.BigWord already performs a maximal forward match against           * }
{ * bigWordDict, but it returns two unordered lists (matched / unmatched) and   * }
{ * knows nothing about ASCII words, numbers, punctuation or stop words.        * }
{ * Downstream NLP code (vectors, Bayes, keyword, sentiment) needs one ordered  * }
{ * token stream, so this unit runs the same maximal forward match itself and    * }
{ * adds the missing lexical rules.  Character normalisation still comes from   * }
{ * Z.GBK.GBKString, so the dictionary semantics stay identical to the library. * }
{ ****************************************************************************** }
unit Z.NLP.Tokenizer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables;

type
  // Lexical class of a produced token, so callers can filter without rescanning.
  TNLP_TokenClass = (ntcUnknown, ntcWord, ntcAscii, ntcNumber, ntcPunct);

  // How a run of Chinese characters is cut.
  //   nkmMaxMatch - greedy maximal forward match (dictionary only).
  //   nkmMaxProb  - dynamic programme over the whole run, maximising the product
  //                 of unigram word probabilities (word frequency), the approach
  //                 used by jieba / HanLP.  It resolves the classic ambiguities
  //                 that greedy matching gets wrong ("研究生命起源").
  TNLP_SegMode = (nkmMaxMatch, nkmMaxProb);

  TNLP_Tokenizer = class(TCore_Object_Intermediate)
  private
    FMatchSingleWord: Boolean;
    FLowerASCII: Boolean;
    FKeepPunctuation: Boolean;
    FKeepNumber: Boolean;
    FDropStopWord: Boolean;
    FMinWordLen: Integer;
    FDebugSeg: Boolean;
    // Both lexical side tables are typed byte-keyed tables (Z.NLP.Tables): the
    // token is a UTF-8 byte string, so no lookup converts it to SystemString and
    // no frequency is boxed into a Variant on the segmentation hot path.
    FStopWord: TNLP_WordSet;
    FMaxMatchChar: Integer;
    FSegMode: TNLP_SegMode;
    FFreqValue: TNLP_CountMap;      // word bytes -> frequency
    FUnknownPenalty: Double;
    procedure SetStopWordFile_(const Value: SystemString);
    function MaxMatchChar_: Integer;
    function Acceptable_(const t: TUPascalString; const cls: TNLP_TokenClass; const inDict: Boolean): Boolean;
    // Length of the Chinese run starting at First_ (stops at punctuation, ASCII
    // or an excluded symbol).
    function ChineseRunLen_(const n: TUPascalString; First_: Integer): Integer;
    // Max match over a run, appending tokens.
    function SegGreedy_(const run: TUPascalString; const Tokens: TListPascalString): Integer;
    // Max probability over a run, appending tokens.
    function SegMaxProb_(const run: TUPascalString; const Tokens: TListPascalString): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    // Split Text_ into tokens and append them to Tokens (the list is not cleared).
    // Returns the number of tokens appended.
    function Tokenize_(const Text_: TUPascalString; const Tokens: TListPascalString): Integer;

    // Same segmentation returned as a space separated TUPascalString.
    function TokenizeText_(const Text_: TUPascalString): TUPascalString;

    // Stop words: UTF-8 file, one word per line, "#" starts a comment, only the
    // first whitespace separated field is used.
    procedure LoadStopWordFile_(const FileName: SystemString);
    procedure AddStopWord_(const w: TUPascalString);
    function IsStopWord_(const t: TUPascalString): Boolean;
    function StopWordCount_: Integer;

    // Unigram frequency table for nkmMaxProb: "word<TAB>freq" in UTF-8, the
    // format produced by tool_corpusimport from the THUOCL word lists.
    procedure LoadFreqFile_(const FileName: SystemString);
    function FreqCount_: Integer;
    // Frequency of one word in the unigram table, 0 when absent.  Exposed so a
    // caller (or a probe) can inspect the model instead of guessing why a span
    // won or lost the dynamic programme.
    function FreqOf_(const w: TPascalString): Int64;
    // Longest span, in characters, that nkmMaxProb considers.  Cached on first
    // use from bigWordDict.MaxKeySize; a span longer than this can never become
    // a candidate, which is the usual reason a long word "will not stick".
    function MaxChars_: Integer;

    property SegMode: TNLP_SegMode read FSegMode write FSegMode;
    property UnknownPenalty: Double read FUnknownPenalty write FUnknownPenalty;
    property MatchSingleWord: Boolean read FMatchSingleWord write FMatchSingleWord;
    property LowerASCII: Boolean read FLowerASCII write FLowerASCII;
    property KeepPunctuation: Boolean read FKeepPunctuation write FKeepPunctuation;
    property KeepNumber: Boolean read FKeepNumber write FKeepNumber;
    property DropStopWord: Boolean read FDropStopWord write FDropStopWord;
    property MinWordLen: Integer read FMinWordLen write FMinWordLen;
    property StopWordFile: SystemString write SetStopWordFile_;
    // Diagnostic switch: nkmMaxProb prints one line per text position with the
    // winning score, the chosen start and the resulting span.  Off by default;
    // it exists because "why did a long word not stick" cannot be answered from
    // the token list alone.
    property DebugSeg: Boolean read FDebugSeg write FDebugSeg;
  end;

// One shot segmentation with the default settings: single characters matched,
// ASCII folded to lower case, numbers and punctuation dropped, no stop words.
function NLP_Tokenize(const Text_: TUPascalString): TUPascalString;

implementation

uses SysUtils, Z.FastGBK, Z.GBK, Z.GBKBig, Z.GBKVec, Z.GBKMediaCenter, Z.NLP.Corpus;

const
  // Safety cap for one match step.  The real limit comes from bigWordDict, this
  // only protects the loop against a nonsensical MaxKeySize value.
  NLP_HardMaxMatchChars = 48;

function IsAsciiAlpha_(const c: USystemChar): Boolean; inline;
begin
  Result := ((c >= 'a') and (c <= 'z')) or ((c >= 'A') and (c <= 'Z'));
end;

function IsAsciiDigit_(const c: USystemChar): Boolean; inline;
begin
  Result := (c >= '0') and (c <= '9');
end;

// Fold full width ASCII (U+FF01..U+FF5E) to half width and turn every exotic
// space into a plain space.  Dictionary keys are half width, so without this
// step full width input could never match.
function NormalizeChars_(const n: TUPascalString): TUPascalString;
var
  i: Integer;
  c: USystemChar;
begin
  Result := n;
  for i := 1 to Result.L do
    begin
      c := Result[i];
      if (c >= #$FF01) and (c <= #$FF5E) then
          Result[i] := USystemChar(Ord(c) - $FEE0)
      else
        case c of
          #$3000, #$00A0, #$2000, #$2001, #$2002, #$2003, #$2004, #$2005,
          #$2006, #$2007, #$2008, #$2009, #$200A, #$0009, #$000D, #$000A: Result[i] := ' ';
        end;
    end;
end;

// Trim spaces in the wide string domain (no dependency on byte string helpers).
// bigWordDict lives in Z.GBKMediaCenter and stays nil when no dictionary could
// be loaded: a deploy that ships only the frequency table, a target with neither
// the PE resource nor a gbk/ folder, or a machine where the load simply failed.
// Segmentation still works from the frequency table, so every lookup is guarded
// against nil instead of dereferencing it.

// Segmentation needs to know what a Chinese character is.  IfChineseChar answers
// from Z.FastGBK's cache, and that cache is not loaded when no dictionary could
// be found; on unix the call then faults instead of returning False, which took
// the whole process down (measured on FreeBSD and Linux arm64 with gbk/ hidden).
// The Unicode planes answer here: the GBK table adds a handful of characters
// outside them, and treating those as "other" costs a token boundary, while
// calling into an unloaded cache costs the process.
function IsChinese_(const c: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(c);
  Result := ((v >= $3400) and (v <= $4DBF)) or // CJK extension A
    ((v >= $4E00) and (v <= $9FFF)) or // CJK unified ideographs
    ((v >= $F900) and (v <= $FAFF)); // compatibility ideographs
end;

function TrimSpaceU_(const n: TUPascalString): TUPascalString;
var
  b, e: Integer;
begin
  b := 1;
  e := n.L;
  while (b <= e) and (n[b] = ' ') do
      inc(b);
  while (e >= b) and (n[e] = ' ') do
      dec(e);
  if b > e then
      Result := ''
  else
      Result := n.Copy(b, e - b + 1);
end;

constructor TNLP_Tokenizer.Create;
begin
  inherited Create;
  FMatchSingleWord := True;
  FLowerASCII := True;
  FKeepPunctuation := False;
  FKeepNumber := False;
  FDropStopWord := True;
  FMinWordLen := 1;
  FMaxMatchChar := 0;
  FStopWord := TNLP_WordSet.Create(NLP_HASH_WORD);
  FSegMode := nkmMaxMatch;
  // The unigram table is the largest map in this unit: freq_all.txt holds about
  // 840k words here.  Creating it at word size (8192 buckets) put roughly a
  // hundred entries in every chain; the bulk size keeps a few per chain.
  FFreqValue := TNLP_CountMap.Create(NLP_HASH_BULK);
  FUnknownPenalty := 12.0;
end;

destructor TNLP_Tokenizer.Destroy;
begin
  DisposeObject(FFreqValue);
  DisposeObject(FStopWord);
  inherited Destroy;
end;

procedure TNLP_Tokenizer.LoadFreqFile_(const FileName: SystemString);
var
  docs: TListPascalString;
  fs: TCore_Stream;
  i, p, q: Integer;
  line_, w: TPascalString;
  val: Integer;
begin
  docs := TListPascalString.Create;
  try
    // Read raw UTF-8 lines and split them on bytes; converting a word through a
    // wide string here would re-encode it with the system code page.
    fs := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      docs.LoadFromStream(fs);
    finally
      DisposeObject(fs);
    end;
    for i := 0 to docs.Count - 1 do
      begin
        line_ := docs[i];
        p := 1;
        while (p <= line_.Len) and (Ord(line_[p]) <> 9) and (Ord(line_[p]) <> 32) do
            inc(p);
        w := line_.GetString(1, p);
        if w.Len = 0 then
            continue;
        // Parse the count straight from the bytes.  Building a second string and
        // reading it back through .Text costs one allocation and one code page
        // conversion per line, which the profile showed at 840k lines.
        val := 0;
        q := p + 1;
        // The count is whatever the file says, so it is bounded here: a run of
        // digits longer than any real table can mean would otherwise wrap
        // through Integer and, under range/overflow checking, raise on load.
        while (q <= line_.Len) and (Ord(line_[q]) >= 48) and (Ord(line_[q]) <= 57) do
          begin
            if val > 10000000 then
                val := 10000000
            else
                val := val * 10 + (Ord(line_[q]) - 48);
            inc(q);
          end;
        if val <= 0 then
            val := 1;
        // Keep the larger count of the two sources in one traversal.  Spelling
        // this as Has_ + Get_ + Put_ costs three chain walks per line and was
        // measured at 9.4 s for the 840k line table.
        FFreqValue.MaxPut_(w, val);
      end;
  finally
    DisposeObject(docs);
  end;
end;

function TNLP_Tokenizer.FreqCount_: Integer;
begin
  Result := FFreqValue.Count;
end;

function TNLP_Tokenizer.FreqOf_(const w: TPascalString): Int64;
begin
  Result := FFreqValue.Get_(w);
end;

function TNLP_Tokenizer.MaxChars_: Integer;
begin
  Result := MaxMatchChar_;
end;

function TNLP_Tokenizer.ChineseRunLen_(const n: TUPascalString; First_: Integer): Integer;
var
  i: Integer;
  c: USystemChar;
begin
  i := First_;
  while i <= n.L do
    begin
      c := n[i];
      if (not IsChinese_(c)) or UCharIn(c, Chinese_Symbol) then
          Break;
      inc(i);
    end;
  Result := i - First_;
end;

// Greedy maximal forward match over one run of Chinese characters.
function TNLP_Tokenizer.SegGreedy_(const run: TUPascalString; const Tokens: TListPascalString): Integer;
var
  i, j, remaining: Integer;
  probe: TUPascalString;
  // The dictionaries are keyed by byte strings; P_From_U copies the UTF-8 bytes
  // without a code page round trip, and Delphi rejects the implicit conversion
  // that FPC performed here.
  pp: TPascalString;
  hit: Boolean;
  cls: TNLP_TokenClass;
begin
  Result := 0;
  i := 1;
  while i <= run.L do
    begin
      remaining := run.L - i + 1;
      j := umlMin(MaxMatchChar_, remaining);
      hit := False;
      while j > 1 do
        begin
          probe := run.Copy(i, j);
          pp := P_From_U(probe);
          // A word qualifies when the global GBK dictionary knows it *or* when it
          // is in the frequency table this tokenizer loaded.  Without the second
          // half a project that only ships a frequency table (the usual case for
          // a new deployment) would segment to nothing: the global dictionary is
          // empty until something merges words into it.
          if ((bigWordDict <> nil) and bigWordDict.Exists(pp)) or FFreqValue.Has_(pp) then
            begin
              hit := True;
              Break;
            end;
          dec(j);
        end;
      if not hit then
        begin
          j := 1;
          probe := run.Copy(i, 1);
          pp := P_From_U(probe);
          hit := FMatchSingleWord and (((bigWordDict <> nil) and bigWordDict.Exists(pp)) or FFreqValue.Has_(pp));
        end;

      if hit then
        begin
          cls := ntcWord;
          if Acceptable_(probe, cls, True) then
            begin
              Tokens.Add(probe);
              inc(Result);
            end;
          inc(i, j);
        end
      else
        begin
          if FMatchSingleWord then
            begin
              cls := ntcWord;
              if Acceptable_(probe, cls, False) then
                begin
                  Tokens.Add(probe);
                  inc(Result);
                end;
            end;
          inc(i);
        end;
    end;
end;

// Delphi's BoolToStr takes a Boolean flag as its second argument, FPC also
// accepts two literal strings.  One local helper is the only form both accept;
// it returns a plain string so the result can sit in a Format argument list.
function YesNo_(const b: Boolean): string;
begin
  if b then
      Result := 'yes'
  else
      Result := 'no';
end;

// Max probability segmentation: dynamic programme over the run, maximising the
// sum of log unigram probabilities.  A word only competes when it exists in the
// dictionary; single characters are always allowed but pay UnknownPenalty when
// the frequency table has no entry, which is what makes the algorithm prefer a
// longer known word over two stray characters.
function TNLP_Tokenizer.SegMaxProb_(const run: TUPascalString; const Tokens: TListPascalString): Integer;
var
  L, e, s, k, startPos: Integer;
  w, probe: TUPascalString;
  pw: TPascalString;
  sc, cand, fd: Double;
  score: array of Double;
  from_: array of Integer;
  parts: TListPascalString;
  i: Integer;
  cls: TNLP_TokenClass;
begin
  Result := 0;
  L := run.L;
  if L = 0 then
      Exit;

  if FFreqValue.Count = 0 then
    begin
      // Without frequencies the model degenerates to greedy matching.
      Result := SegGreedy_(run, Tokens);
      Exit;
    end;

  SetLength(score, L + 1);
  SetLength(from_, L + 1);
  score[0] := 0;
  from_[0] := 0;
  for i := 1 to L do
    begin
      score[i] := -1.0e18;
      from_[i] := 0;
    end;

  k := MaxMatchChar_;
  for e := 1 to L do
    begin
      for s := e downto umlMax(1, e - k + 1) do
        begin
          if score[s - 1] <= -1.0e17 then
              continue;
          w := run.GetString(s, e + 1);
          // The frequency map is keyed by byte strings; P_From_U copies the
          // UTF-8 bytes without a code page round trip, and doing it once here
          // beats converting on every lookup below.
          pw := P_From_U(w);
          if FDebugSeg then
              WriteLn(Format('   try s=%d e=%d len=%d dict=%s freq=%d text=%s',
                [s, e, pw.L, YesNo_(((bigWordDict <> nil) and bigWordDict.Exists(pw)) or FFreqValue.Has_(pw)),
                 FFreqValue.Get_(pw), pw.Text]));
          if s = e then
            begin
              // A Double local forces a value conversion.  Writing
              // Ln(Double(Int64)) instead is a *reinterpret* cast in FPC, which
              // silently yields NaN and makes every known word lose the race.
              if FFreqValue.Has_(pw) then
                begin
                  fd := FFreqValue.Get_(pw);
                  sc := Ln(fd);
                end
              else
                  sc := -FUnknownPenalty;
              cand := score[s - 1] + sc;
              if cand > score[e] then
                begin
                  score[e] := cand;
                  from_[e] := s;
                end;
            end
          else if ((bigWordDict <> nil) and bigWordDict.Exists(pw)) or FFreqValue.Has_(pw) then
            begin
              if FFreqValue.Has_(pw) then
                begin
                  fd := FFreqValue.Get_(pw);
                  sc := Ln(fd);
                end
              else
                  // Known word without a frequency entry: treat it as rare but
                  // still better than the per character penalty.
                  sc := -FUnknownPenalty / 2;
              cand := score[s - 1] + sc;
              if cand > score[e] then
                begin
                  score[e] := cand;
                  from_[e] := s;
                end;
            end;
        end;
    end;

  if from_[L] = 0 then
    begin
      Result := SegGreedy_(run, Tokens);
      Exit;
    end;

  if FDebugSeg then
    begin
      WriteLn('dp: ', run.Text, '  k=', k);
      for i := 1 to L do
          WriteLn(Format('   e=%d score=%.4f from=%d span=%s',
            [i, score[i], from_[i], run.GetString(umlMax(1, from_[i]), i + 1).Text]));
    end;

  // Backtrack into a temporary list (reverse order), then emit forward.
  parts := TListPascalString.Create;
  try
    e := L;
    while e > 0 do
      begin
        startPos := from_[e];
        if startPos < 1 then
            startPos := 1;
        parts.Append(run.GetString(startPos, e + 1));
        e := startPos - 1;
      end;
    for i := parts.Count - 1 downto 0 do
      begin
        probe := parts[i];
        cls := ntcWord;
        if Acceptable_(probe, cls, ((bigWordDict <> nil) and bigWordDict.Exists(probe))) then
          begin
            Tokens.Add(probe);
            inc(Result);
          end;
      end;
  finally
    DisposeObject(parts);
  end;
end;

function TNLP_Tokenizer.MaxMatchChar_: Integer;
begin
  // bigWordDict.MaxKeySize is a byte count.  Using it as a character count only
  // over-estimates, which costs a few failed hash probes and never truncates a
  // real dictionary entry.
  if FMaxMatchChar <= 0 then
    begin
      WaitGBKMediaInit;
      if bigWordDict <> nil then
            FMaxMatchChar := umlMin(NLP_HardMaxMatchChars, umlMax(2, bigWordDict.MaxKeySize))
        else
            // No global dictionary to ask: the hard cap is still a safe window
            // for the frequency table, just a wider one than a real dictionary
            // would need.
            FMaxMatchChar := NLP_HardMaxMatchChars;
    end;
  Result := FMaxMatchChar;
end;

function TNLP_Tokenizer.Acceptable_(const t: TUPascalString; const cls: TNLP_TokenClass; const inDict: Boolean): Boolean;
begin
  Result := False;
  if t.L = 0 then
      exit;
  case cls of
    ntcPunct: Result := FKeepPunctuation;
    ntcNumber: Result := FKeepNumber;
    ntcAscii: Result := True;
    ntcWord:
      begin
        if (not inDict) and (FMinWordLen > 1) and (t.L < FMinWordLen) then
            exit;
        Result := True;
      end;
  else
    Result := True;
  end;
  if Result and FDropStopWord and IsStopWord_(t) then
      Result := False;
end;

function TNLP_Tokenizer.IsStopWord_(const t: TUPascalString): Boolean;
var
  p: TPascalString;
begin
  // The stop word table is keyed by the UTF-8 byte form of the word.
  if (FStopWord = nil) or (FStopWord.Count = 0) or (t.L = 0) then
      Result := False
  else
    begin
      p := P_From_U(t);
      Result := FStopWord.Has_(p);
    end;
end;

procedure TNLP_Tokenizer.AddStopWord_(const w: TUPascalString);
var
  p: TPascalString;
begin
  if w.L > 0 then
    begin
      p := P_From_U(w);
      FStopWord.Include_(p);
    end;
end;

function TNLP_Tokenizer.StopWordCount_: Integer;
begin
  Result := FStopWord.Count;
end;

procedure TNLP_Tokenizer.SetStopWordFile_(const Value: SystemString);
begin
  LoadStopWordFile_(Value);
end;

procedure TNLP_Tokenizer.LoadStopWordFile_(const FileName: SystemString);
var
  lst: TListPascalString;
  n: TUPascalString;
  p: TPascalString;
  i: Integer;
  stat: TNLP_Load_Stat;
begin
  if not umlFileExists(FileName) then
      raise Core_Exception.CreateFmt('NLP tokenizer: stop word file not found: %s', [FileName]);

  // The shared decoder handles the UTF-8 BOM, UTF-16 and GBK, which the plain
  // list reader never did on every platform.
  lst := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, lst, stat) then
        raise Core_Exception.CreateFmt('NLP tokenizer: stop word file unreadable: %s (%s)',
          [FileName, stat.Error]);
    FStopWord.Clear;
    for i := 0 to lst.Count - 1 do
      begin
        n := lst[i];
        n := TrimSpaceU_(n);
        if (n.L = 0) or (n[1] = '#') then
            continue;
        // Take the first field only: everything after the first space or tab is
        // treated as a comment, which keeps hand-edited list files valid.
        n := n.ReplaceChar(#9, ' ');
        p := P_From_U(n);
        p := umlGetFirstStr(p, ' ');
        if p.L > 0 then
            FStopWord.Include_(p);
      end;
  finally
    DisposeObject(lst);
  end;
end;

function TNLP_Tokenizer.Tokenize_(const Text_: TUPascalString; const Tokens: TListPascalString): Integer;
var
  n, probe, run: TUPascalString;
  i, j, startPos, remaining, maxChars, runLen: Integer;
  c: USystemChar;
  cls: TNLP_TokenClass;
  inDict, hit: Boolean;
begin
  Result := 0;
  if (Tokens = nil) or (Text_.L = 0) then
      exit;
  WaitGBKMediaInit;

  // GBKString folds traditional variants through CharDict; NormalizeChars_ folds
  // full width ASCII and exotic spaces.  Both are needed before matching.
  if CharDict = nil then
    // Nothing to fold traditional variants with, but the text still has to reach
    // the matcher; GBKString would answer with an empty string here.
      n := NormalizeChars_(Text_)
  else
      n := NormalizeChars_(GBKString(Text_));
  maxChars := MaxMatchChar_;

  i := 1;
  while i <= n.L do
    begin
      c := n[i];

      // 1. ASCII word: one maximal run of letters and digits, so that names such
      //    as "iPhone15" or "GBK2UTF8" stay single tokens.
      if IsAsciiAlpha_(c) then
        begin
          startPos := i;
          while (i <= n.L) and (IsAsciiAlpha_(n[i]) or IsAsciiDigit_(n[i])) do
              inc(i);
          probe := n.Copy(startPos, i - startPos);
          if FLowerASCII then
              probe.Text := probe.ToLower;
          cls := ntcAscii;
          if Acceptable_(probe, cls, False) then
            begin
              Tokens.Add(probe);
              inc(Result);
            end;
          continue;
        end;

      // 2. Number: digits with at most one decimal point kept inside the run.
      if IsAsciiDigit_(c) then
        begin
          startPos := i;
          while i <= n.L do
            begin
              if IsAsciiDigit_(n[i]) then
                  inc(i)
              else if (n[i] = '.') and (i + 1 <= n.L) and IsAsciiDigit_(n[i + 1]) then
                  inc(i)
              else
                  break;
            end;
          probe := n.Copy(startPos, i - startPos);
          cls := ntcNumber;
          if Acceptable_(probe, cls, False) then
            begin
              Tokens.Add(probe);
              inc(Result);
            end;
          continue;
        end;

      // 3. Chinese: one run at a time, cut either by greedy maximal match or by
      //    the max probability dynamic programme.  IfChineseChar_ also reports
      //    Chinese punctuation (the library keeps it in ChineseASCII), so the
      //    symbol set is excluded here and left to branch 4.
      if IsChinese_(c) and (not UCharIn(c, Chinese_Symbol)) then
        begin
          runLen := ChineseRunLen_(n, i);
          if runLen < 1 then
              runLen := 1;
          run := n.Copy(i, runLen);
          if FSegMode = nkmMaxProb then
              inc(Result, SegMaxProb_(run, Tokens))
          else
              inc(Result, SegGreedy_(run, Tokens));
          inc(i, runLen);
          continue;
        end;

      // 4. Everything else: separators disappear, punctuation is optional.
      if c <> ' ' then
        begin
          probe := n.Copy(i, 1);
          cls := ntcPunct;
          if Acceptable_(probe, cls, False) then
            begin
              Tokens.Add(probe);
              inc(Result);
            end;
        end;
      inc(i);
    end;
end;

function TNLP_Tokenizer.TokenizeText_(const Text_: TUPascalString): TUPascalString;
var
  lst: TListPascalString;
  i: Integer;
begin
  Result := '';
  lst := TListPascalString.Create;
  try
    Tokenize_(Text_, lst);
    for i := 0 to lst.Count - 1 do
      begin
        if i > 0 then
            Result.Append(' ');
        Result.Append(lst[i]);
      end;
  finally
    DisposeObject(lst);
  end;
end;

function NLP_Tokenize(const Text_: TUPascalString): TUPascalString;
var
  tk: TNLP_Tokenizer;
begin
  tk := TNLP_Tokenizer.Create;
  try
    Result := tk.TokenizeText_(Text_);
  finally
    DisposeObject(tk);
  end;
end;

end.
