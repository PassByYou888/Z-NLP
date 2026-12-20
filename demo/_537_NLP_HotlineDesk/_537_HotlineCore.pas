{
  Demo 537 - citizen hotline dispatch desk, core.

  A 12345-style hotline is not one queue: one free-text complaint hides a location,
  a category, an urgency and a responsible department, and the same grievance is
  often reported several times by neighbours.  This unit does four things with
  transparent keyword rules and no model:

    * classify the text into one of nine categories and one department, first rule
      wins, in a fixed order that puts transport before housing and housing before
      city management;
    * set the urgency (1 emergency, 2 urgent, 3 ordinary) and the service level:
      one, three or seven working days;
    * merge repeat reports by location + category + issue bucket, so three
      neighbours complaining about the same night construction become one despatch;
    * print a dispatch card: the route, the deadline, the merged siblings and a
      reply draft the operator can send as-is.

  Synthetic municipal data only; no political content and no real citizen data.
}

unit _537_HotlineCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, StrUtils;

type
  THotlineRec = record
    Id: string;
    Channel: string;
    Body: string;
    Location: string;
    Category: string;
    Dept: string;
    Urgency: Integer;
    DueDays: Integer;
    GroupNo: Integer;
    GroupSize: Integer;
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

  THotlineDesk = class
  private
    FRecs: array of THotlineRec;
    FDisplay: array of Integer;
    FFilter: string;
    FRepeatGroups: Integer;
    FUrgent: Integer;
    FTopDept: string;
    FTopCount: Integer;
    FReady: Boolean;
    FError: string;
    FSrcName: string;
    FSrcDir: string;

    procedure AddRec_(const Id, Channel, Body, Location: string);
    procedure Classify_(const Body: string; out Category, Dept: string);
    function UrgencyOf_(const Body: string): Integer;
    function DueOf_(const Urgency: Integer): Integer;
    procedure BuildGroups_;
    procedure BuildDisplay_;
    function SameSig_(A, B: Integer): Boolean;
    function Bucket_(const Body: string): string;
    function BucketOf_(const Index: Integer): string;
    function WithoutLocation_(const Body, Location: string): string;
    procedure Recalc_;
    function UrgencyText_(const U: Integer): string;
    function GroupText_(const Row: Integer): string;
    function Reason_(const Category: string): string;
    function Reply_(const R: THotlineRec): string;
    function ShortText_(const S: string; const MaxChars: Integer): string;
    function EscapeCsv_(const S: string): string;
    function SplitCsv_(const Line_: string): TStringList;
    function GetCount_: Integer;
  public
    constructor Create;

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
    function ExportCsv(const FileName: string; out Message_: string): Boolean;

    { Row accessors consumed by the form's checks. }
    function RowOfId_(const Id: string): Integer;
    function CategoryOfRow_(const Row: Integer): string;
    function DeptOfRow_(const Row: Integer): string;
    function UrgencyOfRow_(const Row: Integer): Integer;
    function GroupOfRow_(const Row: Integer): string;
    function GroupSizeOfRow_(const Row: Integer): Integer;
    function DueOfRow_(const Row: Integer): Integer;
    function BodyOfRow_(const Row: Integer): string;

    property Count_: Integer read GetCount_;
    property RepeatGroupCount_: Integer read FRepeatGroups;
    property UrgentCount_: Integer read FUrgent;
    property TopDept_: string read FTopDept;
    property TopDeptCount_: Integer read FTopCount;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSrcName;
    property SourceDir_: string read FSrcDir;
  end;

var
  GStage: string = 'boot';

implementation

{ ASCII-only upper case; AnsiUpperCase would route the UTF-8 bytes through CP_ACP. }
function UpAscii_(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'a') and (Result[I] <= 'z') then
        Result[I] := Char(Ord(Result[I]) - 32);
end;

{ Byte length of the UTF-8 character starting at P, clamped to the string end. }
function U8Len_(const S: string; const P: Integer): Integer;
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

function U8Chars_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Inc(Result);
      Inc(P, U8Len_(S, P));
    end;
end;

{ Byte containment with an ASCII-only case fold; Chinese keywords are matched as
  byte sequences, which is exactly what a keyword rule needs. }
function HasNoCase_(const Hay, Needle: string): Boolean;
begin
  if Needle = '' then
      Exit(False);
  Result := Pos(UpAscii_(Needle), UpAscii_(Hay)) > 0;
end;

{ Any of the keywords hit. }
function HasAny_(const Hay: string; const Words: array of string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Words) do
    if HasNoCase_(Hay, Words[I]) then
        Exit(True);
end;

constructor THotlineDesk.Create;
begin
  inherited Create;
  FReady := False;
  FFilter := '';
  FSrcDir := ExtractFileDir(ParamStr(0));
end;

function THotlineDesk.Title: string;
begin
  Result := '政务热线诉求分派台';
end;

function THotlineDesk.Headline: string;
begin
  Result := '从市民描述里判定诉求类型、承办部门、紧急度和办理时限；重复投诉先合并，再派单。';
end;

function THotlineDesk.InfoText: string;
begin
  Result := '适用场景：12345 热线、城市运行中心、街道网格。' + sLineBreak +
    '输入诉求关键词、地点或部门，桌面只保留相关工单，并给出分派依据与回复草稿。';
end;

function THotlineDesk.InputSample: string;
begin
  Result := '电梯';
end;

function THotlineDesk.FileFilter: string;
begin
  Result := 'Hotline CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

{ Nine categories in a fixed precedence order.  The order matters: a complaint
  about a lift that traps somebody is housing, not city management, and a complaint
  about a school bus is transport before education. }
procedure THotlineDesk.Classify_(const Body: string; out Category, Dept: string);
begin
  if HasAny_(Body, ['公交', '地铁', '出租车', '网约车', '违停', '黑车']) then
    begin
      Category := '交通出行';
      Dept := '交通局';
    end
  else if HasAny_(Body, ['欠薪', '社保', '劳动', '工伤']) then
    begin
      Category := '人力资源';
      Dept := '人社局';
    end
  else if HasAny_(Body, ['学校', '补课', '学费', '作业']) then
    begin
      Category := '教育';
      Dept := '教育局';
    end
  else if HasAny_(Body, ['医院', '挂号', '疫苗', '诊所']) then
    begin
      Category := '卫生健康';
      Dept := '卫健委';
    end
  else if HasAny_(Body, ['异味', '排放', '废水', '污染']) then
    begin
      Category := '生态环境';
      Dept := '生态环境局';
    end
  else if HasAny_(Body, ['食品', '价格', '预付卡', '虚假宣传']) then
    begin
      Category := '市场监管';
      Dept := '市场监管局';
    end
  else if HasAny_(Body, ['燃气', '漏水', '停水', '电梯', '物业', '塌陷', '积水']) then
    begin
      Category := '住建物业';
      Dept := '住建局';
    end
  else if HasAny_(Body, ['噪声', '油烟', '垃圾', '占道', '违建', '路灯']) then
    begin
      Category := '城市管理';
      Dept := '城管局';
    end
  else if HasAny_(Body, ['治安', '诈骗', '消防']) then
    begin
      Category := '公共安全';
      Dept := '公安局';
    end
  else
    begin
      Category := '属地事务';
      Dept := '属地街道';
    end;
end;

{ 1 = life or safety, 2 = service outage that has a workaround, 3 = ordinary. }
function THotlineDesk.UrgencyOf_(const Body: string): Integer;
begin
  if HasAny_(Body, ['漏电', '燃气泄漏', '起火', '坍塌', '塌陷', '困人', '中毒',
    '食品安全', '救命']) then
      Result := 1
  else if HasAny_(Body, ['停水', '停电', '电梯', '欠薪', '积水', '拥堵']) then
      Result := 2
  else
      Result := 3;
end;

function THotlineDesk.DueOf_(const Urgency: Integer): Integer;
begin
  case Urgency of
    1: Result := 1;
    2: Result := 3;
  else
    Result := 7;
  end;
end;

procedure THotlineDesk.AddRec_(const Id, Channel, Body, Location: string);
var
  N: Integer;
  Cat, D: string;
begin
  N := Length(FRecs);
  SetLength(FRecs, N + 1);
  FRecs[N].Id := Id;
  FRecs[N].Channel := Channel;
  FRecs[N].Body := Body;
  FRecs[N].Location := Location;
  Classify_(Body, Cat, D);
  FRecs[N].Category := Cat;
  FRecs[N].Dept := D;
  FRecs[N].Urgency := UrgencyOf_(Body);
  FRecs[N].DueDays := DueOf_(FRecs[N].Urgency);
  FRecs[N].GroupNo := 0;
  FRecs[N].GroupSize := 1;
end;

procedure THotlineDesk.LoadDefault;
begin
  GStage := 'load.default';
  FRecs := nil;
  FFilter := '';

  { Thirty-two reports over eight locations.  Every category appears, four reports
    are emergencies, eight signatures repeat - so the merge rule and the SLA rule
    both have something to say. }
  AddRec_('HX-2601', '电话', '城东小区夜间施工噪声太大，孩子没法睡觉', '城东小区');
  AddRec_('HX-2602', '微信', '城东小区连续三晚施工，噪声又开始了', '城东小区');
  AddRec_('HX-2603', '电话', '城东小区垃圾清运不及时，桶边堆满', '城东小区');
  AddRec_('HX-2604', 'APP', '滨江路路灯不亮，晚上行人看不清', '滨江路');
  AddRec_('HX-2605', '电话', '滨江路路面塌陷，已经围起来了，怕继续扩大', '滨江路');
  AddRec_('HX-2606', '电话', '滨江路雨天积水，车辆过不去', '滨江路');
  AddRec_('HX-2607', '电话', '学府花园电梯困人，有人还在里面', '学府花园');
  AddRec_('HX-2608', '微信', '学府花园电梯异响，物业一直没修', '学府花园');
  AddRec_('HX-2609', 'APP', '学府花园停水两天，物业没有通知', '学府花园');
  AddRec_('HX-2610', '电话', '南站出租车拒载，短途不走', '南站');
  AddRec_('HX-2611', '微信', '南站公交末班车太早，夜班下班回不去', '南站');
  AddRec_('HX-2612', '电话', '南站黑车揽客，占着出站口', '南站');
  AddRec_('HX-2613', '电话', '食品街外卖店后厨卫生差，疑似食品安全问题', '食品街');
  AddRec_('HX-2614', 'APP', '食品街同一家店线上价格和店内不一致', '食品街');
  AddRec_('HX-2615', '电话', '食品街预付卡门店关门，余额退不了', '食品街');
  AddRec_('HX-2616', '微信', '工业园晚上有刺鼻异味，怀疑偷排', '工业园');
  AddRec_('HX-2617', '电话', '工业园夜间异味又出现，窗户不敢开', '工业园');
  AddRec_('HX-2618', '电话', '工业园河边有废水外排，颜色发黑', '工业园');
  AddRec_('HX-2619', '电话', '阳光小学课后补课收费，家长不知情', '阳光小学');
  AddRec_('HX-2620', '微信', '阳光小学作业负担重，孩子每天写到很晚', '阳光小学');
  AddRec_('HX-2621', 'APP', '人民医院专家号挂不上，现场也没有号', '人民医院');
  AddRec_('HX-2622', '电话', '人民医院旁边诊所疫苗保存不规范', '人民医院');
  AddRec_('HX-2623', '电话', '幸福里工地欠薪三个月，工人等着回家', '幸福里');
  AddRec_('HX-2624', '微信', '幸福里社保转移办不下来，跑了三趟', '幸福里');
  AddRec_('HX-2625', '电话', '老城区燃气泄漏，楼道里味道很大', '老城区');
  AddRec_('HX-2626', 'APP', '老城区燃气压力低，做饭火很小', '老城区');
  AddRec_('HX-2627', '电话', '滨江路积水还没退，车辆仍然过不去', '滨江路');
  AddRec_('HX-2628', '微信', '食品街后厨卫生差，食材直接放在地上', '食品街');
  AddRec_('HX-2629', 'APP', '人民医院挂号难，线上号源一放就没了', '人民医院');
  AddRec_('HX-2630', '电话', '人民医院旁边诊所疫苗冷链断电，温度记录缺失', '人民医院');
  AddRec_('HX-2631', '电话', '阳光小学补课费没有公示，家长被临时通知', '阳光小学');
  AddRec_('HX-2632', '电话', '城东小区夜间施工噪声第三次出现，还是没人管', '城东小区');

  FSrcName := '内置 32 条合成工单';
  FReady := True;
  Run_;
end;

{ The issue bucket is what makes two reports "the same complaint": a lift trapped
  person and a lift noise are both 电梯, while three night-construction reports are
  all 噪声施工.  The fallback takes the first six characters of the text - as
  characters, not bytes, or a Chinese sentence would be cut mid-glyph. }
function THotlineDesk.Bucket_(const Body: string): string;
begin
  if HasAny_(Body, ['噪声', '施工']) then
      Result := '噪声施工'
  else if HasNoCase_(Body, '垃圾') then
      Result := '垃圾清运'
  else if HasNoCase_(Body, '积水') then
      Result := '积水'
  else if HasNoCase_(Body, '塌陷') then
      Result := '路面塌陷'
  else if HasNoCase_(Body, '电梯') then
      Result := '电梯'
  else if HasNoCase_(Body, '停水') then
      Result := '停水'
  else if HasNoCase_(Body, '出租') then
      Result := '出租车'
  else if HasNoCase_(Body, '公交') then
      Result := '公交'
  else if HasNoCase_(Body, '黑车') then
      Result := '黑车'
  else if HasAny_(Body, ['食品', '后厨']) then
      Result := '食品安全'
  else if HasNoCase_(Body, '价格') then
      Result := '价格'
  else if HasNoCase_(Body, '预付') then
      Result := '预付卡'
  else if HasNoCase_(Body, '异味') then
      Result := '异味'
  else if HasNoCase_(Body, '废水') then
      Result := '废水'
  else if HasNoCase_(Body, '补课') then
      Result := '补课'
  else if HasNoCase_(Body, '作业') then
      Result := '作业'
  { Chinese says this both ways round: 挂号难 and 专家号挂不上 are the same complaint.
    Matching only 挂号 split two reports about one hospital into two separate cases. }
  else if HasAny_(Body, ['挂号', '号挂', '号源', '专家号']) then
      Result := '挂号'
  else if HasNoCase_(Body, '疫苗') then
      Result := '疫苗'
  else if HasNoCase_(Body, '欠薪') then
      Result := '欠薪'
  else if HasNoCase_(Body, '社保') then
      Result := '社保'
  else if HasNoCase_(Body, '泄漏') then
      Result := '燃气泄漏'
  else if HasNoCase_(Body, '压力') then
      Result := '燃气压力'
  else
      Result := ShortText_(Body, 6);
end;

{ The location name is part of the complaint text, and it can collide with the issue
  vocabulary: every report from 食品街 contains the word 食品, so a prepaid-card
  complaint was bucketed as 食品安全 and merged with a hygiene complaint.  Removing
  the location before bucketing keeps the signature about the issue, not the address. }
function THotlineDesk.BucketOf_(const Index: Integer): string;
begin
  Result := Bucket_(WithoutLocation_(FRecs[Index].Body, FRecs[Index].Location));
end;

function THotlineDesk.WithoutLocation_(const Body, Location: string): string;
var
  P: Integer;
begin
  Result := Body;
  if Location = '' then
      Exit;
  P := Pos(Location, Result);
  while P > 0 do
    begin
      Result := Copy(Result, 1, P - 1) + Copy(Result, P + Length(Location),
        Length(Result));
      P := Pos(Location, Result);
    end;
end;

function THotlineDesk.SameSig_(A, B: Integer): Boolean;
begin
  Result := (FRecs[A].Location = FRecs[B].Location) and
    (FRecs[A].Category = FRecs[B].Category) and
    (BucketOf_(A) = BucketOf_(B));
end;

{ Assign a group number to every member of a repeated signature.  A group of one is
  left at zero, which the grid prints as an em dash. }
procedure THotlineDesk.BuildGroups_;
var
  I, J, Size, Group: Integer;
begin
  for I := 0 to High(FRecs) do
    begin
      FRecs[I].GroupNo := 0;
      FRecs[I].GroupSize := 1;
    end;
  Group := 0;
  for I := 0 to High(FRecs) do
    if FRecs[I].GroupNo = 0 then
      begin
        Size := 1;
        for J := I + 1 to High(FRecs) do
          if SameSig_(I, J) then
              Inc(Size);
        if Size > 1 then
          begin
            Inc(Group);
            FRecs[I].GroupNo := Group;
          end;
        for J := I to High(FRecs) do
          if SameSig_(I, J) then
            begin
              FRecs[J].GroupSize := Size;
              if Size > 1 then
                  FRecs[J].GroupNo := Group;
            end;
      end;
end;

procedure THotlineDesk.BuildDisplay_;
var
  I: Integer;
  Hay: string;
begin
  FDisplay := nil;
  for I := 0 to High(FRecs) do
    begin
      Hay := FRecs[I].Id + ' ' + FRecs[I].Channel + ' ' + FRecs[I].Body + ' ' +
        FRecs[I].Location + ' ' + FRecs[I].Category + ' ' + FRecs[I].Dept;
      if (FFilter = '') or HasNoCase_(Hay, FFilter) then
        begin
          SetLength(FDisplay, Length(FDisplay) + 1);
          FDisplay[High(FDisplay)] := I;
        end;
    end;
end;

procedure THotlineDesk.Recalc_;
var
  I, K, Count: Integer;
  Groups: TStringList;
begin
  FRepeatGroups := 0;
  FUrgent := 0;
  FTopDept := '';
  FTopCount := 0;
  Groups := TStringList.Create;
  try
    for I := 0 to High(FDisplay) do
      begin
        K := FDisplay[I];
        if FRecs[K].Urgency = 1 then
            Inc(FUrgent);
        if (FRecs[K].GroupNo > 0) and (FRecs[K].GroupSize > 1) and
          (Groups.IndexOf('G' + IntToStr(FRecs[K].GroupNo)) < 0) then
            Groups.Add('G' + IntToStr(FRecs[K].GroupNo));
      end;
    FRepeatGroups := Groups.Count;
  finally
    Groups.Free;
  end;

  for I := 0 to High(FDisplay) do
    begin
      Count := 0;
      for K := 0 to High(FDisplay) do
        if FRecs[FDisplay[I]].Dept = FRecs[FDisplay[K]].Dept then
            Inc(Count);
      if Count > FTopCount then
        begin
          FTopCount := Count;
          FTopDept := FRecs[FDisplay[I]].Dept;
        end;
    end;
end;

procedure THotlineDesk.Run_;
begin
  GStage := 'run';
  BuildGroups_;
  BuildDisplay_;
  Recalc_;
end;

procedure THotlineDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

function THotlineDesk.UrgencyText_(const U: Integer): string;
begin
  case U of
    1: Result := '紧急';
    2: Result := '较急';
  else
    Result := '一般';
  end;
end;

function THotlineDesk.GroupText_(const Row: Integer): string;
var
  J: Integer;
begin
  J := FDisplay[Row];
  if FRecs[J].GroupNo = 0 then
      Result := '—'
  else
      Result := 'G' + IntToStr(FRecs[J].GroupNo) + ' ×' + IntToStr(FRecs[J].GroupSize);
end;

function THotlineDesk.Reason_(const Category: string): string;
begin
  if Category = '交通出行' then
      Result := '命中公交/地铁/出租/违停等关键词'
  else if Category = '人力资源' then
      Result := '命中欠薪/社保/劳动等关键词'
  else if Category = '教育' then
      Result := '命中学校/补课/学费等关键词'
  else if Category = '卫生健康' then
      Result := '命中医院/挂号/疫苗等关键词'
  else if Category = '生态环境' then
      Result := '命中异味/排放/废水等关键词'
  else if Category = '市场监管' then
      Result := '命中食品/价格/预付卡等关键词'
  else if Category = '住建物业' then
      Result := '命中燃气/漏水/电梯/物业等关键词'
  else if Category = '城市管理' then
      Result := '命中噪声/油烟/垃圾/占道等关键词'
  else if Category = '公共安全' then
      Result := '命中治安/诈骗/消防等关键词'
  else
      Result := '未命中专业关键词，按属地兜底';
end;

function THotlineDesk.Reply_(const R: THotlineRec): string;
begin
  if R.Urgency = 1 then
      Result := '您好，您的诉求已按紧急件转' + R.Dept + '，要求 1 个工作日内到场核实，请保持电话畅通。'
  else if R.Urgency = 2 then
      Result := '您好，您的诉求已转' + R.Dept + '，预计 3 个工作日内处理，请留意回访。'
  else
      Result := '您好，您的诉求已转' + R.Dept + '，预计 7 个工作日内处理，感谢您的反馈。';
end;

function THotlineDesk.ShortText_(const S: string; const MaxChars: Integer): string;
var
  P, N: Integer;
begin
  if U8Chars_(S) <= MaxChars then
      Exit(S);
  Result := '';
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < MaxChars) do
    begin
      Result := Result + Copy(S, P, U8Len_(S, P));
      Inc(P, U8Len_(S, P));
      Inc(N);
    end;
  Result := Result + '…';
end;

function THotlineDesk.KpiCount: Integer;
begin
  { Four cards, not five: the fifth would only repeat the department break-down that
    the table already shows per row. }
  Result := 4;
end;

function THotlineDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '在办诉求';
        Result.Value := IntToStr(RowCount) + ' 件';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '重复投诉组';
        Result.Value := IntToStr(FRepeatGroups) + ' 组';
        Result.Detail := '同地点同类别合并';
      end;
    2:
      begin
        Result.Caption := '紧急件';
        Result.Value := IntToStr(FUrgent) + ' 件';
        Result.Detail := '1 个工作日内到场';
      end;
  else
    begin
      Result.Caption := '承办集中度';
      Result.Value := FTopDept + ' ' + IntToStr(FTopCount);
      Result.Detail := '当前范围最多的承办部门';
    end;
  end;
end;

function THotlineDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

function THotlineDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    { Weights share only the space left after each column gets what its contents
      need; the complaint column is widest because it carries 16 characters of
      Chinese text and the grid must never cut a glyph. }
    0: begin Result.Title := '工单号'; Result.Width := 1.25; end;
    1: begin Result.Title := '来源'; Result.Width := 0.55; end;
    2: begin Result.Title := '诉求'; Result.Width := 2.45; end;
    3: begin Result.Title := '地点'; Result.Width := 1.10; end;
    4: begin Result.Title := '部门'; Result.Width := 0.85; end;
    5: begin Result.Title := '紧急'; Result.Width := 0.55; end;
    6: begin Result.Title := '重复'; Result.Width := 0.90; end;
    7: begin Result.Title := '时限'; Result.Width := 0.75; end;
  end;
end;

function THotlineDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function THotlineDesk.GetCount_: Integer;
begin
  Result := Length(FRecs);
end;

function THotlineDesk.RowOfId_(const Id: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FDisplay) do
    if FRecs[FDisplay[I]].Id = Id then
        Exit(I);
end;

function THotlineDesk.CategoryOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Category;
end;

function THotlineDesk.DeptOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Dept;
end;

function THotlineDesk.UrgencyOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(-1);
  Result := FRecs[FDisplay[Row]].Urgency;
end;

function THotlineDesk.GroupOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := GroupText_(Row);
end;

function THotlineDesk.GroupSizeOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(-1);
  Result := FRecs[FDisplay[Row]].GroupSize;
end;

function THotlineDesk.DueOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(-1);
  Result := FRecs[FDisplay[Row]].DueDays;
end;

function THotlineDesk.BodyOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Body;
end;

function THotlineDesk.Cell(const Row, Col: Integer): string;
var
  R: THotlineRec;
begin
  Result := '';
  if (Row < 0) or (Row >= RowCount) then
      Exit;
  R := FRecs[FDisplay[Row]];
  case Col of
    0: Result := R.Id;
    1: Result := R.Channel;
    2: Result := ShortText_(R.Body, 16);
    3: Result := R.Location;
    4: Result := R.Dept;
    5: Result := UrgencyText_(R.Urgency);
    6: Result := GroupText_(Row);
    7: Result := IntToStr(R.DueDays) + '天';
  end;
end;

function THotlineDesk.Detail(const Row: Integer): string;
var
  L: TStringList;
  I, J: Integer;
  R: THotlineRec;
begin
  Result := '';
  if (Row < 0) or (Row >= RowCount) then
      Exit;
  J := FDisplay[Row];
  R := FRecs[J];
  L := TStringList.Create;
  try
    L.Add('【诉求】' + R.Id + ' · ' + R.Channel + ' · ' + R.Location);
    L.Add(R.Body);
    L.Add('');
    L.Add('【分派依据】');
    L.Add('类别：' + R.Category + '；' + Reason_(R.Category));
    L.Add('部门：' + R.Dept);
    L.Add('');
    L.Add('【紧急与时限】');
    L.Add(UrgencyText_(R.Urgency) + ' · ' + IntToStr(R.DueDays) + ' 个工作日内办结');
    L.Add('');
    L.Add('【重复投诉】');
    if R.GroupSize > 1 then
      begin
        L.Add('同一地点同一类别共 ' + IntToStr(R.GroupSize) + ' 件，建议合并派单：');
        for I := 0 to High(FRecs) do
          if SameSig_(J, I) and (I <> J) then
              L.Add('- ' + FRecs[I].Id + ' · ' + FRecs[I].Body);
      end
    else
        L.Add('- 当前未发现同地点同类别重复件');
    L.Add('');
    L.Add('【建议回复】');
    L.Add(Reply_(R));
    L.Add('');
    L.Add('【升级建议】');
    if R.Urgency = 1 then
        L.Add('1. 立即电话通知承办部门值班人，并在 2 小时内回访。')
    else if R.GroupSize > 1 then
        L.Add('1. 合并重复件后由一名坐席统一回复，避免口径不一致。')
    else
        L.Add('1. 按常规时限派单，到期前 1 天提醒。');
    L.Add('2. 办结后回访市民，记录满意度与是否复发。');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function THotlineDesk.SplitCsv_(const Line_: string): TStringList;
var
  I: Integer;
  C: Char;
  Field_: string;
  InQuotes: Boolean;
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
        begin
          Result.Add(Field_);
          Field_ := '';
        end
      else
          Field_ := Field_ + C;
      Inc(I);
    end;
  Result.Add(Field_);
end;

procedure THotlineDesk.LoadFile(const FileName: string);
var
  L: TStringList;
  P: TStringList;
  I: Integer;
begin
  GStage := 'load.file';
  FReady := False;
  FError := '';
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(FileName);
    except
      on E: Exception do
        begin
          FError := E.Message;
          Exit;
        end;
    end;
    FRecs := nil;
    FFilter := '';
    for I := 0 to L.Count - 1 do
      begin
        if Trim(L[I]) = '' then
            Continue;
        P := SplitCsv_(L[I]);
        try
          if P.Count < 4 then
              Continue;
          if Trim(P[0]) = '工单号' then
              Continue;
          AddRec_(Trim(P[0]), Trim(P[1]), Trim(P[2]), Trim(P[3]));
        finally
          P.Free;
        end;
      end;
    if Length(FRecs) = 0 then
      begin
        FError := 'CSV 中没有可识别的工单（需要 4 列：工单号,来源,诉求,地点）';
        Exit;
      end;
    FSrcName := ExtractFileName(FileName);
    FSrcDir := ExtractFileDir(FileName);
    FReady := True;
    Run_;
  finally
    L.Free;
  end;
end;

function THotlineDesk.EscapeCsv_(const S: string): string;
begin
  Result := S;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function THotlineDesk.ExportCsv(const FileName: string;
  out Message_: string): Boolean;
var
  L: TStringList;
  I, J: Integer;
  Line_: string;
begin
  Result := False;
  Message_ := '';
  L := TStringList.Create;
  try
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
      Message_ := '已写入 ' + IntToStr(RowCount) + ' 行';
      Result := True;
    except
      on E: Exception do
          Message_ := E.Message;
    end;
  finally
    L.Free;
  end;
end;

function ExeFolderOf_: string;
begin
  Result := ExtractFileDir(ParamStr(0));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + PathDelim + ChangeFileExt(ExtractFileName(ParamStr(0)), '') +
    '_' + Suffix;
end;

end.
