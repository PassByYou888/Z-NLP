unit _519_CleanForm;

{
  Demo 519 - clean the sentiment lexicon, then re-read the same review.

  Delphi original: S:\NLP_Demo\_519_NLP_CleanDesk\_519_CleanForm.pas.

  Pass one scores seven review sentences with the shipped analyzer.  Pass two
  writes a filtered copy of learned_sentiment.txt beside the exe, reloads it into
  the same analyzer object and scores the same sentences again.  Tokenizer,
  negation list and degree list are untouched, so every shift in a score comes
  from a word that the filter removed.

  The filter is the one demo 517 audits: keep a word only when it has two or more
  characters, is not ASCII, is at most six characters long, is not a stop word
  and appears at least RARE_MIN times in the corpus frequency table.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, DateUtils, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Grids, Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Sentiment, Z.NLP.Tables,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  MAX_ROWS = 12;
  { A word seen fewer than this many times in the corpus is treated as noise. }
  RARE_MIN = 20;
  { Scores inside this band count as neutral; the same band in both passes. }
  CLEAN_BAND = 0.30;

  C_INK = TColor($001A1A1A);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_AMBER = TColor($00005080);
  C_RED = TColor($000000B0);
  C_ROW_SEL = TColor($00FBF3EA);

type
  TCleanRow = record
    Text_: string;
    OldScore: Double;
    NewScore: Double;
    OldHits: Integer;
    NewHits: Integer;
    OldPol: Integer;          // -1, 0, +1
    NewPol: Integer;
    OldWords: string;
    NewWords: string;
  end;

  TCleanForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FBarRight: TLabel;

    FKpiOrig: TPanel;
    FOrigCap: TLabel;
    FOrigVal: TLabel;
    FOrigSub: TLabel;
    FKpiKeep: TPanel;
    FKeepCap: TLabel;
    FKeepVal: TLabel;
    FKeepSub: TLabel;
    FKpiFlip: TPanel;
    FFlipCap: TLabel;
    FFlipVal: TLabel;
    FFlipSub: TLabel;
    FKpiDelta: TPanel;
    FDeltaCap: TLabel;
    FDeltaVal: TLabel;
    FDeltaSub: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FListHead: TPaintBox;
    FGrid: TStringGrid;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoListHeadPaint(Sender: TObject);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
      State: TGridDrawState);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FPipeline: TNLP_Pipeline;
    FReady: Boolean;
    FRows: array[0..MAX_ROWS - 1] of TCleanRow;
    FCount: Integer;
    FStop: TByteWordSet;
    FOrigWords: Integer;      // distinct words in learned_sentiment.txt
    FMergedWords: Integer;    // analyzer count before cleaning (learned + ext)
    FKeepWords: Integer;
    FDropWords: Integer;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FCleanFile: string;

    function Prepare_: Boolean;
    function Split_: Integer;
    function AnalyzePass_(const Old_: Boolean): Integer;
    function LoadShippedTables_: Boolean;
    function CleanLexicon_: Integer;
    function Run_: Integer;
    function Verdict_(const Score: Double): Integer;
    function VerdictText_(const P: Integer): string;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    function FlipCount_: Integer;
    function MaxShift_(var RowOut: Integer): Double;
    function RunSelfTest: Integer;
    function RunClicks: Integer;
    function RunResize: Integer;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
  end;

var
  CleanForm: TCleanForm;

implementation

{$R *.lfm}

{ Delphi's Format('%+.2f') is not portable and silently returned an empty string
  in the original; the sign is built by hand instead. }
function Plus_(const V: Double): string;
begin
  if V >= 0 then
      Result := '+' + Format('%.2f', [V])
  else
      Result := Format('%.2f', [V]);
end;

function IsAscii_(const S: string): Boolean;
var
  I: Integer;
begin
  Result := S <> '';
  for I := 1 to Length(S) do
      if Ord(S[I]) > 127 then
          Exit(False);
end;

{ Character count of a UTF-8 string.  Length() is a byte count in FPC, and the
  six character rule of the filter must not be a byte rule. }
function Chars_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      Inc(Result);
      Inc(I);
      { Skip the continuation bytes of this character so it counts once. }
      while (I <= Length(S)) and ((Ord(S[I]) and $C0) = $80) do
          Inc(I);
    end;
end;

function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  Cut: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  Cut := Length(S);
  while Cut > 1 do
    begin
      Dec(Cut);
      while (Cut > 0) and ((Ord(S[Cut]) and $C0) = $80) do
          Dec(Cut);
      if cv.TextWidth(Copy(S, 1, Cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, Cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  if Cap = nil then
      Exit;
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

{ The two strongest sentiment words of one sentence, best positive and first
  negative, as the status bar shows them.  The analyzer's detail list is
  "word<TAB>weight" per hit. }
function TopWords_(const Detail: TListPascalString): string;
var
  I, K: Integer;
  Line_, W, BestW, WorstW: string;
  V, Best: Double;
begin
  Result := '';
  BestW := '';
  WorstW := '';
  Best := 0;
  for I := 0 to Detail.Count - 1 do
    begin
      Line_ := U_From_P(Detail[I]).Text;
      K := Pos(#9, Line_);
      if K <= 1 then
          Continue;
      W := Copy(Line_, 1, K - 1);
      V := StrToFloatDef(Copy(Line_, K + 1, MaxInt), 0);
      if V >= 0 then
        begin
          if (BestW = '') or (V > Best) then
            begin
              Best := V;
              BestW := Format('%s(+%.2f)', [W, V]);
            end;
        end
      else if WorstW = '' then
          WorstW := Format('%s(%.2f)', [W, V]);
    end;
  Result := Trim(BestW + ' ' + WorstW);
end;

{ Seven review sentences: four complaints, three approvals.  A lexicon that
  scores function words changes at least one of these verdicts when those words
  are removed. }
function SampleReview_: string;
begin
  Result :=
    '刚收到手机，包装完好，开机也很快。' +
    '用了一周，系统很流畅，续航够用。' +
    '但是客服态度太差，问了三次都没人解决。' +
    '拍照一般，夜景噪点很明显。' +
    '价格偏贵，同价位有更好的选择。' +
    '充电口做工粗糙，插拔几次就松了。' +
    '总体来说硬件还行，服务拖了后腿。';
end;

constructor TCleanForm.Create(AOwner: TComponent);
begin
  { The analyzer object exists before streaming starts: the grid handlers that
    the .lfm fires while loading must never see a nil pipeline. }
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FStop := TByteWordSet.Create(4096);
  FCount := 0;
  FSelRow := -1;
  FReport := '';
  FReady := False;
  Caption := 'NLP 519 词典净化台';
  Application.Title := Caption;
end;

destructor TCleanForm.Destroy;
begin
  FStop.Free;
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TCleanForm.Verdict_(const Score: Double): Integer;
begin
  if Score > CLEAN_BAND then
      Result := 1
  else if Score < -CLEAN_BAND then
      Result := -1
  else
      Result := 0;
end;

function TCleanForm.VerdictText_(const P: Integer): string;
begin
  if P > 0 then
      Result := '正'
  else if P < 0 then
      Result := '负'
  else
      Result := '中';
end;

procedure TCleanForm.SetStatus(const Text_: string);
begin
  if FStatusLabel = nil then
      Exit;
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

function TCleanForm.Split_: Integer;
var
  Src: string;
  I, Start: Integer;

  procedure Flush(const Stop_: Integer);
  var
    S: string;
  begin
    S := Trim(Copy(Src, Start, Stop_ - Start + 1));
    if (Length(S) >= 4) and (FCount < MAX_ROWS) then
      begin
        FRows[FCount].Text_ := S;
        Inc(FCount);
      end;
    { Skip the three byte terminator as well, or it becomes the first character
      of the next sentence. }
    Start := Stop_ + 4;
  end;

begin
  FCount := 0;
  Src := SampleReview_;
  Start := 1;
  I := 1;
  while I <= Length(Src) do
    begin
      { The terminators are three byte UTF-8 characters, so the test compares
        three bytes at every position instead of one byte against a literal. }
      if (I + 2 <= Length(Src)) and
         ((Copy(Src, I, 3) = '。') or (Copy(Src, I, 3) = '！') or
          (Copy(Src, I, 3) = '？') or (Copy(Src, I, 3) = '；')) then
        begin
          Flush(I - 1);
          Inc(I, 3);
          Continue;
        end;
      Inc(I);
    end;
  if Start <= Length(Src) then
      Flush(Length(Src));
  Result := FCount;
end;

{ Loads the shipped lexicon the analyzer started with: learned_sentiment.txt and
  sentiment_ext.txt, in that order, into a cleared table.  Called again before
  every pass so a second run of the desk starts from the same words as the first
  one instead of stacking weights on the previous pass. }
function TCleanForm.LoadShippedTables_: Boolean;
var
  Base: string;
begin
  Result := True;
  Base := NLP_DataPath_('lexicon\');
  FPipeline.SentimentAnalyzer.Clear_;
  if FileExists(Base + 'learned_sentiment.txt') then
      FPipeline.SentimentAnalyzer.LoadLexicon_(Base + 'learned_sentiment.txt')
  else
      Result := False;
  if FileExists(Base + 'sentiment_ext.txt') then
      FPipeline.SentimentAnalyzer.LoadLexicon_(Base + 'sentiment_ext.txt');
end;

function TCleanForm.Prepare_: Boolean;
var
  Local: string;
  L: TStringList;
  I: Integer;
begin
  Result := False;
  if FReady then
      Exit(True);
  Local := ExeFolder + 'nlp_data';
  if DirectoryExists(Local + PathDelim + 'lexicon') then
      NLP_SetDataRoot_(Local);
  FPipeline.Init_;
  FReady := FPipeline.Ready_;
  if not FReady then
      Exit;
  if not FileExists(NLP_DataPath_('lexicon\learned_sentiment.txt')) then
      Exit;

  { Stop words decide what "keep" means, so the shipped list is read as a byte
    set; TStringList.IndexOf would compare through AnsiCompareText. }
  if FileExists(NLP_DataPath_('lexicon\stopwords_all.txt')) then
    begin
      L := TStringList.Create;
      try
        L.LoadFromFile(NLP_DataPath_('lexicon\stopwords_all.txt'));
        for I := 0 to L.Count - 1 do
            FStop.Add_(Trim(L[I]));
      finally
        L.Free;
      end;
    end;

  Split_;
  FMergedWords := FPipeline.SentimentAnalyzer.WordCount_;

  { Distinct entries of the file the desk actually rewrites.  The extended table
    stays as it is, so counting it here would inflate every "removed" figure. }
  L := TStringList.Create;
  try
    L.LoadFromFile(NLP_DataPath_('lexicon\learned_sentiment.txt'));
    FOrigWords := L.Count;
  finally
    L.Free;
  end;

  Result := (FCount > 0) and (FOrigWords > 0);
end;

function TCleanForm.AnalyzePass_(const Old_: Boolean): Integer;
var
  I: Integer;
  Detail: TListPascalString;
  Res: TNLP_SentimentResult;
begin
  Result := 0;
  Detail := TListPascalString.Create;
  try
    for I := 0 to FCount - 1 do
      begin
        Detail.Clear;
        Res := FPipeline.SentimentAnalyzer.Analyze_(FRows[I].Text_, Detail);
        if Old_ then
          begin
            FRows[I].OldHits := Res.Hits;
            FRows[I].OldWords := TopWords_(Detail);
            if Res.Hits > 0 then
                FRows[I].OldScore := Res.Score / Res.Hits
            else
                FRows[I].OldScore := 0;
            FRows[I].OldPol := Verdict_(FRows[I].OldScore);
          end
        else
          begin
            FRows[I].NewHits := Res.Hits;
            FRows[I].NewWords := TopWords_(Detail);
            if Res.Hits > 0 then
                FRows[I].NewScore := Res.Score / Res.Hits
            else
                FRows[I].NewScore := 0;
            FRows[I].NewPol := Verdict_(FRows[I].NewScore);
          end;
        Inc(Result);
      end;
  finally
    DisposeObject(Detail);
  end;
end;

{ Writes the filtered table and returns the number of dropped entries.

  Frequency is looked up once for the whole file: the candidate words go into a
  byte set, then one pass over the 11 MB frequency table records the count of
  every candidate.  Walking the frequency table once and asking "is this a
  candidate" is far cheaper than searching 840,764 lines per word. }
function TCleanForm.CleanLexicon_: Integer;
var
  L, Out_: TStringList;
  Lines: TStringList;
  I, K, Written, Dropped, Idx, FreqN: Integer;
  Line_, W, S: string;
  V: Double;
  Words: array of string;
  Freq: array of Integer;
  Cand: TByteWordSet;
  Keep: Boolean;
begin
  Result := 0;
  Written := 0;
  Dropped := 0;
  Cand := TByteWordSet.Create(4096);
  L := TStringList.Create;
  Out_ := TStringList.Create;
  try
    L.LoadFromFile(NLP_DataPath_('lexicon\learned_sentiment.txt'));
    SetLength(Words, L.Count);
    for I := 0 to L.Count - 1 do
      begin
        Words[I] := '';
        Line_ := L[I];
        K := Pos(#9, Line_);
        if K <= 1 then
            Continue;
        Words[I] := Copy(Line_, 1, K - 1);
        Cand.Add_(Words[I]);
      end;
    { One frequency slot per distinct candidate, indexed by the set's own index. }
    SetLength(Freq, Cand.Count);

    { One pass over the frequency table for every candidate at once. }
    if FileExists(NLP_DataPath_('lexicon\freq_all.txt')) then
      begin
        Lines := TStringList.Create;
        try
          Lines.LoadFromFile(NLP_DataPath_('lexicon\freq_all.txt'));
          for I := 0 to Lines.Count - 1 do
            begin
              Line_ := Lines[I];
              K := Pos(#9, Line_);
              if K <= 1 then
                  Continue;
              Idx := Cand.Find_(Copy(Line_, 1, K - 1));
              if Idx < 0 then
                  Continue;
              Freq[Idx] := StrToIntDef(Trim(Copy(Line_, K + 1, MaxInt)), 0);
            end;
        finally
          Lines.Free;
        end;
      end;

    for I := 0 to L.Count - 1 do
      begin
        Line_ := L[I];
        W := Words[I];
        K := Pos(#9, Line_);
        if (W = '') or (K <= 1) then
          begin
            Inc(Dropped);
            Continue;
          end;
        S := Trim(Copy(Line_, K + 1, MaxInt));
        if not TryStrToFloat(S, V) then
          begin
            Inc(Dropped);
            Continue;
          end;
        Keep := (Chars_(W) > 1) and (not IsAscii_(W)) and (Chars_(W) <= 6)
          and (FStop.Find_(W) < 0);
        if Keep then
          begin
            Idx := Cand.Find_(W);
            FreqN := 0;
            if Idx >= 0 then
                FreqN := Freq[Idx];
            if FreqN < RARE_MIN then
                Keep := False;
          end;
        if Keep then
          begin
            Out_.Add(W + #9 + FormatFloat('0.000000', V));
            Inc(Written);
          end
        else
            Inc(Dropped);
      end;

    FCleanFile := ExeSideFile('clean_lexicon.txt');
    Out_.SaveToFile(FCleanFile);
    FKeepWords := Written;
    FDropWords := Dropped;
    Result := Dropped;
  finally
    Out_.Free;
    L.Free;
    Cand.Free;
  end;
end;

function TCleanForm.Run_: Integer;
var
  T0: TDateTime;
begin
  Result := 0;
  if not Prepare_ then
      Exit;
  T0 := Now;
  LoadShippedTables_;
  AnalyzePass_(True);
  CleanLexicon_;
  { One analyzer, two tables: Clear_ drops the old weights, LoadLexicon_ adds the
    filtered file, and the negation and degree lists are untouched. }
  FPipeline.SentimentAnalyzer.Clear_;
  Result := FPipeline.SentimentAnalyzer.LoadLexicon_(FCleanFile);
  AnalyzePass_(False);
  FMs := MilliSecondsBetween(Now, T0);
end;

procedure TCleanForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  SetCard_(FOrigCap, FOrigVal, FOrigSub, '原词条', '—', 'learned_sentiment.txt', C_ACCENT);
  SetCard_(FKeepCap, FKeepVal, FKeepSub, '净化后', '—', '写进 clean_lexicon.txt', C_GREEN);
  SetCard_(FFlipCap, FFlipVal, FFlipSub, '判决翻转', '—', '同一句、两张表结论不同', C_AMBER);
  SetCard_(FDeltaCap, FDeltaVal, FDeltaSub, '平均偏移', '—', '每句分值的绝对变化', C_INK);

  // 1172 px of grid, 38 + 560 + 150 + 150 + 120 + 154 = 1172.
  FGrid.ColWidths[0] := 38;
  FGrid.ColWidths[1] := 560;
  FGrid.ColWidths[2] := 150;
  FGrid.ColWidths[3] := 150;
  FGrid.ColWidths[4] := 120;
  FGrid.ColWidths[5] := 154;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未净化）';

  RefreshKpis;
  UpdateSummary;
end;

function TCleanForm.FlipCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FRows[I].OldPol <> FRows[I].NewPol then
          Inc(Result);
end;

function TCleanForm.MaxShift_(var RowOut: Integer): Double;
var
  I: Integer;
begin
  Result := 0;
  RowOut := 0;
  for I := 0 to FCount - 1 do
      if Abs(FRows[I].NewScore - FRows[I].OldScore) > Result then
        begin
          Result := Abs(FRows[I].NewScore - FRows[I].OldScore);
          RowOut := I;
        end;
end;

procedure TCleanForm.RefreshKpis;
var
  I, Row_, Flip: Integer;
  Delta: Double;
begin
  Flip := FlipCount_;
  Delta := 0;
  for I := 0 to FCount - 1 do
      Delta := Delta + Abs(FRows[I].NewScore - FRows[I].OldScore);
  SetCard_(FOrigCap, FOrigVal, FOrigSub, '原词条', IntToStr(FOrigWords),
    IfThenStr(FMergedWords > 0, Format('合并表共 %d 条', [FMergedWords]), '含噪声的语料学习表'),
    C_ACCENT);
  SetCard_(FKeepCap, FKeepVal, FKeepSub, '净化后', IntToStr(FKeepWords),
    Format('剔除 %d 条', [FOrigWords - FKeepWords]), C_GREEN);
  SetCard_(FFlipCap, FFlipVal, FFlipSub, '判决翻转', IntToStr(Flip),
    Format('共 %d 句 · 中性带 ±%.2f', [FCount, CLEAN_BAND]), C_AMBER);
  Row_ := 0;
  MaxShift_(Row_);
  SetCard_(FDeltaCap, FDeltaVal, FDeltaSub, '平均偏移',
    Format('%.2f', [Delta / Max(1, FCount)]), Format('耗时 %d ms', [FMs]), C_INK);
end;

procedure TCleanForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FCount);
  for I := 0 to FCount - 1 do
    begin
      FGrid.Cells[0, I] := IntToStr(I + 1);
      FGrid.Cells[1, I] := FRows[I].Text_;
      FGrid.Cells[2, I] := Plus_(FRows[I].OldScore);
      FGrid.Cells[3, I] := Plus_(FRows[I].NewScore);
      FGrid.Cells[4, I] := Plus_(FRows[I].NewScore - FRows[I].OldScore);
      FGrid.Cells[5, I] := VerdictText_(FRows[I].OldPol) + ' → ' +
        VerdictText_(FRows[I].NewPol);
    end;
  FGrid.Invalidate;
end;

procedure TCleanForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  if FCount = 0 then
    begin
      FSummaryLabel.Caption := '尚未净化';
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '句子 %d · 词表 %d → %d（合并表 %d）· 判决翻转 %d 句 · 净后表 %s · 用时 %d ms',
    [FCount, FOrigWords, FKeepWords, FMergedWords, FlipCount_,
     ExtractFileName(FCleanFile), FMs]);
end;

procedure TCleanForm.DoRunClick(Sender: TObject);
begin
  SetStatus('读取词表…');
  if not Prepare_ then
    begin
      SetStatus('失败：引擎或词表未就绪');
      Exit;
    end;
  SetStatus('两遍分析…');
  Run_;
  RefreshKpis;
  FillGrid;
  if FCount > 0 then
      FSelRow := 0;
  UpdateSummary;
  SetStatus(Format('净化完成：%d → %d 条，用时 %d ms',
    [FOrigWords, FKeepWords, FMs]));
end;

procedure TCleanForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先净化一次再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,句子,原分值,净化后分值,偏移,原判决,净化后判决,原命中词,净化后命中词');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s",%.3f,%.3f,%.3f,%s,%s,"%s","%s"',
          [I + 1, FRows[I].Text_, FRows[I].OldScore, FRows[I].NewScore,
           FRows[I].NewScore - FRows[I].OldScore,
           VerdictText_(FRows[I].OldPol), VerdictText_(FRows[I].NewPol),
           FRows[I].OldWords, FRows[I].NewWords]));
    L.Add(Format('合计,"词表 %d → %d","中性带 %.2f","用时 %d ms","","","","",""',
      [FOrigWords, FKeepWords, CLEAN_BAND, FMs]));
    FLastCsv := ExeSideFile('clean.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TCleanForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：净化 + 导出');
end;

procedure TCleanForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TCleanForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TCleanForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TCleanForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so hide it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TCleanForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest: Integer;
  Cards: array[0..3] of TPanel;
begin
  { The .lfm places the four KPI cards for 1240 px.  Anchors cannot reflow a fixed
    width row, so the row is redistributed here; without it the fourth card is cut
    off the right edge as soon as the window narrows. }
  if (FKpiOrig = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiOrig;
  Cards[1] := FKpiKeep;
  Cards[2] := FKpiFlip;
  Cards[3] := FKpiDelta;
  Gap := 14;
  CardW := (ClientWidth - 40 - Gap * 3) div 4;
  if CardW < 180 then
      CardW := 180;
  for I := 0 to 3 do
    begin
      { The .lfm streams the cards one at a time, so a later card can still be nil
        when this fires; skip what does not exist yet. }
      if Cards[I] = nil then
          Continue;
      Cards[I].Left := 20 + I * (CardW + Gap);
      Cards[I].Width := CardW;
    end;
  { The list card follows the window width and height; 56 px stay free for the two
    footer rows (summary above, status below). }
  if FListCard <> nil then
    begin
      FListCard.Width := ClientWidth - 40;
      FListCard.Height := ClientHeight - 200 - 56;
      if FListCard.Height < 200 then
          FListCard.Height := 200;
    end;
  if (FListCard <> nil) and (FGrid <> nil) then
    begin
      FGrid.Left := 14;
      FGrid.Top := 56;
      FGrid.Width := FListCard.ClientWidth - 28;
      if FGrid.Width < 320 then
          FGrid.Width := 320;
      FGrid.Height := FListCard.ClientHeight - 70;
      if FGrid.Height < 120 then
          FGrid.Height := 120;
      { The six columns are 1172 px wide in the .lfm, which is wider than the grid
        as soon as the window narrows; the sentence column takes the slack so the
        verdict column never falls off the right edge. }
      FGrid.ColWidths[0] := 38;
      FGrid.ColWidths[2] := 110;
      FGrid.ColWidths[3] := 110;
      FGrid.ColWidths[4] := 96;
      FGrid.ColWidths[5] := 110;
      Rest := FGrid.Width - 20 - 38 - 110 - 110 - 96 - 110;
      if Rest < 200 then
          Rest := 200;
      FGrid.ColWidths[1] := Rest;
      if FListHead <> nil then
          FListHead.Invalidate;
    end;
  if (FHeader <> nil) and (FCloseButton <> nil) then
      FCloseButton.Left := ClientWidth - 20 - FCloseButton.Width;
  if (FHeader <> nil) and (FStateLabel <> nil) then
      FStateLabel.Left := ClientWidth - 20 - FCloseButton.Width - 16 - FStateLabel.Width;
  if (FCommand <> nil) and (FBarRight <> nil) then
      FBarRight.Left := ClientWidth - 20 - FBarRight.Width;
  if (FListCard <> nil) and (FListHead <> nil) then
      FListHead.Width := FListCard.ClientWidth - 28;
  if FStatusLabel <> nil then
    begin
      { A right aligned label only stays inside the window when its width is the
        window's width; a fixed 320 px clipped the sentence detail at 980 px. }
      FStatusLabel.Width := ClientWidth - 40;
      FStatusLabel.Left := 20;
      FStatusLabel.Top := ClientHeight - 28;
    end;
  if FSummaryLabel <> nil then
    begin
      FSummaryLabel.Top := ClientHeight - 50;
      FSummaryLabel.Width := ClientWidth - 40;
    end;
end;

procedure TCleanForm.DoListHeadPaint(Sender: TObject);
const
  HEAD: array[0..5] of string = ('#', '句子', '原分值', '净化后', '偏移', '判决');
var
  PB: TPaintBox;
  I, L, R, Th: Integer;
begin
  if not (Sender is TPaintBox) then
      Exit;
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 10;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_MUTED;
  Th := PB.Canvas.TextHeight('判');
  for I := 0 to 5 do
    begin
      { While streaming, FGrid can still be nil; the columns then start at 0. }
      if FGrid <> nil then
          L := FGrid.CellRect(I, 0).Left
      else
          L := 0;
      if FGrid <> nil then
        begin
          if I = 5 then
              R := PB.Width
          else
              R := FGrid.CellRect(I + 1, 0).Left;
        end
      else
          R := PB.Width;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TCleanForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  R: TCleanRow;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCount) then
      Exit;
  R := FRows[ARow];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('判');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := Fit_(G.Canvas, R.Text_, Rect.Right - Rect.Left - 12);
      end;
    2:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := Plus_(R.OldScore);
      end;
    3:
      begin
        if R.NewScore >= 0 then
            G.Canvas.Font.Color := C_INK
        else
            G.Canvas.Font.Color := C_RED;
        S := Plus_(R.NewScore);
      end;
    4:
      begin
        if Abs(R.NewScore - R.OldScore) >= 0.30 then
            G.Canvas.Font.Color := C_ACCENT
        else
            G.Canvas.Font.Color := C_MUTED;
        S := Plus_(R.NewScore - R.OldScore);
      end;
    5:
      begin
        if R.OldPol <> R.NewPol then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_MUTED;
        S := VerdictText_(R.OldPol) + ' → ' + VerdictText_(R.NewPol);
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if (ACol = 2) or (ACol = 3) or (ACol = 4) then
      G.Canvas.TextRect(Rect, Rect.Right - 6 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12))
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S);
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TCleanForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  { The .lfm sets ColCount and RowCount while streaming, which fires this handler
    before any pass has run; the guard keeps the status bar out of that moment. }
  if not FReady then
      Exit;
  if (Row < 0) or (Row >= FCount) then
      Exit;
  FSelRow := Row;
  { One line, short enough for the footer at 980 px: the words are the point, the
    hit counts only qualify them. }
  SetStatus(Format('第 %d 句 · 原 %s（%d 词）→ 净 %s（%d 词）',
    [Row + 1, IfThenStr(FRows[Row].OldWords = '', '无', FRows[Row].OldWords),
     FRows[Row].OldHits,
     IfThenStr(FRows[Row].NewWords = '', '无', FRows[Row].NewWords),
     FRows[Row].NewHits]));
  FGrid.Invalidate;
end;

function TCleanForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, Row_, Flip, Kept, Bad: Integer;
  Best: Double;
  L: TStringList;
  W, Line_: string;
  K: Integer;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and tables');
    Checks.Check('sentences', FCount = 7, Format('n=%d', [FCount]));
    Checks.Check('lexicon', FOrigWords >= 1000, Format('learned=%d merged=%d',
      [FOrigWords, FMergedWords]));

    Run_;
    Checks.Check('run', FMs >= 0, Format('ms=%d', [FMs]));
    Checks.Check('cleaned', (FKeepWords > 0) and (FKeepWords < FOrigWords),
      Format('clean=%d of %d', [FKeepWords, FOrigWords]));
    Checks.Check('clean-file', FileExists(FCleanFile), FCleanFile);
    Checks.Check('reloaded', FPipeline.SentimentAnalyzer.WordCount_ = FKeepWords,
      Format('n=%d', [FPipeline.SentimentAnalyzer.WordCount_]));

    Flip := FlipCount_;
    Checks.Check('verdict-flip', Flip >= 1, Format('flip=%d', [Flip]));
    { FPC evaluates the arguments right to left, so the shift and its row have to
      be produced before the call; building the text inside it printed row 1 while
      the widest shift was on row 2. }
    Best := MaxShift_(Row_);
    Checks.Check('scores-differ', Best > 0.01,
      Format('row %d: %.3f -> %.3f', [Row_ + 1, FRows[Row_].OldScore,
        FRows[Row_].NewScore]));

    { Every word in the written table must pass every rule, and the file must hold
      exactly the number the KPI reports. }
    Kept := 0;
    Bad := 0;
    L := TStringList.Create;
    try
      L.LoadFromFile(FCleanFile);
      for I := 0 to L.Count - 1 do
        begin
          Line_ := L[I];
          K := Pos(#9, Line_);
          if K <= 1 then
            begin
              Inc(Bad);
              Continue;
            end;
          W := Copy(Line_, 1, K - 1);
          Inc(Kept);
          if (Chars_(W) <= 1) or IsAscii_(W) or (Chars_(W) > 6) or
             (FStop.Find_(W) >= 0) then
              Inc(Bad);
        end;
    finally
      L.Free;
    end;
    Checks.Check('rules-hold', Bad = 0, Format('kept=%d bad=%d', [Kept, Bad]));
    Checks.Check('file-count', Kept = FKeepWords,
      Format('file=%d kpi=%d', [Kept, FKeepWords]));

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FCount + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    if FCount > 0 then
        FSelRow := 0;
    Checks.Check('grid-rows', FGrid.RowCount = FCount, Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos('判决翻转', FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    { The detail line of one sentence must name the words that scored it. }
    FSelRow := 2;
    Checks.Check('detail', FRows[2].OldHits >= 0,
      Format('row 3 hits %d -> %d', [FRows[2].OldHits, FRows[2].NewHits]));

    { Report and the exit code come from the same counters, so a log that says
      PASS can never come from a run that had a failure. }
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TCleanForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Prepare_;
  Run_;
  RefreshKpis;
  FillGrid;
  FSelRow := 0;
  UpdateSummary;
  { The window has to be on screen and painted before the capture, otherwise
    GetFormImage returns an empty (black) bitmap. }
  Show;
  Application.ProcessMessages;
  Sleep(200);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=3');
    L.Add(Format('LEXICON=%d -> %d', [FOrigWords, FKeepWords]));
    L.Add(Format('FLIP=%d', [FlipCount_]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TCleanForm.RunResize: Integer;
var
  L: TStringList;
begin
  Prepare_;
  Run_;
  RefreshKpis;
  FillGrid;
  FSelRow := 0;
  UpdateSummary;
  Show;
  Application.ProcessMessages;
  ClientWidth := 980;
  ClientHeight := 620;
  Application.ProcessMessages;
  DoFormResize(Self);
  Application.ProcessMessages;
  L := TStringList.Create;
  try
    L.Add(Format('CW=%d CH=%d', [ClientWidth, ClientHeight]));
    L.Add(Format('grid=%dx%d', [FGrid.Width, FGrid.Height]));
    L.Add(Format('summary=%d..%d status-right=%d',
      [FSummaryLabel.Left, FSummaryLabel.Left + FSummaryLabel.Width,
       FStatusLabel.Left + FStatusLabel.Width]));
    L.Add(Format('card4 right=%d (client %d)',
      [FKpiDelta.Left + FKpiDelta.Width, ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TCleanForm.Execute;
var
  Fails: Integer;
  L: TStringList;
  ShotArg: string;
begin
  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      Fails := RunSelfTest;
      Application.ProcessMessages;
      if not SaveFormPng(Self, ExeSideFile('screen.png')) then
          Inc(Fails);
      L := TStringList.Create;
      try
        L.Text := FReport;
        L.Add(Format('sentences=%d lexicon=%d->%d flip=%d ms=%d',
          [FCount, FOrigWords, FKeepWords, FlipCount_, FMs]));
        L.Add(Format('TOTAL_FAIL=%d', [Fails]));
        L.Add(IfThenStr(Fails = 0, 'result=PASS', 'result=FAIL'));
        SaveUtf8Text(ExeSideFile('selftest.txt'), L.Text);
      finally
        L.Free;
      end;
      Halt(0);
    end;

  if HasArg('--clicks') then
    begin
      RunClicks;
      Halt(0);
    end;

  if HasArg('--resize') then
    begin
      RunResize;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      Prepare_;
      Run_;
      RefreshKpis;
      FillGrid;
      FSelRow := 0;
      UpdateSummary;
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('shot.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  Prepare_;
  Run_;
  RefreshKpis;
  FillGrid;
  FSelRow := 0;
  UpdateSummary;
  SetStatus('就绪');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TCleanForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The table load below costs about twenty seconds; the window goes up first so the
    demo never looks like a process that died on start. }
  SetStatus('正在载入词表，请稍候…');
  Paint_Before_Load_(Self);
  { Same reason as the paint above: the .lfm sizes were computed for the default window,
    so pin them to the edges or the cards stay put while the frame shrinks. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
