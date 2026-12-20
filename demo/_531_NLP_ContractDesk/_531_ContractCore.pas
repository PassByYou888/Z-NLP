{
  Demo 531 - contract clause review desk, scoring core (Lazarus/FPC port).

  A reviewer does not read eight contracts from zero.  They ask four questions:
  are the mandatory clauses there, does any clause create unlimited exposure, is
  the payment schedule dangerous, and which sentence is the evidence.  This core
  answers those four for eight contracts and keeps the evidence sentence attached
  to every flag, so nothing is a number without a quote behind it.

  Score model (identical to the source, and auditable by hand):

      score = min(100, missing_clauses * 6 + sum(risk points))
      >= 60 high, >= 30 review, else low

  Risk rules, each with an explicit pattern and a named evidence sentence:
      unilateral termination   +20   high
      unlimited liability      +20   high
      automatic renewal        +12   medium
      payment term >= 60 days  +15   high
      full prepayment          +15   high
      penalty below 5%         +10   medium
      one-sided jurisdiction    +8   low

  Port notes
  ----------
  * The source compared one byte to '。' and '，', which under UTF-8 never matches:
    its sentence splitter only ever split on CR/LF and its list splitter only on
    ASCII.  Here the separators are matched as byte sequences, so a clause list
    written with Chinese punctuation really does split.  Because the corpus puts one
    clause per line the visible result is the same, but the rule is now correct.
  * Keywords come from Z.NLP.Keyword in TextRank mode.  The tokenizer needs the
    GBK dictionary folder beside the exe; without it the demo still runs, it just
    reports no keywords (the check says so instead of pretending).
}

unit _531_ContractCore;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Tokenizer, Z.NLP.Keyword, Z.NLP.Env;

const
  CONTRACT_LIMIT = 60;
  CONTRACT_MISSING_POINTS = 6;
  CONTRACT_RECOMMEND = 60;
  CONTRACT_MAYBE = 30;
  CONTRACT_KEYWORDS = 6;

type
  TRiskRec = record
    Level: string;
    Name: string;
    Evidence: string;
    Points: Integer;
  end;
  TRiskArray = array of TRiskRec;

  TContractRec = record
    Code: string;
    PartyA: string;
    PartyB: string;
    Title: string;
    Body: string;
    Clauses: Integer;
    Keywords: string;
    HitCount: Integer;
    MissingCount: Integer;
    MissingList: string;
    RiskCount: Integer;
    RiskPoints: Integer;
    Score: Integer;
    Level: string;
    Risks: TRiskArray;
  end;
  TContractArray = array of TContractRec;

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

  TContractDesk = class
  private
    FTokenizer: TNLP_Tokenizer;
    FKeyword: TNLP_Keyword;
    FTokenizerReady: Boolean;
    FContracts: TContractArray;
    FReqLabels: TStrArray;
    FReqKeys: TStrArray;
    FSourceDir: string;
    FSourceName: string;
    FReady: Boolean;
    FError: string;
    FHighCount: Integer;
    FMissingTotal: Integer;
    FRiskTotal: Integer;
    FMaxScore: Integer;
    FScanRetries: Integer;
    procedure EnsureAnalyzer;
    procedure SetupDefaultRequirements;
    procedure AddRequirement_(const Label_, Keys: string);
    procedure SplitList_(const S: string; var A: TStrArray);
    function ParseContractFile_(const FileName: string; out C: TContractRec;
      out Err: string): Boolean;
    function LoadContractDir_(const Dir: string; out Err: string): Integer;
    function SplitSentences_(const Text: string): TStrArray;
    function ContainsAny_(const Text, Pattern: string): Boolean;
    function FirstEvidence_(const Sentences: TStrArray; const Pattern: string): string;
    function MaxDays_(const S: string): Integer;
    function PenaltyPercent_(const S: string): Integer;
    procedure AddRisk_(var C: TContractRec; const Level_, Name_, Evidence: string;
      const Points: Integer);
    procedure AnalyzeContract_(Index: Integer);
    procedure AnalyzeAll;
    procedure SortContracts;
    function JoinArray_(const A: TStrArray): string;
  public
    constructor Create;
    destructor Destroy; override;

    function Title: string;
    function Headline: string;
    function InputSample: string;
    function InfoText: string;

    procedure LoadDefault;
    function LoadContractFile(const FileName: string): Boolean;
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

    { Row index by contract code, -1 when absent; the self test pins one contract. }
    function RowOfCode(const Code: string): Integer;
    { Score of one row, for checks that must not parse a formatted cell. }
    function ScoreOf_(const Row: Integer): Integer;
    { Declared above the properties that read it: FPC resolves accessors at the
      point of declaration, Delphi does not. }
    function GetReqCount_: Integer;

    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceDir_: string read FSourceDir;
    property SourceName_: string read FSourceName;
    property HighCount_: Integer read FHighCount;
    property MissingTotal_: Integer read FMissingTotal;
    property RiskTotal_: Integer read FRiskTotal;
    property MaxScore_: Integer read FMaxScore;
    property ReqTerms: Integer read GetReqCount_;
    { How many times the folder enumeration had to be retried; 0 on a healthy
      share, and reported in the run log so a flaky one is visible. }
    property ScanRetries_: Integer read FScanRetries;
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
  CONTRACTS_SUFFIX = 'contracts';

function ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_' + Suffix;
end;

function U8_(const S: USystemString): string;
begin
  Result := UTF8Encode(S);
end;

constructor TContractDesk.Create;
begin
  inherited Create;
  GStage := 'tokenizer';
  FTokenizer := TNLP_Tokenizer.Create;
  FTokenizer.SegMode := nkmMaxMatch;
  FTokenizer.KeepPunctuation := False;
  FTokenizer.KeepNumber := False;
  FTokenizer.DropStopWord := True;
  FTokenizer.LowerASCII := True;
  GStage := 'keyword';
  FKeyword := TNLP_Keyword.Create(FTokenizer, nil);
  FKeyword.Mode := nkmTextRank;
  FReady := False;
  GStage := '';
end;

destructor TContractDesk.Destroy;
begin
  DisposeObject(FKeyword);
  DisposeObject(FTokenizer);
  inherited Destroy;
end;

function TContractDesk.Title: string;
begin
  Result := '合同条款体检台';
end;

function TContractDesk.Headline: string;
begin
  Result := '八份合同一起查：必备条款是否齐全、责任是否无上限、账期与预付是否危险，并保留证据句';
end;

function TContractDesk.InputSample: string;
begin
  Result := '保密, 知识产权';
end;

function TContractDesk.InfoText: string;
begin
  Result :=
    '用途：把合同拆成条款句，先查八类必备条款，再按风险规则标出单方解除、责任无上限、' +
    '自动续约、长账期、全额预付、低违约金和单方管辖。' + sLineBreak +
    '路径：点任意一行看缺失项与每条风险的证据句；输入框追加审查条款后点「按此重算」。' + sLineBreak +
    '计算：Z.NLP.Tokenizer 分词 + Z.NLP.Keyword(TextRank) 关键词 + 可手工复核的风险规则表。';
end;

{ The lexicon lives next to the exe; without it the tokenizer still runs, it just
  has no frequency table, and keywords come back empty rather than wrong. }
procedure TContractDesk.EnsureAnalyzer;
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

procedure TContractDesk.AddRequirement_(const Label_, Keys: string);
var
  I: Integer;
begin
  for I := 0 to Length(FReqLabels) - 1 do
    { Byte compare, not SameText: the case-insensitive compare aborts on CJK on
      this FPC build (measured in demo 528). }
    if FReqLabels[I] = Label_ then
        Exit;
  SetLength(FReqLabels, Length(FReqLabels) + 1);
  SetLength(FReqKeys, Length(FReqKeys) + 1);
  FReqLabels[Length(FReqLabels) - 1] := Label_;
  FReqKeys[Length(FReqKeys) - 1] := Keys;
end;

procedure TContractDesk.SetupDefaultRequirements;
begin
  SetLength(FReqLabels, 0);
  SetLength(FReqKeys, 0);
  AddRequirement_('主体', '甲方|乙方');
  AddRequirement_('标的', '服务内容|服务范围|开发范围|采购|工作内容|标的|方案');
  AddRequirement_('价款', '合同总价|合同金额|总价|价款|服务费|费用|元');
  AddRequirement_('付款', '付款|支付|结算|账期|预付');
  AddRequirement_('履行', '交付|完成|上线|履行期限|服务期限');
  AddRequirement_('验收', '验收|确认|测试');
  AddRequirement_('违约', '违约|赔偿|责任');
  AddRequirement_('争议', '仲裁|法院|管辖|争议');
end;

function IsSepByte_(const S: string; const P: Integer): Boolean;
begin
  Result := (S[P] = ',') or (S[P] = '/') or (S[P] = ';') or (S[P] = '|');
end;

{ Splits on , ; / | and on the Chinese forms of the same, matched as byte
  sequences.  A single byte can never equal '，', which is why the source's
  version silently kept the whole string as one term. }
procedure TContractDesk.SplitList_(const S: string; var A: TStrArray);
var
  I, Start: Integer;
  T: string;
begin
  SetLength(A, 0);
  Start := 1;
  I := 1;
  while I <= Length(S) do
    begin
      if IsSepByte_(S, I) or (Copy(S, I, 3) = '，') or (Copy(S, I, 3) = '、') or
         (Copy(S, I, 3) = '；') then
        begin
          T := Trim(Copy(S, Start, I - Start));
          if T <> '' then
            begin
              SetLength(A, Length(A) + 1);
              A[Length(A) - 1] := T;
            end;
          if IsSepByte_(S, I) then
              Inc(I, 1)
          else
              Inc(I, 3);
          Start := I;
          Continue;
        end;
      Inc(I);
    end;
  T := Trim(Copy(S, Start, MaxInt));
  if T <> '' then
    begin
      SetLength(A, Length(A) + 1);
      A[Length(A) - 1] := T;
    end;
end;

function TContractDesk.ParseContractFile_(const FileName: string;
  out C: TContractRec; out Err: string): Boolean;
var
  L: TStringList;
  I, P, BodyAt: Integer;
  Line_, Key_, Val_, Body: string;
begin
  Result := False;
  Err := '';
  C := Default(TContractRec);
  if not FileExists(FileName) then
    begin
      Err := 'missing contract: ' + ExtractFileName(FileName);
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
        P := Pos(':', Line_);
        if P = 0 then
            P := Pos('：', Line_);
        if P = 0 then
            Continue;
        Key_ := Trim(Copy(Line_, 1, P - 1));
        Val_ := Trim(Copy(Line_, P + 1, MaxInt));
        if Key_ = '合同编号' then
            C.Code := Val_
        else if Key_ = '甲方' then
            C.PartyA := Val_
        else if Key_ = '乙方' then
            C.PartyB := Val_
        else if Key_ = '标题' then
            C.Title := Val_
        else if (Key_ = '正文') or (Key_ = '条款') then
          begin
            BodyAt := I + 1;
            Break;
          end;
      end;
    Body := '';
    if BodyAt >= 0 then
      for I := BodyAt to L.Count - 1 do
        begin
          if Trim(L[I]) = '' then
              Continue;
          if Body <> '' then
              Body := Body + sLineBreak;
          Body := Body + Trim(L[I]);
        end
    else
      for I := 0 to L.Count - 1 do
        begin
          if Trim(L[I]) = '' then
              Continue;
          if Body <> '' then
              Body := Body + sLineBreak;
          Body := Body + Trim(L[I]);
        end;
  finally
    L.Free;
  end;
  C.Body := Trim(Body);
  if C.Code = '' then
      C.Code := ChangeFileExt(ExtractFileName(FileName), '');
  if C.Title = '' then
      C.Title := '未命名合同';
  if C.Body = '' then
    begin
      Err := 'empty contract body: ' + ExtractFileName(FileName);
      Exit;
    end;
  Result := True;
end;

{ Ordinal comparison for the folder listing, see the comment at CustomSort. }
function NameCompare_(List: TStringList; Index1, Index2: Integer): Integer;
begin
  Result := CompareStr(List[Index1], List[Index2]);
end;

function TContractDesk.LoadContractDir_(const Dir: string; out Err: string): Integer;
var
  SR: TSearchRec;
  Names: TStringList;
  I, Attempt: Integer;
  C: TContractRec;
  OneErr: string;
  Scanned: Boolean;
begin
  Result := 0;
  Err := '';
  SetLength(FContracts, 0);
  if not DirectoryExists(Dir) then
    begin
      Err := 'missing contract folder: ' + ExtractFileName(ExcludeTrailingPathDelimiter(Dir));
      Exit;
    end;
  Names := TStringList.Create;
  try
    { FindFirst order is not guaranteed; the table must not move between runs.
      The enumeration sits behind a retry because this folder lives on an SMB
      share and the redirector intermittently fails the very first FindClose of a
      session with OS error 6 (invalid handle).  A single retry is enough, and a
      real failure still surfaces through Err instead of killing the demo. }
    Attempt := 0;
    Scanned := False;
    while (not Scanned) and (Attempt < 3) do
      begin
        Inc(Attempt);
        Names.Clear;
        try
          if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*.txt', faAnyFile, SR) = 0 then
            try
              repeat
                if (SR.Attr and faDirectory) = 0 then
                    Names.Add(SR.Name);
              until FindNext(SR) <> 0;
            finally
              FindClose(SR);
            end;
          Scanned := True;
        except
          on E: Exception do
            begin
              Inc(FScanRetries);
              if Attempt >= 3 then
                begin
                  Err := 'scan failed after 3 attempts: ' + E.ClassName + ': ' +
                    E.Message;
                  Exit;
                end;
              Sleep(150);
            end;
        end;
      end;
    { Ordinal sort on purpose.  TStringList.Sort compares through the locale API,
      and on this host that call fails inside the GUI process with OS error 6
      (invalid handle) as soon as the list holds names that came from a TSearchRec
      with code page 0.  Contract file names are ASCII, so a plain byte compare is
      both sufficient and immune. }
    Names.CustomSort(@NameCompare_);
    for I := 0 to Names.Count - 1 do
      begin
        if Length(FContracts) >= CONTRACT_LIMIT then
            Break;
        { Stage carries the file name: on an SMB share a failing read has to name
          the file it failed on, or the log says only "scan failed". }
        GStage := 'scan: ' + Names[I];
        if ParseContractFile_(IncludeTrailingPathDelimiter(Dir) + Names[I], C, OneErr) then
          begin
            SetLength(FContracts, Length(FContracts) + 1);
            FContracts[Length(FContracts) - 1] := C;
          end;
      end;
  finally
    Names.Free;
  end;
  Result := Length(FContracts);
  if Result = 0 then
      Err := 'no contract files parsed in the contracts folder';
end;

{ Sentence split on 。 ； ; and line breaks, all matched as byte sequences so the
  Chinese full stops really do end a sentence.  Six bytes is the minimum, which
  drops clause numbers standing alone ("第一条"). }
function TContractDesk.SplitSentences_(const Text: string): TStrArray;
var
  I, Start: Integer;
  S: string;
  function Tail_: Boolean;
  begin
    Result := (I <= Length(Text)) and
      ((Copy(Text, I, 3) = '。') or (Copy(Text, I, 3) = '；'));
  end;
begin
  SetLength(Result, 0);
  Start := 1;
  I := 1;
  while I <= Length(Text) do
    begin
      if Tail_ then
        begin
          S := Trim(Copy(Text, Start, I - Start));
          if Length(S) >= 6 then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[Length(Result) - 1] := S;
            end;
          Inc(I, 3);
          Start := I;
          Continue;
        end;
      if (Text[I] = ';') or (Text[I] = #13) or (Text[I] = #10) then
        begin
          S := Trim(Copy(Text, Start, I - Start));
          if Length(S) >= 6 then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[Length(Result) - 1] := S;
            end;
          Inc(I);
          Start := I;
          Continue;
        end;
      Inc(I);
    end;
  S := Trim(Copy(Text, Start, MaxInt));
  if Length(S) >= 6 then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[Length(Result) - 1] := S;
    end;
end;

function TContractDesk.ContainsAny_(const Text, Pattern: string): Boolean;
var
  A: TStrArray;
  I: Integer;
begin
  Result := False;
  SplitList_(Pattern, A);
  for I := 0 to Length(A) - 1 do
      if (A[I] <> '') and (Pos(A[I], Text) > 0) then
          Exit(True);
end;

{ The evidence is the first sentence that matches, cut to 80 bytes on a character
  boundary so a quote never ends with half a glyph. }
function Cut80_(const S: string): string;
var
  P, L: Integer;
  B: Byte;
begin
  if Length(S) <= 80 then
      Exit(S);
  { Walk forward whole characters: cutting at a byte offset can end the quote on
    the first byte of a 3-byte glyph, which the font then paints as a box. }
  P := 1;
  while P <= 80 do
    begin
      B := Ord(S[P]);
      if B < $80 then
          L := 1
      else if (B and $E0) = $C0 then
          L := 2
      else if (B and $F0) = $E0 then
          L := 3
      else
          L := 4;
      if P + L - 1 > 80 then
          Break;
      Inc(P, L);
    end;
  Result := Copy(S, 1, P - 1) + '…';
end;

{ Empty text reads as 无 in the detail panel; kept local so the core stays free
  of the UI kit. }
function OrNone_(const S: string): string;
begin
  if S = '' then
      Result := '无'
  else
      Result := S;
end;

function TContractDesk.FirstEvidence_(const Sentences: TStrArray;
  const Pattern: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(Sentences) - 1 do
      if ContainsAny_(Sentences[I], Pattern) then
        begin
          Result := Cut80_(Sentences[I]);
          Exit;
        end;
  Result := Cut80_(Pattern);
end;

{ Largest "N 日/天" in the sentence, 0 when there is none. }
function TContractDesk.MaxDays_(const S: string): Integer;
var
  I, J, N: Integer;
  Num: string;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          J := I;
          Num := '';
          while (J <= Length(S)) and (S[J] >= '0') and (S[J] <= '9') do
            begin
              Num := Num + S[J];
              Inc(J);
            end;
          if (Pos('日', Copy(S, J, 4)) > 0) or (Pos('天', Copy(S, J, 4)) > 0) then
            begin
              N := StrToIntDef(Num, 0);
              if N > Result then
                  Result := N;
            end;
          I := J;
        end
      else
          Inc(I);
    end;
end;

{ Percentage right after the word 违约金, -1 when the clause has none. }
function TContractDesk.PenaltyPercent_(const S: string): Integer;
var
  P, I, J: Integer;
  Num: string;
begin
  Result := -1;
  P := Pos('违约金', S);
  if P = 0 then
      Exit;
  I := P + 9;
  while I <= Length(S) do
    begin
      if (S[I] >= '0') and (S[I] <= '9') then
        begin
          Num := '';
          J := I;
          while (J <= Length(S)) and (S[J] >= '0') and (S[J] <= '9') do
            begin
              Num := Num + S[J];
              Inc(J);
            end;
          if (Pos('%', Copy(S, J, 3)) > 0) or (Pos('％', Copy(S, J, 3)) > 0) then
            begin
              Result := StrToIntDef(Num, -1);
              Exit;
            end;
          I := J;
        end
      else
          Inc(I);
    end;
end;

procedure TContractDesk.AddRisk_(var C: TContractRec; const Level_, Name_, Evidence: string;
  const Points: Integer);
var
  I: Integer;
  R: TRiskRec;
begin
  for I := 0 to Length(C.Risks) - 1 do
    if C.Risks[I].Name = Name_ then
        Exit;
  R.Level := Level_;
  R.Name := Name_;
  R.Evidence := Evidence;
  R.Points := Points;
  SetLength(C.Risks, Length(C.Risks) + 1);
  C.Risks[Length(C.Risks) - 1] := R;
end;

procedure TContractDesk.AnalyzeContract_(Index: Integer);
var
  C: TContractRec;
  Sents: TStrArray;
  I, Days, Pct, Hit, PointSum: Integer;
  HitList, MissList: TStrArray;
  K: TUPascalString;
  S: string;
begin
  if (Index < 0) or (Index >= Length(FContracts)) then
      Exit;
  C := FContracts[Index];
  SetLength(C.Risks, 0);
  Sents := SplitSentences_(C.Body);
  C.Clauses := Length(Sents);

  SetLength(HitList, 0);
  SetLength(MissList, 0);
  Hit := 0;
  for I := 0 to Length(FReqLabels) - 1 do
    if ContainsAny_(C.Body, FReqKeys[I]) then
      begin
        Inc(Hit);
        SetLength(HitList, Length(HitList) + 1);
        HitList[Length(HitList) - 1] := FReqLabels[I];
      end
    else
      begin
        SetLength(MissList, Length(MissList) + 1);
        MissList[Length(MissList) - 1] := FReqLabels[I];
      end;
  C.HitCount := Hit;
  C.MissingCount := Length(MissList);
  C.MissingList := JoinArray_(MissList);

  if ContainsAny_(C.Body, '单方解除|随时解除|无需提前通知|无需通知') then
      AddRisk_(C, '高', '单方解除权',
        FirstEvidence_(Sents, '单方解除|随时解除|无需提前通知|无需通知'), 20);
  if ContainsAny_(C.Body, '全部损失|无限责任|连带责任|全部赔偿责任') then
      AddRisk_(C, '高', '责任无上限',
        FirstEvidence_(Sents, '全部损失|无限责任|连带责任|全部赔偿责任'), 20);
  if ContainsAny_(C.Body, '自动续约|自动顺延') then
      AddRisk_(C, '中', '自动续约',
        FirstEvidence_(Sents, '自动续约|自动顺延'), 12);

  for I := 0 to Length(Sents) - 1 do
    begin
      S := Sents[I];
      if ContainsAny_(S, '付款|支付|结算|账期') then
        begin
          Days := MaxDays_(S);
          if Days >= 60 then
            begin
              AddRisk_(C, '高', Format('账期 %d 日', [Days]), Cut80_(S), 15);
              Break;
            end;
        end;
    end;

  for I := 0 to Length(Sents) - 1 do
    begin
      S := Sents[I];
      if (Pos('预付', S) > 0) and
         ((Pos('100%', S) > 0) or (Pos('全部', S) > 0) or (Pos('全额', S) > 0)) then
        begin
          AddRisk_(C, '高', '全额预付', Cut80_(S), 15);
          Break;
        end;
    end;

  for I := 0 to Length(Sents) - 1 do
    begin
      S := Sents[I];
      if Pos('违约金', S) > 0 then
        begin
          Pct := PenaltyPercent_(S);
          if (Pct >= 0) and (Pct < 5) then
            begin
              AddRisk_(C, '中', Format('违约金 %d%%', [Pct]), Cut80_(S), 10);
              Break;
            end;
        end;
    end;

  if ContainsAny_(C.Body, '所在地人民法院|所在地法院|所在地仲裁') then
      AddRisk_(C, '低', '单方所在地管辖',
        FirstEvidence_(Sents, '所在地人民法院|所在地法院|所在地仲裁'), 8);

  PointSum := 0;
  for I := 0 to Length(C.Risks) - 1 do
      Inc(PointSum, C.Risks[I].Points);
  C.RiskPoints := PointSum;
  C.RiskCount := Length(C.Risks);
  C.Score := Min(100, C.MissingCount * CONTRACT_MISSING_POINTS + PointSum);
  if C.Score >= CONTRACT_RECOMMEND then
      C.Level := '高'
  else if C.Score >= CONTRACT_MAYBE then
      C.Level := '需复核'
  else
      C.Level := '较低';

  GStage := 'keywords ' + C.Code;
  C.Keywords := '';
  try
    K := FKeyword.ExtractText_(U_From_P(TPascalString(C.Body)), CONTRACT_KEYWORDS);
    C.Keywords := Trim(U8_(K.Text));
  except
    C.Keywords := '';
  end;
  GStage := '';

  FContracts[Index] := C;
end;

procedure TContractDesk.AnalyzeAll;
var
  I: Integer;
begin
  if not FReady then
      Exit;
  EnsureAnalyzer;
  FHighCount := 0;
  FMissingTotal := 0;
  FRiskTotal := 0;
  FMaxScore := 0;
  for I := 0 to Length(FContracts) - 1 do
      AnalyzeContract_(I);
  SortContracts;
  for I := 0 to Length(FContracts) - 1 do
    begin
      if FContracts[I].Score >= CONTRACT_RECOMMEND then
          Inc(FHighCount);
      Inc(FMissingTotal, FContracts[I].MissingCount);
      Inc(FRiskTotal, FContracts[I].RiskCount);
    end;
  if Length(FContracts) > 0 then
      FMaxScore := FContracts[0].Score;
end;

{ Worst first; ties break on the contract code so two runs cannot swap rows. }
procedure TContractDesk.SortContracts;
var
  I, J: Integer;
  T: TContractRec;
begin
  for I := 1 to Length(FContracts) - 1 do
    begin
      T := FContracts[I];
      J := I - 1;
      while (J >= 0) and ((FContracts[J].Score < T.Score) or
        ((FContracts[J].Score = T.Score) and (FContracts[J].Code > T.Code))) do
        begin
          FContracts[J + 1] := FContracts[J];
          Dec(J);
        end;
      FContracts[J + 1] := T;
    end;
end;

function TContractDesk.JoinArray_(const A: TStrArray): string;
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

procedure TContractDesk.LoadDefault;
var
  Err: string;
  Local: string;
begin
  GStage := 'load: requirements';
  FReady := False;
  FError := '';
  SetupDefaultRequirements;
  GStage := 'load: side folder';
  Local := SideFile_(CONTRACTS_SUFFIX);
  FSourceDir := Local;
  if not DirectoryExists(Local) then
    begin
      { Fallback for a run straight out of the repository. }
      if NLP_DataRoot_.Text <> '' then
          FSourceDir := IncludeTrailingPathDelimiter(NLP_DataRoot_.Text) +
            'corpus\contract_demo';
    end;
  { Name the folder actually read, so the status line never claims a side folder
    that was missing. }
  FSourceName := ExtractFileName(ExcludeTrailingPathDelimiter(FSourceDir));
  GStage := 'load: scan ' + FSourceName;
  FScanRetries := 0;
  if LoadContractDir_(FSourceDir, Err) = 0 then
    begin
      FError := Err;
      Exit;
    end;
  GStage := 'load: done';
  FReady := True;
  GStage := '';
end;

function TContractDesk.LoadContractFile(const FileName: string): Boolean;
var
  C: TContractRec;
  Err: string;
begin
  Result := ParseContractFile_(FileName, C, Err);
  if Result then
    begin
      SetLength(FContracts, 1);
      FContracts[0] := C;
      FSourceName := ExtractFileName(FileName);
      FReady := True;
      FError := '';
    end
  else
    begin
      FReady := False;
      FError := Err;
    end;
end;

procedure TContractDesk.ProcessInput(const Text: string);
var
  A: TStrArray;
  I: Integer;
begin
  SplitList_(Text, A);
  for I := 0 to Length(A) - 1 do
      AddRequirement_(A[I], A[I]);
  if Length(A) > 0 then
      Run_;
end;

procedure TContractDesk.Run_;
begin
  AnalyzeAll;
end;

function TContractDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TContractDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '合同份数';
        Result.Value := IntToStr(Length(FContracts));
        Result.Detail := '同一张检查表统一体检';
      end;
    1:
      begin
        Result.Caption := '高风险';
        Result.Value := IntToStr(FHighCount);
        Result.Detail := Format('风险分 ≥ %d', [CONTRACT_RECOMMEND]);
      end;
    2:
      begin
        Result.Caption := '缺失条款';
        Result.Value := IntToStr(FMissingTotal);
        Result.Detail := '八类必备条款的缺口总数';
      end;
    3:
      begin
        Result.Caption := '风险点';
        Result.Value := IntToStr(FRiskTotal);
        Result.Detail := Format('最高分 %d / 100', [FMaxScore]);
      end;
  end;
end;

function TContractDesk.ColumnCount: Integer;
begin
  Result := 6;
end;

function TContractDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.95; end;
    1: begin Result.Title := '标题'; Result.Width := 1.70; end;
    2: begin Result.Title := '条款'; Result.Width := 0.45; end;
    3: begin Result.Title := '缺失'; Result.Width := 0.45; end;
    4: begin Result.Title := '风险'; Result.Width := 0.45; end;
    5: begin Result.Title := '风险分'; Result.Width := 1.00; end;
  end;
end;

function TContractDesk.RowCount: Integer;
begin
  Result := Length(FContracts);
end;

function TContractDesk.Cell(const Row, Col: Integer): string;
var
  C: TContractRec;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FContracts)) then
      Exit;
  C := FContracts[Row];
  case Col of
    0: Result := C.Code;
    1: Result := C.Title;
    2: Result := IntToStr(C.Clauses) + ' 条';
    3: Result := IntToStr(C.MissingCount);
    4: Result := IntToStr(C.RiskCount);
    5: Result := Format('%d 分 · %s', [C.Score, C.Level]);
  end;
end;

function TContractDesk.Detail(const Row: Integer): string;
var
  C: TContractRec;
  I: Integer;
  Missing: Integer;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FContracts)) then
      Exit;
  C := FContracts[Row];
  Missing := Length(FReqLabels) - C.HitCount;
  Result :=
    '【合同】' + C.Code + ' · ' + C.Title + sLineBreak +
    '【双方】' + C.PartyA + ' / ' + C.PartyB + sLineBreak +
    Format('【风险分】%d 分 = 缺失 %d × %d + 风险 %d · %s（≥%d 高 / ≥%d 需复核）',
      [C.Score, Missing, CONTRACT_MISSING_POINTS, C.RiskPoints, C.Level,
       CONTRACT_RECOMMEND, CONTRACT_MAYBE]) + sLineBreak +
    { The missing list sits on the clause line and the band thresholds sit on the
      score line: two separate lines pushed the last risk off the memo at 980x620
      while repeating numbers the KPI strip already shows. }
    Format('【条款】%d 条 · 必备命中 %d/%d · 缺 %s',
      [C.Clauses, C.HitCount, Length(FReqLabels), OrNone_(C.MissingList)]) + sLineBreak;
  for I := 0 to C.RiskCount - 1 do
    begin
      if I = 0 then
          Result := Result + Format('【风险】%d 项', [C.RiskCount]) + sLineBreak;
      Result := Result + Format('%d. %s（%s +%d）：%s',
        [I + 1, C.Risks[I].Name, C.Risks[I].Level, C.Risks[I].Points,
         C.Risks[I].Evidence]) + sLineBreak;
    end;
  if C.RiskCount = 0 then
      Result := Result + '【风险】0 项：未命中风险规则' + sLineBreak;
  Result := Result + '【关键词】' + OrNone_(C.Keywords);
end;

function TContractDesk.BarCount: Integer;
begin
  Result := Min(6, Length(FContracts));
end;

function TContractDesk.Bar(const Index: Integer): TDeskBarItem;
var
  C: TContractRec;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 100;
  if (Index < 0) or (Index >= BarCount) then
      Exit;
  C := FContracts[Index];
  Result.Label_ := C.Code;
  Result.Detail := Format('%s · %d 分', [C.Level, C.Score]);
  Result.Value := C.Score;
end;

function EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TContractDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
var
  L: TStringList;
  I, J: Integer;
  C: TContractRec;
  RiskLine: string;
begin
  Result := False;
  Message_ := '';
  if Length(FContracts) = 0 then
    begin
      Message_ := 'no rows';
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('"合同编号","标题","甲方","乙方","条款数","缺失项","缺失数","风险数","风险分","等级","风险明细","关键词"');
    for I := 0 to Length(FContracts) - 1 do
      begin
        C := FContracts[I];
        RiskLine := '';
        for J := 0 to C.RiskCount - 1 do
          begin
            if RiskLine <> '' then
                RiskLine := RiskLine + ' | ';
            RiskLine := RiskLine + C.Risks[J].Name + '(' + C.Risks[J].Level + ',+' +
              IntToStr(C.Risks[J].Points) + '):' + C.Risks[J].Evidence;
          end;
        L.Add(Format('"%s","%s","%s","%s","%d","%s","%d","%d","%d","%s","%s","%s"',
          [EscapeCsv_(C.Code), EscapeCsv_(C.Title), EscapeCsv_(C.PartyA),
           EscapeCsv_(C.PartyB), C.Clauses, EscapeCsv_(C.MissingList),
           Length(FReqLabels) - C.HitCount, C.RiskCount, C.Score, C.Level,
           EscapeCsv_(RiskLine), EscapeCsv_(C.Keywords)]));
      end;
    L.SaveToFile(FileName);
    Result := FileExists(FileName);
    Message_ := IntToStr(Length(FContracts)) + ' rows';
  finally
    L.Free;
  end;
end;

function TContractDesk.RowOfCode(const Code: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FContracts) - 1 do
    if FContracts[I].Code = Code then
        Exit(I);
end;

function TContractDesk.ScoreOf_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FContracts)) then
      Result := -1
  else
      Result := FContracts[Row].Score;
end;

function TContractDesk.GetReqCount_: Integer;
begin
  Result := Length(FReqLabels);
end;

end.
