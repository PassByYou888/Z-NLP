unit _516_CurveCore;

{
  Demo 516 - sentence level sentiment curve.

  Demo 504 decides which complaint is urgent from one whole text.  This unit
  keeps the time axis: split a long review into sentences, score every sentence
  with the shipped sentiment lexicon, and report the shape of the opinion instead
  of one aggregate number.

  Every sentence keeps its own hits (word and contribution) so a bar can be
  explained, and the neutral band is a parameter: moving it re-colours the curve
  without re-running the analyser.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Sentiment,
  NLPDemo.Kit;

const
  C_NEUTRAL_BAND = 0.30;   // |score| below this reads as neutral

type
  TSentRow = record
    Text_: string;         // UTF-8, for the grid and the CSV
    Score: Double;
    Hits: Integer;
    Pos: Integer;          // hits with a positive contribution
    Neg: Integer;
    Words: string;         // the strongest hits, "word(+0.42) ..."
    BestAbs: Double;       // strongest positive contribution
    WorstAbs: Double;      // strongest negative contribution, as abs value
    Polarity: Integer;     // -1 negative, 0 neutral, +1 positive, 2 mixed
  end;

  TCurveCore = class
  private
    FPipeline: TNLP_Pipeline;
    FRows: array of TSentRow;
    FReady: Boolean;
    FError: string;
    FNeutralBand: Double;
    FTotalScore: Double;
    FPos: Integer;
    FNeg: Integer;
    FNeutral: Integer;
    FMixed: Integer;
    FMaxIdx: Integer;
    FMinIdx: Integer;
    FMs: Integer;
    FOutputDir: string;
    FLastCsv: string;
    procedure EnsureObjects;
    function InitPipeline_: Boolean;
    procedure Split_(const Text_: string);
    procedure Classify_;
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the lexicon, splits the sample review.  Safe to call twice. }
    function Prepare_: Boolean;
    { Scores every sentence.  Returns the sentence count. }
    function Analyze_: Integer;
    { Re-colours the rows against a new neutral band; no re-analysis. }
    procedure SetBand_(const Value: Double);

    function Count_: Integer;
    function Row_(const Index: Integer): TSentRow;
    function SentenceText_(const Index: Integer): string;
    function HitsText_(const Index: Integer): string;
    function SampleText_: string;

    function NeutralBand_: Double;
    function TotalScore_: Double;
    function AvgScore_: Double;
    function PosCount_: Integer;
    function NegCount_: Integer;
    function NeutralCount_: Integer;
    function MixedCount_: Integer;
    function MaxIndex_: Integer;
    function MinIndex_: Integer;
    function Ms_: Integer;
    function Prepared_: Boolean;
    function ErrorText_: string;
    function WordCount_: Integer;
    function DictionaryPresent_: Boolean;

    function ExportCsv_: Boolean;
    function LastCsv_: string;
    function OutputDir_: string;
  end;

{ UTF-16 -> UTF-8 bytes, independent of the ambient code page. }
function U8_(const W: USystemString): string;
{ UTF-8 bytes -> UTF-16. }
function WU_(const S: string): USystemString;

implementation

{ A product review long enough to have a curve: praise, a complaint, a fix, a
  second complaint and a closing verdict.  Bundled on purpose - the demo must
  show the same shape on every machine, and a corpus line would change it. }
function SampleReview_: string;
begin
  Result :=
    '等了三天终于收到货，包装很结实，一点都没有磕碰。' +
    '打开之后第一眼觉得做工不错，边框很窄，屏幕颜色也正。' +
    '用了两天，整体体验相当满意，系统流畅，续航也够用。' +
    '但是充电口的做工让我失望，插拔几次就有点松。' +
    '客服的态度更让人生气，问了三次都说在处理，最后也没给方案。' +
    '后来我自己换了根线，问题倒是不明显了，算是凑合。' +
    '拍照效果超出预期，夜景噪点控制得住，色彩讨喜。' +
    '重量稍微偏重，单手拿着有点累，这点不太友好。' +
    '价格赶上活动，算是很划算，性价比可以。' +
    '总的来说，硬件值这个价，服务拖了后腿，我有点纠结要不要推荐。';
end;

function U8_(const W: USystemString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(W);
  tmp := '';
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

function WU_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

constructor TCurveCore.Create;
begin
  inherited Create;
  FOutputDir := ExtractFilePath(ParamStr(0));
  ForceDirectories(FOutputDir);
  FNeutralBand := C_NEUTRAL_BAND;
  FMaxIdx := -1;
  FMinIdx := -1;
end;

destructor TCurveCore.Destroy;
begin
  DisposeObject(FPipeline);
  inherited Destroy;
end;

procedure TCurveCore.EnsureObjects;
begin
  if FPipeline = nil then
      FPipeline := TNLP_Pipeline.Create;
end;

function TCurveCore.InitPipeline_: Boolean;
var
  Local: string;
begin
  EnsureObjects;
  Local := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'nlp_data';
  if DirectoryExists(Local + '\lexicon') then
      NLP_SetDataRoot_(Local);
  if not (FReady and FPipeline.Ready_) then
    begin
      FPipeline.Init_;
      FReady := FPipeline.Ready_;
    end;
  Result := FReady;
end;

{ Sentence split, on wide characters.  The punctuation below is three bytes wide
  in UTF-8, so a byte loop over the UTF-8 text (what the Delphi source could do
  with a UnicodeString) would never match a terminator here. }
procedure TCurveCore.Split_(const Text_: string);
var
  U, Buf: USystemString;
  I: Integer;
  Ch: USystemChar;

  procedure Flush;
  var
    S: USystemString;
  begin
    S := Trim(Buf);
    if Length(S) >= 4 then
      begin
        SetLength(FRows, Length(FRows) + 1);
        FRows[High(FRows)].Text_ := U8_(S);
      end;
    Buf := '';
  end;

begin
  SetLength(FRows, 0);
  Buf := '';
  U := WU_(Text_);
  for I := 1 to Length(U) do
    begin
      Ch := U[I];
      if (Ch = '。') or (Ch = '！') or (Ch = '？') or (Ch = '!') or (Ch = '?') or
         (Ch = '；') or (Ch = ';') or (Ch = #10) then
        begin
          Flush;
          Continue;
        end;
      Buf := Buf + Ch;
    end;
  Flush;
end;

{ The tokenizer reads the compiled dictionaries from GBK\ beside the exe; without
  them it does not fail, it segments differently (measured in 515: 21,606 index
  terms with the dictionaries, 19,460 without).  Presence is reported, not
  assumed. }
function TCurveCore.DictionaryPresent_: Boolean;
var
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'GBK';
  Result := FileExists(Dir + '\CharDict.BuildIn');
  if not Result then
    begin
      Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
        'nlp_data\GBK';
      Result := FileExists(Dir + '\CharDict.BuildIn');
    end;
end;

function TCurveCore.WordCount_: Integer;
begin
  if FPipeline = nil then
      Result := 0
  else
      Result := FPipeline.SentimentAnalyzer.WordCount_;
end;

function TCurveCore.Prepare_: Boolean;
begin
  Result := False;
  FError := '';
  if not InitPipeline_ then
    begin
      FError := 'lexicon not ready';
      Exit;
    end;
  if not DictionaryPresent_ then
      EvidenceNote('WARN GBK\CharDict.BuildIn not found beside the exe: ' +
        'the tokenizer falls back and the sentence scores will drift');
  if FPipeline.SentimentAnalyzer.WordCount_ = 0 then
    begin
      FError := 'sentiment word list is empty (lexicon\learned_sentiment.txt)';
      Exit;
    end;
  // The learned table scores a few function words; skip them.  NormalizeByHits
  // makes one clause of three weak hits comparable with one strong hit.
  FPipeline.SentimentAnalyzer.DropFunctionWords := True;
  FPipeline.SentimentAnalyzer.NormalizeByHits := True;
  Split_(SampleReview_);
  Result := Length(FRows) > 0;
  if not Result then
      FError := 'sample text produced no sentence';
end;

function TCurveCore.Analyze_: Integer;
var
  I, J, K: Integer;
  Detail: TListPascalString;
  Res: TNLP_SentimentResult;
  T0: TDateTime;
  Line_: string;
  W: string;
  V: Double;
  BestW, WorstW: string;
  BestAbs, WorstAbs: Double;
begin
  Result := 0;
  FError := '';
  if Length(FRows) = 0 then
      Prepare_;
  if Length(FRows) = 0 then
      Exit;

  Detail := TListPascalString.Create;
  T0 := Now;
  try
    FTotalScore := 0;
    FMaxIdx := -1;
    FMinIdx := -1;
    for I := 0 to High(FRows) do
      begin
        Detail.Clear;
        Res := FPipeline.SentimentAnalyzer.Analyze_(WU_(FRows[I].Text_), Detail);
        { Library fact, measured: NormalizeByHits is honoured by Score_() and
          Polarity_() only - Analyze_() always returns the raw sum of the word
          contributions (Z.NLP.Sentiment.pas:707-739).  A sentence with four
          weak hits would therefore outrank a sentence with one strong hit, and
          the +/-0.30 band would mean nothing.  Divide here, once, so the score
          is the average contribution per hit. }
        if Res.Hits > 0 then
            FRows[I].Score := Res.Score / Res.Hits
        else
            FRows[I].Score := 0;
        FRows[I].Hits := Res.Hits;
        FRows[I].Pos := Res.Positive;
        FRows[I].Neg := Res.Negative;
        FTotalScore := FTotalScore + FRows[I].Score;

        { The detail lines are "word<TAB>contribution"; keep the strongest of each
          sign so the sentence can be explained in one line. }
        BestAbs := 0;
        WorstAbs := 0;
        BestW := '';
        WorstW := '';
        for J := 0 to Detail.Count - 1 do
          begin
            Line_ := U8_(U_From_P(Detail[J]).Text);
            K := Pos(#9, Line_);
            if K <= 1 then
                Continue;
            W := Copy(Line_, 1, K - 1);
            V := StrToFloatDef(Copy(Line_, K + 1, MaxInt), 0);
            if V >= 0 then
              begin
                if V > BestAbs then
                  begin
                    BestAbs := V;
                    BestW := Format('%s(+%.2f)', [W, V]);
                  end;
              end
            else if -V > WorstAbs then
              begin
                WorstAbs := -V;
                WorstW := Format('%s(%.2f)', [W, V]);
              end;
          end;
        FRows[I].BestAbs := BestAbs;
        FRows[I].WorstAbs := WorstAbs;
        if (BestW <> '') or (WorstW <> '') then
            FRows[I].Words := Trim(BestW + ' ' + WorstW)
        else
            FRows[I].Words := '（无情感词命中）';
      end;

    FMaxIdx := 0;
    FMinIdx := 0;
    for I := 1 to High(FRows) do
      begin
        if FRows[I].Score > FRows[FMaxIdx].Score then
            FMaxIdx := I;
        if FRows[I].Score < FRows[FMinIdx].Score then
            FMinIdx := I;
      end;
  finally
    DisposeObject(Detail);
  end;

  FMs := MilliSecondsBetween(Now, T0);
  Classify_;
  Result := Length(FRows);
end;

procedure TCurveCore.Classify_;

  function Mixed_(const R: TSentRow): Boolean;
  var
    Hi_, Lo_: Double;
  begin
    Hi_ := Max(R.BestAbs, R.WorstAbs);
    Lo_ := Min(R.BestAbs, R.WorstAbs);
    { Both directions carry real weight: summing them would hide that the clause
      praises and complains at once.  0.6 keeps a strong complaint from being
      outvoted by three weak approvals. }
    Result := (Hi_ > 0) and (Lo_ >= 0.6 * Hi_);
  end;

var
  I: Integer;
begin
  FPos := 0;
  FNeg := 0;
  FNeutral := 0;
  FMixed := 0;
  for I := 0 to High(FRows) do
    begin
      if Abs(FRows[I].Score) <= FNeutralBand then
        begin
          FRows[I].Polarity := 0;
          Inc(FNeutral);
        end
      else if Mixed_(FRows[I]) then
        begin
          FRows[I].Polarity := 2;
          Inc(FMixed);
        end
      else if FRows[I].Score > 0 then
        begin
          FRows[I].Polarity := 1;
          Inc(FPos);
        end
      else
        begin
          FRows[I].Polarity := -1;
          Inc(FNeg);
        end;
    end;
end;

procedure TCurveCore.SetBand_(const Value: Double);
begin
  FNeutralBand := Value;
  if Length(FRows) > 0 then
      Classify_;
end;

function TCurveCore.Count_: Integer;
begin
  Result := Length(FRows);
end;

function TCurveCore.Row_(const Index: Integer): TSentRow;
begin
  if (Index < 0) or (Index > High(FRows)) then
      FillChar(Result, SizeOf(Result), 0)
  else
      Result := FRows[Index];
end;

function TCurveCore.SentenceText_(const Index: Integer): string;
begin
  Result := FRows[Index].Text_;
end;

function TCurveCore.HitsText_(const Index: Integer): string;
begin
  if (Index < 0) or (Index > High(FRows)) then
      Result := ''
  else
      Result := FRows[Index].Words;
end;

function TCurveCore.SampleText_: string;
begin
  Result := SampleReview_;
end;

function TCurveCore.NeutralBand_: Double;
begin
  Result := FNeutralBand;
end;

function TCurveCore.AvgScore_: Double;
begin
  if Length(FRows) = 0 then
      Result := 0
  else
      Result := FTotalScore / Length(FRows);
end;

function TCurveCore.TotalScore_: Double;
begin
  Result := FTotalScore;
end;

function TCurveCore.PosCount_: Integer;
begin
  Result := FPos;
end;

function TCurveCore.NegCount_: Integer;
begin
  Result := FNeg;
end;

function TCurveCore.NeutralCount_: Integer;
begin
  Result := FNeutral;
end;

function TCurveCore.MixedCount_: Integer;
begin
  Result := FMixed;
end;

function TCurveCore.MaxIndex_: Integer;
begin
  Result := FMaxIdx;
end;

function TCurveCore.MinIndex_: Integer;
begin
  Result := FMinIdx;
end;

function TCurveCore.Ms_: Integer;
begin
  Result := FMs;
end;

function TCurveCore.Prepared_: Boolean;
begin
  Result := Length(FRows) > 0;
end;

function TCurveCore.ErrorText_: string;
begin
  Result := FError;
end;

function PolarityText_(const P: Integer): string;
begin
  if P = 2 then
      Result := '混'
  else if P > 0 then
      Result := '正'
  else if P < 0 then
      Result := '负'
  else
      Result := '中';
end;

function TCurveCore.ExportCsv_: Boolean;
var
  L: TStringList;
  I: Integer;
  R: TSentRow;
begin
  Result := False;
  FLastCsv := IncludeTrailingPathDelimiter(FOutputDir) +
    ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_curve.csv';
  L := TStringList.Create;
  try
    L.Add('序号,句子,分值,命中数,正命中,负命中,判断,主要词');
    for I := 0 to High(FRows) do
      begin
        R := FRows[I];
        L.Add(Format('%d,"%s",%.3f,%d,%d,%d,%s,"%s"',
          [I + 1, StringReplace(R.Text_, '"', '""', [rfReplaceAll]),
           R.Score, R.Hits, R.Pos, R.Neg, PolarityText_(R.Polarity),
           R.Words]));
      end;
    L.Add(Format('"合计","",%.3f,%d,%d,%d,"%s","%s"',
      [FTotalScore, FPos + FNeg, FPos, FNeg, '',
       Format('总句=%d 正=%d 中=%d 负=%d 混=%d 均分=%.2f 中性带=%.2f',
         [Length(FRows), FPos, FNeutral, FNeg, FMixed, AvgScore_,
          FNeutralBand])]));
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    Result := True;
  finally
    L.Free;
  end;
end;

function TCurveCore.LastCsv_: string;
begin
  Result := FLastCsv;
end;

function TCurveCore.OutputDir_: string;
begin
  Result := FOutputDir;
end;

end.
