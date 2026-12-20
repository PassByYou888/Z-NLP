unit _507_TicketCore;

{
  Demo 507 - the ticket extraction desk, framework free half.

  Ported from S:\NLP_Demo\_507_NLP_TicketDesk\_507_TicketCore.pas.

  What the desk is for: every support ticket carries the same four or five facts
  - a phone, an order, an amount, a date, an address - and somebody has to retype
  them into the CRM before the ticket can be worked.  A rule engine that produces
  the same five normalised values every time is not clever, it is just reliable.

  Where the tickets come from: 180 tickets are assembled from templates, because
  a labelled extraction test needs the right answer.  The entity values are
  realistic and the wording rotates through five clause orders, so a rule that
  only works for one template fails immediately.  The second data set is real: the
  inquiries in corpus\inquiry_lines.txt are run through the same extractor and
  every span is checked against the source - a rule engine may come back empty,
  it may not invent a phone number.

  Port notes (the important one first)
    * Z.NLP.Extract documents Position as "1 based character index, never a byte
      offset".  Under FPC a string holds UTF-8 bytes, so the Delphi idiom
      Copy(Text, Position, Length_) would slice bytes and silently compare the
      wrong piece.  Every span check here goes through USystemString, where Copy
      is again a character copy; that is the only place in this demo where the
      difference can bite, and it is guarded by the spans-in-source check.
    * TStopwatch -> DateUtils.MilliSecondsBetween, TStrings.SaveToFile ->
      Kit.SaveUtf8Text, Default(TTicket) dropped (an FPC record result is already
      zeroed, and a FillChar over managed fields would leak).
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Extract;

const
  TICKET_COUNT = 180;
  TICKET_DEFAULT_YEAR = 2026;

type
  TTicket = record
    Index: Integer;                 // 1 based row number
    Text_: string;                  // as written (UTF-8)
    Masked: string;                 // phone and order digits starred out
    Intent: string;                 // label the extractor produced
    TruthPhone: string;
    TruthOrder: string;
    TruthAmount: string;
    TruthDate: string;              // ISO
    TruthAddress: string;
    TruthIntent: string;
    Entities: TNLP_EntityArray;
    Missing: string;                // fields the ticket does not carry
  end;
  TTicketArray = array of TTicket;

  { One counter triple for a field: how many tickets had the truth, how many hits
    were produced, how many of them were right. }
  TFieldStat = record
    Truth: Integer;
    Found: Integer;
    Correct: Integer;
  end;

  TTicketCore = class
  private
    FExtractor: TNLP_Extractor;
    FTickets: TTicketArray;
    FSeed: Integer;
    FMs: Integer;
    FStats: array [0 .. 5] of TFieldStat;
    FMissingTickets: Integer;
    FRealTotal, FRealEntities, FRealSpanBad, FRealEmpty: Integer;
    FRealMs: Integer;
    function NextRandom_: Integer;
    function Pick_(const Values: array of string): string;
    function BuildTicket_(const Index: Integer): TTicket;
    procedure AddStat_(const Row: Integer);
  public
    constructor Create;
    destructor Destroy; override;

    function Init(out Report: string): Boolean;
    { Builds the whole ticket set from the templates; deterministic because the
      pseudo random stream is seeded, so two runs produce the same 180 tickets. }
    function GenerateTickets(out Detail: string): Integer;
    { Extracts every field of every ticket and fills the statistics. }
    function ExtractAll(out Detail: string): Integer;
    { Runs the extractor over the real inquiry corpus and checks every span. }
    function ScanRealInquiries(out Detail: string): Integer;
    function ExportCsv(const FileName: string; out Detail: string): Boolean;

    property Extractor: TNLP_Extractor read FExtractor;
    property Tickets: TTicketArray read FTickets;
    property Ms: Integer read FMs;
    property MissingTickets: Integer read FMissingTickets;
    property RealTotal: Integer read FRealTotal;
    property RealEntities: Integer read FRealEntities;
    property RealSpanBad: Integer read FRealSpanBad;
    property RealEmpty: Integer read FRealEmpty;
    property RealMs: Integer read FRealMs;

    function TicketCount: Integer;
    function Stat(const Kind: TNLP_EntityKind): TFieldStat;
    function Precision(const Kind: TNLP_EntityKind): Double;
    function Recall(const Kind: TNLP_EntityKind): Double;
    function TotalEntities: Integer;
    function TruthOf(const Row: Integer; const Kind: TNLP_EntityKind): string;
    function FieldOf_(const Row: Integer; const Kind: TNLP_EntityKind): string;
    function MissingOf_(const Row: Integer; const Kind: TNLP_EntityKind): Boolean;
  end;

{ Comma separated cell: quote when the text holds a comma, a quote or a break. }
function CsvCell_(const Value_: string): string;

{ Characters, not bytes: Count chars of an UTF-8 string without decoding it. }
function CharCount_(const S: string): Integer;

{ The span a hit claims to occupy, cut in character space.  Text is the original
  UTF-8 document, Position/Length are the library's 1 based character indices.
  Returns Unicode on purpose: converting back to UTF-8 here would need a codec
  call, and in this toolchain UTF8Encode double converts (see the 501 notes). }
function SpanOfW_(const Text_: string; const Position, Count: Integer): USystemString;

implementation

const
  { Addresses are complete, because an address without a street number is not an
    address and the extractor is supposed to say so. }
  CITY_POOL: array [0 .. 5] of string = (
    '四川省成都市武侯区天府大道北段1700号',
    '北京市朝阳区建国路88号',
    '上海市浦东新区张江路1200号',
    '浙江省杭州市西湖区文三路478号',
    '广东省深圳市南山区科苑南路2666号',
    '陕西省西安市雁塔区科技路50号');

  NAME_POOL: array [0 .. 9] of string = (
    '张先生', '李女士', '王先生', '刘女士', '陈先生',
    '赵女士', '周先生', '吴女士', '郑先生', '孙女士');

  PHONE_HEAD: array [0 .. 5] of string = ('138', '139', '158', '177', '186', '199');

  AMOUNT_POOL: array [0 .. 7] of string = (
    '39.8', '88', '129.9', '299', '1299', '3999', '19.9', '59.9');

  { Complaint + the label the extractor must produce for it.  Every complaint is
    phrased the way a buyer writes it, not the way a lexicon lists it. }
  COMPLAINT_POOL: array [0 .. 7] of string = (
    '买了就不想要了，申请退款。',
    '包装都拆了，想退货。',
    '收到的颜色不对，希望换货。',
    '用了半个月就故障了，需要维修。',
    '少发了一个配件，麻烦补发。',
    '发票抬头写错了，能不能重开。',
    '下单一周了还没发货，请催一下。',
    '请问这套一共几册，有没有光盘。');
  COMPLAINT_INTENT: array [0 .. 7] of string = (
    '退款', '退货', '换货', '维修', '补发', '开票', '催发', '咨询');

function CsvCell_(const Value_: string): string;
begin
  Result := Value_;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
     (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function CharCount_(const S: string): Integer;
var
  w: TUPascalString;
begin
  w := S;
  Result := w.Len;
end;

function SpanOfW_(const Text_: string; const Position, Count: Integer): USystemString;
var
  wide: USystemString;
begin
  Result := '';
  if Count <= 0 then
      Exit;
  wide := Text_;                       // UTF-8 -> Unicode, character indexed
  if (Position < 1) or (Position > Length(wide)) then
      Exit;
  Result := Copy(wide, Position, Count);
end;

constructor TTicketCore.Create;
begin
  inherited Create;
  FExtractor := TNLP_Extractor.Create;
  FExtractor.DefaultYear := TICKET_DEFAULT_YEAR;
  FSeed := 507;
  FMs := 0;
  FMissingTickets := 0;
  FRealTotal := 0;
  FRealEntities := 0;
  FRealSpanBad := 0;
  FRealEmpty := 0;
  FRealMs := 0;
end;

destructor TTicketCore.Destroy;
begin
  DisposeObject([FExtractor]);
  inherited Destroy;
end;

function TTicketCore.Init(out Report: string): Boolean;
var
  dataRoot: string;
begin
  { The extractor needs no lexicon: it is rules over characters.  The desk still
    reports where the corpus lives, because the real inquiry set comes from there
    and a missing corpus would silently reduce the honest test. }
  dataRoot := ExtractFilePath(ParamStr(0)) + 'nlp_data';
  Report := Format('data_root=%s exists=%s year=%d', ['nlp_data',
    BoolToStr(DirectoryExists(dataRoot), True), FExtractor.DefaultYear]);
  Result := True;
end;

function TTicketCore.NextRandom_: Integer;
begin
  { Linear congruential generator: the whole ticket set must be reproducible,
    otherwise a failing selftest cannot be reproduced by the reader. }
  FSeed := Int64(FSeed) * 1103515245 mod 2147483647;
  if FSeed < 0 then
      FSeed := FSeed + 2147483647;
  Result := FSeed;
end;

function TTicketCore.Pick_(const Values: array of string): string;
begin
  Result := Values[NextRandom_ mod (High(Values) + 1)];
end;

function TTicketCore.BuildTicket_(const Index: Integer): TTicket;
var
  name, phone, order, amount, dateISO, dateText, addr, complaint, intentLabel: string;
  clauses: TStringList;
  sep, joined: string;
  i, month, day, variant: Integer;
  hasPhone, hasOrder, hasAmount, hasDate, hasAddr: Boolean;
begin
  { Every field is cleared first, on purpose.  FPC hands a record returning
    function the same hidden result slot on every call, and only the fields that
    are assigned actually change: a ticket without a phone kept the previous
    ticket's phone number, so the truth table disagreed with the "missing field"
    list on 41 of 180 tickets and recall looked like 91% while it was really
    100%.  Assigning '' releases the stale reference safely. }
  Result.Index := Index;
  Result.Text_ := '';
  Result.Masked := '';
  Result.Intent := '';
  Result.TruthPhone := '';
  Result.TruthOrder := '';
  Result.TruthAmount := '';
  Result.TruthDate := '';
  Result.TruthAddress := '';
  Result.TruthIntent := '';
  Result.Missing := '';
  Result.Entities := nil;

  name := Pick_(NAME_POOL);
  phone := Pick_(PHONE_HEAD);
  for i := 1 to 8 do
      phone := phone + IntToStr(NextRandom_ mod 10);
  if Pos('0', Copy(phone, 4, 1)) = 1 then
    begin
      { A mobile is 1xx followed by nine digits; keeping the fourth digit away
        from 0 avoids the invalid "13x0" prefixes and keeps the sample clean. }
      phone := Copy(phone, 1, 3) + IntToStr(1 + (NextRandom_ mod 9)) +
        Copy(phone, 5, 7);
    end;

  if (NextRandom_ mod 2) = 0 then
    begin
      order := 'JD';
      for i := 1 to 12 do
          order := order + IntToStr(NextRandom_ mod 10);
    end
  else
    begin
      order := '2026';
      for i := 1 to 10 do
          order := order + IntToStr(NextRandom_ mod 10);
    end;

  amount := Pick_(AMOUNT_POOL);

  month := 10 + (NextRandom_ mod 2);
  day := 1 + (NextRandom_ mod 28);
  dateISO := Format('2026-%.2d-%.2d', [month, day]);
  case (NextRandom_ mod 3) of
    0: dateText := dateISO;
    1: dateText := Format('2026年%d月%d日', [month, day]);
  else
    dateText := Format('%d月%d日', [month, day]);
  end;

  addr := Pick_(CITY_POOL);
  variant := NextRandom_ mod 8;
  complaint := COMPLAINT_POOL[variant];
  intentLabel := COMPLAINT_INTENT[variant];

  { Roughly one ticket in ten is missing a field.  That is what the missing field
    report is for: an extractor that always finds five fields on a template would
    be judged on a data set no desk ever sees. }
  hasPhone := (NextRandom_ mod 100) >= 8;
  hasOrder := (NextRandom_ mod 100) >= 8;
  hasAmount := (NextRandom_ mod 100) >= 5;
  hasDate := (NextRandom_ mod 100) >= 12;
  hasAddr := (NextRandom_ mod 100) >= 10;

  if hasPhone then
      Result.TruthPhone := phone;
  if hasOrder then
      Result.TruthOrder := order;
  if hasAmount then
      Result.TruthAmount := Format('%.2f', [StrToFloatDef(amount, 0)]);
  if hasDate then
      Result.TruthDate := dateISO;
  if hasAddr then
      Result.TruthAddress := addr;
  Result.TruthIntent := intentLabel;

  { Clause order is rotated, so no field is always in the same place and a rule
    that leans on "the phone is the third clause" breaks at once. }
  clauses := TStringList.Create;
  try
    case (NextRandom_ mod 5) of
      0:
        begin
          clauses.Add('我是' + name);
          if hasPhone then clauses.Add('手机' + phone);
          if hasAmount then clauses.Add('金额' + amount + '元');
          if hasOrder then clauses.Add('订单' + order);
          if hasAddr then clauses.Add('收货地址' + addr);
          if hasDate then clauses.Add('下单日期' + dateText);
        end;
      1:
        begin
          if hasPhone then clauses.Add('联系电话' + phone);
          if hasOrder then clauses.Add('订单号：' + order);
          if hasAmount then clauses.Add('一共' + amount + '元');
          if hasDate then clauses.Add(dateText + '下的单');
          if hasAddr then clauses.Add('地址是' + addr);
        end;
      2:
        begin
          if hasOrder then clauses.Add('订单' + order);
          if hasDate then clauses.Add('下单时间' + dateText);
          if hasAmount then clauses.Add('花了' + amount + '元');
          if hasAddr then clauses.Add('寄到' + addr);
          if hasPhone then clauses.Add('电话是' + phone);
        end;
      3:
        begin
          if hasAddr then clauses.Add('收货地址' + addr);
          if hasPhone then clauses.Add('手机' + phone);
          if hasDate then clauses.Add('下单日期' + dateText);
          if hasAmount then clauses.Add('¥' + amount);
          if hasOrder then clauses.Add('单号' + order);
        end;
    else
      begin
        clauses.Add('我是' + name);
        if hasOrder then clauses.Add('订单号：' + order);
        if hasAddr then clauses.Add('地址是' + addr);
        if hasAmount then clauses.Add('一共' + amount + '元');
        if hasDate then clauses.Add(dateText + '下的单');
        if hasPhone then clauses.Add('联系电话' + phone);
      end;
    end;
    clauses.Add(complaint);

    { A ticket written in one breath with commas is not the only shape: some use ;
      to separate the header from the complaint. }
    if (NextRandom_ mod 4) = 0 then
        sep := '；'
    else
        sep := '，';
    joined := '';
    for i := 0 to clauses.Count - 1 do
      begin
        if i > 0 then
            joined := joined + sep;
        joined := joined + clauses[i];
      end;
    Result.Text_ := joined + '。';
  finally
    clauses.Free;
  end;

  { The fields the desk would have to ask the customer for. }
  Result.Missing := '';
  if not hasPhone then
      Result.Missing := Result.Missing + '手机号 ';
  if not hasOrder then
      Result.Missing := Result.Missing + '订单号 ';
  if not hasAddr then
      Result.Missing := Result.Missing + '地址 ';
  Result.Missing := Trim(Result.Missing);
  if Result.Missing = '' then
      Result.Missing := '-';
end;

function TTicketCore.GenerateTickets(out Detail: string): Integer;
var
  i, withMissing: Integer;
  items: TNLP_EntityArray;
begin
  { Restart the stream so "generate" twice yields the same set: a report that
    changes between two presses is not a report. }
  FSeed := 507;
  SetLength(FTickets, TICKET_COUNT);
  withMissing := 0;
  for i := 0 to TICKET_COUNT - 1 do
    begin
      FTickets[i] := BuildTicket_(i + 1);
      { Mask the text right away: the list is on screen before anybody presses
        "抽取字段", and a list of raw phone numbers on a shared desktop is a
        privacy incident.  The entities of this pass are thrown away so the real
        extraction is still measured on its own. }
      FExtractor.Extract_(FTickets[i].Text_, items);
      FTickets[i].Masked := string(FExtractor.Mask_(FTickets[i].Text_, items));
      if FTickets[i].Missing <> '-' then
          Inc(withMissing);
    end;
  FMissingTickets := withMissing;
  Detail := Format('tickets=%d with_missing_fields=%d', [Length(FTickets), withMissing]);
  Result := Length(FTickets);
end;

procedure TTicketCore.AddStat_(const Row: Integer);
var
  k, i: Integer;
  entities: TNLP_EntityArray;
  truth: string;
  correct: Boolean;
begin
  entities := FTickets[Row].Entities;
  for k := 0 to 5 do
    begin
      truth := TruthOf(Row, TNLP_EntityKind(k));
      if truth <> '' then
          Inc(FStats[k].Truth);
      for i := 0 to High(entities) do
        begin
          if Ord(entities[i].Kind) <> k then
              continue;
          Inc(FStats[k].Found);
          correct := False;
          if truth <> '' then
              correct := SameText(Trim(string(entities[i].Norm)), Trim(truth));
          if correct then
              Inc(FStats[k].Correct);
        end;
    end;
end;

function TTicketCore.ExtractAll(out Detail: string): Integer;
var
  t0: TDateTime;
  i: Integer;
  e: TNLP_Entity;
  lastError: string;
begin
  if Length(FTickets) = 0 then
    begin
      Detail := 'no tickets generated';
      Result := 0;
      Exit;
    end;
  FillChar(FStats, SizeOf(FStats), 0);
  lastError := '';
  t0 := Now;
  for i := 0 to High(FTickets) do
    begin
      try
        FExtractor.Extract_(FTickets[i].Text_, FTickets[i].Entities);
        FTickets[i].Masked := string(FExtractor.Mask_(FTickets[i].Text_,
          FTickets[i].Entities));
        { The label is read from the entity list, not by a second call, so the
          table and the detail pane can never disagree about a ticket. }
        if NLP_FindEntity_(FTickets[i].Entities, ekIntent, e) then
            FTickets[i].Intent := string(e.Norm)
        else
            FTickets[i].Intent := '其他';
        AddStat_(i);
      except
        on E: Exception do
            lastError := Format('row %d: %s', [i + 1, E.Message]);
      end;
    end;
  FMs := MilliSecondsBetween(Now, t0);
  Detail := Format('tickets=%d entities=%d ms=%d', [Length(FTickets),
    TotalEntities, FMs]);
  if lastError <> '' then
      Detail := Detail + ' last_error=' + lastError;
  Result := Length(FTickets);
end;

function TTicketCore.ScanRealInquiries(out Detail: string): Integer;
var
  lines: TStringList;
  i, j, entitiesHere, emptyDocs, bad: Integer;
  t0: TDateTime;
  items: TNLP_EntityArray;
  piece: USystemString;
  rawSpan: USystemString;
  fileName: string;
begin
  FRealTotal := 0;
  FRealEntities := 0;
  FRealSpanBad := 0;
  FRealEmpty := 0;
  FRealMs := 0;
  fileName := ExtractFilePath(ParamStr(0)) + 'nlp_data\corpus\inquiry_lines.txt';
  if not FileExists(fileName) then
    begin
      Detail := 'missing corpus: ' + ExtractFileName(fileName);
      Result := 0;
      Exit;
    end;
  lines := TStringList.Create;
  try
    lines.LoadFromFile(fileName);
    emptyDocs := 0;
    bad := 0;
    entitiesHere := 0;
    t0 := Now;
    for i := 0 to lines.Count - 1 do
      begin
        if Trim(lines[i]) = '' then
            continue;
        Inc(FRealTotal);
        FExtractor.Extract_(lines[i], items);
        j := 0;
        while j <= High(items) do
          begin
            if items[j].Kind <> ekIntent then
              begin
                Inc(entitiesHere);
                { The only permitted answer is "this span is in the source";
                  anything else means the rule invented characters. }
                piece := SpanOfW_(lines[i], items[j].Position, items[j].Length_);
                rawSpan := items[j].Raw;
                if piece <> rawSpan then
                    Inc(bad);
              end;
            Inc(j);
          end;
        if NLP_CountEntity_(items, ekPhone) + NLP_CountEntity_(items, ekOrder) +
          NLP_CountEntity_(items, ekAmount) + NLP_CountEntity_(items, ekDate) +
          NLP_CountEntity_(items, ekAddress) = 0 then
            Inc(emptyDocs);
      end;
    FRealEntities := entitiesHere;
    FRealSpanBad := bad;
    FRealEmpty := emptyDocs;
    FRealMs := MilliSecondsBetween(Now, t0);
    Detail := Format('lines=%d field_hits=%d span_mismatch=%d no_field_docs=%d ms=%d',
      [FRealTotal, entitiesHere, bad, emptyDocs, FRealMs]);
    Result := FRealTotal;
  finally
    lines.Free;
  end;
end;

function TTicketCore.TicketCount: Integer;
begin
  Result := Length(FTickets);
end;

function TTicketCore.TotalEntities: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FTickets) do
      Result := Result + Length(FTickets[i].Entities);
end;

function TTicketCore.Stat(const Kind: TNLP_EntityKind): TFieldStat;
begin
  Result := FStats[Ord(Kind)];
end;

function TTicketCore.Precision(const Kind: TNLP_EntityKind): Double;
var
  s: TFieldStat;
begin
  s := Stat(Kind);
  if s.Found = 0 then
      Result := 0
  else
      Result := s.Correct * 100 / s.Found;
end;

function TTicketCore.Recall(const Kind: TNLP_EntityKind): Double;
var
  s: TFieldStat;
begin
  s := Stat(Kind);
  if s.Truth = 0 then
      Result := 0
  else
      Result := s.Correct * 100 / s.Truth;
end;

function TTicketCore.TruthOf(const Row: Integer; const Kind: TNLP_EntityKind): string;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  case Kind of
    ekPhone: Result := FTickets[Row].TruthPhone;
    ekOrder: Result := FTickets[Row].TruthOrder;
    ekAmount: Result := FTickets[Row].TruthAmount;
    ekDate: Result := FTickets[Row].TruthDate;
    ekAddress: Result := FTickets[Row].TruthAddress;
    ekIntent: Result := FTickets[Row].TruthIntent;
  end;
end;

function TTicketCore.FieldOf_(const Row: Integer; const Kind: TNLP_EntityKind): string;
var
  e: TNLP_Entity;
begin
  Result := '';
  if (Row < 0) or (Row > High(FTickets)) then
      Exit;
  if NLP_FindEntity_(FTickets[Row].Entities, Kind, e) then
      Result := string(e.Norm);
end;

function TTicketCore.MissingOf_(const Row: Integer; const Kind: TNLP_EntityKind): Boolean;
begin
  Result := TruthOf(Row, Kind) = '';
end;

function TTicketCore.ExportCsv(const FileName: string; out Detail: string): Boolean;
var
  lines: TStringList;
  i: Integer;
begin
  Result := False;
  Detail := '';
  lines := TStringList.Create;
  try
    lines.Add('序号,诉求,手机号,订单号,金额,日期,地址,缺失字段,原文(掩码)');
    for i := 0 to High(FTickets) do
        lines.Add(Format('%d,%s,%s,%s,%s,%s,%s,%s,%s',
          [FTickets[i].Index, CsvCell_(FTickets[i].Intent),
           CsvCell_(FieldOf_(i, ekPhone)), CsvCell_(FieldOf_(i, ekOrder)),
           CsvCell_(FieldOf_(i, ekAmount)), CsvCell_(FieldOf_(i, ekDate)),
           CsvCell_(FieldOf_(i, ekAddress)), CsvCell_(FTickets[i].Missing),
           CsvCell_(FTickets[i].Masked)]));
    try
      Result := SaveUtf8Text(FileName, lines.Text) and FileExists(FileName);
      Detail := Format('rows=%d file=%s', [Length(FTickets), ExtractFileName(FileName)]);
    except
      on E: Exception do
        begin
          Detail := E.Message;
          Result := False;
        end;
    end;
  finally
    lines.Free;
  end;
end;

end.
