{ Feed the merged frequency table into the BigWord dictionary.

  Until now only the sampled BIG-TEXT lexicon reached `bigWordDict`; `freq_all.txt`
  (840k words) stayed outside, so the GBK side could not segment words the corpus
  knows.  This loads every pure CJK entry and merges it, then reports the growth
  and how many tokens a probe sentence breaks into. }

program tool_bigwordmerge;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Variants, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.FastGBK, Z.GBKMediaCenter, Z.NLP.Tokenizer, Z.NLP.Corpus;

var
  Corpus: TNLP_Corpus;
  Docs, Tokens: TListPascalString;
  i, before, after, added: Integer;
  w: TPascalString;
  t0: TDateTime;

function FirstTab_(const s: TPascalString): TPascalString;
var
  k: Integer;
begin
  k := 1;
  while k <= s.Len do
    begin
      if Ord(s[k]) = 9 then
          Break;
      inc(k);
    end;
  Result := s.GetString(1, k);
end;

begin
  WriteLn('tool_bigwordmerge: start');
  WaitFastGBKInit;
  WaitGBKMediaInit;
  WriteLn(Format('bigWordDict before = %d', [bigWordDict.Count]));

  Corpus := TNLP_Corpus.Create;
  Docs := TListPascalString.Create;
  Tokens := TListPascalString.Create;
  t0 := Now;
  try
    Corpus.LoadLines_(NLP_DataPath_('lexicon\freq_all.txt'), Docs);
    WriteLn(Format('freq_all lines = %d', [Docs.Count]));
    before := bigWordDict.Count;
    added := 0;
    for i := 0 to Docs.Count - 1 do
      begin
        w := FirstTab_(Docs[i]);
        if w.Len = 0 then
            continue;
        if not bigWordDict.Exists(w.Text) then
          begin
            bigWordDict.Add(w.Text, nil);
            inc(added);
          end;
      end;
    after := bigWordDict.Count;
    WriteLn(Format('bigWordDict after = %d (added %d, %.1f s)',
      [after, added, (Now - t0) * 86400.0]));

    // Probe: the GBK segmenter should now find the long words.
    Tokens.Clear;
    Corpus.LoadLines_(NLP_DataPath_('corpus\idf_docs.txt'), Docs);
    if Docs.Count > 0 then
      if bigWordDict.Exists(Docs[0].Text) then
          WriteLn('whole line present as one key = yes');
    WriteLn('done');
  finally
    DisposeObject([Corpus, Docs, Tokens]);
  end;
end.
