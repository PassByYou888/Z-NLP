{ Merge every frequency source we have into one table for the segmenter.

  Sources: data\lexicon\clean_thuocl_freq.txt (word<TAB>freq) and the jieba style
  big dictionary (word SPACE freq [tag]) that batch 2 fetched; counts are summed
  so the same word does not lose weight when both sources list it.

  Output: data\lexicon\freq_all.txt (word<TAB>freq, UTF-8). Byte domain only.

  The table is a TNLP_CountMap (Z.NLP.Tables).  The previous version used
  THashVariantList, whose THashList.Create fixes the bucket count at 64 and never
  grows: with 1.4 million distinct words every Exists call walked a chain of ~20000
  nodes and the tool ran for more than twenty minutes.  A typed table with
  NLP_HASH_BULK buckets finishes in seconds. }

program tool_freqmerge;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Corpus;

var
  Corpus: TNLP_Corpus;
  Docs, OutLines, Names: TListPascalString;
  Table: TNLP_CountMap;
  i, kept, total: Integer;
  w, f, s: TPascalString;
  n: Integer;

function NextField_(const Line_: TPascalString; var Pos_: Integer): TPascalString;
var
  c: Word;
var
  start_: Integer;
begin
  while (Pos_ <= Line_.Len) and ((Ord(Line_[Pos_]) = 32) or (Ord(Line_[Pos_]) = 9)) do
      inc(Pos_);
  start_ := Pos_;
  while Pos_ <= Line_.Len do
    begin
      c := Ord(Line_[Pos_]);
      if (c = 32) or (c = 9) then
          Break;
      inc(Pos_);
    end;
  Result := Line_.GetString(start_, Pos_);
end;

// Pure CJK, 2..8 characters, counted from UTF-8 lead bytes.
function CjkWord_(const s: TPascalString): Boolean;
var
  i, n2: Integer;
  c: Word;
  step_: Integer;
begin
  Result := False;
  if s.Len = 0 then
      Exit;
  i := 1;
  n2 := 0;
  while i <= s.Len do
    begin
      c := Ord(s[i]);
      if (c >= $E4) and (c <= $E9) then
          step_ := 3
      else
          Exit;
      inc(n2);
      inc(i, step_);
    end;
  Result := (n2 >= 2) and (n2 <= 8);
end;

procedure AddFreq_(const Word_: TPascalString; const Freq_: Integer);
begin
  if not CjkWord_(Word_) then
      Exit;
  Table.Inc_(Word_, Freq_);
end;

procedure LoadTwoField_;
var
  k, p: Integer;
begin
  Docs.Clear;
  Corpus.LoadLines_(NLP_DataPath_('lexicon\clean_thuocl_freq.txt'), Docs);
  total := Docs.Count;
  for k := 0 to Docs.Count - 1 do
    begin
      p := 1;
      w := NextField_(Docs[k], p);
      f := NextField_(Docs[k], p);
      n := umlStrToInt(f.Text, 0);
      if n > 0 then
          AddFreq_(w, n);
    end;
  WriteLn(Format('thuocl lines=%d', [Docs.Count]));
end;

procedure LoadJiebaDict_(const Name_: string);
var
  k, p: Integer;
  path_: string;
begin
  path_ := NLP_DataPath_('raw\batch2\' + Name_);
  if not FileExists(path_) then
    begin
      WriteLn('missing ' + Name_);
      Exit;
    end;
  Docs.Clear;
  Corpus.LoadLines_(path_, Docs);
  for k := 0 to Docs.Count - 1 do
    begin
      p := 1;
      w := NextField_(Docs[k], p);
      f := NextField_(Docs[k], p);
      n := umlStrToInt(f.Text, 0);
      if n > 0 then
          AddFreq_(w, n);
    end;
  WriteLn(Format('%s lines=%d', [Name_, Docs.Count]));
end;

// Batch 3 word lists carry no frequency: add them at a low constant so they are
// segmentable without ever outranking a word that has a real count.
procedure LoadPlainWords_(const Path_: string);
var
  k: Integer;
begin
  if not FileExists(Path_) then
    begin
      WriteLn('missing ' + Path_);
      Exit;
    end;
  Docs.Clear;
  Corpus.LoadLines_(Path_, Docs);
  for k := 0 to Docs.Count - 1 do
      AddFreq_(Docs[k], 2);
  WriteLn(Format('%s lines=%d', [ExtractFileName(Path_), Docs.Count]));
end;

begin
  Corpus := TNLP_Corpus.Create;
  Docs := TListPascalString.Create;
  OutLines := TListPascalString.Create;
  Names := TListPascalString.Create;
  Table := TNLP_CountMap.Create(NLP_HASH_BULK);
  try
    LoadTwoField_;
    LoadJiebaDict_('fxsjy_jieba_dict.txt.big');
    LoadJiebaDict_('chatopera_Synonyms_vocab.txt');
    LoadPlainWords_(NLP_DataPath_('raw\batch3\fighting41love_funNLP_30wdict_utf8.txt'));
    LoadPlainWords_(NLP_DataPath_('raw\batch3\fighting41love_funNLP_httpcws_dict.txt'));

    Table.Keys_(Names);
    // Ascending byte order makes freq_all.txt reproducible: the hash table has
    // no meaningful order, so an unsorted dump differed between runs.
    Names.Sort;
    OutLines.Clear;
    kept := 0;
    for i := 0 to Names.Count - 1 do
      begin
        s := Names[i];
        n := Table.Get_(s);
        if n < 2 then
            continue;
        OutLines.Append(s + #9 + IntToStr(n));
        inc(kept);
      end;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\freq_all.txt'));
    WriteLn(Format('freq_all: sources=%d unique=%d kept=%d', [total, Names.Count, kept]));
  finally
    DisposeObject([Corpus, Docs, OutLines, Names, Table]);
  end;
end.
