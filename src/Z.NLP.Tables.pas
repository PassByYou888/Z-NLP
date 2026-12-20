{ ****************************************************************************** }
{ * NLP Typed Tables                                                          * }
{ *                                                                            * }
{ * The Z.NLP family keeps many "word -> number" and "word -> word" maps.      * }
{ * Older code used THashVariantList (Z.ListEngine): every value is boxed into  * }
{ * a Variant, every key travels as SystemString, and correctness silently      * }
{ * depends on Variant conversion rules.  That is hard to maintain (a misspelt  * }
{ * key creates a second table instead of failing) and slow on hot paths (a      * }
{ * Double counter is widened to a Variant on every single token).              * }
{ *                                                                            * }
{ * This unit provides typed maps on top of Z.HashList.Templet, i.e. on         * }
{ * TBig_Hash_Pair_Pool<TPascalString, T_>:                                     * }
{ *   TNLP_CountMap  word -> Int64          (frequencies, tag counts)           * }
{ *   TNLP_WeightMap word -> Double         (idf, tf-idf, sentiment weights)    * }
{ *   TNLP_TextMap   word -> TPascalString  (word -> domain tag)                * }
{ *   TNLP_WordSet   word -> presence       (dictionaries, stop words)          * }
{ *   TNLP_CountBag / TNLP_WeightBag        (name -> inner map, e.g.            * }
{ *                                          class -> term counts, term ->       * }
{ *                                          neighbour weights)                 * }
{ *                                                                            * }
{ * Keys are TPascalString values holding the UTF-8 bytes of a token, so no     * }
{ * lookup ever passes through the system code page (CP936 on this machine).    * }
{ * Comparison is TPascalString.Same, which ignores ASCII case only: CJK is      * }
{ * compared byte exact and tokens are already lower cased by the tokenizer, so  * }
{ * the practical effect is that "Word" and "word" share one entry.            * }
{ *                                                                            * }
{ * Iteration order is bucket order of the hash table, not insertion order, so  * }
{ * callers that print results must sort (Top_ / explicit sort) instead of      * }
{ * relying on the order of Keys_.                                             * }
{ ****************************************************************************** }
unit Z.NLP.Tables;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.UnicodeMixedLib, Z.HashList.Templet;

const
  // Bucket counts are fixed at creation time (the container never rehashes), so
  // these are chosen for the expected population: a word list of a few tens of
  // thousands of entries and a per-document table of a few hundred.
  NLP_HASH_WORD = 8192;    // word tables of a corpus (vocabulary, idf, lexicon)
  NLP_HASH_DOC = 512;      // per-document tables (vector weights, counts)
  NLP_HASH_TAG = 256;      // small tables (domain tags, class names)
  NLP_HASH_ADJ = 128;      // adjacency maps of one term in a co-occurrence graph
  NLP_HASH_BULK = 262144;  // one million entries: about five keys per chain

type
  // A plain Double array, used to return weights next to a name list.  It is
  // declared here instead of relying on the nested array type of the generic
  // template, which is not reliably nameable from a descendant in FPC.
  TNLP_DoubleArray = array of Double;

  // ---------------------------------------------------------------------------
  // word -> Int64
  // ---------------------------------------------------------------------------
  TNLP_CountMap_ = TPascalString_Big_Hash_Pair_Pool<Int64>;
  TNLP_CountMap = class(TNLP_CountMap_)
  public
    // Adds Delta to the counter of Key_, inserting a zero entry first when the
    // key is new.  Returns the new value.
    function Inc_(const Key_: TPascalString; const Delta: Int64): Int64; overload;
    function Inc_(const Key_: TPascalString): Int64; overload;
    // 0 for an unknown key, which is the only sane default for a counter.
    function Get_(const Key_: TPascalString): Int64;
    procedure Put_(const Key_: TPascalString; const Value_: Int64);
    // Stores Value_ only when it is larger than the current counter, in a single
    // table traversal.  Returns the value that is stored afterwards.  This is the
    // merge rule of the frequency files ("max frequency wins") and it must not be
    // spelled as Has_ + Get_ + Put_, which costs three traversals per line.
    function MaxPut_(const Key_: TPascalString; const Value_: Int64): Int64;
    function Has_(const Key_: TPascalString): Boolean;
    // Sum of every counter; 0 for an empty table.
    function Total_: Int64;
    // Replace the content of Output with every key (bucket order).  The table   
    // itself is untouched; callers that need to append must merge afterwards.
    procedure Keys_(const Output: TListPascalString);
  end;

  // ---------------------------------------------------------------------------
  // word -> Double
  // ---------------------------------------------------------------------------
  TNLP_WeightMap_ = TPascalString_Big_Hash_Pair_Pool<Double>;
  TNLP_WeightMap = class(TNLP_WeightMap_)
  public
    procedure Put_(const Key_: TPascalString; const Value_: Double);
    // Adds Delta to the weight of Key_, inserting a zero entry first.
    procedure Add_(const Key_: TPascalString; const Delta: Double);
    // 0 for an unknown key.  Callers that need "known but zero" must use Has_.
    function Get_(const Key_: TPascalString): Double;
    function Has_(const Key_: TPascalString): Boolean;
    function Total_: Double;
    procedure Keys_(const Output: TListPascalString);
    // Append the Top_N keys with the largest weight to Names, ordered by
    // decreasing weight.  Ties keep bucket order, which is deterministic for a
    // given table content and therefore keeps test output stable.
    function Top_(const Top_N: Integer; const Names: TListPascalString): Integer; overload;
    // Same selection, also returning the weights: Names[i] belongs to Vals[i].
    function Top_(const Top_N: Integer; const Names: TListPascalString;
      var Vals: TNLP_DoubleArray): Integer; overload;
  end;

  // ---------------------------------------------------------------------------
  // word -> TPascalString
  // ---------------------------------------------------------------------------
  TNLP_TextMap_ = TPascalString_Big_Hash_Pair_Pool<TPascalString>;
  TNLP_TextMap = class(TNLP_TextMap_)
  public
    // The value half owns a dynamic array of its own, so it has to be released
    // explicitly: the pair storage is a record pool, and a managed field inside
    // a piece of raw memory is not finalised by the compiler.
    procedure DoFree(var Key: TPascalString; var Value: TPascalString); override;
    procedure Put_(const Key_, Value_: TPascalString);
    // Empty string for an unknown key; use Has_ when "" is a legal value.
    function Get_(const Key_: TPascalString): TPascalString;
    function Has_(const Key_: TPascalString): Boolean;
    procedure Keys_(const Output: TListPascalString);
  end;

  // ---------------------------------------------------------------------------
  // word -> presence
  // ---------------------------------------------------------------------------
  TNLP_WordSet_ = TPascalString_Big_Hash_Pair_Pool<Integer>;
  TNLP_WordSet = class(TNLP_WordSet_)
  public
    procedure Include_(const Key_: TPascalString);
    procedure Exclude_(const Key_: TPascalString);
    function Has_(const Key_: TPascalString): Boolean;
    procedure Keys_(const Output: TListPascalString);
  end;

  // ---------------------------------------------------------------------------
  // name -> word -> Int64   (class -> term counts)
  // ---------------------------------------------------------------------------
  TNLP_CountBag_ = TPascalString_Big_Hash_Pair_Pool<TNLP_CountMap>;
  TNLP_CountBag = class(TNLP_CountBag_)
  public
    // The inner map is owned by the bag: it is freed when the bag is cleared or
    // destroyed, so callers must not dispose it themselves.
    procedure DoFree(var Key: TPascalString; var Value: TNLP_CountMap); override;
    // Inner map of Key_, created on first use.
    function Inner_(const Key_: TPascalString; const HashSize_: Integer): TNLP_CountMap;
    // Inner map of Key_ or nil, without creating anything.
    function InnerIfExists_(const Key_: TPascalString): TNLP_CountMap;
    // Total number of entries over every inner map.
    function InnerTotal_: Int64;
    // Replace the content of Output with every outer name (bucket order).
    procedure Keys_(const Output: TListPascalString);
  end;

  // ---------------------------------------------------------------------------
  // name -> word -> Double  (term -> neighbour weight in a co-occurrence graph)
  // ---------------------------------------------------------------------------
  TNLP_WeightBag_ = TPascalString_Big_Hash_Pair_Pool<TNLP_WeightMap>;
  TNLP_WeightBag = class(TNLP_WeightBag_)
  public
    procedure DoFree(var Key: TPascalString; var Value: TNLP_WeightMap); override;
    function Inner_(const Key_: TPascalString; const HashSize_: Integer): TNLP_WeightMap;
    function InnerIfExists_(const Key_: TPascalString): TNLP_WeightMap;
    // Replace the content of Output with every outer name (bucket order).
    procedure Keys_(const Output: TListPascalString);
  end;

// Copy a byte string list into a wide string list, one character faithful.
procedure NLP_KeysToWide_(const Source: TListPascalString; const Dest: TUPascalString; const Sep_: USystemChar);

// Count every token of Text_ inside Dest, splitting on SeparatorChar.
// This mirrors umlSeparatorText(..., THashVariantList, ...) exactly: the string
// is walked by umlGetFirstStr / umlDeleteFirstStr, an empty leading token is
// skipped, and each occurrence of a token adds one.  It exists so callers in
// the GBK layer can accumulate into a TNLP_CountMap without boxing every token
// into a Variant.  Returns the number of counted tokens.
function NLP_SeparatorInto_(const Text_: TPascalString; const Dest: TNLP_CountMap;
  const SeparatorChar: TPascalString): Integer;

// Legacy bridge: add the counters of Source into a THashVariantList.  Values
// already present are treated as numbers and summed (these tables only ever
// hold counters); a non numeric leftover becomes 0 rather than being
// concatenated, which is what the old IncValue path used to do silently.
procedure NLP_FlushToVariant_(const Source: TNLP_CountMap; const Dest: THashVariantList);

implementation

uses SysUtils;

{ TNLP_CountMap }

function TNLP_CountMap.Inc_(const Key_: TPascalString; const Delta: Int64): Int64;
var
  p: TNLP_CountMap_.PValue_;
begin
  if (Key_.L = 0) or (Delta = 0) then
      Exit(Get_(Key_));
  p := Get_Or_Create_Value_Ptr(Key_);
  p^ := p^ + Delta;
  Result := p^;
end;

function TNLP_CountMap.Inc_(const Key_: TPascalString): Int64;
begin
  Result := Inc_(Key_, 1);
end;

function TNLP_CountMap.Get_(const Key_: TPascalString): Int64;
begin
  if Key_.L = 0 then
      Result := 0
  else
      Result := Get_Key_Value(Key_);
end;

procedure TNLP_CountMap.Put_(const Key_: TPascalString; const Value_: Int64);
begin
  if Key_.L = 0 then
      exit;
  // Set_Key_Value is Add(..., True): it removes an existing entry and inserts a
  // fresh one, which keeps the value a single literal instead of a Variant.
  Set_Key_Value(Key_, Value_);
end;

function TNLP_CountMap.Has_(const Key_: TPascalString): Boolean;
begin
  Result := (Key_.L > 0) and Exists_Key(Key_);
end;

function TNLP_CountMap.MaxPut_(const Key_: TPascalString; const Value_: Int64): Int64;
var
  p: TNLP_CountMap_.PValue_;
begin
  Result := Value_;
  if Key_.L = 0 then
      exit;
  // One traversal both finds and inserts, so the value pointer is already the
  // storage of the entry.  A missing key starts at 0, which keeps this identical
  // to "insert when absent, otherwise keep the larger value".
  p := Get_Or_Create_Value_Ptr(Key_);
  if Value_ > p^ then
      p^ := Value_;
  Result := p^;
end;

function TNLP_CountMap.Total_: Int64;
var
  r: TNLP_CountMap_.TRepeat___;
begin
  Result := 0;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Result := Result + r.Queue^.Data^.Data.Second;
  until not r.Next;
end;

procedure TNLP_CountMap.Keys_(const Output: TListPascalString);
var
  r: TNLP_CountMap_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

{ TNLP_WeightMap }

procedure TNLP_WeightMap.Put_(const Key_: TPascalString; const Value_: Double);
begin
  if Key_.L = 0 then
      exit;
  Set_Key_Value(Key_, Value_);
end;

procedure TNLP_WeightMap.Add_(const Key_: TPascalString; const Delta: Double);
var
  p: TNLP_WeightMap_.PValue_;
begin
  if (Key_.L = 0) or (Delta = 0) then
      exit;
  p := Get_Or_Create_Value_Ptr(Key_);
  p^ := p^ + Delta;
end;

function TNLP_WeightMap.Get_(const Key_: TPascalString): Double;
begin
  if Key_.L = 0 then
      Result := 0
  else
      Result := Get_Key_Value(Key_);
end;

function TNLP_WeightMap.Has_(const Key_: TPascalString): Boolean;
begin
  Result := (Key_.L > 0) and Exists_Key(Key_);
end;

function TNLP_WeightMap.Total_: Double;
var
  r: TNLP_WeightMap_.TRepeat___;
begin
  Result := 0;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Result := Result + r.Queue^.Data^.Data.Second;
  until not r.Next;
end;

procedure TNLP_WeightMap.Keys_(const Output: TListPascalString);
var
  r: TNLP_WeightMap_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

// Delphi 13 rejects any "overload" directive on an implementation header
// (E1030: Invalid compiler directive), while FPC accepts both the presence and
// the omission.  The only form that compiles under both toolchains is to state
// "overload" in the interface/class declaration and never repeat it below
// "implementation".
function TNLP_WeightMap.Top_(const Top_N: Integer; const Names: TListPascalString): Integer;
var
  vals: TNLP_DoubleArray;
begin
  Result := 0;
  if Names = nil then
      exit;
  Result := Top_(Top_N, Names, vals);
end;

function TNLP_WeightMap.Top_(const Top_N: Integer; const Names: TListPascalString;
  var Vals: TNLP_DoubleArray): Integer;
var
  all: TListPascalString;
  i, j, cnt, take: Integer;
  tn: TPascalString;
  tv: Double;
begin
  Result := 0;
  SetLength(Vals, 0);
  if (Names = nil) or (Count <= 0) or (Top_N <= 0) then
      exit;
  all := TListPascalString.Create;
  try
    Keys_(all);
    cnt := all.Count;
    SetLength(Vals, cnt);
    for i := 0 to cnt - 1 do
        Vals[i] := Get_(all[i]);
    // Descending insertion sort over the parallel pair.  A document carries a
    // few hundred distinct terms, so this stays cheaper than a generic sort and
    // keeps the two arrays in sync without an extra container.
    for i := 1 to cnt - 1 do
      begin
        tn := all[i];
        tv := Vals[i];
        j := i - 1;
        while (j >= 0) and (Vals[j] < tv) do
          begin
            all[j + 1] := all[j];
            Vals[j + 1] := Vals[j];
            dec(j);
          end;
        all[j + 1] := tn;
        Vals[j + 1] := tv;
      end;
    take := umlMin(Top_N, cnt);
    for i := 0 to take - 1 do
        Names.Add(all[i]);
    SetLength(Vals, take);
    Result := take;
  finally
    DisposeObject(all);
  end;
end;

{ TNLP_TextMap }

procedure TNLP_TextMap.DoFree(var Key: TPascalString; var Value: TPascalString);
begin
  Value := '';
  inherited DoFree(Key, Value);
end;

procedure TNLP_TextMap.Put_(const Key_, Value_: TPascalString);
begin
  if Key_.L = 0 then
      exit;
  Set_Key_Value(Key_, Value_);
end;

function TNLP_TextMap.Get_(const Key_: TPascalString): TPascalString;
begin
  if Key_.L = 0 then
      Result := ''
  else
      Result := Get_Key_Value(Key_);
end;

function TNLP_TextMap.Has_(const Key_: TPascalString): Boolean;
begin
  Result := (Key_.L > 0) and Exists_Key(Key_);
end;

procedure TNLP_TextMap.Keys_(const Output: TListPascalString);
var
  r: TNLP_TextMap_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

{ TNLP_WordSet }

procedure TNLP_WordSet.Include_(const Key_: TPascalString);
var
  p: TNLP_WordSet_.PValue_;
begin
  if Key_.L = 0 then
      exit;
  p := Get_Or_Create_Value_Ptr(Key_);
  p^ := 1;
end;

procedure TNLP_WordSet.Exclude_(const Key_: TPascalString);
begin
  if Key_.L > 0 then
      Delete(Key_);
end;

function TNLP_WordSet.Has_(const Key_: TPascalString): Boolean;
begin
  Result := (Key_.L > 0) and Exists_Key(Key_);
end;

procedure TNLP_WordSet.Keys_(const Output: TListPascalString);
var
  r: TNLP_WordSet_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

{ TNLP_CountBag }

procedure TNLP_CountBag.DoFree(var Key: TPascalString; var Value: TNLP_CountMap);
begin
  if Value <> nil then
    begin
      DisposeObject(Value);
      Value := nil;
    end;
  inherited DoFree(Key, Value);
end;

function TNLP_CountBag.Inner_(const Key_: TPascalString; const HashSize_: Integer): TNLP_CountMap;
var
  p: TNLP_CountBag_.PValue_;
begin
  Result := nil;
  if Key_.L = 0 then
      exit;
  p := Get_Or_Create_Value_Ptr(Key_);
  if p^ = nil then
      p^ := TNLP_CountMap.Create(HashSize_);
  Result := p^;
end;

function TNLP_CountBag.InnerIfExists_(const Key_: TPascalString): TNLP_CountMap;
begin
  Result := Get_Key_Value(Key_);
end;

function TNLP_CountBag.InnerTotal_: Int64;
var
  r: TNLP_CountBag_.TRepeat___;
begin
  Result := 0;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    if r.Queue^.Data^.Data.Second <> nil then
        Result := Result + r.Queue^.Data^.Data.Second.Total_;
  until not r.Next;
end;

procedure TNLP_CountBag.Keys_(const Output: TListPascalString);
var
  r: TNLP_CountBag_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

{ TNLP_WeightBag }

procedure TNLP_WeightBag.DoFree(var Key: TPascalString; var Value: TNLP_WeightMap);
begin
  if Value <> nil then
    begin
      DisposeObject(Value);
      Value := nil;
    end;
  inherited DoFree(Key, Value);
end;

function TNLP_WeightBag.Inner_(const Key_: TPascalString; const HashSize_: Integer): TNLP_WeightMap;
var
  p: TNLP_WeightBag_.PValue_;
begin
  Result := nil;
  if Key_.L = 0 then
      exit;
  p := Get_Or_Create_Value_Ptr(Key_);
  if p^ = nil then
      p^ := TNLP_WeightMap.Create(HashSize_);
  Result := p^;
end;

function TNLP_WeightBag.InnerIfExists_(const Key_: TPascalString): TNLP_WeightMap;
begin
  Result := Get_Key_Value(Key_);
end;

procedure TNLP_WeightBag.Keys_(const Output: TListPascalString);
var
  r: TNLP_WeightBag_.TRepeat___;
begin
  if Output = nil then
      exit;
  Output.Clear;
  if Count <= 0 then
      exit;
  r := Repeat_();
  repeat
    Output.Add(r.Queue^.Data^.Data.Primary);
  until not r.Next;
end;

{ helpers }

procedure NLP_KeysToWide_(const Source: TListPascalString; const Dest: TUPascalString; const Sep_: USystemChar);
var
  i: Integer;
begin
  // TUPascalString is a record (a byte buffer), so it cannot be nil tested; only
  // the class-typed source list needs a guard.
  if Source = nil then
      exit;
  for i := 0 to Source.Count - 1 do
    begin
      if i > 0 then
          Dest.Append(Sep_);
      Dest.Append(U_From_P(Source[i]));
    end;
end;

function NLP_SeparatorInto_(const Text_: TPascalString; const Dest: TNLP_CountMap;
  const SeparatorChar: TPascalString): Integer;
var
  RestText_, Token_: TPascalString;
begin
  Result := 0;
  if (Dest = nil) or (Text_.L = 0) or (SeparatorChar.L = 0) then
      exit;
  RestText_ := Text_;
  Token_ := umlGetFirstStr(RestText_, SeparatorChar);
  // Same loop shape, and therefore the same edge cases, as umlSeparatorText:
  // an empty token stops the walk, and the token taken in the final iteration
  // is still counted before the remaining text collapses to nothing.
  while (Token_.L > 0) and (RestText_.L > 0) do
    begin
      Dest.Inc_(Token_);
      inc(Result);
      RestText_ := umlDeleteFirstStr(RestText_, SeparatorChar);
      Token_ := umlGetFirstStr(RestText_, SeparatorChar);
    end;
end;

procedure NLP_FlushToVariant_(const Source: TNLP_CountMap; const Dest: THashVariantList);
var
  names: TListPascalString;
  i: Integer;
  n: TPascalString;
  cur: Int64;
begin
  if (Source = nil) or (Dest = nil) then
      exit;
  names := TListPascalString.Create;
  try
    Source.Keys_(names);
    for i := 0 to names.Count - 1 do
      begin
        n := names[i];
        // GetDefaultValue keeps this free of the Variants unit: the stored
        // Variant is read through its string image, which is exact for Int64.
        cur := umlStrToInt(Dest.GetDefaultValue(n.Text, ''), 0);
        Dest[n.Text] := Variant(cur + Source.Get_(n));
      end;
  finally
    DisposeObject(names);
  end;
end;

end.
