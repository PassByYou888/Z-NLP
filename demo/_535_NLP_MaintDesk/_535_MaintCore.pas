{
  Demo 535 - maintenance work-order triage desk, core.

  A plant files hundreds of free-text repair tickets.  The same failure arrives
  written by different shifts, the spare part hides inside the prose, and the next
  breakdown starts from zero.  This unit turns the tickets into an asset / symptom /
  cause / part record with transparent rules and no model:

    * fault family from the first clause of the stated cause, so 液压油污染，冷却器
      效率低 is hydraulic contamination and not a cooling fault;
    * repeat groups by asset + fault family, so three cooling failures on one
      compressor become one review item while two different faults on the same
      machine stay apart;
    * nearest historical tickets by character-bigram Jaccard over symptom + cause,
      with a bonus for the same asset and an exact cause match;
    * a technician card: symptom, cause, action, part, neighbours and shift advice.

  Synthetic data only.  Deterministic and auditable by construction: no training,
  no hidden weights, every number traceable to a rule below.
}

unit _535_MaintCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, StrUtils;

type
  TMaintRec = record
    Id: string;
    Asset: string;
    Line_: string;
    Symptom: string;
    Cause: string;
    Action: string;
    Part: string;
    Downtime: Double;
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

  TMaintDesk = class
  private
    FRecs: array of TMaintRec;
    FDisplay: array of Integer;
    FFilter: string;
    FReady: Boolean;
    FError: string;
    FSrcName: string;
    FSrcDir: string;
    FDowntime: Double;
    FCovered: Integer;
    FRepeatGroups: Integer;

    procedure AddRec_(const Id, Asset, Line_, Symptom, Cause, Action, Part: string;
      const Downtime: Double);
    procedure BuildGroups_;
    procedure BuildDisplay_;
    function SameSig_(A, B: Integer): Boolean;
    function FirstClause_(const S: string): string;
    function FamilyOf_(const Cause_: string): string;
    function Norm_(const S: string): string;
    function Bigrams_(const S: string): TStringList;
    function Similarity_(A, B: Integer): Double;
    function MatchScore_(const R: TMaintRec; Tokens: TStringList): Integer;
    function Fmt_(const V: Double): string;
    function EscapeCsv_(const S: string): string;
    function SplitCsv_(const Line_: string): TStringList;
    function ParseFloat_(const S: string): Double;
    procedure Recalc_;
    function GroupText_(const Row: Integer): string;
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

    { Row accessors the form's checks read instead of parsing cell text. }
    function RowOfId_(const Id: string): Integer;
    function AssetOfRow_(const Row: Integer): string;
    function FamilyOfRow_(const Row: Integer): string;
    function GroupOfRow_(const Row: Integer): string;
    function GroupSizeOfRow_(const Row: Integer): Integer;
    function DowntimeOfRow_(const Row: Integer): Double;
    function PartOfRow_(const Row: Integer): string;

    property Count_: Integer read GetCount_;
    property RepeatGroupCount_: Integer read FRepeatGroups;
    property Downtime_: Double read FDowntime;
    property Covered_: Integer read FCovered;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSrcName;
    property SourceDir_: string read FSrcDir;
  end;

var
  GStage: string = 'boot';

implementation

{ ASCII-only upper case.  AnsiUpperCase would push the UTF-8 bytes through the
  ANSI code page and can corrupt Chinese text that is only being compared. }
function UpAscii_(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'a') and (Result[I] <= 'z') then
        Result[I] := Char(Ord(Result[I]) - 32);
end;

{ Case-insensitive substring test that only folds ASCII, so 'MT-2615' matches
  whatever case the operator typed and the Chinese bytes are compared verbatim. }
function HasNoCase_(const Hay, Needle: string): Boolean;
begin
  if Needle = '' then
      Result := False
  else
      Result := Pos(UpAscii_(Needle), UpAscii_(Hay)) > 0;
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

{ Copy whole UTF-8 characters, never a byte prefix, so a truncated label cannot
  end in half a glyph. }
function U8Chars_(const S: string; const First, CountChars: Integer): string;
var
  P, I, N: Integer;
begin
  Result := '';
  P := 1;
  I := 1;
  while (P <= Length(S)) and (I < First) do
    begin
      Inc(P, U8Len_(S, P));
      Inc(I);
    end;
  N := 0;
  while (P <= Length(S)) and (N < CountChars) do
    begin
      Result := Result + Copy(S, P, U8Len_(S, P));
      Inc(P, U8Len_(S, P));
      Inc(N);
    end;
end;

constructor TMaintDesk.Create;
begin
  inherited Create;
  FReady := False;
end;

function TMaintDesk.Title: string;
begin
  Result := '设备维修工单归因台';
end;

function TMaintDesk.Headline: string;
begin
  Result := '把自由文本故障描述转成设备、现象、根因和备件；重复故障先合并，再排处理顺序。';
end;

function TMaintDesk.InfoText: string;
begin
  Result := '适用场景：制造、能源、物业、数据中心的维修班组。' + sLineBreak +
    '输入设备、工单号、现象或备件，桌面只保留相关工单，并给出相似历史与建议备件。';
end;

function TMaintDesk.InputSample: string;
begin
  Result := '空压机 高温';
end;

function TMaintDesk.FileFilter: string;
begin
  Result := 'Maint CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

procedure TMaintDesk.AddRec_(const Id, Asset, Line_, Symptom, Cause, Action,
  Part: string; const Downtime: Double);
var
  N: Integer;
begin
  N := Length(FRecs);
  SetLength(FRecs, N + 1);
  FRecs[N].Id := Id;
  FRecs[N].Asset := Asset;
  FRecs[N].Line_ := Line_;
  FRecs[N].Symptom := Symptom;
  FRecs[N].Cause := Cause;
  FRecs[N].Action := Action;
  FRecs[N].Part := Part;
  FRecs[N].Downtime := Downtime;
  FRecs[N].GroupNo := 0;
  FRecs[N].GroupSize := 1;
end;

procedure TMaintDesk.LoadDefault;
begin
  GStage := 'load.default';
  FRecs := nil;
  FFilter := '';
  FReady := False;
  FError := '';

  { Sixteen assets over four production lines, eight equipment families.  The
    tickets were written by different shifts on purpose: the same fault reads
    differently every time, which is what the grouping and the similarity search
    have to survive. }
  AddRec_('MT-2601', '空压机 A-01', '一号线', '排气温度高，加载后 8 分钟跳停',
    '冷却器翅片积灰，散热能力下降', '吹扫冷却器并更换冷却风扇皮带', '冷却风扇皮带', 4.5);
  AddRec_('MT-2602', '空压机 A-01', '一号线', '高温报警，油温也跟着上升',
    '冷却器堵塞，油路散热不足', '清洗冷却器，检查油冷却器旁通阀', '冷却器清洗剂', 3.2);
  AddRec_('MT-2603', '空压机 A-02', '一号线', '排气温度高，频繁加卸载',
    '冷却器堵塞，环境温度偏高', '清洗冷却器，调整机房通风', '冷却器清洗剂', 5.0);
  AddRec_('MT-2604', '空压机 A-02', '一号线', '高温跳机，复位后一小时再报',
    '冷却器堵塞未彻底清理', '拆洗冷却器，检查温控阀', '温控阀', 6.5);

  AddRec_('MT-2605', '注塑机 D-03', '二号线', '液压压力波动，产品出现短射',
    '液压油污染，滤芯旁通', '更换液压油和滤芯，清洗油箱', '液压油滤芯', 5.5);
  AddRec_('MT-2606', '注塑机 D-03', '二号线', '压力不稳，保压阶段掉压',
    '液压油污染，比例阀卡滞', '更换滤芯，清洗比例阀', '比例阀', 7.0);
  AddRec_('MT-2607', '注塑机 D-04', '二号线', '射胶压力低，产品重量波动',
    '液压泵磨损，内泄增大', '检测泵流量，安排泵组更换', '液压泵', 9.0);
  AddRec_('MT-2608', '注塑机 D-04', '二号线', '压力波动，油温偏高',
    '液压油污染，冷却器效率低', '换油、换滤芯，清洗油冷却器', '液压油滤芯', 6.0);

  AddRec_('MT-2609', '数控机床 C-07', '三号线', '主轴异响，转速越高越明显',
    '主轴轴承磨损，润滑不足', '更换主轴轴承，恢复油气润滑', '主轴轴承', 8.0);
  AddRec_('MT-2610', '数控机床 C-07', '三号线', '主轴振动，加工面有振纹',
    '主轴轴承磨损，预紧力不足', '更换轴承，按工艺重新预紧', '主轴轴承', 7.5);
  AddRec_('MT-2611', '数控机床 C-08', '三号线', '主轴发热，停机后手转有阻力',
    '轴承润滑失效，油脂干涸', '清洗轴承腔，补注高温润滑脂', '高温润滑脂', 4.0);
  AddRec_('MT-2612', '数控机床 C-08', '三号线', '主轴噪声大，换刀后仍存在',
    '主轴轴承磨损，刀柄锥面磨损', '更换轴承，修磨刀柄锥面', '主轴轴承', 10.0);

  AddRec_('MT-2613', '包装机 P-11', '四号线', '封口不牢，袋口有虚封',
    '加热棒老化，温度不均匀', '更换加热棒，校准温控', '加热棒', 2.5);
  AddRec_('MT-2614', '包装机 P-11', '四号线', '封口强度低，低速时偶发',
    '加热棒老化，压力弹簧疲劳', '更换加热棒和压簧', '加热棒', 3.0);
  AddRec_('MT-2615', '包装机 P-12', '四号线', '封口处皱褶，废品率上升',
    '封口刀磨损，导向轮偏移', '更换封口刀，校正导向轮', '封口刀', 3.5);
  AddRec_('MT-2616', '包装机 P-12', '四号线', '封口不牢，温控显示正常',
    '加热棒老化，热电偶漂移', '更换加热棒和热电偶', '热电偶', 4.0);

  AddRec_('MT-2617', '离心风机 F-05', '一号线', '振动超标，水平方向最明显',
    '联轴器不对中，地脚螺栓松动', '重新对中，紧固地脚', '联轴器弹性块', 6.0);
  AddRec_('MT-2618', '离心风机 F-05', '一号线', '轴承温度高，振动值爬升',
    '联轴器不对中，轴承磨损', '对中并更换轴承', '风机轴承', 8.5);
  AddRec_('MT-2619', '离心风机 F-06', '一号线', '启动后振动大，电流偏高',
    '叶轮积灰不平衡', '清灰并做动平衡', '配重块', 5.0);

  AddRec_('MT-2620', '循环水泵 W-02', '二号线', '泵体滴漏，地面积水',
    '机械密封磨损，密封面干摩擦', '更换机械密封，检查泵轴', '机械密封', 3.0);
  AddRec_('MT-2621', '循环水泵 W-02', '二号线', '漏水加重，启动时喷水',
    '机械密封磨损，泵盖垫片失效', '更换机械密封和泵盖垫片', '机械密封', 4.5);
  AddRec_('MT-2622', '循环水泵 W-03', '二号线', '流量下降，出口压力低',
    '叶轮磨损，口环间隙过大', '更换叶轮，调整口环间隙', '叶轮', 6.5);

  AddRec_('MT-2623', '变频器 V-09', '三号线', '过流跳闸，复位后可运行',
    '电机绝缘下降，电缆接头过热', '测绝缘，紧固并更换接头', '电缆接头', 2.0);
  AddRec_('MT-2624', '变频器 V-09', '三号线', '频繁过流，负载不高',
    '电机绝缘下降，参数与电机不匹配', '复测绝缘，重做电机辨识', '绝缘胶带', 4.0);
  AddRec_('MT-2625', '变频器 V-10', '三号线', '直流母线过压，减速时报警',
    '制动电阻开路，减速时间过短', '更换制动电阻，延长减速时间', '制动电阻', 3.5);

  AddRec_('MT-2626', '输送线 L-14', '四号线', '皮带跑偏，边缘磨损',
    '托辊偏移，张紧装置松动', '校正托辊，调整张紧', '托辊', 2.0);
  AddRec_('MT-2627', '输送线 L-14', '四号线', '皮带跑偏，负载后更明显',
    '托辊偏移，滚筒表面粘料', '校正托辊，清理滚筒', '托辊', 2.5);
  AddRec_('MT-2628', '输送线 L-15', '四号线', '皮带打滑，速度不稳',
    '张紧不足，皮带表面油污', '张紧皮带，清洗滚筒', '皮带清洗剂', 3.0);

  AddRec_('MT-2629', '空压机 A-01', '一号线', '高温报警，冷却风扇声音异常',
    '冷却风扇皮带打滑，冷却器积灰', '更换皮带，吹扫冷却器', '冷却风扇皮带', 3.8);
  AddRec_('MT-2630', '注塑机 D-03', '二号线', '压力波动，滤芯压差报警',
    '液压油污染，滤芯堵塞', '更换滤芯，取样测油品', '液压油滤芯', 5.0);

  FSrcName := '内置 30 条合成工单';
  FSrcDir := ExtractFileDir(ParamStr(0));
  FReady := True;
  Run_;
end;

procedure TMaintDesk.LoadFile(const FileName: string);
var
  L, P: TStringList;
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
          if P.Count < 8 then
              Continue;
          if Trim(P[0]) = '工单号' then
              Continue;
          AddRec_(Trim(P[0]), Trim(P[1]), Trim(P[2]), Trim(P[3]), Trim(P[4]),
            Trim(P[5]), Trim(P[6]), ParseFloat_(P[7]));
        finally
          P.Free;
        end;
      end;
    if Length(FRecs) = 0 then
      begin
        FError := 'CSV 中没有可识别的工单（需要 8 列：工单号,设备,产线,现象,根因,动作,备件,停机小时）';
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

{ The first clause of a cause is the primary fault.  Judging the whole sentence lets
  a secondary remark decide the family: 液压油污染，冷却器效率低 would be filed as a
  cooling fault because 冷却 appears later in the text. }
function TMaintDesk.FirstClause_(const S: string): string;
var
  P: Integer;
begin
  Result := S;
  P := Pos('，', Result);
  if P > 0 then
      Result := Copy(Result, 1, P - 1);
end;

function TMaintDesk.FamilyOf_(const Cause_: string): string;
var
  C: string;
begin
  C := FirstClause_(Cause_);
  if HasNoCase_(C, '冷却') then
      Result := '冷却散热'
  else if HasNoCase_(C, '液压油') or HasNoCase_(C, '滤芯') then
      Result := '液压污染'
  else if HasNoCase_(C, '主轴轴承') or HasNoCase_(C, '轴承润滑') then
      Result := '主轴轴承'
  else if HasNoCase_(C, '加热棒') or HasNoCase_(C, '热电偶') then
      Result := '封口加热'
  else if HasNoCase_(C, '封口刀') or HasNoCase_(C, '导向轮') then
      Result := '封口机构'
  else if HasNoCase_(C, '联轴器') or HasNoCase_(C, '地脚') then
      Result := '对中松动'
  else if HasNoCase_(C, '叶轮') then
      Result := '叶轮失衡'
  else if HasNoCase_(C, '机械密封') or HasNoCase_(C, '垫片') then
      Result := '密封泄漏'
  else if HasNoCase_(C, '绝缘') then
      Result := '电机绝缘'
  else if HasNoCase_(C, '制动电阻') then
      Result := '制动回路'
  else if HasNoCase_(C, '托辊') or HasNoCase_(C, '张紧') then
      Result := '皮带跑偏'
  else
      Result := C;
end;

function TMaintDesk.SameSig_(A, B: Integer): Boolean;
begin
  Result := (FRecs[A].Asset = FRecs[B].Asset) and
    (FamilyOf_(FRecs[A].Cause) = FamilyOf_(FRecs[B].Cause));
end;

{ One group per asset + family, numbered in ticket order so the ids are stable
  between runs and between the grid and the CSV. }
procedure TMaintDesk.BuildGroups_;
var
  I, J, Size, Group: Integer;
begin
  SetLength(FDisplay, 0);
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

{ Latin letters, digits and CJK ideographs only, lower-cased.  Punctuation is
  dropped so two shifts' wording of the same fault lands on the same bigrams. }
function TMaintDesk.Norm_(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do
    begin
      C := S[I];
      if ((C >= 'a') and (C <= 'z')) or ((C >= 'A') and (C <= 'Z')) or
        ((C >= '0') and (C <= '9')) then
          Result := Result + LowerCase(C)
      else if Ord(C) >= $80 then
          Result := Result + C;
    end;
end;

function TMaintDesk.Bigrams_(const S: string): TStringList;
var
  T: string;
  P, N, K: Integer;
  Chars: array of string;
begin
  Result := TStringList.Create;
  Result.CaseSensitive := True;
  T := Norm_(S);
  SetLength(Chars, 0);
  P := 1;
  while P <= Length(T) do
    begin
      N := U8Len_(T, P);
      SetLength(Chars, Length(Chars) + 1);
      Chars[High(Chars)] := Copy(T, P, N);
      Inc(P, N);
    end;
  for K := 0 to High(Chars) - 1 do
      Result.Add(Chars[K] + Chars[K + 1]);
  if Result.Count = 0 then
      Result.Add(T);
end;

{ Jaccard over character bigrams of symptom + cause, plus 0.25 for the same asset
  and 0.25 for an identical cause, clamped to 1.0.  Deliberately simple: a
  technician can retrace it by hand, which is the point of an audit desk. }
function TMaintDesk.Similarity_(A, B: Integer): Double;
var
  GA, GB: TStringList;
  I, Hit, Union_: Integer;
begin
  GA := Bigrams_(FRecs[A].Symptom + FRecs[A].Cause);
  GB := Bigrams_(FRecs[B].Symptom + FRecs[B].Cause);
  try
    Hit := 0;
    Union_ := GA.Count + GB.Count;
    for I := 0 to GA.Count - 1 do
      if GB.IndexOf(GA[I]) >= 0 then
        begin
          Inc(Hit);
          Dec(Union_);
        end;
    if Union_ <= 0 then
        Result := 0
    else
        Result := Hit / Union_;
  finally
    GA.Free;
    GB.Free;
  end;
  if FRecs[A].Asset = FRecs[B].Asset then
      Result := Result + 0.25;
  if FRecs[A].Cause = FRecs[B].Cause then
      Result := Result + 0.25;
  if Result > 1.0 then
      Result := 1.0;
end;

{ Split the query on spaces and Chinese punctuation; a ticket matches when it
  contains at least one token, which is what makes "空压机 高温" useful: every
  compressor ticket scores, and the high-temperature ones score twice. }
function TMaintDesk.MatchScore_(const R: TMaintRec; Tokens: TStringList): Integer;
var
  I: Integer;
  Hay: string;
begin
  Result := 0;
  Hay := R.Id + ' ' + R.Asset + ' ' + R.Line_ + ' ' + R.Symptom + ' ' +
    R.Cause + ' ' + R.Part;
  for I := 0 to Tokens.Count - 1 do
    if HasNoCase_(Hay, Tokens[I]) then
        Inc(Result);
end;

procedure TMaintDesk.BuildDisplay_;
var
  I, Score: Integer;
  Tokens: TStringList;
  T: string;
  P: Integer;
begin
  FDisplay := nil;
  if Trim(FFilter) = '' then
    begin
      SetLength(FDisplay, Length(FRecs));
      for I := 0 to High(FRecs) do
          FDisplay[I] := I;
      Exit;
    end;
  Tokens := TStringList.Create;
  try
    T := '';
    for P := 1 to Length(FFilter) + 1 do
      begin
        if (P > Length(FFilter)) or (FFilter[P] = ' ') or (FFilter[P] = #9) or
          (FFilter[P] = ',') or (FFilter[P] = '，') or (FFilter[P] = '。') or
          (FFilter[P] = ';') or (FFilter[P] = '；') or (FFilter[P] = '、') then
          begin
            if Trim(T) <> '' then
                Tokens.Add(Trim(T));
            T := '';
          end
        else
            T := T + FFilter[P];
      end;
    for I := 0 to High(FRecs) do
      begin
        Score := MatchScore_(FRecs[I], Tokens);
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

{ Metrics are recomputed inside the current filter scope, so the strip never
  disagrees with the rows on screen. }
procedure TMaintDesk.Recalc_;
var
  I, J, G, K: Integer;
  Groups: array of Integer;
  Found: Boolean;
begin
  FDowntime := 0;
  FCovered := 0;
  FRepeatGroups := 0;
  SetLength(Groups, 0);
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      FDowntime := FDowntime + FRecs[J].Downtime;
      if Trim(FRecs[J].Part) <> '' then
          Inc(FCovered);
      G := FRecs[J].GroupNo;
      if (G > 0) and (FRecs[J].GroupSize > 1) then
        begin
          Found := False;
          for K := 0 to High(Groups) do
            if Groups[K] = G then
              begin
                Found := True;
                Break;
              end;
          if not Found then
            begin
              SetLength(Groups, Length(Groups) + 1);
              Groups[High(Groups)] := G;
            end;
        end;
    end;
  FRepeatGroups := Length(Groups);
  FReady := True;
end;

procedure TMaintDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

procedure TMaintDesk.Run_;
begin
  BuildGroups_;
  BuildDisplay_;
  Recalc_;
end;

function TMaintDesk.Fmt_(const V: Double): string;
begin
  Result := FormatFloat('0.0', V);
end;

function TMaintDesk.GetCount_: Integer;
begin
  Result := Length(FRecs);
end;

function TMaintDesk.KpiCount: Integer;
begin
  Result := 4;
end;

function TMaintDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '样本工单';
        Result.Value := IntToStr(RowCount) + ' 条';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '重复故障组';
        Result.Value := IntToStr(FRepeatGroups) + ' 组';
        Result.Detail := '同设备同根因可合并复盘';
      end;
    2:
      begin
        Result.Caption := '停机合计';
        Result.Value := Fmt_(FDowntime) + ' h';
        Result.Detail := '按 800 元/h 约 ' + Fmt_(FDowntime * 800 / 10000) + ' 万元';
      end;
    else
      begin
        Result.Caption := '备件可定位';
        Result.Value := IntToStr(FCovered) + ' / ' + IntToStr(RowCount);
        Result.Detail := '有明确根因的工单优先备件';
      end;
  end;
end;

function TMaintDesk.ColumnCount: Integer;
begin
  Result := 7;
end;

function TMaintDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    { Weights only share the surplus; every column first gets the width its own
      contents need, because a cut cause hides the diagnosis. }
    0: begin Result.Title := '工单号'; Result.Width := 1.20; end;
    1: begin Result.Title := '设备'; Result.Width := 1.60; end;
    2: begin Result.Title := '现象'; Result.Width := 2.00; end;
    3: begin Result.Title := '根因'; Result.Width := 2.00; end;
    4: begin Result.Title := '停机h'; Result.Width := 0.70; end;
    5: begin Result.Title := '重复组'; Result.Width := 0.90; end;
    6: begin Result.Title := '建议备件'; Result.Width := 1.40; end;
  end;
end;

function TMaintDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function TMaintDesk.GroupText_(const Row: Integer): string;
var
  J: Integer;
begin
  Result := '—';
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Exit;
  J := FDisplay[Row];
  if FRecs[J].GroupNo > 0 then
      Result := 'G' + IntToStr(FRecs[J].GroupNo) + ' ×' + IntToStr(FRecs[J].GroupSize);
end;

function TMaintDesk.Cell(const Row, Col: Integer): string;
var
  R: TMaintRec;
begin
  Result := '';
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Exit;
  R := FRecs[FDisplay[Row]];
  case Col of
    0: Result := R.Id;
    1: Result := R.Asset;
    { A symptom runs to thirty characters; the grid keeps the first twenty and
      the memo always carries the full sentence. }
    2: Result := U8Chars_(R.Symptom, 1, 20);
    3: Result := R.Cause;
    4: Result := Fmt_(R.Downtime);
    5: Result := GroupText_(Row);
    6: Result := R.Part;
  end;
end;

function TMaintDesk.Detail(const Row: Integer): string;
var
  L: TStringList;
  I, J, Best1, Best2, Best3: Integer;
  S1, S2, S3, Tmp: Double;
  R: TMaintRec;

  procedure Consider_(const Cand: Integer; const Score: Double);
  begin
    if Score < 0.20 then
        Exit;
    if Score > S1 then
      begin
        S3 := S2; Best3 := Best2;
        S2 := S1; Best2 := Best1;
        S1 := Score; Best1 := Cand;
      end
    else if Score > S2 then
      begin
        S3 := S2; Best3 := Best2;
        S2 := Score; Best2 := Cand;
      end
    else if Score > S3 then
      begin
        S3 := Score; Best3 := Cand;
      end;
  end;

begin
  Result := '';
  if (Row < 0) or (Row >= Length(FDisplay)) then
      Exit;
  J := FDisplay[Row];
  R := FRecs[J];
  L := TStringList.Create;
  try
    L.Add('【工单】' + R.Id + ' · ' + R.Asset + ' · ' + R.Line_);
    L.Add('停机 ' + Fmt_(R.Downtime) + ' h · 重复组 ' + GroupText_(Row));
    L.Add('');
    L.Add('【故障现象】');
    L.Add(R.Symptom);
    L.Add('');
    L.Add('【根因判断】');
    L.Add(R.Cause + '（故障族：' + FamilyOf_(R.Cause) + '）');
    L.Add('');
    L.Add('【处理动作】');
    L.Add(R.Action);
    L.Add('');
    L.Add('【建议备件】' + R.Part);
    L.Add('');

    Best1 := -1; Best2 := -1; Best3 := -1;
    S1 := 0; S2 := 0; S3 := 0;
    for I := 0 to High(FRecs) do
      if I <> J then
          Consider_(I, Similarity_(J, I));

    L.Add('【相似历史】');
    if Best1 < 0 then
        L.Add('- 没有达到阈值的相似工单')
    else
      begin
        L.Add('- ' + FRecs[Best1].Id + ' · ' + FRecs[Best1].Asset + ' · 相似度 ' +
          FormatFloat('0.00', S1));
        L.Add('  ' + FRecs[Best1].Cause + ' / ' + FRecs[Best1].Action);
        if Best2 >= 0 then
          begin
            L.Add('- ' + FRecs[Best2].Id + ' · ' + FRecs[Best2].Asset + ' · 相似度 ' +
              FormatFloat('0.00', S2));
            L.Add('  ' + FRecs[Best2].Cause + ' / ' + FRecs[Best2].Action);
          end;
        if Best3 >= 0 then
          begin
            L.Add('- ' + FRecs[Best3].Id + ' · ' + FRecs[Best3].Asset + ' · 相似度 ' +
              FormatFloat('0.00', S3));
            L.Add('  ' + FRecs[Best3].Cause + ' / ' + FRecs[Best3].Action);
          end;
      end;

    L.Add('');
    L.Add('【班组建议】');
    if R.GroupSize > 1 then
      begin
        L.Add('1. 该根因已出现 ' + IntToStr(R.GroupSize) + ' 次，建议纳入重复故障复盘。');
        L.Add('2. 先确认备件 ' + R.Part + ' 的库存，再安排停机窗口。');
      end
    else
      begin
        L.Add('1. 作为单发故障跟踪，记录处理后的温度/振动/压力基线。');
        L.Add('2. 若 7 天内复发，升级为重复故障并复查根因。');
      end;
    L.Add('3. 处理后补录实际停机时长和更换件批次，供下次检索。');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function TMaintDesk.RowOfId_(const Id: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FDisplay) do
    if FRecs[FDisplay[I]].Id = Id then
        Exit(I);
end;

function TMaintDesk.AssetOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Asset;
end;

function TMaintDesk.FamilyOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FamilyOf_(FRecs[FDisplay[Row]].Cause);
end;

function TMaintDesk.GroupOfRow_(const Row: Integer): string;
begin
  Result := GroupText_(Row);
end;

function TMaintDesk.GroupSizeOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(0);
  Result := FRecs[FDisplay[Row]].GroupSize;
end;

function TMaintDesk.DowntimeOfRow_(const Row: Integer): Double;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(0);
  Result := FRecs[FDisplay[Row]].Downtime;
end;

function TMaintDesk.PartOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Part;
end;

{ Minimal RFC 4180 reader: quoted fields, doubled quotes, no embedded newline
  handling beyond what a quoted field implies. }
function TMaintDesk.SplitCsv_(const Line_: string): TStringList;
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

{ Thousands separators and spaces are what a spreadsheet export puts into a
  number; strip them before the numeric conversion instead of failing the row. }
function TMaintDesk.ParseFloat_(const S: string): Double;
var
  T: string;
begin
  T := StringReplace(Trim(S), ',', '', [rfReplaceAll]);
  T := StringReplace(T, ' ', '', [rfReplaceAll]);
  Result := StrToFloatDef(T, 0);
end;

function TMaintDesk.EscapeCsv_(const S: string): string;
begin
  Result := S;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function TMaintDesk.ExportCsv(const FileName: string;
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
