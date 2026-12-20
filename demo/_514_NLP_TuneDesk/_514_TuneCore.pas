unit _514_TuneCore;

{
  Demo 514 - the new-word miner with its knobs exposed.

  Demo 513 answered "what is new in this corpus" at one fixed operating point.
  This unit answers the question an engineer asks next: what happens to
  precision, recall and the candidate list when the three thresholds move?

  The corpus and the gold lexicon are loaded once; every Run_ is one Mine_ plus
  a diff against the run it replaces, so the desk can say "this word only
  appeared once you loosened cohesion" instead of just printing a new total.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Generics.Collections,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env, Z.NLP.NewWord;

const
  // Relative to the data root (nlp_data beside the executable).
  C_POS_FILE = 'corpus\clean_sentiment_pos.txt';
  C_NEG_FILE = 'corpus\clean_sentiment_neg.txt';
  C_LEX_FILE = 'lexicon\freq_all.txt';

{ UTF-16 -> UTF-8 bytes, so the dictionary keys never depend on the ambient
  code page. }
function U8_(const W: WideString): string;

type
  TChangeKind = (ckKeep, ckNew);

  TThreshStats = record
    Freq: Integer;
    Pmi: Double;
    Ent: Double;
    Cands: Integer;
    Known: Integer;
    NewWords: Integer;
    P: Double;
    R: Double;
    F1: Double;
    Ms: Integer;
    Runs: Integer;          // 0 = nothing measured yet
  end;

  TTuneCore = class
  private
    FFinder: TNLP_NewWordFinder;
    FOutputDir: string;
    FError: string;
    FSummary: string;
    FLastCsv: string;
    FPrepared: Boolean;
    FCur: TThreshStats;
    FPrev: TThreshStats;
    FBase: TThreshStats;
    FPrevKeys: TDictionary<string, Boolean>;
    FChanges: array of TChangeKind;
    FDeltaNew: Integer;
    FDeltaGone: Integer;
    function KeyOf_(const Index: Integer): string;
    procedure Measure_(const Freq: Integer; const Pmi, Ent: Double;
      out S: TThreshStats);
  public
    constructor Create;
    destructor Destroy; override;

    function OutputDir_: string;
    function Prepare_: Boolean;
    function Run_(const Freq: Integer; const Pmi, Ent: Double): Boolean;

    function Count_: Integer;
    function Item_(const Index: Integer): TNewWordItem;
    function ChangeOf_(const Index: Integer): TChangeKind;

    function Cur_: TThreshStats;
    function Prev_: TThreshStats;
    function Base_: TThreshStats;
    function HavePrev_: Boolean;
    function DeltaNew_: Integer;
    function DeltaGone_: Integer;

    function ExportCsv_: Boolean;
    function LastCsv_: string;
    function ErrorText_: string;
    function Summary_: string;
    function Prepared_: Boolean;
  end;

implementation

function U8_(const W: WideString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(USystemString(W));
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

constructor TTuneCore.Create;
begin
  inherited Create;
  FFinder := TNLP_NewWordFinder.Create;
  FPrevKeys := TDictionary<string, Boolean>.Create;
  FOutputDir := ExtractFilePath(ParamStr(0));
  ForceDirectories(FOutputDir);
end;

destructor TTuneCore.Destroy;
begin
  FPrevKeys.Free;
  FFinder.Free;
  inherited Destroy;
end;

function TTuneCore.OutputDir_: string;
begin
  Result := FOutputDir;
end;

{ Loads corpus and gold lexicon once.  A missing file names itself, because
  "prepare failed" alone sends the reader to the wrong folder. }
function TTuneCore.Prepare_: Boolean;
var
  ExeDir: string;

  function DataFile_(const Rel_: string): string;
  begin
    Result := NLP_DataPath_(Rel_);
    if FileExists(Result) then
        Exit;
    if FileExists(ExeDir + Rel_) then
        Result := ExeDir + Rel_;
  end;

begin
  Result := False;
  FError := '';
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  if not FileExists(DataFile_(C_POS_FILE)) then
    begin
      FError := 'corpus missing: ' + DataFile_(C_POS_FILE);
      Exit;
    end;
  if not FFinder.LoadCorpus_(DataFile_(C_POS_FILE)) then
    begin
      FError := FFinder.ErrorText_;
      Exit;
    end;
  if FileExists(DataFile_(C_NEG_FILE)) then
      FFinder.LoadCorpus_(DataFile_(C_NEG_FILE));
  if not FFinder.LoadLexiconFile_(DataFile_(C_LEX_FILE)) then
    begin
      FError := FFinder.ErrorText_;
      Exit;
    end;
  FPrepared := True;
  Result := True;
end;

{ One working point.  Precision counts candidates the gold lexicon recognises;
  recall counts gold words this run actually produced, so a run that returns
  more candidates cannot look better on both at once. }
procedure TTuneCore.Measure_(const Freq: Integer; const Pmi, Ent: Double;
  out S: TThreshStats);
var
  W: TNewWordFindStats;
begin
  FFinder.Mine_(Freq, 3, Pmi, Ent);
  W := FFinder.Stats_;
  S.Freq := Freq;
  S.Pmi := Pmi;
  S.Ent := Ent;
  S.Cands := W.Cands;
  S.Known := W.KnownWords;
  S.NewWords := W.NewWords;
  S.Ms := W.Ms;
  S.Runs := FCur.Runs + 1;
  if W.Cands > 0 then
      S.P := W.KnownWords * 100 / W.Cands
  else
      S.P := 0;
  if W.GoldEligible > 0 then
      S.R := W.GoldHit * 100 / W.GoldEligible
  else
      S.R := 0;
  if (S.P + S.R) > 0 then
      S.F1 := 2 * S.P * S.R / (S.P + S.R)
  else
      S.F1 := 0;
end;

function TTuneCore.KeyOf_(const Index: Integer): string;
begin
  Result := U8_(FFinder.Item_(Index).Word);
end;

function TTuneCore.Run_(const Freq: Integer; const Pmi, Ent: Double): Boolean;
var
  I, N: Integer;
  Cur: TDictionary<string, Boolean>;
  Key: string;
  S: TThreshStats;
begin
  Result := False;
  FError := '';
  if not FPrepared then
    begin
      FError := 'corpus not loaded';
      Exit;
    end;

  { The run being replaced becomes "previous" before anything changes, so the
    diff column and the +/- counters describe this knob move, not the session. }
  FPrev := FCur;

  Measure_(Freq, Pmi, Ent, S);
  FCur := S;
  if FBase.Runs = 0 then
      FBase := S;

  N := FFinder.Count_;
  SetLength(FChanges, N);
  FDeltaNew := 0;
  FDeltaGone := 0;
  Cur := TDictionary<string, Boolean>.Create;
  try
    for I := 0 to N - 1 do
      begin
        Key := KeyOf_(I);
        Cur.TryAdd(Key, True);
        if (FPrev.Runs > 0) and (not FPrevKeys.ContainsKey(Key)) then
          begin
            FChanges[I] := ckNew;
            Inc(FDeltaNew);
          end
        else
            FChanges[I] := ckKeep;
      end;
    if FPrev.Runs > 0 then
      begin
        for Key in FPrevKeys.Keys do
          if not Cur.ContainsKey(Key) then
              Inc(FDeltaGone);
      end;
    FPrevKeys.Clear;
    for Key in Cur.Keys do
        FPrevKeys.Add(Key, True);
  finally
    Cur.Free;
  end;

  FSummary := Format('阈值 频次 %d / 凝固度 %.1f / 自由度 %.1f · 候选 %d · 词典词 %d（%.1f%%）· 新词 %d · 召回 %.1f%% · F1 %.2f · %d ms',
    [FCur.Freq, FCur.Pmi, FCur.Ent, FCur.Cands, FCur.Known, FCur.P,
     FCur.NewWords, FCur.R, FCur.F1, FCur.Ms]);
  Result := FCur.Cands > 0;
  if not Result then
      FError := 'no candidate passed this operating point';
end;

function TTuneCore.Count_: Integer;
begin
  Result := FFinder.Count_;
end;

function TTuneCore.Item_(const Index: Integer): TNewWordItem;
begin
  Result := FFinder.Item_(Index);
end;

function TTuneCore.ChangeOf_(const Index: Integer): TChangeKind;
begin
  if (Index >= 0) and (Index < Length(FChanges)) then
      Result := FChanges[Index]
  else
      Result := ckKeep;
end;

function TTuneCore.Cur_: TThreshStats;
begin
  Result := FCur;
end;

function TTuneCore.Prev_: TThreshStats;
begin
  Result := FPrev;
end;

function TTuneCore.Base_: TThreshStats;
begin
  Result := FBase;
end;

function TTuneCore.HavePrev_: Boolean;
begin
  Result := FPrev.Runs > 0;
end;

function TTuneCore.DeltaNew_: Integer;
begin
  Result := FDeltaNew;
end;

function TTuneCore.DeltaGone_: Integer;
begin
  Result := FDeltaGone;
end;

function TTuneCore.ExportCsv_: Boolean;
var
  L: TStringList;
  I: Integer;
  It: TNewWordItem;
  Mark: string;
begin
  Result := False;
  FLastCsv := IncludeTrailingPathDelimiter(FOutputDir) +
    ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_tune.csv';
  L := TStringList.Create;
  try
    L.Add('词,频次,凝固度,左熵,右熵,得分,是否词典词,较上一版');
    for I := 0 to Count_ - 1 do
      begin
        It := Item_(I);
        if ChangeOf_(I) = ckNew then
            Mark := '新增'
        else
            Mark := '保持';
        L.Add(Format('"%s",%d,%.2f,%.2f,%.2f,%.1f,%s,%s',
          [U8_(It.Word), It.Freq, It.Pmi, It.LeftEnt, It.RightEnt,
           It.Score, BoolToStr(It.Known, True), Mark]));
      end;
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

function TTuneCore.LastCsv_: string;
begin
  Result := FLastCsv;
end;

function TTuneCore.ErrorText_: string;
begin
  Result := FError;
end;

function TTuneCore.Summary_: string;
begin
  Result := FSummary;
end;

function TTuneCore.Prepared_: Boolean;
begin
  Result := FPrepared;
end;

end.
