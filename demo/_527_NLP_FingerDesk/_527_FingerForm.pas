unit _527_FingerForm;

{
  Demo 527 - simhash fingerprints, and why "almost the same review" is not
  "the same words".

  Eighteen reviews, six products, three phrasings each: a word swapped here,
  a particle dropped there.  Each review becomes a 64-bit fingerprint built
  from its character bigrams, weighted by how often each bigram occurs; two
  reviews that share most bigrams end up a few bits apart.

  The desk shows the hamming distance to the group head, the nearest review
  outside the group, and lets the threshold slide so a reader can watch a
  cluster split or swallow a neighbour.

  Lazarus/FPC port notes
  ----------------------
  The Delphi original walked UnicodeString with S[I] and Copy(S, I, 2); here a
  string is UTF-8, so every index into the text is a byte offset and a bigram
  must be taken one *character* at a time.  CharLenAt_ / CharAt_ / IsPunct_ are
  the only places that know about that; the rest of the unit works on whole
  characters.
}

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Grids,
  ComCtrls, Types, LCLType, LCLIntf, Generics.Collections, NLPDemo.Kit;

const
  DOC_MAX = 20;
  THR_MAX = 16;

  { A borderless-looking window still wants OS moves: the header hands the click
    to the caption bar.  LCL keeps these out of scope, so name them here. }
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  { Palette.  Dark enough to read on the white cards the .lfm sets up. }
  C_INK = TColor($001A1A1A);
  C_SLATE = TColor($00333333);
  C_MUTED = TColor($00505050);
  C_LINE = TColor($00BFBFBF);
  C_ACCENT = TColor($009E5A00);
  C_GREEN = TColor($00006000);
  C_AMBER = TColor($00005080);
  C_RED = TColor($000000B0);
  C_ROW_SEL = TColor($00FBF3EA);

type
  TDoc = record
    Text_: string;
    Finger: QWord;
    GroupNo: Integer;
    Intra: Integer;
    NearestOther: Integer;
    NearestDist: Integer;
  end;

  TFingerForm = class(TForm)
  published
    FHeader: TPanel;
    FTitle: TLabel;
    FSubTitle: TLabel;
    FCloseButton: TButton;

    FCommand: TPanel;
    FRunButton: TButton;
    FCsvButton: TButton;
    FAllButton: TButton;
    FFilterButton: TButton;
    FThrLabel: TLabel;
    FThrSlider: TTrackBar;
    FHintLabel: TLabel;

    FKpiDocs: TPanel;
    FDocsCap: TLabel;
    FDocsVal: TLabel;
    FDocsSub: TLabel;
    FKpiGroups: TPanel;
    FGroupsCap: TLabel;
    FGroupsVal: TLabel;
    FGroupsSub: TLabel;
    FKpiPairs: TPanel;
    FPairsCap: TLabel;
    FPairsVal: TLabel;
    FPairsSub: TLabel;
    FKpiCross: TPanel;
    FCrossCap: TLabel;
    FCrossVal: TLabel;
    FCrossSub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;

    FPairCard: TPanel;
    FPairTitle: TLabel;
    FMemo: TMemo;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoFilterClick(Sender: TObject);
    procedure DoThrChange(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoFormResize(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoHeadPaint(Sender: TObject);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FReady: Boolean;
    FTexts: array[0..DOC_MAX - 1] of string;
    FDocCount: Integer;
    FDocs: array[0..DOC_MAX - 1] of TDoc;
    FDist: array[0..DOC_MAX - 1, 0..DOC_MAX - 1] of Integer;
    FHeads: array[1..DOC_MAX] of Integer;
    FGroups: Integer;
    FThr: Integer;
    FOnlyDup: Boolean;
    FSelRow: Integer;
    FMs: Integer;
    { Bigram count of the last fingerprinted text - evidence for the report. }
    FGrams: Integer;
    FLastCsv: string;

    function Prepare_: Boolean;
    procedure LoadTexts;
    function Fingerprint_(const S: string): QWord;
    procedure Compute_;
    procedure Cluster_;
    function RunChecks(out Total, Fails: Integer): Boolean;

    function VisibleCount: Integer;
    function GroupSize_(Idx: Integer): Integer;
    function DocAt_(Row: Integer): Integer;
    function Pairs_: Integer;
    function MinCross_: Integer;
    function MaxIntra_: Integer;

    procedure SetStatus(const Text: string);
    procedure RefreshKpis;
    procedure FillGrid;
    procedure FillMemo;
    procedure UpdateSummary;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetupDemo;
  end;

var
  FingerForm: TFingerForm;

implementation

{$R *.lfm}

const
  { Punctuation and space break a bigram instead of joining two words through it.
    Thirteen CJK marks plus nine ASCII ones - the bounds must match the count,
    FPC reports a wrong element count at a confusing position. }
  PUNCT: array[0..21] of string = (
    '，', '。', '、', '；', '：', '！', '？', '（', '）', '「', '」', '“', '”',
    ',', '.', ';', ':', '!', '?', '(', ')', ' ');

function CharLenAt_(const S: string; P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

function CharAt_(const S: string; P: Integer): string;
begin
  Result := Copy(S, P, CharLenAt_(S, P));
end;

function CharCount_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Inc(Result);
      Inc(P, CharLenAt_(S, P));
    end;
end;

{ First N characters, so a preview never ends in half a Chinese character. }
function CharPrefix_(const S: string; N: Integer): string;
var
  P: Integer;
begin
  P := 1;
  while (P <= Length(S)) and (N > 0) do
    begin
      Inc(P, CharLenAt_(S, P));
      Dec(N);
    end;
  Result := Copy(S, 1, P - 1);
end;

function IsPunct_(const C: string): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := Low(PUNCT) to High(PUNCT) do
      if PUNCT[I] = C then
          Exit;
  Result := False;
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
      { Do not cut inside a UTF-8 sequence: step back to the lead byte. }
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

{ ---------------------------------------------------------------------------
  The eighteen reviews: six products, three phrasings each, then two that
  stand alone so the cluster count is not simply documents/size.
  --------------------------------------------------------------------------- }
function Texts_: TArray<string>;
begin
  Result := [
    { 电池续航 - three phrasings, one or two words swapped each }
    '买了三周，这块笔记本电池确实很耐用，早上八点满电出门，写文档开到晚上七点还剩百分之二十，基本不用背着充电器到处找插座',
    '买了三周，这块笔记本电池的确很耐用，早上八点满电出门，写文档开到晚上七点还剩百分之二十，基本不用背着充电器到处找插座',
    '买了三周，这块笔记本电池确实很耐用，早上八点满电出门，写文档写到晚上七点还剩百分之二十，基本不用背着充电器找插座',
    { 物流包装 }
    '周五晚上下的单，周六下午就发货了，外面裹了三层气泡膜，包装很结实，快递小哥还帮忙搬上五楼，态度也不错',
    '周五晚上下的单，周六下午就发货了，外面裹了三层气泡膜，包装很结实，快递小哥还帮着搬上五楼，态度也不错',
    '周五晚上下的单，周六下午就发货，外面裹了三层气泡膜，包装很结实，快递小哥还帮忙搬上五楼，态度挺好',
    { 客服响应 }
    '晚上十点提的工单，客服两分钟就回了，问了型号和订单号，一次就给出解决办法，没有让我反复描述问题',
    '晚上十点提的工单，客服两分钟就回复了，问了型号和订单号，一次就给出解决办法，没有让我反复描述问题',
    '晚上十点提的工单，客服两分钟就回了，问了型号和订单号，一次就给出解决办法，没让我反复描述问题',
    { 屏幕亮度 }
    '屏幕亮度最高能到五百尼特，白天在户外看地图也清楚，只有一点遗憾，色彩偏冷，看照片要手动调一下色温',
    '屏幕亮度最高能到五百尼特，白天在户外看地图也清楚，只有一点遗憾，色彩偏冷，看照片得手动调一下色温',
    '屏幕亮度最高能到五百尼特，白天在户外看地图也清楚，只有一点遗憾，色彩偏冷，看照片要手动调色温',
    { 会员价格 }
    '会员一年三百六十八，说实话价格偏高，我翻了一遍使用记录，真正用到的只有离线下载和倍速播放这两个功能',
    '会员一年三百六十八，说实话价格偏高，我翻了一遍使用记录，真正用到的仅有离线下载和倍速播放这两个功能',
    '会员一年三百六十八，老实说价格偏高，我翻了一遍使用记录，真正用到的只有离线下载和倍速播放这两个功能',
    { 系统卡顿 }
    '升级之后系统偶尔卡顿，切换应用要等两秒，锁屏再解锁会好一些，希望下个版本能把后台进程管一管',
    '升级之后系统偶尔卡顿，切换应用要等两秒，锁屏再解锁会好一些，希望下个版本能管管后台进程',
    '升级之后系统偶尔卡顿，切换应用要等两秒，锁屏再解锁会好些，希望下个版本能把后台进程管一管',
    { two reviews that stand alone }
    '发票抬头写错了，打电话改，跑了三个部门才改过来，希望以后能在线改',
    '赠品是个帆布袋，质量一般，印的图标洗了一次就掉色'];
end;

constructor TFingerForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FDocCount := 0;
  FGroups := 0;
  FThr := 6;
  FOnlyDup := False;
  FSelRow := 0;
  FReady := False;
  FMs := 0;
  Caption := 'NLP 527 指纹判重台';
  Application.Title := Caption;
  RefreshKpis;
end;

function TFingerForm.Prepare_: Boolean;
begin
  { Nothing is read from disk: the desk carries its own twenty reviews. }
  Result := True;
  FReady := True;
end;

procedure TFingerForm.LoadTexts;
var
  L: TArray<string>;
  I: Integer;
begin
  L := Texts_;
  FDocCount := Length(L);
  if FDocCount > DOC_MAX then
      FDocCount := DOC_MAX;
  for I := 0 to FDocCount - 1 do
      FTexts[I] := L[I];
end;

{ FNV-1a over the UTF-16 code units of the bigram, exactly like the Delphi
  original did with Ord(S[I]) on a UnicodeString.  Hashing the UTF-8 bytes instead
  would be simpler but spreads the votes differently, and the demo's threshold
  numbers only mean something when the hash matches the reference build. }
function Fnv64_(const S: string): QWord;
var
  U: UnicodeString;
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  U := UTF8Decode(S);
  for I := 1 to Length(U) do
    begin
      Result := Result xor QWord(Ord(U[I]));
      Result := Result * QWord($100000001B3);
    end;
end;

function PopCount64_(V: QWord): Integer;
begin
  Result := 0;
  while V <> 0 do
    begin
      V := V and (V - 1);
      Inc(Result);
    end;
end;

{ Simhash over character bigrams.  A bigram that appears three times votes three
  times, so a repeated phrase weighs more than a one-off.  Punctuation and spaces
  break the bigram rather than joining two words through them. }
function TFingerForm.Fingerprint_(const S: string): QWord;
var
  Grams: TDictionary<string, Integer>;
  W: array[0..63] of Integer;
  I, B, Cnt, P, Q: Integer;
  C1, C2, G: string;
  H, Bit: QWord;
  Pair_: TPair<string, Integer>;
begin
  Grams := TDictionary<string, Integer>.Create;
  try
    P := 1;
    while P <= Length(S) do
      begin
        C1 := CharAt_(S, P);
        Q := P + CharLenAt_(S, P);
        if Q > Length(S) then
            Break;
        C2 := CharAt_(S, Q);
        if not IsPunct_(C1) and not IsPunct_(C2) then
          begin
            G := C1 + C2;
            if Grams.TryGetValue(G, Cnt) then
                Grams[G] := Cnt + 1
            else
                Grams.Add(G, 1);
          end;
        P := Q;
      end;

    FillChar(W, SizeOf(W), 0);
    for Pair_ in Grams do
      begin
        H := Fnv64_(Pair_.Key);
        for B := 0 to 63 do
          begin
            { QWord(1) shl B instead of a 64-entry table: the top bit written as
              $8000... is a negative int64 constant and trips the range check. }
            Bit := QWord(1) shl B;
            if (H and Bit) <> 0 then
                Inc(W[B], Pair_.Value)
            else
                Dec(W[B], Pair_.Value);
          end;
      end;

    FGrams := Grams.Count;
    Result := 0;
    for B := 0 to 63 do
        if W[B] > 0 then
            Result := Result or (QWord(1) shl B);
  finally
    Grams.Free;
  end;
end;

procedure TFingerForm.Compute_;
var
  I, J: Integer;
begin
  for I := 0 to FDocCount - 1 do
    begin
      FDocs[I].Text_ := FTexts[I];
      FDocs[I].Finger := Fingerprint_(FTexts[I]);
      FDocs[I].GroupNo := 0;
      FDocs[I].Intra := 0;
      FDocs[I].NearestOther := -1;
      FDocs[I].NearestDist := 99;
    end;
  for I := 0 to FDocCount - 1 do
    for J := 0 to FDocCount - 1 do
        if I = J then
            FDist[I, J] := 0
        else
            FDist[I, J] := PopCount64_(FDocs[I].Finger xor FDocs[J].Finger);
end;

{ Greedy grouping: a review joins the first group whose head is within the
  threshold, otherwise it starts one.  Heads are never re-chosen, so the result
  is stable and easy to explain row by row.  FHeads[] caches the head index per
  group - the original re-scanned every earlier row to find it. }
procedure TFingerForm.Cluster_;
var
  I, G, Head, Best, D: Integer;
  Joined: Boolean;
begin
  FGroups := 0;
  for I := 0 to FDocCount - 1 do
    begin
      Joined := False;
      for G := 1 to FGroups do
        begin
          Head := FHeads[G];
          if FDist[I, Head] <= FThr then
            begin
              FDocs[I].GroupNo := G;
              FDocs[I].Intra := FDist[I, Head];
              Joined := True;
              Break;
            end;
        end;
      if not Joined then
        begin
          Inc(FGroups);
          FDocs[I].GroupNo := FGroups;
          FDocs[I].Intra := 0;
          FHeads[FGroups] := I;
        end;
    end;

  { nearest review outside the group, for every row }
  for I := 0 to FDocCount - 1 do
    begin
      D := 99;
      FDocs[I].NearestOther := -1;
      for Best := 0 to FDocCount - 1 do
          if (Best <> I) and (FDocs[Best].GroupNo <> FDocs[I].GroupNo) and
             (FDist[I, Best] < D) then
            begin
              D := FDist[I, Best];
              FDocs[I].NearestOther := Best;
            end;
      FDocs[I].NearestDist := D;
    end;
end;

function TFingerForm.GroupSize_(Idx: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FDocCount - 1 do
      if FDocs[I].GroupNo = FDocs[Idx].GroupNo then
          Inc(Result);
end;

function TFingerForm.VisibleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FDocCount - 1 do
      if (not FOnlyDup) or (GroupSize_(I) > 1) then
          Inc(Result);
end;

{ Screen row -> document index, honouring the filter. }
function TFingerForm.DocAt_(Row: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  if (Row < 0) or (Row >= VisibleCount) then
      Exit;
  Seen := 0;
  for I := 0 to FDocCount - 1 do
      if (not FOnlyDup) or (GroupSize_(I) > 1) then
        begin
          if Seen = Row then
              Exit(I);
          Inc(Seen);
        end;
end;

function TFingerForm.Pairs_: Integer;
var
  I, J: Integer;
begin
  Result := 0;
  for I := 0 to FDocCount - 1 do
      for J := I + 1 to FDocCount - 1 do
          if FDocs[I].GroupNo = FDocs[J].GroupNo then
              Inc(Result);
end;

function TFingerForm.MaxIntra_: Integer;
var
  I, J: Integer;
begin
  Result := 0;
  for I := 0 to FDocCount - 1 do
    for J := I + 1 to FDocCount - 1 do
        if (FDocs[I].GroupNo = FDocs[J].GroupNo) and (FDist[I, J] > Result) then
            Result := FDist[I, J];
end;

function TFingerForm.MinCross_: Integer;
var
  I, J: Integer;
begin
  Result := 99;
  for I := 0 to FDocCount - 1 do
    for J := I + 1 to FDocCount - 1 do
        if (FDocs[I].GroupNo <> FDocs[J].GroupNo) and (FDist[I, J] < Result) then
            Result := FDist[I, J];
end;

procedure TFingerForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
  Application.ProcessMessages;
end;

procedure TFingerForm.RefreshKpis;
var
  Cross: Integer;
begin
  SetCard_(FDocsCap, FDocsVal, FDocsSub, '文本', '—', '待判文本，一行一条', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '组', '—', '贪心归并的结果', C_GREEN);
  SetCard_(FPairsCap, FPairsVal, FPairsSub, '组内对', '—', '同组两两配对', C_AMBER);
  SetCard_(FCrossCap, FCrossVal, FCrossSub, '跨组最近', '—', '不同组的最小距离', C_RED);
  if FDocCount = 0 then
      Exit;
  SetCard_(FDocsCap, FDocsVal, FDocsSub, '文本', IntToStr(FDocCount),
    '待判文本，一行一条', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '组', IntToStr(FGroups),
    '贪心归并的结果', C_GREEN);
  SetCard_(FPairsCap, FPairsVal, FPairsSub, '组内对', IntToStr(Pairs_),
    '同组两两配对', C_AMBER);
  Cross := MinCross_;
  if Cross >= 99 then
      SetCard_(FCrossCap, FCrossVal, FCrossSub, '跨组最近', '—',
        '不同组的最小距离', C_RED)
  else
      SetCard_(FCrossCap, FCrossVal, FCrossSub, '跨组最近', IntToStr(Cross),
        '不同组的最小距离', C_RED);
end;

procedure TFingerForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..4] of string = ('#', '文本', '组', '组内', '跨组最近');
var
  I, X: Integer;
begin
  if FHead = nil then
      Exit;
  X := 0;
  FHead.Canvas.Brush.Style := bsSolid;
  FHead.Canvas.Brush.Color := clWhite;
  FHead.Canvas.FillRect(FHead.ClientRect);
  FHead.Canvas.Font.Name := 'Microsoft YaHei UI';
  FHead.Canvas.Font.Size := 9;
  FHead.Canvas.Font.Color := C_MUTED;
  FHead.Canvas.Brush.Style := bsClear;
  for I := 0 to 4 do
    begin
      { Never paint past the paint box if the grid is narrower than the columns. }
      if (X + 6 < FHead.ClientWidth) and (I <= FGrid.ColCount - 1) then
          FHead.Canvas.TextOut(X + 6, 2, HEAD[I]);
      if I <= FGrid.ColCount - 1 then
          Inc(X, FGrid.ColWidths[I]);
    end;
end;

procedure TFingerForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Idx: Integer;
  P: TDoc;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  Idx := DocAt_(ARow);
  if Idx < 0 then
      Exit;
  P := FDocs[Idx];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('归');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(Idx + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := P.Text_;
      end;
    2:
      begin
        G.Canvas.Font.Color := C_ACCENT;
        S := IntToStr(P.GroupNo);
      end;
    3:
      begin
        if P.Intra = 0 then
          begin
            G.Canvas.Font.Color := C_GREEN;
            S := '头';
          end
        else
          begin
            G.Canvas.Font.Color := C_AMBER;
            S := IntToStr(P.Intra);
          end;
      end;
    4:
      begin
        G.Canvas.Font.Color := C_SLATE;
        if P.Intra = 0 then
            S := '—'
        else if P.NearestOther < 0 then
            S := '—'
        else
            S := Format('%d 位 (第 %d 条)', [P.NearestDist, P.NearestOther + 1]);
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

procedure TFingerForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  Idx: Integer;
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any pass has run. }
  if not FReady then
      Exit;
  Idx := DocAt_(Row);
  if Idx < 0 then
      Exit;
  FSelRow := Row;
  SetStatus(Format('第 %d 条（组 %d，距头 %d 位）：%s',
    [Idx + 1, FDocs[Idx].GroupNo, FDocs[Idx].Intra, FDocs[Idx].Text_]));
  FGrid.Invalidate;
end;

procedure TFingerForm.FillGrid;
var
  I, Row, Vis: Integer;
begin
  if FGrid = nil then
      Exit;
  Vis := VisibleCount;
  if Vis < 1 then
      Vis := 1;
  FGrid.RowCount := Vis;
  Row := 0;
  for I := 0 to FDocCount - 1 do
    begin
      if FOnlyDup and (GroupSize_(I) = 1) then
          Continue;
      if Row >= FGrid.RowCount then
          Break;
      FGrid.Cells[0, Row] := IntToStr(I + 1);
      FGrid.Cells[1, Row] := FDocs[I].Text_;
      FGrid.Cells[2, Row] := IntToStr(FDocs[I].GroupNo);
      if FDocs[I].Intra = 0 then
          FGrid.Cells[3, Row] := '头'
      else
          FGrid.Cells[3, Row] := IntToStr(FDocs[I].Intra);
      FGrid.Cells[4, Row] := Format('%d 位', [FDocs[I].NearestDist]);
      Inc(Row);
    end;
  if FSelRow >= FGrid.RowCount then
      FSelRow := 0;
  FGrid.Invalidate;
  DoHeadPaint(nil);
end;

procedure TFingerForm.FillMemo;
var
  I, J, Best: Integer;
begin
  if FMemo = nil then
      Exit;
  FMemo.Lines.BeginUpdate;
  try
    FMemo.Lines.Clear;
    if FGroups = 0 then
      begin
        FMemo.Lines.Add('尚未计算。按“算指纹”或 F5。');
        Exit;
      end;
    FMemo.Lines.Add(Format('门限 %d 位，共 %d 组：', [FThr, FGroups]));
    for I := 1 to FGroups do
      begin
        FMemo.Lines.Add(Format('组 %d（%d 条）', [I,
          GroupSize_(FHeads[I])]));
        for J := 0 to FDocCount - 1 do
            if FDocs[J].GroupNo = I then
                FMemo.Lines.Add(Format('   #%d 距头 %d 位  %s',
                  [J + 1, FDocs[J].Intra, CharPrefix_(FDocs[J].Text_, 14)]));
      end;
    FMemo.Lines.Add('');
    FMemo.Lines.Add('组间最接近的一对：');
    Best := 0;
    for J := 0 to FDocCount - 1 do
        if FDocs[J].NearestDist < FDocs[Best].NearestDist then
            Best := J;
    if FDocs[Best].NearestOther >= 0 then
        FMemo.Lines.Add(Format('   #%d 与 #%d 相距 %d 位',
          [Best + 1, FDocs[Best].NearestOther + 1, FDocs[Best].NearestDist]))
    else
        FMemo.Lines.Add('   只有一个组。');
  finally
    FMemo.Lines.EndUpdate;
  end;
end;

procedure TFingerForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  FSummaryLabel.Caption := Format(
    '文本 %d · 组 %d · 组内对 %d · 门限 %d 位 · %s · 用时 %d ms',
    [FDocCount, FGroups, Pairs_, FThr, IfThenStr(FOnlyDup, '只看重复组', '全部'), FMs]);
end;

procedure TFingerForm.DoRunClick(Sender: TObject);
var
  T64: QWord;
begin
  SetStatus('算 64 位指纹，两两海明…');
  T64 := GetTickCount64;
  LoadTexts;
  Compute_;
  Cluster_;
  FMs := Integer(GetTickCount64 - T64);
  RefreshKpis;
  FillGrid;
  FillMemo;
  UpdateSummary;
  SetStatus(Format('%d 条文本归成 %d 组，用时 %d ms', [FDocCount, FGroups, FMs]));
end;

procedure TFingerForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FGroups = 0 then
    begin
      SetStatus('先算指纹再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,文本,组,组内距离,跨组最近,指纹');
    for I := 0 to FDocCount - 1 do
        L.Add(Format('%d,"%s",%d,%d,%d,"%.16x"',
          [I + 1, FDocs[I].Text_, FDocs[I].GroupNo, FDocs[I].Intra,
           FDocs[I].NearestDist, FDocs[I].Finger]));
    L.Add(Format('合计,"%d 条","%d 组","%d 对","",""',
      [FDocCount, FGroups, Pairs_]));
    FLastCsv := ExeSideFile('finger.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TFingerForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：算指纹 + 归并 + 导出');
end;

procedure TFingerForm.DoFilterClick(Sender: TObject);
begin
  FOnlyDup := not FOnlyDup;
  FFilterButton.Caption := IfThenStr(FOnlyDup, '看全部', '只看重复组');
  if FGroups = 0 then
      Exit;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('%s：%d 行',
    [IfThenStr(FOnlyDup, '只看重复组', '全部'), VisibleCount]));
end;

procedure TFingerForm.DoThrChange(Sender: TObject);
begin
  { The .lfm streams Position before the form exists; the slider also fires while
    the self-test moves it by hand. }
  if (FThrSlider = nil) or (not FReady) then
      Exit;
  FThr := FThrSlider.Position;
  FThrLabel.Caption := Format('门限 %d 位', [FThr]);
  if FGroups = 0 then
      Exit;
  Cluster_;
  RefreshKpis;
  FillGrid;
  FillMemo;
  UpdateSummary;
  SetStatus(Format('门限改为 %d 位：%d 组', [FThr, FGroups]));
end;

procedure TFingerForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TFingerForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender)
  else if (Key = Ord('F')) and (ssCtrl in Shift) then
      DoFilterClick(Sender);
end;

procedure TFingerForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TFingerForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

{ Four cards on one row, table + memo below.  Widths are computed, not anchored:
  a fixed-width row cannot follow the client area with anchors alone. }
procedure TFingerForm.DoFormResize(Sender: TObject);
var
  Cards: array[0..3] of TPanel;
  I, Gap, CardW, Avail, TableW: Integer;
begin
  if (FKpiDocs = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiDocs;
  Cards[1] := FKpiGroups;
  Cards[2] := FKpiPairs;
  Cards[3] := FKpiCross;
  Gap := 14;
  CardW := (ClientWidth - 40 - Gap * 3) div 4;
  if CardW < 180 then
      CardW := 180;
  for I := 0 to 3 do
    begin
      Cards[I].Left := 20 + I * (CardW + Gap);
      Cards[I].Width := CardW;
    end;

  Avail := ClientWidth - 40;
  if Avail < 640 then
      Avail := 640;
  TableW := (Avail - Gap) * 762 div 1186;
  if TableW < 420 then
      TableW := 420;
  FCard.Left := 20;
  FCard.Width := TableW;
  FCard.Height := ClientHeight - 200 - 56;
  FPairCard.Left := FCard.Left + FCard.Width + Gap;
  FPairCard.Width := Avail - FCard.Width - Gap;
  FPairCard.Height := FCard.Height;

  FGrid.Left := 14;
  FGrid.Top := 54;
  FGrid.Width := FCard.Width - 28;
  FGrid.Height := FCard.Height - 74;
  FHead.Left := FGrid.Left;
  FHead.Width := FGrid.Width;
  FCardTitle.Width := FCard.Width - 28;

  { # and 组 / 组内 / 跨组 stay fixed; 文本 takes whatever is left. }
  FGrid.ColWidths[0] := 38;
  FGrid.ColWidths[2] := 50;
  FGrid.ColWidths[3] := 60;
  FGrid.ColWidths[4] := 146;
  FGrid.ColWidths[1] := FGrid.Width - 6 - 38 - 50 - 60 - 146;
  if FGrid.ColWidths[1] < 120 then
      FGrid.ColWidths[1] := 120;

  FMemo.Left := 14;
  FMemo.Top := 42;
  FMemo.Width := FPairCard.Width - 28;
  FMemo.Height := FPairCard.Height - 56;
  FPairTitle.Width := FPairCard.Width - 28;

  { On a narrow window the shortcut hint runs into the slider; drop it. }
  FHintLabel.Visible := ClientWidth >= 1140;
  FSummaryLabel.Top := ClientHeight - 50;
  FSummaryLabel.Left := 20;
  FSummaryLabel.Width := ClientWidth - 40;
  FStatusLabel.Top := ClientHeight - 28;
  FStatusLabel.Left := 20;
  FStatusLabel.Width := ClientWidth - 40;

  DoHeadPaint(nil);
  FGrid.Invalidate;
end;

function TFingerForm.RunChecks(out Total, Fails: Integer): Boolean;
var
  Checks: TPortChecks;
  I, J, Sizes, Six, Singles, Pairs, Intra, Cross, Groups6, Groups0, Groups16: Integer;
  Wired: Boolean;
  L: TStringList;
begin
  Total := 0;
  Fails := 0;
  Result := False;
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'no external data');
    DoRunClick(nil);
    Checks.Check('texts', FDocCount = 20, Format('n=%d', [FDocCount]));
    Checks.Check('groups', FGroups = 8, Format('n=%d at thr %d', [FGroups, FThr]));

    { Six triples plus two singletons - the page the demo promises. }
    Six := 0;
    Singles := 0;
    Sizes := 0;
    for I := 1 to FGroups do
      begin
        J := GroupSize_(FHeads[I]);
        Inc(Sizes);
        if J = 3 then
            Inc(Six)
        else if J = 1 then
            Inc(Singles);
      end;
    Checks.Check('sizes', (Sizes = 8) and (Six = 6) and (Singles = 2),
      Format('groups=%d triples=%d singles=%d', [Sizes, Six, Singles]));

    Pairs := Pairs_;
    Intra := MaxIntra_;
    Cross := MinCross_;
    Checks.Check('pairs', Pairs = 18, Format('n=%d', [Pairs]));

    { The whole point: inside a group the worst pair is closer than the best
      pair across groups.  If this fails the fingerprints say nothing. }
    Checks.Check('separated', Cross > Intra,
      Format('intra<=%d cross>=%d', [Intra, Cross]));

    Groups6 := FGroups;
    FThrSlider.Position := 0;
    FThr := 0;
    Cluster_;
    Groups0 := FGroups;
    Checks.Check('thr0', Groups0 = FDocCount, Format('groups=%d', [Groups0]));

    FThrSlider.Position := THR_MAX;
    FThr := THR_MAX;
    Cluster_;
    Groups16 := FGroups;
    Checks.Check('thr16', Groups16 <= Groups6,
      Format('groups=%d (thr6=%d)', [Groups16, Groups6]));

    FThrSlider.Position := 6;
    FThr := 6;
    Cluster_;
    Checks.Check('back6', FGroups = Groups6, Format('groups=%d', [FGroups]));

    { A fingerprint must be stable: same text, same 64 bits. }
    Checks.Check('stable', Fingerprint_(FDocs[0].Text_) = FDocs[0].Finger,
      Format('%.16x', [FDocs[0].Finger]));
    Checks.Check('distinct', FDocs[0].Finger <> FDocs[1].Finger,
      Format('%.16x %.16x', [FDocs[0].Finger, FDocs[1].Finger]));
    Checks.Check('self-zero',
      PopCount64_(FDocs[0].Finger xor FDocs[0].Finger) = 0, 'distance 0');

    FOnlyDup := True;
    Checks.Check('filter', (VisibleCount > 0) and (VisibleCount < FDocCount),
      Format('visible=%d of %d', [VisibleCount, FDocCount]));
    FillGrid;
    FOnlyDup := False;
    FillGrid;

    RefreshKpis;
    FillMemo;
    Checks.Check('grid-rows', FGrid.RowCount = FDocCount,
      Format('rows=%d', [FGrid.RowCount]));
    Checks.Check('memo', FMemo.Lines.Count >= 8,
      Format('lines=%d', [FMemo.Lines.Count]));
    UpdateSummary;
    Checks.Check('summary', Pos('门限 6 位', FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);

    { 全流程 must reach its own handler and produce the file - 526 taught us that
      a duplicated OnClick line in the .lfm can leave a button inert. }
    Wired := Assigned(FAllButton.OnClick) and Assigned(FFilterButton.OnClick) and
      (TMethod(FAllButton.OnClick).Code <> TMethod(FFilterButton.OnClick).Code);
    DeleteFile(FLastCsv);
    if Assigned(FAllButton.OnClick) then
        FAllButton.OnClick(FAllButton);
    Checks.Check('buttons', Wired and FileExists(FLastCsv),
      Format('distinct=%d csv=%s',
        [Ord(Wired), IfThenStr(FileExists(FLastCsv), 'yes', 'no')]));

    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FDocCount + 2, Format('lines=%d', [L.Count]));
      Checks.Check('csv-header', Pos('指纹', L[0]) > 0, L[0]);
    finally
      L.Free;
    end;

    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    Total := Checks.PassCount + Checks.FailCount;
    Fails := Checks.FailCount;
    Result := Fails = 0;
  finally
    Checks.Free;
  end;
end;

procedure TFingerForm.SetupDemo;
var
  ShotArg, Report: string;
  Total, Fails, I, J: Integer;
begin
  if HasArg('--selftest') then
    begin
      EvidenceNote('selftest begin');
      RunChecks(Total, Fails);
      Show;
      Application.ProcessMessages;
      Sleep(250);
      SaveFormPng(Self, ExeSideFile('selftest.png'));
      Report := Format('docs=%d groups=%d pairs=%d intra=%d cross=%d ms=%d',
        [FDocCount, FGroups, Pairs_, MaxIntra_, MinCross_, FMs]) + sLineBreak;
      for I := 0 to FDocCount - 1 do
          Report := Report + Format('d%d g%d intra=%d near=%d/%d',
            [I + 1, FDocs[I].GroupNo, FDocs[I].Intra,
             FDocs[I].NearestOther + 1, FDocs[I].NearestDist]) + sLineBreak;
      { Fingerprint doc 1 once more so FGrams describes the sample quoted here. }
      Fingerprint_(FDocs[0].Text_);
      Report := Report + Format('grams=%d chars=%d bytes=%d',
        [FGrams, CharCount_(FDocs[0].Text_), Length(FDocs[0].Text_)]) + sLineBreak;
      { How the grouping moves while the threshold slides - the demo's own claim,
        and the evidence used to pick the default. }
      for I := 0 to THR_MAX do
        begin
          FThr := I;
          Cluster_;
          Report := Report + Format('thr %d groups %d sizes', [I, FGroups]);
          for J := 1 to FGroups do
              Report := Report + Format(' %d', [GroupSize_(FHeads[J])]);
          Report := Report + sLineBreak;
        end;
      FThr := 6;
      Cluster_;
      for I := 0 to FDocCount - 1 do
          for J := I + 1 to FDocCount - 1 do
              if FDist[I, J] <= 12 then
                  Report := Report + Format('dist %d-%d = %d', [I + 1, J + 1, FDist[I, J]]) + sLineBreak;
      Report := Report + Format('CHECKS=%d PASS=%d FAIL=%d',
        [Total, Total - Fails, Fails]) + sLineBreak;
      Report := Report + Format('TOTAL_FAIL=%d', [Fails]) + sLineBreak;
      Report := Report + 'result=' + IfThenStr(Fails = 0, 'PASS', 'FAIL') + sLineBreak;
      SaveUtf8Text(ExeSideFile('selftest.txt'), Report);
      EvidenceNote('selftest done');
      Application.Terminate;
      Exit;
    end;

  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Sleep(200);
      DoRunClick(nil);
      FSelRow := 1;
      FGrid.Invalidate;
      DoFilterClick(nil);
      FThrSlider.Position := 6;
      DoThrChange(nil);
      FCsvButton.Click;
      FAllButton.Click;
      Application.ProcessMessages;
      Report := Format('CLICKS=6' + sLineBreak +
        'DOCS=%d' + sLineBreak + 'GROUPS=%d' + sLineBreak +
        'VISIBLE=%d' + sLineBreak + 'FILTER=%d CAPTION=%s' + sLineBreak +
        'THR=%d' + sLineBreak + 'CSV=%s' + sLineBreak + 'STATUS=%s',
        [FDocCount, FGroups, VisibleCount, Ord(FOnlyDup), FFilterButton.Caption,
         FThr, ExtractFileName(FLastCsv), FStatusLabel.Caption]);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      SaveUtf8Text(ExeSideFile('clicks.txt'), Report);
      Application.Terminate;
      Exit;
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      DoRunClick(nil);
      Show;
      Application.ProcessMessages;
      Sleep(200);
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotArg);
      Application.Terminate;
      Exit;
    end;

  if HasArg('--resize') then
    begin
      Show;
      Application.ProcessMessages;
      DoRunClick(nil);
      Width := 980;
      Height := 620;
      DoFormResize(nil);
      Application.ProcessMessages;
      Sleep(250);
      Report := Format('CW=%d CH=%d' + sLineBreak +
        'grid=%dx%d colsum=%d' + sLineBreak +
        'card=%d pair=%d sum=%d (client %d)' + sLineBreak +
        'memo=%dx%d',
        [ClientWidth, ClientHeight, FGrid.Width, FGrid.Height,
         FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
         FGrid.ColWidths[3] + FGrid.ColWidths[4],
         FCard.Width, FPairCard.Width, FCard.Width + FPairCard.Width,
         ClientWidth - 40, FMemo.Width, FMemo.Height]);
      SaveFormPng(Self, ExeSideFile('resize.png'));
      SaveUtf8Text(ExeSideFile('resize.txt'), Report);
      Application.Terminate;
      Exit;
    end;

  { Window first, analysis second: the fingerprint pass costs seconds and a blank
    process for that long reads as a crash. }
  SetStatus('正在计算指纹，请稍候…');
  Paint_Before_Load_(Self);
  DoRunClick(nil);
  SetStatus('就绪：拖门限看组怎么裂开或合并');
  Anchor_Desk_Layout_(Self);
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

end.
