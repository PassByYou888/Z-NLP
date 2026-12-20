unit _509_CleanForm;

{
  Demo 509 - the text cleanup desk, visible half.  Lazarus / LCL, Chinese UI.

  Ported from S:\NLP_Demo\_509_NLP_CleanDesk\_509_CleanForm.pas (VCL).

  The window is the workflow:
     生成样本   build 200 clean sentences and corrupt them with recorded noise
     清洗文本   run the six rules over every sample and fill the grid
     差异明细   the selected sample: truth, input, output, which rules fired
     导出 CSV   the per sample table is the deliverable
     全流程     generate -> clean -> export

  The grid is one row per sample and answers one question: did the line come back,
  and at what cost.  The summary under the grid carries the three numbers that are
  not the same number: recovery of generated noise, edit distance removed, and how
  many clean lines were rewritten.  A normaliser is safe only when the third is
  zero, so that number is printed even when it is zero.

  Port notes
    * _509_UiKit/_509_Skin/_509_Simple/_509_Support and Z.NLP.DemoUI are replaced
      by NLPDemo.Kit; the window still comes from the .lfm, never from code.
    * Short_ is a character budget.  Length/Copy on UTF-8 bytes would cut a
      Chinese headline in half and leave a broken sequence in a memo (demo 506).
    * The "触发规则" column is 190 px: the heading was measured against the longest
      realistic combination of fired rule names (two or three rules).
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, Graphics, Grids, LCLType,
  NLPDemo.Kit,
  _509_CleanCore;

type
  TCleanForm = class(TForm)
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FGridLabel: TLabel;
    FDetailLabel: TLabel;
    FSummaryLabel: TLabel;
    FCloseButton: TButton;
    FGenButton: TButton;
    FCleanButton: TButton;
    FDetailButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FListMemo: TMemo;
    FGrid: TStringGrid;
    FDetailMemo: TMemo;
    FInfoMemo: TMemo;
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoGenClick(Sender: TObject);
    procedure DoCleanClick(Sender: TObject);
    procedure DoDetailClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
  private
    FCore: TCleanCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    procedure BuildUI;
    procedure SetStatus(const Text: string);
    procedure ShowList;
    procedure ShowGrid;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    procedure RunGenerate;
    procedure RunClean;
    procedure RunDetail;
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
  CleanForm: TCleanForm;

implementation

{$R *.lfm}

const
  GridColumns = 6;
  ColNo = 0;
  ColNoise = 1;
  ColRules = 2;
  ColDist = 3;
  ColOk = 4;
  ColPreview = 5;
  { Character budgets, measured against the pane widths at font -14: the list is
    470 px and already carries "#000 [噪声组合] ", the preview column is 206 px. }
  ListChars = 14;
  PreviewChars = 16;

{ First MaxChars characters of S, walking UTF-8 lead bytes. }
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
  if i > Length(S) + 1 then
      i := Length(S) + 1;
  Result := Copy(S, 1, i - 1);
end;

function Short_(const Text_: string; const Len_: Integer): string;
begin
  if CharCount_(Text_) > Len_ then
      Result := Utf8Head_(Text_, Len_) + '…'
  else
      Result := Text_;
end;

constructor TCleanForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TCleanCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
end;

destructor TCleanForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TCleanForm.SetupDemo;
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

procedure TCleanForm.BuildUI;
begin
  FGrid.ColCount := GridColumns;
  FGrid.RowCount := 1;
  FGrid.FixedRows := 1;
  FGrid.DefaultRowHeight := 26;
  FGrid.ColWidths[ColNo] := 54;
  FGrid.ColWidths[ColNoise] := 150;
  FGrid.ColWidths[ColRules] := 190;
  FGrid.ColWidths[ColDist] := 76;
  FGrid.ColWidths[ColOk] := 56;
  FGrid.ColWidths[ColPreview] := 180;
  FGrid.Cells[ColNo, 0] := '序号';
  FGrid.Cells[ColNoise, 0] := '噪声类型';
  FGrid.Cells[ColRules, 0] := '触发的规则';
  FGrid.Cells[ColDist, 0] := '错字数';
  FGrid.Cells[ColOk, 0] := '还原';
  FGrid.Cells[ColPreview, 0] := '原文开头';

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 509 - 文本清洗：整理聊天工单、OCR 发票里的全角数字、乱插空格、半角标点、连写逗号、「块钱」、「138 0013 8000」。六条规则各管一件事：全角→半角、空格整理、标点统一、重复标点、单位规范（块钱/元整→元）、号码合并。');
    FInfoMemo.Lines.Add('「生成样本」造 200 条干净句并注入 1~3 种记录在案的噪声；「清洗文本」跑六条规则填表；「差异明细」印真值 / 输入 / 输出 / 每条规则是否动手；「导出 CSV」写 <程序名>_clean.csv；「全流程」= 生成 → 清洗 → 导出。');
    FInfoMemo.Lines.Add('三个数字分开看：还原率只证明规则认得生成器造的噪声；错字数从 X 降到 Y 是同一行离真值的编辑距离；干净行被改数必须为 0 —— 清洗器最危险的不是没洗掉，而是把人写对的字改掉。');
    FInfoMemo.Lines.Add('诚实边界：另造 30 条「少一个字」的样本，它修不了也不猜（还原 0、硬改 0）；真实语料是 111 条人工咨询，看它动了几行。--selftest 写 selftest.txt / screen.png / preview.png，--shot 只截图，都在 exe 同目录。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TCleanForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TCleanForm.ShowList;
var
  i: Integer;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('输入清单：%d 条（点行看清洗过程）',
      [Length(FCore.Samples)]);
    for i := 0 to High(FCore.Samples) do
        FListMemo.Lines.Add(Format('#%.3d [%s] %s',
          [FCore.Samples[i].Index, FCore.Samples[i].NoiseText,
           Short_(FCore.Samples[i].Noisy, ListChars)]));
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TCleanForm.ShowGrid;
var
  i, rows: Integer;
begin
  rows := 30;
  if Length(FCore.Samples) < rows then
      rows := Length(FCore.Samples);
  FGrid.RowCount := 1 + rows;
  for i := 0 to rows - 1 do
    begin
      FGrid.Cells[ColNo, i + 1] := IntToStr(FCore.Samples[i].Index);
      FGrid.Cells[ColNoise, i + 1] := FCore.Samples[i].NoiseText;
      FGrid.Cells[ColRules, i + 1] := FCore.Samples[i].Applied;
      FGrid.Cells[ColDist, i + 1] := Format('%d→%d',
        [FCore.Samples[i].DistBefore, FCore.Samples[i].DistAfter]);
      if FCore.Samples[i].Recovered then
          FGrid.Cells[ColOk, i + 1] := '是'
      else
          FGrid.Cells[ColOk, i + 1] := '否';
      FGrid.Cells[ColPreview, i + 1] := Short_(FCore.Samples[i].Truth,
        PreviewChars);
    end;
  FGridLabel.Caption := Format('清洗结果：前 %d 条（共 %d 条，逐条见 CSV）',
    [rows, Length(FCore.Samples)]);
  FGrid.Update;
end;

procedure TCleanForm.ShowSummary(const Extra: string);
var
  recovered, total: Integer;
  rate: Double;
begin
  total := Length(FCore.Samples);
  recovered := FCore.RecoveredCount_;
  if total = 0 then
      rate := 0
  else
      rate := recovered * 100 / total;
  FSummaryLabel.Caption := Format(
    '汇总：%d 条 · 还原 %d（%.1f%%）· 错字 %d → %d · 干净行被改 %d/%d · ' +
    '缺字样本 %d/%d 被硬改 · 真实 %d 行动了 %d 行 · %d ms',
    [total, recovered, rate, FCore.DistBeforeTotal_, FCore.DistAfterTotal_,
     FCore.CleanChanged, FCore.CleanPassed, FCore.TypoChanged, TYPO_COUNT,
     FCore.RealLines, FCore.RealChanged, FCore.Ms]);
  if Extra <> '' then
      FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  ' + Extra;
  FSummaryLabel.Update;
end;

procedure TCleanForm.ShowDetail(const Row: Integer);
var
  i: Integer;
  sample: TCleanSample;
  line, nxt, flag: string;
begin
  if (Row < 0) or (Row > High(FCore.Samples)) then
      Exit;
  FShownRow := Row;
  sample := FCore.Samples[Row];
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    FDetailLabel.Caption := Format('选中样本 #%d：噪声 = %s',
      [sample.Index, sample.NoiseText]);
    FDetailMemo.Lines.Add('真值：   ' + sample.Truth);
    FDetailMemo.Lines.Add('输入：   ' + sample.Noisy);
    FDetailMemo.Lines.Add('清洗后： ' + sample.Output);
    if sample.Recovered then
        line := '一字不差'
    else
        line := '仍有差异';
    FDetailMemo.Lines.Add(Format('结果：   %s，错字数 %d → %d', [line,
      sample.DistBefore, sample.DistAfter]));
    { Two lines, three rules each: the pane is a fixed 140 px, and a rule list that
      scrolls out of sight is a rule list nobody reads. }
    line := '';
    for i := 0 to 5 do
      begin
        nxt := FCore.ApplyRuleText_(i, sample.Noisy);
        if nxt = sample.Noisy then
            flag := '未'
        else
            flag := '动手';
        line := line + FCore.RuleName_(i) + ' ' + flag + '  ';
        if i = 2 then
          begin
            FDetailMemo.Lines.Add('规则：   ' + line);
            line := '         ';
          end;
      end;
    FDetailMemo.Lines.Add(line);
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
  FDetailMemo.Update;
end;

procedure TCleanForm.RunGenerate;
begin
  FCore.GenerateSamples;
  ShowList;
  FGrid.RowCount := 1;
  FDetailMemo.Lines.Clear;
  SetStatus(Format('已生成 %d 条样本，噪声已注入', [Length(FCore.Samples)]));
end;

procedure TCleanForm.RunClean;
begin
  if Length(FCore.Samples) = 0 then
      FCore.GenerateSamples;
  FCore.CleanAll;
  ShowList;
  ShowGrid;
  ShowSummary('');
  ShowDetail(0);
  SetStatus(Format('清洗完成：%d 条，还原 %d，干净行被改 %d，%d ms',
    [Length(FCore.Samples), FCore.RecoveredCount_, FCore.CleanChanged,
     FCore.Ms]));
end;

procedure TCleanForm.RunDetail;
begin
  ShowDetail(FShownRow);
  SetStatus('已刷新选中样本的逐规则明细');
end;

procedure TCleanForm.RunExport;
var
  detail: string;
begin
  FLastCsv := ExeSideFile('clean.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TCleanForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TCleanForm.DoCleanClick(Sender: TObject);
begin
  RunClean;
end;

procedure TCleanForm.DoDetailClick(Sender: TObject);
begin
  RunDetail;
end;

procedure TCleanForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TCleanForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  Application.ProcessMessages;
  RunClean;
  Application.ProcessMessages;
  RunExport;
end;

procedure TCleanForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TCleanForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TCleanForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if Row > 0 then
      ShowDetail(Row - 1);
end;

function TCleanForm.SaveGridShot(const FileName: string): Boolean;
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

procedure TCleanForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TCleanForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  detail: string;
  i, k, bad: Integer;
  texts, texts2: array of string;
  csvLines: TStringList;
begin
  Checks := TPortChecks.Create;
  csvLines := nil;
  try
    Checks.Check('engine-ready', FCore.Ready_, 'rules=6 smoke ok');

    { Determinism before measurement: two presses must give the same noisy lines,
      otherwise a failing number cannot be reproduced. }
    FCore.GenerateSamples;
    SetLength(texts, Length(FCore.Samples));
    for i := 0 to High(FCore.Samples) do
        texts[i] := FCore.Samples[i].Noisy;
    FCore.GenerateSamples;
    SetLength(texts2, Length(FCore.Samples));
    for i := 0 to High(FCore.Samples) do
        texts2[i] := FCore.Samples[i].Noisy;
    bad := 0;
    for i := 0 to High(texts) do
        if texts[i] <> texts2[i] then
            Inc(bad);
    Checks.Check('generation-deterministic', bad = 0, Format('mismatch=%d', [bad]));

    Checks.Check('samples-generated', Length(FCore.Samples) = SAMPLE_COUNT,
      Format('samples=%d expected=%d', [Length(FCore.Samples), SAMPLE_COUNT]));

    { Every noise kind has to be present often enough to be measured; a kind that
      never appears would make its rule check vacuous. }
    bad := 0;
    for k := 0 to 5 do
        if FCore.NoiseRate_(k) < 20 then
            Inc(bad);
    Checks.Check('noise-kinds-covered', bad = 0,
      Format('counts=%d,%d,%d,%d,%d,%d', [FCore.NoiseRate_(0), FCore.NoiseRate_(1),
       FCore.NoiseRate_(2), FCore.NoiseRate_(3), FCore.NoiseRate_(4),
       FCore.NoiseRate_(5)]));

    bad := 0;
    for i := 0 to High(FCore.Samples) do
        if FCore.Samples[i].Noisy = FCore.Samples[i].Truth then
            Inc(bad);
    Checks.Check('corruptions-applied', bad = 0, Format('untouched=%d', [bad]));

    FCore.CleanAll;
    ShowList;
    ShowGrid;
    ShowSummary('');
    ShowDetail(0);

    Checks.Check('exact-recovery',
      FCore.RecoveredCount_ >= SAMPLE_COUNT * 95 div 100,
      Format('%d/%d', [FCore.RecoveredCount_, SAMPLE_COUNT]));
    Checks.Check('char-error-reduced',
      (FCore.DistBeforeTotal_ > 1000) and
      (FCore.DistAfterTotal_ <= FCore.DistBeforeTotal_ div 20),
      Format('%d -> %d', [FCore.DistBeforeTotal_, FCore.DistAfterTotal_]));

    { The safety gate: a clean line must survive untouched. }
    Checks.Check('clean-text-untouched', FCore.CleanChanged = 0,
      Format('changed=%d/%d', [FCore.CleanChanged, FCore.CleanPassed]));

    { One rule at a time, so a broken rule is named by the failing check. }
    Checks.Check('rule-width', FCore.ApplyRuleText_(0, '１３８') = '138',
      FCore.ApplyRuleText_(0, '１３８'));
    Checks.Check('rule-space', FCore.ApplyRuleText_(1, '订 单  已发货') = '订单已发货',
      FCore.ApplyRuleText_(1, '订 单  已发货'));
    Checks.Check('rule-punct', FCore.ApplyRuleText_(2, '好的,谢谢.') = '好的，谢谢。',
      FCore.ApplyRuleText_(2, '好的,谢谢.'));
    Checks.Check('rule-repeat', FCore.ApplyRuleText_(3, '真的？？？？') = '真的？',
      FCore.ApplyRuleText_(3, '真的？？？？'));
    Checks.Check('rule-unit', FCore.ApplyRuleText_(4, '299块钱') = '299元',
      FCore.ApplyRuleText_(4, '299块钱'));
    Checks.Check('rule-group', FCore.ApplyRuleText_(5, '138 0013 8000') = '13800138000',
      FCore.ApplyRuleText_(5, '138 0013 8000'));

    bad := 0;
    for k := 0 to 19 do
        if FCore.NormalizeText_(FCore.Samples[k].Output) <> FCore.Samples[k].Output then
            Inc(bad);
    Checks.Check('idempotent', bad = 0, Format('changed_again=%d', [bad]));

    { What the desk refuses: a deleted character is not fixed by these rules, and
      is not silently rewritten either. }
    Checks.Check('typos-not-fixed', FCore.TypoRecovered = 0,
      Format('typo_recovered=%d/%d', [FCore.TypoRecovered, TYPO_COUNT]));
    Checks.Check('typos-left-alone', FCore.TypoChanged = 0,
      Format('typo_changed=%d/%d', [FCore.TypoChanged, TYPO_COUNT]));

    Checks.Check('real-corpus-scan', FCore.RealLines >= 100,
      Format('lines=%d changed=%d', [FCore.RealLines, FCore.RealChanged]));
    Checks.Check('real-corpus-restrained',
      (FCore.RealChanged >= 0) and
      (FCore.RealChanged <= FCore.RealLines div 5 + 2),
      Format('changed=%d/%d', [FCore.RealChanged, FCore.RealLines]));

    FLastCsv := ExeSideFile('clean.csv');
    Checks.Check('csv-written', FCore.ExportCsv(FLastCsv, detail), detail);
    csvLines := TStringList.Create;
    try
      if FileExists(FLastCsv) then
          csvLines.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', csvLines.Count = SAMPLE_COUNT + 1,
        Format('rows=%d', [csvLines.Count]));
      Checks.Check('csv-header',
        (csvLines.Count > 0) and (Pos('噪声类型', csvLines[0]) > 0) and
        (Pos('是否恢复', csvLines[0]) > 0),
        IfThenStr(csvLines.Count > 0, Utf8Head_(csvLines[0], 30), 'empty file'));
    finally
      csvLines.Free;
    end;

    Checks.Check('speed', FCore.Ms <= 5000, Format('%d ms', [FCore.Ms]));

    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(Checks.PassCount) + ' 项，失败 ' + IntToStr(Checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [Checks.PassCount, Checks.FailCount, ExtractFileName(FLastCsv)]));
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TCleanForm.Execute;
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
      FCleanButton.Click;
      Inc(Clicked);
      FDetailButton.Click;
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
        Lines.Add('SAMPLES=' + IntToStr(Length(FCore.Samples)));
        Lines.Add('RECOVERED=' + IntToStr(FCore.RecoveredCount_));
        Lines.Add('CLEAN_CHANGED=' + IntToStr(FCore.CleanChanged) + '/' +
          IntToStr(FCore.CleanPassed));
        Lines.Add('TYPO_CHANGED=' + IntToStr(FCore.TypoChanged));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('shot=' + ExtractFileName(ShotFile));
        Lines.Add('--- grid ---');
        for I2 := 1 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColNo, I2] + ' | ' + FGrid.Cells[ColNoise, I2] +
              ' | ' + FGrid.Cells[ColRules, I2] + ' | ' + FGrid.Cells[ColDist, I2] +
              ' | ' + FGrid.Cells[ColOk, I2] + ' | ' +
              FGrid.Cells[ColPreview, I2]);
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
        Lines.Add(Format('samples=%d recovered=%d before=%d after=%d',
          [Length(FCore.Samples), FCore.RecoveredCount_, FCore.DistBeforeTotal_,
           FCore.DistAfterTotal_]));
        Lines.Add(Format('clean changed=%d/%d typo changed=%d/%d',
          [FCore.CleanChanged, FCore.CleanPassed, FCore.TypoChanged, TYPO_COUNT]));
        Lines.Add(Format('real lines=%d changed=%d ms=%d',
          [FCore.RealLines, FCore.RealChanged, FCore.Ms]));
        Lines.Add('clean_first=' + Utf8Head_(FCore.CleanFirst, 40));
        Lines.Add('typo_first=' + Utf8Head_(FCore.TypoFirst, 40));
        Lines.Add('real_first=' + Utf8Head_(FCore.RealFirst, 40));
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
      RunClean;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  { Show first, then work: a window that only appears after the first clean looks
    frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在生成样本并首次清洗…');
  RunGenerate;
  RunClean;
  Application.Run;
end;

end.
