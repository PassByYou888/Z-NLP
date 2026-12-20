{ Convert the downloaded public corpora into resources this library can load.

  Everything here stays in the byte domain: source lines are UTF-8 bytes, fields
  are split on raw bytes, and results are written as raw bytes.  Round tripping a
  word through TUPascalString would hand it to the compiler's UTF-16 to Ansi
  conversion, which uses the system code page (CP936) and silently turns every
  Chinese word into GBK.  That is the same failure class as the earlier
  THashTextEngine defect, so the importer avoids the conversion entirely.

  Inputs (nlp_data\raw, resolved by Z.NLP.Env at run time):
    stop_cn / stop_baidu / stop_hit / stop_scu / stop_iso   one word per line
    thuocl_*.txt                                           "word<TAB>freq"
    sent_pos.txt / sent_neg.txt                            one review per line

  Outputs (nlp_data, UTF-8 without BOM):
    lexicon\stopwords_all.txt   one word per line
    lexicon\thuocl_freq.txt     "word<TAB>freq", max frequency wins
    lexicon\thuocl_domain.txt   "word<TAB>domain"
    corpus\sentiment_pos.txt    sampled positive reviews
    corpus\sentiment_neg.txt    sampled negative reviews }

program tool_corpusimport;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Tables, Z.NLP.Corpus;

const
  SampleReviews = 2000;

var
  FreqVal: TNLP_CountMap;   // word bytes -> best frequency
  Stop: TNLP_WordSet;
  DomainLines, OutLines: TListPascalString;
  Corpus: TNLP_Corpus;

// Byte level trim of spaces, tabs and control characters.
function TrimB_(const s: TPascalString): TPascalString;
var
  a, b: Integer;
begin
  Result := '';
  if s.Len = 0 then
      Exit;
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

// Field at Index_ (0 based) of a raw UTF-8 line, split on TAB or space.
function FieldB_(const Line_: TPascalString; Index_: Integer): TPascalString;
var
  i, f: Integer;
  c: AnsiChar;
begin
  Result := '';
  f := 0;
  for i := 1 to Line_.Len do
    begin
      c := AnsiChar(Ord(Line_[i]));
      if (c = #9) or (c = ' ') then
        begin
          if f = Index_ then
              Exit;
          inc(f);
        end
      else if f = Index_ then
          Result.Append(Line_[i]);
    end;
end;

// Last field of a raw line; THUOCL writes "word<TAB> freq" so the numeric tail
// is the last field, not the second one.
function LastFieldB_(const Line_: TPascalString): TPascalString;
var
  i, start_: Integer;
  c: AnsiChar;
begin
  Result := '';
  start_ := 1;
  for i := 1 to Line_.Len do
    begin
      c := AnsiChar(Ord(Line_[i]));
      if (c = #9) or (c = ' ') then
          start_ := i + 1;
    end;
  if start_ <= Line_.Len then
      Result := Line_.GetString(start_, Line_.Len + 1);
end;

// Rejects entries polluted with CJK punctuation or full width symbols; the HIT
// and SCU stop lists contain many stray brackets in their raw form.
function CleanB_(const n: TPascalString): Boolean;
var
  i: Integer;
  c: Word;
begin
  Result := False;
  if n.Len < 1 then
      Exit;
  if n.Len > 30 then
      Exit;
  i := 1;
  while i <= n.Len do
    begin
      c := Ord(n[i]);
      if c < 32 then
          Exit;
      // UTF-8 lead byte: decode just enough to test the punctuation ranges.
      if (c = $E2) or (c = $E3) then      // U+2000..U+303F block
          Exit;
      if c = $EF then                     // U+FF00..U+FF65 block
          Exit;
      inc(i);
    end;
  Result := True;
end;

procedure LoadStops_(const FileName: SystemString);
var
  docs: TListPascalString;
  i: Integer;
  w: TPascalString;
begin
  docs := TListPascalString.Create;
  try
    Corpus.LoadLines_(FileName, docs);
    for i := 0 to docs.Count - 1 do
      begin
        w := TrimB_(FieldB_(docs[i], 0));
        if CleanB_(w) then
            Stop.Include_(w);
      end;
    WriteLn('stops ', ExtractFileName(FileName), ' lines=', docs.Count,
      ' total=', Stop.Count);
  finally
    DisposeObject(docs);
  end;
end;

procedure LoadThuocl_(const FileName: SystemString; const DomainTag: TPascalString);
var
  docs: TListPascalString;
  i, f: Integer;
  w, fs: TPascalString;
begin
  docs := TListPascalString.Create;
  try
    Corpus.LoadLines_(FileName, docs);
    for i := 0 to docs.Count - 1 do
      begin
        w := TrimB_(FieldB_(docs[i], 0));
        if not CleanB_(w) then
            continue;
        fs := TrimB_(LastFieldB_(docs[i]));
        f := 0;
        if fs.Len > 0 then
            f := umlStrToInt(fs.Text, 0);
        // One traversal: keep the larger frequency seen for this word.
        FreqVal.MaxPut_(w, f);
        if DomainTag <> '' then
            DomainLines.Append(w + #9 + DomainTag);
      end;
    WriteLn('thuocl ', ExtractFileName(FileName), ' lines=', docs.Count);
  finally
    DisposeObject(docs);
  end;
end;

procedure SaveFreq_(const FileName: SystemString);
var
  names: TListPascalString;
  i: Integer;
  w: TPascalString;
begin
  names := TListPascalString.Create;
  OutLines.Clear;
  try
    FreqVal.Keys_(names);
    // Keys_ returns bucket order, which depends on the table size and is not
    // reproducible across builds.  Sorting makes the produced file byte stable;
    // every reader of this file is order insensitive.
    names.Sort;
    for i := 0 to names.Count - 1 do
      begin
        w := names[i];
        OutLines.Append(w + #9 + IntToStr(FreqVal.Get_(w)));
      end;
    NLP_WriteUtf8Lines_(OutLines, FileName);
    WriteLn('freq words=', names.Count);
  finally
    DisposeObject(names);
  end;
end;

procedure SampleReviews_(const FileName: SystemString; const OutName: SystemString);
var
  docs: TListPascalString;
  i, kept: Integer;
  line: TPascalString;
begin
  docs := TListPascalString.Create;
  OutLines.Clear;
  try
    Corpus.LoadLines_(FileName, docs);
    kept := 0;
    for i := 0 to docs.Count - 1 do
      begin
        line := TrimB_(docs[i]);
        if line.Len < 10 then
            continue;
        OutLines.Append(line);
        inc(kept);
        if kept >= SampleReviews then
            break;
      end;
    NLP_WriteUtf8Lines_(OutLines, OutName);
    WriteLn('reviews ', ExtractFileName(FileName), ' read=', docs.Count,
      ' kept=', kept);
  finally
    DisposeObject(docs);
  end;
end;

var
  i: Integer;
  tag: TPascalString;
  thuocl: array [0..10] of array [0..1] of string = (
    ('thuocl_it.txt', 'IT'), ('thuocl_medical.txt', 'MEDICAL'),
    ('thuocl_law.txt', 'LAW'), ('thuocl_chengyu.txt', 'CHENGYU'),
    ('thuocl_diming.txt', 'DIMING'), ('thuocl_poem.txt', 'POEM'),
    ('thuocl_animal.txt', 'ANIMAL'), ('thuocl_caijing.txt', 'CAIJING'),
    ('thuocl_car.txt', 'CAR'), ('thuocl_food.txt', 'FOOD'),
    ('thuocl_person.txt', 'PERSON'));
  stops: array [0..4] of string = ('stop_cn.txt', 'stop_baidu.txt',
    'stop_hit.txt', 'stop_scu.txt', 'stop_iso.txt');
begin
  WriteLn('tool_corpusimport: start');
  // Bulk bucket counts: thuocl_freq reaches about 140k words here, and a table
  // built with the word size (8192) would walk long chains for every insert.
  FreqVal := TNLP_CountMap.Create(NLP_HASH_BULK);
  Stop := TNLP_WordSet.Create(NLP_HASH_WORD);
  DomainLines := TListPascalString.Create;
  OutLines := TListPascalString.Create;
  Corpus := TNLP_Corpus.Create;
  try
    for i := Low(stops) to High(stops) do
        LoadStops_(NLP_DataPath_('raw\' + stops[i]));

    OutLines.Clear;
    Stop.Keys_(OutLines);
    OutLines.Sort;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\stopwords_all.txt'));
    WriteLn('stopwords_all=', Stop.Count);

    for i := Low(thuocl) to High(thuocl) do
      begin
        tag := thuocl[i][1];
        LoadThuocl_(NLP_DataPath_('raw\' + thuocl[i][0]), tag);
      end;

    SaveFreq_(NLP_DataPath_('lexicon\thuocl_freq.txt'));
    NLP_WriteUtf8Lines_(DomainLines, NLP_DataPath_('lexicon\thuocl_domain.txt'));
    WriteLn('domain lines=', DomainLines.Count);

    SampleReviews_(NLP_DataPath_('raw\sent_pos.txt'), NLP_DataPath_('corpus\sentiment_pos.txt'));
    SampleReviews_(NLP_DataPath_('raw\sent_neg.txt'), NLP_DataPath_('corpus\sentiment_neg.txt'));
  finally
    DisposeObject([FreqVal, Stop, DomainLines, OutLines, Corpus]);
  end;
  WriteLn('tool_corpusimport: done');
end.
