unit _520_DriftForm;

{
  Demo 520 - paragraph drift desk.

  Delphi original: S:\NLP_Demo\_520_NLP_DriftDesk\_520_DriftForm.pas.

  Eight paragraphs of one article about remote work; the fifth is a cookie baking
  detour.  Every paragraph is compared with every other paragraph of the same
  article under a tf-idf model fitted on the article itself, so the weights come
  from this text and not from a corpus that has never seen it.  A paragraph whose
  best neighbour scores below the threshold is the drift.

  The neighbour overlap column (Jaccard over content words of two adjacent
  paragraphs) is a second, purely lexical opinion; it needs no model and cannot
  be fooled by weights.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, DateUtils, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Grids, Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Tables, Z.NLP.Vector,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  PARA_N = 8;
  TH_MIN = 0.01;
  TH_MAX = 0.20;
  TH_DEF = 0.05;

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
  TParaStat = record
    Text_: string;
    Head: string;
    SimPrev: Double;
    BestSim: Double;
    BestIdx: Integer;
    Drift: Boolean;
    KeyWords: string;
  end;

  { Small bag of distinct content words.  A byte set answers "is this word in
    there", the list keeps the words themselves for the intersection count;
    neither goes through a locale comparison. }
  TWordBag = class
  private
    FSet: TByteWordSet;
    FWords: TStringList;
    function GetCount: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add_(const W: string);
    function Has_(const W: string): Boolean;
    property Words: TStringList read FWords;
    property Count: Integer read GetCount;
  end;

  TDriftForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FStateLabel: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FHintLabel: TLabel;
    FThreshLabel: TLabel;
    FSlider: TScrollBar;

    FKpiCount: TPanel;
    FCountCap: TLabel;
    FCountVal: TLabel;
    FCountSub: TLabel;
    FKpiAvg: TPanel;
    FAvgCap: TLabel;
    FAvgVal: TLabel;
    FAvgSub: TLabel;
    FKpiDrift: TPanel;
    FDriftCap: TLabel;
    FDriftVal: TLabel;
    FDriftSub: TLabel;
    FKpiLow: TPanel;
    FLowCap: TLabel;
    FLowVal: TLabel;
    FLowSub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;
    FBarBox: TPaintBox;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoSliderChange(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
      State: TGridDrawState);
    procedure DoHeadPaint(Sender: TObject);
    procedure DoBarPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FPipeline: TNLP_Pipeline;
    FReady: Boolean;
    FParas: array[0..PARA_N - 1] of TParaStat;
    FVecs: array[0..PARA_N - 1] of TNLP_Vector;
    FCount: Integer;
    FThresh: Double;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;

    function Prepare_: Boolean;
    function TokenBag_(const Text_: string): TWordBag;
    function Jacc_(A, B: TWordBag): Double;
    function BuildVectors_: Integer;
    function Measure_: Integer;
    function Reclassify_: Integer;
    function Keywords_(const Text_: string; const TopN: Integer): string;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    function DriftCount_: Integer;
    function LowestIdx_: Integer;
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
  DriftForm: TDriftForm;

implementation

{$R *.lfm}

{ Eight paragraphs about one team; the fifth wanders off to a kitchen and comes
  back in the sixth, which is exactly the shape the desk has to catch. }
const
  ART: array[0..PARA_N - 1] of string = (
    '去年公司把研发团队改成远程办公，一百多人分布在三个城市，每周只保留一天到办公室，' +
    '其余时间各自在家或者共享工位上班，考勤改成按任务结算。',
    '协作方式也跟着变了。团队把会议压到最少，重要决定写进文档，任务挂在看板上，' +
    '远程办公的日常沟通基本靠这三样，跨时区的同事按周对齐一次。',
    '效率是这次改革最直接的收益。省下通勤时间以后，深度工作的时间变多，' +
    '团队交付周期缩短了将近三成，远程办公反而让专注变得更容易。',
    '代价出现在沟通上。没有面对面的场合，跨团队沟通成本明显上升，' +
    '一个问题常要在群里来回几轮，远程办公对表达的要求比以前高。',
    '周末在家试着做了一次曲奇，黄油软化得不够，面粉筛了两遍，烤箱预热到一百八十度，' +
    '烤出来边缘发焦，中间还是软的，厨房弄得一团乱，收拾了半小时。',
    '管理层的做法是抓结果不抓过程。远程办公之下，团队按目标拆任务，' +
    '每周写一次周报，每月做一次复盘，考核看交付和质量，不看在线时长。',
    '新人融入是最难的一环。远程办公让新同事缺少旁听和闲聊的机会，' +
    '团队给每个人配了导师，要求影子跟会，前三个月每周一次一对一面谈。',
    '总结下来，远程办公更适合流程成熟的团队，协作靠文档和看板，管理靠目标和复盘，' +
    '沟通成本上升是必须付的代价，混合办公是目前比较稳妥的折中。');

function Chars_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I <= Length(S) do
    begin
      Inc(Result);
      Inc(I);
      while (I <= Length(S)) and ((Ord(S[I]) and $C0) = $80) do
          Inc(I);
    end;
end;

{ First N characters of a UTF-8 string.  A byte cut landed in the middle of a
  three byte character and the status bar showed a replacement glyph. }
function HeadChars_(const S: string; const N: Integer): string;
var
  I, Count, Last: Integer;
begin
  Result := S;
  if Length(S) = 0 then
      Exit;
  I := 1;
  Count := 0;
  Last := 0;
  while (I <= Length(S)) and (Count < N) do
    begin
      Last := I;
      Inc(Count);
      Inc(I);
      while (I <= Length(S)) and ((Ord(S[I]) and $C0) = $80) do
          Inc(I);
      Last := I - 1;
    end;
  if Last < Length(S) then
      Result := Copy(S, 1, Last);
end;

function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;var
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

constructor TWordBag.Create;
begin
  inherited Create;
  FSet := TByteWordSet.Create(128);
  FWords := TStringList.Create;
end;

destructor TWordBag.Destroy;
begin
  FWords.Free;
  FSet.Free;
  inherited Destroy;
end;

procedure TWordBag.Add_(const W: string);
begin
  if W = '' then
      Exit;
  if FSet.Add_(W) then
      FWords.Add(W);
end;

function TWordBag.Has_(const W: string): Boolean;
begin
  Result := FSet.Find_(W) >= 0;
end;

function TWordBag.GetCount: Integer;
begin
  Result := FWords.Count;
end;

constructor TDriftForm.Create(AOwner: TComponent);
begin
  { Pipeline exists before streaming starts; the paint handlers the .lfm fires
    while loading must never meet a nil analyzer. }
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FCount := 0;
  FThresh := TH_DEF;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  Caption := 'NLP 520 段落漂流台';
  Application.Title := Caption;
end;

destructor TDriftForm.Destroy;
var
  I: Integer;
begin
  for I := 0 to PARA_N - 1 do
      if FVecs[I] <> nil then
          FVecs[I].Free;
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TDriftForm.Prepare_: Boolean;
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

function TDriftForm.TokenBag_(const Text_: string): TWordBag;
var
  Tokens: TListPascalString;
  I: Integer;
  S: string;
begin
  Result := TWordBag.Create;
  Tokens := TListPascalString.Create;
  try
    FPipeline.Tokenize_(Text_, Tokens);
    for I := 0 to Tokens.Count - 1 do
      begin
        S := U_From_P(Tokens[I]).Text;
        { Single characters are mostly particles and carry no topic, so they would
          only inflate the overlap between unrelated paragraphs. }
        if Chars_(S) >= 2 then
            Result.Add_(S);
      end;
  finally
    DisposeObject(Tokens);
  end;
end;

function TDriftForm.Jacc_(A, B: TWordBag): Double;
var
  I, Inter, Union_: Integer;
begin
  if (A.Count = 0) or (B.Count = 0) then
      Exit(0);
  Inter := 0;
  for I := 0 to A.Count - 1 do
      if B.Has_(A.Words[I]) then
          Inc(Inter);
  Union_ := A.Count + B.Count - Inter;
  if Union_ <= 0 then
      Result := 0
  else
      Result := Inter / Union_;
end;

{ Fit the model on the article itself: eight short documents, MinDF = 1 so a word
  used by one paragraph still gets a weight instead of vanishing the way it would
  with the external table. }
function TDriftForm.BuildVectors_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to PARA_N - 1 do
    begin
      if FVecs[I] = nil then
          FVecs[I] := TNLP_Vector.Create
      else
          FVecs[I].Clear_;
    end;
  FPipeline.IdF.Clear_;
  FPipeline.IdF.MinDF := 1;
  for I := 0 to PARA_N - 1 do
      FPipeline.IdF.AddDocument_(ART[I]);
  FPipeline.IdF.Fit_;
  for I := 0 to PARA_N - 1 do
      if FPipeline.IdF.Transform_(ART[I], FVecs[I]) then
          Inc(Result);
end;

function TDriftForm.Measure_: Integer;
var
  I, J: Integer;
  Bags: array[0..PARA_N - 1] of TWordBag;
  Sim: Double;
begin
  Result := 0;
  if not Prepare_ then
      Exit;
  FCount := PARA_N;
  BuildVectors_;
  for I := 0 to PARA_N - 1 do
      Bags[I] := nil;
  try
    for I := 0 to PARA_N - 1 do
      begin
        Bags[I] := TokenBag_(ART[I]);
        FParas[I].Text_ := ART[I];
        if Chars_(ART[I]) > 18 then
            FParas[I].Head := HeadChars_(ART[I], 18) + '…'
        else
            FParas[I].Head := ART[I];
        if I = 0 then
            FParas[I].SimPrev := 1.0
        else
            FParas[I].SimPrev := Jacc_(Bags[I], Bags[I - 1]);
        FParas[I].BestSim := 0;
        FParas[I].BestIdx := -1;
        for J := 0 to PARA_N - 1 do
          begin
            if J = I then
                Continue;
            Sim := FVecs[I].Cosine_(FVecs[J]);
            if Sim > FParas[I].BestSim then
              begin
                FParas[I].BestSim := Sim;
                FParas[I].BestIdx := J;
              end;
          end;
        FParas[I].KeyWords := Keywords_(ART[I], 5);
        Inc(Result);
      end;
  finally
    for I := 0 to PARA_N - 1 do
        if Bags[I] <> nil then
            Bags[I].Free;
  end;
  Reclassify_;
end;

function TDriftForm.Reclassify_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
    begin
      FParas[I].Drift := FParas[I].BestSim < FThresh;
      if FParas[I].Drift then
          Inc(Result);
    end;
end;

function TDriftForm.DriftCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FParas[I].Drift then
          Inc(Result);
end;

function TDriftForm.LowestIdx_: Integer;
var
  I: Integer;
  Low: Double;
begin
  Result := 0;
  Low := 2;
  for I := 0 to FCount - 1 do
      if FParas[I].BestSim < Low then
        begin
          Low := FParas[I].BestSim;
          Result := I;
        end;
end;

function TDriftForm.Keywords_(const Text_: string; const TopN: Integer): string;
var
  Names: TListPascalString;
  Weights: TNLP_WeightMap;
  I: Integer;
begin
  Result := '';
  Names := TListPascalString.Create;
  Weights := TNLP_WeightMap.Create(NLP_HASH_WORD);
  try
    FPipeline.Keywords_(Text_, TopN, Names, Weights);
    for I := 0 to Names.Count - 1 do
      begin
        if I > 0 then
            Result := Result + ' ';
        Result := Result + U_From_P(Names[I]).Text;
      end;
  finally
    DisposeObject(Weights);
    DisposeObject(Names);
  end;
end;

procedure TDriftForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  SetCard_(FCountCap, FCountVal, FCountSub, '段落', '—', '一篇文章的 8 个自然段', C_ACCENT);
  SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均最近邻', '—', '每段与最像它的那一段', C_GREEN);
  SetCard_(FDriftCap, FDriftVal, FDriftSub, '漂移段', '—', '相似低于门限', C_AMBER);
  SetCard_(FLowCap, FLowVal, FLowSub, '最低相似', '—', '最像外来的那一段', C_RED);

  // 38 + 330 + 96 + 96 + 96 + 516 = 1172.
  FGrid.ColWidths[0] := 38;
  FGrid.ColWidths[1] := 330;
  FGrid.ColWidths[2] := 96;
  FGrid.ColWidths[3] := 96;
  FGrid.ColWidths[4] := 96;
  FGrid.ColWidths[5] := 516;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未分析）';

  if FSlider <> nil then
    begin
      FSlider.Min := Round(TH_MIN * 100);
      FSlider.Max := Round(TH_MAX * 100);
      FSlider.Position := Round(TH_DEF * 100);
    end;
  if FThreshLabel <> nil then
      FThreshLabel.Caption := Format('相似门限 %.2f', [FThresh]);

  RefreshKpis;
  UpdateSummary;
end;

procedure TDriftForm.SetStatus(const Text_: string);
begin
  if FStatusLabel = nil then
      Exit;
  FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TDriftForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..5] of string = ('#', '段首', '邻接', '最近邻', '判定', '关键词');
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
  Th := PB.Canvas.TextHeight('判');
  for I := 0 to 5 do
    begin
      if FGrid <> nil then
        begin
          L := FGrid.CellRect(I, 0).Left;
          if I = 5 then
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

procedure TDriftForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  P: TParaStat;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCount) then
      Exit;
  P := FParas[ARow];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('判');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := Fit_(G.Canvas, P.Head, Rect.Right - Rect.Left - 12);
      end;
    2:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := Format('%.2f', [P.SimPrev]);
      end;
    3:
      begin
        if P.Drift then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_SLATE;
        S := Format('%.2f', [P.BestSim]);
      end;
    4:
      begin
        if P.Drift then
          begin
            G.Canvas.Font.Color := C_AMBER;
            S := '漂移';
          end
        else
          begin
            G.Canvas.Font.Color := C_GREEN;
            S := '连贯';
          end;
      end;
    5:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := Fit_(G.Canvas, P.KeyWords, Rect.Right - Rect.Left - 12);
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if (ACol = 2) or (ACol = 3) then
      G.Canvas.TextRect(Rect, Rect.Right - 6 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S)
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S);
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TDriftForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  Near: string;
begin
  CanSelect := True;
  { The .lfm fires this while it sets ColCount/RowCount and no pass has run yet. }
  if not FReady then
      Exit;
  if (Row < 0) or (Row >= FCount) then
      Exit;
  FSelRow := Row;
  if FParas[Row].BestIdx >= 0 then
      Near := Format('最像第 %d 段', [FParas[Row].BestIdx + 1])
  else
      Near := '无';
  // The paragraph itself is far too long for the status strip, so only its
  // opening is quoted; the full text stays in the CSV.
  SetStatus(Format('第 %d 段 · 最近邻 %.2f（%s）· 邻接 %.2f · %s…',
    [Row + 1, FParas[Row].BestSim, Near, FParas[Row].SimPrev,
     HeadChars_(FParas[Row].Text_, 22)]));
  FGrid.Invalidate;
  if FBarBox <> nil then
      FBarBox.Invalidate;
end;

procedure TDriftForm.DoBarPaint(Sender: TObject);
var
  PB: TPaintBox;
  C: TCanvas;
  I, Slot, BarW, X, BarH, PlotH, PlotBottom, LeftGutter, Right, TickY, ThY: Integer;
  V, VTop: Double;
begin
  if not (Sender is TPaintBox) then
      Exit;
  PB := Sender as TPaintBox;
  C := PB.Canvas;
  C.Brush.Style := bsSolid;
  C.Brush.Color := clWhite;
  C.Pen.Style := psClear;
  C.FillRect(0, 0, PB.Width, PB.Height);
  C.Pen.Style := psSolid;
  C.Pen.Color := C_LINE;
  C.FrameRect(0, 0, PB.Width, PB.Height);
  C.Font.Name := 'Microsoft YaHei UI';
  C.Font.Size := 9;
  C.Brush.Style := bsClear;
  C.Font.Color := C_MUTED;
  C.TextOut(6, 2, '最近邻相似：每段 vs 最像它的另一段（刻度见左轴）');

  LeftGutter := 40;
  PlotBottom := PB.Height - 20;
  PlotH := PlotBottom - 18;
  Right := PB.Width - 10;
  if PlotH < 12 then
      Exit;

  { Scale to the data instead of a fixed 0..1 axis: with eight segments scoring
    0.03-0.18 a 0..1 axis flattens every bar onto the baseline and the chart reads
    as broken rather than as "these neighbours are all weak". }
  VTop := FThresh;
  if FCount > 0 then
    for I := 0 to FCount - 1 do
      if FParas[I].BestSim > VTop then
          VTop := FParas[I].BestSim;
  VTop := Ceil(VTop * 125) / 100;
  if VTop < 0.05 then
      VTop := 0.05;

  for I := 0 to 2 do
    begin
      V := VTop * I / 2;
      TickY := PlotBottom - Round(V / VTop * PlotH);
      C.Pen.Color := C_LINE;
      C.MoveTo(LeftGutter, TickY);
      C.LineTo(Right, TickY);
      C.Font.Color := C_MUTED;
      C.TextOut(4, TickY - 7, Format('%.2f', [V]));
    end;

  if FCount = 0 then
    begin
      C.Font.Color := C_MUTED;
      C.TextOut(LeftGutter + 10, PlotBottom - 26, '点「分析」后这里给出每段的最近邻相似');
      Exit;
    end;

  Slot := (Right - LeftGutter) div FCount;
  if Slot < 10 then
      Slot := 10;
  BarW := Slot - 12;
  if BarW < 6 then
      BarW := 6;
  for I := 0 to FCount - 1 do
    begin
      X := LeftGutter + I * Slot + 6;
      V := FParas[I].BestSim;
      BarH := Round(V / VTop * PlotH);
      if BarH < 2 then
          BarH := 2;
      C.Brush.Style := bsSolid;
      if FParas[I].Drift then
          C.Brush.Color := C_AMBER
      else
          C.Brush.Color := C_ACCENT;
      C.Pen.Style := psClear;
      C.Rectangle(X, PlotBottom - BarH, X + BarW, PlotBottom);
      C.Pen.Style := psSolid;
      C.Brush.Style := bsClear;
      C.Font.Color := C_MUTED;
      C.TextOut(X, PlotBottom - BarH - 15, Format('%.2f', [V]));
      C.TextOut(X, PlotBottom + 2, IntToStr(I + 1));
    end;

  C.Pen.Color := C_RED;
  C.Pen.Style := psDash;
  ThY := PlotBottom - Round(FThresh / VTop * PlotH);
  C.MoveTo(LeftGutter, ThY);
  C.LineTo(Right, ThY);
  C.Pen.Style := psSolid;
  { The threshold caption goes to the top right as a legend: written next to the
    line itself it either covers a bar or gets clipped at the gutter. }
  C.Font.Color := C_RED;
  C.TextOut(Right - 92, 2, Format('— 门限 %.2f', [FThresh]));
end;

procedure TDriftForm.DoSliderChange(Sender: TObject);
begin
  if FSlider = nil then
      Exit;
  FThresh := FSlider.Position / 100;
  if FThreshLabel <> nil then
      FThreshLabel.Caption := Format('相似门限 %.2f', [FThresh]);
  if FCount = 0 then
      Exit;
  Reclassify_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  if FBarBox <> nil then
      FBarBox.Invalidate;
  SetStatus(Format('门限 %.2f：%d 段被判为漂移', [FThresh, DriftCount_]));
end;

procedure TDriftForm.RefreshKpis;
var
  I: Integer;
  Avg, Low: Double;
begin
  Avg := 0;
  Low := 2;
  for I := 0 to FCount - 1 do
    begin
      Avg := Avg + FParas[I].BestSim;
      if FParas[I].BestSim < Low then
          Low := FParas[I].BestSim;
    end;
  SetCard_(FCountCap, FCountVal, FCountSub, '段落', IntToStr(FCount),
    '一篇文章的 8 个自然段', C_ACCENT);
  if FCount > 0 then
      SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均最近邻', Format('%.2f', [Avg / FCount]),
        '每段与最像它的那一段', C_GREEN)
  else
      SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均最近邻', '—', '', C_GREEN);
  SetCard_(FDriftCap, FDriftVal, FDriftSub, '漂移段', IntToStr(DriftCount_),
    Format('门限 %.2f', [FThresh]), C_AMBER);
  if FCount > 0 then
      SetCard_(FLowCap, FLowVal, FLowSub, '最低相似', Format('%.2f', [Low]),
        Format('第 %d 段', [LowestIdx_ + 1]), C_RED)
  else
      SetCard_(FLowCap, FLowVal, FLowSub, '最低相似', '—', '', C_RED);
end;

procedure TDriftForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FCount);
  for I := 0 to FCount - 1 do
    begin
      FGrid.Cells[0, I] := IntToStr(I + 1);
      FGrid.Cells[1, I] := FParas[I].Head;
      FGrid.Cells[2, I] := Format('%.2f', [FParas[I].SimPrev]);
      FGrid.Cells[3, I] := Format('%.2f', [FParas[I].BestSim]);
      if FParas[I].Drift then
          FGrid.Cells[4, I] := '漂移'
      else
          FGrid.Cells[4, I] := '连贯';
      FGrid.Cells[5, I] := FParas[I].KeyWords;
    end;
  FGrid.Invalidate;
  if FBarBox <> nil then
      FBarBox.Invalidate;
end;

procedure TDriftForm.UpdateSummary;
var
  I: Integer;
  Low: Double;
  LowIdx: Integer;
begin
  if FSummaryLabel = nil then
      Exit;
  if FCount = 0 then
    begin
      FSummaryLabel.Caption := '尚未分析';
      Exit;
    end;
  Low := 2;
  LowIdx := 1;
  for I := 0 to FCount - 1 do
      if FParas[I].BestSim < Low then
        begin
          Low := FParas[I].BestSim;
          LowIdx := I + 1;
        end;
  FSummaryLabel.Caption := Format(
    '段落 %d · 漂移 %d 段 · 最低第 %d 段（%.2f）· 门限 %.2f · 用时 %d ms',
    [FCount, DriftCount_, LowIdx, Low, FThresh, FMs]);
end;

procedure TDriftForm.DoRunClick(Sender: TObject);
var
  T0: TDateTime;
begin
  SetStatus('文内 TF-IDF、逐段最近邻…');
  T0 := Now;
  Measure_;
  FMs := MilliSecondsBetween(Now, T0);
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('分析完成：%d 段，用时 %d ms', [FCount, FMs]));
end;

procedure TDriftForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先分析一次再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('段落,段首,邻接重叠,最近邻相似,最像段落,判定,关键词,全文');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s",%.3f,%.3f,%d,%s,"%s","%s"',
          [I + 1, FParas[I].Head, FParas[I].SimPrev, FParas[I].BestSim,
           FParas[I].BestIdx + 1,
           IfThenStr(FParas[I].Drift, 'drift', 'coherent'),
           FParas[I].KeyWords, FParas[I].Text_]));
    L.Add(Format('合计,"门限 %.2f","用时 %d ms","","","","",""', [FThresh, FMs]));
    FLastCsv := ExeSideFile('drift.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TDriftForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：分析 + 导出');
end;

procedure TDriftForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TDriftForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TDriftForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TDriftForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form; freeing it here leaves the message
    loop holding a dead form, so hide it and let the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TDriftForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest, GridH: Integer;
  Cards: array[0..3] of TPanel;
begin
  { Anchors cannot reflow the fixed width row of four KPI cards, so it is
    redistributed here; without it the fourth card falls off a narrow window. }
  if (FKpiCount = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiCount;
  Cards[1] := FKpiAvg;
  Cards[2] := FKpiDrift;
  Cards[3] := FKpiLow;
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
      if FCard.Height < 240 then
          FCard.Height := 240;
    end;
  if (FCard <> nil) and (FGrid <> nil) then
    begin
      FGrid.Left := 14;
      FGrid.Top := 54;
      FGrid.Width := FCard.ClientWidth - 28;
      if FGrid.Width < 320 then
          FGrid.Width := 320;
      { The bar chart keeps its 92 px; the grid takes what is left of the card. }
      GridH := FCard.ClientHeight - 54 - 92 - 24;
      if GridH < 120 then
          GridH := 120;
      FGrid.Height := GridH;
      FGrid.ColWidths[0] := 38;
      FGrid.ColWidths[2] := 90;
      FGrid.ColWidths[3] := 90;
      FGrid.ColWidths[4] := 90;
      Rest := FGrid.Width - 20 - 38 - 90 - 90 - 90 - 300;
      if Rest < 140 then
          Rest := 140;
      FGrid.ColWidths[1] := Rest;
      FGrid.ColWidths[5] := 300;
      if FHead <> nil then
          FHead.Invalidate;
      if FBarBox <> nil then
        begin
          FBarBox.Left := 14;
          FBarBox.Top := FGrid.Top + FGrid.Height + 8;
          FBarBox.Width := FGrid.Width;
          FBarBox.Height := FCard.ClientHeight - FBarBox.Top - 10;
          if FBarBox.Height < 60 then
              FBarBox.Height := 60;
          FBarBox.Invalidate;
        end;
    end;

  if (FHeader <> nil) and (FCloseButton <> nil) then
      FCloseButton.Left := ClientWidth - 20 - FCloseButton.Width;
  if (FHeader <> nil) and (FStateLabel <> nil) and (FCloseButton <> nil) then
      FStateLabel.Left := ClientWidth - 20 - FCloseButton.Width - 16 - FStateLabel.Width;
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

function TDriftForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I: Integer;
  Drift, Vectors: Integer;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and tables');
    Measure_;
    Checks.Check('paragraphs', FCount = PARA_N, Format('n=%d', [FCount]));
    Vectors := BuildVectors_;
    Checks.Check('vectors', Vectors = PARA_N, Format('vec=%d', [Vectors]));
    Checks.Check('similar-range', (FParas[1].BestSim > 0) and (FParas[1].BestSim <= 1.001),
      Format('p2=%.3f', [FParas[1].BestSim]));

    Drift := Reclassify_;
    Checks.Check('drift-cafe', FParas[4].Drift or (FParas[4].BestSim < FParas[1].BestSim),
      Format('p5=%.3f', [FParas[4].BestSim]));
    Checks.Check('topic-kept', not FParas[2].Drift,
      Format('p3=%.3f', [FParas[2].BestSim]));
    Checks.Check('drift-count', Drift >= 1, Format('n=%d', [Drift]));
    Checks.Check('cafe-lowest', FParas[4].BestSim < FParas[5].BestSim,
      Format('p5=%.3f vs p6=%.3f', [FParas[4].BestSim, FParas[5].BestSim]));
    Checks.Check('keyword', FParas[0].KeyWords <> '', FParas[0].KeyWords);
    Checks.Check('slider-range',
      (FSlider.Min = Round(TH_MIN * 100)) and (FSlider.Max = Round(TH_MAX * 100)),
      Format('min=%d max=%d', [FSlider.Min, FSlider.Max]));

    FThresh := TH_MIN;
    Checks.Check('reclassify', Reclassify_ <= Drift,
      Format('low=%.2f count=%d', [FThresh, Reclassify_]));
    FThresh := TH_DEF;
    Reclassify_;

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      { One header line, one line per paragraph, one totals line. }
      Checks.Check('csv-rows', L.Count = PARA_N + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    Checks.Check('grid-rows', FGrid.RowCount = PARA_N, Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos('漂移', FSummaryLabel.Caption) > 0, FSummaryLabel.Caption);
    Checks.Check('bar-metrics', (FBarBox.Width > 100) and (FBarBox.Height >= 60),
      Format('bar=%dx%d', [FBarBox.Width, FBarBox.Height]));
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    for I := 0 to FCount - 1 do
        if FParas[I].BestIdx = I then
            Checks.Check('no-self', False, Format('p%d points at itself', [I + 1]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TDriftForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 4;
  FGrid.Invalidate;
  if FBarBox <> nil then
      FBarBox.Invalidate;
  FSlider.Position := 8;
  DoSliderChange(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('DRIFT=%d', [DriftCount_]));
    L.Add(Format('SLIDER=%d THRESH=%.2f', [FSlider.Position, FThresh]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TDriftForm.RunResize: Integer;
var
  L: TStringList;
begin
  Measure_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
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
    L.Add(Format('grid=%dx%d bar=%dx%d', [FGrid.Width, FGrid.Height,
      FBarBox.Width, FBarBox.Height]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiLow.Left + FKpiLow.Width, ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TDriftForm.Execute;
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
        L.Add(Format('paragraphs=%d drift=%d ms=%d', [FCount, DriftCount_, FMs]));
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
      Measure_;
      RefreshKpis;
      FillGrid;
      UpdateSummary;
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ExeSideFile('shot.png');
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  Measure_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus('就绪：点一行看整段');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TDriftForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  { Window first, tables second: the load costs about twenty seconds and a blank process
    for that long reads as a crash. }
  SetStatus('正在载入词表，请稍候…');
  Paint_Before_Load_(Self);
  Execute;
end;

end.
