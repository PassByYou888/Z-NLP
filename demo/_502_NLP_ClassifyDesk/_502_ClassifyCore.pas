unit _502_ClassifyCore;

{
  Demo 502 - classify desk, the non visual half.

  Ported from S:\NLP_Demo\_502_NLP_ClassifyDesk\_502_ClassifyCore.pas.

  What it proves, in one window:
    * a naive Bayes classifier can be trained from the shipped review corpus,
    * a held out slice measures it instead of trusting a training score,
    * a live text box gets a label plus the per class log scores,
    * cosine similarity answers "are these two texts about the same thing".

  Why the train/test split lives here: the window must report an accuracy that
  no button press can fake, so the split, the training pass and the evaluation
  pass are plain functions and --selftest calls exactly the code the buttons do.

  Training data shape.  The library trains from "label<TAB>text" lines, and the
  data root ships unlabeled review files (clean_sentiment_pos.txt /
  clean_sentiment_neg.txt, one document per line).  This unit therefore
  assembles the labeled lines in memory: the file name decides the label, so no
  extra data file has to be generated or kept in sync.  Labels are ASCII
  ("positive" / "negative") so reports never depend on a code page.

  The unit holds no path literal: Z.NLP.Env resolves nlp_data from the running
  executable, which sits in ..\binary next to ..\binary\nlp_data.

  Port notes: the logic is unchanged; only Exit(value), the dotted RTL unit
  names and Trim became FPC spellings.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tables, Z.NLP.Corpus, Z.NLP.Pipeline, Z.NLP.Bayes, Z.NLP.Vector, Z.NLP.Env;

const
  { Class labels.  ASCII only, and they double as the visible strings. }
  CLASS_POS = 'positive';
  CLASS_NEG = 'negative';

type
  { Owns one pipeline plus the labeled split.  Every public call is safe to
    repeat, so a double click cannot train the same set twice. }
  TClassifyCore = class
  private
    FPipeline: TNLP_Pipeline;
    FCorpus: TNLP_Corpus;
    FTrain: TListPascalString;
    FTest: TListPascalString;
    FTrainPerClass: Integer;
    FTestPerClass: Integer;
    FReady: Boolean;
    FTrained: Boolean;
    FAccuracy: Double;
    FSourcePos: string;
    FSourceNeg: string;
    procedure EnsureObjects;
    function GetTrainCount: Integer;
    function GetTestCount: Integer;
    { Appends "label<TAB>text" lines taken from Rel, from index Skip to
      Skip+Take-1.  Returns how many were appended. }
    function AppendLabeled(const Rel, Label_: string; const Skip, Take: Integer;
      const Dest: TListPascalString): Integer;
    { Index of the first line in List whose label is Label_ ('' = any label).
      -1 when nothing matches; used to seed the input boxes with real text. }
    function FirstLine_(const List: TListPascalString; const Label_: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the tables.  True when segmentation works; Report is one line. }
    function InitPipeline(out Report: string): Boolean;

    { Builds FTrain / FTest from the two review files: the head of each file
      trains, the tail is held out.  Returns the number of training lines. }
    function BuildLabeledSet(out Report: string): Integer;

    { Trains on FTrain.  Returns the trained document count. }
    function Train(out Report: string): Integer;

    { Classifies every held out line; returns accuracy in 0..1. }
    function Evaluate(out Report: string): Double;

    { Labels one live text.  Detail is "positive=-12.3456  negative=-45.6789",
      ordered by log score. }
    function Classify(const Text: string; out Label_, Detail: string): Boolean;

    function Similarity(const A, B: string; out Detail: string): Double;

    { A real document, so the demo opens on data rather than a placeholder.
      Kind 0 = first training positive, 1 = first held out,
      2 = first training negative. }
    function SampleText(const Kind: Integer): string;
    function SampleLabel(const Kind: Integer): string;
    function DataInfo: string;

    property Trained: Boolean read FTrained;
    property Accuracy: Double read FAccuracy;
    property TrainCount: Integer read GetTrainCount;
    property TestCount: Integer read GetTestCount;
    property TrainPerClass: Integer read FTrainPerClass;
    property TestPerClass: Integer read FTestPerClass;
    property SourcePos: string read FSourcePos;
    property SourceNeg: string read FSourceNeg;
    property Pipeline: TNLP_Pipeline read FPipeline;
  end;

{ UTF-8 byte string -> display string, byte exact so no CP936 round trip. }
function Display_(const S: TPascalString): string;
{ "label<TAB>text" split.  False when the line has no usable tab. }
function SplitLabeled_(const Line_: TPascalString; out Label_, Text_: TPascalString): Boolean;
{ Text half of List[Index]; a line without a label is returned whole. }
function LineText_(const List: TListPascalString; const Index: Integer): string;

implementation

function Display_(const S: TPascalString): string;
begin
  Result := U_From_P(S).Text;
end;

function SplitLabeled_(const Line_: TPascalString; out Label_, Text_: TPascalString): Boolean;
var
  P: Integer;
begin
  Label_ := '';
  Text_ := '';
  P := Pos(#9, Line_.Text);
  { A line without a tab, or with an empty half, is not a training record. }
  if P <= 1 then
    begin
      Result := False;
      Exit;
    end;
  Label_ := Line_.Copy(1, P - 1);
  Text_ := Line_.Copy(P + 1, Line_.Len - P);
  Result := (Label_.Len > 0) and (Text_.Len > 0);
end;

function LineText_(const List: TListPascalString; const Index: Integer): string;
var
  Line_, Label_, Text_: TPascalString;
begin
  Result := '';
  if (List = nil) or (Index < 0) or (Index >= List.Count) then
      Exit;
  Line_ := List[Index];
  if SplitLabeled_(Line_, Label_, Text_) then
      Result := Display_(Text_)
  else
      Result := Display_(Line_);
end;

function TClassifyCore.FirstLine_(const List: TListPascalString;
  const Label_: string): Integer;
var
  I: Integer;
  L, T: TPascalString;
  Want: TPascalString;
begin
  Result := -1;
  if List = nil then
      Exit;
  Want := Label_;
  for I := 0 to List.Count - 1 do
    begin
      { A line whose label half is empty cannot match a named class, but it can
        still satisfy the "any label" request. }
      if not SplitLabeled_(List[I], L, T) then
        begin
          if (Want.Len = 0) and (List[I].Len > 0) then
              Exit(I);
          Continue;
        end;
      if (Want.Len = 0) or (L.Text = Want.Text) then
          Exit(I);
    end;
end;

constructor TClassifyCore.Create;
begin
  inherited Create;
  { A modest split: enough documents for a stable model, small enough that a
    fresh start trains and evaluates inside the self-test budget. }
  FTrainPerClass := 600;
  FTestPerClass := 200;
  EnsureObjects;
end;

procedure TClassifyCore.EnsureObjects;
begin
  if FPipeline = nil then
      FPipeline := TNLP_Pipeline.Create;
  if FCorpus = nil then
      FCorpus := TNLP_Corpus.Create;
  if FTrain = nil then
      FTrain := TListPascalString.Create;
  if FTest = nil then
      FTest := TListPascalString.Create;
end;

destructor TClassifyCore.Destroy;
begin
  DisposeObject([FTest, FTrain, FCorpus, FPipeline]);
  inherited Destroy;
end;

function TClassifyCore.InitPipeline(out Report: string): Boolean;
begin
  EnsureObjects;
  if not (FReady and FPipeline.Ready_) then
    begin
      { Init_ is the one library call with no visible progress, so its failure
        is logged with the partial Load counters: they say which table was being
        read when it raised.  On success one summary line is enough. }
      try
        FPipeline.Init_;
        EvidenceNote(Format('init.done stop=%d freq=%d domain=%d idf=%d sent=%d',
          [FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
           FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms,
           FPipeline.Load.SentimentWords]));
      except
        on E: Exception do
          begin
            EvidenceNote(Format('init.EX %s: %s partial stop=%d freq=%d domain=%d idf=%d sent=%d',
              [E.ClassName, E.Message, FPipeline.Load.StopWords,
               FPipeline.Load.Frequencies, FPipeline.Load.DomainTags,
               FPipeline.Load.IdfTerms, FPipeline.Load.SentimentWords]));
            raise;
          end;
      end;
      FReady := FPipeline.Ready_;
    end;
  Report := DataInfo;
  Result := FReady;
end;

function TClassifyCore.DataInfo: string;
var
  Count: Integer;
begin
  Count := 0;
  if FPipeline.Load.StopWords > 0 then
      Inc(Count);
  if FPipeline.Load.Frequencies > 0 then
      Inc(Count);
  if FPipeline.Load.DomainTags > 0 then
      Inc(Count);
  if FPipeline.Load.IdfTerms > 0 then
      Inc(Count);
  if FPipeline.Load.SentimentWords > 0 then
      Inc(Count);
  Result := Format('resources=%d stop=%d freq=%d domain=%d idf=%d ready=%s data=%s',
    [Count, FPipeline.Load.StopWords, FPipeline.Load.Frequencies,
     FPipeline.Load.DomainTags, FPipeline.Load.IdfTerms,
     BoolToStr(FPipeline.Ready_, True), NLP_DataRoot_.Text]);
end;

function TClassifyCore.AppendLabeled(const Rel, Label_: string;
  const Skip, Take: Integer; const Dest: TListPascalString): Integer;
var
  Path: string;
  Lines: TListPascalString;
  I: Integer;
  Line_: TPascalString;
  L, T: TPascalString;
  Prefix: TPascalString;
begin
  Result := 0;
  Path := NLP_DataPath_(Rel);
  if not FileExists(Path) then
      Exit;
  Lines := TListPascalString.Create;
  try
    { LoadLines_ appends, and this list is local, so one load per call is exact. }
    FCorpus.LoadLines_(Path, Lines);
    Prefix := Label_ + #9;
    for I := Skip to Skip + Take - 1 do
      begin
        if I >= Lines.Count then
            Break;
        Line_ := Lines[I];
        { The shipped review files carry no label and no tab; a line that does
          becomes a record here, which keeps the loop honest if a future file
          already holds tabs. }
        if not SplitLabeled_(Line_, L, T) then
          begin
            T := Line_;
            if T.Len = 0 then
                Continue;
          end;
        { Building the record as one Pascal string keeps the UTF-8 bytes intact. }
        Dest.Add(Prefix + T);
        Inc(Result);
      end;
  finally
    DisposeObject(Lines);
  end;
end;

function TClassifyCore.BuildLabeledSet(out Report: string): Integer;
var
  PosTrain, NegTrain, PosTest, NegTest: Integer;
begin
  EnsureObjects;
  FTrain.Clear;
  FTest.Clear;
  FTrained := False;
  FAccuracy := 0;

  FSourcePos := NLP_DataPath_('corpus\clean_sentiment_pos.txt');
  FSourceNeg := NLP_DataPath_('corpus\clean_sentiment_neg.txt');

  { Head of each file trains.  Same slice size for both classes keeps the prior
    balanced, so the accuracy is not inflated by one class being more frequent. }
  PosTrain := AppendLabeled('corpus\clean_sentiment_pos.txt', CLASS_POS, 0, FTrainPerClass, FTrain);
  NegTrain := AppendLabeled('corpus\clean_sentiment_neg.txt', CLASS_NEG, 0, FTrainPerClass, FTrain);

  { The tail of each class is held out.  When a file is shorter than the split
    the degenerate case still reports honest counts instead of quietly training
    on the test half. }
  PosTest := AppendLabeled('corpus\clean_sentiment_pos.txt', CLASS_POS,
    FTrainPerClass, FTestPerClass, FTest);
  NegTest := AppendLabeled('corpus\clean_sentiment_neg.txt', CLASS_NEG,
    FTrainPerClass, FTestPerClass, FTest);

  Result := FTrain.Count;
  Report := Format('train=%d train_pos=%d train_neg=%d test=%d test_pos=%d test_neg=%d files=%s+%s data=%s',
    [FTrain.Count, PosTrain, NegTrain, FTest.Count, PosTest, NegTest,
     ExtractFileName(FSourcePos), ExtractFileName(FSourceNeg), NLP_DataRoot_.Text]);
end;

function TClassifyCore.Train(out Report: string): Integer;
var
  Plain: TListPascalString;
  I: Integer;
  L, T: TPascalString;
  FitDocs: Integer;
begin
  EnsureObjects;
  if not FReady then
      InitPipeline(Report);
  if FTrain.Count = 0 then
    begin
      Report := 'no training lines, build the labeled set first';
      Result := 0;
      Exit;
    end;

  { Refit the local IDF from the unlabeled text of the training split, and only
    then train the classifier.  Two reasons:
      * without a local table Transform_ drops every term the shipped
        idf_all.txt does not know, and two reviews end up with a handful of
        weighted terms whose cosine is 0 - true, but a useless similarity;
      * TNLP_TFIDF.Clear_ exists so this reset makes every Train press refit the
        current split exactly once instead of appending to the same table. }
  FPipeline.IdF.Clear_;
  Plain := TListPascalString.Create;
  try
    for I := 0 to FTrain.Count - 1 do
      begin
        if SplitLabeled_(FTrain[I], L, T) then
            Plain.Add(T);
      end;
    FitDocs := FPipeline.FitLines_(Plain);
  finally
    DisposeObject(Plain);
  end;

  { TrainLines_ adds every line and then trains once; calling it twice on the
    same core would double count, so Clear_ runs first to keep the model a
    function of the current split only. }
  FPipeline.Bayes.Clear_;
  Result := FPipeline.TrainLines_(FTrain);
  FTrained := FPipeline.Bayes.Fitted_;
  Report := Format('trained=%d docs_in_model=%d classes=%d vocab=%d idf_docs=%d idf_terms=%d fitted=%s',
    [Result, FPipeline.Bayes.DocumentCount_, FPipeline.Bayes.ClassCount_,
     FPipeline.Bayes.VocabularyCount_, FitDocs, FPipeline.IdF.VocabularyCount_,
     BoolToStr(FTrained, True)]);
end;

function TClassifyCore.Evaluate(out Report: string): Double;
var
  I, Correct, Total, PosTotal, PosHit, NegTotal, NegHit: Integer;
  Label_, Text_: TPascalString;
  Pred: TUPascalString;
begin
  Result := 0;
  FAccuracy := 0;
  if not FTrained then
    begin
      Report := 'model not trained, press Train first';
      Exit;
    end;
  if FTest.Count = 0 then
    begin
      Report := 'no held out lines, nothing to measure';
      Exit;
    end;

  Correct := 0;
  Total := 0;
  PosTotal := 0;
  PosHit := 0;
  NegTotal := 0;
  NegHit := 0;
  for I := 0 to FTest.Count - 1 do
    begin
      if not SplitLabeled_(FTest[I], Label_, Text_) then
          Continue;
      Pred := FPipeline.Classify_(U_From_P(Text_), nil);
      if Pred.Len = 0 then
          Continue;
      Inc(Total);
      if Label_.Text = CLASS_POS then
          Inc(PosTotal)
      else
          Inc(NegTotal);
      if Pred.Text = Label_.Text then
        begin
          Inc(Correct);
          if Label_.Text = CLASS_POS then
              Inc(PosHit)
          else
              Inc(NegHit);
        end;
    end;

  if Total > 0 then
      Result := Correct / Total;
  FAccuracy := Result;
  Report := Format('accuracy=%.4f correct=%d total=%d pos_hit=%d pos_total=%d neg_hit=%d neg_total=%d',
    [Result, Correct, Total, PosHit, PosTotal, NegHit, NegTotal]);
end;

function TClassifyCore.Classify(const Text: string; out Label_,
  Detail: string): Boolean;
var
  Scores: TNLP_WeightMap;
  Names: TListPascalString;
  Vals: TNLP_DoubleArray;
  N, I: Integer;
  S: string;
  Pred: TUPascalString;
begin
  Label_ := '';
  Detail := '';
  if not FTrained then
    begin
      Detail := 'model not trained';
      Result := False;
      Exit;
    end;
  if Trim(Text) = '' then
    begin
      Detail := 'empty text';
      Result := False;
      Exit;
    end;

  Scores := TNLP_WeightMap.Create(NLP_HASH_DOC);
  Names := TListPascalString.Create;
  try
    { The live text arrives as a SystemString; TUPascalString has an implicit
      constructor from it that encodes to UTF-8, which the tokenizer expects. }
    Pred := FPipeline.Classify_(Text, Scores);
    { The predicted label is ASCII by construction, so its byte view is the
      string we want. }
    Label_ := Pred.Text;
    { Log scores are negative and the winner is the largest, so the shared Top_
      ordering already puts the predicted class first.  The count comes from the
      model, which is where the number of classes is a fact. }
    N := Scores.Top_(FPipeline.Bayes.ClassCount_, Names, Vals);
    S := '';
    for I := 0 to N - 1 do
      begin
        if I > 0 then
            S := S + '  ';
        S := S + Format('%s=%.4f', [Display_(Names[I]), Vals[I]]);
      end;
    Detail := S;
    Result := Label_ <> '';
  finally
    DisposeObject([Names, Scores]);
  end;
end;

function TClassifyCore.Similarity(const A, B: string; out Detail: string): Double;
var
  Va, Vb: TNLP_Vector;
begin
  Result := 0;
  Detail := 'cosine=0.000000 terms_left=0 terms_right=0';
  if (Trim(A) = '') or (Trim(B) = '') then
      Exit;
  { Term counts are reported next to the cosine on purpose.  Transform_ drops
    every token whose IDF is unknown, so a zero cosine with zero terms on one
    side means "no weighted vocabulary", while a zero cosine with healthy term
    counts would mean a real vector bug. }
  Va := TNLP_Vector.Create;
  Vb := TNLP_Vector.Create;
  try
    FPipeline.IdF.Transform_(A, Va);
    FPipeline.IdF.Transform_(B, Vb);
    Result := Va.Cosine_(Vb);
    Detail := Format('cosine=%.6f terms_left=%d terms_right=%d',
      [Result, Va.TermCount_, Vb.TermCount_]);
  finally
    DisposeObject([Va, Vb]);
  end;
end;

function TClassifyCore.SampleText(const Kind: Integer): string;
begin
  case Kind of
    1: Result := LineText_(FTest, FirstLine_(FTest, ''));
    2: Result := LineText_(FTrain, FirstLine_(FTrain, CLASS_NEG));
  else
    Result := LineText_(FTrain, FirstLine_(FTrain, CLASS_POS));
  end;
end;

function TClassifyCore.SampleLabel(const Kind: Integer): string;
var
  List: TListPascalString;
  Index: Integer;
  L, T: TPascalString;
begin
  Result := '';
  if Kind = 1 then
      List := FTest
  else
      List := FTrain;
  if Kind = 2 then
      Index := FirstLine_(List, CLASS_NEG)
  else
      Index := FirstLine_(List, '');
  if (List = nil) or (Index < 0) then
      Exit;
  if SplitLabeled_(List[Index], L, T) then
      Result := Display_(L);
end;

function TClassifyCore.GetTrainCount: Integer;
begin
  if FTrain = nil then
      Result := 0
  else
      Result := FTrain.Count;
end;

function TClassifyCore.GetTestCount: Integer;
begin
  if FTest = nil then
      Result := 0
  else
      Result := FTest.Count;
end;

end.
