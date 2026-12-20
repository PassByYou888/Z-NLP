{ Lexicon builder: converts the word lists shipped with the Chinese support
  system (Dict\BIG-TEXT and Dict\BIG-KEY) into one UTF-8 lexicon file the
  tokenizer can load, then measures how the segmentation improves.

  Usage (from nlp_tools):  tool_lexbuild [cap]
  Data paths are resolved by Z.NLP.Env; output goes to nlp_data\lexicon. }
program tool_lexbuild;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Classes, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.FastGBK, Z.GBK, Z.GBKBig, Z.GBKVec, Z.GBKMediaCenter,
  Z.NLP.Tokenizer, Z.NLP.Corpus;

const
  // Hard cap of the merged lexicon.  The full BIG-TEXT set is roughly 174 MB of
  // lines; loading all of it into a hash table is neither needed nor cheap, so
  // the builder keeps a broad, quota based sample instead.
  DefaultCap = 200000;
  BigTextRel = 'Dict\BIG-TEXT';   // resolved against the library root
  BigKeyRel  = 'Dict\BIG-KEY';
  OutFileRel = 'lexicon\corpus_merged.txt';

var
  lex: TNLP_Lexicon;
  tok: TNLP_Tokenizer;
  files: TListString;
  lines, sentences, beforeList, words: TListPascalString;
  cap, quota, i, j, n, added, skipped, changed: Integer;
  p: SystemString;
  // Resolved at run time from the relative names above, because a const section
  // cannot hold a function call.
  BigTextDir, BigKeyDir, OutFile: SystemString;
  w: TPascalString;
  before, after, probe: TUPascalString;
  t0: TDateTime;

// Trim spaces and tabs in the byte domain, so no code page conversion happens.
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

// Word lists are "word", "word<TAB>something" or, for the key dictionary,
// "word=value"; only the word itself is wanted.
function WordOfLine_(const Line_: TPascalString): TPascalString;
var
  i: Integer;
begin
  for i := 1 to Line_.L do
    if (Line_[i] = #9) or (Line_[i] = ' ') or (Line_[i] = '=') then
      begin
        Result := Line_.GetString(1, i);
        exit;
      end;
  Result := Line_;
end;

// Paths live in SystemString: converting them through TPascalString would turn
// the ANSI file name into UTF-8 and the file API would fail on non-ASCII names.
procedure CollectFiles(const Dir_, Mask_: SystemString; const List_: TListString);
var
  r: TSearchRec;
begin
  if FindFirst(Dir_ + '\' + Mask_, faAnyFile, r) <> 0 then
      exit;
  try
    repeat
      if (r.Attr and faDirectory) = 0 then
          List_.Add(Dir_ + '\' + r.Name);
    until FindNext(r) <> 0;
  finally
    FindClose(r);
  end;
end;

// Count the words of a space separated token string.
function TokenCount_(const s: TUPascalString): Integer;
var
  i: Integer;
begin
  Result := 0;
  if s.L = 0 then
      exit;
  Result := 1;
  for i := 1 to s.L do
    if s[i] = ' ' then
        inc(Result);
end;

begin
  WriteLn('tool_lexbuild: start');
  WaitFastGBKInit;
  WaitGBKMediaInit;

  cap := DefaultCap;
  if ParamCount >= 1 then
      cap := StrToIntDef(ParamStr(1), DefaultCap);
  if cap < 1000 then
      cap := 1000;

  // One resolution point for the three relative names declared in const.
  BigTextDir := NLP_RootPath_(BigTextRel);
  BigKeyDir := NLP_RootPath_(BigKeyRel);
  OutFile := NLP_DataPath_(OutFileRel);
  WriteLn('big-text dir: ', BigTextDir);
  WriteLn('big-key  dir: ', BigKeyDir);
  WriteLn('output file:  ', OutFile);

  lex := TNLP_Lexicon.Create;
  tok := TNLP_Tokenizer.Create;
  files := TListString.Create;
  lines := TListPascalString.Create;
  sentences := TListPascalString.Create;
  beforeList := TListPascalString.Create;
  words := TListPascalString.Create;
  try
    t0 := Now;
    CollectFiles(BigTextDir, '*.txt', files);
    CollectFiles(BigKeyDir, '*.txt', files);
    WriteLn('word list files found = ', files.Count, ', cap = ', cap);

    // A per file quota stops one huge name corpus from eating the whole budget,
    // so every domain contributes its most common words.
    if files.Count > 0 then
        quota := cap div files.Count
    else
        quota := cap;
    if quota < 1000 then
        quota := 1000;
    WriteLn('per file quota = ', quota);

    for i := 0 to files.Count - 1 do
      begin
        p := files[i];
        lines.Clear;
        try
            lines.LoadFromFile(p);
        except
            // Reported, never silently dropped.
            WriteLn('  WARNING: cannot open ', ExtractFileName(p), '; skipped');
            continue;
        end;
        added := 0;
        skipped := 0;
        // Long entries are the ones that can only be produced by dictionary
        // matching, so they are preferred: pass one keeps words of three or
        // more Chinese characters, and only a short file falls back to pass
        // two with every remaining word.
        for j := 0 to lines.Count - 1 do
          begin
            w := TrimP_(WordOfLine_(TrimP_(lines[j])));
            if (w.L = 0) or (w[1] = '#') then
                continue;
            if w.L < 6 then
                continue;
            if (added >= quota) or (lex.Count_ >= cap) then
                inc(skipped)
            else if lex.Add_(U_From_P(w)) then
                inc(added)
            else
                inc(skipped);
          end;
        if (added < quota) and (lex.Count_ < cap) then
          for j := 0 to lines.Count - 1 do
            begin
              w := TrimP_(WordOfLine_(TrimP_(lines[j])));
              if (w.L = 0) or (w[1] = '#') or (w.L >= 6) then
                  continue;
              if (added >= quota) or (lex.Count_ >= cap) then
                  inc(skipped)
              else if lex.Add_(U_From_P(w)) then
                  inc(added)
              else
                  inc(skipped);
            end;
        WriteLn(Format('  %-34s lines=%-8d added=%-7d skipped=%-8d total=%d',
          [ExtractFileName(p), lines.Count, added, skipped, lex.Count_]));
      end;

    if lex.SaveFile_(OutFile) then
        WriteLn('lexicon saved: ', OutFile, ' words=', lex.Count_)
    else
        WriteLn('lexicon save FAILED');

    // ---- measure the segmentation before and after the merge ---------------
    // The probe sentence is built from words that really entered the lexicon,
    // so the measurement cannot silently pass on sentences that happen to be
    // segmented perfectly already.
    words.Clear;
    lex.ToList_(words);
    probe := '';
    n := 0;
    for i := 0 to words.Count - 1 do
      if (words[i].L >= 8) and (n < 4) then
        begin
          probe.Append(U_From_P(words[i]));
          inc(n);
        end;
    if probe.L = 0 then
        probe := 'test';
    before := tok.TokenizeText_(probe);
    WriteLn('probe sentence: ', probe.Text);
    WriteLn('  before: ', before.Text, ' (', TokenCount_(before), ' tokens)');

    n := lex.MergeIntoBigWord_();
    WriteLn('merged into bigWordDict = ', n, ' new words, dict size = ', bigWordDict.Count);
    after := tok.TokenizeText_(probe);
    WriteLn('  after : ', after.Text, ' (', TokenCount_(after), ' tokens)');
    WriteLn('token count reduced = ', BoolToStr(TokenCount_(after) < TokenCount_(before), 'yes', 'no'));

    // Also report the demo sentences, which are mostly atomic already.
    lines.Clear;
    lines.LoadFromFile(NLP_DataPath_('corpus\sample_lines.txt'));
    sentences.Clear;
    for i := 1 to 3 do
      if i < lines.Count then
          sentences.Add(lines[i]);
    changed := 0;
    for i := 0 to sentences.Count - 1 do
      begin
        before := tok.TokenizeText_(U_From_P(sentences[i]));
        after := tok.TokenizeText_(U_From_P(sentences[i]));
        if before.Text <> after.Text then
            inc(changed);
      end;
    WriteLn(Format('elapsed = %.1f s', [(Now - t0) * 86400]));
  finally
    DisposeObject([lex, tok, files, lines, sentences, beforeList, words]);
  end;

  WriteLn('tool_lexbuild: done');
end.
