{
  Demo 533 - cross-document fact consistency desk, core.

  A project pack is written by several people over several months: proposal, budget,
  schedule, review deck, press release, acceptance request.  Each file is internally
  reasonable, yet the same indicator can carry different numbers, and nobody can
  diff six documents by hand.  This unit turns the prose into an indicator table:

    * sentences are split and matched against a small indicator table, so every
      claim has a source sentence that can be shown next to the conflict;
    * money, year-month, months, counts, area, percent, person and state are
      normalized into one comparable value per kind (money -> wan yuan,
      time -> year-month, months -> month, count -> ge, area -> wan square metres,
      percent -> plain number), so "1,200 万元" and "1200万元" collapse to one value;
    * grouping and conflict are explicit set operations: one group per indicator,
      conflict when the set of values has more than one member, points from the
      indicator's severity (high 8 / medium 4 / low 1), consistency score = 100 - points.

  Nothing here is a model score: every number is traceable to a rule below, and the
  self-test pins the shipped six documents row by row.

  Data contract
  -------------
  Documents are plain UTF-8 text next to the exe, named
  _533_NLP_CrossDocDesk_data_DOC-NN.txt.  Header lines are "key: value" (文档编号 /
  文档名称 / 日期), after "正文:" every line is body text.  Opening another file
  appends one more document to the pack and re-runs every indicator; reset returns
  to the shipped six.  Only the exe's own folder is ever read.
}

unit _533_CrossDocCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, StrUtils,
  Z.Core, Z.NLP.Tokenizer, Z.NLP.Env, Z.UPascalStrings;

const
  { One pack holds at most twelve documents; beyond that the table stops being a
    "which two files disagree" conversation. }
  CROSSDOC_LIMIT = 12;
  FACT_HIGH_POINTS = 8;
  FACT_MEDIUM_POINTS = 4;
  FACT_LOW_POINTS = 1;
  { Side files carry the exe prefix so a demo folder is self-describing, and the
    default pack is found by this stem only - a stray extra file cannot join it. }
  DATA_STEM = '_533_NLP_CrossDocDesk_data_DOC-';

type
  TDocRec = record
    Code: string;
    Name: string;
    Date_: string;
    Text: string;
  end;

  TFactSpec = record
    Key: string;
    Label_: string;
    Category: string;
    Pattern: string;
    Kind_: string;
    Impact: string;
  end;

  TFactClaim = record
    DocCode: string;
    DocName: string;
    Key: string;
    Label_: string;
    Category: string;
    Impact: string;
    Value: string;
    Display: string;
    Sentence: string;
  end;

  TFactGroup = record
    Key: string;
    Label_: string;
    Category: string;
    Impact: string;
    Status: string;
    ValueSummary: string;
    DocCount: Integer;
    DistinctCount: Integer;
    Points: Integer;
    Claims: array of TFactClaim;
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

  TCrossDocDesk = class
  private
    FTokenizer: TNLP_Tokenizer;
    FTokenizerReady: Boolean;
    FSpecs: array of TFactSpec;
    FDocs: array of TDocRec;
    FClaims: array of TFactClaim;
    FGroups: array of TFactGroup;
    FRows: array of Integer;
    FWatch: array of string;
    FSourceDir: string;
    FSourceName: string;
    FReady: Boolean;
    FError: string;
    FClaimsTotal: Integer;
    FConflictCount: Integer;
    FConsistentCount: Integer;
    FConflictPoints: Integer;
    FScore: Integer;

    procedure SetupSpecs;
    procedure AddSpec_(const Key, Label_, Category, Pattern, Kind_, Impact: string);
    procedure EnsureTokenizer;
    procedure SplitList_(const S: string; var A: array of string; out N: Integer);
    function ContainsAny_(const Text, Pattern: string): Boolean;
    function ImpactRank_(const S: string): Integer;
    function PointsOf_(const Impact: string): Integer;
    function SplitSentences_(const Text: string): TStringList;
    function ReadNumberAt_(const S: string; var I: Integer; out Value: Double): Boolean;
    function FirstMoney_(const S: string; out Value: Double; out Display: string): Boolean;
    function FindNumberUnit_(const S, Unit_: string; out Value: Double): Boolean;
    function FindYearMonth_(const S: string; out Value, Display: string): Boolean;
    function FindPerson_(const S: string; out Value: string): Boolean;
    function FindState_(const S, Kind_: string; out Value: string): Boolean;
    function TryExtract_(const S, Kind_: string; out Value, Display: string): Boolean;
    function HasClaim_(const DocCode, Key: string): Boolean;
    function ParseDocFile_(const FileName: string; out Doc: TDocRec;
      out Err: string): Boolean;
    procedure AddClaimsFromDoc_(const Doc: TDocRec);
    procedure RebuildGroups;
    procedure SortGroups;
    function GroupMatches_(const G: TFactGroup): Boolean;
    procedure ApplyFilter_;
    procedure RecalcStats_;
    function JoinDisplays_(const G: TFactGroup): string;
    function SummaryOf_(const S: string): string;
    function EscapeCsv_(const S: string): string;
    function GroupEvidence_(const G: TFactGroup): string;
    function GroupIndex_(const Row: Integer): Integer;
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

    { Row accessors the form's checks read instead of parsing cell text. }
    function RowOfKey_(const Key: string): Integer;
    function StatusOfRow_(const Row: Integer): string;
    function PointsOfRow_(const Row: Integer): Integer;
    function DocCountOfRow_(const Row: Integer): Integer;
    function DistinctOfRow_(const Row: Integer): Integer;
    function ValueSummaryOfRow_(const Row: Integer): string;
    function ClaimCountOfRow_(const Row: Integer): Integer;
    function ClaimDocOfRow_(const Row, Index: Integer): string;
    function ClaimValueOfRow_(const Row, Index: Integer): string;
    function ClaimSentenceOfRow_(const Row, Index: Integer): string;
    function DocCodeOf_(const Index: Integer): string;
    function DocNameOf_(const Index: Integer): string;
    function WatchCount_: Integer;
    function GetCount_: Integer;
    function GetDocTotal_: Integer;

    property Count_: Integer read GetCount_;
    property DocTotal_: Integer read GetDocTotal_;
    property ClaimsTotal_: Integer read FClaimsTotal;
    property ConflictCount_: Integer read FConflictCount;
    property ConsistentCount_: Integer read FConsistentCount;
    property Points_: Integer read FConflictPoints;
    property Score_: Integer read FScore;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSourceName;
    property SourceDir_: string read FSourceDir;
  end;

var
  GStage: string = 'boot';

{ The tokenizer speaks the library's own wide string type; the rest of this unit
  works in UTF-8 bytes.  Convert once, here. }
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
  { Copy the bytes instead of assigning the UTF8String: assignment would convert
    CP_UTF8 to CP_ACP and hand back GBK bytes that match nothing. }
  SetLength(Result, Length(U));
  if Length(U) > 0 then
      Move(U[1], Result[1], Length(U));
end;

{ Read a whole file as raw bytes.  Strings in this unit are UTF-8 byte strings, so
  no code page conversion is wanted anywhere - that is why this file carries no
  codepage directive at all.  A leading BOM is dropped so header keys compare cleanly. }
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

{ Write lines as UTF-8 with a BOM and CRLF endings, so the CSV opens in Excel with
  the Chinese headers intact. }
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

{ Count the characters, not the bytes: every length rule below is written in
  characters so a Chinese sentence behaves like its author expects. }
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

function U8Copy_(const S: string; const From_, Chars: Integer): string;
var
  P, N: Integer;
begin
  Result := '';
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < From_ - 1) do
    begin
      Inc(P, Utf8Step_(S, P));
      Inc(N);
    end;
  Result := '';
  N := 0;
  while (P <= Length(S)) and (N < Chars) do
    begin
      Result := Result + Copy(S, P, Utf8Step_(S, P));
      Inc(P, Utf8Step_(S, P));
      Inc(N);
    end;
end;

constructor TCrossDocDesk.Create;
begin
  inherited Create;
  GStage := 'create';
  FTokenizer := TNLP_Tokenizer.Create;
  FTokenizer.SegMode := nkmMaxMatch;
  FTokenizer.KeepPunctuation := False;
  FTokenizer.KeepNumber := True;
  FTokenizer.DropStopWord := True;
  FTokenizer.LowerASCII := True;
  SetupSpecs;
  FWatch := nil;
  GStage := 'created';
end;

destructor TCrossDocDesk.Destroy;
begin
  if FTokenizer <> nil then
      DisposeObject(FTokenizer);
  inherited Destroy;
end;

{ The lexicon is optional: the tokenizer is only used as a "is this a sentence"
  gate, so without the frequency table the desk still works, it just cannot tell a
  stop-word-only line from a real one. }
procedure TCrossDocDesk.EnsureTokenizer;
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

procedure TCrossDocDesk.AddSpec_(const Key, Label_, Category, Pattern,
  Kind_, Impact: string);
begin
  SetLength(FSpecs, Length(FSpecs) + 1);
  FSpecs[Length(FSpecs) - 1].Key := Key;
  FSpecs[Length(FSpecs) - 1].Label_ := Label_;
  FSpecs[Length(FSpecs) - 1].Category := Category;
  FSpecs[Length(FSpecs) - 1].Pattern := Pattern;
  FSpecs[Length(FSpecs) - 1].Kind_ := Kind_;
  FSpecs[Length(FSpecs) - 1].Impact := Impact;
end;

{ Twelve indicators, in the order the desk wants ties broken.  Severity is a
  deliberate editorial choice: a wrong investment figure or a wrong start date
  costs more than a wrong floor area. }
procedure TCrossDocDesk.SetupSpecs;
begin
  SetLength(FSpecs, 0);
  AddSpec_('total', '项目总投资', '金额', '项目总投资|总投资|投资总额', 'money', '高');
  AddSpec_('budget', '年度预算', '金额', '年度预算|项目预算', 'money', '高');
  AddSpec_('contract', '合同金额', '金额', '合同金额|合同总价', 'money', '高');
  AddSpec_('start', '开工时间', '时间', '开工|启动建设', 'ym', '高');
  AddSpec_('duration', '建设周期', '时间', '建设周期|项目工期|工期', 'months', '高');
  AddSpec_('coverage', '覆盖园区', '数量/面积', '覆盖|园区数量', 'count', '中');
  AddSpec_('area', '建筑面积', '数量/面积', '建筑面积|总建筑面积', 'area', '低');
  AddSpec_('person', '项目负责人', '人名', '项目负责人|项目经理', 'person', '高');
  AddSpec_('localization', '国产化率', '比例', '国产化率|国产化', 'percent', '中');
  AddSpec_('funds', '资金到位率', '比例', '资金到位率|到位率', 'percent', '无');
  AddSpec_('phase', '一期状态', '状态/结论', '一期工程|一期项目', 'phase', '中');
  AddSpec_('acceptance', '验收结论', '状态/结论', '验收结论|验收结果', 'acceptance', '无');
end;

{ Split a watch-word line at both ASCII and full-width separators, so a user can
  type "金额, 时间" or "金额、时间" and get the same filter. }
procedure TCrossDocDesk.SplitList_(const S: string; var A: array of string;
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

function TCrossDocDesk.ContainsAny_(const Text, Pattern: string): Boolean;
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

function TCrossDocDesk.ImpactRank_(const S: string): Integer;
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

function TCrossDocDesk.PointsOf_(const Impact: string): Integer;
begin
  if Impact = '高' then
      Result := FACT_HIGH_POINTS
  else if Impact = '中' then
      Result := FACT_MEDIUM_POINTS
  else if Impact = '低' then
      Result := FACT_LOW_POINTS
  else
      Result := 0;
end;

{ Sentence split at 。 ； ; and line breaks.  A fragment shorter than four characters
  is dropped: a lone heading or a stray unit is not a claim. }
function TCrossDocDesk.SplitSentences_(const Text: string): TStringList;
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

{ Reads one number at I, skipping thousands separators, and leaves I after it. }
function TCrossDocDesk.ReadNumberAt_(const S: string; var I: Integer;
  out Value: Double): Boolean;
var
  Num: string;
begin
  Num := '';
  while (I <= Length(S)) and
    (((S[I] >= '0') and (S[I] <= '9')) or (S[I] = '.') or (S[I] = ',')) do
    begin
      if S[I] <> ',' then
          Num := Num + S[I];
      Inc(I);
    end;
  if Num = '' then
      Exit(False);
  Result := TryStrToFloat(Num, Value);
end;

{ First money amount in the sentence, normalized to wan yuan.  Yuan is divided by
  10,000 and 亿元 multiplied, so all three spellings become one comparable value. }
function TCrossDocDesk.FirstMoney_(const S: string; out Value: Double;
  out Display: string): Boolean;
var
  I, J: Integer;
  U: string;
  V: Double;
begin
  Result := False;
  Value := 0;
  Display := '';
  I := 1;
  while I <= Length(S) do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          if not ReadNumberAt_(S, I, V) then
              Continue;
          J := I;
          while (J <= Length(S)) and (S[J] = ' ') do
              Inc(J);
          U := '';
          if Copy(S, J, 6) = '亿元' then
              U := '亿元'
          else if Copy(S, J, 6) = '万元' then
              U := '万元'
          else if (J <= Length(S)) and (S[J] = '元') then
              U := '元';
          if U = '' then
              Continue;
          if U = '亿元' then
              Value := V * 10000
          else if U = '万元' then
              Value := V
          else
              Value := V / 10000;
          if Abs(Value - Round(Value)) < 0.005 then
              Display := Format('%.0f 万元', [Value])
          else
              Display := Format('%.2f 万元', [Value]);
          Result := True;
          Exit;
        end
      else
          Inc(I);
    end;
end;

function TCrossDocDesk.FindNumberUnit_(const S, Unit_: string; out Value: Double): Boolean;
var
  I, J: Integer;
  V: Double;
  U: string;
begin
  Result := False;
  Value := 0;
  I := 1;
  while I <= Length(S) do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          if not ReadNumberAt_(S, I, V) then
              Continue;
          J := I;
          while (J <= Length(S)) and (S[J] = ' ') do
              Inc(J);
          U := Unit_;
          if (U = '%') and (J <= Length(S)) and (S[J] = '％') then
              U := '％';
          if Copy(S, J, Length(U)) = U then
            begin
              Value := V;
              Result := True;
              Exit;
            end;
        end
      else
          Inc(I);
    end;
end;

{ Year and month must appear together; a bare year is not a schedule claim. }
function TCrossDocDesk.FindYearMonth_(const S: string;
  out Value, Display: string): Boolean;
var
  I, J: Integer;
  Y, M: Double;
begin
  Result := False;
  Value := '';
  Display := '';
  I := 1;
  while I <= Length(S) do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          if not ReadNumberAt_(S, I, Y) then
              Continue;
          J := I;
          while (J <= Length(S)) and (S[J] = ' ') do
              Inc(J);
          if Copy(S, J, 3) = '年' then
            begin
              Inc(J, 3);
              while (J <= Length(S)) and (S[J] = ' ') do
                  Inc(J);
              if (J <= Length(S)) and (S[J] >= '0') and (S[J] <= '9') then
                begin
                  if ReadNumberAt_(S, J, M) then
                    begin
                      while (J <= Length(S)) and (S[J] = ' ') do
                          Inc(J);
                      if Copy(S, J, 3) = '月' then
                        begin
                          Value := Format('%.0f-%02.0f', [Y, M]);
                          Display := Format('%.0f 年 %.0f 月', [Y, M]);
                          Result := True;
                          Exit;
                        end;
                    end;
                end;
            end;
        end
      else
          Inc(I);
    end;
end;

{ True when a three-byte character at I is punctuation.  Needed because the name
  walker below counts characters, and a full-width comma is a three-byte character
  too: without this test 张伟，联系电话 1206 yields the name "张伟，联". }
function IsPunct3_(const S: string; const I: Integer): Boolean;
var
  C: string;
begin
  C := Copy(S, I, 3);
  Result := (C = '，') or (C = '、') or (C = '。') or (C = '；') or (C = '：') or
    (C = '（') or (C = '）') or (C = '“') or (C = '”') or (C = '‘') or (C = '’') or
    (C = '！') or (C = '？') or (C = '《') or (C = '》') or (C = '·');
end;

{ Two to four Chinese characters right after 项目负责人 / 项目经理.  Walks UTF-8
  sequences, so the width limit is in characters rather than bytes. }
function TCrossDocDesk.FindPerson_(const S: string; out Value: string): Boolean;
var
  P, I, Start, N: Integer;
  Key: string;
  Step_: Integer;
begin
  Result := False;
  Value := '';
  Key := '';
  P := Pos('项目负责人', S);
  if P > 0 then
      Key := '项目负责人'
  else
    begin
      P := Pos('项目经理', S);
      if P > 0 then
          Key := '项目经理';
    end;
  if Key = '' then
      Exit;
  I := P + Length(Key);
  while (I <= Length(S)) and
    ((S[I] = ' ') or (Copy(S, I, 3) = '：') or (S[I] = ':')) do
      Inc(I, Utf8Step_(S, I));
  Start := I;
  N := 0;
  while I <= Length(S) do
    begin
      Step_ := Utf8Step_(S, I);
      { Only three-byte sequences are Han characters; a digit, a Latin name or a
        punctuation mark ends the run, and so does the fifth character. }
      if (Step_ <> 3) or (N >= 4) or IsPunct3_(S, I) then
          Break;
      Inc(I, Step_);
      Inc(N);
    end;
  if N < 2 then
      Exit;
  Value := Copy(S, Start, I - Start);
  Result := True;
end;

function TCrossDocDesk.FindState_(const S, Kind_: string; out Value: string): Boolean;
begin
  Result := False;
  Value := '';
  if Kind_ = 'phase' then
    begin
      if Pos('已投运', S) > 0 then
          Value := '已投运'
      else if Pos('在建', S) > 0 then
          Value := '在建';
    end
  else
    begin
      { 未通过 must be tested first: it contains 通过. }
      if Pos('未通过', S) > 0 then
          Value := '未通过'
      else if Pos('通过', S) > 0 then
          Value := '通过';
    end;
  Result := Value <> '';
end;

function TCrossDocDesk.TryExtract_(const S, Kind_: string;
  out Value, Display: string): Boolean;
var
  V: Double;
begin
  Value := '';
  Display := '';
  if Kind_ = 'money' then
    begin
      Result := FirstMoney_(S, V, Display);
      if Result then
          Value := Format('%.2f', [V]);
    end
  else if Kind_ = 'ym' then
      Result := FindYearMonth_(S, Value, Display)
  else if Kind_ = 'months' then
    begin
      Result := FindNumberUnit_(S, '个月', V);
      if Result then
        begin
          Value := Format('%.0f', [V]);
          Display := Format('%.0f 个月', [V]);
        end;
    end
  else if Kind_ = 'count' then
    begin
      Result := FindNumberUnit_(S, '个', V);
      if Result then
        begin
          Value := Format('%.0f', [V]);
          Display := Format('%.0f 个', [V]);
        end;
    end
  else if Kind_ = 'area' then
    begin
      Result := FindNumberUnit_(S, '万平方米', V);
      if Result then
        begin
          Value := Format('%.2f', [V]);
          Display := Format('%.1f 万平方米', [V]);
        end;
    end
  else if Kind_ = 'percent' then
    begin
      Result := FindNumberUnit_(S, '%', V);
      if Result then
        begin
          Value := Format('%.0f', [V]);
          Display := Format('%.0f%%', [V]);
        end;
    end
  else if Kind_ = 'person' then
    begin
      Result := FindPerson_(S, Value);
      Display := Value;
    end
  else if (Kind_ = 'phase') or (Kind_ = 'acceptance') then
    begin
      Result := FindState_(S, Kind_, Value);
      Display := Value;
    end
  else
      Result := False;
end;

function TCrossDocDesk.HasClaim_(const DocCode, Key: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Length(FClaims) - 1 do
      if (FClaims[I].DocCode = DocCode) and (FClaims[I].Key = Key) then
          Exit(True);
end;

function TCrossDocDesk.ParseDocFile_(const FileName: string; out Doc: TDocRec;
  out Err: string): Boolean;
var
  Raw: string;
  L: TStringList;
  I, P, BodyAt: Integer;
  Line_, Key_, Val_, Body: string;
begin
  Result := False;
  Err := '';
  Doc.Code := '';
  Doc.Name := '';
  Doc.Date_ := '';
  Doc.Text := '';
  if not FileExists(FileName) then
    begin
      Err := 'missing document: ' + ExtractFileName(FileName);
      Exit;
    end;
  Raw := LoadRawText_(FileName);
  L := TStringList.Create;
  try
    L.Text := Raw;
    BodyAt := -1;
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
        Val_ := Trim(Copy(Line_, P + 1, MaxInt));
        if Key_ = '文档编号' then
            Doc.Code := Val_
        else if Key_ = '文档名称' then
            Doc.Name := Val_
        else if Key_ = '日期' then
            Doc.Date_ := Val_
        else if (Key_ = '正文') or (Key_ = '内容') then
          begin
            BodyAt := I + 1;
            Break;
          end;
      end;
    if BodyAt < 0 then
        BodyAt := 0;
    Body := '';
    for I := BodyAt to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        if Body <> '' then
            Body := Body + sLineBreak;
        Body := Body + Line_;
      end;
  finally
    L.Free;
  end;
  Doc.Text := Trim(Body);
  if Doc.Code = '' then
      Doc.Code := ChangeFileExt(ExtractFileName(FileName), '');
  if Doc.Name = '' then
      Doc.Name := ExtractFileName(FileName);
  if Doc.Text = '' then
    begin
      Err := 'empty document body: ' + ExtractFileName(FileName);
      Exit;
    end;
  GStage := 'parsed ' + Doc.Code;
  Result := True;
end;

{ One claim per document per indicator: the first sentence that carries both the
  indicator keyword and a parsable value wins.  Later mentions inside the same
  document are deliberately ignored - a document that contradicts itself is a
  different (and larger) problem than a pack that disagrees. }
procedure TCrossDocDesk.AddClaimsFromDoc_(const Doc: TDocRec);
var
  Sentences: TStringList;
  I, J: Integer;
  C: TFactClaim;
  Value, Display: string;
  Tokens: TUPascalString;
begin
  EnsureTokenizer;
  Sentences := SplitSentences_(Doc.Text);
  try
    for I := 0 to Sentences.Count - 1 do
      begin
        { The tokenizer is used as a cheap "is this a real sentence" gate: a line
          of punctuation or a lone number must not become a fact claim. }
        Tokens := FTokenizer.TokenizeText_(TUPascalString(Sentences[I]));
        if Trim(U8_(Tokens.Text)) = '' then
            Continue;
        for J := 0 to Length(FSpecs) - 1 do
          if (not HasClaim_(Doc.Code, FSpecs[J].Key)) and
             ContainsAny_(Sentences[I], FSpecs[J].Pattern) and
             TryExtract_(Sentences[I], FSpecs[J].Kind_, Value, Display) then
            begin
              C.DocCode := Doc.Code;
              C.DocName := Doc.Name;
              C.Key := FSpecs[J].Key;
              C.Label_ := FSpecs[J].Label_;
              C.Category := FSpecs[J].Category;
              C.Impact := FSpecs[J].Impact;
              C.Value := Value;
              C.Display := Display;
              C.Sentence := U8Copy_(Trim(Sentences[I]), 1, 60);
              SetLength(FClaims, Length(FClaims) + 1);
              FClaims[Length(FClaims) - 1] := C;
            end;
      end;
  finally
    Sentences.Free;
  end;
end;

{ Regroup from scratch: one group per indicator, distinct values decide conflict.
  Impact of a conflicted group is the worst severity among its claims, so a
  medium indicator cannot hide a high-severity document. }
procedure TCrossDocDesk.RebuildGroups;
var
  I, J, K: Integer;
  G: TFactGroup;
  Vals: TStringList;
  C: TFactClaim;
  MaxImpact: string;
begin
  GStage := 'rebuild';
  SetLength(FClaims, 0);
  for I := 0 to Length(FDocs) - 1 do
      AddClaimsFromDoc_(FDocs[I]);

  SetLength(FGroups, 0);
  for I := 0 to Length(FClaims) - 1 do
    begin
      C := FClaims[I];
      J := -1;
      for K := 0 to Length(FGroups) - 1 do
          if FGroups[K].Key = C.Key then
            begin
              J := K;
              Break;
            end;
      if J < 0 then
        begin
          G.Key := C.Key;
          G.Label_ := C.Label_;
          G.Category := C.Category;
          G.Impact := C.Impact;
          G.Status := '';
          G.ValueSummary := '';
          G.DocCount := 0;
          G.DistinctCount := 0;
          G.Points := 0;
          G.Claims := nil;
          SetLength(FGroups, Length(FGroups) + 1);
          J := Length(FGroups) - 1;
          FGroups[J] := G;
        end;
      SetLength(FGroups[J].Claims, Length(FGroups[J].Claims) + 1);
      FGroups[J].Claims[Length(FGroups[J].Claims) - 1] := C;
      if ImpactRank_(C.Impact) > ImpactRank_(FGroups[J].Impact) then
          FGroups[J].Impact := C.Impact;
    end;

  for I := 0 to Length(FGroups) - 1 do
    begin
      G := FGroups[I];
      Vals := TStringList.Create;
      try
        Vals.Sorted := True;
        Vals.Duplicates := dupIgnore;
        MaxImpact := '无';
        for J := 0 to Length(G.Claims) - 1 do
          begin
            Vals.Add(G.Claims[J].Value);
            if ImpactRank_(G.Claims[J].Impact) > ImpactRank_(MaxImpact) then
                MaxImpact := G.Claims[J].Impact;
          end;
        G.DistinctCount := Vals.Count;
        G.DocCount := Length(G.Claims);
        if G.DistinctCount > 1 then
          begin
            G.Status := '冲突';
            G.Impact := MaxImpact;
            G.Points := PointsOf_(G.Impact);
          end
        else
          begin
            G.Status := '一致';
            G.Impact := '无';
            G.Points := 0;
          end;
        G.ValueSummary := JoinDisplays_(G);
        FGroups[I] := G;
      finally
        Vals.Free;
      end;
    end;

  SortGroups;
  ApplyFilter_;
  RecalcStats_;
  GStage := 'rebuilt';
end;

{ Conflicts first, then severity, then label.  Insertion sort: twelve rows, and it
  makes the intended order readable in one place. }
procedure TCrossDocDesk.SortGroups;
var
  I, J: Integer;
  T: TFactGroup;
  Before: Boolean;
begin
  for I := 1 to Length(FGroups) - 1 do
    begin
      T := FGroups[I];
      J := I - 1;
      while J >= 0 do
        begin
          Before := False;
          if (T.Status = '冲突') and (FGroups[J].Status <> '冲突') then
              Before := True
          else if (T.Status = FGroups[J].Status) then
            begin
              if ImpactRank_(T.Impact) > ImpactRank_(FGroups[J].Impact) then
                  Before := True
              else if (ImpactRank_(T.Impact) = ImpactRank_(FGroups[J].Impact)) and
                (T.Label_ < FGroups[J].Label_) then
                  Before := True;
            end;
          if not Before then
              Break;
          FGroups[J + 1] := FGroups[J];
          Dec(J);
        end;
      FGroups[J + 1] := T;
    end;
end;

{ A group is visible when any watch word appears in its label, category, value
  summary, or in any source sentence - so "金额, 时间" keeps whole categories while
  a document code or a word from the evidence narrows further. }
function TCrossDocDesk.GroupMatches_(const G: TFactGroup): Boolean;
var
  I: Integer;
  Text: string;
begin
  Result := False;
  if Length(FWatch) = 0 then
      Exit(True);
  Text := G.Label_ + ' ' + G.Category + ' ' + G.ValueSummary;
  for I := 0 to Length(G.Claims) - 1 do
      Text := Text + ' ' + G.Claims[I].DocCode + ' ' + G.Claims[I].DocName + ' ' +
        G.Claims[I].Sentence;
  for I := 0 to Length(FWatch) - 1 do
      if Pos(FWatch[I], Text) > 0 then
          Exit(True);
end;

procedure TCrossDocDesk.ApplyFilter_;
var
  I: Integer;
begin
  SetLength(FRows, 0);
  for I := 0 to Length(FGroups) - 1 do
      if GroupMatches_(FGroups[I]) then
        begin
          SetLength(FRows, Length(FRows) + 1);
          FRows[Length(FRows) - 1] := I;
        end;
end;

procedure TCrossDocDesk.RecalcStats_;
var
  I: Integer;
begin
  FClaimsTotal := Length(FClaims);
  FConflictCount := 0;
  FConsistentCount := 0;
  FConflictPoints := 0;
  for I := 0 to Length(FGroups) - 1 do
      if FGroups[I].Status = '冲突' then
        begin
          Inc(FConflictCount);
          Inc(FConflictPoints, FGroups[I].Points);
        end
      else
          Inc(FConsistentCount);
  FScore := Max(0, 100 - FConflictPoints);
end;

{ Distinct displays, joined with " / ", in byte order.
  Deliberately not a TStringList with Sorted := True: that collation is locale
  aware, so on this machine 李强 sorts before 张伟 and on another machine it does
  not - the exported summary would differ between two identical runs.  A plain
  byte comparison is stable everywhere. }
function TCrossDocDesk.JoinDisplays_(const G: TFactGroup): string;
var
  Vals: TStringList;
  I, J: Integer;
  T: string;
begin
  Vals := TStringList.Create;
  try
    for I := 0 to Length(G.Claims) - 1 do
      begin
        T := G.Claims[I].Display;
        if Vals.IndexOf(T) < 0 then
            Vals.Add(T);
      end;
    { Insertion sort, byte compare: at most twelve values per group. }
    for I := 1 to Vals.Count - 1 do
      begin
        T := Vals[I];
        J := I - 1;
        while (J >= 0) and (T < Vals[J]) do
          begin
            Vals[J + 1] := Vals[J];
            Dec(J);
          end;
        Vals[J + 1] := T;
      end;
    Result := '';
    for I := 0 to Vals.Count - 1 do
      begin
        if I > 0 then
            Result := Result + ' / ';
        Result := Result + Vals[I];
      end;
  finally
    Vals.Free;
  end;
end;

function TCrossDocDesk.SummaryOf_(const S: string): string;
var
  T: string;
begin
  T := StringReplace(S, sLineBreak, ' ', [rfReplaceAll]);
  T := StringReplace(T, #13, ' ', [rfReplaceAll]);
  T := StringReplace(T, #10, ' ', [rfReplaceAll]);
  Result := Trim(T);
  if U8Count_(Result) > 42 then
      Result := U8Copy_(Result, 1, 42) + '…';
end;

function TCrossDocDesk.GroupEvidence_(const G: TFactGroup): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(G.Claims) - 1 do
    begin
      if Result <> '' then
          Result := Result + ' | ';
      Result := Result + G.Claims[I].DocCode + ':' + G.Claims[I].Display + ':' +
        SummaryOf_(G.Claims[I].Sentence);
    end;
end;

function TCrossDocDesk.EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TCrossDocDesk.GroupIndex_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FRows)) then
      Result := -1
  else
      Result := FRows[Row];
end;

function TCrossDocDesk.Title: string;
begin
  Result := '多文档事实一致性核查台';
end;

function TCrossDocDesk.Headline: string;
begin
  Result := '六份项目材料一起查：同一个指标在不同文档里是不是同一个数，哪句话是证据';
end;

function TCrossDocDesk.InfoText: string;
begin
  Result :=
    '演示内容：从立项报告、预算、进度计划、汇报、新闻稿和验收申请中抽取同一组指标，按指标名分组；同一指标出现两个以上取值就标为冲突，并保留每份文档的原句。' + sLineBreak +
    '抽取口径：金额统一换算为万元；时间统一为“年-月”；工期统一为月；园区数量统一为个；面积统一为万平方米；比例统一为百分数；人名、状态和验收结论按原文。' + sLineBreak +
    '交互说明：点任意一行看每个文档的取值、原句和扣分；输入框可填关注词（如 金额, 时间），只保留相关指标；打开文件会追加一份新材料并重新核查；“重置”恢复默认六份。' + sLineBreak +
    '计算来源：Z.NLP.Tokenizer 分句 + 可审计的指标抽取规则 + 取值集合比较；冲突严重度由指标类型决定（金额/时间/负责人高，数量/比例中，面积低）。' + sLineBreak +
    '价值点：把“几份材料对不上”变成可逐条核对的指标表，适合项目复盘、验收、投资决策和对外发布前的口径检查。' + sLineBreak +
    '导出：CSV 含指标、类别、文档数、取值数、结论、分歧、扣分和每份文档的证据。';
end;

function TCrossDocDesk.InputSample: string;
begin
  Result := '金额, 时间';
end;

function TCrossDocDesk.FileFilter: string;
begin
  Result := 'Document text (*.txt)|*.txt|All files (*.*)|*.*';
end;

{ Default pack: every side file that carries this demo's data stem, sorted by name so
  DOC-01 .. DOC-06 keep the order the author wrote them in. }
procedure TCrossDocDesk.LoadDefault;
var
  SR: TSearchRec;
  Names: TStringList;
  I: Integer;
  Doc: TDocRec;
  Err: string;
begin
  GStage := 'load default';
  FReady := False;
  FError := '';
  FWatch := nil;
  FSourceDir := ExeFolderOf_;
  FSourceName := 'data_DOC-* 内置材料';
  SetLength(FDocs, 0);
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    if FindFirst(FSourceDir + DATA_STEM + '*.txt', faAnyFile, SR) = 0 then
      try
        repeat
          if (SR.Attr and faDirectory) = 0 then
              Names.Add(FSourceDir + SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    for I := 0 to Names.Count - 1 do
      begin
        if Length(FDocs) >= CROSSDOC_LIMIT then
            Break;
        if ParseDocFile_(Names[I], Doc, Err) then
          begin
            SetLength(FDocs, Length(FDocs) + 1);
            FDocs[Length(FDocs) - 1] := Doc;
          end;
      end;
  finally
    Names.Free;
  end;
  if Length(FDocs) = 0 then
    begin
      FError := 'no document found beside the exe: ' + DATA_STEM + '*.txt';
      Exit;
    end;
  FReady := True;
  GStage := 'loaded default';
end;

{ Append or replace one document, then re-check the whole pack: a late press release
  can turn a previously consistent indicator into a conflict, and that is the point. }
procedure TCrossDocDesk.LoadFile(const FileName: string);
var
  Doc: TDocRec;
  Err: string;
  I: Integer;
  Found: Boolean;
begin
  GStage := 'load file';
  if not ParseDocFile_(FileName, Doc, Err) then
    begin
      FReady := False;
      FError := Err;
      Exit;
    end;
  Found := False;
  for I := 0 to Length(FDocs) - 1 do
      if FDocs[I].Code = Doc.Code then
        begin
          FDocs[I] := Doc;
          Found := True;
          Break;
        end;
  if not Found then
    begin
      if Length(FDocs) >= CROSSDOC_LIMIT then
        begin
          FReady := False;
          FError := 'document limit reached: ' + IntToStr(CROSSDOC_LIMIT);
          Exit;
        end;
      SetLength(FDocs, Length(FDocs) + 1);
      FDocs[Length(FDocs) - 1] := Doc;
    end;
  FSourceName := ExtractFileName(FileName);
  FWatch := nil;
  FReady := True;
  FError := '';
  RebuildGroups;
end;

procedure TCrossDocDesk.ProcessInput(const Text: string);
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

procedure TCrossDocDesk.Run_;
begin
  RebuildGroups;
end;

function TCrossDocDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TCrossDocDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  Result.Caption := '';
  Result.Value := '';
  Result.Detail := '';
  case Index of
    0:
      begin
        Result.Caption := '文档';
        Result.Value := Format('%d 份', [Length(FDocs)]);
        Result.Detail := '六份项目材料';
      end;
    1:
      begin
        Result.Caption := '事实句';
        Result.Value := Format('%d 条', [FClaimsTotal]);
        Result.Detail := Format('%d 个指标', [Length(FGroups)]);
      end;
    2:
      begin
        Result.Caption := '冲突项';
        Result.Value := Format('%d 项', [FConflictCount]);
        Result.Detail := Format('一致 %d 项', [FConsistentCount]);
      end;
    3:
      begin
        Result.Caption := '一致性分';
        Result.Value := Format('%d / 100', [FScore]);
        Result.Detail := Format('口径扣分 %d', [FConflictPoints]);
      end;
  end;
end;

function TCrossDocDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

{ Weights, not pixels: the layout measures what the text needs first and only then
  hands out the surplus by these ratios. }
function TCrossDocDesk.Column(const Index: Integer): TDeskColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '指标'; Result.Width := 1.35; end;
    1: begin Result.Title := '类别'; Result.Width := 0.85; end;
    2: begin Result.Title := '文档'; Result.Width := 0.55; end;
    3: begin Result.Title := '取值'; Result.Width := 0.60; end;
    4: begin Result.Title := '结论'; Result.Width := 0.80; end;
    5: begin Result.Title := '分歧'; Result.Width := 3.60; end;
  end;
end;

function TCrossDocDesk.RowCount: Integer;
begin
  Result := Length(FRows);
end;

function TCrossDocDesk.Cell(const Row, Col: Integer): string;
var
  K: Integer;
  G: TFactGroup;
begin
  Result := '';
  K := GroupIndex_(Row);
  if K < 0 then
      Exit;
  G := FGroups[K];
  case Col of
    0: Result := G.Label_;
    1: Result := G.Category;
    2: Result := IntToStr(G.DocCount);
    3: Result := IntToStr(G.DistinctCount);
    4: Result := G.Status;
    5: Result := G.ValueSummary;
  end;
end;

{ The card a reviewer reads: the verdict, the split values, then every document's
  own sentence as evidence, then the normalization rules that produced the numbers. }
function TCrossDocDesk.Detail(const Row: Integer): string;
var
  K, I: Integer;
  G: TFactGroup;
  Line_: string;
begin
  Result := '';
  K := GroupIndex_(Row);
  if K < 0 then
      Exit;
  G := FGroups[K];
  if G.Status = '冲突' then
      Line_ := Format('【结论】冲突 · %s（扣 %d）', [G.Impact, G.Points])
  else
      Line_ := '【结论】一致 · 无扣分';
  Result :=
    Format('【指标】%s · %s', [G.Label_, G.Category]) + sLineBreak +
    Line_ + sLineBreak +
    Format('【取值】%d 个取值 / %d 份文档', [G.DistinctCount, G.DocCount]) + sLineBreak +
    '【分歧】' + G.ValueSummary + sLineBreak + sLineBreak +
    '【证据】' + sLineBreak;
  for I := 0 to Length(G.Claims) - 1 do
    begin
      Result := Result + Format('%d. %s %s：%s', [I + 1, G.Claims[I].DocCode,
        G.Claims[I].DocName, G.Claims[I].Display]) + sLineBreak;
      Result := Result + '   ' + G.Claims[I].Sentence + sLineBreak;
    end;
  Result := Result + sLineBreak +
    '【口径】金额→万元；时间→年-月；工期→月；数量→个；面积→万平方米；比例→百分数；人名/状态按原文。' + sLineBreak +
    Format('【批次】%d 份文档 · %d 条事实句 · %d 个指标 · 冲突 %d · 一致 %d · 一致性分 %d',
      [Length(FDocs), FClaimsTotal, Length(FGroups), FConflictCount, FConsistentCount, FScore]);
end;

function TCrossDocDesk.BarCount: Integer;
begin
  Result := 6;
end;

{ Distribution over indicator categories: the shape of the table at a glance, drawn
  against the tallest bar so a category with one row still shows. }
function TCrossDocDesk.Bar(const Index: Integer): TDeskBarItem;
var
  I, A, B, C, D, E, F, MaxCount: Integer;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 1;
  A := 0; B := 0; C := 0; D := 0; E := 0; F := 0;
  for I := 0 to Length(FGroups) - 1 do
    begin
      if FGroups[I].Category = '金额' then
          Inc(A)
      else if FGroups[I].Category = '时间' then
          Inc(B)
      else if FGroups[I].Category = '数量/面积' then
          Inc(C)
      else if FGroups[I].Category = '比例' then
          Inc(D)
      else if FGroups[I].Category = '人名' then
          Inc(E)
      else
          Inc(F);
    end;
  MaxCount := Max(1, Max(Max(A, B), Max(Max(C, D), Max(E, F))));
  Result.MaxValue := MaxCount;
  case Index of
    0: begin Result.Label_ := '金额'; Result.Value := A; end;
    1: begin Result.Label_ := '时间'; Result.Value := B; end;
    2: begin Result.Label_ := '数量/面积'; Result.Value := C; end;
    3: begin Result.Label_ := '比例'; Result.Value := D; end;
    4: begin Result.Label_ := '人名'; Result.Value := E; end;
    5: begin Result.Label_ := '状态/结论'; Result.Value := F; end;
  end;
  Result.Detail := Format('%d 组', [Result.Value]);
end;

function TCrossDocDesk.ExportCsv(const FileName: string;
  out Message_: string): Boolean;
var
  L: TStringList;
  I: Integer;
  G: TFactGroup;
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
    L.Add('"指标","类别","文档数","取值数","结论","分歧","扣分","证据"');
    for I := 0 to Length(FRows) - 1 do
      begin
        G := FGroups[FRows[I]];
        L.Add(Format('"%s","%s","%d","%d","%s","%s","%d","%s"',
          [EscapeCsv_(G.Label_), EscapeCsv_(G.Category), G.DocCount,
           G.DistinctCount, EscapeCsv_(G.Status), EscapeCsv_(G.ValueSummary),
           G.Points, EscapeCsv_(GroupEvidence_(G))]));
      end;
    Result := SaveUtf8Lines_(FileName, L) and FileExists(FileName);
    Message_ := IntToStr(Length(FRows)) + ' rows';
  finally
    L.Free;
  end;
end;

function TCrossDocDesk.RowOfKey_(const Key: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FRows) - 1 do
      if FGroups[FRows[I]].Key = Key then
          Exit(I);
end;

function TCrossDocDesk.StatusOfRow_(const Row: Integer): string;
begin
  if GroupIndex_(Row) < 0 then
      Result := ''
  else
      Result := FGroups[FRows[Row]].Status;
end;

function TCrossDocDesk.PointsOfRow_(const Row: Integer): Integer;
begin
  if GroupIndex_(Row) < 0 then
      Result := 0
  else
      Result := FGroups[FRows[Row]].Points;
end;

function TCrossDocDesk.DocCountOfRow_(const Row: Integer): Integer;
begin
  if GroupIndex_(Row) < 0 then
      Result := 0
  else
      Result := FGroups[FRows[Row]].DocCount;
end;

function TCrossDocDesk.DistinctOfRow_(const Row: Integer): Integer;
begin
  if GroupIndex_(Row) < 0 then
      Result := 0
  else
      Result := FGroups[FRows[Row]].DistinctCount;
end;

function TCrossDocDesk.ValueSummaryOfRow_(const Row: Integer): string;
begin
  if GroupIndex_(Row) < 0 then
      Result := ''
  else
      Result := FGroups[FRows[Row]].ValueSummary;
end;

function TCrossDocDesk.ClaimCountOfRow_(const Row: Integer): Integer;
begin
  if GroupIndex_(Row) < 0 then
      Result := 0
  else
      Result := Length(FGroups[FRows[Row]].Claims);
end;

function TCrossDocDesk.ClaimDocOfRow_(const Row, Index: Integer): string;
begin
  Result := '';
  if (GroupIndex_(Row) >= 0) and (Index >= 0) and
     (Index < Length(FGroups[FRows[Row]].Claims)) then
      Result := FGroups[FRows[Row]].Claims[Index].DocCode;
end;

function TCrossDocDesk.ClaimValueOfRow_(const Row, Index: Integer): string;
begin
  Result := '';
  if (GroupIndex_(Row) >= 0) and (Index >= 0) and
     (Index < Length(FGroups[FRows[Row]].Claims)) then
      Result := FGroups[FRows[Row]].Claims[Index].Value;
end;

function TCrossDocDesk.ClaimSentenceOfRow_(const Row, Index: Integer): string;
begin
  Result := '';
  if (GroupIndex_(Row) >= 0) and (Index >= 0) and
     (Index < Length(FGroups[FRows[Row]].Claims)) then
      Result := FGroups[FRows[Row]].Claims[Index].Sentence;
end;

function TCrossDocDesk.DocCodeOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FDocs)) then
      Result := ''
  else
      Result := FDocs[Index].Code;
end;

function TCrossDocDesk.DocNameOf_(const Index: Integer): string;
begin
  if (Index < 0) or (Index >= Length(FDocs)) then
      Result := ''
  else
      Result := FDocs[Index].Name;
end;

function TCrossDocDesk.WatchCount_: Integer;
begin
  Result := Length(FWatch);
end;

function TCrossDocDesk.GetCount_: Integer;
begin
  Result := Length(FGroups);
end;

function TCrossDocDesk.GetDocTotal_: Integer;
begin
  Result := Length(FDocs);
end;

end.
