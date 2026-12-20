unit _523_MergeForm;

{
  Demo 523 - merge desk for near-duplicate feedback.

  Delphi original: S:\NLP_Demo\_523_NLP_MergeDesk\_523_MergeForm.pas.

  Eighteen comments from one product page, six of them saying essentially the same
  thing three times over.  Every sentence is embedded with a TF-IDF fitted on these
  eighteen sentences only, then walked in order: a sentence joins the first cluster
  whose leader it is close enough to, otherwise it starts one.  The slider is the
  closeness a reader would accept; move it and the merge redraws.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Tables, Z.NLP.Vector,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  SENT_MAX = 24;
  GROUP_MAX = 24;
  THR_MIN = 10;
  THR_MAX = 60;
  THR_DEF = 30;

  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_SOFT = TColor($00F4F4F4);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_AMBER = TColor($00005080);
  C_RED = TColor($000000B0);
  C_ROW_SEL = TColor($00FBF3EA);

type
  TGroupInfo = record
    Leader: Integer;
    Count: Integer;
    AvgSim: Double;
    Closest: Integer;
    ClosestSim: Double;
  end;

  TMergeForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FThrLabel: TLabel;
    FSlider: TScrollBar;

    FKpiSent: TPanel;
    FSentCap: TLabel;
    FSentVal: TLabel;
    FSentSub: TLabel;
    FKpiGroups: TPanel;
    FGroupsCap: TLabel;
    FGroupsVal: TLabel;
    FGroupsSub: TLabel;
    FKpiBig: TPanel;
    FBigCap: TLabel;
    FBigVal: TLabel;
    FBigSub: TLabel;
    FKpiSingle: TPanel;
    FSingleCap: TLabel;
    FSingleVal: TLabel;
    FSingleSub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;
    FDetailCap: TLabel;
    FDetail: TMemo;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoSliderChange(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
      State: TGridDrawState);
    procedure DoHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FPipeline: TNLP_Pipeline;
    FTf: TNLP_TFIDF;
    FReady: Boolean;
    FSent: array[0..SENT_MAX - 1] of string;
    FVec: array[0..SENT_MAX - 1] of TNLP_Vector;
    FSentCount: Integer;
    FGroupOf: array[0..SENT_MAX - 1] of Integer;
    FSimToLeader: array[0..SENT_MAX - 1] of Double;
    FGroups: array[0..GROUP_MAX - 1] of TGroupInfo;
    FGroupCount: Integer;
    FThr: Integer;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FInitMs: Integer;
    FColdFirst: Boolean;
    FLastCsv: string;
    FSubFull: string;
    FStatusFull: string;

    function Prepare_: Boolean;
    procedure LoadSentences;
    procedure Embed_;
    procedure Recluster_;
    function CosineOf_(A, B: Integer): Double;
    function OutputPathCsv: string;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure ShowDetail;
    procedure UpdateSummary;
    function BigGroup_: Integer;
    function SingleCount_: Integer;
    function RunSelfTest: Integer;
    function RunClicks: Integer;
    function RunResize: Integer;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
  end;

var
  MergeForm: TMergeForm;

implementation

{$R *.lfm}

{ Six themes, three phrasings each.  The phrasings share concrete words (电, 包装,
  客服, 屏幕...) on purpose: a bag-of-words model can only merge what it can see,
  and pretending otherwise would teach the wrong lesson. }
const
  SENTENCES: array[0..17] of string = (
    '电池很耐用，一整天下来还有电，不用带充电宝',
    '电池耐用，一天下来还有两成电，不用带充电宝',
    '电池挺耐用，一天下来还有电，充电宝不用带',
    '下单第二天就到了，包装结实，箱子没压坏',
    '下单第二天就收到，包装结实，箱子没压坏',
    '下单第二天送到，包装很结实，箱子完好',
    '客服回复很快，问题当天就解决',
    '客服回复很快，问题当天就解决了，态度也好',
    '客服回复很快，问题当天处理完',
    '屏幕色彩很艳，看视频很舒服',
    '屏幕色彩很艳，看视频很享受',
    '屏幕色彩鲜艳，看视频舒服',
    '价格比同配置便宜三百，性价比高',
    '价格比同配置便宜不少，性价比高',
    '价格比同配置低三百，性价比很高',
    '玩游戏半小时就发烫，散热一般',
    '玩游戏半小时就发烫，散热不行',
    '玩游戏半小时发烫，散热确实一般');

function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  Cut: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  Cut := Length(S);
  while Cut > 1 do
    begin
      Dec(Cut);
      while (Cut > 0) and ((Ord(S[Cut]) and $C0) = $80) do
          Dec(Cut);
      if cv.TextWidth(Copy(S, 1, Cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, Cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  if Cap = nil then
      Exit;
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

constructor TMergeForm.Create(AOwner: TComponent);
var
  I: Integer;
begin
  { Vectors exist before streaming: the grid handlers the .lfm fires while loading
    must never meet a nil field. }
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FTf := TNLP_TFIDF.Create;
  for I := 0 to SENT_MAX - 1 do
      FVec[I] := TNLP_Vector.Create;
  FSentCount := 0;
  FGroupCount := 0;
  FThr := THR_DEF;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  FMs := 0;
  Caption := 'NLP 523 同义句归并台';
  Application.Title := Caption;
end;

destructor TMergeForm.Destroy;
var
  I: Integer;
begin
  for I := 0 to SENT_MAX - 1 do
      DisposeObject(FVec[I]);
  DisposeObject(FTf);
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TMergeForm.OutputPathCsv: string;
begin
  Result := ExeSideFile('clusters.csv');
end;

function TMergeForm.Prepare_: Boolean;
var
  Local: string;
begin
  Result := False;
  if FReady then
      Exit(True);
  Local := ExeFolder + 'nlp_data';
  if DirectoryExists(Local + PathDelim + 'lexicon') then
      NLP_SetDataRoot_(Local);
  FPipeline.Init_;
  FReady := FPipeline.Ready_;
  Result := FReady;
end;

procedure TMergeForm.LoadSentences;
var
  I: Integer;
begin
  FSentCount := Length(SENTENCES);
  if FSentCount > SENT_MAX then
      FSentCount := SENT_MAX;
  for I := 0 to FSentCount - 1 do
      FSent[I] := SENTENCES[I];
end;

{ TF-IDF fitted on the eighteen sentences only.  Any word that appears in one
  sentence still gets an idf, so a paraphrase pair that shares nothing cannot be
  merged - that is the honest limit of the method, not a bug. }
procedure TMergeForm.Embed_;
var
  I: Integer;
begin
  FTf.Clear_;
  FTf.MinDF := 1;
  for I := 0 to FSentCount - 1 do
      FTf.AddDocument_(FSent[I]);
  FTf.Fit_;
  for I := 0 to FSentCount - 1 do
    begin
      FVec[I].Clear_;
      FTf.Transform_(FSent[I], FVec[I]);
    end;
end;

function TMergeForm.CosineOf_(A, B: Integer): Double;
begin
  Result := 0;
  if (A < 0) or (B < 0) or (A >= FSentCount) or (B >= FSentCount) then
      Exit;
  Result := FVec[A].Cosine_(FVec[B]);
end;

{ Greedy, order preserving clustering.  Walking in input order keeps the result
  reproducible: the same text and the same gate always give the same groups. }
procedure TMergeForm.Recluster_;
var
  I, G, BestG: Integer;
  Sim, BestSim, Total: Double;
begin
  FGroupCount := 0;
  for I := 0 to GROUP_MAX - 1 do
    begin
      FGroups[I].Leader := -1;
      FGroups[I].Count := 0;
      FGroups[I].AvgSim := 0;
      FGroups[I].Closest := -1;
      FGroups[I].ClosestSim := 0;
    end;
  for I := 0 to FSentCount - 1 do
    begin
      BestG := -1;
      BestSim := -1;
      for G := 0 to FGroupCount - 1 do
        begin
          Sim := CosineOf_(I, FGroups[G].Leader);
          if (Sim >= FThr / 100) and (Sim > BestSim) then
            begin
              BestSim := Sim;
              BestG := G;
            end;
        end;
      if BestG < 0 then
        begin
          if FGroupCount >= GROUP_MAX then
              Break;
          BestG := FGroupCount;
          Inc(FGroupCount);
          FGroups[BestG].Leader := I;
        end;
      FGroupOf[I] := BestG;
      FSimToLeader[I] := CosineOf_(I, FGroups[BestG].Leader);
      Inc(FGroups[BestG].Count);
      if I <> FGroups[BestG].Leader then
        begin
          Total := FGroups[BestG].AvgSim * (FGroups[BestG].Count - 1) +
            FSimToLeader[I];
          FGroups[BestG].AvgSim := Total / FGroups[BestG].Count;
          if FSimToLeader[I] > FGroups[BestG].ClosestSim then
            begin
              FGroups[BestG].ClosestSim := FSimToLeader[I];
              FGroups[BestG].Closest := I;
            end;
        end;
    end;
  for I := 0 to FGroupCount - 1 do
      if FGroups[I].Closest < 0 then
          FGroups[I].Closest := FGroups[I].Leader;
end;

procedure TMergeForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FColdFirst := True;
  FInitMs := 0;
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;

  SetCard_(FSentCap, FSentVal, FSentSub, '句子', '—', '待归并的评论', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '组数', '—', '归并后的意见条数', C_GREEN);
  SetCard_(FBigCap, FBigVal, FBigSub, '最大组', '—', '同一说法被重复几次', C_AMBER);
  SetCard_(FSingleCap, FSingleVal, FSingleSub, '单独成组', '—', '没有找到近邻的句子', C_RED);

  { ssBoth would paint both bars even when nothing overflows and steal 17px. }
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 52;
  FGrid.ColWidths[1] := 70;
  FGrid.ColWidths[2] := 420;
  FGrid.ColWidths[3] := 218;
  FGrid.RowCount := 1;
  FGrid.Cells[2, 0] := '（尚未归并）';

  if FSlider <> nil then
    begin
      FSlider.Min := THR_MIN;
      FSlider.Max := THR_MAX;
      FSlider.Position := THR_DEF;
    end;
  if FThrLabel <> nil then
      FThrLabel.Caption := Format('并为一组的相似度 ≥ %.2f', [FThr / 100]);

  RefreshKpis;
  UpdateSummary;
end;

procedure TMergeForm.SetStatus(const Text_: string);
begin
  if FStatusLabel = nil then
      Exit;
  FStatusFull := Text_;
  if FStatusLabel.Width > 60 then
      FStatusLabel.Caption := Fit_(FStatusLabel.Canvas, Text_, FStatusLabel.Width - 4)
  else
      FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TMergeForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..3] of string = ('组', '成员', '代表句', '最相近成员');
var
  PB: TPaintBox;
  I, L, R, Th: Integer;
begin
  if not (Sender is TPaintBox) then
      Exit;
  PB := Sender as TPaintBox;
  PB.Canvas.Brush.Color := C_SOFT;
  PB.Canvas.Brush.Style := bsSolid;
  PB.Canvas.FillRect(0, 0, PB.Width, PB.Height);
  PB.Canvas.Brush.Style := bsClear;
  PB.Canvas.Font.Name := 'Microsoft YaHei UI';
  PB.Canvas.Font.Size := 10;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_MUTED;
  Th := PB.Canvas.TextHeight('组');
  for I := 0 to 3 do
    begin
      if FGrid <> nil then
        begin
          L := FGrid.CellRect(I, 0).Left;
          if I = 3 then
              R := PB.Width
          else
              R := FGrid.CellRect(I + 1, 0).Left;
        end
      else
        begin
          L := 0;
          R := PB.Width;
        end;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TMergeForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  P: TGroupInfo;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FGroupCount) then
      Exit;
  P := FGroups[ARow];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('组');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        if P.Count > 1 then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(P.Count);
      end;
    2:
      begin
        G.Canvas.Font.Color := C_INK;
        S := FSent[P.Leader];
      end;
    3:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := Format('%.2f · %s', [P.ClosestSim, FSent[P.Closest]]);
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  G.Canvas.TextRect(Rect, Rect.Left + 6,
    Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
    Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TMergeForm.ShowDetail;
var
  I, G: Integer;
  S, Mark_: string;
begin
  if FDetail = nil then
      Exit;
  FDetail.Lines.Clear;
  if (FSelRow < 0) or (FSelRow >= FGroupCount) then
      Exit;
  G := FSelRow;
  FDetail.Lines.Add(' ' + Format('第 %d 组 · %d 条 · 平均相似 %.2f',
    [G + 1, FGroups[G].Count, FGroups[G].AvgSim]));
  FDetail.Lines.Add('');
  for I := 0 to FSentCount - 1 do
    begin
      if FGroupOf[I] <> G then
          Continue;
      if I = FGroups[G].Leader then
          Mark_ := '组长'
      else
          Mark_ := Format('%.2f', [FSimToLeader[I]]);
      S := Format('[%s] #%d %s', [Mark_, I + 1, FSent[I]]);
      { A borderless memo clips the first glyph of every line; one leading space
        keeps 组 and [ readable. }
      FDetail.Lines.Add(' ' + S);
    end;
end;

procedure TMergeForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any pass. }
  if not FReady then
      Exit;
  if (Row < 0) or (Row >= FGroupCount) then
      Exit;
  FSelRow := Row;
  ShowDetail;
  FGrid.Invalidate;
end;

procedure TMergeForm.DoSliderChange(Sender: TObject);
begin
  if FSlider = nil then
      Exit;
  FThr := FSlider.Position;
  if FThrLabel <> nil then
      FThrLabel.Caption := Format('并为一组的相似度 ≥ %.2f', [FThr / 100]);
  if FGroupCount = 0 then
      Exit;
  Recluster_;
  FSelRow := 0;
  RefreshKpis;
  FillGrid;
  ShowDetail;
  UpdateSummary;
  SetStatus(Format('门限 %.2f：%d 组', [FThr / 100, FGroupCount]));
end;

function TMergeForm.BigGroup_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FGroupCount - 1 do
      if FGroups[I].Count > Result then
          Result := FGroups[I].Count;
end;

function TMergeForm.SingleCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FGroupCount - 1 do
      if FGroups[I].Count = 1 then
          Inc(Result);
end;

procedure TMergeForm.RefreshKpis;
begin
  SetCard_(FSentCap, FSentVal, FSentSub, '句子', IntToStr(FSentCount),
    '待归并的评论', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '组数', IntToStr(FGroupCount),
    '归并后的意见条数', C_GREEN);
  SetCard_(FBigCap, FBigVal, FBigSub, '最大组', IntToStr(BigGroup_),
    '同一说法被重复几次', C_AMBER);
  SetCard_(FSingleCap, FSingleVal, FSingleSub, '单独成组', IntToStr(SingleCount_),
    '没有找到近邻的句子', C_RED);
end;

procedure TMergeForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FGroupCount);
  for I := 0 to FGroupCount - 1 do
    begin
      FGrid.Cells[0, I] := IntToStr(I + 1);
      FGrid.Cells[1, I] := IntToStr(FGroups[I].Count);
      FGrid.Cells[2, I] := FSent[FGroups[I].Leader];
      FGrid.Cells[3, I] := Format('%.2f · %s', [FGroups[I].ClosestSim,
        FSent[FGroups[I].Closest]]);
    end;
  FGrid.Invalidate;
end;

procedure TMergeForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  FSummaryLabel.Caption := Format('句子 %d · 组 %d · 门限 %.2f · 用时 %d ms%s',
    [FSentCount, FGroupCount, FThr / 100, FMs,
     IfThenStr(FColdFirst, '（首次含词典载入）', '')]);
end;

procedure TMergeForm.DoRunClick(Sender: TObject);
var
  T64: QWord;
begin
  SetStatus('嵌入并用当前门限归并…');
  T64 := GetTickCount64;
  if not FReady then
      Prepare_;
  LoadSentences;
  Embed_;
  Recluster_;
  FMs := Integer(GetTickCount64 - T64);
  FSelRow := 0;
  RefreshKpis;
  FillGrid;
  ShowDetail;
  UpdateSummary;
  SetStatus(Format('归并完成：%d 组，用时 %d ms%s', [FGroupCount, FMs,
    IfThenStr(FColdFirst, '（首次含词典载入）', '')]));
  FColdFirst := False;
end;

procedure TMergeForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FGroupCount = 0 then
    begin
      SetStatus('先归并再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('组号,成员数,平均相似,代表句,组员');
    for I := 0 to FGroupCount - 1 do
        L.Add(Format('%d,%d,%.2f,"%s","%d 条"',
          [I + 1, FGroups[I].Count, FGroups[I].AvgSim,
           StringReplace(FSent[FGroups[I].Leader], '"', '""', [rfReplaceAll]),
           FGroups[I].Count]));
    L.Add(Format('合计,"%d 句","%d 组","门限 %.2f",""',
      [FSentCount, FGroupCount, FThr / 100]));
    FLastCsv := OutputPathCsv;
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TMergeForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：归并 + 导出');
end;

procedure TMergeForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TMergeForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TMergeForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TMergeForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TMergeForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, TextW, DetailW: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiSent = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiSent;
  Cards[1] := FKpiGroups;
  Cards[2] := FKpiBig;
  Cards[3] := FKpiSingle;
  Gap := 14;
  CardW := (ClientWidth - 40 - Gap * 3) div 4;
  if CardW < 180 then
      CardW := 180;
  for I := 0 to 3 do
    begin
      if Cards[I] = nil then
          Continue;
      Cards[I].Left := 20 + I * (CardW + Gap);
      Cards[I].Width := CardW;
    end;

  if FCard <> nil then
    begin
      FCard.Width := ClientWidth - 40;
      FCard.Height := ClientHeight - 200 - 56;
      if FCard.Height < 220 then
          FCard.Height := 220;
    end;
  if (FCard <> nil) and (FGrid <> nil) and (FDetail <> nil) then
    begin
      { Table takes 63%, the member detail the rest - the reference ratio 760:380. }
      TextW := (FCard.ClientWidth - 28) * 63 div 100;
      if TextW < 360 then
          TextW := 360;
      DetailW := FCard.ClientWidth - 28 - TextW - 16;
      if DetailW < 220 then
        begin
          DetailW := 220;
          TextW := FCard.ClientWidth - 28 - DetailW - 16;
        end;
      FGrid.Left := 14;
      FGrid.Top := 54;
      FGrid.Width := TextW;
      FGrid.Height := FCard.ClientHeight - 66;
      if FGrid.Height < 120 then
          FGrid.Height := 120;
      { 组 / 成员 are fixed, the two text columns share the rest 2:1. }
      FGrid.ColWidths[0] := 52;
      FGrid.ColWidths[1] := 70;
      FGrid.ColWidths[2] := (FGrid.ClientWidth - 6 - 52 - 70) * 2 div 3;
      FGrid.ColWidths[3] := FGrid.ClientWidth - 6 - 52 - 70 - FGrid.ColWidths[2];
      if FHead <> nil then
        begin
          FHead.Width := FGrid.Width;
          FHead.Invalidate;
        end;
      FDetailCap.Left := FGrid.Left + FGrid.Width + 16;
      FDetail.Left := FDetailCap.Left;
      FDetail.Width := DetailW;
      FDetail.Top := 54;
      FDetail.Height := FGrid.Height;
    end;

  { The gate label and its slider belong to the right edge; the shortcut hint
    steps aside when the window cannot hold both. }
  if FSlider <> nil then
    begin
      FSlider.Width := 360;
      if FSlider.Width > ClientWidth - 460 then
          FSlider.Width := ClientWidth - 460;
      if FSlider.Width < 140 then
          FSlider.Width := 140;
      FSlider.Left := ClientWidth - 20 - FSlider.Width;
    end;
  if (FThrLabel <> nil) and (FSlider <> nil) then
    begin
      FThrLabel.Width := 210;
      FThrLabel.Left := FSlider.Left - 10 - FThrLabel.Width;
      if FHintLabel <> nil then
          FHintLabel.Visible := FThrLabel.Left > FHintLabel.Left + FHintLabel.Width + 12;
    end;  if (FHeader <> nil) and (FCloseButton <> nil) then
      FCloseButton.Left := ClientWidth - 20 - FCloseButton.Width;
  if (FSubTitle <> nil) and (FCloseButton <> nil) then
    begin
      FSubTitle.Width := FCloseButton.Left - FSubTitle.Left - 12;
      if FSubTitle.Width < 240 then
          FSubTitle.Width := 240;
      if FSubTitle.Canvas.TextWidth(FSubFull) > FSubTitle.Width then
          FSubTitle.Caption := Fit_(FSubTitle.Canvas, FSubFull, FSubTitle.Width)
      else
          FSubTitle.Caption := FSubFull;
    end;
  if FSummaryLabel <> nil then
    begin
      FSummaryLabel.Top := ClientHeight - 50;
      FSummaryLabel.Width := ClientWidth - 40;
    end;
  if FStatusLabel <> nil then
    begin
      FStatusLabel.Left := 20;
      FStatusLabel.Width := ClientWidth - 40;
      FStatusLabel.Top := ClientHeight - 28;
    end;
end;

function TMergeForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, GroupsAtLow, GroupsAtMax: Integer;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and data root');
    LoadSentences;
    Checks.Check('sentences', FSentCount = 18, Format('n=%d', [FSentCount]));
    Embed_;
    { The dictionary is warm from here on, so the cold-start note must not appear
      on the figures the self-test prints. }
    FColdFirst := False;
    Checks.Check('vectors', FVec[0].Norm_ > 0,
      Format('norm0=%.3f', [FVec[0].Norm_]));

    FThr := THR_DEF;
    Recluster_;
    Checks.Check('groups', (FGroupCount >= 6) and (FGroupCount <= 9),
      Format('n=%d at %.2f', [FGroupCount, FThr / 100]));
    Checks.Check('max-group', BigGroup_ >= 2, Format('n=%d', [BigGroup_]));
    { At 0.30 the six themes must each come out as one group of three; that is the
      real property of this fixture, so it is asserted instead of a single count. }
    begin
      I := 0;
      while (I < FGroupCount) and (FGroups[I].Count = 3) do
          Inc(I);
      Checks.Check('theme-groups', I = FGroupCount,
        Format('all groups of 3: n=%d', [FGroupCount]));
    end;

    FThr := THR_MIN;
    Recluster_;
    GroupsAtLow := FGroupCount;
    FThr := THR_MAX;
    Recluster_;
    GroupsAtMax := FGroupCount;
    Checks.Check('monotone', GroupsAtLow <= GroupsAtMax,
      Format('low=%.2f n=%d high=%.2f n=%d',
        [THR_MIN / 100, GroupsAtLow, THR_MAX / 100, GroupsAtMax]));

    FThr := THR_DEF;
    Recluster_;
    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FGroupCount + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    Checks.Check('grid-rows', FGrid.RowCount = FGroupCount,
      Format('rows=%d', [FGrid.RowCount]));
    ShowDetail;
    Checks.Check('detail', FDetail.Lines.Count > 2,
      Format('lines=%d', [FDetail.Lines.Count]));
    UpdateSummary;
    Checks.Check('summary', Pos('组', FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    for I := 0 to FGroupCount - 1 do
        if FGroups[I].Leader < 0 then
            Checks.Check('leader', False, Format('g%d', [I + 1]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TMergeForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 1;
  ShowDetail;
  FGrid.Invalidate;
  FSlider.Position := 45;
  DoSliderChange(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('GROUPS=%d BIG=%d SINGLES=%d', [FGroupCount, BigGroup_, SingleCount_]));
    L.Add(Format('SLIDER=%d THR=%.2f', [FSlider.Position, FThr / 100]));
    L.Add(Format('INIT_MS=%d EMBED_MS=%d', [FInitMs, FMs]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    L.Add(Format('GRID w=%d clientw=%d colsum=%d memo=%d',
      [FGrid.Width, FGrid.ClientWidth,
       FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] + FGrid.ColWidths[3],
       FDetail.Width]));
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TMergeForm.RunResize: Integer;
var
  L: TStringList;
begin
  DoRunClick(nil);
  Show;
  Application.ProcessMessages;
  ClientWidth := 980;
  ClientHeight := 620;
  Application.ProcessMessages;
  DoFormResize(Self);
  Application.ProcessMessages;
  L := TStringList.Create;
  try
    L.Add(Format('CW=%d CH=%d', [ClientWidth, ClientHeight]));
    L.Add(Format('grid=%dx%d memo=%d', [FGrid.Width, FGrid.Height, FDetail.Width]));
    L.Add(Format('grid right=%d memo right=%d (card %d)',
      [FGrid.Left + FGrid.Width, FDetail.Left + FDetail.Width, FCard.Width]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiSingle.Left + FKpiSingle.Width,
      ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TMergeForm.Execute;
var
  Fails: Integer;
  L: TStringList;
  ShotArg: string;
begin
  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      Fails := RunSelfTest;
      Application.ProcessMessages;
      if not SaveFormPng(Self, ExeSideFile('screen.png')) then
          Inc(Fails);
      L := TStringList.Create;
      try
        L.Text := FReport;
        L.Add(Format('sent=%d groups=%d thr=%.2f ms=%d',
          [FSentCount, FGroupCount, FThr / 100, FMs]));
        L.Add(Format('TOTAL_FAIL=%d', [Fails]));
        L.Add(IfThenStr(Fails = 0, 'result=PASS', 'result=FAIL'));
        SaveUtf8Text(ExeSideFile('selftest.txt'), L.Text);
      finally
        L.Free;
      end;
      Halt(0);
    end;

  if HasArg('--clicks') then
    begin
      RunClicks;
      Halt(0);
    end;

  if HasArg('--resize') then
    begin
      RunResize;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      DoRunClick(nil);
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('shot.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  DoRunClick(nil);
  SetStatus('就绪：拖动门限看归并如何变化');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TMergeForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The table load below costs about twenty seconds; the window goes up first so the
    demo never looks like a process that died on start. }
  SetStatus('正在载入词表，请稍候…');
  Paint_Before_Load_(Self);
  { Same reason as the paint above: the .lfm sizes were computed for the default window,
    so pin them to the edges or the cards stay put while the frame shrinks. }
  Anchor_Desk_Layout_(Self);
  Execute;
end;

end.
