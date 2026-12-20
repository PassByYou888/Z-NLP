{
  _585_ArbDesk.pas - the window of demo 585 (NLP 候选仲裁台), Lazarus/LCL.

  Port of S:\NLP_Demo\_585_NLP_ArbDesk (_585_DeskForm.pas + _585_DeskForm.dfm +
  _585_ArbDeskModel.pas).  The Delphi window is a desk: six buttons, one input memo, six
  KPI figures, a grid of rows and a detail card.  This port keeps that shape and does one
  thing the Delphi window could not, because all four resolver switches were hard coded
  True there: the switches are visible controls, so the claim printed next to the text
  ("turn validation off and 2026-02-30 comes back") can actually be tried.

      header    title, purpose line, what the descriptor claims
      command   load text / run / sample / apply input / export / exit
      policy    the four switches of the resolver + the current policy in words
      input     the text being arbitrated
      body      every proposal and its fate on the left, the selected fate on the right
      kpi       kept / dropped / proposals / validations / elapsed
      status    one status line

  The grid is not a result list: it is the full proposal ledger.  A row that lost is still
  there, in text order, with the reason it lost - that page is the demo.

  Every path goes through NLPDemo.Kit: the exe folder plus the exe base name, so the exe
  and its side files can be copied anywhere together and still run.

  Automation, the same contract as the rest of the port:
      --selftest       run the acceptance ledger, write <exe>_selftest.txt, exit
      --clicks         fixed clicks, write <exe>_clicks.txt, exit
      --resize         resize to 980x620, write <exe>_resize.txt, exit
      --shot=<file>    capture the window, exit
}

unit _585_ArbDesk;

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  Buttons, Grids, LCLType, LCLIntf,
  NLPDemo.Kit, _585_ArbEngine;

type
  TArbDeskForm = class(TForm)
    FHeader: TPanel;
    FTitle: TLabel;
    FSub: TLabel;
    FHeaderStat: TLabel;
    FCommand: TPanel;
    BtnLoad: TBitBtn;
    BtnRun: TBitBtn;
    BtnSample: TBitBtn;
    BtnApply: TBitBtn;
    BtnExport: TBitBtn;
    BtnExit: TBitBtn;
    FCommandHint: TLabel;
    FPolicyBand: TPanel;
    FPolicyCaption: TLabel;
    FAlignCheck: TCheckBox;
    FLongerCheck: TCheckBox;
    FScoreCheck: TCheckBox;
    FValidCheck: TCheckBox;
    FPolicyState: TLabel;
    FInputBand: TPanel;
    FInputCaption: TLabel;
    FInputMemo: TMemo;
    FBody: TPanel;
    FGrid: TStringGrid;
    FSplitter: TSplitter;
    FDetail: TMemo;
    FKPI: TPanel;
    FKpiKept: TLabel;
    FKpiDrop: TLabel;
    FKpiCand: TLabel;
    FKpiCheck: TLabel;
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
    procedure DoPolicyToggle(Sender: TObject);
    procedure BtnLoadClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnApplyClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
  private
    FEngine: TArbEngine;
    FSample_Index: Integer;
    FAutomation: string;      // '' or the mode that started this run
    FShown: Boolean;
    { Measured in 584: assigning TCheckBox.Checked from code also fires OnClick in this
      LCL build, so a driven switch change would parse twice.  This flag keeps the driven
      path to exactly one parse. }
    FQuiet: Boolean;
    procedure Push_Switches(const Align_, Longer_, Score_, Valid_: Boolean);
    procedure LayoutDesk;
    procedure FitColumns;
    procedure SettlePaint;
    procedure StartupInput;
    procedure RunParse(const Note_: string);
    procedure RefreshView;
    function Selected_Row: Integer;
    function DetailText: string;
    function Row_Field(const Row: string; const Index: Integer): string;
    function Kept_Has(const Raw_, Kind_: string): Boolean;
    function Policy_Line: string;
    function LayoutReport: string;
    procedure ExportFiles(const Tag: string);
    procedure RunSelfTest;
    procedure RunClicks;
    procedure RunResizeCheck;
    procedure FinishAutomation(const Mode: string);
  public
  end;

var
  ArbDeskForm: TArbDeskForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises EResNotFound at
  startup, which is exactly how demo 583 failed once. }
{$R *.lfm}

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;
  COL_INDEX = 56;           // the fixed index column the model asks for

{ The kit writes UTF-8; it does not read it back.  Reading here is byte-copy plus BOM
  strip, for the same reason the write path is: this RTL treats a String as UTF-8
  already, so a TStringList.LoadFromFile with the default code page turns Chinese into
  mojibake. }
function LoadText_(const FileName_: string; var Content: string): Boolean;
var
  Fs: TFileStream;
  B, Tail: RawByteString;
  P: Integer;
begin
  Result := False;
  Content := '';
  try
    Fs := TFileStream.Create(FileName_, fmOpenRead or fmShareDenyNone);
    try
      SetLength(B, Fs.Size);
      if Fs.Size > 0 then
          Fs.ReadBuffer(B[1], Fs.Size);
    finally
      Fs.Free;
    end;
    P := 1;
    if (Length(B) >= 3) and (B[1] = #$EF) and (B[2] = #$BB) and (B[3] = #$BF) then
        P := 4;
    Tail := Copy(B, P, Length(B) - P + 1);
    Content := Tail;
    Result := True;
  except
    Result := False;
    Content := '';
  end;
end;

procedure TArbDeskForm.DoFormCreate(Sender: TObject);
begin
  { The .lpr owns EvidenceBegin and InstallCrashLog; the form only writes notes. }
  EvidenceNote('start 585 arbitration desk');
  FEngine := TArbEngine.Create;
  FSample_Index := 0;
  Push_Switches(True, True, True, True);
  StartupInput;

  FGrid.ColCount := 6;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 2;
  FGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goColSizing, goRowSelect, goThumbTracking];
  FGrid.Cells[0, 0] := '序号';
  FGrid.Cells[1, 0] := '原文';
  FGrid.Cells[2, 0] := '规范值';
  FGrid.Cells[3, 0] := '类型';
  FGrid.Cells[4, 0] := '行';
  FGrid.Cells[5, 0] := '得分';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { The four bands are stacked by LayoutDesk, not by Align: Align would fight the manual
    pass on the next geometry change.  Child bounds are recomputed there too, so a resize
    keeps every control inside the band it belongs to (this is the anchor problem, solved
    by arithmetic instead of by Anchors).
    TSplitter's own default Align is alLeft, so it must be cleared explicitly: measured
    here, leaving it alone put the splitter at x=0 and squeezed the grid to 120 px, which
    the column fit then reported as sum=476 client=99. }
  FDetail.Align := alNone;
  FSplitter.Align := alNone;
  FCommandHint.AutoSize := False;
  FSub.AutoSize := False;
  FHeaderStat.AutoSize := False;
  FPolicyCaption.AutoSize := False;
  FPolicyState.AutoSize := False;
  FInputCaption.AutoSize := False;
  FStatusText.AutoSize := False;
  LayoutDesk;
  RunParse('启动仲裁');
end;

procedure TArbDeskForm.StartupInput;
var
  Path_: string;
  S: string;
begin
  { A text file beside the exe wins, so a copy of exe + files keeps working; otherwise the
    built in sample keeps the window useful on a fresh machine. }
  Path_ := ExeSideFile('data_text.txt');
  if FileExists(Path_) then
    begin
      S := '';
      if LoadText_(Path_, S) then
        begin
          FInputMemo.Text := S;
          EvidenceNote('input from ' + ExtractFileName(Path_) + ' chars=' +
            IntToStr(Length(FInputMemo.Text)));
          Exit;
        end;
    end;
  FInputMemo.Text := Sample_Text(0);
  EvidenceNote('input from built in sample 0 chars=' + IntToStr(Length(FInputMemo.Text)));
end;

{ --------------------------------------------------------------- layout ---- }

procedure TArbDeskForm.FitColumns;
var
  Rest, Left_: Integer;
  W: array[1..5] of Integer;
  Ratio: array[1..5] of Integer;
  I: Integer;
begin
  { Proportions from the Delphi model: raw 1.55 / norm 1.55 / kind 0.85 / line 0.55 /
    score 0.60, plus a fixed index column.  Every column is lifted to a readable minimum
    first, the leftover is shared by the proportions, and the rounding remainder goes to
    the last column - so the widths always add up to the grid's real client width.
    This runs after every refresh, because the client width changes when the vertical
    scrollbar appears (demo 583 lost the fit exactly this way). }
  Ratio[1] := 155;
  Ratio[2] := 155;
  Ratio[3] := 85;
  Ratio[4] := 55;
  Ratio[5] := 60;
  Rest := FGrid.ClientWidth - COL_INDEX - 5 * 84;
  if Rest < 0 then
      Rest := 0;
  Left_ := 0;
  for I := 1 to 5 do
    begin
      W[I] := 84 + Rest * Ratio[I] div 510;
      Inc(Left_, W[I]);
    end;
  W[5] := W[5] + (FGrid.ClientWidth - COL_INDEX - Left_);
  if W[5] < 84 then
      W[5] := 84;
  FGrid.ColWidths[0] := COL_INDEX;
  for I := 1 to 5 do
      FGrid.ColWidths[I] := W[I];
end;

procedure TArbDeskForm.LayoutDesk;
var
  W, H, Avail, RightW: Integer;
begin
  if FBody = nil then
      Exit;
  W := ClientWidth;
  H := ClientHeight;

  FHeader.SetBounds(0, 0, W, 56);
  FCommand.SetBounds(0, FHeader.Top + FHeader.Height, W, 46);
  FPolicyBand.SetBounds(0, FCommand.Top + FCommand.Height, W, 44);
  FInputBand.SetBounds(0, FPolicyBand.Top + FPolicyBand.Height, W, 120);
  FStatus.SetBounds(0, H - 22, W, 22);
  FKPI.SetBounds(0, FStatus.Top - 44, W, 44);
  FBody.SetBounds(0, FInputBand.Top + FInputBand.Height, W,
    FKPI.Top - (FInputBand.Top + FInputBand.Height));

  FTitle.SetBounds(18, 4, 340, 30);
  FSub.SetBounds(18, 34, Max(200, W - 300), 18);
  FHeaderStat.SetBounds(Max(0, W - 260), 20, 240, 18);
  FCommandHint.SetBounds(Max(0, W - 490), 14, 470, 18);

  FPolicyCaption.SetBounds(16, 4, Max(200, W - 620), 18);
  FAlignCheck.SetBounds(16, 22, 130, 22);
  FLongerCheck.SetBounds(156, 22, 130, 22);
  FScoreCheck.SetBounds(296, 22, 150, 22);
  FValidCheck.SetBounds(456, 22, 150, 22);
  FPolicyState.SetBounds(Max(0, W - 580), 24, 560, 18);

  FInputCaption.SetBounds(16, 4, Max(200, W - 40), 18);
  FInputMemo.SetBounds(16, 26, Max(200, W - 32), Max(48, FInputBand.Height - 32));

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

  FitColumns;

  FStatusText.SetBounds(16, 2, Max(200, W - 32), 18);

  FKpiKept.SetBounds(16, 12, Max(160, W div 5 - 16), 21);
  FKpiDrop.SetBounds(W div 5 + 16, 12, Max(150, W div 5 - 16), 21);
  FKpiCand.SetBounds(W * 2 div 5 + 16, 12, Max(160, W div 5 - 16), 21);
  FKpiCheck.SetBounds(W * 3 div 5 + 16, 12, Max(160, W div 5 - 16), 21);
  FKpiTime.SetBounds(W * 4 div 5 + 16, 12, Max(150, W - W * 4 div 5 - 24), 21);
end;

procedure TArbDeskForm.SettlePaint;
var
  I: Integer;
begin
  { A capture taken straight out of OnShow returned one flat colour: the window had not
    been mapped or painted yet.  Normalise the window state and pump the paint queue. }
  WindowState := wsNormal;
  Visible := True;
  for I := 1 to 6 do
    begin
      Update;
      Repaint;
      Application.ProcessMessages;
      TThread.Sleep(25);
    end;
end;

{ --------------------------------------------------------------- actions --- }

procedure TArbDeskForm.Push_Switches(const Align_, Longer_, Score_, Valid_: Boolean);
begin
  FQuiet := True;
  try
    FAlignCheck.Checked := Align_;
    FLongerCheck.Checked := Longer_;
    FScoreCheck.Checked := Score_;
    FValidCheck.Checked := Valid_;
  finally
    FQuiet := False;
  end;
end;

function TArbDeskForm.Policy_Line: string;
begin
  Result := Format('策略：边界 %s · 长优先 %s · 分数 %s · 校验 %s',
    [IfThenStr(FAlignCheck.Checked, '开', '关'),
     IfThenStr(FLongerCheck.Checked, '开', '关'),
     IfThenStr(FScoreCheck.Checked, '开', '关'),
     IfThenStr(FValidCheck.Checked, '开', '关')]);
end;

procedure TArbDeskForm.RunParse(const Note_: string);
begin
  FEngine.Run_Parse(FInputMemo.Text, FAlignCheck.Checked, FLongerCheck.Checked,
    FScoreCheck.Checked, FValidCheck.Checked);
  RefreshView;
  FPolicyState.Caption := Policy_Line;
  FStatusText.Caption := Format('%s：保留 %d · 否决 %d · 候选 %d · 校验 %d/%d · %d ms',
    [Note_, FEngine.Kept_Count, FEngine.Dropped_Count, FEngine.Cand_Count,
     FEngine.Check_Pass, FEngine.Check_Pass + FEngine.Check_Fail, FEngine.Elapsed]);
  FStatusText.Hint := FStatusText.Caption;
  EvidenceNote(Format('parse kept=%d dropped=%d cands=%d invalid=%d cp=%d check=%d/%d ms=%d',
    [FEngine.Kept_Count, FEngine.Dropped_Count, FEngine.Cand_Count, FEngine.Invalid_Count,
     FEngine.Text_Len, FEngine.Check_Pass, FEngine.Check_Pass + FEngine.Check_Fail,
     FEngine.Elapsed]));
end;

function TArbDeskForm.Row_Field(const Row: string; const Index: Integer): string;
var
  I, F, P: Integer;
begin
  Result := '';
  F := 0;
  P := 1;
  for I := 1 to Length(Row) + 1 do
    if (I > Length(Row)) or (Row[I] = #9) then
      begin
        if F = Index then
            Exit(Copy(Row, P, I - P));
        Inc(F);
        P := I + 1;
      end;
end;

procedure TArbDeskForm.RefreshView;
var
  I, N: Integer;
  Row: string;
begin
  N := FEngine.Cand_Rows.Count;
  FGrid.RowCount := Max(2, N + 1);
  for I := 0 to N - 1 do
    begin
      Row := FEngine.Cand_Rows[I];
      FGrid.Cells[0, I + 1] := IntToStr(I + 1);
      FGrid.Cells[1, I + 1] := Row_Field(Row, 1);
      FGrid.Cells[2, I + 1] := Row_Field(Row, 2);
      FGrid.Cells[3, I + 1] := Row_Field(Row, 3);
      FGrid.Cells[4, I + 1] := Row_Field(Row, 4);
      FGrid.Cells[5, I + 1] := Row_Field(Row, 5);
    end;
  if N = 0 then
    begin
      FGrid.Cells[0, 1] := '';
      FGrid.Cells[1, 1] := '';
      FGrid.Cells[2, 1] := '';
      FGrid.Cells[3, 1] := '';
      FGrid.Cells[4, 1] := '';
      FGrid.Cells[5, 1] := '';
    end;

  FDetail.Lines.BeginUpdate;
  try
    FDetail.Text := DetailText;
  finally
    FDetail.Lines.EndUpdate;
  end;

  FKpiKept.Caption := Format('保留 %d 条', [FEngine.Kept_Count]);
  FKpiDrop.Caption := Format('否决 %d 条', [FEngine.Dropped_Count]);
  FKpiCand.Caption := Format('候选 %d 个', [FEngine.Cand_Count]);
  FKpiCheck.Caption := Format('校验 %d/%d', [FEngine.Check_Pass,
    FEngine.Check_Pass + FEngine.Check_Fail]);
  FKpiTime.Caption := Format('耗时 %d ms', [FEngine.Elapsed]);
  // the row count just changed, so the scrollbar state and the client width may have
  // changed with it; refit against the width that is real now
  FitColumns;
end;

function TArbDeskForm.Selected_Row: Integer;
begin
  Result := FGrid.Row - 1;              // grid row 0 is the header
  if Result < 0 then
      Result := 0;                      // nothing selected yet: describe the first row
end;

function TArbDeskForm.DetailText: string;
var
  L: TStringList;
  I, N, Idx: Integer;
  Row: string;
begin
  L := TStringList.Create;
  try
    Idx := Selected_Row;
    if (Idx >= 0) and (Idx < FEngine.Cand_Rows.Count) then
      begin
        Row := FEngine.Cand_Rows[Idx];
        L.Add('[提案] ' + Row_Field(Row, 1));
        L.Add('规范值：' + Row_Field(Row, 2));
        L.Add(Format('类型：%s · 第 %s 行 · 得分 %s',
          [Row_Field(Row, 3), Row_Field(Row, 4), Row_Field(Row, 5)]));
        L.Add('归宿：' + Row_Field(Row, 6));
        if Row_Field(Row, 7) <> '' then
            L.Add('理由：' + Row_Field(Row, 7));
      end
    else
        L.Add('[提案] 没有提案：文本为空，或者这段文字里没有任何规则认得的东西');
    L.Add('');

    L.Add(Format('[仲裁] 候选 %d 个 = 保留 %d + 否决 %d，其中值不成立 %d 个',
      [FEngine.Cand_Count, FEngine.Kept_Count, FEngine.Dropped_Count,
       FEngine.Invalid_Count]));
    L.Add('');
    L.Add('[校验探针（固定 9 条，不随输入变化）]');
    for I := 0 to FEngine.Check_Rows.Count - 1 do
        L.Add('  ' + StringReplace(FEngine.Check_Rows[I], #9, ' · ', [rfReplaceAll]));
    L.Add('');
    L.Add('[被否决（前 8 条，带理由）]');
    N := Min(FEngine.Drop_Rows.Count, 8);
    for I := 0 to N - 1 do
        L.Add('  ' + StringReplace(FEngine.Drop_Rows[I], #9, ' · ', [rfReplaceAll]));
    L.Add('');
    L.Add('[说明]');
    for I := 0 to FEngine.Notes.Count - 1 do
        L.Add('  ' + FEngine.Notes[I]);
    L.Add('');
    L.Add(Format('[耗时] %d ms，文本 %d 字', [FEngine.Elapsed, FEngine.Text_Len]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function TArbDeskForm.Kept_Has(const Raw_, Kind_: string): Boolean;
var
  I: Integer;
  C: TCand;
begin
  Result := False;
  for I := 0 to FEngine.Kept_Count - 1 do
    begin
      C := FEngine.Kept_At(I);
      if (C.Raw = Raw_) and (C.Kind = Kind_) then
          Exit(True);
    end;
end;

function TArbDeskForm.LayoutReport: string;
var
  I, Sum_, Need: Integer;
begin
  Sum_ := 0;
  for I := 0 to FGrid.ColCount - 1 do
      Inc(Sum_, FGrid.ColWidths[I]);
  Need := FGrid.ClientWidth;
  Result :=
    Format('size=%dx%d', [ClientWidth, ClientHeight]) + sLineBreak +
    Format('body=%d grid=%d detail=%d splitter=%d', [FBody.ClientWidth,
      FGrid.Width, FDetail.Width, FSplitter.Width]) + sLineBreak +
    Format('cols=%d/%d/%d/%d/%d/%d', [FGrid.ColWidths[0], FGrid.ColWidths[1],
      FGrid.ColWidths[2], FGrid.ColWidths[3], FGrid.ColWidths[4],
      FGrid.ColWidths[5]]) + sLineBreak +
    Format('need=%d total=%d fits=%s', [Need, Sum_, IfThenStr(Sum_ = Need, 'yes', 'no')]) +
    sLineBreak +
    Format('detail.fits=%s stack=%s', [IfThenStr(FDetail.Width >= 300, 'yes', 'no'),
      IfThenStr((FHeader.Top = 0) and (FStatus.Top + FStatus.Height = ClientHeight) and
        (FBody.Top + FBody.Height = FKPI.Top), 'yes', 'no')]) + sLineBreak +
    Format('rows=%d', [FGrid.RowCount - 1]);
end;

procedure TArbDeskForm.ExportFiles(const Tag: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add('序号,原文,规范值,类型,行,得分,归宿,理由');
    L.AddStrings(FEngine.Cand_Rows);
    SaveUtf8Text(ExeSideFile(Tag + '.csv'), L.Text);
  finally
    L.Free;
  end;
  L := TStringList.Create;
  try
    L.Add(Format('text_len=%d cands=%d kept=%d dropped=%d invalid=%d check=%d/%d ms=%d',
      [FEngine.Text_Len, FEngine.Cand_Count, FEngine.Kept_Count, FEngine.Dropped_Count,
       FEngine.Invalid_Count, FEngine.Check_Pass,
       FEngine.Check_Pass + FEngine.Check_Fail, FEngine.Elapsed]));
    L.Add(Policy_Line);
    L.Add('');
    L.Add('[保留]');
    L.AddStrings(FEngine.Kept_Rows);
    L.Add('');
    L.Add('[否决]');
    L.AddStrings(FEngine.Drop_Rows);
    L.Add('');
    L.Add('[校验]');
    L.AddStrings(FEngine.Check_Rows);
    L.Add('');
    L.Add('[日志]');
    L.AddStrings(FEngine.Log_);
    SaveUtf8Text(ExeSideFile(Tag + '.txt'), L.Text);
  finally
    L.Free;
  end;
end;

{ --------------------------------------------------------------- handlers -- }

procedure TArbDeskForm.DoFormShow(Sender: TObject);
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

procedure TArbDeskForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
var
  Note_: string;
begin
  if FAutomation = '' then
    begin
      ExportFiles('arb');
      if SaveFormShot(Self, 'screen.png') then
          Note_ := 'exit artefacts: _arb.csv _arb.txt _screen.png'
      else
          Note_ := 'exit artefacts: _arb.csv _arb.txt (screen capture failed)';
      EvidenceNote(Note_);
    end;
  EvidenceFinish;
  FreeAndNil(FEngine);
end;

procedure TArbDeskForm.DoFormResize(Sender: TObject);
begin
  if FShown then
      LayoutDesk;
end;

procedure TArbDeskForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_F5 then
    begin
      Key := 0;
      BtnRunClick(nil);
    end
  else if (Key = Ord('L')) and (ssCtrl in Shift) then
    begin
      Key := 0;
      BtnLoadClick(nil);
    end
  else if Key = VK_ESCAPE then
    begin
      Key := 0;
      Close;
    end;
end;

procedure TArbDeskForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
end;

procedure TArbDeskForm.DoGridSelectCell(Sender: TObject; ACol, ARow: Integer;
  var CanSelect: Boolean);
var
  Row: string;
begin
  CanSelect := True;
  if (ARow >= 1) and (ARow <= FEngine.Cand_Rows.Count) then
    begin
      Row := FEngine.Cand_Rows[ARow - 1];
      FStatusText.Caption := Format('第 %d 行：%s = %s（%s，行 %s，得分 %s，%s）',
        [ARow, Row_Field(Row, 1), Row_Field(Row, 2), Row_Field(Row, 3),
         Row_Field(Row, 4), Row_Field(Row, 5), Row_Field(Row, 6)]);
      FDetail.Text := DetailText;
    end;
end;

procedure TArbDeskForm.DoPolicyToggle(Sender: TObject);
begin
  if FQuiet then
      Exit;
  RunParse(Policy_Line);
end;

procedure TArbDeskForm.BtnLoadClick(Sender: TObject);
var
  FileName_: string;
  S: string;
begin
  if PickOpenFile(Self, '打开文本', 'Text (*.txt)|*.txt|All files (*.*)|*.*', FileName_) then
    begin
      S := '';
      if LoadText_(FileName_, S) then
        begin
          FInputMemo.Text := S;
          RunParse('载入 ' + ExtractFileName(FileName_));
        end
      else
          FStatusText.Caption := '读不到文件：' + FileName_;
    end;
end;

procedure TArbDeskForm.BtnRunClick(Sender: TObject);
begin
  RunParse('运行');
end;

procedure TArbDeskForm.BtnSampleClick(Sender: TObject);
begin
  FSample_Index := (FSample_Index + 1) mod 3;
  FInputMemo.Text := Sample_Text(FSample_Index);
  RunParse(Sample_Caption(FSample_Index));
end;

procedure TArbDeskForm.BtnApplyClick(Sender: TObject);
begin
  RunParse('应用输入');
end;

procedure TArbDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('arb');
  FStatusText.Caption := '已导出：' + ExtractFileName(ExeSideFile('arb.csv')) + ' 与 ' +
    ExtractFileName(ExeSideFile('arb.txt'));
end;

procedure TArbDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

{ ------------------------------------------------------------ automation --- }

procedure TArbDeskForm.FinishAutomation(const Mode: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Mode + '.png');
  EvidenceNote('automation ' + Mode + ' done');
  Close;
end;

procedure TArbDeskForm.RunClicks;
var
  L: TStringList;
  Kept_, Rows_, Cands_: Integer;
  Can_Sel: Boolean;
begin
  L := TStringList.Create;
  try
    L.Add('mode=clicks');
    L.Add('1 click 应用输入 -> ' + Copy(FInputMemo.Text, 1, 12));
    BtnApplyClick(nil);
    Kept_ := FEngine.Kept_Count;
    Cands_ := FEngine.Cand_Count;
    L.Add(Format('   kept=%d cands=%d ms=%d', [Kept_, Cands_, FEngine.Elapsed]));
    Rows_ := FGrid.RowCount - 1;
    L.Add('2 click 运行 -> rows=' + IntToStr(Rows_));
    BtnRunClick(nil);
    L.Add('3 select grid row 3');
    Can_Sel := True;
    DoGridSelectCell(nil, 1, 3, Can_Sel);
    L.Add('   status=' + FStatusText.Caption);
    L.Add('4 switch 校验 off -> 2026-02-30 should come back as a date');
    Push_Switches(True, True, True, False);
    RunParse('校验关');
    L.Add(Format('   kept=%d first_date_row=%s',
      [FEngine.Kept_Count, IfThenStr(Kept_Has('2026-02-30', '日期'), 'yes', 'no')]));
    Push_Switches(True, True, True, True);
    RunParse('校验开');
    L.Add(Format('   back kept=%d date=%s range=%s',
      [FEngine.Kept_Count, IfThenStr(Kept_Has('2026-02-30', '日期'), 'yes', 'no'),
       IfThenStr(Kept_Has('2026-02-30', '区间'), 'yes', 'no')]));
    L.Add('5 click 载入示例 -> sample 1 (the switch gallery)');
    BtnSampleClick(nil);
    L.Add('   sample=' + IntToStr(FSample_Index) + ' kept=' + IntToStr(FEngine.Kept_Count) +
      ' cands=' + IntToStr(FEngine.Cand_Count));
    L.Add('6 switch 边界 off -> 12 inside B12 becomes a number');
    Push_Switches(False, True, True, True);
    RunParse('边界关');
    L.Add(Format('   kept=%d has_12=%s', [FEngine.Kept_Count,
      IfThenStr(Kept_Has('12', '数字'), 'yes', 'no')]));
    Push_Switches(True, True, True, True);
    RunParse('边界开');
    L.Add(Format('   back kept=%d has_12=%s', [FEngine.Kept_Count,
      IfThenStr(Kept_Has('12', '数字'), 'yes', 'no')]));
    L.Add('7 switch 长的优先 off -> the phone beats the range');
    Push_Switches(True, False, True, True);
    RunParse('长优先关');
    L.Add(Format('   kept=%d phone=%s range=%s', [FEngine.Kept_Count,
      IfThenStr(Kept_Has('13800138000', '电话'), 'yes', 'no'),
      IfThenStr(Kept_Has('13800138000-1', '区间'), 'yes', 'no')]));
    Push_Switches(True, True, True, True);
    RunParse('长优先开');
    L.Add('8 click 导出 CSV');
    BtnExportClick(nil);
    L.Add('   csv exists=' + BoolToStr(FileExists(ExeSideFile('arb.csv')), True));
    L.Add('9 read KPI labels');
    L.Add('   ' + FKpiKept.Caption + ' | ' + FKpiDrop.Caption + ' | ' +
      FKpiCand.Caption + ' | ' + FKpiCheck.Caption + ' | ' + FKpiTime.Caption);
    L.Add(Format('RESULT sample=%d rows=%d kept=%d cands=%d', [FSample_Index, Rows_,
      FEngine.Kept_Count, FEngine.Cand_Count]));
    L.Add(LayoutReport);
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TArbDeskForm.RunResizeCheck;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add('mode=resize');
    Width := 980;
    Height := 620;
    Application.ProcessMessages;
    LayoutDesk;
    L.Add('size=' + IntToStr(ClientWidth) + 'x' + IntToStr(ClientHeight));
    L.Add('body=' + IntToStr(FBody.ClientWidth) + ' grid=' + IntToStr(FGrid.Width) +
      ' detail=' + IntToStr(FDetail.Width) + ' splitter=' + IntToStr(FSplitter.Width));
    L.Add(Format('cols=%d/%d/%d/%d/%d/%d', [FGrid.ColWidths[0], FGrid.ColWidths[1],
      FGrid.ColWidths[2], FGrid.ColWidths[3], FGrid.ColWidths[4], FGrid.ColWidths[5]]));
    L.Add(LayoutReport);
    L.Add('grid.first=' + FGrid.Cells[0, 0] + '/' + FGrid.Cells[1, 0]);
    L.Add('policy=' + FPolicyState.Caption);
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  FinishAutomation('resize');
end;

procedure TArbDeskForm.RunSelfTest;
var
  C: TPortChecks;
  L: TStringList;
  I, Sum_, Rows_, Bad_: Integer;
  Report_, S_: string;
begin
  C := TPortChecks.Create;
  L := TStringList.Create;
  try
    { --- the engine, pinned against a console probe run (probe585) --- }
    Push_Switches(True, True, True, True);
    FInputMemo.Text := Sample_Text(0);
    RunParse('自检 sample0');
    C.Check('sample0.kept', FEngine.Kept_Count = 17, 'kept=' +
      IntToStr(FEngine.Kept_Count));
    C.Check('sample0.dropped', FEngine.Dropped_Count = 24, 'dropped=' +
      IntToStr(FEngine.Dropped_Count));
    C.Check('sample0.cands', FEngine.Cand_Count = 41, 'cands=' +
      IntToStr(FEngine.Cand_Count));
    C.Check('sample0.invalid', FEngine.Invalid_Count = 1, 'invalid=' +
      IntToStr(FEngine.Invalid_Count));
    C.Check('sample0.textlen', FEngine.Text_Len = 236, 'textlen=' +
      IntToStr(FEngine.Text_Len));
    C.Check('sample0.check', (FEngine.Check_Pass = 4) and (FEngine.Check_Fail = 5),
      Format('pass=%d fail=%d', [FEngine.Check_Pass, FEngine.Check_Fail]));
    C.Check('sample0.order', Kept_Has('SO2026118842', '订单号'), 'order no');
    C.Check('sample0.amount', Kept_Has('1234.5', '数字'), 'amount');
    C.Check('sample0.date', Kept_Has('2026-11-30', '日期'), 'date');
    C.Check('sample0.time', Kept_Has('09:12', '时间'), 'time');
    C.Check('sample0.phone', Kept_Has('13800138000', '电话'), 'phone');
    C.Check('sample0.tel', Kept_Has('028-86123456', '座机'), 'tel');
    C.Check('sample0.id', Kept_Has('11010519491231002X', '证件'), 'id');
    C.Check('sample0.code', Kept_Has('SKU123', '编码'), 'code');
    C.Check('sample0.duration', Kept_Has('2 小时', '时长'), 'duration');
    C.Check('sample0.email', Kept_Has('qa@factory.com', '邮箱'), 'email');
    C.Check('sample0.url', Kept_Has('https://factory.com/qa', '网址'), 'url');
    { 2026-02-30 has a perfect shape and no such day.  The date candidate is refused by
      name; the range rule still owns the characters, and both facts are on the page. }
    C.Check('sample0.impossible_date_refused', not Kept_Has('2026-02-30', '日期'),
      'no date for Feb 30');
    C.Check('sample0.impossible_reason', Pos('2 月只有 28 天',
      FEngine.Drop_Reason('2026-02-30')) > 0, FEngine.Drop_Reason('2026-02-30'));
    C.Check('sample0.range_owns_it', Kept_Has('2026-02-30', '区间'), 'range kept');
    C.Check('sample0.bad_id_refused', not Kept_Has('110105194912310021', '证件'),
      'bad checksum');
    { The grid is only readable if the ledger is monotonic in text position.  Line numbers
      are compared as integers: comparing the raw rows as strings would rank "10" before
      "9" and report an inversion that is not there. }
    Bad_ := 0;
    for I := 1 to FEngine.Cand_Count - 1 do
      if StrToIntDef(Row_Field(FEngine.Cand_Rows[I], 4), 0) <
         StrToIntDef(Row_Field(FEngine.Cand_Rows[I - 1], 4), 0) then
          Inc(Bad_);
    C.Check('sample0.ledger_sorted', Bad_ = 0, 'inversions=' + IntToStr(Bad_));
    C.Check('sample0.ledger_verdict', Row_Field(FEngine.Cand_Rows[0], 6) = '保留',
      Row_Field(FEngine.Cand_Rows[0], 6));

    { --- switch: validation off brings the impossible date back as a date --- }
    Push_Switches(True, True, True, False);
    RunParse('自检 校验关');
    C.Check('validoff.date_kept', Kept_Has('2026-02-30', '日期'), 'date kept');
    C.Check('validoff.range_dropped', not Kept_Has('2026-02-30', '区间'), 'range dropped');
    C.Check('validoff.invalid_still_counted', FEngine.Invalid_Count = 1, 'invalid=' +
      IntToStr(FEngine.Invalid_Count));
    C.Check('validoff.check_still_runs', FEngine.Check_Pass = 4, 'pass=' +
      IntToStr(FEngine.Check_Pass));

    { --- the switch gallery (sample1) --- }
    FInputMemo.Text := Sample_Text(1);
    FSample_Index := 1;
    Push_Switches(True, True, True, True);
    RunParse('自检 sample1');
    C.Check('sample1.kept', FEngine.Kept_Count = 4, 'kept=' +
      IntToStr(FEngine.Kept_Count));
    C.Check('sample1.dropped', FEngine.Dropped_Count = 9, 'dropped=' +
      IntToStr(FEngine.Dropped_Count));
    C.Check('sample1.cands', FEngine.Cand_Count = 13, 'cands=' +
      IntToStr(FEngine.Cand_Count));
    C.Check('sample1.textlen', FEngine.Text_Len = 86, 'textlen=' +
      IntToStr(FEngine.Text_Len));
    C.Check('sample1.range_wins', Kept_Has('13800138000-1', '区间'), 'range kept');
    C.Check('sample1.phone_loses', not Kept_Has('13800138000', '电话'), 'phone dropped');
    C.Check('sample1.b12_blocked', not Kept_Has('12', '数字'), 'B12 gives nothing');

    { boundary off: a digit run glued to a letter becomes a value.  B12 is chosen because
      no atom rule covers it (a code needs four characters), so the switch is the only
      thing that decides. }
    Push_Switches(False, True, True, True);
    RunParse('自检 边界关');
    C.Check('boundaryoff.b12', Kept_Has('12', '数字'), 'B12 gives 12');
    Push_Switches(True, True, True, True);
    RunParse('自检 边界开');
    C.Check('boundaryon.b12', not Kept_Has('12', '数字'), 'B12 gives nothing');

    Push_Switches(True, False, True, True);
    RunParse('自检 长优先关');
    C.Check('longeroff.phone_wins', Kept_Has('13800138000', '电话'), 'phone kept');
    C.Check('longeroff.range_loses', not Kept_Has('13800138000-1', '区间'),
      'range dropped');
    Push_Switches(True, True, True, True);
    RunParse('自检 长优先开');

    { --- the edges that must not crash --- }
    FInputMemo.Text := '';
    FSample_Index := 2;
    RunParse('自检 空文本');
    C.Check('empty.kept', FEngine.Kept_Count = 0, 'kept=' + IntToStr(FEngine.Kept_Count));
    C.Check('empty.cands', FEngine.Cand_Count = 0, 'cands=' + IntToStr(FEngine.Cand_Count));
    C.Check('empty.note', (FEngine.Notes.Count > 0) and
      (Pos('没有文本', FEngine.Notes[0]) > 0), FEngine.Notes[0]);
    C.Check('empty.check_still_runs', (FEngine.Check_Pass = 4) and
      (FEngine.Check_Fail = 5), 'checks still run on empty text');
    C.Check('empty.grid_rows', FGrid.RowCount = 2, 'rows=' + IntToStr(FGrid.RowCount));

    { --- the window on the real sample --- }
    FInputMemo.Text := Sample_Text(0);
    FSample_Index := 0;
    RunParse('自检 ui');
    Rows_ := FGrid.RowCount - 1;
    C.Check('ui.grid_rows', Rows_ = FEngine.Cand_Count, 'rows=' + IntToStr(Rows_) +
      ' cands=' + IntToStr(FEngine.Cand_Count));
    C.Check('ui.colcount', FGrid.ColCount = 6, 'cols=' + IntToStr(FGrid.ColCount));
    C.Check('ui.col0', FGrid.Cells[0, 0] = '序号', FGrid.Cells[0, 0]);
    C.Check('ui.col1', FGrid.Cells[1, 0] = '原文', FGrid.Cells[1, 0]);
    C.Check('ui.col2', FGrid.Cells[2, 0] = '规范值', FGrid.Cells[2, 0]);
    C.Check('ui.col3', FGrid.Cells[3, 0] = '类型', FGrid.Cells[3, 0]);
    C.Check('ui.col4', FGrid.Cells[4, 0] = '行', FGrid.Cells[4, 0]);
    C.Check('ui.col5', FGrid.Cells[5, 0] = '得分', FGrid.Cells[5, 0]);
    C.Check('ui.cell0', FGrid.Cells[1, 1] = Row_Field(FEngine.Cand_Rows[0], 1),
      FGrid.Cells[1, 1]);
    C.Check('ui.caption', Pos('585', Caption) > 0, Caption);
    C.Check('ui.font_grid', FGrid.Font.Height <= -16, 'height=' +
      IntToStr(FGrid.Font.Height));
    C.Check('ui.font_detail', FDetail.Font.Height <= -16, 'height=' +
      IntToStr(FDetail.Font.Height));
    C.Check('ui.font_input', FInputMemo.Font.Height <= -16, 'height=' +
      IntToStr(FInputMemo.Font.Height));
    C.Check('ui.detail_filled', FDetail.Lines.Count > 10, 'lines=' +
      IntToStr(FDetail.Lines.Count));
    C.Check('ui.detail_proposal', Pos('[提案]', FDetail.Text) > 0, 'detail head');
    C.Check('ui.detail_checks', Pos('[校验探针', FDetail.Text) > 0, 'check block');
    C.Check('ui.detail_drops', Pos('[被否决', FDetail.Text) > 0, 'drop block');
    C.Check('ui.kpi_kept', Pos(IntToStr(FEngine.Kept_Count), FKpiKept.Caption) > 0,
      FKpiKept.Caption);
    C.Check('ui.kpi_drop', Pos(IntToStr(FEngine.Dropped_Count), FKpiDrop.Caption) > 0,
      FKpiDrop.Caption);
    C.Check('ui.kpi_cand', Pos(IntToStr(FEngine.Cand_Count), FKpiCand.Caption) > 0,
      FKpiCand.Caption);
    C.Check('ui.kpi_check', Pos('4/9', FKpiCheck.Caption) > 0, FKpiCheck.Caption);
    C.Check('ui.buttons', (BtnLoad <> nil) and (BtnRun <> nil) and (BtnSample <> nil) and
      (BtnApply <> nil) and (BtnExport <> nil) and (BtnExit <> nil), 'six buttons');
    C.Check('ui.switches', (FAlignCheck <> nil) and (FLongerCheck <> nil) and
      (FScoreCheck <> nil) and (FValidCheck <> nil), 'four switches');
    C.Check('ui.switches_on', FAlignCheck.Checked and FLongerCheck.Checked and
      FScoreCheck.Checked and FValidCheck.Checked, Policy_Line);
    C.Check('ui.policy_line', Pos('边界 开', FPolicyState.Caption) > 0,
      FPolicyState.Caption);
    Sum_ := 0;
    for I := 0 to FGrid.ColCount - 1 do
        Inc(Sum_, FGrid.ColWidths[I]);
    C.Check('ui.cols_fill_grid', Sum_ = FGrid.ClientWidth, Format('sum=%d client=%d',
      [Sum_, FGrid.ClientWidth]));
    C.Check('ui.index_col', FGrid.ColWidths[0] = 56, 'w=' +
      IntToStr(FGrid.ColWidths[0]));
    C.Check('ui.detail_width', FDetail.Width >= 300, 'width=' + IntToStr(FDetail.Width));
    C.Check('ui.detail_right_edge', FDetail.Left + FDetail.Width = FBody.ClientWidth,
      Format('left=%d w=%d body=%d', [FDetail.Left, FDetail.Width, FBody.ClientWidth]));
    C.Check('ui.splitter_gap', FSplitter.Left + FSplitter.Width = FDetail.Left,
      Format('splitter=%d detail=%d', [FSplitter.Left, FDetail.Left]));
    C.Check('ui.stack_header', FHeader.Top = 0, 'top=' + IntToStr(FHeader.Top));
    C.Check('ui.stack_command', FCommand.Top = FHeader.Height, 'top=' +
      IntToStr(FCommand.Top));
    C.Check('ui.stack_policy', FPolicyBand.Top = FCommand.Top + FCommand.Height, 'top=' +
      IntToStr(FPolicyBand.Top));
    C.Check('ui.stack_input', FInputBand.Top = FPolicyBand.Top + FPolicyBand.Height,
      'top=' + IntToStr(FInputBand.Top));
    C.Check('ui.stack_body', FBody.Top + FBody.Height = FKPI.Top, 'body.bottom=' +
      IntToStr(FBody.Top + FBody.Height));
    C.Check('ui.stack_status', FStatus.Top + FStatus.Height = ClientHeight, 'bottom=' +
      IntToStr(FStatus.Top + FStatus.Height));

    { --- the export the user gets on exit --- }
    ExportFiles('arb');
    C.Check('export.csv', FileExists(ExeSideFile('arb.csv')), 'arb.csv');
    C.Check('export.txt', FileExists(ExeSideFile('arb.txt')), 'arb.txt');
    { The CSV is UTF-8; read it back with the same byte-copy reader the input path uses,
      so the check does not depend on the RTL's default code page. }
    S_ := '';
    C.Check('export.csv_header', LoadText_(ExeSideFile('arb.csv'), S_) and
      (Pos('归宿', S_) > 0), 'csv header');
    L.LoadFromFile(ExeSideFile('arb.csv'));
    C.Check('export.csv_rows', L.Count = FEngine.Cand_Count + 1, 'lines=' +
      IntToStr(L.Count));

    L.Clear;
    for I := 0 to FEngine.Cand_Rows.Count - 1 do
        L.Add('C|' + FEngine.Cand_Rows[I]);
    for I := 0 to FEngine.Log_.Count - 1 do
        L.Add('L|' + FEngine.Log_[I]);
    L.Add(LayoutReport);

    Report_ := ExeSideFile('selftest.txt');
    SaveUtf8Text(Report_, C.Report + sLineBreak + L.Text + sLineBreak + LayoutReport);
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
