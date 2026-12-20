unit _521_ReadForm;

{
  Demo 521 - readability desk.

  Delphi original: S:\NLP_Demo\_521_NLP_ReadDesk\_521_ReadForm.pas.

  Ten sentences from a parking notice.  For every sentence the desk measures the
  character count, the number of comma chained clauses and the share of content
  words the corpus has seen fewer than RARE_FREQ times.  The three measures are
  turned into one penalty of at most 100 points, and a slider moves the length
  gate: a sentence is flagged when it is longer than the gate or scores 60 or more.

  Everything here counts characters, not bytes.  The Delphi original ran on
  UnicodeString where Length() already counts characters; FPC strings are UTF-8,
  so a byte count would triple every figure and a byte comparison against a three
  byte comma would never match.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, DateUtils, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Grids, Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Tables,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  SENT_N = 10;
  LEN_MIN = 20;
  LEN_MAX = 70;
  LEN_DEF = 40;
  { A word seen fewer than this many times counts as one the reader must decode. }
  RARE_FREQ = 30;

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
  TSentStat = record
    Text_: string;
    Head: string;
    Chars: Integer;
    Clauses: Integer;
    Tokens: Integer;
    Rare: Integer;
    Score: Integer;
    Flagged: Boolean;
  end;

  TReadForm = class(TForm)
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
    FGateLabel: TLabel;
    FSlider: TScrollBar;

    FKpiCount: TPanel;
    FCountCap: TLabel;
    FCountVal: TLabel;
    FCountSub: TLabel;
    FKpiAvg: TPanel;
    FAvgCap: TLabel;
    FAvgVal: TLabel;
    FAvgSub: TLabel;
    FKpiLong: TPanel;
    FLongCap: TLabel;
    FLongVal: TLabel;
    FLongSub: TLabel;
    FKpiBad: TPanel;
    FBadCap: TLabel;
    FBadVal: TLabel;
    FBadSub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;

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
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FPipeline: TNLP_Pipeline;
    FReady: Boolean;
    FSents: array[0..SENT_N - 1] of TSentStat;
    FTok: array[0..SENT_N - 1] of TStringList;
    FCount: Integer;
    FGate: Integer;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FFreqWords: Integer;     // how many candidate words the corpus table knew
    FFreqRows: Integer;      // how many lines the table holds
    FSubFull: string;        // untruncated header subtitle
    FStatusFull: string;     // untruncated status line

    function Prepare_: Boolean;
    function Measure_: Integer;
    function Reclassify_: Integer;
    function ScoreOf(const Chars_, Clauses_, Tokens_, Rare_: Integer): Integer;
    function VerdictOf(const Score_: Integer): string;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    function FlagCount_: Integer;
    function LongestIdx_: Integer;
    function SmoothCount_: Integer;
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
  ReadForm: TReadForm;

implementation

{$R *.lfm}

{ A notice written the way such notices are written: long, comma chained, and
  sprinkled with words the reader has to decode. }
const
  NOTICE: array[0..SENT_N - 1] of string = (
    '为进一步规范园区车辆停放秩序，保障消防通道畅通，经研究决定自下月起对地下车库实施分区管理。',
    '请各位车主按照车位编号有序停放，不得占用他人车位，不得在通道内临时停靠。',
    '对于长期占用消防通道且拒不整改的车辆，管理部门将依据相关规定予以拖移并收取相应费用。',
    '访客车辆需在门岗登记后领取临时通行凭证，凭证应置于前挡风玻璃明显位置以便查验。',
    '地下车库实行单向循环通行，入口位于东侧，出口位于西侧，请勿逆向行驶以免造成拥堵。',
    '电动车辆充电应使用指定区域内的充电设施，严禁私拉电线或者在楼道内充电，违者将承担相应责任。',
    '车库内禁止堆放杂物、晾晒衣物以及进行与停放无关的其他活动，保持通道与设备间整洁。',
    '如遇设备故障或者紧急情况，请及时联系物业服务中心，值班人员将第一时间到场处置。',
    '本通知自发布之日起执行，此前相关规定与本通知不一致的，以本通知为准。',
    '感谢各位业主的理解与配合，让我们共同维护安全有序的停车环境。');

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

{ First N characters of a UTF-8 string; a byte cut lands inside a character and
  paints a replacement glyph. }
function HeadChars_(const S: string; const N: Integer): string;
var
  I, Count: Integer;
begin
  Result := '';
  I := 1;
  Count := 0;
  while (I <= Length(S)) and (Count < N) do
    begin
      Result := Result + Copy(S, I, 1);
      Inc(Count);
      Inc(I);
      while (I <= Length(S)) and ((Ord(S[I]) and $C0) = $80) do
        begin
          Result := Result + Copy(S, I, 1);
          Inc(I);
        end;
    end;
end;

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

{ Counts the commas, enumeration marks and semicolons that chain clauses in a
  Chinese sentence.  The test compares three bytes at every position because the
  marks are three byte characters. }
function Clauses_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  I := 1;
  while I + 2 <= Length(S) do
    begin
      if (Copy(S, I, 3) = '，') or (Copy(S, I, 3) = '、') or
         (Copy(S, I, 3) = '；') then
        begin
          Inc(Result);
          Inc(I, 3);
          Continue;
        end;
      Inc(I);
    end;
end;

constructor TReadForm.Create(AOwner: TComponent);
var
  I: Integer;
begin
  { Pipeline and token buffers exist before streaming: the grid handlers the .lfm
    fires while loading must never meet a nil field. }
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  for I := 0 to SENT_N - 1 do
      FTok[I] := TStringList.Create;
  FCount := 0;
  FGate := LEN_DEF;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  Caption := 'NLP 521 可读性体检台';
  Application.Title := Caption;
end;

destructor TReadForm.Destroy;
var
  I: Integer;
begin
  for I := 0 to SENT_N - 1 do
      FTok[I].Free;
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TReadForm.Prepare_: Boolean;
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

function TReadForm.ScoreOf(const Chars_, Clauses_, Tokens_, Rare_: Integer): Integer;
var
  LenPen, ClausePen, RarePen: Double;
begin
  { Each measure contributes at most its own ceiling; 100 means "rewrite it". }
  LenPen := 0;
  if Chars_ > 30 then
      LenPen := Min(40, (Chars_ - 30) * 2.0);
  ClausePen := 0;
  if Clauses_ >= 2 then
      ClausePen := Min(35, (Clauses_ - 1) * 12.0);
  RarePen := 0;
  if Tokens_ > 0 then
      RarePen := Min(30, (Rare_ / Tokens_) * 100 * 0.6);
  Result := Round(LenPen + ClausePen + RarePen);
end;

function TReadForm.VerdictOf(const Score_: Integer): string;
begin
  if Score_ >= 60 then
      Result := '拗口'
  else if Score_ >= 35 then
      Result := '偏长'
  else
      Result := '顺畅';
end;

function TReadForm.Measure_: Integer;
var
  I, J, K, N, Tokens, Rare: Integer;
  TokensList: TListPascalString;
  Cand: TByteWordSet;
  Freq: array of Integer;
  Lines, S: TStringList;
  Line_, W: string;
  Idx, T0: Integer;
  T64: QWord;
begin
  Result := 0;
  FMs := 0;
  if not Prepare_ then
      Exit;
  { Timed here so every entry point (button, self-test, screenshot) reports the
    same figure. }
  T64 := GetTickCount64;
  FCount := SENT_N;

  { Pass one: tokenise every sentence and collect the content words, so the 11 MB
    frequency table is read once for the whole desk instead of once per word. }
  Cand := TByteWordSet.Create(2048);
  TokensList := TListPascalString.Create;
  try
    for I := 0 to SENT_N - 1 do
      begin
        FTok[I].Clear;
        FSents[I].Text_ := NOTICE[I];
        FSents[I].Chars := Chars_(NOTICE[I]);
        FSents[I].Head := NOTICE[I];
        FSents[I].Clauses := Clauses_(NOTICE[I]);
        TokensList.Clear;
        FPipeline.Tokenize_(NOTICE[I], TokensList);
        for J := 0 to TokensList.Count - 1 do
          begin
            W := U_From_P(TokensList[J]).Text;
            if Chars_(W) < 2 then
                Continue;
            { Every occurrence counts for the sentence statistics; the set only
              remembers the distinct words the table has to be asked about. }
            FTok[I].Add(W);
            Cand.Add_(W);
          end;
      end;
  finally
    DisposeObject(TokensList);
  end;

  SetLength(Freq, Cand.Count);
  FFreqRows := 0;
  FFreqWords := 0;
  if FileExists(NLP_DataPath_('lexicon\freq_all.txt')) then
    begin
      Lines := TStringList.Create;
      try
        Lines.LoadFromFile(NLP_DataPath_('lexicon\freq_all.txt'));
        FFreqRows := Lines.Count;
        for K := 0 to Lines.Count - 1 do
          begin
            Line_ := Lines[K];
            N := Pos(#9, Line_);
            if N <= 1 then
                Continue;
            Idx := Cand.Find_(Copy(Line_, 1, N - 1));
            if Idx < 0 then
                Continue;
            Freq[Idx] := StrToIntDef(Trim(Copy(Line_, N + 1, MaxInt)), 0);
            Inc(FFreqWords);
          end;
      finally
        Lines.Free;
      end;
    end;

  { Pass two: count tokens and rare tokens per sentence with the table in hand. }
  for I := 0 to SENT_N - 1 do
    begin
      Tokens := 0;
      Rare := 0;
      for J := 0 to FTok[I].Count - 1 do
        begin
          W := FTok[I][J];
          if Chars_(W) < 2 then
              Continue;
          Inc(Tokens);
          Idx := Cand.Find_(W);
          if Idx < 0 then
              N := 0
          else
              N := Freq[Idx];
          if N < RARE_FREQ then
              Inc(Rare);
        end;
      FSents[I].Tokens := Tokens;
      FSents[I].Rare := Rare;
      FSents[I].Score := ScoreOf(FSents[I].Chars, FSents[I].Clauses, Tokens, Rare);
      Inc(Result);
    end;
  Cand.Free;
  FMs := Integer(GetTickCount64 - T64);
  Reclassify_;
end;

function TReadForm.Reclassify_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
    begin
      FSents[I].Flagged := (FSents[I].Chars > FGate) or (FSents[I].Score >= 60);
      if FSents[I].Flagged then
          Inc(Result);
    end;
end;

function TReadForm.FlagCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FSents[I].Flagged then
          Inc(Result);
end;

function TReadForm.SmoothCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if VerdictOf(FSents[I].Score) = '顺畅' then
          Inc(Result);
end;

function TReadForm.LongestIdx_: Integer;
var
  I, Long: Integer;
begin
  Result := 0;
  Long := 0;
  for I := 0 to FCount - 1 do
      if FSents[I].Chars > Long then
        begin
          Long := FSents[I].Chars;
          Result := I;
        end;
end;

procedure TReadForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;
  SetCard_(FCountCap, FCountVal, FCountSub, '句子', '—', '一则通知的十个句子', C_ACCENT);
  SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均长度', '—', '每句多少字', C_GREEN);
  SetCard_(FLongCap, FLongVal, FLongSub, '最长一句', '—', '字数和句号位置', C_INK);
  SetCard_(FBadCap, FBadVal, FBadSub, '被标记', '—', '超门限或分数偏高', C_AMBER);

  // 38 + 660 + 88 + 88 + 96 + 202 = 1172.
  { ssBoth keeps both bars painted even when nothing overflows, which steals 17px
    of width and makes the last column look clipped. }
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 38;
  FGrid.ColWidths[1] := 660;
  FGrid.ColWidths[2] := 88;
  FGrid.ColWidths[3] := 88;
  FGrid.ColWidths[4] := 96;
  FGrid.ColWidths[5] := 202;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未体检）';

  if FSlider <> nil then
    begin
      FSlider.Min := LEN_MIN;
      FSlider.Max := LEN_MAX;
      FSlider.Position := LEN_DEF;
    end;
  if FGateLabel <> nil then
      FGateLabel.Caption := Format('长度门限 %d 字', [FGate]);

  RefreshKpis;
  UpdateSummary;
end;

procedure TReadForm.SetStatus(const Text_: string);
begin
  if FStatusLabel = nil then
      Exit;
  FStatusFull := Text_;
  { A narrow window must clip the message with an ellipsis instead of running
    under the right edge of the form. }
  if FStatusLabel.Width > 60 then
      FStatusLabel.Caption := Fit_(FStatusLabel.Canvas, Text_, FStatusLabel.Width - 4)
  else
      FStatusLabel.Caption := Text_;
  FStatusLabel.Update;
end;

procedure TReadForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..5] of string = ('#', '句子', '字数', '分句', '生词', '判定');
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
      { Numeric columns are painted right aligned, so their captions must be too,
        otherwise the header looks shifted against the figures. }
      if (I = 2) or (I = 3) or (I = 4) then
        begin
          PB.Canvas.Brush.Style := bsClear;
          PB.Canvas.TextRect(Rect(L, 0, R - 6, PB.Height),
            R - 6 - PB.Canvas.TextWidth(HEAD[I]), (PB.Height - Th) div 2, HEAD[I]);
        end
      else
        begin
          PB.Canvas.Brush.Style := bsClear;
          PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
            (PB.Height - Th) div 2, HEAD[I]);
        end;
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TReadForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  P: TSentStat;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCount) then
      Exit;
  P := FSents[ARow];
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
        if P.Chars > FGate then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_SLATE;
        S := IntToStr(P.Chars);
      end;
    3:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(P.Clauses);
      end;
    4:
      begin
        if (P.Tokens > 0) and (P.Rare * 100 div P.Tokens >= 25) then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_MUTED;
        S := Format('%d/%d', [P.Rare, P.Tokens]);
      end;
    5:
      begin
        if VerdictOf(P.Score) = '拗口' then
            G.Canvas.Font.Color := C_RED
        else if VerdictOf(P.Score) = '偏长' then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_GREEN;
        S := Format('%d · %s', [P.Score, VerdictOf(P.Score)]);
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if (ACol = 2) or (ACol = 3) or (ACol = 4) then
      G.Canvas.TextRect(Rect, Rect.Right - 6 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S)
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S);
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TReadForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  { The .lfm fires this while streaming ColCount/RowCount, before any pass. }
  if not FReady then
      Exit;
  if (Row < 0) or (Row >= FCount) then
      Exit;
  FSelRow := Row;
  SetStatus(Format('第 %d 句 · %d 字 · %d 处分句 · 生词 %d/%d · 分数 %d（%s）· %s…',
    [Row + 1, FSents[Row].Chars, FSents[Row].Clauses, FSents[Row].Rare,
     FSents[Row].Tokens, FSents[Row].Score, VerdictOf(FSents[Row].Score),
     HeadChars_(FSents[Row].Text_, 18)]));
  FGrid.Invalidate;
end;

procedure TReadForm.DoSliderChange(Sender: TObject);
begin
  if FSlider = nil then
      Exit;
  FGate := FSlider.Position;
  if FGateLabel <> nil then
      FGateLabel.Caption := Format('长度门限 %d 字', [FGate]);
  if FCount = 0 then
      Exit;
  Reclassify_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('门限 %d 字：%d 句被标记', [FGate, FlagCount_]));
end;

procedure TReadForm.RefreshKpis;
var
  I, LongIdx: Integer;
  Avg: Double;
begin
  Avg := 0;
  for I := 0 to FCount - 1 do
      Avg := Avg + FSents[I].Chars;
  LongIdx := LongestIdx_;
  SetCard_(FCountCap, FCountVal, FCountSub, '句子', IntToStr(FCount),
    '一则通知的十个句子', C_ACCENT);
  if FCount > 0 then
      SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均长度', Format('%.1f 字', [Avg / FCount]),
        Format('门限 %d 字', [FGate]), C_GREEN)
  else
      SetCard_(FAvgCap, FAvgVal, FAvgSub, '平均长度', '—', '', C_GREEN);
  if FCount > 0 then
      SetCard_(FLongCap, FLongVal, FLongSub, '最长一句',
        Format('%d 字', [FSents[LongIdx].Chars]),
        Format('第 %d 句', [LongIdx + 1]), C_INK)
  else
      SetCard_(FLongCap, FLongVal, FLongSub, '最长一句', '—', '', C_INK);
  SetCard_(FBadCap, FBadVal, FBadSub, '被标记', IntToStr(FlagCount_),
    Format('共 %d 句 · 分数≥60 也算', [FCount]), C_AMBER);
end;

procedure TReadForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FCount);
  for I := 0 to FCount - 1 do
    begin
      FGrid.Cells[0, I] := IntToStr(I + 1);
      FGrid.Cells[1, I] := FSents[I].Head;
      FGrid.Cells[2, I] := IntToStr(FSents[I].Chars);
      FGrid.Cells[3, I] := IntToStr(FSents[I].Clauses);
      FGrid.Cells[4, I] := Format('%d/%d', [FSents[I].Rare, FSents[I].Tokens]);
      FGrid.Cells[5, I] := Format('%d · %s',
        [FSents[I].Score, VerdictOf(FSents[I].Score)]);
    end;
  FGrid.Invalidate;
end;

procedure TReadForm.UpdateSummary;
var
  LongIdx: Integer;
begin
  if FSummaryLabel = nil then
      Exit;
  if FCount = 0 then
    begin
      FSummaryLabel.Caption := '尚未体检';
      Exit;
    end;
  LongIdx := LongestIdx_;
  FSummaryLabel.Caption := Format(
    '句子 %d · 门限 %d 字 · 标记 %d 句 · 最长第 %d 句（%d 字）· 用时 %d ms',
    [FCount, FGate, FlagCount_, LongIdx + 1, FSents[LongIdx].Chars, FMs]);
end;

procedure TReadForm.DoRunClick(Sender: TObject);
begin
  SetStatus('分词、量长度、数生词…');
  { Measure_ times itself: SysUtils.Now has one second resolution under FPC, so
    timing here would always report 0 ms for an 11 MB table scan. }
  Measure_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('体检完成：%d 句，用时 %d ms', [FCount, FMs]));
end;

procedure TReadForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先体检一次再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,句子,字数,分句,生词数,词数,分数,判定,全文');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s",%d,%d,%d,%d,%d,%s,"%s"',
          [I + 1, FSents[I].Head, FSents[I].Chars, FSents[I].Clauses,
           FSents[I].Rare, FSents[I].Tokens, FSents[I].Score,
           VerdictOf(FSents[I].Score), FSents[I].Text_]));
    L.Add(Format('合计,"门限 %d 字","用时 %d ms","","","","","",""', [FGate, FMs]));
    FLastCsv := ExeSideFile('read.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TReadForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：体检 + 导出');
end;

procedure TReadForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TReadForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TReadForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TReadForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TReadForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiCount = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiCount;
  Cards[1] := FKpiAvg;
  Cards[2] := FKpiLong;
  Cards[3] := FKpiBad;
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
  if (FCard <> nil) and (FGrid <> nil) then
    begin
      FGrid.Left := 14;
      FGrid.Top := 54;
      FGrid.Width := FCard.ClientWidth - 28;
      if FGrid.Width < 320 then
          FGrid.Width := 320;
      FGrid.Height := FCard.ClientHeight - 66;
      if FGrid.Height < 120 then
          FGrid.Height := 120;
      { The sentence column takes the slack so the verdict never falls off. }
      FGrid.ColWidths[0] := 38;
      FGrid.ColWidths[2] := 72;
      FGrid.ColWidths[3] := 72;
      FGrid.ColWidths[4] := 84;
      FGrid.ColWidths[5] := 150;
      Rest := FGrid.ClientWidth - 6 - 38 - 72 - 72 - 84 - 150;
      if Rest < 160 then
          Rest := 160;
      FGrid.ColWidths[1] := Rest;
      if FHead <> nil then
          FHead.Invalidate;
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
  if (FGateLabel <> nil) and (FSlider <> nil) then
    begin
      FGateLabel.Width := 210;
      FGateLabel.Left := FSlider.Left - 10 - FGateLabel.Width;
      if FHintLabel <> nil then
          FHintLabel.Visible := FGateLabel.Left > FHintLabel.Left + FHintLabel.Width + 12;
    end;  if (FHeader <> nil) and (FCloseButton <> nil) then
      FCloseButton.Left := ClientWidth - 20 - FCloseButton.Width;
  if (FHeader <> nil) and (FStateLabel <> nil) and (FCloseButton <> nil) then
      FStateLabel.Left := ClientWidth - 20 - FCloseButton.Width - 16 - FStateLabel.Width;
  if (FSubTitle <> nil) and (FStateLabel <> nil) then
    begin
      FSubTitle.Width := FStateLabel.Left - FSubTitle.Left - 12;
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

function TReadForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, Bad, Smooth: Integer;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and data root');
    Measure_;
    Checks.Check('sentences', FCount = SENT_N, Format('n=%d', [FCount]));
    Checks.Check('freq-table', FFreqRows > 100000,
      Format('rows=%d known=%d', [FFreqRows, FFreqWords]));
    Checks.Check('length-chars', FSents[0].Chars > 20,
      Format('p1=%d chars', [FSents[0].Chars]));
    Checks.Check('clauses', FSents[0].Clauses >= 2, Format('p1=%d', [FSents[0].Clauses]));
    Checks.Check('rare-words', FSents[0].Tokens > 0,
      Format('p1=%d/%d', [FSents[0].Rare, FSents[0].Tokens]));

    Bad := FlagCount_;
    Smooth := SmoothCount_;
    Checks.Check('flagged', Bad >= 1, Format('n=%d', [Bad]));
    Checks.Check('smooth', Smooth >= 3, Format('n=%d', [Smooth]));
    Checks.Check('score-range', (FSents[0].Score >= 0) and (FSents[0].Score <= 100),
      Format('p1=%d', [FSents[0].Score]));
    Checks.Check('gate-default', FSlider.Position = LEN_DEF,
      Format('pos=%d', [FSlider.Position]));

    FGate := 30;
    Checks.Check('reclassify', Reclassify_ >= Bad,
      Format('gate=30 count=%d', [Reclassify_]));
    FGate := LEN_DEF;
    Reclassify_;

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = SENT_N + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    Checks.Check('grid-rows', FGrid.RowCount = SENT_N, Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos('门限', FSummaryLabel.Caption) > 0, FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    for I := 0 to FCount - 1 do
        if FSents[I].Chars <= 0 then
            Checks.Check('positive-length', False, Format('s%d', [I + 1]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TReadForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 0;
  FGrid.Invalidate;
  FSlider.Position := 30;
  DoSliderChange(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('FLAGGED=%d SMOOTH=%d', [FlagCount_, SmoothCount_]));
    L.Add(Format('SLIDER=%d GATE=%d', [FSlider.Position, FGate]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    L.Add(Format('GRID w=%d h=%d clientw=%d clienth=%d rowh=%d rows=%d',
      [FGrid.Width, FGrid.Height, FGrid.ClientWidth, FGrid.ClientHeight,
       FGrid.DefaultRowHeight, FGrid.RowCount]));
    L.Add(Format('COLSUM=%d', [FGrid.ColWidths[0] + FGrid.ColWidths[1] +
      FGrid.ColWidths[2] + FGrid.ColWidths[3] + FGrid.ColWidths[4] + FGrid.ColWidths[5]]));
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TReadForm.RunResize: Integer;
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
    L.Add(Format('grid=%dx%d', [FGrid.Width, FGrid.Height]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiBad.Left + FKpiBad.Width, ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TReadForm.Execute;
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
        L.Add(Format('sentences=%d flagged=%d smooth=%d ms=%d',
          [FCount, FlagCount_, SmoothCount_, FMs]));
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
  SetStatus('就绪：点一行看整句');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TReadForm.SetupDemo;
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
