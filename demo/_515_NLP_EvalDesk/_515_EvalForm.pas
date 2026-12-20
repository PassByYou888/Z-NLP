unit _515_EvalForm;

{
  Demo 515 - 检索评测台 (search eval bench), LCL edition.

  Demo 503 answers "which review is closest to my query".  This window answers
  the harder question: is that ranker any good?  The query set is generated from
  the frequency table (words that occur in 3..30 of the indexed reviews) and the
  ground truth is literal containment, so P@5, R@10 and MRR are measured against
  something reproducible instead of a hand-picked list of "good results".

  Left pane: one row per query, worst-first is not enforced - the order is the
  frequency table, so the list is a sample and not a ranking.  Right pane: the
  five hits for the selected query, each with a verdict chip.

  Modes: --selftest, --clicks, --shot=<file>, or nothing for the message loop.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings,
  _515_EvalCore, NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

type
  TEvalForm = class(TForm)
  published
    // Every control and event named in the .lfm has to be published, or the
    // streamer rejects the property while loading the form.
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FRebuildButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FBarRight: TLabel;

    FKpiQueries: TPanel;
    FQCap: TLabel;
    FQVal: TLabel;
    FQSub: TLabel;
    FKpiP5: TPanel;
    FP5Cap: TLabel;
    FP5Val: TLabel;
    FP5Sub: TLabel;
    FKpiR10: TPanel;
    FR10Cap: TLabel;
    FR10Val: TLabel;
    FR10Sub: TLabel;
    FKpiMRR: TPanel;
    FMRRCap: TLabel;
    FMRRVal: TLabel;
    FMRRSub: TLabel;

    FQueryCard: TPanel;
    FQueryTitle: TLabel;
    FQueryHead: TPaintBox;
    FQueryGrid: TStringGrid;

    FHitCard: TPanel;
    FHitTitle: TLabel;
    FHitHead: TPaintBox;
    FHitGrid: TStringGrid;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoRebuildClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoQuerySelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoQueryDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoHitDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoQueryHeadPaint(Sender: TObject);
    procedure DoHitHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FCore: TEvalCore;
    FReport: string;
    FLastCsv: string;
    FSelRow: Integer;

    procedure BuildUI;
    procedure PaintHitHead_(cv: TCanvas; const AH: Integer);
    procedure SetStatus(const Text_: string);
    procedure RefreshKpis;
    procedure FillQueryGrid;
    procedure FillHitGrid(const Index: Integer);
    procedure UpdateSummary;
    procedure SelectRow(const Index: Integer);
    function RunSelfTest: Integer;
    function OutputPath(const FileName: string): string;
    function SaveHitShot(const FileName: string): Boolean;
    procedure RunCycle(const Rebuild: Boolean; const Banner: string);
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  EvalForm: TEvalForm;

implementation

{$R *.lfm}

const
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_GREENBG = TColor($00E8F5E8);
  C_RED = TColor($000000A0);
  C_AMBER = TColor($00005080);
  C_ROW_SEL = TColor($00EAF3FB);   // very light blue for the selected row

  ColQWord = 0;
  ColQDocs = 1;
  ColQFirst = 2;
  ColQP5 = 3;
  ColQMrr = 4;
  ColQMs = 5;

  ColHRank = 0;
  ColHVerdict = 1;
  ColHScore = 2;
  ColHText = 3;

{ Truncates on a UTF-8 code point boundary and appends an ellipsis only when
  something was actually cut; LCL has no DT_END_ELLIPSIS for TCanvas.TextRect. }
function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  n, cut, i: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  n := Length(S);
  cut := n;
  while cut > 1 do
    begin
      // step back to the start of the previous UTF-8 sequence
      i := cut - 1;
      while (i > 0) and ((Ord(S[i]) and $C0) = $80) do
          Dec(i);
      cut := i;
      if cv.TextWidth(Copy(S, 1, cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, cut) + '…';
end;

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
  tmp := '';
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

{ One KPI card is three labels, filled the same way everywhere. }
procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TEvalForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TEvalCore.Create;
  FReport := '';
  FSelRow := -1;
  Caption := 'NLP 515 检索评测台';
  Application.Title := Caption;
end;

function TEvalForm.OutputPath(const FileName: string): string;
begin
  Result := ExeSideFile(FileName);
end;

procedure TEvalForm.SetStatus(const Text_: string);
begin
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
  Application.ProcessMessages;
end;

procedure TEvalForm.BuildUI;
var
  Rows: Integer;
begin
  // Geometry, captions and event links live in the .lfm; what is left here is
  // what a .lfm cannot carry - column widths, the row-fit arithmetic and the
  // text of the four cards.
  SetCard_(FQCap, FQVal, FQSub, '查询数', '—', '词表里出现 3–30 篇文档的词，自动出题', C_ACCENT);
  SetCard_(FP5Cap, FP5Val, FP5Sub, 'P@5', '—', '前 5 条里相关文档占比（%），100 最好', C_GREEN);
  SetCard_(FR10Cap, FR10Val, FR10Sub, 'R@10', '—', '前 10 条找回的相关文档比例（%）', C_AMBER);
  SetCard_(FMRRCap, FMRRVal, FMRRSub, 'MRR', '—', '第一条命中的名次倒数，1.0 最好', C_RED);

  // 362 px of columns in 382 px: the vertical scrollbar eats about 17 px, and a
  // column that overflows would hide the ms figures behind it.
  FQueryGrid.ColWidths[ColQWord] := 100;
  FQueryGrid.ColWidths[ColQDocs] := 48;
  FQueryGrid.ColWidths[ColQFirst] := 62;
  FQueryGrid.ColWidths[ColQP5] := 54;
  FQueryGrid.ColWidths[ColQMrr] := 54;
  FQueryGrid.ColWidths[ColQMs] := 44;

  // Whole rows only: the list runs to the bottom of its card, and a sliced row
  // of text at the edge reads as a broken table instead of a scroll cue.
  Rows := (FQueryCard.ClientHeight - FQueryGrid.Top - 6) div
    FQueryGrid.DefaultRowHeight;
  FQueryGrid.Height := Rows * FQueryGrid.DefaultRowHeight;

  // 740 px of columns in 750 px: the vertical scrollbar needs the rest.
  FHitGrid.ColWidths[ColHRank] := 40;
  FHitGrid.ColWidths[ColHVerdict] := 64;
  FHitGrid.ColWidths[ColHScore] := 60;
  FHitGrid.ColWidths[ColHText] := 576;
  Rows := (FHitCard.ClientHeight - FHitGrid.Top - 6) div FHitGrid.DefaultRowHeight;
  FHitGrid.Height := Rows * FHitGrid.DefaultRowHeight;

  FQueryGrid.RowCount := 1;
  FQueryGrid.Cells[ColQWord, 0] := '（尚未评测）';
  FHitGrid.RowCount := 6;

  RefreshKpis;
  UpdateSummary;
  ActiveControl := nil;
end;

function TEvalForm.SaveHitShot(const FileName: string): Boolean;
var
  Bmp: TBitmap;
begin
  Result := False;
  if FileName = '' then
      Exit;
  Bmp := TBitmap.Create;
  try
    Bmp.Width := FHitGrid.Width;
    Bmp.Height := FHitGrid.Height + FHitHead.Height;
    Bmp.Canvas.Brush.Color := clWhite;
    Bmp.Canvas.FillRect(0, 0, Bmp.Width, Bmp.Height);
    // The header goes through the shared routine: a TPaintBox canvas is only
    // valid while the control paints, so copying off it yields nothing.
    PaintHitHead_(Bmp.Canvas, FHitHead.Height);
    FHitGrid.PaintTo(Bmp.Canvas.Handle, 0, FHitHead.Height);
    Result := SaveBitmapPng(Bmp, FileName);
  finally
    Bmp.Free;
  end;
end;

procedure TEvalForm.DoQueryHeadPaint(Sender: TObject);
const
  C_TXT: array[0..5] of string = ('查询词', '文档', '首命中', 'P@5', 'MRR', 'ms');
var
  PB: TPaintBox;
  I, L, R, Th: Integer;
begin
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 12;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_SLATE;
  Th := PB.Canvas.TextHeight('查询');
  // Column edges come from the grid's cell rectangles, not a running sum of
  // widths, so a dragged separator moves the header with the column.
  for I := 0 to 5 do
    begin
      L := FQueryGrid.CellRect(I, 0).Left;
      if I = 5 then
          R := PB.Width
      else
          R := FQueryGrid.CellRect(I + 1, 0).Left;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, C_TXT[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

{ The hit header: column x bounds come from the grid's own cell rectangles so a
  user-dragged column separator cannot leave the header behind. }
procedure TEvalForm.PaintHitHead_(cv: TCanvas; const AH: Integer);
const
  C_TXT: array[0..3] of string = ('#', '判定', '得分', '文档开头');
var
  I, L, R, Th: Integer;
begin
  cv.Brush.Color := C_SOFT;
  cv.Brush.Style := bsSolid;
  cv.FillRect(0, 0, FHitGrid.Width, AH);
  cv.Brush.Style := bsClear;
  cv.Font.Name := 'Microsoft YaHei UI';
  cv.Font.Size := 12;
  cv.Font.Style := [fsBold];
  cv.Font.Color := C_SLATE;
  Th := cv.TextHeight('判定');
  for I := 0 to 3 do
    begin
      L := FHitGrid.CellRect(I, 0).Left;
      if I = 3 then
          R := FHitGrid.Width
      else
          R := FHitGrid.CellRect(I + 1, 0).Left;
      cv.TextRect(Rect(L + 6, 0, R, AH), L + 6, (AH - Th) div 2, C_TXT[I]);
    end;
  cv.Pen.Color := C_LINE;
  cv.MoveTo(0, AH - 1);
  cv.LineTo(FHitGrid.Width, AH - 1);
end;

procedure TEvalForm.DoHitHeadPaint(Sender: TObject);
var
  PB: TPaintBox;
begin
  PB := Sender as TPaintBox;
  PaintHitHead_(PB.Canvas, PB.Height);
end;

procedure TEvalForm.DoQueryDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  R: TQueryRow;
  S: string;
begin
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCore.QueryCount_) then
      Exit;
  R := FCore.Query_(ARow);

  if gdSelected in State then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);

  case ACol of
    ColQWord: S := R.Word;
    ColQDocs: S := IntToStr(R.Docs);
    ColQFirst: if R.FirstRank > 0 then
          S := IntToStr(R.FirstRank)
      else
          S := '无';
    ColQP5: S := Format('%.1f', [R.P5 * 100]);
    ColQMrr: S := Format('%.2f', [R.MRR]);
    ColQMs: S := IntToStr(R.Ms);
  else
    S := '';
  end;

  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 11;
  G.Canvas.Font.Style := [];
  if ACol = ColQFirst then
    begin
      if R.FirstRank > 0 then
          G.Canvas.Font.Color := C_GREEN
      else
          G.Canvas.Font.Color := C_RED;
    end
  else if ACol = ColQWord then
      G.Canvas.Font.Color := C_INK
  else
      G.Canvas.Font.Color := C_SLATE;

  G.Canvas.Brush.Style := bsClear;
  G.Canvas.TextRect(Rect, Rect.Left + 6, Rect.Top + 5, Fit_(G.Canvas, S,
    Rect.Right - Rect.Left - 12));
  // A hairline under each row: 26 px rows without any rule read as a wall of
  // numbers, and the source's zero-width grid lines left nothing to follow.
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TEvalForm.DoHitDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Txt: string;
  Yes: Boolean;
  ChipR: TRect;
  Th: Integer;
begin
  G := Sender as TStringGrid;
  G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  Txt := G.Cells[ACol, ARow];
  Yes := SameText(G.Cells[ColHVerdict, ARow], '命中');
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 11;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('命中');

  if ACol = ColHVerdict then
    begin
      // The placeholder row has no verdict; an empty grey pill reads as a
      // rendering fault, so nothing is drawn for it.
      if Txt = '' then
          Exit;
      ChipR := Rect;
      InflateRect(ChipR, -8, -12);
      G.Canvas.Pen.Style := psClear;
      if Yes then
        begin
          G.Canvas.Brush.Color := C_GREEN;
          G.Canvas.Font.Color := clWhite;
        end
      else
        begin
          G.Canvas.Brush.Color := C_SOFT;
          G.Canvas.Font.Color := C_SLATE;
        end;
      G.Canvas.Brush.Style := bsSolid;
      G.Canvas.RoundRect(ChipR.Left, ChipR.Top, ChipR.Right, ChipR.Bottom, 8, 8);
      G.Canvas.Pen.Style := psSolid;
      G.Canvas.Brush.Style := bsClear;
      G.Canvas.TextRect(ChipR,
        ChipR.Left + ((ChipR.Right - ChipR.Left) - G.Canvas.TextWidth(Txt)) div 2,
        ChipR.Top + ((ChipR.Bottom - ChipR.Top) - Th) div 2, Txt);
      Exit;
    end;

  if ACol = ColHText then
    begin
      G.Canvas.Font.Color := C_SLATE;
      G.Canvas.Brush.Style := bsClear;
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + (Rect.Bottom - Rect.Top - Th) div 2,
        Fit_(G.Canvas, Txt, Rect.Right - Rect.Left - 12));
      Exit;
    end;

  if ACol = ColHScore then
      G.Canvas.Font.Color := C_INK
  else
      G.Canvas.Font.Color := C_SLATE;
  G.Canvas.Brush.Style := bsClear;
  G.Canvas.TextRect(Rect, Rect.Left + 8,
    Rect.Top + (Rect.Bottom - Rect.Top - Th) div 2, Txt);
end;

procedure TEvalForm.DoQuerySelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (Row >= 0) and (Row < FCore.QueryCount_) and (Row <> FSelRow) then
    begin
      FSelRow := Row;
      FillHitGrid(Row);
    end;
end;

{ The window is bsNone, so the header strip starts the same OS move the caption
  would; without it a frameless window cannot be moved at all. }
procedure TEvalForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TEvalForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if Key = VK_F6 then
      DoRebuildClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TEvalForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TEvalForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the
    message loop holding a dead form, so Close looked like it did nothing; hide
    it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TEvalForm.RefreshKpis;
begin
  SetCard_(FQCap, FQVal, FQSub, '查询数', IntToStr(FCore.QueryCount_),
    Format('索引 %d 篇 · 词表自动出题', [FCore.DocCount_]), C_ACCENT);
  SetCard_(FP5Cap, FP5Val, FP5Sub, 'P@5', Format('%.1f', [FCore.AggP5_]),
    '前 5 条里相关文档占比（%），100 最好', C_GREEN);
  SetCard_(FR10Cap, FR10Val, FR10Sub, 'R@10', Format('%.1f', [FCore.AggR10_]),
    '前 10 条找回的相关文档比例（%）', C_AMBER);
  SetCard_(FMRRCap, FMRRVal, FMRRSub, 'MRR', Format('%.2f', [FCore.AggMRR_]),
    '第一条命中的名次倒数，1.0 最好', C_RED);
end;

procedure TEvalForm.FillQueryGrid;
var
  I: Integer;
begin
  FQueryGrid.RowCount := Max(1, FCore.QueryCount_);
  if FCore.QueryCount_ = 0 then
    begin
      FQueryGrid.Cells[ColQWord, 0] := '（尚未评测）';
      FQueryGrid.Invalidate;
      Exit;
    end;
  for I := 0 to FCore.QueryCount_ - 1 do
    begin
      FQueryGrid.Cells[ColQWord, I] := FCore.Query_(I).Word;
      FQueryGrid.Cells[ColQDocs, I] := IntToStr(FCore.Query_(I).Docs);
      FQueryGrid.Cells[ColQFirst, I] := IntToStr(FCore.Query_(I).FirstRank);
      FQueryGrid.Cells[ColQP5, I] := Format('%.1f', [FCore.Query_(I).P5 * 100]);
      FQueryGrid.Cells[ColQMrr, I] := Format('%.2f', [FCore.Query_(I).MRR]);
      FQueryGrid.Cells[ColQMs, I] := IntToStr(FCore.Query_(I).Ms);
    end;
  FQueryGrid.Invalidate;
end;

procedure TEvalForm.FillHitGrid(const Index: Integer);
var
  Lines, Parts: TStringList;
  I, N: Integer;
  S: string;
begin
  Lines := TStringList.Create;
  Parts := TStringList.Create;
  try
    if Index < 0 then
        N := 0
    else
      begin
        Lines.Text := FCore.HitsText_(Index);
        N := Lines.Count;
        if (N = 1) and (Trim(Lines[0]) = '') then
            N := 0;
      end;
    FHitGrid.RowCount := Max(6, N);
    for I := 0 to FHitGrid.RowCount - 1 do
      begin
        FHitGrid.Cells[ColHRank, I] := IntToStr(I + 1);
        FHitGrid.Cells[ColHVerdict, I] := '';
        FHitGrid.Cells[ColHScore, I] := '';
        FHitGrid.Cells[ColHText, I] := '（没有更多命中）';
      end;
    for I := 0 to N - 1 do
      begin
        S := Lines[I];
        Parts.Delimiter := '|';
        Parts.DelimitedText := S;
        if Parts.Count >= 4 then
          begin
            FHitGrid.Cells[ColHVerdict, I] := Parts[1];
            FHitGrid.Cells[ColHScore, I] := Parts[2];
            FHitGrid.Cells[ColHText, I] := Trim(Parts[3]);
          end
        else
            FHitGrid.Cells[ColHText, I] := S;
      end;
    FHitGrid.Invalidate;
  finally
    Parts.Free;
    Lines.Free;
  end;
end;

procedure TEvalForm.UpdateSummary;
begin
  if FCore.QueryCount_ = 0 then
    begin
      FSummaryLabel.Caption := '尚未评测';
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '平均：查询 %d · P@5 %.1f · R@10 %.1f · MRR %.2f · 覆盖 %.0f%% · 索引 %d 篇/%d 词 · 建 %d ms · 检索 %d ms',
    [FCore.QueryCount_, FCore.AggP5_, FCore.AggR10_, FCore.AggMRR_,
     FCore.Coverage_, FCore.DocCount_, FCore.TermCount_, FCore.BuildMs_,
     FCore.SearchMs_]);
end;

procedure TEvalForm.SelectRow(const Index: Integer);
begin
  if (Index < 0) or (Index >= FCore.QueryCount_) then
      Exit;
  FSelRow := Index;
  FQueryGrid.Row := Index;
  FillHitGrid(Index);
end;

{ Index build and grading both run on the UI thread with the status line and an
  hourglass: 2,500 short documents fit in a few seconds, and a worker thread
  would only add the question of who owns the grid while it is being filled. }
procedure TEvalForm.RunCycle(const Rebuild: Boolean; const Banner: string);
var
  Old_: TCursor;
begin
  SetStatus(Banner);
  Old_ := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    if Rebuild or (not FCore.Prepared_) then
      begin
        if not FCore.Prepare_ then
          begin
            SetStatus('失败：' + FCore.ErrorText_);
            Exit;
          end;
      end;
    FCore.Evaluate_;
    if not FCore.Prepared_ then
      begin
        SetStatus('失败：' + FCore.ErrorText_);
        Exit;
      end;
    RefreshKpis;
    FillQueryGrid;
    if FCore.QueryCount_ > 0 then
        SelectRow(0);
    UpdateSummary;
    if Rebuild then
        SetStatus(Format('索引重建 %d 篇 / %d 词，建库 %d ms',
          [FCore.DocCount_, FCore.TermCount_, FCore.BuildMs_]))
    else
        SetStatus(Format('已评测 %d 个查询，用时 %d ms',
          [FCore.QueryCount_, FCore.SearchMs_]));
  finally
    Screen.Cursor := Old_;
  end;
end;

procedure TEvalForm.DoRunClick(Sender: TObject);
begin
  RunCycle(False, '正在评测全部查询，请稍候…');
end;

procedure TEvalForm.DoRebuildClick(Sender: TObject);
begin
  RunCycle(True, '正在重建索引并评测，请稍候…');
end;

procedure TEvalForm.DoExportClick(Sender: TObject);
begin
  if FCore.QueryCount_ = 0 then
    begin
      SetStatus('先跑一轮评测再导出');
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

procedure TEvalForm.DoAllClick(Sender: TObject);
begin
  RunCycle(True, '正在执行全流程：重建、评测、导出…');
  if FCore.QueryCount_ > 0 then
    begin
      if FCore.ExportCsv_ then
        begin
          FLastCsv := FCore.LastCsv_;
          SetStatus('全流程完成：重建 + 评测 + 导出');
        end;
    end;
end;

{ Every assertion is a property of the ranker that a reader can re-check by
  picking a query in the left pane and reading the five hits on the right. }
function TEvalForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  CsvLines, I, Marks: Integer;
  Lines: TStringList;
  Row: TQueryRow;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', FCore.Prepare_, 'corpus + lexicon + index built');
    // The query list must not end on a sliced row: a half row of text at the
    // bottom edge reads as a broken table, not as "scroll for more".
    Checks.Check('query-fit', (FQueryGrid.ClientHeight mod
      FQueryGrid.DefaultRowHeight) = 0,
      Format('client=%d row=%d rows=%d', [FQueryGrid.ClientHeight,
        FQueryGrid.DefaultRowHeight,
        FQueryGrid.ClientHeight div FQueryGrid.DefaultRowHeight]));
    Checks.Check('docs-count', FCore.DocCount_ >= 2000,
      Format('docs=%d terms=%d build=%d ms', [FCore.DocCount_,
        FCore.TermCount_, FCore.BuildMs_]));
    // A missing GBK dictionary does not raise: the index just comes out thinner.
    // This check is what turns that silent downgrade into a red line.
    Checks.Check('lexicon-full', FCore.TermCount_ >= 20000,
      Format('terms=%d dict=%s', [FCore.TermCount_,
        BoolToStr(FCore.DictionaryPresent_, True)]));

    Checks.Check('evaluate', FCore.Evaluate_, 'all queries graded');
    Checks.Check('queries', FCore.QueryCount_ >= 8,
      Format('queries=%d', [FCore.QueryCount_]));

    if FCore.QueryCount_ > 0 then
      begin
        Row := FCore.Query_(0);
        Checks.Check('query-docs', (Row.Docs >= 3) and (Row.Docs <= 30),
          Format('q0=%s docs=%d', [Row.Word, Row.Docs]));
        // The first query must be answered by the ranker at all; a zero here
        // means the generator admitted a word the index cannot search.
        Checks.Check('q0-returned', Row.Hits > 0,
          Format('hits=%d first=%d', [Row.Hits, Row.FirstRank]));
      end;

    Checks.Check('p5-range', (FCore.AggP5_ >= 0) and (FCore.AggP5_ <= 100),
      Format('p5=%.1f', [FCore.AggP5_]));
    Checks.Check('r10-range', (FCore.AggR10_ >= 0) and (FCore.AggR10_ <= 100),
      Format('r10=%.1f', [FCore.AggR10_]));
    Checks.Check('mrr-range', (FCore.AggMRR_ >= 0) and (FCore.AggMRR_ <= 1),
      Format('mrr=%.3f', [FCore.AggMRR_]));
    Checks.Check('coverage', FCore.Coverage_ >= 50,
      Format('coverage=%.0f%%', [FCore.Coverage_]));

    if FCore.QueryCount_ > 0 then
        Checks.Check('hits-text', Length(FCore.HitsText_(0)) > 20,
          Format('len=%d', [Length(FCore.HitsText_(0))]))
    else
        Checks.Check('hits-text', False, 'no query to inspect');

    Checks.Check('export', FCore.ExportCsv_, 'csv written');
    FLastCsv := FCore.LastCsv_;
    CsvLines := 0;
    Lines := TStringList.Create;
    try
      if FileExists(FLastCsv) then
          Lines.LoadFromFile(FLastCsv, TEncoding.UTF8);
      CsvLines := Lines.Count;
    finally
      Lines.Free;
    end;
    Checks.Check('csv-rows', CsvLines = FCore.QueryCount_ + 2,
      Format('lines=%d for %d queries + header + average', [CsvLines,
        FCore.QueryCount_]));

    RefreshKpis;
    FillQueryGrid;
    SelectRow(0);
    // Count verdict chips actually drawn: the right pane must show at least one
    // 命中 for the first query, otherwise the pane and the numbers disagree.
    Marks := 0;
    for I := 0 to FHitGrid.RowCount - 1 do
      if FHitGrid.Cells[ColHVerdict, I] = '命中' then
          Inc(Marks);
    Checks.Check('hit-grid', Marks > 0,
      Format('rows=%d hits=%d', [FHitGrid.RowCount, Marks]));

    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    UpdateSummary;
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TEvalForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotArg: string;
  FailCount: Integer;
  Lines: TStringList;
  CanSel: Boolean;
begin
  if HasArg('--selftest') then
    begin
      ReportFile := OutputPath('selftest.txt');
      UiFile := OutputPath('screen.png');
      PreviewFile := OutputPath('preview.png');
      Show;
      Application.ProcessMessages;
      FailCount := RunSelfTest;
      Application.ProcessMessages;
      Sleep(150);
      if not SaveHitShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);
      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('agg p5=%.1f r10=%.1f mrr=%.2f coverage=%.0f docs=%d terms=%d build_ms=%d search_ms=%d',
          [FCore.AggP5_, FCore.AggR10_, FCore.AggMRR_, FCore.Coverage_,
           FCore.DocCount_, FCore.TermCount_, FCore.BuildMs_, FCore.SearchMs_]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add(Format('ui-metrics qrows=%d qrow=%d hrows=%d hrow=%d',
          [FQueryGrid.ClientHeight div FQueryGrid.DefaultRowHeight,
           FQueryGrid.DefaultRowHeight,
           FHitGrid.ClientHeight div FHitGrid.DefaultRowHeight,
           FHitGrid.DefaultRowHeight]));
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

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      RunCycle(True, '正在重建索引…');
      Application.ProcessMessages;
      FRunButton.Click;
      FRebuildButton.Click;
      FCsvButton.Click;
      FAllButton.Click;
      // beyond the four buttons: pick the third query by hand
      if FCore.QueryCount_ > 2 then
        begin
          SelectRow(2);
          CanSel := True;
          DoQuerySelect(Self, 0, 2, CanSel);
        end;
      Application.ProcessMessages;
      Sleep(150);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=4');
        Lines.Add(Format('QUERIES=%d', [FCore.QueryCount_]));
        Lines.Add(Format('P5=%.1f R10=%.1f MRR=%.3f',
          [FCore.AggP5_, FCore.AggR10_, FCore.AggMRR_]));
        Lines.Add(Format('DOCS=%d TERMS=%d', [FCore.DocCount_,
          FCore.TermCount_]));
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add(Format('selected=%d hits=%d', [FSelRow, FHitGrid.RowCount]));
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunCycle(True, '正在重建索引…');
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  { Normal run: the window appears first, then the index is built, so a long
    build never looks like a frozen blank form. }
  Show;
  Application.ProcessMessages;
  RunCycle(True, '正在装载语料并建立索引，请稍候…');
  SetStatus('就绪');
  Application.Run;
end;

procedure TEvalForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
