unit _587_OrderDesk;

{ _587 NLP order audit desk - LCL port of the Delphi demo _587_NLP_OrderDesk.

  The desk reads one order: a head of "label:value" lines and a body table.  Every item
  row is judged as quantity * price, and the head total is judged against the sum of the
  rows, so a single edited number cannot hide behind eight legal ones.

  Engine note: the Delphi version reads the body through Z.NLP.Parse.Table, which cannot be
  used under FPC 3.2.2 (porting KB, defect 58).  The table scanner is re implemented in
  _587_OrderEngine.pas for the three shapes an order actually arrives in: markdown pipes,
  commas and tabs.

  Everything the exe reads at start and writes at exit lives next to the exe and is named
  after it. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Grids, Graphics, Dialogs,
  LCLType, Math, StrUtils, NLPDemo.Kit, _587_OrderEngine;

type
  TOrderDeskForm = class(TForm)
    PHeader: TPanel;
    LTitle: TLabel;
    LSub: TLabel;
    LHeaderState: TLabel;
    PCommand: TPanel;
    BtnLoad: TButton;
    BtnRun: TButton;
    BtnSample: TButton;
    BtnExport: TButton;
    BtnExit: TButton;
    LCommandHint: TLabel;
    PInput: TPanel;
    LInputCaption: TLabel;
    MemoInput: TMemo;
    PBody: TPanel;
    Grid1: TStringGrid;
    Split1: TSplitter;
    MemoDetail: TMemo;
    PKpi: TPanel;
    LKpiItems: TLabel;
    LKpiSum: TLabel;
    LKpiHead: TLabel;
    LKpiDiff: TLabel;
    LKpiCheck: TLabel;
    PStatus: TPanel;
    LStatus: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure BtnLoadClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
    procedure Grid1SelectCell(Sender: TObject; aCol, aRow: Integer;
      var CanSelect: Boolean);
  public
    procedure Run_Mode;
  private
    FEngine: TOrderEngine;
    FSample: Integer;
    FLaying_Out: Boolean;
    function ReadSideFile(const Suffix: string): string;
    function DataFile: string;
    procedure EnsureStartupFile;
    procedure Push_Sample(const Index: Integer);
    procedure Push_From_File;
    procedure Run_Now;
    procedure Fill_Grid;
    procedure Fill_Detail(const Row_Index: Integer);
    procedure Refresh_Kpi;
    procedure LayoutDesk;
    procedure FitColumns;
    procedure SettlePaint;
    procedure ExportFiles(const Name_Tag: string);
    function Column_Sum: Integer;
    procedure DoSelftest;
    procedure DoClicks;
    procedure DoResize(const W, H: Integer);
    procedure FinishAutomation(const Suffix: string);
  end;

var
  OrderDeskForm: TOrderDeskForm;

implementation

{$R *.lfm}

const
  HDR_H = 56;
  CMD_H = 46;
  IN_H = 150;
  KPI_H = 44;
  STS_H = 22;
  COL_LINE = 56;
  COL_MIN = 72;

{ ------------------------------------------------------------------- files --- }

function TOrderDeskForm.DataFile: string;
begin
  Result := ExeSideFile('data_order.txt');
end;

function TOrderDeskForm.ReadSideFile(const Suffix: string): string;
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

procedure TOrderDeskForm.EnsureStartupFile;
begin
  if not FileExists(DataFile) then
    begin
      SaveUtf8Text(DataFile, Sample_Order(0));
      EvidenceNote('created ' + ExtractFileName(DataFile));
    end;
end;

{ ------------------------------------------------------------------ sample --- }

procedure TOrderDeskForm.Push_Sample(const Index: Integer);
begin
  FSample := Index;
  MemoInput.Lines.Text := Sample_Order(Index);
  LHeaderState.Caption := Sample_Caption(Index);
  EvidenceNote(Format('sample %d loaded: %d lines', [Index, MemoInput.Lines.Count]));
end;

procedure TOrderDeskForm.Push_From_File;
var
  S: string;
begin
  S := ReadSideFile('data_order.txt');
  if S = '' then
      S := Sample_Order(0);
  MemoInput.Lines.Text := S;
  EvidenceNote(Format('input from %s: %d chars', [ExtractFileName(DataFile), Length(S)]));
end;

{ --------------------------------------------------------------------- run --- }

procedure TOrderDeskForm.Run_Now;
begin
  FEngine.Run_Parse(MemoInput.Lines.Text);
  Fill_Grid;
  Fill_Detail(0);
  Refresh_Kpi;
  if FEngine.Check_Fail = 0 then
      LStatus.Caption := Format('核对通过：%d 行明细，明细之和 %.2f = 抬头合计 %.2f，%d 条不变量全部通过',
        [FEngine.Item_Count, FEngine.Sum_Value, FEngine.Head_Value,
         FEngine.Check_Pass])
  else
      LStatus.Caption := Format('核对未过：%d 条不变量里 %d 条不通过（差额 %.2f 元）',
        [FEngine.Check_Pass + FEngine.Check_Fail, FEngine.Check_Fail,
         FEngine.Diff_Value]);
  LStatus.Hint := LStatus.Caption;
end;

procedure TOrderDeskForm.Fill_Grid;
var
  I, J: Integer;
  Head: array[0..5] of string;
begin
  Head[0] := '行';
  Head[1] := '品名';
  Head[2] := '数量';
  Head[3] := '单价';
  Head[4] := '金额';
  Head[5] := '判定';
  for J := 0 to 5 do
      Grid1.Cells[J, 0] := Head[J];
  Grid1.RowCount := Max(2, FEngine.Item_Count + 1);
  for I := 0 to FEngine.Item_Count - 1 do
    begin
      Grid1.Cells[0, I + 1] := FEngine.Item_Field(I, 0);
      Grid1.Cells[1, I + 1] := FEngine.Item_Field(I, 1);
      Grid1.Cells[2, I + 1] := FormatFloat('0.####', StrToFloatDef(FEngine.Item_Field(I, 2), 0));
      Grid1.Cells[3, I + 1] := FormatFloat('#,##0.00', StrToFloatDef(FEngine.Item_Field(I, 3), 0));
      Grid1.Cells[4, I + 1] := FormatFloat('#,##0.00', StrToFloatDef(FEngine.Item_Field(I, 4), 0));
      // the engine writes a whole sentence; the column has room for the verdict only
      if FEngine.Item_Field(I, 6) = '对得上' then
          Grid1.Cells[5, I + 1] := '对得上'
      else
          Grid1.Cells[5, I + 1] := '金额不符';
    end;
  Grid1.Row := 1;
end;

procedure TOrderDeskForm.Fill_Detail(const Row_Index: Integer);
var
  S: TStringList;
  I: Integer;

  procedure Add(const Text: string);
  begin
    S.Add(Text);
  end;

begin
  S := TStringList.Create;
  try
    Add('== 抬头字段 ==');
    for I := 0 to FEngine.Field_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Field_Rows[I], #9, '：', [rfReplaceAll]));
    Add('');
    Add('== 明细（' + FEngine.Table_Note + '） ==');
    for I := 0 to FEngine.Item_Count - 1 do
        Add(Format('  第 %s 行  %s  数量 %s × 单价 %s = %s，单据 %s  → %s',
          [FEngine.Item_Field(I, 0), FEngine.Item_Field(I, 1),
           FEngine.Item_Field(I, 2), FEngine.Item_Field(I, 3),
           FEngine.Item_Field(I, 5), FEngine.Item_Field(I, 4),
           FEngine.Item_Field(I, 6)]));
    Add('');
    Add('== 不变量 ==');
    for I := 0 to FEngine.Check_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Check_Rows[I], #9, ' · ', [rfReplaceAll]));
    Add('');
    if (Row_Index >= 0) and (Row_Index < FEngine.Item_Count) then
      begin
        Add(Format('== 当前选中第 %d 行 ==', [Row_Index + 1]));
        Add('  品名：' + FEngine.Item_Field(Row_Index, 1));
        Add('  原文行号：' + FEngine.Item_Field(Row_Index, 0));
        Add(Format('  数量 %s × 单价 %s = %s',
          [FEngine.Item_Field(Row_Index, 2), FEngine.Item_Field(Row_Index, 3),
           FEngine.Item_Field(Row_Index, 5)]));
        Add(Format('  单据金额 %s，判定：%s',
          [FEngine.Item_Field(Row_Index, 4), FEngine.Item_Field(Row_Index, 6)]));
        Add('');
      end;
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

procedure TOrderDeskForm.Refresh_Kpi;
begin
  LKpiItems.Caption := Format('明细行数 %d 行', [FEngine.Item_Count]);
  LKpiSum.Caption := Format('明细之和 %s', [FormatFloat('#,##0.00', FEngine.Sum_Value)]);
  LKpiHead.Caption := Format('抬头合计 %s', [FormatFloat('#,##0.00', FEngine.Head_Value)]);
  LKpiDiff.Caption := Format('合计差额 %s', [FormatFloat('0.00', FEngine.Diff_Value)]);
  LKpiCheck.Caption := Format('校验 %d 通过 / %d 未过',
    [FEngine.Check_Pass, FEngine.Check_Fail]);
  if FEngine.Check_Fail = 0 then
      LKpiDiff.Font.Color := $00206B20
  else
      LKpiDiff.Font.Color := $002020B0;
end;

{ ------------------------------------------------------------------ layout --- }

procedure TOrderDeskForm.LayoutDesk;
var
  W, H, Body_Top, Body_H, Flow_W, Detail_X, Slot, I: Integer;
begin
  W := ClientWidth;
  H := ClientHeight;

  PHeader.SetBounds(0, 0, W, HDR_H);
  LHeaderState.Left := W - LHeaderState.Width - 16;
  LHeaderState.Top := 18;

  PCommand.SetBounds(0, HDR_H, W, CMD_H);
  LCommandHint.Caption := '载入示例 → 运行核对 → 看明细与右栏';
  LCommandHint.Left := W - LCommandHint.Width - 14;
  LCommandHint.Top := 16;
  LCommandHint.Visible := LCommandHint.Left > BtnExit.Left + BtnExit.Width + 10;

  PInput.SetBounds(0, HDR_H + CMD_H, W, IN_H);
  MemoInput.SetBounds(14, 26, W - 28, IN_H - 32);

  Body_Top := HDR_H + CMD_H + IN_H;
  Body_H := H - Body_Top - KPI_H - STS_H - 8;
  if Body_H < 140 then
      Body_H := 140;
  PBody.SetBounds(0, Body_Top, W, Body_H);
  Flow_W := W * 54 div 100;
  if Flow_W > W - 260 then
      Flow_W := W - 260;
  if Flow_W < 380 then
      Flow_W := 380;
  Grid1.SetBounds(0, 0, Flow_W, Body_H);
  Split1.SetBounds(Flow_W, 0, 6, Body_H);
  Detail_X := Flow_W + 6;
  MemoDetail.SetBounds(Detail_X, 0, W - Detail_X, Body_H);

  PKpi.SetBounds(0, H - STS_H - KPI_H, W, KPI_H);
  Slot := (W - 32) div 5;
  for I := 0 to 4 do
      case I of
        0: LKpiItems.Left := 16 + I * Slot;
        1: LKpiSum.Left := 16 + I * Slot;
        2: LKpiHead.Left := 16 + I * Slot;
        3: LKpiDiff.Left := 16 + I * Slot;
        4: LKpiCheck.Left := 16 + I * Slot;
      end;
  PStatus.SetBounds(0, H - STS_H, W, STS_H);
  LStatus.Top := 2;
  LStatus.Width := W - 20;
  if LStatus.Width < 200 then
      LStatus.Width := 200;

  FitColumns;
  FitColumns;
end;

procedure TOrderDeskForm.FitColumns;
var
  Rest, I, W: Integer;
const
  RATIO: array[1..5] of Integer = (230, 60, 85, 95, 165);
begin
  if Grid1.ColCount < 6 then
      Exit;
  Rest := Grid1.ClientWidth - COL_LINE - 5 * COL_MIN;
  if Rest < 0 then
      Rest := 0;
  Grid1.ColWidths[0] := COL_LINE;
  for I := 1 to 5 do
    begin
      W := COL_MIN + Rest * RATIO[I] div 635;
      if W < COL_MIN then
          W := COL_MIN;
      Grid1.ColWidths[I] := W;
    end;
  W := 0;
  for I := 0 to 4 do
      Inc(W, Grid1.ColWidths[I]);
  Rest := Grid1.ClientWidth - W;
  if Rest >= COL_MIN then
      Grid1.ColWidths[5] := Rest
  else
      Grid1.ColWidths[5] := COL_MIN;
end;

function TOrderDeskForm.Column_Sum: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Grid1.ColCount - 1 do
      Inc(Result, Grid1.ColWidths[I]);
end;

procedure TOrderDeskForm.SettlePaint;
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

procedure TOrderDeskForm.ExportFiles(const Name_Tag: string);
var
  Csv, Txt: TStringList;
  I, J: Integer;
  Line, Cell: string;
begin
  Csv := TStringList.Create;
  Txt := TStringList.Create;
  try
    Csv.Add('行,品名,数量,单价,金额,判定');
    for I := 0 to FEngine.Item_Count - 1 do
      begin
        Line := '';
        for J := 0 to 5 do
          begin
            Cell := Grid1.Cells[J, I + 1];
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

    Txt.Add('# _587 NLP order audit desk');
    Txt.Add(Format('table=%s items=%d sum=%.2f head=%.2f diff=%.2f pass=%d fail=%d',
      [FEngine.Table_Note, FEngine.Item_Count, FEngine.Sum_Value, FEngine.Head_Value,
       FEngine.Diff_Value, FEngine.Check_Pass, FEngine.Check_Fail]));
    Txt.Add('');
    Txt.Add('[fields]');
    for I := 0 to FEngine.Field_Rows.Count - 1 do
        Txt.Add(FEngine.Field_Rows[I]);
    Txt.Add('');
    Txt.Add('[checks]');
    for I := 0 to FEngine.Check_Rows.Count - 1 do
        Txt.Add(FEngine.Check_Rows[I]);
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

procedure TOrderDeskForm.FormCreate(Sender: TObject);
begin
  FEngine := TOrderEngine.Create;
  FEngine.Tol := 0.011;
  FSample := 0;
  EvidenceNote('form create');
  ApplyReadablePalette(Self);
  PHeader.Color := 2960685;
  PHeader.ParentBackground := False;
  LTitle.Font.Color := clWhite;
  LSub.Font.Color := $00E0E0E0;
  LHeaderState.Font.Color := $00E0E0E0;
  PKpi.Color := 15790320;
  PKpi.ParentBackground := False;
  PStatus.Color := 16448250;
  PStatus.ParentBackground := False;
  MemoDetail.Color := 16316664;

  LTitle.Caption := '订单金额核对台';
  LSub.Caption := '用途：先认结构，再看值，抬头合计、明细逐行相乘、两者对账，只要有一处对不上就点名。';
  LInputCaption.Caption := '单据文本：抬头一行一个"标签：值"，空一行后接明细表';
  LCommandHint.Caption := '载入示例 → 运行核对 → 看明细与右栏';
  LKpiItems.Caption := '明细行数 —';
  LKpiSum.Caption := '明细之和 —';
  LKpiHead.Caption := '抬头合计 —';
  LKpiDiff.Caption := '合计差额 —';
  LKpiCheck.Caption := '校验 —';
  LStatus.Caption := '就绪：先点"载入示例"，再点"运行核对"。';

  EnsureStartupFile;
  Grid1.RowCount := 2;
  LayoutDesk;
  EvidenceNote('form create done');
end;

procedure TOrderDeskForm.FormShow(Sender: TObject);
begin
  if HasArg('--selftest') or HasArg('--clicks') or (ArgValue('--resize=') <> '') or
     (ArgValue('--shot=') <> '') then
      Exit;
  Push_From_File;
  LayoutDesk;
  Run_Now;
end;

{ LayoutDesk recomputes every band from ClientWidth/ClientHeight, so it only has
  to be told when the window changed size.  Without this the desk was laid out
  once at creation and then stayed put while the window moved out from under it:
  dragging the edge left ten controls outside the frame. }
procedure TOrderDeskForm.FormResize(Sender: TObject);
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

procedure TOrderDeskForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FEngine);
end;

procedure TOrderDeskForm.BtnLoadClick(Sender: TObject);
begin
  Push_From_File;
  Run_Now;
end;

procedure TOrderDeskForm.BtnRunClick(Sender: TObject);
begin
  Run_Now;
end;

{ The sample button walks the three built in orders and wraps: 0 balanced markdown,
  1 one edited amount plus an impossible date, 2 a comma table without a delivery date.
  The status band keeps the verdict - provenance goes to the header. }
procedure TOrderDeskForm.BtnSampleClick(Sender: TObject);
begin
  Push_Sample((FSample + 1) mod 3);
  Run_Now;
end;

procedure TOrderDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('export');
  LStatus.Caption := '已导出 ' + ExtractFileName(ExeSideFile('export.csv'));
end;

procedure TOrderDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

procedure TOrderDeskForm.Grid1SelectCell(Sender: TObject; aCol, aRow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if aRow >= 1 then
      Fill_Detail(aRow - 1);
end;

procedure TOrderDeskForm.Run_Mode;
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

procedure TOrderDeskForm.FinishAutomation(const Suffix: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Suffix + '.png');
  EvidenceNote('shot ' + Suffix + '.png written');
  Close;
end;

procedure TOrderDeskForm.DoSelftest;
var
  Chk: TPortChecks;
  V: Double;
  Verdict: string;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    // --- the small parts first: a wrong number reader poisons every check above it ---
    C('num-plain', Order_Try_Num('400.00', V) and (Abs(V - 400) < 0.0001),
      FloatToStr(V));
    C('num-comma', Order_Try_Num('1,254.50', V) and (Abs(V - 1254.5) < 0.0001),
      FloatToStr(V));
    C('num-yuan', Order_Try_Num('1,254.50元', V) and (Abs(V - 1254.5) < 0.0001),
      FloatToStr(V));
    C('num-fullwidth-comma', Order_Try_Num('1，099.00元', V) and (Abs(V - 1099) < 0.0001),
      FloatToStr(V));
    C('num-rejects-text', not Order_Try_Num('成都高新物流', V), 'not a number');
    C('num-rejects-dash', not Order_Try_Num('-', V), 'a lone sign is not a number');
    C('date-ok', Order_Date_Real('2026-12-05', Verdict), Verdict);
    C('date-feb30', not Order_Date_Real('2026-02-30', Verdict), Verdict);
    C('date-feb30-reason', Pos('只有 28 天', Verdict) > 0, Verdict);
    C('date-leap', Order_Date_Real('2028-02-29', Verdict), Verdict);
    C('date-leap-bad', not Order_Date_Real('2027-02-29', Verdict), Verdict);
    C('date-slash', Order_Date_Real('2026/12/05', Verdict), Verdict);
    C('date-cn', Order_Date_Real('2026年12月5日', Verdict), Verdict);
    C('kind-order', Order_Kind_Of('SO2026118842') = '单号', Order_Kind_Of('SO2026118842'));
    C('kind-amount', Order_Kind_Of('1,254.50元') = '金额', Order_Kind_Of('1,254.50元'));
    C('kind-date', Order_Kind_Of('2026-11-28') = '日期', Order_Kind_Of('2026-11-28'));
    C('kind-text', Order_Kind_Of('成都锦江电子有限公司') = '文本',
      Order_Kind_Of('成都锦江电子有限公司'));

    // --- startup file ---
    C('startup-file', FileExists(DataFile), ExtractFileName(DataFile));
    Push_From_File;
    C('startup-lines', MemoInput.Lines.Count = 11, IntToStr(MemoInput.Lines.Count));
    C('startup-has-pipe', Pos('| 品名', MemoInput.Lines.Text) > 0, 'markdown header');

    // --- sample 0: the balanced order ---
    Push_Sample(0);
    Run_Now;
    C('s0-table-kind', FEngine.Table_Kind = 1, FEngine.Table_Note);
    C('s0-fields', FEngine.Field_Count = 5, IntToStr(FEngine.Field_Count));
    C('s0-items', FEngine.Item_Count = 3, IntToStr(FEngine.Item_Count));
    C('s0-sum', Abs(FEngine.Sum_Value - 1254.5) < 0.001,
      FormatFloat('0.00', FEngine.Sum_Value));
    C('s0-head', Abs(FEngine.Head_Value - 1254.5) < 0.001,
      FormatFloat('0.00', FEngine.Head_Value));
    C('s0-diff-zero', FEngine.Diff_Value < 0.001, FormatFloat('0.00', FEngine.Diff_Value));
    C('s0-checks-pass', (FEngine.Check_Pass = 6) and (FEngine.Check_Fail = 0),
      Format('%d/%d', [FEngine.Check_Pass, FEngine.Check_Fail]));
    C('s0-item0', FEngine.Item_Field(0, 1) = 'SMT 贴片机 X1', FEngine.Item_Field(0, 1));
    C('s0-item0-verdict', FEngine.Item_Field(0, 6) = '对得上', FEngine.Item_Field(0, 6));
    C('s0-item1-expected', FEngine.Item_Field(1, 5) = '300.00', FEngine.Item_Field(1, 5));
    C('s0-item2-line', FEngine.Item_Field(2, 0) = '11', FEngine.Item_Field(2, 0));
    C('s0-field-order', FEngine.Field_Value_('订单号') = 'SO2026118842',
      FEngine.Field_Value_('订单号'));
    C('s0-field-kind', FEngine.Field_Kind_('订单号') = '单号', FEngine.Field_Kind_('订单号'));
    C('s0-field-amount-kind', FEngine.Field_Kind_('合计') = '金额',
      FEngine.Field_Kind_('合计'));
    C('s0-check-total', FEngine.Check_Ok_('合计 = 明细之和'), FEngine.Check_Text_('合计 = 明细之和'));
    C('s0-check-date', FEngine.Check_Ok_('交货日期存在'), FEngine.Check_Text_('交货日期存在'));
    C('s0-check-order-no', FEngine.Check_Verdict_('订单号可读') = '通过',
      FEngine.Check_Verdict_('订单号可读'));
    C('s0-grid-rows', Grid1.RowCount = 4, IntToStr(Grid1.RowCount));
    C('s0-grid-cell', Grid1.Cells[1, 1] = 'SMT 贴片机 X1', Grid1.Cells[1, 1]);
    C('s0-grid-verdict', Grid1.Cells[5, 1] = '对得上', Grid1.Cells[5, 1]);
    C('s0-kpi-items', Pos('3 行', LKpiItems.Caption) > 0, LKpiItems.Caption);
    C('s0-kpi-diff', Pos('0.00', LKpiDiff.Caption) > 0, LKpiDiff.Caption);
    C('s0-status-ok', Pos('核对通过', LStatus.Caption) = 1, LStatus.Caption);

    // --- sample 1: one edited amount and an impossible date ---
    Push_Sample(1);
    Run_Now;
    C('s1-items', FEngine.Item_Count = 3, IntToStr(FEngine.Item_Count));
    C('s1-sum', Abs(FEngine.Sum_Value - 1214.5) < 0.001,
      FormatFloat('0.00', FEngine.Sum_Value));
    C('s1-head', Abs(FEngine.Head_Value - 1254.5) < 0.001,
      FormatFloat('0.00', FEngine.Head_Value));
    C('s1-diff', Abs(FEngine.Diff_Value - 40) < 0.001,
      FormatFloat('0.00', FEngine.Diff_Value));
    C('s1-row-verdict', Pos('金额不符', FEngine.Item_Field(1, 6)) = 1,
      FEngine.Item_Field(1, 6));
    C('s1-row-delta', Pos('-20.00', FEngine.Item_Field(1, 6)) > 0,
      FEngine.Item_Field(1, 6));
    C('s1-check-total-fails', not FEngine.Check_Ok_('合计 = 明细之和'),
      FEngine.Check_Text_('合计 = 明细之和'));
    C('s1-check-date-fails', not FEngine.Check_Ok_('交货日期存在'),
      FEngine.Check_Text_('交货日期存在'));
    C('s1-date-reason', Pos('没有 30 号', FEngine.Check_Text_('交货日期存在')) > 0,
      FEngine.Check_Text_('交货日期存在'));
    C('s1-fail-count', FEngine.Check_Fail = 2, IntToStr(FEngine.Check_Fail));
    C('s1-status-fail', Pos('核对未过', LStatus.Caption) = 1, LStatus.Caption);
    C('s1-grid-diff', Pos('40.00', LKpiDiff.Caption) > 0, LKpiDiff.Caption);

    // --- sample 2: a comma separated table, no delivery date ---
    Push_Sample(2);
    Run_Now;
    C('s2-table-kind', FEngine.Table_Kind = 2, FEngine.Table_Note);
    C('s2-fields', FEngine.Field_Count = 4, IntToStr(FEngine.Field_Count));
    C('s2-items', FEngine.Item_Count = 3, IntToStr(FEngine.Item_Count));
    C('s2-sum', Abs(FEngine.Sum_Value - 1099) < 0.001,
      FormatFloat('0.00', FEngine.Sum_Value));
    C('s2-diff-zero', FEngine.Diff_Value < 0.001, FormatFloat('0.00', FEngine.Diff_Value));
    C('s2-date-skipped', FEngine.Check_Verdict_('交货日期存在') = '跳过',
      FEngine.Check_Verdict_('交货日期存在'));
    C('s2-checks-pass', (FEngine.Check_Pass = 6) and (FEngine.Check_Fail = 0),
      Format('%d/%d', [FEngine.Check_Pass, FEngine.Check_Fail]));
    C('s2-item0', FEngine.Item_Field(0, 1) = '塑料托盘', FEngine.Item_Field(0, 1));
    C('s2-status-ok', Pos('核对通过', LStatus.Caption) = 1, LStatus.Caption);

    // --- back to the balanced order, then the UI invariants ---
    Push_Sample(0);
    Run_Now;
    C('back-to-s0', (FEngine.Item_Count = 3) and (FEngine.Check_Fail = 0),
      FormatFloat('0.00', FEngine.Sum_Value));

    C('font-min-input', MemoInput.Font.Height <= -16, IntToStr(MemoInput.Font.Height));
    C('font-min-detail', MemoDetail.Font.Height <= -16, IntToStr(MemoDetail.Font.Height));
    C('header-dark', PHeader.Color = 2960685, IntToStr(PHeader.Color));
    C('title-white', LTitle.Font.Color = clWhite, IntToStr(LTitle.Font.Color));
    C('detail-tinted', MemoDetail.Color = 16316664, IntToStr(MemoDetail.Color));

    LayoutDesk;
    C('cols-sum', Column_Sum = Grid1.ClientWidth,
      Format('%d vs %d', [Column_Sum, Grid1.ClientWidth]));
    C('cols-no-zero', Grid1.ColWidths[5] > 0, IntToStr(Grid1.ColWidths[5]));
    C('grid-above-zero', Grid1.Height > 140, IntToStr(Grid1.Height));
    C('detail-right-of-grid', MemoDetail.Left >= Grid1.Left + Grid1.Width,
      Format('%d vs %d', [MemoDetail.Left, Grid1.Left + Grid1.Width]));
    C('detail-fills-width', MemoDetail.Left + MemoDetail.Width = ClientWidth,
      Format('%d vs %d', [MemoDetail.Left + MemoDetail.Width, ClientWidth]));
    C('bands-no-overlap', PInput.Top + PInput.Height <= PBody.Top,
      Format('%d vs %d', [PInput.Top + PInput.Height, PBody.Top]));
    C('body-meets-kpi', PBody.Top + PBody.Height <= PKpi.Top,
      Format('%d vs %d', [PBody.Top + PBody.Height, PKpi.Top]));
    C('status-at-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('splitter-not-left-aligned', Split1.Align <> alLeft, 'alNone expected');
    C('input-wide', MemoInput.Width > 700, IntToStr(MemoInput.Width));

    // --- exports and the shot ---
    ExportFiles('report');
    C('export-csv', FileExists(ExeSideFile('report.csv')), 'report.csv');
    C('export-txt', FileExists(ExeSideFile('report.txt')), 'report.txt');
    C('export-csv-header', Pos('行,品名,数量,单价,金额,判定',
      ReadSideFile('report.csv')) = 1, 'csv header');
    C('export-csv-rows', Pos('SMT', ReadSideFile('report.csv')) > 0, 'first item row');

    LayoutDesk;
    SettlePaint;
    C('shot-selftest', SaveFormShot(Self, 'selftest.png'), 'selftest.png');

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('selftest.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('selftest');
end;

procedure TOrderDeskForm.DoClicks;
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

    // click 1..3: the sample button wraps; three clicks land back on the balanced order
    BtnSampleClick(nil);
    BtnSampleClick(nil);
    BtnSampleClick(nil);
    C('click-sample-markdown', Pos('| 品名', MemoInput.Lines.Text) > 0, 'markdown body');
    C('click-sample-caption', Pos('示例', LHeaderState.Caption) = 1, LHeaderState.Caption);

    // click 4: run
    BtnRunClick(nil);
    C('click-run-rows', Grid1.RowCount = 4, IntToStr(Grid1.RowCount));
    C('click-run-kpi', Pos('3 行', LKpiItems.Caption) > 0, LKpiItems.Caption);
    C('click-run-status', Pos('核对通过', LStatus.Caption) = 1, LStatus.Caption);

    // click 5: pick the second item row
    Can := True;
    Grid1.Row := 2;
    Grid1SelectCell(Grid1, 0, 2, Can);
    C('click-row-select', Pos('当前选中第 2 行', MemoDetail.Lines.Text) > 0, 'detail row 2');
    C('click-row-name', Pos('8mm 供料器', MemoDetail.Lines.Text) > 0, 'item name');
    C('click-row-math', Pos('300.00', MemoDetail.Lines.Text) > 0, 'qty x price');

    // click 6: the edited order
    BtnSampleClick(nil);
    C('click-s1-fail', Pos('核对未过', LStatus.Caption) = 1, LStatus.Caption);
    C('click-s1-detail', Pos('没有 30 号', MemoDetail.Lines.Text) > 0, 'date reason');
    C('click-s1-verdict', Grid1.Cells[5, 2] = '金额不符', Grid1.Cells[5, 2]);

    // click 7: the comma table
    BtnSampleClick(nil);
    C('click-s2-kind', Pos('逗号分隔表', MemoDetail.Lines.Text) > 0, 'table shape named');
    C('click-s2-skip', Pos('跳过', MemoDetail.Lines.Text) > 0, 'date skipped');

    // click 8: back to the balanced order and export
    BtnSampleClick(nil);
    C('click-back-ok', Pos('核对通过', LStatus.Caption) = 1, LStatus.Caption);
    BtnExportClick(nil);
    C('click-export', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('click-export-body', Pos('塑料', ReadSideFile('export.csv')) = 0, 'only the current order');

    // click 9: leave the session on the second row so the shot shows a selection
    Grid1.Row := 2;
    Grid1SelectCell(Grid1, 0, 2, Can);
    C('click-final-selection', Pos('当前选中第 2 行', MemoDetail.Lines.Text) > 0, 'row 2');
    C('click-final-rows', Grid1.RowCount = 4, IntToStr(Grid1.RowCount));

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('clicks.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TOrderDeskForm.DoResize(const W, H: Integer);
var
  Chk: TPortChecks;
  Need: Integer;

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
    Need := Column_Sum;
    C('resize-applied', (ClientWidth = W) and (ClientHeight = H),
      Format('%dx%d', [ClientWidth, ClientHeight]));
    C('resize-cols-fit', Need <= Grid1.ClientWidth,
      Format('cols=%d client=%d', [Need, Grid1.ClientWidth]));
    C('resize-cols-exact', Need = Grid1.ClientWidth,
      Format('cols=%d client=%d', [Need, Grid1.ClientWidth]));
    C('resize-grid-visible', (Grid1.Width > 300) and (Grid1.Height > 140),
      Format('%dx%d', [Grid1.Width, Grid1.Height]));
    C('resize-detail-visible', MemoDetail.Width > 240, IntToStr(MemoDetail.Width));
    C('resize-no-overlap', MemoDetail.Left >= Grid1.Width,
      Format('%d vs %d', [MemoDetail.Left, Grid1.Width]));
    C('resize-status-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('resize-kpi-visible', PKpi.Width = ClientWidth, IntToStr(PKpi.Width));
    C('resize-input-still-whole', MemoInput.Height >= 100, IntToStr(MemoInput.Height));
    C('resize-run-still-ok', (FEngine.Item_Count = 3) and (FEngine.Check_Fail = 0),
      FormatFloat('0.00', FEngine.Sum_Value));
    EvidenceNote(Format('resize %dx%d: cols=%d client=%d', [W, H, Need, Grid1.ClientWidth]));
    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('resize.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('resize');
end;

initialization

end.
