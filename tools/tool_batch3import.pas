{ Import batch 3 assets.

  1. funNLP 30wdict / httpcws_dict: one word per line, no frequencies.  Filtered
     to pure CJK 2..8 chars and merged into nlp_data\lexicon\freq_all.txt with a low
     default frequency (2), so a new word is segmentable but can never dominate
     a word we already have real counts for.
  2. Ancient_Names_Corpus_25W: traditional Chinese personal names, two header
     lines first.  Added to nlp_data\lexicon\clean_thuocl_domain.txt as the
     ANCIENT_PERSON domain, skipping names that already carry another tag.

  Byte domain only: words never pass through a wide string. }

program tool_batch3import;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Corpus;

const
  NewWordFreq = 2;

var
  Corpus: TNLP_Corpus;
  Docs, OutLines, NewWords, Domain: TListPascalString;
  Freq: TNLP_CountMap;      // declared for the batch-4 hook, unused for now
  Seen: TNLP_WordSet;
  i, kept, added, merged: Integer;
  w, line_: TPascalString;

function CjkWord_(const s: TPascalString; MinC, MaxC: Integer): Boolean;
var
  i2, n: Integer;
  c: Word;
  step_: Integer;
begin
  Result := False;
  if s.Len = 0 then
      Exit;
  i2 := 1;
  n := 0;
  while i2 <= s.Len do
    begin
      c := Ord(s[i2]);
      if (c >= $E4) and (c <= $E9) then
          step_ := 3
      else
          Exit;
      inc(n);
      inc(i2, step_);
    end;
  Result := (n >= MinC) and (n <= MaxC);
end;

// Text before the first tab, trimmed.  Used for both frequency and domain tables.
function FirstField_(const s: TPascalString): TPascalString;
var
  i2: Integer;
begin
  i2 := 1;
  while i2 <= s.Len do
    begin
      if Ord(s[i2]) = 9 then
          Break;
      inc(i2);
    end;
  Result := s.GetString(1, i2);
end;

procedure LoadWordFile_(const Path_: string; const Out_: TListPascalString;
  const Skip_: Integer);
var
  k: Integer;
begin
  Docs.Clear;
  Corpus.LoadLines_(Path_, Docs);
  WriteLn(Format('%s lines=%d', [ExtractFileName(Path_), Docs.Count]));
  for k := Skip_ to Docs.Count - 1 do
    begin
      w := Docs[k];
      if not CjkWord_(w, 2, 8) then
          continue;
      if Seen.Has_(w) then
          continue;
      Seen.Include_(w);
      Out_.Append(w);
    end;
end;

begin
  Corpus := TNLP_Corpus.Create;
  Docs := TListPascalString.Create;
  OutLines := TListPascalString.Create;
  NewWords := TListPascalString.Create;
  Domain := TListPascalString.Create;
  Freq := TNLP_CountMap.Create(NLP_HASH_BULK);
  Seen := TNLP_WordSet.Create(NLP_HASH_BULK);
  try
    // ---- 1. collect new words ----
    LoadWordFile_(NLP_DataPath_('raw\batch3\fighting41love_funNLP_30wdict_utf8.txt'), NewWords, 0);
    LoadWordFile_(NLP_DataPath_('raw\batch3\fighting41love_funNLP_httpcws_dict.txt'), NewWords, 0);
    WriteLn(Format('new words kept=%d', [NewWords.Count]));

    // ---- 2. rewrite freq_all with the new words appended at NewWordFreq ----
    Corpus.LoadLines_(NLP_DataPath_('lexicon\freq_all.txt'), Docs);
    OutLines.Clear;
    merged := 0;
    for i := 0 to Docs.Count - 1 do
      begin
        line_ := Docs[i];
        w := FirstField_(line_);
        if w.Len = 0 then
            continue;
        Seen.Include_(w);
        OutLines.Append(line_);
      end;
    added := 0;
    for i := 0 to NewWords.Count - 1 do
      begin
        w := NewWords[i];
        if Seen.Has_(w) then
            continue;
        Seen.Include_(w);
        OutLines.Append(w + #9 + IntToStr(NewWordFreq));
        inc(added);
      end;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\freq_all.txt'));
    WriteLn(Format('freq_all: old=%d added=%d total=%d', [Docs.Count, added, OutLines.Count]));

    // ---- 3. ancient names into the domain table ----
    Seen.Clear;
    Domain.Clear;
    Docs.Clear;
    Corpus.LoadLines_(NLP_DataPath_('raw\batch3\fighting41love_funNLP_Ancient_Names_Corpus_25W_.txt'), Docs);
    WriteLn(Format('ancient names lines=%d', [Docs.Count]));
    kept := 0;
    for i := 2 to Docs.Count - 1 do
      begin
        w := Docs[i];
        if not CjkWord_(w, 2, 8) then
            continue;
        if Seen.Has_(w) then
            continue;
        Seen.Include_(w);
        Domain.Append(w);
        inc(kept);
      end;
    WriteLn(Format('ancient unique names=%d', [kept]));

    Seen.Clear;
    Docs.Clear;
    Corpus.LoadLines_(NLP_DataPath_('lexicon\clean_thuocl_domain.txt'), Docs);
    OutLines.Clear;
    merged := 0;
    for i := 0 to Docs.Count - 1 do
      begin
        line_ := Docs[i];
        w := FirstField_(line_);
        if w.Len = 0 then
            continue;
        Seen.Include_(w);
        OutLines.Append(line_);
      end;
    added := 0;
    for i := 0 to Domain.Count - 1 do
      begin
        w := Domain[i];
        if Seen.Has_(w) then
            continue;
        Seen.Include_(w);
        OutLines.Append(w + #9 + 'ANCIENT_PERSON');
        inc(added);
      end;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\clean_thuocl_domain.txt'));
    WriteLn(Format('domain: old=%d added=%d total=%d', [Docs.Count, added, OutLines.Count]));
  finally
    DisposeObject([Corpus, Docs, OutLines, NewWords, Domain, Seen]);
  end;
end.
