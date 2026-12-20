unit _588_FlowDesk;

{ _588 NLP field extraction pipeline desk - LCL port of the Delphi demo
  _588_NLP_FlowDesk.

  One mixed document walks five stages and each stage does exactly one small thing:
    1  segment  split on blank lines, find the table block
   1b  table    shape of the table block and the sum of its amount column
    2  label    one "label:value" per line, half and full width colons both accepted
    3  dict     a customer short name is folded into its official name
    4  atom     the value is classified by shape, then checked (calendar, ID check
                digit, phone shape)
    5  merge    every reading of a field is scored, the best usable one wins, the
                losing ones stay on the page with their reason
   5b  cross    the header total against the sum of the detail rows

  Engine note: the Delphi version reads the text through Z.NLP.Parse.Table and
  Z.NLP.Parse.Atom, which cannot be used under FPC 3.2.2 (porting KB, defect 58).
  The whole pipeline is re implemented in _588_FlowEngine.pas, and it stays honest in
  two places the original could not: a value whose own check fails no longer classifies
  as the thing it claims to be, so the label decides which check runs, and a document
  with no labels at all falls back to a shape scan instead of reporting zero fields
  with a straight face.

  Everything the exe reads at start and writes at exit lives next to the exe and is
  named after it. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Grids, Graphics, Dialogs,
  LCLType, Math, NLPDemo.Kit, _588_FlowEngine;

type
  TFlowDeskForm = class(TForm)
    PHeader: TPanel;
    LTitle: TLabel;
    LSub: TLabel;
    LHeaderState: TLabel;
    PCommand: TPanel;
    BtnS1: TButton;
    BtnS2: TButton;
    BtnS3: TButton;
    BtnS4: TButton;
    CbxDict: TCheckBox;
    CbxStrict: TCheckBox;
    BtnRun: TButton;
    BtnExport: TButton;
    BtnExit: TButton;
    LCommandHint: TLabel;
    PInput: TPanel;
    LInputCaption: TLabel;
    MemoInput: TMemo;
    PStage: TPanel;
    LStageCaption: TLabel;
    GridStage: TStringGrid;
    PBody: TPanel;
    GridField: TStringGrid;
    MemoDetail: TMemo;
    PKpi: TPanel;
    LKpiFields: TLabel;
    LKpiSeg: TLabel;
    LKpiDict: TLabel;
    LKpiCover: TLabel;
    LKpiFail: TLabel;
    PStatus: TPanel;
    LStatus: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnS1Click(Sender: TObject);
    procedure BtnS2Click(Sender: TObject);
    procedure BtnS3Click(Sender: TObject);
    procedure BtnS4Click(Sender: TObject);
    procedure CbxDictClick(Sender: TObject);
    procedure CbxStrictClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
    procedure GridFieldSelectCell(Sender: TObject; aCol, aRow: Integer;
      var CanSelect: Boolean);
  public
    procedure Run_Mode;
  private
    FEngine: TFlowEngine;
    FLaying_Out: Boolean;
    FSample: Integer;
    FSilent: Boolean;
    function ReadSideFile(const Suffix: string): string;
    function DataFile: string;
    procedure EnsureStartupFile;
    procedure Push_Sample(const Index: Integer);
    procedure Push_From_File;
    procedure Run_Now;
    procedure Fill_Stage;
    procedure Fill_Field;
    procedure Fill_Detail(const Row_Index: Integer);
    procedure Refresh_Kpi;
    procedure LayoutDesk;
    procedure Fit_Stage;
    procedure Fit_Field;
    function Column_Sum(AGrid: TStringGrid): Integer;
    function Bad_Count: Integer;
    procedure SettlePaint;
    procedure ExportFiles(const Name_Tag: string);
    procedure DoSelftest;
    procedure DoClicks;
    procedure DoResize(const W, H: Integer);
    procedure FinishAutomation(const Suffix: string);
  end;

var
  FlowDeskForm: TFlowDeskForm;

implementation

{$R *.lfm}

const
  HDR_H = 56;
  CMD_H = 46;
  IN_H = 118;
  STG_H = 158;
  KPI_H = 44;
  STS_H = 22;
  COL_LINE = 44;
  COL_MIN = 60;
  COLOR_HEADER = 2960685;
  COLOR_COMMAND = 15790320;
  COLOR_PAPER = 16316664;
  COLOR_STATUS = 16448250;

{ ------------------------------------------------------------------- files --- }

function TFlowDeskForm.DataFile: string;
begin
  Result := ExeSideFile('data_flow.txt');
end;

{ Reads a side file byte by byte and drops a UTF-8 BOM: TMemo would show the BOM as a
  junk character at the very first cell of the first label. }
function TFlowDeskForm.ReadSideFile(const Suffix: string): string;
var
  Path_: string;
  FS: TFileStream;
  B: TBytes;
  Skip: Integer;
begin
  Result := '';
  Path_ := ExeSideFile(Suffix);
  if not FileExists(Path_) then
      Exit;
  FS := TFileStream.Create(Path_, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(B, FS.Size);
    if FS.Size > 0 then
        FS.ReadBuffer(B[0], FS.Size);
  finally
    FS.Free;
  end;
  Skip := 0;
  if (Length(B) >= 3) and (B[0] = $EF) and (B[1] = $BB) and (B[2] = $BF) then
      Skip := 3;
  SetLength(Result, Length(B) - Skip);
  if Length(Result) > 0 then
      Move(B[Skip], Result[1], Length(Result));
end;

procedure TFlowDeskForm.EnsureStartupFile;
begin
  if not FileExists(DataFile) then
    begin
      SaveUtf8Text(DataFile, Sample_Flow(0));
      EvidenceNote('created ' + ExtractFileName(DataFile));
    end;
end;

{ ------------------------------------------------------------------ sample --- }

procedure TFlowDeskForm.Push_Sample(const Index: Integer);
begin
  FSample := Index;
  MemoInput.Lines.Text := Sample_Flow(Index);
  LHeaderState.Caption := Sample_Caption(Index);
  EvidenceNote(Format('sample %d loaded: %d lines', [Index, MemoInput.Lines.Count]));
end;

procedure TFlowDeskForm.Push_From_File;
var
  S: string;
begin
  S := ReadSideFile('data_flow.txt');
  if S = '' then
      S := Sample_Flow(0);
  MemoInput.Lines.Text := S;
  EvidenceNote(Format('input from %s: %d chars', [ExtractFileName(DataFile), Length(S)]));
end;

{ --------------------------------------------------------------------- run --- }

{ One status sentence, written from the numbers the run actually produced.  It never
  says "done" when a value failed its check: the count of unverified fields is the
  first thing the sentence says in that case. }
function TFlowDeskForm.Bad_Count: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FEngine.Field_Rows.Count - 1 do
      if Row_Field(FEngine.Field_Rows[I], 4) <> '通过' then
          Inc(Result);
end;

procedure TFlowDeskForm.Run_Now;
begin
  FEngine.Dict_On := CbxDict.Checked;
  FEngine.Strict := CbxStrict.Checked;
  FEngine.Run_Parse(MemoInput.Lines.Text);
  Fill_Stage;
  Fill_Field;
  Fill_Detail(0);
  Refresh_Kpi;
  if FEngine.Field_Count = 0 then
      LStatus.Caption := '没读出任何字段：文本里既没有"标签:值"，也没有能按形状认出的值'
  else if Bad_Count = 0 then
      LStatus.Caption := Format('五段走完：%d 个字段全部通过校验，覆盖率 %d%%，词典命中 %d 次',
        [FEngine.Field_Count, FEngine.Cover_Pct, FEngine.Dict_Hits])
  else
      LStatus.Caption := Format('五段走完：%d 个字段里 %d 个没过校验，覆盖率 %d%%（分段 %d，表格 %d×%d）',
        [FEngine.Field_Count, Bad_Count, FEngine.Cover_Pct, FEngine.Seg_Blocks,
         FEngine.Grid_Rows, FEngine.Grid_Cols]);
  LStatus.Hint := LStatus.Caption;
end;

procedure TFlowDeskForm.Fill_Stage;
var
  I, J: Integer;
  Cells: array[0..4] of string;
begin
  Cells[0] := '段';
  Cells[1] := '看到';
  Cells[2] := '做出';
  Cells[3] := '状态';
  Cells[4] := '说明';
  for J := 0 to 4 do
      GridStage.Cells[J, 0] := Cells[J];
  GridStage.RowCount := Max(2, FEngine.Stage_Rows.Count + 1);
  if FEngine.Stage_Rows.Count = 0 then
    begin
      for J := 0 to 4 do
          GridStage.Cells[J, 1] := '—';
      Exit;
    end;
  for I := 0 to FEngine.Stage_Rows.Count - 1 do
    for J := 0 to 4 do
        GridStage.Cells[J, I + 1] := Row_Field(FEngine.Stage_Rows[I], J);
  GridStage.Row := 1;
end;

procedure TFlowDeskForm.Fill_Field;
var
  I, J: Integer;
  Head: array[0..4] of string;
begin
  Head[0] := '标签';
  Head[1] := '取值';
  Head[2] := '来源';
  Head[3] := '分数';
  Head[4] := '校验';
  for J := 0 to 4 do
      GridField.Cells[J, 0] := Head[J];
  GridField.RowCount := Max(2, FEngine.Field_Rows.Count + 1);
  if FEngine.Field_Rows.Count = 0 then
    begin
      for J := 0 to 4 do
          GridField.Cells[J, 1] := '—';
      GridField.Row := 1;
      Exit;
    end;
  for I := 0 to FEngine.Field_Rows.Count - 1 do
    for J := 0 to 4 do
        GridField.Cells[J, I + 1] := Row_Field(FEngine.Field_Rows[I], J);
  GridField.Row := 1;
end;

{ The right hand pane is the whole reasoning of one run: the five stages, every reading
  that existed (winners and losers), the values nobody could classify, the notes and the
  trace.  A human auditing one number needs the losers, not just the winners. }
procedure TFlowDeskForm.Fill_Detail(const Row_Index: Integer);
var
  S: TStringList;
  I, N: Integer;
  Label_: string;

  procedure Add(const Text: string);
  begin
    S.Add(Text);
  end;

begin
  S := TStringList.Create;
  try
    Add('== 五段流水 ==');
    for I := 0 to FEngine.Stage_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Stage_Rows[I], #9, '  |  ', [rfReplaceAll]));
    Add('');
    if (Row_Index >= 0) and (Row_Index < FEngine.Field_Rows.Count) then
      begin
        Label_ := Row_Field(FEngine.Field_Rows[Row_Index], 0);
        Add(Format('== 当前选中第 %d 行：%s ==', [Row_Index + 1, Label_]));
        Add('  取值：' + FEngine.Field_Value_(Label_));
        Add('  来源：' + FEngine.Field_Source_(Label_));
        Add('  校验：' + FEngine.Field_Check_(Label_));
        Add(Format('  这个字段共 %d 种读法，胜出的是：%s',
          [FEngine.Comp_Count(Label_), FEngine.Comp_Text_(Label_)]));
        N := 0;
        for I := 0 to FEngine.Comp_Rows.Count - 1 do
          begin
            if Row_Field(FEngine.Comp_Rows[I], 0) <> Label_ then
                Continue;
            Inc(N);
            Add(Format('    读法 %d：取值 %s，来源 %s，分数 %s，判 %s',
              [N, Row_Field(FEngine.Comp_Rows[I], 1),
               Row_Field(FEngine.Comp_Rows[I], 2),
               Row_Field(FEngine.Comp_Rows[I], 3),
               Row_Field(FEngine.Comp_Rows[I], 4)]));
          end;
        Add('');
      end;
    Add('== 全部读数（输的也留着） ==');
    for I := 0 to FEngine.Comp_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Comp_Rows[I], #9, '  |  ', [rfReplaceAll]));
    Add('');
    Add('== 没有形状、按原文保留 ==');
    if FEngine.Uncov_Rows.Count = 0 then
        Add('  （无）');
    for I := 0 to FEngine.Uncov_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Uncov_Rows[I], #9, '  |  ', [rfReplaceAll]));
    Add('');
    Add('== 判断依据 ==');
    for I := 0 to FEngine.Notes.Count - 1 do
        Add('  ' + FEngine.Notes[I]);
    Add('');
    Add('== 运行轨迹 ==');
    for I := 0 to FEngine.Log_.Count - 1 do
        Add('  ' + FEngine.Log_[I]);
    MemoDetail.Lines.Text := S.Text;
  finally
    S.Free;
  end;
end;

procedure TFlowDeskForm.Refresh_Kpi;
begin
  LKpiFields.Caption := Format('抽出字段 %d 个', [FEngine.Field_Count]);
  LKpiSeg.Caption := Format('分段 %d 段 · 表格 %d×%d', [FEngine.Seg_Blocks,
    FEngine.Grid_Rows, FEngine.Grid_Cols]);
  LKpiDict.Caption := Format('词典命中 %d 次', [FEngine.Dict_Hits]);
  LKpiCover.Caption := Format('覆盖率 %d%%', [FEngine.Cover_Pct]);
  LKpiFail.Caption := Format('校验未过 %d 处', [FEngine.Valid_Fails]);
  if FEngine.Valid_Fails = 0 then
      LKpiFail.Font.Color := $00206B20
  else
      LKpiFail.Font.Color := $002020B0;
end;

{ ------------------------------------------------------------------ layout --- }

{ All children are alNone and stacked by hand: that is what makes the window keep its
  proportions when it is dragged smaller or larger, and it keeps the anchors out of the
  picture where they would fight the splitter. }
procedure TFlowDeskForm.LayoutDesk;
var
  W, H, Body_Top, Body_H, Field_W, Detail_X, Slot, I: Integer;
begin
  W := ClientWidth;
  H := ClientHeight;

  PHeader.SetBounds(0, 0, W, HDR_H);
  LHeaderState.Left := W - LHeaderState.Width - 16;
  LHeaderState.Top := 18;

  PCommand.SetBounds(0, HDR_H, W, CMD_H);
  { The close button lives at the right end of the command band and was the only control
    this pass did not place, so a narrower window left it outside the frame (measured:
    one button escaped at 1014 px client width).  Place it from W like everything else. }
  BtnExit.Left := W - BtnExit.Width - 20;
  LCommandHint.Top := 16;
  LCommandHint.Left := W - LCommandHint.Width - 14;
  LCommandHint.Visible := LCommandHint.Left > BtnExit.Left + BtnExit.Width + 10;

  PInput.SetBounds(0, HDR_H + CMD_H, W, IN_H);
  MemoInput.SetBounds(14, 26, W - 28, IN_H - 32);

  PStage.SetBounds(0, HDR_H + CMD_H + IN_H, W, STG_H);
  GridStage.SetBounds(10, 24, W - 20, STG_H - 32);

  Body_Top := HDR_H + CMD_H + IN_H + STG_H;
  Body_H := H - Body_Top - KPI_H - STS_H - 8;
  if Body_H < 130 then
      Body_H := 130;
  PBody.SetBounds(0, Body_Top, W, Body_H);
  Field_W := W * 58 div 100;
  if Field_W > W - 250 then
      Field_W := W - 250;
  if Field_W < 360 then
      Field_W := 360;
  GridField.SetBounds(0, 0, Field_W, Body_H);
  { no splitter control: the pane is sized by this pass, so the 58/42 ratio holds at every
    window width and nothing can be dragged into an inconsistent state }
  Detail_X := Field_W + 6;
  MemoDetail.SetBounds(Detail_X, 0, W - Detail_X, Body_H);

  PKpi.SetBounds(0, H - STS_H - KPI_H, W, KPI_H);
  Slot := (W - 32) div 5;
  for I := 0 to 4 do
      case I of
        0: LKpiFields.Left := 16 + I * Slot;
        1: LKpiSeg.Left := 16 + I * Slot;
        2: LKpiDict.Left := 16 + I * Slot;
        3: LKpiCover.Left := 16 + I * Slot;
        4: LKpiFail.Left := 16 + I * Slot;
      end;

  PStatus.SetBounds(0, H - STS_H, W, STS_H);
  LStatus.Top := 2;
  LStatus.Width := W - 20;
  if LStatus.Width < 200 then
      LStatus.Width := 200;

  { twice: the first pass can raise a scroll bar, which changes ClientWidth again }
  Fit_Stage;
  Fit_Field;
  Fit_Stage;
  Fit_Field;
end;

procedure TFlowDeskForm.Fit_Stage;
var
  Rest, I, W: Integer;
const
  RATIO: array[1..4] of Integer = (90, 190, 170, 110);
begin
  if GridStage.ColCount < 5 then
      Exit;
  Rest := GridStage.ClientWidth - COL_LINE - 4 * COL_MIN;
  if Rest < 0 then
      Rest := 0;
  GridStage.ColWidths[0] := COL_LINE;
  for I := 1 to 4 do
    begin
      W := COL_MIN + Rest * RATIO[I] div 560;
      if W < COL_MIN then
          W := COL_MIN;
      GridStage.ColWidths[I] := W;
    end;
  W := 0;
  for I := 0 to 3 do
      Inc(W, GridStage.ColWidths[I]);
  Rest := GridStage.ClientWidth - W;
  if Rest >= COL_MIN then
      GridStage.ColWidths[4] := Rest
  else
      GridStage.ColWidths[4] := COL_MIN;
end;

procedure TFlowDeskForm.Fit_Field;
var
  Rest, I, W: Integer;
const
  RATIO: array[1..4] of Integer = (120, 260, 80, 60);
begin
  if GridField.ColCount < 5 then
      Exit;
  Rest := GridField.ClientWidth - COL_LINE - 4 * COL_MIN;
  if Rest < 0 then
      Rest := 0;
  GridField.ColWidths[0] := COL_LINE;
  for I := 1 to 4 do
    begin
      W := COL_MIN + Rest * RATIO[I] div 520;
      if W < COL_MIN then
          W := COL_MIN;
      GridField.ColWidths[I] := W;
    end;
  W := 0;
  for I := 0 to 3 do
      Inc(W, GridField.ColWidths[I]);
  Rest := GridField.ClientWidth - W;
  if Rest >= COL_MIN then
      GridField.ColWidths[4] := Rest
  else
      GridField.ColWidths[4] := COL_MIN;
end;

function TFlowDeskForm.Column_Sum(AGrid: TStringGrid): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to AGrid.ColCount - 1 do
      Inc(Result, AGrid.ColWidths[I]);
end;

procedure TFlowDeskForm.SettlePaint;
var
  I: Integer;
begin
  for I := 1 to 6 do
    begin
      Update;
      Repaint;
      Application.ProcessMessages;
      Sleep(25);
    end;
end;

procedure TFlowDeskForm.ExportFiles(const Name_Tag: string);
var
  Csv, Txt: TStringList;
  I, J: Integer;
  Line, Cell: string;
begin
  Csv := TStringList.Create;
  Txt := TStringList.Create;
  try
    Csv.Add('标签,取值,来源,分数,校验');
    for I := 0 to FEngine.Field_Rows.Count - 1 do
      begin
        Line := '';
        for J := 0 to 4 do
          begin
            Cell := GridField.Cells[J, I + 1];
            Cell := StringReplace(Cell, '"', '""', [rfReplaceAll]);
            if (Pos(',', Cell) > 0) or (Pos('"', Cell) > 0) then
                Cell := '"' + Cell + '"';
            if J > 0 then
                Line := Line + ',';
            Line := Line + Cell;
          end;
        Csv.Add(Line);
      end;
    SaveUtf8Text(ExeSideFile(Name_Tag + '.csv'), Csv.Text);

    Txt.Add('# _588 NLP field extraction pipeline desk');
    Txt.Add(Format('blocks=%d grid=%dx%d sum=%.2f fields=%d dict=%d fails=%d cover=%d',
      [FEngine.Seg_Blocks, FEngine.Grid_Rows, FEngine.Grid_Cols, FEngine.Grid_Sum,
       FEngine.Field_Count, FEngine.Dict_Hits, FEngine.Valid_Fails, FEngine.Cover_Pct]));
    Txt.Add('');
    Txt.Add('[stages]');
    for I := 0 to FEngine.Stage_Rows.Count - 1 do
        Txt.Add(FEngine.Stage_Rows[I]);
    Txt.Add('');
    Txt.Add('[fields]');
    for I := 0 to FEngine.Field_Rows.Count - 1 do
        Txt.Add(FEngine.Field_Rows[I]);
    Txt.Add('');
    Txt.Add('[readings]');
    for I := 0 to FEngine.Comp_Rows.Count - 1 do
        Txt.Add(FEngine.Comp_Rows[I]);
    Txt.Add('');
    Txt.Add('[uncovered]');
    for I := 0 to FEngine.Uncov_Rows.Count - 1 do
        Txt.Add(FEngine.Uncov_Rows[I]);
    Txt.Add('');
    Txt.Add('[log]');
    for I := 0 to FEngine.Log_.Count - 1 do
        Txt.Add(FEngine.Log_[I]);
    SaveUtf8Text(ExeSideFile(Name_Tag + '.txt'), Txt.Text);
    EvidenceNote(Format('exported %s.csv / %s.txt', [Name_Tag, Name_Tag]));
  finally
    Csv.Free;
    Txt.Free;
  end;
end;

{ ---------------------------------------------------------------- plumbing --- }

procedure TFlowDeskForm.FormCreate(Sender: TObject);
begin
  FEngine := TFlowEngine.Create;
  FSample := 0;
  FSilent := True;
  EvidenceNote('form create');

  ApplyReadablePalette(Self);
  PHeader.Color := COLOR_HEADER;
  PHeader.ParentBackground := False;
  LTitle.Font.Color := clWhite;
  LSub.Font.Color := $00E0E0E0;
  LHeaderState.Font.Color := $00E0E0E0;
  PCommand.Color := COLOR_COMMAND;
  PCommand.ParentBackground := False;
  PStage.Color := COLOR_COMMAND;
  PStage.ParentBackground := False;
  PKpi.Color := COLOR_COMMAND;
  PKpi.ParentBackground := False;
  PStatus.Color := COLOR_STATUS;
  PStatus.ParentBackground := False;
  MemoDetail.Color := COLOR_PAPER;
  MemoInput.Font.Name := 'Consolas';
  MemoDetail.Font.Name := 'Microsoft YaHei UI';

  LTitle.Caption := '字段抽取流水线台';
  LSub.Caption := '用途：一件混合单据走五段（分段 / 标签 / 词典 / 原子 / 仲裁），每段只做一件小事，读不出就明说。';
  LHeaderState.Caption := '五段流水 · 读数全部留痕';
  LInputCaption.Caption := '单据文本：抬头一行一个"标签：值"，空一行后接明细表';
  CbxDict.Caption := '词典开';
  CbxDict.Checked := True;
  CbxStrict.Caption := '严格';
  CbxStrict.Checked := True;
  LCommandHint.Caption := '点示例 → 自动跑五段 → 选左下表任一字段看它的全部读法';
  LKpiFields.Caption := '抽出字段 —';
  LKpiSeg.Caption := '分段 —';
  LKpiDict.Caption := '词典命中 —';
  LKpiCover.Caption := '覆盖率 —';
  LKpiFail.Caption := '校验未过 —';
  LStatus.Caption := '就绪：先点"示例一"，再看五段流水与下方字段表。';
  LStatus.Hint := LStatus.Caption;

  EnsureStartupFile;
  GridStage.RowCount := 2;
  GridField.RowCount := 2;
  LayoutDesk;
  FSilent := False;
  EvidenceNote('form create done');
end;

procedure TFlowDeskForm.FormShow(Sender: TObject);
begin
  if HasArg('--selftest') or HasArg('--clicks') or (ArgValue('--resize=') <> '') or
     (ArgValue('--shot=') <> '') then
      Exit;
  Push_From_File;
  LayoutDesk;
  Run_Now;
end;

{ LayoutDesk recomputes every band from ClientWidth/ClientHeight, so a resize only
  has to ask for it again.  Without this the desk kept its creation geometry and a
  narrower window left most of it outside the frame. }
procedure TFlowDeskForm.FormResize(Sender: TObject);
begin
  if FLaying_Out then
      Exit;
  FLaying_Out := True;
  try
    LayoutDesk;
  finally
    FLaying_Out := False;
  end;
end;

procedure TFlowDeskForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FEngine);
end;

{ Four samples, each one earns its place: a document with two bad values, a document
  without a single label, a clean document, and a document whose header total is wrong.
  The header band keeps the caption of the sample; the status band keeps the verdict. }
procedure TFlowDeskForm.BtnSampleClick(Sender: TObject);
begin
  Push_Sample((Sender as TButton).Tag);
  Run_Now;
end;

procedure TFlowDeskForm.BtnS1Click(Sender: TObject);
begin
  Push_Sample(0);
  Run_Now;
end;

procedure TFlowDeskForm.BtnS2Click(Sender: TObject);
begin
  Push_Sample(1);
  Run_Now;
end;

procedure TFlowDeskForm.BtnS3Click(Sender: TObject);
begin
  Push_Sample(2);
  Run_Now;
end;

procedure TFlowDeskForm.BtnS4Click(Sender: TObject);
begin
  Push_Sample(3);
  Run_Now;
end;

{ The dictionary switch is asserted by its effect on the page, so the clicks harness
  flips Checked first and then calls the handler the way the widget would. }
procedure TFlowDeskForm.CbxDictClick(Sender: TObject);
begin
  if FSilent then
      Exit;
  Run_Now;
end;

procedure TFlowDeskForm.CbxStrictClick(Sender: TObject);
begin
  if FSilent then
      Exit;
  Run_Now;
end;

procedure TFlowDeskForm.BtnRunClick(Sender: TObject);
begin
  Run_Now;
end;

procedure TFlowDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('export');
  LStatus.Caption := '已导出 ' + ExtractFileName(ExeSideFile('export.csv'));
  LStatus.Hint := LStatus.Caption;
end;

procedure TFlowDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

procedure TFlowDeskForm.GridFieldSelectCell(Sender: TObject; aCol, aRow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if aRow >= 1 then
      Fill_Detail(aRow - 1);
end;

procedure TFlowDeskForm.Run_Mode;
var
  R, Shot: string;
  P, W, H: Integer;
begin
  if HasArg('--selftest') then
    begin
      DoSelftest;
      Exit;
    end;
  if HasArg('--clicks') then
    begin
      DoClicks;
      Exit;
    end;
  R := ArgValue('--resize=');
  if R <> '' then
    begin
      P := Pos('x', LowerCase(R));
      if P = 0 then
          P := Pos('*', R);
      if P > 0 then
        begin
          W := StrToIntDef(Copy(R, 1, P - 1), 0);
          H := StrToIntDef(Copy(R, P + 1, Length(R)), 0);
          if (W >= 640) and (H >= 480) then
            begin
              DoResize(W, H);
              Exit;
            end;
        end;
      EvidenceNote('resize argument not understood: ' + R);
    end;
  Shot := ArgValue('--shot=');
  if Shot <> '' then
    begin
      Push_Sample(0);
      LayoutDesk;
      Run_Now;
      SettlePaint;
      if SaveFormPng(Self, Shot) then
          EvidenceNote('shot ' + Shot);
      Close;
    end;
end;

{ ----------------------------------------------------------------- harness --- }

procedure TFlowDeskForm.FinishAutomation(const Suffix: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Suffix + '.png');
  EvidenceNote('shot ' + Suffix + '.png written');
  Close;
end;

procedure TFlowDeskForm.DoSelftest;
var
  Chk: TPortChecks;
  Verdict: string;
  S: string;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    // --- the parts below the pipeline: one wrong calendar poisons every date above it --
    C('date-ok', Flow_Date_Real('2026-12-01', Verdict), Verdict);
    C('date-feb29', not Flow_Date_Real('2026-02-29', Verdict), Verdict);
    C('date-feb29-reason', Pos('只有 28 天', Verdict) > 0, Verdict);
    C('date-leap', Flow_Date_Real('2028-02-29', Verdict), Verdict);
    C('date-leap-bad', not Flow_Date_Real('2027-02-29', Verdict), Verdict);
    C('date-cn', Flow_Date_Real('2026年12月5日', Verdict), Verdict);

    // --- the ID check digit: the source sample hides a 9 where the weights say 4 ---
    C('id-bad-sample', not Flow_Id_Real('110101199003074519', Verdict), Verdict);
    C('id-bad-says-4', Pos('4', Verdict) > 0, Verdict);
    C('id-x-bad', not Flow_Id_Real('11010119900307451X', Verdict), Verdict);
    C('id-short', not Flow_Id_Real('1101011990030745', Verdict), Verdict);

    // --- phone shapes ---
    C('phone-mobile', Flow_Phone_Ok('13800138000', Verdict), Verdict);
    C('phone-land', Flow_Phone_Ok('028-8666 1234', Verdict), Verdict);
    C('phone-bad', not Flow_Phone_Ok('028-866 123', Verdict), Verdict);

    // --- shapes ---
    C('kind-order', Flow_Kind_Of('SO2026118901') = '单号', Flow_Kind_Of('SO2026118901'));
    C('kind-date', Flow_Kind_Of('2026-12-01') = '日期', Flow_Kind_Of('2026-12-01'));
    C('kind-amount', Flow_Kind_Of('960.00元') = '金额', Flow_Kind_Of('960.00元'));
    C('kind-phone', Flow_Kind_Of('13800138000') = '电话', Flow_Kind_Of('13800138000'));
    C('kind-text', Flow_Kind_Of('重庆两江机械厂') = '文本', Flow_Kind_Of('重庆两江机械厂'));

    // --- startup file ---
    C('startup-file', FileExists(DataFile), ExtractFileName(DataFile));
    Push_From_File;
    C('startup-has-label', Pos('订单编号', MemoInput.Lines.Text) > 0, 'label line');
    C('startup-has-pipe', Pos('| 品名', MemoInput.Lines.Text) > 0, 'markdown header');

    // --- sample 0: two bad values in an otherwise normal document ---
    Push_Sample(0);
    Run_Now;
    C('s0-blocks', FEngine.Seg_Blocks = 2, IntToStr(FEngine.Seg_Blocks));
    C('s0-grid-block', FEngine.Grid_Block = 1, IntToStr(FEngine.Grid_Block));
    C('s0-grid-shape', (FEngine.Grid_Rows = 2) and (FEngine.Grid_Cols = 4),
      Format('%dx%d', [FEngine.Grid_Rows, FEngine.Grid_Cols]));
    C('s0-grid-sum', Abs(FEngine.Grid_Sum - 960) < 0.005,
      FormatFloat('0.00', FEngine.Grid_Sum));
    C('s0-fields', FEngine.Field_Count = 7, IntToStr(FEngine.Field_Count));
    C('s0-dict-hits', FEngine.Dict_Hits = 1, IntToStr(FEngine.Dict_Hits));
    C('s0-cands', FEngine.Atom_Cands = 8, IntToStr(FEngine.Atom_Cands));
    C('s0-fails', FEngine.Valid_Fails = 2, IntToStr(FEngine.Valid_Fails));
    C('s0-cover', FEngine.Cover_Pct = 71, IntToStr(FEngine.Cover_Pct));
    C('s0-stage-rows', FEngine.Stage_Rows.Count = 7, IntToStr(FEngine.Stage_Rows.Count));
    C('s0-stage-first', Pos('1 分段', FEngine.Stage_Rows[0]) = 1, FEngine.Stage_Rows[0]);
    C('s0-stage-cross', Pos('平', FEngine.Stage_Rows[6]) > 0, FEngine.Stage_Rows[6]);
    C('s0-customer-dict', FEngine.Field_Value_('客户') = '重庆两江机械厂',
      FEngine.Field_Value_('客户'));
    C('s0-customer-source', FEngine.Field_Source_('客户') = '词典',
      FEngine.Field_Source_('客户'));
    C('s0-customer-readings', FEngine.Comp_Count('客户') = 2,
      IntToStr(FEngine.Comp_Count('客户')));
    C('s0-date-fail', FEngine.Field_Check_('交货日期') = '未过',
      FEngine.Field_Check_('交货日期'));
    C('s0-date-reason', Pos('只有 28 天', FEngine.Comp_Text_('交货日期')) > 0,
      FEngine.Comp_Text_('交货日期'));
    C('s0-id-fail', FEngine.Field_Check_('身份证') = '未过', FEngine.Field_Check_('身份证'));
    C('s0-id-reason', Pos('校验位应为 4', FEngine.Comp_Text_('身份证')) > 0,
      FEngine.Comp_Text_('身份证'));
    C('s0-phone-ok', FEngine.Field_Check_('联系电话') = '通过',
      FEngine.Field_Check_('联系电话'));
    C('s0-order-ok', FEngine.Field_Value_('订单编号') = 'SO2026118901',
      FEngine.Field_Value_('订单编号'));
    C('s0-uncov', FEngine.Uncov_Rows.Count = 2, IntToStr(FEngine.Uncov_Rows.Count));
    C('s0-grid-stage-rows', GridStage.RowCount = 8, IntToStr(GridStage.RowCount));
    C('s0-grid-field-rows', GridField.RowCount = 8, IntToStr(GridField.RowCount));
    C('s0-grid-cell', GridField.Cells[1, 2] = '重庆两江机械厂', GridField.Cells[1, 2]);
    C('s0-kpi-fields', Pos('7 个', LKpiFields.Caption) > 0, LKpiFields.Caption);
    C('s0-kpi-cover', Pos('71%', LKpiCover.Caption) > 0, LKpiCover.Caption);
    C('s0-kpi-fail', Pos('2 处', LKpiFail.Caption) > 0, LKpiFail.Caption);
    C('s0-status', Pos('2 个没过校验', LStatus.Caption) > 0, LStatus.Caption);

    // --- sample 1: no label at all, the fallback must still find the values ---
    Push_Sample(1);
    Run_Now;
    C('s1-fields', FEngine.Field_Count = 5, IntToStr(FEngine.Field_Count));
    C('s1-fallback-names', FEngine.Field_Value_('兜底1') = 'SO2026118902',
      FEngine.Field_Value_('兜底1'));
    C('s1-fallback-date', FEngine.Field_Value_('兜底2') = '2026-12-05',
      FEngine.Field_Value_('兜底2'));
    C('s1-dict', FEngine.Dict_Hits = 1, IntToStr(FEngine.Dict_Hits));
    C('s1-no-fail', FEngine.Valid_Fails = 0, IntToStr(FEngine.Valid_Fails));
    C('s1-cover', FEngine.Cover_Pct = 100, IntToStr(FEngine.Cover_Pct));
    C('s1-source', FEngine.Field_Source_('兜底1') = '兜底', FEngine.Field_Source_('兜底1'));
    C('s1-uncov', FEngine.Uncov_Rows.Count = 4, IntToStr(FEngine.Uncov_Rows.Count));
    C('s1-phone', FEngine.Field_Value_('兜底3') = '13800138000',
      FEngine.Field_Value_('兜底3'));
    C('s1-cands', FEngine.Atom_Cands = 4, IntToStr(FEngine.Atom_Cands));
    C('s1-cross-skip', FEngine.Stage_Rows[6] = '5b 合计核对'#9'没有抬头合计，跳过'#9'-'#9'跳过'#9'抬头合计对明细之和',
      FEngine.Stage_Rows[6]);

    // --- sample 2: a clean document ---
    Push_Sample(2);
    Run_Now;
    C('s2-fields', FEngine.Field_Count = 5, IntToStr(FEngine.Field_Count));
    C('s2-dict', FEngine.Field_Value_('客户') = '成都锦江电子有限公司',
      FEngine.Field_Value_('客户'));
    C('s2-phone', FEngine.Field_Check_('联系电话') = '通过', FEngine.Field_Check_('联系电话'));
    C('s2-amount', FEngine.Field_Value_('合计') = '1,254.50元', FEngine.Field_Value_('合计'));
    C('s2-cross', Pos('平', FEngine.Stage_Rows[6]) > 0, FEngine.Stage_Rows[6]);
    C('s2-all-pass', FEngine.Valid_Fails = 0, IntToStr(FEngine.Valid_Fails));
    C('s2-status', Pos('全部通过校验', LStatus.Caption) > 0, LStatus.Caption);

    // --- sample 3: the header total does not match the details ---
    Push_Sample(3);
    Run_Now;
    C('s3-fails', FEngine.Valid_Fails = 2, IntToStr(FEngine.Valid_Fails));
    C('s3-cross-unflat', Pos('不平', FEngine.Stage_Rows[6]) > 0, FEngine.Stage_Rows[6]);
    C('s3-cross-diff', Pos('40.00', FEngine.Stage_Rows[6]) > 0, FEngine.Stage_Rows[6]);
    C('s3-total-fail', Pos('明细之和 960.00', FEngine.Field_Check_('合计')) > 0,
      FEngine.Field_Check_('合计'));
    C('s3-date-ok', FEngine.Field_Check_('交货日期') = '通过',
      FEngine.Field_Check_('交货日期'));

    // --- the two switches must change the answer, not just the picture ---
    Push_Sample(0);
    CbxDict.Checked := False;
    Run_Now;
    C('dict-off-hits', FEngine.Dict_Hits = 0, IntToStr(FEngine.Dict_Hits));
    C('dict-off-raw', FEngine.Field_Value_('客户') = '两江厂', FEngine.Field_Value_('客户'));
    CbxDict.Checked := True;
    CbxStrict.Checked := False;
    Run_Now;
    C('strict-off-verdict', FEngine.Field_Check_('交货日期') = '放行',
      FEngine.Field_Check_('交货日期'));
    CbxStrict.Checked := True;
    Run_Now;
    C('strict-on-verdict', FEngine.Field_Check_('交货日期') = '未过',
      FEngine.Field_Check_('交货日期'));

    // --- selection drives the right hand pane ---
    GridField.Row := 2;
    Fill_Detail(1);
    S := MemoDetail.Lines.Text;
    C('detail-selected', Pos('当前选中第 2 行', S) > 0, 'row 2 named');
    C('detail-readings', Pos('读法 2', S) > 0, 'both readings listed');
    C('detail-notes', Pos('判断依据', S) > 0, 'notes present');
    C('detail-trace', Pos('运行轨迹', S) > 0, 'trace present');

    // --- export ---
    Push_Sample(2);
    Run_Now;
    ExportFiles('export');
    C('export-csv', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('export-txt', FileExists(ExeSideFile('export.txt')), 'export.txt');
    S := ReadSideFile('export.csv');
    C('export-csv-head', Pos('标签,取值,来源,分数,校验', S) > 0, 'csv header');
    C('export-csv-row', Pos('成都锦江电子有限公司', S) > 0, 'customer row');
    S := ReadSideFile('export.txt');
    C('export-txt-stages', Pos('[stages]', S) > 0, 'stages section');
    C('export-txt-sum', Pos('sum=1254.50', S) > 0, 'sum recorded');

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('selftest.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('selftest');
end;

procedure TFlowDeskForm.DoClicks;
var
  Chk: TPortChecks;
  Can: Boolean;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    LayoutDesk;
    C('boot-status', Pos('就绪', LStatus.Caption) > 0, LStatus.Caption);

    // click 1: sample 1, the document with two bad values
    BtnS1Click(nil);
    C('click-s1-fields', Pos('7 个', LKpiFields.Caption) > 0, LKpiFields.Caption);
    C('click-s1-fails', Pos('2 处', LKpiFail.Caption) > 0, LKpiFail.Caption);
    C('click-s1-stage', GridStage.RowCount = 8, IntToStr(GridStage.RowCount));

    // click 2: sample 2, no labels at all
    BtnS2Click(nil);
    C('click-s2-fields', Pos('5 个', LKpiFields.Caption) > 0, LKpiFields.Caption);
    C('click-s2-detail', Pos('兜底1', MemoDetail.Lines.Text) > 0, 'fallback named in detail');

    // click 3: sample 3, clean
    BtnS3Click(nil);
    C('click-s3-status', Pos('全部通过校验', LStatus.Caption) > 0, LStatus.Caption);
    C('click-s3-caption', Pos('示例三', LHeaderState.Caption) = 1, LHeaderState.Caption);

    // click 4: sample 4, the wrong total
    BtnS4Click(nil);
    C('click-s4-status', Pos('2 个没过校验', LStatus.Caption) > 0, LStatus.Caption);
    C('click-s4-cross', Pos('不平', GridStage.Cells[3, 7]) > 0, GridStage.Cells[3, 7]);
    C('click-s4-total', Pos('明细之和 960.00', GridField.Cells[4, 7]) > 0,
      GridField.Cells[4, 7]);

    // click 5: the dictionary switch must change the customer value on the page
    BtnS1Click(nil);
    CbxDict.Checked := False;
    CbxDictClick(nil);
    C('click-dict-off', GridField.Cells[1, 2] = '两江厂', GridField.Cells[1, 2]);
    CbxDict.Checked := True;
    CbxDictClick(nil);
    C('click-dict-on', GridField.Cells[1, 2] = '重庆两江机械厂', GridField.Cells[1, 2]);

    // click 6: leave the strict switch in its safe state and check the verdict word
    CbxStrict.Checked := False;
    CbxStrictClick(nil);
    C('click-strict-off', GridField.Cells[4, 4] = '放行', GridField.Cells[4, 4]);
    CbxStrict.Checked := True;
    CbxStrictClick(nil);
    C('click-strict-on', GridField.Cells[4, 4] = '未过', GridField.Cells[4, 4]);

    // click 7: pick the fourth field row and read its readings
    Can := True;
    GridField.Row := 4;
    GridFieldSelectCell(GridField, 0, 4, Can);
    C('click-row4', Pos('当前选中第 4 行', MemoDetail.Lines.Text) > 0, 'row 4 selected');
    C('click-row4-name', Pos('交货日期', MemoDetail.Lines.Text) > 0, 'date row named');

    // click 8: export, then confirm the file follows the current document
    BtnExportClick(nil);
    C('click-export', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('click-export-status', Pos('已导出', LStatus.Caption) = 1, LStatus.Caption);

    // click 9: run once more so the shot shows the finished state
    BtnRunClick(nil);
    C('click-run-again', GridField.RowCount = 8, IntToStr(GridField.RowCount));
    C('click-run-kpi', Pos('71%', LKpiCover.Caption) > 0, LKpiCover.Caption);

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('clicks.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TFlowDeskForm.DoResize(const W, H: Integer);
var
  Chk: TPortChecks;
  Need_Stage, Need_Field: Integer;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    Push_Sample(0);
    Width := W;
    Height := H;
    LayoutDesk;
    Run_Now;
    SettlePaint;
    Need_Stage := Column_Sum(GridStage);
    Need_Field := Column_Sum(GridField);
    C('resize-applied', (ClientWidth = W) and (ClientHeight = H),
      Format('%dx%d', [ClientWidth, ClientHeight]));
    C('resize-stage-cols-fit', Need_Stage <= GridStage.ClientWidth,
      Format('cols=%d client=%d', [Need_Stage, GridStage.ClientWidth]));
    C('resize-stage-cols-exact', Need_Stage = GridStage.ClientWidth,
      Format('cols=%d client=%d', [Need_Stage, GridStage.ClientWidth]));
    C('resize-field-cols-fit', Need_Field <= GridField.ClientWidth,
      Format('cols=%d client=%d', [Need_Field, GridField.ClientWidth]));
    C('resize-field-cols-exact', Need_Field = GridField.ClientWidth,
      Format('cols=%d client=%d', [Need_Field, GridField.ClientWidth]));
    C('resize-both-visible', (GridStage.Height > 100) and (GridField.Height > 100),
      Format('%d/%d', [GridStage.Height, GridField.Height]));
    C('resize-detail-visible', MemoDetail.Width > 230, IntToStr(MemoDetail.Width));
    C('resize-no-overlap', MemoDetail.Left >= GridField.Width,
      Format('%d vs %d', [MemoDetail.Left, GridField.Width]));
    C('resize-status-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('resize-kpi-visible', PKpi.Width = ClientWidth, IntToStr(PKpi.Width));
    C('resize-input-whole', MemoInput.Height >= 80, IntToStr(MemoInput.Height));
    C('resize-run-still-ok', (FEngine.Field_Count = 7) and (FEngine.Valid_Fails = 2),
      Format('%d/%d', [FEngine.Field_Count, FEngine.Valid_Fails]));
    EvidenceNote(Format('resize %dx%d: stage=%d/%d field=%d/%d',
      [W, H, Need_Stage, GridStage.ClientWidth, Need_Field, GridField.ClientWidth]));
    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('resize.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('resize');
end;

initialization

end.
