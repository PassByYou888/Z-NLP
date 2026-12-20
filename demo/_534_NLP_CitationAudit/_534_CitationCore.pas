{
  Demo 534 - citation audit desk, core.

  A manuscript can look finished while its citation apparatus is not: a number in
  the text has no reference entry, an entry is never cited, the author-year
  annotation disagrees with the reference list, or two entries are the same paper
  copied twice.  This unit parses both halves of the document and reports every
  mismatch with the sentence or the raw entry as evidence:

    * numeric citations [n], [n,m], [n-m] are expanded to single numbers, so a
      range covers every number it names;
    * author-year annotations 李明（2019） and [7]（陈静，2021） are resolved against
      the first author of each reference entry;
    * reference metadata (author, title, venue, year, DOI) is parsed by position -
      "author. title. venue, year. DOI" - and normalised before duplicate checks.

  Four audits, all explicit:
    1. citations: a cited number with no entry (high), an annotation whose year or
       author disagrees with its entry (medium / high), an unmatched author (medium);
    2. references: an entry never cited (medium);
    3. duplicates: identical normalised title or identical DOI (medium);
    4. metadata: entry missing author, year or venue (low).

  Score = 100 - points (high 6 / medium 3 / low 1), so the desk reads as a
  "how much work before submission" number rather than a mystery percentage.

  Data contract
  -------------
  One UTF-8 text file beside the exe, _534_NLP_CitationAudit_data_manuscript.txt.
  Header lines are "key: value" (标题), then "正文:" and the sentences, then
  "参考文献:" and the numbered entries.  Opening a file replaces the manuscript and
  re-audits.  Only the exe's own folder is ever read.
}

unit _534_CitationCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, StrUtils,
  Z.Core, Z.NLP.Tokenizer, Z.NLP.Env, Z.UPascalStrings;

const
  CITATION_HIGH_POINTS = 6;
  CITATION_MEDIUM_POINTS = 3;
  CITATION_LOW_POINTS = 1;
  { Side-file stem: the demo folder is self-describing and a stray file cannot be
    mistaken for the shipped manuscript. }
  DATA_STEM = '_534_NLP_CitationAudit_data_';

type
  TRefRec = record
    Num: Integer;
    Raw: string;
    Author: string;
    Title: string;
    Venue: string;
    Year: Integer;
    DOI: string;
    Missing: string;
  end;

  TCitationRec = record
    Kind_: string;
    Sentence: string;
    Author: string;
    Year: Integer;
    Num: Integer;
    RefNum: Integer;
  end;

  TFinding = record
    Kind_: string;
    Object_: string;
    Severity: string;
    Detail: string;
    Evidence: string;
    Advice: string;
    Points: Integer;
  end;

  TDeskKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TDeskColumn = record
    Title: string;
    Width: Double;
  end;

  TDeskBarItem = record
    Label_: string;
    Detail: string;
    Value: Integer;
    MaxValue: Integer;
  end;

  TCitationDesk = class
  private
    FTokenizer: TNLP_Tokenizer;
    FTokenizerReady: Boolean;
    FTitle: string;
    FBody: string;
    FRefs: array of TRefRec;
    FCitations: array of TCitationRec;
    FFindings: array of TFinding;
    FRows: array of Integer;
    FWatch: array of string;
    FSourceDir: string;
    FSourceName: string;
    FReady: Boolean;
    FError: string;
    FCitationCount: Integer;
    FHighCount: Integer;
    FMediumCount: Integer;
    FLowCount: Integer;
    FScore: Integer;

    procedure EnsureTokenizer;
    procedure SplitList_(const S: string; var A: array of string; out N: Integer);
    function ContainsAny_(const Text, Pattern: string): Boolean;
    function SplitSentences_(const Text: string): TStringList;
    function FindYearPos_(const S: string; out Year: Integer): Integer;
    function FirstAuthorOf_(const Author: string): string;
    function NormalizeTitle_(const S: string): string;
    function TrimEdge_(const S: string): string;
    function ParseReferenceLine_(const Line_: string; out R: TRefRec): Boolean;
    function ParseManuscript_(const FileName: string; out Err: string): Boolean;
    function FindRefByNum_(const Num: Integer): Integer;
    function FindRefByAuthor_(const Author: string): Integer;
    procedure AddCitation_(const Kind_, Sentence_, Author_: string;
      const Year_, Num_, RefNum_: Integer);
    procedure AddNumericToken_(const Token, Sentence: string);
    function ParseParenAuthor_(const S: string; OpenPos: Integer;
      out Name_, Year_: string; out YearNum: Integer): Boolean;
    function NameBeforeParen_(const S: string; OpenPos: Integer): string;
    procedure ParseNumericCitations_(const Sentence: string);
    procedure ParseAuthorYear_(const Sentence: string);
    procedure ParseCitations_;
    function ImpactRank_(const S: string): Integer;
    function PointsOf_(const Impact: string): Integer;
    procedure AddFinding_(const Kind_, Object_, Severity_, Detail_, Evidence_,
      Advice_: string);
    function FindingExists_(const Kind_, Object_: string): Boolean;
    function IsCited_(const Num: Integer): Boolean;
    procedure AuditCitations_;
    procedure AuditRefs_;
    procedure AuditDuplicates_;
    procedure AuditMetadata_;
    procedure SortFindings_;
    procedure ApplyFilter_;
    procedure RecalcStats_;
    function SummaryOf_(const S: string; MaxChars: Integer): string;
  function AdviceTagOf_(const Kind_: string): string;
    function EscapeCsv_(const S: string): string;
    function FindingIndex_(const Row: Integer): Integer;
    function GetCount_: Integer;
  public
    constructor Create;
    destructor Destroy; override;

    function Title: string;
    function Headline: string;
    function InfoText: string;
    function InputSample: string;
    function FileFilter: string;

    procedure LoadDefault;
    procedure LoadFile(const FileName: string);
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
    function ExportCsv(const FileName: string; out Message_: string): Boolean;

    { Row accessors: the checks read facts, not formatted cells. }
    function RowOfObject_(const Kind_, Object_: string): Integer;
    function KindOfRow_(const Row: Integer): string;
    function ObjectOfRow_(const Row: Integer): string;
    function SeverityOfRow_(const Row: Integer): string;
    function PointsOfRow_(const Row: Integer): Integer;
    function DetailOfRow_(const Row: Integer): string;
    function EvidenceOfRow_(const Row: Integer): string;
    function AdviceOfRow_(const Row: Integer): string;
    function RefNumOf_(const Index: Integer): Integer;
    function RefAuthorOf_(const Index: Integer): string;
    function RefTitleOf_(const Index: Integer): string;
    function RefYearOf_(const Index: Integer): Integer;
    function RefVenueOf_(const Index: Integer): string;
    function RefDOIOF_(const Index: Integer): string;
    function RefMissingOf_(const Index: Integer): string;
    function CitationNumOf_(const Index: Integer): Integer;
    function CitationKindOf_(const Index: Integer): string;
    function WatchCount_: Integer;
    function GroupCount_: Integer;
    function GetRefTotal_: Integer;

    property Count_: Integer read GetCount_;
    property RefTotal_: Integer read GetRefTotal_;
    property CitationTotal_: Integer read FCitationCount;
    property HighCount_: Integer read FHighCount;
    property MediumCount_: Integer read FMediumCount;
    property LowCount_: Integer read FLowCount;
    property Score_: Integer read FScore;
    property ArticleTitle_: string read FTitle;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSourceName;
    property SourceDir_: string read FSourceDir;
  end;

var
  GStage: string = 'boot';

{ The tokenizer speaks the library's own wide string type; the rest of this unit
  works in UTF-8 bytes. }
function U8_(const S: USystemString): string;

implementation

function ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0)));
end;

function U8_(const S: USystemString): string;
var
  U: UTF8String;
begin
  U := UTF8Encode(S);
  SetLength(Result, Length(U));
  if Length(U) > 0 then
      Move(U[1], Result[1], Length(U));
end;

function LoadRawText_(const FileName: string): string;
var
  F: TFileStream;
  N: Integer;
begin
  Result := '';
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
  try
    N := F.Size;
    if N > 0 then
      begin
        SetLength(Result, N);
        F.ReadBuffer(Result[1], N);
      end;
  finally
    F.Free;
  end;
  if (Length(Result) >= 3) and (Copy(Result, 1, 3) = #$EF#$BB#$BF) then
      Result := Copy(Result, 4, MaxInt);
end;

function SaveUtf8Lines_(const FileName: string; L: TStrings): Boolean;
var
  F: TFileStream;
  Buf: string;
  I: Integer;
begin
  Result := False;
  F := TFileStream.Create(FileName, fmCreate);
  try
    Buf := #$EF#$BB#$BF;
    for I := 0 to L.Count - 1 do
        Buf := Buf + L[I] + #13#10;
    if Buf <> '' then
        F.WriteBuffer(Buf[1], Length(Buf));
    Result := True;
  finally
    F.Free;
  end;
end;

function Utf8Step_(const S: string; const P: Integer): Integer;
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

function U8Count_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Inc(P, Utf8Step_(S, P));
      Inc(Result);
    end;
end;

function U8Copy_(const S: string; const Chars: Integer): string;
var
  P, N: Integer;
begin
  Result := '';
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < Chars) do
    begin
      Result := Result + Copy(S, P, Utf8Step_(S, P));
      Inc(P, Utf8Step_(S, P));
      Inc(N);
    end;
end;

{ True when the three-byte character at I is a CJK punctuation mark. }
function IsPunct3_(const S: string; const I: Integer): Boolean;
var
  C: string;
begin
  C := Copy(S, I, 3);
  Result := (C = '，') or (C = '、') or (C = '。') or (C = '；') or (C = '：') or
    (C = '（') or (C = '）') or (C = '“') or (C = '”') or (C = '‘') or (C = '’') or
    (C = '！') or (C = '？') or (C = '《') or (C = '》') or (C = '·');
end;

constructor TCitationDesk.Create;
begin
  inherited Create;
  GStage := 'create';
  FTokenizer := TNLP_Tokenizer.Create;
  FTokenizer.SegMode := nkmMaxMatch;
  FTokenizer.KeepPunctuation := False;
  FTokenizer.KeepNumber := True;
  FTokenizer.DropStopWord := True;
  FTokenizer.LowerASCII := True;
  FWatch := nil;
  GStage := 'created';
end;

destructor TCitationDesk.Destroy;
begin
  if FTokenizer <> nil then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

procedure TCitationDesk.EnsureTokenizer;
var
  StopFile, FreqFile: string;
begin
  if FTokenizerReady then
      Exit;
  StopFile := NLP_DataPath_('lexicon\stopwords_all.txt');
  FreqFile := NLP_DataPath_('lexicon\freq_all.txt');
  if FileExists(StopFile) then
      FTokenizer.LoadStopWordFile_(StopFile);
  if FileExists(FreqFile) then
      FTokenizer.LoadFreqFile_(FreqFile);
  FTokenizerReady := True;
end;

procedure TCitationDesk.SplitList_(const S: string; var A: array of string;
  out N: Integer);
var
  I, Start: Integer;
  Ch: string;
  T: string;
begin
  N := 0;
  Start := 1;
  I := 1;
  while I <= Length(S) do
    begin
      Ch := Copy(S, I, 1);
      if (Ch = ',') or (Ch = '/') or (Ch = ';') or (Ch = '|') or
         (Copy(S, I, 3) = '，') or (Copy(S, I, 3) = '、') or (Copy(S, I, 3) = '；') then
        begin
          T := Trim(Copy(S, Start, I - Start));
          if (T <> '') and (N <= High(A)) then
            begin
              A[N] := T;
              Inc(N);
            end;
          Inc(I, Utf8Step_(S, I));
          Start := I;
          Continue;
        end;
      Inc(I, Utf8Step_(S, I));
    end;
  T := Trim(Copy(S, Start, MaxInt));
  if (T <> '') and (N <= High(A)) then
    begin
      A[N] := T;
      Inc(N);
    end;
end;

function TCitationDesk.ContainsAny_(const Text, Pattern: string): Boolean;
var
  A: array[0..31] of string;
  N, I: Integer;
begin
  Result := False;
  SplitList_(Pattern, A, N);
  for I := 0 to N - 1 do
      if Pos(A[I], Text) > 0 then
          Exit(True);
end;

function TCitationDesk.SplitSentences_(const Text: string): TStringList;
var
  I, Start: Integer;
  S: string;
begin
  Result := TStringList.Create;
  Start := 1;
  I := 1;
  while I <= Length(Text) do
    begin
      if (Copy(Text, I, 3) = '。') or (Copy(Text, I, 3) = '；') or
         (Text[I] = ';') or (Text[I] = #13) or (Text[I] = #10) then
        begin
          S := Trim(Copy(Text, Start, I - Start));
          if U8Count_(S) >= 4 then
              Result.Add(S);
          Inc(I, Utf8Step_(Text, I));
          Start := I;
          Continue;
        end;
      Inc(I, Utf8Step_(Text, I));
    end;
  S := Trim(Copy(Text, Start, MaxInt));
  if U8Count_(S) >= 4 then
      Result.Add(S);
end;

{ First four-digit group that reads as a plausible year, with its byte position so
  the caller can cut the venue out in front of it. }
function TCitationDesk.FindYearPos_(const S: string; out Year: Integer): Integer;
var
  I, N: Integer;
begin
  Result := 0;
  Year := 0;
  for I := 1 to Length(S) - 3 do
    if (S[I] >= '0') and (S[I] <= '9') and
       (S[I + 1] >= '0') and (S[I + 1] <= '9') and
       (S[I + 2] >= '0') and (S[I + 2] <= '9') and
       (S[I + 3] >= '0') and (S[I + 3] <= '9') then
      begin
        N := StrToIntDef(Copy(S, I, 4), 0);
        if (N >= 1900) and (N <= 2099) then
          begin
            Year := N;
            Result := I;
            Exit;
          end;
      end;
end;

{ First author of a comma-separated author list.  Both the ASCII and the CJK
  separators are single-byte-safe here because they are searched as substrings. }
function TCitationDesk.FirstAuthorOf_(const Author: string): string;
var
  P: Integer;
begin
  Result := Trim(Author);
  P := Pos(',', Result);
  if P > 0 then
      Result := Trim(Copy(Result, 1, P - 1));
  P := Pos('，', Result);
  if P > 0 then
      Result := Trim(Copy(Result, 1, P - 1));
  P := Pos('、', Result);
  if P > 0 then
      Result := Trim(Copy(Result, 1, P - 1));
end;

{ Lowercase ASCII, drop everything but letters, digits and Han characters: two
  entries with the same paper but different punctuation collapse to one key. }
function TCitationDesk.NormalizeTitle_(const S: string): string;
var
  I, Step_: Integer;
  Ch: string;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
    begin
      Step_ := Utf8Step_(S, I);
      Ch := Copy(S, I, Step_);
      if Step_ > 1 then
        begin
          if not IsPunct3_(S, I) then
              Result := Result + Ch;
        end
      else if ((Ch >= '0') and (Ch <= '9')) or ((Ch >= 'A') and (Ch <= 'Z')) or
        ((Ch >= 'a') and (Ch <= 'z')) then
          Result := Result + LowerCase(Ch);
      Inc(I, Step_);
    end;
end;

function TCitationDesk.TrimEdge_(const S: string): string;
begin
  Result := Trim(S);
  while (Length(Result) > 0) and
    ((Result[Length(Result)] = '.') or (Copy(Result, Length(Result) - 2, 3) = '。') or
     (Result[Length(Result)] = ',') or (Copy(Result, Length(Result) - 2, 3) = '，')) do
    begin
      if (Result[Length(Result)] = '.') or (Result[Length(Result)] = ',') then
          Delete(Result, Length(Result), 1)
      else
          Delete(Result, Length(Result) - 2, 3);
      Result := Trim(Result);
    end;
end;

{ "[n] author. title. venue, year. DOI" - parsed by position, not by regex, so the
  rule is readable and every gap is recorded in Missing. }
function TCitationDesk.ParseReferenceLine_(const Line_: string;
  out R: TRefRec): Boolean;
var
  P, P1, P2, DOIAt, YearPos: Integer;
  Rest, Rest2, Rest3, BeforeDOI, TitlePart, VenuePart: string;
begin
  Result := False;
  R.Num := 0;
  R.Raw := '';
  R.Author := '';
  R.Title := '';
  R.Venue := '';
  R.Year := 0;
  R.DOI := '';
  R.Missing := '';
  if (Length(Line_) < 4) or (Line_[1] <> '[') then
      Exit;
  P := Pos(']', Line_);
  if P = 0 then
      Exit;
  R.Num := StrToIntDef(Trim(Copy(Line_, 2, P - 2)), 0);
  if R.Num <= 0 then
      Exit;
  R.Raw := Trim(Line_);
  Rest := Trim(Copy(Line_, P + 1, MaxInt));

  P1 := Pos('.', Rest);
  if P1 > 0 then
    begin
      R.Author := Trim(Copy(Rest, 1, P1 - 1));
      Rest2 := Trim(Copy(Rest, P1 + 1, MaxInt));
    end
  else
      Rest2 := Rest;
  P2 := Pos('.', Rest2);
  if P2 > 0 then
    begin
      TitlePart := Trim(Copy(Rest2, 1, P2 - 1));
      Rest3 := Trim(Copy(Rest2, P2 + 1, MaxInt));
    end
  else
    begin
      TitlePart := Rest2;
      Rest3 := '';
    end;
  R.Title := TrimEdge_(TitlePart);

  DOIAt := Pos('DOI:', Rest3);
  if DOIAt > 0 then
    begin
      BeforeDOI := Trim(Copy(Rest3, 1, DOIAt - 1));
      R.DOI := Trim(Copy(Rest3, DOIAt + 4, MaxInt));
    end
  else
      BeforeDOI := Rest3;
  YearPos := FindYearPos_(BeforeDOI, R.Year);
  if YearPos > 0 then
      VenuePart := Trim(Copy(BeforeDOI, 1, YearPos - 1))
  else
      VenuePart := BeforeDOI;
  R.Venue := TrimEdge_(VenuePart);

  if FirstAuthorOf_(R.Author) = '' then
      R.Missing := '作者';
  if R.Year = 0 then
    begin
      if R.Missing <> '' then
          R.Missing := R.Missing + '、';
      R.Missing := R.Missing + '年份';
    end;
  if R.Venue = '' then
    begin
      if R.Missing <> '' then
          R.Missing := R.Missing + '、';
      R.Missing := R.Missing + '期刊/出版信息';
    end;
  Result := R.Title <> '';
end;

function TCitationDesk.ParseManuscript_(const FileName: string; out Err: string): Boolean;
var
  Raw: string;
  L: TStringList;
  I, P, BodyAt, RefAt: Integer;
  Line_, Key_, Val_, B: string;
  R: TRefRec;
begin
  Result := False;
  Err := '';
  FTitle := '';
  FBody := '';
  SetLength(FRefs, 0);
  if not FileExists(FileName) then
    begin
      Err := 'missing manuscript: ' + ExtractFileName(FileName);
      Exit;
    end;
  Raw := LoadRawText_(FileName);
  L := TStringList.Create;
  try
    L.Text := Raw;
    BodyAt := -1;
    RefAt := -1;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        if (Line_ = '参考文献:') or (Line_ = '参考文献：') then
          begin
            RefAt := I + 1;
            Break;
          end;
        P := Pos(':', Line_);
        if P = 0 then
            P := Pos('：', Line_);
        if P > 0 then
          begin
            Key_ := Trim(Copy(Line_, 1, P - 1));
            Val_ := Trim(Copy(Line_, P + 1, MaxInt));
            if Key_ = '标题' then
                FTitle := Val_
            else if (Key_ = '正文') or (Key_ = '内容') then
                BodyAt := I + 1;
          end;
      end;
    if BodyAt < 0 then
        BodyAt := 0;
    if RefAt < 0 then
        RefAt := L.Count;
    B := '';
    for I := BodyAt to RefAt - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        if B <> '' then
            B := B + sLineBreak;
        B := B + Line_;
      end;
    FBody := Trim(B);
    if (RefAt >= 0) and (RefAt < L.Count) then
      for I := RefAt to L.Count - 1 do
        if ParseReferenceLine_(Trim(L[I]), R) then
          begin
            SetLength(FRefs, Length(FRefs) + 1);
            FRefs[Length(FRefs) - 1] := R;
          end;
  finally
    L.Free;
  end;
  if FTitle = '' then
      FTitle := ChangeFileExt(ExtractFileName(FileName), '');
  if FBody = '' then
    begin
      Err := 'empty manuscript body: ' + ExtractFileName(FileName);
      Exit;
    end;
  if Length(FRefs) = 0 then
    begin
      Err := 'empty reference list: ' + ExtractFileName(FileName);
      Exit;
    end;
  GStage := 'parsed manuscript';
  Result := True;
end;

function TCitationDesk.FindRefByNum_(const Num: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FRefs) - 1 do
      if FRefs[I].Num = Num then
          Exit(I);
end;

function TCitationDesk.FindRefByAuthor_(const Author: string): Integer;
var
  I: Integer;
  A: string;
begin
  Result := -1;
  A := FirstAuthorOf_(Author);
  if A = '' then
      Exit;
  for I := 0 to Length(FRefs) - 1 do
      if FirstAuthorOf_(FRefs[I].Author) = A then
          Exit(I);
end;

procedure TCitationDesk.AddCitation_(const Kind_, Sentence_, Author_: string;
  const Year_, Num_, RefNum_: Integer);
var
  C: TCitationRec;
begin
  C.Kind_ := Kind_;
  C.Sentence := Sentence_;
  C.Author := Author_;
  C.Year := Year_;
  C.Num := Num_;
  C.RefNum := RefNum_;
  SetLength(FCitations, Length(FCitations) + 1);
  FCitations[Length(FCitations) - 1] := C;
end;

{ "[22-24]" names three papers, not one range: expanding here keeps every later
  check a plain number lookup. }
procedure TCitationDesk.AddNumericToken_(const Token, Sentence: string);
var
  P, N1, N2, I: Integer;
begin
  P := Pos('-', Token);
  if P > 0 then
    begin
      N1 := StrToIntDef(Trim(Copy(Token, 1, P - 1)), 0);
      N2 := StrToIntDef(Trim(Copy(Token, P + 1, MaxInt)), 0);
      if (N1 > 0) and (N2 >= N1) then
          for I := N1 to N2 do
              AddCitation_('num', Sentence, '', 0, I, I);
    end
  else
    begin
      N1 := StrToIntDef(Trim(Token), 0);
      if N1 > 0 then
          AddCitation_('num', Sentence, '', 0, N1, N1);
    end;
end;

{ Inside a parenthesis: "陈静，2021" or just "2019".  Returns the name part (empty
  when only a year is written) and the year. }
function TCitationDesk.ParseParenAuthor_(const S: string; OpenPos: Integer;
  out Name_, Year_: string; out YearNum: Integer): Boolean;
var
  ClosePos, P: Integer;
  Inner, NamePart: string;
begin
  Result := False;
  Name_ := '';
  Year_ := '';
  YearNum := 0;
  ClosePos := OpenPos + 3;
  while (ClosePos <= Length(S)) and (Copy(S, ClosePos, 3) <> '）') and
    (S[ClosePos] <> ')') do
      Inc(ClosePos, Utf8Step_(S, ClosePos));
  if ClosePos > Length(S) then
      Exit;
  Inner := Trim(Copy(S, OpenPos + 3, ClosePos - OpenPos - 3));
  { "2021" alone parses as name 2021 / no year, which is nonsense, so a year is
    only accepted when it is preceded by a separator. }
  P := Pos('，', Inner);
  if P = 0 then
      P := Pos(',', Inner);
  if P > 0 then
      NamePart := Trim(Copy(Inner, 1, P - 1))
  else
      NamePart := '';
  P := FindYearPos_(Inner, YearNum);
  if YearNum = 0 then
      Exit;
  if (NamePart = '') and (P > 1) then
      NamePart := Trim(Copy(Inner, 1, P - 1));
  Name_ := NamePart;
  Year_ := IntToStr(YearNum);
  Result := True;
end;

{ The author written immediately before "（": 李明（2019）.  Walks UTF-8 sequences
  backwards so two to four Han characters are counted, not bytes. }
function TCitationDesk.NameBeforeParen_(const S: string; OpenPos: Integer): string;
var
  I, Start, N, Step_: Integer;
begin
  Result := '';
  I := OpenPos - 1;
  while (I >= 1) and (S[I] = ' ') do
      Dec(I);
  Start := I;
  N := 0;
  while I >= 1 do
    begin
      { Step back one whole sequence: a 3-byte lead byte starts at I-2. }
      Step_ := 1;
      if (I - 2 >= 1) and ((Ord(S[I - 2]) and $F0) = $E0) then
          Step_ := 3
      else if (I - 1 >= 1) and ((Ord(S[I - 1]) and $E0) = $C0) then
          Step_ := 2;
      if (Step_ <> 3) or (N >= 4) or IsPunct3_(S, I - 2) then
          Break;
      Dec(I, 3);
      Inc(N);
    end;
  if N >= 2 then
      Result := Copy(S, I + 1, Start - I);
end;

procedure TCitationDesk.ParseNumericCitations_(const Sentence: string);
var
  I, J, K, L, LastNum, YearNum: Integer;
  Buf, Token: string;
  A: array[0..31] of string;
  N: Integer;
  Name_, YearS: string;
begin
  L := Length(Sentence);
  I := 1;
  while I <= L do
    begin
      if Sentence[I] = '[' then
        begin
          J := I + 1;
          Buf := '';
          while (J <= L) and (Sentence[J] <> ']') and
            (((Sentence[J] >= '0') and (Sentence[J] <= '9')) or
             (Sentence[J] = ',') or (Sentence[J] = '-') or (Sentence[J] = ' ')) do
            begin
              Buf := Buf + Sentence[J];
              Inc(J);
            end;
          if (J <= L) and (Sentence[J] = ']') and (Trim(Buf) <> '') then
            begin
              SplitList_(Buf, A, N);
              for K := 0 to N - 1 do
                begin
                  Token := Trim(A[K]);
                  if Token <> '' then
                      AddNumericToken_(Token, Sentence);
                end;
              LastNum := 0;
              if N > 0 then
                  LastNum := StrToIntDef(Trim(A[N - 1]), 0);
              K := J + 1;
              while (K <= L) and (Sentence[K] = ' ') do
                  Inc(K);
              { "[7]（陈静，2021）": the annotation belongs to the number just read. }
              if (K <= L) and (Copy(Sentence, K, 3) = '（') then
                begin
                  if ParseParenAuthor_(Sentence, K, Name_, YearS, YearNum) then
                      if (Name_ <> '') and (LastNum > 0) then
                          AddCitation_('author', Sentence, Name_,
                            StrToIntDef(YearS, 0), 0, LastNum);
                end
              else if (K <= L) and (Sentence[K] = '(') then
                begin
                  if ParseParenAuthor_(Sentence, K, Name_, YearS, YearNum) then
                      if (Name_ <> '') and (LastNum > 0) then
                          AddCitation_('author', Sentence, Name_,
                            StrToIntDef(YearS, 0), 0, LastNum);
                end;
              I := J + 1;
            end
          else
              Inc(I);
        end
      else
          Inc(I);
    end;
end;

procedure TCitationDesk.ParseAuthorYear_(const Sentence: string);
var
  I, L, Before, RefIdx, YearNum: Integer;
  Name_, YearS: string;
begin
  L := Length(Sentence);
  I := 1;
  while I <= L do
    begin
      if (Copy(Sentence, I, 3) = '（') or (Sentence[I] = '(') then
        begin
          Before := I - 1;
          while (Before >= 1) and (Sentence[Before] = ' ') do
              Dec(Before);
          { Already handled next to its number by ParseNumericCitations_. }
          if (Before >= 1) and (Sentence[Before] = ']') then
            begin
              Inc(I, Utf8Step_(Sentence, I));
              Continue;
            end;
          if ParseParenAuthor_(Sentence, I, Name_, YearS, YearNum) then
            begin
              if Name_ = '' then
                  Name_ := NameBeforeParen_(Sentence, I);
              if Name_ <> '' then
                begin
                  RefIdx := FindRefByAuthor_(Name_);
                  if RefIdx >= 0 then
                      RefIdx := FRefs[RefIdx].Num
                  else
                      RefIdx := 0;
                  AddCitation_('author', Sentence, Name_, StrToIntDef(YearS, 0),
                    0, RefIdx);
                end;
            end;
        end;
      Inc(I, Utf8Step_(Sentence, I));
    end;
end;

procedure TCitationDesk.ParseCitations_;
var
  Sentences: TStringList;
  I: Integer;
  Tokens: TUPascalString;
begin
  GStage := 'parse citations';
  EnsureTokenizer;
  SetLength(FCitations, 0);
  Sentences := SplitSentences_(FBody);
  try
    for I := 0 to Sentences.Count - 1 do
      begin
        Tokens := FTokenizer.TokenizeText_(TUPascalString(Sentences[I]));
        if Trim(U8_(Tokens.Text)) = '' then
            Continue;
        ParseNumericCitations_(Sentences[I]);
        ParseAuthorYear_(Sentences[I]);
      end;
  finally
    Sentences.Free;
  end;
  FCitationCount := Length(FCitations);
end;

function TCitationDesk.ImpactRank_(const S: string): Integer;
begin
  if S = '高' then
      Result := 3
  else if S = '中' then
      Result := 2
  else if S = '低' then
      Result := 1
  else
      Result := 0;
end;

function TCitationDesk.PointsOf_(const Impact: string): Integer;
begin
  if Impact = '高' then
      Result := CITATION_HIGH_POINTS
  else if Impact = '中' then
      Result := CITATION_MEDIUM_POINTS
  else if Impact = '低' then
      Result := CITATION_LOW_POINTS
  else
      Result := 0;
end;

procedure TCitationDesk.AddFinding_(const Kind_, Object_, Severity_, Detail_,
  Evidence_, Advice_: string);
var
  F: TFinding;
begin
  F.Kind_ := Kind_;
  F.Object_ := Object_;
  F.Severity := Severity_;
  F.Detail := Detail_;
  F.Evidence := Evidence_;
  F.Advice := Advice_;
  F.Points := PointsOf_(Severity_);
  SetLength(FFindings, Length(FFindings) + 1);
  FFindings[Length(FFindings) - 1] := F;
end;

function TCitationDesk.FindingExists_(const Kind_, Object_: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Length(FFindings) - 1 do
      if (FFindings[I].Kind_ = Kind_) and (FFindings[I].Object_ = Object_) then
          Exit(True);
end;

function TCitationDesk.IsCited_(const Num: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Length(FCitations) - 1 do
      if (FCitations[I].Num = Num) or (FCitations[I].RefNum = Num) then
          Exit(True);
end;

{ A cited number with no entry, and an annotation that disagrees with its entry.
  A repeated sentence must not produce two identical rows, hence FindingsExists_. }
procedure TCitationDesk.AuditCitations_;
var
  I, R: Integer;
  Obj: string;
begin
  for I := 0 to Length(FCitations) - 1 do
    begin
      if FCitations[I].Kind_ = 'num' then
        begin
          Obj := '[' + IntToStr(FCitations[I].Num) + ']';
          if (FindRefByNum_(FCitations[I].Num) < 0) and
             (not FindingExists_('正文引用缺失', Obj)) then
              AddFinding_('正文引用缺失', Obj, '高',
                '正文引用了 ' + Obj + '，但参考文献表没有这一条。',
                FCitations[I].Sentence, '补充对应文献条目，或删除该引用。');
        end
      else if FCitations[I].Kind_ = 'author' then
        begin
          R := FindRefByNum_(FCitations[I].RefNum);
          if R >= 0 then
            begin
              Obj := '[' + IntToStr(FRefs[R].Num) + ']';
              if (FRefs[R].Year > 0) and (FCitations[I].Year > 0) and
                 (FRefs[R].Year <> FCitations[I].Year) then
                  AddFinding_('年份不一致', Obj, '中',
                    Format('正文标注 %d 年，文献表为 %d 年。',
                      [FCitations[I].Year, FRefs[R].Year]),
                    FCitations[I].Sentence + ' ｜ ' + FRefs[R].Raw,
                    '统一正文标注与文献表年份。');
              if (FCitations[I].Author <> '') and
                 (FirstAuthorOf_(FRefs[R].Author) <> FCitations[I].Author) then
                  AddFinding_('作者不一致', Obj, '高',
                    Format('正文标注作者“%s”，文献表第一作者为“%s”。',
                      [FCitations[I].Author, FirstAuthorOf_(FRefs[R].Author)]),
                    FCitations[I].Sentence + ' ｜ ' + FRefs[R].Raw,
                    '核对作者姓名或改为正确的引用编号。');
            end
          else if FCitations[I].RefNum = 0 then
              AddFinding_('作者未匹配', '作者 ' + FCitations[I].Author, '中',
                '正文作者-年份标注无法匹配文献表第一作者。',
                FCitations[I].Sentence, '补充文献或核对姓名。');
        end;
    end;
end;

procedure TCitationDesk.AuditRefs_;
var
  I: Integer;
  Obj: string;
begin
  for I := 0 to Length(FRefs) - 1 do
      if not IsCited_(FRefs[I].Num) then
        begin
          Obj := '[' + IntToStr(FRefs[I].Num) + ']';
          AddFinding_('未被引用', Obj, '中',
            '文献表条目在正文中没有出现。', FRefs[I].Raw,
            '在正文引用，或从文献表删除。');
        end;
end;

procedure TCitationDesk.AuditDuplicates_;
var
  I, J: Integer;
  A, B: string;
begin
  for I := 0 to Length(FRefs) - 1 do
    for J := I + 1 to Length(FRefs) - 1 do
      begin
        A := NormalizeTitle_(FRefs[I].Title);
        B := NormalizeTitle_(FRefs[J].Title);
        if (A <> '') and (A = B) then
          AddFinding_('重复文献',
            '[' + IntToStr(FRefs[I].Num) + ']/[' + IntToStr(FRefs[J].Num) + ']',
            '中', '两条文献的标题相同。',
            FRefs[I].Raw + ' ｜ ' + FRefs[J].Raw,
            '合并重复条目，保留一个编号。');
        if (FRefs[I].DOI <> '') and (FRefs[I].DOI = FRefs[J].DOI) then
          AddFinding_('重复文献',
            '[' + IntToStr(FRefs[I].Num) + ']/[' + IntToStr(FRefs[J].Num) + ']',
            '中', '两条文献的 DOI 相同。',
            FRefs[I].Raw + ' ｜ ' + FRefs[J].Raw,
            '合并重复条目，保留一个编号。');
      end;
end;

procedure TCitationDesk.AuditMetadata_;
var
  I: Integer;
  Obj: string;
begin
  for I := 0 to Length(FRefs) - 1 do
      if FRefs[I].Missing <> '' then
        begin
          Obj := '[' + IntToStr(FRefs[I].Num) + ']';
          AddFinding_('字段缺失', Obj, '低',
            '文献条目缺少：' + FRefs[I].Missing + '。', FRefs[I].Raw,
            '补齐作者、年份和期刊/出版信息。');
        end;
end;

{ Severity first, then points, then kind name in byte order.  Insertion sort keeps
  the rule readable and the audit deterministic. }
procedure TCitationDesk.SortFindings_;
var
  I, J: Integer;
  T: TFinding;
  Before: Boolean;
begin
  for I := 1 to Length(FFindings) - 1 do
    begin
      T := FFindings[I];
      J := I - 1;
      while J >= 0 do
        begin
          Before := False;
          if ImpactRank_(T.Severity) > ImpactRank_(FFindings[J].Severity) then
              Before := True
          else if (ImpactRank_(T.Severity) = ImpactRank_(FFindings[J].Severity)) and
            (T.Points > FFindings[J].Points) then
              Before := True
          else if (ImpactRank_(T.Severity) = ImpactRank_(FFindings[J].Severity)) and
            (T.Points = FFindings[J].Points) and (T.Kind_ < FFindings[J].Kind_) then
              Before := True;
          if not Before then
              Break;
          FFindings[J + 1] := FFindings[J];
          Dec(J);
        end;
      FFindings[J + 1] := T;
    end;
end;

procedure TCitationDesk.ApplyFilter_;
var
  I, J: Integer;
  Hit: Boolean;
  T: string;
begin
  SetLength(FRows, 0);
  for I := 0 to Length(FFindings) - 1 do
    begin
      Hit := Length(FWatch) = 0;
      if not Hit then
        begin
          T := FFindings[I].Kind_ + ' ' + FFindings[I].Object_ + ' ' +
            FFindings[I].Detail + ' ' + FFindings[I].Evidence;
          for J := 0 to Length(FWatch) - 1 do
            if Pos(FWatch[J], T) > 0 then
              begin
                Hit := True;
                Break;
              end;
        end;
      if Hit then
        begin
          SetLength(FRows, Length(FRows) + 1);
          FRows[Length(FRows) - 1] := I;
        end;
    end;
end;

procedure TCitationDesk.RecalcStats_;
var
  I, Sum: Integer;
begin
  FHighCount := 0;
  FMediumCount := 0;
  FLowCount := 0;
  Sum := 0;
  for I := 0 to Length(FFindings) - 1 do
    begin
      if FFindings[I].Severity = '高' then
          Inc(FHighCount)
      else if FFindings[I].Severity = '中' then
          Inc(FMediumCount)
      else
          Inc(FLowCount);
      Inc(Sum, FFindings[I].Points);
    end;
  FScore := Max(0, 100 - Sum);
end;

function TCitationDesk.SummaryOf_(const S: string; MaxChars: Integer): string;
var
  T: string;
begin
  T := StringReplace(S, sLineBreak, ' ', [rfReplaceAll]);
  T := StringReplace(T, #13, ' ', [rfReplaceAll]);
  T := StringReplace(T, #10, ' ', [rfReplaceAll]);
  Result := Trim(T);
  if (MaxChars > 0) and (U8Count_(Result) > MaxChars) then
      Result := U8Copy_(Result, MaxChars) + '…';
end;

{ The table has one screen per row: a short tag tells the reader what to do next and
  the full sentence lives in the evidence card.  Long advice text in a cell is what
  forced a horizontal scrollbar and clipped the last column. }
function TCitationDesk.AdviceTagOf_(const Kind_: string): string;
begin
  if Kind_ = '正文引用缺失' then
      Result := '补条目'
  else if Kind_ = '未被引用' then
      Result := '补引用'
  else if Kind_ = '重复文献' then
      Result := '去重'
  else if Kind_ = '字段缺失' then
      Result := '补字段'
  else if Kind_ = '年份不一致' then
      Result := '核年份'
  else if Kind_ = '作者不一致' then
      Result := '核作者'
  else if Kind_ = '作者未匹配' then
      Result := '补文献'
  else
      Result := '见详情';
end;

function TCitationDesk.EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TCitationDesk.FindingIndex_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FRows)) then
      Result := -1
  else
      Result := FRows[Row];
end;

function TCitationDesk.Title: string;
begin
  Result := '参考文献核对台';
end;

function TCitationDesk.Headline: string;
begin
  Result := '一篇稿子查三件事：正文引的文献在不在、文献表的条目有没有被引、年份作者编号对不对';
end;

function TCitationDesk.InfoText: string;
begin
  Result :=
    '演示内容：解析正文中的数字引用 [n]、[n,m]、[n-m] 和作者-年份标注，再解析参考文献表的作者、标题、期刊、年份和 DOI，逐条比对。' + sLineBreak +
    '检查项：正文引用缺失、文献未被引用、年份不一致、作者不一致、标题或 DOI 重复、作者/年份/期刊字段缺失。' + sLineBreak +
    '交互说明：点任意一行看引用句、文献原文、诊断和修改建议；输入框可填关注词（如 缺失, 年份），只保留相关问题；打开文件替换稿子并重新核查；“重置”恢复默认稿。' + sLineBreak +
    '计算来源：Z.NLP.Tokenizer 分句分词 + 引文编号扩展 + 文献元数据解析 + 标题/DOI 归一化。' + sLineBreak +
    '价值点：投稿前、编辑部初审、论文归档前，把“引用和文献表对不上”变成可逐条修改的清单。' + sLineBreak +
    '导出：CSV 含问题类型、对象、严重度、证据、建议和扣分。';
end;

function TCitationDesk.InputSample: string;
begin
  Result := '缺失, 年份';
end;

function TCitationDesk.FileFilter: string;
begin
  Result := 'Manuscript text (*.txt)|*.txt|All files (*.*)|*.*';
end;

procedure TCitationDesk.LoadDefault;
var
  Err: string;
  FileName: string;
begin
  GStage := 'load default';
  FReady := False;
  FError := '';
  FWatch := nil;
  FSourceDir := ExeFolderOf_;
  FSourceName := DATA_STEM + 'manuscript.txt';
  FileName := FSourceDir + FSourceName;
  if not ParseManuscript_(FileName, Err) then
    begin
      FError := Err;
      Exit;
    end;
  FReady := True;
  GStage := 'loaded default';
end;

procedure TCitationDesk.LoadFile(const FileName: string);
var
  Err: string;
begin
  GStage := 'load file';
  if ParseManuscript_(FileName, Err) then
    begin
      FSourceName := ExtractFileName(FileName);
      FWatch := nil;
      FReady := True;
      FError := '';
    end
  else
    begin
      FReady := False;
      FError := Err;
    end;
end;

procedure TCitationDesk.ProcessInput(const Text: string);
var
  A: array[0..31] of string;
  I, N: Integer;
begin
  SplitList_(Text, A, N);
  SetLength(FWatch, N);
  for I := 0 to N - 1 do
      FWatch[I] := A[I];
  ApplyFilter_;
end;

procedure TCitationDesk.Run_;
begin
  GStage := 'audit';
  ParseCitations_;
  SetLength(FFindings, 0);
  AuditCitations_;
  AuditRefs_;
  AuditDuplicates_;
  AuditMetadata_;
  SortFindings_;
  ApplyFilter_;
  RecalcStats_;
  GStage := 'audited';
end;

function TCitationDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TCitationDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  Result.Caption := '';
  Result.Value := '';
  Result.Detail := '';
  case Index of
    0:
      begin
        Result.Caption := '正文引用';
        Result.Value := Format('%d 处', [FCitationCount]);
        Result.Detail := '数字引用 + 作者-年份';
      end;
    1:
      begin
        Result.Caption := '参考文献';
        Result.Value := Format('%d 条', [Length(FRefs)]);
        Result.Detail := '编号条目';
      end;
    2:
      begin
        Result.Caption := '问题项';
        Result.Value := Format('%d 个', [Length(FFindings)]);
        Result.Detail := Format('高 %d · 中 %d', [FHighCount, FMediumCount]);
      end;
    3:
      begin
        Result.Caption := '健康分';
        Result.Value := Format('%d / 100', [FScore]);
        Result.Detail := Format('扣分 %d', [100 - FScore]);
      end;
  end;
end;

function TCitationDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TCitationDesk.Column(const Index: Integer): TDeskColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '问题'; Result.Width := 1.30; end;
    1: begin Result.Title := '对象'; Result.Width := 0.70; end;
    2: begin Result.Title := '严重度'; Result.Width := 0.65; end;
    3: begin Result.Title := '证据'; Result.Width := 3.30; end;
    4: begin Result.Title := '建议'; Result.Width := 1.75; end;
    5: begin Result.Title := '扣分'; Result.Width := 0.55; end;
  end;
end;

function TCitationDesk.RowCount: Integer;
begin
  Result := Length(FRows);
end;

function TCitationDesk.Cell(const Row, Col: Integer): string;
var
  K: Integer;
  F: TFinding;
begin
  Result := '';
  K := FindingIndex_(Row);
  if K < 0 then
      Exit;
  F := FFindings[K];
  case Col of
    0: Result := F.Kind_;
    1: Result := F.Object_;
    2: Result := F.Severity;
    3: Result := SummaryOf_(F.Evidence, 20);
    4: Result := AdviceTagOf_(F.Kind_);
    5: Result := IntToStr(F.Points);
  end;
end;

function TCitationDesk.Detail(const Row: Integer): string;
var
  K: Integer;
  F: TFinding;
begin
  Result := '';
  K := FindingIndex_(Row);
  if K < 0 then
      Exit;
  F := FFindings[K];
  Result :=
    Format('【问题】%s · %s（扣 %d）', [F.Kind_, F.Severity, F.Points]) + sLineBreak +
    '【对象】' + F.Object_ + sLineBreak +
    '【诊断】' + F.Detail + sLineBreak + sLineBreak +
    '【证据】' + F.Evidence + sLineBreak + sLineBreak +
    '【建议】' + F.Advice + sLineBreak +
    Format('【批次】%d 处引用 · %d 条文献 · %d 个问题 · 健康分 %d / 100',
      [FCitationCount, Length(FRefs), Length(FFindings), FScore]);
end;

function TCitationDesk.BarCount: Integer;
begin
  Result := 6;
end;

function TCitationDesk.Bar(const Index: Integer): TDeskBarItem;
var
  I, A, B, C, D, E, F, MaxCount: Integer;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 1;
  A := 0; B := 0; C := 0; D := 0; E := 0; F := 0;
  for I := 0 to Length(FFindings) - 1 do
    begin
      if FFindings[I].Kind_ = '正文引用缺失' then
          Inc(A)
      else if FFindings[I].Kind_ = '未被引用' then
          Inc(B)
      else if ContainsAny_(FFindings[I].Kind_, '年份|作者') then
          Inc(C)
      else if FFindings[I].Kind_ = '重复文献' then
          Inc(D)
      else if FFindings[I].Kind_ = '字段缺失' then
          Inc(E)
      else
          Inc(F);
    end;
  MaxCount := Max(1, Max(Max(A, B), Max(Max(C, D), Max(E, F))));
  Result.MaxValue := MaxCount;
  case Index of
    0: begin Result.Label_ := '引用缺失'; Result.Value := A; end;
    1: begin Result.Label_ := '未被引用'; Result.Value := B; end;
    2: begin Result.Label_ := '年份/作者'; Result.Value := C; end;
    3: begin Result.Label_ := '重复文献'; Result.Value := D; end;
    4: begin Result.Label_ := '字段缺失'; Result.Value := E; end;
    5: begin Result.Label_ := '其他'; Result.Value := F; end;
  end;
  Result.Detail := Format('%d 项', [Result.Value]);
end;

function TCitationDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
var
  L: TStringList;
  I: Integer;
  F: TFinding;
begin
  Result := False;
  Message_ := '';
  if Length(FRows) = 0 then
    begin
      Message_ := 'no rows';
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('"问题","对象","严重度","证据","建议","扣分"');
    for I := 0 to Length(FRows) - 1 do
      begin
        F := FFindings[FRows[I]];
        L.Add(Format('"%s","%s","%s","%s","%s","%d"',
          [EscapeCsv_(F.Kind_), EscapeCsv_(F.Object_), EscapeCsv_(F.Severity),
           EscapeCsv_(F.Evidence), EscapeCsv_(F.Advice), F.Points]));
      end;
    Result := SaveUtf8Lines_(FileName, L) and FileExists(FileName);
    Message_ := IntToStr(Length(FRows)) + ' rows';
  finally
    L.Free;
  end;
end;

function TCitationDesk.RowOfObject_(const Kind_, Object_: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FRows) - 1 do
      if (FFindings[FRows[I]].Kind_ = Kind_) and
         (FFindings[FRows[I]].Object_ = Object_) then
          Exit(I);
end;

function TCitationDesk.KindOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Kind_;
end;

function TCitationDesk.ObjectOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Object_;
end;

function TCitationDesk.SeverityOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Severity;
end;

function TCitationDesk.PointsOfRow_(const Row: Integer): Integer;
begin
  if FindingIndex_(Row) < 0 then
      Result := 0
  else
      Result := FFindings[FRows[Row]].Points;
end;

function TCitationDesk.DetailOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Detail;
end;

function TCitationDesk.EvidenceOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Evidence;
end;

function TCitationDesk.AdviceOfRow_(const Row: Integer): string;
begin
  if FindingIndex_(Row) < 0 then
      Result := ''
  else
      Result := FFindings[FRows[Row]].Advice;
end;

function TCitationDesk.RefNumOf_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := 0
  else
      Result := FRefs[Index].Num;
end;

function TCitationDesk.RefAuthorOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := ''
  else
      Result := FRefs[Index].Author;
end;

function TCitationDesk.RefTitleOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := ''
  else
      Result := FRefs[Index].Title;
end;

function TCitationDesk.RefYearOf_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := 0
  else
      Result := FRefs[Index].Year;
end;

function TCitationDesk.RefVenueOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := ''
  else
      Result := FRefs[Index].Venue;
end;

function TCitationDesk.RefDOIOF_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := ''
  else
      Result := FRefs[Index].DOI;
end;

function TCitationDesk.RefMissingOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FRefs)) then
      Result := ''
  else
      Result := FRefs[Index].Missing;
end;

function TCitationDesk.CitationNumOf_(const Index: Integer): Integer;
begin
  if (Index < 0) or (Index >= Length(FCitations)) then
      Result := 0
  else
      Result := FCitations[Index].Num;
end;

function TCitationDesk.CitationKindOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FCitations)) then
      Result := ''
  else
      Result := FCitations[Index].Kind_;
end;

function TCitationDesk.WatchCount_: Integer;
begin
  Result := Length(FWatch);
end;

function TCitationDesk.GroupCount_: Integer;
begin
  Result := Length(FFindings);
end;

function TCitationDesk.GetRefTotal_: Integer;
begin
  Result := Length(FRefs);
end;

function TCitationDesk.GetCount_: Integer;
begin
  Result := Length(FFindings);
end;

end.
