unit _511_MaskForm;

{
  Demo 511 - personal data desk, visible half.  Lazarus/FPC port of
  S:\NLP_Demo\_511_NLP_MaskDesk\_511_MaskForm.pas (VCL -> LCL, Chinese UI).

  The window is the workflow:
     生成语料   build 120 documents, 100 with planted personal values, 20 clean
     执行脱敏   mask every document and fill the grid
     差异明细   the selected document: original, masked, every planted value
     导出 CSV   the per document table is the deliverable
     全流程     generate -> mask -> export

  The grid answers one question per row: did the desk hide what it was asked to
  hide, and did it leave everything else alone.  The summary line prints the
  three numbers that are not the same number: planted values gone, decoys kept,
  and clean documents that came back character for character.

  Porting notes:
  * The frame comes from _511_MaskForm.lfm, never from code.  Code only fills
    the grid header and column widths, because that is data, not chrome.
  * Every output file is <exe>_<what>.<ext> beside the executable; there is no
    absolute path anywhere in this unit.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Types,
  Forms, Controls, StdCtrls, Graphics, Grids, Dialogs, ExtCtrls,
  NLPDemo.Kit, Z.NLP.Mask,
  _511_MaskCore;

type
  TMaskForm = class(TForm)
  published
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FCloseButton: TButton;
    FGenButton: TButton;
    FMaskButton: TButton;
    FDetailButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FListMemo: TMemo;
    FGridLabel: TLabel;
    FGrid: TStringGrid;
    FDetailLabel: TLabel;
    FDetailMemo: TMemo;
    FSummaryLabel: TLabel;
    FInfoMemo: TMemo;
    procedure DoGenClick(Sender: TObject);
    procedure DoMaskClick(Sender: TObject);
    procedure DoDetailClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
  private
    FCore: TMaskCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    { Coarse marker of the self test stage, so a crash names its own location
      instead of leaving a bare EOSError. }
    FStep: string;
    procedure BuildUI;
    procedure SetStatus(const Text_: string);
    procedure ShowList;
    procedure ShowGrid;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    { The first document with three plants: the pane that reports the demo
      should not open on a clean document, which shows three lines and looks
      empty. }
    function FirstRichRow_: Integer;
    procedure RunGenerate;
    procedure RunMask;
    procedure RunDetail;
    procedure RunExport;
    function SaveGridShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotFile: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { Called from the .lpr: initialise, paint the frame, then dispatch the
      command line.  Must end with Execute, or the command line is ignored. }
    procedure SetupDemo;
    procedure Execute;
    function RunSelfTest: Integer;
  end;

var
  MaskForm: TMaskForm;

implementation

{$R *.lfm}

const
  GridColumns = 6;
  GridRows = 26;
  ColNo = 0;
  ColDirty = 1;
  ColPlanted = 2;
  ColGone = 3;
  ColDecoy = 4;
  ColPreview = 5;
  { The list pane is 470 px at font -14 and carries "#000 [3 处] " before the
    text, which leaves room for about twenty two characters. }
  ListChars = 18;

function Short_(const Text_: string; const Len_: Integer): string;
begin
  if CharCount_(Text_) > Len_ then
      Result := Utf8Head_(Text_, Len_) + '…'
  else
      Result := Text_;
end;

constructor TMaskForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TMaskCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
end;

destructor TMaskForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TMaskForm.SetupDemo;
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

procedure TMaskForm.BuildUI;
begin
  // The grid layout is data, not chrome: headers and column widths live here so
  // the .lfm only has to describe the empty frame.
  FGrid.ColCount := GridColumns;
  FGrid.FixedRows := 1;
  FGrid.FixedCols := 0;
  FGrid.RowCount := 1;
  FGrid.DefaultRowHeight := 26;
  FGrid.ColWidths[ColNo] := 54;
  FGrid.ColWidths[ColDirty] := 66;
  FGrid.ColWidths[ColPlanted] := 74;
  FGrid.ColWidths[ColGone] := 74;
  FGrid.ColWidths[ColDecoy] := 84;
  FGrid.ColWidths[ColPreview] := 318;
  FGrid.Cells[ColNo, 0] := '序号';
  FGrid.Cells[ColDirty, 0] := '是否脏';
  FGrid.Cells[ColPlanted, 0] := '植入';
  FGrid.Cells[ColGone, 0] := '已遮蔽';
  FGrid.Cells[ColDecoy, 0] := '诱饵未动';
  FGrid.Cells[ColPreview, 0] := '脱敏后开头';

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 511 - 个人信息脱敏：手机号 / 身份证 / 银行卡 / 邮箱 / 车牌要遮住，订单号、金额、日期、批次这类长得像号码的诱饵必须原样留下。遮多了单据不可用，遮少了信息外泄。');
    FInfoMemo.Lines.Add('「生成语料」造 120 篇文本，其中 100 篇植入 1-3 处个人信息并记下植入了几处，20 篇干净（每隔六篇一篇，不是堆在开头）；「执行脱敏」逐篇跑，统计遮蔽了几处、诱饵动了没有，逐条印在表里。');
    FInfoMemo.Lines.Add('校验位不对手的号码不遮 —— 遮一个假号码等于白改一行字。所以每篇里都埋了「旧号 110105194912310021」（校验位错）和「6222021234567890123」（Luhn 不过），它们必须原样留着：这正是「遮得多」和「遮得准」的分别。');
    FInfoMemo.Lines.Add('「差异明细」印原文、脱敏后，以及每一处植入值的前后对照；「导出 CSV」写 <程序名>_mask.csv（121 行）。--selftest 写 selftest.txt / mask.csv / screen.png / preview.png，--shot 只截图，都在 exe 同目录。');
    FInfoMemo.Lines.Add('诚实边界：语料是生成的，五种形态轮着来，所以 100% 不稀奇；真实工单要按行业术语重新标注。三个数要一起看：召回、多遮、诱饵保住。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TMaskForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TMaskForm.ShowList;
var
  i: Integer;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('语料清单：%d 篇（点行看脱敏细节）', [FCore.DocCount_]);
    for i := 0 to FCore.DocCount_ - 1 do
      begin
        if FCore.Docs[i].DirtyIndex < 0 then
            FListMemo.Lines.Add(Format('#%.3d [干净] %s',
              [FCore.Docs[i].Index, Short_(FCore.Docs[i].Text, ListChars + 3)]))
        else
            FListMemo.Lines.Add(Format('#%.3d [%d 处] %s',
              [FCore.Docs[i].Index, Length(FCore.Docs[i].Plants),
               Short_(FCore.Docs[i].Text, ListChars)]));
      end;
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TMaskForm.ShowGrid;
var
  i, n: Integer;
begin
  n := FCore.DocCount_;
  if n > GridRows then
      n := GridRows;
  FGrid.RowCount := 1 + n;
  for i := 0 to n - 1 do
    begin
      FGrid.Cells[ColNo, i + 1] := IntToStr(FCore.Docs[i].Index);
      if FCore.Docs[i].DirtyIndex < 0 then
          FGrid.Cells[ColDirty, i + 1] := '干净'
      else
          FGrid.Cells[ColDirty, i + 1] := '脏';
      FGrid.Cells[ColPlanted, i + 1] := IntToStr(Length(FCore.Docs[i].Plants));
      FGrid.Cells[ColGone, i + 1] := IntToStr(FCore.Docs[i].GoneCount);
      if FCore.Docs[i].DecoyOk then
          FGrid.Cells[ColDecoy, i + 1] := '是'
      else
          FGrid.Cells[ColDecoy, i + 1] := '否';
      if FCore.Docs[i].Masked = '' then
          FGrid.Cells[ColPreview, i + 1] := Short_(FCore.Docs[i].Text, 24)
      else
          FGrid.Cells[ColPreview, i + 1] := Short_(FCore.Docs[i].Masked, 24);
    end;
  FGridLabel.Caption := Format('逐篇结果：前 %d 篇（共 %d 篇，逐篇见 CSV）',
    [n, FCore.DocCount_]);
  FGrid.Update;
end;

procedure TMaskForm.ShowSummary(const Extra: string);
begin
  FSummaryLabel.Caption := FCore.SummaryLine;
  if Extra <> '' then
      FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  ' + Extra;
  FSummaryLabel.Update;
end;

procedure TMaskForm.ShowDetail(const Row: Integer);
var
  i: Integer;
  doc: TMaskDoc;
begin
  // Nothing selected yet means "show the first document": an empty detail pane
  // after a full run reads as a broken pane, not as "you have not clicked a row".
  if (Row < 0) and (FCore.DocCount_ > 0) then
    begin
      ShowDetail(0);
      Exit;
    end;
  if (Row < 0) or (Row > High(FCore.Docs)) then
      Exit;
  FShownRow := Row;
  doc := FCore.Docs[Row];
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    if doc.DirtyIndex < 0 then
        FDetailLabel.Caption := Format('选中语料 #%d：干净篇，只有诱饵', [doc.Index])
    else
        FDetailLabel.Caption := Format('选中语料 #%d：%d 处个人信息',
          [doc.Index, Length(doc.Plants)]);
    FDetailMemo.Lines.Add('原文：   ' + doc.Text);
    FDetailMemo.Lines.Add('脱敏后： ' + doc.Masked);
    if Length(doc.Plants) = 0 then
      begin
        if doc.DecoyOk then
            FDetailMemo.Lines.Add('结果：   干净篇一字未动，诱饵全部原样')
        else
            FDetailMemo.Lines.Add('结果：   干净篇被改动，或诱饵被遮');
      end
    else
      begin
        FDetailMemo.Lines.Add(Format('结果：   %d 处已遮蔽，诱饵 %d 个被遮，多余遮蔽 %d 处',
          [doc.GoneCount, doc.DecoyMasked, doc.OverMasked]));
        for i := 0 to High(doc.Plants) do
            FDetailMemo.Lines.Add(Format('  %s  %s  →  %s',
              [FCore.KindName_(doc.Plants[i].Kind), doc.Plants[i].Raw,
               FCore.ExpectedMask_(doc.Plants[i].Kind, doc.Plants[i].Raw)]));
      end;
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
  FDetailMemo.Update;
end;

function TMaskForm.FirstRichRow_: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FCore.Docs) do
    if Length(FCore.Docs[i].Plants) >= 3 then
        Exit(i);
end;

procedure TMaskForm.RunGenerate;
begin
  FCore.GenerateDocs;
  ShowList;
  ShowGrid;
  ShowSummary('');
  FDetailMemo.Lines.Clear;
  FShownRow := -1;
  ShowDetail(FirstRichRow_);
  if FShownRow >= 0 then
      FGrid.Row := FShownRow + 1;
  SetStatus(Format('已生成 %d 篇语料，其中 %d 篇含个人信息',
    [FCore.DocCount_, FCore.DocCount_ - CLEAN_DOCS]));
end;

procedure TMaskForm.RunMask;
begin
  if FCore.DocCount_ = 0 then
      FCore.GenerateDocs;
  FCore.MaskAll;
  ShowList;
  ShowGrid;
  ShowSummary('');
  ShowDetail(FShownRow);
  SetStatus(Format('脱敏完成：%d 处植入已遮蔽 %d，多遮 %d，干净篇被改 %d，%d ms',
    [FCore.PlantTotal, FCore.GoneTotal, FCore.OverTotal, FCore.CleanChanged,
     FCore.Ms]));
end;

procedure TMaskForm.RunDetail;
begin
  ShowDetail(FShownRow);
  SetStatus('已刷新选中语料的脱敏明细');
end;

procedure TMaskForm.RunExport;
var
  detail: string;
begin
  FLastCsv := ExeSideFile('mask.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TMaskForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TMaskForm.DoMaskClick(Sender: TObject);
begin
  RunMask;
end;

procedure TMaskForm.DoDetailClick(Sender: TObject);
begin
  RunDetail;
end;

procedure TMaskForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TMaskForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  RunMask;
  RunExport;
end;

procedure TMaskForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TMaskForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the
    message loop holding a dead form, so Close looked like it did nothing; hide
    it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TMaskForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  if Row > 0 then
      ShowDetail(Row - 1);
end;

function TMaskForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  detail: string;
  i, k, bad, maskedBad: Integer;
  texts, texts2: array of string;
  csvLines: TStringList;
  doc: TMaskDoc;
  sample: string;
begin
  Checks := TPortChecks.Create;
  csvLines := nil;
  try
    detail := 'rules=5 smoke ok';
    FStep := 'engine-ready';
    Checks.Check('engine-ready', FCore.Ready_, detail);

    // Determinism first: a failing number that cannot be reproduced is a story.
    FStep := 'deterministic';
    FCore.GenerateDocs;
    SetLength(texts, FCore.DocCount_);
    for i := 0 to FCore.DocCount_ - 1 do
        texts[i] := FCore.Docs[i].Text;
    FCore.GenerateDocs;
    SetLength(texts2, FCore.DocCount_);
    for i := 0 to FCore.DocCount_ - 1 do
        texts2[i] := FCore.Docs[i].Text;
    bad := 0;
    for i := 0 to High(texts) do
      if texts[i] <> texts2[i] then
          Inc(bad);
    Checks.Check('generation-deterministic', bad = 0, Format('mismatch=%d', [bad]));

    Checks.Check('docs-generated', FCore.DocCount_ = DOC_COUNT,
      Format('docs=%d expected=%d', [FCore.DocCount_, DOC_COUNT]));

    bad := 0;
    for i := 0 to FCore.DocCount_ - 1 do
      if FCore.Docs[i].DirtyIndex < 0 then
          Inc(bad);
    Checks.Check('clean-split', bad = CLEAN_DOCS, Format('clean=%d expected=%d',
      [bad, CLEAN_DOCS]));

    FStep := 'mask-all';
    FCore.MaskAll;
    ShowList;
    ShowGrid;
    ShowSummary('');
    ShowDetail(FirstRichRow_);
    if FShownRow >= 0 then
        FGrid.Row := FShownRow + 1;

    FStep := 'counts';
    Checks.Check('plants-present', FCore.PlantTotal >= 200,
      Format('plants=%d', [FCore.PlantTotal]));
    bad := 0;
    for k := 0 to 4 do
      if FCore.KindCount_(TNLP_PiiKind(k)) < 25 then
          Inc(bad);
    Checks.Check('kinds-covered', bad = 0,
      Format('手机 %d / 证件 %d / 卡 %d / 邮箱 %d / 车牌 %d',
      [FCore.KindCount_(pkPhone), FCore.KindCount_(pkIdCard),
       FCore.KindCount_(pkBankCard), FCore.KindCount_(pkEmail),
       FCore.KindCount_(pkPlate)]));

    Checks.Check('mask-recall', FCore.GoneTotal = FCore.PlantTotal,
      Format('%d/%d', [FCore.GoneTotal, FCore.PlantTotal]));

    for k := 0 to 4 do
        Checks.Check('recall-' + FCore.KindName_(TNLP_PiiKind(k)),
          FCore.KindGone_(TNLP_PiiKind(k)) = FCore.KindCount_(TNLP_PiiKind(k)),
          Format('%d/%d', [FCore.KindGone_(TNLP_PiiKind(k)),
           FCore.KindCount_(TNLP_PiiKind(k))]));

    // The three honesty gates.
    FStep := 'honesty';
    Checks.Check('no-over-masking', FCore.OverTotal = 0,
      Format('over=%d', [FCore.OverTotal]));
    Checks.Check('decoys-kept', FCore.DecoyKept = FCore.DecoyTotal,
      Format('%d/%d', [FCore.DecoyKept, FCore.DecoyTotal]));
    Checks.Check('clean-untouched', FCore.CleanChanged = 0,
      Format('changed=%d/%d', [FCore.CleanChanged, CLEAN_DOCS]));

    // A checksum failure means "not personal data": those two numbers must
    // still be readable after masking.
    FStep := 'checksum-decoys';
    doc := FCore.Docs[CLEAN_DOCS];
    Checks.Check('bad-id-left-alone', Pos('110105194912310021', doc.Masked) > 0,
      'checksum-fail id kept');
    Checks.Check('bad-card-left-alone', Pos('6222021234567890123', doc.Masked) > 0,
      'luhn-fail number kept');

    FStep := 'mask-shape';
    sample := FCore.ExpectedMask_(pkPhone, '13800138000');
    Checks.Check('mask-shape', sample = '138****8000', sample);
    maskedBad := 0;
    for i := 0 to FCore.DocCount_ - 1 do
      if FCore.Docs[i].DirtyIndex >= 0 then
        for k := 0 to High(FCore.Docs[i].Plants) do
          if Pos(FCore.Docs[i].Plants[k].Raw, FCore.Docs[i].Masked) > 0 then
              Inc(maskedBad);
    Checks.Check('no-planted-value-left', maskedBad = 0,
      Format('left=%d', [maskedBad]));

    FStep := 'csv';
    FLastCsv := ExeSideFile('mask.csv');
    Checks.Check('csv-written', FCore.ExportCsv(FLastCsv, detail), detail);
    csvLines := TStringList.Create;
    try
      csvLines.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', csvLines.Count = DOC_COUNT + 1,
        Format('rows=%d', [csvLines.Count]));
      Checks.Check('csv-header',
        (csvLines.Count > 0) and (Pos('植入的个人信息', csvLines[0]) > 0) and
        (Pos('诱饵未动', csvLines[0]) > 0), Copy(csvLines[0], 1, 40));
    finally
      csvLines.Free;
    end;

    Checks.Check('speed', FCore.Ms <= 4000, Format('%d ms', [FCore.Ms]));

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

function TMaskForm.SaveGridShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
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

procedure TMaskForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

procedure TMaskForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg: string;
  FailCount, Clicked, I2: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Clicked := 0;
      DoGenClick(nil);
      Inc(Clicked);
      DoMaskClick(nil);
      Inc(Clicked);
      DoDetailClick(nil);
      Inc(Clicked);
      DoExportClick(nil);
      Inc(Clicked);
      DoRunAllClick(nil);
      Inc(Clicked);
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('DOCS=' + IntToStr(FCore.DocCount_));
        Lines.Add('PLANTS=' + IntToStr(FCore.PlantTotal));
        Lines.Add('GONE=' + IntToStr(FCore.GoneTotal));
        Lines.Add('OVER=' + IntToStr(FCore.OverTotal));
        Lines.Add('DECOYS=' + IntToStr(FCore.DecoyKept) + '/' +
          IntToStr(FCore.DecoyTotal));
        Lines.Add('CLEAN_CHANGED=' + IntToStr(FCore.CleanChanged));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + FLastCsv);
        Lines.Add('shot=' + ExtractFileName(ExeSideFile('clicks.png')));
        Lines.Add('--- grid ---');
        for I2 := 1 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColNo, I2] + ' | ' + FGrid.Cells[ColDirty, I2] +
              ' | ' + FGrid.Cells[ColPlanted, I2] + ' | ' +
              FGrid.Cells[ColGone, I2] + ' | ' + FGrid.Cells[ColDecoy, I2]);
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
      FailCount := RunSelfTest;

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
        Lines.Add(Format('docs=%d plants=%d gone=%d over=%d',
          [FCore.DocCount_, FCore.PlantTotal, FCore.GoneTotal, FCore.OverTotal]));
        Lines.Add(Format('decoys=%d/%d clean changed=%d/%d',
          [FCore.DecoyKept, FCore.DecoyTotal, FCore.CleanChanged, CLEAN_DOCS]));
        Lines.Add(Format('ms=%d', [FCore.Ms]));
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
      RunMask;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  Show;
  Application.ProcessMessages;
  SetStatus('正在生成语料并首次脱敏…');
  Application.ProcessMessages;
  RunGenerate;
  RunMask;
  Application.Run;
end;

end.
