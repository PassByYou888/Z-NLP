unit _583_ParseDesk;

{
  _583_ParseDesk.pas - the window of demo 583 (NLP 解析知识台), Lazarus/LCL.

  Port of S:\NLP_Demo\_583_NLP_ParseLab (_583_DeskForm.pas + _583_DeskForm.dfm).
  The Delphi window owned a TStringGrid, an input memo, a detail memo, five KPI labels
  and a status bar; the same five bands are kept here, in the same order, because the
  source layout is what a user already knows:

      header    title, purpose line, what the descriptor claims
      command   load / parse / sample / apply rule / export / exit
      rule      one rule edit with the grammar hint next to it
      input     the text being analysed
      body      entity grid on the left, detail memo on the right, splitter between
      kpi       entity / field / table / rule / elapsed counters
      status    one trimmed status line

  Every path in this unit goes through NLPDemo.Kit: the exe folder plus the exe base
  name, so the exe and its side files can be copied anywhere together and still run.
  Nothing here reads or writes an absolute path.

  Automation, unchanged from the rest of the port:
      --selftest       run the acceptance ledger, write <exe>_selftest.txt, exit
      --clicks         seven fixed clicks, write <exe>_clicks.txt, exit
      --resize         resize to 980x620, write <exe>_resize.txt, exit
      --shot=<file>    capture the window, exit
  The three report modes also write a PNG next to their text file, so a reviewer can
  compare the numbers with the pixels.
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  Buttons, Grids, LCLType, LCLIntf,
  NLPDemo.Kit, _583_ParseEngine;

type
  TParseDeskForm = class(TForm)
    FHeader: TPanel;
    FTitle: TLabel;
    FSub: TLabel;
    FHeaderStat: TLabel;
    FCommand: TPanel;
    BtnLoad: TBitBtn;
    BtnRun: TBitBtn;
    BtnSample: TBitBtn;
    BtnRule: TBitBtn;
    BtnExport: TBitBtn;
    BtnExit: TBitBtn;
    FCommandHint: TLabel;
    FRuleBand: TPanel;
    FRuleCaption: TLabel;
    FRuleHint: TLabel;
    FEditRule: TEdit;
    FInputBand: TPanel;
    FInputCaption: TLabel;
    FInputMemo: TMemo;
    FBody: TPanel;
    FGrid: TStringGrid;
    FSplitter: TSplitter;
    FDetail: TMemo;
    FKPI: TPanel;
    FKpiEntity: TLabel;
    FKpiField: TLabel;
    FKpiTable: TLabel;
    FKpiRule: TLabel;
    FKpiTime: TLabel;
    FStatus: TPanel;
    FStatusText: TLabel;
    procedure DoFormCreate(Sender: TObject);
    procedure DoFormShow(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoGridSelectCell(Sender: TObject; ACol, ARow: Integer;
      var CanSelect: Boolean);
    procedure BtnLoadClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnRuleClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
  private
    FEngine: TParseEngine;
    FSample_Index: Integer;
    FAutomation: string;      // '' or the mode that started this run
    FShown: Boolean;
    FRule_Done: Boolean;
    procedure LayoutDesk;
    procedure FitColumns;
    procedure SettlePaint;
    procedure StartupInput;
    procedure RunParse(const Note: string);
    procedure RunRule;
    procedure RefreshView;
    function DetailText: string;
    function LayoutReport: string;
    procedure ExportFiles(const Tag: string);
    procedure RunSelfTest;
    procedure RunClicks;
    procedure RunResizeCheck;
    procedure FinishAutomation(const Mode: string);
  public
  end;

var
  ParseDeskForm: TParseDeskForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises
  EResNotFound at startup, which is exactly how this port failed once. }
{$R *.lfm}

const
  // Header drag, the same pair the Delphi window used.
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;
  BORDER_ = 6;

procedure TParseDeskForm.DoFormCreate(Sender: TObject);
begin
  { The .lpr owns EvidenceBegin and InstallCrashLog.  Calling them a second time here
    used to leave the run log truncated with only the project banner, which is what
    made an earlier crash look like a resource streaming fault.  One owner, one log. }
  EvidenceNote('start 583 parse desk');

  FEngine := TParseEngine.Create;
  FSample_Index := 0;
  FRule_Done := False;

  // The three body children are placed by LayoutDesk, so no alignment may interfere.
  FGrid.Align := alNone;
  FSplitter.Align := alNone;
  FDetail.Align := alNone;

  FGrid.ColCount := 5;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 2;
  FGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goColSizing, goRowSelect, goThumbTracking];
  FGrid.Cells[0, 0] := '类别';
  FGrid.Cells[1, 0] := '规范值';
  FGrid.Cells[2, 0] := '原文';
  FGrid.Cells[3, 0] := '行';
  FGrid.Cells[4, 0] := '位置';

  FEditRule.Text := '(?<金额>%amount)';

  StartupInput;
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  // The hint must not grow the band: it is one line of fixed height by design.
  FCommandHint.AutoSize := False;
  FSub.AutoSize := False;
  FHeaderStat.AutoSize := False;
  FRuleHint.AutoSize := False;
  FStatusText.AutoSize := False;
  LayoutDesk;
  RunParse('启动解析');
end;

{ StartupInput prefers a side file so a copy of exe + data runs anywhere, and falls back
  to the built in sample so the window is never empty on a fresh machine. }
procedure TParseDeskForm.StartupInput;
var
  Path_, All_: string;
  Fs: TFileStream;
  Buf: RawByteString;
  Size_: Int64;
begin
  Path_ := ExeSideFile('data_input.txt');
  if FileExists(Path_) then
    begin
      try
        Fs := TFileStream.Create(Path_, fmOpenRead or fmShareDenyNone);
        try
          Size_ := Fs.Size;
          if Size_ > 0 then
            begin
              SetLength(Buf, Size_);
              Fs.ReadBuffer(Buf[1], Size_);
              All_ := Buf;
              // A UTF-8 BOM in a hand edited file must not become a visible glyph.
              if (Length(All_) >= 3) and (All_[1] = #$EF) and (All_[2] = #$BB) and
                 (All_[3] = #$BF) then
                  All_ := Copy(All_, 4, MaxInt);
              FInputMemo.Text := StringReplace(All_, #13#10, #10, [rfReplaceAll]);
              FInputMemo.Text := StringReplace(FInputMemo.Text, #13, #10, [rfReplaceAll]);
              FInputMemo.Text := StringReplace(FInputMemo.Text, #10, #13#10, [rfReplaceAll]);
            end;
        finally
          Fs.Free;
        end;
      except
        FInputMemo.Text := Sample_Text(0);
      end;
      EvidenceNote('input from ' + ExtractFileName(Path_) + ' chars=' +
        IntToStr(Length(FInputMemo.Text)));
    end
  else
    begin
      FInputMemo.Text := Sample_Text(0);
      EvidenceNote('input from built in sample 0 chars=' + IntToStr(Length(FInputMemo.Text)));
    end;
end;

procedure TParseDeskForm.DoFormShow(Sender: TObject);
var
  Shot: string;
begin
  if FShown then
      Exit;
  FShown := True;
  LayoutDesk;

  if HasArg('--selftest') then
    begin
      FAutomation := 'selftest';
      RunSelfTest;
      Exit;
    end;
  if HasArg('--clicks') then
    begin
      FAutomation := 'clicks';
      RunClicks;
      Exit;
    end;
  if HasArg('--resize') then
    begin
      FAutomation := 'resize';
      RunResizeCheck;
      Exit;
    end;
  Shot := ArgValue('--shot=');
  if Shot <> '' then
    begin
      FAutomation := 'shot';
      Application.ProcessMessages;
      SaveFormPng(Self, Shot);
      EvidenceNote('shot ' + Shot);
      Close;
    end;
end;

procedure TParseDeskForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
var
  Note: string;
begin
  if FAutomation = '' then
    begin
      { Exit artefacts, all beside the exe and all carrying its prefix. }
      ExportFiles('parse');
      if SaveFormShot(Self, 'screen.png') then
          Note := 'exit artefacts: _parse.csv _parse.txt _screen.png'
      else
          Note := 'exit artefacts: _parse.csv _parse.txt (screen capture failed)';
      EvidenceNote(Note);
    end;
  EvidenceFinish;
  FreeAndNil(FEngine);
end;

procedure TParseDeskForm.DoFormResize(Sender: TObject);
begin
  if FShown then
      LayoutDesk;
end;

procedure TParseDeskForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      RunParse('F5 解析')
  else if (Key = Ord('R')) and (ssCtrl in Shift) then
      RunRule;
end;

procedure TParseDeskForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  // Dragging the band moves the window; anchors then keep every control in place.
  if Button = mbLeft then
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
end;

{ The five fixed bands are stacked by hand instead of by Align so the stacking is exact
  and can be asserted: header, command, rule, input, body (client), kpi, status. }
procedure TParseDeskForm.FitColumns;
var
  Rest, W0, W1, W2, W3, W4: Integer;
begin
  { Column widths depend on the grid's *client* width, and that width changes when the
    vertical scrollbar comes or goes, which happens whenever the entity count crosses the
    visible row count (18 rows vs 12 rows was enough to break the fit).  So this runs from
    LayoutDesk and again after every data refresh, never only once at startup. }
  W0 := 84;
  W3 := 56;
  W4 := 60;
  Rest := FGrid.ClientWidth - W0 - W3 - W4;
  if Rest < 240 then
      Rest := 240;
  W1 := Rest * 52 div 100;
  W2 := Rest - W1;
  FGrid.ColWidths[0] := W0;
  FGrid.ColWidths[1] := W1;
  FGrid.ColWidths[2] := W2;
  FGrid.ColWidths[3] := W3;
  FGrid.ColWidths[4] := W4;
end;

procedure TParseDeskForm.LayoutDesk;
var
  W, H, RightW, Avail: Integer;
begin
  if (FBody = nil) then
      Exit;
  W := ClientWidth;
  H := ClientHeight;

  FHeader.SetBounds(0, 0, W, 56);
  FCommand.SetBounds(0, FHeader.Top + FHeader.Height, W, 46);
  FRuleBand.SetBounds(0, FCommand.Top + FCommand.Height, W, 38);
  FInputBand.SetBounds(0, FRuleBand.Top + FRuleBand.Height, W, 148);
  FStatus.SetBounds(0, H - 22, W, 22);
  FKPI.SetBounds(0, FStatus.Top - 44, W, 44);
  FBody.SetBounds(0, FInputBand.Top + FInputBand.Height, W,
    FKPI.Top - (FInputBand.Top + FInputBand.Height));

  // header contents follow the width instead of a fixed pixel position
  FTitle.SetBounds(18, 4, 340, 30);
  FSub.SetBounds(18, 34, Max(200, W - 300), 18);
  FHeaderStat.SetBounds(Max(0, W - 260), 20, 240, 18);

  // command band: buttons stay left, the key hint rides the right edge
  FCommandHint.SetBounds(Max(0, W - 480), 14, 460, 18);
  FRuleBand.Height := 38;
  FRuleHint.SetBounds(Max(0, W - 620), 10, 600, 18);
  FEditRule.SetBounds(62, 6, Max(240, Min(480, W - 700)), 26);

  FInputCaption.SetBounds(16, 4, Max(200, W - 40), 18);
  FInputMemo.SetBounds(16, 24, Max(200, W - 32), Max(60, FInputBand.Height - 32));

  // body: entity grid on the left, detail memo pinned to the right of a splitter
  Avail := FBody.ClientWidth;
  RightW := Avail * 38 div 100;
  if RightW < 300 then
      RightW := 300;
  if RightW > Avail - 360 then
      RightW := Max(220, Avail - 360);
  FDetail.Width := RightW;
  FDetail.Left := Avail - RightW;
  FDetail.Top := 0;
  FDetail.Height := FBody.ClientHeight;
  FSplitter.Width := 6;
  FSplitter.Left := FDetail.Left - FSplitter.Width;
  FSplitter.Top := 0;
  FSplitter.Height := FBody.ClientHeight;
  FGrid.SetBounds(0, 0, Max(120, FSplitter.Left), FBody.ClientHeight);

  // grid columns: category / normalised / raw / line / offset, remainder to the raw column
  FitColumns;

  FStatusText.SetBounds(16, 2, Max(200, W - 32), 18);

  FKpiEntity.SetBounds(16, 12, Max(160, W div 5 - 16), 21);
  FKpiField.SetBounds(W div 5 + 16, 12, Max(150, W div 5 - 16), 21);
  FKpiTable.SetBounds(W * 2 div 5 + 16, 12, Max(180, W div 5 - 16), 21);
  FKpiRule.SetBounds(W * 3 div 5 + 16, 12, Max(160, W div 5 - 16), 21);
  FKpiTime.SetBounds(W * 4 div 5 + 16, 12, Max(150, W - W * 4 div 5 - 24), 21);

end;

function TParseDeskForm.LayoutReport: string;
var
  I, Sum: Integer;
  Split_OK, Stack_OK: Boolean;
begin
  Sum := 0;
  for I := 0 to FGrid.ColCount - 1 do
      Inc(Sum, FGrid.ColWidths[I]);
  Split_OK := (FSplitter.Left + FSplitter.Width = FDetail.Left) and
              (FDetail.Left + FDetail.Width = FBody.ClientWidth);
  Stack_OK := (FHeader.Top = 0) and
              (FCommand.Top = FHeader.Top + FHeader.Height) and
              (FRuleBand.Top = FCommand.Top + FCommand.Height) and
              (FInputBand.Top = FRuleBand.Top + FRuleBand.Height) and
              (FBody.Top = FInputBand.Top + FInputBand.Height) and
              (FBody.Top + FBody.Height = FKPI.Top) and
              (FKPI.Top + FKPI.Height = FStatus.Top) and
              (FStatus.Top + FStatus.Height = ClientHeight);
  Result :=
    Format('size=%dx%d', [ClientWidth, ClientHeight]) + sLineBreak +
    Format('body=%d grid=%d detail=%d splitter=%d',
      [FBody.ClientWidth, FGrid.Width, FDetail.Width, FSplitter.Width]) + sLineBreak +
    Format('cols=%d/%d/%d/%d/%d', [FGrid.ColWidths[0], FGrid.ColWidths[1],
      FGrid.ColWidths[2], FGrid.ColWidths[3], FGrid.ColWidths[4]]) + sLineBreak +
    Format('need=%d total=%d fits=%s', [FGrid.ClientWidth, Sum,
      IfThenStr(Sum = FGrid.ClientWidth, 'yes', 'no')]) + sLineBreak +
    Format('detail.fits=%s stack=%s', [IfThenStr(Split_OK, 'yes', 'no'),
      IfThenStr(Stack_OK, 'yes', 'no')]) + sLineBreak +
    Format('rows=%d', [FGrid.RowCount - 1]);
end;

procedure TParseDeskForm.RunParse(const Note: string);
var
  T0: Int64;
begin
  T0 := GetTickCount64;
  FEngine.Parse_All(FInputMemo.Text);
  RefreshView;
  SetStatusText(FStatus, Format('%s · 实体 %d 条 · 字段 %d/6 · 表格 %s · 规则 %s · %d ms',
    [Note, FEngine.Entity_Count, FEngine.Field_Hit, FEngine.Table_Kind_Text,
     IfThenStr(FEngine.Rule_Ok, IntToStr(FEngine.Rule_Matches) + ' 条', '未应用'),
     Integer(GetTickCount64 - T0)]));
  EvidenceNote(Format('parse chars=%d entities=%d fields=%d/%d table=%s rows=%d cols=%d',
    [FEngine.Text_Len, FEngine.Entity_Count, FEngine.Field_Hit,
     FEngine.Field_Hit + FEngine.Field_Missing, FEngine.Table_Kind_Text,
     FEngine.Table_Row_Count, FEngine.Table_Col_Count]));
end;

procedure TParseDeskForm.RunRule;
begin
  FEngine.Parse_Rule(FInputMemo.Text, FEditRule.Text);
  FRule_Done := True;
  RefreshView;
  SetStatusText(FStatus, Format('规则：%s · 命中 %d 条 · %s',
    [FEngine.Rule_Field, FEngine.Rule_Matches, FEngine.Rule_Message]));
  EvidenceNote(Format('rule "%s" ok=%s matches=%d msg=%s',
    [FEditRule.Text, BoolToStr(FEngine.Rule_Ok, True), FEngine.Rule_Matches,
     FEngine.Rule_Message]));
end;

procedure TParseDeskForm.RefreshView;
var
  I, N: Integer;
begin
  N := FEngine.Entity_Rows.Count;
  FGrid.RowCount := N + 1;
  for I := 0 to N - 1 do
    begin
      FGrid.Cells[0, I + 1] := FEngine.Entity_At(I).Kind_Name;
      FGrid.Cells[1, I + 1] := FEngine.Entity_At(I).Norm;
      FGrid.Cells[2, I + 1] := FEngine.Entity_At(I).Raw;
      FGrid.Cells[3, I + 1] := IntToStr(FEngine.Entity_At(I).Line);
      FGrid.Cells[4, I + 1] := IntToStr(FEngine.Entity_At(I).Pos_);
    end;
  if N = 0 then
      FGrid.Cells[0, 1] := '';   // RowCount is at least 2 so the grid keeps its body

  FDetail.Lines.BeginUpdate;
  try
    FDetail.Text := DetailText;
  finally
    FDetail.Lines.EndUpdate;
  end;

  FKpiEntity.Caption := Format('实体 %d 条', [FEngine.Entity_Count]);
  FKpiField.Caption := Format('字段 %d/6', [FEngine.Field_Hit]);
  if FEngine.Table_Row_Count > 0 then
      FKpiTable.Caption := Format('表格 %s %dx%d', [FEngine.Table_Kind_Text,
        FEngine.Table_Row_Count, FEngine.Table_Col_Count])
  else
      FKpiTable.Caption := '表格 无';
  if FRule_Done or FEngine.Rule_Ok then
      FKpiRule.Caption := Format('规则 %d 条', [FEngine.Rule_Matches])
  else
      FKpiRule.Caption := '规则 未应用';
  FKpiTime.Caption := Format('耗时 %d ms', [FEngine.Elapsed]);
  // the row count just changed, so the scrollbar state and therefore the grid's client
  // width may have changed with it; refit the columns against the width that is real now
  FitColumns;
end;

function TParseDeskForm.DetailText: string;
var
  L: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  try
    L.Add('【字段六格】 命中 ' + IntToStr(FEngine.Field_Hit) + ' / 缺失 ' +
      IntToStr(FEngine.Field_Missing));
    for I := 0 to FEngine.Field_Count - 1 do
      if FEngine.Field_At(I).Has_ then
          L.Add(Format('  %-6s %s   （行 %d 位置 %d）', [FEngine.Field_At(I).Name_,
            FEngine.Field_At(I).Norm, 0, FEngine.Field_At(I).Pos_]))
      else
          L.Add(Format('  %-6s 缺失', [FEngine.Field_At(I).Name_]));
    L.Add('');
    L.Add('【实体分布】 ' + FEngine.Kind_Summary);
    L.Add('');
    if FEngine.Table_Row_Count > 0 then
      begin
        L.Add(Format('【表格】 %s，%d 行 × %d 列，表头 %s',
          [FEngine.Table_Kind_Text, FEngine.Table_Row_Count, FEngine.Table_Col_Count,
           IfThenStr(FEngine.Table_Has_Header, '是', '否')]));
        for I := 0 to FEngine.Col_Count - 1 do
            L.Add(Format('  列 %d %-10s → %-7s %d/%d  例：%s',
              [I + 1, FEngine.Cols[I].Title, FEngine.Cols[I].Guess,
               FEngine.Cols[I].Hit, FEngine.Cols[I].Total, FEngine.Cols[I].Sample]));
      end
    else
        L.Add('【表格】 未识别到表格');
    L.Add('');
    L.Add('【自定义规则】 ' + FEditRule.Text);
    if FEngine.Rule_Ok then
        L.Add(Format('  捕获 %s · 命中 %d 条 · 第一值 %s',
          [FEngine.Rule_Field, FEngine.Rule_Matches, FEngine.Rule_Value]))
    else
        L.Add('  ' + FEngine.Rule_Message);
    L.Add('');
    L.Add('【解析日志】');
    for I := 0 to FEngine.Log_.Count - 1 do
        L.Add('  ' + FEngine.Log_[I]);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure TParseDeskForm.ExportFiles(const Tag: string);
var
  Csv, Txt: TStringList;
  I: Integer;
  Line_: TStringList;
begin
  Csv := TStringList.Create;
  Txt := TStringList.Create;
  Line_ := TStringList.Create;
  try
    Line_.Delimiter := #9;
    Line_.StrictDelimiter := True;
    Csv.Add('类别,规范值,原文,行,位置,数值');
    for I := 0 to FEngine.Entity_Rows.Count - 1 do
      begin
        Line_.DelimitedText := FEngine.Entity_Rows[I];
        Csv.Add(Grid_To_Csv(Line_, ','));
      end;
    Csv.Add('');
    Csv.Add('字段,状态,规范值,原文,位置,长度');
    for I := 0 to FEngine.Field_Rows.Count - 1 do
      begin
        Line_.DelimitedText := FEngine.Field_Rows[I];
        Csv.Add(Grid_To_Csv(Line_, ','));
      end;
    Csv.Add('');
    if FEngine.Table_Row_Count > 0 then
      begin
        Csv.Add('表格 ' + FEngine.Table_Kind_Text);
        for I := 0 to FEngine.Table_Rows.Count - 1 do
          begin
            Line_.DelimitedText := FEngine.Table_Rows[I];
            Csv.Add(Grid_To_Csv(Line_, ','));
          end;
        Csv.Add('');
        Csv.Add('列标题,语义,命中,样例');
        for I := 0 to FEngine.Col_Rows.Count - 1 do
          begin
            Line_.DelimitedText := FEngine.Col_Rows[I];
            Csv.Add(Grid_To_Csv(Line_, ','));
          end;
      end;
    if FEngine.Rule_Ok then
      begin
        Csv.Add('');
        Csv.Add('规则命中序号,捕获名,规范值,原文,行,位置');
        for I := 0 to FEngine.Rule_Rows.Count - 1 do
          begin
            Line_.DelimitedText := FEngine.Rule_Rows[I];
            Csv.Add(Grid_To_Csv(Line_, ','));
          end;
      end;

    Txt.Add('NLP 583 解析知识台 导出');
    Txt.Add('输入字符数: ' + IntToStr(FEngine.Text_Len));
    Txt.Add('实体: ' + IntToStr(FEngine.Entity_Count) + ' 条 · ' + FEngine.Kind_Summary);
    Txt.Add('去重隐藏: ' + IntToStr(FEngine.Merged_Count));
    Txt.Add('字段: ' + FEngine.Field_Text);
    Txt.Add('表格: ' + FEngine.Table_Kind_Text + ' ' + IntToStr(FEngine.Table_Row_Count) +
      'x' + IntToStr(FEngine.Table_Col_Count));
    Txt.Add('规则: ' + FEditRule.Text + ' ok=' + BoolToStr(FEngine.Rule_Ok, True) +
      ' 命中=' + IntToStr(FEngine.Rule_Matches) + ' ' + FEngine.Rule_Message);
    Txt.Add('');
    Txt.Add(DetailText);

    SaveUtf8Text(ExeSideFile(Tag + '.csv'), Csv.Text);
    SaveUtf8Text(ExeSideFile(Tag + '.txt'), Txt.Text);
  finally
    Csv.Free;
    Txt.Free;
    Line_.Free;
  end;
end;

procedure TParseDeskForm.BtnLoadClick(Sender: TObject);
var
  Path_: string;
  L: TStringList;
begin
  if not PickOpenFile(Self, '载入要解析的文本', '文本文件|*.txt;*.csv;*.md;*.log;*.json|所有文件|*.*',
    Path_) then
    begin
      SetStatusText(FStatus, '已取消载入');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(Path_);
    FInputMemo.Text := L.Text;
  finally
    L.Free;
  end;
  EvidenceNote('load ' + ExtractFileName(Path_));
  RunParse('载入 ' + ExtractFileName(Path_));
end;

procedure TParseDeskForm.BtnRunClick(Sender: TObject);
begin
  RunParse('解析');
end;

procedure TParseDeskForm.BtnSampleClick(Sender: TObject);
begin
  FSample_Index := (FSample_Index + 1) mod 4;
  FInputMemo.Text := Sample_Text(FSample_Index);
  EvidenceNote('sample ' + IntToStr(FSample_Index) + ' ' + Sample_Caption(FSample_Index));
  RunParse('示例 ' + Sample_Caption(FSample_Index));
end;

procedure TParseDeskForm.BtnRuleClick(Sender: TObject);
begin
  RunRule;
end;

procedure TParseDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('parse');
  SetStatusText(FStatus, '已导出 ' + ExeBase + '_parse.csv / ' + ExeBase + '_parse.txt');
  EvidenceNote('export parse.csv parse.txt');
end;

procedure TParseDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

procedure TParseDeskForm.DoGridSelectCell(Sender: TObject; ACol, ARow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (ARow >= 1) and (ARow <= FEngine.Entity_Count) then
      SetStatusText(FStatus, Format('第 %d 行：%s = %s（原文 %s，位置 %d）',
        [ARow, FEngine.Entity_At(ARow - 1).Kind_Name, FEngine.Entity_At(ARow - 1).Norm,
         FEngine.Entity_At(ARow - 1).Raw, FEngine.Entity_At(ARow - 1).Pos_]));
end;

{ --------------------------------------------------------------- automation --- }

procedure TParseDeskForm.SettlePaint;
var
  I: Integer;
begin
  { A capture taken straight out of OnShow returned one flat colour: the window had not
    been mapped or painted yet, and a launcher that starts the exe minimised keeps it that
    way.  Normalise the window state and pump the paint queue until the pixels exist. }
  WindowState := wsNormal;
  Visible := True;
  for I := 1 to 6 do
    begin
      Update;
      Repaint;
      Application.ProcessMessages;
      Sleep(25);
    end;
end;

procedure TParseDeskForm.FinishAutomation(const Mode: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Mode + '.png');
  EvidenceNote('automation ' + Mode + ' done');
  Close;
end;

procedure TParseDeskForm.RunClicks;
var
  L: TStringList;
  Rows_, Cur_, First_Kind, Rule_Count: Integer;
  Can_Sel: Boolean;
begin
  L := TStringList.Create;
  try
    L.Add('mode=clicks');
    L.Add('1 click 载入示例 -> sample=' + IntToStr(FSample_Index));
    BtnSampleClick(nil);
    L.Add('   entities=' + IntToStr(FEngine.Entity_Count) + ' table=' +
      FEngine.Table_Kind_Text);
    Rows_ := FGrid.RowCount - 1;
    L.Add('2 click 解析 -> rows=' + IntToStr(Rows_));
    BtnRunClick(nil);
    L.Add('   entities=' + IntToStr(FEngine.Entity_Count));
    L.Add('3 click 应用规则 -> rule=' + FEditRule.Text);
    BtnRuleClick(nil);
    Rule_Count := FEngine.Rule_Matches;
    L.Add('   matches=' + IntToStr(Rule_Count) + ' ok=' + BoolToStr(FEngine.Rule_Ok, True));
    L.Add('4 select grid cell row 2');
    Can_Sel := True;
    DoGridSelectCell(nil, 1, 2, Can_Sel);
    L.Add('   status=' + FStatusText.Caption);
    L.Add('5 click 载入示例 again -> sample=' + IntToStr((FSample_Index + 1) mod 4));
    BtnSampleClick(nil);
    First_Kind := 0;
    if FEngine.Entity_Count > 0 then
        First_Kind := FEngine.Entity_At(0).Pos_;
    L.Add('   first pos=' + IntToStr(First_Kind));
    L.Add('6 click 导出结果');
    BtnExportClick(nil);
    L.Add('   csv exists=' + BoolToStr(FileExists(ExeSideFile('parse.csv')), True));
    L.Add('7 read KPI labels');
    L.Add('   ' + FKpiEntity.Caption + ' | ' + FKpiField.Caption + ' | ' +
      FKpiTable.Caption + ' | ' + FKpiRule.Caption + ' | ' + FKpiTime.Caption);
    Cur_ := FEngine.Entity_Count;
    L.Add(Format('RESULT sample=%d rows=%d entities=%d rule=%d', [FSample_Index, Rows_,
      Cur_, Rule_Count]));
    L.Add(LayoutReport);
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TParseDeskForm.RunResizeCheck;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    Width := 980;
    Height := 620;
    LayoutDesk;
    Application.ProcessMessages;
    L.Add('mode=resize');
    L.Add(LayoutReport);
    L.Add('grid.first=' + FGrid.Cells[0, 0] + '/' + FGrid.Cells[1, 0]);
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  EvidenceNote('resize 980x620 ' + IntToStr(FGrid.ClientWidth));
  FinishAutomation('resize');
end;

procedure TParseDeskForm.RunSelfTest;
var
  C: TPortChecks;
  L: TStringList;
  E: TParseEngine;
  I, Rows_, Sum_: Integer;
  Report_: string;
begin
  C := TPortChecks.Create;
  L := TStringList.Create;
  E := FEngine;
  try
    E.Parse_All(Sample_Text(0));
    L.Add('=== sample 0 (工单) ===');
    for I := 0 to E.Entity_Rows.Count - 1 do
        L.Add('E|' + E.Entity_Rows[I]);
    for I := 0 to E.Field_Rows.Count - 1 do
        L.Add('F|' + E.Field_Rows[I]);
    for I := 0 to E.Log_.Count - 1 do
        L.Add('L|' + E.Log_[I]);

    C.Check('sample0.entity_count', E.Entity_Count = 18, 'entities=' + IntToStr(E.Entity_Count));
    C.Check('sample0.merged', E.Merged_Count = 23, 'merged=' + IntToStr(E.Merged_Count));
    C.Check('sample0.textlen', E.Text_Len = 343, 'textlen=' + IntToStr(E.Text_Len));
    C.Check('sample0.first_kind', E.Entity_At(0).Kind_Name = '订单号', E.Entity_At(0).Kind_Name);
    C.Check('sample0.first_norm', E.Entity_At(0).Norm = 'SO2026118842', E.Entity_At(0).Norm);
    C.Check('sample0.first_line', E.Entity_At(0).Line = 1, 'line=' + IntToStr(E.Entity_At(0).Line));
    C.Check('sample0.first_pos', E.Entity_At(0).Pos_ = 5, 'pos=' + IntToStr(E.Entity_At(0).Pos_));
    C.Check('sample0.has_date', Pos('2026-11-28', E.Entity_Rows.Text) > 0, 'date row');
    C.Check('sample0.has_time', Pos('09:12', E.Entity_Rows.Text) > 0, 'time row');
    C.Check('sample0.amount_norm', Pos('1234.50元', E.Entity_Rows.Text) > 0, 'amount norm');
    C.Check('sample0.amount_value', Pos(#9'1234.5', E.Entity_Rows.Text) > 0, 'amount number');
    C.Check('sample0.tel_normalised', Pos('02885567712', E.Entity_Rows.Text) > 0, 'tel digits');
    C.Check('sample0.tel_raw', Pos('028-85567712', E.Entity_Rows.Text) > 0, 'tel raw');
    C.Check('sample0.phone', Pos('13800138000', E.Entity_Rows.Text) > 0, 'phone');
    C.Check('sample0.percent', Pos('15%', E.Entity_Rows.Text) > 0, 'pct');
    C.Check('sample0.duration', Pos('4.5小时', E.Entity_Rows.Text) > 0, 'duration');
    C.Check('sample0.quantity', Pos('3台', E.Entity_Rows.Text) > 0, 'qty');
    C.Check('sample0.email', Pos('service@jinjiang-elec.com.cn', E.Entity_Rows.Text) > 0, 'email');
    C.Check('sample0.url', Pos('https://www.jinjiang-elec.com.cn/ticket/118842',
      E.Entity_Rows.Text) > 0, 'url');
    C.Check('sample0.no_id_entity', Pos('证件', E.Entity_Rows.Text) = 0, 'no id');
    C.Check('sample0.kind_summary',
      (Pos('金额 1', E.Kind_Summary) > 0) and (Pos('数量 1', E.Kind_Summary) > 0) and
      (Pos('时长 1', E.Kind_Summary) > 0), E.Kind_Summary);

    C.Check('sample0.field_hit', E.Field_Hit = 6, 'hit=' + IntToStr(E.Field_Hit));
    C.Check('sample0.field_missing', E.Field_Missing = 0, 'missing=' + IntToStr(E.Field_Missing));
    C.Check('sample0.field_order_pos', E.Field_At(0).Pos_ = 5, 'pos=' + IntToStr(E.Field_At(0).Pos_));
    C.Check('sample0.field_customer', E.Field_At(1).Norm = '成都锦江电子有限公司', E.Field_At(1).Norm);
    C.Check('sample0.field_amount', E.Field_At(2).Norm = '1234.50元', E.Field_At(2).Norm);
    C.Check('sample0.field_date', E.Field_At(3).Norm = '2026-11-28', E.Field_At(3).Norm);
    C.Check('sample0.field_phone', E.Field_At(4).Norm = '13800138000', E.Field_At(4).Norm);
    C.Check('sample0.field_note', E.Field_At(5).Norm = '急件', E.Field_At(5).Norm);
    C.Check('sample0.field_text', Pos('备注=急件', E.Field_Text) > 0, E.Field_Text);
    C.Check('sample0.table_none', E.Table_Row_Count = 0, 'rows=' + IntToStr(E.Table_Row_Count));

    E.Parse_All(Sample_Text(1));
    L.Add('=== sample 1 (报价单) ===');
    for I := 0 to E.Entity_Rows.Count - 1 do
        L.Add('E|' + E.Entity_Rows[I]);
    C.Check('sample1.entity_count', E.Entity_Count = 11, 'entities=' + IntToStr(E.Entity_Count));
    C.Check('sample1.amount_two', Pos('10380.00元', E.Entity_Rows.Text) > 0, 'total amount');
    C.Check('sample1.percent', Pos('5%', E.Entity_Rows.Text) > 0, 'pct');
    C.Check('sample1.date', Pos('2026-12-15', E.Entity_Rows.Text) > 0, 'date');
    C.Check('sample1.tel', Pos('02367891234', E.Entity_Rows.Text) > 0, 'tel');
    C.Check('sample1.code', Pos('QT-2026-0921', E.Entity_Rows.Text) > 0, 'order code');

    E.Parse_All(Sample_Text(2));
    L.Add('=== sample 2 (通讯录) ===');
    for I := 0 to E.Entity_Rows.Count - 1 do
        L.Add('E|' + E.Entity_Rows[I]);
    C.Check('sample2.entity_count', E.Entity_Count = 12, 'entities=' + IntToStr(E.Entity_Count));
    C.Check('sample2.phone_three', Pos('13900139000', E.Entity_Rows.Text) > 0, 'second phone');
    C.Check('sample2.email_four', Pos('zhaoliu@example.com', E.Entity_Rows.Text) > 0, 'fourth email');
    C.Check('sample2.tel', Pos('02885567712', E.Entity_Rows.Text) > 0, 'tel');
    C.Check('sample2.emails', Pos('wangwu@example.com', E.Entity_Rows.Text) > 0, 'third email');

    E.Parse_All(Sample_Text(3));
    L.Add('=== sample 3 (表格) ===');
    for I := 0 to E.Entity_Rows.Count - 1 do
        L.Add('E|' + E.Entity_Rows[I]);
    for I := 0 to E.Table_Rows.Count - 1 do
        L.Add('T|' + E.Table_Rows[I]);
    for I := 0 to E.Col_Rows.Count - 1 do
        L.Add('C|' + E.Col_Rows[I]);
    C.Check('sample3.table_kind', E.Table_Kind_Text = 'markdown', E.Table_Kind_Text);
    C.Check('sample3.table_rows', E.Table_Row_Count = 4, 'rows=' + IntToStr(E.Table_Row_Count));
    C.Check('sample3.table_cols', E.Table_Col_Count = 5, 'cols=' + IntToStr(E.Table_Col_Count));
    C.Check('sample3.table_header', E.Table_Has_Header, 'header');
    C.Check('sample3.amount_entities', E.Entity_Count = 6, 'entities=' + IntToStr(E.Entity_Count));
    C.Check('sample3.col_count', E.Col_Count = 5, 'cols=' + IntToStr(E.Col_Count));
    C.Check('sample3.col1_text', E.Cols[0].Guess = 'text', E.Cols[0].Guess);
    C.Check('sample3.col3_amount', E.Cols[2].Guess = 'amount', E.Cols[2].Guess);
    C.Check('sample3.col4_date', E.Cols[3].Guess = 'date', E.Cols[3].Guess);
    C.Check('sample3.col_hit', E.Cols[2].Hit = 3, 'hit=' + IntToStr(E.Cols[2].Hit));
    C.Check('sample3.col_total', E.Cols[2].Total = 3, 'total=' + IntToStr(E.Cols[2].Total));
    C.Check('sample3.col_title', E.Cols[2].Title = '金额', E.Cols[2].Title);

    E.Parse_Rule(Sample_Text(0), '(?<金额>%amount)');
    L.Add('=== rule default ===');
    for I := 0 to E.Rule_Rows.Count - 1 do
        L.Add('R|' + E.Rule_Rows[I]);
    C.Check('rule.default_ok', E.Rule_Ok, E.Rule_Message);
    C.Check('rule.default_matches', E.Rule_Matches = 1, 'matches=' + IntToStr(E.Rule_Matches));
    C.Check('rule.default_value', E.Rule_Value = '1234.50元', E.Rule_Value);
    C.Check('rule.default_field', E.Rule_Field = '金额', E.Rule_Field);
    C.Check('rule.default_row', E.Rule_Rows.Count = 1, 'rows=' + IntToStr(E.Rule_Rows.Count));

    E.Parse_Rule(Sample_Text(0), '金额[:：]?\s*(?<金额>%amount)');
    C.Check('rule.labelled_ok', E.Rule_Ok, E.Rule_Message);
    C.Check('rule.labelled_hits', E.Rule_Matches = 1, 'matches=' + IntToStr(E.Rule_Matches));

    E.Parse_Rule(Sample_Text(0), '客户名称[:：]?\s*(?<客户>%amount)');
    C.Check('rule.wrong_atom_no_hit', E.Rule_Ok and (E.Rule_Matches = 0),
      'ok=' + BoolToStr(E.Rule_Ok, True) + ' matches=' + IntToStr(E.Rule_Matches));

    E.Parse_Rule(Sample_Text(0), '(?<d>%date)');
    C.Check('rule.date_ok', E.Rule_Ok, E.Rule_Message);
    C.Check('rule.date_value', E.Rule_Value = '2026-11-28', E.Rule_Value);

    E.Parse_Rule(Sample_Text(0), 'not a rule');
    C.CheckRejected('rule.bad_text_rejected', E.Rule_Ok, E.Rule_Message);
    E.Parse_Rule(Sample_Text(0), '(?<x>%bogus)');
    C.CheckRejected('rule.bad_atom_rejected', E.Rule_Ok, E.Rule_Message);
    E.Parse_Rule(Sample_Text(0), '');
    C.CheckRejected('rule.empty_rejected', E.Rule_Ok, E.Rule_Message);

    // the window has to be consistent with the engine it drives
    FEditRule.Text := '(?<金额>%amount)';
    FSample_Index := 0;
    FInputMemo.Text := Sample_Text(0);
    RunParse('自检');
    Rows_ := FGrid.RowCount - 1;
    C.Check('ui.grid_rows', Rows_ = E.Entity_Count, 'rows=' + IntToStr(Rows_) +
      ' entities=' + IntToStr(E.Entity_Count));
    C.Check('ui.grid_colcount', FGrid.ColCount = 5, 'cols=' + IntToStr(FGrid.ColCount));
    C.Check('ui.col0_title', FGrid.Cells[0, 0] = '类别', FGrid.Cells[0, 0]);
    C.Check('ui.col1_title', FGrid.Cells[1, 0] = '规范值', FGrid.Cells[1, 0]);
    C.Check('ui.col2_title', FGrid.Cells[2, 0] = '原文', FGrid.Cells[2, 0]);
    C.Check('ui.col3_title', FGrid.Cells[3, 0] = '行', FGrid.Cells[3, 0]);
    C.Check('ui.col4_title', FGrid.Cells[4, 0] = '位置', FGrid.Cells[4, 0]);
    C.Check('ui.grid_cell0', FGrid.Cells[0, 1] = '订单号', FGrid.Cells[0, 1]);
    C.Check('ui.form_caption', Pos('583', Caption) > 0, Caption);
    C.Check('ui.font_size', FGrid.Font.Height <= -16, 'height=' + IntToStr(FGrid.Font.Height));
    C.Check('ui.detail_filled', FDetail.Lines.Count > 8, 'lines=' +
      IntToStr(FDetail.Lines.Count));
    C.Check('ui.detail_has_fields', Pos('【字段六格】', FDetail.Text) > 0, 'detail head');
    C.Check('ui.kpi_entity', Pos('18', FKpiEntity.Caption) > 0, FKpiEntity.Caption);
    C.Check('ui.kpi_field', Pos('6/6', FKpiField.Caption) > 0, FKpiField.Caption);
    C.Check('ui.kpi_time', Pos('ms', FKpiTime.Caption) > 0, FKpiTime.Caption);
    C.Check('ui.buttons', (BtnLoad <> nil) and (BtnRun <> nil) and (BtnRule <> nil) and
      (BtnExport <> nil), 'six buttons present');

    LayoutDesk;
    Application.ProcessMessages;
    Sum_ := 0;
    for I := 0 to FGrid.ColCount - 1 do
        Inc(Sum_, FGrid.ColWidths[I]);
    C.Check('ui.cols_fill_grid', Sum_ = FGrid.ClientWidth, 'sum=' + IntToStr(Sum_) +
      ' client=' + IntToStr(FGrid.ClientWidth));
    C.Check('ui.detail_width', FDetail.Width >= 300, 'width=' + IntToStr(FDetail.Width));
    C.Check('ui.detail_right_edge', FDetail.Left + FDetail.Width = FBody.ClientWidth,
      'left=' + IntToStr(FDetail.Left) + ' w=' + IntToStr(FDetail.Width) +
      ' body=' + IntToStr(FBody.ClientWidth));
    C.Check('ui.splitter_gap', FSplitter.Left + FSplitter.Width = FDetail.Left,
      'splitter=' + IntToStr(FSplitter.Left) + ' detail=' + IntToStr(FDetail.Left));
    C.Check('ui.stack_header', FHeader.Top = 0, 'top=' + IntToStr(FHeader.Top));
    C.Check('ui.stack_command', FCommand.Top = FHeader.Height, 'top=' + IntToStr(FCommand.Top));
    C.Check('ui.stack_input', FInputBand.Top = FRuleBand.Top + FRuleBand.Height,
      'top=' + IntToStr(FInputBand.Top));
    C.Check('ui.stack_body', FBody.Top + FBody.Height = FKPI.Top,
      'body.bottom=' + IntToStr(FBody.Top + FBody.Height) + ' kpi.top=' + IntToStr(FKPI.Top));
    C.Check('ui.stack_status', FStatus.Top + FStatus.Height = ClientHeight,
      'status.bottom=' + IntToStr(FStatus.Top + FStatus.Height) +
      ' client=' + IntToStr(ClientHeight));

    L.Add('');
    L.Add('--- checks');
    L.Add(C.Report);
    L.Add(LayoutReport);
    L.Add('CHECKS_LEDGER=' + IntToStr(C.PassCount) + '/' + IntToStr(C.PassCount + C.FailCount));
    SaveUtf8Text(ExeSideFile('selftest.txt'), L.Text);
    Report_ := C.Report;
    SetStatusText(FStatus, '自检 ' + IntToStr(C.PassCount) + '/' +
      IntToStr(C.PassCount + C.FailCount));
    EvidenceNote('selftest pass=' + IntToStr(C.PassCount) + ' fail=' + IntToStr(C.FailCount));
    if C.FailCount > 0 then
        EvidenceNote('selftest failures in ' + Report_);
  finally
    L.Free;
    C.Free;
  end;
  FinishAutomation('selftest');
end;

end.
