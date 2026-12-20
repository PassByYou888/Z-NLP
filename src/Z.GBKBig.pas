{ ****************************************************************************** }
{ * GBK Big data                                                               * }
{ ****************************************************************************** }
unit Z.GBKBig;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream, Z.ListEngine, Z.UnicodeMixedLib,
  Z.NLP.Tables;

// Typed entry points.  These are what new projects should call: the analysis
// histograms live in a TNLP_CountMap, so nothing on the hot path is boxed into
// a Variant and a misspelt key cannot silently create a second table.
//
// BigKeyAnalysis_ : token -> occurrences over every bigKeyDict entry.
// BigKeyValue_    : same histogram, restricted to the keys found in s.
procedure BigKeyAnalysis_(const Analysis: TNLP_CountMap);
function BigKeyValue_(const s: TUPascalString; const MatchSingleWord: Boolean; const Analysis: TNLP_CountMap): Integer;

// Legacy overloads kept for projects written against Z.ListEngine.  They
// convert the typed result at the boundary, so both APIs share one code path.
procedure BigKeyAnalysis(const Analysis: THashVariantList);
function BigKeyValue(const s: TUPascalString; const MatchSingleWord: Boolean; const Analysis: THashVariantList): Integer;

function BigKey(const s: TUPascalString; const MatchSingleWord: Boolean; const Unidentified, Completed: TListPascalString): Integer;
function BigKeyWord(const s: TUPascalString; const MatchSingleWord: Boolean): TPascalString;

function BigWord(const s: TUPascalString; const MatchSingleWord: Boolean; const Unidentified, Completed: TListPascalString): Integer; overload;
function BigWord(const s: TUPascalString; const MatchSingleWord: Boolean): TPascalString; overload;

implementation

uses Z.GBKMediaCenter, Z.GBK, Z.GBKVec;

type
  TBigKeyAnalysis = class(TCore_Object_Intermediate)
    output: TNLP_CountMap;
    procedure doProgress(Sender: THashStringList; Name: PSystemString; const v: SystemString);
  end;

procedure TBigKeyAnalysis.doProgress(Sender: THashStringList; Name: PSystemString; const v: SystemString);
begin
  // v is one dictionary entry's analysis text; ',;'#9 separates its fields.
  NLP_SeparatorInto_(v, output, ',;'#9);
end;

procedure BigKeyAnalysis_(const Analysis: TNLP_CountMap);
var
  tmp: TBigKeyAnalysis;
begin
  if Analysis = nil then
      exit;
  tmp := TBigKeyAnalysis.Create;
  tmp.output := Analysis;
  bigKeyDict.ProgressM(tmp.doProgress);
  DisposeObject(tmp);
end;

procedure BigKeyAnalysis(const Analysis: THashVariantList);
var
  typed: TNLP_CountMap;
begin
  if Analysis = nil then
      exit;
  typed := TNLP_CountMap.Create(NLP_HASH_WORD);
  try
    BigKeyAnalysis_(typed);
    NLP_FlushToVariant_(typed, Analysis);
  finally
    DisposeObject(typed);
  end;
end;

function BigKey(const s: TUPascalString; const MatchSingleWord: Boolean; const Unidentified, Completed: TListPascalString): Integer;
var
  n, tmp: TUPascalString;
  i, j: Integer;
  Successed: Boolean;
begin
  n := GBKString(s);
  Result := 0;

  i := 1;
  while i <= n.L do
    begin
      Successed := False;
      j := umlMin(bigKeyDict.HashList.MaxKeySize, n.L - i + 1);
      while j > 1 do
        begin
          tmp := n.Copy(i, j);
          Successed := bigKeyDict.Exists(tmp);
          if Successed then
            begin
              Completed.Add(tmp);   // U -> byte container: keep the UTF-8 bytes, never route through .Text
              inc(Result);
              inc(i, j);
              Break;
            end;
          dec(j);
        end;

      if not Successed then
        begin
          Successed := MatchSingleWord and bigKeyDict.Exists(n[i]);
          if Successed then
            begin
              Completed.Add(n[i]);
              inc(Result);
            end
          else
            begin
              Unidentified.Add(n[i]);
            end;
          inc(i);
        end;
    end;
end;

function BigKeyValue_(const s: TUPascalString; const MatchSingleWord: Boolean; const Analysis: TNLP_CountMap): Integer;
var
  Unidentified: TListPascalString;
  Completed: TListPascalString;
  i: Integer;
begin
  Result := 0;
  if Analysis = nil then
      exit;
  Analysis.Clear;
  Unidentified := TListPascalString.Create;
  Completed := TListPascalString.Create;
  try
    Result := BigKey(s, MatchSingleWord, Unidentified, Completed);
    if Result > 0 then
      for i := 0 to Completed.Count - 1 do
          NLP_SeparatorInto_(bigKeyDict.GetDefaultValue(Completed[i], ''), Analysis, ',;'#9);
  finally
    DisposeObject([Unidentified, Completed]);
  end;
end;

function BigKeyValue(const s: TUPascalString; const MatchSingleWord: Boolean; const Analysis: THashVariantList): Integer;
var
  typed: TNLP_CountMap;
begin
  Result := 0;
  if Analysis = nil then
      exit;
  typed := TNLP_CountMap.Create(NLP_HASH_TAG);
  try
    Result := BigKeyValue_(s, MatchSingleWord, typed);
    // BigKeyValue_ clears its table, so the legacy contract (the caller's table
    // is emptied first) has to be replayed here before the flush accumulates.
    Analysis.Clear;
    NLP_FlushToVariant_(typed, Analysis);
  finally
    DisposeObject(typed);
  end;
end;

function BigKeyWord(const s: TUPascalString; const MatchSingleWord: Boolean): TPascalString;
var
  Unidentified: TListPascalString;
  Completed: TListPascalString;
  i: Integer;
begin
  Result := '';
  Unidentified := TListPascalString.Create;
  Completed := TListPascalString.Create;
  if BigKey(s, MatchSingleWord, Unidentified, Completed) > 0 then
    begin
      for i := 0 to Completed.Count - 1 do
        begin
          if Result.L > 0 then
              Result.Append(',');
          Result.Append(Completed[i]);
        end;
    end;
  DisposeObject([Unidentified, Completed]);
end;

function BigWord(const s: TUPascalString; const MatchSingleWord: Boolean; const Unidentified, Completed: TListPascalString): Integer;
var
  n, tmp: TUPascalString;
  i, j: Integer;
  Successed: Boolean;
begin
  n := GBKString(s);
  Result := 0;

  i := 1;
  while i <= n.L do
    begin
      Successed := False;
      j := umlMin(bigWordDict.MaxKeySize, n.L - i + 1);
      while j > 1 do
        begin
          tmp := n.Copy(i, j);
          Successed := bigWordDict.Exists(tmp);
          if Successed then
            begin
              Completed.Add(tmp);   // U -> byte container: keep the UTF-8 bytes, never route through .Text
              inc(Result);
              inc(i, j);
              Break;
            end;
          dec(j);
        end;

      if not Successed then
        begin
          Successed := MatchSingleWord and bigWordDict.Exists(n[i]);
          if Successed then
            begin
              Completed.Add(n[i]);
              inc(Result);
            end
          else
            begin
              Unidentified.Add(n[i]);
            end;
          inc(i);
        end;
    end;
end;

function BigWord(const s: TUPascalString; const MatchSingleWord: Boolean): TPascalString;
var
  Unidentified: TListPascalString;
  Completed: TListPascalString;
  i: Integer;
begin
  Result := '';
  Unidentified := TListPascalString.Create;
  Completed := TListPascalString.Create;
  if BigWord(s, MatchSingleWord, Unidentified, Completed) > 0 then
    begin
      for i := 0 to Completed.Count - 1 do
        begin
          if Result.L > 0 then
              Result.Append(',');
          Result.Append(Completed[i]);
        end;
    end;
  DisposeObject([Unidentified, Completed]);
end;

initialization

end.
