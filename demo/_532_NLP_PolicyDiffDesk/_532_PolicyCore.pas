{
  Demo 532 - policy revision diff desk, core.

  One policy, two versions.  Every clause is aligned old-to-new by article number
  and title, then classified as unchanged / renumbered / reworded / changed /
  added / deleted, with a named rule deciding the impact:

    obligation   may -> must, or the reverse            high / medium
    numbers      deadline, money, ratio, article dates  high / medium / low
    scope        an added population or case            medium
    penalty      warning -> termination                 high
    procedure    oral -> written                        medium

  Points are 12 / 5 / 2 for high / medium / low, capped at 100.

  Why the port is not a transliteration: the Delphi original ran with UnicodeString
  and compared single characters.  Under FPC a `string` is UTF-8 bytes, so every
  `Ch = '，'`, `S[J] = '日'` and `Copy(Line, P + 1, ...)` in the original silently
  fails.  All character work here is byte-length aware: separators are matched as
  multi-byte sequences, string surgery advances by the delimiter's byte length,
  and similarity is computed on a decoded UnicodeString so one glyph is one edit.
}

unit _532_PolicyCore;

{ No source code page directive here, on purpose.  With one, the compiler tags
  source literals as CP_UTF8 while TStringList hands back text tagged CP_NONE;
  every Pos/compare then runs through CP_ACP and the bytes never match.  Without
  it both sides are raw UTF-8 bytes and comparisons are byte compares, which is
  what the whole unit assumes.  All text here is UTF-8 bytes, tag or no tag. }
{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tokenizer, Z.NLP.Env;

const
  POLICY_LIMIT = 120;
  POLICY_HIGH_POINTS = 12;
  POLICY_MEDIUM_POINTS = 5;
  POLICY_LOW_POINTS = 2;
  POLICY_HIGH_GATE = 60;
  POLICY_REVIEW_GATE = 30;

type
  TPolicyClause = record
    Code: string;
    Title: string;
    Text: string;
  end;
  TClauseArray = array of TPolicyClause;

  TPolicyDoc = record
    Code: string;
    Name: string;
    Version: string;
    Effective: string;
    Clauses: TClauseArray;
  end;

  TDiffRow = record
    OldCode: string;
    NewCode: string;
    Title: string;
    OldText: string;
    NewText: string;
    Kind: string;
    Impact: string;
    Reason: string;
    Evidence: string;
    Tags: string;
    Points: Integer;
    SortKey: Double;
  end;
  TDiffArray = array of TDiffRow;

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

  TPolicyDesk = class
  private
    FTokenizer: TNLP_Tokenizer;
    FTokenizerReady: Boolean;
    FHasLexicon: Boolean;
    FBase: TPolicyDoc;
    FRevised: TPolicyDoc;
    FAllRows: TDiffArray;
    FRows: TDiffArray;
    FWatch: TStrArray;
    FSourceDir: string;
    FSourceName: string;
    FReady: Boolean;
    FError: string;
    FHighCount: Integer;
    FMediumCount: Integer;
    FLowCount: Integer;
    FUnchangedCount: Integer;
    FAddedCount: Integer;
    FDeletedCount: Integer;
    FScore: Integer;

    procedure EnsureAnalyzer;
    procedure SplitList_(const S: string; var A: TStrArray);
    function ContainsAny_(const Text, Pattern: string): Boolean;
    function AppendPart_(const Base, Part: string): string;
    function Normalize_(const S: string): string;
    function Levenshtein_(const A, B: UnicodeString): Integer;
    function Similarity_(const A, B: string): Double;
    function ImpactRank_(const S: string): Integer;
    function PointsOf_(const Impact: string): Integer;
    procedure AddFlag_(var D: TDiffRow; const Impact_, Reason_, Evidence_: string);
    function TokenNum_(const Token: string): Double;
    function TokenUnit_(const Token: string): string;
    function NumberTokens_(const S: string): TStrArray;
    function SameTokenSet_(const A, B: TStrArray): Boolean;
    function AllDown_(const A, B: TStrArray): Boolean;
    function AllUp_(const A, B: TStrArray): Boolean;
    function AllDeadline_(const A: TStrArray): Boolean;
    function AllMoney_(const A: TStrArray): Boolean;
    function NumberEvidence_(const A, B: TStrArray): string;
    function JoinArray_(const A: TStrArray): string;
    function TermsOf_(const S: string): TStrArray;
    function TermDelta_(const OldText, NewText: string): string;
    procedure AppendRow_(var Rows: TDiffArray; const D: TDiffRow);
    procedure AddPair_(const O, N: TPolicyClause; const OldIndex, NewIndex: Integer);
    procedure AddDeleted_(const O: TPolicyClause; const OldIndex: Integer);
    procedure AddAdded_(const N: TPolicyClause; const NewIndex: Integer);
    function ParsePolicyFile_(const FileName: string; out D: TPolicyDoc;
      out Err: string): Boolean;
    procedure CompareAll;
    procedure ApplyWatch_;
    procedure RecalcStats_;
    function SummaryOf_(const S: string): string;
    { One CSV cell: quotes doubled, line breaks flattened so a record stays on one
      physical line. }
    function EscapeCsv_(const S: string): string;
  public
    constructor Create;
    destructor Destroy; override;

    function Title: string;
    function Headline: string;
    function InfoText: string;
    function InputSample: string;

    procedure LoadDefault;
    function LoadPolicyFile(const FileName: string): Boolean;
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

    { Row index whose new (or old) article code matches, -1 when absent. }
    function RowOfCode(const Code: string): Integer;
    { Row with this new code and this status; an added article shares its number
      with the pair that took the old one, so the status has to be part of the
      lookup. }
    function RowOf_(const NewCode, Kind: string): Integer;
    { Points of one row, so a check never parses a formatted cell. }
    function PointsOfRow_(const Row: Integer): Integer;
    function KindOfRow_(const Row: Integer): string;

    { Declared above the properties that read them: FPC resolves accessors at the
      point of declaration, Delphi does not. }
    function GetBaseCount_: Integer;
    function GetRevisedCount_: Integer;
    function GetAllRowCount_: Integer;
    function GetWatchCount_: Integer;

    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceDir_: string read FSourceDir;
    property SourceName_: string read FSourceName;
    property BaseCount_: Integer read GetBaseCount_;
    property RevisedCount_: Integer read GetRevisedCount_;
    property HighCount_: Integer read FHighCount;
    property MediumCount_: Integer read FMediumCount;
    property LowCount_: Integer read FLowCount;
    property UnchangedCount_: Integer read FUnchangedCount;
    property AddedCount_: Integer read FAddedCount;
    property DeletedCount_: Integer read FDeletedCount;
    property Score_: Integer read FScore;
    property AllRowCount_: Integer read GetAllRowCount_;
    property WatchCount_: Integer read GetWatchCount_;
    property ReqTerms: Integer read GetWatchCount_;
    { True when the frequency table was found: only then are the term deltas real
      words rather than a char-level approximation. }
    property LexiconReady_: Boolean read FHasLexicon;
  end;

{ Folder of the running exe, with a trailing delimiter. }
function ExeFolderOf_: string;
{ Side artefact of the running exe: <folder>\<exe base>_<Suffix>. }
function SideFile_(const Suffix: string): string;
{ UTF-8 bytes of a Z wide string. }
function U8_(const S: USystemString): string;

var
  GStage: string = '';

implementation

const
  POLICY_SUFFIX_OLD = 'policy_old';
  POLICY_SUFFIX_NEW = 'policy_new';

function ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_' + Suffix;
end;

function U8_(const S: USystemString): string;
var
  U: UTF8String;
begin
  U := UTF8Encode(S);
  { Copy the bytes instead of assigning the UTF8String: assignment would convert
    CP_UTF8 to CP_ACP and hand back GBK bytes that match nothing. }
  SetLength(Result, Length(U));
  if Length(U) > 0 then
      Move(U[1], Result[1], Length(U));
end;

{ String choice without pulling the UI kit into the core. }
function IfThen_(const ATest: Boolean; const AYes, ANo: string): string;
begin
  if ATest then
      Result := AYes
  else
      Result := ANo;
end;

{ Byte length of the UTF-8 character starting at P, clamped to the string. }
function CharLen_(const S: string; const P: Integer): Integer;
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

{ Number of characters, not bytes. }
function CharCount_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Inc(Result);
      Inc(P, CharLen_(S, P));
    end;
end;

{ Whole characters only: the first AMax characters of S, plus an ellipsis when the
  rest was dropped.  A byte cut splits a 3-byte glyph and the font paints a box. }
function CutChars_(const S: string; const AMax: Integer): string;
var
  P, N: Integer;
begin
  if CharCount_(S) <= AMax then
      Exit(S);
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < AMax) do
    begin
      Inc(P, CharLen_(S, P));
      Inc(N);
    end;
  Result := Copy(S, 1, P - 1) + '…';
end;

constructor TPolicyDesk.Create;
begin
  inherited Create;
  GStage := 'tokenizer';
  FTokenizer := TNLP_Tokenizer.Create;
  FTokenizer.SegMode := nkmMaxMatch;
  FTokenizer.KeepPunctuation := False;
  FTokenizer.KeepNumber := True;
  FTokenizer.DropStopWord := True;
  FTokenizer.LowerASCII := True;
  FWatch := nil;
  GStage := '';
end;

destructor TPolicyDesk.Destroy;
begin
  if FTokenizer <> nil then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

function TPolicyDesk.GetBaseCount_: Integer;
begin
  Result := Length(FBase.Clauses);
end;

function TPolicyDesk.GetRevisedCount_: Integer;
begin
  Result := Length(FRevised.Clauses);
end;

function TPolicyDesk.GetAllRowCount_: Integer;
begin
  Result := Length(FAllRows);
end;

function TPolicyDesk.GetWatchCount_: Integer;
begin
  Result := Length(FWatch);
end;

function TPolicyDesk.Title: string;
begin
  Result := '制度修订对照台';
end;

function TPolicyDesk.Headline: string;
begin
  Result := '同一份制度改版：哪一条从可以变成应当，时限、金额、处罚和适用范围动了多少，证据句在哪';
end;

function TPolicyDesk.InfoText: string;
begin
  Result :=
    '用途：把新旧两版制度按条号与标题三轮对齐，逐条给出未变、条号调整、修改、新增、删除，' +
    '并保留旧句与新句。' + sLineBreak +
    '规则：义务词、数值与单位、处罚词、适用范围与流程各由一条具名规则判定，不是黑箱打分。' +
    sLineBreak +
    '路径：点任一行看旧文、新文、证据与术语增删；输入框填关注词可只看相关条款。';
end;

function TPolicyDesk.InputSample: string;
begin
  Result := '报销, 审批';
end;

{ The lexicon lives next to the exe; without it the tokenizer still runs, it just
  has no frequency table and the term delta comes back empty rather than wrong. }
procedure TPolicyDesk.EnsureAnalyzer;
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
    begin
      FTokenizer.LoadFreqFile_(FreqFile);
      FHasLexicon := True;
    end;
  FTokenizerReady := True;
end;

{ Splits on , ， / 、 ; ； | - the CJK separators are three bytes each, so they are
  matched as byte sequences; a byte compare against '，' never fires. }
procedure TPolicyDesk.SplitList_(const S: string; var A: TStrArray);
var
  I, Start, Step: Integer;
  T: string;
  IsSep: Boolean;
begin
  SetLength(A, 0);
  Start := 1;
  I := 1;
  while I <= Length(S) do
    begin
      Step := CharLen_(S, I);
      IsSep := (Copy(S, I, Step) = ',') or (Copy(S, I, Step) = '，') or
        (Copy(S, I, Step) = '/') or (Copy(S, I, Step) = '、') or
        (Copy(S, I, Step) = ';') or (Copy(S, I, Step) = '；') or
        (Copy(S, I, Step) = '|');
      if IsSep then
        begin
          T := Trim(Copy(S, Start, I - Start));
          if T <> '' then
            begin
              SetLength(A, Length(A) + 1);
              A[Length(A) - 1] := T;
            end;
          Start := I + Step;
        end;
      Inc(I, Step);
    end;
  T := Trim(Copy(S, Start, MaxInt));
  if T <> '' then
    begin
      SetLength(A, Length(A) + 1);
      A[Length(A) - 1] := T;
    end;
end;

function TPolicyDesk.ContainsAny_(const Text, Pattern: string): Boolean;
var
  A: TStrArray;
  I: Integer;
begin
  Result := False;
  SplitList_(Pattern, A);
  for I := 0 to Length(A) - 1 do
      if Pos(A[I], Text) > 0 then
          Exit(True);
end;

function TPolicyDesk.AppendPart_(const Base, Part: string): string;
begin
  if Part = '' then
      Result := Base
  else if Base = '' then
      Result := Part
  else
      Result := Base + '、' + Part;
end;

{ Digits, lower-cased ASCII letters and CJK ideographs only, so punctuation and
  spacing differences do not read as a text change.  Decoding to UnicodeString
  first is what makes "one glyph = one character" true here. }
function TPolicyDesk.Normalize_(const S: string): string;
var
  W: UnicodeString;
  I: Integer;
  C: WideChar;
  Out_: UnicodeString;
  U: UTF8String;
begin
  W := UTF8Decode(S);
  Out_ := '';
  for I := 1 to Length(W) do
    begin
      C := W[I];
      if (C >= '0') and (C <= '9') then
          Out_ := Out_ + C
      else if ((C >= 'A') and (C <= 'Z')) or ((C >= 'a') and (C <= 'z')) then
          Out_ := Out_ + WideChar(Ord(LowerCase(Char(C))))
      else if Ord(C) >= $4E00 then
          Out_ := Out_ + C;
    end;
  U := UTF8Encode(Out_);
  SetLength(Result, Length(U));
  if Length(U) > 0 then
      Move(U[1], Result[1], Length(U));
end;

{ Character-level edit distance on the decoded text. }
function TPolicyDesk.Levenshtein_(const A, B: UnicodeString): Integer;
var
  LA, LB, I, J, Cost: Integer;
  Prev, Cur: array of Integer;
  Tmp: array of Integer;
begin
  LA := Length(A);
  LB := Length(B);
  if LA = 0 then
      Exit(LB);
  if LB = 0 then
      Exit(LA);
  SetLength(Prev, LB + 1);
  SetLength(Cur, LB + 1);
  for J := 0 to LB do
      Prev[J] := J;
  for I := 1 to LA do
    begin
      Cur[0] := I;
      for J := 1 to LB do
        begin
          if A[I] = B[J] then
              Cost := 0
          else
              Cost := 1;
          Cur[J] := Min(Prev[J] + 1, Min(Cur[J - 1] + 1, Prev[J - 1] + Cost));
        end;
      Tmp := Prev;
      Prev := Cur;
      Cur := Tmp;
    end;
  Result := Prev[LB];
end;

function TPolicyDesk.Similarity_(const A, B: string): Double;
var
  WA, WB: UnicodeString;
  MaxLen, Dist: Integer;
begin
  WA := UTF8Decode(A);
  WB := UTF8Decode(B);
  MaxLen := Max(Length(WA), Length(WB));
  if MaxLen = 0 then
      Exit(1.0);
  Dist := Levenshtein_(WA, WB);
  Result := 1.0 - (Dist / MaxLen);
  if Result < 0 then
      Result := 0;
end;

function TPolicyDesk.ImpactRank_(const S: string): Integer;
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

function TPolicyDesk.PointsOf_(const Impact: string): Integer;
begin
  if Impact = '高' then
      Result := POLICY_HIGH_POINTS
  else if Impact = '中' then
      Result := POLICY_MEDIUM_POINTS
  else if Impact = '低' then
      Result := POLICY_LOW_POINTS
  else
      Result := 0;
end;

procedure TPolicyDesk.AddFlag_(var D: TDiffRow;
  const Impact_, Reason_, Evidence_: string);
begin
  if Reason_ = '' then
      Exit;
  if D.Reason = '' then
      D.Reason := Reason_
  else if Pos(Reason_, D.Reason) = 0 then
      D.Reason := D.Reason + '、' + Reason_;
  D.Tags := AppendPart_(D.Tags, Reason_);
  if Evidence_ <> '' then
    begin
      if D.Evidence = '' then
          D.Evidence := Evidence_
      else if Pos(Evidence_, D.Evidence) = 0 then
          D.Evidence := D.Evidence + '；' + Evidence_;
    end;
  if ImpactRank_(Impact_) > ImpactRank_(D.Impact) then
      D.Impact := Impact_;
end;

function TPolicyDesk.TokenNum_(const Token: string): Double;
var
  I: Integer;
  S: string;
begin
  S := '';
  I := 1;
  while (I <= Length(Token)) and
    (((Token[I] >= '0') and (Token[I] <= '9')) or (Token[I] = '.')) do
    begin
      S := S + Token[I];
      Inc(I);
    end;
  if S = '' then
      Result := 0
  else
      Result := StrToFloatDef(S, 0);
end;

function TPolicyDesk.TokenUnit_(const Token: string): string;
var
  I: Integer;
begin
  I := 1;
  while (I <= Length(Token)) and
    (((Token[I] >= '0') and (Token[I] <= '9')) or (Token[I] = '.')) do
      Inc(I);
  Result := Copy(Token, I, MaxInt);
end;

{ Number + unit tokens: 3 日, 5000 元, 30%, 5 个工作日.  The unit test compares the
  whole byte sequence at a character boundary, which is why the 3-byte units work
  here while the original single-byte compares never matched. }
function TPolicyDesk.NumberTokens_(const S: string): TStrArray;
var
  I, J, L, Start, Step: Integer;
  Num, U: string;

  function UnitAt(const At: Integer): string;
  const
    UNITS: array[0..10] of string = ('个工作日', '工作日', '万元', '个月',
      '日', '天', '元', '万', '%', '月', '年');
  var
    K, L2: Integer;
  begin
    Result := '';
    for K := Low(UNITS) to High(UNITS) do
      begin
        L2 := Length(UNITS[K]);
        if Copy(S, At, L2) = UNITS[K] then
          begin
            Result := UNITS[K];
            Exit;
          end;
      end;
    if (At <= Length(S)) then
      begin
        L2 := CharLen_(S, At);
        if (Copy(S, At, L2) = '次') or (Copy(S, At, L2) = '人') then
            Result := Copy(S, At, L2);
      end;
  end;

begin
  SetLength(Result, 0);
  L := Length(S);
  I := 1;
  while I <= L do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          Start := I;
          while (I <= L) and (S[I] >= '0') and (S[I] <= '9') do
              Inc(I);
          Num := Copy(S, Start, I - Start);
          J := I;
          while (J <= L) and (S[J] = ' ') do
              Inc(J);
          U := UnitAt(J);
          if U <> '' then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[Length(Result) - 1] := Num + U;
              Step := Length(U);
              I := J + Step;
            end;
        end
      else
          Inc(I);
    end;
end;

function TPolicyDesk.SameTokenSet_(const A, B: TStrArray): Boolean;
var
  I, J: Integer;
  Found: Boolean;
begin
  if Length(A) <> Length(B) then
      Exit(False);
  for I := 0 to Length(A) - 1 do
    begin
      Found := False;
      for J := 0 to Length(B) - 1 do
          if A[I] = B[J] then
            begin
              Found := True;
              Break;
            end;
      if not Found then
          Exit(False);
    end;
  Result := True;
end;

function TPolicyDesk.AllDown_(const A, B: TStrArray): Boolean;
var
  I, N: Integer;
  Down, Up: Boolean;
begin
  Down := False;
  Up := False;
  N := Min(Length(A), Length(B));
  for I := 0 to N - 1 do
    begin
      if TokenUnit_(A[I]) <> TokenUnit_(B[I]) then
          Continue;
      if TokenNum_(B[I]) < TokenNum_(A[I]) then
          Down := True
      else if TokenNum_(B[I]) > TokenNum_(A[I]) then
          Up := True;
    end;
  Result := Down and (not Up);
end;

function TPolicyDesk.AllUp_(const A, B: TStrArray): Boolean;
var
  I, N: Integer;
  Down, Up: Boolean;
begin
  Down := False;
  Up := False;
  N := Min(Length(A), Length(B));
  for I := 0 to N - 1 do
    begin
      if TokenUnit_(A[I]) <> TokenUnit_(B[I]) then
          Continue;
      if TokenNum_(B[I]) < TokenNum_(A[I]) then
          Down := True
      else if TokenNum_(B[I]) > TokenNum_(A[I]) then
          Up := True;
    end;
  Result := Up and (not Down);
end;

function TPolicyDesk.AllDeadline_(const A: TStrArray): Boolean;
var
  I: Integer;
  U: string;
begin
  if Length(A) = 0 then
      Exit(False);
  for I := 0 to Length(A) - 1 do
    begin
      U := TokenUnit_(A[I]);
      if (Pos('日', U) = 0) and (Pos('月', U) = 0) and (Pos('年', U) = 0) then
          Exit(False);
    end;
  Result := True;
end;

function TPolicyDesk.AllMoney_(const A: TStrArray): Boolean;
var
  I: Integer;
  U: string;
begin
  if Length(A) = 0 then
      Exit(False);
  for I := 0 to Length(A) - 1 do
    begin
      U := TokenUnit_(A[I]);
      if (Pos('元', U) = 0) and (Pos('%', U) = 0) then
          Exit(False);
    end;
  Result := True;
end;

function TPolicyDesk.JoinArray_(const A: TStrArray): string;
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

function TPolicyDesk.NumberEvidence_(const A, B: TStrArray): string;
var
  I: Integer;
begin
  if Length(A) = Length(B) then
    begin
      Result := '';
      for I := 0 to Length(A) - 1 do
        begin
          if A[I] <> B[I] then
            begin
              if Result <> '' then
                  Result := Result + '；';
              Result := Result + A[I] + ' → ' + B[I];
            end;
        end;
      if Result <> '' then
          Exit;
    end;
  Result := '旧 ' + JoinArray_(A) + ' / 新 ' + JoinArray_(B);
end;

{ Tokenize one clause and split the result on single spaces.  U.Text arrives as a
  wide string; going through UTF8 keeps the tokens intact. }
function TPolicyDesk.TermsOf_(const S: string): TStrArray;
var
  U: TUPascalString;
  T: string;
  I, Step, Start: Integer;
begin
  SetLength(Result, 0);
  if Trim(S) = '' then
      Exit;
  EnsureAnalyzer;
  GStage := 'terms';
  U := FTokenizer.TokenizeText_(TUPascalString(S));
  T := U8_(U.Text);
  GStage := '';
  Start := 1;
  I := 1;
  while I <= Length(T) + 1 do
    begin
      if (I > Length(T)) or (T[I] = ' ') then
        begin
          if I > Start then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[Length(Result) - 1] := Copy(T, Start, I - Start);
            end;
          Start := I + 1;
          Step := 1;
        end
      else
          Step := CharLen_(T, I);
      Inc(I, Step);
    end;
end;

function TPolicyDesk.TermDelta_(const OldText, NewText: string): string;
var
  O, N: TStrArray;
  I, J: Integer;
  Added, Removed: string;
  Found: Boolean;
begin
  O := TermsOf_(OldText);
  N := TermsOf_(NewText);
  Added := '';
  Removed := '';
  for I := 0 to Length(N) - 1 do
    begin
      if CharCount_(N[I]) < 2 then
          Continue;
      Found := False;
      for J := 0 to Length(O) - 1 do
          if N[I] = O[J] then
            begin
              Found := True;
              Break;
            end;
      if (not Found) and (Pos(N[I], Added) = 0) then
          Added := AppendPart_(Added, N[I]);
    end;
  for I := 0 to Length(O) - 1 do
    begin
      if CharCount_(O[I]) < 2 then
          Continue;
      Found := False;
      for J := 0 to Length(N) - 1 do
          if O[I] = N[J] then
            begin
              Found := True;
              Break;
            end;
      if (not Found) and (Pos(O[I], Removed) = 0) then
          Removed := AppendPart_(Removed, O[I]);
    end;
  Result := '';
  if Added <> '' then
      Result := '新增 ' + CutChars_(Added, 9);
  if Removed <> '' then
    begin
      if Result <> '' then
          Result := Result + '；';
      Result := Result + '删除 ' + CutChars_(Removed, 9);
    end;
  if Result = '' then
      Result := '无显著术语增删';
end;

procedure TPolicyDesk.AppendRow_(var Rows: TDiffArray; const D: TDiffRow);
begin
  SetLength(Rows, Length(Rows) + 1);
  Rows[Length(Rows) - 1] := D;
end;

procedure TPolicyDesk.AddPair_(const O, N: TPolicyClause;
  const OldIndex, NewIndex: Integer);
var
  D: TDiffRow;
  Sim: Double;
  OldN, NewN: string;
  OT, NT: TStrArray;
  Impact, Reason, Evidence: string;
begin
  D.OldCode := O.Code;
  D.NewCode := N.Code;
  D.Title := N.Title;
  if D.Title = '' then
      D.Title := O.Title;
  D.OldText := O.Text;
  D.NewText := N.Text;
  D.SortKey := NewIndex;
  D.Kind := '修改';
  D.Impact := '';
  D.Reason := '';
  D.Evidence := '';
  D.Tags := '';
  D.Points := 0;

  OldN := Normalize_(O.Text);
  NewN := Normalize_(N.Text);
  if (OldN = NewN) and (Normalize_(O.Title) = Normalize_(N.Title)) then
    begin
      if O.Code = N.Code then
        begin
          D.Kind := '未变';
          D.Impact := '无';
          D.Reason := '—';
          D.Evidence := '文本一致';
          D.Points := 0;
        end
      else
        begin
          D.Kind := '条号调整';
          D.Impact := '低';
          D.Reason := '条号调整';
          D.Evidence := O.Code + ' → ' + N.Code;
          D.Points := POLICY_LOW_POINTS;
        end;
      AppendRow_(FAllRows, D);
      Exit;
    end;

  Sim := Similarity_(OldN, NewN);
  if OldN = NewN then
    begin
      D.Kind := '标题调整';
      AddFlag_(D, '低', '标题调整', '标题：' + O.Title + ' → ' + N.Title);
    end
  else if Sim >= 0.80 then
      D.Kind := '措辞调整'
  else
      D.Kind := '修改';

  if O.Code <> N.Code then
      AddFlag_(D, '低', '条号调整', O.Code + ' → ' + N.Code);

  { 1. Obligation words.  May becoming must is the change readers miss. }
  if (ContainsAny_(N.Text, '应当|必须|不得|严禁|不予|不再|未经批准') and
      not ContainsAny_(O.Text, '应当|必须|不得|严禁|不予|不再|未经批准')) then
      AddFlag_(D, '高', '义务收紧',
        Format('旧：%s / 新：%s', [O.Code + ' 未含强制词', N.Code + ' 含应当/必须/不得等']))
  else if (ContainsAny_(O.Text, '应当|必须|不得|严禁') and
    not ContainsAny_(N.Text, '应当|必须|不得|严禁')) then
      AddFlag_(D, '中', '要求放宽', '强制词改为非强制表述');

  { 2. Numbers.  Only number+unit tokens are compared, so article numbers and
    dates do not pollute the delta; 2025-01-01 carries no 日/年 unit and is
    ignored. }
  OT := NumberTokens_(O.Text);
  NT := NumberTokens_(N.Text);
  if (Length(OT) > 0) and (Length(NT) > 0) and (not SameTokenSet_(OT, NT)) then
    begin
      Evidence := NumberEvidence_(OT, NT);
      Impact := '中';
      Reason := '数值调整';
      if Pos('生效', O.Title + N.Title) > 0 then
        begin
          Impact := '低';
          Reason := '生效日期调整';
        end
      else if AllDeadline_(OT) and AllDeadline_(NT) then
        begin
          if AllDown_(OT, NT) then
            begin
              Impact := '高';
              Reason := '时限缩短';
            end
          else if AllUp_(OT, NT) then
            begin
              Impact := '中';
              Reason := '时限放宽';
            end;
        end
      else if AllMoney_(OT) and AllMoney_(NT) then
        begin
          if (Pos('标准', O.Title + N.Title) > 0) or
            (Pos('补助', O.Title + N.Title) > 0) or
            (Pos('餐补', O.Title + N.Title) > 0) or
            (Pos('住宿', O.Title + N.Title) > 0) then
              Reason := '标准下调'
          else
            begin
              Impact := '高';
              Reason := '金额/比例调整';
            end;
        end;
      AddFlag_(D, Impact, Reason, Evidence);
    end;

  { 3. Scope: an added population is a real compliance change. }
  if (Pos('劳务派遣', N.Text) > 0) and (Pos('劳务派遣', O.Text) = 0) then
      AddFlag_(D, '中', '范围扩大', '新增“劳务派遣人员”');
  if (Pos('绕行', N.Text) > 0) and (Pos('绕行', O.Text) = 0) then
      AddFlag_(D, '中', '情形扩大', '新增“绕行”情形');

  { 4. Penalty: a warning becoming termination is not a wording change. }
  if (Pos('解除劳动合同', N.Text) > 0) and (Pos('警告', O.Text) > 0) and
    (Pos('解除劳动合同', O.Text) = 0) then
      AddFlag_(D, '高', '处罚加重', '警告 → 解除劳动合同');

  { 5. Procedure: oral reporting becoming written reporting. }
  if (Pos('口头', O.Text) > 0) and (Pos('书面', N.Text) > 0) then
      AddFlag_(D, '中', '流程收紧', '口头 → 书面');

  if D.Impact = '' then
    begin
      if Sim >= 0.80 then
        begin
          D.Impact := '低';
          D.Reason := '措辞调整';
        end
      else
        begin
          D.Impact := '中';
          D.Reason := '整条改写';
        end;
      D.Evidence := Format('文本相似度 %.0f%%', [Sim * 100]);
    end;
  if D.Reason = '' then
      D.Reason := D.Kind;
  if D.Evidence = '' then
      D.Evidence := Format('文本相似度 %.0f%%', [Sim * 100]);
  if (D.Kind = '措辞调整') or (D.Kind = '标题调整') then
      D.Kind := '修改';
  D.Points := PointsOf_(D.Impact);
  AppendRow_(FAllRows, D);
end;

procedure TPolicyDesk.AddDeleted_(const O: TPolicyClause; const OldIndex: Integer);
var
  D: TDiffRow;
begin
  D.OldCode := O.Code;
  D.NewCode := '';
  D.Title := O.Title;
  D.OldText := O.Text;
  D.NewText := '';
  D.Kind := '删除';
  D.Impact := '高';
  D.Reason := '删除条款';
  D.Evidence := '删除：' + SummaryOf_(O.Text);
  D.Tags := '删除条款';
  D.Points := POLICY_HIGH_POINTS;
  D.SortKey := OldIndex - 0.5;
  AppendRow_(FAllRows, D);
end;

procedure TPolicyDesk.AddAdded_(const N: TPolicyClause; const NewIndex: Integer);
var
  D: TDiffRow;
begin
  D.OldCode := '';
  D.NewCode := N.Code;
  D.Title := N.Title;
  D.OldText := '';
  D.NewText := N.Text;
  D.Kind := '新增';
  D.Impact := '中';
  D.Reason := '新增条款';
  D.Evidence := '新增：' + SummaryOf_(N.Text);
  D.Tags := '新增条款';
  if ContainsAny_(N.Text, '审计|绩效|处罚|考核') then
    begin
      D.Impact := '高';
      D.Reason := '新增考核/审计';
    end;
  D.Points := PointsOf_(D.Impact);
  D.SortKey := NewIndex;
  AppendRow_(FAllRows, D);
end;

{ Header lines are key: value; after 正文: each line is 编号|标题|正文.
  The delimiter length is used, not P + 1: '：' is three bytes and the original
  advanced one, which cut the value's first glyph. }
function TPolicyDesk.ParsePolicyFile_(const FileName: string;
  out D: TPolicyDoc; out Err: string): Boolean;
var
  L: TStringList;
  I, P, P2, BodyAt, D1, D2: Integer;
  Line_, Key_, Val_: string;
  C: TPolicyClause;
begin
  Result := False;
  Err := '';
  D.Code := '';
  D.Name := '';
  D.Version := '';
  D.Effective := '';
  SetLength(D.Clauses, 0);
  if not FileExists(FileName) then
    begin
      Err := 'missing policy: ' + ExtractFileName(FileName);
      Exit;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    BodyAt := -1;
    for I := 0 to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        P := Pos('：', Line_);
        D1 := Length('：');
        P2 := Pos(':', Line_);
        if (P2 > 0) and ((P = 0) or (P2 < P)) then
          begin
            P := P2;
            D1 := 1;
          end;
        if P = 0 then
            Continue;
        Key_ := Trim(Copy(Line_, 1, P - 1));
        Val_ := Trim(Copy(Line_, P + D1, MaxInt));
        if Key_ = '制度编号' then
            D.Code := Val_
        else if Key_ = '制度名称' then
            D.Name := Val_
        else if Key_ = '版本' then
            D.Version := Val_
        else if Key_ = '生效日期' then
            D.Effective := Val_
        else if (Key_ = '正文') or (Key_ = '条款') then
          begin
            BodyAt := I + 1;
            Break;
          end;
      end;
    if BodyAt < 0 then
        BodyAt := 0;
    for I := BodyAt to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        P := Pos('|', Line_);
        if P = 0 then
            Continue;
        D2 := Pos('|', Copy(Line_, P + 1, MaxInt));
        if D2 = 0 then
            Continue;
        D2 := D2 + P;
        C.Code := Trim(Copy(Line_, 1, P - 1));
        C.Title := Trim(Copy(Line_, P + 1, D2 - P - 1));
        C.Text := Trim(Copy(Line_, D2 + 1, MaxInt));
        if (C.Code = '') or (C.Text = '') then
            Continue;
        SetLength(D.Clauses, Length(D.Clauses) + 1);
        D.Clauses[Length(D.Clauses) - 1] := C;
        if Length(D.Clauses) >= POLICY_LIMIT then
            Break;
      end;
  finally
    L.Free;
  end;
  if D.Code = '' then
      D.Code := ChangeFileExt(ExtractFileName(FileName), '');
  if D.Name = '' then
      D.Name := ExtractFileName(FileName);
  if Length(D.Clauses) = 0 then
    begin
      Err := 'empty policy body: ' + ExtractFileName(FileName);
      Exit;
    end;
  Result := True;
end;

{ Three alignment passes, most specific first, so appended and renumbered
  articles do not turn into a wall of false changes:
    1. same article number and same title;
    2. same title, article renumbered;
    3. same article number, different title or body.
  Anything left over is a real deletion or addition. }
procedure TPolicyDesk.CompareAll;
var
  I, J: Integer;
  UsedOld, UsedNew: array of Boolean;
  T: TDiffRow;
begin
  SetLength(FAllRows, 0);
  SetLength(UsedOld, Length(FBase.Clauses));
  SetLength(UsedNew, Length(FRevised.Clauses));
  for I := 0 to Length(UsedOld) - 1 do
      UsedOld[I] := False;
  for I := 0 to Length(UsedNew) - 1 do
      UsedNew[I] := False;

  for I := 0 to Length(FBase.Clauses) - 1 do
    for J := 0 to Length(FRevised.Clauses) - 1 do
      if (not UsedOld[I]) and (not UsedNew[J]) and
        (FBase.Clauses[I].Code = FRevised.Clauses[J].Code) and
        (Normalize_(FBase.Clauses[I].Title) = Normalize_(FRevised.Clauses[J].Title)) then
        begin
          AddPair_(FBase.Clauses[I], FRevised.Clauses[J], I, J);
          UsedOld[I] := True;
          UsedNew[J] := True;
          Break;
        end;

  for I := 0 to Length(FBase.Clauses) - 1 do
    if not UsedOld[I] then
      for J := 0 to Length(FRevised.Clauses) - 1 do
        if (not UsedNew[J]) and
          (Normalize_(FBase.Clauses[I].Title) = Normalize_(FRevised.Clauses[J].Title)) then
          begin
            AddPair_(FBase.Clauses[I], FRevised.Clauses[J], I, J);
            UsedOld[I] := True;
            UsedNew[J] := True;
            Break;
          end;

  for I := 0 to Length(FBase.Clauses) - 1 do
    if not UsedOld[I] then
      for J := 0 to Length(FRevised.Clauses) - 1 do
        if (not UsedNew[J]) and
          (FBase.Clauses[I].Code = FRevised.Clauses[J].Code) then
          begin
            AddPair_(FBase.Clauses[I], FRevised.Clauses[J], I, J);
            UsedOld[I] := True;
            UsedNew[J] := True;
            Break;
          end;

  for I := 0 to Length(UsedOld) - 1 do
      if not UsedOld[I] then
          AddDeleted_(FBase.Clauses[I], I + 1);
  for J := 0 to Length(UsedNew) - 1 do
      if not UsedNew[J] then
          AddAdded_(FRevised.Clauses[J], J + 1);

  { Stable insertion sort by document position; ties keep the arrival order so two
    runs cannot swap rows. }
  for I := 1 to Length(FAllRows) - 1 do
    begin
      T := FAllRows[I];
      J := I - 1;
      while (J >= 0) and (FAllRows[J].SortKey > T.SortKey) do
        begin
          FAllRows[J + 1] := FAllRows[J];
          Dec(J);
        end;
      FAllRows[J + 1] := T;
    end;
  ApplyWatch_;
  RecalcStats_;
end;

procedure TPolicyDesk.ApplyWatch_;
var
  I, J: Integer;
  Hit: Boolean;
  T: string;
begin
  SetLength(FRows, 0);
  for I := 0 to Length(FAllRows) - 1 do
    begin
      Hit := Length(FWatch) = 0;
      if not Hit then
        begin
          T := FAllRows[I].Title + ' ' + FAllRows[I].OldText + ' ' +
            FAllRows[I].NewText + ' ' + FAllRows[I].Tags;
          for J := 0 to Length(FWatch) - 1 do
              if Pos(FWatch[J], T) > 0 then
                begin
                  Hit := True;
                  Break;
                end;
        end;
      if Hit then
          AppendRow_(FRows, FAllRows[I]);
    end;
end;

procedure TPolicyDesk.RecalcStats_;
var
  I, Sum: Integer;
begin
  FHighCount := 0;
  FMediumCount := 0;
  FLowCount := 0;
  FUnchangedCount := 0;
  FAddedCount := 0;
  FDeletedCount := 0;
  Sum := 0;
  for I := 0 to Length(FAllRows) - 1 do
    begin
      if FAllRows[I].Kind = '新增' then
          Inc(FAddedCount);
      if FAllRows[I].Kind = '删除' then
          Inc(FDeletedCount);
      if FAllRows[I].Impact = '高' then
          Inc(FHighCount)
      else if FAllRows[I].Impact = '中' then
          Inc(FMediumCount)
      else if FAllRows[I].Impact = '低' then
          Inc(FLowCount)
      else
          Inc(FUnchangedCount);
      Inc(Sum, FAllRows[I].Points);
    end;
  FScore := Min(100, Sum);
end;

function TPolicyDesk.SummaryOf_(const S: string): string;
var
  T: string;
begin
  T := StringReplace(S, sLineBreak, ' ', [rfReplaceAll]);
  T := StringReplace(T, #13, ' ', [rfReplaceAll]);
  T := StringReplace(T, #10, ' ', [rfReplaceAll]);
  Result := CutChars_(Trim(T), 36);
end;

procedure TPolicyDesk.LoadDefault;
var
  Err: string;
  OldFile, NewFile: string;
begin
  GStage := 'load: side files';
  FReady := False;
  FError := '';
  FWatch := nil;
  { Both versions travel beside the exe under the exe's own prefix, so the folder
    can be copied anywhere.  A run straight out of the repository falls back to
    the shipped corpus. }
  OldFile := SideFile_(POLICY_SUFFIX_OLD) + '.txt';
  NewFile := SideFile_(POLICY_SUFFIX_NEW) + '.txt';
  FSourceDir := ExtractFileDir(OldFile);
  FSourceName := ExtractFileName(OldFile);
  if not FileExists(OldFile) then
    begin
      if NLP_DataRoot_.Text <> '' then
        begin
          FSourceDir := IncludeTrailingPathDelimiter(NLP_DataRoot_.Text) +
            'corpus\policy_demo';
          OldFile := IncludeTrailingPathDelimiter(FSourceDir) +
            POLICY_SUFFIX_OLD + '.txt';
          NewFile := IncludeTrailingPathDelimiter(FSourceDir) +
            POLICY_SUFFIX_NEW + '.txt';
          FSourceName := POLICY_SUFFIX_OLD + '.txt';
        end;
    end;
  GStage := 'load: old ' + ExtractFileName(OldFile);
  if not ParsePolicyFile_(OldFile, FBase, Err) then
    begin
      FError := Err;
      Exit;
    end;
  GStage := 'load: new ' + ExtractFileName(NewFile);
  if not ParsePolicyFile_(NewFile, FRevised, Err) then
    begin
      FError := Err;
      Exit;
    end;
  FReady := True;
  GStage := '';
end;

function TPolicyDesk.LoadPolicyFile(const FileName: string): Boolean;
var
  D: TPolicyDoc;
  Err: string;
begin
  Result := ParsePolicyFile_(FileName, D, Err);
  if Result then
    begin
      FRevised := D;
      FSourceName := ExtractFileName(FileName);
      FReady := True;
      FError := '';
      FWatch := nil;
      CompareAll;
    end
  else
    begin
      FReady := False;
      FError := Err;
    end;
end;

procedure TPolicyDesk.ProcessInput(const Text: string);
var
  A: TStrArray;
  I: Integer;
begin
  SplitList_(Text, A);
  SetLength(FWatch, Length(A));
  for I := 0 to Length(A) - 1 do
      FWatch[I] := A[I];
  ApplyWatch_;
  RecalcStats_;
end;

procedure TPolicyDesk.Run_;
begin
  if not FReady then
      Exit;
  GStage := 'compare';
  CompareAll;
  GStage := '';
end;

function TPolicyDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TPolicyDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '条款';
        Result.Value := Format('%d → %d', [Length(FBase.Clauses),
          Length(FRevised.Clauses)]);
        Result.Detail := '旧版 → 新版';
      end;
    1:
      begin
        Result.Caption := '实质变化';
        Result.Value := IntToStr(FHighCount + FMediumCount);
        Result.Detail := Format('高 %d + 中 %d', [FHighCount, FMediumCount]);
      end;
    2:
      begin
        Result.Caption := '高风险';
        Result.Value := IntToStr(FHighCount);
        Result.Detail := Format('新增 %d · 删除 %d', [FAddedCount, FDeletedCount]);
      end;
    3:
      begin
        Result.Caption := '变更分';
        Result.Value := Format('%d / 100', [FScore]);
        Result.Detail := Format('关注命中 %d / 总 %d', [Length(FRows), Length(FAllRows)]);
      end;
  end;
end;

function TPolicyDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TPolicyDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    { Weights, not pixels: the form turns them into widths that sum exactly to the
      grid.  条款 has to hold 第二十条（新）, 变化 the longest rule list, and 新条款
      the most text, because that column is what a reader scans first. }
    0: begin Result.Title := '条款'; Result.Width := 1.02; end;
    1: begin Result.Title := '标题'; Result.Width := 0.92; end;
    2: begin Result.Title := '状态'; Result.Width := 0.60; end;
    3: begin Result.Title := '变化'; Result.Width := 1.62; end;
    4: begin Result.Title := '影响'; Result.Width := 0.56; end;
    5: begin Result.Title := '新条款'; Result.Width := 2.20; end;
  end;
end;

function TPolicyDesk.RowCount: Integer;
begin
  Result := Length(FRows);
end;

function TPolicyDesk.Cell(const Row, Col: Integer): string;
var
  D: TDiffRow;
  Code: string;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FRows)) then
      Exit;
  D := FRows[Row];
  Code := D.NewCode;
  if Code = '' then
      Code := D.OldCode;
  { '·旧' / '·新' rather than the fuller '（旧）': at 1240 px the 条款 column holds
    seven glyphs and the closing bracket was the eighth, which the grid simply
    clipped.  The status column already says 删除 / 新增; this is only the hint. }
  if D.Kind = '删除' then
      Code := Code + '·旧'
  else if D.Kind = '新增' then
      Code := Code + '·新';
  case Col of
    0: Result := Code;
    1: Result := D.Title;
    2: Result := D.Kind;
    3:
      begin
        { A renumber has no rule to name, so the cell shows the move itself rather
          than repeating the status word. }
        if D.Kind = '条号调整' then
            Result := IfThen_(D.OldCode = '', '—', D.OldCode) + ' → ' +
              IfThen_(D.NewCode = '', '—', D.NewCode)
        else
          begin
            Result := D.Reason;
            if Result = '' then
                Result := '—';
          end;
      end;
    4:
      begin
        if D.Impact = '无' then
            Result := '无'
        else
            Result := Format('%s · %d', [D.Impact, D.Points]);
      end;
    5:
      begin
        if D.NewText <> '' then
            Result := SummaryOf_(D.NewText)
        else
            Result := '（已删除）' + SummaryOf_(D.OldText);
      end;
  end;
end;

function TPolicyDesk.Detail(const Row: Integer): string;
var
  D: TDiffRow;
  OldLine, NewLine, TermLine: string;

  function OrDash_(const S: string): string;
  begin
    if S = '' then
        Result := '—'
    else
        Result := S;
  end;

begin
  Result := '';
  if (Row < 0) or (Row >= Length(FRows)) then
      Exit;
  D := FRows[Row];
  if D.OldText = '' then
      OldLine := '（无，旧版没有这一条）'
  else
      OldLine := D.OldText;
  if D.NewText = '' then
      NewLine := '（已删除，新版没有这一条）'
  else
      NewLine := D.NewText;
  if (D.OldText = '') or (D.NewText = '') or (D.OldText = D.NewText) then
      TermLine := '—'
  else
      TermLine := TermDelta_(D.OldText, D.NewText);

  { Six blocks, no batch line: the KPI strip already carries the batch totals and a
    duplicated line pushed the term block off the memo at 980x620.  The row's own
    points are repeated here; the batch score is not, for the same reason. }
  Result :=
    Format('【条款】%s → %s · %s', [OrDash_(D.OldCode), OrDash_(D.NewCode),
      D.Title]) + sLineBreak +
    Format('【状态】%s · %s · %d 分', [D.Kind, OrDash_(D.Impact), D.Points]) +
    sLineBreak +
    '【原因】' + OrDash_(D.Reason) + sLineBreak +
    '【旧】' + OldLine + sLineBreak +
    '【新】' + NewLine + sLineBreak +
    '【证据】' + OrDash_(D.Evidence) + sLineBreak +
    '【术语】' + TermLine;
end;

function TPolicyDesk.BarCount: Integer;
begin
  Result := 6;
end;

function TPolicyDesk.Bar(const Index: Integer): TDeskBarItem;
var
  I, A, D, O, N, L, U, MaxCount: Integer;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 1;
  A := 0; D := 0; O := 0; N := 0; L := 0; U := 0;
  for I := 0 to Length(FAllRows) - 1 do
    begin
      if FAllRows[I].Kind = '新增' then
          Inc(A)
      else if FAllRows[I].Kind = '删除' then
          Inc(D)
      else if ContainsAny_(FAllRows[I].Reason, '义务|范围|情形|处罚|流程') then
          Inc(O)
      else if ContainsAny_(FAllRows[I].Reason, '时限|金额|标准|数值|日期') then
          Inc(N)
      else if FAllRows[I].Impact = '低' then
          Inc(L)
      else if FAllRows[I].Impact = '无' then
          Inc(U);
    end;
  MaxCount := Max(1, Max(Max(A, D), Max(Max(O, N), Max(L, U))));
  Result.MaxValue := MaxCount;
  case Index of
    0: begin Result.Label_ := '新增'; Result.Value := A; end;
    1: begin Result.Label_ := '删除'; Result.Value := D; end;
    2: begin Result.Label_ := '义务/情形'; Result.Value := O; end;
    3: begin Result.Label_ := '时限/金额'; Result.Value := N; end;
    4: begin Result.Label_ := '措辞/条号'; Result.Value := L; end;
    5: begin Result.Label_ := '未变'; Result.Value := U; end;
  end;
  Result.Detail := Format('%.0f 条', [Result.Value]);
end;

function TPolicyDesk.EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TPolicyDesk.ExportCsv(const FileName: string;
  out Message_: string): Boolean;
var
  L: TStringList;
  I: Integer;
  D: TDiffRow;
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
    L.Add('"条款号","标题","状态","变化","影响","分值","证据","旧条款","新条款","术语差集"');
    for I := 0 to Length(FRows) - 1 do
      begin
        D := FRows[I];
        L.Add(Format('"%s","%s","%s","%s","%s","%d","%s","%s","%s","%s"',
          [EscapeCsv_(IfThen_(D.NewCode = '', D.OldCode, D.NewCode)),
           EscapeCsv_(D.Title), EscapeCsv_(D.Kind), EscapeCsv_(D.Reason),
           EscapeCsv_(D.Impact), D.Points, EscapeCsv_(D.Evidence),
           EscapeCsv_(D.OldText), EscapeCsv_(D.NewText),
           EscapeCsv_(IfThen_((D.OldText = '') or (D.NewText = ''), '—',
             TermDelta_(D.OldText, D.NewText)))]));
      end;
    L.SaveToFile(FileName);
    Result := FileExists(FileName);
    Message_ := IntToStr(Length(FRows)) + ' rows';
  finally
    L.Free;
  end;
end;

function TPolicyDesk.RowOfCode(const Code: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FRows) - 1 do
    if (FRows[I].NewCode = Code) or (FRows[I].OldCode = Code) then
        Exit(I);
end;

function TPolicyDesk.RowOf_(const NewCode, Kind: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FRows) - 1 do
    if (FRows[I].NewCode = NewCode) and (FRows[I].Kind = Kind) then
        Exit(I);
end;

function TPolicyDesk.PointsOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FRows)) then
      Result := -1
  else
      Result := FRows[Row].Points;
end;

function TPolicyDesk.KindOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= Length(FRows)) then
      Result := ''
  else
      Result := FRows[Row].Kind;
end;

end.
