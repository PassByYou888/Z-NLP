{ Clean and distil the downloaded corpora before they feed the NLP units.

  All processing stays in the byte domain (UTF-8 in, UTF-8 out): a word is never
  handed to a wide string, because the compiler would convert it with the system
  code page.  Length and character class tests read the UTF-8 lead bytes directly.

  Rules:
    stop words   keep CJK words and ASCII words, drop digits and symbols, 1..8 chars
    THUOCL       keep pure CJK words of 2..6 chars with freq >= MinFreq, top by freq
    domain       same filters, one dominant domain per word, capped
    reviews      drop URLs, ads and very short/long lines, drop duplicates

  Outputs (nlp_data):
    lexicon\clean_stopwords.txt, clean_thuocl_freq.txt, clean_thuocl_domain.txt
    corpus\clean_sentiment_pos.txt, clean_sentiment_neg.txt }

program tool_corpusclean;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Corpus;

const
  MinFreq = 5;
  MaxWords = 100000;
  MaxDomainWords = 90000;
  MaxReviews = 1600;
  MinReviewBytes = 24;
  MaxReviewBytes = 900;

var
  Corpus: TNLP_Corpus;
  Docs, OutLines, Lines: TListPascalString;
  Seen: TNLP_WordSet;

// UTF-8 aware byte classifier.  Returns 0 for CJK, 1 for ASCII letter, 2 for
// ASCII digit, 3 for anything else, and the byte length in Step_.
function ClassOf_(const s: TPascalString; Pos_: Integer; var Step_: Integer): Integer;
var
  c: Word;
begin
  c := Ord(s[Pos_]);
  Step_ := 1;
  if (c >= $E4) and (c <= $E9) then
    begin
      Step_ := 3;
      Result := 0;
    end
  else if (c >= Ord('A')) and (c <= Ord('z')) and ((c <= Ord('Z')) or (c >= Ord('a'))) then
      Result := 1
  else if (c >= Ord('0')) and (c <= Ord('9')) then
      Result := 2
  else
      Result := 3;
end;

// Number of characters (CJK counted once, ASCII bytes counted once).
function CharLen_(const s: TPascalString): Integer;
var
  i, step_: Integer;
begin
  Result := 0;
  i := 1;
  while i <= s.Len do
    begin
      ClassOf_(s, i, step_);
      inc(Result);
      inc(i, step_);
    end;
end;

// Word quality: pure CJK with the given character range, no ASCII, no symbols.
function PureCjk_(const s: TPascalString; MinChars, MaxChars: Integer): Boolean;
var
  i, step_, n, cls: Integer;
begin
  Result := False;
  if s.Len = 0 then
      Exit;
  i := 1;
  n := 0;
  while i <= s.Len do
    begin
      cls := ClassOf_(s, i, step_);
      if cls <> 0 then
          Exit;
      inc(n);
      inc(i, step_);
    end;
  Result := (n >= MinChars) and (n <= MaxChars);
end;

// Stop words: CJK or ASCII letters only, digits and punctuation rejected.
function NiceStop_(const s: TPascalString): Boolean;
var
  i, step_, n, cls: Integer;
  hasAscii: Boolean;
begin
  Result := False;
  if s.Len = 0 then
      Exit;
  i := 1;
  n := 0;
  hasAscii := False;
  while i <= s.Len do
    begin
      cls := ClassOf_(s, i, step_);
      if cls = 2 then
          Exit;             // digits make aggressive stop lists noisy
      if cls = 3 then
          Exit;
      if cls = 1 then
          hasAscii := True;
      inc(n);
      inc(i, step_);
    end;
  if n > 8 then
      Exit;
  // Single ASCII letters are worthless as stop words.
  Result := not (hasAscii and (n = 1));
end;

function SpaceByte_(const s: TPascalString; Pos_: Integer): Boolean;
var
  c: Word;
begin
  c := Ord(s[Pos_]);
  Result := (c = 9) or (c = 32);
end;

// Field Index_ (0 based) of a tab/space separated raw line.
function FieldB_(const Line_: TPascalString; Index_: Integer): TPascalString;
var
  i, f, step_, cls: Integer;
begin
  Result := '';
  f := 0;
  i := 1;
  while i <= Line_.Len do
    begin
      if SpaceByte_(Line_, i) then
        begin
          if f = Index_ then
              Exit;
          inc(f);
          inc(i);
        end
      else if f = Index_ then
        begin
          cls := ClassOf_(Line_, i, step_);
          Result.Append(Line_.GetString(i, i + step_));
          inc(i, step_);
        end
      else
        begin
          ClassOf_(Line_, i, step_);
          inc(i, step_);
        end;
    end;
end;

function LastFieldB_(const Line_: TPascalString): TPascalString;
var
  i, start_, step_, cls: Integer;
begin
  start_ := 1;
  i := 1;
  while i <= Line_.Len do
    begin
      if SpaceByte_(Line_, i) then
          start_ := i + 1;
      ClassOf_(Line_, i, step_);
      inc(i, step_);
    end;
  Result := Line_.GetString(start_, Line_.Len + 1);
  // Trim without the overloaded UnicodeMixedLib helpers: byte level only.
  while (Result.Len > 0) and (Ord(Result[1]) <= 32) do
      Result := Result.GetString(2, Result.Len + 1);
  while (Result.Len > 0) and (Ord(Result[Result.Len]) <= 32) do
      Result := Result.GetString(1, Result.Len);
end;

function TrimB_(const s: TPascalString): TPascalString;
var
  a, b: Integer;
begin
  a := 1;
  b := s.Len;
  while (a <= b) and (Ord(s[a]) <= 32) do
      inc(a);
  while (b >= a) and (Ord(s[b]) <= 32) do
      dec(b);
  if b >= a then
      Result := s.GetString(a, b + 1)
  else
      Result := '';
end;

procedure CleanStopWords_;
var
  i, added, read_, t2: Integer;
  w: TPascalString;
  src: array [0..5] of string;
begin
  Docs := TListPascalString.Create;
  OutLines.Clear;
  try
    read_ := 0;
    // Every stop list we have, batch 1 and batch 2, merged and re-cleaned.
    src[0] := NLP_DataPath_('lexicon\stopwords_all.txt');
    src[1] := NLP_DataPath_('raw\batch2\shibing624_pycorrector_stopwords.txt');
    src[2] := NLP_DataPath_('raw\batch2\isnowfy_snownlp_stopwords.txt');
    src[3] := NLP_DataPath_('raw\batch2\chatopera_Synonyms_stopwords.txt');
    src[4] := NLP_DataPath_('raw\batch2\ownthink_Jiagu_stopwords.txt');
    src[5] := NLP_DataPath_('raw\batch2\fxsjy_jieba_stop_words.txt');
    for t2 := Low(src) to High(src) do
      begin
        if not FileExists(src[t2]) then
          begin
            WriteLn('missing ' + src[t2]);
            continue;
          end;
        Docs.Clear;
        Corpus.LoadLines_(src[t2], Docs);
        WriteLn(Format('  source %s lines=%d', [src[t2], Docs.Count]));
        inc(read_, Docs.Count);
        for i := 0 to Docs.Count - 1 do
          begin
            w := TrimB_(Docs[i]);
            if NiceStop_(w) and (not Seen.Has_(w)) then
              begin
                Seen.Include_(w);
                OutLines.Append(w);
              end;
          end;
      end;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\clean_stopwords.txt'));
    added := OutLines.Count;
    WriteLn(Format('stopwords: read=%d kept=%d dropped=%d', [read_, added, read_ - added]));
  finally
    DisposeObject(Docs);
  end;
end;

// Emit "word<TAB>freq" above an adaptive frequency threshold so that the output
// stays inside MaxWords without needing a full sort.
procedure EmitFreq_(const freq: TNLP_CountMap; const names: TListPascalString;
  const out_: TListPascalString);
var
  thr, c, i: Integer;
begin
  thr := MinFreq;
  repeat
    c := 0;
    for i := 0 to names.Count - 1 do
      if freq.Get_(names[i]) >= thr then
          inc(c);
    if c > MaxWords then
        thr := thr * 2
    else
        Break;
  until False;
  out_.Clear;
  for i := 0 to names.Count - 1 do
    if freq.Get_(names[i]) >= thr then
        out_.Append(names[i] + #9 + IntToStr(freq.Get_(names[i])));
end;

// Emit "word<TAB>domain" for the words that survived, capped.
procedure EmitDomain_(const freq: TNLP_CountMap; const tags: TNLP_TextMap;
  const names: TListPascalString; const out_: TListPascalString);
var
  thr, c, i: Integer;
  w: TPascalString;
begin
  thr := MinFreq;
  repeat
    c := 0;
    for i := 0 to names.Count - 1 do
      if freq.Get_(names[i]) >= thr then
          inc(c);
    if c > MaxDomainWords then
        thr := thr * 2
    else
        Break;
  until False;
  out_.Clear;
  for i := 0 to names.Count - 1 do
    begin
      w := names[i];
      if (freq.Get_(w) >= thr) and tags.Has_(w) then
          out_.Append(w + #9 + tags.Get_(w));
    end;
end;

procedure CleanThuocl_;var
  freq: TNLP_CountMap;
  domain: TNLP_CountMap;      // word -> best frequency seen with a domain
  domtag: TNLP_TextMap;
  i, f, cur, kept: Integer;
  w, fs, line_: TPascalString;
  // The batch2 "lishimingren" download is byte for byte thuocl_person.txt
  // (same 163,136 bytes, same SHA-256), so it is not a twelfth source: keeping
  // it only produced a phantom LISHIMINGREN tag that won a few words whenever
  // the two files were merged in the other order.  Eleven sources, eleven tags.
  thuocl: array [0..10] of string = ('thuocl_it.txt',
    'thuocl_medical.txt', 'thuocl_law.txt',
    'thuocl_chengyu.txt', 'thuocl_diming.txt',
    'thuocl_poem.txt', 'thuocl_animal.txt',
    'thuocl_caijing.txt', 'thuocl_car.txt',
    'thuocl_food.txt', 'thuocl_person.txt');
  tags: array [0..10] of string = ('IT', 'MEDICAL', 'LAW', 'CHENGYU', 'DIMING',
    'POEM', 'ANIMAL', 'CAIJING', 'CAR', 'FOOD', 'PERSON');
  t: Integer;
begin
  freq := TNLP_CountMap.Create(NLP_HASH_BULK);
  domain := TNLP_CountMap.Create(NLP_HASH_BULK);
  domtag := TNLP_TextMap.Create(NLP_HASH_BULK);
  Docs := TListPascalString.Create;
  try
    for t := Low(thuocl) to High(thuocl) do
      begin
        Docs.Clear;
        Corpus.LoadLines_(NLP_DataPath_('raw\' + thuocl[t]), Docs);
        for i := 0 to Docs.Count - 1 do
          begin
            w := TrimB_(FieldB_(Docs[i], 0));
            if not PureCjk_(w, 2, 6) then
                continue;
            fs := LastFieldB_(Docs[i]);
            f := 0;
            if fs.Len > 0 then
                f := umlStrToInt(fs.Text, 0);
            if f < MinFreq then
                continue;
            if f > freq.Get_(w) then
              begin
                freq.Put_(w, f);
                if f > domain.Get_(w) then
                  begin
                    domain.Put_(w, f);
                    domtag.Put_(w, tags[t]);
                    // Store the tag keyed by word, exactly the string the domain
                    // file carries; no variant round trip is involved any more.
                  end;
              end;
          end;
        WriteLn('thuocl ', ExtractFileName(thuocl[t]), ' lines=', Docs.Count);
      end;

    // Keep the highest frequency words, sorted by a simple insertion of buckets.
    OutLines.Clear;
    Docs.Clear;   // reuse as a temporary holder of words
    freq.Keys_(Docs);
    Docs.Sort;    // deterministic output order, independent of bucket layout
    kept := 0;
    if Docs.Count > MaxWords then
        kept := Docs.Count - MaxWords;   // number to drop
    WriteLn(Format('thuocl: unique=%d cap=%d', [Docs.Count, MaxWords]));

    EmitFreq_(freq, Docs, OutLines);
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\clean_thuocl_freq.txt'));
    WriteLn('clean freq words=', OutLines.Count);

    OutLines.Clear;
    EmitDomain_(domain, domtag, Docs, OutLines);
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\clean_thuocl_domain.txt'));
    WriteLn('clean domain words=', OutLines.Count);
  finally
    DisposeObject([freq, domain, domtag]);
    DisposeObject(Docs);
  end;
end;

procedure CleanReviews_(const InName, OutName: SystemString);
var
  i, kept: Integer;
  line_: TPascalString;
  bad: Boolean;
begin
  Docs := TListPascalString.Create;
  OutLines.Clear;
  try
    Corpus.LoadLines_(InName, Docs);
    kept := 0;
    for i := 0 to Docs.Count - 1 do
      begin
        line_ := TrimB_(Docs[i]);
        if (line_.Len < MinReviewBytes) or (line_.Len > MaxReviewBytes) then
            continue;
        // Drop URLs and advertising noise that pollute the labels.
        bad := (Pos('http', line_.Text) > 0) or (Pos('www', line_.Text) > 0) or
          (Pos('淘宝', line_.Text) > 0) or (Pos('微信', line_.Text) > 0);
        if bad then
            continue;
        if Seen.Has_(line_) then
            continue;
        Seen.Include_(line_);
        OutLines.Append(line_);
        inc(kept);
        if kept >= MaxReviews then
            break;
      end;
    NLP_WriteUtf8Lines_(OutLines, OutName);
    WriteLn(Format('reviews kept=%d of %d', [kept, Docs.Count]));
  finally
    DisposeObject(Docs);
  end;
end;

begin
  WriteLn('tool_corpusclean: start');
  Corpus := TNLP_Corpus.Create;
  OutLines := TListPascalString.Create;
  Lines := TListPascalString.Create;
  Seen := TNLP_WordSet.Create(NLP_HASH_BULK);
  try
    CleanStopWords_;
    CleanThuocl_;
    Seen.Clear;
    CleanReviews_(NLP_DataPath_('corpus\sentiment_pos.txt'), NLP_DataPath_('corpus\clean_sentiment_pos.txt'));
    Seen.Clear;
    CleanReviews_(NLP_DataPath_('corpus\sentiment_neg.txt'), NLP_DataPath_('corpus\clean_sentiment_neg.txt'));
  finally
    DisposeObject([Corpus, OutLines, Lines, Seen]);
  end;
  WriteLn('tool_corpusclean: done');
end.
