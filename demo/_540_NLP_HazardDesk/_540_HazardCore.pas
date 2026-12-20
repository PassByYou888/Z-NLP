unit _540_HazardCore;

{
  Demo 540 (Lazarus/FPC port) - safety hazard reporting and grading desk.

  Ported from S:\NLP_Demo\_540_NLP_HazardDesk\_540_HazardDeskUnit.pas, but the
  business model lives here on its own: the original demo inherits TDeskDemo
  from _540_DeskBase.pas, and that base class drags in the whole VCL skin of
  the source project.  Rewriting the model keeps the port free of that
  dependency and lets every number be asserted from a console probe.

  What the desk does with one short shift-leader report:
    1. classify the hazard type from the words in the report,
    2. grade the level (major / medium / minor) from the words,
    3. pick the owning department from a responsibility matrix,
    4. set a rectification deadline from the level,
    5. merge reports that share the same location and type,
    6. flag overdue items against a fixed audit day.

  Two rules are deliberately kept visible instead of hidden inside the code:
    * The keyword classifier is a *suggestion*.  EHS staff overrule it, so every
      row carries both the curated label and the keyword verdict; when they
      disagree the detail card says so in a "分级复核" line.  Hiding that
      disagreement would make the demo look smarter than it is.
    * Merging is positional: same location + same type.  Nothing else is
      inferred, because a wrong merge silently drops a real hazard from the
      workload.

  Synthetic data only.  The output supports a human EHS review; it is not a
  regulatory determination.
}

{$MODE DELPHI}
{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils, StrUtils;

type
  { FPC requires a named type for dynamic arrays used in parameters or fields,
    unlike Delphi which accepts an inline "array of". }
  TStrArray = array of string;
  TIntArray = array of Integer;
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
  end;

  THazard = record
    Id: string;
    Location: string;
    Text: string;
    HType: string;
    Level: string;
    Owner: string;
    ReportDay: TDateTime;
    Closed: Boolean;
    Note: string;
  end;

  THazardArray = array of THazard;

  THazardDesk = class
  private
    FHazards: THazardArray;
    FDisplay: TIntArray;
    FGroupId: TIntArray;
    FFilter: string;
    FReady: Boolean;
    FError: string;
    FSourceName: string;
    FSourceDir: string;
    FMajor: Integer;
    FOverdue: Integer;
    FClosed: Integer;
    FGroups: Integer;
    FRepeatOpen: Integer;
    FDrift: Integer;

    function FDisplay_Count_: Integer;
    function FHazards_Count_: Integer;
    function ClosedRate_Dummy_: Integer;
    procedure AddHazard_(const Id, Location, Text, TypeHint, LevelHint,
      OwnerHint: string; const ReportDay: TDateTime; const Closed: Boolean;
      const Note: string);
    procedure BuildGroups_;
    procedure BuildDisplay_;
    procedure Recalc_;
    function Tokens_(const S: string): TStrArray;
    function MatchScore_(const H: THazard; const Tokens: TStrArray): Integer;
    function ClassifyType_(const Text: string): string;
    function LevelOf_(const Text: string): string;
    function OwnerFor_(const HType: string): string;
    function DeadlineDays_(const Level: string): Integer;
    function AuditDay_: TDateTime;
    function DueDate_(const H: THazard): TDateTime;
    function FmtDate_(const D: TDateTime): string;
    function Status_(const H: THazard): string;
    function OverdueDays_(const H: THazard): Integer;
    function SameSig_(const A, B: Integer): Boolean;
    function GroupSize_(const Index: Integer): Integer;
    function GroupText_(const Index: Integer): string;
    function Evidence_(const H: THazard): string;
    function Advice_(const HType: string): string;
    function Upgrade_(const H: THazard): string;
    function TypeDrift_(const H: THazard): Boolean;
    function LevelDrift_(const H: THazard): Boolean;
    function TypeIndex_(const HType: string): Integer;
    function ShortText_(const S: string; const MaxLen: Integer): string;
    function EscapeCsv_(const S: string): string;
    function SplitCsv_(const Line_: string): TStrArray;
    function ParseBool_(const S: string): Boolean;
    function ParseDate_(const S: string; out D: TDateTime): Boolean;
    function SaveUtf8Lines_(const FileName: string; L: TStringList): Boolean;
    function ExeFolderOf_: string;
    function DataFileOf_: string;
    function HazardAt_(const Row: Integer): THazard;
    function RowOk_(const Row: Integer): Boolean;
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
    { The ledger shipped next to the exe; the form prefers it over the built-in
      set so the data file on disk is exercised on every run. }
    property DataFile_: string read DataFileOf_;

    { Count_ is what the table shows after filtering; TotalCount_ is the file. }
    property Count_: Integer read FDisplay_Count_;
    property TotalCount_: Integer read FHazards_Count_;
    property MajorCount_: Integer read FMajor;
    property OverdueCount_: Integer read FOverdue;
    property ClosedCount_: Integer read FClosed;
    property ClosedRate_: Integer read ClosedRate_Dummy_;
    property GroupCount_: Integer read FGroups;
    property RepeatOpenCount_: Integer read FRepeatOpen;
    property ClassifyDrift_: Integer read FDrift;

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

    { Row accessors: the form asserts on named values instead of column
      numbers, which would silently shift whenever the table is re-tuned. }
    function IdOfRow_(const Row: Integer): string;
    function LocationOfRow_(const Row: Integer): string;
    function TypeOfRow_(const Row: Integer): string;
    function LevelOfRow_(const Row: Integer): string;
    function OwnerOfRow_(const Row: Integer): string;
    function DeadlineOfRow_(const Row: Integer): string;
    function StatusOfRow_(const Row: Integer): string;
    function SummaryOfRow_(const Row: Integer): string;
    function OverdueDaysOfRow_(const Row: Integer): Integer;
    function RepeatOfRow_(const Row: Integer): Integer;
    function RepeatTextOfRow_(const Row: Integer): string;
    function RiskOfRow_(const Row: Integer): string;
    function NeedsReviewOfRow_(const Row: Integer): Boolean;
    function TypeItemOfRow_(const Row: Integer): Integer;
    function RowOfId_(const Id: string): Integer;

  end;

const
  HAZARD_TYPES: array[0..7] of string =
    ('电气', '消防', '化学品', '机械', '高处', '有限空间', 'PPE', '其他');
  TYPE_COUNT = 8;
  { Words that make a report auditable: the detail card lists the ones actually
    found, so a reviewer can see why the row was graded the way it was. }
  HAZARD_KEYWORDS: array[0..17] of string =
    ('裸露', '带电', '泄漏', '起火', '爆炸', '坍塌',
     '触电', '坠落', '中毒', '困人', '窒息', '防护罩',
     '未检测', '无护栏', '未系安全带', '堵塞', '私拉乱接', '灭火器');
  AUDIT_YEAR = 2026;
  AUDIT_MONTH = 4;
  AUDIT_DAY = 15;
  DATA_STEM = '_540_NLP_HazardDesk_data_';

implementation

function THazardDesk.ExeFolderOf_: string;
begin
  { Every file the demo touches sits next to the executable, so the pair
    (exe + data) can be copied anywhere and still run. }
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function THazardDesk.DataFileOf_: string;
begin
  Result := ExeFolderOf_ + DATA_STEM + 'hazards.csv';
end;

constructor THazardDesk.Create;
begin
  inherited Create;
  FReady := False;
  FError := '';
  FFilter := '';
end;

function THazardDesk.FDisplay_Count_: Integer;
begin
  Result := Length(FDisplay);
end;

function THazardDesk.FHazards_Count_: Integer;
begin
  Result := Length(FHazards);
end;

{ The closed rate is kept as a rounded integer percent: the KPI card shows
  "17%", and an integer keeps the assertion stable across platforms. }
function THazardDesk.ClosedRate_Dummy_: Integer;
begin
  if Length(FDisplay) = 0 then
      Result := 0
  else
      Result := Round(FClosed / Length(FDisplay) * 100);
end;

function THazardDesk.RowOk_(const Row: Integer): Boolean;
begin
  Result := (Row >= 0) and (Row < Length(FDisplay));
end;

function THazardDesk.HazardAt_(const Row: Integer): THazard;
begin
  Result := FHazards[FDisplay[Row]];
end;

function THazardDesk.Title: string;
begin
  Result := '安全隐患上报分级台';
end;

function THazardDesk.Headline: string;
begin
  Result := '把班组一句话上报，变成类型、等级、责任部门和整改期限；同位置同类型自动合并。';
end;

function THazardDesk.InfoText: string;
begin
  Result := '适用场景：制造、园区、仓储、物业的 EHS 与班组。' + sLineBreak +
    '输入位置、隐患类型或描述关键词，桌面只保留相关隐患，并给出整改顺序与升级建议。';
end;

function THazardDesk.InputSample: string;
begin
  Result := '电气';
end;

function THazardDesk.FileFilter: string;
begin
  Result := 'CSV (*.csv)|*.csv|Text (*.txt)|*.txt|All files (*.*)|*.*';
end;

function THazardDesk.OpeningText_: string;
begin
  Result := FormatDateTime('yyyy-mm-dd', AuditDay_);
end;

function THazardDesk.AuditDay_: TDateTime;
begin
  Result := EncodeDate(AUDIT_YEAR, AUDIT_MONTH, AUDIT_DAY);
end;

function THazardDesk.FmtDate_(const D: TDateTime): string;
begin
  if D <= 0 then
      Result := '未填'
  else
      Result := FormatDateTime('mm-dd', D);
end;

function THazardDesk.ItemTotal_: Integer;
begin
  Result := TYPE_COUNT;
end;

function THazardDesk.ItemNameOf_(const Item: Integer): string;
begin
  if (Item >= 0) and (Item < TYPE_COUNT) then
      Result := HAZARD_TYPES[Item]
  else
      Result := '';
end;

function THazardDesk.TypeIndex_(const HType: string): Integer;
var
  I: Integer;
begin
  Result := TYPE_COUNT - 1;
  for I := 0 to TYPE_COUNT - 2 do
      if SameText(HType, HAZARD_TYPES[I]) then
        begin
          Result := I;
          Exit;
        end;
end;

{ Type classifier: the first matching family wins, so the order below is the
  actual decision order.  It mirrors the source demo line for line; changing
  the order changes the answers, which is why the detail card shows the keyword
  verdict next to the curated one. }
function THazardDesk.ClassifyType_(const Text: string): string;
begin
  if ContainsText(Text, '有限空间') or ContainsText(Text, '污水井') or
    ContainsText(Text, '井内') or ContainsText(Text, '缺氧') or
    ContainsText(Text, '困人') then
      Result := '有限空间'
  else if ContainsText(Text, '化学品') or ContainsText(Text, '危化品') or
    ContainsText(Text, '溶剂') or ContainsText(Text, '燃气') or
    ContainsText(Text, 'MSDS') or ContainsText(Text, '酸碱') or
    ContainsText(Text, '泄漏') then
      Result := '化学品'
  else if ContainsText(Text, '消防') or ContainsText(Text, '灭火器') or
    ContainsText(Text, '起火') or ContainsText(Text, '明火') or
    ContainsText(Text, '疏散') or ContainsText(Text, '烟感') then
      Result := '消防'
  else if ContainsText(Text, '电线') or ContainsText(Text, '配电') or
    ContainsText(Text, '漏电') or ContainsText(Text, '触电') or
    ContainsText(Text, '电缆') or ContainsText(Text, '带电') or
    ContainsText(Text, '插座') then
      Result := '电气'
  else if ContainsText(Text, '冲床') or ContainsText(Text, '防护罩') or
    ContainsText(Text, '皮带') or ContainsText(Text, '传送') or
    ContainsText(Text, '急停') or ContainsText(Text, '叉车') then
      Result := '机械'
  else if ContainsText(Text, '高处') or ContainsText(Text, '屋面') or
    ContainsText(Text, '临边') or ContainsText(Text, '脚手架') or
    ContainsText(Text, '梯子') or ContainsText(Text, '坠落') then
      Result := '高处'
  else if ContainsText(Text, '安全帽') or ContainsText(Text, '护目镜') or
    ContainsText(Text, '口罩') or ContainsText(Text, '手套') or
    ContainsText(Text, '防护鞋') then
      Result := 'PPE'
  else
      Result := '其他';
end;

{ Level classifier: direct-injury words upgrade a report to major, degraded
  protection to medium, everything else stays minor.  EHS overrides this often
  (a locked cabinet can still be major), so callers must not treat the keyword
  result as the final grade. }
function THazardDesk.LevelOf_(const Text: string): string;
begin
  if ContainsText(Text, '泄漏') or ContainsText(Text, '起火') or
    ContainsText(Text, '爆炸') or ContainsText(Text, '坍塌') or
    ContainsText(Text, '触电') or ContainsText(Text, '坠落') or
    ContainsText(Text, '中毒') or ContainsText(Text, '困人') or
    ContainsText(Text, '窒息') or ContainsText(Text, '裸露') or
    ContainsText(Text, '防护罩缺失') or ContainsText(Text, '未检测') or
    ContainsText(Text, '无护栏') or ContainsText(Text, '未系安全带') then
      Result := '重大'
  else if ContainsText(Text, '堵塞') or ContainsText(Text, '失效') or
    ContainsText(Text, '私拉乱接') or ContainsText(Text, '超期') or
    ContainsText(Text, '压力不足') or ContainsText(Text, '老化') or
    ContainsText(Text, '无灭火器') or ContainsText(Text, '未上锁') or
    ContainsText(Text, '缺失') or ContainsText(Text, '破损') then
      Result := '较大'
  else
      Result := '一般';
end;

function THazardDesk.OwnerFor_(const HType: string): string;
begin
  if HType = '电气' then Result := '设备部'
  else if HType = '消防' then Result := '安保部'
  else if HType = '化学品' then Result := 'EHS'
  else if HType = '机械' then Result := '设备部'
  else if HType = '高处' then Result := '工程部'
  else if HType = '有限空间' then Result := 'EHS'
  else if HType = 'PPE' then Result := '班组'
  else Result := '属地班组';
end;

function THazardDesk.DeadlineDays_(const Level: string): Integer;
begin
  if Level = '重大' then Result := 1
  else if Level = '较大' then Result := 3
  else Result := 7;
end;

function THazardDesk.DueDate_(const H: THazard): TDateTime;
begin
  Result := H.ReportDay + DeadlineDays_(H.Level);
end;

function THazardDesk.OverdueDays_(const H: THazard): Integer;
begin
  if H.Closed then
      Result := 0
  else if DueDate_(H) < AuditDay_ then
      Result := Trunc(AuditDay_ - DueDate_(H))
  else
      Result := 0;
end;

function THazardDesk.Status_(const H: THazard): string;
begin
  if H.Closed then
      Result := '已闭环'
  else if DueDate_(H) < AuditDay_ then
      Result := '逾期'
  else
      Result := '整改中';
end;

procedure THazardDesk.AddHazard_(const Id, Location, Text, TypeHint, LevelHint,
  OwnerHint: string; const ReportDay: TDateTime; const Closed: Boolean;
  const Note: string);
var
  N: Integer;
begin
  N := Length(FHazards);
  SetLength(FHazards, N + 1);
  FHazards[N].Id := Trim(Id);
  FHazards[N].Location := Trim(Location);
  FHazards[N].Text := Trim(Text);
  { An empty hint means "let the classifier decide"; a filled hint means EHS
    already ruled, and the rule wins. }
  if Trim(TypeHint) <> '' then
      FHazards[N].HType := Trim(TypeHint)
  else
      FHazards[N].HType := ClassifyType_(Text);
  if (LevelHint = '重大') or (LevelHint = '较大') or (LevelHint = '一般') then
      FHazards[N].Level := LevelHint
  else
      FHazards[N].Level := LevelOf_(Text);
  if Trim(OwnerHint) <> '' then
      FHazards[N].Owner := Trim(OwnerHint)
  else
      FHazards[N].Owner := OwnerFor_(FHazards[N].HType);
  FHazards[N].ReportDay := ReportDay;
  FHazards[N].Closed := Closed;
  FHazards[N].Note := Trim(Note);
end;

function THazardDesk.TypeDrift_(const H: THazard): Boolean;
begin
  Result := not SameText(ClassifyType_(H.Text), H.HType);
end;

function THazardDesk.LevelDrift_(const H: THazard): Boolean;
begin
  Result := not SameText(LevelOf_(H.Text), H.Level);
end;

procedure THazardDesk.LoadDefault;
begin
  FHazards := nil;
  FFilter := '';

  { 24 built-in reports across 14 locations.  The type and level hints are the
    curated EHS verdicts from the source demo, kept verbatim so the port can be
    compared one row at a time. }
  AddHazard_('YH-4001', '1号厂房', '配电柜内电线裸露，柜门未锁，员工可触及带电端子',
    '电气', '重大', '', EncodeDate(2026, 4, 2), False, '班组长巡检发现，已临时围挡。');
  AddHazard_('YH-4002', '1号厂房', '配电柜门长期敞开，带电指示灯破损',
    '电气', '重大', '', EncodeDate(2026, 4, 8), True, '已更换指示灯并加锁。');
  AddHazard_('YH-4003', '仓库A', '消防通道被纸箱和托盘堵住，宽度不足一米',
    '消防', '较大', '', EncodeDate(2026, 4, 3), False, '叉车卸货后未及时清场。');
  AddHazard_('YH-4004', '仓库A', '消防通道再次被货物占用，灭火器被挡住',
    '消防', '较大', '', EncodeDate(2026, 4, 13), False, '同一位置本月第二次上报。');
  AddHazard_('YH-4005', '化学品库', '溶剂桶倾倒，地面有易燃液体，现场气味刺鼻',
    '化学品', '重大', '', EncodeDate(2026, 4, 4), False, '需立即隔离并处置危废。');
  AddHazard_('YH-4006', '化学品库', '危化品柜未上锁，MSDS 缺失，通风机停转',
    '化学品', '重大', '', EncodeDate(2026, 4, 14), False, '柜锁损坏，已报修。');
  AddHazard_('YH-4007', '冲压车间', '2号冲床防护罩缺失，手部可进入模具区',
    '机械', '重大', '', EncodeDate(2026, 4, 5), False, '设备仍在带病运行。');
  AddHazard_('YH-4008', '冲压车间', '冲床光电保护失效，急停按钮被卡住',
    '机械', '重大', '', EncodeDate(2026, 4, 11), True, '已停机检修并恢复保护。');
  AddHazard_('YH-4009', '2号厂房', '屋面作业临边无护栏，作业人员未系安全带',
    '高处', '重大', '', EncodeDate(2026, 4, 6), False, '屋面防水维修未办作业票。');
  AddHazard_('YH-4010', '2号厂房', '屋面检修口盖板缺失，夜间照明不足',
    '高处', '较大', '', EncodeDate(2026, 4, 12), False, '盖板被移走后未复位。');
  AddHazard_('YH-4011', '污水站', '污水井内作业前未检测氧含量，井盖敞开无人监护',
    '有限空间', '重大', '', EncodeDate(2026, 4, 7), False, '清淤作业未执行作业票。');
  AddHazard_('YH-4012', '污水站', '有限空间作业票未审批，气体检测仪过期',
    '有限空间', '重大', '', EncodeDate(2026, 4, 14), False, '检测仪校准标签已过期。');
  AddHazard_('YH-4013', '包装线', '员工未佩戴护目镜，碎屑飞溅',
    'PPE', '一般', '', EncodeDate(2026, 4, 2), True, '已补发护目镜并现场培训。');
  AddHazard_('YH-4014', '包装线', '防尘口罩佩戴不规范，粉尘浓度偏高',
    'PPE', '一般', '', EncodeDate(2026, 4, 10), False, '需补发口罩并复测粉尘。');
  AddHazard_('YH-4015', '3号厂房', '临时用电私拉乱接，插座无漏电保护',
    '电气', '较大', '', EncodeDate(2026, 4, 3), False, '施工队从检修箱直接取电。');
  AddHazard_('YH-4016', '3号厂房', '电缆桥架盖板缺失，线缆受潮',
    '电气', '一般', '', EncodeDate(2026, 4, 12), False, '桥架位于室外走廊。');
  AddHazard_('YH-4017', '成品库', '叉车充电区无灭火器，电池充电过热',
    '消防', '较大', '', EncodeDate(2026, 4, 4), False, '充电区与成品堆垛过近。');
  AddHazard_('YH-4018', '成品库', '叉车通道与人员通道混行，无警示标识',
    '机械', '一般', '', EncodeDate(2026, 4, 13), False, '需划线和加装声光提示。');
  AddHazard_('YH-4019', '锅炉房', '燃气管道接口有异味，未做泄漏检测',
    '化学品', '重大', '', EncodeDate(2026, 4, 6), False, '燃气报警器未联动。');
  AddHazard_('YH-4020', '锅炉房', '高温管道保温层破损，警示标识缺失',
    '机械', '一般', '', EncodeDate(2026, 4, 10), False, '巡检人员有烫伤风险。');
  AddHazard_('YH-4021', '装卸区', '装卸平台边缘无防坠落护栏，叉车靠近作业',
    '高处', '较大', '', EncodeDate(2026, 4, 8), True, '已加装临时护栏。');
  AddHazard_('YH-4022', '装卸区', '登高梯子防滑脚垫缺失，无人扶梯',
    '高处', '一般', '', EncodeDate(2026, 4, 14), False, '梯子存放点无固定。');
  AddHazard_('YH-4023', '食堂', '燃气灶连接软管老化，未安装燃气报警器',
    '消防', '重大', '', EncodeDate(2026, 4, 8), False, '软管已使用超过两年。');
  AddHazard_('YH-4024', '食堂', '灭火器压力不足，疏散通道堆放杂物',
    '消防', '较大', '', EncodeDate(2026, 4, 13), False, '灭火器已过检定期。');

  FSourceName := DATA_STEM + 'hazards.csv';
  FSourceDir := ExeFolderOf_;
  BuildGroups_;
  BuildDisplay_;
  Recalc_;
  FReady := True;
end;

procedure THazardDesk.LoadFile(const FileName: string);
var
  L: TStringList;
  P: TStrArray;
  I: Integer;
  D: TDateTime;
begin
  L := TStringList.Create;
  try
    try
      { The data file is UTF-8 without BOM; asking for the encoding explicitly
        avoids FPC's default-code-page guess turning every Chinese label into
        mojibake. }
      L.LoadFromFile(FileName, TEncoding.UTF8);
    except
      on E: Exception do
        begin
          FReady := False;
          FError := E.Message;
          Exit;
        end;
    end;
    FHazards := nil;
    FFilter := '';
    for I := 0 to L.Count - 1 do
      begin
        if Trim(L[I]) = '' then
            Continue;
        P := SplitCsv_(L[I]);
        if Length(P) < 8 then
            Continue;
        { Skip the header row.  A UTF-8 BOM inside the first cell would hide the
          word "编号", so it is stripped character by character; casting the
          constant inline makes FPC warn about a possible data loss. }
        if (Trim(P[0]) = '编号') or ((Length(P[0]) > 2) and (P[0][1] = #$FEFF) and
          (Copy(P[0], 2, Length(P[0]) - 1) = '编号')) then
            Continue;
        if not ParseDate_(Trim(P[6]), D) then
            D := AuditDay_;
        if Length(P) > 8 then
            AddHazard_(P[0], P[1], P[2], P[3], P[4], P[5], D, ParseBool_(P[7]), P[8])
        else
            AddHazard_(P[0], P[1], P[2], P[3], P[4], P[5], D, ParseBool_(P[7]), '');
      end;
    FSourceName := ExtractFileName(FileName);
    FSourceDir := ExtractFilePath(ExpandFileName(FileName));
    BuildGroups_;
    BuildDisplay_;
    Recalc_;
    if Length(FHazards) = 0 then
      begin
        LoadDefault;
        Exit;
      end;
    FReady := True;
  finally
    L.Free;
  end;
end;

function THazardDesk.SameSig_(const A, B: Integer): Boolean;
begin
  Result := SameText(FHazards[A].Location, FHazards[B].Location) and
    SameText(FHazards[A].HType, FHazards[B].HType);
end;

{ Groups are built once per load: the signature never changes afterwards, only
  the display does. }
procedure THazardDesk.BuildGroups_;
var
  I, J, G: Integer;
begin
  SetLength(FGroupId, Length(FHazards));
  G := 0;
  for I := 0 to High(FHazards) do
    begin
      FGroupId[I] := -1;
      for J := 0 to I - 1 do
          if SameSig_(I, J) then
            begin
              FGroupId[I] := FGroupId[J];
              Break;
            end;
      if FGroupId[I] < 0 then
        begin
          FGroupId[I] := G;
          Inc(G);
        end;
    end;
end;

function THazardDesk.GroupSize_(const Index: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  if (Index < 0) or (Index > High(FGroupId)) then
      Exit;
  for I := 0 to High(FHazards) do
      if FGroupId[I] = FGroupId[Index] then
          Inc(Result);
end;

function THazardDesk.GroupText_(const Index: Integer): string;
var
  I: Integer;
begin
  Result := '';
  if (Index < 0) or (Index > High(FGroupId)) then
      Exit;
  for I := 0 to High(FHazards) do
      if FGroupId[I] = FGroupId[Index] then
        begin
          if Result <> '' then
              Result := Result + '、';
          Result := Result + FHazards[I].Id;
        end;
end;

function THazardDesk.Evidence_(const H: THazard): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(HAZARD_KEYWORDS) do
      if ContainsText(H.Text, HAZARD_KEYWORDS[I]) then
        begin
          if Result <> '' then
              Result := Result + '、';
          Result := Result + HAZARD_KEYWORDS[I];
        end;
  if Result = '' then
      Result := H.HType + '类描述';
end;

function THazardDesk.Advice_(const HType: string): string;
begin
  if HType = '电气' then
      Result := '立即断电挂牌，修复绝缘与柜门，复电前做漏电保护测试。'
  else if HType = '消防' then
      Result := '清理通道与灭火器周边，补齐器材并更新点检记录。'
  else if HType = '化学品' then
      Result := '隔离泄漏区，通风并佩戴防护，按危废流程处置，补齐 MSDS。'
  else if HType = '机械' then
      Result := '停机挂牌，恢复防护罩、光电与急停，试运行合格后复产。'
  else if HType = '高处' then
      Result := '设置临边护栏和安全带挂点，补办高处作业票，雨天停止作业。'
  else if HType = '有限空间' then
      Result := '先通风再检测，办理作业票，设监护人，备好救援三脚架。'
  else if HType = 'PPE' then
      Result := '补发合格防护用品，班前检查佩戴，纳入班组考核。'
  else
      Result := '现场隔离，明确责任人和整改期限，班后会跟踪。';
end;

function THazardDesk.Upgrade_(const H: THazard): string;
begin
  if (H.Level = '重大') or (Status_(H) = '逾期') then
      Result := '升级至 EHS 负责人和厂级安委会，24 小时内反馈临时控制措施。'
  else
      Result := '由责任部门按期限整改，班组周会跟踪，到期复查。';
end;

{ Truncate by UTF-8 character, not by byte.  Cutting a Chinese string at a byte
  offset produces an invalid sequence that renders as garbage in the grid, and the
  earlier byte-based version did exactly that: eleven bytes is only three and a
  half characters.  ASCII stays one byte per character, so the same loop serves
  both. }
function THazardDesk.ShortText_(const S: string; const MaxLen: Integer): string;
var
  P, Cut, N: Integer;
begin
  Cut := 0;
  N := 0;
  P := 1;
  while P <= Length(S) do
    begin
      if N = MaxLen then
        begin
          Cut := P - 1;
          Break;
        end;
      Inc(P);
      while (P <= Length(S)) and ((Ord(S[P]) and $C0) = $80) do
          Inc(P);
      Inc(N);
    end;
  if Cut > 0 then
      Result := Copy(S, 1, Cut) + '…'
  else
      Result := S;
end;

{ The filter splits the typed text on spaces and Chinese punctuation, then
  requires every token to appear somewhere in the row (AND, not OR): a user who
  types two words is narrowing, and OR would widen the list instead. }
function THazardDesk.Tokens_(const S: string): TStrArray;
var
  I, N: Integer;
  T: string;
begin
  Result := nil;
  N := 0;
  T := '';
  for I := 1 to Length(S) + 1 do
    begin
      if (I > Length(S)) or (S[I] = ' ') or (S[I] = #9) or (S[I] = #13) or
        (S[I] = #10) or (S[I] = ',') or (S[I] = '，') or (S[I] = '。') or
        (S[I] = ';') or (S[I] = '；') or (S[I] = '、') then
        begin
          if T <> '' then
            begin
              SetLength(Result, N + 1);
              Result[N] := T;
              Inc(N);
              T := '';
            end;
        end
      else
          T := T + S[I];
    end;
end;

function THazardDesk.MatchScore_(const H: THazard; const Tokens: TStrArray): Integer;
var
  I: Integer;
  Hay: string;
begin
  Result := 0;
  Hay := H.Id + ' ' + H.Location + ' ' + H.Text + ' ' + H.HType + ' ' +
    H.Level + ' ' + H.Owner + ' ' + Status_(H) + ' ' + H.Note;
  for I := 0 to High(Tokens) do
      if (Tokens[I] <> '') and ContainsText(Hay, Tokens[I]) then
          Inc(Result);
end;

procedure THazardDesk.BuildDisplay_;
var
  I, Score, N: Integer;
  Tokens: TStrArray;
  All: Boolean;
begin
  FDisplay := nil;
  if Trim(FFilter) = '' then
    begin
      SetLength(FDisplay, Length(FHazards));
      for I := 0 to High(FHazards) do
          FDisplay[I] := I;
      Exit;
    end;

  Tokens := Tokens_(FFilter);
  if Length(Tokens) = 0 then
    begin
      SetLength(Tokens, 1);
      Tokens[0] := Trim(FFilter);
    end;
  N := 0;
  for I := 0 to High(FHazards) do
    begin
      Score := MatchScore_(FHazards[I], Tokens);
      All := Score = Length(Tokens);
      if All then
        begin
          SetLength(FDisplay, N + 1);
          FDisplay[N] := I;
          Inc(N);
        end;
    end;
end;

procedure THazardDesk.Recalc_;
var
  I, J, K: Integer;
  H: THazard;
  Seen: TIntArray;
  IsNew: Boolean;
begin
  FMajor := 0;
  FOverdue := 0;
  FClosed := 0;
  FRepeatOpen := 0;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      H := FHazards[J];
      if H.Level = '重大' then Inc(FMajor);
      if Status_(H) = '逾期' then Inc(FOverdue);
      if Status_(H) = '已闭环' then Inc(FClosed);
      if (Status_(H) <> '已闭环') and (GroupSize_(J) > 1) then Inc(FRepeatOpen);
    end;

  FGroups := 0;
  Seen := nil;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      if GroupSize_(J) <= 1 then Continue;
      IsNew := True;
      for K := 0 to High(Seen) do
          if Seen[K] = FGroupId[J] then
            begin
              IsNew := False;
              Break;
            end;
      if IsNew then
        begin
          SetLength(Seen, Length(Seen) + 1);
          Seen[High(Seen)] := FGroupId[J];
          Inc(FGroups);
        end;
    end;

  FDrift := 0;
  for I := 0 to High(FHazards) do
      if TypeDrift_(FHazards[I]) or LevelDrift_(FHazards[I]) then
          Inc(FDrift);
end;

procedure THazardDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

procedure THazardDesk.Run_;
begin
  BuildGroups_;
  BuildDisplay_;
  Recalc_;
end;

function THazardDesk.KpiCount: Integer;
begin
  Result := 5;
end;

function THazardDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '隐患总数';
        Result.Value := IntToStr(Length(FDisplay)) + ' 条';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '重大隐患';
        Result.Value := IntToStr(FMajor) + ' 条';
        Result.Detail := '1 天内必须控制';
      end;
    2:
      begin
        Result.Caption := '逾期未闭环';
        Result.Value := IntToStr(FOverdue) + ' 条';
        Result.Detail := '已超整改期限';
      end;
    3:
      begin
        Result.Caption := '重复上报组';
        Result.Value := IntToStr(FGroups) + ' 组';
        Result.Detail := '同位置同类型';
      end;
    4:
      begin
        Result.Caption := '已闭环率';
        if Length(FDisplay) = 0 then
            Result.Value := '0%'
        else
            Result.Value := FloatToStr(Round(FClosed / Length(FDisplay) * 100)) + '%';
        Result.Detail := IntToStr(FClosed) + ' 条已闭环';
      end;
  end;
end;

function THazardDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

{ Column widths are relative weights: the form measures the real content and
  then shares the surplus, so these numbers only express priority.  "隐患摘要"
  gets the most weight because it is the only free text. }
function THazardDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    0: begin Result.Title := '编号'; Result.Width := 0.72; end;
    1: begin Result.Title := '位置'; Result.Width := 1.05; end;
    2: begin Result.Title := '类型'; Result.Width := 0.92; end;
    3: begin Result.Title := '等级'; Result.Width := 0.60; end;
    4: begin Result.Title := '责任部门'; Result.Width := 0.88; end;
    5: begin Result.Title := '时限'; Result.Width := 1.08; end;
    6: begin Result.Title := '状态'; Result.Width := 0.70; end;
    7: begin Result.Title := '隐患摘要'; Result.Width := 2.55; end;
  end;
end;

function THazardDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function THazardDesk.Cell(const Row, Col: Integer): string;
var
  H: THazard;
begin
  Result := '';
  if not RowOk_(Row) then
      Exit;
  H := HazardAt_(Row);
  case Col of
    0: Result := H.Id;
    1: Result := H.Location;
    2: Result := H.HType;
    3: Result := H.Level;
    4: Result := H.Owner;
    5: Result := IntToStr(DeadlineDays_(H.Level)) + '天/' + FmtDate_(DueDate_(H));
    6: Result := Status_(H);
    7: Result := ShortText_(H.Text, 11);
  end;
end;

function THazardDesk.IdOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).Id else Result := '';
end;

function THazardDesk.LocationOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).Location else Result := '';
end;

function THazardDesk.TypeOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).HType else Result := '';
end;

function THazardDesk.LevelOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).Level else Result := '';
end;

function THazardDesk.OwnerOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).Owner else Result := '';
end;

function THazardDesk.DeadlineOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then
      Result := IntToStr(DeadlineDays_(HazardAt_(Row).Level)) + '天/' +
        FmtDate_(DueDate_(HazardAt_(Row)))
  else
      Result := '';
end;

function THazardDesk.StatusOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := Status_(HazardAt_(Row)) else Result := '';
end;

function THazardDesk.SummaryOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := HazardAt_(Row).Text else Result := '';
end;

function THazardDesk.OverdueDaysOfRow_(const Row: Integer): Integer;
begin
  if RowOk_(Row) then Result := OverdueDays_(HazardAt_(Row)) else Result := 0;
end;

function THazardDesk.RepeatOfRow_(const Row: Integer): Integer;
begin
  if RowOk_(Row) then Result := GroupSize_(FDisplay[Row]) else Result := 0;
end;

function THazardDesk.RepeatTextOfRow_(const Row: Integer): string;
begin
  if RowOk_(Row) then Result := GroupText_(FDisplay[Row]) else Result := '';
end;

{ One line the status bar can show: what a shift supervisor must act on. }
function THazardDesk.RiskOfRow_(const Row: Integer): string;
var
  H: THazard;
begin
  Result := '无';
  if not RowOk_(Row) then
      Exit;
  H := HazardAt_(Row);
  if Status_(H) = '已闭环' then
      Result := '已闭环'
  else if Status_(H) = '逾期' then
      Result := '逾期 ' + IntToStr(OverdueDays_(H)) + ' 天'
  else if H.Level = '重大' then
      Result := '重大待整改'
  else
      Result := '整改中';
end;

{ True when the keyword classifier disagrees with the curated grade: the desk
  keeps the curated one but the reviewer should look once. }
function THazardDesk.NeedsReviewOfRow_(const Row: Integer): Boolean;
var
  H: THazard;
begin
  Result := False;
  if not RowOk_(Row) then
      Exit;
  H := HazardAt_(Row);
  Result := TypeDrift_(H) or LevelDrift_(H);
end;

function THazardDesk.TypeItemOfRow_(const Row: Integer): Integer;
begin
  if RowOk_(Row) then Result := TypeIndex_(HazardAt_(Row).HType) else Result := -1;
end;

function THazardDesk.RowOfId_(const Id: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FDisplay) do
      if SameText(FHazards[FDisplay[I]].Id, Id) then
        begin
          Result := I;
          Exit;
        end;
end;

function THazardDesk.Detail(const Row: Integer): string;
var
  L: TStringList;
  H: THazard;
  S: string;
  Late: Integer;
begin
  Result := '';
  if not RowOk_(Row) then
      Exit;
  H := HazardAt_(Row);
  L := TStringList.Create;
  try
    L.Add('【隐患】' + H.Id + ' · ' + H.Location);
    L.Add('等级：' + H.Level + ' · 类型：' + H.HType + ' · 状态：' + Status_(H));
    L.Add('上报：' + FmtDate_(H.ReportDay) + ' · 部门：' + H.Owner);
    L.Add('描述：' + H.Text);
    L.Add('');
    L.Add('【判定依据】');
    L.Add('命中关键词：' + Evidence_(H));
    if H.Level = '重大' then
        L.Add('分级理由：存在泄漏、触电、坠落、中毒、困人或防护失效等直接伤害风险，按重大处理。')
    else if H.Level = '较大' then
        L.Add('分级理由：防护缺失、通道堵塞或许可失效，可能在短期内升级为重大风险。')
    else
        L.Add('分级理由：一般不符合项，未发现立即伤害风险，按常规期限整改。');
    if TypeDrift_(H) or LevelDrift_(H) then
        L.Add('分级复核：关键词倾向「' + LevelOf_(H.Text) + ' / ' +
          ClassifyType_(H.Text) + '」，现场定为「' + H.Level + ' / ' + H.HType +
          '」；以现场为准，建议 EHS 复核一次。');
    L.Add('');
    L.Add('【责任与时限】');
    L.Add('责任部门：' + H.Owner);
    L.Add('整改期限：' + IntToStr(DeadlineDays_(H.Level)) + ' 天 · 截止 ' +
      FmtDate_(DueDate_(H)));
    if Status_(H) = '逾期' then
      begin
        Late := OverdueDays_(H);
        L.Add('当前状态：已逾期 ' + IntToStr(Late) + ' 天未闭环（审计日 ' +
          FormatDateTime('yyyy-mm-dd', AuditDay_) + '）');
      end
    else if Status_(H) = '已闭环' then
        L.Add('当前状态：已闭环，保留复查记录')
    else
        L.Add('当前状态：整改中，尚未到期');
    L.Add('');
    L.Add('【重复上报】');
    if RepeatOfRow_(Row) > 1 then
      begin
        S := RepeatTextOfRow_(Row);
        L.Add('同位置同类型共 ' + IntToStr(RepeatOfRow_(Row)) + ' 条：' + S +
          '；建议合并为一个整改项，避免重复派单。');
      end
    else
        L.Add('未发现同位置同类型重复上报。');
    L.Add('');
    L.Add('【整改建议】');
    L.Add('1. ' + Advice_(H.HType));
    L.Add('2. 现场设置警戒或停机挂牌，整改前禁止恢复作业。');
    L.Add('3. 整改后由 ' + H.Owner + ' 复查并上传照片，EHS 抽查。');
    L.Add('');
    L.Add('【升级建议】');
    L.Add(Upgrade_(H));
    L.Add('');
    L.Add('【备注】');
    if Trim(H.Note) = '' then
        L.Add('无')
    else
        L.Add(H.Note);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function THazardDesk.BarCount: Integer;
begin
  Result := TYPE_COUNT;
end;

function THazardDesk.Bar(const Index: Integer): TDeskBarItem;
var
  I, J, Count_, Max_: Integer;
  H: THazard;
begin
  Result.Label_ := '';
  Result.Value := 0;
  Result.MaxValue := 1;
  if (Index < 0) or (Index >= TYPE_COUNT) then
      Exit;
  Result.Label_ := HAZARD_TYPES[Index];
  Result.Value := 0;
  for I := 0 to High(FDisplay) do
    begin
      H := FHazards[FDisplay[I]];
      if SameText(H.HType, HAZARD_TYPES[Index]) then
          Inc(Result.Value);
    end;
  { Scale every bar against the largest type count in the current view so the
    eight bars stay comparable while filtering. }
  Max_ := 0;
  for I := 0 to TYPE_COUNT - 1 do
    begin
      Count_ := 0;
      for J := 0 to High(FDisplay) do
          if SameText(FHazards[FDisplay[J]].HType, HAZARD_TYPES[I]) then
              Inc(Count_);
      if Count_ > Max_ then
          Max_ := Count_;
    end;
  if Max_ < 1 then
      Max_ := 1;
  Result.MaxValue := Max_;
end;

function THazardDesk.EscapeCsv_(const S: string): string;
begin
  Result := S;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function THazardDesk.SplitCsv_(const Line_: string): TStrArray;
var
  I, N: Integer;
  C: Char;
  Field_: string;
  InQuotes: Boolean;
begin
  Result := nil;
  N := 0;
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
          SetLength(Result, N + 1);
          Result[N] := Field_;
          Inc(N);
          Field_ := '';
        end
      else
          Field_ := Field_ + C;
      Inc(I);
    end;
  SetLength(Result, N + 1);
  Result[N] := Field_;
end;

function THazardDesk.ParseBool_(const S: string): Boolean;
var
  T: string;
begin
  T := Trim(S);
  Result := SameText(T, '1') or SameText(T, 'true') or SameText(T, 'yes') or
    SameText(T, 'y') or SameText(T, '是') or SameText(T, '已闭环') or
    SameText(T, '闭环');
end;

function THazardDesk.ParseDate_(const S: string; out D: TDateTime): Boolean;
var
  P1, P2: Integer;
  Y, M, DD: Integer;
begin
  Result := False;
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

function THazardDesk.SaveUtf8Lines_(const FileName: string; L: TStringList): Boolean;
begin
  Result := False;
  try
    L.SaveToFile(FileName, TEncoding.UTF8);
    Result := True;
  except
    on E: Exception do
        FError := E.Message;
  end;
end;

function THazardDesk.ExportCsv(const FileName: string; out Message_: string): Boolean;
var
  L: TStringList;
  I, J: Integer;
  Line_: string;
begin
  Result := False;
  Message_ := '';
  L := TStringList.Create;
  try
    Line_ := '';
    for J := 0 to ColumnCount - 1 do
      begin
        if J > 0 then Line_ := Line_ + ',';
        Line_ := Line_ + EscapeCsv_(Column(J).Title);
      end;
    L.Add(Line_);
    for I := 0 to RowCount - 1 do
      begin
        Line_ := '';
        for J := 0 to ColumnCount - 1 do
          begin
            if J > 0 then Line_ := Line_ + ',';
            Line_ := Line_ + EscapeCsv_(Cell(I, J));
          end;
        L.Add(Line_);
      end;
    if SaveUtf8Lines_(FileName, L) then
      begin
        Message_ := '已写入 ' + IntToStr(RowCount) + ' 行 × ' +
          IntToStr(ColumnCount) + ' 列';
        Result := True;
      end
    else
        Message_ := FError;
  finally
    L.Free;
  end;
end;

end.
