{ Learn the weighted sentiment lexicon from the cleaned review corpus.

  Why a tool and not a test: nlp_data\lexicon\learned_sentiment.txt belongs to
  the shipped data set, so nlp_tools\rebuild_data.ps1 has to be able to reproduce
  it.  It used to be written as a side effect of test_clean_eval, which meant a
  fresh rebuild left the table stale until somebody ran the test suite.

  Method (the one test_clean_eval evaluates):
    * train split = the first TrainPerClass reviews of each class
    * tokens of 2+ bytes counted per class
    * score = log((pos + 0.5) / (neg + 0.5)), kept when pos+neg >= MinOccurs
      and |score| >= MinAbsScore
    * words that only occur in the negative split score log(0.5 / (neg + 0.5))
  Output is "word<TAB>score" sorted by word, so the file is byte reproducible.

  Byte domain only: text is lifted to the wide API with U_From_P, the byte
  bridge, and nothing passes through a code page conversion. }

program tool_sentlearn;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Corpus;

const
  TrainPerClass = 1100;   // the split test_clean_eval evaluates
  MinOccurs = 6;
  MinAbsScore = 0.6;

var
  Corpus: TNLP_Corpus;
  Tok: TNLP_Tokenizer;
  PosDocs, NegDocs, Tokens, OutLines, Names: TListPascalString;
  PosCount, NegCount: TNLP_CountMap;
  i, k, written: Integer;
  w, s: TPascalString;
  cp, cn: Integer;
  score: Double;

procedure CountDoc_(const Doc_: TPascalString; const Table: TNLP_CountMap);
var
  k2: Integer;
  w2: TPascalString;
begin
  Tokens.Clear;
  Tok.Tokenize_(U_From_P(Doc_), Tokens);
  for k2 := 0 to Tokens.Count - 1 do
    begin
      w2 := Tokens[k2];
      if w2.Len < 2 then
          continue;
      Table.Inc_(w2);
    end;
end;

begin
  Corpus := TNLP_Corpus.Create;
  Tok := TNLP_Tokenizer.Create;
  PosDocs := TListPascalString.Create;
  NegDocs := TListPascalString.Create;
  Tokens := TListPascalString.Create;
  OutLines := TListPascalString.Create;
  Names := TListPascalString.Create;
  PosCount := TNLP_CountMap.Create(NLP_HASH_WORD);
  NegCount := TNLP_CountMap.Create(NLP_HASH_WORD);
  try
    Tok.LoadFreqFile_(NLP_DataPath_('lexicon\clean_thuocl_freq.txt'));
    Tok.SegMode := nkmMaxProb;
    WriteLn(Format('freq words loaded=%d', [Tok.FreqCount_]));

    Corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_pos.txt'), PosDocs);
    Corpus.LoadLines_(NLP_DataPath_('corpus\clean_sentiment_neg.txt'), NegDocs);
    WriteLn(Format('clean corpus: pos=%d neg=%d', [PosDocs.Count, NegDocs.Count]));
    if (PosDocs.Count < TrainPerClass) or (NegDocs.Count < TrainPerClass) then
      begin
        WriteLn('tool_sentlearn: corpus smaller than the training split');
        Halt(1);
      end;

    for i := 0 to TrainPerClass - 1 do
      begin
        CountDoc_(PosDocs[i], PosCount);
        CountDoc_(NegDocs[i], NegCount);
      end;
    WriteLn(Format('token counts: pos=%d neg=%d', [PosCount.Count, NegCount.Count]));

    OutLines.Clear;
    PosCount.Keys_(Names);
    for i := 0 to Names.Count - 1 do
      begin
        s := Names[i];
        cp := PosCount.Get_(s);
        cn := NegCount.Get_(s);
        if cp + cn < MinOccurs then
            continue;
        score := Ln((cp + 0.5) / (cn + 0.5));
        if Abs(score) < MinAbsScore then
            continue;
        OutLines.Append(s + #9 + FormatFloat('0.000000', score));
      end;

    // Words that only appear in the negative split are just as informative.
    Names.Clear;
    NegCount.Keys_(Names);
    for i := 0 to Names.Count - 1 do
      begin
        s := Names[i];
        if PosCount.Has_(s) then
            continue;
        cn := NegCount.Get_(s);
        if cn < MinOccurs then
            continue;
        score := Ln(0.5 / (cn + 0.5));
        OutLines.Append(s + #9 + FormatFloat('0.000000', score));
      end;

    // Sorting makes the file independent of hash bucket layout, so the same
    // corpus always produces the same bytes.
    OutLines.Sort;
    written := OutLines.Count;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\learned_sentiment.txt'));
    WriteLn(Format('learned sentiment: entries=%d', [written]));
  finally
    DisposeObject([Corpus, Tok, PosDocs, NegDocs, Tokens, OutLines, Names, PosCount, NegCount]);
  end;
  WriteLn('tool_sentlearn: done');
end.
