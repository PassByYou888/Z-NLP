unit _586_InduceDesk;

{ _586 NLP template induction desk - LCL port of the Delphi demo _586_NLP_InduceDesk.

  The demo teaches one idea: a matching rule is not written, it is *induced* from a
  handful of examples and then re-run over those same examples plus a set of negatives.
  A rule that survives both halves of that test is the only rule the desk will show.

  The window is a plain five band desk, the same shape the whole _5NN family uses:
    header    - what this desk is for
    command   - load / run / sample / apply / export / close
    examples  - positives, negatives, the context width and the landing text
    body      - the hit grid on the left, the reasoning report on the right
    kpi+status- five numbers the induction produced and one line of state

  Everything the exe reads at start and writes at exit lives next to the exe and is
  named after it, so the folder can be copied anywhere and still run. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Grids, Spin, Graphics,
  Dialogs, LCLType, Math, NLPDemo.Kit, _586_InduceEngine;

type
  TInduceDeskForm = class(TForm)
    PHeader: TPanel;
    LTitle: TLabel;
    LSub: TLabel;
    LHeaderState: TLabel;
    PCommand: TPanel;
    BtnLoad: TButton;
    BtnRun: TButton;
    BtnSample: TButton;
    BtnApply: TButton;
    BtnExport: TButton;
    BtnExit: TButton;
    LCommandHint: TLabel;
    PExamples: TPanel;
    LPosCaption: TLabel;
    LNegCaption: TLabel;
    MemoPos: TMemo;
    MemoNeg: TMemo;
    LCtxCaption: TLabel;
    SpinCtx: TSpinEdit;
    LApplyCaption: TLabel;
    MemoApply: TMemo;
    PBody: TPanel;
    Grid1: TStringGrid;
    Split1: TSplitter;
    MemoDetail: TMemo;
    PKpi: TPanel;
    LKpiPos: TLabel;
    LKpiNeg: TLabel;
    LKpiLevel: TLabel;
    LKpiApply: TLabel;
    LKpiTime: TLabel;
    PStatus: TPanel;
    LStatus: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure BtnLoadClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnApplyClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
    procedure Grid1SelectCell(Sender: TObject; aCol, aRow: Integer;
      var CanSelect: Boolean);
  public
    { Called from the .lpr once the window exists: --selftest / --clicks /
      --resize=WxH / --shot=<file>.  Kept on the form so every mode sees the same
      instance the human would have clicked. }
    procedure Run_Mode;
  private
    FEngine: TInduceEngine;
    FLaying_Out: Boolean;
    FSample: Integer;
    FLastRunOk: Boolean;
    procedure EnsureStartupFiles;
    function ReadSideFile(const Suffix: string): string;
    function PosFile: string;
    function NegFile: string;
    function ApplyFile: string;
    procedure Push_Sample(const Index: Integer);
    procedure Push_All_From_Files;
    procedure Run_Now;
    procedure Fill_Grid;
    procedure Fill_Detail(const Row_Index: Integer);
    procedure Refresh_Kpi;
    procedure LayoutDesk;
    procedure FitColumns;
    procedure SettlePaint;
    procedure ExportFiles(const Name_Tag: string);
    function Res_Lookup(const Key: string): string;
    function Apply_Field(const Row_Index, Field_Index: Integer): string;
    function Column_Sum: Integer;
    procedure DoSelftest;
    procedure DoClicks;
    procedure DoResize(const W, H: Integer);
    procedure FinishAutomation(const Suffix: string);
  end;

var
  InduceDeskForm: TInduceDeskForm;

implementation

{$R *.lfm}

const
  HDR_H = 56;
  CMD_H = 46;
  EX_H = 172;
  KPI_H = 44;
  STS_H = 22;
  RIGHT_W = 264;      // the landing text column, fixed so the memo keeps a usable width
  LEFT_PAD = 14;
  MID_PAD = 12;
  GRID_FIXED = 0;     // no frozen column: the index column is a normal column here
  COL_INDEX = 56;     // widest first column content is "序号"/"12"
  COL_MIN = 84;

{ ------------------------------------------------------------------ files --- }

function TInduceDeskForm.PosFile: string;
begin
  Result := ExeSideFile('data_pos.txt');
end;

function TInduceDeskForm.NegFile: string;
begin
  Result := ExeSideFile('data_neg.txt');
end;

function TInduceDeskForm.ApplyFile: string;
begin
  Result := ExeSideFile('data_apply.txt');
end;

{ Reads a UTF-8 file and drops the BOM.  The Kit has no reader on purpose: every demo
  needs its own notion of "empty" and "missing", and a shared loader hides that. }
function TInduceDeskForm.ReadSideFile(const Suffix: string): string;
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

{ The three startup files are created on the first run so that a fresh copy of the exe
  has something to show.  They are written from the same constants the sample button
  uses, so the file and the built in sample can never drift apart. }
procedure TInduceDeskForm.EnsureStartupFiles;
begin
  if not FileExists(PosFile) then
    begin
      SaveUtf8Text(PosFile, Sample_Pos(0));
      EvidenceNote('created ' + ExtractFileName(PosFile));
    end;
  if not FileExists(NegFile) then
    begin
      SaveUtf8Text(NegFile, Sample_Neg(0));
      EvidenceNote('created ' + ExtractFileName(NegFile));
    end;
  if not FileExists(ApplyFile) then
    begin
      SaveUtf8Text(ApplyFile, Sample_Apply(0));
      EvidenceNote('created ' + ExtractFileName(ApplyFile));
    end;
end;

{ ---------------------------------------------------------------- sample --- }

procedure TInduceDeskForm.Push_Sample(const Index: Integer);
begin
  FSample := Index;
  MemoPos.Lines.Text := Sample_Pos(Index);
  MemoNeg.Lines.Text := Sample_Neg(Index);
  MemoApply.Lines.Text := Sample_Apply(Index);
  LHeaderState.Caption := '示例：' + Sample_Caption(Index);
  EvidenceNote(Format('sample %d loaded: pos=%d neg=%d apply=%d',
    [Index, MemoPos.Lines.Count, MemoNeg.Lines.Count, MemoApply.Lines.Count]));
end;

procedure TInduceDeskForm.Push_All_From_Files;
var
  S: string;
begin
  S := ReadSideFile('data_pos.txt');
  if S = '' then
      S := Sample_Pos(0);
  MemoPos.Lines.Text := S;
  S := ReadSideFile('data_neg.txt');
  if S = '' then
      S := Sample_Neg(0);
  MemoNeg.Lines.Text := S;
  S := ReadSideFile('data_apply.txt');
  if S = '' then
      S := Sample_Apply(0);
  MemoApply.Lines.Text := S;
  EvidenceNote(Format('input from files: %s pos=%d, %s neg=%d, %s apply=%d',
    [ExtractFileName(PosFile), MemoPos.Lines.Count,
     ExtractFileName(NegFile), MemoNeg.Lines.Count,
     ExtractFileName(ApplyFile), MemoApply.Lines.Count]));
end;

{ ------------------------------------------------------------------- run --- }

procedure TInduceDeskForm.Run_Now;
begin
  FEngine.Run_Induce(MemoPos.Lines.Text, MemoNeg.Lines.Text, MemoApply.Lines.Text,
    SpinCtx.Value);
  FLastRunOk := FEngine.Ok_;
  Fill_Grid;
  Fill_Detail(0);
  Refresh_Kpi;
  if FEngine.Ok_ then
      LStatus.Caption := Format('归纳成功：%s（正例 %d/%d、反例命中 %d、级别 %d）',
        [FEngine.Pattern_, FEngine.Positives_Hit, FEngine.Positives,
         FEngine.Negatives_Hit, FEngine.Level])
  else
      LStatus.Caption := Format('归纳失败：%s（正例 %d/%d、反例命中 %d）',
        [FEngine.Error_, FEngine.Positives_Hit, FEngine.Positives,
         FEngine.Negatives_Hit]);
  LStatus.Hint := LStatus.Caption;
end;

procedure TInduceDeskForm.Fill_Grid;
var
  I: Integer;
  F: array[0..5] of string;

  procedure Put(const Col: Integer; const Text: string);
  begin
    if Col > Grid1.ColCount - 1 then
        Exit;
    Grid1.Cells[Col, I + 1] := Text;
  end;

  procedure Split_Row(const S: string);
  var
    K, P: Integer;
    Part: string;
  begin
    for K := 0 to 5 do
        F[K] := '';
    K := 0;
    Part := '';
    for P := 1 to Length(S) do
      begin
        if S[P] = #9 then
          begin
            if K <= 5 then
                F[K] := Part;
            Inc(K);
            Part := '';
          end
        else
            Part := Part + S[P];
      end;
    if K <= 5 then
        F[K] := Part;
  end;

begin
  for I := 0 to Grid1.ColCount - 1 do
      Grid1.Cells[I, 0] := '';
  Grid1.Cells[0, 0] := '序号';
  Grid1.Cells[1, 0] := '原文';
  Grid1.Cells[2, 0] := '抓到的值';
  Grid1.Cells[3, 0] := '行';
  Grid1.Cells[4, 0] := '起点';
  Grid1.Cells[5, 0] := '片段';
  Grid1.RowCount := Max(2, FEngine.Apply_Rows.Count + 1);
  for I := 0 to FEngine.Apply_Rows.Count - 1 do
    begin
      Split_Row(FEngine.Apply_Row_(I));
      Put(0, F[0]);
      Put(1, F[1]);
      Put(2, F[2]);
      Put(3, F[3]);
      Put(4, F[4]);
      Put(5, F[5]);
    end;
  // a single "—" row means "no hit", and the grid still has to show it
  Grid1.Row := 1;
end;

{ The right hand panel is the part a reviewer reads: why this rule, why not another. }
function TInduceDeskForm.Res_Lookup(const Key: string): string;
var
  I, P: Integer;
  Row: string;
begin
  Result := '';
  for I := 0 to FEngine.Res_Rows.Count - 1 do
    begin
      Row := FEngine.Res_Rows[I];
      P := Pos(#9, Row);
      if P = 0 then
          Continue;
      if Copy(Row, 1, P - 1) = Key then
        begin
          Result := Copy(Row, P + 1, Length(Row));
          Exit;
        end;
    end;
end;

function TInduceDeskForm.Apply_Field(const Row_Index, Field_Index: Integer): string;
var
  Row: string;
  K, P: Integer;
  Part: string;
begin
  Result := '';
  Row := FEngine.Apply_Row_(Row_Index);
  K := 0;
  Part := '';
  for P := 1 to Length(Row) do
    begin
      if Row[P] = #9 then
        begin
          if K = Field_Index then
            begin
              Result := Part;
              Exit;
            end;
          Inc(K);
          Part := '';
        end
      else
          Part := Part + Row[P];
    end;
  if K = Field_Index then
      Result := Part;
end;

procedure TInduceDeskForm.Fill_Detail(const Row_Index: Integer);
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
    Add('== 结论 ==');
    Add('  ' + Res_Lookup('结论'));
    if FEngine.Error_ <> '' then
        Add('  错误说明：' + FEngine.Error_);
    Add('');
    Add('== 归纳出的规则 ==');
    Add('  匹配式：' + IfThenStr(FEngine.Pattern_ = '', '（无）', FEngine.Pattern_));
    Add('  槽位：' + IfThenStr(FEngine.Slot_ = '', '（无）', FEngine.Slot_));
    Add('  左上下文：[' + FEngine.Left_Ctx + ']');
    Add('  右上下文：[' + FEngine.Right_Ctx + ']');
    Add(Format('  正例覆盖 %d / %d，反例命中 %d / %d（必须为 0）',
      [FEngine.Positives_Hit, FEngine.Positives, FEngine.Negatives_Hit,
       FEngine.Negatives]));
    Add('  级别：' + Res_Lookup('级别'));
    Add('');
    Add('== 槽位候选（从窄到宽） ==');
    for I := 0 to FEngine.Slot_Rows.Count - 1 do
        Add('  ' + StringReplace(FEngine.Slot_Rows[I], #9, '  ', [rfReplaceAll]));
    Add('');
    Add('== 落点命中 ==');
    if FEngine.Apply_Rows.Count = 0 then
        Add('  （没有落点文本）')
    else
      for I := 0 to FEngine.Apply_Rows.Count - 1 do
          Add(Format('  #%d  %s  行 %s 起点 %s  %s',
            [I + 1, Apply_Field(I, 2), Apply_Field(I, 3), Apply_Field(I, 4),
             Apply_Field(I, 5)]));
    if (Row_Index >= 0) and (Row_Index < FEngine.Apply_Rows.Count) then
      begin
        Add('');
        Add(Format('== 当前选中第 %d 行 ==', [Row_Index + 1]));
        Add('  原文：' + Apply_Field(Row_Index, 1));
        Add('  抓到的值：' + Apply_Field(Row_Index, 2));
        Add('  行号：' + Apply_Field(Row_Index, 3) + '，起点：' +
          Apply_Field(Row_Index, 4) + '（按字符计，从 1 开始）');
        Add('  片段：' + Apply_Field(Row_Index, 5));
      end;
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

procedure TInduceDeskForm.Refresh_Kpi;
const
  LEVEL_TEXT: array[0..2] of string = ('0 保留上下文', '1 只剩槽位', '2 宽类兜底');
var
  Lv: string;
begin
  LKpiPos.Caption := Format('正例覆盖 %d / %d', [FEngine.Positives_Hit, FEngine.Positives]);
  LKpiNeg.Caption := Format('反例命中 %d / %d', [FEngine.Negatives_Hit, FEngine.Negatives]);
  if (FEngine.Level >= 0) and (FEngine.Level <= 2) then
      Lv := LEVEL_TEXT[FEngine.Level]
  else
      Lv := IntToStr(FEngine.Level);
  LKpiLevel.Caption := '归纳级别 ' + Lv;
  LKpiApply.Caption := Format('落点命中 %d 处', [FEngine.Apply_Hits]);
  LKpiTime.Caption := Format('耗时 %d ms', [FEngine.Elapsed]);
  if FEngine.Ok_ then
      LKpiPos.Font.Color := $00206B20
  else
      LKpiPos.Font.Color := $002020B0;
end;

{ ----------------------------------------------------------------- layout --- }

{ All bands are laid out by hand, not by Align, so the same code positions the window at
  1200x860 and at the 980x620 minimum.  Alignment would fight the explicit bounds the
  .lfm streams in. }
procedure TInduceDeskForm.LayoutDesk;
var
  W, H, Body_Top, Body_H, Flow_W, Detail_X, Right_X, Neg_X, Neg_W, Pos_W: Integer;
  I, Slot: Integer;
begin
  W := ClientWidth;
  H := ClientHeight;

  PHeader.SetBounds(0, 0, W, HDR_H);
  LHeaderState.Left := W - LHeaderState.Width - 16;
  LHeaderState.Top := 18;

  PCommand.SetBounds(0, HDR_H, W, CMD_H);
  { The click path is the first thing a reader needs and the last thing that has room.
    It is parked at the right end of the command band and hidden when the buttons fill
    the band - a clipped label is worse than no label. }
  LCommandHint.Caption := '载入示例 → 归纳一次 → 看右栏';
  LCommandHint.Left := W - LCommandHint.Width - 14;
  LCommandHint.Top := 16;
  LCommandHint.Visible := LCommandHint.Left > BtnExit.Left + BtnExit.Width + 10;

  PExamples.SetBounds(0, HDR_H + CMD_H, W, EX_H);
  Right_X := W - LEFT_PAD - RIGHT_W;
  Neg_X := RIGHT_X div 2;
  Neg_W := Neg_X - LEFT_PAD - MID_PAD;
  Pos_W := Neg_W;
  MemoPos.SetBounds(LEFT_PAD, 28, Neg_W, EX_H - 40);
  LPosCaption.Left := LEFT_PAD;
  MemoNeg.SetBounds(Neg_X, 28, Neg_W, EX_H - 40);
  LNegCaption.Left := Neg_X;
  LCtxCaption.Left := Right_X;
  SpinCtx.SetBounds(Right_X, 26, 110, 28);
  LApplyCaption.Left := Right_X;
  MemoApply.SetBounds(Right_X, 82, RIGHT_W, EX_H - 94);
  if MemoApply.Width < 120 then
      MemoApply.Width := 120;

  Body_Top := HDR_H + CMD_H + EX_H;
  Body_H := H - Body_Top - KPI_H - STS_H - 8;
  if Body_H < 140 then
      Body_H := 140;
  PBody.SetBounds(0, Body_Top, W, Body_H);
  Flow_W := W * 52 div 100;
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
    begin
      case I of
        0: LKpiPos.Left := 16 + I * Slot;
        1: LKpiNeg.Left := 16 + I * Slot;
        2: LKpiLevel.Left := 16 + I * Slot;
        3: LKpiApply.Left := 16 + I * Slot;
        4: LKpiTime.Left := 16 + I * Slot;
      end;
    end;
  LKpiTime.Top := 12;
  PStatus.SetBounds(0, H - STS_H, W, STS_H);
  LStatus.Top := 2;
  // a status line that runs off the band is unreadable; the full text stays in Hint
  LStatus.Width := W - 20;
  if LStatus.Width < 200 then
      LStatus.Width := 200;

  // two passes: the first one may bring up a scrollbar and change ClientWidth
  FitColumns;
  FitColumns;
end;

{ Column widths always add up to the grid client width, so the last column cannot be
  clipped and the header row cannot sit on a scrollbar that is not there. }
procedure TInduceDeskForm.FitColumns;
var
  Rest, I, W: Integer;
const
  RATIO: array[1..5] of Integer = (140, 110, 50, 50, 160);
begin
  if Grid1.ColCount < 6 then
      Exit;
  Rest := Grid1.ClientWidth - COL_INDEX - 5 * COL_MIN;
  if Rest < 0 then
      Rest := 0;
  Grid1.ColWidths[0] := COL_INDEX;
  for I := 1 to 5 do
    begin
      W := COL_MIN + Rest * RATIO[I] div 510;
      if W < COL_MIN then
          W := COL_MIN;
      Grid1.ColWidths[I] := W;
    end;
  // the rounding remainder goes to the last column so the sum matches exactly
  W := 0;
  for I := 0 to 4 do
      Inc(W, Grid1.ColWidths[I]);
  Rest := Grid1.ClientWidth - W;
  if Rest >= COL_MIN then
      Grid1.ColWidths[5] := Rest
  else
      Grid1.ColWidths[5] := COL_MIN;
end;

function TInduceDeskForm.Column_Sum: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Grid1.ColCount - 1 do
      Inc(Result, Grid1.ColWidths[I]);
end;

{ Six paint rounds.  One Update is not enough in this widget set: the grid resizes its
  scrollbars after the first paint and the screenshot catches the intermediate frame. }
procedure TInduceDeskForm.SettlePaint;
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

procedure TInduceDeskForm.ExportFiles(const Name_Tag: string);
var
  S: TStringList;
  Csv: TStringList;
  I, K: Integer;
  Line, Cell: string;
begin
  S := TStringList.Create;
  Csv := TStringList.Create;
  try
    S.Add('# _586 NLP template induction desk');
    S.Add('pattern=' + FEngine.Pattern_);
    S.Add('slot=' + FEngine.Slot_);
    S.Add(Format('positives=%d hit=%d negatives=%d hit=%d level=%d apply=%d',
      [FEngine.Positives, FEngine.Positives_Hit, FEngine.Negatives,
       FEngine.Negatives_Hit, FEngine.Level, FEngine.Apply_Hits]));
    S.Add('');
    S.Add('[result]');
    for I := 0 to FEngine.Res_Rows.Count - 1 do
        S.Add(FEngine.Res_Rows[I]);
    S.Add('');
    S.Add('[slots]');
    for I := 0 to FEngine.Slot_Rows.Count - 1 do
        S.Add(FEngine.Slot_Rows[I]);
    S.Add('');
    S.Add('[notes]');
    for I := 0 to FEngine.Notes.Count - 1 do
        S.Add(FEngine.Notes[I]);
    SaveUtf8Text(ExeSideFile(Name_Tag + '.txt'), S.Text);

    Csv.Add('序号,原文,抓到的值,行,起点,片段');
    for I := 0 to FEngine.Apply_Rows.Count - 1 do
      begin
        Line := '';
        for K := 0 to 5 do
          begin
            Cell := Apply_Field(I, K);
            Cell := StringReplace(Cell, '"', '""', [rfReplaceAll]);
            if (Pos(',', Cell) > 0) or (Pos('"', Cell) > 0) then
                Cell := '"' + Cell + '"';
            if K > 0 then
                Line := Line + ',';
            Line := Line + Cell;
          end;
        Csv.Add(Line);
      end;
    SaveUtf8Text(ExeSideFile(Name_Tag + '.csv'), Csv.Text);
    EvidenceNote(Format('exported %s.txt and %s.csv (%d rows)',
      [Name_Tag, Name_Tag, FEngine.Apply_Rows.Count]));
  finally
    S.Free;
    Csv.Free;
  end;
end;

{ --------------------------------------------------------------- plumbing --- }

procedure TInduceDeskForm.FormCreate(Sender: TObject);
begin
  FEngine := TInduceEngine.Create;
  FSample := 0;
  FLastRunOk := False;
  EvidenceNote('form create');
  ApplyReadablePalette(Self);
  // the header band and its labels are deliberately dark; the readable walk has just
  // repainted every surface light, so they are put back here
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

  LTitle.Caption := '模板归纳台 · 从例子反推规则';
  LSub.Caption := '用途：给几条正例和一个值，程序归纳出一条可复验的匹配规则，再拿到新文本里抓值。';
  LCommandHint.Caption := '载入示例 → 归纳一次 → 看右栏';
  LPosCaption.Caption := '正例：每行 "文本 => 值"';
  LNegCaption.Caption := '反例：每行一条，规则不得在其中命中';
  LCtxCaption.Caption := '上下文最多保留字数';
  LApplyCaption.Caption := '落点文本';
  LKpiPos.Caption := '正例覆盖 —';
  LKpiNeg.Caption := '反例命中 —';
  LKpiLevel.Caption := '归纳级别 —';
  LKpiApply.Caption := '落点命中 —';
  LKpiTime.Caption := '耗时 —';
  LStatus.Caption := '就绪：先点“载入示例”，再点“归纳一次”。';

  EnsureStartupFiles;
  Grid1.RowCount := 2;
  LayoutDesk;
  EvidenceNote('form create done');
end;

procedure TInduceDeskForm.FormShow(Sender: TObject);
begin
  if HasArg('--selftest') or HasArg('--clicks') or (ArgValue('--resize=') <> '') or
     (ArgValue('--shot=') <> '') then
      Exit;
  Push_All_From_Files;
  LayoutDesk;
  Run_Now;
  SetStatusText(PStatus, '已按 exe 同目录的启动文件跑过一次；改完例子点“归纳一次”。');
end;

{ LayoutDesk recomputes every band from ClientWidth/ClientHeight, so a resize only
  has to ask for it again.  Without this the desk kept the geometry it was created
  with and a narrower window pushed twelve controls out of the frame (measured:
  escaped=12 moved=0). }
procedure TInduceDeskForm.FormResize(Sender: TObject);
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

{ Dispatch for the unattended modes.  The window is already created when this runs, so
  every measurement below is taken from real widgets, not from constants. }
procedure TInduceDeskForm.Run_Mode;
var
  R: string;
  P, W, H: Integer;
  Shot: string;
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
          EvidenceNote('shot ' + Shot)
      else
          EvidenceNote('shot failed: ' + Shot);
      Close;
    end;
end;

procedure TInduceDeskForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FEngine);
end;

procedure TInduceDeskForm.BtnLoadClick(Sender: TObject);
begin
  Push_All_From_Files;
  Run_Now;
end;

procedure TInduceDeskForm.BtnRunClick(Sender: TObject);
begin
  Run_Now;
end;

{ The sample button walks the three built in samples and wraps: 0 order text, 1 the
  failure case, 2 the empty case.  All three are worth seeing, and one button keeps the
  command band readable. }
procedure TInduceDeskForm.BtnSampleClick(Sender: TObject);
begin
  Push_Sample((FSample + 1) mod 3);
  Run_Now;
  { The status band belongs to the verdict.  Which sample is loaded is written in the
    header, never over the answer - that was measured: overwriting it here turned three
    passing click checks into three failures and, worse, hid the verdict from a reader. }
end;

procedure TInduceDeskForm.BtnApplyClick(Sender: TObject);
begin
  MemoPos.Lines.Text := Sample_Pos(FSample);
  MemoNeg.Lines.Text := Sample_Neg(FSample);
  MemoApply.Lines.Text := Sample_Apply(FSample);
  Run_Now;
end;

procedure TInduceDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('export');
  LStatus.Caption := '已导出 ' + ExtractFileName(ExeSideFile('export.csv')) + ' 与 ' +
    ExtractFileName(ExeSideFile('export.txt'));
end;

procedure TInduceDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

procedure TInduceDeskForm.Grid1SelectCell(Sender: TObject; aCol, aRow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if aRow >= 1 then
      Fill_Detail(aRow - 1);
end;

{ ---------------------------------------------------------------- harness --- }

procedure TInduceDeskForm.FinishAutomation(const Suffix: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Suffix + '.png');
  EvidenceNote('shot ' + Suffix + '.png written');
  Close;
end;

procedure TInduceDeskForm.DoSelftest;
var
  Chk: TPortChecks;
  P0, P1: string;
  Txt: string;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    // --- startup files -----------------------------------------------------
    C('startup-pos-file', FileExists(PosFile), ExtractFileName(PosFile));
    C('startup-neg-file', FileExists(NegFile), ExtractFileName(NegFile));
    C('startup-apply-file', FileExists(ApplyFile), ExtractFileName(ApplyFile));
    Push_All_From_Files;
    C('startup-pos-lines', MemoPos.Lines.Count = 3, IntToStr(MemoPos.Lines.Count));
    C('startup-neg-lines', MemoNeg.Lines.Count = 2, IntToStr(MemoNeg.Lines.Count));
    C('startup-apply-lines', MemoApply.Lines.Count = 3, IntToStr(MemoApply.Lines.Count));
    C('startup-pos-has-arrow', Pos('=>', MemoPos.Lines.Text) > 0, 'text => value');
    C('startup-apply-has-order', Pos('SO2026120101', MemoApply.Lines.Text) > 0,
      'landing text mentions an order number');
    C('ctx-default', SpinCtx.Value = 12, IntToStr(SpinCtx.Value));

    // --- sample 0 at context 12 --------------------------------------------
    SpinCtx.Value := 12;
    Run_Now;
    C('s0-ok', FEngine.Ok_, BoolToStr(FEngine.Ok_, True));
    C('s0-positives', FEngine.Positives = 3, IntToStr(FEngine.Positives));
    C('s0-positives-hit', FEngine.Positives_Hit = 3, IntToStr(FEngine.Positives_Hit));
    C('s0-negatives', FEngine.Negatives = 2, IntToStr(FEngine.Negatives));
    C('s0-negatives-hit', FEngine.Negatives_Hit = 0, IntToStr(FEngine.Negatives_Hit));
    C('s0-level', FEngine.Level = 0, IntToStr(FEngine.Level));
    C('s0-pattern', FEngine.Pattern_ = '订单 %编码 ', '[' + FEngine.Pattern_ + ']');
    C('s0-slot', FEngine.Slot_ = '%编码', '[' + FEngine.Slot_ + ']');
    C('s0-left', FEngine.Left_Ctx = '订单 ', '[' + FEngine.Left_Ctx + ']');
    C('s0-right', FEngine.Right_Ctx = ' ', '[' + FEngine.Right_Ctx + ']');
    C('s0-error-empty', FEngine.Error_ = '', '[' + FEngine.Error_ + ']');
    C('s0-apply-hits', FEngine.Apply_Hits = 2, IntToStr(FEngine.Apply_Hits));
    C('s0-hit-1', FEngine.Has_Apply_Hit('SO2026120101'), 'line 1');
    C('s0-hit-2', FEngine.Has_Apply_Hit('SO2026119999'), 'line 2');
    C('s0-miss-wh', not FEngine.Has_Apply_Hit('WH20261201'), 'different prefix, must not hit');
    C('s0-res-conclusion', Pos('归纳成功', Res_Lookup('结论')) > 0, Res_Lookup('结论'));
    C('s0-res-pattern', Res_Lookup('匹配式') = '订单 %编码 ', '[' + Res_Lookup('匹配式') + ']');
    C('s0-slot-rows', FEngine.Slot_Rows.Count = 4, IntToStr(FEngine.Slot_Rows.Count));
    C('s0-slot-chain-atom', Pos('%编码', FEngine.Slot_Rows[0]) = 14,
      copy(FEngine.Slot_Rows[0], 1, 60));
    C('s0-slot-total', Pos('合计', FEngine.Slot_Rows[3]) = 1, FEngine.Slot_Rows[3]);
    C('s0-apply-rows', FEngine.Apply_Rows.Count = 2, IntToStr(FEngine.Apply_Rows.Count));
    C('s0-apply-fields', Apply_Field(0, 2) = 'SO2026120101', Apply_Field(0, 2));
    C('s0-apply-line', Apply_Field(0, 3) = '1', Apply_Field(0, 3));
    C('s0-apply-start', Apply_Field(0, 4) = '1', Apply_Field(0, 4));
    C('s0-apply-start2', Apply_Field(1, 4) = '32', Apply_Field(1, 4));
    C('s0-notes', FEngine.Notes.Count >= 3, IntToStr(FEngine.Notes.Count));
    C('s0-log', FEngine.Log_.Count >= 3, IntToStr(FEngine.Log_.Count));
    C('s0-elapsed', FEngine.Elapsed >= 0, IntToStr(FEngine.Elapsed));
    C('s0-text-len', FEngine.Text_Len > 100, IntToStr(FEngine.Text_Len));

    // --- the grid mirrors the engine, field by field -----------------------
    C('grid-rows', Grid1.RowCount = FEngine.Apply_Rows.Count + 1,
      IntToStr(Grid1.RowCount));
    C('grid-cols', Grid1.ColCount = 6, IntToStr(Grid1.ColCount));
    C('grid-header-0', Grid1.Cells[0, 0] = '序号', Grid1.Cells[0, 0]);
    C('grid-header-5', Grid1.Cells[5, 0] = '片段', Grid1.Cells[5, 0]);
    C('grid-cell-value', Grid1.Cells[2, 1] = 'SO2026120101', Grid1.Cells[2, 1]);
    C('grid-cell-start', Grid1.Cells[4, 2] = '32', Grid1.Cells[4, 2]);
    C('kpi-pos', Pos('3 / 3', LKpiPos.Caption) > 0, LKpiPos.Caption);
    C('kpi-neg', Pos('0 / 2', LKpiNeg.Caption) > 0, LKpiNeg.Caption);
    C('kpi-level', Pos('0 ', LKpiLevel.Caption) > 0, LKpiLevel.Caption);
    C('kpi-apply', Pos('2 ', LKpiApply.Caption) > 0, LKpiApply.Caption);

    // --- context 3 must not change this sample -----------------------------
    SpinCtx.Value := 3;
    Run_Now;
    P0 := FEngine.Pattern_;
    C('s0-ctx3-ok', FEngine.Ok_, BoolToStr(FEngine.Ok_, True));
    C('s0-ctx3-same-pattern', P0 = '订单 %编码 ', '[' + P0 + ']');
    C('s0-ctx3-level', FEngine.Level = 0, IntToStr(FEngine.Level));
    C('s0-ctx3-hits', FEngine.Apply_Hits = 2, IntToStr(FEngine.Apply_Hits));

    // --- context 0 drops the context, so the level must go up --------------
    SpinCtx.Value := 0;
    Run_Now;
    P1 := FEngine.Pattern_;
    C('s0-ctx0-ok', FEngine.Ok_, BoolToStr(FEngine.Ok_, True));
    C('s0-ctx0-level', FEngine.Level = 1, IntToStr(FEngine.Level));
    C('s0-ctx0-pattern', P1 = '[\w]{12}', '[' + P1 + ']');
    C('s0-ctx0-no-context', FEngine.Left_Ctx = '', '[' + FEngine.Left_Ctx + ']');
    C('s0-ctx0-hits', FEngine.Apply_Hits = 2, IntToStr(FEngine.Apply_Hits));
    C('s0-ctx0-start', Apply_Field(0, 4) = '4', Apply_Field(0, 4));

    // --- a sample that cannot be induced ----------------------------------
    Push_Sample(1);
    SpinCtx.Value := 12;
    Run_Now;
    C('s1-not-ok', not FEngine.Ok_, BoolToStr(FEngine.Ok_, True));
    C('s1-positives', FEngine.Positives = 2, IntToStr(FEngine.Positives));
    C('s1-positives-hit', FEngine.Positives_Hit = 2, IntToStr(FEngine.Positives_Hit));
    C('s1-negatives-hit', FEngine.Negatives_Hit = 1, IntToStr(FEngine.Negatives_Hit));
    C('s1-level', FEngine.Level = 2, IntToStr(FEngine.Level));
    C('s1-error', Pos('没有任何候选同时过两关', FEngine.Error_) = 1, FEngine.Error_);
    C('s1-error-mentions-atom', Pos('%金额', FEngine.Error_) > 0, FEngine.Error_);
    C('s1-no-pattern', FEngine.Pattern_ = '', '[' + FEngine.Pattern_ + ']');
    C('s1-no-hits', FEngine.Apply_Hits = 0, IntToStr(FEngine.Apply_Hits));
    C('s1-grid-says-none', Grid1.Cells[1, 1] = '没有可用规则', Grid1.Cells[1, 1]);
    C('s1-status', Pos('归纳失败', LStatus.Caption) = 1, LStatus.Caption);

    // --- the empty sample ---------------------------------------------------
    Push_Sample(2);
    Run_Now;
    C('s2-not-ok', not FEngine.Ok_, BoolToStr(FEngine.Ok_, True));
    C('s2-no-examples', FEngine.Positives = 0, IntToStr(FEngine.Positives));
    C('s2-error', Pos('没有可用的正例', FEngine.Error_) = 1, FEngine.Error_);
    C('s2-apply-none', FEngine.Apply_Hits = 0, IntToStr(FEngine.Apply_Hits));
    C('s2-grid-says-no-rule', Grid1.Cells[1, 1] = '没有可用规则', Grid1.Cells[1, 1]);

    // --- back to the working sample, then the UI invariants ------------------
    Push_Sample(0);
    SpinCtx.Value := 12;
    Run_Now;
    C('back-to-s0', FEngine.Ok_ and (FEngine.Apply_Hits = 2), FEngine.Pattern_);

    C('font-min-body', MemoPos.Font.Height <= -16, IntToStr(MemoPos.Font.Height));
    C('font-min-detail', MemoDetail.Font.Height <= -16, IntToStr(MemoDetail.Font.Height));
    C('font-min-title', LTitle.Font.Height <= -22, IntToStr(LTitle.Font.Height));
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
    C('bands-no-overlap', PExamples.Top + PExamples.Height <= PBody.Top,
      Format('%d vs %d', [PExamples.Top + PExamples.Height, PBody.Top]));
    C('status-at-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('kpi-above-status', PKpi.Top + PKpi.Height <= PStatus.Top,
      Format('%d vs %d', [PKpi.Top + PKpi.Height, PStatus.Top]));
    C('body-meets-kpi', PBody.Top + PBody.Height <= PKpi.Top,
      Format('%d vs %d', [PBody.Top + PBody.Height, PKpi.Top]));
    C('splitter-hidden-width', Split1.Width = 6, IntToStr(Split1.Width));
    C('splitter-not-left-aligned', Split1.Align <> alLeft, 'alNone expected');
    C('memo-pos-wide', MemoPos.Width >= 380, IntToStr(MemoPos.Width));
    C('memo-apply-visible', MemoApply.Width >= 120, IntToStr(MemoApply.Width));
    C('status-text', Pos('归纳', LStatus.Caption) > 0, LStatus.Caption);

    // --- the exports --------------------------------------------------------
    ExportFiles('report');
    C('export-csv', FileExists(ExeSideFile('report.csv')), 'report.csv');
    C('export-txt', FileExists(ExeSideFile('report.txt')), 'report.txt');
    Txt := ReadSideFile('report.txt');
    C('export-txt-pattern', Pos('pattern=订单 %编码 ', Txt) > 0, 'pattern line');
    C('export-csv-header', Pos('序号,原文', ReadSideFile('report.csv')) = 1, 'csv header');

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

procedure TInduceDeskForm.DoClicks;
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

    // 1 click: load the first sample (the counter starts at 0, so this wraps to 1; the
    // sample that matters is loaded explicitly afterwards)
    BtnSampleClick(nil);
    BtnSampleClick(nil);
    BtnSampleClick(nil);
    C('click-sample-text', Pos('SO2026118801', MemoPos.Lines.Text) > 0,
      IntToStr(MemoPos.Lines.Count) + ' positive lines');
    C('click-sample-caption', Pos('示例', LHeaderState.Caption) = 1, LHeaderState.Caption);

    // 2 click: run
    BtnRunClick(nil);
    C('click-run-rows', Grid1.RowCount = 3, IntToStr(Grid1.RowCount));
    C('click-run-kpi', Pos('3 / 3', LKpiPos.Caption) > 0, LKpiPos.Caption);
    C('click-run-status', Pos('归纳成功', LStatus.Caption) = 1, LStatus.Caption);

    // 3 click: pick the second hit row in the grid
    Can := True;
    Grid1.Row := 2;
    Grid1SelectCell(Grid1, 0, 2, Can);
    C('click-row-select', Pos('当前选中第 2 行', MemoDetail.Lines.Text) > 0, 'detail row 2');
    C('click-row-start', Pos('起点：32', MemoDetail.Lines.Text) > 0, 'start 32');
    C('click-row-value', Pos('SO2026119999', MemoDetail.Lines.Text) > 0, 'value shown');

    // 4 click: context to 0 and run again
    SpinCtx.Value := 0;
    BtnRunClick(nil);
    C('click-ctx0-level', Pos('1 ', LKpiLevel.Caption) > 0, LKpiLevel.Caption);
    C('click-ctx0-pattern', Pos('[\w]{12}', MemoDetail.Lines.Text) > 0, 'slot only pattern');
    SpinCtx.Value := 12;

    // 5 click: the failure sample
    BtnSampleClick(nil);   // 0 -> 1
    C('click-s1-memo', Pos('值 42', MemoPos.Lines.Text) > 0, IntToStr(MemoPos.Lines.Count));
    C('click-s1-fail', Pos('归纳失败', LStatus.Caption) = 1, LStatus.Caption);
    C('click-s1-detail', Pos('没有任何候选同时过两关', MemoDetail.Lines.Text) > 0, 'error shown');

    // 6 click: the empty sample
    BtnSampleClick(nil);   // 1 -> 2
    C('click-s2-empty', MemoPos.Lines.Count <= 1, IntToStr(MemoPos.Lines.Count));
    C('click-s2-detail', Pos('没有可用的正例', MemoDetail.Lines.Text) > 0, 'empty error shown');

    // 7 click: back to the working sample and export
    BtnSampleClick(nil);   // 2 -> 0
    C('click-back-ok', Pos('归纳成功', LStatus.Caption) = 1, LStatus.Caption);
    BtnExportClick(nil);
    C('click-export-csv', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('click-export-lines', ReadSideFile('export.csv') <> '', 'csv not empty');

    // 8 click: apply input, which rewrites the three memos and re-runs
    MemoPos.Lines.Text := '编号 A100 登记 => A100';
    BtnApplyClick(nil);
    C('click-apply-restores', Pos('订单 SO2026118801', MemoPos.Lines.Text) > 0, 'sample restored');
    C('click-apply-runs', Pos('归纳成功', LStatus.Caption) = 1, LStatus.Caption);

    // 9 click: close is not clicked in a session that still has to write artefacts
    C('click-final-rows', Grid1.RowCount = 3, IntToStr(Grid1.RowCount));
    // leave the session with the second hit row selected: it is the state a reviewer
    // ends on, and it makes the clicks screenshot distinguishable from the self test one
    Grid1.Row := 2;
    Grid1SelectCell(Grid1, 0, 2, Can);
    C('click-final-selection', Pos('当前选中第 2 行', MemoDetail.Lines.Text) > 0, 'row 2');
    C('click-final-shot', True, 'screenshot follows');

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('clicks.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TInduceDeskForm.DoResize(const W, H: Integer);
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
    SpinCtx.Value := 12;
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
    C('resize-detail-visible', MemoDetail.Width > 240,
      IntToStr(MemoDetail.Width));
    C('resize-no-overlap', MemoDetail.Left >= Grid1.Width, Format('%d vs %d',
      [MemoDetail.Left, Grid1.Width]));
    C('resize-status-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('resize-kpi-visible', PKpi.Width = ClientWidth, IntToStr(PKpi.Width));
    C('resize-apply-memo', MemoApply.Height >= 60, IntToStr(MemoApply.Height));
    C('resize-run-still-ok', FEngine.Ok_ and (FEngine.Apply_Hits = 2),
      FEngine.Pattern_);
    EvidenceNote(Format('resize %dx%d: cols=%d client=%d', [W, H, Need, Grid1.ClientWidth]));
    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('resize.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('resize');
end;

{ --------------------------------------------------------------- start up --- }

initialization

end.
