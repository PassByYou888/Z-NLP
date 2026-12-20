{
  Demo 539 - bid eligibility review desk, model.

  Public procurement reviewers repeat the same eight checks on every package:
  business licence, qualification grade and expiry, safety production licence,
  track record, project manager certificate, bid bond, credit record, signature.
  A ninth flag - a bidder related to another bidder in the same lot - is reported
  separately because it is not the bidder's paperwork that is wrong.

  The desk answers three questions per bidder: is anything disqualifying (废标),
  is anything correctable before the deadline (补正), and what is the first thing
  the reviewer has to fix.  Everything is synthetic; the output is a review aid,
  not a legal ruling.

  Dates are compared against a fixed opening day, 2026-04-10, so the demo result
  does not drift with the system clock.
}

unit _539_BidCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, DateUtils, StrUtils;

type
  { One of the eight checks, as the reviewer reads it. }
  TCheckState = (csPass, csFix, csFail, csNa);

  TBidder = record
    Id: string;
    Name: string;
    Segment: string;
    LicenseValid: Boolean;
    QualLevel: string;
    QualExpiry: TDateTime;
    SafetyRequired: Boolean;
    SafetyExpiry: TDateTime;
    PerfCount: Integer;
    PerfAmount: Double;
    PmRequired: Boolean;
    PmCert: Boolean;
    PmExpiry: TDateTime;
    BondAmount: Double;
    BondRequired: Double;
    Credit: Boolean;
    CreditNote: string;
    Signed: Boolean;
    Related: Boolean;
    RelatedNote: string;
    Note: string;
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
    Value: Integer;
    MaxValue: Integer;
    Detail: string;
  end;

  TBidDesk = class
  private
    FBids: array of TBidder;
    FDisplay: array of Integer;
    FFilter: string;
    FWatch: array of string;
    FReady: Boolean;
    FError: string;
    FSourceName: string;
    FSourceDir: string;
    FPass, FFix, FFail, FBondGap, FRelated: Integer;
    procedure AddBidder_(const B: TBidder);
    procedure ParseLines_(const Lines: TStringList);
    function SplitCsv_(const Line_: string): TArray<string>;
    function ParseBool_(const S: string): Boolean;
    function ParseMoney_(const S: string): Double;
    function ParseDate_(const S: string; out D: TDateTime): Boolean;
    function Tokens_(const S: string): TArray<string>;
    function Haystack_(const B: TBidder): string;
    procedure BuildDisplay_;
    procedure Recalc_;
    function IndexOfRow_(const Row: Integer): Integer;
    function StateOf_(const B: TBidder; const Item: Integer): TCheckState;
    function StateText_(const S: TCheckState): string;
    function IssueText_(const B: TBidder; const Item: Integer): string;
    function IssueShort_(const B: TBidder): string;
    function Verdict_(const B: TBidder): string;
    function HardOf_(const B: TBidder): Integer;
    function FixOf_(const B: TBidder): Integer;
    function PrimaryIssue_(const B: TBidder): string;
    function DaysLeft_(const D: TDateTime): Integer;
    function ReqCount_(const Segment: string): Integer;
    function ReqAmount_(const Segment: string): Double;
    function RequiredLevel_(const Segment: string): string;
    function LevelOk_(const Segment, Level: string): Boolean;
    function DefaultBond_(const Segment: string): Double;
    function FmtDate_(const D: TDateTime): string;
    function FmtMoney_(const V: Double): string;
    function EscapeCsv_(const S: string): string;
    function SaveUtf8Lines_(const FileName: string; L: TStringList): Boolean;
    function ExeFolderOf_: string;
    function DataFileOf_: string;
    function ItemName_(const Item: Integer): string;
    function GetCount_: Integer;
    function GetWatchCount_: Integer;
    function GetBidderTotal_: Integer;
  public
    constructor Create;
    procedure LoadDefault;
    procedure LoadFile(const FileName: string);
    procedure ProcessInput(const Text: string);
    procedure Run_;

    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSourceName;
    property SourceDir_: string read FSourceDir;
    property Count_: Integer read GetCount_;
    property PassCount_: Integer read FPass;
    property FixCount_: Integer read FFix;
    property FailCount_: Integer read FFail;
    property BondGap_: Integer read FBondGap;
    property RelatedCount_: Integer read FRelated;
    property WatchCount_: Integer read GetWatchCount_;
    property BidderTotal_: Integer read GetBidderTotal_;

    function Title: string;
    function Headline: string;
    function InfoText: string;
    function InputSample: string;
    function FileFilter: string;
    function OpeningText_: string;
    function ItemTotal_: Integer;
    function ItemNameOf_(const Item: Integer): string;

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

    { Row accessors, so the form can assert on named values instead of column
      numbers, which change between demos. }
    function IdOfRow_(const Row: Integer): string;
    function NameOfRow_(const Row: Integer): string;
    function SegmentOfRow_(const Row: Integer): string;
    function VerdictOfRow_(const Row: Integer): string;
    function IssueShortOfRow_(const Row: Integer): string;
    function PrimaryOfRow_(const Row: Integer): string;
    function IssueCountOfRow_(const Row: Integer): Integer;
    function HardOfRow_(const Row: Integer): Integer;
    function FixOfRow_(const Row: Integer): Integer;
    function BondGapOfRow_(const Row: Integer): Boolean;
    function RelatedOfRow_(const Row: Integer): Boolean;
    function StateOfRow_(const Row, Item: Integer): string;
    function RowOfId_(const Id: string): Integer;

  end;

const
  ITEM_COUNT = 8;
  OPENING_YEAR = 2026;
  OPENING_MONTH = 4;
  OPENING_DAY = 10;
  DATA_STEM = '_539_NLP_BidCheck_data_';

implementation

function TBidDesk.ExeFolderOf_: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function TBidDesk.DataFileOf_: string;
begin
  Result := ExeFolderOf_ + DATA_STEM + 'bids.csv';
end;

constructor TBidDesk.Create;
begin
  inherited Create;
  FReady := False;
  FError := '';
  FFilter := '';
end;

function TBidDesk.GetCount_: Integer;
begin
  Result := Length(FDisplay);
end;

function TBidDesk.GetWatchCount_: Integer;
begin
  Result := Length(FWatch);
end;

{ Every bidder in the file, before the filter: the status line needs the
  denominator, while Count_ is what the table currently shows. }
function TBidDesk.GetBidderTotal_: Integer;
begin
  Result := Length(FBids);
end;

function TBidDesk.ItemTotal_: Integer;
begin
  Result := ITEM_COUNT;
end;
function TBidDesk.ItemNameOf_(const Item: Integer): string;
begin
  Result := ItemName_(Item);
end;

function TBidDesk.Title: string;
begin
  Result := '投标资格性审查台';
end;

function TBidDesk.Headline: string;
begin
  Result := '八项资格一次核完：证书是否有效、业绩够不够、保证金差多少、有没有关联投标';
end;

function TBidDesk.InfoText: string;
begin
  Result := '适用场景：招投标代理、采购中心、施工企业投标岗。' + sLineBreak +
    '输入投标人、标段或资质关键词，桌面保留相关投标人，并给出通过 / 补正 / 废标风险与首要问题。';
end;

function TBidDesk.InputSample: string;
begin
  Result := '市政';
end;

function TBidDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|Text (*.txt)|*.txt|All files (*.*)|*.*';
end;

function TBidDesk.OpeningText_: string;
begin
  Result := FormatDateTime('yyyy-mm-dd', EncodeDate(OPENING_YEAR, OPENING_MONTH, OPENING_DAY));
end;

function TBidDesk.DaysLeft_(const D: TDateTime): Integer;
begin
  if D <= 0 then
      Result := -9999
  else
      Result := Trunc(D - EncodeDate(OPENING_YEAR, OPENING_MONTH, OPENING_DAY));
end;

function TBidDesk.FmtDate_(const D: TDateTime): string;
begin
  if D <= 0 then
      Result := '未填'
  else
      Result := FormatDateTime('yyyy-mm-dd', D);
end;

function TBidDesk.FmtMoney_(const V: Double): string;
begin
  Result := FormatFloat('#,##0.##', V);
end;

function TBidDesk.ReqCount_(const Segment: string): Integer;
begin
  if Pos('市政', Segment) > 0 then
      Result := 3
  else
      Result := 2;
end;

function TBidDesk.ReqAmount_(const Segment: string): Double;
begin
  if Pos('市政', Segment) > 0 then
      Result := 800
  else if Pos('装修', Segment) > 0 then
      Result := 300
  else if (Pos('弱电', Segment) > 0) or (Pos('智能化', Segment) > 0) then
      Result := 200
  else
      Result := 150;
end;

function TBidDesk.RequiredLevel_(const Segment: string): string;
begin
  if Pos('市政', Segment) > 0 then
      Result := '市政公用二级及以上'
  else if Pos('装修', Segment) > 0 then
      Result := '建筑装修二级及以上'
  else if (Pos('弱电', Segment) > 0) or (Pos('智能化', Segment) > 0) then
      Result := '电子与智能化二级及以上'
  else
      Result := '园林绿化二级及以上';
end;

{ A grade counts only when it names the right trade and a top-two level; a
  suspended or expired grade never counts, whatever it says. }
function TBidDesk.LevelOk_(const Segment, Level: string): Boolean;
begin
  Result := False;
  if (Level = '') or (Pos('暂扣', Level) > 0) or (Pos('过期', Level) > 0) then
      Exit;
  if Pos('市政', Segment) > 0 then
      Result := (Pos('市政', Level) > 0) and
        ((Pos('一级', Level) > 0) or (Pos('二级', Level) > 0))
  else if Pos('装修', Segment) > 0 then
      Result := ((Pos('装修', Level) > 0) or (Pos('建筑', Level) > 0)) and
        ((Pos('一级', Level) > 0) or (Pos('二级', Level) > 0))
  else if (Pos('弱电', Segment) > 0) or (Pos('智能化', Segment) > 0) then
      Result := ((Pos('电子', Level) > 0) or (Pos('智能化', Level) > 0)) and
        ((Pos('一级', Level) > 0) or (Pos('二级', Level) > 0))
  else
      Result := ((Pos('园林', Level) > 0) or (Pos('绿化', Level) > 0)) and
        ((Pos('一级', Level) > 0) or (Pos('二级', Level) > 0));
end;

function TBidDesk.DefaultBond_(const Segment: string): Double;
begin
  if Pos('市政', Segment) > 0 then
      Result := 50
  else if Pos('装修', Segment) > 0 then
      Result := 20
  else if (Pos('弱电', Segment) > 0) or (Pos('智能化', Segment) > 0) then
      Result := 20
  else
      Result := 15;
end;

function TBidDesk.ItemName_(const Item: Integer): string;
begin
  case Item of
    0: Result := '营业执照';
    1: Result := '资质证书';
    2: Result := '安全生产许可证';
    3: Result := '业绩数量与金额';
    4: Result := '项目经理证书';
    5: Result := '投标保证金';
    6: Result := '信用记录';
  else
    Result := '签署与盖章';
  end;
end;

{ The eight checks, in review order.  A date inside thirty days of the opening
  is correctable; a date already past is not. }
function TBidDesk.StateOf_(const B: TBidder; const Item: Integer): TCheckState;
var
  Days: Integer;
begin
  Result := csPass;
  case Item of
    0:
      if not B.LicenseValid then
          Result := csFail;
    1:
      if (B.QualLevel = '') or (not LevelOk_(B.Segment, B.QualLevel)) then
          Result := csFail
      else
        begin
          Days := DaysLeft_(B.QualExpiry);
          if Days < 0 then
              Result := csFail
          else if Days <= 30 then
              Result := csFix;
        end;
    2:
      if not B.SafetyRequired then
          Result := csNa
      else
        begin
          Days := DaysLeft_(B.SafetyExpiry);
          if Days < 0 then
              Result := csFail
          else if Days <= 30 then
              Result := csFix;
        end;
    3:
      if B.PerfCount <= 0 then
          Result := csFail
      else if (B.PerfCount < ReqCount_(B.Segment)) or
        (B.PerfAmount < ReqAmount_(B.Segment)) then
          Result := csFix;
    4:
      if not B.PmRequired then
          Result := csNa
      else if (not B.PmCert) or (B.PmExpiry <= 0) then
          Result := csFix
      else
        begin
          Days := DaysLeft_(B.PmExpiry);
          if Days < 0 then
              Result := csFail
          else if Days <= 30 then
              Result := csFix;
        end;
    5:
      if B.BondRequired <= 0 then
          Result := csPass
      else if B.BondAmount >= B.BondRequired then
          Result := csPass
      else if B.BondAmount >= B.BondRequired * 0.8 then
          Result := csFix
      else
          Result := csFail;
    6:
      if not B.Credit then
          Result := csFail;
    7:
      if not B.Signed then
          Result := csFail;
  end;
end;

function TBidDesk.StateText_(const S: TCheckState): string;
begin
  case S of
    csPass: Result := '通过';
    csFix: Result := '补正';
    csFail: Result := '废标';
  else
    Result := '不适用';
  end;
end;

function TBidDesk.IssueText_(const B: TBidder; const Item: Integer): string;
var
  Days: Integer;
begin
  Result := '无';
  case Item of
    0:
      if not B.LicenseValid then
          Result := '营业执照无效或已过期';
    1:
      if B.QualLevel = '' then
          Result := '未提供资质证书'
      else if not LevelOk_(B.Segment, B.QualLevel) then
          Result := '资质等级不足：' + B.QualLevel + '，需' + RequiredLevel_(B.Segment)
      else
        begin
          Days := DaysLeft_(B.QualExpiry);
          if Days < 0 then
              Result := '资质证书已于 ' + FmtDate_(B.QualExpiry) + ' 到期（' +
                IntToStr(-Days) + ' 天前）'
          else if Days <= 30 then
              Result := '资质证书 ' + IntToStr(Days) + ' 天内到期';
        end;
    2:
      if B.SafetyRequired then
        begin
          Days := DaysLeft_(B.SafetyExpiry);
          if Days < 0 then
              Result := '安全生产许可证已于 ' + FmtDate_(B.SafetyExpiry) + ' 到期（' +
                IntToStr(-Days) + ' 天前）'
          else if Days <= 30 then
              Result := '安全生产许可证 ' + IntToStr(Days) + ' 天内到期';
        end;
    3:
      if (B.PerfCount < ReqCount_(B.Segment)) or
        (B.PerfAmount < ReqAmount_(B.Segment)) then
          Result := '业绩 ' + IntToStr(B.PerfCount) + ' 项/' +
            FmtMoney_(B.PerfAmount) + ' 万，低于 ' +
            IntToStr(ReqCount_(B.Segment)) + ' 项/' +
            FmtMoney_(ReqAmount_(B.Segment)) + ' 万';
    4:
      if B.PmRequired then
        begin
          if not B.PmCert then
              Result := '项目经理证书缺失'
          else if B.PmExpiry <= 0 then
              Result := '项目经理证到期日未填'
          else
            begin
              Days := DaysLeft_(B.PmExpiry);
              if Days < 0 then
                  Result := '项目经理证已于 ' + FmtDate_(B.PmExpiry) + ' 到期'
              else if Days <= 30 then
                  Result := '项目经理证 ' + IntToStr(Days) + ' 天内到期';
            end;
        end;
    5:
      if B.BondAmount < B.BondRequired then
          Result := '保证金 ' + FmtMoney_(B.BondAmount) + ' 万，应缴 ' +
            FmtMoney_(B.BondRequired) + ' 万'
      else if B.Related then
          Result := '保证金 ' + FmtMoney_(B.BondAmount) + ' 万，已达要求';
    6:
      if not B.Credit then
        begin
          Result := '信用记录异常';
          if B.CreditNote <> '' then
              Result := Result + '（' + B.CreditNote + '）';
        end;
    7:
      if not B.Signed then
          Result := '投标函未签字或未盖章';
  end;
end;

function TBidDesk.HardOf_(const B: TBidder): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFail then
          Inc(Result);
  if B.Related then
      Inc(Result);
end;

function TBidDesk.FixOf_(const B: TBidder): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFix then
          Inc(Result);
end;

function TBidDesk.Verdict_(const B: TBidder): string;
begin
  if HardOf_(B) > 0 then
      Result := '废标风险'
  else if FixOf_(B) > 0 then
      Result := '需补正'
  else
      Result := '通过';
end;

{ The first hard fault in review order, then the related-bid flag, then the first
  correctable fault: the reviewer reads one line and knows what to open first. }
function TBidDesk.PrimaryIssue_(const B: TBidder): string;
var
  I: Integer;
begin
  Result := '无';
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFail then
        begin
          Result := IssueText_(B, I);
          Exit;
        end;
  if B.Related then
    begin
      if Trim(B.RelatedNote) = '' then
          Result := '与同标段其他投标人存在关联投标'
      else
          Result := B.RelatedNote;
      Exit;
    end;
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFix then
        begin
          Result := IssueText_(B, I);
          Exit;
        end;
end;

{ Four characters for the table.  The expired-date case is kept apart from the
  grade case so a reader is never told a lapsed certificate is a low grade. }
function TBidDesk.IssueShort_(const B: TBidder): string;
var
  I: Integer;
begin
  Result := '无';
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFail then
        begin
          case I of
            0: Result := '执照无效';
            1:
              if (B.QualLevel = '') or (not LevelOk_(B.Segment, B.QualLevel)) then
                  Result := '等级不足'
              else
                  Result := '资质到期';
            2: Result := '安全证到期';
            3: Result := '业绩不足';
            4: Result := '项目经理证到期';
            5: Result := '保证金不足';
            6: Result := '信用异常';
            7: Result := '未签章';
          end;
          Exit;
        end;
  if B.Related then
    begin
      Result := '关联投标';
      Exit;
    end;
  for I := 0 to ITEM_COUNT - 1 do
      if StateOf_(B, I) = csFix then
        begin
          case I of
            0: Result := '执照无效';
            1:
              if (B.QualLevel = '') then
                  Result := '缺资质'
              else if not LevelOk_(B.Segment, B.QualLevel) then
                  Result := '等级不足'
              else if DaysLeft_(B.QualExpiry) < 0 then
                  Result := '资质到期'
              else
                  Result := '资质将到期';
            2: Result := '安全证将到期';
            3: Result := '业绩不足';
            4:
              if not B.PmCert then
                  Result := '缺项目经理证'
              else
                  Result := '项目经理证将到期';
            5: Result := '保证金不足';
            6: Result := '信用异常';
            7: Result := '未签章';
          end;
          Exit;
        end;
end;

function TBidDesk.SplitCsv_(const Line_: string): TArray<string>;
var
  I: Integer;
  C: Char;
  Field_: string;
  InQuotes: Boolean;
  Fields: TArray<string>;

  procedure AddField_;
  begin
    SetLength(Fields, Length(Fields) + 1);
    Fields[High(Fields)] := Field_;
    Field_ := '';
  end;

begin
  Fields := nil;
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
  Result := Fields;
end;

function TBidDesk.ParseBool_(const S: string): Boolean;
var
  T: string;
begin
  T := LowerCase(Trim(S));
  Result := (T = '1') or (T = 'true') or (T = 'yes') or (T = 'y') or
    (T = '是') or (T = '有') or (T = '有效') or (T = '通过');
end;

function TBidDesk.ParseMoney_(const S: string): Double;
var
  T: string;
begin
  T := StringReplace(Trim(S), ',', '', [rfReplaceAll]);
  T := StringReplace(T, ' ', '', [rfReplaceAll]);
  T := StringReplace(T, '万', '', [rfReplaceAll]);
  Result := StrToFloatDef(T, 0);
end;

function TBidDesk.ParseDate_(const S: string; out D: TDateTime): Boolean;
var
  P1, P2: Integer;
  Y, M, Dd: Integer;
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
  if not TryStrToInt(Copy(S, P2 + 1, Length(S) - P2), Dd) then
      Exit;
  Result := TryEncodeDate(Y, M, Dd, D);
end;

{ Same token rule as the source: split on space and CJK/ASCII separators, keep
  every token, then require a bidder to hit at least one. }
function TBidDesk.Tokens_(const S: string): TArray<string>;
var
  I: Integer;
  T: string;
  C: Char;
begin
  Result := nil;
  T := '';
  for I := 1 to Length(S) + 1 do
    begin
      if I > Length(S) then
          C := #0
      else
          C := S[I];
      if (C = #0) or (C = ' ') or (C = #9) or (C = #13) or (C = #10) or
        (C = ',') or (C = '、') or (C = ';') or (C = '；') then
        begin
          if T <> '' then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[High(Result)] := T;
              T := '';
            end;
        end
      else
          T := T + C;
    end;
end;

function TBidDesk.Haystack_(const B: TBidder): string;
begin
  Result := B.Id + ' ' + B.Name + ' ' + B.Segment + ' ' + B.QualLevel + ' ' +
    B.CreditNote + ' ' + B.RelatedNote + ' ' + B.Note + ' ' +
    Verdict_(B) + ' ' + PrimaryIssue_(B);
end;

procedure TBidDesk.BuildDisplay_;
var
  I, J, Hits: Integer;
  Tokens: TArray<string>;
  Hay: string;
begin
  FDisplay := nil;
  FWatch := nil;
  if Trim(FFilter) = '' then
    begin
      SetLength(FDisplay, Length(FBids));
      for I := 0 to High(FBids) do
          FDisplay[I] := I;
      Exit;
    end;
  Tokens := Tokens_(FFilter);
  if Length(Tokens) = 0 then
    begin
      SetLength(Tokens, 1);
      Tokens[0] := Trim(FFilter);
    end;
  for I := 0 to High(Tokens) do
    begin
      SetLength(FWatch, Length(FWatch) + 1);
      FWatch[High(FWatch)] := Tokens[I];
    end;
  for I := 0 to High(FBids) do
    begin
      Hay := Haystack_(FBids[I]);
      Hits := 0;
      for J := 0 to High(Tokens) do
          if (Tokens[J] <> '') and (Pos(LowerCase(Tokens[J]), LowerCase(Hay)) > 0) then
              Inc(Hits);
      if Hits > 0 then
        begin
          SetLength(FDisplay, Length(FDisplay) + 1);
          FDisplay[High(FDisplay)] := I;
        end;
    end;
end;

procedure TBidDesk.Recalc_;
var
  I, J: Integer;
  B: TBidder;
begin
  FPass := 0;
  FFix := 0;
  FFail := 0;
  FBondGap := 0;
  FRelated := 0;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      B := FBids[J];
      if Verdict_(B) = '通过' then
          Inc(FPass)
      else if Verdict_(B) = '需补正' then
          Inc(FFix)
      else
          Inc(FFail);
      if (B.BondRequired > 0) and (B.BondAmount < B.BondRequired) then
          Inc(FBondGap);
      if B.Related then
          Inc(FRelated);
    end;
end;

procedure TBidDesk.AddBidder_(const B: TBidder);
var
  N: Integer;
begin
  N := Length(FBids);
  SetLength(FBids, N + 1);
  FBids[N] := B;
  if FBids[N].Id = '' then
      FBids[N].Id := Format('BS-%.3d', [N + 1]);
  if FBids[N].BondRequired <= 0 then
      FBids[N].BondRequired := DefaultBond_(FBids[N].Segment);
end;

procedure TBidDesk.ParseLines_(const Lines: TStringList);
var
  I, N: Integer;
  P: TArray<string>;
  B: TBidder;
  D: TDateTime;
begin
  FBids := nil;
  for I := 0 to Lines.Count - 1 do
    begin
      if Trim(Lines[I]) = '' then
          Continue;
      P := SplitCsv_(Lines[I]);
      N := Length(P);
      if N < 17 then
          Continue;
      if Trim(StringReplace(P[0], #$FEFF, '', [rfReplaceAll])) = '投标人' then
          Continue;
      B := Default(TBidder);
      B.Name := Trim(P[0]);
      B.Segment := Trim(P[1]);
      B.LicenseValid := ParseBool_(P[2]);
      B.QualLevel := Trim(P[3]);
      ParseDate_(Trim(P[4]), D);
      B.QualExpiry := D;
      B.SafetyRequired := ParseBool_(P[5]);
      ParseDate_(Trim(P[6]), D);
      B.SafetyExpiry := D;
      B.PerfCount := StrToIntDef(Trim(P[7]), 0);
      B.PerfAmount := ParseMoney_(P[8]);
      B.PmRequired := ParseBool_(P[9]);
      B.PmCert := ParseBool_(P[10]);
      ParseDate_(Trim(P[11]), D);
      B.PmExpiry := D;
      B.BondAmount := ParseMoney_(P[12]);
      B.BondRequired := ParseMoney_(P[13]);
      B.Credit := ParseBool_(P[14]);
      B.Signed := ParseBool_(P[15]);
      B.Related := ParseBool_(P[16]);
      if N > 17 then
          B.Note := Trim(P[17]);
      { The related-bid text is the only reason a bidder can be flagged with a
        clean checklist, so it travels in its own column; without it the desk
        would report a risk and leave the reason blank. }
      if N > 18 then
          B.RelatedNote := Trim(P[18]);
      AddBidder_(B);
    end;
end;

procedure TBidDesk.LoadDefault;
var
  L: TStringList;
begin
  FReady := False;
  FError := '';
  FBids := nil;
  FFilter := '';
  if not FileExists(DataFileOf_) then
    begin
      FError := 'missing data: ' + ExtractFileName(DataFileOf_);
      Exit;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(DataFileOf_);
    ParseLines_(L);
  finally
    L.Free;
  end;
  if Length(FBids) = 0 then
    begin
      FError := 'no bidders parsed from ' + ExtractFileName(DataFileOf_);
      Exit;
    end;
  FSourceDir := ExeFolderOf_;
  FSourceName := ExtractFileName(DataFileOf_);
  BuildDisplay_;
  Recalc_;
  FReady := True;
end;
procedure TBidDesk.LoadFile(const FileName: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    ParseLines_(L);
    if Length(FBids) = 0 then
      begin
        FReady := False;
        FError := 'no bidders in ' + ExtractFileName(FileName);
        Exit;
      end;
    FSourceName := ExtractFileName(FileName);
    FSourceDir := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(FileName)));
    BuildDisplay_;
    Recalc_;
    FReady := True;
    FError := '';
  finally
    L.Free;
  end;
end;

procedure TBidDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

procedure TBidDesk.Run_;
begin
  BuildDisplay_;
  Recalc_;
end;

function TBidDesk.KpiCount: Integer;
begin
  Result := 5;
end;

function TBidDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  Result.Caption := '';
  Result.Value := '';
  Result.Detail := '';
  case Index of
    0:
      begin
        Result.Caption := '投标人';
        Result.Value := IntToStr(Length(FDisplay)) + ' 家';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '资格通过';
        Result.Value := IntToStr(FPass) + ' 家';
        Result.Detail := '可进入详细评审';
      end;
    2:
      begin
        Result.Caption := '需补正';
        Result.Value := IntToStr(FFix) + ' 家';
        Result.Detail := '可发补正通知';
      end;
    3:
      begin
        Result.Caption := '废标风险';
        Result.Value := IntToStr(FFail) + ' 家';
        Result.Detail := '硬性资格不满足';
      end;
    4:
      begin
        Result.Caption := '保证金 / 关联';
        Result.Value := IntToStr(FBondGap) + ' / ' + IntToStr(FRelated);
        Result.Detail := '缺口 / 疑似关联投标';
      end;
  end;
end;

function TBidDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

function TBidDesk.Column(const Index: Integer): TDeskColumn;
begin
  Result.Title := '';
  Result.Width := 1;
  case Index of
    0: begin Result.Title := '投标人'; Result.Width := 1.60; end;
    1: begin Result.Title := '标段'; Result.Width := 1.10; end;
    2: begin Result.Title := '资质'; Result.Width := 1.50; end;
    3: begin Result.Title := '业绩'; Result.Width := 0.72; end;
    4: begin Result.Title := '项目经理'; Result.Width := 0.88; end;
    5: begin Result.Title := '保证金'; Result.Width := 1.00; end;
    6: begin Result.Title := '结论'; Result.Width := 0.95; end;
    7: begin Result.Title := '首要问题'; Result.Width := 1.60; end;
  end;
end;

function TBidDesk.IndexOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Result := -1
  else
      Result := FDisplay[Row];
end;

function TBidDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function TBidDesk.Cell(const Row, Col: Integer): string;
var
  K: Integer;
  B: TBidder;
begin
  Result := '';
  K := IndexOfRow_(Row);
  if K < 0 then
      Exit;
  B := FBids[K];
  case Col of
    0: Result := B.Id + ' ' + B.Name;
    1: Result := B.Segment;
    2: Result := B.QualLevel;
    3: Result := IntToStr(B.PerfCount) + ' 项';
    4:
      if not B.PmRequired then
          Result := '不要求'
      else if B.PmCert then
          Result := '有证'
      else
          Result := '缺证';
    5: Result := FmtMoney_(B.BondAmount) + '/' + FmtMoney_(B.BondRequired);
    6: Result := Verdict_(B);
    7: Result := IssueShort_(B);
  end;
end;

function TBidDesk.Detail(const Row: Integer): string;
var
  K, I: Integer;
  B: TBidder;
  S: string;
begin
  Result := '';
  K := IndexOfRow_(Row);
  if K < 0 then
      Exit;
  B := FBids[K];
  Result := Format('【投标人】%s · %s · %s', [B.Id, B.Name, B.Segment]) + sLineBreak +
    Format('【结论】%s · 问题 %d 项（废标 %d / 补正 %d）',
      [Verdict_(B), HardOf_(B) + FixOf_(B), HardOf_(B), FixOf_(B)]) + sLineBreak +
    '【备注】' + B.Note + sLineBreak;
  Result := Result + sLineBreak + '【资格清单】' + sLineBreak;
  for I := 0 to ITEM_COUNT - 1 do
    begin
      S := ItemName_(I) + '：' + StateText_(StateOf_(B, I));
      if (StateOf_(B, I) = csFail) or (StateOf_(B, I) = csFix) then
          S := S + ' · ' + IssueText_(B, I);
      Result := Result + S + sLineBreak;
    end;
  Result := Result + sLineBreak + '【关键日期】' + sLineBreak +
    '投标截止：' + OpeningText_ + sLineBreak +
    '资质到期：' + FmtDate_(B.QualExpiry) + '（剩余 ' +
      IntToStr(DaysLeft_(B.QualExpiry)) + ' 天）' + sLineBreak;
  if B.SafetyRequired then
      Result := Result + '安全许可到期：' + FmtDate_(B.SafetyExpiry) + '（剩余 ' +
        IntToStr(DaysLeft_(B.SafetyExpiry)) + ' 天）' + sLineBreak
  else
      Result := Result + '安全许可：本标段不要求' + sLineBreak;
  if B.PmRequired then
      Result := Result + '项目经理证到期：' + FmtDate_(B.PmExpiry) + sLineBreak
  else
      Result := Result + '项目经理证：本标段不要求' + sLineBreak;
  Result := Result + sLineBreak + '【业绩与保证金】' + sLineBreak +
    Format('业绩：%d 项 / %s 万，要求 %d 项 / %s 万',
      [B.PerfCount, FmtMoney_(B.PerfAmount), ReqCount_(B.Segment),
       FmtMoney_(ReqAmount_(B.Segment))]) + sLineBreak +
    Format('保证金：%s 万，应缴 %s 万，缺口 %s 万',
      [FmtMoney_(B.BondAmount), FmtMoney_(B.BondRequired),
       FmtMoney_(Max(0, B.BondRequired - B.BondAmount))]) + sLineBreak;
  Result := Result + sLineBreak + '【关联投标】' + sLineBreak;
  if B.Related then
      Result := Result + '发现关联：' + B.RelatedNote + sLineBreak
  else
      Result := Result + '未发现与其他投标人在股权、人员或文件上异常重合。' + sLineBreak;
  Result := Result + sLineBreak + '【处理建议】' + sLineBreak;
  if Verdict_(B) = '废标风险' then
    begin
      Result := Result + '1. 按废标风险登记：' + PrimaryIssue_(B) + '。' + sLineBreak +
        '2. 在投标截止前书面告知投标人，保留申辩与复核记录。' + sLineBreak +
        '3. 同步检查同标段其他投标人是否有关联投标。' + sLineBreak;
    end
  else if Verdict_(B) = '需补正' then
    begin
      Result := Result + '1. 发补正通知：' + PrimaryIssue_(B) + '。' + sLineBreak +
        '2. 约定补正截止时间，逾期按招标文件约定处理。' + sLineBreak +
        '3. 补正后只复核变化项，保留原包与补正包。' + sLineBreak;
    end
  else
    begin
      Result := Result + '1. 资格通过，转入详细评审。' + sLineBreak +
        '2. 抽查证书原件与业绩合同，保留复印件。' + sLineBreak +
        '3. 记录审查人和时间，形成可追溯底稿。' + sLineBreak;
    end;
  Result := Result + sLineBreak + '【复核口径】八项资格 + 关联投标；投标截止 ' +
    OpeningText_ + '；本页为辅助审查，不替代评标委员会认定。';
end;

{ One bar per check: how many bidders in the current view fail it.  The bar is the
  cheapest way to see which of the eight checks is doing the damage. }
function TBidDesk.BarCount: Integer;
begin
  Result := ITEM_COUNT;
end;

function TBidDesk.Bar(const Index: Integer): TDeskBarItem;
var
  I, J, Hard, Open: Integer;
begin
  Result.Label_ := '';
  Result.Detail := '';
  Result.Value := 0;
  Result.MaxValue := 1;
  if (Index < 0) or (Index >= ITEM_COUNT) then
      Exit;
  Result.Label_ := ItemName_(Index);
  Hard := 0;
  Open := 0;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      if StateOf_(FBids[J], Index) = csFail then
        begin
          Inc(Hard);
          Inc(Open);
        end
      else if StateOf_(FBids[J], Index) = csFix then
          Inc(Open);
    end;
  Result.Value := Open;
  Result.MaxValue := Max(1, Length(FDisplay));
  Result.Detail := Format('%d 家硬性不满足，%d 家待处理（共 %d 家）',
    [Hard, Open, Length(FDisplay)]);
end;
function TBidDesk.EscapeCsv_(const S: string): string;
begin
  Result := StringReplace(S, '"', '''', [rfReplaceAll]);
  Result := StringReplace(Result, sLineBreak, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
end;

function TBidDesk.SaveUtf8Lines_(const FileName: string; L: TStringList): Boolean;
var
  S: TStringStream;
  U: string;
begin
  U := L.Text;
  S := TStringStream.Create(UTF8Encode(U));
  try
    S.SaveToFile(FileName);
  finally
    S.Free;
  end;
  Result := FileExists(FileName);
end;

function TBidDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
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
    Result := SaveUtf8Lines_(FileName, L);
    Message_ := IntToStr(RowCount) + ' rows';
  finally
    L.Free;
  end;
end;

function TBidDesk.IdOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := FBids[K].Id;
end;

function TBidDesk.NameOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := FBids[K].Name;
end;

function TBidDesk.SegmentOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := FBids[K].Segment;
end;

function TBidDesk.VerdictOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := Verdict_(FBids[K]);
end;

function TBidDesk.IssueShortOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := IssueShort_(FBids[K]);
end;

function TBidDesk.PrimaryOfRow_(const Row: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := PrimaryIssue_(FBids[K]);
end;

function TBidDesk.IssueCountOfRow_(const Row: Integer): Integer;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := 0
  else
      Result := HardOf_(FBids[K]) + FixOf_(FBids[K]);
end;

function TBidDesk.HardOfRow_(const Row: Integer): Integer;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := 0
  else
      Result := HardOf_(FBids[K]);
end;

function TBidDesk.FixOfRow_(const Row: Integer): Integer;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := 0
  else
      Result := FixOf_(FBids[K]);
end;

function TBidDesk.BondGapOfRow_(const Row: Integer): Boolean;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  Result := (K >= 0) and (FBids[K].BondRequired > 0) and
    (FBids[K].BondAmount < FBids[K].BondRequired);
end;

function TBidDesk.RelatedOfRow_(const Row: Integer): Boolean;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  Result := (K >= 0) and FBids[K].Related;
end;

function TBidDesk.StateOfRow_(const Row, Item: Integer): string;
var
  K: Integer;
begin
  K := IndexOfRow_(Row);
  if K < 0 then
      Result := ''
  else
      Result := StateText_(StateOf_(FBids[K], Item));
end;

function TBidDesk.RowOfId_(const Id: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FDisplay) do
      if FBids[FDisplay[I]].Id = Id then
          Exit(I);
end;

end.
