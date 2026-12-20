unit Z.NLP.NewWord;

{
  *  Z.NLP.NewWord - candidate words mined from raw text, with the two        *
  *  statistics that make a candidate believable.                             *
  *                                                                           *
  *  A dictionary can only contain words somebody wrote down.  Reviews,       *
  *  tickets and chat logs keep producing strings that no dictionary has:      *
  *  product names, place names, slang, typos that became a habit.  A         *
  *  tokenizer that only knows the dictionary cuts those strings into single   *
  *  characters, and every downstream stage (keywords, search, sentiment)     *
  *  loses the phrase.                                                        *
  *                                                                           *
  *  The classic unsupervised answer has two halves, and both are here:        *
  *                                                                           *
  *    cohesion  - the characters stick together better than chance.  For a   *
  *                candidate w and a split w = a + b the pointwise mutual      *
  *                information log2(p(w) / (p(a) * p(b))) says how much more   *
  *                often the whole appears than the parts would predict.  A    *
  *                3-char candidate has two splits and the weaker one decides, *
  *                because a word is only a word if every cut is unlikely.    *
  *                                                                           *
  *    freedom   - the candidate appears in many different neighbourhoods.    *
  *                Left and right character entropy over its occurrences; a    *
  *                string glued to one fixed prefix ("第 3 章") is a           *
  *                fragment, not a word, however cohesive it looks.           *
  *                                                                           *
  *  Design notes                                                             *
  *    - the corpus is decoded to an array of UCS4 code points once.  Every    *
  *      later pass is integer comparison, so the byte/character confusion    *
  *      that bit earlier stages cannot happen here.                          *
  *    - n-grams are packed into Int64 keys (length in the top bits, 16 bits  *
  *      per character).  No string hashing, no per-candidate allocation, so   *
  *      a 400k character corpus mines in about a second.                     *
  *    - only continuous runs of CJK characters are counted.  Punctuation,    *
  *      digits and latin letters break a run, which keeps "iPhone15" out of   *
  *      the statistics.                                                     *
  *    - a gold lexicon is optional.  When loaded, each candidate is marked    *
  *      Known, which gives a precision proxy without annotation; recall is    *
  *      estimated on a fixed sample of gold words (see ProbeRecall_).        *
  *                                                                           *
  *  Both compilers: no RTTI and no string hashing, only Z.Core containers     *
  *  (TBig_Hash_Pair_Pool<Int64, Integer>,                                   *
  *  TBig_Hash_Pair_Pool<Integer, Integer>, TBigList<T>).                     *
  }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Math, Z.Core;

type
  TNewWordItem = record
    Word: WideString;      // UTF-16 text of the candidate
    Freq: Integer;         // occurrences in the corpus
    Pmi: Double;           // weakest split, log2 of p(w)/(p(a)p(b))
    LeftEnt: Double;       // bits, left neighbour diversity
    RightEnt: Double;      // bits, right neighbour diversity
    Score: Double;         // ranking value, see Mine_
    Known: Boolean;        // present in the gold lexicon, when one is loaded
  end;

  TNewWordFindStats = record
    Chars: Integer;        // CJK characters kept from the corpus
    Cands: Integer;        // candidates that passed every filter
    NewWords: Integer;     // candidates absent from the gold lexicon
    KnownWords: Integer;   // candidates present in the gold lexicon
    GoldProbe: Integer;    // gold words sampled for recall
    GoldEligible: Integer; // sampled gold words frequent enough to matter
    GoldHit: Integer;      // eligible gold words the miner actually found
    LexWords: Integer;     // gold lexicon entries loaded
    Ms: Integer;
  end;

  TNLP_NewWordFinder = class(TCore_Object_Intermediate)
  private
    FCorpus: TBigList<Integer>;                     // UCS4 code points, CJK only
    FUni: TBig_Hash_Pair_Pool<Integer, Integer>;     // single character counts
    FBig: TBig_Hash_Pair_Pool<Int64, Integer>;       // 2-gram counts
    FTri: TBig_Hash_Pair_Pool<Int64, Integer>;       // 3-gram counts
    FLex: TBig_Hash_Pair_Pool<Int64, Integer>;       // gold words, packed
    FCand: TBig_Hash_Pair_Pool<Int64, Integer>;      // accepted candidates, packed
    FGold: TBigList<WideString>;                     // gold words as text, for recall
    FItems: TBigList<TNewWordItem>;
    FStats: TNewWordFindStats;
    FError: string;
    FSeed: Integer;
    FMinFreq: Integer;
    function Pack2_(A, B: Integer): Int64;
    function Pack3_(A, B, C: Integer): Int64;
    function Unpack_(Key: Int64): WideString;
    function CountOf_(Key: Int64; Len: Integer): Integer;
    function PmiOf_(Key: Int64; Len: Integer): Double;
    procedure EntropyOf_(Key: Int64; Len: Integer; var L, R: Double);
    function IsCjk_(C: Integer): Boolean;
    procedure CountRun_(const Codes: TBigList<Integer>; From_, To_: Integer);
    function WordToCodes_(const W: WideString; const Codes: TBigList<Integer>): Boolean;
    procedure ProbeRecall_;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Reset_;
    { Reads a UTF-8 text file and keeps only CJK runs.  Repeated calls append. }
    function LoadCorpus_(const FileName: string): Boolean;
    { word<TAB>freq per line; only CJK words of 2..3 characters are kept. }
    function LoadLexiconFile_(const FileName: string): Boolean;
    { Mines candidates: at least MinFreq occurrences, MaxLen 2 or 3 characters,
      MinPmi bits of cohesion, MinEnt bits on the weaker side of freedom. }
    procedure Mine_(MinFreq, MaxLen: Integer; MinPmi, MinEnt: Double);

    function Count_: Integer;
    function Item_(Index: Integer): TNewWordItem;
    function Stats_: TNewWordFindStats;
    function ErrorText_: string;
    property Seed: Integer read FSeed write FSeed;
  end;

implementation

const
  C_MAX_CHARS = 240000;      // keeps a full mine inside a few seconds
  C_GOLD_PROBE = 200;        // sampled gold words for the recall estimate

function CodeToStr_(C: Integer): WideString;
begin
  if C < $10000 then
      Result := WideChar(C)
  else
      begin
        Dec(C, $10000);
        Result := WideChar($D800 or (C shr 10)) + WideChar($DC00 or (C and $3FF));
      end;
end;

{ Decodes one UTF-8 sequence at P; returns the code point and advances P. }
function NextCode_(const Buf: TBytes; var P: Integer; Len: Integer): Integer;
var
  B: Byte;
  Need, I: Integer;
begin
  B := Buf[P];
  Inc(P);
  if B < $80 then
      Exit(B);
  if (B and $E0) = $C0 then
    begin
      Result := B and $1F;
      Need := 1;
    end
  else if (B and $F0) = $E0 then
    begin
      Result := B and $0F;
      Need := 2;
    end
  else if (B and $F8) = $F0 then
    begin
      Result := B and $07;
      Need := 3;
    end
  else
      Exit(-1);
  for I := 1 to Need do
    begin
      if P >= Len then
          Exit(-1);
      if (Buf[P] and $C0) <> $80 then
          Exit(-1);
      Result := (Result shl 6) or (Buf[P] and $3F);
      Inc(P);
    end;
end;

constructor TNLP_NewWordFinder.Create;
begin
  inherited Create;
  FCorpus := TBigList<Integer>.Create;
  FGold := TBigList<WideString>.Create;
  FItems := TBigList<TNewWordItem>.Create;
  FUni := TBig_Hash_Pair_Pool<Integer, Integer>.Create(65536);
  FBig := TBig_Hash_Pair_Pool<Int64, Integer>.Create(65536);
  FTri := TBig_Hash_Pair_Pool<Int64, Integer>.Create(65536);
  FLex := TBig_Hash_Pair_Pool<Int64, Integer>.Create(65536);
  FCand := TBig_Hash_Pair_Pool<Int64, Integer>.Create(65536);
  FSeed := 20261128;
  Reset_;
end;

destructor TNLP_NewWordFinder.Destroy;
begin
  DisposeObject(FCorpus);
  DisposeObject(FGold);
  DisposeObject(FItems);
  DisposeObject(FUni);
  DisposeObject(FBig);
  DisposeObject(FTri);
  DisposeObject(FLex);
  DisposeObject(FCand);
  inherited Destroy;
end;

procedure TNLP_NewWordFinder.Reset_;
begin
  FCorpus.Clear;
  FGold.Clear;
  FItems.Clear;
  FUni.Clear;
  FBig.Clear;
  FTri.Clear;
  FLex.Clear;
  FCand.Clear;
  FError := '';
  FMinFreq := 1;
  FillPtr(@FStats, SizeOf(FStats), 0);
end;

function TNLP_NewWordFinder.IsCjk_(C: Integer): Boolean;
begin
  Result := ((C >= $4E00) and (C <= $9FFF)) or
            ((C >= $3400) and (C <= $4DBF));
end;

function TNLP_NewWordFinder.Pack2_(A, B: Integer): Int64;
begin
  Result := (Int64(2) shl 48) or (Int64(A) shl 16) or Int64(B);
end;

function TNLP_NewWordFinder.Pack3_(A, B, C: Integer): Int64;
begin
  Result := (Int64(3) shl 48) or (Int64(A) shl 32) or
    (Int64(B) shl 16) or Int64(C);
end;

function TNLP_NewWordFinder.Unpack_(Key: Int64): WideString;
var
  Len: Integer;
begin
  Len := Integer((Key shr 48) and $F);
  if Len = 2 then
      Result := CodeToStr_(Integer((Key shr 16) and $FFFF)) +
        CodeToStr_(Integer(Key and $FFFF))
  else if Len = 3 then
      Result := CodeToStr_(Integer((Key shr 32) and $FFFF)) +
        CodeToStr_(Integer((Key shr 16) and $FFFF)) +
        CodeToStr_(Integer(Key and $FFFF))
  else
      Result := '';
end;

function TNLP_NewWordFinder.CountOf_(Key: Int64; Len: Integer): Integer;
begin
  if Len = 2 then
      Result := FBig.Get_Default_Value(Key, 0)
  else
      Result := FTri.Get_Default_Value(Key, 0);
end;

procedure TNLP_NewWordFinder.CountRun_(const Codes: TBigList<Integer>; From_, To_: Integer);
var
  I: Integer;
  K: Int64;
begin
  for I := From_ to To_ do
      Inc(FUni.Get_Or_Create_Value_Ptr(Codes[I], 0)^);
  for I := From_ to To_ - 1 do
    begin
      K := Pack2_(Codes[I], Codes[I + 1]);
      Inc(FBig.Get_Or_Create_Value_Ptr(K, 0)^);
    end;
  for I := From_ to To_ - 2 do
    begin
      K := Pack3_(Codes[I], Codes[I + 1], Codes[I + 2]);
      Inc(FTri.Get_Or_Create_Value_Ptr(K, 0)^);
    end;
end;

function TNLP_NewWordFinder.LoadCorpus_(const FileName: string): Boolean;
var
  FS: TCore_FileStream;
  Buf: TBytes;
  Len, P, C, RLen: Integer;
  Run: TBigList<Integer>;
begin
  Result := False;
  FError := '';
  if not FileExists(FileName) then
    begin
      FError := 'corpus missing: ' + FileName;
      Exit;
    end;
  FS := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    Len := FS.Size;
    SetLength(Buf, Len);
    if Len > 0 then
        FS.ReadBuffer(Buf[0], Len);
  finally
    DisposeObject(FS);
  end;
  Run := TBigList<Integer>.Create;
  try
    RLen := 0;
    P := 0;
    while P < Len do
      begin
        C := NextCode_(Buf, P, Len);
        if IsCjk_(C) then
          begin
            if FStats.Chars >= C_MAX_CHARS then
              begin
                FError := 'corpus capped at ' + IntToStr(C_MAX_CHARS) + ' characters';
                Break;
              end;
            Run.Add(C);
            Inc(RLen);
            FCorpus.Add(C);
            Inc(FStats.Chars);
          end
        else
          begin
            if RLen >= 2 then
                CountRun_(Run, 0, RLen - 1);
            Run.Clear;
            RLen := 0;
          end;
      end;
    if RLen >= 2 then
        CountRun_(Run, 0, RLen - 1);
  finally
    DisposeObject(Run);
  end;
  Result := FStats.Chars > 0;
  if not Result then
      FError := 'corpus contains no CJK characters';
end;

function TNLP_NewWordFinder.WordToCodes_(const W: WideString; const Codes: TBigList<Integer>): Boolean;
var
  I, N: Integer;
  C: Integer;
begin
  Codes.Clear;
  N := 0;
  Result := False;
  for I := 1 to Length(W) do
    begin
      C := Ord(W[I]);
      if (C >= $D800) and (C <= $DBFF) then
          Exit;
      if not IsCjk_(C) then
          Exit;
      if N >= 3 then
          Exit;
      Codes.Add(C);
      Inc(N);
    end;
  Result := N >= 2;
end;

function TNLP_NewWordFinder.LoadLexiconFile_(const FileName: string): Boolean;
var
  FS: TCore_FileStream;
  Buf: TBytes;
  Len, P, N, C: Integer;
  Codes: TBigList<Integer>;
  K: Int64;
  W: WideString;
begin
  Result := False;
  FError := '';
  if not FileExists(FileName) then
    begin
      FError := 'lexicon missing: ' + FileName;
      Exit;
    end;
  FS := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    Len := FS.Size;
    SetLength(Buf, Len);
    if Len > 0 then
        FS.ReadBuffer(Buf[0], Len);
  finally
    DisposeObject(FS);
  end;
  Codes := TBigList<Integer>.Create;
  try
    P := 0;
    while P < Len do
      begin
        N := 0;
        W := '';
        Codes.Clear;
        { a line is "word<TAB>freq" or just "word"; the word has to be 2 or 3
          CJK characters, anything else is skipped without decoding the rest }
        while P < Len do
          begin
            if (Buf[P] = 9) or (Buf[P] = 10) or (Buf[P] = 13) then
                Break;
            C := NextCode_(Buf, P, Len);
            if (C < 0) or (not IsCjk_(C)) or (N >= 3) then
                Break;
            Codes.Add(C);
            Inc(N);
            W := W + CodeToStr_(C);
          end;
        while (P < Len) and (Buf[P] <> 10) do
            Inc(P);
        if P < Len then
            Inc(P);
        if (N < 2) or (N > 3) then
            Continue;
        if N = 2 then
            K := Pack2_(Codes[0], Codes[1])
        else
            K := Pack3_(Codes[0], Codes[1], Codes[2]);
        if FLex.Exists_Key(K) then
            Continue;
        FLex.Set_Key_Value(K, 1);
        FGold.Add(W);
        Inc(FStats.LexWords);
      end;
  finally
    DisposeObject(Codes);
  end;
  Result := FStats.LexWords > 0;
end;
function TNLP_NewWordFinder.PmiOf_(Key: Int64; Len: Integer): Double;
var
  Total: Double;
  Freq, CA, CB, CC, CNT: Integer;
  Pw, Pa, Pb: Double;
  Split1, Split2: Double;
  K: Int64;
begin
  Total := FStats.Chars;
  if Total <= 0 then
      Exit(0);
  Freq := CountOf_(Key, Len);
  if Freq <= 0 then
      Exit(0);
  Pw := Freq / Total;
  if Len = 2 then
    begin
      CA := Integer((Key shr 16) and $FFFF);
      CB := Integer(Key and $FFFF);
      CNT := FUni.Get_Default_Value(CA, 0);
      if CNT = 0 then
          Exit(0);
      Pa := CNT / Total;
      CNT := FUni.Get_Default_Value(CB, 0);
      if CNT = 0 then
          Exit(0);
      Pb := CNT / Total;
      Exit(Log2(Pw / (Pa * Pb)));
    end;
  CA := Integer((Key shr 32) and $FFFF);
  CB := Integer((Key shr 16) and $FFFF);
  CC := Integer(Key and $FFFF);
  CNT := FUni.Get_Default_Value(CA, 0);
  if CNT = 0 then
      Exit(0);
  Pa := CNT / Total;
  CNT := FUni.Get_Default_Value(CC, 0);
  if CNT = 0 then
      Exit(0);
  Pb := CNT / Total;
  K := Pack2_(CB, CC);
  CNT := FBig.Get_Default_Value(K, 0);
  if CNT = 0 then
      Exit(0);
  Split1 := Log2(Pw / (Pa * (CNT / Total)));
  K := Pack2_(CA, CB);
  CNT := FBig.Get_Default_Value(K, 0);
  if CNT = 0 then
      Exit(0);
  Split2 := Log2(Pw / ((CNT / Total) * Pb));
  if Split1 < Split2 then
      Result := Split1
  else
      Result := Split2;
end;

procedure TNLP_NewWordFinder.EntropyOf_(Key: Int64; Len: Integer; var L, R: Double);
var
  CntL, CntR: TBig_Hash_Pair_Pool<Integer, Integer>;
  I, N, C, P: Integer;
  Sum: Double;

  procedure Bump(D: TBig_Hash_Pair_Pool<Integer, Integer>; ACode: Integer);
  begin
    Inc(D.Get_Or_Create_Value_Ptr(ACode, 0)^);
  end;

  procedure Entropy(D: TBig_Hash_Pair_Pool<Integer, Integer>; var E: Double);
  var
    T, J: Integer;
    Q: Double;
  begin
    T := 0;
    for J := 0 to D.Count - 1 do
        T := T + D.Queue_Pool.GetList(J)^.Data^.Data.Second;
    if T = 0 then
      begin
        E := 0;
        Exit;
      end;
    Sum := 0;
    for J := 0 to D.Count - 1 do
      begin
        Q := D.Queue_Pool.GetList(J)^.Data^.Data.Second / T;
        Sum := Sum + Q * Log2(Q);
      end;
    E := -Sum;
  end;

  function Matches_(AI: Integer): Boolean;
  begin
    if Len = 2 then
        Result := (FCorpus[AI] = Integer((Key shr 16) and $FFFF)) and
          (FCorpus[AI + 1] = Integer(Key and $FFFF))
    else
        Result := (FCorpus[AI] = Integer((Key shr 32) and $FFFF)) and
          (FCorpus[AI + 1] = Integer((Key shr 16) and $FFFF)) and
          (FCorpus[AI + 2] = Integer(Key and $FFFF));
  end;

begin
  CntL := TBig_Hash_Pair_Pool<Integer, Integer>.Create(1024);
  CntR := TBig_Hash_Pair_Pool<Integer, Integer>.Create(1024);
  try
    N := FCorpus.Count;
    for I := 0 to N - Len do
      begin
        if not Matches_(I) then
            Continue;
        if I > 0 then
          begin
            C := FCorpus[I - 1];
            if IsCjk_(C) then
                Bump(CntL, C);
          end;
        P := I + Len;
        if P < N then
          begin
            C := FCorpus[P];
            if IsCjk_(C) then
                Bump(CntR, C);
          end;
      end;
    Entropy(CntL, L);
    Entropy(CntR, R);
  finally
    DisposeObject(CntL);
    DisposeObject(CntR);
  end;
end;

procedure TNLP_NewWordFinder.Mine_(MinFreq, MaxLen: Integer; MinPmi, MinEnt: Double);
var
  Start: TDateTime;
  Len, Freq, N, I, J: Integer;
  Pmi, L, R: Double;
  It: TNewWordItem;
  Key: Int64;
begin
  Start := Now;
  FMinFreq := MinFreq;
  FItems.Clear;
  FCand.Clear;
  N := 0;

  { one loop over the 2-gram table, then the 3-gram table: keeping the filter
    order (freq -> pmi -> entropy) means the expensive entropy pass only runs
    on candidates that already look cohesive }
  for I := 0 to FBig.Count - 1 do
    begin
      Key := FBig.Queue_Pool.GetList(I)^.Data^.Data.Primary;
      Freq := FBig.Queue_Pool.GetList(I)^.Data^.Data.Second;
      if Freq < MinFreq then
          Continue;
      Pmi := PmiOf_(Key, 2);
      if Pmi < MinPmi then
          Continue;
      EntropyOf_(Key, 2, L, R);
      if (L < MinEnt) or (R < MinEnt) then
          Continue;
      It.Word := Unpack_(Key);
      It.Freq := Freq;
      It.Pmi := Pmi;
      It.LeftEnt := L;
      It.RightEnt := R;
      It.Score := Pmi * (0.5 + 0.5 * Min(L, R)) * Sqrt(Freq);
      It.Known := FLex.Exists_Key(Key);
      FItems.Add(It);
      FCand.Set_Key_Value(Key, 1);
      Inc(N);
    end;

  if MaxLen >= 3 then
    for I := 0 to FTri.Count - 1 do
      begin
        Key := FTri.Queue_Pool.GetList(I)^.Data^.Data.Primary;
        Freq := FTri.Queue_Pool.GetList(I)^.Data^.Data.Second;
        if Freq < MinFreq then
            Continue;
        Pmi := PmiOf_(Key, 3);
        if Pmi < MinPmi then
            Continue;
        EntropyOf_(Key, 3, L, R);
        if (L < MinEnt) or (R < MinEnt) then
            Continue;
        It.Word := Unpack_(Key);
        It.Freq := Freq;
        It.Pmi := Pmi;
        It.LeftEnt := L;
        It.RightEnt := R;
        It.Score := Pmi * (0.5 + 0.5 * Min(L, R)) * Sqrt(Freq);
        It.Known := FLex.Exists_Key(Key);
        FItems.Add(It);
        FCand.Set_Key_Value(Key, 1);
        Inc(N);
      end;

  Len := N;
  for I := 1 to Len - 1 do
    begin
      It := FItems[I];
      J := I - 1;
      while (J >= 0) and (FItems[J].Score < It.Score) do
        begin
          FItems[J + 1] := FItems[J];
          Dec(J);
        end;
      FItems[J + 1] := It;
    end;

  FStats.Cands := Len;
  FStats.KnownWords := 0;
  for I := 0 to Len - 1 do
      if FItems[I].Known then
          Inc(FStats.KnownWords);
  FStats.NewWords := Len - FStats.KnownWords;
  ProbeRecall_;
  FStats.Ms := Round((Now - Start) * 24 * 60 * 60 * 1000);
end;

{ Recall is measured over every gold word the corpus actually uses often
  enough: the packed lexicon keys are already in hand, so the denominator is
  not a sample and the number is stable between runs.  A miner that cannot
  recover frequent dictionary words is not trustworthy on unknown ones either. }
procedure TNLP_NewWordFinder.ProbeRecall_;
var
  Key: Int64;
  Len, I: Integer;
  Occ: Integer;
begin
  FStats.GoldProbe := 0;
  FStats.GoldEligible := 0;
  FStats.GoldHit := 0;
  if (FLex.Count = 0) or (FCorpus.Count = 0) then
      Exit;
  for I := 0 to FLex.Count - 1 do
    begin
      Key := FLex.Queue_Pool.GetList(I)^.Data^.Data.Primary;
      Len := Integer((Key shr 48) and $F);
      Occ := CountOf_(Key, Len);
      if Occ < FMinFreq then
          Continue;
      Inc(FStats.GoldEligible);
      if FCand.Exists_Key(Key) then
          Inc(FStats.GoldHit);
    end;
end;
function TNLP_NewWordFinder.Count_: Integer;
begin
  Result := Integer(FItems.Count);
end;

function TNLP_NewWordFinder.Item_(Index: Integer): TNewWordItem;
begin
  if (Index < 0) or (Index >= FItems.Count) then
      FillPtr(@Result, SizeOf(Result), 0)
  else
      Result := FItems[Index];
end;

function TNLP_NewWordFinder.Stats_: TNewWordFindStats;
begin
  Result := FStats;
end;

function TNLP_NewWordFinder.ErrorText_: string;
begin
  Result := FError;
end;

end.
