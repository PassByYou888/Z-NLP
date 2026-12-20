{ Turn the jieba IDF table into a Z style "word<TAB>weight" file.

  Source: downloads\batch2\fxsjy_jieba_idf.txt.big (word SPACE idf, about 250k
  lines).  Only pure CJK words of 2..8 chars with a positive weight are kept,
  because anything else would pollute keyword scoring.

  Output: data\lexicon\idf_all.txt, consumed by TNLP_TFIDF.LoadIdfFile_. }

program tool_idfbuild;

{$I ..\dep\Z.Define.inc}

uses SysUtils, Z.NLP.Env, Variants, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.UnicodeMixedLib, Z.NLP.Corpus;

var
  Corpus: TNLP_Corpus;
  Docs, OutLines: TListPascalString;
  i, p, kept: Integer;
  w, f: TPascalString;
  idf: Double;

function NextField_(const Line_: TPascalString; var Pos_: Integer): TPascalString;
var
  start_: Integer;
  c: Word;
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

function CjkWord_(const s: TPascalString; MinC, MaxC: Integer): Boolean;
var
  i, n: Integer;
  c: Word;
  step_: Integer;
begin
  Result := False;
  if s.Len = 0 then
      Exit;
  i := 1;
  n := 0;
  while i <= s.Len do
    begin
      c := Ord(s[i]);
      if (c >= $E4) and (c <= $E9) then
          step_ := 3
      else
          Exit;
      inc(n);
      inc(i, step_);
    end;
  Result := (n >= MinC) and (n <= MaxC);
end;

begin
  Corpus := TNLP_Corpus.Create;
  Docs := TListPascalString.Create;
  OutLines := TListPascalString.Create;
  try
    Corpus.LoadLines_(NLP_DataPath_('raw\batch2\fxsjy_jieba_idf.txt.big'), Docs);
    WriteLn(Format('idf source lines=%d', [Docs.Count]));
    kept := 0;
    for i := 0 to Docs.Count - 1 do
      begin
        p := 1;
        w := NextField_(Docs[i], p);
        f := NextField_(Docs[i], p);
        if not CjkWord_(w, 2, 8) then
            continue;
        idf := StrToFloatDef(f.Text, 0);
        if idf <= 0 then
            continue;
        OutLines.Append(w + #9 + FormatFloat('0.000000', idf));
        inc(kept);
      end;
    NLP_WriteUtf8Lines_(OutLines, NLP_DataPath_('lexicon\idf_all.txt'));
    WriteLn(Format('idf_all kept=%d', [kept]));
  finally
    DisposeObject([Corpus, Docs, OutLines]);
  end;
end.
