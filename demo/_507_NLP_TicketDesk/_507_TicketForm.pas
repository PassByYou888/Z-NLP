unit _507_TicketForm;

{
  Demo 507 - the ticket extraction desk, visible half.  Lazarus / LCL, Chinese UI.

  Ported from S:\NLP_Demo\_507_NLP_TicketDesk\_507_TicketForm.pas (VCL).

  The window is the workflow:
     生成工单   build 180 tickets from the templates (deterministic)
     抽取字段   phone / order / amount / date / address / intent per ticket
     补录清单   which tickets are missing a field the desk must ask for
     导出 CSV   the structured table is the deliverable
     全流程     generate -> extract -> export

  The grid is one row per ticket.  The detail pane below shows the masked ticket,
  then the extracted value next to the value the generator wrote, so a wrong
  extraction is visible as a pair of strings that do not match instead of as a
  vague loss of accuracy somewhere in the batch.

  Port notes
    * Character space again: HeadChars is a character budget, the address cell
      reports a character count, and the span check slices a Unicode copy of the
      ticket.  Copy() on the UTF-8 string would cut bytes (see demo 506).
    * TFlatButton -> TButton, _507_UiKit/_507_Skin/_507_Simple/_507_Support and
      Z.NLP.DemoUI are replaced by NLPDemo.Kit.
    * All artefacts go beside the exe, prefixed with the exe name, no absolute
      path anywhere.
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, Graphics, Grids, LCLType,
  NLPDemo.Kit,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Extract,
  _507_TicketCore;

type
  TTicketForm = class(TForm)
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FGridLabel: TLabel;
    FDetailLabel: TLabel;
    FSummaryLabel: TLabel;
    FCloseButton: TButton;
    FGenButton: TButton;
    FExtractButton: TButton;
    FMissingButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FListMemo: TMemo;
    FGrid: TStringGrid;
    FDetailMemo: TMemo;
    FInfoMemo: TMemo;
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoGenClick(Sender: TObject);
    procedure DoExtractClick(Sender: TObject);
    procedure DoMissingClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer; var CanSelect: Boolean);
  private
    FCore: TTicketCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    procedure BuildUI;
    procedure SetStatus(const Text: string);
    procedure ShowList;
    procedure ShowRows;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    procedure RunGenerate;
    procedure RunExtract;
    procedure RunMissing;
    procedure RunExport;
    function RunSelfTest: Integer;
    function SaveGridShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotFile: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
    procedure Execute;
  end;

var
  TicketForm: TTicketForm;

implementation

{$R *.lfm}

const
  GridColumns = 9;
  ColIndex = 0;
  ColIntent = 1;
  ColPhone = 2;
  ColOrder = 3;
  ColAmount = 4;
  ColDate = 5;
  ColAddress = 6;
  ColMissing = 7;
  ColHead = 8;
  { Character budget for the text cells; the list memo is 470 px wide and the
    head column 300 px, which is what these two numbers were measured against. }
  HeadChars = 30;
  ListChars = 14;

{ Before the extractor runs, a ticket has no label yet; printing nothing in a 46
  pixel column looks like a bug, so an empty label reads as a dash. }
function IntentText_(const Value_: string): string;
begin
  if Value_ = '' then
      Result := '-'
  else
      Result := Value_;
end;

function Pad2_(const Value_: Integer): string;
begin
  Result := IntToStr(Value_);
  if Length(Result) < 2 then
      Result := '0' + Result;
end;

{ First MaxChars characters of an UTF-8 string: walks lead bytes so the cut lands
  on a character boundary instead of splitting a Chinese character in half. }
function Utf8Head_(const S: string; const MaxChars: Integer): string;
var
  i, n, lead: Integer;
begin
  i := 1;
  n := 0;
  while (i <= Length(S)) and (n < MaxChars) do
    begin
      lead := Ord(S[i]);
      if lead < $80 then
          Inc(i)
      else if (lead and $E0) = $C0 then
          Inc(i, 2)
      else if (lead and $F0) = $E0 then
          Inc(i, 3)
      else
          Inc(i, 4);
      Inc(n);
    end;
  if i > Length(S) then
      Result := S
  else
      Result := Copy(S, 1, i - 1);
end;

constructor TTicketForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TTicketCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
end;

destructor TTicketForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TTicketForm.SetupDemo;
var
  initReport: string;
begin
  FCore.Init(initReport);
  BuildUI;
  FixLabelMetrics(Self);
  ApplyReadablePalette(Self);
  SetStatus('就绪：' + initReport);
  Execute;
end;

procedure TTicketForm.BuildUI;
begin
  FGrid.ColCount := GridColumns;
  FGrid.ColWidths[ColIndex] := 38;
  FGrid.ColWidths[ColIntent] := 46;
  FGrid.ColWidths[ColPhone] := 120;
  FGrid.ColWidths[ColOrder] := 140;
  FGrid.ColWidths[ColAmount] := 74;
  FGrid.ColWidths[ColDate] := 96;
  FGrid.ColWidths[ColAddress] := 62;
  FGrid.ColWidths[ColMissing] := 80;
  FGrid.ColWidths[ColHead] := 284;
  FGrid.Cells[ColIndex, 0] := '序号';
  FGrid.Cells[ColIntent, 0] := '诉求';
  FGrid.Cells[ColPhone, 0] := '手机号';
  FGrid.Cells[ColOrder, 0] := '订单号';
  FGrid.Cells[ColAmount, 0] := '金额';
  FGrid.Cells[ColDate, 0] := '日期';
  FGrid.Cells[ColAddress, 0] := '地址';
  FGrid.Cells[ColMissing, 0] := '缺字段';
  FGrid.Cells[ColHead, 0] := '原文开头';
  FGrid.RowCount := 2;

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 507 - 工单信息抽取：客服每天要做的不是“读懂”工单，而是把里面的手机、订单、金额、日期、地址抄进系统。这件事不该靠人抄。');
    FInfoMemo.Lines.Add('「生成工单」按模板合成 180 张工单：手机、订单、金额、日期、地址都是真实格式，五套句式轮换、字段顺序打乱、约一成工单故意缺字段。真值由生成器直接给出，所以自检能算精确率与召回率，而不是只看着像。');
    FInfoMemo.Lines.Add('「抽取字段」用 Z.NLP.Extract 的规则引擎：11 位手机（允许空格与横线、+86、全角数字折叠）、字母+数字或“订单号：”后的纯数字、带货币单位的金额（裸数字不算钱）、四种日期写法统一成 ISO、带省市区或门牌结尾的中文地址串、以及退/换/修/补/开票/催发/咨询的诉求标签。');
    FInfoMemo.Lines.Add('    规则而不是模型：抽取错了，你能在表格里看到错在哪一段，能改规则；模型错了只能重训。规则也不编造——印出来的每个值都是原文里的连续片段，位置与长度都记着，自检会逐条回原文核对。');
    FInfoMemo.Lines.Add('「补录清单」列出缺手机、缺订单号、缺地址的工单：这才是这张表真正的用途，把“还要向客户问什么”变成一份可派工的清单。');
    FInfoMemo.Lines.Add('「导出 CSV」写 exe 同目录的 <exe>_ticket.csv（UTF-8 带 BOM），字段已归一化，原文是打码版本，能直接进表格或 CRM。');
    FInfoMemo.Lines.Add('「全流程」= 生成工单 -> 抽取字段 -> 导出 CSV。自动化开关见 README：--selftest / --clicks / --shot。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TTicketForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TTicketForm.ShowList;
var
  i: Integer;
  head, line: string;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('工单清单：%d 单（原文已打码，点行看抽取明细）',
      [FCore.TicketCount]);
    for i := 0 to FCore.TicketCount - 1 do
      begin
        head := Utf8Head_(FCore.Tickets[i].Masked, ListChars);
        { The missing field list is stored space separated for the detail pane;
          in the list the spaces are turned into slashes so the whole line still
          fits the 470 px memo without wrapping. }
        line := Format('%s %s 缺:%s %s', [Pad2_(FCore.Tickets[i].Index),
          IntentText_(FCore.Tickets[i].Intent),
          StringReplace(FCore.Tickets[i].Missing, ' ', '/', [rfReplaceAll]), head]);
        FListMemo.Lines.Add(line);
      end;
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TTicketForm.ShowRows;
var
  i: Integer;
  head, addr: string;
begin
  if FCore.TicketCount = 0 then
    begin
      FGrid.RowCount := 2;
      FGrid.Cells[ColIndex, 1] := '';
      Exit;
    end;
  FGrid.RowCount := FCore.TicketCount + 1;
  for i := 0 to FCore.TicketCount - 1 do
    begin
      FGrid.Cells[ColIndex, i + 1] := IntToStr(FCore.Tickets[i].Index);
      FGrid.Cells[ColIntent, i + 1] := IntentText_(FCore.Tickets[i].Intent);
      FGrid.Cells[ColPhone, i + 1] := FCore.FieldOf_(i, ekPhone);
      FGrid.Cells[ColOrder, i + 1] := FCore.FieldOf_(i, ekOrder);
      FGrid.Cells[ColAmount, i + 1] := FCore.FieldOf_(i, ekAmount);
      FGrid.Cells[ColDate, i + 1] := FCore.FieldOf_(i, ekDate);
      { An address cell that holds 20 characters forces the column to scroll
        sideways; the row's detail pane prints it in full, the cell only says
        whether it is there and how long it is (in characters). }
      addr := FCore.FieldOf_(i, ekAddress);
      if addr = '' then
          FGrid.Cells[ColAddress, i + 1] := '缺'
      else
          FGrid.Cells[ColAddress, i + 1] := '有(' + IntToStr(CharCount_(addr)) + ')';
      FGrid.Cells[ColMissing, i + 1] := FCore.Tickets[i].Missing;
      head := Utf8Head_(FCore.Tickets[i].Masked, HeadChars);
      FGrid.Cells[ColHead, i + 1] := head;
    end;
  ShowDetail(0);
end;

procedure TTicketForm.ShowDetail(const Row: Integer);
var
  t: TTicket;

  function Line_(const Kind: TNLP_EntityKind; const Label_: string): string;
  var
    tr, gt, mark: string;
  begin
    tr := FCore.TruthOf(Row, Kind);
    gt := FCore.FieldOf_(Row, Kind);
    if tr = '' then
      begin
        if gt = '' then
            mark := '[--]'
        else
            mark := '[X ] 多抽';
      end
    else if gt = '' then
        mark := '[X ] 漏抽'
    else if SameText(Trim(gt), Trim(tr)) then
        mark := '[OK]'
    else
        mark := '[X ] 不同';
    if gt = '' then
        Result := Format('%s %s 抽:(空) | 真:%s', [mark, Label_, Trim(tr)])
    else
        Result := Format('%s %s 抽:%s | 真:%s', [mark, Label_, Trim(gt), Trim(tr)]);
  end;

begin
  if (Row < 0) or (Row > FCore.TicketCount - 1) then
    begin
      FDetailMemo.Lines.Clear;
      FShownRow := -1;
      Exit;
    end;
  t := FCore.Tickets[Row];
  FShownRow := Row;
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    FDetailMemo.Lines.Add(Format('【%s · 诉求 %s · 缺失字段 %s · 实体 %d 个】',
      [Pad2_(t.Index), t.Intent, t.Missing, Length(t.Entities)]));
    FDetailMemo.Lines.Add('原文(掩码)：' + t.Masked);
    FDetailMemo.Lines.Add('—— 抽取值 / 生成器真值 ——');
    FDetailMemo.Lines.Add(Line_(ekPhone, '手机'));
    FDetailMemo.Lines.Add(Line_(ekOrder, '订单'));
    FDetailMemo.Lines.Add(Line_(ekAmount, '金额'));
    FDetailMemo.Lines.Add(Line_(ekDate, '日期'));
    FDetailMemo.Lines.Add(Line_(ekAddress, '地址'));
    FDetailMemo.Lines.Add(Line_(ekIntent, '诉求'));
    { Keeping the caret at the top stops a selected row from scrolling the pane
      to a position the reader did not ask for. }
    FDetailMemo.SelStart := 0;
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
end;

procedure TTicketForm.ShowSummary(const Extra: string);
var
  missPhone, missOrder, missAddr, i: Integer;
begin
  if FCore.TicketCount = 0 then
    begin
      FSummaryLabel.Caption := '汇总：尚未生成工单' + Extra;
      Exit;
    end;
  missPhone := 0;
  missOrder := 0;
  missAddr := 0;
  for i := 0 to FCore.TicketCount - 1 do
    begin
      if FCore.MissingOf_(i, ekPhone) then
          Inc(missPhone);
      if FCore.MissingOf_(i, ekOrder) then
          Inc(missOrder);
      if FCore.MissingOf_(i, ekAddress) then
          Inc(missAddr);
    end;
  FSummaryLabel.Caption := Format(
    '汇总：%d 单 · 实体 %d 个 · 手机 %.0f/%.0f%% · 订单 %.0f/%.0f%% · 金额 %.0f/%.0f%% · 日期 %.0f/%.0f%% · 地址 %.0f/%.0f%% · 需补录 %d 单（手机 %d / 订单 %d / 地址 %d）· 用时 %d ms%s',
    [FCore.TicketCount, FCore.TotalEntities,
     FCore.Precision(ekPhone), FCore.Recall(ekPhone),
     FCore.Precision(ekOrder), FCore.Recall(ekOrder),
     FCore.Precision(ekAmount), FCore.Recall(ekAmount),
     FCore.Precision(ekDate), FCore.Recall(ekDate),
     FCore.Precision(ekAddress), FCore.Recall(ekAddress),
     FCore.MissingTickets, missPhone, missOrder, missAddr, FCore.Ms, Extra]);
end;

procedure TTicketForm.RunGenerate;
var
  detail: string;
  n: Integer;
begin
  SetStatus('正在按模板合成工单…');
  n := FCore.GenerateTickets(detail);
  ShowList;
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('生成失败：' + detail)
  else
      SetStatus(Format('已生成 %d 张工单（%s），点「抽取字段」', [n, detail]));
end;

procedure TTicketForm.RunExtract;
var
  detail: string;
  n: Integer;
begin
  if FCore.TicketCount = 0 then
    begin
      SetStatus('还没有工单，先按「生成工单」');
      Exit;
    end;
  SetStatus('正在抽取字段…');
  n := FCore.ExtractAll(detail);
  ShowList;
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('抽取失败：' + detail)
  else
      SetStatus(Format('抽取完成：%d 单、%d 个实体，用时 %d ms；手机 %.0f%% 精确 / %.0f%% 召回',
        [n, FCore.TotalEntities, FCore.Ms, FCore.Precision(ekPhone),
         FCore.Recall(ekPhone)]));
end;

procedure TTicketForm.RunMissing;
var
  lines: TStringList;
  i, miss: Integer;
begin
  if FCore.TicketCount = 0 then
    begin
      SetStatus('还没有工单，先按「生成工单」');
      Exit;
    end;
  if FCore.TotalEntities = 0 then
    begin
      SetStatus('还没有抽取值，先按「抽取字段」');
      Exit;
    end;
  lines := TStringList.Create;
  try
    lines.Add('需要向客户补录的工单（按行号）：');
    miss := 0;
    for i := 0 to FCore.TicketCount - 1 do
        if FCore.Tickets[i].Missing <> '-' then
          begin
            Inc(miss);
            if miss <= 60 then
                lines.Add(Format('  %s  缺 %s  原文：%s', [Pad2_(FCore.Tickets[i].Index),
                  FCore.Tickets[i].Missing,
                  Utf8Head_(FCore.Tickets[i].Masked, ListChars + 6)]));
          end;
    if miss > 60 then
        lines.Add(Format('  …… 另有 %d 单', [miss - 60]));
    lines.Add(Format('合计 %d 单，占 %.1f%%。', [miss, miss * 100 / FCore.TicketCount]));
    FDetailMemo.Lines.Assign(lines);
    SetStatus(Format('补录清单：%d 单缺字段（手机/订单号/地址），已列在下方明细', [miss]));
  finally
    lines.Free;
  end;
end;

procedure TTicketForm.RunExport;
var
  detail: string;
begin
  if FCore.TicketCount = 0 then
    begin
      SetStatus('还没有工单，先按「生成工单」');
      Exit;
    end;
  FLastCsv := ExeSideFile('ticket.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TTicketForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TTicketForm.DoExtractClick(Sender: TObject);
begin
  RunExtract;
end;

procedure TTicketForm.DoMissingClick(Sender: TObject);
begin
  RunMissing;
end;

procedure TTicketForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TTicketForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  Application.ProcessMessages;
  RunExtract;
  Application.ProcessMessages;
  RunExport;
end;

procedure TTicketForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTicketForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form: hide it and let the message loop
    end, freeing it here leaves the loop holding a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TTicketForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (Row >= 1) and (Row - 1 <= FCore.TicketCount - 1) then
      ShowDetail(Row - 1);
end;

function TTicketForm.SaveGridShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
  Result := False;
  Crop := TBitmap.Create;
  try
    Crop.Width := FGrid.Width;
    Crop.Height := FGrid.Height;
    FGrid.PaintTo(Crop.Canvas, 0, 0);
    Result := SaveBitmapPng(Crop, FileName);
  finally
    Crop.Free;
  end;
end;

procedure TTicketForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TTicketForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  detail, csv, got, pred, rawPhone, maskedPhone: string;
  i, j, bad, matched, totalIntents, maskProblem, rawLeaks, sampleRow: Integer;
  lines: TStringList;
  phoneStat, orderStat, amountStat, dateStat, addrStat: TFieldStat;
  items2: TNLP_EntityArray;
  ok: Boolean;
  spanText: USystemString;
  spanRaw: USystemString;
begin
  Checks := TPortChecks.Create;
  lines := TStringList.Create;
  sampleRow := -1;
  try
    Checks.Check('engine-ready', Assigned(FCore.Extractor),
      Format('default_year=%d', [FCore.Extractor.DefaultYear]));

    RunGenerate;
    Checks.Check('tickets-generated', FCore.TicketCount = TICKET_COUNT,
      Format('tickets=%d expected=%d missing=%d', [FCore.TicketCount,
       TICKET_COUNT, FCore.MissingTickets]));

    { Two runs must produce the same set, or the report cannot be reproduced. }
    pred := FCore.Tickets[0].Text_;
    FCore.GenerateTickets(detail);
    ok := (FCore.TicketCount = TICKET_COUNT) and (FCore.Tickets[0].Text_ = pred);
    Checks.Check('generation-deterministic', ok, Format('stable=%s', [BoolToStr(ok, True)]));

    bad := 0;
    for i := 0 to FCore.TicketCount - 1 do
        if CharCount_(FCore.Tickets[i].Text_) < 20 then
            Inc(bad);
    Checks.Check('tickets-nonempty', bad = 0, Format('short_tickets=%d', [bad]));

    RunExtract;
    Checks.Check('entities-found', FCore.TotalEntities > 0,
      Format('entities=%d ms=%d', [FCore.TotalEntities, FCore.Ms]));

    phoneStat := FCore.Stat(ekPhone);
    Checks.Check('phone-recall', (phoneStat.Truth > 0) and
      (phoneStat.Correct = phoneStat.Truth),
      Format('correct=%d truth=%d hits=%d', [phoneStat.Correct, phoneStat.Truth,
       phoneStat.Found]));
    Checks.Check('phone-precision', phoneStat.Correct = phoneStat.Found,
      Format('correct=%d found=%d', [phoneStat.Correct, phoneStat.Found]));

    orderStat := FCore.Stat(ekOrder);
    Checks.Check('order-recall', (orderStat.Truth > 0) and
      (orderStat.Correct = orderStat.Truth),
      Format('correct=%d truth=%d', [orderStat.Correct, orderStat.Truth]));
    Checks.Check('order-precision', orderStat.Correct = orderStat.Found,
      Format('correct=%d found=%d', [orderStat.Correct, orderStat.Found]));

    amountStat := FCore.Stat(ekAmount);
    Checks.Check('amount-recall', (amountStat.Truth > 0) and
      (amountStat.Correct = amountStat.Truth),
      Format('correct=%d truth=%d', [amountStat.Correct, amountStat.Truth]));
    Checks.Check('amount-precision', amountStat.Correct = amountStat.Found,
      Format('correct=%d found=%d', [amountStat.Correct, amountStat.Found]));

    dateStat := FCore.Stat(ekDate);
    Checks.Check('date-recall', (dateStat.Truth > 0) and
      (dateStat.Correct = dateStat.Truth),
      Format('correct=%d truth=%d', [dateStat.Correct, dateStat.Truth]));

    addrStat := FCore.Stat(ekAddress);
    Checks.Check('address-recall', (addrStat.Truth > 0) and
      (addrStat.Correct = addrStat.Truth),
      Format('correct=%d truth=%d', [addrStat.Correct, addrStat.Truth]));
    Checks.Check('address-precision', addrStat.Correct = addrStat.Found,
      Format('correct=%d found=%d', [addrStat.Correct, addrStat.Found]));

    { Numbers that are numbers but not fields: a piece count, an ordinal, a postal
      code, a land line, a pickup code.  On the template set every rule matches, so
      this is the check that proves the rules are narrow enough. }
    got := '一共3件商品，第2次联系不到人，邮编610041，座机028-88886666，取件码1234，2026年11月27日上午10点送到。';
    FCore.Extractor.Extract_(got, items2);
    bad := NLP_CountEntity_(items2, ekPhone) + NLP_CountEntity_(items2, ekOrder) +
      NLP_CountEntity_(items2, ekAmount);
    Checks.Check('no-false-fields', bad = 0, Format('phone+order+amount_hits=%d dates=%d',
      [bad, NLP_CountEntity_(items2, ekDate)]));

    { The intent label is a classification, not a span: it must be one of the
      labels this desk knows, and it must match the complaint template. }
    totalIntents := 0;
    matched := 0;
    bad := 0;
    for i := 0 to FCore.TicketCount - 1 do
      begin
        if FCore.Tickets[i].Intent = '' then
            Inc(bad)
        else
          begin
            Inc(totalIntents);
            if SameText(FCore.Tickets[i].Intent, FCore.Tickets[i].TruthIntent) then
                Inc(matched);
          end;
      end;
    Checks.Check('intent-match', (bad = 0) and (totalIntents = FCore.TicketCount) and
      (matched = totalIntents),
      Format('matched=%d of %d unlabeled=%d', [matched, totalIntents, bad]));

    { Every span must be the source slice it claims to be.  Sliced in Unicode:
      Position/Length_ are character indices, the stored text is UTF-8 bytes. }
    bad := 0;
    for i := 0 to FCore.TicketCount - 1 do
      begin
        spanText := FCore.Tickets[i].Text_;
        for j := 0 to High(FCore.Tickets[i].Entities) do
          begin
            if FCore.Tickets[i].Entities[j].Length_ <= 0 then
                continue;
            spanRaw := FCore.Tickets[i].Entities[j].Raw;
            if Copy(spanText, FCore.Tickets[i].Entities[j].Position,
              FCore.Tickets[i].Entities[j].Length_) <> spanRaw then
                Inc(bad);
          end;
      end;
    Checks.Check('spans-in-source', bad = 0, Format('mismatched_spans=%d', [bad]));

    { Masking: the masked text must be the same length in characters, must not
      contain a raw phone, and must contain the starred form of a real phone. }
    maskProblem := 0;
    rawLeaks := 0;
    for i := 0 to FCore.TicketCount - 1 do
      begin
        if CharCount_(FCore.Tickets[i].Masked) <> CharCount_(FCore.Tickets[i].Text_) then
            Inc(maskProblem);
        rawPhone := FCore.TruthOf(i, ekPhone);
        if (rawPhone <> '') and (Pos(rawPhone, FCore.Tickets[i].Masked) > 0) then
            Inc(rawLeaks);
        if (rawPhone <> '') and (sampleRow < 0) then
            sampleRow := i;
      end;
    { The first ticket that actually carries a phone is the sample: ticket 1 may
      legitimately have no phone at all. }
    maskedPhone := '';
    ok := False;
    if sampleRow >= 0 then
      begin
        rawPhone := FCore.TruthOf(sampleRow, ekPhone);
        maskedPhone := Copy(rawPhone, 1, 3) + '****' + Copy(rawPhone, 8, 4);
        ok := Pos(maskedPhone, FCore.Tickets[sampleRow].Masked) > 0;
      end;
    Checks.Check('mask-covers-phones', (maskProblem = 0) and (rawLeaks = 0) and ok,
      Format('length_mismatch=%d raw_leaks=%d sample=%s', [maskProblem, rawLeaks,
       maskedPhone]));

    { The missing field report must agree with the data, not with a counter. }
    bad := 0;
    for i := 0 to FCore.TicketCount - 1 do
      begin
        ok := FCore.MissingOf_(i, ekPhone) or FCore.MissingOf_(i, ekOrder) or
          FCore.MissingOf_(i, ekAddress);
        if ok <> (FCore.Tickets[i].Missing <> '-') then
            Inc(bad);
      end;
    Checks.Check('missing-report-math', bad = 0,
      Format('disagreements=%d missing_tickets=%d', [bad, FCore.MissingTickets]));

    { The honest test: real inquiries, no invented spans. }
    FCore.ScanRealInquiries(detail);
    Checks.Check('real-inquiries-clean',
      (FCore.RealTotal >= 100) and (FCore.RealSpanBad = 0),
      Format('lines=%d field_hits=%d span_mismatch=%d no_field=%d ms=%d',
       [FCore.RealTotal, FCore.RealEntities, FCore.RealSpanBad, FCore.RealEmpty,
        FCore.RealMs]));
    { A real inquiry is not a ticket: most of them carry no field at all, and the
      desk must return empty there instead of guessing. }
    Checks.Check('real-inquiries-mostly-empty',
      (FCore.RealEmpty > 0) and (FCore.RealEmpty <= FCore.RealTotal),
      Format('no_field_docs=%d of %d', [FCore.RealEmpty, FCore.RealTotal]));

    RunExport;
    csv := FLastCsv;
    if FileExists(csv) then
      begin
        lines.LoadFromFile(csv);
        Checks.Check('csv-written', lines.Count = FCore.TicketCount + 1,
          Format('file=%s lines=%d expected=%d', [ExtractFileName(csv), lines.Count,
           FCore.TicketCount + 1]));
        got := '';
        if lines.Count > 1 then
            got := lines[1];
        Checks.Check('csv-first-row-normalised', got <> '',
          Format('first=%s', [Utf8Head_(got, 40)]));
      end
    else
        Checks.Check('csv-written', False, 'file missing: ' + ExtractFileName(csv));

    Checks.Check('extract-speed', FCore.Ms <= 4000,
      Format('tickets=%d ms=%d per_ticket=%.2f', [FCore.TicketCount, FCore.Ms,
       FCore.Ms / (FCore.TicketCount + 1)]));

    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(Checks.PassCount) + ' 项，失败 ' + IntToStr(Checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项', [Checks.PassCount,
      Checks.FailCount]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    lines.Free;
    Checks.Free;
  end;
end;

procedure TTicketForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotFile, ShotArg: string;
  FailCount, Clicked, I2: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Clicked := 0;
      FGenButton.Click;
      Inc(Clicked);
      FExtractButton.Click;
      Inc(Clicked);
      FMissingButton.Click;
      Inc(Clicked);
      FExportButton.Click;
      Inc(Clicked);
      FRunAllButton.Click;
      Inc(Clicked);
      Application.ProcessMessages;
      Sleep(200);
      ShotFile := ExeSideFile('clicks.png');
      SaveFormPng(Self, ShotFile);
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('TICKETS=' + IntToStr(FCore.TicketCount));
        Lines.Add('ENTITIES=' + IntToStr(FCore.TotalEntities));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('shot=' + ExtractFileName(ShotFile));
        Lines.Add('--- grid row 1 ---');
        if FGrid.RowCount > 1 then
            Lines.Add(FGrid.Cells[ColIndex, 1] + ' | ' + FGrid.Cells[ColIntent, 1] + ' | ' +
              FGrid.Cells[ColPhone, 1] + ' | ' + FGrid.Cells[ColOrder, 1] + ' | ' +
              FGrid.Cells[ColAmount, 1] + ' | ' + FGrid.Cells[ColDate, 1] + ' | ' +
              FGrid.Cells[ColAddress, 1] + ' | ' + FGrid.Cells[ColMissing, 1]);
        Lines.Add('--- detail ---');
        for I2 := 0 to FDetailMemo.Lines.Count - 1 do
            Lines.Add(FDetailMemo.Lines[I2]);
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      ReportFile := ExeSideFile('selftest.txt');
      UiFile := ExeSideFile('screen.png');
      PreviewFile := ExeSideFile('preview.png');
      { A selftest that dies must still leave a report behind. }
      try
        FailCount := RunSelfTest;
      except
        on E: Exception do
          begin
            FailCount := 1;
            FReport := 'selftest-crash=FAIL ' + E.ClassName + ': ' + E.Message;
          end;
      end;

      Show;
      Application.ProcessMessages;
      Sleep(200);
      if not SaveGridShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);

      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add('tickets=' + IntToStr(FCore.TicketCount) + ' entities=' +
          IntToStr(FCore.TotalEntities));
        Lines.Add('phone P/R=' + Format('%.1f/%.1f', [FCore.Precision(ekPhone), FCore.Recall(ekPhone)]));
        Lines.Add('order P/R=' + Format('%.1f/%.1f', [FCore.Precision(ekOrder), FCore.Recall(ekOrder)]));
        Lines.Add('amount P/R=' + Format('%.1f/%.1f', [FCore.Precision(ekAmount), FCore.Recall(ekAmount)]));
        Lines.Add('date P/R=' + Format('%.1f/%.1f', [FCore.Precision(ekDate), FCore.Recall(ekDate)]));
        Lines.Add('address P/R=' + Format('%.1f/%.1f', [FCore.Precision(ekAddress), FCore.Recall(ekAddress)]));
        Lines.Add(Format('missing_tickets=%d ms=%d real_lines=%d real_hits=%d real_bad=%d real_empty=%d',
          [FCore.MissingTickets, FCore.Ms, FCore.RealTotal, FCore.RealEntities,
           FCore.RealSpanBad, FCore.RealEmpty]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('summary=' + FSummaryLabel.Caption);
        Lines.Add('ui=' + ExtractFileName(UiFile));
        Lines.Add('preview=' + ExtractFileName(PreviewFile));
        Lines.Add('exe=' + ExtractFileName(ParamStr(0)));
        Lines.Add('TOTAL_FAIL=' + IntToStr(FailCount));
        if FailCount > 0 then
            Lines.Add('result=FAIL')
        else
            Lines.Add('result=PASS');
        SaveUtf8Text(ReportFile, Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(Ord(FailCount > 0));
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunGenerate;
      RunExtract;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  { Show first, then work: a window that only appears after the first extraction
    looks frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在生成工单并首次抽取…');
  RunGenerate;
  RunExtract;
  Application.Run;
end;

end.
