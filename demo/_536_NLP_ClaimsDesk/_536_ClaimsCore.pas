{
  Demo 536 - insurance claim completeness desk, core.

  A claim file rarely fails because one form is missing; it bounces for weeks
  because one proof is missing, the invoice predates the incident, the claimed
  amount does not match the evidence, and nobody can see the whole package in one
  place.  This core reconciles a synthetic claim package against a six-item
  checklist, a three-date timeline and an amount tolerance, then names the next
  three actions and drafts the customer reply.

  Rules, all hand-checkable:
    checklist   6 bits: policy, incident/diagnosis proof, invoice, itemised bill,
                identity, bank card
    timeline    report before incident, proof before incident, report later than
                30 days after the incident -> conflict
    amount      |claim - proof| > max(300, 10% of claim) -> conflict;
                the same ratio above 10% is 超限, above 5% is 关注
    risk        高: fewer than 4 documents, or any timeline conflict, or > 10%
                中: documents incomplete, or 5..10%
                低: complete, no conflict, within 5%
    auto pass   complete + no conflict + not 超限

  Synthetic data only; the output is a triage aid for a human adjuster, never an
  approval or a fraud decision.
}

unit _536_ClaimsCore;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils, StrUtils,
  Z.Core, Z.NLP.Env;

const
  CLAIM_DOC_COUNT = 6;
  CLAIM_LIMIT = 60;
  CLAIM_TOLERANCE = 300;
  CLAIM_DAYS_LATE = 30;

type
  TClaimCase = record
    Id: string;
    Kind: string;
    ReportDay: TDateTime;
    IncidentDay: TDateTime;
    ProofDay: TDateTime;
    ClaimAmount: Double;
    ProofAmount: Double;
    Docs: Integer;
    Note: string;
  end;
  TCaseArray = array of TClaimCase;

  TDeskKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TDeskColumn = record
    Title: string;
    Width: Single;
  end;

  TClaimsDesk = class
  private
    FCases: TCaseArray;
    FDisplay: array of Integer;
    FFilter: string;
    FDone: Integer;
    FMissing: Integer;
    FConflicts: Integer;
    FAutoPass: Integer;
    FAvgComplete: Double;
    FSourceName: string;
    FSourceDir: string;
    FReady: Boolean;
    FError: string;

    procedure AddCase_(const Id, Kind: string; const ReportDay, IncidentDay,
      ProofDay: TDateTime; const ClaimAmount, ProofAmount: Double;
      const Docs: Integer; const Note: string);
    procedure BuildDisplay_;
    procedure Recalc_;
    function Tokens_(const S: string): TStringList;
    function MatchScore_(const C: TClaimCase; const Tokens: TStringList): Integer;
    function DocName_(const Index: Integer): string;
    function HasDoc_(const C: TClaimCase; const Index: Integer): Boolean;
    function CompleteCount_(const C: TClaimCase): Integer;
    function MissingText_(const C: TClaimCase): string;
    function AmountText_(const C: TClaimCase): string;
    function ToleranceWord_(const C: TClaimCase): string;
    function DiffPercent_(const C: TClaimCase): Double;
    function ConflictText_(const C: TClaimCase): string;
    function RiskText_(const C: TClaimCase): string;
    function NextText_(const C: TClaimCase): string;
    function NextShort_(const C: TClaimCase): string;
    function IsAutoPass_(const C: TClaimCase): Boolean;
    function Days_(const A, B: TDateTime): Integer;
    function FmtMoney_(const V: Double): string;
    function FmtDate_(const D: TDateTime): string;
    function EscapeCsv_(const S: string): string;
    function ParseMoney_(const S: string): Double;
    function ParseDate_(const S: string; out D: TDateTime): Boolean;
    function ParseDocs_(const S: string): Integer;
    function SplitCsv_(const Line_: string): TStringList;
    function LoadCsvFile_(const FileName: string; out Err: string): Boolean;
    function CutChars_(const S: string; const AMax: Integer): string;
  public
    constructor Create;

    function Title: string;
    function Headline: string;
    function InfoText: string;
    function InputSample: string;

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
    function ExportCsv(const FileName: string; out Message_: string): Boolean;

    { Row-level accessors, so a check never parses a formatted cell. }
    function CompleteOfRow_(const Row: Integer): Integer;
    function RiskOfRow_(const Row: Integer): string;
    function MissingOfRow_(const Row: Integer): string;
    function ConflictOfRow_(const Row: Integer): string;
    function AutoPassOfRow_(const Row: Integer): Boolean;
    function RowOfId_(const Id: string): Integer;

    function GetCaseCount_: Integer;

    property Done_: Integer read FDone;
    property MissingTotal_: Integer read FMissing;
    property ConflictCount_: Integer read FConflicts;
    property AutoPassCount_: Integer read FAutoPass;
    property AvgComplete_: Double read FAvgComplete;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSourceName;
    property SourceDir_: string read FSourceDir;
    property CaseCount_: Integer read GetCaseCount_;
  end;

{ Folder of the running exe, with a trailing delimiter. }
function ExeFolderOf_: string;
{ Side artefact of the running exe: <folder>\<exe base>_<Suffix>. }
function SideFile_(const Suffix: string): string;

var
  GStage: string = '';

implementation

function ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + ChangeFileExt(ExtractFileName(ParamStr(0)), '') + '_' + Suffix;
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

constructor TClaimsDesk.Create;
begin
  inherited Create;
  FFilter := '';
  FReady := False;
  FError := '';
end;

function TClaimsDesk.GetCaseCount_: Integer;
begin
  Result := Length(FCases);
end;

function TClaimsDesk.Title: string;
begin
  Result := '理赔材料完整性核查台';
end;

function TClaimsDesk.Headline: string;
begin
  Result := '一次对齐材料清单、时间线、金额和身份信息；缺什么、哪里矛盾、先补哪一件。';
end;

function TClaimsDesk.InfoText: string;
begin
  Result :=
    '用途：把一份理赔包拆成 6 项必备材料、3 个日期和 1 组金额，逐案给出缺口与矛盾。' +
    sLineBreak +
    '规则：报案早于出险、凭证早于出险、报案延迟超过 30 天、差额超过 max(300, 10%) 均记为矛盾。' +
    sLineBreak +
    '路径：点任一行看清单勾选、时间线、金额差与客户回复草稿；输入险种或案件号只看相关案件。';
end;

function TClaimsDesk.InputSample: string;
begin
  Result := '车险';
end;

procedure TClaimsDesk.AddCase_(const Id, Kind: string; const ReportDay,
  IncidentDay, ProofDay: TDateTime; const ClaimAmount, ProofAmount: Double;
  const Docs: Integer; const Note: string);
var
  N: Integer;
begin
  N := Length(FCases);
  SetLength(FCases, N + 1);
  FCases[N].Id := Id;
  FCases[N].Kind := Kind;
  FCases[N].ReportDay := ReportDay;
  FCases[N].IncidentDay := IncidentDay;
  FCases[N].ProofDay := ProofDay;
  FCases[N].ClaimAmount := ClaimAmount;
  FCases[N].ProofAmount := ProofAmount;
  FCases[N].Docs := Docs;
  FCases[N].Note := Note;
end;

{ Eight packages, one per row of the source demo.  The document word is kept as a
  bitmask: bit 0 policy, 1 incident/diagnosis proof, 2 invoice, 3 itemised bill,
  4 identity, 5 bank card. }
procedure TClaimsDesk.LoadDefault;
begin
  GStage := 'load: embedded';
  FCases := nil;
  FFilter := '';
  AddCase_('CL-2601', '车险', EncodeDate(2026, 3, 2), EncodeDate(2026, 3, 1),
    EncodeDate(2026, 3, 3), 12800, 12300, 1 or 16 or 32,
    '三责车损，客户只发了现场照片');
  AddCase_('CL-2602', '医疗险', EncodeDate(2026, 3, 5), EncodeDate(2026, 2, 20),
    EncodeDate(2026, 3, 4), 28600, 28600, 63,
    '住院费用，材料齐全');
  AddCase_('CL-2603', '财产险', EncodeDate(2026, 3, 8), EncodeDate(2026, 3, 6),
    EncodeDate(2026, 3, 10), 56000, 48000, 1 or 4 or 16 or 32,
    '仓库火灾，损失清单未盖章');
  AddCase_('CL-2604', '车险', EncodeDate(2026, 3, 10), EncodeDate(2026, 2, 28),
    EncodeDate(2026, 3, 9), 8600, 8600, 1 or 4 or 8 or 16 or 32,
    '单方事故，缺交警认定书');
  AddCase_('CL-2605', '医疗险', EncodeDate(2026, 3, 12), EncodeDate(2026, 2, 26),
    EncodeDate(2026, 3, 11), 15300, 16000, 1 or 2 or 16 or 32,
    '门诊转住院，费用清单未齐');
  AddCase_('CL-2606', '货运险', EncodeDate(2026, 3, 2), EncodeDate(2026, 2, 25),
    EncodeDate(2026, 3, 1), 22000, 20500, 2 or 8 or 16,
    '货损，缺保单和收货人签收');
  AddCase_('CL-2607', '车险', EncodeDate(2026, 3, 11), EncodeDate(2026, 3, 9),
    EncodeDate(2026, 3, 10), 5400, 5400, 63,
    '轻微剐蹭，材料齐全');
  AddCase_('CL-2608', '责任险', EncodeDate(2026, 3, 1), EncodeDate(2026, 1, 15),
    EncodeDate(2026, 2, 28), 120000, 118000, 1 or 2 or 4 or 16 or 32,
    '第三方调解，延迟报案');
  FSourceName := 'embedded';
  FSourceDir := SideFile_('claims.csv');
  FReady := True;
  FError := '';
  BuildDisplay_;
  Recalc_;
  GStage := '';
end;

{ A side CSV replaces the embedded set.  Columns:
  case id, kind, report day, incident day, proof day, claim, proof, docs, note.
  Docs accepts either the bitmask or a document list. }
function TClaimsDesk.LoadCsvFile_(const FileName: string; out Err: string): Boolean;
var
  L: TStringList;
  P: TStringList;
  I: Integer;
  D1, D2, D3: TDateTime;
  Line_: string;
begin
  Result := False;
  Err := '';
  if not FileExists(FileName) then
    begin
      Err := 'missing claim file: ' + ExtractFileName(FileName);
      Exit;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    FCases := nil;
    FFilter := '';
    for I := 0 to L.Count - 1 do
      begin
        Line_ := Trim(L[I]);
        if Line_ = '' then
            Continue;
        P := SplitCsv_(Line_);
        try
          if P.Count < 9 then
              Continue;
          { The header row is recognised by its first cell, BOM stripped. }
          if (Trim(P[0]) = '案件号') or (Trim(P[0]) = #$EF#$BB#$BF + '案件号') then
              Continue;
          if not ParseDate_(Trim(P[2]), D1) then
              Continue;
          if not ParseDate_(Trim(P[3]), D2) then
              D2 := D1;
          if not ParseDate_(Trim(P[4]), D3) then
              D3 := D1;
          AddCase_(Trim(P[0]), Trim(P[1]), D1, D2, D3, ParseMoney_(P[5]),
            ParseMoney_(P[6]), ParseDocs_(P[7]), Trim(P[8]));
        finally
          P.Free;
        end;
      end;
    if Length(FCases) = 0 then
      begin
        Err := 'no usable claim row in ' + ExtractFileName(FileName);
        Exit;
      end;
    FSourceName := ExtractFileName(FileName);
    FSourceDir := ExtractFileDir(FileName);
    FReady := True;
    BuildDisplay_;
    Recalc_;
    Result := True;
  finally
    L.Free;
  end;
end;

procedure TClaimsDesk.LoadFile(const FileName: string);
var
  Err: string;
begin
  if not LoadCsvFile_(FileName, Err) then
    begin
      FError := Err;
      FReady := False;
    end;
end;

function TClaimsDesk.DocName_(const Index: Integer): string;
begin
  case Index of
    0: Result := '保单';
    1: Result := '事故/诊断证明';
    2: Result := '发票';
    3: Result := '费用明细';
    4: Result := '身份证明';
    5: Result := '银行卡';
  else
    Result := '材料' + IntToStr(Index + 1);
  end;
end;

function TClaimsDesk.HasDoc_(const C: TClaimCase; const Index: Integer): Boolean;
begin
  Result := (C.Docs and (1 shl Index)) <> 0;
end;

function TClaimsDesk.CompleteCount_(const C: TClaimCase): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to CLAIM_DOC_COUNT - 1 do
      if HasDoc_(C, I) then
          Inc(Result);
end;

function TClaimsDesk.MissingText_(const C: TClaimCase): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to CLAIM_DOC_COUNT - 1 do
      if not HasDoc_(C, I) then
        begin
          if Result <> '' then
              Result := Result + '、';
          Result := Result + DocName_(I);
        end;
  if Result = '' then
      Result := '无';
end;

function TClaimsDesk.FmtMoney_(const V: Double): string;
begin
  Result := FormatFloat('#,##0', V);
end;

function TClaimsDesk.FmtDate_(const D: TDateTime): string;
begin
  Result := FormatDateTime('yyyy-mm-dd', D);
end;

function TClaimsDesk.Days_(const A, B: TDateTime): Integer;
begin
  Result := DaysBetween(A, B);
end;

function TClaimsDesk.DiffPercent_(const C: TClaimCase): Double;
begin
  if C.ClaimAmount <= 0 then
      Result := 0
  else
      Result := Abs(C.ClaimAmount - C.ProofAmount) / C.ClaimAmount * 100;
end;

{ The tolerance word on its own, so the detail panel does not print the same two
  amounts twice: the grid column shows amounts + word, the memo shows the gap and
  the word. }
function TClaimsDesk.ToleranceWord_(const C: TClaimCase): string;
begin
  if DiffPercent_(C) > 10 then
      Result := '超限'
  else if DiffPercent_(C) > 5 then
      Result := '关注'
  else
      Result := '可接受';
end;

function TClaimsDesk.AmountText_(const C: TClaimCase): string;
var
  Diff: Double;
begin
  Diff := Abs(C.ClaimAmount - C.ProofAmount);
  Result := FmtMoney_(C.ClaimAmount) + '/' + FmtMoney_(C.ProofAmount) +
    ' · 差 ' + FmtMoney_(Diff) + ' (' + FormatFloat('0.0', DiffPercent_(C)) + '%) ' +
    ToleranceWord_(C);
end;

{ Every conflict is named with its number, so a handler can act on it instead of
  re-deriving it. }
function TClaimsDesk.ConflictText_(const C: TClaimCase): string;
var
  LateDays: Integer;

  procedure Add_(const S: string);
  begin
    if Result <> '' then
        Result := Result + '；';
    Result := Result + S;
  end;

begin
  Result := '';
  if C.ReportDay < C.IncidentDay then
      Add_('报案日期早于出险日期');
  if C.ProofDay < C.IncidentDay then
      Add_('发票日期早于出险日期');
  LateDays := Days_(C.ReportDay, C.IncidentDay);
  if LateDays > CLAIM_DAYS_LATE then
      Add_('报案延迟 ' + IntToStr(LateDays) + ' 天');
  if Abs(C.ClaimAmount - C.ProofAmount) >
    Max(CLAIM_TOLERANCE, C.ClaimAmount * 0.10) then
      Add_('申请与凭证差额超过 10%');
  if Result = '' then
      Result := '无';
end;

function TClaimsDesk.RiskText_(const C: TClaimCase): string;
var
  Complete: Integer;
begin
  Complete := CompleteCount_(C);
  if (Complete < 4) or (Pos('早于', ConflictText_(C)) > 0) or
    (Pos('延迟', ConflictText_(C)) > 0) or (DiffPercent_(C) > 10) then
      Result := '高'
  else if (Complete < CLAIM_DOC_COUNT) or (DiffPercent_(C) > 5) then
      Result := '中'
  else
      Result := '低';
end;

function TClaimsDesk.NextText_(const C: TClaimCase): string;
begin
  if CompleteCount_(C) < CLAIM_DOC_COUNT then
      Result := '补：' + MissingText_(C)
  else if Pos('超限', AmountText_(C)) > 0 then
      Result := '核对差额凭证'
  else if Pos('延迟', ConflictText_(C)) > 0 then
      Result := '补充延迟报案说明'
  else
      Result := '材料齐全，转人工复核';
end;

function TClaimsDesk.NextShort_(const C: TClaimCase): string;
var
  Missing: Integer;
begin
  Missing := CLAIM_DOC_COUNT - CompleteCount_(C);
  if Missing > 0 then
      Result := '补' + IntToStr(Missing) + '项'
  else if Pos('超限', AmountText_(C)) > 0 then
      Result := '核对差额'
  else if Pos('延迟', ConflictText_(C)) > 0 then
      Result := '补延迟说明'
  else
      Result := '转复核';
end;

function TClaimsDesk.IsAutoPass_(const C: TClaimCase): Boolean;
begin
  Result := (CompleteCount_(C) = CLAIM_DOC_COUNT) and
    (ConflictText_(C) = '无') and
    (Pos('超限', AmountText_(C)) = 0);
end;

{ ASCII-only upper case.  AnsiUpperCase goes through the CP_ACP string manager,
  which reinterprets UTF-8 bytes as ANSI and can corrupt them; only the ASCII
  letters matter for case-insensitive search here. }
function UpAscii_(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'a') and (Result[I] <= 'z') then
        Result[I] := Char(Ord(Result[I]) - 32);
end;

{ Filter tokens: the separators are ASCII plus the three-byte Chinese marks, so
  they are matched as byte sequences, never as single bytes. }
function TClaimsDesk.Tokens_(const S: string): TStringList;
var
  I, Step, Start: Integer;
  T: string;
begin
  Result := TStringList.Create;
  Start := 1;
  I := 1;
  while I <= Length(S) + 1 do
    begin
      if I > Length(S) then
          Step := 1
      else
          Step := CharLen_(S, I);
      T := Copy(S, I, Step);
      if (I > Length(S)) or (T = ' ') or (T = #9) or (T = #13) or (T = #10) or
        (T = ',') or (T = '，') or (T = '。') or (T = ';') or (T = '；') or
        (T = '、') or (T = '/') or (T = '|') then
        begin
          T := Trim(Copy(S, Start, I - Start));
          if T <> '' then
              Result.Add(T);
          Start := I + Step;
        end;
      Inc(I, Step);
    end;
end;

{ Case-insensitive substring score over the fields a handler would search. }
function TClaimsDesk.MatchScore_(const C: TClaimCase; const Tokens: TStringList): Integer;
var
  I: Integer;
  Hay: string;
begin
  Result := 0;
  Hay := C.Id + ' ' + C.Kind + ' ' + C.Note + ' ' + MissingText_(C) + ' ' +
    NextText_(C);
  for I := 0 to Tokens.Count - 1 do
      if (Tokens[I] <> '') and (Pos(UpAscii_(Tokens[I]),
        UpAscii_(Hay)) > 0) then
          Inc(Result);
end;

procedure TClaimsDesk.BuildDisplay_;
var
  I, Score: Integer;
  Tokens: TStringList;
  T: string;
begin
  SetLength(FDisplay, 0);
  T := Trim(FFilter);
  if T = '' then
    begin
      SetLength(FDisplay, Length(FCases));
      for I := 0 to High(FCases) do
          FDisplay[I] := I;
      Exit;
    end;
  Tokens := Tokens_(T);
  try
    if Tokens.Count = 0 then
        Tokens.Add(T);
    for I := 0 to High(FCases) do
      begin
        Score := MatchScore_(FCases[I], Tokens);
        if Score > 0 then
          begin
            SetLength(FDisplay, Length(FDisplay) + 1);
            FDisplay[High(FDisplay)] := I;
          end;
      end;
  finally
    Tokens.Free;
  end;
end;

procedure TClaimsDesk.Recalc_;
var
  I, J, SumComplete: Integer;
  C: TClaimCase;
begin
  FDone := Length(FDisplay);
  FMissing := 0;
  FConflicts := 0;
  FAutoPass := 0;
  SumComplete := 0;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      C := FCases[J];
      Inc(FMissing, CLAIM_DOC_COUNT - CompleteCount_(C));
      if ConflictText_(C) <> '无' then
          Inc(FConflicts);
      if IsAutoPass_(C) then
          Inc(FAutoPass);
      Inc(SumComplete, CompleteCount_(C));
    end;
  if FDone = 0 then
      FAvgComplete := 0
  else
      FAvgComplete := SumComplete / (FDone * CLAIM_DOC_COUNT) * 100;
end;

procedure TClaimsDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

procedure TClaimsDesk.Run_;
begin
  BuildDisplay_;
  Recalc_;
end;

function TClaimsDesk.KpiCount: Integer;
begin
  Result := 5;
end;

function TClaimsDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '在办案件';
        Result.Value := IntToStr(FDone) + ' 件';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '平均完整度';
        Result.Value := FormatFloat('0', FAvgComplete) + '%';
        Result.Detail := '按 6 项必备材料计算';
      end;
    2:
      begin
        Result.Caption := '缺失材料';
        Result.Value := IntToStr(FMissing) + ' 项';
        Result.Detail := '可直接生成补件清单';
      end;
    3:
      begin
        Result.Caption := '金额/时间矛盾';
        Result.Value := IntToStr(FConflicts) + ' 件';
        Result.Detail := '差额、日期或延迟报案';
      end;
    4:
      begin
        Result.Caption := '可自动通过';
        Result.Value := IntToStr(FAutoPass) + ' 件';
        Result.Detail := '材料全、无矛盾、金额可接受';
      end;
  end;
end;

function TClaimsDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

function TClaimsDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    { Weights, not pixels.  案件号 has to hold CL-2601, 缺失材料 the longest missing
      list (three document names, 15 characters), 金额核对 two amounts with a gap
      marker.  The missing list is the widest field on purpose: it is the column the
      handler acts on, and a clipped list would hide a document. }
    0: begin Result.Title := '案件号'; Result.Width := 0.95; end;
    1: begin Result.Title := '险种'; Result.Width := 0.80; end;
    2: begin Result.Title := '报案日'; Result.Width := 1.00; end;
    3: begin Result.Title := '完整率'; Result.Width := 0.60; end;
    4: begin Result.Title := '缺失材料'; Result.Width := 2.60; end;
    5: begin Result.Title := '金额核对'; Result.Width := 1.70; end;
    6: begin Result.Title := '风险'; Result.Width := 0.50; end;
    7: begin Result.Title := '下一步'; Result.Width := 0.90; end;
  end;
end;

function TClaimsDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function TClaimsDesk.Cell(const Row, Col: Integer): string;
var
  C: TClaimCase;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Exit;
  C := FCases[FDisplay[Row]];
  case Col of
    0: Result := C.Id;
    1: Result := C.Kind;
    2: Result := FmtDate_(C.ReportDay);
    3: Result := IntToStr(CompleteCount_(C)) + '/6';
    4: Result := MissingText_(C);
    5: Result := FmtMoney_(C.ClaimAmount) + '/' + FmtMoney_(C.ProofAmount);
    6: Result := RiskText_(C);
    7: Result := NextShort_(C);
  end;
end;

function TClaimsDesk.CutChars_(const S: string; const AMax: Integer): string;
var
  P, N: Integer;
begin
  Result := '';
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < AMax) do
    begin
      Inc(P, CharLen_(S, P));
      Inc(N);
    end;
  Result := Copy(S, 1, P - 1);
end;

{ Eight blocks, each one answering a question the handler would otherwise ask on
  the phone: what is missing, is the timeline sane, does the money add up, what do
  I do first, what do I tell the customer. }
function TClaimsDesk.Detail(const Row: Integer): string;
var
  C: TClaimCase;
  I, LateDays, Done_: Integer;
  Check: string;
  L: TStringList;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Exit;
  C := FCases[FDisplay[Row]];
  L := TStringList.Create;
  try
    L.Add('【案件】' + C.Id + ' · ' + C.Kind);
    L.Add('状态：材料 ' + IntToStr(CompleteCount_(C)) + '/6 · 风险 ' + RiskText_(C));
    L.Add('备注：' + C.Note);
    L.Add('');
    L.Add('【材料清单】');
    for I := 0 to CLAIM_DOC_COUNT - 1 do
      begin
        if HasDoc_(C, I) then
            Check := '[有] '
        else
            Check := '[缺] ';
        L.Add(Check + DocName_(I));
      end;
    L.Add('');
    L.Add('【时间线】');
    L.Add('出险/就诊：' + FmtDate_(C.IncidentDay));
    L.Add('报案：' + FmtDate_(C.ReportDay) + '（出险后 ' +
      IntToStr(Days_(C.ReportDay, C.IncidentDay)) + ' 天）');
    L.Add('凭证日期：' + FmtDate_(C.ProofDay));
    LateDays := Days_(C.ReportDay, C.IncidentDay);
    if LateDays > CLAIM_DAYS_LATE then
        L.Add('提示：超过 ' + IntToStr(CLAIM_DAYS_LATE) + ' 天报案，需要客户书面说明。');
    L.Add('');
    L.Add('【金额核对】');
    L.Add('申请 ' + FmtMoney_(C.ClaimAmount) + ' 元 / 凭证 ' +
      FmtMoney_(C.ProofAmount) + ' 元');
    L.Add('差额 ' + FmtMoney_(Abs(C.ClaimAmount - C.ProofAmount)) + ' 元（' +
      FormatFloat('0.0', DiffPercent_(C)) + '%）· ' + ToleranceWord_(C));
    L.Add('');
    L.Add('【矛盾与缺口】');
    L.Add('- 缺失：' + MissingText_(C));
    L.Add('- 一致性：' + ConflictText_(C));
    L.Add('');
    L.Add('【下一步】');
    L.Add('1. ' + NextText_(C));
    if CompleteCount_(C) < CLAIM_DOC_COUNT then
        L.Add('2. 给客户发补件清单，并约定 3 个工作日内回传。')
    else if RiskText_(C) <> '低' then
        L.Add('2. 转复核岗核对原始凭证，暂不进入赔付。')
    else
        L.Add('2. 进入常规复核，保留抽查比例。');
    L.Add('3. 在系统里记录本次核对时间与操作人。');
    L.Add('');
    L.Add('【客户回复草稿】');
    Done_ := CompleteCount_(C);
    if Done_ < CLAIM_DOC_COUNT then
        L.Add('您好，您的案件 ' + C.Id + ' 还缺 ' + MissingText_(C) +
          '。请补齐后回复本消息，我们会优先安排复核。')
    else if RiskText_(C) = '高' then
        L.Add('您好，案件 ' + C.Id + ' 的材料已收到，但 ' + ConflictText_(C) +
          '，需要您补充说明或原始凭证。')
    else
        L.Add('您好，案件 ' + C.Id + ' 材料已齐，我们正在复核，预计 2 个工作日内反馈。');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function TClaimsDesk.CompleteOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := -1
  else
      Result := CompleteCount_(FCases[FDisplay[Row]]);
end;

function TClaimsDesk.RiskOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := ''
  else
      Result := RiskText_(FCases[FDisplay[Row]]);
end;

function TClaimsDesk.MissingOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := ''
  else
      Result := MissingText_(FCases[FDisplay[Row]]);
end;

function TClaimsDesk.ConflictOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := ''
  else
      Result := ConflictText_(FCases[FDisplay[Row]]);
end;

function TClaimsDesk.AutoPassOfRow_(const Row: Integer): Boolean;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := False
  else
      Result := IsAutoPass_(FCases[FDisplay[Row]]);
end;

function TClaimsDesk.RowOfId_(const Id: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Length(FDisplay) - 1 do
    if FCases[FDisplay[I]].Id = Id then
        Exit(I);
end;

function TClaimsDesk.SplitCsv_(const Line_: string): TStringList;
var
  I: Integer;
  C: Char;
  Field_: string;
  InQuotes: Boolean;

  procedure AddField_;
  begin
    Result.Add(Field_);
    Field_ := '';
  end;

begin
  Result := TStringList.Create;
  Field_ := '';
  InQuotes := False;
  I := 1;
  while I <= Length(Line_) do
    begin
      C := Line_[I];
      if InQuotes then
        begin
          if C = '"' then
            begin
              if (I < Length(Line_)) and (Line_[I + 1] = '"') then
                begin
                  Field_ := Field_ + '"';
                  Inc(I);
                end
              else
                  InQuotes := False;
            end
          else
              Field_ := Field_ + C;
        end
      else if C = '"' then
          InQuotes := True
      else if C = ',' then
          AddField_
      else
          Field_ := Field_ + C;
      Inc(I);
    end;
  AddField_;
end;

function TClaimsDesk.ParseMoney_(const S: string): Double;
var
  T: string;
begin
  T := StringReplace(Trim(S), ',', '', [rfReplaceAll]);
  T := StringReplace(T, ' ', '', [rfReplaceAll]);
  Result := StrToFloatDef(T, 0);
end;

function TClaimsDesk.ParseDate_(const S: string; out D: TDateTime): Boolean;
var
  P1, P2: Integer;
  Y, M, DD: Integer;
begin
  Result := False;
  D := 0;
  P1 := Pos('-', S);
  if P1 = 0 then
      P1 := Pos('/', S);
  if P1 = 0 then
      Exit;
  P2 := PosEx('-', S, P1 + 1);
  if P2 = 0 then
      P2 := PosEx('/', S, P1 + 1);
  if P2 = 0 then
      Exit;
  if not TryStrToInt(Copy(S, 1, P1 - 1), Y) then
      Exit;
  if not TryStrToInt(Copy(S, P1 + 1, P2 - P1 - 1), M) then
      Exit;
  if not TryStrToInt(Copy(S, P2 + 1, Length(S) - P2), DD) then
      Exit;
  Result := TryEncodeDate(Y, M, DD, D);
end;

{ Docs accepts the bitmask or a document list, so a hand written CSV still works. }
function TClaimsDesk.ParseDocs_(const S: string): Integer;
var
  T: string;
  N: Integer;
begin
  Result := 0;
  T := Trim(S);
  if T = '' then
      Exit;
  if TryStrToInt(T, N) then
    begin
      if (N >= 0) and (N <= 63) then
          Result := N;
      Exit;
    end;
  if Pos('保单', T) > 0 then Result := Result or 1;
  if (Pos('事故', T) > 0) or (Pos('诊断', T) > 0) then Result := Result or 2;
  if Pos('发票', T) > 0 then Result := Result or 4;
  if Pos('明细', T) > 0 then Result := Result or 8;
  if Pos('身份', T) > 0 then Result := Result or 16;
  if Pos('银行', T) > 0 then Result := Result or 32;
end;

function TClaimsDesk.EscapeCsv_(const S: string): string;
begin
  Result := S;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function TClaimsDesk.ExportCsv(const FileName: string;
  out Message_: string): Boolean;
var
  L: TStringList;
  I, J: Integer;
  Line_: string;
begin
  Result := False;
  Message_ := '';
  if Length(FDisplay) = 0 then
    begin
      Message_ := 'no rows';
      Exit;
    end;
  L := TStringList.Create;
  try
    Line_ := '';
    for J := 0 to ColumnCount - 1 do
      begin
        if J > 0 then
            Line_ := Line_ + ',';
        Line_ := Line_ + EscapeCsv_(Column(J).Title);
      end;
    L.Add(Line_);
    for I := 0 to RowCount - 1 do
      begin
        Line_ := '';
        for J := 0 to ColumnCount - 1 do
          begin
            if J > 0 then
                Line_ := Line_ + ',';
            Line_ := Line_ + EscapeCsv_(Cell(I, J));
          end;
        L.Add(Line_);
      end;
    L.SaveToFile(FileName);
    Message_ := IntToStr(RowCount) + ' rows';
    Result := FileExists(FileName);
  finally
    L.Free;
  end;
end;

end.
