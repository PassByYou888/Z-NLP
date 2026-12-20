{
  _584_DictDesk.pas - the window of demo 584 (NLP 词典标注台), Lazarus/LCL.

  Port of S:\NLP_Demo\_584_NLP_DictDesk (_584_DeskForm.pas + _584_DeskForm.dfm +
  _584_DictDeskModel.pas).  The Delphi window showed a text band, a KPI strip, a grid of
  hits and a detail card.  This port keeps that shape and adds the one control the demo is
  about: the word list itself is editable, because a dictionary desk whose dictionary
  cannot be edited is a picture, not a tool.

      header    title, purpose line, what the descriptor claims
      command   load text / run / sample / apply input / export / exit
      terms     the word list (one phrase per line, phrase|tag, # comment) + atom switch
      input     the text being annotated
      body      hit grid on the left, detail card on the right, splitter between
      kpi       hits / tags / terms / tokens / elapsed
      status    one status line

  Every path goes through NLPDemo.Kit: the exe folder plus the exe base name, so the exe
  and its side files can be copied anywhere together and still run.

  Automation, the same contract as the rest of the port:
      --selftest       run the acceptance ledger, write <exe>_selftest.txt, exit
      --clicks         seven fixed clicks, write <exe>_clicks.txt, exit
      --resize         resize to 980x620, write <exe>_resize.txt, exit
      --shot=<file>    capture the window, exit
}

unit _584_DictDesk;

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  Buttons, Grids, LCLType, LCLIntf,
  NLPDemo.Kit, _584_DictEngine;

type
  TDictDeskForm = class(TForm)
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
    FTermsBand: TPanel;
    FTermsCaption: TLabel;
    FAtomsCheck: TCheckBox;
    FTermsMemo: TMemo;
    FInputBand: TPanel;
    FInputCaption: TLabel;
    FInputMemo: TMemo;
    FBody: TPanel;
    FGrid: TStringGrid;
    FSplitter: TSplitter;
    FDetail: TMemo;
    FKPI: TPanel;
    FKpiHits: TLabel;
    FKpiTags: TLabel;
    FKpiTerms: TLabel;
    FKpiTokens: TLabel;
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
    procedure DoAtomsToggle(Sender: TObject);
    procedure BtnLoadClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnApplyClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
  private
    FEngine: TDictEngine;
    FSample_Index: Integer;
    FAutomation: string;      // '' or the mode that started this run
    FShown: Boolean;
    { Measured: assigning TCheckBox.Checked from code also fires OnClick in this LCL
      build, so automation that sets the switch and then calls the handler parsed twice.
      This flag makes the driven path parse exactly once. }
    FQuiet: Boolean;
    procedure SetAtom_Switch(const On_: Boolean);
    procedure LayoutDesk;
    procedure FitColumns;
    procedure SettlePaint;
    procedure StartupTerms;
    procedure StartupInput;
    procedure RunParse(const Note: string);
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
  DictDeskForm: TDictDeskForm;

implementation

{ The form travels as a .lfm resource; without this the streamer raises EResNotFound at
  startup, which is exactly how demo 583 failed once. }
{$R *.lfm}

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

{ The kit writes UTF-8; it does not read it back.  Reading here is byte-copy plus BOM
  strip for the same reason the write path is: this RTL treats a SystemString as UTF-8
  already, so a TStringList.LoadFromFile with the default code page would transcode
  Chinese into mojibake. }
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

procedure TDictDeskForm.DoFormCreate(Sender: TObject);
begin
  { The .lpr owns EvidenceBegin and InstallCrashLog; the form only writes notes. }
  EvidenceNote('start 584 dict desk');
  FEngine := TDictEngine.Create;
  FSample_Index := 0;
  FAtomsCheck.Checked := True;
  StartupTerms;
  StartupInput;

  FGrid.ColCount := 5;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.RowCount := 2;
  FGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goColSizing, goRowSelect, goThumbTracking];
  FGrid.Cells[0, 0] := '命中词';
  FGrid.Cells[1, 0] := '标签';
  FGrid.Cells[2, 0] := '规范值';
  FGrid.Cells[3, 0] := '行';
  FGrid.Cells[4, 0] := '起点';

  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  { The .lfm anchors the detail card and the splitter to the right edge; that is the
    right look in the designer, but the desk computes those bounds itself so a narrow
    window still keeps a readable grid.  Align must be off before the manual pass,
    otherwise the LCL re-applies it on the next geometry change. }
  FDetail.Align := alNone;
  FSplitter.Align := alNone;
  FCommandHint.AutoSize := False;
  FSub.AutoSize := False;
  FHeaderStat.AutoSize := False;
  FTermsCaption.AutoSize := False;
  FInputCaption.AutoSize := False;
  FStatusText.AutoSize := False;
  LayoutDesk;
  RunParse('启动标注');
end;

procedure TDictDeskForm.StartupTerms;
var
  Path_: string;
  S: string;
begin
  { A word list beside the exe wins, so a copy of exe + files keeps working; otherwise
    the built in list keeps the window useful on a fresh machine. }
  Path_ := ExeSideFile('data_terms.txt');
  if FileExists(Path_) then
    begin
      S := '';
      if LoadText_(Path_, S) then
        begin
          FTermsMemo.Text := S;
          EvidenceNote('terms from ' + ExtractFileName(Path_) + ' lines=' +
            IntToStr(FTermsMemo.Lines.Count));
          Exit;
        end;
    end;
  FTermsMemo.Text := Sample_Terms(0);
  EvidenceNote('terms from built in sample lines=' + IntToStr(FTermsMemo.Lines.Count));
end;

procedure TDictDeskForm.StartupInput;
var
  Path_: string;
  S: string;
begin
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

procedure TDictDeskForm.FitColumns;
var
  Rest, W0, W1, W2, W3, W4: Integer;
begin
  { Column widths follow the grid's client width, and that width changes when the
    vertical scrollbar appears or disappears - so this runs after every refresh, not
    only once at startup (demo 583 lost the fit exactly this way). }
  W0 := 150;   // 命中词
  W1 := 92;    // 标签
  W3 := 56;    // 行
  W4 := 60;    // 起点
  Rest := FGrid.ClientWidth - W0 - W1 - W3 - W4;
  if Rest < 180 then
      Rest := 180;
  W2 := Rest;
  FGrid.ColWidths[0] := W0;
  FGrid.ColWidths[1] := W1;
  FGrid.ColWidths[2] := W2;
  FGrid.ColWidths[3] := W3;
  FGrid.ColWidths[4] := W4;
end;

procedure TDictDeskForm.LayoutDesk;
var
  W, H, Avail, RightW: Integer;
begin
  if FBody = nil then
      Exit;
  W := ClientWidth;
  H := ClientHeight;

  FHeader.SetBounds(0, 0, W, 56);
  FCommand.SetBounds(0, FHeader.Top + FHeader.Height, W, 46);
  FTermsBand.SetBounds(0, FCommand.Top + FCommand.Height, W, 120);
  FInputBand.SetBounds(0, FTermsBand.Top + FTermsBand.Height, W, 140);
  FStatus.SetBounds(0, H - 22, W, 22);
  FKPI.SetBounds(0, FStatus.Top - 44, W, 44);
  FBody.SetBounds(0, FInputBand.Top + FInputBand.Height, W,
    FKPI.Top - (FInputBand.Top + FInputBand.Height));

  FTitle.SetBounds(18, 4, 340, 30);
  FSub.SetBounds(18, 34, Max(200, W - 300), 18);
  FHeaderStat.SetBounds(Max(0, W - 260), 20, 240, 18);
  FCommandHint.SetBounds(Max(0, W - 480), 14, 460, 18);

  FTermsCaption.SetBounds(16, 4, Max(200, W - 500), 18);
  FAtomsCheck.SetBounds(Max(0, W - 290), 2, 270, 22);
  FTermsMemo.SetBounds(16, 26, Max(200, W - 32), Max(40, FTermsBand.Height - 32));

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

  FKpiHits.SetBounds(16, 12, Max(160, W div 5 - 16), 21);
  FKpiTags.SetBounds(W div 5 + 16, 12, Max(150, W div 5 - 16), 21);
  FKpiTerms.SetBounds(W * 2 div 5 + 16, 12, Max(160, W div 5 - 16), 21);
  FKpiTokens.SetBounds(W * 3 div 5 + 16, 12, Max(160, W div 5 - 16), 21);
  FKpiTime.SetBounds(W * 4 div 5 + 16, 12, Max(150, W - W * 4 div 5 - 24), 21);
end;

procedure TDictDeskForm.SettlePaint;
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

{ --------------------------------------------------------------- actions ---- }

procedure TDictDeskForm.RunParse(const Note: string);
begin
  FEngine.Run_Parse(FInputMemo.Text, FTermsMemo.Text, True, True,
    FAtomsCheck.Checked, 2);
  RefreshView;
  FStatusText.Caption := Format('%s：命中 %d · 标签 %d · 词表 %d · 分词 %d · %d ms',
    [Note, FEngine.Hit_Count, FEngine.Tag_Count, FEngine.Term_Count,
     FEngine.Token_Count, FEngine.Elapsed]);
  FStatusText.Hint := FStatusText.Caption;
  EvidenceNote(Format('parse hits=%d dropped=%d terms=%d tags=%d tokens=%d ms=%d',
    [FEngine.Hit_Count, FEngine.Dropped_Count, FEngine.Term_Count, FEngine.Tag_Count,
     FEngine.Token_Count, FEngine.Elapsed]));
end;

procedure TDictDeskForm.RefreshView;
var
  I, N: Integer;
  H: THitItem;
begin
  N := FEngine.Hit_Count;
  FGrid.RowCount := Max(2, N + 1);
  for I := 0 to N - 1 do
    begin
      H := FEngine.Hit_At(I);
      FGrid.Cells[0, I + 1] := H.Raw;
      FGrid.Cells[1, I + 1] := H.Tag;
      FGrid.Cells[2, I + 1] := H.Norm;
      FGrid.Cells[3, I + 1] := IntToStr(H.Line);
      FGrid.Cells[4, I + 1] := IntToStr(H.Start_);
    end;
  if N = 0 then
      FGrid.Cells[0, 1] := '';

  FDetail.Lines.BeginUpdate;
  try
    FDetail.Text := DetailText;
  finally
    FDetail.Lines.EndUpdate;
  end;

  FKpiHits.Caption := Format('命中 %d 条', [FEngine.Hit_Count]);
  FKpiTags.Caption := Format('标签 %d 种', [FEngine.Tag_Count]);
  FKpiTerms.Caption := Format('词表 %d 条', [FEngine.Term_Count]);
  FKpiTokens.Caption := Format('分词 %d 个', [FEngine.Token_Count]);
  FKpiTime.Caption := Format('耗时 %d ms', [FEngine.Elapsed]);
  // the row count just changed, so the scrollbar state and the client width may have
  // changed with it; refit against the width that is real now
  FitColumns;
end;

function TDictDeskForm.DetailText: string;
var
  L: TStringList;
  I, N, Idx: Integer;
  H: THitItem;
begin
  L := TStringList.Create;
  try
    Idx := FGrid.Row - 1;                     // grid row 0 is the header
    if Idx < 0 then
        Idx := 0;                             // nothing selected yet: describe the first hit
    if (Idx >= 0) and (Idx < FEngine.Hit_Count) then
      begin
        H := FEngine.Hit_At(Idx);
        L.Add('[命中] ' + H.Raw + ' · ' + H.Tag + ' · ' + H.Source);
        L.Add('规范值：' + H.Norm);
        L.Add(Format('位置：第 %d 行，第 %d 字，跨度 %d 字，权重 %d',
          [H.Line, H.Start_, H.Len_, H.Score]));
      end
    else
        L.Add('[命中] 没有命中：词表里没有这段文本中的词，或文本为空');
    L.Add('');

    if FEngine.Dict_Message <> '' then
        L.Add('[词典] ' + FEngine.Dict_Message)
    else
        L.Add(Format('[词典] 已加载 %d 条词条（词典命中 %d，原子命中 %d）',
          [FEngine.Term_Count, FEngine.Kept_Dict, FEngine.Kept_Atoms]));
    L.Add(Format('[仲裁] 保留 %d 个，否决 %d 个', [FEngine.Hit_Count, FEngine.Dropped_Count]));
    L.Add('');

    L.Add('[标签分布]');
    N := Min(FEngine.Tag_Count, 8);
    for I := 0 to N - 1 do
      with FEngine.Tag_At(I) do
          L.Add(Format('  %s  %d 条  %s%%  例：%s', [Tag, Count,
            FormatFloat('0.0', Pct), Sample]));
    L.Add('');

    L.Add('[被否决的候选（前 6 条）]');
    N := Min(FEngine.Reject_Rows.Count, 6);
    for I := 0 to N - 1 do
        L.Add('  ' + FEngine.Reject_Rows[I]);
    L.Add('');

    L.Add('[耗时] ' + IntToStr(FEngine.Elapsed) + ' ms，文本 ' +
      IntToStr(FEngine.Text_Len) + ' 字');
    for I := 0 to FEngine.Notes.Count - 1 do
      begin
        if I = 0 then
            L.Add('');
        L.Add(FEngine.Notes[I]);
      end;
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function TDictDeskForm.LayoutReport: string;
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
    Format('cols=%d/%d/%d/%d/%d', [FGrid.ColWidths[0], FGrid.ColWidths[1],
      FGrid.ColWidths[2], FGrid.ColWidths[3], FGrid.ColWidths[4]]) + sLineBreak +
    Format('need=%d total=%d fits=%s', [Need, Sum_, IfThenStr(Sum_ = Need, 'yes', 'no')]) +
    sLineBreak +
    Format('detail.fits=%s stack=%s', [IfThenStr(FDetail.Width >= 300, 'yes', 'no'),
      IfThenStr((FHeader.Top = 0) and (FStatus.Top + FStatus.Height = ClientHeight) and
        (FBody.Top + FBody.Height = FKPI.Top), 'yes', 'no')]) + sLineBreak +
    Format('rows=%d', [FGrid.RowCount - 1]);
end;

procedure TDictDeskForm.ExportFiles(const Tag: string);
var
  L: TStringList;
  I: Integer;
  H: THitItem;
begin
  L := TStringList.Create;
  try
    L.Add('命中词,标签,规范值,行,起点');
    for I := 0 to FEngine.Hit_Count - 1 do
      begin
        H := FEngine.Hit_At(I);
        L.Add(Format('"%s","%s","%s",%d,%d', [StringReplace(H.Raw, '"', '""',
          [rfReplaceAll]), StringReplace(H.Tag, '"', '""', [rfReplaceAll]),
          StringReplace(H.Norm, '"', '""', [rfReplaceAll]), H.Line, H.Start_]));
      end;
    SaveUtf8Text(ExeSideFile(Tag + '.csv'), L.Text);
  finally
    L.Free;
  end;
  L := TStringList.Create;
  try
    L.Add('text_len=' + IntToStr(FEngine.Text_Len) + ' terms=' +
      IntToStr(FEngine.Term_Count) + ' hits=' + IntToStr(FEngine.Hit_Count) +
      ' dropped=' + IntToStr(FEngine.Dropped_Count) + ' tags=' +
      IntToStr(FEngine.Tag_Count) + ' tokens=' + IntToStr(FEngine.Token_Count));
    L.Add('');
    L.Add('[命中]');
    for I := 0 to FEngine.Hit_Rows.Count - 1 do
        L.Add(FEngine.Hit_Rows[I]);
    L.Add('');
    L.Add('[标签]');
    for I := 0 to FEngine.Tag_Rows.Count - 1 do
        L.Add(FEngine.Tag_Rows[I]);
    L.Add('');
    L.Add('[被否决]');
    for I := 0 to FEngine.Reject_Rows.Count - 1 do
        L.Add(FEngine.Reject_Rows[I]);
    SaveUtf8Text(ExeSideFile(Tag + '.txt'), L.Text);
  finally
    L.Free;
  end;
end;

{ --------------------------------------------------------------- handlers ---- }

procedure TDictDeskForm.DoFormShow(Sender: TObject);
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

procedure TDictDeskForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
var
  Note: string;
begin
  if FAutomation = '' then
    begin
      ExportFiles('hits');
      if SaveFormShot(Self, 'screen.png') then
          Note := 'exit artefacts: _hits.csv _hits.txt _screen.png'
      else
          Note := 'exit artefacts: _hits.csv _hits.txt (screen capture failed)';
      EvidenceNote(Note);
    end;
  EvidenceFinish;
  FreeAndNil(FEngine);
end;

procedure TDictDeskForm.DoFormResize(Sender: TObject);
begin
  if FShown then
      LayoutDesk;
end;

procedure TDictDeskForm.DoFormKeyDown(Sender: TObject; var Key: Word;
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

procedure TDictDeskForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
end;

procedure TDictDeskForm.DoGridSelectCell(Sender: TObject; ACol, ARow: Integer;
  var CanSelect: Boolean);
var
  H: THitItem;
begin
  CanSelect := True;
  if (ARow >= 1) and (ARow <= FEngine.Hit_Count) then
    begin
      H := FEngine.Hit_At(ARow - 1);
      FStatusText.Caption := Format('第 %d 行：%s = %s（%s，位置 %d，行 %d）',
        [ARow, H.Raw, H.Norm, H.Source, H.Start_, H.Line]);
      FDetail.Text := DetailText;
    end;
end;

procedure TDictDeskForm.DoAtomsToggle(Sender: TObject);
begin
  if FQuiet then
      Exit;
  RunParse(IfThenStr(FAtomsCheck.Checked, '原子开', '原子关'));
end;

procedure TDictDeskForm.SetAtom_Switch(const On_: Boolean);
begin
  FQuiet := True;
  try
      FAtomsCheck.Checked := On_;
  finally
      FQuiet := False;
  end;
  RunParse(IfThenStr(On_, '原子开', '原子关'));
end;

procedure TDictDeskForm.BtnLoadClick(Sender: TObject);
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

procedure TDictDeskForm.BtnRunClick(Sender: TObject);
begin
  RunParse('运行');
end;

procedure TDictDeskForm.BtnSampleClick(Sender: TObject);
begin
  FSample_Index := (FSample_Index + 1) mod 3;
  FInputMemo.Text := Sample_Text(FSample_Index);
  RunParse('示例 ' + IntToStr(FSample_Index));
end;

procedure TDictDeskForm.BtnApplyClick(Sender: TObject);
begin
  RunParse('应用输入');
end;

procedure TDictDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('hits');
  FStatusText.Caption := '已导出：' + ExtractFileName(ExeSideFile('hits.csv')) + ' 与 ' +
    ExtractFileName(ExeSideFile('hits.txt'));
end;

procedure TDictDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

{ ------------------------------------------------------------ automation ---- }

procedure TDictDeskForm.FinishAutomation(const Mode: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Mode + '.png');
  EvidenceNote('automation ' + Mode + ' done');
  Close;
end;

procedure TDictDeskForm.RunClicks;
var
  L: TStringList;
  Rows_, Hits_, Tags_: Integer;
  Can_Sel: Boolean;
begin
  L := TStringList.Create;
  try
    L.Add('mode=clicks');
    L.Add('1 click 应用输入 -> ' + Copy(FInputMemo.Text, 1, 12));
    BtnApplyClick(nil);
    Hits_ := FEngine.Hit_Count;
    L.Add('   hits=' + IntToStr(Hits_) + ' terms=' + IntToStr(FEngine.Term_Count));
    Rows_ := FGrid.RowCount - 1;
    L.Add('2 click 运行 -> rows=' + IntToStr(Rows_));
    BtnRunClick(nil);
    L.Add('3 select grid row 3');
    Can_Sel := True;
    DoGridSelectCell(nil, 1, 3, Can_Sel);
    L.Add('   status=' + FStatusText.Caption);
    L.Add('4 click 原子开关 -> ' + IfThenStr(FAtomsCheck.Checked, 'off', 'on'));
    SetAtom_Switch(False);
    L.Add('   atoms=' + IfThenStr(FAtomsCheck.Checked, 'on', 'off') + ' hits=' +
      IntToStr(FEngine.Hit_Count));
    SetAtom_Switch(True);
    L.Add('   back to atoms=' + IfThenStr(FAtomsCheck.Checked, 'on', 'off') + ' hits=' +
      IntToStr(FEngine.Hit_Count));
    L.Add('5 click 载入示例 -> sample 1');
    BtnSampleClick(nil);
    L.Add('   sample=' + IntToStr(FSample_Index) + ' hits=' + IntToStr(FEngine.Hit_Count));
    L.Add('6 click 导出 CSV');
    BtnExportClick(nil);
    L.Add('   csv exists=' + BoolToStr(FileExists(ExeSideFile('hits.csv')), True));
    L.Add('7 read KPI labels');
    L.Add('   ' + FKpiHits.Caption + ' | ' + FKpiTags.Caption + ' | ' +
      FKpiTerms.Caption + ' | ' + FKpiTokens.Caption + ' | ' + FKpiTime.Caption);
    Tags_ := FEngine.Tag_Count;
    L.Add(Format('RESULT sample=%d rows=%d entities=%d rule=%d', [FSample_Index, Rows_,
      Hits_, Tags_]));
    L.Add(LayoutReport);
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TDictDeskForm.RunResizeCheck;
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
    L.Add(Format('cols=%d/%d/%d/%d/%d', [FGrid.ColWidths[0], FGrid.ColWidths[1],
      FGrid.ColWidths[2], FGrid.ColWidths[3], FGrid.ColWidths[4]]));
    L.Add(LayoutReport);
    L.Add('grid.first=' + FGrid.Cells[0, 0] + '/' + FGrid.Cells[1, 0]);
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  FinishAutomation('resize');
end;

procedure TDictDeskForm.RunSelfTest;
var
  C: TPortChecks;
  L: TStringList;
  I, Rows_, Sum_: Integer;
  Report_: string;
begin
  C := TPortChecks.Create;
  L := TStringList.Create;
  try
    { --- the engine, pinned against a console probe run --- }
    FAtomsCheck.Checked := True;
    FTermsMemo.Text := Sample_Terms(0);
    FInputMemo.Text := Sample_Text(0);
    RunParse('自检 sample0');
    C.Check('sample0.hits', FEngine.Hit_Count = 26, 'hits=' + IntToStr(FEngine.Hit_Count));
    C.Check('sample0.dropped', FEngine.Dropped_Count = 13, 'dropped=' +
      IntToStr(FEngine.Dropped_Count));
    C.Check('sample0.terms', FEngine.Term_Count = 16, 'terms=' + IntToStr(FEngine.Term_Count));
    C.Check('sample0.tags', FEngine.Tag_Count = 11, 'tags=' + IntToStr(FEngine.Tag_Count));
    C.Check('sample0.tokens', FEngine.Token_Count = 155, 'tokens=' +
      IntToStr(FEngine.Token_Count));
    C.Check('sample0.textlen', FEngine.Text_Len = 229, 'textlen=' +
      IntToStr(FEngine.Text_Len));
    C.Check('sample0.kept_detail', (FEngine.Kept_Dict = 14) and (FEngine.Kept_Atoms = 12),
      Format('dict=%d atoms=%d', [FEngine.Kept_Dict, FEngine.Kept_Atoms]));
    C.Check('sample0.first_raw', FEngine.Hit_At(0).Raw = '2026-11-30', FEngine.Hit_At(0).Raw);
    C.Check('sample0.first_tag', FEngine.Hit_At(0).Tag = '日期', FEngine.Hit_At(0).Tag);
    C.Check('sample0.first_line', FEngine.Hit_At(0).Line = 2, 'line=' +
      IntToStr(FEngine.Hit_At(0).Line));
    C.Check('sample0.first_pos', FEngine.Hit_At(0).Start_ = 12, 'pos=' +
      IntToStr(FEngine.Hit_At(0).Start_));
    C.Check('sample0.longest_wins', FEngine.Has_Hit('SMT贴片机'), 'SMT贴片机');
    C.Check('sample0.no_shredded_term', not FEngine.Has_Hit('SMT'), 'SMT must not fire alone');
    C.Check('sample0.qty_space', FEngine.Has_Hit('2 小时'), 'duration with a space');
    C.Check('sample0.qty_norm', Pos('2小时', FEngine.Hit_Rows.Text) > 0, 'normalised 2小时');
    C.Check('sample0.order', FEngine.Has_Hit('SO2026118842'), 'order no');
    C.Check('sample0.person', FEngine.Has_Hit('王海燕'), 'person');
    C.Check('sample0.dept', FEngine.Has_Hit('设备部'), 'department');
    { The grid is only readable if the arbitration emitted hits left to right; a
      non-monotonic start would make "第 N 行 第 M 字" meaningless. }
    I := 0;
    for Rows_ := 1 to FEngine.Hit_Count - 1 do
        if FEngine.Hit_At(Rows_).Start_ < FEngine.Hit_At(Rows_ - 1).Start_ then
            Inc(I);
    C.Check('sample0.hits_ordered', I = 0, 'out_of_order=' + IntToStr(I));
    C.Check('sample0.tag_person', Pos('人员'#9'3'#9, FEngine.Tag_Rows.Text) > 0,
      '人员 3');
    C.Check('sample0.tag_number', Pos('数字'#9'7'#9, FEngine.Tag_Rows.Text) > 0, '数字 7');
    C.Check('sample0.reject_reason', Pos('重叠', FEngine.Reject_Rows.Text) > 0,
      'rejects carry a reason');

    { --- the switch the window exposes --- }
    SetAtom_Switch(False);
    C.Check('noatoms.hits', FEngine.Hit_Count = 14, 'hits=' + IntToStr(FEngine.Hit_Count));
    C.Check('noatoms.tags', FEngine.Tag_Count = 6, 'tags=' + IntToStr(FEngine.Tag_Count));
    C.Check('noatoms.no_atom_rows', FEngine.Kept_Atoms = 0, 'atoms=' +
      IntToStr(FEngine.Kept_Atoms));
    SetAtom_Switch(True);

    { --- the overlapping / case folding sample --- }
    FTermsMemo.Text := Sample_Terms(1);
    FInputMemo.Text := Sample_Text(1);
    RunParse('自检 sample1');
    C.Check('sample1.hits', FEngine.Hit_Count = 9, 'hits=' + IntToStr(FEngine.Hit_Count));
    C.Check('sample1.tokens', FEngine.Token_Count = 54, 'tokens=' +
      IntToStr(FEngine.Token_Count));
    C.Check('sample1.textlen', FEngine.Text_Len = 78, 'textlen=' +
      IntToStr(FEngine.Text_Len));
    C.Check('sample1.smtx_whole', FEngine.Has_Hit('SMTX'), 'SMTX keeps its boundary');
    C.Check('sample1.smt_not_inside', not FEngine.Has_Hit('SMT'), 'SMT must not fire in SMTX');
    C.Check('sample1.case_fold', FEngine.Has_Hit('smt'), 'lowercase smt hit');
    C.Check('sample1.norm_case', Pos('SMT'#9, FEngine.Hit_Rows.Text) > 0, 'norm keeps SMT');
    FEngine.Run_Parse(FInputMemo.Text, FTermsMemo.Text, False, True, False, 2);
    C.Check('sample1.case_sensitive', FEngine.Hit_Count = 7, 'hits=' +
      IntToStr(FEngine.Hit_Count));
    C.Check('sample1.case_sensitive_no_smt', not FEngine.Has_Hit('smt'), 'no lowercase hit');

    { --- the edges that must not crash --- }
    FInputMemo.Text := '';
    RunParse('自检 empty text');
    C.Check('empty.hits', FEngine.Hit_Count = 0, 'hits=' + IntToStr(FEngine.Hit_Count));
    C.Check('empty.note', (FEngine.Notes.Count > 0) and
      (Pos('没有文本', FEngine.Notes[0]) > 0), FEngine.Notes[0]);
    C.Check('empty.grid_rows', FGrid.RowCount = 2, 'rows=' + IntToStr(FGrid.RowCount));

    FInputMemo.Text := Sample_Text(0);
    FTermsMemo.Text := '';
    RunParse('自检 empty dict');
    C.Check('emptydict.ok', not FEngine.Dict_Ok, 'ok=' + BoolToStr(FEngine.Dict_Ok, True));
    C.Check('emptydict.msg', Pos('词典是空的', FEngine.Dict_Message) > 0,
      FEngine.Dict_Message);
    C.Check('emptydict.atoms_only', (FEngine.Hit_Count = 12) and (FEngine.Kept_Dict = 0),
      Format('hits=%d dict=%d', [FEngine.Hit_Count, FEngine.Kept_Dict]));

    FTermsMemo.Text := Sample_Terms(2);
    RunParse('自检 comment dict');
    C.Check('comment.terms', FEngine.Term_Count = 2, 'terms=' + IntToStr(FEngine.Term_Count));

    FTermsMemo.Text := '贴片'#13#10 + '回流焊';
    FInputMemo.Text := '贴片 与 回流焊';
    RunParse('自检 default tag');
    C.Check('defaulttag.tags', FEngine.Tag_Count = 1, 'tags=' + IntToStr(FEngine.Tag_Count));
    C.Check('defaulttag.name', Pos('词'#9'2'#9, FEngine.Tag_Rows.Text) > 0, '词 2');

    { --- the window on the real sample --- }
    FTermsMemo.Text := Sample_Terms(0);
    FInputMemo.Text := Sample_Text(0);
    FSample_Index := 0;
    RunParse('自检 ui');
    Rows_ := FGrid.RowCount - 1;
    C.Check('ui.grid_rows', Rows_ = FEngine.Hit_Count, 'rows=' + IntToStr(Rows_) +
      ' hits=' + IntToStr(FEngine.Hit_Count));
    C.Check('ui.colcount', FGrid.ColCount = 5, 'cols=' + IntToStr(FGrid.ColCount));
    C.Check('ui.col0', FGrid.Cells[0, 0] = '命中词', FGrid.Cells[0, 0]);
    C.Check('ui.col1', FGrid.Cells[1, 0] = '标签', FGrid.Cells[1, 0]);
    C.Check('ui.col2', FGrid.Cells[2, 0] = '规范值', FGrid.Cells[2, 0]);
    C.Check('ui.col3', FGrid.Cells[3, 0] = '行', FGrid.Cells[3, 0]);
    C.Check('ui.col4', FGrid.Cells[4, 0] = '起点', FGrid.Cells[4, 0]);
    C.Check('ui.cell0', FGrid.Cells[0, 1] = FEngine.Hit_At(0).Raw, FGrid.Cells[0, 1]);
    C.Check('ui.caption', Pos('584', Caption) > 0, Caption);
    C.Check('ui.font', FGrid.Font.Height <= -16, 'height=' + IntToStr(FGrid.Font.Height));
    C.Check('ui.detail_filled', FDetail.Lines.Count > 10, 'lines=' +
      IntToStr(FDetail.Lines.Count));
    C.Check('ui.detail_hit_line', Pos('[命中]', FDetail.Text) > 0, 'detail head');
    C.Check('ui.detail_tags', Pos('[标签分布]', FDetail.Text) > 0, 'tag block');
    C.Check('ui.detail_rejects', Pos('[被否决的候选', FDetail.Text) > 0, 'reject block');
    C.Check('ui.kpi_hits2', Pos(IntToStr(FEngine.Hit_Count), FKpiHits.Caption) > 0,
      FKpiHits.Caption);
    C.Check('ui.kpi_tags', Pos(IntToStr(FEngine.Tag_Count), FKpiTags.Caption) > 0,
      FKpiTags.Caption);
    C.Check('ui.kpi_terms', Pos(IntToStr(FEngine.Term_Count), FKpiTerms.Caption) > 0,
      FKpiTerms.Caption);
    C.Check('ui.kpi_tokens', Pos(IntToStr(FEngine.Token_Count), FKpiTokens.Caption) > 0,
      FKpiTokens.Caption);
    C.Check('ui.buttons', (BtnLoad <> nil) and (BtnRun <> nil) and (BtnSample <> nil) and
      (BtnApply <> nil) and (BtnExport <> nil) and (BtnExit <> nil), 'six buttons');
    C.Check('ui.terms_editor', Pos('SMT贴片机', FTermsMemo.Text) > 0, 'terms loaded');
    C.Check('ui.atoms_on', FAtomsCheck.Checked, 'atoms checked');
    Sum_ := 0;
    for I := 0 to FGrid.ColCount - 1 do
        Inc(Sum_, FGrid.ColWidths[I]);
    C.Check('ui.cols_fill_grid', Sum_ = FGrid.ClientWidth, Format('sum=%d client=%d',
      [Sum_, FGrid.ClientWidth]));
    C.Check('ui.detail_width', FDetail.Width >= 300, 'width=' + IntToStr(FDetail.Width));
    C.Check('ui.detail_right_edge', FDetail.Left + FDetail.Width = FBody.ClientWidth,
      Format('left=%d w=%d body=%d', [FDetail.Left, FDetail.Width, FBody.ClientWidth]));
    C.Check('ui.splitter_gap', FSplitter.Left + FSplitter.Width = FDetail.Left,
      Format('splitter=%d detail=%d', [FSplitter.Left, FDetail.Left]));
    C.Check('ui.stack_header', FHeader.Top = 0, 'top=' + IntToStr(FHeader.Top));
    C.Check('ui.stack_command', FCommand.Top = FHeader.Height, 'top=' +
      IntToStr(FCommand.Top));
    C.Check('ui.stack_terms', FTermsBand.Top = FCommand.Top + FCommand.Height, 'top=' +
      IntToStr(FTermsBand.Top));
    C.Check('ui.stack_input', FInputBand.Top = FTermsBand.Top + FTermsBand.Height, 'top=' +
      IntToStr(FInputBand.Top));
    C.Check('ui.stack_body', FBody.Top + FBody.Height = FKPI.Top, 'body.bottom=' +
      IntToStr(FBody.Top + FBody.Height));
    C.Check('ui.stack_status', FStatus.Top + FStatus.Height = ClientHeight, 'bottom=' +
      IntToStr(FStatus.Top + FStatus.Height));

    { --- the export the user gets on exit --- }
    ExportFiles('hits');
    C.Check('export.csv', FileExists(ExeSideFile('hits.csv')), 'hits.csv');
    C.Check('export.txt', FileExists(ExeSideFile('hits.txt')), 'hits.txt');
    L.LoadFromFile(ExeSideFile('hits.csv'));
    C.Check('export.csv_header', L.Count > 0, 'csv lines=' + IntToStr(L.Count));
    C.Check('export.csv_rows', L.Count = FEngine.Hit_Count + 1, 'lines=' +
      IntToStr(L.Count));

    L.Clear;
    for I := 0 to FEngine.Hit_Rows.Count - 1 do
        L.Add('H|' + FEngine.Hit_Rows[I]);
    for I := 0 to FEngine.Tag_Rows.Count - 1 do
        L.Add('G|' + FEngine.Tag_Rows[I]);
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
