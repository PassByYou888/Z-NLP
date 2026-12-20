unit _513_NewWordForm;

{
  Demo 513 - 新词发现台 (new word discovery desk), LCL edition.

  Layout: light title strip, white command bar, four KPI cards, a candidate list
  on the left, a six-column table on the right and a context pane under it.
  Every control and every caption comes from _513_NewWordForm.lfm; this unit only
  fills in data: column geometry, list rows, card figures and the context text.

  The table is painted cell by cell because the verdict cell is a chip and a
  stock TStringGrid cannot colour one cell without repainting the row.

  Modes: --selftest writes selftest.txt + screen.png + preview.png,
  --clicks presses the real buttons, --shot=<file> grabs the window, and with no
  argument the form runs the whole chain once and hands the window to the loop.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids, Dialogs, Types, LCLType,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.NewWord,
  _513_NewWordCore, NLPDemo.Kit;

type
  TNewWordForm = class(TForm)
  published
    // Every control and every event named in the .lfm has to be published,
    // otherwise the streamer rejects the property at load time.
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FGenButton: TButton;
    FFixButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FThreshLabel: TLabel;

    FKpiChars: TPanel;
    FCharsCap: TLabel;
    FCharsVal: TLabel;
    FCharsSub: TLabel;
    FKpiCands: TPanel;
    FCandsCap: TLabel;
    FCandsVal: TLabel;
    FCandsSub: TLabel;
    FKpiKnown: TPanel;
    FKnownCap: TLabel;
    FKnownVal: TLabel;
    FKnownSub: TLabel;
    FKpiNew: TPanel;
    FNewCap: TLabel;
    FNewVal: TLabel;
    FNewSub: TLabel;

    FFilterAll: TButton;
    FFilterNew: TButton;
    FFilterKnown: TButton;
    FSearchHint: TLabel;
    FSearchBox: TPanel;
    FSearchInner: TPanel;
    FSearchEdit: TEdit;

    FListCard: TPanel;
    FListTitle: TLabel;
    FListCount: TLabel;
    FListHead: TLabel;
    FListMemo: TMemo;

    FGridCard: TPanel;
    FGridTitle: TLabel;
    FGrid: TStringGrid;

    FDetailCard: TPanel;
    FDetailHead: TLabel;
    FDetailTitle: TLabel;
    FDetailPaint: TPanel;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoGenClick(Sender: TObject);
    procedure DoMineClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoListClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoFilterBtn(Sender: TObject);
    procedure DoSearchChange(Sender: TObject);
    procedure DoSearchFocus(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoDetailPaint(Sender: TObject);
  private
    FCore: TNewWordCore;
    FReport: string;
    FLastCsv: string;
    FFiltered: array of Integer;
    FShownRow: Integer;
    FFilterActive: Integer;
    FQuery: string;
    FRuns: array of record
      Text: USystemString;
      Ink: TColor;
      Bold: Boolean;
    end;

    procedure BuildUI;
    procedure ApplyGridLayout;
    procedure SetStatus(const Text_: string);
    procedure RefreshKpis;
    procedure RefreshFilter;
    procedure FillGrid;
    procedure FillList;
    procedure ShowDetail(const Row: Integer);
    procedure UpdateSummary;
    procedure AddRunU_(const Text_: USystemString; const Ink_: TColor;
      const Bold_: Boolean);
    procedure AddRun_(const Text_: string; const Ink_: TColor;
      const Bold_: Boolean);
    function RunSelfTest: Integer;
    function OutputPath(const FileName: string): string;
    function SaveGridShot(const FileName: string): Boolean;
    procedure Execute;
    procedure CaptureShot(const ShotArg: string);
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  NewWordForm: TNewWordForm;

implementation

{$R *.lfm}

const
  // The palette, kept in one place so the window cannot drift into grey.
  C_INK = TColor($001A1A1A);        // main text
  C_SLATE = TColor($00333333);      // secondary text
  C_MUTED = TColor($00505050);      // hint text
  C_LINE = TColor($00BFBFBF);       // hairline
  C_SOFT = TColor($00F4F4F4);       // quiet fill
  C_ACCENT = TColor($009E5A00);     // primary figure
  C_ACCENT2 = TColor($007A4600);    // second figure
  C_GREEN = TColor($00006000);      // dictionary hit
  C_GREENBG = TColor($00E8F5E8);    // dictionary chip
  C_AMBER = TColor($00005080);      // new word
  C_AMBERBG = TColor($00DCF3FF);    // new word chip
  C_SEARCH_PH = '输入词或片段…';

  ColNo = 0;
  ColWord = 1;
  ColScore = 2;
  ColFreq = 3;
  ColPmi = 4;
  ColVerdict = 5;

{ UTF-8 bytes -> UTF-16 and back.  The window shows text; the model speaks
  WideString, and the two must never be mixed through the ambient code page. }
function WideOf_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

function Utf8Of_(const W: USystemString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(W);
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

{ Cuts a line to a character budget and marks the cut.  The status bar is one
  line wide; a full export path used to run over the summary underneath it. }
function Short8_(const S: string; const Max_: Integer): string;
var
  U: USystemString;
begin
  U := WideOf_(S);
  if (Max_ > 1) and (Length(U) > Max_) then
      Result := Utf8Of_(Copy(U, 1, Max_ - 1) + '…')
  else
      Result := S;
end;

{ Left aligned padding by characters, not bytes: a UTF-8 Chinese character is
  three bytes, so Format's %-6s would pad a four character word as if it were
  twelve. }
function Pad_(const W: WideString; const Width_: Integer): string;
begin
  Result := U8_(W);
  if Length(W) < Width_ then
      Result := Result + StringOfChar(' ', Width_ - Length(W));
end;

{ One KPI card is three labels, and every card is filled the same way: caption
  in muted text, figure in the card's ink, note under it.  Keeping it in one
  routine is what stopped the four cards drifting apart. }
procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TNewWordForm.Create(AOwner: TComponent);
begin
  // inherited Create streams the window out of _513_NewWordForm.lfm: the whole
  // layout is data, nothing below builds a control.
  inherited Create(AOwner);
  FCore := TNewWordCore.Create;
  FShownRow := -1;
  FFilterActive := 0;
  FQuery := '';
  Caption := 'NLP 513 新词发现台';
  Application.Title := Caption;
end;

function TNewWordForm.OutputPath(const FileName: string): string;
begin
  // Artefacts sit next to the exe and carry its name, so two demos in the same
  // folder can never overwrite each other's report.
  Result := ExeSideFile(FileName);
  ForceDirectories(FCore.OutputDir_);
end;

{ The preview is the table alone: it is the part a reader compares between two
  runs, and a full window shot wastes pixels on chrome.  PaintTo draws the live
  control into an offscreen bitmap, so no screen grab and no window focus. }
function TNewWordForm.SaveGridShot(const FileName: string): Boolean;
var
  Bmp: TBitmap;
begin
  Result := False;
  if FileName = '' then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Width := FGrid.Width;
    Bmp.Height := FGrid.Height;
    Bmp.Canvas.Brush.Color := clWhite;
    Bmp.Canvas.FillRect(0, 0, Bmp.Width, Bmp.Height);
    FGrid.PaintTo(Bmp.Canvas.Handle, 0, 0);
    Result := SaveBitmapPng(Bmp, FileName);
  finally
    Bmp.Free;
  end;
end;

procedure TNewWordForm.SetStatus(const Text_: string);
begin
  // The bar is one line wide: cut the text, keep the whole sentence in the hint
  // so nothing is lost, only shortened on screen.
  FStatusLabel.Caption := Short8_(Text_, 34);
  FStatusLabel.Hint := Text_;
  FStatusLabel.ShowHint := True;
end;

procedure TNewWordForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.  What is
  // left here are the things a .lfm cannot carry - the accent look of the
  // filter buttons, the column widths of the table and the text of the cards.
  FSearchEdit.Text := C_SEARCH_PH;
  FSearchEdit.Font.Color := C_MUTED;

  SetCard_(FCharsCap, FCharsVal, FCharsSub, '语料字数', '—', '评论语料，上限 24 万', C_ACCENT);
  SetCard_(FCandsCap, FCandsVal, FCandsSub, '候选词', '—', '频次/凝固度/自由度门槛', C_ACCENT2);
  SetCard_(FKnownCap, FKnownVal, FKnownSub, '词典命中率', '—', '对照 freq_all 词表', C_GREEN);
  SetCard_(FNewCap, FNewVal, FNewSub, '新词', '—', '词典未收录', C_AMBER);

  ApplyGridLayout;
  RefreshKpis;
  RefreshFilter;
  UpdateSummary;
end;

procedure TNewWordForm.ApplyGridLayout;
begin
  // Column geometry is data, not chrome, but LCL rewrites a grid once the form
  // is first shown; the widths are therefore applied again after Show.
  FGrid.FixedRows := 1;
  FGrid.FixedCols := 0;
  FGrid.ColWidths[ColNo] := 48;
  FGrid.ColWidths[ColWord] := 380;
  FGrid.ColWidths[ColScore] := 72;
  FGrid.ColWidths[ColFreq] := 76;
  FGrid.ColWidths[ColPmi] := 104;
  // 772 px total; the grid loses ~19 px to its vertical scrollbar, and a column
  // that overflows makes LCL add a horizontal bar that eats a whole row.
  FGrid.ColWidths[ColVerdict] := 92;
  FGrid.Cells[ColNo, 0] := '序号';
  FGrid.Cells[ColWord, 0] := '词';
  FGrid.Cells[ColScore, 0] := '得分';
  FGrid.Cells[ColFreq, 0] := '频次';
  FGrid.Cells[ColPmi, 0] := '凝固度';
  FGrid.Cells[ColVerdict, 0] := '判定';
end;

procedure TNewWordForm.RefreshKpis;
var
  S: TNewWordFindStats;
begin
  if not FCore.Prepared_ then
      Exit;
  S := FCore.Stats_;
  SetCard_(FCharsCap, FCharsVal, FCharsSub, '语料字数',
    FormatFloat('#,##0', S.Chars), '清洗评论 · 上限 24 万', C_ACCENT);
  SetCard_(FCandsCap, FCandsVal, FCandsSub, '候选词',
    IntToStr(S.Cands), '频次/凝固度/自由度门槛', C_ACCENT2);
  SetCard_(FKnownCap, FKnownVal, FKnownSub, '词典命中率',
    Format('%.1f%%', [FCore.KnownRate_]),
    Format('精确率 · %d / %d 命中', [S.KnownWords, S.Cands]), C_GREEN);
  if S.Cands > 0 then
      SetCard_(FNewCap, FNewVal, FNewSub, '新词', IntToStr(S.NewWords),
        Format('占候选 %.1f%%', [S.NewWords * 100 / S.Cands]), C_AMBER)
  else
      SetCard_(FNewCap, FNewVal, FNewSub, '新词', '—', '词典里没有、值得人工看',
        C_AMBER);
end;

procedure TNewWordForm.RefreshFilter;
var
  I: Integer;
  It: TNewWordItem;
  Keep: Boolean;
  Word8: string;
begin
  SetLength(FFiltered, 0);
  if FCore.Count_ = 0 then
    begin
      FListMemo.Lines.Clear;
      FillGrid;
      FListCount.Caption := '0 条';
      Exit;
    end;
  for I := 0 to FCore.Count_ - 1 do
    begin
      It := FCore.Item_(I);
      Keep := True;
      if FFilterActive = 1 then
          Keep := not It.Known
      else if FFilterActive = 2 then
          Keep := It.Known;
      if Keep and (FQuery <> '') then
        begin
          Word8 := U8_(It.Word);
          Keep := Pos(FQuery, Word8) > 0;
        end;
      if Keep then
        begin
          SetLength(FFiltered, Length(FFiltered) + 1);
          FFiltered[High(FFiltered)] := I;
        end;
    end;
  FillList;
  FillGrid;
  FListCount.Caption := Format('%d 条', [Length(FFiltered)]);
end;

procedure TNewWordForm.FillList;
var
  I, Row: Integer;
  It: TNewWordItem;
  Mark: string;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    for I := 0 to High(FFiltered) do
      begin
        Row := FFiltered[I];
        It := FCore.Item_(Row);
        if Row = FShownRow then
            Mark := '▸'
        else
            Mark := ' ';
        FListMemo.Lines.Add(Format('%s %s %5d %5.1f',
          [Mark, Pad_(It.Word, 6), It.Freq, It.Pmi]));
      end;
    if Length(FFiltered) = 0 then
        FListMemo.Lines.Add('  （没有符合筛选条件的候选词）');
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TNewWordForm.FillGrid;
var
  I, Row: Integer;
  It: TNewWordItem;
begin
  FGrid.RowCount := 1 + Length(FFiltered);
  for I := 0 to High(FFiltered) do
    begin
      Row := FFiltered[I];
      It := FCore.Item_(Row);
      FGrid.Cells[ColNo, I + 1] := IntToStr(I + 1);
      FGrid.Cells[ColWord, I + 1] := U8_(It.Word);
      FGrid.Cells[ColScore, I + 1] := Format('%.0f', [It.Score]);
      FGrid.Cells[ColFreq, I + 1] := IntToStr(It.Freq);
      FGrid.Cells[ColPmi, I + 1] := Format('%.1f', [It.Pmi]);
      if It.Known then
          FGrid.Cells[ColVerdict, I + 1] := '词典'
      else
          FGrid.Cells[ColVerdict, I + 1] := '新词';
    end;
  FGrid.Invalidate;
  if Length(FFiltered) > 0 then
    begin
      FShownRow := FFiltered[0];
      ShowDetail(FShownRow);
    end
  else
    begin
      SetLength(FRuns, 0);
      FDetailPaint.Invalidate;
      FDetailTitle.Caption := '没有选中的词';
    end;
end;

procedure TNewWordForm.AddRunU_(const Text_: USystemString; const Ink_: TColor;
  const Bold_: Boolean);
var
  n: Integer;
begin
  n := Length(FRuns);
  SetLength(FRuns, n + 1);
  FRuns[n].Text := Text_;
  FRuns[n].Ink := Ink_;
  FRuns[n].Bold := Bold_;
end;

procedure TNewWordForm.AddRun_(const Text_: string; const Ink_: TColor;
  const Bold_: Boolean);
begin
  AddRunU_(WideOf_(Text_), Ink_, Bold_);
end;

procedure TNewWordForm.ShowDetail(const Row: Integer);
var
  It: TNewWordItem;
  S: TNewWordFindStats;
begin
  if (Row < 0) or (Row >= FCore.Count_) then
      Exit;
  FShownRow := Row;
  It := FCore.Item_(Row);
  S := FCore.Stats_;
  FDetailTitle.Caption := Format('#%s · 频次 %d · 凝固度 %.1f bits · 左熵 %.1f / 右熵 %.1f',
    [U8_(It.Word), It.Freq, It.Pmi, It.LeftEnt, It.RightEnt]);
  SetLength(FRuns, 0);
  AddRun_('词：' + U8_(It.Word), C_INK, True);
  AddRun_(Format('   判定：%s   得分 %.1f',
    [IfThenStr(It.Known, '词典词', '新词'), It.Score]), C_SLATE, False);
  AddRun_(sLineBreak, C_INK, False);
  AddRun_(Format('候选 %d 条，其中词典词 %d、新词 %d；召回 %.1f%%，F1 %.2f。',
    [S.Cands, S.KnownWords, S.NewWords, FCore.Recall_, FCore.F1_]), C_MUTED, False);
  AddRun_(sLineBreak, C_INK, False);
  AddRun_(FCore.Context_(U8_(It.Word), 4), C_SLATE, False);
  FDetailPaint.Invalidate;
end;

procedure TNewWordForm.UpdateSummary;
var
  S: TNewWordFindStats;
begin
  // The full sentence lives in the report; the footer carries one line only,
  // because a footer wider than the window is just a hidden ellipsis.
  if FCore.Prepared_ and (FCore.Count_ > 0) then
    begin
      S := FCore.Stats_;
      FSummaryLabel.Caption := Format(
        '汇总：候选 %d · 词典词 %d（%.1f%%）· 新词 %d · 召回 %.1f%% · F1 %.2f',
        [S.Cands, S.KnownWords, FCore.KnownRate_, S.NewWords, FCore.Recall_,
         FCore.F1_]);
    end
  else
      FSummaryLabel.Caption := '汇总：尚未发现；点「全流程」生成语料并跑一遍。';
end;

// Drawing runs: left to right, wrapped at the client edge, each character in
// the ink the run carries.  This replaces the TRichEdit of the VCL build,
// because the Lazarus base install has no rich memo package.
procedure TNewWordForm.DoDetailPaint(Sender: TObject);
var
  cv: TCanvas;
  i, k, x, y, lineH, right: Integer;
  w: Integer;
  unit_: USystemString;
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
          s := Utf8Of_(unit_);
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

procedure TNewWordForm.DoGenClick(Sender: TObject);
begin
  SetStatus('正在读取语料与词典…');
  Application.ProcessMessages;
  if not FCore.Prepare_ then
    begin
      SetStatus('语料不可用：' + FCore.ErrorText_);
      Exit;
    end;
  RefreshKpis;
  RefreshFilter;
  UpdateSummary;
  SetStatus(Format('语料就绪：%s 字，词典 %s 词',
    [FormatFloat('#,##0', FCore.Stats_.Chars),
     FormatFloat('#,##0', FCore.Stats_.LexWords)]));
end;

procedure TNewWordForm.DoMineClick(Sender: TObject);
begin
  if not FCore.Prepared_ then
    begin
      DoGenClick(Sender);
      if not FCore.Prepared_ then
          Exit;
    end;
  SetStatus('正在发现新词：凝固度 → 自由度 → 排序…');
  Application.ProcessMessages;
  if not FCore.Mine_ then
    begin
      SetStatus('发现失败：' + FCore.ErrorText_);
      Exit;
    end;
  RefreshKpis;
  RefreshFilter;
  UpdateSummary;
  SetStatus(Format('发现完成：候选 %d 条，用时 %d ms', [FCore.Count_, FCore.MineMs]));
end;

procedure TNewWordForm.DoExportClick(Sender: TObject);
begin
  if FCore.Count_ = 0 then
    begin
      SetStatus('还没有结果可导出');
      Exit;
    end;
  if FCore.ExportCsv_ then
    begin
      FLastCsv := FCore.LastCsv_;
      SetStatus('已导出：' + ExtractFileName(FLastCsv));
    end
  else
      SetStatus('导出失败');
end;

procedure TNewWordForm.DoRunAllClick(Sender: TObject);
begin
  DoGenClick(Sender);
  if not FCore.Prepared_ then
      Exit;
  DoMineClick(Sender);
  if FCore.Count_ > 0 then
      DoExportClick(Sender);
end;

procedure TNewWordForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TNewWordForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the
    message loop holding a dead form, so Close looked like it did nothing; hide
    it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TNewWordForm.DoListClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := FListMemo.CaretPos.Y;
  if (Idx >= 0) and (Idx < Length(FFiltered)) then
    begin
      ShowDetail(FFiltered[Idx]);
      FillList;
    end;
end;

procedure TNewWordForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  if (Row >= 1) and (Row - 1 < Length(FFiltered)) then
    begin
      ShowDetail(FFiltered[Row - 1]);
      FillList;
      FListMemo.Invalidate;
    end;
end;

procedure TNewWordForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  g: TStringGrid;
  cv: TCanvas;
  s: string;
  bg, fg: TColor;
  r, chip: TRect;
  centered: Boolean;
begin
  g := Sender as TStringGrid;
  cv := g.Canvas;
  s := g.Cells[ACol, ARow];
  centered := True;
  bg := clWhite;
  fg := C_INK;
  if ARow = 0 then
    begin
      bg := C_SOFT;
      fg := C_SLATE;
    end
  else if gdSelected in State then
      bg := clBtnFace;
  cv.Brush.Style := bsSolid;
  cv.Brush.Color := bg;
  cv.FillRect(Rect);
  cv.Pen.Color := C_LINE;
  cv.Pen.Style := psSolid;
  cv.MoveTo(Rect.Left, Rect.Bottom - 1);
  cv.LineTo(Rect.Right, Rect.Bottom - 1);
  if ARow > 0 then
    begin
      cv.MoveTo(Rect.Right - 1, Rect.Top);
      cv.LineTo(Rect.Right - 1, Rect.Bottom);
    end;
  cv.Brush.Style := bsClear;
  cv.Font.Assign(g.Font);
  cv.Font.Color := fg;
  if ARow = 0 then
      cv.Font.Style := [fsBold]
  else
      cv.Font.Style := [];
  if (ACol = ColVerdict) and (ARow > 0) then
    begin
      chip := Rect;
      InflateRect(chip, -10, -5);
      cv.Brush.Style := bsSolid;
      if s = '词典' then
        begin
          cv.Brush.Color := C_GREENBG;
          cv.Font.Color := C_GREEN;
        end
      else
        begin
          cv.Brush.Color := C_AMBERBG;
          cv.Font.Color := C_AMBER;
        end;
      cv.Pen.Style := psClear;
      cv.RoundRect(chip.Left, chip.Top, chip.Right, chip.Bottom, 12, 12);
      cv.Pen.Style := psSolid;
      cv.Font.Style := [fsBold];
      cv.Brush.Style := bsClear;
      // TextRect clips at the rectangle, so the chip label cannot spill into the
      // neighbouring cell even when the text is wider than the chip.
      cv.TextRect(chip, chip.Left + ((chip.Right - chip.Left) - cv.TextWidth(s)) div 2,
        chip.Top + ((chip.Bottom - chip.Top) - cv.TextHeight(s)) div 2, s);
      Exit;
    end;
  r := Rect;
  InflateRect(r, -8, 0);
  if centered then
      cv.TextRect(Rect, r.Left + ((r.Right - r.Left) - cv.TextWidth(s)) div 2,
        r.Top + ((r.Bottom - r.Top) - cv.TextHeight(s)) div 2, s)
  else
      cv.TextRect(Rect, r.Left,
        r.Top + ((r.Bottom - r.Top) - cv.TextHeight(s)) div 2, s);
end;

procedure TNewWordForm.DoFilterBtn(Sender: TObject);
begin
  FFilterActive := (Sender as TButton).Tag;
  // The active filter is the only button with a bold face, which reads as
  // "this is the current view" without inventing a colour.
  FFilterAll.Font.Style := [];
  FFilterNew.Font.Style := [];
  FFilterKnown.Font.Style := [];
  (Sender as TButton).Font.Style := [fsBold];
  RefreshFilter;
end;

procedure TNewWordForm.DoSearchChange(Sender: TObject);
begin
  // The placeholder is real text in the box, so it must never be taken as a
  // query - otherwise the first paint filters everything out.
  if FSearchEdit.Text = C_SEARCH_PH then
      FQuery := ''
  else
      FQuery := Trim(FSearchEdit.Text);
  RefreshFilter;
end;

procedure TNewWordForm.DoSearchFocus(Sender: TObject);
begin
  if FSearchEdit.Text = C_SEARCH_PH then
    begin
      FSearchEdit.Text := '';
      FSearchEdit.Font.Color := C_INK;
    end;
  FSearchEdit.SetFocus;
  FSearchEdit.SelStart := Length(FSearchEdit.Text);
end;

procedure TNewWordForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoMineClick(Sender)
  else if Key = VK_F7 then
      DoRunAllClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

function TNewWordForm.RunSelfTest: Integer;
var
  S: TNewWordFindStats;
  I, BadOrder: Integer;
  It, Prev: TNewWordItem;
  Ctx: string;
  Lines: TStringList;
  Cnt: Integer;
  Checks: TPortChecks;
begin
  FReport := '';
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Prepare_, 'loads corpus and lexicon');
    if not FCore.Prepared_ then
      begin
        FReport := Checks.Report;
        Exit(Checks.FailCount);
      end;
    S := FCore.Stats_;
    // The finder keeps CJK only; the corpus files hold ~199k characters, and
    // the cap of 240k is the desk's own guard against a swapped file.
    Checks.Check('corpus-cap', (S.Chars >= 150000) and (S.Chars <= 240000),
      'chars=' + IntToStr(S.Chars));
    Checks.Check('lexicon', S.LexWords > 100000, 'words=' + IntToStr(S.LexWords));

    Checks.Check('mine', FCore.Mine_, 'mine runs in ' + IntToStr(FCore.MineMs) + ' ms');
    S := FCore.Stats_;
    Checks.Check('candidates', S.Cands > 1000, 'cands=' + IntToStr(S.Cands));
    Checks.Check('split', S.Cands = S.KnownWords + S.NewWords,
      Format('%d = %d + %d', [S.Cands, S.KnownWords, S.NewWords]));
    Checks.Check('precision-range', (FCore.KnownRate_ > 50) and (FCore.KnownRate_ < 100),
      Format('P=%.1f', [FCore.KnownRate_]));
    Checks.Check('recall-range', (FCore.Recall_ > 20) and (FCore.Recall_ <= 100),
      Format('R=%.1f eligible=%d hit=%d', [FCore.Recall_, S.GoldEligible, S.GoldHit]));

    BadOrder := 0;
    Prev := FCore.Item_(0);
    for I := 1 to FCore.Count_ - 1 do
      begin
        It := FCore.Item_(I);
        if It.Score > Prev.Score then
            Inc(BadOrder);
        Prev := It;
      end;
    Checks.Check('score-order', BadOrder = 0, 'inversions=' + IntToStr(BadOrder));

    Ctx := FCore.Context_(U8_(FCore.Item_(0).Word), 2);
    Checks.Check('context', Pos('·', Ctx) > 0, 'context lines found');

    Checks.Check('export', FCore.ExportCsv_, 'csv written');
    FLastCsv := FCore.LastCsv_;
    Cnt := 0;
    Lines := TStringList.Create;
    try
      Lines.LoadFromFile(FLastCsv, TEncoding.UTF8);
      Cnt := Lines.Count;
    finally
      Lines.Free;
    end;
    Checks.Check('csv-rows', Cnt = FCore.Count_ + 1,
      Format('%d rows for %d words', [Cnt, FCore.Count_]));
    Checks.Check('summary', Pos('候选', FCore.Summary_) > 0, FCore.Summary_);

    RefreshKpis;
    RefreshFilter;
    UpdateSummary;
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TNewWordForm.CaptureShot(const ShotArg: string);
begin
  Show;
  Application.ProcessMessages;
  ApplyGridLayout;
  Sleep(200);
  if not SaveFormPng(Self, ShotArg) then
      Application.Terminate;
  Hide;
end;

procedure TNewWordForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg: string;
  FailCount, Clicked, I: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      ApplyGridLayout;
      Clicked := 0;
      FGenButton.Click;
      Inc(Clicked);
      FFixButton.Click;
      Inc(Clicked);
      FCsvButton.Click;
      Inc(Clicked);
      FAllButton.Click;
      Inc(Clicked);
      // Beyond the four buttons, walk the paths a reader really takes: the
      // filter, the search box, picking a line in the list and a grid row.
      FFilterNew.Click;
      Inc(Clicked);
      if FListMemo.Lines.Count > 0 then
        begin
          FListMemo.CaretPos := Point(0, 1);
          DoListClick(nil);
          Inc(Clicked);
        end;
      FFilterAll.Click;
      Inc(Clicked);
      FSearchEdit.Text := '的';
      DoSearchChange(nil);
      Inc(Clicked);
      FSearchEdit.Text := C_SEARCH_PH;
      DoSearchChange(nil);
      if FGrid.RowCount > 3 then
          FGrid.Row := 3;
      FGrid.Row := 1;
      Application.ProcessMessages;
      Sleep(200);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('CANDS=' + IntToStr(FCore.Count_));
        Lines.Add('CHARS=' + IntToStr(FCore.Stats_.Chars));
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('selected=' + IntToStr(FShownRow));
        Lines.Add('filtered=' + IntToStr(Length(FFiltered)));
        Lines.Add(FDetailTitle.Caption);
        for I := 0 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColNo, I] + ' | ' + FGrid.Cells[ColWord, I] +
              ' | ' + FGrid.Cells[ColFreq, I] + ' | ' +
              FGrid.Cells[ColVerdict, I]);
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      ReportFile := OutputPath('selftest.txt');
      UiFile := OutputPath('screen.png');
      PreviewFile := OutputPath('preview.png');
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
        Lines.Add(Format('chars=%d cands=%d known=%d new=%d lex=%d',
          [FCore.Stats_.Chars, FCore.Stats_.Cands, FCore.Stats_.KnownWords,
           FCore.Stats_.NewWords, FCore.Stats_.LexWords]));
        Lines.Add(Format('P=%.1f R=%.1f F1=%.2f', [FCore.KnownRate_,
          FCore.Recall_, FCore.F1_]));
        Lines.Add('summary=' + FCore.Summary_);
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('ui=' + ExtractFileName(UiFile));
        Lines.Add('preview=' + ExtractFileName(PreviewFile));
        Lines.Add(Format('ui-metrics row=%d head=%d grid=%d card=%d paint=%d',
          [FGrid.DefaultRowHeight, FGrid.RowHeights[0], FGrid.Height,
           FGridCard.Height, FDetailPaint.Height]));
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
      DoGenClick(nil);
      DoMineClick(nil);
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
      Exit;
    end;

  Show;
  Application.ProcessMessages;
  SetStatus('正在读取语料并发现新词，请稍候…');
  Application.ProcessMessages;
  DoGenClick(nil);
  DoMineClick(nil);
  Application.Run;
end;

procedure TNewWordForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  if not FCore.Prepare_ then
    begin
      SetStatus('语料不可用：' + FCore.ErrorText_);
      Execute;
      Exit;
    end;
  SetStatus(Format('就绪 · 词典 %s 词', [FormatFloat('#,##0', FCore.Stats_.LexWords)]));
  Execute;
end;

end.
