unit _517_AuditCore;

{
  Demo 517 - collect the problems in the shipped sentiment lexicon.

  The learned table (lexicon\learned_sentiment.txt) is scored by log odds over
  review counts, so it inherits whatever the corpus said often: single characters,
  ASCII product codes, and plain function words.  Demo 516 draws a curve with that
  table, so this desk inspects the table itself and reports how many entries a
  reviewer would throw out before trusting it.

  Every lookup here is exact byte comparison over the UTF-8 text.  TStringList is
  deliberately not used for the word sets: with Sorted=True its IndexOf goes
  through AnsiCompareText, which raises EOSError 6 in this LCL build (see demo 502),
  and a locale-aware comparison over UTF-8 bytes is not a word comparison anyway.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.NLP.Env, NLPDemo.Kit;

const
  AUDIT_COUNT = 8;

type
  TAuditCheck = record
    Name_: string;
    Rule_: string;
    Advice_: string;
    Count: Integer;
    Samples: string;
  end;

  { One rejected word, with every rule it broke, written to _conflicts.csv so the
    list is actionable instead of a number on a card. }
  TConflict = record
    Word_: string;
    Src: Byte;
    Freq: Integer;
    Score: Double;
    Flags: string;
  end;

  { Word lookups go through TByteWordSet from NLPDemo.Kit: exact byte comparison,
    no locale-aware TStringList (see the note in the Kit unit). }

  TAuditCore = class
  private
    FChecks: array[0..AUDIT_COUNT - 1] of TAuditCheck;
    FWords: array of string;          // lexicon lines, one per parsed entry
    FScores: array of Double;
    FSrc: array of Byte;              // 0 = learned_sentiment, 1 = sentiment_ext
    FFreqOf: array of Integer;        // frequency of FWords[I], filled from freq_all
    FStop: TByteWordSet;
    FLex: TByteWordSet;                   // distinct words, rebuilt on every Prepare_
    FRareMin: Integer;
    FEntries: Integer;                // distinct words = what the analyser holds
    FKeep: Integer;
    FBad: Integer;
    FStopHits: Integer;
    FBase: Integer;                   // parsed lines from learned_sentiment.txt
    FExt: Integer;                    // parsed lines from sentiment_ext.txt
    FCross: Integer;                  // ext words that shadow a base word
    FBaseStop: Integer;               // stop-word hits inside learned_sentiment
    FExtStop: Integer;                // ... and inside sentiment_ext
    FBaseOneChar: Integer;
    FExtOneChar: Integer;
    FBaseAscii: Integer;
    FExtAscii: Integer;
    FConflicts: array of TConflict;
    FLastConflicts: string;
    FFreqLines: Integer;
    FReady: Boolean;
    FError: string;
    FMs: Integer;
    FOutputDir: string;
    FLastCsv: string;
    procedure ClearChecks;
    procedure SetCheck_(const Index: Integer; const Name_, Rule_, Advice_: string);
    procedure AddSample_(const Index: Integer; const Word_: string);
    function LoadFreq_: Integer;
    function LoadStop_: Integer;
    function LoadTable_(const FileName: string; const Src: Byte): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    function Prepare_: Boolean;
    function Audit_: Integer;
    procedure SetRareMin_(const Value: Integer);

    function CheckCount_: Integer;
    function Check_(const Index: Integer): TAuditCheck;
    function Keep_: Integer;
    function Bad_: Integer;
    function Entries_: Integer;
    function StopHits_: Integer;
    function RareMin_: Integer;
    function StopWords_: Integer;
    function Base_: Integer;
    function Ext_: Integer;
    function Cross_: Integer;
    function BaseStop_: Integer;
    function ExtStop_: Integer;
    function BaseOneChar_: Integer;
    function ExtOneChar_: Integer;
    function BaseAscii_: Integer;
    function ExtAscii_: Integer;
    function ConflictCount_: Integer;
    function LastConflicts_: string;
    function ExportConflicts_: Boolean;
    function FreqLines_: Integer;
    function Ms_: Integer;
    function ErrorText_: string;
    function OutputDir_: string;
    function LastCsv_: string;
    function ExportCsv_: Boolean;
  end;

{ Character count of a UTF-8 string (Length() would count bytes). }
function CharLen_(const S: string): Integer;
{ True when every byte is ASCII, i.e. the word carries no Chinese at all. }
function IsAsciiWord_(const S: string): Boolean;

implementation

function CharLen_(const S: string): Integer;
var
  W: USystemString;
begin
  // U_From_P returns TUPascalString; the implicit cast to USystemString has to
  // happen through a variable, Length() cannot take the class directly.
  W := U_From_P(TPascalString(S));
  Result := Length(W);
end;

function IsAsciiWord_(const S: string): Boolean;
var
  I: Integer;
begin
  // A UTF-8 multi-byte sequence always contains a byte >= $80, so a byte scan is
  // an exact "is this pure ASCII" test.
  Result := Length(S) > 0;
  for I := 1 to Length(S) do
      if Ord(S[I]) > 127 then
          Exit(False);
end;



constructor TAuditCore.Create;
begin
  inherited Create;
  FStop := TByteWordSet.Create(65536);
  FLex := TByteWordSet.Create(8192);
  FRareMin := 20;
  FOutputDir := ExtractFilePath(ParamStr(0));
  ForceDirectories(FOutputDir);
end;

destructor TAuditCore.Destroy;
begin
  DisposeObject(FStop);
  DisposeObject(FLex);
  inherited Destroy;
end;

procedure TAuditCore.ClearChecks;
var
  I: Integer;
begin
  for I := 0 to AUDIT_COUNT - 1 do
    begin
      FChecks[I].Name_ := '';
      FChecks[I].Rule_ := '';
      FChecks[I].Advice_ := '';
      FChecks[I].Count := 0;
      FChecks[I].Samples := '';
    end;
end;

procedure TAuditCore.SetCheck_(const Index: Integer; const Name_, Rule_,
  Advice_: string);
begin
  if (Index < 0) or (Index >= AUDIT_COUNT) then
      Exit;
  FChecks[Index].Name_ := Name_;
  FChecks[Index].Rule_ := Rule_;
  FChecks[Index].Advice_ := Advice_;
end;

procedure TAuditCore.AddSample_(const Index: Integer; const Word_: string);
begin
  if (Index < 0) or (Index >= AUDIT_COUNT) then
      Exit;
  if FChecks[Index].Samples = '' then
      FChecks[Index].Samples := Word_
  else
    begin
      if Length(FChecks[Index].Samples) > 80 then
          Exit;
      FChecks[Index].Samples := FChecks[Index].Samples + '、' + Word_;
    end;
end;

function TAuditCore.LoadStop_: Integer;
var
  L: TStringList;
  I: Integer;
begin
  // The set is refilled, not reallocated: Add_ rejects repeats, so a second
  // Prepare_ call leaves the count unchanged.
  L := TStringList.Create;
  try
    if FileExists(NLP_DataPath_('lexicon\stopwords_all.txt')) then
        L.LoadFromFile(NLP_DataPath_('lexicon\stopwords_all.txt'), TEncoding.UTF8);
    for I := 0 to L.Count - 1 do
        if Trim(L[I]) <> '' then
            FStop.Add_(Trim(L[I]));
  finally
    L.Free;
  end;
  Result := FStop.Count;
end;

{ The frequency table has 840k lines and the lexicon 2,240 words, so the useful
  direction is one pass over the table asking "is this a lexicon word", not a
  dictionary holding every word the corpus ever saw. }
function TAuditCore.LoadFreq_: Integer;
var
  L: TStringList;
  I, K, N, Slot: Integer;
  Line_: string;
  W: string;
begin
  Result := 0;
  FFreqLines := 0;
  if not FileExists(NLP_DataPath_('lexicon\freq_all.txt')) then
      Exit;
  // TStreamReader is not available to this RTL build, so the 11 MB table is read
  // through a string list.  It is read once and never re-read by the slider.
  L := TStringList.Create;
  try
    L.LoadFromFile(NLP_DataPath_('lexicon\freq_all.txt'), TEncoding.UTF8);
    FFreqLines := L.Count;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := L[I];
        K := Pos(#9, Line_);
        if K <= 1 then
            Continue;
        W := Copy(Line_, 1, K - 1);
        Slot := FLex.Find_(W);
        if Slot < 0 then
            Continue;
        N := StrToIntDef(Trim(Copy(Line_, K + 1, MaxInt)), 0);
        if N > FFreqOf[Slot] then
            FFreqOf[Slot] := N;
        Inc(Result);
      end;
  finally
    L.Free;
  end;
end;

{ Reads one table into FWords/FScores, tags each line with Src, and reports the
  unparsable line count.  A word already present from the other table is counted
  as a cross-table shadow (the analyser keeps one map, so the later file wins) -
  it is not a duplicate defect. }
function TAuditCore.LoadTable_(const FileName: string; const Src: Byte): Integer;
var
  L: TStringList;
  I, K, Bad, Start, N: Integer;
  Line_, W, S: string;
  V: Double;
begin
  Result := 0;
  if not FileExists(FileName) then
      Exit;
  Bad := 0;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName, TEncoding.UTF8);
    Start := Length(FWords);
    SetLength(FWords, Start + L.Count);
    SetLength(FScores, Start + L.Count);
    SetLength(FSrc, Start + L.Count);
    N := Start;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := L[I];
        if Trim(Line_) = '' then
            Continue;
        K := Pos(#9, Line_);
        if K <= 1 then
          begin
            Inc(Bad);
            Continue;
          end;
        W := Copy(Line_, 1, K - 1);
        S := Trim(Copy(Line_, K + 1, MaxInt));
        if not TryStrToFloat(S, V) then
          begin
            Inc(Bad);
            Continue;
          end;
        if W = '' then
          begin
            Inc(Bad);
            Continue;
          end;
        FWords[N] := W;
        FScores[N] := V;
        FSrc[N] := Src;
        Inc(N);
      end;
    SetLength(FWords, N);
    SetLength(FScores, N);
    SetLength(FSrc, N);
  finally
    L.Free;
  end;
  Result := Bad;
end;

function TAuditCore.Prepare_: Boolean;
var
  T0: TDateTime;
  I, BadBase, BadExt: Integer;
begin
  Result := False;
  FError := '';
  SetLength(FWords, 0);
  SetLength(FScores, 0);
  SetLength(FSrc, 0);
  SetLength(FFreqOf, 0);
  if not FileExists(NLP_DataPath_('lexicon\learned_sentiment.txt')) then
    begin
      FError := '找不到 learned_sentiment.txt';
      Exit;
    end;
  T0 := Now;
  // The analyser loads both tables into one map (Z.NLP.Pipeline lines 250 and
  // 318), so WordCount_ counts the union: demo 516 reports 2,240 words while
  // learned_sentiment.txt alone has 1,174 lines.  Audit both, or the KPI on this
  // desk disagrees with the desk that uses the table.
  BadBase := LoadTable_(NLP_DataPath_('lexicon\learned_sentiment.txt'), 0);
  BadExt := LoadTable_(NLP_DataPath_('lexicon\sentiment_ext.txt'), 1);
  FBad := BadBase + BadExt;

  DisposeObject(FLex);
  FLex := TByteWordSet.Create(8192);
  SetLength(FFreqOf, Length(FWords));
  FBase := 0;
  FExt := 0;
  FCross := 0;
  for I := 0 to High(FWords) do
    begin
      FFreqOf[I] := 0;
      if FSrc[I] = 0 then
          Inc(FBase)
      else
          Inc(FExt);
      if not FLex.Add_(FWords[I]) then
        begin
          // Present already: the analyser's map keeps one value per word, so the
          // later table silently wins.  Worth reporting, not a defect.
          if FSrc[I] = 1 then
              Inc(FCross);
        end;
    end;

  LoadStop_;
  LoadFreq_;
  FEntries := FLex.Count;
  FReady := FEntries > 0;
  FMs := MilliSecondsBetween(Now, T0);
  if not FReady then
      FError := '情感词表为空';
  Result := FReady;
end;

{ One pass: every rule is evaluated exactly once per entry, and the keep counter
  uses the very same decisions.  The Delphi source decided twice (once for the
  per-check counts, once more for the keep total) - two copies of the same rule
  list drift apart the first time one of them is edited. }
function TAuditCore.Audit_: Integer;
var
  I: Integer;
  Word_: string;
  V: Double;
  StopHit, Excluded, Dup: Boolean;
  Flags: string;
  Seen: array[0..1] of TByteWordSet;
begin
  Result := 0;
  if not FReady then
      Exit;
  ClearChecks;
  FStopHits := 0;
  SetCheck_(0, '格式异常', '缺「词 + 分隔符 + 分值」或分值为非数字', '直接丢弃');
  SetCheck_(1, '重复词条', '同一个词出现了不止一次', '只保留第一次');
  SetCheck_(2, '单字词条', '长度只有 1 个字', '丢弃：单字几乎全是虚词');
  SetCheck_(3, '纯 ASCII', '整词都在 ASCII 范围内（英文/型号）', '丢弃：中文评论里不当情感词');
  SetCheck_(4, '超长词条', '长度超过 6 个字', '人工复核后丢弃');
  SetCheck_(5, '停用词混入', '这个词在 stopwords_all.txt 里', '丢弃：功能词没有极性');
  SetCheck_(6, '低频词条', Format('在全量词频表里出现少于 %d 次', [FRareMin]),
    '丢弃：低频词的权重不可靠');
  SetCheck_(7, '弱情感权重', '|权重| 小于 1.0', '保留但降权');

  FChecks[0].Count := FBad;
  if FBad > 0 then
      AddSample_(0, Format('%d 行无法解析', [FBad]));

  FKeep := 0;
  FBaseStop := 0;
  FExtStop := 0;
  FBaseOneChar := 0;
  FExtOneChar := 0;
  FBaseAscii := 0;
  FExtAscii := 0;
  SetLength(FConflicts, 0);
  // One throw-away set per source file: a word repeated inside one table is a
  // defect, while the same word in both tables is the ext table shadowing the
  // base one (counted as FCross during load, not here).
  Seen[0] := TByteWordSet.Create(8192);
  Seen[1] := TByteWordSet.Create(8192);
  try
    for I := 0 to High(FWords) do
      begin
        Word_ := FWords[I];
        V := FScores[I];
        Excluded := False;
        Flags := '';

        Dup := not Seen[FSrc[I]].Add_(Word_);
        if Dup then
          begin
            Inc(FChecks[1].Count);
            AddSample_(1, Word_);
            Excluded := True;   // only the first occurrence may be kept
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'dup';
          end;

        { The single-character rule exists because the log-odds learner scores
          了/用/这个.  A curated table may hold a genuine one-character opinion
          (贵 赞 棒 坑 烂), so the per-table counters below let the gate apply to
          the learned table only while the ext table reports what it holds. }
        if CharLen_(Word_) = 1 then
          begin
            Inc(FChecks[2].Count);
            AddSample_(2, Word_);
            Excluded := True;
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'one-char';
            if FSrc[I] = 0 then
                Inc(FBaseOneChar)
            else
                Inc(FExtOneChar);
          end;

        if IsAsciiWord_(Word_) then
          begin
            Inc(FChecks[3].Count);
            AddSample_(3, Word_);
            Excluded := True;
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'ascii';
            if FSrc[I] = 0 then
                Inc(FBaseAscii)
            else
                Inc(FExtAscii);
          end;

        if CharLen_(Word_) > 6 then
          begin
            Inc(FChecks[4].Count);
            AddSample_(4, Word_);
            Excluded := True;
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'long';
          end;

        StopHit := FStop.Find_(Word_) >= 0;
        if StopHit then
          begin
            Inc(FChecks[5].Count);
            Inc(FStopHits);
            AddSample_(5, Word_);
            Excluded := True;
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'stopword';
            if FSrc[I] = 0 then
                Inc(FBaseStop)
            else
                Inc(FExtStop);
          end;

        if FFreqOf[I] < FRareMin then
          begin
            Inc(FChecks[6].Count);
            AddSample_(6, Word_);
            Excluded := True;
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'rare';
          end;

        if Abs(V) < 1.0 then
          begin
            Inc(FChecks[7].Count);
            AddSample_(7, Word_);
            Flags := Flags + IfThenStr(Flags = '', '', '|') + 'weak';
          end;

        if not Excluded then
            Inc(FKeep)
        else if Length(FConflicts) < 6000 then
          begin
            SetLength(FConflicts, Length(FConflicts) + 1);
            FConflicts[High(FConflicts)].Word_ := Word_;
            FConflicts[High(FConflicts)].Src := FSrc[I];
            FConflicts[High(FConflicts)].Freq := FFreqOf[I];
            FConflicts[High(FConflicts)].Score := V;
            FConflicts[High(FConflicts)].Flags := Flags;
          end;
      end;
  finally
    DisposeObject(Seen[0]);
    DisposeObject(Seen[1]);
  end;

  Result := FEntries - FKeep;
end;

procedure TAuditCore.SetRareMin_(const Value: Integer);
begin
  if Value < 0 then
      FRareMin := 0
  else
      FRareMin := Value;
  if FReady then
      Audit_;
end;

function TAuditCore.CheckCount_: Integer;
begin
  Result := AUDIT_COUNT;
end;

function TAuditCore.Check_(const Index: Integer): TAuditCheck;
begin
  FillChar(Result, SizeOf(Result), 0);
  if (Index >= 0) and (Index < AUDIT_COUNT) then
      Result := FChecks[Index];
end;

function TAuditCore.Keep_: Integer;
begin
  Result := FKeep;
end;

function TAuditCore.Bad_: Integer;
begin
  Result := FEntries - FKeep;
end;

function TAuditCore.Entries_: Integer;
begin
  Result := FEntries;
end;

function TAuditCore.StopHits_: Integer;
begin
  Result := FStopHits;
end;

function TAuditCore.RareMin_: Integer;
begin
  Result := FRareMin;
end;

function TAuditCore.StopWords_: Integer;
begin
  Result := FStop.Count;
end;

function TAuditCore.Base_: Integer;
begin
  Result := FBase;
end;

function TAuditCore.Ext_: Integer;
begin
  Result := FExt;
end;

function TAuditCore.Cross_: Integer;
begin
  Result := FCross;
end;

function TAuditCore.BaseStop_: Integer;
begin
  Result := FBaseStop;
end;

function TAuditCore.ExtStop_: Integer;
begin
  Result := FExtStop;
end;

function TAuditCore.BaseOneChar_: Integer;
begin
  Result := FBaseOneChar;
end;

function TAuditCore.ExtOneChar_: Integer;
begin
  Result := FExtOneChar;
end;

function TAuditCore.BaseAscii_: Integer;
begin
  Result := FBaseAscii;
end;

function TAuditCore.ExtAscii_: Integer;
begin
  Result := FExtAscii;
end;

function TAuditCore.ConflictCount_: Integer;
begin
  Result := Length(FConflicts);
end;

function TAuditCore.LastConflicts_: string;
begin
  Result := FLastConflicts;
end;

{ Writes every rejected word with the rules it broke.  The shipped data is not
  touched: the desk reports, the owner decides. }
function TAuditCore.ExportConflicts_: Boolean;
var
  L: TStringList;
  I: Integer;
begin
  Result := False;
  if not FReady then
      Exit;
  L := TStringList.Create;
  try
    L.Add('词,来源,词频,权重,命中规则');
    for I := 0 to High(FConflicts) do
        L.Add(Format('"%s",%s,%d,%.2f,"%s"',
          [StringReplace(FConflicts[I].Word_, '"', '""', [rfReplaceAll]),
           IfThenStr(FConflicts[I].Src = 0, 'learned', 'ext'),
           FConflicts[I].Freq, FConflicts[I].Score, FConflicts[I].Flags]));
    FLastConflicts := IncludeTrailingPathDelimiter(FOutputDir) +
      ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_conflicts.csv';
    L.SaveToFile(FLastConflicts, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

function TAuditCore.FreqLines_: Integer;
begin
  Result := FFreqLines;
end;

function TAuditCore.Ms_: Integer;
begin
  Result := FMs;
end;

function TAuditCore.ErrorText_: string;
begin
  Result := FError;
end;

function TAuditCore.OutputDir_: string;
begin
  Result := FOutputDir;
end;

function TAuditCore.LastCsv_: string;
begin
  Result := FLastCsv;
end;

function TAuditCore.ExportCsv_: Boolean;
var
  L: TStringList;
  I: Integer;
  Row_: TAuditCheck;
begin
  Result := False;
  if not FReady then
      Exit;
  L := TStringList.Create;
  try
    L.Add('检查项,命中数,占比%,样例,建议');
    for I := 0 to AUDIT_COUNT - 1 do
      begin
        Row_ := FChecks[I];
        L.Add(Format('%s,%d,%.1f,"%s","%s"',
          [Row_.Name_, Row_.Count,
           Row_.Count * 100.0 / Max(1, FEntries),
           StringReplace(Row_.Samples, '"', '""', [rfReplaceAll]),
           Row_.Advice_]));
      end;
    L.Add(Format('合计,%d,100.0,"词条 %d / 建议保留 %d","低频门限 %d 次"',
      [FEntries, FEntries, FKeep, FRareMin]));
    FLastCsv := IncludeTrailingPathDelimiter(FOutputDir) +
      ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_audit.csv';
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

end.
