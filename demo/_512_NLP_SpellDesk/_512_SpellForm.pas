unit _512_SpellForm;

{
  Demo 512 - the typo desk, window half.  Lazarus/FPC port of
  S:\NLP_Demo\_512_NLP_SpellDesk\_512_SpellForm.pas (VCL -> LCL).

  The engine is a bigram corrector over 31 confusable character pairs; the
  window is the evaluation.  Three numbers are printed side by side and never
  collapsed into one: characters restored, characters changed where nothing
  was planted, and correct sentences that lost a character.

  Porting notes:
  * The VCL build used TRichEdit to colour the changed characters.  Lazarus has
    no rich edit in the base install, so the diff pane is a TPanel painted in
    DoDetailPaint: text runs are drawn left to right, wrapped at the pane edge,
    each character in its own colour.  Same information, no extra package.
  * The four KPI cards were TKpiCard instances from the Delphi UiKit; here each
    is a plain panel with three labels declared in the .lfm, so the form still
    streams entirely from the resource.
  * All output is <exe>_<what>.<ext> beside the executable.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Types, Math,
  Forms, Controls, StdCtrls, ExtCtrls, Graphics, Grids, ComCtrls, LCLType,
  NLPDemo.Kit, Z.UPascalStrings, Z.NLP.Correct,
  _512_CorrectCore;

const
  // The palette, kept in one place so the window cannot drift into grey.
  C_INK = TColor($001A1A1A);        // main text
  C_SLATE = TColor($00333333);      // secondary text
  C_MUTED = TColor($00505050);      // hint text
  C_LINE = TColor($00BFBFBF);       // hairline
  C_SOFT = TColor($00F4F4F4);       // quiet fill
  C_ACCENT = TColor($005A9E);       // primary
  C_GREEN = TColor($00006000);      // success text
  C_GREENBG = TColor($00E8F5E8);    // success chip
  C_RED = TColor($000000A0);        // error text
  C_REDBG = TColor($00ECECFD);      // error chip
  C_SELBG = TColor($00E8F1FE);      // selected row

  ELLIPSIS = '…';                   // marks a preview that was cut to fit
  GridRows = 26;
  ColNo = 0;
  ColDirty = 1;
  ColPlanted = 2;
  ColRestored = 3;
  ColOver = 4;
  ColPreview = 5;
  GridColumns = 6;

type
  TSpellForm = class(TForm)
  published
    FHeader: TPanel;
    FAccentBar: TPanel;
    FTitleLabel: TLabel;
    FSubTitleLabel: TLabel;
    FEngineLabel: TLabel;
    FCloseButton: TButton;
    FCommand: TPanel;
    FGenButton: TButton;
    FFixButton: TButton;
    FDetailButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FHintLabel: TLabel;
    FThresholdLabel: TLabel;
    FKpiPlant: TPanel;
    FKpiPlantCap: TLabel;
    FKpiPlantVal: TLabel;
    FKpiPlantSub: TLabel;
    FKpiRestored: TPanel;
    FKpiRestoredCap: TLabel;
    FKpiRestoredVal: TLabel;
    FKpiRestoredSub: TLabel;
    FKpiOver: TPanel;
    FKpiOverCap: TLabel;
    FKpiOverVal: TLabel;
    FKpiOverSub: TLabel;
    FKpiClean: TPanel;
    FKpiCleanCap: TLabel;
    FKpiCleanVal: TLabel;
    FKpiCleanSub: TLabel;
    FFilterCombo: TComboBox;
    FSearchEdit: TEdit;
    FListCard: TPanel;
    FListTitle: TLabel;
    FListCount: TLabel;
    FListMemo: TMemo;
    FGridCard: TPanel;
    FGridTitle: TLabel;
    FGridLegend: TLabel;
    FGrid: TStringGrid;
    FDetailCard: TPanel;
    FTabs: TPageControl;
    FDetailSheet: TTabSheet;
    FInfoSheet: TTabSheet;
    FDetailTitle: TLabel;
    FDetailPaint: TPanel;
    FInfoMemo: TMemo;
    FSummaryLabel: TLabel;
    FStatusBar: TPanel;
    FStatusLabel: TLabel;
    FStatusRight: TLabel;
    procedure DoGenClick(Sender: TObject);
    procedure DoFixClick(Sender: TObject);
    procedure DoDetailClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoGridDraw(Sender: TObject; aCol, aRow: Integer; aRect: TRect;
      aState: TGridDrawState);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoListClick(Sender: TObject);
    procedure DoFilterChange(Sender: TObject);
    procedure DoSearchChange(Sender: TObject);
    procedure DoDetailPaint(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FCore: TCorrectCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    FFiltered: array of Integer;
    FFilteredCount: Integer;
    { Coarse marker of the self test stage, so a crash names its own location
      instead of leaving a bare EOSError. }
    FStep: string;
    { The painted detail pane keeps the runs it drew, so a resize can repaint
      without rebuilding them from the document. }
    FRuns: array of record
      Text: USystemString;
      Ink: TColor;
      Bold: Boolean;
    end;
    { Runs come from two sources: text taken out of the model (already UTF-16)
      and UI literals (UTF-8).  The two entry points are kept apart so that no
      conversion ever depends on the ambient DefaultSystemCodePage. }
    procedure AddRunU_(const Text_: USystemString; const Ink_: TColor;
      const Bold_: Boolean);
    procedure AddRun_(const Text_: string; const Ink_: TColor;
      const Bold_: Boolean);
    procedure BuildUI;
    { Column geometry is data, not chrome, but LCL rescales a grid once the
      form is first shown; the widths are therefore applied again after Show. }
    procedure ApplyGridLayout;
    procedure SetStatus(const Text_: string);
    procedure RefreshFilter;
    function DocAtFilter(const Row_: Integer): Integer;
    procedure ShowList;
    procedure ShowGrid;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    procedure RefreshInfo;
    procedure RefreshKpis;
    procedure RunGenerate;
    procedure RunFix;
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
  SpellForm: TSpellForm;

implementation

{$R *.lfm}

// A code point as one character for the detail pane: Format('%s', [WideChar])
// prints the numeric form on some RTL builds, which is not what a reader wants.
function Code_(const Code_: Integer): USystemString;
begin
  SetLength(Result, 1);
  Result[1] := WideChar(Word(Code_));
end;

function Short_(const Text_: USystemString; const Len_: Integer): USystemString;
begin
  if Length(Text_) > Len_ then
      Result := Copy(Text_, 1, Len_) + '…'
  else
      Result := Text_;
end;

constructor TSpellForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TCorrectCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
  FFilteredCount := 0;
end;

destructor TSpellForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TSpellForm.SetupDemo;
begin
  if not FCore.GenerateDocs_ then
    begin
      BuildUI;
      FixLabelMetrics(Self);
      SetStatus('语料不可用：' + FCore.ErrorText);
      Execute;
      Exit;
    end;
  BuildUI;
  FixLabelMetrics(Self);
  { Pin the fixed .lfm geometry to the window edges so a resize reflows instead of
    leaving every card behind. }
  Anchor_Desk_Layout_(Self);
  SetStatus('就绪：模型 ' + IntToStr(FCore.LmChars) + ' 字 / ' +
    IntToStr(FCore.LmBigrams) + ' 个二元组，' +
    IntToStr(FCore.DocCount_) + ' 句待纠正');
  Execute;
end;

procedure TSpellForm.BuildUI;
begin
  // The frame, the cards and every caption come from the .lfm; this routine
  // only fills in the data-shaped parts: list items and grid column geometry.
  Caption := 'NLP 512 错别字纠正台 · 31 组易混字 · 改字不改句';
  FFilterCombo.Items.Clear;
  FFilterCombo.Items.Add('全部（200 句）');
  FFilterCombo.Items.Add('只看脏句');
  FFilterCombo.Items.Add('只看未还原');
  FFilterCombo.Items.Add('只看干净句');
  FFilterCombo.ItemIndex := 0;

  ApplyGridLayout;


  RefreshInfo;
  RefreshKpis;
  ShowList;
  ShowGrid;
  ShowSummary('');
end;

procedure TSpellForm.ApplyGridLayout;
begin
  FGrid.FixedRows := 1;
  FGrid.FixedCols := 0;
  FGrid.ColWidths[ColNo] := 52;
  FGrid.ColWidths[ColDirty] := 64;
  FGrid.ColWidths[ColPlanted] := 58;
  FGrid.ColWidths[ColRestored] := 58;
  FGrid.ColWidths[ColOver] := 58;
  // 660 px total: the grid loses ~19 px to its vertical scrollbar, and a
  // column that overflows makes LCL add a horizontal bar that eats a row.
  FGrid.ColWidths[ColPreview] := 370;
  FGrid.Cells[ColNo, 0] := '序号';
  FGrid.Cells[ColDirty, 0] := '类型';
  FGrid.Cells[ColPlanted, 0] := '植入';
  FGrid.Cells[ColRestored, 0] := '还原';
  FGrid.Cells[ColOver, 0] := '多改';
  FGrid.Cells[ColPreview, 0] := '纠正后开头';
end;

procedure TSpellForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  if FCore.PlantsEval > 0 then
      FStatusRight.Caption := Format('阈值 %.2f · %d ms · %d 句',
        [FCore.Margin, FCore.Ms, FCore.DocCount_])
  else
      FStatusRight.Caption := '';
  FThresholdLabel.Caption := Format('阈值 %.2f', [FCore.Margin]);
  FStatusLabel.Update;
end;

// ---- filtering and data views ---------------------------------------------

procedure TSpellForm.RefreshFilter;
var
  i, mode: Integer;
  needle: string;
  doc: TCorrectDoc;
  match: Boolean;
begin
  mode := FFilterCombo.ItemIndex;
  needle := Trim(FSearchEdit.Text);
  FFilteredCount := 0;
  SetLength(FFiltered, FCore.DocCount_);
  for i := 0 to FCore.DocCount_ - 1 do
    begin
      doc := FCore.Docs[i];
      match := True;
      case mode of
        1: match := doc.Dirty;
        2: match := doc.Dirty and ((Length(doc.Plants) - doc.Restored) > 0);
        3: match := not doc.Dirty;
      end;
      if match and (needle <> '') then
          match := (Pos(WideOf_(needle), doc.Original) > 0) or
            (Pos(WideOf_(needle), doc.Fixed) > 0);
      if match then
        begin
          FFiltered[FFilteredCount] := i;
          Inc(FFilteredCount);
        end;
    end;
end;

function TSpellForm.DocAtFilter(const Row_: Integer): Integer;
begin
  if (Row_ >= 0) and (Row_ < FFilteredCount) then
      Result := FFiltered[Row_]
  else
      Result := -1;
end;

procedure TSpellForm.ShowList;
var
  i, docIdx: Integer;
  doc: TCorrectDoc;
  mark, status: string;
begin
  RefreshFilter;
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    for i := 0 to FFilteredCount - 1 do
      begin
        docIdx := FFiltered[i];
        doc := FCore.Docs[docIdx];
        if docIdx = FShownRow then
            mark := '▸ '
        else
            mark := '  ';
        if doc.Dirty then
          begin
            if Length(doc.Plants) - doc.Restored = 0 then
                status := Format('%d/%d 全', [doc.Restored, Length(doc.Plants)])
            else
                status := Format('%d/%d 差%d',
                  [doc.Restored, Length(doc.Plants),
                   Length(doc.Plants) - doc.Restored]);
          end
        else
          begin
            if doc.Over = 0 then
                status := '干净'
            else
                status := Format('干净+%d', [doc.Over]);
          end;
        FListMemo.Lines.Add(mark + Format('#%.3d ', [doc.Index]) +
          Format('%-9s ', [status]) + Utf8Of_(Short_(doc.Original, 12)));
      end;
    if FFilteredCount = 0 then
        FListMemo.Lines.Add('  （没有符合筛选条件的句子）');
  finally
    FListMemo.Lines.EndUpdate;
  end;
  FListCount.Caption := Format('%d / %d 句', [FFilteredCount, FCore.DocCount_]);
end;

procedure TSpellForm.ShowGrid;
var
  i, n: Integer;
  doc: TCorrectDoc;
begin
  n := FFilteredCount;
  if n > GridRows then
      n := GridRows;
  FGrid.RowCount := 1 + n;
  for i := 0 to GridRows - 1 do
    begin
      if i < n then
        begin
          doc := FCore.Docs[FFiltered[i]];
          FGrid.Cells[ColNo, i + 1] := IntToStr(doc.Index);
          if doc.Dirty then
              FGrid.Cells[ColDirty, i + 1] := '脏'
          else
              FGrid.Cells[ColDirty, i + 1] := '干净';
          FGrid.Cells[ColPlanted, i + 1] := IntToStr(Length(doc.Plants));
          FGrid.Cells[ColRestored, i + 1] := IntToStr(doc.Restored);
          FGrid.Cells[ColOver, i + 1] := IntToStr(doc.Over);
          if doc.Fixed <> '' then
              FGrid.Cells[ColPreview, i + 1] := Utf8Of_(Short_(doc.Fixed, 30))
          else
              FGrid.Cells[ColPreview, i + 1] := Utf8Of_(Short_(doc.Original, 30));
        end
      else
        begin
          FGrid.Cells[ColNo, i + 1] := '';
          FGrid.Cells[ColDirty, i + 1] := '';
          FGrid.Cells[ColPlanted, i + 1] := '';
          FGrid.Cells[ColRestored, i + 1] := '';
          FGrid.Cells[ColOver, i + 1] := '';
          FGrid.Cells[ColPreview, i + 1] := '';
        end;
    end;
  FGrid.Invalidate;
end;

// The grid is painted here from scratch: the header row, the hair lines and
// the coloured status chip.
procedure TSpellForm.DoGridDraw(Sender: TObject; aCol, aRow: Integer;
  aRect: TRect; aState: TGridDrawState);
var
  g: TStringGrid;
  cv: TCanvas;
  s: string;
  u: USystemString;
  bg, fg: TColor;
  r, chip: TRect;
  centered: Boolean;
begin
  g := Sender as TStringGrid;
  cv := g.Canvas;
  s := g.Cells[aCol, aRow];
  centered := (aCol = ColNo) or (aCol = ColDirty) or (aCol = ColPlanted) or
    (aCol = ColRestored) or (aCol = ColOver);
  bg := clWhite;
  fg := C_INK;
  if aRow = 0 then
    begin
      bg := C_SOFT;
      fg := C_SLATE;
      centered := True;
    end
  else if gdSelected in aState then
      bg := C_SELBG;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := bg;
  cv.FillRect(aRect);
  cv.Pen.Color := C_LINE;
  cv.Pen.Style := psSolid;
  cv.MoveTo(aRect.Left, aRect.Bottom - 1);
  cv.LineTo(aRect.Right, aRect.Bottom - 1);
  cv.MoveTo(aRect.Right - 1, aRect.Top);
  cv.LineTo(aRect.Right - 1, aRect.Bottom);
  cv.Font.Assign(g.Font);
  cv.Font.Color := fg;
  if aRow = 0 then
      cv.Font.Style := [fsBold]
  else
      cv.Font.Style := [];
  cv.Brush.Style := bsClear;
  if (aCol = ColDirty) and (aRow > 0) then
    begin
      chip := aRect;
      InflateRect(chip, -10, -5);
      cv.Brush.Style := bsSolid;
      if s = '脏' then
        begin
          cv.Brush.Color := C_REDBG;
          cv.Font.Color := C_RED;
        end
      else
        begin
          cv.Brush.Color := C_GREENBG;
          cv.Font.Color := C_GREEN;
        end;
      cv.Pen.Style := psClear;
      cv.RoundRect(chip.Left, chip.Top, chip.Right, chip.Bottom, 12, 12);
      cv.Pen.Style := psSolid;
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      // TextRect clips at the rectangle, so the label cannot spill into the
      // neighbouring cell even when the text is wider than the chip.
      cv.TextRect(chip, chip.Left + ((chip.Right - chip.Left) - cv.TextWidth(s)) div 2,
        chip.Top + ((chip.Bottom - chip.Top) - cv.TextHeight(s)) div 2, s);
      Exit;
    end;
  r := aRect;
  InflateRect(r, -8, 0);
  if centered then
      cv.TextRect(aRect, r.Left + ((r.Right - r.Left) - cv.TextWidth(s)) div 2,
        r.Top + ((r.Bottom - r.Top) - cv.TextHeight(s)) div 2, s)
  else
    begin
      // The preview column is the only one whose content is wider than its
      // cell.  Cut it on character boundaries (never inside an UTF-8 sequence)
      // and mark the cut, so a shorter preview never reads as missing data.
      u := WideOf_(s);
      if cv.TextWidth(s) > (r.Right - r.Left) then
        begin
          while (Length(u) > 1) and
            (cv.TextWidth(Utf8Of_(u) + ELLIPSIS) > (r.Right - r.Left)) do
              SetLength(u, Length(u) - 1);
          u := u + WideOf_(ELLIPSIS);
        end;
      cv.TextRect(aRect, r.Left,
        r.Top + ((r.Bottom - r.Top) - cv.TextHeight(s)) div 2, Utf8Of_(u));
    end;
end;

procedure TSpellForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  docIdx: Integer;
begin
  if Row > 0 then
    begin
      docIdx := DocAtFilter(Row - 1);
      if docIdx >= 0 then
          ShowDetail(docIdx);
    end;
end;

procedure TSpellForm.DoListClick(Sender: TObject);
var
  docIdx: Integer;
begin
  // The caret line is the row the reader clicked; the list is a picker, the
  // document itself is shown in the inspector.
  docIdx := DocAtFilter(FListMemo.CaretPos.Y);
  if docIdx >= 0 then
    begin
      ShowDetail(docIdx);
      ShowList;
    end;
end;

procedure TSpellForm.DoFilterChange(Sender: TObject);
begin
  ShowList;
  ShowGrid;
end;

procedure TSpellForm.DoSearchChange(Sender: TObject);
begin
  ShowList;
  ShowGrid;
end;

procedure TSpellForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      RunFix
  else if Key = VK_F7 then
      DoRunAllClick(nil)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      RunExport;
end;

// ---- summary, kpi, detail --------------------------------------------------

procedure TSpellForm.RefreshKpis;
begin
  if FCore.PlantsEval = 0 then
    begin
      FKpiPlantCap.Caption := '植入错字';
      FKpiPlantVal.Caption := '—';
      FKpiPlantSub.Caption := Format('%d 篇脏句', [FCore.DirtyCount_]);
      FKpiRestoredCap.Caption := '已还原';
      FKpiRestoredVal.Caption := '—';
      FKpiRestoredSub.Caption := '召回率';
      FKpiOverCap.Caption := '多改';
      FKpiOverVal.Caption := '—';
      FKpiOverSub.Caption := '不该动的字';
      FKpiCleanCap.Caption := '干净句被改';
      FKpiCleanVal.Caption := '—';
      FKpiCleanSub.Caption := Format('%d 句干净句', [FCore.CleanCount_]);
      Exit;
    end;
  FKpiPlantCap.Caption := '植入错字';
  FKpiPlantVal.Caption := Format('%d 处', [FCore.PlantsEval]);
  FKpiPlantSub.Caption := Format('%d 篇脏句', [FCore.DirtyCount_]);
  FKpiRestoredCap.Caption := '已还原';
  FKpiRestoredVal.Caption := Format('%d 处', [FCore.RestoredEval]);
  FKpiRestoredSub.Caption := Format('召回 %.1f%%', [FCore.RecallPct_]);
  FKpiOverCap.Caption := '多改';
  FKpiOverVal.Caption := Format('%d 处', [FCore.OverEval]);
  FKpiOverSub.Caption := Format('精度 %.1f%%', [FCore.PrecisionPct_]);
  FKpiCleanCap.Caption := '干净句被改';
  FKpiCleanVal.Caption := Format('%d 句', [FCore.CleanBadAll]);
  FKpiCleanSub.Caption := Format('评估段 %d · 共 %d 句',
    [FCore.CleanBadEval, FCore.CleanCount_]);
end;

procedure TSpellForm.ShowSummary(const Extra: string);
begin
  if FCore.PlantsEval = 0 then
      FSummaryLabel.Caption := '汇总：尚未纠正'
  else
      FSummaryLabel.Caption := '汇总：' + FCore.SummaryLine;
  if Extra <> '' then
      FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  ' + Extra;
  FSummaryLabel.Update;
end;

// One place that writes the pane, so numbers and wording cannot drift apart
// between the first paint and the run that fills them in (before a run, the
// ablation and margin numbers do not exist yet and would read as zeros).
procedure TSpellForm.RefreshInfo;
begin
  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 512 - 错别字纠正：509 只清理「只有一种读法」的噪声；错字有两种读法，所以必须给模型和评测，否则清洗器会改掉人认为正确的字。');
    FInfoMemo.Lines.Add(Format('候选只有一张表：%d 组易混字（在/再、做/作、已/以、未/末、己/已、即/既、象/像、须/需、形/型、占/站、连/联……）。表里的字在真实文本里几乎不混用，所以换字就是错字，而不是文风选择。',
      [FCore.PairCount]));
    FInfoMemo.Lines.Add(Format('模型只有二元字组：从评测集之外的 %d 字训练文本里数「前一个字 + 当前字」「当前字 + 后一个字」，加 0.2 平滑；不查词典、不切词。',
      [FCore.LmChars]));
    if FCore.PlantsEval = 0 then
        FInfoMemo.Lines.Add('判定：每个易混字位上算「留着」与「换成 mate」的分数（字频 + 前邻 + 后邻），只有分数赢过阈值才改。阈值在 50 篇脏句 + 25 句干净句上扫 0.5~8.0 选出，评估只在另外 100 篇脏句 + 50 句干净句上算。')
    else
        FInfoMemo.Lines.Add(Format('判定：每个易混字位上算「留着」与「换成 mate」的分数（字频 + 前邻 + 后邻），只有分数赢过阈值 %.2f 才改。阈值在 50 篇脏句 + 25 句干净句上扫 0.5~8.0 选出，评估只在另外 100 篇脏句 + 50 句干净句上算。',
          [FCore.Margin]));
    FInfoMemo.Lines.Add('真值怎么来：200 句全部取自语料库的留出段，每句至少含一个「锁定词」（已经锁定已、以后锁定以、周末锁定末……）。脏句把锁定字换成 mate，位置记真值；干净句原样不动但同样含锁定词，所以「没乱改」也有分母。锁定词只用来造测试集，纠正器看不到它。');
    FInfoMemo.Lines.Add('三个数字分开看：① 还原（改对了）② 多改（没植入的地方被改）③ 干净句被改（一句都不该动）。只报第一项，就等于只奖励「见字就换」的工具。');
    if FCore.PlantsEval = 0 then
        FInfoMemo.Lines.Add('消融：同一张表、同一条规则、同一个阈值，只把前后邻丢掉，对照带上下文的 F1 —— 这就是两个邻居值多少。')
    else
        FInfoMemo.Lines.Add(Format('消融：同一张表、同一条规则、同一个阈值，只把前后邻丢掉（%d 处还原 / %d 处多改 / F1 %.2f），对照带上下文的 F1 %.2f——这就是两个邻居值多少。',
          [FCore.BaseRestored, FCore.BaseOver, FCore.BaseF1_, FCore.F1_]));
    FInfoMemo.Lines.Add('「改动明细」印选中那篇的原文、纠正后和每一处改动（位置、原字、新字、分数增益）；「导出 CSV」写 <程序名>_spell.csv（201 行）。');
    FInfoMemo.Lines.Add('自动化：--selftest 写 selftest.txt / screen.png / preview.png；--clicks 按五个按钮并写 clicks.png、clicks.txt；--shot=<文件> 只截图；三种模式写完自动退出。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TSpellForm.AddRunU_(const Text_: USystemString; const Ink_: TColor;
  const Bold_: Boolean);
var
  n: Integer;
begin
  if Text_ = '' then
      Exit;
  n := Length(FRuns);
  SetLength(FRuns, n + 1);
  FRuns[n].Text := Text_;
  FRuns[n].Ink := Ink_;
  FRuns[n].Bold := Bold_;
end;

procedure TSpellForm.ShowDetail(const Row: Integer);
var
  i, k, j, pos, tmp: Integer;
  order: array of Integer;
  doc: TCorrectDoc;
  hit, restored: Boolean;
  target: Integer;
begin
  // Nothing selected means "show the first document of the filter": an empty
  // pane after a full run reads as a broken pane, not as "you clicked nothing".
  if Row < 0 then
    begin
      RefreshFilter;
      if FFilteredCount = 0 then
        begin
          FDetailTitle.Caption := '没有符合筛选条件的句子';
          SetLength(FRuns, 0);
          FDetailPaint.Invalidate;
          Exit;
        end;
      target := FFiltered[0];
    end
  else
      target := Row;
  if (target < 0) or (target > High(FCore.Docs)) then
      Exit;
  FShownRow := target;
  doc := FCore.Docs[target];
  if doc.Dirty then
      FDetailTitle.Caption := Format('#%d 脏句 · 植入 %d 处 · 还原 %d · 多改 %d',
        [doc.Index, Length(doc.Plants), doc.Restored, doc.Over])
  else
      FDetailTitle.Caption := Format('#%d 干净句 · 含锁定词 · 一字不该动（被改 %d）',
        [doc.Index, doc.Over]);
  SetLength(FRuns, 0);
  AddRun_('原文    ', C_SLATE, True);
  for i := 1 to Length(doc.Original) do
    begin
      hit := False;
      for k := 0 to High(doc.Plants) do
        if (doc.Plants[k].Pos = i) and (Ord(doc.Original[i]) = doc.Plants[k].WrongCode) then
          begin
            hit := True;
            Break;
          end;
      if hit then
          AddRunU_(Copy(doc.Original, i, 1), C_RED, True)
      else
          AddRunU_(Copy(doc.Original, i, 1), C_INK, False);
    end;
  AddRun_(sLineBreak + '纠正后  ', C_SLATE, True);
  for i := 1 to Length(doc.Fixed) do
    begin
      hit := False;
      restored := False;
      for k := 0 to High(doc.Plants) do
        if doc.Plants[k].Pos = i then
          begin
            hit := True;
            restored := Ord(doc.Fixed[i]) = doc.Plants[k].RightCode;
            Break;
          end;
      if hit and restored then
          AddRunU_(Copy(doc.Fixed, i, 1), C_GREEN, True)
      else if hit then
          AddRunU_(Copy(doc.Fixed, i, 1), C_RED, True)
      else
          AddRunU_(Copy(doc.Fixed, i, 1), C_INK, False);
    end;
  AddRun_(sLineBreak, C_INK, False);
  if doc.Dirty then
    begin
      AddRun_(Format('%d 处植入，还原 %d，多改 %d',
        [Length(doc.Plants), doc.Restored, doc.Over]), C_INK, True);
      // Plant list order follows generation, not the text; sort by position so
      // the reader follows the sentence instead of jumping back and forth.
      SetLength(order, Length(doc.Plants));
      for k := 0 to High(order) do
          order[k] := k;
      for k := 1 to High(order) do
        begin
          tmp := order[k];
          j := k - 1;
          while (j >= 0) and (doc.Plants[order[j]].Pos > doc.Plants[tmp].Pos) do
            begin
              order[j + 1] := order[j];
              Dec(j);
            end;
          order[j + 1] := tmp;
        end;
      for k := 0 to High(order) do
        begin
          restored := (doc.Plants[order[k]].Pos <= Length(doc.Fixed)) and
            (Ord(doc.Fixed[doc.Plants[order[k]].Pos]) =
             doc.Plants[order[k]].RightCode);
          AddRun_(sLineBreak + Format('  第 %d 字  ',
            [doc.Plants[order[k]].Pos]), C_SLATE, False);
          AddRunU_(Code_(doc.Plants[order[k]].WrongCode), C_RED, True);
          AddRun_(' → ', C_SLATE, False);
          AddRunU_(Code_(doc.Plants[order[k]].RightCode), C_GREEN, True);
          AddRun_('  ', C_SLATE, False);
          if restored then
              AddRun_('已还原', C_GREEN, True)
          else
              AddRun_('未还原', C_RED, True);
        end;
    end
  else
    begin
      if doc.Over = 0 then
          AddRun_('干净句，一字未动', C_GREEN, True)
      else
          AddRun_(Format('干净句被改了 %d 处', [doc.Over]), C_RED, True);
    end;
  FDetailPaint.Invalidate;
end;

procedure TSpellForm.AddRun_(const Text_: string; const Ink_: TColor;
  const Bold_: Boolean);
begin
  AddRunU_(WideOf_(Text_), Ink_, Bold_);
end;

// Drawing runs: left to right, wrapped at the client edge, each character in
// the colour the run carries.  This replaces the TRichEdit of the VCL build.
procedure TSpellForm.DoDetailPaint(Sender: TObject);
var
  cv: TCanvas;
  i, k, x, y, lineH, right: Integer;
  w: Integer;
  ch, unit_: USystemString;
  s: string;
  code: Word;
begin
  cv := FDetailPaint.Canvas;
  cv.Brush.Color := clWhite;
  cv.Brush.Style := bsSolid;
  cv.FillRect(FDetailPaint.ClientRect);
  cv.Brush.Style := bsClear;
  cv.Font.Assign(FDetailPaint.Font);
  lineH := cv.TextHeight('国') + 4;
  right := FDetailPaint.ClientWidth - 6;
  x := 4;
  y := 3;
  for i := 0 to High(FRuns) do
    begin
      cv.Font.Color := FRuns[i].Ink;
      if FRuns[i].Bold then
          cv.Font.Style := [fsBold]
      else
          cv.Font.Style := [];
      for k := 1 to Length(FRuns[i].Text) do
        begin
          unit_ := FRuns[i].Text[k];
          code := Ord(unit_[1]);
          // A break is CR LF in two characters.  CR moves to the next line, the
          // LF right after it is swallowed, so one break never becomes two.
          if code = 13 then
            begin
              x := 4;
              Inc(y, lineH);
              Continue;
            end;
          if code = 10 then
              Continue;
          ch := unit_;
          s := Utf8Of_(ch);
          w := cv.TextWidth(s);
          if w <= 0 then
              w := lineH div 2;
          if (x + w > right) and (x > 4) then
            begin
              x := 4;
              Inc(y, lineH);
            end;
          if y + lineH <= FDetailPaint.ClientHeight then
              cv.TextOut(x, y, s);
          Inc(x, w);
        end;
    end;
end;

// ---- runs ------------------------------------------------------------------

procedure TSpellForm.RunGenerate;
begin
  if not FCore.GenerateDocs_ then
    begin
      SetStatus('语料不可用：' + FCore.ErrorText);
      Exit;
    end;
  FCore.PlantsEval := 0;
  FCore.RestoredEval := 0;
  FCore.OverEval := 0;
  FCore.CleanBadEval := 0;
  FShownRow := -1;
  ShowList;
  ShowGrid;
  ShowSummary('');
  RefreshKpis;
  SetLength(FRuns, 0);
  FDetailPaint.Invalidate;
  FDetailTitle.Caption := '';
  if FFilteredCount > 0 then
      ShowDetail(FFiltered[0]);
  SetStatus(Format('已生成 %d 句（脏 %d / 干净 %d），模型 %d 字 %d 个二元组',
    [FCore.DocCount_, FCore.DirtyCount_, FCore.CleanCount_, FCore.LmChars,
     FCore.LmBigrams]));
end;

procedure TSpellForm.RunFix;
begin
  if FCore.DocCount_ = 0 then
    begin
      RunGenerate;
      if FCore.DocCount_ = 0 then
          Exit;
    end;
  FCore.RunAll_;
  FShownRow := -1;
  ShowList;
  ShowGrid;
  ShowSummary('');
  RefreshInfo;
  RefreshKpis;
  ShowDetail(-1);
  SetStatus(Format('纠正完成：还原 %d / 植入 %d，多改 %d，干净句被改 %d，阈值 %.2f，%d ms',
    [FCore.RestoredEval, FCore.PlantsEval, FCore.OverEval, FCore.CleanBadEval,
     FCore.Margin, FCore.Ms]));
end;

procedure TSpellForm.RunDetail;
begin
  ShowDetail(FShownRow);
  SetStatus('已刷新选中语料的改动明细');
end;

procedure TSpellForm.RunExport;
var
  detail: string;
begin
  FLastCsv := ExeSideFile('spell.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TSpellForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TSpellForm.DoFixClick(Sender: TObject);
begin
  RunFix;
end;

procedure TSpellForm.DoDetailClick(Sender: TObject);
begin
  RunDetail;
end;

procedure TSpellForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TSpellForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  if FCore.DocCount_ = 0 then
      Exit;
  RunFix;
  RunExport;
end;

procedure TSpellForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TSpellForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the
    message loop holding a dead form, so Close looked like it did nothing; hide
    it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

function TSpellForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  i, k, bad, idem: Integer;
  changes: TNLP_FixChanges;
  s: USystemString;
  csvLines: TStringList;
  detail: string;
  okLen, okTruth: Boolean;
begin
  Checks := TPortChecks.Create;
  try
    // The self test measures the shipped state, so it runs the desk first.
    FStep := 'run-fix';
    RunFix;
    // The info pane is rewritten after a correction pass; a stale number there
    // is a silent lie, so the shipped text is checked against the field itself.
    FStep := 'info-numbers';
    Checks.Check('info-numbers',
      Pos(Format('F1 %.2f', [FCore.BaseF1_]), FInfoMemo.Lines.Text) > 0,
      'info pane matches the measured ablation');
    Checks.Check('model-chars', FCore.LmChars >= 1000,
      Format('chars=%d', [FCore.LmChars]));
    Checks.Check('model-bigrams', FCore.LmBigrams >= 1000,
      Format('bigrams=%d', [FCore.LmBigrams]));
    Checks.Check('vocab', FCore.LmVocab >= 500,
      Format('vocab=%d', [FCore.LmVocab]));
    Checks.Check('pair-count', FCore.PairCount = 31,
      Format('pairs=%d', [FCore.PairCount]));
    Checks.Check('pin-words', FCore.PinCount >= 150,
      Format('words=%d', [FCore.PinCount]));
    Checks.Check('doc-count', FCore.DocCount_ = DOC_COUNT,
      Format('docs=%d', [FCore.DocCount_]));
    Checks.Check('dirty-split',
      (FCore.DirtyCount_ = DIRTY_DOCS) and (FCore.CleanCount_ = CLEAN_DOCS),
      Format('dirty=%d clean=%d', [FCore.DirtyCount_, FCore.CleanCount_]));
    Checks.Check('plants-eval', FCore.PlantsEval >= 150,
      Format('plants=%d', [FCore.PlantsEval]));

    // Every planted character must really be the wrong one, and every plant
    // must name the character the pin word pins.
    FStep := 'plants-truth';
    bad := 0;
    okTruth := True;
    for i := 0 to FCore.DocCount_ - 1 do
      if FCore.Docs[i].Dirty then
        for k := 0 to High(FCore.Docs[i].Plants) do
          begin
            if (FCore.Docs[i].Plants[k].Pos <= Length(FCore.Docs[i].Original)) and
               (Ord(FCore.Docs[i].Original[FCore.Docs[i].Plants[k].Pos]) <>
                FCore.Docs[i].Plants[k].WrongCode) then
                Inc(bad);
            if FCore.Docs[i].Plants[k].RightCode =
               FCore.Docs[i].Plants[k].WrongCode then
                okTruth := False;
          end;
    Checks.Check('plants-are-truth', bad = 0, Format('mismatch=%d', [bad]));
    Checks.Check('plant-pairs-differ', okTruth, 'right<>wrong');

    // No change may move a character or change the length.
    FStep := 'length';
    okLen := True;
    for i := 0 to FCore.DocCount_ - 1 do
      if Length(FCore.Docs[i].Fixed) <> Length(FCore.Docs[i].Original) then
          okLen := False;
    Checks.Check('length-preserved', okLen, 'fixed length = original length');

    FStep := 'quality';
    Checks.Check('recall', FCore.RecallPct_ >= 60.0,
      Format('%.1f%%', [FCore.RecallPct_]));
    Checks.Check('precision', FCore.PrecisionPct_ >= 90.0,
      Format('%.1f%%', [FCore.PrecisionPct_]));
    Checks.Check('clean-changed-low', FCore.CleanBadAll <= 2,
      Format('changed=%d/%d', [FCore.CleanBadAll, CLEAN_DOCS]));
    Checks.Check('context-beats-prior', FCore.BaseF1_ < FCore.F1_,
      Format('with-context=%.2f prior-only=%.2f', [FCore.F1_, FCore.BaseF1_]));
    Checks.Check('margin-range', (FCore.Margin >= 0.5) and (FCore.Margin <= 8.0),
      Format('margin=%.2f', [FCore.Margin]));

    // Correcting an already corrected text must be a no-op: a corrector that
    // keeps flipping the same character is not converging.
    FStep := 'idempotent';
    idem := 0;
    for i := 0 to 4 do
      begin
        s := FCore.Docs[i].Fixed;
        FCore.CorrectAgain_(s, changes);
        if Length(changes) <> 0 then
            Inc(idem);
      end;
    Checks.Check('idempotent', idem = 0, Format('flipped=%d/5', [idem]));

    FStep := 'csv';
    FLastCsv := ExeSideFile('spell.csv');
    Checks.Check('csv-written', FCore.ExportCsv(FLastCsv, detail), detail);
    csvLines := TStringList.Create;
    try
      csvLines.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', csvLines.Count = DOC_COUNT + 1,
        Format('rows=%d', [csvLines.Count]));
      Checks.Check('csv-header',
        (csvLines.Count > 0) and (Pos('是否脏', csvLines[0]) > 0) and
        (Pos('变更', csvLines[0]) > 0), Copy(csvLines[0], 1, 30));
    finally
      csvLines.Free;
    end;

    Checks.Check('speed', FCore.Ms <= 8000, Format('%d ms', [FCore.Ms]));
    Checks.Check('evidence-file', HasArg('--selftest'), 'selftest mode');

    FSummaryLabel.Caption := '汇总：' + FCore.SummaryLine;
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [Checks.PassCount, Checks.FailCount, ExtractFileName(FLastCsv)]));
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TSpellForm.SaveGridShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
  Crop := TBitmap.Create;
  try
    Crop.Width := FGridCard.Width;
    Crop.Height := FGridCard.Height;
    FGridCard.PaintTo(Crop.Canvas, 0, 0);
    Result := SaveBitmapPng(Crop, FileName);
  finally
    Crop.Free;
  end;
end;

procedure TSpellForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

procedure TSpellForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg: string;
  FailCount, Clicked, I2: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      ApplyGridLayout;
      Clicked := 0;
      DoGenClick(nil);
      Inc(Clicked);
      DoFixClick(nil);
      Inc(Clicked);
      DoDetailClick(nil);
      Inc(Clicked);
      DoExportClick(nil);
      Inc(Clicked);
      DoRunAllClick(nil);
      Inc(Clicked);
      // Beyond the five buttons, walk the paths a reader actually takes: the
      // filter, the search box, picking a line in the list, a grid row and the
      // second tab page.  Each one has to leave the window in a valid state.
      if FFilterCombo.Items.Count > 1 then
        begin
          FFilterCombo.ItemIndex := 1;
          DoFilterChange(nil);
          Inc(Clicked);
        end;
      FSearchEdit.Text := '书';
      DoSearchChange(nil);
      Inc(Clicked);
      if FListMemo.Lines.Count > 0 then
        begin
          FListMemo.CaretPos := Point(0, 0);
          DoListClick(nil);
          Inc(Clicked);
        end;
      FSearchEdit.Text := '';
      DoSearchChange(nil);
      if FGrid.RowCount > 3 then
        begin
          FGrid.Row := 3;
          Inc(Clicked);
        end;
      FTabs.ActivePageIndex := 1;
      Application.ProcessMessages;
      Inc(Clicked);
      SaveFormPng(Self, ExeSideFile('clicks_tab2.png'));
      FTabs.ActivePageIndex := 0;
      FGrid.Row := 1;
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('DOCS=' + IntToStr(FCore.DocCount_));
        Lines.Add('CHARS=' + IntToStr(FCore.TotalChars));
        Lines.Add('PLANTS=' + IntToStr(FCore.PlantsEval));
        Lines.Add('RESTORED=' + IntToStr(FCore.RestoredEval));
        Lines.Add('OVER=' + IntToStr(FCore.OverEval));
        Lines.Add('CLEAN_CHANGED=' + IntToStr(FCore.CleanBadEval));
        Lines.Add('MARGIN=' + FormatFloat('0.00', FCore.Margin));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('shot=' + ExtractFileName(ExeSideFile('clicks.png')));
        Lines.Add('shot2=' + ExtractFileName(ExeSideFile('clicks_tab2.png')));
        Lines.Add('filtered=' + IntToStr(FFilteredCount));
        Lines.Add('--- grid ---');
        for I2 := 1 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColNo, I2] + ' | ' + FGrid.Cells[ColDirty, I2] +
              ' | ' + FGrid.Cells[ColPlanted, I2] + ' | ' +
              FGrid.Cells[ColRestored, I2] + ' | ' +
              FGrid.Cells[ColOver, I2]);
        Lines.Add('--- detail ---');
        Lines.Add('selected=#' + IntToStr(FShownRow));
        Lines.Add(FDetailTitle.Caption);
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
      ApplyGridLayout;
      Sleep(200);
      if not SaveGridShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);

      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('docs=%d dirty=%d clean=%d chars=%d',
          [FCore.DocCount_, FCore.DirtyCount_, FCore.CleanCount_, FCore.TotalChars]));
        Lines.Add(Format('plants=%d restored=%d over=%d clean-changed=%d',
          [FCore.PlantsEval, FCore.RestoredEval, FCore.OverEval,
           FCore.CleanBadEval]));
        Lines.Add(Format('P=%.1f R=%.1f F1=%.2f margin=%.2f',
          [FCore.PrecisionPct_, FCore.RecallPct_, FCore.F1_, FCore.Margin]));
        Lines.Add(Format('prior-only restored=%d over=%d F1=%.2f',
          [FCore.BaseRestored, FCore.BaseOver, FCore.BaseF1_]));
        Lines.Add(Format('ms=%d', [FCore.Ms]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('--- tune ---');
        Lines.AddStrings(FCore.TuneLog);
        Lines.Add('summary=' + FSummaryLabel.Caption);
        Lines.Add('ui=' + ExtractFileName(UiFile));
        // Layout facts, so a half visible grid row is caught by the report and
        // not only by an eye on the screenshot.
        Lines.Add(Format('ui-metrics row=%d head=%d grid=%d card=%d sheet=%d paint=%d',
          [FGrid.DefaultRowHeight, FGrid.RowHeights[0], FGrid.Height,
           FGridCard.Height, FDetailSheet.ClientHeight, FDetailPaint.Height]));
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
      RunFix;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  Show;
  Application.ProcessMessages;
  SetStatus('正在生成语料并首次纠正…');
  Application.ProcessMessages;
  if FCore.DocCount_ = 0 then
      RunGenerate;
  RunFix;
  Application.Run;
end;

end.
