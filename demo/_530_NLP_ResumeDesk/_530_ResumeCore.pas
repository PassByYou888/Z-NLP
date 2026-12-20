{
  Demo 530 - resume to JD matching, scoring core (Lazarus/FPC port).

  Hiring teams already have one JD and a pile of resumes; the expensive part is
  not reading one resume, it is comparing twelve of them against the same JD
  without losing the reason.  This core turns each comparison into five numbers
  that add up to a hundred:

    semantic 15  TF-IDF cosine between JD text and resume text
    must     45  share of the mandatory terms the resume can prove
    plus     10  share of the nice-to-have terms it can prove
    years    20  years against the requirement, capped at 1.0
    degree   10  degree against the requirement

  Every number the form shows comes from FMatches, filled once by Run_; nothing
  is recomputed in a second place, so the table, the KPI strip, the bars and the
  CSV can never disagree.

  Port notes
  ----------
  * The delimiter walk is byte safe: full width separators (，、；) are mapped to
    ASCII first, then split on single bytes.  Walking `for Ch in S` and comparing
    Ch to a 3-byte literal never matches under UTF-8 (demo 506 lost a whole
    check that way).
  * Term matching runs on lowercase ASCII, which is what LowerCase actually
    transforms; the Chinese part is untouched either way.
  * Negative context is measured in characters around the hit, so a window can
    never start or end inside a glyph.
}

unit _530_ResumeCore;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Pipeline, Z.NLP.Vector,
  Z.NLP.Env;

const
  RESUME_LIMIT = 200;
  MATCH_COSINE_WEIGHT = 15.0;
  MATCH_MUST_WEIGHT = 45.0;
  MATCH_PLUS_WEIGHT = 10.0;
  MATCH_YEARS_WEIGHT = 20.0;
  MATCH_EDU_WEIGHT = 10.0;
  MATCH_RECOMMEND = 78.0;
  MATCH_MAYBE = 65.0;

type
  TResumeRec = record
    Name: string;
    Years: Integer;
    Degree: string;
    Skills: string;
    Exp: string;
    FullText: string;
  end;
  TResumeArray = array of TResumeRec;

  TMatchRec = record
    ResumeIdx: Integer;
    Score: Double;
    Cosine: Double;
    MustRatio: Double;
    PlusRatio: Double;
    YearsScore: Double;
    EduScore: Double;
    MustHit: Integer;
    MustTotal: Integer;
    PlusHit: Integer;
    PlusTotal: Integer;
    Decision: string;
    MatchedMust: string;
    MissingMust: string;
    MatchedPlus: string;
  end;
  TMatchArray = array of TMatchRec;

  TStrArray = array of string;

  TDeskKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TDeskColumn = record
    Title: string;
    Width: Single;
  end;

  TDeskBarItem = record
    Label_: string;
    Detail: string;
    Value: Double;
    MaxValue: Double;
  end;

  TResumeDesk = class
  private
    FPipeline: TNLP_Pipeline;
    FPrepared: Boolean;
    FTf: TNLP_TFIDF;
    FResumes: TResumeArray;
    FMatches: TMatchArray;
    FMust: TStrArray;
    FPlus: TStrArray;
    FJdText: string;
    FJdTitle: string;
    FDept: string;
    FReqDegree: string;
    FReqYears: Integer;
    FDuty: string;
    FReady: Boolean;
    FError: string;
    FSourcePath: string;
    FJdPath: string;
    FSourceName: string;
    FAvgMust: Double;
    FRecCount: Integer;
    FFullMustCount: Integer;
    FGapCount: Integer;
    FMaxScore: Double;
    procedure SplitList_(const S: string; var A: TStrArray);
    procedure AddTerm_(var A: TStrArray; const Term_: string);
    function ParseJdFile_(const FileName: string; out Err: string): Boolean;
    function ParseResumeLine_(const Line: string; out R: TResumeRec): Boolean;
    function LoadResumes_(const FileName: string; out Err: string): Integer;
    function HasTerm_(const R: TResumeRec; const Term_: string): Boolean;
    function Cover_(const Terms: TStrArray; const R: TResumeRec;
      out Hit, Total: Integer; out Matched, Missing: string): Double;
    function DegreeScore_(const Degree: string): Double;
    function DecisionOf_(const Score: Double): string;
    procedure BuildAndScore;
    procedure SortMatches;
    { Declared here, before the properties that read them: FPC resolves property
      accessors at the point of declaration, unlike Delphi. }
    function GetMustCount_: Integer;
    function GetPlusCount_: Integer;
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the lexicon once.  A window is already on the screen when the form calls
      this, so the eighteen second read happens where the user can see progress
      instead of before the first paint. }
    procedure Prepare_;

    function Title: string;
    function Headline: string;
    function InputSample: string;

    procedure LoadDefault;
    function LoadResumesFile(const FileName: string): Boolean;
    procedure ProcessInput(const Text: string);
    procedure Run_;

    function KpiCount: Integer;
    function Kpi(const Index: Integer): TDeskKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TDeskColumn;
    function RowCount: Integer;
    function Cell(const Row, Col: Integer): string;
    function Detail(const Row: Integer): string;
    function BarCount: Integer;
    function Bar(const Index: Integer): TDeskBarItem;
    { Row index of a candidate by name, -1 when absent.  The self test uses it to
      point at one specific person instead of trusting an ordering. }
    function RowOfName(const Name: string): Integer;

    function ExportCsv(const FileName: string; out Message_: string): Boolean;

    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSourceName;
    property SourcePath_: string read FSourcePath;
    property JdPath_: string read FJdPath;
    property Recommend_: Integer read FRecCount;
    property FullMust_: Integer read FFullMustCount;
    property Gap_: Integer read FGapCount;
    property MaxScore_: Double read FMaxScore;
    property AvgMust_: Double read FAvgMust;
    property JdTitle_: string read FJdTitle;
    property ReqYears_: Integer read FReqYears;
    property ReqDegree_: string read FReqDegree;
    property MustTerms: Integer read GetMustCount_;
    property PlusTerms: Integer read GetPlusCount_;
  end;

{ Character count of a UTF-8 string. }
function CharCount_(const S: string): Integer;
{ Lowercased JD / resume text as UTF-16, the form the tokenizer wants. }
function WideOf_(const S: string): USystemString;
{ Folder of the running exe, with a trailing delimiter. }
function ExeFolderOf_: string;
{ File that travels next to the exe, named <exe base>_<Suffix>. }
function SideFile_(const Suffix: string): string;

var
  { Stage marker for the .lpr exception handler. }
  GStage: string = '';

implementation

const
  { The JD and the resume set are the demo's own data, so they travel next to the
    exe under the exe's name.  The shared corpus is only a fallback for a build
    run straight out of the repository. }
  JD_SUFFIX = 'jd.txt';
  RESUME_SUFFIX = 'resumes.txt';

function CharLenAt_(const S: string; const P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

function CharCount_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      Inc(I, CharLenAt_(S, I));
      Inc(Result);
    end;
end;

function WideOf_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

function ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_' + Suffix;
end;

{ Moves backward to the first byte of the character before P. }
function CharStart_(const S: string; const P: Integer): Integer;
begin
  Result := P;
  if Result < 1 then
      Result := 1;
  while (Result > 1) and ((Ord(S[Result]) and $C0) = $80) do
      Dec(Result);
end;

procedure TResumeDesk.Prepare_;
begin
  if FPrepared then
      Exit;
  FPrepared := True;
  GStage := 'pipeline init';
  FPipeline.Init_;
  GStage := '';
end;

constructor TResumeDesk.Create;
var
  Local: string;
begin
  inherited Create;
  GStage := 'pipeline';
  FPipeline := TNLP_Pipeline.Create;
  { The lexicon lives next to the exe in a normal run; without it the tokenizer
    still splits on character class, just with no idf table behind it. }
  Local := ExeFolderOf_ + 'nlp_data';
  GStage := 'pipeline data root';
  if DirectoryExists(Local + PathDelim + 'lexicon') then
      NLP_SetDataRoot_(Local);
  { Init_ is deferred to Prepare_ on purpose: reading the 30 MB lexicon takes about
    eighteen seconds, and holding it in the constructor kept the window off the screen
    for that whole time, which reads as a demo that never starts. }
  GStage := 'tfidf';
  FTf := TNLP_TFIDF.Create;
  FReqYears := 0;
  FReady := False;
  GStage := '';
end;

destructor TResumeDesk.Destroy;
begin
  DisposeObject(FTf);
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TResumeDesk.Title: string;
begin
  Result := '招聘匹配台';
end;

function TResumeDesk.Headline: string;
begin
  Result := '同一份 JD 对比十二份简历：语义相似、必备覆盖、加分覆盖、年限、学历五项拆开算';
end;

function TResumeDesk.InputSample: string;
begin
  Result := 'Java, MySQL, Redis';
end;

{ Full width separators are mapped to ASCII before the split: comparing a single
  byte to '，' never matches, and the resulting one giant term would silently
  collapse the must list to a single entry. }
procedure TResumeDesk.SplitList_(const S: string; var A: TStrArray);
var
  T: string;
  I, Start: Integer;
  Ch: Char;
begin
  SetLength(A, 0);
  T := StringReplace(S, '，', ',', [rfReplaceAll]);
  T := StringReplace(T, '、', ',', [rfReplaceAll]);
  T := StringReplace(T, '；', ';', [rfReplaceAll]);
  T := StringReplace(T, #$EF#$BC#$8C, ',', [rfReplaceAll]);   // full width comma bytes, if doubled
  Start := 1;
  for I := 1 to Length(T) do
    begin
      Ch := T[I];
      if (Ch = '/') or (Ch = ',') or (Ch = ';') then
        begin
          AddTerm_(A, Copy(T, Start, I - Start));
          Start := I + 1;
        end;
    end;
  AddTerm_(A, Copy(T, Start, MaxInt));
end;

procedure TResumeDesk.AddTerm_(var A: TStrArray; const Term_: string);
var
  I: Integer;
  T: string;
begin
  T := Trim(Term_);
  if T = '' then
      Exit;
  for I := 0 to Length(A) - 1 do
    if Length(A[I]) = Length(T) then
      begin
        { Byte equality, not AnsiCompareText: the case-insensitive compare aborts
          on CJK terms on this FPC build (measured in demo 528). }
        if A[I] = T then
            Exit;
      end;
  SetLength(A, Length(A) + 1);
  A[Length(A) - 1] := T;
end;

function TResumeDesk.ParseJdFile_(const FileName: string; out Err: string): Boolean;
var
  L: TStringList;
  I, P: Integer;
  Line_, Key_, Value_: string;
  MustText, PlusText: string;
begin
  Result := False;
  Err := '';
  if not FileExists(FileName) then
    begin
      Err := 'missing JD file: ' + ExtractFileName(FileName);
      Exit;
    end;
  FJdTitle := '';
  FDept := '';
  FReqDegree := '';
  FReqYears := 0;
  FDuty := '';
  MustText := '';
  PlusText := '';
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    FJdText := L.Text;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        P := Pos(':', Line_);
        if P = 0 then
            P := Pos('：', Line_);
        if P = 0 then
            Continue;
        Key_ := Trim(Copy(Line_, 1, P - 1));
        Value_ := Trim(Copy(Line_, P + 1, MaxInt));
        if Key_ = '岗位' then
            FJdTitle := Value_
        else if Key_ = '部门' then
            FDept := Value_
        else if Key_ = '年限' then
            FReqYears := StrToIntDef(Value_, 0)
        else if Key_ = '学历' then
            FReqDegree := Value_
        else if Key_ = '必备' then
            MustText := Value_
        else if Key_ = '加分' then
            PlusText := Value_
        else if Key_ = '职责' then
            FDuty := Value_;
      end;
  finally
    L.Free;
  end;
  SplitList_(MustText, FMust);
  SplitList_(PlusText, FPlus);
  if FJdTitle = '' then
      FJdTitle := '未命名岗位';
  Result := True;
end;

function TResumeDesk.ParseResumeLine_(const Line: string; out R: TResumeRec): Boolean;
var
  A: TStrArray;
  I, Start: Integer;
begin
  Result := False;
  R := Default(TResumeRec);
  if Pos('|', Line) = 0 then
      Exit;
  SetLength(A, 0);
  Start := 1;
  for I := 1 to Length(Line) do
    if Line[I] = '|' then
      begin
        SetLength(A, Length(A) + 1);
        A[Length(A) - 1] := Trim(Copy(Line, Start, I - Start));
        Start := I + 1;
      end;
  SetLength(A, Length(A) + 1);
  A[Length(A) - 1] := Trim(Copy(Line, Start, MaxInt));
  if Length(A) < 5 then
      Exit;
  R.Name := A[0];
  if R.Name = '' then
      Exit;
  R.Years := StrToIntDef(A[1], 0);
  R.Degree := A[2];
  R.Skills := A[3];
  R.Exp := A[4];
  R.FullText := R.Name + ' ' + IntToStr(R.Years) + '年 ' + R.Degree +
    ' 技能 ' + R.Skills + ' 经历 ' + R.Exp;
  Result := True;
end;

function TResumeDesk.LoadResumes_(const FileName: string; out Err: string): Integer;
var
  L: TStringList;
  I: Integer;
  R: TResumeRec;
begin
  Result := 0;
  Err := '';
  SetLength(FResumes, 0);
  if not FileExists(FileName) then
    begin
      Err := 'missing resume file: ' + ExtractFileName(FileName);
      Exit;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    for I := 0 to L.Count - 1 do
      begin
        if Length(FResumes) >= RESUME_LIMIT then
            Break;
        if Trim(L[I]) = '' then
            Continue;
        if ParseResumeLine_(L[I], R) then
          begin
            SetLength(FResumes, Length(FResumes) + 1);
            FResumes[Length(FResumes) - 1] := R;
          end;
      end;
  finally
    L.Free;
  end;
  FSourceName := ExtractFileName(FileName);
  Result := Length(FResumes);
  if Result = 0 then
      Err := 'no resume lines parsed (expected name|years|degree|skills|experience)';
end;

function TResumeDesk.LoadResumesFile(const FileName: string): Boolean;
var
  Err: string;
begin
  Result := False;
  if LoadResumes_(FileName, Err) = 0 then
    begin
      FError := Err;
      FReady := False;
      Exit;
    end;
  FSourcePath := FileName;
  FError := '';
  FReady := True;
  Result := True;
end;

procedure TResumeDesk.LoadDefault;
var
  Err: string;
  LocalJd, LocalRes: string;
  Shared: string;
begin
  GStage := 'load default';
  FReady := False;
  FError := '';
  LocalJd := SideFile_(JD_SUFFIX);
  LocalRes := SideFile_(RESUME_SUFFIX);
  { Fallback for a run from the repository, where the two data files live in the
    shared corpus instead of next to the exe. }
  if not (FileExists(LocalJd) and FileExists(LocalRes)) then
    begin
      Shared := NLP_DataRoot_.Text;
      if Shared <> '' then
        begin
          if not FileExists(LocalJd) then
              LocalJd := IncludeTrailingPathDelimiter(Shared) + 'corpus' +
                PathDelim + 'resume_demo' + PathDelim + JD_SUFFIX;
          if not FileExists(LocalRes) then
              LocalRes := IncludeTrailingPathDelimiter(Shared) + 'corpus' +
                PathDelim + 'resume_demo' + PathDelim + RESUME_SUFFIX;
        end;
    end;
  FJdPath := LocalJd;
  FSourcePath := LocalRes;
  if not ParseJdFile_(FJdPath, Err) then
    begin
      FError := Err;
      Exit;
    end;
  if LoadResumes_(FSourcePath, Err) = 0 then
    begin
      FError := Err;
      Exit;
    end;
  FReady := True;
  GStage := '';
end;

procedure TResumeDesk.ProcessInput(const Text: string);
var
  NewMust: TStrArray;
begin
  SplitList_(Text, NewMust);
  if Length(NewMust) = 0 then
      Exit;
  FMust := NewMust;
  Run_;
end;

{ A term mentioned only to say it is missing must not count as a hit, so the
  sentence around the hit is scanned for negation.  The window is deliberately
  narrow: six characters each side, measured in characters so it never starts
  inside a glyph. }
function TResumeDesk.HasTerm_(const R: TResumeRec; const Term_: string): Boolean;
var
  Skills, Exp_, Needle, Ctx: string;
  P, S0, E0, N: Integer;
begin
  Needle := LowerCase(Trim(Term_));
  if Needle = '' then
      Exit(False);
  Skills := LowerCase(R.Skills);
  if Pos(Needle, Skills) > 0 then
      Exit(True);
  Exp_ := LowerCase(R.Exp);
  P := Pos(Needle, Exp_);
  if P = 0 then
      Exit(False);
  { six characters left of the hit }
  S0 := CharStart_(Exp_, P);
  N := 0;
  while (S0 > 1) and (N < 6) do
    begin
      S0 := CharStart_(Exp_, S0 - 1);
      Inc(N);
    end;
  { and the hit plus six characters right of it }
  E0 := P;
  N := 0;
  while (E0 <= Length(Exp_)) and (N < CharCount_(Needle) + 6) do
    begin
      Inc(E0, CharLenAt_(Exp_, E0));
      Inc(N);
    end;
  if E0 > Length(Exp_) + 1 then
      E0 := Length(Exp_) + 1;
  Ctx := Copy(Exp_, S0, E0 - S0);
  Result := (Pos('未', Ctx) = 0) and (Pos('没有', Ctx) = 0) and
    (Pos('无', Ctx) = 0) and (Pos('不', Ctx) = 0) and
    (Pos('缺', Ctx) = 0) and (Pos('一般', Ctx) = 0) and
    (Pos('有限', Ctx) = 0) and (Pos('只读', Ctx) = 0) and
    (Pos('只到', Ctx) = 0);
end;

function JoinArray_(const A: TStrArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(A) - 1 do
    begin
      if I > 0 then
          Result := Result + '、';
      Result := Result + A[I];
    end;
end;

function TResumeDesk.Cover_(const Terms: TStrArray; const R: TResumeRec;
  out Hit, Total: Integer; out Matched, Missing: string): Double;
var
  I: Integer;
  M, X: TStrArray;
begin
  Hit := 0;
  Total := Length(Terms);
  SetLength(M, 0);
  SetLength(X, 0);
  for I := 0 to Total - 1 do
    begin
      if HasTerm_(R, Terms[I]) then
        begin
          Inc(Hit);
          SetLength(M, Length(M) + 1);
          M[Length(M) - 1] := Terms[I];
        end
      else
        begin
          SetLength(X, Length(X) + 1);
          X[Length(X) - 1] := Terms[I];
        end;
    end;
  Matched := JoinArray_(M);
  Missing := JoinArray_(X);
  if Total = 0 then
      Result := 0
  else
      Result := Hit / Total;
end;

function TResumeDesk.DegreeScore_(const Degree: string): Double;
var
  D: string;
begin
  D := Trim(Degree);
  if FReqDegree = '' then
      Exit(1.0);
  if (FReqDegree = '本科') or (FReqDegree = '学士') then
    begin
      if (D = '硕士') or (D = '博士') or (D = '本科') or (D = '学士') then
          Result := 1.0
      else if D = '大专' then
          Result := 0.4
      else
          Result := 0.2;
    end
  else if (FReqDegree = '硕士') or (FReqDegree = '研究生') then
    begin
      if (D = '硕士') or (D = '博士') then
          Result := 1.0
      else if D = '本科' then
          Result := 0.8
      else
          Result := 0.3;
    end
  else
      Result := 1.0;
end;

function TResumeDesk.DecisionOf_(const Score: Double): string;
begin
  if Score >= MATCH_RECOMMEND then
      Result := '推荐面试'
  else if Score >= MATCH_MAYBE then
      Result := '待定'
  else
      Result := '不匹配';
end;

procedure TResumeDesk.BuildAndScore;
var
  I: Integer;
  VecJ, VecR: TNLP_Vector;
  M: TMatchRec;
  SumMust: Double;
  PlusMissing: string;
begin
  SetLength(FMatches, 0);
  FAvgMust := 0;
  FRecCount := 0;
  FFullMustCount := 0;
  FGapCount := 0;
  FMaxScore := 0;
  if not FReady then
      Exit;
  GStage := 'tfidf fit';
  FTf.Clear_;
  FTf.AddDocument_(FJdText);
  for I := 0 to Length(FResumes) - 1 do
      FTf.AddDocument_(FResumes[I].FullText);
  FTf.Fit_;

  GStage := 'tfidf transform';
  VecJ := TNLP_Vector.Create;
  try
    FTf.Transform_(FJdText, VecJ);
    SumMust := 0;
    for I := 0 to Length(FResumes) - 1 do
      begin
        GStage := 'score ' + IntToStr(I);
        M := Default(TMatchRec);
        M.ResumeIdx := I;
        M.Cosine := 0;
        VecR := TNLP_Vector.Create;
        try
          if FTf.Transform_(FResumes[I].FullText, VecR) then
              M.Cosine := Max(0, Min(1, VecR.Cosine_(VecJ)));
        finally
          DisposeObject(VecR);
        end;
        M.MustRatio := Cover_(FMust, FResumes[I], M.MustHit, M.MustTotal,
          M.MatchedMust, M.MissingMust);
        M.PlusRatio := Cover_(FPlus, FResumes[I], M.PlusHit, M.PlusTotal,
          M.MatchedPlus, PlusMissing);
        M.YearsScore := Min(1.0, FResumes[I].Years / Max(1, FReqYears));
        M.EduScore := DegreeScore_(FResumes[I].Degree);
        M.Score := MATCH_COSINE_WEIGHT * M.Cosine +
          MATCH_MUST_WEIGHT * M.MustRatio +
          MATCH_PLUS_WEIGHT * M.PlusRatio +
          MATCH_YEARS_WEIGHT * M.YearsScore +
          MATCH_EDU_WEIGHT * M.EduScore;
        M.Decision := DecisionOf_(M.Score);
        SetLength(FMatches, Length(FMatches) + 1);
        FMatches[Length(FMatches) - 1] := M;
        SumMust := SumMust + M.MustRatio;
        if M.MustHit = M.MustTotal then
            Inc(FFullMustCount);
        if M.MustHit < M.MustTotal then
            Inc(FGapCount);
        if M.Decision = '推荐面试' then
            Inc(FRecCount);
      end;
    if Length(FMatches) > 0 then
        FAvgMust := SumMust / Length(FMatches);
    SortMatches;
    if Length(FMatches) > 0 then
        FMaxScore := FMatches[0].Score
    else
        FMaxScore := 0;
  finally
    DisposeObject(VecJ);
  end;
  GStage := 'scored';
end;

{ Highest score first; ties are broken by name so two runs of the same data can
  never swap rows. }
procedure TResumeDesk.SortMatches;
var
  I, J: Integer;
  T: TMatchRec;
begin
  for I := 1 to Length(FMatches) - 1 do
    begin
      T := FMatches[I];
      J := I - 1;
      while (J >= 0) and ((FMatches[J].Score < T.Score) or
        (SameValue(FMatches[J].Score, T.Score, 0.0001) and
         (FResumes[FMatches[J].ResumeIdx].Name > FResumes[T.ResumeIdx].Name))) do
        begin
          FMatches[J + 1] := FMatches[J];
          Dec(J);
        end;
      FMatches[J + 1] := T;
    end;
end;

procedure TResumeDesk.Run_;
begin
  BuildAndScore;
end;

function TResumeDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TResumeDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '候选人数';
        Result.Value := IntToStr(Length(FResumes));
        Result.Detail := '按同一份 JD 统一比较';
      end;
    1:
      begin
        Result.Caption := '推荐面试';
        Result.Value := IntToStr(FRecCount);
        Result.Detail := Format('总分 ≥ %.0f', [MATCH_RECOMMEND]);
      end;
    2:
      begin
        Result.Caption := '必备覆盖';
        Result.Value := Format('%.0f%%', [FAvgMust * 100]);
        Result.Detail := Format('平均覆盖 · %d 人齐全 / %d 人有缺口',
          [FFullMustCount, FGapCount]);
      end;
    3:
      begin
        Result.Caption := '最高匹配';
        Result.Value := Format('%.1f', [FMaxScore]);
        Result.Detail := '满分 100，按五项加权';
      end;
  end;
end;

function TResumeDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

function TResumeDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    0: begin Result.Title := '名次'; Result.Width := 0.45; end;
    1: begin Result.Title := '姓名'; Result.Width := 0.80; end;
    2: begin Result.Title := '年限'; Result.Width := 0.50; end;
    3: begin Result.Title := '学历'; Result.Width := 0.50; end;
    4: begin Result.Title := '总分'; Result.Width := 0.65; end;
    5: begin Result.Title := '必备'; Result.Width := 0.60; end;
    6: begin Result.Title := '加分'; Result.Width := 0.55; end;
    7: begin Result.Title := '结论'; Result.Width := 0.90; end;
  end;
end;

function TResumeDesk.RowCount: Integer;
begin
  Result := Length(FMatches);
end;

function TResumeDesk.Cell(const Row, Col: Integer): string;
var
  M: TMatchRec;
  R: TResumeRec;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FMatches)) then
      Exit;
  M := FMatches[Row];
  R := FResumes[M.ResumeIdx];
  case Col of
    0: Result := '#' + IntToStr(Row + 1);
    1: Result := R.Name;
    2: Result := IntToStr(R.Years) + ' 年';
    3: Result := R.Degree;
    4: Result := Format('%.1f', [M.Score]);
    5: Result := Format('%d/%d', [M.MustHit, M.MustTotal]);
    6: Result := Format('%d/%d', [M.PlusHit, M.PlusTotal]);
    7: Result := M.Decision;
  end;
end;

function TResumeDesk.Detail(const Row: Integer): string;
var
  M: TMatchRec;
  R: TResumeRec;
  MustLine, PlusLine, GapLine: string;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FMatches)) then
      Exit;
  M := FMatches[Row];
  R := FResumes[M.ResumeIdx];
  MustLine := M.MatchedMust;
  if MustLine = '' then
      MustLine := '无';
  PlusLine := M.MatchedPlus;
  if PlusLine = '' then
      PlusLine := '无';
  GapLine := M.MissingMust;
  if GapLine = '' then
      GapLine := '无必备缺口'
  else
      GapLine := '缺：' + GapLine;
  Result :=
    '【候选人】' + R.Name + ' · ' + IntToStr(R.Years) + ' 年 · ' + R.Degree +
    sLineBreak +
    Format('【总分】%.1f / 100   结论 %s', [M.Score, M.Decision]) + sLineBreak +
    Format('【分解】语义 %.1f/15 · 必备 %.1f/45 · 加分 %.1f/10 · 年限 %.1f/20 · 学历 %.1f/10',
      [MATCH_COSINE_WEIGHT * M.Cosine,
       MATCH_MUST_WEIGHT * M.MustRatio,
       MATCH_PLUS_WEIGHT * M.PlusRatio,
       MATCH_YEARS_WEIGHT * M.YearsScore,
       MATCH_EDU_WEIGHT * M.EduScore]) + sLineBreak +
    Format('【必备】命中 %d/%d：', [M.MustHit, M.MustTotal]) + MustLine + sLineBreak +
    '【缺口】' + GapLine + sLineBreak +
    Format('【加分】命中 %d/%d：', [M.PlusHit, M.PlusTotal]) + PlusLine +
    sLineBreak +
    '【技能】' + R.Skills + sLineBreak +
    '【经历】' + R.Exp + sLineBreak +
    Format('【岗位】%s · %s · %d 年 / %s', [FJdTitle, FDept, FReqYears, FReqDegree]);
end;

function TResumeDesk.BarCount: Integer;
begin
  Result := Min(6, Length(FMatches));
end;

function TResumeDesk.RowOfName(const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FMatches) - 1 do
    if FResumes[FMatches[I].ResumeIdx].Name = Name then
        Exit(I);
end;

function TResumeDesk.Bar(const Index: Integer): TDeskBarItem;
var
  M: TMatchRec;
  R: TResumeRec;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 100;
  if (Index < 0) or (Index >= BarCount) then
      Exit;
  M := FMatches[Index];
  R := FResumes[M.ResumeIdx];
  Result.Label_ := R.Name;
  Result.Detail := Format('%.1f · %s', [M.Score, M.Decision]);
  Result.Value := M.Score;
end;

function EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TResumeDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
var
  L: TStringList;
  I: Integer;
  M: TMatchRec;
  R: TResumeRec;
begin
  Result := False;
  Message_ := '';
  if Length(FMatches) = 0 then
    begin
      Message_ := 'no rows';
      Exit;
    end;
  L := TStringList.Create;
  try
    { One Add per line: a header concatenated onto the rows without a separator is
      how demo 528 lost its first data row into the header line. }
    L.Add('"名次","姓名","年限","学历","总分","语义余弦","必备命中","必备总数","加分命中","加分总数","缺口","结论","技能","经历"');
    for I := 0 to Length(FMatches) - 1 do
      begin
        M := FMatches[I];
        R := FResumes[M.ResumeIdx];
        L.Add(Format('"%d","%s","%d","%s","%.2f","%.4f","%d","%d","%d","%d","%s","%s","%s","%s"',
          [I + 1, EscapeCsv_(R.Name), R.Years, EscapeCsv_(R.Degree),
           M.Score, M.Cosine, M.MustHit, M.MustTotal, M.PlusHit, M.PlusTotal,
           EscapeCsv_(M.MissingMust), EscapeCsv_(M.Decision),
           EscapeCsv_(R.Skills), EscapeCsv_(R.Exp)]));
      end;
    L.SaveToFile(FileName);
    Result := FileExists(FileName);
    Message_ := IntToStr(Length(FMatches)) + ' rows';
  finally
    L.Free;
  end;
end;

function TResumeDesk.GetMustCount_: Integer;
begin
  Result := Length(FMust);
end;

function TResumeDesk.GetPlusCount_: Integer;
begin
  Result := Length(FPlus);
end;

end.
