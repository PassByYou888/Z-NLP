unit _513_NewWordCore;

{
  Demo 513 - what is in this corpus that no dictionary has?

  The unit owns the three things the window needs and nothing else:
    - the data paths (found beside the exe, never hard coded);
    - one mining run over the review corpus with the gold frequency list as a
      yardstick, so precision and recall are numbers and not adjectives;
    - the context of a mined word, pulled from the same lines so the operator
      can decide "product name" or "typo that stuck".

  Thresholds are fixed on purpose: this desk shows one honest operating point
  (frequency >= 8, cohesion 3.0 bits, freedom 1.0 bit, length 2..3).
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Env, Z.NLP.NewWord,
  NLPDemo.Kit;

const
  // Relative to the data root (nlp_data beside the executable), so the whole
  // desk can be copied anywhere.
  C_POS_FILE = 'corpus\clean_sentiment_pos.txt';
  C_NEG_FILE = 'corpus\clean_sentiment_neg.txt';
  C_LEX_FILE = 'lexicon\freq_all.txt';

{ UTF-16 -> UTF-8 bytes.  The finder reports WideString; the window and the CSV
  need UTF-8, and going through the ambient code page would make the result
  depend on the machine. }
function U8_(const W: WideString): string;

type
  TNewWordCore = class
  private
    FFinder: TNLP_NewWordFinder;
    FLines: TStringList;
    FLinesFile1: string;
    FLinesFile2: string;
    FOutputDir: string;
    FExeBase: string;
    FError: string;
    FSummary: string;
    FLastCsv: string;
    FMs: Integer;
    FPrepared: Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    function OutputDir_: string;
    function Prepare_: Boolean;
    function Mine_: Boolean;
    function Count_: Integer;
    function Item_(const Index: Integer): TNewWordItem;
    function Stats_: TNewWordFindStats;
    function KnownRate_: Double;
    function Recall_: Double;
    function F1_: Double;
    function Context_(const Word_: string; const MaxLines: Integer): string;
    function ExportCsv_: Boolean;
    function ErrorText_: string;
    function Summary_: string;
    function LastCsv_: string;
    function Prepared_: Boolean;
    property MineMs: Integer read FMs;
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

constructor TNewWordCore.Create;
begin
  inherited Create;
  FFinder := TNLP_NewWordFinder.Create;
  FLines := TStringList.Create;
  FOutputDir := ExtractFilePath(ParamStr(0));
  FExeBase := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  ForceDirectories(FOutputDir);
end;

destructor TNewWordCore.Destroy;
begin
  FLines.Free;
  FFinder.Free;
  inherited Destroy;
end;

function TNewWordCore.OutputDir_: string;
begin
  Result := FOutputDir;
end;

{ Loads corpus and gold lexicon.  Every failure names the file that was missing,
  because "prepare failed" alone sent the reader hunting in the wrong folder. }
function TNewWordCore.Prepare_: Boolean;
var
  ExeDir: string;

  { Data root first (nlp_data beside the exe), then the same relative path right
    beside the exe, so a reader who copies only corpus\ still gets a run. }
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
  FLinesFile1 := DataFile_(C_POS_FILE);
  FLinesFile2 := DataFile_(C_NEG_FILE);
  if not FileExists(FLinesFile1) then
    begin
      FError := 'corpus missing: ' + FLinesFile1;
      Exit;
    end;
  FLines.Clear;
  FLines.LoadFromFile(FLinesFile1, TEncoding.UTF8);
  if FileExists(FLinesFile2) then
      FLines.LoadFromFile(FLinesFile2, TEncoding.UTF8);
  if not FFinder.LoadCorpus_(FLinesFile1) then
    begin
      FError := FFinder.ErrorText_;
      Exit;
    end;
  if FileExists(FLinesFile2) then
      FFinder.LoadCorpus_(FLinesFile2);
  if not FFinder.LoadLexiconFile_(DataFile_(C_LEX_FILE)) then
    begin
      FError := FFinder.ErrorText_;
      Exit;
    end;
  FPrepared := True;
  Result := True;
end;

{ One mining pass.  Precision counts candidates that exist in the gold lexicon;
  recall counts gold words the miner actually produced, so neither number can be
  inflated by simply returning more candidates. }
function TNewWordCore.Mine_: Boolean;
var
  S: TNewWordFindStats;
  P, R, F1: Double;
begin
  Result := False;
  FError := '';
  if not FPrepared then
    begin
      FError := 'corpus and lexicon not loaded yet';
      Exit;
    end;
  FFinder.Mine_(8, 3, 3.0, 1.0);
  S := FFinder.Stats_;
  FMs := S.Ms;
  if S.Cands = 0 then
    begin
      FError := 'no candidate passed the thresholds';
      Exit;
    end;
  P := KnownRate_;
  R := Recall_;
  if (P + R) > 0 then
      F1 := 2 * P * R / (P + R)
  else
      F1 := 0;
  FSummary := Format('语料 %s 字 · 候选 %d · 词典词 %d（%.1f%%）· 新词 %d · ' +
    '词典词召回 %.1f%% · F1 %.2f · 阈值 频次 %d / 凝固度 3.0 / 自由度 1.0 · %d ms',
    [FormatFloat('#,##0', S.Chars), S.Cands, S.KnownWords, P,
     S.NewWords, R, F1, 8, S.Ms]);
  Result := True;
end;

function TNewWordCore.Count_: Integer;
begin
  Result := FFinder.Count_;
end;

function TNewWordCore.Item_(const Index: Integer): TNewWordItem;
begin
  Result := FFinder.Item_(Index);
end;

function TNewWordCore.Stats_: TNewWordFindStats;
begin
  Result := FFinder.Stats_;
end;

function TNewWordCore.KnownRate_: Double;
var
  S: TNewWordFindStats;
begin
  S := FFinder.Stats_;
  if S.Cands > 0 then
      Result := S.KnownWords * 100 / S.Cands
  else
      Result := 0;
end;

function TNewWordCore.Recall_: Double;
var
  S: TNewWordFindStats;
begin
  S := FFinder.Stats_;
  if S.GoldEligible > 0 then
      Result := S.GoldHit * 100 / S.GoldEligible
  else
      Result := 0;
end;

function TNewWordCore.F1_: Double;
var
  P, R: Double;
begin
  P := KnownRate_;
  R := Recall_;
  if (P + R) > 0 then
      Result := 2 * P * R / (P + R)
  else
      Result := 0;
end;

{ Sentences that contain the word, from the same lines the miner read.  The cut
  is on characters, not bytes: a byte cut would split an UTF-8 sequence and put
  a broken glyph on the window. }
function TNewWordCore.Context_(const Word_: string; const MaxLines: Integer): string;
var
  I, Found: Integer;
  Line: string;
  U: USystemString;
begin
  Result := '';
  Found := 0;
  if Word_ = '' then
      Exit;
  for I := 0 to FLines.Count - 1 do
    begin
      if Pos(Word_, FLines[I]) = 0 then
          Continue;
      Line := FLines[I];
      U := U_From_P(TPascalString(Line));
      if Length(U) > 96 then
          Line := U8_(Copy(U, 1, 96) + '…');
      Result := Result + '· ' + Line + sLineBreak;
      Inc(Found);
      if Found >= MaxLines then
          Break;
    end;
  if Found = 0 then
      Result := '· 语料里没有找到这个词的完整句子（可能被标点切断了）';
end;

function TNewWordCore.ExportCsv_: Boolean;
var
  L: TStringList;
  I: Integer;
  It: TNewWordItem;
begin
  Result := False;
  FLastCsv := IncludeTrailingPathDelimiter(FOutputDir) + FExeBase + '_newword.csv';
  L := TStringList.Create;
  try
    L.Add('词,长度,频次,凝固度,左熵,右熵,得分,是否词典词');
    for I := 0 to Count_ - 1 do
      begin
        It := Item_(I);
        L.Add(Format('"%s",%d,%d,%.2f,%.2f,%.2f,%.1f,%s',
          [U8_(It.Word), Length(It.Word), It.Freq, It.Pmi, It.LeftEnt,
           It.RightEnt, It.Score, BoolToStr(It.Known, True)]));
      end;
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

function TNewWordCore.ErrorText_: string;
begin
  Result := FError;
end;

function TNewWordCore.Summary_: string;
begin
  Result := FSummary;
end;

function TNewWordCore.LastCsv_: string;
begin
  Result := FLastCsv;
end;

function TNewWordCore.Prepared_: Boolean;
begin
  Result := FPrepared;
end;

end.
